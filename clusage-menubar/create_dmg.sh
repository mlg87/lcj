#!/usr/bin/env bash
# create_dmg.sh — create a distributable DMG from the built app bundle.
#
# Produces: ClusageMenubar-<VERSION>.dmg
# Optional env vars:
#   SKIP_DMG_LAYOUT    — set to any value to skip the Finder AppleScript icon-layout
#                        step (used on headless CI where no Finder session exists).
#   CODESIGN_IDENTITY  — signs the finished DMG when set to a real identity
#                        (default: ad-hoc "-", DMG left unsigned).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

APP_NAME="ClusageMenubar"
VERSION="$(cat version.txt)"
APP_BUNDLE="build/${APP_NAME}.app"
DMG_NAME="${APP_NAME}-${VERSION}.dmg"
TEMP_DIR="dmg_temp"

if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "ERROR: App bundle not found at $APP_BUNDLE — run ./build.sh first" >&2
    exit 1
fi

echo "==> Creating DMG: ${DMG_NAME}"

rm -rf "$TEMP_DIR"
mkdir -p "$TEMP_DIR"
# ditto, not cp -r: macOS cp -r may follow symlinks, which would flatten
# Sparkle.framework/Versions/Current and break the framework's signature.
ditto "$APP_BUNDLE" "${TEMP_DIR}/${APP_NAME}.app"
ln -s /Applications "$TEMP_DIR/Applications"

# Remove extended attributes (can corrupt the DMG)
xattr -cr "$TEMP_DIR" 2>/dev/null || true

# Create a writable UDRW image first (needed for icon layout)
hdiutil create \
    -srcfolder "$TEMP_DIR" \
    -format UDRW \
    -volname "${APP_NAME}" \
    -o "${DMG_NAME%.dmg}_rw.dmg" \
    -quiet

# Mount for icon layout via AppleScript
MOUNT_POINT="$(hdiutil attach "${DMG_NAME%.dmg}_rw.dmg" -readwrite -noverify -noautoopen | grep '/Volumes/' | awk '{print $NF}')"

# AppleScript layout: set icon size + window bounds (tolerate failure — cosmetic only)
# WHY guard: on headless CI runners there is no Finder session; osascript hangs or
# errors. Set SKIP_DMG_LAYOUT=1 to skip this cosmetic step entirely.
if [[ -z "${SKIP_DMG_LAYOUT:-}" ]]; then
osascript <<APPLESCRIPT || echo "  (AppleScript icon layout skipped)"
tell application "Finder"
    tell disk "${APP_NAME}"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {400, 100, 900, 400}
        set theViewOptions to the icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 80
        set position of item "${APP_NAME}.app" of container window to {130, 150}
        set position of item "Applications" of container window to {370, 150}
        close
        open
        update without registering applications
        delay 2
    end tell
end tell
APPLESCRIPT
else
    echo "  (SKIP_DMG_LAYOUT set — skipping Finder icon layout)"
fi

# Sync and detach
sync
hdiutil detach "$MOUNT_POINT" -quiet

# Convert to compressed read-only UDZO
hdiutil convert "${DMG_NAME%.dmg}_rw.dmg" \
    -format UDZO \
    -imagekey zlib-level=9 \
    -o "$DMG_NAME" \
    -quiet

rm -f "${DMG_NAME%.dmg}_rw.dmg"
rm -rf "$TEMP_DIR"

# Sign the image itself when a real identity is supplied, so Gatekeeper attributes
# the download to the developer and notarize.sh can staple a ticket to it.
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
if [[ "$CODESIGN_IDENTITY" != "-" ]]; then
    codesign --sign "$CODESIGN_IDENTITY" --timestamp "$DMG_NAME"
fi

echo ""
if [[ "$CODESIGN_IDENTITY" != "-" ]]; then
    echo "==> Created: ${DMG_NAME} (signed by ${CODESIGN_IDENTITY}; run ./notarize.sh next)"
else
    echo "==> Created: ${DMG_NAME} (ad-hoc signed, not notarized)"
    echo "    Browser-downloaded DMGs hit Gatekeeper (quarantine xattr)."
    echo "    Prefer install.sh — curl/tar downloads carry no quarantine."
fi
