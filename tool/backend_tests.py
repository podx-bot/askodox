#!/usr/bin/env python3
"""Runs EVERY server test file, each in a process of its own (full audit 2026-12-28).

141 of 492 files ran in no workflow, among them the tests for sign-in tokens, hidden numbers and who hears whose payments.
Nothing is listed by hand here: a new backend/tests/test_*.py runs from the day it is written.

    python3 tool/backend_tests.py --part 1 --parts 6        one of six equal parts (GitHub runs them side by side)
    python3 tool/backend_tests.py                           everything, on this machine
    python3 tool/backend_tests.py --only shop_links pos_    the files whose name holds one of these words

One file = one process: many files share the server's one database when they run in one, and then about 27 of them fail
only because of each other. A file that fails while others run beside it is run once more alone; only that answer counts,
and it is named as shaky. A file that skips everything, because a program it needs is not on this machine, is no fault, but
it is named too: it proved nothing.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import os
import re
import subprocess
import sys
import time
from pathlib import Path
from typing import List, NamedTuple, Optional, Sequence

BACKEND = Path(__file__).resolve().parents[1] / "backend"
MOST_SECONDS = 900  # one file that hangs must not eat the whole run


class Ran(NamedTuple):
    name: str
    ok: bool
    seconds: float
    said: str


def files(folder: Path = BACKEND / "tests", only: Sequence[str] = ()) -> List[Path]:
    found = sorted(folder.glob("test_*.py"))
    return [f for f in found if not only or any(word in f.name for word in only)]


def split(found: Sequence[Path], part: int, parts: int) -> List[Path]:
    """Equal parts by size (a long file has more to run). Every file is in exactly one part."""
    heaps: List[List[Path]] = [[] for _ in range(parts)]
    weight = [0] * parts
    for file in sorted(found, key=lambda f: (-f.stat().st_size, f.name)):
        lightest = weight.index(min(weight))
        heaps[lightest].append(file)
        weight[lightest] += file.stat().st_size + 8_000  # starting Python and the server costs about this much
    return heaps[part - 1]


def _last(said: str) -> str:
    return said.strip().splitlines()[-1] if said.strip() else ""


def _only_skipped(said: str) -> bool:
    return bool(re.match(r"\d+ skipped in ", _last(said)))


def run(file: Path) -> Ran:
    env = {k: v for k, v in os.environ.items() if k != "PODX_DATABASE_PATH"}  # conftest.py makes a fresh one per process
    began = time.monotonic()
    try:
        done = subprocess.run([sys.executable, "-m", "pytest", "-q", "-W", "ignore", "-p", "no:cacheprovider", str(file)],
                              cwd=file.parents[1], env=env, capture_output=True, text=True, timeout=MOST_SECONDS)
        said = done.stdout + done.stderr
        ok = done.returncode == 0 or (done.returncode == 5 and _only_skipped(said))  # 5: a file that skips itself as a whole
        if done.returncode == 5 and not ok:
            said += "\nno test was found in this file"
    except subprocess.TimeoutExpired as slow:
        ok, said = False, f"{slow.stdout or ''}\nstopped after {MOST_SECONDS} seconds"
    return Ran(file.name, ok, time.monotonic() - began, said)


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--part", type=int, default=1)
    parser.add_argument("--parts", type=int, default=1)
    parser.add_argument("--side-by-side", type=int, default=max(1, (os.cpu_count() or 2)))
    parser.add_argument("--only", nargs="*", default=[])
    parser.add_argument("--folder", default=str(BACKEND / "tests"))
    parser.add_argument("--names", action="store_true", help="only say which files, run nothing")
    args = parser.parse_args(argv)
    if not 1 <= args.part <= args.parts:
        parser.error("--part is 1 .. --parts")
    todo = split(files(Path(args.folder), args.only), args.part, args.parts)
    if not todo:
        print("::error::no test file was found")
        return 1
    if args.names:
        print("\n".join(map(str, todo)))
        return 0
    print(f"{len(todo)} files, {args.side_by_side} side by side", flush=True)
    first: List[Ran] = []
    with concurrent.futures.ThreadPoolExecutor(args.side_by_side) as hands:
        for ran in hands.map(run, todo):
            first.append(ran)
            print(f"{'ok  ' if ran.ok else 'FAIL'} {ran.seconds:6.1f}s {ran.name}  {_last(ran.said)}", flush=True)
    bad, shaky = [], []
    for ran in first:
        if ran.ok:
            continue
        alone = run(Path(args.folder) / ran.name)
        if alone.ok:
            shaky.append(ran.name)
        else:
            bad.append(alone)
    for ran in bad:
        print(f"\n::group::{ran.name}\n{ran.said[-20_000:]}\n::endgroup::\n::error::{ran.name} fails")
    for name in shaky:
        print(f"::warning::{name} failed beside other files and passes alone")
    not_run = [ran.name for ran in first if ran.ok and _only_skipped(ran.said)]
    for name in not_run:
        print(f"::warning::{name} skipped everything: something it needs is not on this machine")
    lines = [f"{len(todo) - len(bad)} of {len(todo)} files pass", *(f"- FAILS: {ran.name}" for ran in bad),
             *(f"- shaky: {name}" for name in shaky), *(f"- skipped everything here: {name}" for name in not_run)]
    print("\n" + "\n".join(lines))
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as out:
            out.write("\n".join(lines) + "\n")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
