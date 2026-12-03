#!/usr/bin/env bash
# generate_appcast.sh — write build/appcast/appcast.xml, the Sparkle feed for the
# notarized ClusageMenubar-<version>.dmg.
#
# Run after notarize.sh: stapling rewrites the DMG, and the EdDSA signature must
# cover the bytes that get published. The new item embeds this version's
# CHANGELOG.md section, so Sparkle's update dialog shows the release notes. The
# release workflow attaches the result to the GitHub release.
#
# Required env var:
#   SPARKLE_ED_PRIVATE_KEY — the EdDSA private key (`generate_keys -x`) whose
#                            public half is SUPublicEDKey in Info.plist.
# Optional env var:
#   SPARKLE_BIN — folder holding Sparkle's generate_appcast and sign_update
#                 (default: the copy SwiftPM extracted under .build/artifacts,
#                 so the tools match the Sparkle version in the app).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

APP_NAME="ClusageMenubar"
VERSION="$(cat version.txt)"
DMG_NAME="${APP_NAME}-${VERSION}.dmg"
NOTES_NAME="${APP_NAME}-${VERSION}.md"
FEED_DIR="build/appcast"
DOWNLOAD_PREFIX="https://github.com/mlg87/lcj/releases/download/clusage-menubar-v${VERSION}/"
# The feed every installed copy reads; one source of truth with the app.
FEED_URL="$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' Info.plist)"

fail() {
    echo "ERROR: $*" >&2
    exit 1
}

[[ -n "${SPARKLE_ED_PRIVATE_KEY:-}" ]] || fail "SPARKLE_ED_PRIVATE_KEY isn't set"
[[ -f "$DMG_NAME" ]] || fail "${DMG_NAME} not found — run ./create_dmg.sh and ./notarize.sh first"

if [[ -z "${SPARKLE_BIN:-}" ]]; then
    GENERATE_APPCAST="$(find .build/artifacts -type f -name generate_appcast -print -quit 2>/dev/null)"
    [[ -n "$GENERATE_APPCAST" ]] || fail "Sparkle's generate_appcast not found under .build/artifacts — run ./build.sh first"
    SPARKLE_BIN="$(dirname "$GENERATE_APPCAST")"
fi

# From the line after release-please's `## [<version>](…) (date)` heading up to the
# next `## `, without the blank lines around it. Compared as a string, so the dots
# in the version aren't regex wildcards.
NOTES="$(awk -v heading="## [${VERSION}]" '
    /^## / { if (found) exit; found = (index($0, heading) == 1); next }
    found { lines[++n] = $0 }
    END {
        first = 1; while (first <= n && lines[first] == "") first++
        last = n; while (last >= first && lines[last] == "") last--
        for (i = first; i <= last; i++) print lines[i]
    }
' CHANGELOG.md)"
[[ -n "$NOTES" ]] || fail "CHANGELOG.md has no notes under '## [${VERSION}]' (release-please writes them in the release PR)"

rm -rf "$FEED_DIR"
mkdir -p "$FEED_DIR"
# generate_appcast picks up release notes named like the archive.
cp "$DMG_NAME" "${FEED_DIR}/"
printf '%s\n' "$NOTES" > "${FEED_DIR}/${NOTES_NAME}"

echo "==> Fetching the published appcast"
# generate_appcast adds the new item to the appcast it finds in the folder and keeps
# the other items as they are. Earlier DMGs stay out of the folder: generate_appcast
# would rewrite their URLs to this release's download prefix, where they don't exist.
STATUS="$(curl -sSL --retry 3 -o "${FEED_DIR}/appcast.xml" -w '%{http_code}' "$FEED_URL")" ||
    fail "couldn't download ${FEED_URL}"
case "$STATUS" in
    200) echo "Adding to the published appcast" ;;
    404)
        rm -f "${FEED_DIR}/appcast.xml"
        echo "No release has an appcast yet; starting a new one"
        ;;
    *) fail "${FEED_URL} returned HTTP ${STATUS}" ;;
esac

echo "==> Generating the appcast for ${DMG_NAME}"
# Without --embed-release-notes, generate_appcast links Markdown notes from a URL
# prefix that the release doesn't upload.
"${SPARKLE_BIN}/generate_appcast" --ed-key-file - --download-url-prefix "$DOWNLOAD_PREFIX" \
    --embed-release-notes "$FEED_DIR" <<<"$SPARKLE_ED_PRIVATE_KEY"

# generate_appcast only warns when the key doesn't match the app's SUPublicEDKey,
# and then leaves the item unsigned.
SIGNATURE="$(xmllint --xpath "string(//enclosure[@url='${DOWNLOAD_PREFIX}${DMG_NAME}']/@*[local-name()='edSignature'])" \
    "${FEED_DIR}/appcast.xml")" || fail "${FEED_DIR}/appcast.xml has no item for ${DOWNLOAD_PREFIX}${DMG_NAME}"
[[ -n "$SIGNATURE" ]] ||
    fail "the appcast item for ${DMG_NAME} is unsigned; SPARKLE_ED_PRIVATE_KEY likely doesn't match SUPublicEDKey"
"${SPARKLE_BIN}/sign_update" --verify "${FEED_DIR}/${DMG_NAME}" "$SIGNATURE" --ed-key-file - \
    <<<"$SPARKLE_ED_PRIVATE_KEY" || fail "the appcast's signature for ${DMG_NAME} doesn't verify"

cat "${FEED_DIR}/appcast.xml"
echo "==> Wrote ${FEED_DIR}/appcast.xml"
