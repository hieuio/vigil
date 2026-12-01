#!/bin/sh
# Branded drag-to-Applications DMG. Run after scripts/bundle.sh.
set -eu
cd "$(dirname "$0")/.."

APP="build/Vigil.app"
OUT="${1:-build/Vigil.dmg}"
DMG_RES="Resources/dmg"

command -v create-dmg >/dev/null 2>&1 || {
	echo "Install create-dmg: brew install create-dmg" >&2
	exit 2
}

[ -d "$APP" ] || { echo "Missing $APP — run scripts/bundle.sh first" >&2; exit 1; }
chmod 755 "$APP/Contents/MacOS/Vigil" "$APP/Contents/MacOS/VigilHelper"
codesign --verify --deep --strict "$APP"

# Finder window size in points. background.svg is drawn at 2x this size.
WIN_W=640
WIN_H=400

# Render a 1x + 2x pair and merge them into one HiDPI TIFF. A single
# 2x PNG would be shown at 1:1 and Finder would crop it to the top-left quarter.
render() { # $1 width, $2 height, $3 output
	if command -v rsvg-convert >/dev/null 2>&1; then
		rsvg-convert -w "$1" -h "$2" "$DMG_RES/background.svg" -o "$3"
	elif command -v magick >/dev/null 2>&1; then
		magick -background none -density 192 "$DMG_RES/background.svg" -resize "${1}x${2}!" "$3"
	else
		echo "Need rsvg-convert (brew install librsvg) or ImageMagick to render the DMG background" >&2
		exit 2
	fi
}
BG="$DMG_RES/background.tiff"
if [ ! -f "$BG" ] || [ "$DMG_RES/background.svg" -nt "$BG" ]; then
	render "$WIN_W" "$WIN_H" "$DMG_RES/background.png"
	render $((WIN_W * 2)) $((WIN_H * 2)) "$DMG_RES/background@2x.png"
	tiffutil -cathidpicheck "$DMG_RES/background.png" "$DMG_RES/background@2x.png" -out "$BG"
fi

VOLICON="Resources/AppIcon.icns"
[ -f "$VOLICON" ] || VOLICON=""

rm -f "$OUT"
# An already-mounted "Vigil" volume makes create-dmg lay out the wrong window.
[ -d /Volumes/Vigil ] && hdiutil detach /Volumes/Vigil -quiet || true

STAGE="build/dmg-stage"
rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Vigil.app"

# Standard layout: just the app and an Applications shortcut.
# Icon centres must match background.svg (drawn at 2x these numbers).
set -- create-dmg \
	--volname "Vigil" \
	--background "$BG" \
	--window-pos 200 120 \
	--window-size "$WIN_W" "$WIN_H" \
	--icon-size 128 \
	--text-size 13 \
	--icon "Vigil.app" 160 190 \
	--hide-extension "Vigil.app" \
	--app-drop-link 480 190 \
	--no-internet-enable \
	--bless

[ -n "$VOLICON" ] && set -- "$@" --volicon "$VOLICON"

set -- "$@" "$OUT" "$STAGE"
"$@"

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