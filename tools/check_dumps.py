#!/usr/bin/env python3
# Helper for check-dumps.sh. Resolves which Blizzard files each client loads (toc pick + game-type tags),
# indexes the globals, templates, API functions, events and enums they define, and prints one row per symbol.
# WARN: the game-type sets in CLIENTS are inferred from the dumps, not documented by Blizzard.
# WARN: the classic tree's API docs are not split per flavor; a C_ function listed there may still be absent in game.
import os, re, sys, glob

ROOT = sys.argv[1]      # tools/dumps
SYMBOLS = sys.argv[2]   # one symbol per line

# dump folder, active game types, [Family], [Game], toc suffix preference (most specific first)
CLIENTS = {
    "Retail":   ("retail",      {"mainline", "standard"}, "Mainline", "Standard", ["_Mainline", ""]),
    "Forever":  ("forever",     {"mainline", "camelot"},  "Mainline", "Camelot",  ["_Mainline", ""]),
    "Mists":    ("classic_era", {"classic", "mists"},     "Classic",  "Mists",    ["_Mists", "_Classic", ""]),
    # INFO: Cata Classic ("classic_era", {"classic", "cata"}, "Classic", "Cata", ["_Cata", "_Classic", ""]) is not
    # checked while its support is removed.
    "TBC":      ("classic_era", {"classic", "tbc"},       "Classic",  "TBC",      ["_TBC", "_Classic", ""]),
    "Vanilla":  ("classic_era", {"classic", "vanilla"},   "Classic",  "Vanilla",  ["_Vanilla", "_Classic", ""]),
}

ANN = re.compile(
    r"\[(AllowLoadGameType|ExcludeLoadGameType|AllowLoad|AllowLoadEnvironment|Bootstrap)\s*([^\]]*)\]", re.I)

def types(s):
    return {t for t in re.split(r"[\s,]+", s.strip().lower()) if t}

def gate_ok(allow, exclude, active):
    if allow is not None and not (allow & active):
        return False
    if exclude and (exclude & active):
        return False
    return True

def line_gates(text):
    allow, exclude, ok_game = None, set(), True
    for kind, val in ANN.findall(text):
        k = kind.lower()
        if k == "allowloadgametype":
            allow = (allow or set()) | types(val)
        elif k == "excludeloadgametype":
            exclude |= types(val)
        elif k == "allowload":
            if val.strip().lower() == "glue":
                ok_game = False
    return allow, exclude, ok_game

def pick_toc(addon_dir, name, prefs):
    for suf in prefs:
        p = os.path.join(addon_dir, name + suf + ".toc")
        if os.path.exists(p):
            return p
    return None

def resolve_path(base, rel, fam, game):
    rel = rel.replace("[Family]", fam).replace("[Game]", game).replace("\\", "/")
    p = os.path.normpath(os.path.join(base, rel))
    if os.path.exists(p):
        return p
    # case-insensitive fallback (dumps come from Windows paths)
    d, f = os.path.split(p)
    if os.path.isdir(d):
        for x in os.listdir(d):
            if x.lower() == f.lower():
                return os.path.join(d, x)
    return None

INCL = re.compile(r'<(Include|Script)\s+file="([^"]+)"', re.I)

def expand_xml(path, fam, game, seen, out):
    if path in seen:
        return
    seen.add(path)
    out.append(path)
    if not path.lower().endswith(".xml"):
        return
    try:
        txt = open(path, encoding="utf-8", errors="replace").read()
    except OSError:
        return
    for _, rel in INCL.findall(txt):
        p = resolve_path(os.path.dirname(path), rel, fam, game)
        if p:
            expand_xml(p, fam, game, seen, out)

def load_client(cname):
    folder, active, fam, game, prefs = CLIENTS[cname]
    adir = os.path.join(ROOT, folder, "Interface/AddOns")
    files = {}  # path -> (addon, lod)
    for addon in sorted(os.listdir(adir)):
        toc = pick_toc(os.path.join(adir, addon), addon, prefs)
        if not toc:
            continue
        lines = open(toc, encoding="utf-8", errors="replace").read().splitlines()
        hdr = {}
        for l in lines:
            m = re.match(r"##\s*([\w-]+)\s*:\s*(.*)", l)
            if m:
                hdr.setdefault(m.group(1).lower(), []).append(m.group(2))
        allow = types(",".join(hdr["allowloadgametype"])) if "allowloadgametype" in hdr else None
        exclude = types(",".join(hdr.get("excludeloadgametype", [])))
        if not gate_ok(allow, exclude, active):
            continue
        if any(v.strip().lower() == "glue" for v in hdr.get("allowload", [])):
            continue
        lod = any(v.strip() == "1" for v in hdr.get("loadondemand", []))
        seen = set()
        for l in lines:
            s = l.strip()
            if not s or s.startswith("#"):
                continue
            a, e, ok = line_gates(s)
            if not ok or not gate_ok(a, e, active):
                continue
            rel = ANN.sub("", s).strip()
            p = resolve_path(os.path.dirname(toc), rel, fam, game)
            if not p:
                continue
            out = []
            expand_xml(p, fam, game, seen, out)
            for f in out:
                files.setdefault(f, (addon, lod))
    return adir, files

XML_NAME = re.compile(r'<(\w+)\b[^>]*?\bname="([A-Za-z_][\w]*)"([^>]*)', re.S)
LUA_FUNC = re.compile(r"^function\s+([A-Za-z_][\w]*(?:[.:][A-Za-z_]\w*)*)\s*\(", re.M)
LUA_ASSIGN = re.compile(r"^([A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)\s*=[^=]", re.M)

def index_files(files):
    idx = {}
    for path, (addon, lod) in files.items():
        try:
            txt = open(path, encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        names = []
        if path.lower().endswith(".xml"):
            names = [n for _, n, _ in XML_NAME.findall(txt) if "$" not in n]
        elif path.lower().endswith(".lua"):
            names = LUA_FUNC.findall(txt) + LUA_ASSIGN.findall(txt)
        for n in names:
            idx.setdefault(n, []).append((addon, lod, path))
    return idx

def index_docs(adir):
    # Engine API from Blizzard_APIDocumentationGenerated: functions, events, enums.
    api = {}
    d = os.path.join(adir, "Blizzard_APIDocumentationGenerated")
    for f in glob.glob(os.path.join(d, "*.lua")):
        txt = open(f, encoding="utf-8", errors="replace").read()
        ns = re.search(r'Namespace\s*=\s*"([\w.]+)"', txt)
        ns = ns.group(1) if ns else None
        fsec = re.search(r"\n\tFunctions\s*=\s*\n\t\{(.*?)\n\t\},", txt, re.S)
        if fsec:
            for n in re.findall(r'\n\t\t\{\s*\n\t\t\tName\s*=\s*"(\w+)"', fsec.group(1)):
                api[(ns + "." + n) if ns else n] = os.path.basename(f)
        esec = re.search(r"\n\tEvents\s*=\s*\n\t\{(.*?)\n\t\},", txt, re.S)
        if esec:
            for n in re.findall(r'LiteralName\s*=\s*"(\w+)"', esec.group(1)):
                api["EVENT:" + n] = os.path.basename(f)
        for m in re.finditer(r'Name\s*=\s*"(\w+)",\s*\n\s*Type\s*=\s*"Enumeration",(.*?)\n\t\t\},', txt, re.S):
            api["Enum." + m.group(1)] = os.path.basename(f)
            for v in re.findall(r'\{\s*Name\s*=\s*"(\w+)",\s*Type\s*=\s*"\w+",\s*EnumValue', m.group(2)):
                api["Enum." + m.group(1) + "." + v] = os.path.basename(f)
        for m in re.finditer(r'\{\s*Name\s*=\s*"(\w+)",\s*Type\s*=\s*"[\w.]+",\s*Value\s*=', txt):
            api.setdefault("CONST:" + m.group(1), os.path.basename(f))
    return api

def main():
    want = [l.strip() for l in open(SYMBOLS) if l.strip() and not l.startswith("#")]
    names = [c for c in CLIENTS if os.path.isdir(os.path.join(ROOT, CLIENTS[c][0], "Interface/AddOns"))]
    if not names:
        sys.exit("no extracted dumps in " + ROOT + "; run tools/extract-dumps.sh extract")
    found = {}
    for cname in names:
        adir, files = load_client(cname)
        idx, api = index_files(files), index_docs(adir)
        found[cname] = {s: (s in api or s in idx or ("CONST:" + s) in api) for s in want}
    width = max(len(s) for s in want) + 2
    print("".ljust(width) + " ".join(c.ljust(8) for c in names))
    for s in want:
        print(s.ljust(width) + " ".join(("Y" if found[c][s] else "-").ljust(8) for c in names))

main()
