#!/usr/bin/env python3
"""Mutation checks: breaks the given Lua lines one change at a time and reports each change no test catches.

Usage: tools/mutate.py [--ref REF] [--jobs N] [--timeout S] [--list] [--verbose] [PATH[:START-END] ...]

  PATH[:START-END]   addon Lua files to mutate, whole or a line range (Auctionite/Core.lua:40-60)
  no PATH            the addon Lua lines changed against --ref (default HEAD), plus untracked addon Lua files
  --list             print the mutants, run nothing
  --verbose          also print the caught mutants

Mutants: comparison, and/or, true/false, +/- swaps; a removed not; an integer plus one; a negated one-line if;
a return without its values; a blanked statement line. Each runs in a copy of the addon folders and tests/, so the
working tree is never written. A mutant that luac5.1 refuses is invalid; one that fails a suite or runs past
--timeout is caught. Exit 0 when nothing survives, 1 when a mutant survives, 2 on a usage error or a failing baseline.
"""
import argparse
import bisect
import glob
import os
import queue
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

TOOLS = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(TOOLS)
sys.path.insert(0, TOOLS)
from gen_docs import tokenize  # noqa: E402

LUA = "lua5.1"
LUAC = "luac5.1"
WIDTH = 120
SWAPS = {"==": "~=", "~=": "==", "<": ">=", ">=": "<", ">": "<=", "<=": ">", "+": "-", "-": "+",
         "and": "or", "or": "and", "true": "false", "false": "true", "not": ""}
BLOCK_WORDS = {"function", "if", "then", "else", "elseif", "end", "do", "for", "while", "repeat", "until"}
OPEN = {"(": ")", "{": "}", "[": "]"}


class Mutant:
    __slots__ = ("path", "line", "source", "before", "after", "result")

    def __init__(self, path, line, source, before, after):
        self.path, self.line, self.source, self.before, self.after = path, line, source, before, after
        self.result = None

    def describe(self):
        return f"{self.path}:{self.line}: {excerpt(self.before, self.after)}"


def excerpt(before, after):
    """'before  ->  after' for one line, cut around the change to fit WIDTH."""
    before, after = before.strip(), after.strip()
    common = 0
    while common < min(len(before), len(after)) and before[common] == after[common]:
        common += 1
    room = (WIDTH - 40) // 2
    start = max(0, common - room // 2)

    def cut(text):
        part = text[start:start + room]
        return ("..." if start else "") + part + ("..." if start + room < len(text) else "")
    return f"{cut(before)}  ->  {cut(after) or '(blank)'}"


# ---------------------------------------------------------------------------
# Lines to mutate
# ---------------------------------------------------------------------------

def git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], capture_output=True, text=True, check=True).stdout


def changed_lines(ref):
    """{path: set of line numbers} changed against ref, untracked addon Lua files whole."""
    targets, path = {}, None
    for row in git("diff", "-U0", ref, "--", "Auctionite*/*.lua").splitlines():
        if row.startswith("+++ "):
            path = None if row == "+++ /dev/null" else row[6:]
        elif row.startswith("@@") and path:
            m = re.match(r"@@ -\S+ \+(\d+)(?:,(\d+))? @@", row)
            start, count = int(m.group(1)), int(m.group(2) or 1)
            targets.setdefault(path, set()).update(range(start, start + count))
    for path in git("ls-files", "--others", "--exclude-standard", "--", "Auctionite*/*.lua").splitlines():
        targets[path] = None
    return {p: lines for p, lines in targets.items() if lines is None or lines}


def parse_targets(specs):
    targets = {}
    for spec in specs:
        m = re.match(r"^(.*?)(?::(\d+)(?:-(\d+))?)?$", spec)
        path = os.path.relpath(os.path.abspath(m.group(1)), ROOT)
        if not re.match(r"^Auctionite\w*/.+\.lua$", path) or not os.path.isfile(os.path.join(ROOT, path)):
            raise SystemExit(f"mutate.py: not an addon Lua file: {spec}")
        if m.group(2):
            first = int(m.group(2))
            lines = set(range(first, int(m.group(3) or first) + 1))
            if targets.get(path, set()) is not None:
                targets[path] = targets.get(path, set()) | lines
        else:
            targets[path] = None
    return targets


# ---------------------------------------------------------------------------
# Mutants
# ---------------------------------------------------------------------------

def line_starts(source):
    starts = [0] + [m.end() for m in re.finditer("\n", source)]
    return starts


def find_mutants(path, wanted):
    """Every mutant of path whose change sits on a wanted line (None: every line)."""
    source = open(os.path.join(ROOT, path), encoding="utf-8").read()
    starts = line_starts(source)
    lines = source.split("\n")
    tokens = tokenize(source)

    def line_of(pos):
        return bisect.bisect_right(starts, pos)

    by_line = {}
    for tok in tokens:
        by_line.setdefault(line_of(tok.pos), []).append(tok)

    found, seen = [], {source}

    def add(line, start, end, text):
        mutated = source[:start] + text + source[end:]
        if mutated in seen:
            return
        seen.add(mutated)
        after = mutated.split("\n")[line - 1]
        found.append(Mutant(path, line, mutated, lines[line - 1], after))

    for line, toks in sorted(by_line.items()):
        if wanted is not None and line not in wanted:
            continue
        for i, tok in enumerate(toks):
            end = tok.pos + len(tok.text)
            if tok.text in SWAPS and tok.kind in ("op", "name"):
                add(line, tok.pos, end + (1 if tok.text == "not" and source[end:end + 1] == " " else 0),
                    SWAPS[tok.text])
            elif tok.kind == "num" and re.fullmatch(r"\d+", tok.text):
                add(line, tok.pos, end, str(int(tok.text) + 1))
            elif tok.text in ("if", "elseif") and tok.kind == "name":
                then = next((t for t in toks[i + 1:] if t.text == "then"), None)
                if then:
                    cond = source[end:then.pos].strip()
                    add(line, end, then.pos, f" not ({cond}) ")
            elif tok.text == "return" and tok.kind == "name":
                stop = return_end(toks[i + 1:])
                if stop is not None:
                    add(line, end, stop, " " if source[stop:stop + 1] != "\n" else "")
        if is_statement(toks):
            add(line, starts[line - 1], starts[line - 1] + len(lines[line - 1]), "")
    return found


def return_end(rest):
    """Where the values of a one-line return end: before an `end` at bracket depth 0, else after the last token."""
    if not rest or rest[0].text in ("end", "else", "elseif"):
        return None
    depth = 0
    for tok in rest:
        if tok.text in OPEN:
            depth += 1
        elif tok.text in OPEN.values():
            depth -= 1
        elif depth == 0 and tok.text in ("end", "else", "elseif"):
            return tok.pos
    last = rest[-1]
    return last.pos + len(last.text)


def is_statement(toks):
    if not toks or any(t.kind == "name" and t.text in BLOCK_WORDS for t in toks):
        return False
    depth = 0
    for tok in toks:
        if tok.text in OPEN:
            depth += 1
        elif tok.text in OPEN.values():
            depth -= 1
            if depth < 0:
                return False
    return depth == 0


# ---------------------------------------------------------------------------
# Running
# ---------------------------------------------------------------------------

def make_copy(into):
    for folder in glob.glob(os.path.join(ROOT, "Auctionite*")) + [os.path.join(ROOT, "tests")]:
        if os.path.isdir(folder):
            shutil.copytree(folder, os.path.join(into, os.path.basename(folder)))


def suites():
    return sorted(os.path.relpath(p, ROOT) for p in glob.glob(os.path.join(ROOT, "tests", "test_*.lua")))


def run_suites(copy, timeout):
    """None when every suite passes, else the failing suite (or 'timeout')."""
    for suite in suites():
        try:
            done = subprocess.run([LUA, suite], cwd=copy, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                  timeout=timeout)
        except subprocess.TimeoutExpired:
            return "timeout"
        if done.returncode != 0:
            return suite
    return None


def check(mutant, copies, timeout):
    copy = copies.get()
    target = os.path.join(copy, mutant.path)
    original = open(target, encoding="utf-8").read()
    try:
        with open(target, "w", encoding="utf-8") as f:
            f.write(mutant.source)
        if subprocess.run([LUAC, "-p", target], capture_output=True).returncode != 0:
            mutant.result = "invalid"
        else:
            failed = run_suites(copy, timeout)
            mutant.result = "survived" if failed is None else ("timeout" if failed == "timeout" else "caught")
    finally:
        with open(target, "w", encoding="utf-8") as f:
            f.write(original)
        copies.put(copy)
    return mutant


def main(argv):
    parser = argparse.ArgumentParser(prog="mutate.py", add_help=True)
    parser.add_argument("paths", nargs="*")
    parser.add_argument("--ref", default="HEAD")
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 2)
    parser.add_argument("--timeout", type=float, default=20)
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--verbose", action="store_true")
    try:
        args = parser.parse_args(argv[1:])
    except SystemExit:
        return 2
    try:
        targets = parse_targets(args.paths) if args.paths else changed_lines(args.ref)
    except SystemExit as err:
        print(err, file=sys.stderr)
        return 2
    except subprocess.CalledProcessError as err:
        print(f"mutate.py: git failed: {err.stderr.strip()}", file=sys.stderr)
        return 2
    if not targets:
        print(f"no addon Lua lines changed against {args.ref}; give --ref HEAD~1 or a PATH")
        return 0
    mutants = [m for path in sorted(targets) for m in find_mutants(path, targets[path])]
    if args.list:
        for m in mutants:
            print(m.describe())
        print(f"{len(mutants)} mutants")
        return 0

    with tempfile.TemporaryDirectory(prefix="auctionite-mutate-") as tmp:
        jobs = max(1, min(args.jobs, len(mutants)))
        copies = queue.Queue()
        for i in range(jobs):
            copy = os.path.join(tmp, str(i))
            make_copy(copy)
            copies.put(copy)
        baseline = copies.get()
        failed = run_suites(baseline, args.timeout)
        copies.put(baseline)
        if failed:
            print(f"baseline fails without a mutant: {failed}", file=sys.stderr)
            return 2
        pool = ThreadPoolExecutor(max_workers=jobs)
        try:
            for m in pool.map(lambda m: check(m, copies, args.timeout), mutants):
                if m.result == "survived" or (args.verbose and m.result != "survived"):
                    print(("" if m.result == "survived" else f"[{m.result}] ") + m.describe(), flush=True)
        except KeyboardInterrupt:
            pool.shutdown(wait=True, cancel_futures=True)
            print("interrupted", file=sys.stderr)
            return 130
        pool.shutdown()

    counts = {k: sum(m.result == k for m in mutants) for k in ("caught", "survived", "invalid", "timeout")}
    print(f"{len(mutants)} mutants: {counts['caught']} caught, {counts['survived']} survived, "
          f"{counts['invalid']} invalid, {counts['timeout']} timed out")
    return 1 if counts["survived"] else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except KeyboardInterrupt:
        print("interrupted", file=sys.stderr)
        sys.exit(130)
