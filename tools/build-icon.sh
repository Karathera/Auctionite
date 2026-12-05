#!/usr/bin/env bash
# Renders docs/images/icon.svg to Auctionite/Icon.tga, the toc IconTexture, and one variant per module with its
# symbol from docs/images/symbols.svg in the bottom right quarter (<Module>/Icon.tga). WoW loads only power-of-two
# TGA sizes, so each icon is 64x64, 32-bit with alpha for the rounded corners, uncompressed. Auctionite/Icon.png is
# the full 256x256 render of the core icon, lossless, for use outside the game.
# Needs rsvg-convert (librsvg) and ImageMagick 7.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
icon="$ROOT/docs/images/icon.svg"
symbols="$ROOT/docs/images/symbols.svg"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Composite at full size, then shrink once, so symbol and base share one resampling.
to_tga() { magick "$1" -resize 64x64 -type TrueColorAlpha -compress none "$2"; echo "built $2"; }

rsvg-convert -w 256 -h 256 "$icon" -o "$tmp/base.png"
to_tga "$tmp/base.png" "$ROOT/Auctionite/Icon.tga"
magick "$tmp/base.png" -define png:color-type=6 -define png:bit-depth=8 -strip "$ROOT/Auctionite/Icon.png"
echo "built $ROOT/Auctionite/Icon.png"

# Every module folder (Auctionite<Name>/ with a toc of the same name) needs a symbol with id <name> in symbols.svg.
for dir in "$ROOT"/Auctionite?*/; do
    name="$(basename "$dir")"
    [[ -f "$dir/$name.toc" ]] || continue
    module="${name#Auctionite}"
    id="${module,,}"
    grep -q "id=\"$id\"" "$symbols" || { echo "no #$id in $symbols" >&2; exit 1; }
    sed "s/#SYMBOL/#$id/" "$symbols" | rsvg-convert -w 256 -h 256 -o "$tmp/$id.png"
    magick "$tmp/base.png" "$tmp/$id.png" -composite "$tmp/$id-icon.png"
    to_tga "$tmp/$id-icon.png" "$ROOT/Auctionite$module/Icon.tga"
done
