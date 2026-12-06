#!/usr/bin/env python3
# Helper for check-luals.sh. Compares lua-language-server's diagnostics with the accepted list and prints the rest.
# A warning is keyed by file, code and its source line (trimmed), so it stays accepted when lines move.
import json, os, sys

ROOT, RESULT, ACCEPTED, MODE = sys.argv[1:5]


def read_diagnostics():
    with open(RESULT, encoding="utf-8") as f:
        result = json.load(f)
    found = []
    for uri, diagnostics in result.items():
        path = uri.split("file://", 1)[-1]
        rel = os.path.relpath(path, ROOT).replace(os.sep, "/")
        with open(path, encoding="utf-8") as f:
            lines = f.read().split("\n")
        for d in diagnostics:
            line = d["range"]["start"]["line"]
            message = d["message"].split("\n")[0]
            found.append((rel, line + 1, d["code"], lines[line].strip(), message))
    return sorted(found)


def key(entry):
    rel, _, code, source, _ = entry
    return f"{rel}\t{code}\t{source}"


found = read_diagnostics()
if MODE == "accept":
    keys = sorted({key(e) for e in found})
    with open(ACCEPTED, "w", encoding="utf-8", newline="\n") as f:
        f.write("# Written by tools/check-luals.sh accept: lua-language-server warnings reviewed and kept.\n")
        f.write("# file<TAB>diagnostic<TAB>source line\n")
        for k in keys:
            f.write(k + "\n")
    print(f"accepted {len(found)} warnings ({len(keys)} distinct) in {os.path.relpath(ACCEPTED, ROOT)}")
    sys.exit(0)

accepted = set()
if os.path.exists(ACCEPTED):
    with open(ACCEPTED, encoding="utf-8") as f:
        accepted = {line.rstrip("\n") for line in f if line.strip() and not line.startswith("#")}
new = [e for e in found if key(e) not in accepted]
stale = accepted - {key(e) for e in found}
for rel, line, code, _, message in new:
    print(f"{rel}:{line}: {code}: {message}")
for k in sorted(stale):
    print("no longer reported, remove from the accepted list: " + k.replace("\t", "  "))
print(f"{len(found)} warnings, {len(found) - len(new)} accepted, {len(new)} new")
sys.exit(1 if new else 0)
