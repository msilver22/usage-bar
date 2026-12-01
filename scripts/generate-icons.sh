#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v rsvg-convert >/dev/null 2>&1; then
    echo "Error: rsvg-convert is required to regenerate icons (brew install librsvg)." >&2
    exit 1
fi

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

iconset="$tmp_dir/AppIcon.iconset"
mkdir -p "$iconset"

# Render all standard macOS iconset resolutions directly from the master vector SVG.
for size in 16 32 128 256 512; do
    rsvg-convert -w "$size" -h "$size" assets/AppIcon.svg -o "$iconset/icon_${size}x${size}.png"
    retina=$((size * 2))
    rsvg-convert -w "$retina" -h "$retina" assets/AppIcon.svg -o "$iconset/icon_${size}x${size}@2x.png"
done

iconutil -c icns "$iconset" -o scripts/AppIcon.icns

# Render a tight-cropped 256x256 PNG (no outer macOS margin or drop shadow) for the 26x26 panel header.
tight_svg="$tmp_dir/AppIconTight.svg"
python3 - <<'PY' assets/AppIcon.svg "$tight_svg"
import re, sys
src, dst = sys.argv[1], sys.argv[2]
svg = open(src, "r", encoding="utf-8").read()
svg = svg.replace('viewBox="0 0 1024 1024"', 'viewBox="100 100 824 824"')
svg = re.sub(r'<g id="macos-shadow"[\s\S]*?</g>', '', svg, count=1)
open(dst, "w", encoding="utf-8").write(svg)
PY
rsvg-convert -w 256 -h 256 "$tight_svg" -o Sources/UsageBar/Resources/AppIcon.png

# Render crisp @1x (18x18) and @2x (36x36) transparent RGBA PNG templates for the macOS menu bar.
rm -f Sources/UsageBar/Resources/MenuBarIcon.pdf
rsvg-convert -w 18 -h 18 assets/MenuBarIcon.svg -o Sources/UsageBar/Resources/MenuBarIcon.png
rsvg-convert -w 36 -h 36 assets/MenuBarIcon.svg -o Sources/UsageBar/Resources/MenuBarIcon@2x.png

echo "Generated:"
echo "  - scripts/AppIcon.icns"
echo "  - Sources/UsageBar/Resources/AppIcon.png"
echo "  - Sources/UsageBar/Resources/MenuBarIcon.png (+ @2x)"
