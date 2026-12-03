#!/usr/bin/env bash
# bump_tap_cask.sh — set `version` and `sha256` in the Homebrew cask to a published release.
#
# The release workflow runs this against Casks/clusage-menubar.rb in
# mlg87/homebrew-tap once the GitHub release clusage-menubar-v<version> is public,
# then commits the cask to the tap.
#
# Usage: ./bump_tap_cask.sh <cask file> <version>

set -euo pipefail

APP_NAME="ClusageMenubar"
RELEASES="https://github.com/mlg87/lcj/releases"

fail() {
    echo "ERROR: $*" >&2
    exit 1
}

[[ $# -eq 2 ]] || fail "usage: $0 <cask file> <version>"
CASK="$1"
VERSION="$2"
[[ -f "$CASK" ]] || fail "${CASK} doesn't exist"
# The cask builds its url from the version, so it must not contain characters that
# would need escaping there or in sed.
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)+$ ]] || fail "${VERSION} isn't a version like 1.2.3"

# The hash of the DMG at the cask's url rather than of the build's copy, so it is
# what `brew install` downloads.
URL="${RELEASES}/download/clusage-menubar-v${VERSION}/${APP_NAME}-${VERSION}.dmg"
DMG="$(mktemp)"
trap 'rm -f "$DMG"' EXIT
echo "==> Downloading ${URL}"
curl -fsSL --retry 3 -o "$DMG" "$URL" || fail "couldn't download ${URL}"
SHA256="$(shasum -a 256 "$DMG" | cut -d ' ' -f 1)"

for STANZA in version sha256; do
    COUNT="$(grep -cE "^  ${STANZA} \"[^\"]*\"$" "$CASK" || true)"
    [[ "$COUNT" == 1 ]] || fail "${CASK} has ${COUNT} \`${STANZA} \"…\"\` lines, expected 1"
done

echo "==> Setting ${CASK} to ${VERSION}, sha256 ${SHA256}"
sed -E -i.bak \
    -e "s/^  version \"[^\"]*\"$/  version \"${VERSION}\"/" \
    -e "s/^  sha256 \"[^\"]*\"$/  sha256 \"${SHA256}\"/" \
    "$CASK"
rm -f "${CASK}.bak"
