#!/usr/bin/env python3
"""Line coverage of the addon code by the Lua tests, and the functions no test runs (luacov).

Usage: tools/coverage.py [--all] [--lines PATH] [--jobs N]

  default        files under 100%, the functions no test runs, the total
  --all          every file, also those at 100%
  --lines PATH   the line ranges of PATH no test runs

Each suite runs under luacov in its own copy of the addon folders and tests/, in parallel; the hit counts are summed
and luacov's reporter marks the executable lines. A function counts as run when a line of its body runs; one-line
functions are left out, since defining them runs their line.
Needs luacov for Lua 5.1: luarocks --lua-version 5.1 --local install luacov
"""
import argparse
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

TOOLS = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(TOOLS)
sys.path.insert(0, TOOLS)
from gen_docs import discover_modules  # noqa: E402
from mutate import LUA, make_copy, suites  # noqa: E402

STATS = "luacov.stats.out"
REPORT = "luacov.report.out"
ADDON_FILE = re.compile(r"^Auctionite\w*/.+\.lua$")


def lua_env():
    try:
        path = subprocess.run(["luarocks", "--lua-version", "5.1", "path", "--lr-path"], capture_output=True,
                              text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        path = ""
    return dict(os.environ, LUA_PATH=f"{path};;")


def run_suite(suite, copy, env):
    done = subprocess.run([LUA, "-lluacov", suite], cwd=copy, env=env, capture_output=True, text=True)
    if done.returncode != 0:
        raise RuntimeError(f"{suite} failed under luacov:\n{(done.stderr or done.stdout).strip()}")
    return read_stats(os.path.join(copy, STATS))


def read_stats(path):
    """{file: [hits per line]} from a luacov stats file: '<max>:<file>' lines, each followed by its hit counts."""
    stats = {}
    with open(path, encoding="utf-8") as f:
        rows = f.read().split("\n")
    for head, counts in zip(rows[0::2], rows[1::2]):
        if ":" in head:
            stats[head.split(":", 1)[1]] = [int(n) for n in counts.split()]
    return stats


def write_stats(path, stats):
    with open(path, "w", encoding="utf-8") as f:
        for name, counts in stats.items():
            f.write(f"{len(counts)}:{name}\n{' '.join(map(str, counts))} \n")


def merge(all_stats):
    total = {}
    for stats in all_stats:
        for name, counts in stats.items():
            have = total.setdefault(name, [])
            have.extend([0] * (len(counts) - len(have)))
            for i, n in enumerate(counts):
                have[i] += n
    return total


def read_report(path):
    """{file: {line: hits}} for executable lines; a line missing from the dict is not executable."""
    coverage, name, lines, i = {}, None, None, 0
    rows = open(path, encoding="utf-8").read().split("\n")
    while i < len(rows):
        if rows[i].startswith("=====") and i + 2 < len(rows) and rows[i + 2].startswith("====="):
            if rows[i + 1].startswith("Summary"):
                break
            name, lines, n = rows[i + 1], {}, 0
            coverage[name] = lines
            i += 3
            continue
        if name is not None:
            n += 1
            field = rows[i][:8]
            if field.strip().isdigit():
                lines[n] = int(field)
            elif field.endswith("0") and field.startswith("*"):
                lines[n] = 0
        i += 1
    return coverage


def collect(jobs):
    env = lua_env()
    if subprocess.run([LUA, "-e", "require('luacov.runner')"], env=env, capture_output=True).returncode != 0:
        raise SystemExit("coverage.py: luacov not found; install it: luarocks --lua-version 5.1 --local install luacov")
    with tempfile.TemporaryDirectory(prefix="auctionite-coverage-") as tmp:
        names = suites()
        copies = [os.path.join(tmp, str(i)) for i in range(len(names))]
        for copy in copies:
            make_copy(copy)
        with ThreadPoolExecutor(max_workers=max(1, jobs)) as pool:
            stats = merge(pool.map(lambda pair: run_suite(pair[0], pair[1], env), zip(names, copies)))
        write_stats(os.path.join(copies[0], STATS), stats)
        subprocess.run([LUA, "-e", "require('luacov.reporter').report()"], cwd=copies[0], env=env, check=True,
                       capture_output=True)
        report = read_report(os.path.join(copies[0], REPORT))
    return {name: lines for name, lines in report.items() if ADDON_FILE.match(name)}


def unrun_functions(coverage):
    """[(path, line, title)] of named functions whose body has executable lines and none of them ran."""
    found = []
    for module in discover_modules():
        for lua in module.lua:
            lines = coverage.get(lua.path)
            if lines is None:
                continue
            for fn in lua.functions + list(lua.locals.values()):
                body = [lines[n] for n in range(fn.line + 1, fn.end) if n in lines]
                if body and not any(body):
                    found.append((lua.path, fn.line, fn.title()))
    return sorted(found)


def ranges(numbers):
    out, start, prev = [], None, None
    for n in numbers:
        if start is None:
            start = prev = n
        elif n == prev + 1:
            prev = n
        else:
            out.append(f"{start}-{prev}" if prev > start else str(start))
            start = prev = n
    if start is not None:
        out.append(f"{start}-{prev}" if prev > start else str(start))
    return out


def main(argv):
    parser = argparse.ArgumentParser(prog="coverage.py")
    parser.add_argument("--all", action="store_true")
    parser.add_argument("--lines", metavar="PATH")
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 2)
    try:
        args = parser.parse_args(argv[1:])
    except SystemExit:
        return 2
    try:
        coverage = collect(args.jobs)
    except RuntimeError as err:
        print(err, file=sys.stderr)
        return 2

    if args.lines:
        path = os.path.relpath(os.path.abspath(args.lines), ROOT)
        if path not in coverage:
            print(f"coverage.py: no coverage for {path}", file=sys.stderr)
            return 2
        missed = sorted(n for n, hits in coverage[path].items() if hits == 0)
        print(f"{path}: {len(missed)} lines not run: {', '.join(ranges(missed)) or 'none'}")
        return 0

    total_hit = total_lines = 0
    for path in sorted(coverage):
        lines = coverage[path]
        hit = sum(1 for hits in lines.values() if hits)
        total_hit, total_lines = total_hit + hit, total_lines + len(lines)
        if args.all or hit < len(lines):
            print(f"{path:<44} {hit:>5}/{len(lines):<5} {100 * hit / max(1, len(lines)):6.1f}%")
    gaps = unrun_functions(coverage)
    if gaps:
        print("\nFunctions no test runs:")
        for path, line, title in gaps:
            print(f"  {path}:{line}: {title}")
    print(f"\nTotal: {total_hit}/{total_lines} lines ({100 * total_hit / max(1, total_lines):.1f}%), "
          f"{len(gaps)} functions not run")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except KeyboardInterrupt:
        print("interrupted", file=sys.stderr)
        sys.exit(130)
