#!/usr/bin/env bash
# Checks the LuaLS annotations of every addon file with lua-language-server (Lua 5.1). Blizzard types and the
# globals read through _G come from tools/luals/blizzard.lua.
# WARN: WoW globals are not checked (undefined-global is off): no WoW API annotations are installed.
# Warnings reviewed and kept are listed in tools/luals/accepted.txt; any other warning fails the check.
#
# Usage: tools/check-luals.sh [check|accept]
#   check    list the warnings; exit 1 when one is not accepted (default)
#   accept   write every current warning to tools/luals/accepted.txt
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mode="${1:-check}"
case "$mode" in
   check|accept) ;;
   *) echo "usage: tools/check-luals.sh [check|accept]" >&2; exit 2 ;;
esac
if ! command -v lua-language-server >/dev/null; then
   echo "lua-language-server not found (Arch: pacman -S lua-language-server)" >&2
   exit 2
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/luarc.json" <<JSON
{
  "runtime.version": "Lua 5.1",
  "workspace.library": ["$ROOT/tools/luals"],
  "workspace.ignoreDir": ["tools", "tests", "docs", ".git", ".idea"],
  "workspace.checkThirdParty": false,
  "diagnostics.disable": ["undefined-global", "lowercase-global"]
}
JSON

# WARN: --metapath is a temp folder: LuaLS writes its built-in library there, and an install owned by root cannot
# take it, which leaves string, table and the other built-in types undefined.
# WARN: lua-language-server exits non-zero when it finds problems; only a missing result file means it failed.
lua-language-server --check="$ROOT" --configpath="$tmp/luarc.json" --checklevel=Information \
   --logpath="$tmp/log" --metapath="$tmp/meta" --check_format=json --check_out_path="$tmp/check.json" \
   >"$tmp/out.txt" 2>&1 || true
if [[ ! -f "$tmp/check.json" ]]; then
   cat "$tmp/out.txt" >&2
   echo "lua-language-server wrote no results" >&2
   exit 2
fi
python3 -I "$ROOT/tools/check_luals.py" "$ROOT" "$tmp/check.json" "$ROOT/tools/luals/accepted.txt" "$mode"
