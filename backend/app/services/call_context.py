"""What a call is ABOUT (owner 2026-12-02): ASKODOX Answer knows where the caller pressed "Call".

A call button sits on a shop profile, an item, an order, a delivery, a payment / bill or a baaki. The app sends
(business, kind, ref) with the call; this module reads the REAL records of that place and turns them into short
fact lines. ASKODOX Answer (an ask link of the shop owner, ask_links.py) may tell ONLY these facts + the owner's own
note, so the owner never writes question-answer lists: the answer comes from what is already in ASKODOX.

Privacy: shop profile and item facts are public (they are on the shop page anyway). Order, delivery, payment and
baaki facts are given ONLY when the caller is that customer (same signed-in user, or the same 10-digit number on the
order / customer card); otherwise those lines are left out and the call is treated as a shop call.
Universal: one reader per KIND, never per business category.
"""
from __future__ import annotations

import json
import re
import sqlite3
from typing import Any, Dict, List, Optional

KINDS = ("shop", "item", "order", "delivery", "payment", "dues")
MAX_ITEMS = 15
MAX_FACTS = 1400

LABEL = {
    "shop": ("షాపు గురించి", "About the shop"),
    "item": ("ఐటమ్", "Item"),
    "order": ("ఆర్డర్", "Order"),
    "delivery": ("డెలివరీ", "Delivery"),
    "payment": ("పేమెంట్", "Payment"),
    "dues": ("బాకీ", "Dues"),
}

STAGE_WORDS = {
    "placed": "order received, waiting for the shop to accept",
    "accepted": "accepted by the shop",
    "preparing": "being prepared",
    "cooking": "being prepared",
    "ready": "ready",
    "out_for_delivery": "out for delivery",
    "delivering": "out for delivery",
    "served": "served",
    "delivered": "delivered",
    "done": "completed",
    "billed": "billed",
    "cancelled": "cancelled",
    "rejected": "not accepted by the shop",
}


def _rupees(paise: Any) -> str:
    try:
        value = int(paise or 0)
    except (TypeError, ValueError):
        value = 0
    return f"Rs {value // 100}" + (f".{value % 100:02d}" if value % 100 else "")


def _has_table(conn: sqlite3.Connection, name: str) -> bool:
    return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (name,)).fetchone() is not None


def _columns(conn: sqlite3.Connection, table: str) -> set:
    return {r[1] for r in conn.execute(f"PRAGMA table_info({table})").fetchall()}


def _digits(raw: Any) -> str:
    digits = re.sub(r"\D", "", str(raw or ""))
    if len(digits) == 12 and digits.startswith("91"):
        digits = digits[2:]
    if len(digits) == 11 and digits.startswith("0"):
        digits = digits[1:]
    return digits if re.fullmatch(r"[6-9]\d{9}", digits) else ""


def phone_of_user(conn: sqlite3.Connection, user: str) -> str:
    """The caller's own verified 10-digit number ('' when not known)."""
    match = re.fullmatch(r"app-phone-(\d{10})", str(user or ""))
    if match:
        return match.group(1)
    if _has_table(conn, "auth_accounts") and "phone_key" in _columns(conn, "auth_accounts"):
        row = conn.execute("SELECT phone_key FROM auth_accounts WHERE user_id = ?", (user,)).fetchone()
        if row and row[0]:
            return _digits(row[0])
    return ""


def business_owner(conn: sqlite3.Connection, business_id: str) -> str:
    if not business_id or not _has_table(conn, "pos_businesses"):
        return ""
    row = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
    return str(row[0]) if row and row[0] else ""


def _stock(conn: sqlite3.Connection, business_id: str, product_id: str) -> Optional[int]:
    if not _has_table(conn, "pos_stock_moves"):
        return None
    row = conn.execute("SELECT SUM(qty_milli) FROM pos_stock_moves WHERE business_id = ? AND product_id = ?",
                       (business_id, product_id)).fetchone()
    return int(row[0] or 0)


def _item_line(conn: sqlite3.Connection, business_id: str, item: sqlite3.Row) -> str:
    name = item["name"] + (f" ({item['name_te']})" if item["name_te"] else "")
    line = f"{name}: {_rupees(item['price_paise'])} per {item['unit']}"
    if item["track_stock"]:
        left = _stock(conn, business_id, item["id"])
        if left is not None:
            line += ", in stock" if left > 0 else ", out of stock now"
    return line


def _shop_lines(conn: sqlite3.Connection, business_id: str) -> List[str]:
    biz = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
    if biz is None:
        return []
    cols = biz.keys()
    lines = [f"Shop: {biz['name']}"]
    if biz["address"]:
        lines.append(f"Address: {biz['address']}")
    if "status" in cols and biz["status"]:
        lines.append({"open": "The shop is open now.", "paused": "The shop is paused right now (not taking orders).",
                      "closed": "The shop is closed now."}.get(str(biz["status"]), ""))
    if _has_table(conn, "pos_products"):
        items = conn.execute("SELECT * FROM pos_products WHERE business_id = ? AND active = 1 ORDER BY updated_at DESC"
                             " LIMIT ?", (business_id, MAX_ITEMS)).fetchall()
        sellable = [i for i in items if not ("buy_only" in i.keys() and i["buy_only"])]
        if sellable:
            lines.append("Items and prices: " + "; ".join(_item_line(conn, business_id, i) for i in sellable))
    return [line for line in lines if line]


def _order_row(conn: sqlite3.Connection, business_id: str, ref: str) -> Optional[sqlite3.Row]:
    if not ref or not _has_table(conn, "pos_desk_orders"):
        return None
    return conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (ref, business_id)).fetchone()


def _is_customer(conn: sqlite3.Connection, caller: str, *, user: str = "", phone: str = "") -> bool:
    if user and user == caller:
        return True
    mine = phone_of_user(conn, caller)
    return bool(mine and _digits(phone) == mine)


def _order_lines(conn: sqlite3.Connection, order: sqlite3.Row) -> List[str]:
    try:
        items = json.loads(order["items_json"] or "[]")
    except (TypeError, ValueError):
        items = []
    names = []
    for item in items if isinstance(items, list) else []:
        if isinstance(item, dict) and item.get("name"):
            qty = item.get("qty") or item.get("quantity") or ""
            names.append(f"{item['name']}" + (f" x{qty}" if qty else ""))
    lines = [f"This caller's order ({order['kind']}): {', '.join(names) or 'items as placed'}",
             f"Order status: {STAGE_WORDS.get(str(order['stage']), str(order['stage']))}"]
    if order["reason"]:
        lines.append(f"Shop's note on it: {order['reason']}")
    return lines


def _delivery_lines(conn: sqlite3.Connection, business_id: str, order: sqlite3.Row) -> List[str]:
    if not _has_table(conn, "pos_dlv_jobs"):
        return []
    cols = _columns(conn, "pos_dlv_jobs")
    job = None
    if "request_id" in cols:
        job = conn.execute("SELECT * FROM pos_dlv_jobs WHERE business_id = ? AND request_id = ? ORDER BY created_at"
                           " DESC LIMIT 1", (business_id, order["id"])).fetchone()
    if job is None:
        return []
    lines = [f"Delivery status: {str(job['status']).replace('_', ' ')}"]
    if job["minutes"]:
        lines.append(f"Ride time from the shop about {job['minutes']} minutes")
    if job["collect_paise"]:
        lines.append(f"Cash to give the delivery person: {_rupees(job['collect_paise'])}")
    return lines


def _dues_lines(conn: sqlite3.Connection, business_id: str, caller: str) -> List[str]:
    mine = phone_of_user(conn, caller)
    if not mine or not _has_table(conn, "pos_customers") or not _has_table(conn, "pos_invoices"):
        return []
    ids = [r["id"] for r in conn.execute("SELECT id, phone FROM pos_customers WHERE business_id = ?",
                                         (business_id,)).fetchall() if _digits(r["phone"]) == mine]
    if not ids:
        return ["No bills of this caller were found at this shop."]
    from app.services.pos_bills import PosBills

    # What he owes NOW, on ALL his bills: the balance written with a bill never changes, so a customer who had paid was told on the
    # phone that he still owes, and dues older than his last 20 bills were not said (full audit 2026-12-28).
    owed = PosBills.open_dues(conn, business_id, ids)
    marks = ",".join("?" * len(ids))
    bills = conn.execute("SELECT id, doc_kind, status, customer_id, number, local_date, balance_paise, paid_paise FROM pos_invoices"
                         f" WHERE business_id = ? AND doc_kind = 'invoice' AND status = 'issued' AND customer_id IN ({marks})"
                         " ORDER BY issued_at DESC", (business_id, *ids)).fetchall()
    due = [b for b in bills if b["id"] in owed]
    lines = []
    if due:
        lines.append(f"This caller's unpaid balance here: {_rupees(sum(owed.values()))} on {len(due)} bill(s) "
                     f"(" + ", ".join(f"{b['number']} {b['local_date']} {_rupees(owed[b['id']])}" for b in due[:5])
                     + ")")
    else:
        lines.append("This caller has no unpaid balance at this shop.")
    money = PosBills.money_now(conn, business_id, bills[:20])
    paid = [b for b in bills[:20] if money[b["id"]][0] > 0]
    if paid:
        lines.append(f"Last paid bill: {paid[0]['number']} on {paid[0]['local_date']}, paid {_rupees(money[paid[0]['id']][0])}")
    return lines


def order_callee(conn: sqlite3.Connection, order_id: str, caller: str, who: str) -> Dict[str, str]:
    """Who an ASKODOX call FROM an order reaches (owner 2026-12-02: the customer, the shop and the delivery person
    of one order talk by calls). The customer calls the shop (`who` shop) or the delivery person (`who` delivery);
    the delivery person or anyone of the shop calls the customer. Anybody else -> {} (no call)."""
    conn.row_factory = sqlite3.Row
    if not order_id or not _has_table(conn, "pos_desk_orders"):
        return {}
    row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
    if row is None:
        return {}
    keys = row.keys()
    customer = row["customer_user"] or ""
    rider = row["assignee_user"] if "assignee_user" in keys else ""
    owner = business_owner(conn, row["business_id"])
    if customer and caller == customer:
        if who == "delivery":
            return {"callee": rider, "business": row["business_id"]} if rider else {"error": "no_delivery_person"}
        return {"callee": owner, "business": row["business_id"]}
    staff = caller == owner or caller == rider
    if not staff and _has_table(conn, "pos_members"):
        staff = conn.execute("SELECT 1 FROM pos_members WHERE business_id = ? AND app_user_id = ? AND active = 1",
                             (row["business_id"], caller)).fetchone() is not None
    if staff and customer and not customer.startswith("weblink-"):
        return {"callee": customer, "business": row["business_id"]}
    return {}


def build(conn: sqlite3.Connection, business_id: str, kind: str, ref: str, caller: str) -> Dict[str, Any]:
    """{owner, kind, label_te, label_en, facts} for a call from that place; owner '' = no such shop."""
    conn.row_factory = sqlite3.Row
    kind = kind if kind in KINDS else "shop"
    ref = str(ref or "")[:80]
    owner = business_owner(conn, business_id)
    if not owner:
        return {"owner": "", "kind": kind, "label_te": "", "label_en": "", "facts": ""}
    lines: List[str] = []
    label_te, label_en = LABEL[kind]
    if kind == "item" and _has_table(conn, "pos_products"):
        item = conn.execute("SELECT * FROM pos_products WHERE id = ? AND business_id = ? AND active = 1",
                            (ref, business_id)).fetchone()
        if item is not None:
            lines.append("The caller is asking about: " + _item_line(conn, business_id, item))
            label_te, label_en = f"{label_te}: {item['name']}", f"{label_en}: {item['name']}"
        else:
            kind = "shop"
    elif kind in ("order", "delivery"):
        order = _order_row(conn, business_id, ref)
        if order is not None and _is_customer(conn, caller, user=order["customer_user"], phone=order["customer_phone"]):
            lines += _order_lines(conn, order)
            if kind == "delivery" or order["kind"] == "delivery":
                lines += _delivery_lines(conn, business_id, order)
        else:
            kind = "shop"
    elif kind in ("payment", "dues"):
        lines += _dues_lines(conn, business_id, caller)
    if kind == "shop":
        label_te, label_en = LABEL["shop"]
    lines += _shop_lines(conn, business_id)
    facts = "\n".join(lines)[:MAX_FACTS]
    return {"owner": owner, "kind": kind, "label_te": label_te, "label_en": label_en, "facts": facts}
