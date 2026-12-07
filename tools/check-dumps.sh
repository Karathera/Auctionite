#!/usr/bin/env bash
# Lists every Blizzard API, template, event and global string the addon uses, then shows per client
# whether the extracted dumps define it (Y) or not (-). Run tools/extract-dumps.sh extract first.
# WARN: engine functions (CreateFrame, IsInGroup, ...) and GlobalStrings (ACCEPT, TIME_LEFT_*) are not in the
# dumps, so they show - everywhere. Verify those in game.
#
# Usage: tools/check-dumps.sh [--only-gaps]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
shopt -s globstar
LUA=(Auctionite*/**/*.lua)
XML=(Auctionite*/Frames/*.xml)
symbols="$(mktemp)"
trap 'rm -f "$symbols"' EXIT

{
    # C_AuctionHouse is reached through AH.lua's call("Name", ...), so namespaced grep would miss it.
    grep -ohE 'call\("[A-Za-z]+"' AuctioniteAuctions/AH.lua | sed -E 's/call\("(.*)"/C_AuctionHouse.\1/'
    grep -ohE '\bC_[A-Za-z]+\.[A-Za-z_]+' "${LUA[@]}"
    grep -ohE '\bEnum\.[A-Za-z]+(\.[A-Za-z]+)?' "${LUA[@]}"
    # WARN: ALL_CAPS strings include anchor points and colours; only names that look like events are kept.
    grep -ohE '"[A-Z][A-Z0-9]+(_[A-Z0-9]+)+"' "${LUA[@]}" | tr -d '"' \
        | grep -vE '^(TOP|BOTTOM|ANCHOR|AUCTIONITE|TIME_LEFT|AUCTION_DURATION)' | sed 's/^/EVENT:/'
    grep -ohE '"TIME_LEFT_[A-Z_]+"' "${LUA[@]}" | tr -d '"'
    # WARN: AH.lua builds "AUCTION_DURATION_" .. ONE/TWO/THREE at runtime, so grep cannot see these names.
    printf '%s\n' AUCTION_DURATION_ONE AUCTION_DURATION_TWO AUCTION_DURATION_THREE
    # Globals read by the Lua code, from the compiler listing (catches everything not in a local).
    builtins='C_[A-Za-z]+|Enum|Auctionite|_G|assert|error|ipairs|pairs|pcall|print|select|setmetatable'
    builtins+='|string|table|math|tonumber|tostring|type|unpack|next'
    for f in "${LUA[@]}"; do luac5.1 -p -l "$f"; done \
        | grep -oE 'GETGLOBAL.*; [A-Za-z_0-9]+' | awk '{print $NF}' | grep -vxE "$builtins"
    grep -ohE 'inherits="[^"]+"' "${XML[@]}" | sed -E 's/inherits="(.*)"/\1/' \
        | tr ',' '\n' | tr -d ' ' | grep -v '^Auctionite'
    types='DropdownButton|ItemButton|EventFrame'
    grep -ohE "<($types)\b|CreateFrame\(\"($types)\"" "${XML[@]}" "${LUA[@]}" | grep -oE "$types"
} | grep -v '^$' | sort -u > "$symbols"

if [[ "${1:-}" == "--only-gaps" ]]; then
    python3 -I tools/check_dumps.py tools/dumps "$symbols" | awk 'NR == 1 || / -/'
else
    python3 -I tools/check_dumps.py tools/dumps "$symbols"
fi
