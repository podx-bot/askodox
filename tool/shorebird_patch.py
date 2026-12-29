#!/usr/bin/env python3
"""Which patch is meant when nobody typed a number (full audit 2026-12-28).

    shorebird patches list --release-version 1.0.0+2018 --json | python3 tool/shorebird_patch.py --mode rollback

rollback = the newest patch that phones get now, promote = the newest one that waits on another track than stable,
rollout = the newest one that only a part of the phones get. A typed number must exist. Prints the number alone.
"""
from __future__ import annotations

import argparse
import json
import sys
from typing import Any, List, Optional


def patches_of(said: Any) -> List[dict]:
    """The list, wherever the answer keeps it ({"status": .., "data": {"patches": [..]}} today)."""
    if isinstance(said, dict):
        if isinstance(said.get("patches"), list):
            return said["patches"]
        for value in said.values():
            found = patches_of(value)
            if found:
                return found
    return []


def pick(patches: List[dict], mode: str, number: Optional[int] = None) -> int:
    if number is not None:
        if number not in {patch.get("number") for patch in patches}:
            raise ValueError(f"patch {number} does not exist on this release (there are: "
                             f"{', '.join(str(p.get('number')) for p in patches) or 'none'})")
        return number
    alive = [patch for patch in patches if not patch.get("is_rolled_back") and patch.get("channel")]
    fits = {
        "rollback": lambda p: p["channel"] == "stable",
        "promote": lambda p: p["channel"] != "stable",
        "rollout": lambda p: p["channel"] == "stable" and float(p.get("rollout_percentage") or 100) < 100,
    }[mode]
    fitting = [int(patch["number"]) for patch in alive if fits(patch)]
    if not fitting:
        raise ValueError({"rollback": "no patch is on the phones of this release", "rollout": "no patch is half way out",
                          "promote": "no patch waits on another track"}[mode])
    return max(fitting)


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--mode", required=True, choices=["rollback", "promote", "rollout"])
    parser.add_argument("--number", default="")
    args = parser.parse_args(argv)
    try:
        number = int(args.number) if args.number.strip() else None
        print(pick(patches_of(json.load(sys.stdin)), args.mode, number))
    except ValueError as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
