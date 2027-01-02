"""Document due-date reminders (owner 2026-12-11, marketplace gap 5).

A photo of a policy / RC / PUC / licence / bill / rent receipt / fee slip -> what it is, its last 4 digits (never the
whole number), the due or renewal date and the amount. The person sees an అవును / సరిచెయ్యి / కాదు card listing exactly what will
be KEPT; only their yes saves it (``me_due_reminders``). The reminder push comes on the marked days before the due date
(30, 7, 1 for insurance / vehicle papers; 3, 1 and the day itself for bills), at 9 AM India time or later, with
"కట్టాను" (paid -> the next date moves by its "every") and "ఇక గుర్తు చేయొద్దు" (stop; owner 2026-12-20: no ఆపు).

Nothing is paid here and no partner is contacted; dates are only what is printed (never worked out by the model).
"""
from __future__ import annotations

import re
import sqlite3
import uuid
from datetime import date, datetime, time, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple

from app.database.columns import add_columns

IST = timezone(timedelta(hours=5, minutes=30))
KINDS = ("insurance", "vehicle_rc", "puc", "licence", "electricity", "water", "gas", "phone", "rent", "school_fee",
         "loan_emi", "tax", "subscription", "other")
REMEMBER = "remember"  # nothing to pay: tablets, a visit to the doctor, a service (keep_talk.py); ``times`` of a day, on ``days`` of the week
LONG_KINDS = ("insurance", "vehicle_rc", "puc", "licence", "tax")
EVERY = ("", "day", "week", "month", "quarter", "half_year", "year")
KIND_TE = {"insurance": "ఇన్సూరెన్స్", "vehicle_rc": "వాహన RC", "puc": "PUC", "licence": "లైసెన్స్",
           "electricity": "కరెంట్ బిల్", "water": "నీళ్ల బిల్", "gas": "గ్యాస్", "phone": "ఫోన్ బిల్", "rent": "అద్దె",
           "school_fee": "స్కూల్ ఫీజు", "loan_emi": "EMI", "tax": "పన్ను", "subscription": "సబ్‌స్క్రిప్షన్", "other": "కట్టాల్సింది",
           REMEMBER: "గుర్తు"}
MAX_PER_USER = 60
SEND_FROM_HOUR = 9

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS me_due_reminders (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, kind TEXT NOT NULL,"
    " title TEXT NOT NULL DEFAULT '', last4 TEXT NOT NULL DEFAULT '', due_on TEXT NOT NULL, amount_paise INTEGER,"
    " every TEXT NOT NULL DEFAULT '', marks TEXT NOT NULL, sent TEXT NOT NULL DEFAULT '', status TEXT NOT NULL DEFAULT"
    " 'on', created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_me_due_user ON me_due_reminders(user_id, status)",
)
COLUMNS = (("me_due_reminders", "told_at", "TEXT NOT NULL DEFAULT ''"),  # when a push was last handed over
           ("me_due_reminders", "remind_at", "TEXT NOT NULL DEFAULT ''"),  # the person's own moment (India time); then no marked days
           ("me_due_reminders", "lang", "TEXT NOT NULL DEFAULT ''"),
           ("me_due_reminders", "open_on", "TEXT NOT NULL DEFAULT ''"),  # a round that went by without "paid": the next one is on already
           ("me_due_reminders", "times", "TEXT NOT NULL DEFAULT ''"),  # remember: "08:00,20:00" of each of its days
           ("me_due_reminders", "days", "TEXT NOT NULL DEFAULT ''"))  # remember, every week: "0,2,4" = Monday, Wednesday, Friday
LATE = timedelta(days=2)  # a moment missed while the server was off is still told
LATE_REMEMBER = timedelta(hours=2)  # the morning tablets are not told at night

_DAYS = (("సోమవారం", "మంగళవారం", "బుధవారం", "గురువారం", "శుక్రవారం", "శనివారం", "ఆదివారం"),
         ("सोमवार", "मंगलवार", "बुधवार", "गुरुवार", "शुक्रवार", "शनिवार", "रविवार"),
         ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"))
_MONTHS = (("జనవరి", "ఫిబ్రవరి", "మార్చి", "ఏప్రిల్", "మే", "జూన్", "జూలై", "ఆగస్టు", "సెప్టెంబర్", "అక్టోబర్", "నవంబర్", "డిసెంబర్"),
           ("जनवरी", "फ़रवरी", "मार्च", "अप्रैल", "मई", "जून", "जुलाई", "अगस्त", "सितंबर", "अक्टूबर", "नवंबर", "दिसंबर"),
           ("January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"))


def day_words(day: date, at: int) -> str:
    """``at`` 0 Telugu, 1 Hindi, 2 English: "ఆదివారం, జనవరి 3"."""
    week, month = _DAYS[at][day.weekday()], _MONTHS[at][day.month - 1]
    return f"{week}, {month} {day.day}" if at != 1 else f"{week}, {day.day} {month}"


def time_words(when: time, at: int) -> str:
    clock = f"{(when.hour % 12) or 12}" + (f":{when.minute:02d}" if when.minute else "")
    part = 0 if 4 <= when.hour < 12 else 1 if 12 <= when.hour < 16 else 2 if 16 <= when.hour < 19 else 3
    if at == 2:
        return f"{clock} {'am' if when.hour < 12 else 'pm'}"
    names = (("ఉదయం", "మధ్యాహ్నం", "సాయంత్రం", "రాత్రి"), ("सुबह", "दोपहर", "शाम", "रात"))[at]
    return f"{names[part]} {clock} {('గంటలకు', 'बजे')[at]}"

PROMPT = (
    "You read a photo of ONE paper a person must pay or renew on time (insurance policy, vehicle RC, PUC, driving "
    "licence, electricity / water / gas / phone bill, rent receipt, school fee slip, loan EMI letter, tax notice). "
    "Return ONLY JSON: {\"kind\": one of " + ", ".join(KINDS) + ", \"title\": short name as printed (insurer / board / "
    "school), \"number\": the policy / account / consumer / vehicle number as printed or null, \"due_on\": "
    "\"YYYY-MM-DD\" the printed due / expiry / renewal date or null, \"amount\": the printed amount due in rupees or "
    "null, \"every\": \"month\"|\"quarter\"|\"half_year\"|\"year\"|\"\" only when printed}. A value not clearly "
    "printed is null -- NEVER guess a date."
)


class DueError(Exception):
    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _iso(value: Any) -> Optional[str]:
    text = str(value or "").strip()
    m = re.fullmatch(r"(\d{4})-(\d{2})-(\d{2})", text)
    if not m:
        m2 = re.fullmatch(r"(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})", text)
        if not m2:
            return None
        y, mo, d = int(m2.group(3)), int(m2.group(2)), int(m2.group(1))
    else:
        y, mo, d = int(m.group(1)), int(m.group(2)), int(m.group(3))
    try:
        return date(y, mo, d).isoformat()
    except ValueError:
        return None


def last4(number: Any) -> str:
    digits = re.sub(r"[^0-9A-Za-z]", "", str(number or ""))
    return digits[-4:].upper() if len(digits) >= 4 else ""


def default_marks(kind: str) -> List[int]:
    return [30, 7, 1] if kind in LONG_KINDS else [3, 1, 0]


def clean(payload: Any) -> Dict[str, Any]:
    """The model's answer -> the card (only printed facts; the whole number is cut to its last 4)."""
    raw = payload if isinstance(payload, dict) else {}
    kind = str(raw.get("kind") or "other")
    kind = kind if kind in KINDS else "other"
    try:
        amount = int(round(float(raw.get("amount")) * 100)) if raw.get("amount") not in (None, "") else None
    except (TypeError, ValueError):
        amount = None
    if amount is not None and not 0 < amount <= 1_00_00_000_00:
        amount = None
    every = str(raw.get("every") or "")
    title = re.sub(r"\d{5,}", "", " ".join(str(raw.get("title") or "").split()))[:60]
    due = _iso(raw.get("due_on"))
    return {"kind": kind, "kind_te": KIND_TE[kind], "title": title, "last4": last4(raw.get("number")), "due_on": due,
            "amount_paise": amount, "every": every if every in EVERY else "", "marks": default_marks(kind),
            "read": bool(due)}


def read_paper(image_service: Any, photos: Sequence[Tuple[bytes, str]]) -> Dict[str, Any]:
    if not photos or image_service is None:
        return clean({})
    try:
        if getattr(image_service, "anthropic_api_key", "") and hasattr(image_service, "_analyze_claude_many"):
            return clean(image_service._analyze_claude_many(PROMPT, list(photos)[:2]))
        if hasattr(image_service, "analyze_with_prompt"):
            payload, _ = image_service.analyze_with_prompt(list(photos)[:2], PROMPT, fast=True)
            return clean(payload)
    except Exception:
        pass
    return clean({})


def _next(due: date, every: str) -> Optional[date]:
    if every in ("day", "week"):
        return due + timedelta(days=7 if every == "week" else 1)
    months = {"month": 1, "quarter": 3, "half_year": 6, "year": 12}.get(every)
    if not months:
        return None
    from app.services.pos_memberships import add_months

    return add_months(due, months)


def next_moment(times: Sequence[str], every: str, start: date, after: datetime, days: Sequence[int] = ()) -> Optional[datetime]:
    """The first moment after ``after`` of something that comes at ``times`` of its days: the days are counted from ``start`` (every month = the same day of
    the month as ``start``), or are the ``days`` of each week. None = it is over."""
    clocks = sorted(time(*map(int, t.split(":"))) for t in times)
    after = after.astimezone(IST)
    if days:
        days_to_see = [max(start, after.date()) + timedelta(days=n) for n in range(8)]
        days_to_see = [d for d in days_to_see if d.weekday() in days]
    elif every in ("day", "week"):
        step = 7 if every == "week" else 1
        gone = max(0, (after.date() - start).days // step)
        days_to_see = [start + timedelta(days=step * (gone + n)) for n in range(2)]
    elif every:
        from app.services.pos_memberships import add_months

        months = {"month": 1, "quarter": 3, "half_year": 6, "year": 12}[every]
        gone = max(0, ((after.year - start.year) * 12 + after.month - start.month) // months - 1)
        # Counted from the first day each time: the 31st stays the 31st after a short month.
        days_to_see = [add_months(start, months * (gone + n)) for n in range(4)]
    else:
        days_to_see = [start]
    return next((when for day in days_to_see for clock in clocks for when in (datetime.combine(day, clock, IST),) if when > after), None)


def _forward(row: Any, today: date) -> Tuple[Optional[date], str]:
    """The next date of a repeating one that is not over, and its own moment moved by as many days."""
    due = date.fromisoformat(row["due_on"])
    nxt = _next(due, row["every"])
    while nxt and nxt < today:
        nxt = _next(nxt, row["every"])
    own = row["remind_at"]
    if nxt and own:
        own = (datetime.fromisoformat(own) + (nxt - due)).isoformat(timespec="minutes")
    return nxt, own


def card(read: Dict[str, Any]) -> Dict[str, Any]:
    """What the అవును / సరిచెయ్యి / కాదు card says will be kept (nothing is saved before the yes)."""
    if not read.get("due_on"):
        return {**read, "reply": "ఫోటోలో తేదీ కనిపించలేదు. తేదీ ఉన్న భాగం దగ్గరగా ఇంకో ఫోటో తీయండి, లేదా తేదీ టైప్ చేయండి."}
    keep = [read["kind_te"]] + ([read["title"]] if read["title"] else []) + \
        ([f"చివరి 4: {read['last4']}"] if read["last4"] else []) + [f"తేదీ {read['due_on']}"] + \
        ([f"₹{read['amount_paise'] / 100:g}"] if read.get("amount_paise") else [])
    days = ", ".join(f"{m} రోజుల ముందు" if m else "ఆ రోజు" for m in read["marks"])
    return {**read, "keeps": keep,
            "reply": f"ఇవి మాత్రమే ఉంచుతాను: {' · '.join(keep)}. {days} గుర్తు చేస్తాను. సేవ్ చేయనా? అవును / సరిచెయ్యి / కాదు"}


class DueReminders:
    def __init__(self, db_path: str, *, notify: Optional[Callable[..., Any]] = None,
                 clock: Optional[Callable[[], datetime]] = None) -> None:
        self.db_path = db_path
        self.notify = notify or (lambda *a, **k: None)
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        with self._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            add_columns(conn, COLUMNS)

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=30)
        conn.row_factory = sqlite3.Row
        return conn

    @staticmethod
    def _view(row: Any) -> Dict[str, Any]:
        out = DueReminders._plain(row)
        if row["kind"] == REMEMBER:
            from app.services.keep_talk import when_words

            out.update({f"when_{lang}": when_words(out, at) for at, lang in enumerate(("te", "hi", "en"))})  # "every day, 8 am, 8 pm", for its page
        return out

    @staticmethod
    def _plain(row: Any) -> Dict[str, Any]:
        return {"id": row["id"], "kind": row["kind"], "kind_te": KIND_TE.get(row["kind"], ""), "title": row["title"],
                "last4": row["last4"], "due_on": row["due_on"], "amount_paise": row["amount_paise"],
                "every": row["every"], "marks": [int(m) for m in row["marks"].split(",") if m != ""],
                "status": row["status"], "remind_at": row["remind_at"], "times": [t for t in row["times"].split(",") if t],
                "days": [int(d) for d in row["days"].split(",") if d]}

    def mine(self, user: str) -> List[Dict[str, Any]]:
        with self._connect() as conn:
            return [self._view(r) for r in conn.execute(
                "SELECT * FROM me_due_reminders WHERE user_id = ? AND status = 'on' ORDER BY due_on", (user,))]

    def save(self, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        kind = str(data.get("kind") or "other")
        if kind not in KINDS:
            raise DueError(400, "kind", "Unknown kind of paper.")
        due = _iso(data.get("due_on"))
        if not due:
            raise DueError(400, "due_on", "Give the due date (YYYY-MM-DD).")
        every = str(data.get("every") or "")
        if every not in EVERY:
            raise DueError(400, "every", "every must be month, quarter, half_year, year or empty.")
        marks = sorted({int(m) for m in (data.get("marks") or default_marks(kind)) if str(m).isdigit() and int(m) <= 60},
                       reverse=True)[:4] or default_marks(kind)
        own = str(data.get("remind_at") or "")  # the person said the moment themselves: that one only
        if own:
            try:
                own = datetime.fromisoformat(own).astimezone(IST).isoformat(timespec="minutes")
            except ValueError:
                raise DueError(400, "remind_at", "Give the reminder time.") from None
            marks = []
        amount = data.get("amount_paise")
        amount = int(amount) if isinstance(amount, (int, float)) and 0 < amount <= 1_00_00_000_00 else None
        now = self.clock().isoformat()
        with self._connect() as conn:
            if conn.execute("SELECT COUNT(*) FROM me_due_reminders WHERE user_id = ? AND status = 'on'",
                            (user,)).fetchone()[0] >= MAX_PER_USER:
                raise DueError(409, "too_many", f"At most {MAX_PER_USER} reminders. Stop an old one first.")
            rid = f"due_{uuid.uuid4().hex[:16]}"
            conn.execute("INSERT INTO me_due_reminders (id, user_id, kind, title, last4, due_on, amount_paise, every,"
                         " marks, created_at, updated_at, remind_at, lang) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)",
                         (rid, user, kind, re.sub(r"\d{5,}", "", str(data.get("title") or ""))[:60],
                          last4(data.get("last4")), due, amount, every, ",".join(map(str, marks)), now, now, own, str(data.get("lang") or "")[:2]))
            row = conn.execute("SELECT * FROM me_due_reminders WHERE id = ?", (rid,)).fetchone()
        return {**self._view(row), "reply": f"సరే. {KIND_TE[kind]} {due} కి గుర్తు చేస్తాను."}

    def remember(self, user: str, title: str, times: Sequence[str], start: date, every: str = "", days: Sequence[int] = (), lang: str = "") -> Dict[str, Any]:
        """Something to be told of at its times (nothing to pay): the next moment stands in ``remind_at`` and moves on after each push."""
        when = next_moment(times, every, start, self.clock(), days)
        if when is None:
            raise DueError(400, "remind_at", "That time is already over.")
        now = self.clock().isoformat()
        with self._connect() as conn:
            if conn.execute("SELECT COUNT(*) FROM me_due_reminders WHERE user_id = ? AND status = 'on'", (user,)).fetchone()[0] >= MAX_PER_USER:
                raise DueError(409, "too_many", f"At most {MAX_PER_USER} reminders. Stop an old one first.")
            rid = f"due_{uuid.uuid4().hex[:16]}"
            conn.execute("INSERT INTO me_due_reminders (id, user_id, kind, title, due_on, every, marks, created_at, updated_at, remind_at, lang, times, days, open_on)"
                         " VALUES (?,?,?,?,?,?,'',?,?,?,?,?,?,?)",
                         (rid, user, REMEMBER, re.sub(r"\d{5,}", "", title)[:60], when.date().isoformat(), every, now, now, when.isoformat(timespec="minutes"), lang[:2],
                          ",".join(sorted(times)), ",".join(map(str, sorted(set(days)))), start.isoformat()))
            return self._view(conn.execute("SELECT * FROM me_due_reminders WHERE id = ?", (rid,)).fetchone())

    def _move_on(self, conn: sqlite3.Connection, row: sqlite3.Row, now: datetime) -> None:
        nxt = next_moment(row["times"].split(","), row["every"], date.fromisoformat(row["open_on"]), now, [int(d) for d in row["days"].split(",") if d])
        conn.execute("UPDATE me_due_reminders SET remind_at = ?, due_on = ?, status = ?, sent = '' WHERE id = ?",
                     (nxt.isoformat(timespec="minutes") if nxt else row["remind_at"], nxt.date().isoformat() if nxt else row["due_on"], "on" if nxt else "done", row["id"]))

    def paid(self, user: str, rid: str) -> Dict[str, Any]:
        """'కట్టాను': a repeating paper moves to its next date; a one-time paper stops."""
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM me_due_reminders WHERE id = ? AND user_id = ?", (rid, user)).fetchone()
            if row is None:
                raise DueError(404, "reminder", "Reminder not found.")
            if row["kind"] == REMEMBER:  # nothing to pay: it comes at its next time as before
                return {**self._view(row), "reply": "సరే."}
            nxt, own = _forward(row, self.clock().astimezone(IST).date())
            now = self.clock().isoformat()
            if row["open_on"]:  # the round that went by is the one they paid: the next one stands as it is
                nxt = date.fromisoformat(row["due_on"])
                conn.execute("UPDATE me_due_reminders SET open_on = '', updated_at = ? WHERE id = ?", (now, rid))
            elif nxt:
                conn.execute("UPDATE me_due_reminders SET due_on = ?, sent = '', updated_at = ?, remind_at = ? WHERE id = ?",
                             (nxt.isoformat(), now, own, rid))
            else:
                conn.execute("UPDATE me_due_reminders SET status = 'done', updated_at = ? WHERE id = ?", (now, rid))
            row = conn.execute("SELECT * FROM me_due_reminders WHERE id = ?", (rid,)).fetchone()
        return {**self._view(row), "reply": f"సరే. తర్వాతి తేదీ {nxt.isoformat()}." if nxt else "సరే. ఇది పూర్తయింది."}

    def stop(self, user: str, rid: str) -> Dict[str, Any]:
        with self._connect() as conn:
            changed = conn.execute("UPDATE me_due_reminders SET status = 'stopped', updated_at = ? WHERE id = ? AND"
                                   " user_id = ?", (self.clock().isoformat(), rid, user)).rowcount
        if not changed:
            raise DueError(404, "reminder", "Reminder not found.")
        return {"id": rid, "status": "stopped", "reply": "సరే. ఇక గుర్తు చేయను."}

    def delete(self, user: str, rid: str) -> Dict[str, Any]:
        with self._connect() as conn:
            changed = conn.execute("DELETE FROM me_due_reminders WHERE id = ? AND user_id = ?", (rid, user)).rowcount
        if not changed:
            raise DueError(404, "reminder", "Reminder not found.")
        return {"id": rid, "deleted": True}

    @staticmethod
    def _marked(conn: sqlite3.Connection, today: date) -> List[sqlite3.Row]:
        # Marked as sent by the version that could not send (see below): these people were never told, so they still get it.
        if conn.execute("SELECT 1 FROM me_due_reminders WHERE sent != '' AND told_at = '' LIMIT 1").fetchone():
            conn.execute("UPDATE me_due_reminders SET sent = '' WHERE sent != '' AND told_at = ''")
        return conn.execute("SELECT * FROM me_due_reminders WHERE status = 'on' AND remind_at = '' AND due_on >= ? AND due_on <= ?",
                            (today.isoformat(), (today + timedelta(days=61)).isoformat())).fetchall()

    def send_due(self) -> Dict[str, int]:
        """Every minute: a moment the person named, at that moment; else each marked day (IST), once per mark, from 9 AM India time."""
        now = self.clock().astimezone(IST)
        today = now.date()
        sent = 0
        ready: List[Tuple[Tuple[str, str, str, str, str], str, Dict[str, str]]] = []  # the push, the row, and how the row stood before it
        with self._connect() as conn:
            for row in conn.execute("SELECT * FROM me_due_reminders WHERE status = 'on' AND kind = ? AND remind_at <= ?", (REMEMBER, now.isoformat(timespec="minutes"))).fetchall():
                when = datetime.fromisoformat(row["remind_at"])
                self._move_on(conn, row, now)
                if now - when > LATE_REMEMBER:
                    continue
                conn.execute("UPDATE me_due_reminders SET told_at = ? WHERE id = ?", (now.isoformat(), row["id"]))
                at = {"te": 0, "hi": 1}.get(row["lang"], 2)
                clock = time_words(when.time(), at)
                body = (f"{clock} గుర్తు చేయమన్నారు.", f"आपने {clock} याद दिलाने को कहा था।", f"You asked me to remind you at {clock}.")[at]
                ready.append(((row["user_id"], row["title"], body, "/me/due-reminders", f"due:{row['id']}:{row['remind_at']}"), row["id"],
                              {"remind_at": row["remind_at"], "due_on": row["due_on"], "status": "on"}))
            for row in conn.execute("SELECT * FROM me_due_reminders WHERE status = 'on' AND kind != 'remember' AND remind_at != '' AND remind_at <= ? AND remind_at > ? AND sent = ''",
                                    (now.isoformat(timespec="minutes"), (now - LATE).isoformat(timespec="minutes"))).fetchall():
                conn.execute("UPDATE me_due_reminders SET sent = 'own', told_at = ? WHERE id = ?", (now.isoformat(), row["id"]))
                at = {"te": 0, "hi": 1}.get(row["lang"], 2)
                what = row["title"] or (KIND_TE[row["kind"]] if at == 0 else ("भुगतान", "To pay")[at - 1])
                money = f"₹{row['amount_paise'] / 100:.2f}".removesuffix(".00") if row["amount_paise"] else ""
                due = day_words(date.fromisoformat(row["due_on"]), at)
                body = (f"కట్టాల్సిన రోజు {due}. కట్టేశాక ASKODOX కి చెప్పండి.", f"भुगतान का दिन {due}। चुका दें तो ASKODOX को बताइए।",
                        f"To pay on {due}. Tell ASKODOX when you have paid.")[at]
                ready.append(((row["user_id"], " · ".join(p for p in (what, money) if p), body, "/me/due-reminders", f"due:{row['id']}:{row['remind_at']}"), row["id"], {"sent": ""}))
            # The day is over and nobody said "paid": what comes every month goes on by itself.
            for row in conn.execute("SELECT * FROM me_due_reminders WHERE status = 'on' AND kind != 'remember' AND remind_at != '' AND every != '' AND due_on < ?", (today.isoformat(),)).fetchall():
                nxt, own = _forward(row, today)
                conn.execute("UPDATE me_due_reminders SET due_on = ?, remind_at = ?, open_on = ?, sent = '' WHERE id = ?", (nxt.isoformat(), own, row["due_on"], row["id"]))
            if now.hour < SEND_FROM_HOUR:
                rows = []
            else:
                rows = self._marked(conn, today)
            for row in rows:
                left = (date.fromisoformat(row["due_on"]) - today).days
                marks = [int(m) for m in row["marks"].split(",") if m != ""]
                done = set(filter(None, row["sent"].split(",")))
                due_marks = [m for m in marks if m >= left and str(m) not in done]
                if not due_marks:
                    continue
                conn.execute("UPDATE me_due_reminders SET sent = ?, told_at = ? WHERE id = ?",
                             (",".join(sorted(done | {str(m) for m in due_marks})), now.isoformat(), row["id"]))
                what = KIND_TE.get(row["kind"], "") + (f" ({row['title']})" if row["title"] else "") + \
                    (f" ···{row['last4']}" if row["last4"] else "")
                when = "ఈరోజే" if left == 0 else (f"రేపు" if left == 1 else f"{left} రోజుల్లో")
                money = f" · ₹{row['amount_paise'] / 100:g}" if row["amount_paise"] else ""
                ready.append(((row["user_id"], f"{what}: {when} గడువు", f"తేదీ {row['due_on']}{money}. కట్టాను / ఇక గుర్తు చేయొద్దు",
                               "/me/due-reminders", f"due:{row['id']}:{row['due_on']}:{min(due_marks)}"), row["id"], {"sent": row["sent"]}))
        # Only now, with the marks saved and the database free: the push writes in the same file, so sent from inside it waited 20
        # seconds for its own lock, every save on the server waited with it, and the reminder never came (full audit 2026-12-28).
        for words, rid, before in ready:
            try:
                self.notify(*words)
                sent += 1
            except Exception:  # noqa: BLE001 - this one is tried again in the next hour; the others go out
                with self._connect() as conn:
                    conn.execute(f"UPDATE me_due_reminders SET {', '.join(f'{k} = ?' for k in before)} WHERE id = ?", (*before.values(), rid))
        return {"sent": sent}
