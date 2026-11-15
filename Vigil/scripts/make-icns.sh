#!/bin/sh
# Renders Resources/Icon/AppIcon.svg into Resources/AppIcon.icns (used on macOS 13–25,
# and as the fallback everywhere). bundle.sh copies it into the app.
#
#   sh scripts/make-icns.sh
#
# Quick Look renders the SVG; if your Mac's Quick Look adds a background, export
# AppIcon.svg to a 1024×1024 PNG from any editor, save it as build/icon/AppIcon-1024.png
# and run the script again: it uses that file when present.
set -eu
cd "$(dirname "$0")/.."

OUT=build/icon
SET="$OUT/AppIcon.iconset"
mkdir -p "$SET"

if [ ! -f "$OUT/AppIcon-1024.png" ]; then
    qlmanage -t -s 1024 -o "$OUT" Resources/Icon/AppIcon.svg >/dev/null 2>&1
    mv "$OUT/AppIcon.svg.png" "$OUT/AppIcon-1024.png"
fi

for s in 16 32 128 256 512; do
    sips -z $s $s "$OUT/AppIcon-1024.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d "$OUT/AppIcon-1024.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done

iconutil -c icns "$SET" -o Resources/AppIcon.icns
echo "Wrote Resources/AppIcon.icns"
