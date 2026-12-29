"""Phones on which ASKODOX did not open (full audit 2026-12-28, STAY-07: a patch goes to every phone at once).

The app counts its own starts (lib/core/update/start_guard.dart) and sends one line when it did not get to its first page:
``did not start, 3 in a row, patch 14: <first error>``. Here those lines are counted per patch. A few different phones with
the same patch = the owner is told at once, with the way back, not when somebody phones him.

Kept for some hours in the short memory of the server: which patch, how often, from how many lines. No person, no words.
"""
from __future__ import annotations

import os
import re
from typing import Any, Callable, List, Tuple

from app.services.shared_memory import shared

SCREEN = "app-start"  # what the app writes as its screen
WINDOW = 6 * 3600
PHONES = 3  # that many different lines, or
TIMES = 10  # that many reports: many phones of one mobile network share one address
_PATCH = re.compile(r"\bpatch (\d{1,6})\b")


def note(line: str, visitor: str) -> None:
    """``visitor`` = a tag that says nothing about the phone (rate_limit.visitor_tag), "" when it is not known."""
    try:
        found = _PATCH.search(str(line).split(":", 1)[0])  # after the first ":" come the words of the error
        patch = found.group(1) if found else "?"
        shared().count("app-start", patch, WINDOW, limit=500)
        if visitor:
            shared().count("app-start-phone", f"{patch}|{visitor[:80]}", WINDOW, limit=1)
    except Exception:  # counting never breaks the answer to a phone that is in trouble already
        pass


def bad(window: float = WINDOW) -> List[Tuple[str, int, int]]:
    """(patch, different lines, reports) of every patch that does not open on several phones."""
    lines: dict = {}
    for key in shared().counts("app-start-phone", window):
        patch = key.split("|", 1)[0]
        lines[patch] = lines.get(patch, 0) + 1
    return sorted((patch, lines.get(patch, 0), times) for patch, times in shared().counts("app-start", window).items()
                  if lines.get(patch, 0) >= PHONES or times >= TIMES)


def check() -> Tuple[List[Any], Callable[[str], bool]]:
    """For ops_alerts.py."""
    from app.services.ops_alerts import Found

    repo, found = os.getenv("ASKODOX_GITHUB_REPO", "podx-bot/askodox"), []
    for patch, lines, times in bad():
        which, back = "" if patch in ("0", "?") else f" (patch {patch})", {}
        many = lines >= PHONES
        if not many:  # one person who tried ten times, or many behind one address: no reason yet to take a patch from everybody
            todo = "ఇది ఒక్క ఫోన్ సమస్య కావచ్చు. ఏదీ మార్చే ముందు Claude కి ఇది చెప్పండి."
        elif not which:
            todo = "Claude కి ఇది చెప్పండి: కొత్త update పంపాలి."
        else:
            todo = ("Shorebird పేజీ తెరిచి Run workflow, mode: rollback. ముందున్న update ఫోన్లకు తిరిగి వెళ్తుంది. "
                    "Claude కి కూడా చెప్పండి.")
            back = {"link": f"https://github.com/{repo}/actions/workflows/shorebird.yml", "button": "Shorebird పేజీ"}
        found.append(Found(f"start:app:{patch}", "red" if many else "orange", f"App కొన్ని ఫోన్లలో తెరుచుకోవట్లేదు{which}: "
                           f"{max(lines, 1)}+ ఫోన్లు, {times} సార్లు", todo, **back))
    return found, lambda key: True
