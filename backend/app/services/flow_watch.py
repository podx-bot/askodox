"""Manager agent watch over flows (owner 2026-12-22, design docs/designs/agents-chat-first/ sections 11-12, binding).

Everyone who joins must get their setup finished by itself -- an agent watches, not an admin every day. A FLOW is
data (`FLOWS`): ordered steps, each with a done-check that is a plain database FACT (no model call, no cost). The job
`flow_watch` (every 10 min) finds the first step that is not done yet for each person / shop:

  * the person gets a day to do it alone, then ONE ask (push 08-21 IST + the chat card) "ఇది చేసేద్దామా?" with
    అవును (open the step) / సరిచెయ్యి (open it to change) / కాదు (never asked about this flow again);
  * at most 2 asks a person a day across all flows, one ask per step per day;
  * 3 asks with no change = ONE staff task (dedupe `flow:<user>:<flow>:<subject>:<step>`), then quiet (escalated).

Rows are made only for shops created after `CUTOFF` (no backfilled asks to old accounts), never for staff / testers.
`flow_progress` holds counters only (the facts stay where they live) and is deleted with the account.
"""
from __future__ import annotations

import contextlib
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, Iterator, List, Optional

IST = timezone(timedelta(hours=5, minutes=30))
PUSH_HOURS = (8, 21)
CUTOFF = "2026-12-22"  # shops made before this day are never asked (owner: no surprise asks to old accounts)
FIRST_WAIT = timedelta(hours=24)  # time to do the step alone before the first ask
ASK_GAP = timedelta(hours=24)
ASKS_A_DAY = 2
ASKS_BEFORE_STAFF = 3
KEEP_DAYS = 180
SCAN_LIMIT = 400
STATES = ("open", "asked", "done", "declined", "escalated")
ANSWERS = ("yes", "edit", "no")

# check(conn, subject, user_id) -> True when the step is done. Each one reads ONE fact (design section 12).
Check = Callable[[sqlite3.Connection, str, str], bool]


def _has(conn: sqlite3.Connection, table: str) -> bool:
    return conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (table,)).fetchone() is not None


def _one(conn: sqlite3.Connection, table: str, sql: str, args: tuple) -> bool:
    if not _has(conn, table):
        return False
    return conn.execute(sql, args).fetchone() is not None


FLOWS: Dict[str, Dict[str, Any]] = {
    "seller_join": {
        "group": "shop",
        "steps": [
            {"id": "place", "key": "auto_shop_setup",
             "check": lambda c, b, u: _one(c, "pos_businesses", "SELECT 1 FROM pos_businesses WHERE id=? AND"
                                           " TRIM(address)<>''", (b,)),
             "te": "మీ షాప్ ఎక్కడ ఉందో ఇంకా చెప్పలేదు. చెప్పేద్దామా?", "en": "Your shop's place is not set yet. Shall we add it?"},
            {"id": "catalogue", "key": "shop_items",
             "check": lambda c, b, u: _one(c, "pos_products", "SELECT 1 FROM pos_products WHERE business_id=? AND"
                                           " active=1 AND price_paise>0", (b,)),
             "te": "మీ షాప్‌లో అమ్మే వస్తువులు ఇంకా లేవు. వీడియో / ఫోటో చూపిస్తే నేనే పెడతాను. పెట్టేద్దామా?",
             "en": "No items with a price yet. Show a video or photo and I will add them. Shall we?"},
            {"id": "upi", "key": "payment_methods",
             "check": lambda c, b, u: _one(c, "user_payment_methods", "SELECT 1 FROM user_payment_methods WHERE"
                                           " user_id=? AND kind='upi' AND active=1", (u,)),
             "te": "డబ్బు మీ UPI లోకే రావడానికి మీ QR ఇంకా పెట్టలేదు. ఫోటో తీసి పెట్టేద్దామా?",
             "en": "Your UPI QR is not added yet, so money can come straight to you. Add it?"},
            {"id": "payment_voice", "key": "shop_payment_alerts",
             "check": lambda c, b, u: _one(c, "pos_alert_devices", "SELECT 1 FROM pos_alert_devices WHERE"
                                           " business_id=? AND listener_on=1 AND revoked=0", (b,)),
             "te": "డబ్బు వచ్చినప్పుడు మాట్లాడే సౌండ్ ఇంకా ఆన్ కాలేదు. ఆన్ చేసేద్దామా?",
             "en": "The payment voice is not on yet. Turn it on?"},
            {"id": "hours", "key": "shop_day",
             "check": lambda c, b, u: _one(c, "pos_closing_time", "SELECT 1 FROM pos_closing_time WHERE"
                                           " business_id=?", (b,)),
             "te": "షాప్ ఎప్పుడు మూస్తారో చెబితే రోజు లెక్క నేనే గుర్తు చేస్తాను. చెప్పేద్దామా?",
             "en": "Tell me your closing time and I will remind you to close the day. Set it?"},
            {"id": "first_bill", "key": "shop_new_bill",
             "check": lambda c, b, u: _one(c, "pos_invoices", "SELECT 1 FROM pos_invoices WHERE business_id=? AND"
                                           " doc_kind='invoice' AND status='issued'", (b,)),
             "te": "మొదటి బిల్లు ఇంకా వేయలేదు. ఒక్క మాట చెబితే బిల్లు అవుతుంది. చూపించనా?",
             "en": "No first bill yet. One sentence makes a bill. Shall I show you?"},
        ],
    },
}


def route_of(key: str) -> str:
    """The app page a step opens: the chat key's own route (chat_actions.CATALOG), else Home."""
    try:
        from app.services.chat_actions import _BY_KEY

        return str(_BY_KEY[key][1])
    except Exception:
        return "/"


STEP_NAMES = {
    "place": {"te": "షాప్ ఎక్కడ ఉంది", "en": "Where the shop is"},
    "catalogue": {"te": "వస్తువులు (వీడియో / ఫోటో చూపిస్తే చాలు)", "en": "Items (just show a video / photo)"},
    "upi": {"te": "మీ UPI QR", "en": "Your UPI QR"},
    "payment_voice": {"te": "డబ్బు వచ్చినప్పుడు శబ్దం", "en": "Payment voice"},
    "hours": {"te": "షాప్ మూసే టైమ్", "en": "Closing time"},
    "first_bill": {"te": "మొదటి బిల్లు", "en": "First bill"},
}


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _iso(when: datetime) -> str:
    return when.astimezone(timezone.utc).isoformat()


def _parse(text: Any) -> Optional[datetime]:
    try:
        return datetime.fromisoformat(str(text))
    except (TypeError, ValueError):
        return None


class FlowWatch:
    def __init__(self, path: str, *, notify: Optional[Callable[..., Any]] = None,
                 escalate: Optional[Callable[[Dict[str, Any]], Any]] = None,
                 skip_user: Optional[Callable[[str], bool]] = None,
                 now: Callable[[], datetime] = _now) -> None:
        self.path = path
        self.notify = notify
        self.escalate = escalate
        self.skip_user = skip_user or (lambda _u: False)
        self.now = now

    @contextlib.contextmanager
    def _conn(self) -> Iterator[sqlite3.Connection]:
        """Each statement is its own short write (autocommit), and the connection is closed after.

        Demo world 2026-12-22: the job ran its whole scan -- reads, pushes, staff tasks written on ANOTHER connection --
        inside ONE open write transaction, so every other write in the app waited behind it and timed out
        ("database is locked" on bills, orders, payment alerts). A push or a staff task never waits inside a lock now.
        """
        conn = sqlite3.connect(self.path, timeout=10, isolation_level=None)
        conn.row_factory = sqlite3.Row
        try:
            conn.execute("CREATE TABLE IF NOT EXISTS flow_progress (user_id TEXT NOT NULL, flow TEXT NOT NULL, subject"
                         " TEXT NOT NULL DEFAULT '', step TEXT NOT NULL DEFAULT '', state TEXT NOT NULL DEFAULT 'open',"
                         " asks INTEGER NOT NULL DEFAULT 0, last_ask_at TEXT, step_since TEXT NOT NULL, task_id TEXT,"
                         " updated_at TEXT NOT NULL, PRIMARY KEY (user_id, flow, subject))")
            conn.execute("CREATE INDEX IF NOT EXISTS idx_flow_progress_state ON flow_progress(state, updated_at)")
            yield conn
        finally:
            conn.close()

    # -------------------------------------------------------------------------------------------- the job ---
    def run(self) -> Dict[str, int]:
        out = {"seeded": 0, "done": 0, "asked": 0, "escalated": 0, "purged": 0}
        now = self.now()
        with self._conn() as conn:
            out["purged"] = conn.execute("DELETE FROM flow_progress WHERE state IN ('done','declined','escalated') AND"
                                         " updated_at<?", (_iso(now - timedelta(days=KEEP_DAYS)),)).rowcount
            out["seeded"] = self._seed(conn, now)
            rows = conn.execute("SELECT * FROM flow_progress WHERE state IN ('open','asked') ORDER BY updated_at LIMIT"
                                " ?", (SCAN_LIMIT,)).fetchall()
            asked_today = self._asked_today(conn, now)
            for row in rows:
                result = self._tick(conn, dict(row), now, asked_today)
                if result:
                    out[result] += 1
        return out

    def _seed(self, conn: sqlite3.Connection, now: datetime) -> int:
        if not _has(conn, "pos_businesses"):
            return 0
        made = 0
        for biz in conn.execute("SELECT b.id, b.owner_user_id FROM pos_businesses b LEFT JOIN flow_progress f ON"
                                " f.flow='seller_join' AND f.subject=b.id WHERE f.user_id IS NULL AND b.created_at>=?"
                                " LIMIT ?", (CUTOFF, SCAN_LIMIT)).fetchall():
            user = str(biz["owner_user_id"] or "")
            if not user.startswith("app-") or self.skip_user(user):
                continue
            conn.execute("INSERT OR IGNORE INTO flow_progress (user_id, flow, subject, step, state, step_since,"
                         " updated_at) VALUES (?, 'seller_join', ?, '', 'open', ?, ?)",
                         (user, biz["id"], _iso(now), _iso(now)))
            made += 1
        return made

    def _asked_today(self, conn: sqlite3.Connection, now: datetime) -> Dict[str, int]:
        day_start = now.astimezone(IST).replace(hour=0, minute=0, second=0, microsecond=0)
        counts: Dict[str, int] = {}
        for row in conn.execute("SELECT user_id, COUNT(*) n FROM flow_progress WHERE last_ask_at>=? GROUP BY user_id",
                                (_iso(day_start),)).fetchall():
            counts[row["user_id"]] = int(row["n"])
        return counts

    def next_step(self, conn: sqlite3.Connection, flow: str, subject: str, user: str) -> Optional[Dict[str, Any]]:
        for step in FLOWS[flow]["steps"]:
            try:
                if not step["check"](conn, subject, user):
                    return step
            except sqlite3.Error:
                return None  # a fact that cannot be read never makes an ask
        return None

    def _tick(self, conn: sqlite3.Connection, row: Dict[str, Any], now: datetime,
              asked_today: Dict[str, int]) -> Optional[str]:
        flow, subject, user = row["flow"], row["subject"], row["user_id"]
        if flow not in FLOWS:
            return None
        step = self.next_step(conn, flow, subject, user)
        key = (user, flow, subject)
        if step is None:
            conn.execute("UPDATE flow_progress SET state='done', step='', updated_at=? WHERE user_id=? AND flow=? AND"
                         " subject=?", (_iso(now), *key))
            return "done"
        if step["id"] != row["step"]:  # moved on (or first look): a fresh day to do the next step alone
            conn.execute("UPDATE flow_progress SET step=?, state='open', asks=0, last_ask_at=NULL, step_since=?,"
                         " updated_at=? WHERE user_id=? AND flow=? AND subject=?",
                         (step["id"], _iso(now), _iso(now), *key))
            return None
        since = _parse(row["step_since"]) or now
        last = _parse(row["last_ask_at"])
        if now - since < FIRST_WAIT or (last and now - last < ASK_GAP):
            return None
        if int(row["asks"] or 0) >= ASKS_BEFORE_STAFF:
            task_id = self._escalate(row, step)
            conn.execute("UPDATE flow_progress SET state='escalated', task_id=?, updated_at=? WHERE user_id=? AND"
                         " flow=? AND subject=?", (task_id, _iso(now), *key))
            return "escalated"
        hour = now.astimezone(IST).hour
        if not (PUSH_HOURS[0] <= hour < PUSH_HOURS[1]) or asked_today.get(user, 0) >= ASKS_A_DAY:
            return None
        asks = int(row["asks"] or 0) + 1
        conn.execute("UPDATE flow_progress SET state='asked', asks=?, last_ask_at=?, updated_at=? WHERE user_id=? AND"
                     " flow=? AND subject=?", (asks, _iso(now), _iso(now), *key))
        asked_today[user] = asked_today.get(user, 0) + 1
        if self.notify:
            try:
                self.notify(user, title="ASKODOX", body=step["te"], route=route_of(step["key"]),
                            event_key=f"flow:{user}:{flow}:{subject}:{step['id']}:{asks}")
            except Exception:
                pass  # the chat card still shows it
        return "asked"

    def _escalate(self, row: Dict[str, Any], step: Dict[str, Any]) -> str:
        if not self.escalate:
            return ""
        try:
            record = self.escalate({
                "title": f"Setup stuck: {row['flow']} / {step['id']}",
                "why": "ASKODOX asked this person 3 times on different days; the step is still not done.",
                "expected_action": "Call or message the person, help them finish this one step in the app.",
                "priority": "normal", "kind": "support",
                "dedupe_key": f"flow:{row['user_id']}:{row['flow']}:{row['subject']}:{step['id']}",
                "evidence": {"user_id": row["user_id"], "flow": row["flow"], "subject": row["subject"],
                             "step": step["id"], "asks": row["asks"]},
            })
            return str((record or {}).get("id") or "")
        except Exception:
            return ""

    # ------------------------------------------------------------------------------------------- the app ---
    def asks(self, user: str, lang: str = "te") -> List[Dict[str, Any]]:
        """The open asks for the chat card (only after the first push, so the card never comes before its day)."""
        out = []
        with self._conn() as conn:
            for row in conn.execute("SELECT * FROM flow_progress WHERE user_id=? AND state='asked'", (user,)):
                flow = FLOWS.get(row["flow"])
                step = next((s for s in (flow or {}).get("steps", []) if s["id"] == row["step"]), None)
                if not step:
                    continue
                out.append({"flow": row["flow"], "subject": row["subject"], "step": step["id"], "key": step["key"],
                            "route": route_of(step["key"]), "group": flow["group"], "text": step["te" if lang == "te" else "en"],
                            "answers": list(ANSWERS)})
        return out

    def checklist(self, user: str, lang: str = "te", days: int = 14) -> List[Dict[str, Any]]:
        """First days of a new shop (design rule 2026-12-22 "first-time user = welcome + checklist"): every setup step
        with done / not done, so the person sees how far they are and the one next step. Facts only, no model."""
        out = []
        since = _iso(self.now() - timedelta(days=days))
        with self._conn() as conn:
            rows = conn.execute("SELECT * FROM flow_progress WHERE user_id=? AND state NOT IN ('declined','done') AND"
                                " (SELECT COUNT(*) FROM pos_businesses b WHERE b.id=subject AND b.created_at>=?) > 0",
                                (user, since)).fetchall() if _has(conn, "pos_businesses") else []
            for row in rows:
                flow = FLOWS.get(row["flow"])
                if not flow:
                    continue
                steps = []
                for step in flow["steps"]:
                    try:
                        done = bool(step["check"](conn, row["subject"], user))
                    except sqlite3.Error:
                        done = False
                    steps.append({"step": step["id"], "done": done, "route": route_of(step["key"]),
                                  "name": STEP_NAMES.get(step["id"], {}).get("te" if lang == "te" else "en", step["id"])})
                out.append({"flow": row["flow"], "subject": row["subject"], "steps": steps})
        return out

    def answer(self, user: str, flow: str, subject: str, step: str, answer: str) -> Dict[str, Any]:
        if answer not in ANSWERS or flow not in FLOWS:
            raise ValueError("bad_answer")
        found = next((s for s in FLOWS[flow]["steps"] if s["id"] == step), None)
        if not found:
            raise ValueError("bad_step")
        now = _iso(self.now())
        with self._conn() as conn:
            row = conn.execute("SELECT * FROM flow_progress WHERE user_id=? AND flow=? AND subject=?",
                               (user, flow, subject)).fetchone()
            if not row:
                raise LookupError("not_found")
            if answer == "no":  # కాదు = no more asks about this flow, nothing lost
                conn.execute("UPDATE flow_progress SET state='declined', updated_at=? WHERE user_id=? AND flow=? AND"
                             " subject=?", (now, user, flow, subject))
                return {"state": "declined"}
            conn.execute("UPDATE flow_progress SET state='open', updated_at=? WHERE user_id=? AND flow=? AND"
                         " subject=?", (now, user, flow, subject))
        return {"state": "open", "key": found["key"], "route": route_of(found["key"]), "edit": answer == "edit"}
