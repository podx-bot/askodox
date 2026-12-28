"""Our person calls back (owner 2026-12-27: "the AI brain answers at any time; when the problem is not solved, a notification goes to the staff
and they call back"). One small book for both kinds of care: `order` = a case of order_care.py, `ticket` = a support ticket.

* Who is told: the active staff who may do support; the owner's own number when there is nobody, and with every reminder.
* The number is given to one staff member at a time, only while it is open; the route writes who saw it. Lists stay masked.
* Nobody called: reminded after 30 minutes, 2 hours and 8 hours, by day only (8 to 21 India time). Told once each (the push's own key)."""
from __future__ import annotations

import os
import re
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List

IST = timezone(timedelta(hours=5, minutes=30))
DAY = (8, 21)
REMIND = (30, 120, 480)  # minutes since it came to us, or since the last call
OLD = timedelta(days=3)  # what waits longer stands on the support desk; it does not ring for ever
KEEP_DAYS = 180
RESULTS = ("talked", "no_answer")
ROUTE = "/staff-calls"  # the app opens the staff page on its calls; an older app shows the message itself
SCHEMA = "CREATE TABLE IF NOT EXISTS call_backs (id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, ref TEXT NOT NULL, staff TEXT NOT NULL," \
         " result TEXT NOT NULL, at TEXT NOT NULL)"


def owner_user() -> str:
    digits = re.sub(r"\D", "", os.getenv("ASKODOX_OWNER_PHONE") or "")[-10:]
    return f"app-phone-{digits}" if len(digits) == 10 else ""  # the push finds the real account (PushService._person)


def people(container: Any, *, owner_too: bool = False) -> List[str]:
    """The app accounts to tell. Never empty while the owner's number is known."""
    from app.api.routes.command_center import command_center
    from app.services import governance as gov
    from app.services.support_alerts import support_staff

    try:
        out = {str(s["app_user_id"]) for s in support_staff(command_center(container).list_staff(), gov.has_permission)}
    except Exception:
        out = set()
    if (owner_too or not out) and owner_user():
        out.add(owner_user())
    return sorted(out)


def _number(text: Any) -> str:
    digits = re.sub(r"\D", "", str(text or ""))[-10:]
    return digits if len(digits) == 10 and digits[0] in "6789" else ""


def _rows(db_path: str, sql: str, args: tuple = ()) -> List[Dict[str, Any]]:
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        conn.row_factory = sqlite3.Row
        try:
            return [dict(r) for r in conn.execute(sql, args).fetchall()]
        except sqlite3.OperationalError:  # its table is made on first use
            return []


def customer(db_path: str, kind: str, ref: str) -> Dict[str, Any]:
    """{"found", "open", "phone", "user"}: phone '' = they were not signed in, or no number stands on the order."""
    if kind == "order":
        rows = _rows(db_path, "SELECT c.closed_at, o.customer_phone, o.customer_user FROM care_cases c LEFT JOIN pos_desk_orders o ON o.id = c.order_id WHERE c.id = ?", (ref,))
        if rows:
            user = str(rows[0]["customer_user"] or "")
            return {"found": True, "open": not rows[0]["closed_at"], "user": user,
                    "phone": _number(rows[0]["customer_phone"]) or (_number(user) if user.startswith(("app-phone-", "weblink-")) else "")}
    elif kind == "ticket":
        rows = _rows(db_path, "SELECT status, requester_user_id FROM support_escalations WHERE id = ?", (ref,))
        if rows:
            user = str(rows[0]["requester_user_id"] or "")
            return {"found": True, "open": rows[0]["status"] not in ("RESOLVED", "CLOSED"), "user": user, "phone": _number(user) if user.startswith("app-phone-") else ""}
    return {"found": False, "open": False, "user": "", "phone": ""}


def calls(db_path: str, kind: str, ref: str) -> List[Dict[str, Any]]:
    return _rows(db_path, "SELECT staff, result, at FROM call_backs WHERE kind = ? AND ref = ? ORDER BY id", (kind, str(ref)))


def waiting(db_path: str, now: datetime | None = None) -> List[Dict[str, Any]]:
    """Whom we should call, the longest wait first. No number and no name; what they wrote is masked."""
    from app.services import order_care
    from app.services.pii_mask import mask_sensitive

    now, out = now or datetime.now(timezone.utc), []
    for c in order_care.waiting(db_path):
        if c["who"] == "staff":
            out.append({"kind": "order", "id": c["id"], "title": c["kind_te"], "words": c["shop"], "minutes": c["minutes"]})
    for r in _rows(db_path, "SELECT id, issue, created_at FROM support_escalations WHERE status IN ('OPEN', 'IN_PROGRESS') ORDER BY created_at DESC LIMIT 100"):
        try:
            minutes = max(0, int((now - datetime.fromisoformat(r["created_at"])).total_seconds() // 60))
        except (TypeError, ValueError):
            minutes = 0
        out.append({"kind": "ticket", "id": str(r["id"]), "title": f"టికెట్ #{r['id']}", "words": mask_sensitive(str(r["issue"] or ""))[:300], "minutes": minutes})
    for w in out:
        w["calls"] = calls(db_path, w["kind"], w["id"])
        w["number"] = bool(customer(db_path, w["kind"], w["id"])["phone"])
    return sorted(out, key=lambda w: (any(c["result"] == "talked" for c in w["calls"]), -w["minutes"]))


def write(db_path: str, kind: str, ref: str, staff: str, result: str, now: datetime | None = None) -> int:
    """How many times they did not pick up so far."""
    if result not in RESULTS:
        raise ValueError("result")
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        conn.execute(SCHEMA)
        conn.execute("INSERT INTO call_backs(kind, ref, staff, result, at) VALUES(?,?,?,?,?)", (kind, str(ref), staff[:60], result, (now or datetime.now(timezone.utc)).isoformat()))
        missed = conn.execute("SELECT COUNT(*) FROM call_backs WHERE kind = ? AND ref = ? AND result = 'no_answer'", (kind, str(ref))).fetchone()[0]
        conn.commit()
    return int(missed)


def remind(db_path: str, tell: Callable[[str, str, str], None], now: datetime | None = None) -> int:
    """`tell(title, body, key)`; the same key is told once. Nobody spoke with them yet -> our people are reminded."""
    now = now or datetime.now(timezone.utc)
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        conn.execute(SCHEMA)
        conn.execute("DELETE FROM call_backs WHERE at < ?", ((now - timedelta(days=KEEP_DAYS)).isoformat(),))
        conn.commit()
    if not DAY[0] <= now.astimezone(IST).hour < DAY[1]:
        return 0
    since = (now - OLD).isoformat()
    waits = [("order", r["id"], r["task_at"]) for r in _rows(db_path, "SELECT id, task_at FROM care_cases WHERE closed_at = '' AND task_at > ?", (since,))]
    waits += [("ticket", str(r["id"]), r["created_at"]) for r in _rows(db_path, "SELECT id, created_at FROM support_escalations WHERE status = 'OPEN' AND first_response_at IS NULL"
                                                                       " AND created_at > ? AND requester_user_id LIKE 'app-phone-%'", (since,))]
    told = 0
    for kind, ref, began in waits:
        done = calls(db_path, kind, ref)
        if any(c["result"] == "talked" and c["at"] >= began for c in done):
            continue
        last = max([began, *(c["at"] for c in done)])
        try:
            minutes = (now - datetime.fromisoformat(last)).total_seconds() / 60
        except (TypeError, ValueError):
            continue
        step = sum(1 for m in REMIND if minutes >= m)
        if step:
            name = f"ఆర్డర్ సమస్య {ref[-5:]}" if kind == "order" else f"టికెట్ #{ref}"
            tell(f"{name}: కస్టమర్ మన కాల్ కోసం చూస్తున్నారు", "ఇంకా ఎవరూ మాట్లాడలేదు. తెరిచి కాల్ చేయండి.", f"callback:{kind}:{ref}:{last[:19]}:{step}")
            told += 1
    return told


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """Holds no number and no words, but which case was whose: goes with the account."""
    for sql in ("DELETE FROM call_backs WHERE kind = 'order' AND ref IN (SELECT c.id FROM care_cases c JOIN pos_desk_orders o ON o.id = c.order_id WHERE o.customer_user = ?)",
                "DELETE FROM call_backs WHERE kind = 'ticket' AND ref IN (SELECT CAST(id AS TEXT) FROM support_escalations WHERE requester_user_id = ?)"):
        try:
            conn.execute(sql, (user,))
        except sqlite3.OperationalError:
            pass
