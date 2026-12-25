"""Change at the door (owner 2026-12-25; design docs/designs/fair-deal/, section V2 binding).

"I give ₹1000 for a ₹400 bill, ₹600 must come back": said at order time, so the delivery person carries the change; at the door
both phones show the same figures. Nobody is accused: a "no" only means "not in my hand yet". ASKODOX holds no money, every
figure here is a record between the people. Nothing here ever blocks an order or a delivery.

door: '' nothing written | exact (written: paid exactly) | asked (the customer is asked) | not_yet (customer: not in my hand) |
owed_ask (the person has no change; is the amount right?) | owed (the shop gives it later) | settled (the shop says it gave it) |
agreed."""
from __future__ import annotations

import re
import sqlite3
from datetime import timedelta
from typing import Any, Callable, Dict, List, Optional

from app.services import pay_when
from app.services.pos_store import PosError

SCHEMA = ("CREATE TABLE IF NOT EXISTS pos_change (order_id TEXT PRIMARY KEY, business_id TEXT NOT NULL,"
          " note_paise INTEGER NOT NULL DEFAULT 0, has TEXT NOT NULL DEFAULT '', from_shop_paise INTEGER NOT NULL DEFAULT 0,"
          " due_paise INTEGER NOT NULL DEFAULT 0, given_paise INTEGER NOT NULL DEFAULT 0, claim_paise INTEGER NOT NULL DEFAULT 0,"
          " door TEXT NOT NULL DEFAULT '', held INTEGER NOT NULL DEFAULT 0, updated_at TEXT NOT NULL)")
EXACT = -1  # "I give exactly the bill": a choice, so it stays right when the bill changes
HAS = ("yes", "shop", "no")
OPEN = ("asked", "not_yet", "owed_ask", "owed", "settled")
MAX_BACK = 2_000_00  # more change than this is a slip of the finger
KEEP_DAYS = 180
OVER = ("rejected", "cancelled")
ARRIVED = ("delivered", "done", "handed")


def ensure_schema(conn: sqlite3.Connection) -> None:
    conn.execute(SCHEMA)


def rupees(paise: int) -> str:
    whole, rest = divmod(int(paise), 100)
    return f"₹{whole}" + (f".{rest:02d}" if rest else "")


def chips(due: int) -> List[int]:
    """The round amounts people hand over for this bill (paise), smallest first. Dart twin: askodoxCashNotes."""
    out: List[int] = []
    for step in (100_00, 500_00, 1000_00):
        up = -(-due // step) * step
        if up > due and up not in out:
            out.append(up)
        elif up == due and step != 1000_00 and up + step not in out:
            out.append(up + step)
    return sorted(out)[:3]


def clean(value: Any) -> int:
    """A note amount from any app; anything that is not a sensible amount = 0 (not said). Never raises."""
    if isinstance(value, bool):
        return 0
    try:
        amount = int(value)
    except (TypeError, ValueError, OverflowError):
        return 0
    return amount if amount == EXACT or 0 < amount <= 10_00_000_00 else 0


def due(conn: sqlite3.Connection, order: Dict[str, Any]) -> int:
    """ONE answer everywhere: the live bill's balance, else the bill worked out when it was placed, else the items' sum."""
    live = pay_when.due_paise(conn, order.get("invoice_id"))
    if live is not None:
        return live
    if order.get("bill_paise"):
        return int(order["bill_paise"])
    import json

    return sum(int(i["price_paise"]) * int(i["qty_milli"]) // 1000 for i in json.loads(order.get("items_json") or "[]")
               if i.get("status") != "unavailable")


def _row(conn: sqlite3.Connection, order_id: str) -> Dict[str, Any]:
    got = conn.execute("SELECT * FROM pos_change WHERE order_id = ?", (order_id,)).fetchone()
    return dict(got) if got else {}


def _save(conn: sqlite3.Connection, order: Dict[str, Any], now: str, **fields: Any) -> None:
    conn.execute("INSERT OR IGNORE INTO pos_change (order_id, business_id, updated_at) VALUES (?,?,?)",
                 (order["id"], order["business_id"], now))
    fields["updated_at"] = now
    conn.execute(f"UPDATE pos_change SET {', '.join(k + ' = ?' for k in fields)} WHERE order_id = ?",
                 (*fields.values(), order["id"]))


def cash_order(order: Dict[str, Any]) -> bool:
    """Can cash be handed over at this order's door at all?"""
    return (order.get("kind") == "delivery" and order.get("stage") not in OVER and not pay_when.is_first(order)
            and (order.get("pay_choice") or "") not in ("escrow", "online") and not (order.get("courier") or ""))


def view(conn: sqlite3.Connection, order: Dict[str, Any]) -> Optional[Dict[str, Any]]:
    """What a page shows; None = nothing about change on this order."""
    row = _row(conn, order["id"])
    door = row.get("door") or ""
    if not door and not cash_order(order):
        return None
    now_due = int(row["due_paise"]) if door else due(conn, order)
    if not door and now_due <= 0:
        return None
    said = int(row.get("note_paise") or 0)
    note = now_due if said == EXACT else said
    if note < now_due:  # the bill grew over the note: it is asked again
        note = 0
    given = int(row.get("given_paise") or 0)
    return {"due_paise": now_due, "note_paise": note, "exact": said == EXACT, "carry_paise": max(0, note - now_due),
            "has": row.get("has") or "", "door": door, "given_paise": given, "back_paise": max(0, given - now_due),
            "claim_paise": int(row.get("claim_paise") or 0), "chips": chips(now_due),
            "can_note": not door and order.get("stage") not in ARRIVED}


def keep_note(conn: sqlite3.Connection, order: Dict[str, Any], value: Any, now: str) -> bool:
    """The amount said with the order itself: a wrong one is dropped, the order goes in all the same."""
    note = clean(value)
    total = due(conn, order)
    if not note or not cash_order(order) or (note != EXACT and not total <= note <= total + MAX_BACK):
        return False
    _save(conn, order, now, note_paise=note)
    return True


def carry_line(got: Optional[Dict[str, Any]]) -> str:
    """The line for the delivery person ('' = no change to carry)."""
    if not got or got["door"] or got["carry_paise"] <= 0:
        return ""
    return (f"కస్టమర్ {rupees(got['note_paise'])} ఇస్తారు, {rupees(got['carry_paise'])} చిల్లర తీసుకెళ్ళండి · "
            f"Carry {rupees(got['carry_paise'])} change")


def on_finish(conn: sqlite3.Connection, order: Dict[str, Any], collected: int, now: str) -> bool:
    """The person finished with CASH (any app, any page): what is written is shown to the customer. True = they are asked."""
    row = _row(conn, order["id"])
    if row.get("door"):
        return False
    said = int(row.get("note_paise") or 0)
    given = said if said > collected else collected
    _save(conn, order, now, due_paise=collected, given_paise=given, door="asked" if given > collected else "exact")
    return given > collected


def extra_cash(conn: sqlite3.Connection, order_id: str) -> int:
    """Money the person still holds beside the bill: change taken from the shop, and change not given at the door."""
    row = _row(conn, order_id) if order_id else {}
    if not row:
        return 0
    return int(row["from_shop_paise"]) + (max(0, int(row["given_paise"]) - int(row["due_paise"])) if row["held"] else 0)


class ChangeMoney:
    def __init__(self, store: Any, push: Optional[Callable[[str, str, str, str, str], None]] = None) -> None:
        self.store, self._push = store, push or (lambda *a: None)
        with store._tx() as conn:
            ensure_schema(conn)
            if conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'pos_dlv_jobs'").fetchone() is None:
                from app.services.pos_delivery_jobs import MIGRATIONS, SCHEMA as JOBS

                for statement in JOBS:  # an order can be noted before the first delivery person ever existed
                    conn.execute(statement)
                for table, column, kind in MIGRATIONS:
                    conn.execute(f"ALTER TABLE {table} ADD COLUMN {column} {kind}")

    # ------------------------------------------------------------------ finding the order
    @staticmethod
    def _order(conn: sqlite3.Connection, order_id: str, customer: Optional[str] = None) -> Dict[str, Any]:
        row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
        if row is None or (customer is not None and row["customer_user"] != customer) or not order_id:
            raise PosError(404, "order", "Order not found.")
        return dict(row)

    @staticmethod
    def _job(conn: sqlite3.Connection, order_id: str) -> Dict[str, Any]:
        row = conn.execute("SELECT * FROM pos_dlv_jobs WHERE desk_order_id = ? AND status != 'cancelled' ORDER BY created_at"
                           " DESC LIMIT 1", (order_id,)).fetchone()
        return dict(row) if row else {}

    def _my_job(self, conn: sqlite3.Connection, user: str, job_id: str) -> Dict[str, Any]:
        row = conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ? AND assignee_user = ?", (job_id, user)).fetchone()
        if row is None or row["status"] not in ("given", "picked", "done") or not row["desk_order_id"]:
            raise PosError(404, "job", "Job not found.")
        return dict(row)

    def order_by_link(self, token: str) -> str:
        """The order behind a tracking link, also after the delivery (3 days): the customer may still answer."""
        if not re.fullmatch(r"[A-Za-z0-9_-]{12,40}", str(token or "")):
            return ""
        with self.store._connect() as conn:
            row = conn.execute("SELECT desk_order_id, status, created_at FROM pos_dlv_jobs WHERE track_token = ?",
                               (token,)).fetchone()
        if row is None or row["status"] == "cancelled" or \
                row["created_at"] < (self.store.clock() - timedelta(days=3)).isoformat():
            return ""
        return row["desk_order_id"] or ""

    def _tell_customer(self, order: Dict[str, Any], title: str, body: str, key: str) -> None:
        user = order.get("customer_user") or ""
        if user and not user.startswith("weblink-"):
            self._push(user, title, body, f"/order-desk/track/{order['id']}", f"change:{order['id']}:{key}")

    # ------------------------------------------------------------------ the customer
    def note(self, order_id: str, value: Any, customer: Optional[str] = None) -> Dict[str, Any]:
        """The customer says what they will hand over (``customer`` None = the tracking link)."""
        amount = clean(value)
        with self.store._tx() as conn:
            order = self._order(conn, order_id, customer)
            got = view(conn, order)
            if got is None or not got["can_note"]:
                raise PosError(409, "change_closed", "This cannot be changed now.")
            if not amount or (amount != EXACT and amount < got["due_paise"]):
                raise PosError(400, "change_low", "The amount must cover the bill.")
            if amount != EXACT and amount > got["due_paise"] + MAX_BACK:
                raise PosError(400, "change_high", "That is a lot of change. Check the amount.")
            _save(conn, order, self.store.clock().isoformat(), note_paise=amount, has="", from_shop_paise=0)
            if (order.get("pay_choice") or "") != "cash":
                conn.execute("UPDATE pos_desk_orders SET pay_choice = 'cash' WHERE id = ?", (order_id,))
                order["pay_choice"] = "cash"
            out, job = view(conn, order), self._job(conn, order_id)
        line = carry_line(out)
        if line and job.get("assignee_user") and job["status"] in ("given", "picked"):
            self._push(job["assignee_user"], f"#{job['order_no']} చిల్లర · Change", line, "/me/deliveries",
                       f"change:{order_id}:note:{amount}")
        return out

    def customer_answer(self, order_id: str, answer: str, seen_given: Any, seen_back: Any, given: Any = None,
                        customer: Optional[str] = None) -> Dict[str, Any]:
        """yes = the change is in my hand / the figures are right; no = not in my hand; change = I gave another amount."""
        if answer not in ("yes", "change", "no"):
            raise PosError(400, "answer", "Say yes, change or no.")
        with self.store._tx() as conn:
            order = self._order(conn, order_id, customer)
            got = view(conn, order)
            if got is None or not got["door"]:
                raise PosError(409, "change_closed", "Nothing to answer here now.")
            if clean(seen_given) != got["given_paise"] or int(seen_back or 0) != got["back_paise"]:
                raise PosError(409, "changed", "The amounts changed. Look once more.")
            door, claim, held = got["door"], 0, None
            if answer == "yes":
                door = "owed" if door == "owed_ask" else "agreed"
                held = 1 if got["door"] == "owed_ask" else None
            elif answer == "no":
                door = "owed" if door in ("settled", "owed") else "not_yet"
            else:
                claim = clean(given)
                if claim < got["due_paise"] or claim > got["due_paise"] + MAX_BACK:
                    raise PosError(400, "change_low", "The amount must cover the bill.")
                door = "not_yet"
            fields: Dict[str, Any] = {"door": door, "claim_paise": claim}
            if held is not None:
                fields["held"] = held
            _save(conn, order, self.store.clock().isoformat(), **fields)
            out, job = view(conn, order), self._job(conn, order_id)
            owner = self.store._business_row(conn, order["business_id"])["owner_user_id"]
        no = f"#{job['order_no']} " if job else ""
        back = rupees(out["back_paise"])
        if out["door"] == "not_yet":
            words = (f"కస్టమర్ {rupees(claim)} ఇచ్చానంటున్నారు. ఒకసారి చూడండి · The customer says they gave {rupees(claim)}"
                     if claim else "లెక్క సరిగ్గా లేదంటున్నారు. ఒకసారి చూడండి · The customer says the amount is not right" if not out["back_paise"]
                     else f"{back} ఇంకా చేతికి రాలేదంటున్నారు · {back} is not in the customer's hand yet")
            person = job.get("assignee_user") or ""
            who = [person] + ([owner] if job.get("status") == "done" or not person else [])
            for user in dict.fromkeys(u for u in who if u):
                self._push(user, f"{no}చిల్లర · Change", words, "/me/deliveries" if user == person else
                           f"/desk/{order['business_id']}", f"change:{order_id}:notyet:{claim}")
        elif out["door"] == "owed":
            self._push(owner, f"{no}కస్టమర్‌కి {back} ఇవ్వాలి · {back} to give back",
                       "చిల్లర దొరకలేదు. మీరు పంపాక అవును నొక్కండి · No change at the door. Tap yes after you send it.",
                       f"/desk/{order['business_id']}", f"change:{order_id}:owed")
        return out

    # ------------------------------------------------------------------ the delivery person
    def rider_has(self, user: str, job_id: str, has: str) -> Dict[str, Any]:
        if has not in HAS:
            raise PosError(400, "has", "Say yes, shop or no.")
        with self.store._tx() as conn:
            job = self._my_job(conn, user, job_id)
            order = self._order(conn, job["desk_order_id"])
            got = view(conn, order)
            if job["status"] == "done" or got is None or got["door"] or got["carry_paise"] <= 0:
                raise PosError(409, "change_closed", "No change is needed now.")
            _save(conn, order, self.store.clock().isoformat(), has=has, from_shop_paise=got["carry_paise"] if has == "shop" else 0)
            out = view(conn, order)
        carry = rupees(out["carry_paise"])
        if has == "no":
            self._tell_customer(order, "చిల్లర లేదు · No change", f"{carry} చిల్లర దొరకలేదు. యూపీఐ చేస్తారా? · No {carry} change. Can you pay by UPI?", "no")
        else:
            self._tell_customer(order, f"{carry} చిల్లర తెస్తున్నారు · Bringing {carry} change", "", "yes")
        return out

    def at_door(self, user: str, job_id: str, given: Any, no_change: bool = False) -> Dict[str, Any]:
        """The person writes what was handed over; the customer's phone shows the same figures the same second."""
        amount = clean(given)
        with self.store._tx() as conn:
            job = self._my_job(conn, user, job_id)
            order = self._order(conn, job["desk_order_id"])
            row, got = _row(conn, order["id"]), view(conn, order)
            if got is None or got["door"] in ("agreed", "owed", "settled"):
                raise PosError(409, "change_closed", "This is already settled.")
            total = int(row["due_paise"]) if job["status"] == "done" else due(conn, order)
            amount = total if amount == EXACT else amount
            if amount < total:
                raise PosError(400, "change_low", "The amount must cover the bill.")
            if amount > total + MAX_BACK:
                raise PosError(400, "change_high", "That is a lot of change. Check the amount.")
            back = amount - total
            said = int(row.get("note_paise") or 0)
            quiet = back == 0 and said <= total and not got["claim_paise"]
            _save(conn, order, self.store.clock().isoformat(), due_paise=total, given_paise=amount, claim_paise=0,
                  door="owed_ask" if no_change and back else ("exact" if quiet else "asked"))
            out = view(conn, order)
        if out["door"] == "asked":
            self._tell_customer(order, f"{rupees(back)} మీ చేతికి వచ్చాయా? · Did you get {rupees(back)}?" if back else
                                "లెక్క ఒకసారి చూడండి · Check the money once",
                                f"బిల్లు {rupees(total)}, ఇచ్చింది {rupees(amount)} · Bill {rupees(total)}, gave {rupees(amount)}", f"ask:{amount}")
        elif out["door"] == "owed_ask":
            self._tell_customer(order, f"{rupees(back)} షాప్ తర్వాత ఇస్తుంది, సరేనా? · The shop gives {rupees(back)} later, ok?",
                                f"మీరు {rupees(amount)} ఇచ్చారని రాశారు · Written: you gave {rupees(amount)}", f"later:{amount}")
        return out

    # ------------------------------------------------------------------ the shop
    def shop_gave(self, business_id: str, user: str, order_id: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "collect")
            order = self._order(conn, order_id)
            if order["business_id"] != business_id:
                raise PosError(404, "order", "Order not found.")
            owner = self.store._business_row(conn, business_id)["owner_user_id"]
            if user != owner and self._job(conn, order_id).get("assignee_user") == user:
                raise PosError(403, "own_job", "Another person of the shop must say this.")
            got = view(conn, order)
            if got is None or got["door"] not in ("owed", "not_yet"):
                raise PosError(409, "change_closed", "Nothing is owed on this order.")
            _save(conn, order, self.store.clock().isoformat(), door="settled", held=1)
            out = view(conn, order)
        self._tell_customer(order, f"షాప్ {rupees(out['back_paise'])} ఇచ్చిందట. వచ్చాయా? · The shop says it gave {rupees(out['back_paise'])}. Got it?",
                            "", "gave")
        return out

    def open_for(self, conn: sqlite3.Connection, user: str) -> List[Dict[str, Any]]:
        """Finished deliveries of this person where the change is still open (3 days)."""
        since = (self.store.clock() - timedelta(days=3)).isoformat()
        rows = conn.execute("SELECT j.id, j.order_no, j.desk_order_id FROM pos_dlv_jobs j JOIN pos_change c ON c.order_id ="
                            " j.desk_order_id WHERE j.assignee_user = ? AND j.status = 'done' AND c.door = 'not_yet' AND"
                            " j.done_at >= ? ORDER BY j.done_at DESC LIMIT 10", (user, since)).fetchall()
        return [{"id": r["id"], "label": f"#{r['order_no']}", "change": view(conn, ChangeMoney._order(conn, r["desk_order_id"]))}
                for r in rows]

    def purge(self) -> int:
        cut = (self.store.clock() - timedelta(days=KEEP_DAYS)).isoformat()
        with self.store._tx() as conn:
            if conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'pos_desk_orders'").fetchone() is None:
                return 0
            return conn.execute("DELETE FROM pos_change WHERE updated_at < ? OR order_id NOT IN (SELECT id FROM pos_desk_orders)",
                                (cut,)).rowcount
