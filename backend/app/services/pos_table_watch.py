"""Table watch (owner 2026-11-27, phase 5): who is sitting, for how long, and which table nobody has gone to yet.

The signal is the table's own QR: a customer opening the menu from it = someone sat down. Camera eyes phase 2
(owner 2026-12-11, docs/designs/camera-eyes-2/): when the owner says yes at the camera setup, the shop's camera phone
can also start a sitting (``source = 'cam'``: a free table spot became busy) and end ONLY the sittings it started
(``cam_left``); a customer's QR sitting (``source = 'qr'``) is never ended by the camera.
From there the table's state comes from records that already exist:

* ``seated``   -- sat down, no order yet (a staff member tapped "I am there", or under UNSEEN_MINUTES)
* ``unseen``   -- sat UNSEEN_MINUTES or more and nobody has gone to the table: the floor staff are told ONCE
* ``waiting``  -- an order is open and not served yet (the front-desk order, or a staff-made table order)
* ``eating``   -- served
* ``empty``

A sitting holds NO customer identity (a table, a time). Nothing here moves money or uses AI.

Owner 2026-12-09 ("123 do", after an AI restaurant camera reel; design `docs/designs/table-turns/`):

* ``dirty``    -- the people of a finished order left and nobody tapped "cleaned" yet (``pos_table_turns``); the floor
                  is told ONCE after CLEAN_ALERT_MINUTES; a turn older than CLEAN_HOURS counts as cleaned.
* waiting list -- people waiting for a table (``pos_table_waitlist``, kept 24 h); a free table is paired with the
                  oldest party that fits; "call" gives a WhatsApp DRAFT for the owner's own WhatsApp, never a send.
* report       -- turns, sitting minutes, cleaning minutes, busiest hour, per table, waiting list (India days).

Turns are written from records that already exist (a billed table order, "they left") by ``sync`` -- run by the
periodic job, ``clean`` and the report, never by the floor view (reads stay reads) and never inside the billing code.
NOT covered: a table whose people paid on a counter bill without the table, moved / merged / voided table orders
(no turn: the staff tap "cleaned" or the 6-hour limit frees it).
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import re
import sqlite3
from typing import Any, Callable, Dict, List, Optional

from app.database.columns import add_column
from app.services.pos_store import PosError, PosStore, _id

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS pos_table_sits (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, table_id TEXT NOT NULL,"
    " sat_at TEXT NOT NULL, seen_at TEXT, seen_by TEXT NOT NULL DEFAULT '', ended_at TEXT, alerted_at TEXT)",
    "CREATE INDEX IF NOT EXISTS idx_pos_table_sits ON pos_table_sits(business_id, table_id, ended_at)",
    "CREATE INDEX IF NOT EXISTS idx_pos_table_sits_due ON pos_table_sits(alerted_at, ended_at, sat_at)",
    "CREATE TABLE IF NOT EXISTS pos_table_turns (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, table_id TEXT NOT NULL,"
    " source TEXT NOT NULL, sat_at TEXT NOT NULL, ended_at TEXT NOT NULL, ordered INTEGER NOT NULL DEFAULT 1,"
    " needs_clean INTEGER NOT NULL DEFAULT 1, cleaned_at TEXT, cleaned_by TEXT NOT NULL DEFAULT '', clean_alerted_at TEXT,"
    " UNIQUE (business_id, source))",
    "CREATE INDEX IF NOT EXISTS idx_pos_table_turns ON pos_table_turns(business_id, table_id, ended_at)",
    "CREATE INDEX IF NOT EXISTS idx_pos_table_turns_due ON pos_table_turns(needs_clean, cleaned_at, clean_alerted_at, ended_at)",
    "CREATE TABLE IF NOT EXISTS pos_table_waitlist (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, name TEXT NOT NULL,"
    " people INTEGER NOT NULL, phone TEXT NOT NULL DEFAULT '', added_by TEXT NOT NULL DEFAULT '', added_at TEXT NOT NULL,"
    " state TEXT NOT NULL DEFAULT 'waiting', table_id TEXT NOT NULL DEFAULT '', called_at TEXT, done_at TEXT)",
    "CREATE INDEX IF NOT EXISTS idx_pos_table_waitlist ON pos_table_waitlist(business_id, state, added_at)",
]
MIGRATIONS = [
    "ALTER TABLE pos_table_sits ADD COLUMN source TEXT NOT NULL DEFAULT 'qr'",
]

UNSEEN_MINUTES = 5          # sat this long with nobody at the table -> the staff are told
SIT_HOURS = 3               # a sitting with no order after this long is over (they left)
MAX_ALERTS_PER_TABLE_DAY = 20   # a QR photo scanned again and again cannot ring the staff all day
STATES = ("empty", "seated", "unseen", "waiting", "eating", "dirty")
CLEAN_HOURS = 6             # a finished table nobody marked cleaned for this long counts as cleaned (never blocks for ever)
CLEAN_ALERT_MINUTES = 10    # people left this long ago and the table is not cleaned -> the floor is told ONCE
CLEAN_ALERT_WAITING_MINUTES = 3  # ... sooner when people are waiting for a table
RESERVED_SOON_MINUTES = 30  # a table booked for within this long is never offered to a waiting party
CALLED_HOLD_MINUTES = 15    # a table a waiting party was called to is not offered to anyone else for this long
TURN_LOOKBACK_HOURS = 12    # how far back sync looks for finished table orders
TURN_KEEP_DAYS = 90
WAIT_KEEP_HOURS = 24        # a waiting-list row loses its name and phone number after this (the bare count stays for the report)
WAIT_COUNT_DAYS = 8         # ... and is deleted after this
MAX_WAITING = 60            # open waiting-list rows a shop may have
MAX_PEOPLE = 30
WAIT_STATES = ("waiting", "called", "seated", "left")
IST = timezone(timedelta(hours=5, minutes=30))
_TELL_ROLES = ("owner", "manager", "waiter", "cashier")
_CLEAN_ROLES = ("manager", "waiter")  # who hears "clean the table" (the owner only when he has none of them)
_DESK_CLOSED = ("done", "rejected", "cancelled")


def _minutes(since: str, now: datetime) -> int:
    try:
        return max(0, int((now - datetime.fromisoformat(since)).total_seconds() // 60))
    except (TypeError, ValueError):
        return 0


class PosTableWatch:
    def __init__(self, store: PosStore, clock: Optional[Callable[[], datetime]] = None) -> None:
        self.store = store
        self.clock = clock or store.clock
        with store._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            for statement in MIGRATIONS:
                add_column(conn, statement)

    # ------------------------------------------------------------------ helpers
    def _floor(self, conn: sqlite3.Connection, business_id: str, user: str) -> str:
        self.store._business_row(conn, business_id)
        role = self.store.role_of(conn, business_id, user)
        if role is None:
            raise PosError(404, "business", "Business not found.")
        if role == "delivery" or not self.store.works_desk(conn, business_id, user, role):
            raise PosError(403, "permission", f"Your role ({role}) cannot see the tables.", role=role)
        return role

    @staticmethod
    def _has(conn: sqlite3.Connection, table: str) -> bool:
        return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (table,)).fetchone() is not None

    def _order_state(self, conn: sqlite3.Connection, business_id: str, table_id: str) -> Optional[Dict[str, Any]]:
        """The table's open order, if any: waiting (not served yet) or eating (served)."""
        if self._has(conn, "pos_desk_orders"):
            marks = ",".join("?" * len(_DESK_CLOSED))
            desk = conn.execute(
                f"SELECT id, stage, placed_at, updated_at, pos_order_id FROM pos_desk_orders WHERE business_id = ? AND table_id = ?"
                f" AND stage NOT IN ({marks}) ORDER BY placed_at LIMIT 1", (business_id, table_id, *_DESK_CLOSED)).fetchone()
            if desk is not None:
                if desk["stage"] == "served":
                    at = conn.execute("SELECT MAX(at) AS at FROM pos_desk_events WHERE order_id = ? AND stage = 'served'",
                                      (desk["id"],)).fetchone()
                    return {"state": "eating", "since": (at["at"] if at and at["at"] else desk["updated_at"]),
                            "desk_order_id": desk["id"], "pos_order_id": desk["pos_order_id"] or ""}
                return {"state": "waiting", "since": desk["placed_at"], "desk_order_id": desk["id"],
                        "pos_order_id": desk["pos_order_id"] or ""}
        if self._has(conn, "pos_orders"):
            order = conn.execute("SELECT id, created_at FROM pos_orders WHERE business_id = ? AND table_id = ? AND status = 'open'"
                                 " ORDER BY created_at LIMIT 1", (business_id, table_id)).fetchone()
            if order is not None:
                kots = conn.execute("SELECT status, updated_at FROM pos_kots WHERE business_id = ? AND order_id = ?",
                                    (business_id, order["id"])).fetchall()
                if kots and all(k["status"] == "served" for k in kots):
                    return {"state": "eating", "since": max(k["updated_at"] for k in kots), "desk_order_id": "",
                            "pos_order_id": order["id"]}
                return {"state": "waiting", "since": order["created_at"], "desk_order_id": "", "pos_order_id": order["id"]}
        return None

    def _ordered_since(self, conn: sqlite3.Connection, business_id: str, table_id: str, since: str, *,
                       after: bool = False) -> bool:
        """An order (any state) was made on this table at or after [since] (strictly after with [after]): that sitting
        was answered / that finished table was taken again."""
        op = ">" if after else ">="
        if self._has(conn, "pos_desk_orders") and conn.execute(
                f"SELECT 1 FROM pos_desk_orders WHERE business_id = ? AND table_id = ? AND placed_at {op} ? LIMIT 1",
                (business_id, table_id, since)).fetchone() is not None:
            return True
        return self._has(conn, "pos_orders") and conn.execute(
            f"SELECT 1 FROM pos_orders WHERE business_id = ? AND table_id = ? AND created_at {op} ? LIMIT 1",
            (business_id, table_id, since)).fetchone() is not None

    def _sit(self, conn: sqlite3.Connection, business_id: str, table_id: str, now: datetime) -> Optional[sqlite3.Row]:
        """The live sitting of a table: not ended, not too old, and no order made since."""
        floor = (now - timedelta(hours=SIT_HOURS)).isoformat()
        row = conn.execute("SELECT * FROM pos_table_sits WHERE business_id = ? AND table_id = ? AND ended_at IS NULL"
                           " AND sat_at > ? ORDER BY sat_at DESC LIMIT 1", (business_id, table_id, floor)).fetchone()
        if row is None or self._ordered_since(conn, business_id, table_id, row["sat_at"]):
            return None
        return row

    def _dirty(self, conn: sqlite3.Connection, business_id: str, table_id: str, now: datetime) -> Optional[sqlite3.Row]:
        """The newest finished turn of a table that still needs cleaning: not cleaned, not older than CLEAN_HOURS, and no
        order placed on the table since (people eating there = it was cleaned without the tap)."""
        floor = (now - timedelta(hours=CLEAN_HOURS)).isoformat()
        row = conn.execute("SELECT * FROM pos_table_turns WHERE business_id = ? AND table_id = ? AND ended_at > ?"
                           " ORDER BY ended_at DESC LIMIT 1", (business_id, table_id, floor)).fetchone()
        if row is None or not row["needs_clean"] or row["cleaned_at"]:
            return None
        if self._ordered_since(conn, business_id, table_id, row["ended_at"], after=True):
            return None
        return row

    # ------------------------------------------------------------------ finished sittings ("turns")
    def sync(self, business_id: Optional[str] = None) -> int:
        """Write a turn for every table order that finished in the last TURN_LOOKBACK_HOURS and has none yet: a billed
        table order (a customer's desk order is billed through its counter order, so that one covers it). Void / merged
        orders make no turn. Also: a called waiting party whose table got a sitting or an order is marked seated.
        Returns how many turns were written."""
        now = self.clock()
        since = (now - timedelta(hours=TURN_LOOKBACK_HOURS)).isoformat()
        only = " AND o.business_id = ?" if business_id else ""
        args: tuple = (since, business_id) if business_id else (since,)
        wonly = " AND business_id = ?" if business_id else ""

        def look(conn: Any) -> tuple:
            """(finished table orders without a turn, called parties that sit down now)"""
            done = conn.execute(
                "SELECT o.id, o.business_id, o.table_id, o.created_at AS start, o.updated_at AS end FROM pos_orders o"
                " WHERE o.status = 'billed' AND o.table_id IS NOT NULL AND o.table_id != '' AND o.updated_at > ?" + only +
                " AND NOT EXISTS (SELECT 1 FROM pos_table_turns x WHERE x.business_id = o.business_id"
                " AND x.source = 'order:' || o.id)", args).fetchall() if self._has(conn, "pos_orders") else []
            called = conn.execute("SELECT id, business_id, table_id, called_at FROM pos_table_waitlist WHERE state = 'called'"
                                  " AND table_id != '' AND called_at > ?" + wonly, args).fetchall()
            return done, [w for w in called if self._ordered_since(conn, w["business_id"], w["table_id"], w["called_at"])
                          or conn.execute("SELECT 1 FROM pos_table_sits WHERE business_id = ? AND table_id = ? AND sat_at >= ? LIMIT 1",
                                          (w["business_id"], w["table_id"], w["called_at"])).fetchone() is not None]

        with self.store._connect() as conn:  # nearly always nothing: then the database is not taken for writing
            if not any(look(conn)):
                return 0
        with self.store._tx() as conn:
            found, seated = look(conn)
            for r in found:
                source = "order:" + r["id"]
                start = r["start"] or r["end"]
                floor = (datetime.fromisoformat(start) - timedelta(hours=SIT_HOURS)).isoformat() if start else start
                sit = conn.execute("SELECT sat_at FROM pos_table_sits WHERE business_id = ? AND table_id = ? AND sat_at <= ?"
                                   " AND sat_at > ? ORDER BY sat_at DESC LIMIT 1",
                                   (r["business_id"], r["table_id"], start, floor)).fetchone()
                conn.execute("INSERT OR IGNORE INTO pos_table_turns (id, business_id, table_id, source, sat_at, ended_at,"
                             " ordered, needs_clean) VALUES (?, ?, ?, ?, ?, ?, 1, 1)",
                             (_id("turn"), r["business_id"], r["table_id"], source, sit["sat_at"] if sit else start, r["end"]))
            for w in seated:
                conn.execute("UPDATE pos_table_waitlist SET state = 'seated', done_at = ? WHERE id = ?", (now.isoformat(), w["id"]))
        return len(found)

    # ------------------------------------------------------------------ the customer sat down
    def sat(self, business_id: str, table_id: str, *, source: str = "qr", quiet_minutes: int = 0) -> bool:
        """The table's QR was opened (or, with ``source='cam'``, the shop's camera saw the table taken). A new sitting
        starts only on a table with no open order and no live sitting, so a second person at the same table, or the
        same person opening the menu again, changes nothing. ``quiet_minutes``: no new sitting that soon after the
        table's last finished turn (people getting up / cleaning look like people sitting to a camera)."""
        now = self.clock()
        with self.store._tx() as conn:
            table = conn.execute("SELECT 1 FROM pos_tables WHERE id = ? AND business_id = ? AND active = 1",
                                 (table_id, business_id)).fetchone()
            if table is None:
                return False
            if self._order_state(conn, business_id, table_id) is not None or self._sit(conn, business_id, table_id, now):
                return False
            if quiet_minutes and conn.execute(
                    "SELECT 1 FROM pos_table_turns WHERE business_id = ? AND table_id = ? AND ended_at > ? LIMIT 1",
                    (business_id, table_id, (now - timedelta(minutes=quiet_minutes)).isoformat())).fetchone():
                return False
            conn.execute("INSERT INTO pos_table_sits (id, business_id, table_id, sat_at, source) VALUES (?, ?, ?, ?, ?)",
                         (_id("sit"), business_id, table_id, now.isoformat(), "cam" if source == "cam" else "qr"))
        return True

    def cam_left(self, business_id: str, table_id: str) -> bool:
        """The camera saw a table it had marked taken become free with no order: that ``cam`` sitting ends and a turn
        ``cam:<sit>`` with no order is written. A QR sitting, or a table with an order, is left alone."""
        now = self.clock()
        with self.store._tx() as conn:
            sit = self._sit(conn, business_id, table_id, now)
            if sit is None or (sit["source"] if "source" in sit.keys() else "qr") != "cam":
                return False
            if self._order_state(conn, business_id, table_id) is not None:
                return False
            conn.execute("UPDATE pos_table_sits SET ended_at = ? WHERE id = ?", (now.isoformat(), sit["id"]))
            conn.execute("INSERT OR IGNORE INTO pos_table_turns (id, business_id, table_id, source, sat_at, ended_at, ordered,"
                         " needs_clean) VALUES (?, ?, ?, ?, ?, ?, 0, 0)",
                         (_id("turn"), business_id, table_id, "cam:" + sit["id"], sit["sat_at"], now.isoformat()))
        return True

    # ------------------------------------------------------------------ the floor view
    def watch(self, business_id: str, user: str) -> Dict[str, Any]:
        now = self.clock()
        with self.store._connect() as conn:
            self._floor(conn, business_id, user)
            out = self._tables(conn, business_id, now)
            waitlist = self._waitlist(conn, business_id, now)
        counts = {state: sum(1 for t in out if t["state"] == state) for state in STATES}
        return {"now": now.isoformat(), "unseen_minutes": UNSEEN_MINUTES, "clean_alert_minutes": CLEAN_ALERT_MINUTES,
                "tables": out, "counts": counts,
                "alerts": [{"table_id": t["id"], "table_name": t["name"], "minutes": t["minutes"]}
                           for t in out if t["state"] == "unseen"],
                "waitlist": waitlist, "next": _pair(out, waitlist)}

    def _tables(self, conn: sqlite3.Connection, business_id: str, now: datetime) -> List[Dict[str, Any]]:
        out: List[Dict[str, Any]] = []
        reserved: set = set()
        if self._has(conn, "pos_table_reservations"):
            soon = (now + timedelta(minutes=RESERVED_SOON_MINUTES)).isoformat()
            late = (now - timedelta(minutes=RESERVED_SOON_MINUTES)).isoformat()
            reserved = {r["table_id"] for r in conn.execute(
                "SELECT table_id FROM pos_table_reservations WHERE business_id = ? AND status = 'booked' AND at_utc > ? AND at_utc < ?",
                (business_id, late, soon))}
        for t in conn.execute("SELECT id, name, area, seats FROM pos_tables WHERE business_id = ? AND active = 1"
                              " ORDER BY area, name", (business_id,)).fetchall():
            item: Dict[str, Any] = {"id": t["id"], "name": t["name"], "area": t["area"], "seats": t["seats"], "state": "empty",
                                    "minutes": 0, "since": "", "desk_order_id": "", "pos_order_id": "", "seen": False,
                                    "dirty": False, "reserved_soon": t["id"] in reserved}
            order = self._order_state(conn, business_id, t["id"])
            if order is not None:
                item.update(order, minutes=_minutes(order["since"], now))
            else:
                dirty = self._dirty(conn, business_id, t["id"], now)
                sit = self._sit(conn, business_id, t["id"], now)
                if sit is not None:
                    minutes = _minutes(sit["sat_at"], now)
                    seen = bool(sit["seen_at"])
                    item.update(state="seated" if seen or minutes < UNSEEN_MINUTES else "unseen", minutes=minutes,
                                since=sit["sat_at"], seen=seen, dirty=dirty is not None)
                elif dirty is not None:
                    item.update(state="dirty", minutes=_minutes(dirty["ended_at"], now), since=dirty["ended_at"], dirty=True)
            out.append(item)
        return out

    def _mark(self, business_id: str, user: str, table_id: str, *, end: bool) -> Dict[str, Any]:
        now = self.clock()
        with self.store._tx() as conn:
            self._floor(conn, business_id, user)
            sit = self._sit(conn, business_id, table_id, now)
            if sit is None:
                return {"ok": True, "changed": False}
            if end:
                conn.execute("UPDATE pos_table_sits SET ended_at = ? WHERE id = ?", (now.isoformat(), sit["id"]))
                conn.execute("INSERT OR IGNORE INTO pos_table_turns (id, business_id, table_id, source, sat_at, ended_at, ordered,"
                             " needs_clean) VALUES (?, ?, ?, ?, ?, ?, 0, 0)",
                             (_id("turn"), business_id, table_id, "sit:" + sit["id"], sit["sat_at"], now.isoformat()))
            elif not sit["seen_at"]:
                conn.execute("UPDATE pos_table_sits SET seen_at = ?, seen_by = ? WHERE id = ?", (now.isoformat(), user, sit["id"]))
            else:
                return {"ok": True, "changed": False}
        return {"ok": True, "changed": True}

    def seen(self, business_id: str, user: str, table_id: str) -> Dict[str, Any]:
        """A staff member is at the table ("I am there"): it stops being unseen."""
        return self._mark(business_id, user, table_id, end=False)

    def free(self, business_id: str, user: str, table_id: str) -> Dict[str, Any]:
        """They left without ordering: the table is empty again."""
        return self._mark(business_id, user, table_id, end=True)

    def clean(self, business_id: str, user: str, table_id: str) -> Dict[str, Any]:
        """The table is cleaned: every open turn of it is marked. The reply says who is waiting and fits this table, so
        the app can ask at once "call them?" (yes / no / stop)."""
        now = self.clock()
        self.sync(business_id)
        with self.store._tx() as conn:
            self._floor(conn, business_id, user)
            if conn.execute("SELECT 1 FROM pos_tables WHERE id = ? AND business_id = ? AND active = 1",
                            (table_id, business_id)).fetchone() is None:
                raise PosError(404, "table", "Table not found.")
            changed = conn.execute("UPDATE pos_table_turns SET cleaned_at = ?, cleaned_by = ? WHERE business_id = ? AND table_id = ?"
                                   " AND needs_clean = 1 AND cleaned_at IS NULL", (now.isoformat(), user, business_id, table_id)).rowcount
        with self.store._connect() as conn:
            tables = self._tables(conn, business_id, now)
            nxt = [p for p in _pair(tables, self._waitlist(conn, business_id, now)) if p["table_id"] == table_id]
        return {"ok": True, "changed": changed > 0, "next": nxt}

    # ------------------------------------------------------------------ waiting list (people waiting for a table)
    def _waitlist(self, conn: sqlite3.Connection, business_id: str, now: datetime) -> List[Dict[str, Any]]:
        floor = (now - timedelta(hours=WAIT_KEEP_HOURS)).isoformat()
        out = []
        for r in conn.execute("SELECT w.*, t.name AS table_name FROM pos_table_waitlist w LEFT JOIN pos_tables t ON t.id = w.table_id"
                              " WHERE w.business_id = ? AND w.state IN ('waiting', 'called') AND w.added_at > ?"
                              " ORDER BY w.added_at", (business_id, floor)).fetchall():
            out.append({"id": r["id"], "name": r["name"], "people": r["people"], "state": r["state"],
                        "has_phone": bool(r["phone"]), "phone_last4": r["phone"][-4:] if r["phone"] else "",
                        "waited": _minutes(r["added_at"], now), "table_id": r["table_id"], "table_name": r["table_name"] or "",
                        "called_minutes": _minutes(r["called_at"], now) if r["called_at"] else 0})
        return out

    def wait_add(self, business_id: str, user: str, name: str = "", people: int = 2, phone: str = "") -> Dict[str, Any]:
        now = self.clock()
        try:
            people = int(people)
        except (TypeError, ValueError):
            people = 0
        if not 1 <= people <= MAX_PEOPLE:
            raise PosError(400, "people", f"People must be 1 to {MAX_PEOPLE}.")
        phone = _phone(phone)
        name = re.sub(r"\s+", " ", str(name or "")).strip()[:40]
        with self.store._tx() as conn:
            self._floor(conn, business_id, user)
            open_rows = conn.execute("SELECT COUNT(*) AS n FROM pos_table_waitlist WHERE business_id = ? AND state IN"
                                     " ('waiting', 'called') AND added_at > ?",
                                     (business_id, (now - timedelta(hours=WAIT_KEEP_HOURS)).isoformat())).fetchone()["n"]
            if open_rows >= MAX_WAITING:
                raise PosError(409, "waitlist_full", "The waiting list is full.")
            if not name:
                name = f"వేచి ఉన్నవారు {open_rows + 1}"
            wid = _id("wait")
            conn.execute("INSERT INTO pos_table_waitlist (id, business_id, name, people, phone, added_by, added_at) VALUES"
                         " (?, ?, ?, ?, ?, ?, ?)", (wid, business_id, name, people, phone, user, now.isoformat()))
        return {"ok": True, "id": wid, "name": name, "people": people}

    def _wait_row(self, conn: sqlite3.Connection, business_id: str, wait_id: str) -> sqlite3.Row:
        row = conn.execute("SELECT * FROM pos_table_waitlist WHERE id = ? AND business_id = ?", (wait_id, business_id)).fetchone()
        if row is None:
            raise PosError(404, "waitlist", "Not on the waiting list.")
        return row

    def wait_call(self, business_id: str, user: str, wait_id: str, table_id: str) -> Dict[str, Any]:
        """Their table is ready. Nothing is sent by ASKODOX: the reply holds a WhatsApp DRAFT for the owner's own
        WhatsApp when a number was given (the staff can also just call out the name)."""
        now = self.clock()
        with self.store._tx() as conn:
            self._floor(conn, business_id, user)
            row = self._wait_row(conn, business_id, wait_id)
            if row["state"] not in ("waiting", "called"):
                raise PosError(409, "waitlist_state", "Already seated or gone.")
            table = conn.execute("SELECT name FROM pos_tables WHERE id = ? AND business_id = ? AND active = 1",
                                 (table_id, business_id)).fetchone()
            if table is None:
                raise PosError(404, "table", "Table not found.")
            shop = conn.execute("SELECT name FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
            if conn.execute("UPDATE pos_table_waitlist SET state = 'called', table_id = ?, called_at = ? WHERE id = ?"
                            " AND state IN ('waiting', 'called')", (table_id, now.isoformat(), wait_id)).rowcount != 1:
                raise PosError(409, "waitlist_state", "Already seated or gone.")
        text = (f"{row['name']} గారు, {shop['name'] if shop else ''} లో మీ టేబుల్ రెడీ: టేబుల్ {table['name']}. దయచేసి రండి."
                f" · Your table at {shop['name'] if shop else 'the shop'} is ready: Table {table['name']}. Please come in.")
        return {"ok": True, "table_name": table["name"], "whatsapp_text": text,
                "whatsapp_to": ("91" + row["phone"]) if row["phone"] else ""}

    def wait_seat(self, business_id: str, user: str, wait_id: str) -> Dict[str, Any]:
        """They sat down: off the list, and their table gets a sitting already "seen" (the staff are with them, so no
        nobody-went-to-them push)."""
        now = self.clock()
        with self.store._tx() as conn:
            self._floor(conn, business_id, user)
            row = self._wait_row(conn, business_id, wait_id)
            if row["state"] in ("seated", "left"):
                return {"ok": True, "changed": False}
            conn.execute("UPDATE pos_table_waitlist SET state = 'seated', done_at = ? WHERE id = ?", (now.isoformat(), wait_id))
            table = row["table_id"]
            if table and conn.execute("SELECT 1 FROM pos_tables WHERE id = ? AND business_id = ? AND active = 1",
                                      (table, business_id)).fetchone() is not None \
                    and self._order_state(conn, business_id, table) is None and self._sit(conn, business_id, table, now) is None:
                conn.execute("INSERT INTO pos_table_sits (id, business_id, table_id, sat_at, seen_at, seen_by) VALUES (?, ?, ?, ?, ?, ?)",
                             (_id("sit"), business_id, table, now.isoformat(), now.isoformat(), user))
                conn.execute("UPDATE pos_table_turns SET cleaned_at = ?, cleaned_by = ? WHERE business_id = ? AND table_id = ?"
                             " AND needs_clean = 1 AND cleaned_at IS NULL", (now.isoformat(), user, business_id, table))
        return {"ok": True, "changed": True}

    def wait_left(self, business_id: str, user: str, wait_id: str) -> Dict[str, Any]:
        now = self.clock()
        with self.store._tx() as conn:
            self._floor(conn, business_id, user)
            row = self._wait_row(conn, business_id, wait_id)
            if row["state"] in ("seated", "left"):
                return {"ok": True, "changed": False}
            conn.execute("UPDATE pos_table_waitlist SET state = 'left', done_at = ?, phone = '' WHERE id = ?",
                         (now.isoformat(), wait_id))
        return {"ok": True, "changed": True}

    # ------------------------------------------------------------------ the day's table report
    def report(self, business_id: str, user: str, days: int = 1) -> Dict[str, Any]:
        """Counts of what the app saw (billed table orders, finished desk orders, "they left", the waiting list) over
        India days; today = so far. No money in it."""
        days = 7 if int(days or 1) >= 7 else 1
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "reports")
        self.sync(business_id)
        now = self.clock()
        start = _india_day_start(now, days - 1)
        start_local = datetime.fromisoformat(start).astimezone(IST)
        with self.store._connect() as conn:
            turns = conn.execute("SELECT u.*, t.name AS table_name FROM pos_table_turns u JOIN pos_tables t ON t.id = u.table_id"
                                 " WHERE u.business_id = ? AND u.ended_at >= ?", (business_id, start)).fetchall()
            waits = conn.execute("SELECT state, added_at, called_at FROM pos_table_waitlist WHERE business_id = ? AND added_at >= ?",
                                 (business_id, start)).fetchall()
        ordered = [t for t in turns if t["ordered"]]
        sit_minutes = [_between(t["sat_at"], t["ended_at"]) for t in ordered]
        clean_minutes = [_between(t["ended_at"], t["cleaned_at"]) for t in ordered if t["cleaned_at"]]
        hours = {h: 0 for h in range(24)}
        per: Dict[str, Dict[str, Any]] = {}
        for t in ordered:
            try:
                h = datetime.fromisoformat(t["sat_at"]).astimezone(IST).hour
            except (TypeError, ValueError):
                h = -1
            if h in hours:
                hours[h] += 1
            p = per.setdefault(t["table_id"], {"table_id": t["table_id"], "name": t["table_name"] or "?", "turns": 0, "_m": []})
            p["turns"] += 1
            p["_m"].append(_between(t["sat_at"], t["ended_at"]))
        tables = sorted(({"table_id": p["table_id"], "name": p["name"], "turns": p["turns"], "avg_minutes": _avg(p["_m"])}
                         for p in per.values()), key=lambda x: (-x["turns"], x["name"]))
        busy = max(hours.items(), key=lambda kv: (kv[1], -kv[0])) if ordered else (None, 0)
        waited = [_between(w["added_at"], w["called_at"]) for w in waits if w["called_at"]]
        return {"days": days, "from": start_local.date().isoformat(), "turns": len(ordered), "avg_sit_minutes": _avg(sit_minutes),
                "avg_clean_minutes": _avg(clean_minutes),
                "left_without_order": sum(1 for t in turns if not t["ordered"] and not str(t["source"]).startswith("cam:")),
                # camera eyes phase 2: a table the camera saw taken and free again with no order, counted apart
                "camera_left": sum(1 for t in turns if not t["ordered"] and str(t["source"]).startswith("cam:")),
                "busiest_hour": busy[0] if busy[1] else None,
                "hours": [{"hour": h, "turns": n} for h, n in hours.items()], "tables": tables,
                "waitlist": {"added": len(waits), "seated": sum(1 for w in waits if w["state"] == "seated"),
                             "left": sum(1 for w in waits if w["state"] == "left"), "avg_wait_minutes": _avg(waited)}}

    # ------------------------------------------------------------------ tell the staff (once per sitting)
    def due_alerts(self) -> List[Dict[str, Any]]:
        """Sittings that passed UNSEEN_MINUTES with nobody at the table. Each is returned ONCE (marked here); the caller
        sends the push. A sitting that was answered meanwhile (an order, "I am there", left) is closed silently."""
        now = self.clock()
        due = (now - timedelta(minutes=UNSEEN_MINUTES)).isoformat()
        floor = (now - timedelta(hours=SIT_HOURS)).isoformat()
        day = _india_day_start(now, 0)
        out: List[Dict[str, Any]] = []
        with self.store._tx() as conn:
            rows = conn.execute("SELECT s.*, t.name AS table_name FROM pos_table_sits s JOIN pos_tables t ON t.id = s.table_id"
                                " WHERE s.alerted_at IS NULL AND s.ended_at IS NULL AND s.seen_at IS NULL AND s.sat_at <= ?"
                                " AND s.sat_at > ? AND t.active = 1 ORDER BY s.sat_at LIMIT 200", (due, floor)).fetchall()
            for row in rows:
                conn.execute("UPDATE pos_table_sits SET alerted_at = ? WHERE id = ?", (now.isoformat(), row["id"]))
                if self._ordered_since(conn, row["business_id"], row["table_id"], row["sat_at"]):
                    continue
                if self._told_today(conn, row["business_id"], row["table_id"], day, clean=False) - 1 >= MAX_ALERTS_PER_TABLE_DAY:
                    continue
                out.append({"sit_id": row["id"], "business_id": row["business_id"], "table_id": row["table_id"],
                            "table_name": row["table_name"], "minutes": _minutes(row["sat_at"], now),
                            "users": self._tell(conn, row["business_id"])})
        return out

    @staticmethod
    def _told_today(conn: sqlite3.Connection, business_id: str, table_id: str, day_start: str, *, clean: bool) -> int:
        """Pushes of ONE kind about this table since the start of today in India (each kind has its own cap)."""
        if clean:
            sql = "SELECT COUNT(*) AS n FROM pos_table_turns WHERE business_id = ? AND table_id = ? AND clean_alerted_at >= ?"
        else:
            sql = "SELECT COUNT(*) AS n FROM pos_table_sits WHERE business_id = ? AND table_id = ? AND alerted_at >= ?"
        return int(conn.execute(sql, (business_id, table_id, day_start)).fetchone()["n"])

    def due_clean_alerts(self) -> List[Dict[str, Any]]:
        """Tables whose people left CLEAN_ALERT_MINUTES ago and nobody tapped "cleaned": each turn ONCE (marked here),
        never when the table was taken again meanwhile (an order or a new sitting). Also clears old rows: turns after
        TURN_KEEP_DAYS, waiting-list rows (and their phone numbers) after WAIT_KEEP_HOURS."""
        self.sync()
        now = self.clock()
        due = (now - timedelta(minutes=CLEAN_ALERT_WAITING_MINUTES)).isoformat()
        floor = (now - timedelta(hours=CLEAN_HOURS)).isoformat()
        day = _india_day_start(now, 0)
        out: List[Dict[str, Any]] = []
        with self.store._tx() as conn:
            conn.execute("DELETE FROM pos_table_turns WHERE ended_at < ?", ((now - timedelta(days=TURN_KEEP_DAYS)).isoformat(),))
            conn.execute("UPDATE pos_table_waitlist SET name = '', phone = '' WHERE added_at < ? AND (name != '' OR phone != '')",
                         ((now - timedelta(hours=WAIT_KEEP_HOURS)).isoformat(),))
            conn.execute("DELETE FROM pos_table_waitlist WHERE added_at < ?", ((now - timedelta(days=WAIT_COUNT_DAYS)).isoformat(),))
            rows = conn.execute("SELECT u.*, t.name AS table_name FROM pos_table_turns u JOIN pos_tables t ON t.id = u.table_id"
                                " WHERE u.needs_clean = 1 AND u.cleaned_at IS NULL AND u.clean_alerted_at IS NULL"
                                " AND u.ended_at <= ? AND u.ended_at > ? AND t.active = 1 ORDER BY u.ended_at LIMIT 200",
                                (due, floor)).fetchall()
            for row in rows:
                biz, table = row["business_id"], row["table_id"]
                first = conn.execute("SELECT name, people FROM pos_table_waitlist WHERE business_id = ? AND state = 'waiting'"
                                     " AND added_at > ? ORDER BY added_at LIMIT 1",
                                     (biz, (now - timedelta(hours=WAIT_KEEP_HOURS)).isoformat())).fetchone()
                if first is None and _minutes(row["ended_at"], now) < CLEAN_ALERT_MINUTES:
                    continue  # nobody waiting: give the staff the full CLEAN_ALERT_MINUTES first (not marked: asked again)
                if self._order_state(conn, biz, table) is not None:
                    continue  # a desk order still open (billed, not closed): the table shows its order, not "clean"
                conn.execute("UPDATE pos_table_turns SET clean_alerted_at = ? WHERE id = ?", (now.isoformat(), row["id"]))
                newest = conn.execute("SELECT id FROM pos_table_turns WHERE business_id = ? AND table_id = ?"
                                      " ORDER BY ended_at DESC LIMIT 1", (biz, table)).fetchone()
                if newest is not None and newest["id"] != row["id"]:
                    continue  # a later turn of the same table: that one speaks
                if self._ordered_since(conn, biz, table, row["ended_at"], after=True) or conn.execute(
                        "SELECT 1 FROM pos_table_sits WHERE business_id = ? AND table_id = ? AND sat_at >= ? LIMIT 1",
                        (biz, table, row["ended_at"])).fetchone() is not None:
                    continue
                if self._told_today(conn, biz, table, day, clean=True) - 1 >= MAX_ALERTS_PER_TABLE_DAY:
                    continue
                out.append({"turn_id": row["id"], "business_id": biz, "table_id": table, "table_name": row["table_name"],
                            "minutes": _minutes(row["ended_at"], now),
                            "waiting": {"name": first["name"], "people": first["people"]} if first else None,
                            "users": self._tell(conn, biz, roles=_CLEAN_ROLES)})
        return out

    @staticmethod
    def _tell(conn: sqlite3.Connection, business_id: str, roles: tuple = _TELL_ROLES) -> List[str]:
        """The owner and the floor people (manager / waiter / cashier) with an app account; never kitchen or delivery.
        With [roles] = _CLEAN_ROLES: the manager / waiters only, the owner only when there is none of them."""
        owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        users = [owner["owner_user_id"]] if owner and owner["owner_user_id"] and "owner" in roles else []
        staff = [r for r in roles if r != "owner"]
        marks = ",".join("?" * len(staff))
        for r in conn.execute(f"SELECT app_user_id FROM pos_members WHERE business_id = ? AND active = 1 AND paused = 0"
                              f" AND role IN ({marks}) AND app_user_id IS NOT NULL AND app_user_id != ''",
                              (business_id, *staff)):
            users.append(r["app_user_id"])
        if not users and owner and owner["owner_user_id"]:
            users.append(owner["owner_user_id"])
        return list(dict.fromkeys(users))


def _india_day_start(now: datetime, days_back: int) -> str:
    """The start of today in India (minus [days_back] days), in the clock's own zone, as stored strings are."""
    local = (now if now.tzinfo else now.replace(tzinfo=timezone.utc)).astimezone(IST)
    start = datetime(local.year, local.month, local.day, tzinfo=IST) - timedelta(days=days_back)
    return start.astimezone(now.tzinfo or timezone.utc).isoformat() if now.tzinfo else \
        start.astimezone(timezone.utc).replace(tzinfo=None).isoformat()


def _between(a: Optional[str], b: Optional[str]) -> int:
    try:
        return max(0, int((datetime.fromisoformat(b) - datetime.fromisoformat(a)).total_seconds() // 60))
    except (TypeError, ValueError):
        return 0


def _avg(values: List[int]) -> int:
    return int(round(sum(values) / len(values))) if values else 0


def _phone(value: Any) -> str:
    """'' or 10 digits (Indian mobile); +91 / 0 in front is dropped. Anything else is refused."""
    digits = re.sub(r"\D", "", str(value or ""))
    if not digits:
        return ""
    if len(digits) == 12 and digits.startswith("91"):
        digits = digits[2:]
    elif len(digits) == 11 and digits.startswith("0"):
        digits = digits[1:]
    if len(digits) != 10 or digits[0] not in "6789":
        raise PosError(400, "phone", "Give a 10-digit mobile number, or leave it empty.")
    return digits


def _pair(tables: List[Dict[str, Any]], waitlist: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """Free (empty, not dirty) tables paired with the people waiting, oldest first: each party gets the smallest free
    table that seats them. A party no free table fits keeps its place; the next one may take a smaller table."""
    held = {w["table_id"] for w in waitlist if w["state"] == "called" and w["called_minutes"] < CALLED_HOLD_MINUTES}
    free = sorted((t for t in tables if t["state"] == "empty" and not t["dirty"] and not t.get("reserved_soon")
                   and t["id"] not in held),
                  key=lambda t: (t.get("seats") or 0, t["name"]))
    used: set = set()
    out = []
    for w in waitlist:
        if w["state"] != "waiting":
            continue
        table = next((t for t in free if t["id"] not in used and (t.get("seats") or 0) >= w["people"]), None)
        if table is None:
            continue
        used.add(table["id"])
        out.append({"wait_id": w["id"], "name": w["name"], "people": w["people"], "waited": w["waited"],
                    "table_id": table["id"], "table_name": table["name"], "seats": table.get("seats") or 0})
    return out


def clean_text(item: Dict[str, Any]) -> Dict[str, str]:
    """One push: a table to clean (Telugu first), and who is waiting for it, if anyone."""
    name = item["table_name"]
    w = item.get("waiting")
    te_wait = f" {w['name']} ({w['people']}) వేచి ఉన్నారు." if w else ""
    en_wait = f" {w['name']} ({w['people']}) waiting." if w else ""
    return {"title": f"టేబుల్ {name} · శుభ్రం చేయాలి",
            "body": f"కస్టమర్లు వెళ్ళి {item['minutes']} నిమిషాలైంది.{te_wait} · Table {name}: please clean it.{en_wait}",
            "route": f"/pos/{item['business_id']}/tables/watch", "key": f"tableclean:{item['turn_id']}"}


def alert_text(item: Dict[str, Any]) -> Dict[str, str]:
    """One notification, Telugu first (the staff hear it)."""
    name, minutes = item["table_name"], item["minutes"]
    return {"title": f"టేబుల్ {name} · కస్టమర్ వేచి ఉన్నారు",
            "body": f"{minutes} నిమిషాలుగా కూర్చున్నారు. వెళ్ళి ఆర్డర్ తీసుకోండి. · Table {name}: seated {minutes} min, order to be taken.",
            "route": f"/pos/{item['business_id']}/tables/watch", "key": f"tablewatch:{item['sit_id']}"}
