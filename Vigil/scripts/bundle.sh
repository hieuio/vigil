#!/bin/sh
# Builds a signed, optionally notarized Vigil.app with the privileged helper inside.
#
#   scripts/bundle.sh                       # ad-hoc signed, for local testing
#   SIGN_ID="Developer ID Application: You (TEAMID)" scripts/bundle.sh
#   SIGN_ID="Developer ID Application: Hieu Nguyen (6D7CNSVVNP)" NOTARY_PROFILE=TidyMac-Notary scripts/bundle.sh
#   sh scripts/make-dmg.sh build/Vigil.dmg   # same env signs + notarizes the DMG
#
# NOTARY_PROFILE is a Keychain profile from: xcrun notarytool store-credentials <name> ...
set -eu
cd "$(dirname "$0")/.."

SIGN_ID="${SIGN_ID:--}"
APP="build/Vigil.app"

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Library/LaunchDaemons" "$APP/Contents/Resources"
cp "$BIN/Vigil" "$APP/Contents/MacOS/Vigil"
cp "$BIN/VigilHelper" "$APP/Contents/MacOS/VigilHelper"
chmod 755 "$APP/Contents/MacOS/Vigil" "$APP/Contents/MacOS/VigilHelper"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/com.hieu4km.vigil.helper.plist "$APP/Contents/Library/LaunchDaemons/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/" || true

# Liquid Glass icon for macOS 26+ (needs Xcode 26). Older macOS keeps using AppIcon.icns.
if [ -d Resources/AppIcon.icon ] && xcrun --find actool >/dev/null 2>&1; then
    xcrun actool Resources/AppIcon.icon --compile "$APP/Contents/Resources" \
        --app-icon AppIcon --platform macosx --minimum-deployment-target 13.0 \
        --output-partial-info-plist build/icon-partial.plist >/dev/null \
        || echo "actool couldn't compile AppIcon.icon; using AppIcon.icns only"
fi

# Helper first, then the app (inside-out signing). Hardened runtime is required for notarization.
codesign --force --options runtime --timestamp -s "$SIGN_ID" \
    -i com.hieu4km.vigil.helper "$APP/Contents/MacOS/VigilHelper"
codesign --force --options runtime --timestamp -s "$SIGN_ID" \
    --entitlements Resources/Vigil.entitlements "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"

if [ -n "${NOTARY_PROFILE:-}" ]; then
    ditto -c -k --keepParent "$APP" build/Vigil.zip
    xcrun notarytool submit build/Vigil.zip --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    rm build/Vigil.zip
    ditto -c -k --keepParent "$APP" build/Vigil.zip
    echo "Notarized and stapled. Upload build/Vigil.zip and make the feed with: swift scripts/SignTool.swift sign-update ..."
fi
