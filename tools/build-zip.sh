#!/usr/bin/env bash
# Builds archive/Auctionite-<version>-<build>.zip: every addon folder (Auctionite*/ with a toc of the same name) at
# the top level, ready for Interface/AddOns. Version comes from Auctionite/Auctionite.toc, build is the short hash
# of the commit, with -dirty when the shipped files have uncommitted changes. LICENSE ships as
# Auctionite/LICENSE.txt. archive/ is in the main checkout, also when this runs in a git worktree, so every zip
# lands in one folder.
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
build="$(git -C "$ROOT" rev-parse --short HEAD)"
MAIN_ROOT="$(cd "$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir)/.." && pwd)"
readonly ARCHIVE="$MAIN_ROOT/archive"
# WARN: a zip named after a commit must hold that commit's files.
if [[ -n "$(git -C "$ROOT" status --porcelain -- "${ADDONS[@]}" LICENSE)" ]]; then build="$build-dirty"; fi
out="$ARCHIVE/Auctionite-$version-$build.zip"

mkdir -p "$ARCHIVE"
rm -f "$out"
bsdtar -a -cf "$out" -C "$ROOT" -s ',^LICENSE$,Auctionite/LICENSE.txt,' "${ADDONS[@]}" LICENSE
echo "built $out ($(bsdtar -tf "$out" | grep -vc '/$') files): ${ADDONS[*]}"
