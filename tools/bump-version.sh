#!/usr/bin/env bash
# Sets the Auctionite version in every addon toc (## Version) and in the test harness. Does not commit or tag.
#
# Usage: tools/bump-version.sh major|minor|bugfix ...
#        tools/bump-version.sh set X.Y.Z
#        tools/bump-version.sh status
#   major, minor, bugfix  raise that part by one and set the parts after it to 0; several can be given and are
#                         applied in that order, whatever order they are typed in (from 0.5.2: minor gives 0.6.0,
#                         minor bugfix gives 0.6.1); patch is the same as bugfix
#   set X.Y.Z             set the version to X.Y.Z
#   status                show the version in each file, read-only
#
# Refuses to change anything when the files disagree or a version is not X.Y.Z.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HARNESS="tests/harness.lua"

usage() {
    sed -n '4,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
    exit 2
}

tocs() {
    local toc
    for toc in "$ROOT"/Auctionite*/*.toc; do
        [[ -f "$toc" ]] && grep -q '^## Version:' "$toc" && echo "${toc#"$ROOT"/}"
    done
    return 0
}

version_of() {
    if [[ "$1" == "$HARNESS" ]]; then
        sed -nE 's/.*if f == "Version" then return "([^"]*)" end.*/\1/p' "$ROOT/$1" | head -n 1
    else
        sed -nE 's/^## Version:[[:space:]]*([^[:space:]]+).*/\1/p' "$ROOT/$1" | head -n 1
    fi
}

files() {
    tocs
    echo "$HARNESS"
}

status() {
    local file version versions=()
    while read -r file; do
        version="$(version_of "$file")"
        printf '%-48s %s\n' "$file" "${version:-(none)}"
        versions+=("${version:-(none)}")
    done < <(files)
    if [[ "$(printf '%s\n' "${versions[@]}" | sort -u | wc -l)" -ne 1 ]]; then
        echo "the files disagree" >&2
        return 1
    fi
}

# The one version every file holds; stops the script when they disagree or it is not X.Y.Z.
current() {
    local file version found=""
    while read -r file; do
        version="$(version_of "$file")"
        [[ -n "$version" ]] || { echo "no version in $file" >&2; exit 1; }
        if [[ -z "$found" ]]; then
            found="$version"
        elif [[ "$version" != "$found" ]]; then
            echo "the files disagree ($found, $version in $file); fix them first, see: $0 status" >&2
            exit 1
        fi
    done < <(files)
    [[ "$found" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version $found is not X.Y.Z" >&2; exit 1; }
    echo "$found"
}

# Replaces old with new in one file. Written through a temp file, since sed -i differs between GNU and BSD.
write_version() {
    local file="$1" old="$2" new="$3" tmp
    local pattern="${old//./\\.}"
    tmp="$(mktemp)"
    if [[ "$file" == "$HARNESS" ]]; then
        sed -E "s/(if f == \"Version\" then return \")$pattern(\" end)/\1$new\2/" "$ROOT/$file" > "$tmp"
    else
        sed -E "s/^(## Version:[[:space:]]*)$pattern([[:space:]]*)$/\1$new\2/" "$ROOT/$file" > "$tmp"
    fi
    cat "$tmp" > "$ROOT/$file"
    rm -f "$tmp"
    [[ "$(version_of "$file")" == "$new" ]] || { echo "could not write $new to $file" >&2; exit 1; }
    echo "$file: $old -> $new"
}

apply() {
    local old="$1" new="$2" file
    if [[ "$old" == "$new" ]]; then
        echo "already $new; nothing changed"
        return
    fi
    while read -r file; do write_version "$file" "$old" "$new"; done < <(files)
}

[[ $# -gt 0 ]] || usage

case "$1" in
    status)
        [[ $# -eq 1 ]] || usage
        status
        ;;
    set)
        [[ $# -eq 2 ]] || usage
        [[ "$2" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "not X.Y.Z: $2" >&2; exit 2; }
        # WARN: current runs in a subshell; assigned first, so set -e stops the script when it fails.
        old="$(current)"
        apply "$old" "$2"
        ;;
    major|minor|bugfix|patch)
        major=0 minor=0 bugfix=0
        for part in "$@"; do
            case "$part" in
                major) major=1 ;;
                minor) minor=1 ;;
                bugfix|patch) bugfix=1 ;;
                *) usage ;;
            esac
        done
        old="$(current)"
        IFS=. read -r x y z <<< "$old"
        if (( major )); then x=$((x + 1)); y=0; z=0; fi
        if (( minor )); then y=$((y + 1)); z=0; fi
        if (( bugfix )); then z=$((z + 1)); fi
        apply "$old" "$x.$y.$z"
        ;;
    *)
        usage
        ;;
esac
