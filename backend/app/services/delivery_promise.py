"""When will it reach me? -- one honest time for every order (owner 2026-12-11, marketplace gaps).

* ``promise`` (pure on the database it is given): the shop's own hours (the order rules it SAID: "no orders before
  9", "no orders after 10 pm"; else 09:00-21:00), the time its kind of shop needs to make / pack the order, and the
  straight-line trip at ``trip_live.FALLBACK_KMPH``. A time outside the hours moves to the next opening.
* Never invented: a shop that does not deliver there (its own km rule / "no delivery"), a far parcel (courier) and
  shops whose work has no fixed time (tailor, repair, salon, clinic, tuition) say "the shop will tell you".
* ``describe`` turns the saved time into the buyer's words (Telugu + English), with "today" / "tomorrow".
"""
from __future__ import annotations

import re
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Optional

IST = timezone(timedelta(hours=5, minutes=30))
DEFAULT_OPEN, DEFAULT_CLOSE = "09:00", "21:00"
COURIER_KM = 25.0  # farther than this goes by courier: the shop tells the days
PREP_MINUTES = {"restaurant": 30, "kirana": 20, "supermarket": 20, "bakery": 20, "vegetables": 15, "meat_fish": 25,
                "pharmacy": 15, "clothing": 20, "electronics": 20, "jewellery": 30, "hardware": 25, "wholesale": 45,
                "general": 20}
ASK_SHOP = ("salon", "repair", "tailor", "clinic", "tuition", "services")  # no fixed time: the shop says it


def _hhmm(value: str) -> Optional[tuple]:
    m = re.fullmatch(r"([01]\d|2[0-3]):([0-5]\d)", str(value or ""))
    return (int(m.group(1)), int(m.group(2))) if m else None


def _profile_hours(text: str) -> Optional[tuple]:
    """'9:00 AM - 9:00 PM' -> ('09:00', '21:00'); anything else -> None."""
    found = re.findall(r"(\d{1,2})(?::(\d{2}))?\s*([AaPp][Mm])", str(text or ""))
    if len(found) != 2:
        return None
    out = []
    for h, m, ap in found:
        hour = int(h) % 12 + (12 if ap.lower() == "pm" else 0)
        out.append(f"{hour:02d}:{int(m or 0):02d}")
    return out[0], out[1]


def shop_hours(conn: sqlite3.Connection, business_id: str) -> tuple:
    open_, close = "", ""
    try:
        row = conn.execute("SELECT open_from, close_after FROM pos_order_rules WHERE business_id = ?", (business_id,)).fetchone()
        if row:
            open_, close = row["open_from"] or "", row["close_after"] or ""
    except sqlite3.OperationalError:
        pass
    if not (open_ and close):
        try:
            import json

            prof = conn.execute("SELECT data FROM shop_profiles WHERE business_id = ?", (business_id,)).fetchone()
            hours = _profile_hours(json.loads(prof["data"]).get("hours", "")) if prof else None
            if hours:
                open_, close = open_ or hours[0], close or hours[1]
        except (sqlite3.OperationalError, ValueError, TypeError, AttributeError):
            pass
    return open_ or DEFAULT_OPEN, close or DEFAULT_CLOSE


def _rules(conn: sqlite3.Connection, business_id: str) -> Dict[str, Any]:
    try:
        row = conn.execute("SELECT max_km, no_delivery FROM pos_order_rules WHERE business_id = ?", (business_id,)).fetchone()
    except sqlite3.OperationalError:
        row = None
    return {"max_km": row["max_km"] if row else None, "no_delivery": bool(row["no_delivery"]) if row else False}


def next_open(at: datetime, open_: str, close: str) -> datetime:
    """``at`` if the shop is open then, else the next opening (IST hours)."""
    o, c = _hhmm(open_) or (9, 0), _hhmm(close) or (21, 0)
    local = at.astimezone(IST)
    start = local.replace(hour=o[0], minute=o[1], second=0, microsecond=0)
    end = local.replace(hour=c[0], minute=c[1], second=0, microsecond=0)
    if end <= start:  # open past midnight
        end += timedelta(days=1)
    if local < start:
        return start.astimezone(timezone.utc)
    if local > end:
        return (start + timedelta(days=1)).astimezone(timezone.utc)
    return at


def promise(conn: sqlite3.Connection, business_id: str, kind: str, now: datetime,
            km: Optional[float] = None, at_shop: bool = False) -> Dict[str, Any]:
    """-> {"by": ISO time (UTC) or None, "how": delivery | pickup | table | ask_shop | courier | no_delivery}.
    ``at_shop``: the shop took this order in person, so it is open whatever its usual hours say (a counter parcel at
    9:30 PM was promised for the next morning and never moved, 2026-12-16)."""
    biz = conn.execute("SELECT template FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
    template = (biz["template"] if biz else "") or "general"
    if template in ASK_SHOP:
        return {"by": None, "how": "ask_shop"}
    rules = _rules(conn, business_id)
    if kind == "delivery":
        if rules["no_delivery"] or (rules["max_km"] and km is not None and km > float(rules["max_km"])):
            return {"by": None, "how": "no_delivery"}
        if km is not None and km > COURIER_KM:
            return {"by": None, "how": "courier"}
    open_, close = shop_hours(conn, business_id)
    start = now if at_shop else next_open(now, open_, close)
    ready = start + timedelta(minutes=PREP_MINUTES.get(template, 20))
    if kind == "delivery":
        from app.services.trip_live import FALLBACK_KMPH

        trip = (km if km is not None else 3.0) / FALLBACK_KMPH * 60  # no pin = a town trip (about 3 km)
        ready += timedelta(minutes=int(round(trip)) + 5)
        return {"by": _round5(ready).isoformat(), "how": "delivery"}
    return {"by": _round5(ready).isoformat(), "how": "table" if kind == "dine_in" else "pickup"}


def _round5(at: datetime) -> datetime:
    """Up to the next 5 minutes (a promise is never earlier than the work)."""
    extra = (5 - at.minute % 5) % 5
    return (at + timedelta(minutes=extra)).replace(second=0, microsecond=0)


def describe(by: Optional[str], how: str, now: datetime) -> Dict[str, Any]:
    """The buyer's line: 'ఈరోజు 6:30 PM లోపు మీ దగ్గరకు' / 'Reaches you by 6:30 PM today'."""
    if how in ("ask_shop", "courier", "no_delivery") or not by:
        te = {"no_delivery": "ఈ షాప్ ఇక్కడికి డెలివరీ చేయదు. షాప్ చెప్తుంది.",
              "courier": "కొరియర్‌లో వస్తుంది. ఎన్ని రోజులో షాప్ చెప్తుంది."}.get(how, "సమయం షాప్ చెప్తుంది.")
        en = {"no_delivery": "This shop does not deliver here. The shop will tell you.",
              "courier": "Comes by courier. The shop will tell you the days."}.get(how, "The shop will tell you the time.")
        return {"by": None, "how": how, "te": te, "en": en}
    try:
        at = datetime.fromisoformat(by).astimezone(IST)
    except (TypeError, ValueError):
        return {"by": None, "how": how, "te": "సమయం షాప్ చెప్తుంది.", "en": "The shop will tell you the time."}
    today = now.astimezone(IST).date()
    clock = at.strftime("%I:%M %p").lstrip("0")
    day_te, day_en = ("ఈరోజు", "today") if at.date() == today else (
        ("రేపు", "tomorrow") if at.date() == today + timedelta(days=1) else (at.strftime("%d %b"), at.strftime("%d %b")))
    if how == "delivery":
        te, en = f"{day_te} {clock} లోపు మీ దగ్గరకు వస్తుంది", f"Reaches you by {clock} {day_en}"
    elif how == "table":
        te, en = f"{day_te} {clock} కి టేబుల్‌కి వస్తుంది", f"At your table by {clock} {day_en}"
    else:
        te, en = f"{day_te} {clock} కి సిద్ధం, వచ్చి తీసుకోండి", f"Ready for pickup by {clock} {day_en}"
    return {"by": by, "how": how, "te": te, "en": en}
