#!/usr/bin/env bash
# build.sh — assemble ClusageMenubar.app from SPM release builds.
#
# WHY two single-arch builds + lipo instead of one multi-arch build:
# `swift build --arch arm64 --arch x86_64` requires xcbuild / full Xcode;
# it fails under Command Line Tools only (CLT). The two-invocation+lipo
# approach works with CLT alone and produces an identical universal binary.
#
# Optional env vars:
#   CODESIGN_IDENTITY  — code signing identity (default: ad-hoc "-")
#   ARCHS              — space-separated arch list (default: "arm64 x86_64")
#                        Set to "arm64" on CLT machines where x86_64 build fails.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

VERSION="$(cat version.txt)"
APP_NAME="ClusageMenubar"
APP_DIR="build/${APP_NAME}.app"
CONTENTS="${APP_DIR}/Contents"
MACOS="${CONTENTS}/MacOS"
RESOURCES="${CONTENTS}/Resources"
FRAMEWORKS="${CONTENTS}/Frameworks"
ARCHS="${ARCHS:-arm64 x86_64}"

CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"

echo "==> Building Clusage v${VERSION}"

# -- Icon --
if [[ ! -f "${APP_NAME}.icns" ]]; then
    echo "--> Generating icon …"
    ./make_icon.sh
fi

# -- Compile each arch --
# WHY --show-bin-path plus a copy per arch: the output directory depends on
# the toolchain. Older SwiftPM wrote .build/<arch>-apple-macosx/release; the
# newer build system writes .build/out/Products/Release for every arch, so the
# old hardcoded path silently packaged whatever stale binary an earlier
# toolchain had left there. A shared directory also means each arch build
# overwrites the previous one, so every binary is copied out before the next.
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT
BINARY_PATHS=()
for ARCH in $ARCHS; do
    echo "--> swift build -c release --arch ${ARCH}"
    swift build -c release --arch "$ARCH" 2>&1
    BIN_DIR="$(swift build -c release --arch "$ARCH" --show-bin-path)"
    cp "${BIN_DIR}/${APP_NAME}" "${STAGE_DIR}/${APP_NAME}-${ARCH}"
    # No pipe into grep -q here: under pipefail, grep exiting early can fail
    # the check with SIGPIPE even when the arch matches.
    SLICE_ARCHS="$(lipo -archs "${STAGE_DIR}/${APP_NAME}-${ARCH}")"
    if [[ " ${SLICE_ARCHS} " != *" ${ARCH} "* ]]; then
        echo "ERROR: ${BIN_DIR}/${APP_NAME} is ${SLICE_ARCHS}, not ${ARCH}" >&2
        exit 1
    fi
    BINARY_PATHS+=("${STAGE_DIR}/${APP_NAME}-${ARCH}")
done

# -- Assemble app bundle --
echo "--> Assembling ${APP_DIR}"
rm -rf "$APP_DIR"
mkdir -p "$MACOS" "$RESOURCES" "$FRAMEWORKS"

# Produce universal binary (or copy single-arch if only one arch built)
if [[ ${#BINARY_PATHS[@]} -eq 1 ]]; then
    cp "${BINARY_PATHS[0]}" "${MACOS}/${APP_NAME}"
else
    lipo -create "${BINARY_PATHS[@]}" -output "${MACOS}/${APP_NAME}"
fi

# Info.plist with version stamped in
cp Info.plist "${CONTENTS}/Info.plist"
/usr/libexec/PlistBuddy \
    -c "Set :CFBundleShortVersionString ${VERSION}" \
    -c "Set :CFBundleVersion ${VERSION}" \
    "${CONTENTS}/Info.plist"

# App type signature
printf 'APPL????' > "${CONTENTS}/PkgInfo"

# Icon
if [[ -f "${APP_NAME}.icns" ]]; then
    cp "${APP_NAME}.icns" "${RESOURCES}/${APP_NAME}.icns"
fi

# -- Embed Sparkle --
# From SwiftPM's extracted binary artifact rather than a build-products directory:
# its location is the same for every arch and build system, and the slice is universal.
SPARKLE_XCFRAMEWORK="$(find .build/artifacts -type d -name Sparkle.xcframework -print -quit 2>/dev/null)"
if [[ -z "$SPARKLE_XCFRAMEWORK" ]]; then
    echo "ERROR: Sparkle.xcframework not found under .build/artifacts" >&2
    exit 1
fi
# ditto keeps the framework's Versions/Current symlinks; a flattened framework cannot be signed.
ditto "${SPARKLE_XCFRAMEWORK}/macos-arm64_x86_64/Sparkle.framework" "${FRAMEWORKS}/Sparkle.framework"

# The binary must look for Sparkle inside the bundle (Package.swift adds this rpath).
# Without it the app dies in dyld at launch, which nothing later in a release notices.
# No pipe into grep -q: see the SIGPIPE note in the arch loop above.
LOAD_COMMANDS="$(otool -l "${MACOS}/${APP_NAME}")"
if [[ "$LOAD_COMMANDS" != *"@executable_path/../Frameworks"* ]]; then
    echo "ERROR: ${MACOS}/${APP_NAME} has no @executable_path/../Frameworks rpath" >&2
    exit 1
fi

chmod 755 "${MACOS}/${APP_NAME}"

# -- Remove signing detritus (reference's hard-won lesson) --
# Extended attributes and dot-files cause codesign to fail or produce an invalid
# bundle on subsequent re-runs, so we always clean before signing.
xattr -cr "$APP_DIR" 2>/dev/null || true
find "$APP_DIR" -name "._*" -delete 2>/dev/null || true
find "$APP_DIR" -name ".DS_Store" -delete 2>/dev/null || true

# -- Code sign, inside out --
# WHY not --deep: Sparkle's helpers need individual signatures (Downloader.xpc keeps
# its own entitlements), and the notary service checks every nested code object.
# Order and flags: https://sparkle-project.org/documentation/sandboxing/#code-signing
SIGN_FLAGS=(--force --sign "$CODESIGN_IDENTITY")
if [[ "$CODESIGN_IDENTITY" != "-" ]]; then
    # Hardened runtime and a secure timestamp are both required for notarization.
    # Ad-hoc builds skip the runtime: its library validation would refuse to load
    # an ad-hoc-signed framework.
    SIGN_FLAGS+=(--options runtime --timestamp)
fi
SPARKLE_VERSION_DIR="${FRAMEWORKS}/Sparkle.framework/Versions/B"
codesign "${SIGN_FLAGS[@]}" "${SPARKLE_VERSION_DIR}/XPCServices/Installer.xpc"
codesign "${SIGN_FLAGS[@]}" --preserve-metadata=entitlements "${SPARKLE_VERSION_DIR}/XPCServices/Downloader.xpc"
codesign "${SIGN_FLAGS[@]}" "${SPARKLE_VERSION_DIR}/Autoupdate"
codesign "${SIGN_FLAGS[@]}" "${SPARKLE_VERSION_DIR}/Updater.app"
codesign "${SIGN_FLAGS[@]}" "${FRAMEWORKS}/Sparkle.framework"
codesign "${SIGN_FLAGS[@]}" "$APP_DIR"

codesign --verify --deep --strict --verbose=2 "$APP_DIR" || {
    echo "ERROR: codesign verification failed" >&2
    exit 1
}

echo ""
echo "==> Built: ${APP_DIR}"
echo "    Version: ${VERSION}"
if [[ ${#BINARY_PATHS[@]} -gt 1 ]]; then
    echo "    Architectures: $(lipo -archs "${MACOS}/${APP_NAME}")"
fi
