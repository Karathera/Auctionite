#!/usr/bin/env bash
# Extracts tools/BlizzardInterfaceCode_<client>_<version>_<build>.zip to tools/dumps/<client>/Interface/...
# The IDE indexes one client from there as a Lua library; check-dumps.sh reads all of them.
#
# Usage: tools/extract-dumps.sh extract|clean|status
#   extract  unpack every dump zip; skips a client whose zip has not changed
#   clean    delete tools/dumps/<client> folders this script created
#   status   list zips and extracted clients, read-only
set -euo pipefail

TOOLS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="$TOOLS/dumps"
STAMP=".extracted-from"  # marks folders this script owns; clean deletes only those

client_of() { basename "$1" .zip | sed -E 's/^BlizzardInterfaceCode_//; s/_[0-9].*$//'; }
zips() { find "$TOOLS" -maxdepth 1 -name 'BlizzardInterfaceCode_*.zip' | sort; }

extract() {
    local found=0
    while IFS= read -r zip; do
        found=1
        local client dir sum
        client="$(client_of "$zip")"
        dir="$OUT/$client"
        sum="$(basename "$zip") $(md5sum "$zip" | cut -d' ' -f1)"
        if [[ -f "$dir/$STAMP" && "$(cat "$dir/$STAMP")" == "$sum" ]]; then
            echo "unchanged  $client"
            continue
        fi
        if [[ -e "$dir" && ! -f "$dir/$STAMP" ]]; then
            echo "skipped    $client: $dir exists and was not made by this script" >&2
            continue
        fi
        rm -rf "$dir"
        mkdir -p "$dir"
        # WARN: the zips have one top folder, BlizzardInterfaceCode/; strip it so every client has the same layout.
        bsdtar -xf "$zip" -C "$dir" --strip-components 1
        echo "$sum" > "$dir/$STAMP"
        echo "extracted  $client  ($(find "$dir" -type f | wc -l) files)"
    done < <(zips)
    [[ $found == 1 ]] || echo "no BlizzardInterfaceCode_*.zip in $TOOLS"
}

clean() {
    [[ -d "$OUT" ]] || { echo "nothing to clean"; return; }
    for dir in "$OUT"/*/; do
        dir="${dir%/}"
        if [[ -f "$dir/$STAMP" ]]; then
            rm -rf "$dir"
            echo "removed    $(basename "$dir")"
        fi
    done
    rmdir "$OUT" 2>/dev/null || true
}

status() {
    echo "zips:"
    zips | while IFS= read -r zip; do echo "  $(client_of "$zip")  $(basename "$zip")"; done
    echo "extracted:"
    [[ -d "$OUT" ]] || { echo "  none"; return; }
    for dir in "$OUT"/*/; do
        dir="${dir%/}"
        [[ -f "$dir/$STAMP" ]] && echo "  $(basename "$dir")  from $(cut -d' ' -f1 "$dir/$STAMP")"
    done
}

case "${1:-}" in
    extract) extract ;;
    clean) clean ;;
    status) status ;;
    *) echo "usage: $0 extract|clean|status" >&2; exit 2 ;;
esac
