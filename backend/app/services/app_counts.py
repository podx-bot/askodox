"""How many people use ASKODOX from which town, and by which way the app was installed (owner 2026-12-29 "అవును, లెక్కపెట్టు",
docs/designs/users-and-cost section 5).

NOBODY IS IN IT. The phone finds the town's name itself in a list this server gives it, and sends that one name without its sign-in: no
person, no number, no phone's id, no point on a map, no address. The phone itself remembers that it has told (once a month a town, once an
install the way), so nothing here has to know who told. The page shows a town only from ``MIN_TOWN`` phones on.
The data notice (``data_notices`` location + ``town_counts``) and the website's privacy page tell this; the app counts only from a server that has them.
"""
from __future__ import annotations

import sqlite3
from contextlib import closing
from datetime import date, datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

from app.services.company_today import IST
from app.services.cost_report import MIN_TOWN, TOWNS

KEEP_DAYS = 400
STATES = {
    "andhra pradesh": "ఆంధ్రప్రదేశ్", "telangana": "తెలంగాణ", "karnataka": "కర్ణాటక", "tamil nadu": "తమిళనాడు", "maharashtra": "మహారాష్ట్ర",
    "odisha": "ఒడిశా", "kerala": "కేరళ",
}
OTHER = "other"
# What Play told the phone about the install, as one of these words (the phone chooses the word; the raw text never leaves it).
WAYS = ("play", "ad", "shop_link", "product_page", "partner_invite", "other", "unknown")
_TOWN = {**TOWNS, **{t: t for t in TOWNS.values()}}
_STATE = {**STATES, **{s: s for s in STATES.values()}}


def _today(now: Optional[datetime]) -> date:
    return (now or datetime.now(timezone.utc)).astimezone(IST).date()


def places() -> Dict[str, List[str]]:
    """The names a phone may look for in its own place; it sends back one of them, or "other"."""
    return {"towns": sorted(_TOWN), "states": sorted(_STATE)}


class AppCounts:
    def __init__(self, db_path: str) -> None:
        self.db_path = str(db_path)
        with closing(self._connect()) as conn:
            conn.execute("CREATE TABLE IF NOT EXISTS app_count_days (day TEXT NOT NULL, what TEXT NOT NULL, which TEXT NOT NULL, n INTEGER NOT NULL DEFAULT 0,"
                         " PRIMARY KEY (day, what, which))")
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        return sqlite3.connect(self.db_path, timeout=10)

    def _add(self, day: str, what: str, which: str) -> None:
        with closing(self._connect()) as conn:
            conn.execute("INSERT INTO app_count_days (day, what, which, n) VALUES (?, ?, ?, 1) ON CONFLICT(day, what, which) DO UPDATE SET n = n + 1",
                         (day, what, which))
            conn.commit()

    def town(self, name: str, *, now: Optional[datetime] = None) -> bool:
        """One phone, once a month. Kept under the month alone: a town beside the day it was told could be laid beside that day's one sign-up."""
        key = str(name or "").strip().casefold()
        which = _TOWN.get(key) or (f"state:{_STATE[key]}" if key in _STATE else OTHER if key == OTHER else "")
        if not which:
            return False  # a word that is not of the list is never kept
        self._add(_today(now).replace(day=1).isoformat(), "town", which)
        return True

    def installed(self, way: str, *, now: Optional[datetime] = None) -> bool:
        """One install. A phone that had the app before the counting began tells no way."""
        if way not in WAYS:
            return False
        self._add(_today(now).isoformat(), "way", way)
        return True


def report(rows: List[tuple], today: date, start: str) -> Dict[str, Any]:
    """``rows`` = (day, what, which, n). Towns by calendar month (a phone tells once a month), the ways over the period of the page."""
    def month(key: str) -> Dict[str, Any]:
        people = {which: n for day, what, which, n in rows if what == "town" and day[:7] == key}
        shown = [w for w in people if w != OTHER and people[w] >= MIN_TOWN]
        return {"month": key, "all": sum(people.values()), "rest": sum(n for w, n in people.items() if w not in shown),
                "towns": sorted(({"town": w.removeprefix("state:"), "state": w.startswith("state:"), "people": people[w]} for w in shown),
                                key=lambda t: (-t["people"], t["town"]))}

    first = today.replace(day=1)
    ways = {w: sum(n for day, what, which, n in rows if what == "way" and which == w and day >= start) for w in WAYS}
    return {"min_town": MIN_TOWN, "since": min((day for day, what, *_ in rows if what == "way"), default=None),
            "months": [month(first.isoformat()[:7]), month((first - timedelta(days=1)).isoformat()[:7])],
            "ways": [{"key": k, "n": v} for k, v in ways.items() if v]}
