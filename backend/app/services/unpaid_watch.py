"""Goods given, money not in: one gentle message to the owner and the cashier (owner 2026-12-24, design
docs/designs/unpaid-bill/, the part without a camera).

Plain database facts, no AI call. A desk order is asked about when it was GIVEN and money is still owed:

* takeaway somebody marked handed / done by hand: the shop's wait (2 minutes unless the owner says another) after that;
* a parcel made at the shop's own counter / desk phone that is ready: 20 minutes, asked as "was it taken?";
* a table that asked for its bill: 10 minutes after.

Never: delivery (the money comes at the door), pay-first, safe-pay and print orders, a closed day, and money somebody already
decided about (a pay date, a part payment, a bill made unpaid on a customer on purpose, money taken on the account).

One row per order for ever, one message + one more 5 minutes later, then it waits in the day close. ASKODOX never decides that
money came: a person's yes writes it, and a UPI notice is only named on the card. Nothing here talks to the customer."""
from __future__ import annotations

import json
import logging
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.services import pay_when
from app.services.account_identity import phone_key
from app.services.pos_store import IST, PosError

log = logging.getLogger(__name__)

WAIT_MIN = 2
WAIT_LIMITS = (1, 60)
READY_WAIT = timedelta(minutes=20)
TABLE_WAIT = timedelta(minutes=10)
AGAIN_AFTER = timedelta(minutes=5)
TOO_OLD = timedelta(hours=2)  # given longer ago than this when first seen (a restart, a new switch): never asked
ANSWERING_STALE = timedelta(minutes=2)
UPI_BEFORE, UPI_AFTER = timedelta(minutes=30), timedelta(minutes=30)
HERE = ("counter", "desk_phone", "reception")
OPEN = ("asked", "no", "left")  # a yes still works on all three; only 'asked' is on the screen
CREDIT_DAYS = 7
CANCEL_WHY = "సరుకు తీసుకోలేదు (goods not taken)"
ROUTE = "/?unpaid=1"

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS pos_unpaid_asks (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, order_id TEXT NOT NULL,"
    " why TEXT NOT NULL, given_at TEXT NOT NULL, local_date TEXT NOT NULL, amount_paise INTEGER, state TEXT NOT NULL,"
    " told_at TEXT NOT NULL, told_again INTEGER NOT NULL DEFAULT 0, answer_by TEXT NOT NULL DEFAULT '',"
    " answered_at TEXT NOT NULL DEFAULT '', how TEXT NOT NULL DEFAULT '', UNIQUE (order_id))",
    "CREATE INDEX IF NOT EXISTS idx_pos_unpaid_asks_biz ON pos_unpaid_asks(business_id, state, local_date)",
    "CREATE TABLE IF NOT EXISTS pos_unpaid_settings (business_id TEXT PRIMARY KEY, on_ INTEGER NOT NULL DEFAULT 1,"
    " wait_min INTEGER NOT NULL DEFAULT 2, updated_by TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '')",
    # the counter camera's own list (counter_camera.py): one UPI notice belongs to ONE bill, whoever used it
    "CREATE TABLE IF NOT EXISTS counter_camera_upi (event_id TEXT PRIMARY KEY, ask_id TEXT NOT NULL UNIQUE)",
)


def _has(conn: sqlite3.Connection, table: str) -> bool:
    return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (table,)).fetchone() is not None


def _at(value: Any) -> Optional[datetime]:
    try:
        at = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except (TypeError, ValueError):
        return None
    return at if at.tzinfo else at.replace(tzinfo=timezone.utc)


def day_unpaid(conn: sqlite3.Connection, business_id: str, local_date: str) -> Dict[str, int]:
    """Day close: "2 bills, Rs 1,200 did not come" -- asked about that day and nobody said how it ended."""
    if not _has(conn, "pos_unpaid_asks"):
        return {"count": 0, "paise": 0}
    row = conn.execute("SELECT COUNT(*) AS n, COALESCE(SUM(amount_paise), 0) AS p FROM pos_unpaid_asks WHERE business_id = ?"
                       " AND local_date = ? AND state IN ('asked', 'no', 'left', 'answering')",
                       (business_id, local_date)).fetchone()
    return {"count": int(row["n"]), "paise": int(row["p"])}


class UnpaidWatch:
    def __init__(self, desk: Any, *, clock: Optional[Callable[[], datetime]] = None) -> None:
        self.desk = desk
        self.store = desk.store
        self._clock = clock
        with self.store._tx() as conn:
            for sql in SCHEMA:
                conn.execute(sql)

    def _now(self) -> datetime:
        return self._clock() if self._clock else self.desk._now()

    # ------------------------------------------------------------------ settings
    def _settings(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, Any]:
        row = conn.execute("SELECT on_, wait_min FROM pos_unpaid_settings WHERE business_id = ?", (business_id,)).fetchone()
        return {"on": bool(row["on_"]) if row else True, "wait_min": int(row["wait_min"]) if row else WAIT_MIN}

    def set_settings(self, business_id: str, user: str, on: Optional[bool] = None, wait_min: Optional[int] = None) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "settings")
            now = self._settings(conn, business_id)
            wait = now["wait_min"] if wait_min is None else max(WAIT_LIMITS[0], min(WAIT_LIMITS[1], int(wait_min)))
            keep = now["on"] if on is None else bool(on)
            conn.execute("INSERT INTO pos_unpaid_settings (business_id, on_, wait_min, updated_by, updated_at) VALUES (?,?,?,?,?)"
                         " ON CONFLICT(business_id) DO UPDATE SET on_ = excluded.on_, wait_min = excluded.wait_min,"
                         " updated_by = excluded.updated_by, updated_at = excluded.updated_at",
                         (business_id, 1 if keep else 0, wait, user, self._now().isoformat()))
            return self._settings(conn, business_id)

    # ------------------------------------------------------------------ facts
    def _people(self, conn: sqlite3.Connection, business_id: str) -> List[str]:
        """The owner and the cashiers who may both bill and collect: nobody is asked what they cannot answer."""
        out = []
        for p in self.desk._people(conn, business_id):
            if p["role"] == "owner" or (p["role"] == "cashier" and {"sell", "collect"} <= self.store.permissions_of(
                    conn, business_id, p["id"], p["role"])):
                out.append(p["id"])
        return list(dict.fromkeys(out))

    def _given(self, conn: sqlite3.Connection, row: Dict[str, Any], wait: timedelta) -> Optional[tuple]:
        """(why, when it was given, when to ask) or None. Times come from the order's own timeline."""
        stage, kind = row["stage"], row["kind"]
        if kind == "takeaway" and stage in ("handed", "done"):
            e = conn.execute("SELECT actor, at FROM pos_desk_events WHERE order_id = ? AND stage IN ('handed', 'done')"
                             " ORDER BY id LIMIT 1", (row["id"],)).fetchone()
            at = _at(e["at"]) if e is not None and not str(e["actor"]).startswith("system") else None
            return ("given", at, at + wait) if at else None
        if kind == "takeaway" and stage in ("ready", "packed") and row["source"] in HERE:
            e = conn.execute("SELECT at FROM pos_desk_events WHERE order_id = ? AND stage = 'ready' ORDER BY id LIMIT 1",
                             (row["id"],)).fetchone()
            at = _at(e["at"]) if e is not None else None
            return ("ready", at, at + READY_WAIT) if at else None
        if kind == "dine_in" and _has(conn, "pos_desk_requests"):
            e = conn.execute("SELECT created_at FROM pos_desk_requests WHERE order_id = ? AND kind = 'bill'"
                             " ORDER BY created_at DESC LIMIT 1", (row["id"],)).fetchone()
            at = _at(e["created_at"]) if e is not None else None
            return ("table", at, at + TABLE_WAIT) if at else None
        return None

    def _owed(self, conn: sqlite3.Connection, row: Dict[str, Any], *, exact: bool = True) -> Optional[Dict[str, Any]]:
        """None = nothing to ask about. {"paise": None} = owed, but only the order page knows how much."""
        if row["kind"] == "delivery" or row["stage"] in ("placed", "accepting", "awaiting_pay", "rejected", "cancelled"):
            return None
        if pay_when.is_first(row) or (row.get("pay_choice") or "") == "escrow" or self.desk._is_print(conn, row["id"]):
            return None
        biz, invoice_id = row["business_id"], row.get("invoice_id")
        if invoice_id:
            inv = conn.execute("SELECT * FROM pos_invoices WHERE id = ?", (invoice_id,)).fetchone()
            due = pay_when.due_paise(conn, invoice_id)
            if inv is None or not due:
                return None
            # only the bill ASKODOX made by itself on accepting (pos_frontdesk._bill_on_accept) is "nobody said anything yet"
            if inv["client_txn_id"] != f"dskbill-{row['id']}" or int(inv["paid_paise"] or 0) or self.desk.bills._settled(conn, invoice_id):
                return None
            if _has(conn, "pos_due_followups") and conn.execute(
                    "SELECT 1 FROM pos_due_followups WHERE invoice_id = ? AND COALESCE(promised_date, '') != ''",
                    (invoice_id,)).fetchone():
                return None
            if inv["customer_id"] and (conn.execute(
                    "SELECT 1 FROM pos_payments WHERE business_id = ? AND customer_id = ? AND kind = 'collection' AND at >= ?",
                    (biz, inv["customer_id"], inv["issued_at"])).fetchone()
                    or self.store._balance(conn, biz, inv["customer_id"]) <= 0):
                return None  # the money was taken on the customer's account
            return {"paise": due}
        # no bill yet: billed from the table page (which does not write on the desk order) = nothing owed here
        if not row.get("pos_order_id"):
            return None
        order = conn.execute("SELECT status FROM pos_orders WHERE id = ?", (row["pos_order_id"],)).fetchone()
        left = [dict(i) for i in conn.execute("SELECT product_id, qty_milli FROM pos_order_items WHERE order_id = ? AND status IN"
                                              " ('pending', 'sent')", (row["pos_order_id"],))]
        billed = conn.execute("SELECT 1 FROM pos_order_items WHERE order_id = ? AND invoice_id IS NOT NULL",
                              (row["pos_order_id"],)).fetchone()
        if order is None or order["status"] != "open" or not left or billed:
            return None
        if any(i.get("deal_id") for i in json.loads(row["items_json"] or "[]")):
            return {"paise": None}
        return {"paise": self.desk._bill_total(conn, biz, left) if exact else 0}

    def _upi(self, conn: sqlite3.Connection, row: Dict[str, Any], ask: Dict[str, Any], amount: Optional[int]) -> Optional[Dict[str, Any]]:
        """The money notice that looks like this order's: its own QR first, else ONE free notice of exactly this amount, and
        only while no other open ask of the shop has the same amount. It is named on the card, never believed by itself."""
        if not amount:
            return None
        biz = row["business_id"]
        if _has(conn, "pos_payment_requests"):
            own = conn.execute("SELECT id, status FROM pos_payment_requests WHERE business_id = ? AND ref_key IN (?, ?) AND"
                               " status IN ('matched', 'confirmed') ORDER BY created_at DESC LIMIT 1",
                               (biz, f"desk:{row['id']}", f"order:{row['id']}")).fetchone()
            if own is not None:
                return {"event_id": "", "own": True, "app": "UPI"}
        if (row.get("pay_choice") or "") == "online":
            return {"event_id": "", "own": True, "app": "UPI"}
        if not _has(conn, "pos_payment_events") or conn.execute(
                "SELECT 1 FROM pos_unpaid_asks WHERE business_id = ? AND id != ? AND amount_paise = ? AND state IN"
                " ('asked', 'no', 'left', 'answering')", (biz, ask["id"], amount)).fetchone():
            return None
        given = _at(ask["given_at"]) or self._now()
        taken = (" AND NOT EXISTS (SELECT 1 FROM pos_payment_requests r WHERE r.business_id = e.business_id AND"
                 " r.matched_event_id = e.id)") if _has(conn, "pos_payment_requests") else ""
        rows = [r for r in conn.execute(
            "SELECT e.id, e.source_label, e.received_at FROM pos_payment_events e LEFT JOIN counter_camera_upi u ON"
            " u.event_id = e.id WHERE e.business_id = ? AND e.test = 0 AND e.status != 'failed' AND e.amount_paise = ? AND (u.event_id IS NULL OR"
            " u.ask_id = ?)" + taken, (biz, amount, ask["id"]))
            if (when := _at(r["received_at"])) and given - UPI_BEFORE <= when <= given + UPI_AFTER]
        return {"event_id": rows[0]["id"], "own": False, "app": rows[0]["source_label"] or "UPI"} if len(rows) == 1 else None

    # ------------------------------------------------------------------ the look (job, every 30 s)
    def tick(self) -> Dict[str, int]:
        now = self._now()
        new: Dict[str, List[Dict[str, Any]]] = {}
        again: Dict[str, List[Dict[str, Any]]] = {}
        since = (now - TOO_OLD).isoformat()
        with self.store._connect() as conn:  # reading only: the write lock is taken only when there is something to write
            rows = [dict(r) for r in conn.execute(
                "SELECT o.* FROM pos_desk_orders o LEFT JOIN pos_unpaid_asks a ON a.order_id = o.id WHERE a.id IS NULL AND"
                " o.kind IN ('takeaway', 'dine_in') AND o.stage IN ('accepted', 'preparing', 'ready', 'packed', 'served',"
                " 'handed', 'done') AND o.updated_at >= ? ORDER BY o.updated_at LIMIT 2000", (since,))]
            shops: Dict[str, Dict[str, Any]] = {}
            due_now = []
            for row in rows:
                biz = row["business_id"]
                s = shops.setdefault(biz, {**self._settings(conn, biz), "closed": conn.execute(
                    "SELECT 1 FROM pos_day_close WHERE business_id = ? AND local_date = ?",
                    (biz, now.astimezone(IST).date().isoformat())).fetchone() is not None})
                if not s["on"] or s["closed"]:
                    continue
                given = self._given(conn, row, timedelta(minutes=s["wait_min"]))
                if given and given[2] <= now <= given[2] + TOO_OLD and self._owed(conn, row, exact=False):
                    due_now.append((row, given))
            waiting = [dict(r) for r in conn.execute("SELECT * FROM pos_unpaid_asks WHERE state IN ('asked', 'no', 'answering')")]
        for row, given in due_now:
            with self.store._tx() as conn:
                fresh = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (row["id"],)).fetchone()
                owed = self._owed(conn, dict(fresh)) if fresh is not None else None
                if owed is None:
                    continue
                ask = {"id": f"unp_{uuid.uuid4().hex[:20]}", "business_id": row["business_id"], "order_id": row["id"],
                       "why": given[0], "given_at": given[1].isoformat(), "amount_paise": owed["paise"]}
                if conn.execute("INSERT OR IGNORE INTO pos_unpaid_asks (id, business_id, order_id, why, given_at, local_date,"
                                " amount_paise, state, told_at) VALUES (?,?,?,?,?,?,?,'asked',?)",
                                (ask["id"], ask["business_id"], ask["order_id"], ask["why"], ask["given_at"],
                                 now.astimezone(IST).date().isoformat(), ask["amount_paise"], now.isoformat())).rowcount:
                    new.setdefault(row["business_id"], []).append(ask)
        for ask in waiting:
            state = self._refresh(ask, now)
            if state in ("asked", "no") and not ask["told_again"] and _at(ask["told_at"]) + AGAIN_AFTER <= now:
                with self.store._tx() as conn:
                    took = conn.execute("UPDATE pos_unpaid_asks SET state = 'asked', told_again = 1, told_at = ? WHERE id = ? AND"
                                        " told_again = 0 AND state IN ('asked', 'no')", (now.isoformat(), ask["id"])).rowcount
                if took:
                    again.setdefault(ask["business_id"], []).append(ask)
        for asks, key in ((new, "1"), (again, "2")):
            for biz, some in asks.items():
                self._tell(biz, some, key)
        return {"asked": sum(map(len, new.values())), "again": sum(map(len, again.values()))}

    def _refresh(self, ask: Dict[str, Any], now: datetime) -> str:
        """Paid or decided some other way = the ask closes by itself; an answer that never finished opens again."""
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (ask["order_id"],)).fetchone()
            gone = row is None or self._owed(conn, dict(row), exact=False) is None
        stuck = ask["state"] == "answering" and (_at(ask["answered_at"]) or now) < now - ANSWERING_STALE
        if ask["state"] == "answering" and not stuck:
            return "answering"
        if gone or stuck:
            with self.store._tx() as conn:
                conn.execute("UPDATE pos_unpaid_asks SET state = ? WHERE id = ? AND state = ?",
                             ("settled" if gone else "asked", ask["id"], ask["state"]))
                if stuck and not gone:
                    conn.execute("DELETE FROM counter_camera_upi WHERE ask_id = ?", (ask["id"],))
            return "settled" if gone else "asked"
        return ask["state"]

    def _tell(self, business_id: str, asks: List[Dict[str, Any]], key: str) -> None:
        with self.store._connect() as conn:
            people = self._people(conn, business_id)
            shop = conn.execute("SELECT name FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()["name"]
            token = self._token(conn, asks[0]["order_id"])
        known = [a["amount_paise"] for a in asks if a["amount_paise"]]
        if len(asks) > 1:
            title = f"{shop}: {len(asks)} బిల్లుల డబ్బు ఇంకా రాలేదు"
            body = f"మొత్తం {pay_when.rupees(sum(known))}. ఒకసారి చూడండి." if known else "ఒకసారి చూడండి."
        else:
            what = pay_when.rupees(known[0]) if known else "డబ్బు"
            title = f"{shop}: {what} ఇంకా రాలేదు"
            body = f"టోకెన్ {token}. డబ్బు వచ్చిందా?" if token else "డబ్బు వచ్చిందా?"
        # words only: never spoken in the shop, where the customer stands (owner's picture 2026-12-24)
        self.desk._push(people, title, body, ROUTE, f"unpaid:{asks[0]['id']}:{key}")

    @staticmethod
    def _token(conn: sqlite3.Connection, order_id: str) -> int:
        from app.services.fast_order import token_of

        row = conn.execute("SELECT notes FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
        return token_of(dict(row)) if row is not None else 0

    # ------------------------------------------------------------------ the card
    def _view(self, conn: sqlite3.Connection, ask: Dict[str, Any], user: str) -> Dict[str, Any]:
        row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (ask["order_id"],)).fetchone())
        biz = ask["business_id"]
        shop = conn.execute("SELECT name FROM pos_businesses WHERE id = ?", (biz,)).fetchone()["name"]
        table = conn.execute("SELECT name FROM pos_tables WHERE id = ?", (row["table_id"],)).fetchone() if row.get("table_id") else None
        role = self.store.role_of(conn, biz, user)
        may = self.store.permissions_of(conn, biz, user, role)
        customer = False
        if row.get("invoice_id"):
            customer = bool(conn.execute("SELECT customer_id FROM pos_invoices WHERE id = ?", (row["invoice_id"],)).fetchone()["customer_id"])
        items = [{"name": i.get("name") or "", "qty_milli": int(i.get("qty_milli") or 0), "unit": i.get("unit") or ""}
                 for i in json.loads(row["items_json"] or "[]") if i.get("status") != "unavailable"]
        given = _at(ask["given_at"]) or self._now()
        return {"id": ask["id"], "business_id": biz, "shop": shop, "order_id": row["id"], "why": ask["why"], "state": ask["state"],
                "token": self._token(conn, row["id"]), "table": table["name"] if table else "", "name": row["customer_name"] or "",
                "items": items[:6], "more_items": max(0, len(items) - 6), "amount_paise": ask["amount_paise"],
                "minutes": max(0, int((self._now() - given).total_seconds() // 60)), "open_order": not ask["amount_paise"],
                "customer_known": customer or bool(row["customer_phone"] or row["customer_user"]),
                "upi": self._upi(conn, row, ask, ask["amount_paise"]),
                "can_cancel": "cancel" in may and row["stage"] != "done", "can_set": role == "owner", **{
                    "wait_min": self._settings(conn, biz)["wait_min"]}}

    def mine(self, user: str) -> Dict[str, Any]:
        """Everything this person can answer now, oldest first, across their shops."""
        out, keeper = [], False
        with self.store._connect() as conn:
            shops = [r["id"] for r in conn.execute("SELECT id FROM pos_businesses WHERE owner_user_id = ?", (user,))]
            shops += [r["business_id"] for r in conn.execute(
                "SELECT business_id FROM pos_members WHERE app_user_id = ? AND active = 1", (user,))]
            for biz in dict.fromkeys(shops):
                rows = [dict(r) for r in conn.execute("SELECT * FROM pos_unpaid_asks WHERE business_id = ? AND state = 'asked'"
                                                      " ORDER BY told_at LIMIT 12", (biz,))]
                if user not in self._people(conn, biz):
                    continue
                keeper = True
                for ask in rows:
                    row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (ask["order_id"],)).fetchone()
                    if row is not None and self._owed(conn, dict(row), exact=False) is not None:
                        out.append(self._view(conn, ask, user))
        return {"asks": out, "keeper": keeper}

    # ------------------------------------------------------------------ the answer
    def answer(self, business_id: str, user: str, ask_id: str, said: str, *, how: str = "", method: str = "cash",
               amount_paise: int = 0, total_paise: Optional[int] = None, upi_event_id: str = "", name: str = "",
               phone: str = "") -> Dict[str, Any]:
        """yes = all of it (``method`` cash | upi); no = still owed; edit = ``how`` part | due | cancel.
        Claim -> commit -> the shop's own steps (each opens its own transaction) -> look at what is really owed -> close."""
        if said not in ("yes", "no", "edit") or method not in ("cash", "upi") or (said == "edit" and how not in ("part", "due", "cancel")):
            raise PosError(400, "said", "Say yes or no.")
        how = "all" if said == "yes" else how
        now = self._now()
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "sell")
            self.store._require(conn, business_id, user, "collect")
            if how == "cancel" and said == "edit":
                self.store._require(conn, business_id, user, "cancel")
            ask = conn.execute("SELECT * FROM pos_unpaid_asks WHERE id = ? AND business_id = ?", (ask_id, business_id)).fetchone()
            if ask is None:
                raise PosError(404, "ask", "This question is gone.")
            ask = dict(ask)
            if said == "no":
                conn.execute("UPDATE pos_unpaid_asks SET state = CASE WHEN told_again = 1 THEN 'left' ELSE 'no' END, answer_by = ?,"
                             " answered_at = ?, told_at = ? WHERE id = ? AND state = 'asked'", (user, now.isoformat(), now.isoformat(), ask_id))
                return {"state": "no", "again": not ask["told_again"], "amount_paise": ask["amount_paise"]}
            stale = (_at(ask["answered_at"]) or now) < now - ANSWERING_STALE
            if ask["state"] not in OPEN and not (ask["state"] == "answering" and stale):
                raise PosError(409, "already_answered", "Someone already answered this one.", state=ask["state"])
            row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (ask["order_id"],)).fetchone())
            owed = self._owed(conn, row)
            if owed is None:
                conn.execute("UPDATE pos_unpaid_asks SET state = 'settled' WHERE id = ?", (ask_id,))
                return {"state": "settled", "amount_paise": ask["amount_paise"]}
            total = owed["paise"]
            if how != "cancel":
                if not total:
                    raise PosError(409, "open_order", "Open the order to bill this one.")
                if total != ask["amount_paise"]:
                    conn.execute("UPDATE pos_unpaid_asks SET amount_paise = ? WHERE id = ?", (total, ask_id))
                changed = total_paise is None or int(total_paise) != total
            else:
                changed = False
            if not changed:
                part = int(amount_paise or 0)
                if how == "part" and not 0 < part < total:
                    raise PosError(400, "amount", "Amount must be between ₹0.01 and the balance.")
                event = ""
                if how == "all" and method == "upi" and upi_event_id:
                    seen = self._upi(conn, row, {**ask, "amount_paise": total}, total)
                    if seen is None or seen["event_id"] != upi_event_id:
                        raise PosError(409, "upi_taken", "That payment is already linked to another bill.")
                    event = upi_event_id
                has_customer = bool(row.get("invoice_id"))
                conn.execute("UPDATE pos_unpaid_asks SET state = 'answering', answer_by = ?, answered_at = ? WHERE id = ?",
                             (user, now.isoformat(), ask_id))
                if event:
                    conn.execute("INSERT OR IGNORE INTO counter_camera_upi (event_id, ask_id) VALUES (?, ?)", (event, ask_id))
        if changed:  # outside the transaction, so the new amount stays on the card
            raise PosError(409, "price_changed", "The total changed. Please look again.", total_paise=total)
        oid = row["id"]
        try:
            if how == "cancel":
                self.desk.reject(business_id, user, oid, CANCEL_WHY)
            elif how == "all":
                self._pay(business_id, user, ask_id, oid, how, [{"method": method, "amount_paise": total}], None)
            else:
                customer = None
                if not has_customer:
                    customer = self._customer(business_id, user, row, name, phone)
                money = [{"method": method, "amount_paise": part}] if how == "part" else []
                self._pay(business_id, user, ask_id, oid, how, money, customer)
        except Exception:
            with self.store._tx() as conn:  # nothing was finished: the same question is open again
                conn.execute("UPDATE pos_unpaid_asks SET state = ?, answered_at = '' WHERE id = ? AND state = 'answering'",
                             (ask["state"] if ask["state"] in OPEN else "asked", ask_id))
                conn.execute("DELETE FROM counter_camera_upi WHERE ask_id = ?", (ask_id,))
            raise
        return self._finish(business_id, user, ask_id, oid, how, method, total or 0)

    def _customer(self, business_id: str, user: str, row: Dict[str, Any], name: str, phone: str) -> str:
        from app.services.pos_quick_bill import PosQuickBill

        return PosQuickBill(self.store)._customer(business_id, user, {
            "name": name or row["customer_name"], "phone": phone or row["customer_phone"] or phone_key(row["customer_user"] or "")})

    def _pay(self, business_id: str, user: str, ask_id: str, order_id: str, how: str, money: List[Dict[str, Any]],
             customer: Optional[str]) -> None:
        # the answer and its amount are in the id: the same answer sent again is one payment, another answer is its own
        paid = sum(int(m["amount_paise"]) for m in money)
        self.desk.bill(business_id, user, order_id, payments=money, customer_id=customer,
                       client_txn_id=f"{ask_id}-{how}-{paid}"[:60])

    def _finish(self, business_id: str, user: str, ask_id: str, order_id: str, how: str, method: str, asked: int) -> Dict[str, Any]:
        now = self._now()
        with self.store._connect() as conn:
            row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())
            due = pay_when.due_paise(conn, row["invoice_id"])
        pay_date = ""
        if how in ("part", "due") and due and row["invoice_id"]:
            pay_date = (now.astimezone(IST).date() + timedelta(days=CREDIT_DAYS)).isoformat()
            try:  # the credit is already on the customer: a problem with the date never undoes money that was written
                from app.services.pos_dues_followup import PosDuesFollowup

                PosDuesFollowup(self.store, self.desk.bills).set_date(business_id, user, row["invoice_id"], pay_date)
            except Exception:
                log.exception("unpaid: no pay date on %s", row["invoice_id"])
                pay_date = ""
        state = "cancelled" if how == "cancel" else "credit" if due else "paid"
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_unpaid_asks SET state = ?, how = ? WHERE id = ?",
                         (state, how if how != "all" else method, ask_id))
            if state in ("paid", "cancelled") and _has(conn, "pos_payment_requests"):
                conn.execute("UPDATE pos_payment_requests SET status = 'cancelled', updated_at = ? WHERE business_id = ? AND"
                             " ref_key IN (?, ?) AND status IN ('pending', 'matched')",
                             (now.isoformat(), business_id, f"desk:{order_id}", f"order:{order_id}"))
        return {"state": state, "how": how, "method": method, "amount_paise": asked, "due_paise": int(due or 0),
                "invoice_id": row["invoice_id"] or "", "pay_date": pay_date}


def service(container: Any, desk: Any) -> UnpaidWatch:
    existing = getattr(container, "unpaid_watch", None)
    if existing is None or existing.desk is not desk:
        existing = UnpaidWatch(desk)
        try:
            container.unpaid_watch = existing
        except Exception:
            pass
    return existing
