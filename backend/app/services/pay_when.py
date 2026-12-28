"""When an order's money is paid: the SELLER decides, the buyer says yes or no (owner 2026-12-22; design
docs/designs/seller-pay-rule, V2 binding).

Default everywhere = money on arrival. A shop may say "pay first" for its deliveries and / or takeaways. The answer is
FROZEN on the order (``pos_desk_orders.pay_when`` = '' arrival | 'first'), so a later change of the shop's rule never
touches an order both sides already agreed on.

* The buyer pays only AFTER the shop accepted, straight to the shop's own UPI (or cash at the counter). ASKODOX never
  holds the money.
* A payment notice only MATCHES; the shop's one tap says the money came. Until then goods do not leave (``gate``).
* Unpaid: one reminder, then the order lapses by itself and its bill is voided, so it is never chased as a due."""
from __future__ import annotations

import json
import logging
import sqlite3
from datetime import datetime, timedelta
from typing import Any, Dict, List, Optional

from app.services import fair_deal
from app.services.pos_store import PosError

log = logging.getLogger(__name__)

KINDS = ("delivery", "takeaway")
FIRST = "first"
REMIND_AFTER = timedelta(minutes=15)
PAY_WINDOW = timedelta(minutes=60)
LEAVING = ("handed", "out_for_delivery", "delivered", "done")
REF = "order:"

ORDER_COLUMNS = (("pay_when", "TEXT NOT NULL DEFAULT ''"), ("pay_by", "TEXT"), ("pay_reminded", "INTEGER NOT NULL DEFAULT 0"),
                 ("pay_said_at", "TEXT"), ("refund_state", "TEXT NOT NULL DEFAULT ''"),
                 ("refund_paise", "INTEGER NOT NULL DEFAULT 0"))


def ensure_schema(conn: sqlite3.Connection) -> None:
    for name, kind in ORDER_COLUMNS:
        try:
            conn.execute(f"ALTER TABLE pos_desk_orders ADD COLUMN {name} {kind}")
        except sqlite3.OperationalError:
            pass
    try:
        conn.execute("ALTER TABLE pos_order_rules ADD COLUMN pay_first TEXT NOT NULL DEFAULT '[]'")
    except sqlite3.OperationalError:
        pass


def rupees(paise: int) -> str:
    return f"₹{paise // 100}" if paise % 100 == 0 else f"₹{paise / 100:.2f}"


def clean_kinds(value: Any) -> List[str]:
    if isinstance(value, str):
        try:
            value = json.loads(value or "[]")
        except ValueError:
            value = []
    return [k for k in KINDS if k in (value or [])]


def ask_words(shop: str, about_paise: int) -> Dict[str, str]:
    """What a buyer reads BEFORE the yes. It says who gets the money and who must give it back."""
    about = rupees(about_paise)
    return {
        "te": f"{shop} ముందే డబ్బు అడుగుతుంది. సుమారు {about}. షాప్ ఆర్డర్ ఒప్పుకున్నాకే మీరు నేరుగా షాప్‌కి కడతారు. "
              "ఈ డబ్బు ASKODOX దగ్గర ఉండదు. షాప్ పంపలేకపోతే షాప్ మీకు తిరిగి ఇవ్వాలి. ఆర్డర్ పంపనా?",
        "en": f"{shop} asks for payment first, about {about}. You pay the shop directly, only after it accepts the order. "
              "ASKODOX does not hold this money. If the shop cannot send it, the shop must return it. Send the order?",
    }


def is_first(row: Any) -> bool:
    try:
        return (row["pay_when"] or "") == FIRST
    except (KeyError, IndexError):
        return False


def due_paise(conn: sqlite3.Connection, invoice_id: Optional[str]) -> Optional[int]:
    """What is still due on the bill right now; None = no live bill."""
    if not invoice_id:
        return None
    inv = conn.execute("SELECT status, balance_paise FROM pos_invoices WHERE id = ?", (invoice_id,)).fetchone()
    if inv is None or inv["status"] != "issued":
        return None
    from app.services.pos_bills import PosBills

    return max(0, int(inv["balance_paise"] or 0) - PosBills._settled(conn, invoice_id) - fair_deal.allowed(conn, invoice_id))


def received_paise(conn: sqlite3.Connection, invoice_id: Optional[str]) -> int:
    if not invoice_id:
        return 0
    row = conn.execute("SELECT totals FROM pos_invoices WHERE id = ? AND status = 'issued'", (invoice_id,)).fetchone()
    if row is None:
        return 0
    total = int(json.loads(row["totals"] or "{}").get("grand_total_paise") or 0)
    return max(0, total - int(due_paise(conn, invoice_id) or 0) - fair_deal.not_kept(conn, invoice_id))


def unpaid(conn: sqlite3.Connection, row: Any) -> bool:
    """A pay-first order whose full money the shop has not confirmed yet."""
    return is_first(row) and due_paise(conn, row["invoice_id"]) != 0


def gate(conn: sqlite3.Connection, row: Any) -> None:
    """Goods of a pay-first order never leave before the money (or the shop's own "send it, money later")."""
    if row is not None and unpaid(conn, row):
        raise PosError(409, "not_paid", "This order is pay first. The money has not come yet.")


def request_of(conn: sqlite3.Connection, order_id: str) -> Optional[sqlite3.Row]:
    try:
        return conn.execute("SELECT * FROM pos_payment_requests WHERE ref_key = ? AND status != 'cancelled'"
                            " ORDER BY created_at DESC LIMIT 1", (REF + order_id,)).fetchone()
    except sqlite3.OperationalError:
        return None


def said_paise(conn: sqlite3.Connection, row: Any) -> int:
    """Money of this order that the customer says he paid, or whose notice came, and nobody has confirmed. 0 = nothing is said."""
    request = request_of(conn, row["id"])
    if not row["pay_said_at"] and not (request is not None and request["status"] == "matched"):
        return 0
    if request is not None:
        return int(request["amount_paise"])
    due = due_paise(conn, row["invoice_id"])
    return int(due if due is not None else row["bill_paise"] or 0)


def close_request(conn: sqlite3.Connection, order_id: str, now: str) -> None:
    try:
        conn.execute("UPDATE pos_payment_requests SET status = 'cancelled', updated_at = ? WHERE ref_key = ? AND status IN"
                     " ('pending', 'matched')", (now, REF + order_id))
    except sqlite3.OperationalError:
        pass


def pay_list(request: Any) -> List[Dict[str, Any]]:
    """The buyer's pay button for this order's own request (its exact amount tells the shop whose money it is)."""
    from app.services.payment_gateway import upi_intent

    link = upi_intent(request["upi_id"], request["payee"], int(request["amount_paise"]) / 100, request["label"] or "ASKODOX",
                      request["id"].replace("_", "")[:35])
    return [{"kind": "upi", "upi_id": request["upi_id"], "payee_name": request["payee"], "upi_link": link,
             "amount_paise": int(request["amount_paise"])}] if link else []


def view(conn: sqlite3.Connection, row: Any) -> Dict[str, Any]:
    """``pay_when`` + ``pay_first`` {state, amount_paise, pay_by, te, en} for the order page of both sides.
    States: wait_shop (not accepted) | pay | said (the buyer says paid) | seen (a notice matched) | paid | off."""
    out: Dict[str, Any] = {"pay_when": FIRST if is_first(row) else "arrival"}
    if row["refund_state"]:
        amount = rupees(int(row["refund_paise"] or 0))
        te, en = {"owed": (f"షాప్ మీకు {amount} తిరిగి ఇవ్వాలి", f"The shop must return {amount} to you"),
                  "claimed": (f"మీరు కట్టిన {amount} వచ్చిందా అని షాపుని అడిగాం", f"We asked the shop if it received the {amount} you paid"),
                  "denied": (f"{amount} రాలేదని షాప్ అంటోంది", f"The shop says it did not receive {amount}"),
                  }.get(row["refund_state"], (f"షాప్ {amount} తిరిగి ఇచ్చానని చెప్పింది", f"The shop says it returned {amount}"))
        out["refund"] = {"state": row["refund_state"], "amount_paise": int(row["refund_paise"] or 0), "te": te, "en": en}
    if not is_first(row):
        return out
    if row["stage"] in ("cancelled", "rejected"):
        state, te, en, amount_paise = "off", "", "", 0
    elif row["stage"] == "placed":
        state, amount_paise = "wait_shop", 0
        te, en = "షాప్ ఒప్పుకున్నాక డబ్బు కట్టాలి. ఇప్పుడే కట్టకండి.", "Pay after the shop accepts. Do not pay yet."
    else:
        due = due_paise(conn, row["invoice_id"])
        request = request_of(conn, row["id"])
        amount_paise = int(request["amount_paise"]) if request is not None and due else int(due or 0)
        amount = rupees(amount_paise)
        if due == 0:
            state, te, en = "paid", "డబ్బు అందింది", "Paid"
        elif request is not None and request["status"] == "matched":
            state, te, en = "seen", f"{amount} వచ్చినట్టు మెసేజ్ వచ్చింది. షాప్ చూసుకుంటోంది.", f"A message says {amount} came. The shop is checking."
        elif row["pay_said_at"]:
            state, te, en = "said", f"{amount} కట్టానని షాప్‌కి చెప్పాం. షాప్ చూసుకుంటోంది.", f"The shop was told you paid {amount}. It is checking."
        else:
            state, te, en = "pay", f"{amount} కట్టండి. డబ్బు వచ్చాక షాప్ మొదలుపెడుతుంది.", f"Pay {amount}. The shop starts after the money comes."
    out["pay_first"] = {"state": state, "amount_paise": amount_paise, "pay_by": row["pay_by"] or "", "te": te, "en": en}
    return out


# ---------------------------------------------------------------------------------- the desk's own part
def ask_money(desk: Any, order_id: str) -> None:
    """After the shop's yes: the buyer's own payment request for the exact balance of the bill. Safe to call again (the bill
    or the request may have failed the first time); a shop that lost its UPI turns the order back to pay on arrival."""
    with desk.store._connect() as conn:
        row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
        if row is None or not is_first(row) or row["stage"] in ("placed", "accepting", "awaiting_pay", "rejected", "cancelled"):
            return
        due, request = due_paise(conn, row["invoice_id"]), request_of(conn, order_id)
        owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (row["business_id"],)).fetchone()["owner_user_id"]
    row = dict(row)
    if due is None:
        desk._bill_on_accept(row["business_id"], owner, row)
        with desk.store._connect() as conn:
            row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())
            due = due_paise(conn, row["invoice_id"])
    if not due:
        return
    if request is not None and request["status"] in ("pending", "matched") and int(request["amount_paise"]) >= due \
            and int(request["amount_paise"]) < due + 100:
        return
    now = desk._now()
    if desk.collect is not None:
        if request is not None:
            with desk.store._tx() as conn:
                close_request(conn, order_id, now.isoformat())
        try:
            desk.collect.create_request(row["business_id"], owner, {
                "amount_paise": due, "label": f"ASKODOX #{order_id[-5:]}", "ref_key": REF + order_id}, any_member=True)
        except PosError as error:
            if error.code != "no_upi":
                raise
            with desk.store._tx() as conn:
                conn.execute("UPDATE pos_desk_orders SET pay_when = '', pay_by = NULL WHERE id = ?", (order_id,))
                desk._event(conn, order_id, row["business_id"], row["stage"], "system",
                            "షాప్ UPI లేదు: అందినప్పుడే డబ్బు (no shop UPI: pay on arrival)")
            return
    if not row["pay_by"]:
        with desk.store._tx() as conn:
            conn.execute("UPDATE pos_desk_orders SET pay_by = ? WHERE id = ? AND pay_by IS NULL",
                         ((now + PAY_WINDOW).isoformat(), order_id))
        desk._push([row["customer_user"]], f"ఇప్పుడు {rupees(due)} కట్టండి · Pay now",
                   "షాప్ ఒప్పుకుంది. డబ్బు వచ్చాక మొదలుపెడుతుంది.", f"/order-desk/track/{order_id}", f"desk:{order_id}:paynow")


def lapse(desk: Any, conn: sqlite3.Connection, business_id: Optional[str]) -> List[tuple]:
    """Inside the locked pass: orders still waiting for the money -> one reminder, then cancelled. An order the buyer says is
    paid, or whose money notice came, never lapses: a person decides that. Returns (order, 'remind' | 'cancelled')."""
    now, out = desk._now(), []
    sql, args = ("SELECT * FROM pos_desk_orders WHERE pay_when = 'first' AND stage = 'accepted' AND pay_by IS NOT NULL"), []
    if business_id:
        sql, args = sql + " AND business_id = ?", [business_id]
    for r in conn.execute(sql, args).fetchall():
        row = dict(r)
        if not unpaid(conn, row) or row["pay_said_at"]:
            continue
        request = request_of(conn, row["id"])
        if request is not None and request["status"] == "matched":
            continue
        ends = datetime.fromisoformat(row["pay_by"])
        if ends <= now:
            desk._set_stage(conn, row, "cancelled", "system", "గంటలో డబ్బు రాలేదు (not paid in time)", reason="not paid in time")
            close_request(conn, row["id"], now.isoformat())
            out.append((row, "cancelled"))
        elif not row["pay_reminded"] and ends - PAY_WINDOW + REMIND_AFTER <= now:
            conn.execute("UPDATE pos_desk_orders SET pay_reminded = 1 WHERE id = ?", (row["id"],))
            out.append((row, "remind"))
    return out


def after_lapse(desk: Any, moved: List[tuple]) -> None:
    for row, what in moved:
        route = f"/order-desk/track/{row['id']}"
        if what == "remind":
            desk._push([row["customer_user"]], "డబ్బు ఇంకా కట్టలేదు · Payment waiting",
                       "కట్టి ఉంటే 'కట్టాను' నొక్కండి. వద్దంటే రద్దు చేయండి.", route, f"desk:{row['id']}:payremind")
            continue
        void_bill(desk, row, "not paid in time")
        desk._push([row["customer_user"]], "ఆర్డర్ రద్దయింది · Cancelled", "గంటలో డబ్బు రాలేదు. కట్టి ఉంటే షాప్‌కి కాల్ చేయండి.",
                   route, f"desk:{row['id']}:paylapse")


def void_bill(desk: Any, row: Dict[str, Any], why: str) -> bool:
    """The bill of an order that will not happen: cancelled the same day, a credit note after that. Stock comes back and the
    customer owes nothing. Never raises."""
    if not row.get("invoice_id"):
        return True
    biz = row["business_id"]
    with desk.store._connect() as conn:
        owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (biz,)).fetchone()["owner_user_id"]
        lines = [{"line_no": r["line_no"], "qty_milli": r["qty_milli"]} for r in conn.execute(
            "SELECT line_no, qty_milli FROM pos_invoice_lines WHERE invoice_id = ?", (row["invoice_id"],))]
        settled = [dict(r) for r in conn.execute("SELECT method, amount_paise, customer_id FROM pos_payments WHERE invoice_id = ?"
                                                 " AND kind = 'bill_settle'", (row["invoice_id"],))]
    try:
        desk.store.cancel_invoice(biz, owner, row["invoice_id"], why)
        if settled:  # money taken after billing: cancel_invoice reverses only what was paid while billing
            with desk.store._tx() as conn:
                at = desk.store.clock()
                for pay in settled:
                    desk.store._insert_payment(conn, biz, row["invoice_id"], pay["customer_id"], pay["method"],
                                               -int(pay["amount_paise"]), "order cancelled", "reversal", owner, at)
                    if pay["customer_id"]:
                        desk.store._ledger(conn, biz, pay["customer_id"], "cancel_payment", row["invoice_id"],
                                           debit=int(pay["amount_paise"]), at=at, note="payment returned", user=owner)
        return True
    except PosError as error:
        if error.code == "status":
            return True
        if error.code not in ("cancel_window", "day_closed"):
            log.warning("pay first: bill of %s not cancelled (%s)", row["id"], error.code)
            return False
    try:
        desk.store.create_credit_note(biz, owner, row["invoice_id"], {
            "client_txn_id": f"void-{row['id']}"[:64], "reason": why, "lines": lines,
            "refund": {"method": settled[0]["method"], "full": True} if settled else None})
        return True
    except Exception:
        log.exception("pay first: no credit note for %s", row["id"])
        return False


def settle(store: Any, business_id: str, request_row: Any) -> None:
    """The shop confirmed the money of an ``order:`` request -> it goes on that order's own bill (never more than is due)."""
    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant

    desk = _LIVE.get("desk")
    if desk is None or desk.store is not store:
        desk = PosFrontDesk(store, PosRestaurant(store))
    order_id = str(request_row["ref_key"])[len(REF):]
    desk.money_came(business_id, order_id, int(request_row["amount_paise"]), f"orderpay-{request_row['id']}"[:64])


_LIVE: Dict[str, Any] = {}


def register(desk: Any) -> None:
    _LIVE["desk"] = desk
