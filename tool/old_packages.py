#!/usr/bin/env python3
"""A short table out of pip-audit's long answer (full audit 2026-12-28): one line per package, and to which version.

    pip-audit -r backend/requirements.txt --format json > holes.json
    python3 tool/old_packages.py holes.json          prints the table; exit 0 = nothing to raise, 1 = something is

Exit 3 = the file is no answer of pip-audit (the list could not be asked): never read as "all is well".
"""
from __future__ import annotations

import json
import re
import sys
from typing import Dict, List, Tuple

# Holes with no repair out yet that were read by hand and cannot be reached in our server: the hole -> why. A hole that gets
# a repair is asked for again, whatever stands here. Guard: test_audit_release.py keeps the "why" true.
CANNOT_REACH_US = {
    "CVE-2026-137940": "Pillow ImageMath, whole numbers divided by -1; we only divide with a[\"float\"] (cloth_view.py)",
}


def _parts(version: str) -> Tuple[int, ...]:
    return tuple(int(n) for n in re.findall(r"\d+", version.split("+")[0]))


def _holes(vulns: List[Dict]) -> List[Dict]:
    """One entry per hole: the lists name the same hole two or three times (PYSEC-, GHSA-, CVE-)."""
    out: List[Dict] = []
    for vuln in vulns:
        names, fixes = {vuln["id"], *(vuln.get("aliases") or [])}, set(vuln.get("fix_versions") or [])
        for known in [hole for hole in out if hole["names"] & names]:
            names |= known["names"]
            fixes |= known["fixes"]
            out.remove(known)
        out.append({"names": names, "fixes": fixes})
    return out


def rows(said: Dict) -> List[Tuple[str, str, str, int]]:
    """(package, what we have, the lowest version that shuts every hole that can be shut, how many holes)."""
    out = []
    for package in said["dependencies"]:
        holes = [hole for hole in _holes(package.get("vulns") or []) if hole["fixes"] or not hole["names"] & set(CANNOT_REACH_US)]
        if not holes:
            continue
        have = _parts(package["version"])
        needed = [min((v for v in hole["fixes"] if _parts(v) > have), key=_parts, default="") for hole in holes]
        raised = [version for version in needed if version]
        words = [max(raised, key=_parts)] if raised else []
        if len(raised) < len(needed):
            words.append(f"{len(needed) - len(raised)} not repaired by its makers yet")
        out.append((package["name"], package["version"], ", ".join(words), len(holes)))
    return out


def main(argv: List[str]) -> int:
    try:
        with open(argv[0], encoding="utf-8") as handle:
            found = rows(json.load(handle))
    except (OSError, ValueError, KeyError, TypeError, IndexError) as error:
        print(f"no answer of pip-audit: {type(error).__name__}")
        return 3
    if not found:
        print("No package of the server has a known hole.")
        return 0
    print("| Package | We have | Raise to at least | Known holes |\n| --- | --- | --- | --- |")
    for name, have, to, count in found:
        print(f"| {name} | {have} | {to} | {count} |")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
