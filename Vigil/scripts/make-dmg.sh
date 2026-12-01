#!/bin/sh
# Drag-to-Applications DMG for downloads. Run after scripts/bundle.sh.
set -eu
cd "$(dirname "$0")/.."

APP="build/Vigil.app"
OUT="${1:-build/Vigil.dmg}"
STAGE="build/dmg-stage"

[ -d "$APP" ] || { echo "Missing $APP — run scripts/bundle.sh first" >&2; exit 1; }
chmod 755 "$APP/Contents/MacOS/Vigil" "$APP/Contents/MacOS/VigilHelper"
codesign --verify --deep --strict "$APP"

rm -rf "$STAGE" build/Vigil.sparseimage
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Vigil.app"
ln -s /Applications "$STAGE/Applications"

hdiutil create -volname "Vigil" -srcfolder "$STAGE" -ov -format UDZO -imagekey zlib-level=9 "$OUT"
rm -rf "$STAGE"

SIGN_ID="${SIGN_ID:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
if [ -n "$SIGN_ID" ] && [ "$SIGN_ID" != "-" ]; then
	codesign --force --sign "$SIGN_ID" --timestamp "$OUT"
fi
if [ -n "$NOTARY_PROFILE" ]; then
	xcrun notarytool submit "$OUT" --keychain-profile "$NOTARY_PROFILE" --wait
	xcrun stapler staple "$OUT"
fi

echo "Wrote $OUT"