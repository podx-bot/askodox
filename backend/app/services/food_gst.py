"""The 5% GST on restaurant food ordered online (owner 2026-12-26, CGST Act s. 9(5)): the app pays it, not the restaurant.

* The switch ``gst.food_by_app`` is OFF until the owner's CA says yes. OFF = nothing here changes anything.
* ON: a customer's own online order from a restaurant (to take along, or sent home). The shop's bill holds the same amount the customer
  agreed to, but no GST of the shop: its food lines get the category ``by_app`` and the bill says who pays. What a restaurant only
  passes on (a bottle at its own rate, an item without GST) stays the shop's own.
* The GST stands INSIDE what the customer paid, and that money went to the shop: so it is taken from the owner's RECHARGE, in the same
  transaction as the bill. No recharge = written as owed, the bill still goes through, and the next recharge pays it first. More
  owed than the owner's own limit = no new online orders until a recharge; the counter is never touched.
* Goods that come back take their GST back. ``gst_owed`` = one row a paper (bill +, credit note / cancel -). Never income."""
from __future__ import annotations

import sqlite3
from datetime import datetime
from typing import Any, Dict, List

from app.services import online_plans, pos_tax
from app.services import shop_plans as sp

CATEGORY = pos_tax.BY_APP
FEATURE = "food_gst"
TABLE = ("CREATE TABLE IF NOT EXISTS gst_owed (doc_id TEXT PRIMARY KEY, invoice_id TEXT NOT NULL, business_id TEXT NOT NULL, paise INTEGER NOT NULL,"
         " money TEXT NOT NULL, at TEXT NOT NULL, day TEXT NOT NULL)")


def _ready(conn: sqlite3.Connection) -> None:
    conn.execute(TABLE)


def covers(conn: sqlite3.Connection, business: Any, kind: str, source: str) -> bool:
    """Is this order's food GST ours to pay?"""
    shop = dict(business)
    if shop.get("template") != "restaurant" or kind not in online_plans.KINDS or source not in online_plans.SOURCES:
        return False
    try:
        return bool(online_plans.boxes(conn)["gst.food_by_app"])
    except sqlite3.OperationalError:  # no settings were ever saved here
        return False


def move(lines: List[Dict[str, Any]], registration: str) -> List[Dict[str, Any]]:
    """The food lines without the shop's GST, at the very price the customer sees: a price "plus GST" becomes the price with it."""
    out = []
    for line in lines:
        rate = int(line.get("rate_bp") or 0) if registration == "regular" else 0
        if line.get("category", "taxable") != "taxable" or rate > online_plans.FOOD_GST_BP:
            out.append(line)
            continue
        new = {**line, "rate_bp": 0, "cess_bp": 0, "category": CATEGORY, "price_includes_tax": True}
        if rate and not line.get("price_includes_tax"):
            for key in ("unit_price_paise", "discount_paise"):
                new[key] = (int(line.get(key) or 0) * (10000 + rate) + 5000) // 10000
        out.append(new)
    return out


def of(lines: List[Dict[str, Any]]) -> int:
    """The GST that stands inside these worked-out lines."""
    return online_plans.food_gst_inside(sum(int(x["total_paise"]) for x in lines if x.get("category") == CATEGORY))


def note(paise: int) -> str:
    """What the paper says about it. In English: it is a tax paper."""
    return f"GST on food Rs {paise / 100:.2f} (included): paid by ASKODOX under section 9(5), CGST Act. Not charged by this shop." if paise else ""


def owed(conn: sqlite3.Connection, business_id: str) -> int:
    try:
        return int(conn.execute("SELECT COALESCE(SUM(paise), 0) FROM gst_owed WHERE business_id = ? AND money = 'owed'", (business_id,)).fetchone()[0])
    except sqlite3.OperationalError:
        return 0


def _take(conn: sqlite3.Connection, business_id: str, invoice_id: str, paise: int, now: datetime) -> bool:
    from app.services.ai_credits import AiCredits

    owner = sp.shop_owner(conn, business_id)
    return bool(owner) and AiCredits.take_live(conn, owner, paise, f"food:{invoice_id}", feature=FEATURE, note="5% GST of an online food order", at=now.isoformat())


def billed(conn: sqlite3.Connection, business_id: str, invoice_id: str, paise: int, now: datetime) -> None:
    if paise <= 0:
        return
    _ready(conn)
    if conn.execute("SELECT 1 FROM gst_owed WHERE doc_id = ?", (invoice_id,)).fetchone():
        return
    money = "taken" if _take(conn, business_id, invoice_id, paise, now) else "owed"
    conn.execute("INSERT INTO gst_owed VALUES(?, ?, ?, ?, ?, ?, ?)", (invoice_id, invoice_id, business_id, paise, money, now.isoformat(), online_plans._day(now)))
    due = owed(conn, business_id) if money == "owed" else 0
    if due > online_plans.boxes(conn)["gst.owed_most"] * 100:
        online_plans._note(conn, f"foodgst:{business_id}:{online_plans._day(now)}", business_id, "food_gst", now, {"owed_paise": due})


def came_back(conn: sqlite3.Connection, invoice_id: str, doc_id: str, paise: int, now: datetime) -> None:
    """A credit note, or the bill cancelled (``paise`` < 0 = all that is left): given back to the recharge, or owed no more."""
    try:
        rows = conn.execute("SELECT business_id, paise, money FROM gst_owed WHERE invoice_id = ? ORDER BY at", (invoice_id,)).fetchall()
    except sqlite3.OperationalError:
        return
    left = sum(int(r[1]) for r in rows)
    back = left if paise < 0 else min(paise, left)
    if back <= 0 or conn.execute("SELECT 1 FROM gst_owed WHERE doc_id = ?", (doc_id,)).fetchone():
        return
    business_id, money = rows[0][0], rows[0][2]
    if money == "taken":
        from app.services.ai_credits import AiCredits

        AiCredits.give_live(conn, sp.shop_owner(conn, business_id), back, f"food:{doc_id}", feature=FEATURE, note="Food GST back: the goods came back", at=now.isoformat())
    conn.execute("INSERT INTO gst_owed VALUES(?, ?, ?, ?, ?, ?, ?)", (doc_id, invoice_id, business_id, -back, money, now.isoformat(), online_plans._day(now)))


def collect(conn: sqlite3.Connection, owner: str, now: datetime) -> int:
    """A recharge came: the owed food GST is taken, the oldest bill first. -> paise taken."""
    try:
        rows = conn.execute("SELECT g.invoice_id, g.business_id, SUM(g.paise) FROM gst_owed g JOIN pos_businesses b ON b.id = g.business_id WHERE"
                            " b.owner_user_id = ? AND g.money = 'owed' GROUP BY g.invoice_id, g.business_id ORDER BY MIN(g.at)", (owner,)).fetchall()
    except sqlite3.OperationalError:
        return 0
    taken = 0
    for invoice_id, business_id, paise in rows:
        if int(paise) > 0:
            if not _take(conn, business_id, invoice_id, int(paise), now):
                break
            taken += int(paise)
        conn.execute("UPDATE gst_owed SET money = 'taken' WHERE invoice_id = ? AND money = 'owed'", (invoice_id,))
    return taken
