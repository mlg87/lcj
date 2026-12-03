#!/usr/bin/env bash
# notarize.sh — notarize and staple the Developer ID-signed DMG and app bundle.
#
# WHY: Gatekeeper opens browser-downloaded software without the "Open Anyway"
# detour only when Apple has notarized it. One submission of the DMG covers the
# app inside it too (the notary service issues a ticket for every nested signed
# item), so the loose build/ClusageMenubar.app that the release tarball ships is
# stapled from the same submission.
#
# Run after:
#   CODESIGN_IDENTITY="Developer ID Application" ./build.sh
#   CODESIGN_IDENTITY="Developer ID Application" ./create_dmg.sh
#
# Notary credentials, the first set that's present:
#   NOTARY_KEY_P8 (the .p8's PEM contents), NOTARY_KEY_ID, NOTARY_ISSUER_ID —
#       an App Store Connect API key (CI).
#   NOTARY_KEYCHAIN_PROFILE (default: clusage-notary) — a profile stored with
#       `xcrun notarytool store-credentials` (local runs).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

APP_NAME="ClusageMenubar"
VERSION="$(cat version.txt)"
APP_BUNDLE="build/${APP_NAME}.app"
DMG_NAME="${APP_NAME}-${VERSION}.dmg"
# The Apple Developer Program team that owns the Developer ID certificate.
TEAM_ID="C33CHKC73H"

fail() {
    echo "ERROR: $*" >&2
    exit 1
}

[[ -d "$APP_BUNDLE" ]] || fail "app bundle not found at ${APP_BUNDLE} — run ./build.sh first"
[[ -f "$DMG_NAME" ]] || fail "${DMG_NAME} not found — run ./create_dmg.sh first"

# -- Preflight --
# The notary service rejects ad-hoc signatures, a missing hardened runtime and a
# missing secure timestamp, but only after an upload and a wait; fail here instead.
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE" ||
    fail "${APP_BUNDLE} failed codesign --verify --deep --strict"
APP_SIGNATURE="$(codesign --display --verbose=4 "$APP_BUNDLE" 2>&1)"
[[ "$APP_SIGNATURE" == *"TeamIdentifier=${TEAM_ID}"* ]] ||
    fail "${APP_BUNDLE} is not signed by team ${TEAM_ID} — build with CODESIGN_IDENTITY=\"Developer ID Application\""
[[ "$APP_SIGNATURE" == *"(runtime)"* ]] || fail "${APP_BUNDLE} is signed without the hardened runtime"
[[ "$APP_SIGNATURE" == *"Timestamp="* ]] || fail "${APP_BUNDLE} is signed without a secure timestamp"
DMG_SIGNATURE="$(codesign --display --verbose=4 "$DMG_NAME" 2>&1)" ||
    fail "${DMG_NAME} is unsigned — run create_dmg.sh with CODESIGN_IDENTITY=\"Developer ID Application\""
[[ "$DMG_SIGNATURE" == *"TeamIdentifier=${TEAM_ID}"* ]] || fail "${DMG_NAME} is not signed by team ${TEAM_ID}"

# -- Notary credentials --
# Outside build/, so the notary key never lands in the build output.
SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT
if [[ -n "${NOTARY_KEY_P8:-}" ]]; then
    : "${NOTARY_KEY_ID:?NOTARY_KEY_ID must accompany NOTARY_KEY_P8}"
    : "${NOTARY_ISSUER_ID:?NOTARY_ISSUER_ID must accompany NOTARY_KEY_P8}"
    KEY_FILE="${SCRATCH}/AuthKey_${NOTARY_KEY_ID}.p8"
    printf '%s\n' "$NOTARY_KEY_P8" > "$KEY_FILE"
    NOTARY_AUTH=(--key "$KEY_FILE" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
else
    NOTARY_AUTH=(--keychain-profile "${NOTARY_KEYCHAIN_PROFILE:-clusage-notary}")
fi

# -- Submit --
echo "==> Notarizing ${DMG_NAME}"
# When --timeout runs out, notarytool exits non-zero and prints its JSON, with the
# submission ID but no status, to stderr instead of stdout.
NOTARY_ERRORS="${SCRATCH}/notarytool.err"
SUBMISSION="$(xcrun notarytool submit "$DMG_NAME" "${NOTARY_AUTH[@]}" --wait --timeout 90m \
    --output-format json 2>"$NOTARY_ERRORS")" || true
echo "$SUBMISSION"
cat "$NOTARY_ERRORS" >&2
if ! STATUS="$(plutil -extract status raw -o - - <<<"$SUBMISSION" 2>/dev/null)"; then
    SUBMISSION_ID="$(plutil -extract id raw -o - "$NOTARY_ERRORS" 2>/dev/null)" ||
        fail "notarytool didn't submit ${DMG_NAME}"
    fail "notarization of ${DMG_NAME} didn't finish (submission ${SUBMISSION_ID}). Check it with: xcrun notarytool info ${SUBMISSION_ID}"
fi
SUBMISSION_ID="$(plutil -extract id raw -o - - <<<"$SUBMISSION")"
if [[ "$STATUS" != "Accepted" ]]; then
    xcrun notarytool log "$SUBMISSION_ID" "${NOTARY_AUTH[@]}" >&2 || true
    fail "notarization of ${DMG_NAME} ended '${STATUS}' (submission ${SUBMISSION_ID}); its log is above"
fi

# -- Staple and assess --
# $1 = path, $2 = spctl assessment type
staple_and_assess() {
    local attempt assessment
    # A ticket can take a few seconds to reach Apple's CDN after "Accepted".
    for attempt in 1 2 3; do
        xcrun stapler staple "$1" && break
        ((attempt < 3)) || fail "couldn't staple $1"
        sleep 20
    done
    xcrun stapler validate "$1"
    assessment="$(spctl --assess -vv --type "$2" "$1" 2>&1)" || fail "Gatekeeper rejected $1: ${assessment}"
    echo "$assessment"
    [[ "$assessment" == *"source=Notarized Developer ID"* ]] ||
        fail "Gatekeeper doesn't see $1 as notarized: ${assessment}"
}

staple_and_assess "$DMG_NAME" install
staple_and_assess "$APP_BUNDLE" execute

echo ""
echo "==> Notarized and stapled: ${DMG_NAME} and ${APP_BUNDLE}"
