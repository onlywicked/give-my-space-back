#!/bin/bash
# Regenerates the app icon from Resources/AppIcon.svg:
#   Resources/AppIcon.icon  layered Icon Composer icon (bands, swath, eraser) for macOS 26
#   Resources/AppIcon.icns  flat icon for macOS 14 and 15
# Needs rsvg-convert (brew install librsvg). Run it after editing the SVG and commit all three.
set -euo pipefail
cd "$(dirname "$0")/.."
SVG=Resources/AppIcon.svg
ICON=Resources/AppIcon.icon
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# One layer per named group, on Icon Composer's full-bleed canvas: the tile's 824pt square
# becomes the whole 1024 canvas, and macOS draws the rounded shape, rim and shadow itself.
python3 -I - "$SVG" "$WORK" <<'EOF'
import re, sys
svg, work = sys.argv[1], sys.argv[2]
text = open(svg).read()
defs = re.search(r"<defs>.*?</defs>", text, re.S).group(0)
for name in ("bands", "swath", "eraser"):
    start = text.index(f'<g id="{name}">')
    depth, i = 0, start
    for m in re.finditer(r"<g[\s>]|</g>", text[start:]):
        depth += -1 if m.group(0) == "</g>" else 1
        if depth == 0:
            i = start + m.end()
            break
    open(f"{work}/{name}.svg", "w").write(
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="100 100 824 824">{defs}{text[start:i]}</svg>')
EOF

rm -rf "$ICON"
mkdir -p "$ICON/Assets"
for layer in bands swath eraser; do
  rsvg-convert -w 1024 -h 1024 "$WORK/$layer.svg" -o "$ICON/Assets/$layer.png"
done
cat > "$ICON/icon.json" <<'EOF'
{
  "fill" : "automatic",
  "groups" : [
    {
      "layers" : [ { "image-name" : "eraser.png", "name" : "eraser" } ],
      "shadow" : { "kind" : "neutral", "opacity" : 0.5 },
      "translucency" : { "enabled" : false, "value" : 0.5 }
    },
    {
      "layers" : [ { "image-name" : "swath.png", "name" : "swath" } ],
      "shadow" : { "kind" : "none", "opacity" : 0.5 },
      "translucency" : { "enabled" : false, "value" : 0.5 }
    },
    {
      "layers" : [ { "image-name" : "bands.png", "name" : "bands" } ],
      "shadow" : { "kind" : "none", "opacity" : 0.5 },
      "translucency" : { "enabled" : false, "value" : 0.5 }
    }
  ],
  "supported-platforms" : { "squares" : [ "macOS" ] }
}
EOF

SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"
for size in 16 32 128 256 512; do
  rsvg-convert -w "$size" -h "$size" "$SVG" -o "$SET/icon_${size}x${size}.png"
  rsvg-convert -w $((size * 2)) -h $((size * 2)) "$SVG" -o "$SET/icon_${size}x${size}@2x.png"
done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
echo "$ICON Resources/AppIcon.icns"
