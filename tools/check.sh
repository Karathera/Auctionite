#!/usr/bin/env bash
# Runs every check a commit needs and prints one line per check; the output of a failing check follows its line.
#
# Usage: tools/check.sh [--zip] [--mutate REF]
#   (none)        the Lua test suites, the Python tests of tools/, tools/check-luals.sh, tools/gen_docs.py generate
#                 and check
#   --zip         also builds the zip with tools/build-zip.sh (after the checks, only when they pass)
#   --mutate REF  also runs tools/mutate.py on the addon lines changed against REF (slow; prints survivors)
# Exit 0 when every check passes, 1 otherwise.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

zip=0
mutate_ref=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --zip) zip=1 ;;
        --mutate) mutate_ref="${2:?--mutate needs a REF}"; shift ;;
        *) echo "usage: tools/check.sh [--zip] [--mutate REF]" >&2; exit 2 ;;
    esac
    shift
done

failed=0
out="$(mktemp)"
trap 'rm -f "$out"' EXIT

# report NAME SUMMARY STATUS: one line; the captured output too when STATUS is not 0
report() {
    if [[ "$3" -eq 0 ]]; then
        printf 'ok    %-8s %s\n' "$1" "$2"
    else
        printf 'FAIL  %-8s %s\n' "$1" "$2"
        sed 's/^/      /' "$out"
        failed=1
    fi
}

passed=0
total=0
broken=()
for suite in tests/test_*.lua; do
    total=$((total + 1))
    if lua5.1 "$suite" >"$out" 2>&1; then
        passed=$((passed + 1))
    else
        broken+=("$suite")
        report suite "$suite" 1
    fi
done
: >"$out"
report suites "$passed/$total passed" "${#broken[@]}"

py_passed=0
py_total=0
py_broken=0
for suite in tests/test_*.py; do
    py_total=$((py_total + 1))
    if python3 "$suite" >"$out" 2>&1; then
        py_passed=$((py_passed + 1))
    else
        py_broken=$((py_broken + 1))
        report pytest "$suite" 1
    fi
done
: >"$out"
report pytests "$py_passed/$py_total passed" "$py_broken"

tools/check-luals.sh >"$out" 2>&1
status=$?
report luals "$(tail -n 1 "$out")" "$status"

if python3 tools/gen_docs.py generate >"$out" 2>&1; then
    python3 tools/gen_docs.py check >"$out" 2>&1
    status=$?
else
    status=1
fi
report docs "$(tail -n 1 "$out")" "$status"

if [[ -n "$mutate_ref" ]]; then
    python3 tools/mutate.py --ref "$mutate_ref" >"$out" 2>&1
    status=$?
    report mutate "$(tail -n 1 "$out")" "$status"
fi

if [[ "$zip" -eq 1 && "$failed" -eq 0 ]]; then
    tools/build-zip.sh >"$out" 2>&1
    status=$?
    report zip "$(tail -n 1 "$out" | sed 's/ (.*//')" "$status"
fi

exit "$failed"
