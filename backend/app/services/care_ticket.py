"""The ticket of a complaint about an order, and its copy (owner 2027-01-01, docs/designs/complaint-copy; cases = order_care.py).

The law on online buying and selling asks three things when a customer complains: an answer within 48 hours that it came, a copy of it AS
RECORDED, and an end within one month. Here stand the number, every word of the customer with its own time, every step as it was told then,
and the two clocks. The copy is read only: who gets it from the customer can change nothing. No account of anybody is kept here; what the customer wrote
may of course name somebody, and only their own copy shows that unmasked. Our own word on the website is shorter (15 days): the clock warns on both."""
from __future__ import annotations

import secrets
import sqlite3
from calendar import monthrange
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional, Tuple

from app.services.pii_mask import mask_sensitive

IST = timezone(timedelta(hours=5, minutes=30))
SCHEMA = (
    "CREATE TABLE IF NOT EXISTS care_tickets (no TEXT PRIMARY KEY, case_id TEXT NOT NULL UNIQUE, order_id TEXT NOT NULL, business_id TEXT NOT NULL,"
    " kind TEXT NOT NULL, token TEXT NOT NULL UNIQUE, received_at TEXT NOT NULL, told_at TEXT NOT NULL DEFAULT '', seen_at TEXT NOT NULL DEFAULT '',"
    " warned INTEGER NOT NULL DEFAULT 0)",
    "CREATE INDEX IF NOT EXISTS care_tickets_order ON care_tickets (order_id)",
    "CREATE TABLE IF NOT EXISTS care_said (id INTEGER PRIMARY KEY AUTOINCREMENT, case_id TEXT NOT NULL, business_id TEXT NOT NULL, at TEXT NOT NULL, words TEXT NOT NULL,"
    " photos INTEGER NOT NULL DEFAULT 0)",
    "CREATE INDEX IF NOT EXISTS care_said_case ON care_said (case_id)",
    "CREATE TABLE IF NOT EXISTS care_steps (id INTEGER PRIMARY KEY AUTOINCREMENT, case_id TEXT NOT NULL, business_id TEXT NOT NULL, at TEXT NOT NULL, state TEXT NOT NULL,"
    " te TEXT NOT NULL, en TEXT NOT NULL, hi TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS care_steps_case ON care_steps (case_id)",
)
PROMISE_DAYS = 15  # what the website and the app promise (data_notices.GRIEVANCE); a test holds the two together
NEAR = timedelta(days=5)
MAX_SAID, MAX_WORDS = 20, 1500
# How a case ended, for the customer: te, en, hi.
ENDS: Dict[str, Tuple[str, str, str]] = {
    "the customer says it is all right": ("మీరు సరిపోయింది అన్నారు.", "You said it is settled.", "आपने कहा कि ठीक हो गया।"),
    "the customer leaves it": ("మీరు వదిలేస్తానన్నారు.", "You said to leave it.", "आपने कहा कि रहने दीजिए।"),
    "it came": ("ఆర్డర్ మీకు అందింది.", "Your order came.", "ऑर्डर आपको मिल गया।"),
    "settled by itself": ("సమస్య తీరిపోయింది.", "The trouble is over.", "समस्या ख़त्म हो गई।"),
    "no word for days after an answer": ("షాపు జవాబు ఇచ్చాక మీ జవాబు రాలేదు, అందుకే ముగించాం. తేలలేదంటే ఆర్డర్ పేజీలో మళ్ళీ చెప్పండి.",
                                          "No answer came from you after the shop's answer, so it was closed. Not settled? Tell us again on the order page.",
                                          "दुकान के जवाब के बाद आपकी बात नहीं आई, इसलिए बंद किया। बाकी हो तो ऑर्डर पेज पर फिर बताइए।"),
    "the order is gone": ("ఈ ఆర్డర్ ఇప్పుడు లేదు.", "This order no longer exists.", "यह ऑर्डर अब नहीं है।"),
    "customer_wrong": ("ఇద్దరినీ అడిగి చూశాం. షాపు చేసింది సరిగ్గానే ఉంది.", "We asked both sides. What the shop did was correct.", "हमने दोनों से पूछा। दुकान ने सही किया है।"),
}


def ensure_schema(conn: sqlite3.Connection) -> None:
    for sql in SCHEMA:
        conn.execute(sql)


def _at(value: Any) -> datetime:
    at = value if isinstance(value, datetime) else datetime.fromisoformat(str(value))
    return at if at.tzinfo else at.replace(tzinfo=timezone.utc)


def one_month(at: Any) -> datetime:
    """The same day and hour of the next month, in India (31 January -> 28 February)."""
    at = _at(at).astimezone(IST)
    year, month = at.year + at.month // 12, at.month % 12 + 1
    return at.replace(year=year, month=month, day=min(at.day, monthrange(year, month)[1]))


def our_day(at: Any) -> datetime:
    return _at(at).astimezone(IST) + timedelta(days=PROMISE_DAYS)


def level(received: Any, now: datetime) -> int:
    """How near its end an open complaint is: 1 = 5 days left of our own word, 2 = our word is over, 3 = 5 days to the law's day, 4 = over."""
    ours, law = our_day(received), one_month(received)
    return sum(now >= day for day in (ours - NEAR, ours, max(ours, law - NEAR), law))


def _one(conn: sqlite3.Connection, sql: str, args: tuple) -> Optional[Dict[str, Any]]:
    try:
        row = conn.execute(sql, args).fetchone()
    except sqlite3.OperationalError:  # a database that never had a complaint
        return None
    return dict(row) if row else None


def _all(conn: sqlite3.Connection, sql: str, args: tuple = ()) -> List[Dict[str, Any]]:
    try:
        return [dict(r) for r in conn.execute(sql, args)]
    except sqlite3.OperationalError:
        return []


# ------------------------------------------------------------------ written inside the case's own transaction --
def give(conn: sqlite3.Connection, case: Dict[str, Any], words: str, now: datetime, *, received: Any = None, photos: int = 0) -> str:
    """The customer's words go to the record; the first time the case gets its number. -> the number when it is new, else ""."""
    have = _one(conn, "SELECT no FROM care_tickets WHERE case_id = ?", (case["id"],))
    at, new = _at(received or now), ""
    if have is None:
        head = f"AD-{at.astimezone(IST):%y%m}-"
        last = conn.execute("SELECT MAX(CAST(substr(no, ?) AS INTEGER)) FROM care_tickets WHERE no LIKE ?", (len(head) + 1, head + "%")).fetchone()[0]
        new = f"{head}{int(last or 0) + 1:04d}"
        conn.execute("INSERT INTO care_tickets (no, case_id, order_id, business_id, kind, token, received_at, told_at) VALUES (?,?,?,?,?,?,?,?)",
                     (new, case["id"], case["order_id"], case["business_id"], case["kind"], secrets.token_urlsafe(18), at.isoformat(), now.isoformat()))
    words = str(words or "").replace("\x00", "").strip()[:MAX_WORDS]
    said = [r["words"] for r in conn.execute("SELECT words FROM care_said WHERE case_id = ? ORDER BY id", (case["id"],))]
    for old in said:  # a talk gives the turns it asked about together; what stands already is not written twice
        words = words[len(old) + 1:] if words.startswith(old + "\n") else words
    if (words or photos) and words not in said and len(said) < MAX_SAID:
        conn.execute("INSERT INTO care_said (case_id, business_id, at, words, photos) VALUES (?,?,?,?,?)", (case["id"], case["business_id"], at.isoformat(), words, int(photos)))
    return new


def own_words(log: List[Dict[str, Any]], words: str) -> str:
    """What the customer says in this turn of a talk, with the turns before it that were only asked about ("the curry is cold" - "which
    one?" - "the second"): three at most."""
    turns = [words]
    while len(turns) < 3 and len(log) >= 2 and log[-1]["who"] != "buyer" and str(log[-1]["text"]).rstrip().endswith("?") and log[-2]["who"] == "buyer":
        turns.insert(0, str(log[-2]["text"]))
        log = log[:-2]
    return "\n".join(turns)


def step(conn: sqlite3.Connection, case: Dict[str, Any], at: str, state: str, lines: Dict[str, str]) -> None:
    """What the customer was told, in the words of that moment. A number the shop wrote into its answer stays off it."""
    lines = {k: mask_sensitive(v) for k, v in lines.items()}
    last = conn.execute("SELECT te FROM care_steps WHERE case_id = ? ORDER BY id DESC LIMIT 1", (case["id"],)).fetchone()
    if lines["te"] and (last is None or last["te"] != lines["te"]):
        conn.execute("INSERT INTO care_steps (case_id, business_id, at, state, te, en, hi) VALUES (?,?,?,?,?,?,?)",
                     (case["id"], case["business_id"], at, state, lines["te"], lines["en"], lines["hi"]))


def of_case(conn: sqlite3.Connection, case_id: str) -> str:
    row = _one(conn, "SELECT no FROM care_tickets WHERE case_id = ?", (case_id,))
    return row["no"] if row else ""


def told_before(conn: sqlite3.Connection, order_id: str, kind: str) -> bool:
    """This trouble of this order already had its number (the clock opens a case once more when something moves on an old screen)."""
    return _one(conn, "SELECT 1 AS x FROM care_tickets WHERE order_id = ? AND kind = ?", (order_id, kind)) is not None


def without_number(conn: sqlite3.Connection) -> List[Dict[str, Any]]:
    """Told by a customer, still open, and no number yet: written before this was built, or on an old screen. The clock gives it one."""
    return _all(conn, "SELECT * FROM care_cases c WHERE c.closed_at = '' AND c.opened_by = 'customer' AND NOT EXISTS (SELECT 1 FROM care_tickets t"
                      " WHERE t.case_id = c.id) LIMIT 200")


def near_end(conn: sqlite3.Connection, now: datetime) -> List[Dict[str, Any]]:
    """Open complaints that came nearer to their end since somebody was last warned."""
    out = []
    for t in _all(conn, "SELECT t.* FROM care_tickets t JOIN care_cases c ON c.id = t.case_id AND c.closed_at = '' WHERE t.warned < 4"):
        now_at = level(t["received_at"], now)
        if now_at > t["warned"]:
            out.append({**t, "level": now_at, "left": days_left(t["received_at"], now)})
    return out


def days_left(received: Any, now: datetime) -> int:
    """Whole days to the law's day; below 0 = over."""
    return (one_month(received).date() - now.astimezone(IST).date()).days


def warning(ticket: Dict[str, Any]) -> Tuple[str, str]:
    """For our own people: the number and the days, never who it is or what was said."""
    left, no = ticket["left"], ticket["no"]
    if ticket["level"] == 4:
        return f"ఫిర్యాదు {no}: చట్టం గడువు దాటింది · The law's time is over", "ఈ రోజే ఇద్దరితో మాట్లాడి ముగించండి · Settle it today"
    title = {1: f"ఫిర్యాదు {no}: మన మాటకి 5 రోజులే", 2: f"ఫిర్యాదు {no}: మన 15 రోజులు దాటాయి", 3: f"ఫిర్యాదు {no}: చట్టం గడువుకి {left} రోజులే"}[ticket["level"]]
    return title, f"ఇంకా తేలలేదు. చట్టం ప్రకారం ఇంకా {left} రోజులు · Not settled yet, {left} days left by law"


def forget(conn: sqlite3.Connection, case_ids: List[str], *, number_too: bool) -> None:
    """The account goes: words, steps and the page go, number and days stay. The case itself goes: everything goes."""
    for cid in case_ids:
        for table in ("care_said", "care_steps"):
            try:
                conn.execute(f"DELETE FROM {table} WHERE case_id = ?", (cid,))
            except sqlite3.OperationalError:
                return
        conn.execute("DELETE FROM care_tickets WHERE case_id = ?" if number_too else "UPDATE care_tickets SET token = 'gone-' || no WHERE case_id = ?", (cid,))


# ------------------------------------------------------------------ read --
def path(token: str) -> str:
    return f"/t/care/{token}"


_MONTHS = {"te": "జనవరి ఫిబ్రవరి మార్చి ఏప్రిల్ మే జూన్ జూలై ఆగస్టు సెప్టెంబర్ అక్టోబర్ నవంబర్ డిసెంబర్".split(),
           "hi": "जनवरी फ़रवरी मार्च अप्रैल मई जून जुलाई अगस्त सितंबर अक्टूबर नवंबर दिसंबर".split(),
           "en": "January February March April May June July August September October November December".split()}
_PART = {"te": ("రా.", "ఉ.", "మ.", "సా."), "hi": ("रात", "सुबह", "दोपहर", "शाम")}


def day(value: Any, lang: str) -> str:
    at = _at(value).astimezone(IST)
    return f"{at.day} {_MONTHS[lang][at.month - 1]} {at.year}"


def clock(value: Any, lang: str) -> str:
    at = _at(value).astimezone(IST)
    time = f"{at.hour % 12 or 12}:{at.minute:02d}"
    if lang == "en":
        return f"{time} {'AM' if at.hour < 12 else 'PM'}"
    return f"{_PART[lang][0 if at.hour < 4 or at.hour >= 20 else 1 if at.hour < 12 else 2 if at.hour < 16 else 3]} {time}"


def moment(value: Any, lang: str) -> str:
    return f"{day(value, lang)}, {clock(value, lang)}"


def short(conn: sqlite3.Connection, order_id: str) -> List[Dict[str, Any]]:
    """The complaints of one order, for the customer's own page: the number, when it came, where its copy is."""
    return [{"case_id": t["case_id"], "no": t["no"], "kind": t["kind"], "open": not t["closed_at"], "path": path(t["token"]), "url": f"https://askodox.com{path(t['token'])}",
             "te": f"{t['no']} · అందింది {moment(t['received_at'], 'te')}", "en": f"{t['no']} · received {moment(t['received_at'], 'en')}"}
            for t in _all(conn, "SELECT t.*, c.closed_at FROM care_tickets t JOIN care_cases c ON c.id = t.case_id WHERE t.order_id = ? ORDER BY t.received_at, t.no", (order_id,)) if not t["token"].startswith("gone-")]


def numbers(conn: sqlite3.Connection, case_ids: List[str], now: datetime) -> Dict[str, Dict[str, Any]]:
    """For the shop's and our own lists: case -> its number and the days left."""
    if not case_ids:
        return {}
    rows = _all(conn, f"SELECT case_id, no, received_at FROM care_tickets WHERE case_id IN ({','.join('?' * len(case_ids))})", tuple(case_ids))
    return {r["case_id"]: {"ticket": r["no"], "left": days_left(r["received_at"], now)} for r in rows}


def record(conn: sqlite3.Connection, case_id: str) -> Dict[str, Any]:
    """Number, times, every word and every step of a case; {} = it has no number."""
    t = _one(conn, "SELECT * FROM care_tickets WHERE case_id = ?", (case_id,))
    if t is None:
        return {}
    return {**t, "our_day": our_day(t["received_at"]).isoformat(), "law_day": one_month(t["received_at"]).isoformat(),
            "said": _all(conn, "SELECT at, words, photos FROM care_said WHERE case_id = ? ORDER BY id", (case_id,)),
            "steps": _all(conn, "SELECT at, state, te, en, hi FROM care_steps WHERE case_id = ? ORDER BY id", (case_id,))}


def case_of(conn: sqlite3.Connection, token: str) -> str:
    """The case whose copy this link opens; "" = none."""
    row = _one(conn, "SELECT case_id FROM care_tickets WHERE token = ?", (str(token or "")[:60],)) if token and not token.startswith("gone-") else None
    return row["case_id"] if row else ""


def ended(case: Dict[str, Any]) -> Dict[str, str]:
    """How it ended, for the customer. What one of our people wrote is said to be ours, without anybody's number."""
    if case.get("outcome_words") and case["close_why"] in ("explained", "customer_wrong"):
        words = mask_sensitive(case["outcome_words"])
        return {"te": f"ASKODOX చెప్పింది: {words}", "en": f"ASKODOX wrote: {words}", "hi": f"ASKODOX ने कहा: {words}"}
    te, en, hi = ENDS.get(case["close_why"], ("ఇది ముగిసింది.", "This is closed.", "यह पूरा हो गया।"))
    return {"te": te, "en": en, "hi": hi}
