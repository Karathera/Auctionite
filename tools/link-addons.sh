#!/usr/bin/env bash
# Links every Auctionite* addon folder of this repo into Interface/AddOns of every installed WoW version
# (_retail_, _classic_, _classic_era_, ...), so the game runs the working copy.
#
# Usage: tools/link-addons.sh add|remove|status
#   add     create missing links, replace links that point elsewhere, skip links that are already right
#   remove  delete links that point into this repo; anything else is left alone
#   status  show each link per WoW version, and every Auctionite* entry this repo has no addon for (a removed
#           module, a link into an old copy) as stale; read-only

# World of Warcraft folder, the one that holds _retail_, _classic_, ... Leave empty to be asked.
WOW_DIR=""

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

ask_wow_dir() {
    if [[ -z "$WOW_DIR" ]]; then
        read -rp "World of Warcraft folder: " WOW_DIR
    fi
    WOW_DIR="${WOW_DIR/#\~/$HOME}"
    WOW_DIR="${WOW_DIR%/}"
    [[ -d "$WOW_DIR" ]] || { echo "not a folder: $WOW_DIR" >&2; exit 1; }
    # Checked here because versions() runs in a subshell, where exit would not stop the script.
    compgen -G "$WOW_DIR/_*_/" > /dev/null \
        || { echo "no WoW version folders (_retail_, _classic_, ...) in $WOW_DIR" >&2; exit 1; }
}

addons() {
    local dir
    for dir in "$ROOT"/Auctionite*/; do
        if [[ -d "$dir" ]]; then echo "${dir%/}"; fi
    done
}

versions() {
    local dir
    for dir in "$WOW_DIR"/_*_/; do
        if [[ -d "$dir" ]]; then echo "${dir%/}"; fi
    done
}

# WARN: Linux filesystems are case-sensitive; WoW under Wine is not, so the folder may be AddOns or Addons.
# The existing spelling is reused; a new folder is created as AddOns.
addons_dir() {
    local interface="$1/Interface" dir
    if [[ -d "$interface" ]]; then
        for dir in "$interface"/*/; do
            dir="${dir%/}"
            if [[ "${dir##*/}" =~ ^[Aa][Dd][Dd][Oo][Nn][Ss]$ ]]; then echo "$dir"; return; fi
        done
    fi
    echo "$interface/AddOns"
}

points_to() {
    [[ -L "$1" && "$(readlink -f "$1")" == "$(readlink -f "$2")" ]]
}

# Auctionite* entries in an AddOns folder that this repo has no addon for. WoW matches addon names without
# case, so the names are compared in lower case.
stale() {
    local target="$1" entry name known
    known=" $(addons | sed 's#.*/##' | tr '[:upper:]' '[:lower:]' | tr '\n' ' ')"
    for entry in "$target"/[Aa][Uu][Cc][Tt][Ii][Oo][Nn][Ii][Tt][Ee]*; do
        [[ -e "$entry" || -L "$entry" ]] || continue
        name="${entry##*/}"
        [[ "$known" == *" ${name,,} "* ]] && continue
        if [[ -L "$entry" ]]; then
            echo "  stale      $name -> $(readlink "$entry") (no such addon in this repo)"
        else
            echo "  stale      $name (not a link; no such addon in this repo)"
        fi
    done
}

add() {
    local version target src link
    while IFS= read -r version; do
        target="$(addons_dir "$version")"
        if [[ ! -d "$target" ]]; then
            mkdir -p "$target"
            echo "created    $target"
        fi
        while IFS= read -r src; do
            link="$target/${src##*/}"
            if points_to "$link" "$src"; then
                echo "unchanged  $link"
            elif [[ -L "$link" ]]; then
                echo "replaced   $link (was $(readlink "$link"))"
                ln -sfn "$src" "$link"
            elif [[ -e "$link" ]]; then
                echo "skipped    $link: real folder or file, not a link; remove it by hand" >&2
            else
                ln -s "$src" "$link"
                echo "linked     $link"
            fi
        done < <(addons)
    done < <(versions)
}

remove() {
    local version target src link
    while IFS= read -r version; do
        target="$(addons_dir "$version")"
        while IFS= read -r src; do
            link="$target/${src##*/}"
            if points_to "$link" "$src"; then
                rm "$link"
                echo "removed    $link"
            elif [[ -L "$link" ]]; then
                echo "skipped    $link: points to $(readlink "$link"), not this repo"
            fi
        done < <(addons)
    done < <(versions)
}

status() {
    local version target src link
    while IFS= read -r version; do
        target="$(addons_dir "$version")"
        echo "${version##*/}  $target"
        while IFS= read -r src; do
            link="$target/${src##*/}"
            if points_to "$link" "$src"; then
                echo "  linked     ${src##*/}"
            elif [[ -L "$link" ]]; then
                echo "  other      ${src##*/} -> $(readlink "$link")"
            elif [[ -e "$link" ]]; then
                echo "  real       ${src##*/} (not a link)"
            else
                echo "  missing    ${src##*/}"
            fi
        done < <(addons)
        stale "$target"
    done < <(versions)
}

case "${1:-}" in
    add|remove|status) ask_wow_dir; "$1" ;;
    *) echo "usage: $0 add|remove|status" >&2; exit 2 ;;
esac
