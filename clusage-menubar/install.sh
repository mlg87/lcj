#!/usr/bin/env bash
# install.sh — install ClusageMenubar from the latest release, no browser needed.
#
# WHY this exists: a one-line install and reinstall. Releases are Developer ID
# signed and notarized, so Gatekeeper accepts the app either way; curl and tar
# also set no com.apple.quarantine xattr, so the first launch shows no
# "downloaded from the internet" prompt. Builds before 0.11.0 have no in-app
# updater, and this script is how they reach one.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/mlg87/lcj/main/clusage-menubar/install.sh | bash
#
# Optional env vars:
#   CLUSAGE_TARBALL — path to a local ClusageMenubar-*.tar.gz; skips the
#                     download (used to test this script against a local build).

set -euo pipefail

APP_NAME="ClusageMenubar"
REPO="mlg87/lcj"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

if [[ -n "${CLUSAGE_TARBALL:-}" ]]; then
    TARBALL="$CLUSAGE_TARBALL"
else
    # version.txt on main is maintained by release-please and always equals the
    # latest released version — no JSON parsing (macOS 13/14 ship no jq).
    VERSION="$(curl -fsSL "https://raw.githubusercontent.com/${REPO}/main/clusage-menubar/version.txt" | tr -d '[:space:]')"
    TARBALL="${TMP_DIR}/${APP_NAME}.tar.gz"
    URL="https://github.com/${REPO}/releases/download/clusage-menubar-v${VERSION}/${APP_NAME}-${VERSION}.tar.gz"
    echo "==> Downloading ${APP_NAME} v${VERSION} …"
    # Race window: right after a release-PR merge, version.txt is bumped before
    # the tarball finishes uploading — fail loudly rather than half-install.
    curl -fsSL -o "$TARBALL" "$URL" || {
        echo "ERROR: download failed: $URL" >&2
        echo "The release may still be building — check https://github.com/${REPO}/releases" >&2
        exit 1
    }
fi

# /Applications is admin-group writable; fall back for standard (non-admin) users.
DEST="/Applications"
if [[ ! -w "$DEST" ]]; then
    DEST="${HOME}/Applications"
    mkdir -p "$DEST"
fi

tar -xzf "$TARBALL" -C "$TMP_DIR" "${APP_NAME}.app"

# Quit any running instance so the replaced bundle relaunches cleanly.
pkill -x "$APP_NAME" 2>/dev/null || true

rm -rf "${DEST:?}/${APP_NAME}.app"
mv "${TMP_DIR}/${APP_NAME}.app" "${DEST}/"

# Defensive only — curl/tar never set quarantine; harmless if absent.
xattr -dr com.apple.quarantine "${DEST}/${APP_NAME}.app" 2>/dev/null || true

open "${DEST}/${APP_NAME}.app"
echo "==> Installed ${DEST}/${APP_NAME}.app and launched it."
echo "    First run: use 'Set Session Cookie…' in the menu bar dropdown."
