#!/usr/bin/env bash
# Builds tools/Auctionite-<version>.zip: every addon folder (Auctionite*/ with a toc of the same name) at the top
# level, ready for Interface/AddOns. Version comes from Auctionite/Auctionite.toc. LICENSE ships as
# Auctionite/LICENSE.txt.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ADDONS=()
for dir in "$ROOT"/Auctionite*/; do
    name="$(basename "$dir")"
    if [[ -f "$dir/$name.toc" ]]; then ADDONS+=("$name"); fi
done
[[ -f "$ROOT/Auctionite/Auctionite.toc" ]] || { echo "no Auctionite/Auctionite.toc" >&2; exit 1; }

version="$(sed -nE 's/^## Version:[[:space:]]*([^[:space:]]+).*/\1/p' "$ROOT/Auctionite/Auctionite.toc")"
[[ -n "$version" ]] || { echo "no ## Version in Auctionite/Auctionite.toc" >&2; exit 1; }
out="$ROOT/tools/Auctionite-$version.zip"

rm -f "$out"
bsdtar -a -cf "$out" -C "$ROOT" -s ',^LICENSE$,Auctionite/LICENSE.txt,' "${ADDONS[@]}" LICENSE
echo "built $out ($(bsdtar -tf "$out" | grep -vc '/$') files): ${ADDONS[*]}"
