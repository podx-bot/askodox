"""One place for "how much paid work may this caller ask for" (full audit, owner 2026-12-28).

Voice, photo reading, listening, web search and maps cost ASKODOX money each time. Many of these doors are open to people
who have not signed in (guests may try the app, and every phone in use sends some of these calls without its sign-in), so
"please sign in" is not the answer; a limit is. Each kind of work has one row in `CAPS`:

* a signed-in person is counted by the person, never by the address;
* a guest is counted by the address, for a minute and for a day;
* all guests together have one ceiling for an hour and one for a day, so a thousand addresses cannot empty the account
  either.

THE SHOP'S PAYMENT VOICE ("pay"). The phones in use ask for it without a sign-in (AskodoxPaymentAlerts.kt, CloudVoice.fetch),
so it is known by how that part asks (`payment_voice`) and has a row nobody else uses up. The numbers are what a counter
really speaks: one payment is the payer's name (about 35 letters), the amount (about 12) and the shop's own words, and
only what NO phone ever heard before is paid for; 60 letters a payment is more than any sentence needs on average.
  a usual shop, 150 payments a day           at most   9,000 letters
  the busiest counter, 1,000 payments a day  at most  60,000 letters; its busiest minute, 15 payments: 900
  a new phone in a language nobody used yet   once about 7,000 (number words and fixed words, one after the other)
A counter that reports its payments with its sign-in (`counter_here`: every shop's phone does, all day) has the row of a
signed-in person, 200,000 a day: the busiest counter three times over, or some twenty usual shops behind one address of the
mobile net. It is also never counted with "all guests together", so a flood of strangers cannot take the voice from a shop.
An address nobody signed in from may have 70,000 a day: a busy day of a person's own phone is about 1,000, and also the
busiest counter with a new phone still fits before its first report. Refused = the phone's own voice says the payment; it is
never silent.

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

# minute / day for a signed-in person, minute / day for one guest address, hour / day for all guests together.
# The voice rows count letters that really go to the voice company (a line already kept costs nothing); the rest count calls.
CAPS: Dict[str, Dict[str, int]] = {
    # Answers read aloud: about 400 letters each, so a guest hears about 100 a day (his phone's own voice after that).
    "say": {"minute": 15_000, "day": 200_000, "guest_minute": 6_000, "guest_day": 40_000, "guests_hour": 80_000, "guests_day": 200_000},
    # Short lines of the pages: their own row, so long texts can never silence them.
    "say_short": {"minute": 15_000, "day": 100_000, "guest_minute": 6_000, "guest_day": 30_000, "guests_hour": 60_000, "guests_day": 150_000},
    # The payment voice of a shop's phone: see above.
    "pay": {"minute": 15_000, "day": 200_000, "guest_minute": 10_000, "guest_day": 70_000, "guests_hour": 150_000, "guests_day": 400_000},
    # A page line said for the FIRST time, in the best (dearest) voice; from then on it is kept and played to everybody for
    # nothing. A new page has two or three lines of about 100 letters: 80 new lines a day for one address, 400 for all guests.
    "guide": {"minute": 4_000, "day": 12_000, "guest_minute": 3_000, "guest_day": 8_000, "guests_hour": 20_000, "guests_day": 40_000},
    "listen": {"minute": 40, "day": 1500, "guest_minute": 30, "guest_day": 600, "guests_hour": 4000, "guests_day": 15_000},
    "read": {"minute": 30, "day": 500, "guest_minute": 20, "guest_day": 200, "guests_hour": 1500, "guests_day": 6000},
    "search": {"minute": 40, "day": 1500, "guest_minute": 40, "guest_day": 600, "guests_hour": 2500, "guests_day": 10_000},
    "map": {"minute": 60, "day": 2000, "guest_minute": 30, "guest_day": 800, "guests_hour": 4000, "guests_day": 15_000},
    "ask": {"minute": 40, "day": 1000, "guest_minute": 30, "guest_day": 400, "guests_hour": 3000, "guests_day": 12_000},
    "deep": {"minute": 10, "day": 200, "guest_minute": 3, "guest_day": 5, "guests_hour": 60, "guests_day": 250},
}
SHORT_LINE = 160
PAY_LINE = 300         # the longest payment sentence ("a message came, it is not sure ...") with a long name
COUNTER_FOR = 86_400   # seconds an address counts as a shop's counter after its phone reported something signed in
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
    place = rate_limit.client_key(request)
    address = f"a:{place}"
    counter = job == "pay" and bool(shared().get("paid_counter", place))
    _add(job, address, units, row["minute" if counter else "guest_minute"], 60, WAIT)
    _add(job, address, units, row["day" if counter else "guest_day"], 86_400, SIGN_IN)
    if counter:
        return ""
    try:
        _add(job, "*", units, row["guests_hour"], 3600, SIGN_IN)
        _add(job, "*", units, row["guests_day"], 86_400, SIGN_IN)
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


def payment_voice(request: Request, *, text: str, engine: str, voice: str, purpose: str, words: bool) -> bool:
    """Is this the payment voice of a shop's (or a person's) phone? It is the only caller that asks for the one voice by its
    old name, locked, for one short sentence; the app's other voices are asked for by Dart and say "automatic". Somebody who
    imitates it gets no more than this row gives one address."""
    agent = str(getattr(request, "headers", {}).get("user-agent") or "").strip().lower()
    return (engine == "elevenlabs" and voice == "female" and not purpose and not words and len(text) <= PAY_LINE
            and not agent.startswith("dart"))


def counter_here(request: Request) -> None:
    """A shop's phone just reported a payment (or that it hears them) with its sign-in: its address is a real counter."""
    shared().put("paid_counter", rate_limit.client_key(request), 1, COUNTER_FOR)


def _tell(job: str) -> None:
    """All guests together reached the ceiling: somebody is misusing it, or real people came. The owner should know."""
    if not shared().add_up("paid:told", job, 1, 3600, limit=1):
        print(f"ASKODOX PAID CEILING job={job} reached by guests", flush=True)
        shared().put("paid_ceiling", job, {"job": job}, 6 * 3600)


def reached() -> list[str]:
    """Kinds of work whose all-guests ceiling was reached in the last hours (for the owner's alerts)."""
    return sorted(k for k, _ in shared().items("paid_ceiling"))


def cut(value: Any, size: int) -> str:
    return str(value or "")[:size]
