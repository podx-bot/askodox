#!/usr/bin/env python3
"""Lets a patch go out only when the tests of exactly this commit are green (full audit 2026-12-28).

    python3 tool/checks_green.py --commit <sha> [--wait-minutes 75]

Eight patches in a row went to every phone while the check was red or not even run. A patch is sent minutes after a merge,
so tests that are still running are waited for; a red or missing one stops the patch. A red check that was only bad luck
(a download that failed) is started again on its own page: "Re-run failed jobs", and this one after it.

Needs GH_TOKEN (permission `checks: read`) and GITHUB_REPOSITORY. Standard library only.
"""
from __future__ import annotations

import argparse
import os
import sys
import time
from typing import Callable, List, Optional, Sequence, Tuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tell_owner  # noqa: E402

# The names GitHub shows for the jobs. They run on every push to main and to claude/patch-* branches.
NEEDED: Tuple[str, ...] = (
    "askodox-ci",  # flutter-ci.yml: analyze + every Flutter test
    "registry",  # feature-registry-gate.yml: no approved feature lost
    "backend-tests",  # backend-tests.yml: every server test
)
# GitHub shows a job that waits for other jobs only when those are done. While one of them (their names begin like this)
# runs, the job is on its way, though nothing of it can be seen yet.
BEFORE_IT = {"backend-tests": "part "}
GOOD = {"success", "neutral"}
PROVES_NOTHING = {"cancelled", "skipped", "stale"}  # the same as missing


def judge(runs: Sequence[dict], needed: Sequence[str] = NEEDED) -> Tuple[str, List[str]]:
    """('green' | 'wait' | 'red', what stands in the way). The newest run of a name counts: the same commit can be tested
    twice (main and a patch branch made from it, or "Run workflow" after a download that failed)."""
    red, waiting = [], []
    for name in needed:
        of_name = sorted((run for run in runs if run.get("name") == name), key=lambda run: str(run.get("started_at") or ""))
        said = [run for run in of_name if run.get("status") != "completed" or run.get("conclusion") not in PROVES_NOTHING]
        before = BEFORE_IT.get(name)
        if before and any(run.get("status") != "completed" and str(run.get("name")).startswith(before) for run in runs):
            waiting.append(f"{name}: still running")
        elif not said:
            waiting.append(f"{name}: never ran on this commit" if not of_name else f"{name}: was cancelled, start it again")
        elif said[-1].get("status") != "completed":
            waiting.append(f"{name}: still running")
        elif said[-1].get("conclusion") not in GOOD:
            red.append(f"{name}: {said[-1].get('conclusion')}")
    return ("red", red) if red else ("wait", waiting) if waiting else ("green", [])


def check_runs(commit: str, ask: tell_owner.Ask = tell_owner.github) -> List[dict]:
    out: List[dict] = []
    for page in range(1, 11):
        part = (ask("GET", f"/commits/{commit}/check-runs?filter=latest&per_page=100&page={page}", None) or {}).get("check_runs") or []
        out += part
        if len(part) < 100:
            break
    return out


def wait_green(commit: str, *, wait_minutes: float, needed: Sequence[str] = NEEDED, missing_minutes: float = 5,
               runs: Callable[[str], List[dict]] = check_runs, sleep: Callable[[float], None] = time.sleep,
               clock: Callable[[], float] = time.monotonic) -> Tuple[bool, List[str]]:
    began, before, still_since = clock(), None, None
    while True:
        try:
            state, why = judge(runs(commit), needed)
        except OSError as error:
            state, why = "wait", [f"GitHub did not answer ({type(error).__name__})"]
        if state == "green":
            return True, []
        if state == "red":
            return False, why
        if why != before:
            print("waiting: " + "; ".join(why), flush=True)
            before = why
        # five minutes in a row in which nothing runs any more: a check that has not come by then will not come
        coming = any("running" in line or "GitHub" in line for line in why)
        still_since = None if coming else (clock() if still_since is None else still_since)
        if clock() - began >= wait_minutes * 60 or (still_since is not None and clock() - still_since >= missing_minutes * 60):
            return False, why
        sleep(30)


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--commit", required=True)
    parser.add_argument("--wait-minutes", type=float, default=75)
    args = parser.parse_args(argv)
    ok, why = wait_green(args.commit, wait_minutes=args.wait_minutes)
    if ok:
        print(f"The tests of {args.commit[:12]} are green.")
        return 0
    print(f"::error::No patch from {args.commit[:12]}: " + "; ".join(why))
    return 1


if __name__ == "__main__":
    sys.exit(main())
