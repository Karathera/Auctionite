#!/usr/bin/env bash
# Renders docs/images/icon.svg to Auctionite/Icon.tga, the toc IconTexture. WoW loads only power-of-two
# TGA sizes, so the icon is 64x64, 32-bit with alpha for the rounded corners, uncompressed.
# Needs rsvg-convert (librsvg) and ImageMagick 7.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
src="$ROOT/docs/images/icon.svg"
out="$ROOT/Auctionite/Icon.tga"

rsvg-convert -w 256 -h 256 "$src" | magick - -resize 64x64 -type TrueColorAlpha -compress none "$out"
echo "built $out"
