"""One place for "how much paid work may this caller ask for" (full audit, owner 2026-12-28).

Voice, photo reading, listening, web search and maps cost ASKODOX money each time. Many of these doors are open to people
who have not signed in (guests may try the app, and every phone in use sends some of these calls without its sign-in), so
"please sign in" is not the answer; a limit is. Each kind of work has one row in `CAPS`:

* a signed-in person is counted by the person, never by the address;
* a guest is counted by the address, for a minute and for a day;
* all guests together have one ceiling for an hour, so a thousand addresses cannot empty the account either.

Change a number without a new build: env ``ASKODOX_PAID_CAPS`` = {"say": {"guests_hour": 500000}}.
A 429 here is always plain words; the app then uses the phone's own voice, or shows "try again".
"""
from __future__ import annotations

import json
import os
from typing import Any, Dict

from fastapi import HTTPException, Request

from app.services import rate_limit
from app.services.shared_memory import shared

# minute / day for a signed-in person, minute / day for one guest address, hour for all guests together.
# "say" counts letters that really go to the voice company (a line already kept costs nothing); the rest count calls.
CAPS: Dict[str, Dict[str, int]] = {
    "say": {"minute": 15_000, "day": 200_000, "guest_minute": 12_000, "guest_day": 150_000, "guests_hour": 300_000},
    # Payment sound and page lines are short: their own row, so long texts can never silence a shop's payment sound.
    "say_short": {"minute": 20_000, "day": 200_000, "guest_minute": 20_000, "guest_day": 200_000, "guests_hour": 400_000},
    "listen": {"minute": 40, "day": 1500, "guest_minute": 30, "guest_day": 600, "guests_hour": 4000},
    "read": {"minute": 30, "day": 500, "guest_minute": 20, "guest_day": 200, "guests_hour": 1500},
    "search": {"minute": 40, "day": 1500, "guest_minute": 40, "guest_day": 600, "guests_hour": 2500},
    "map": {"minute": 60, "day": 2000, "guest_minute": 30, "guest_day": 800, "guests_hour": 4000},
    "ask": {"minute": 40, "day": 1000, "guest_minute": 30, "guest_day": 400, "guests_hour": 3000},
    "deep": {"minute": 10, "day": 200, "guest_minute": 3, "guest_day": 5, "guests_hour": 60},
}
SHORT_LINE = 160
WAIT = "Too many requests -- please wait a moment and try again"
SIGN_IN = "Please sign in to keep going"


def caps(job: str) -> Dict[str, int]:
    row = dict(CAPS[job])
    try:
        changed = (json.loads(os.getenv("ASKODOX_PAID_CAPS", "") or "{}") or {}).get(job) or {}
        row.update({k: max(1, int(v)) for k, v in changed.items() if k in row})
    except (TypeError, ValueError, AttributeError):
        pass
    return row


def person(request: Request) -> str:
    """The signed-in person behind this call, or "" for a guest. A bad or old token is a guest here, never a 401."""
    if not str(getattr(request, "headers", {}).get("authorization") or "").strip():
        return ""
    try:
        from app.api.routes.in_app_deal import _authenticated_app_user

        return str(_authenticated_app_user(request) or "")
    except Exception:
        return ""


def _add(job: str, who: str, units: int, limit: int, window: int, words: str) -> None:
    if shared().add_up(f"paid:{job}:{window}", who, units, window, limit=limit):
        raise HTTPException(status_code=429, detail=words)


def allow(request: Request, job: str, units: int = 1) -> str:
    """Count this work, or refuse it with 429. Gives back the signed-in person ("" for a guest)."""
    user, row = person(request), caps(job)
    if user:
        _add(job, f"u:{user}", units, row["minute"], 60, WAIT)
        _add(job, f"u:{user}", units, row["day"], 86_400, WAIT)
        return user
    address = f"a:{rate_limit.client_key(request)}"
    _add(job, address, units, row["guest_minute"], 60, WAIT)
    _add(job, address, units, row["guest_day"], 86_400, SIGN_IN)
    try:
        _add(job, "*", units, row["guests_hour"], 3600, SIGN_IN)
    except HTTPException:
        _tell(job)
        raise
    return ""


def allowed(request: Request, job: str, units: int = 1) -> bool:
    """The same count for work that has a cheaper way: False = take the cheaper way, nobody is refused."""
    try:
        allow(request, job, units)
        return True
    except HTTPException:
        return False


def _tell(job: str) -> None:
    """All guests together reached the ceiling: somebody is misusing it, or real people came. The owner should know."""
    if not shared().add_up("paid:told", job, 1, 3600, limit=1):
        print(f"ASKODOX PAID CEILING job={job} reached by guests this hour", flush=True)
        shared().put("paid_ceiling", job, {"job": job}, 6 * 3600)


def reached() -> list[str]:
    """Kinds of work whose all-guests ceiling was reached in the last hours (for the owner's alerts)."""
    return sorted(k for k, _ in shared().items("paid_ceiling"))


def cut(value: Any, size: int) -> str:
    return str(value or "")[:size]
