"""Orders from the shop's web link that nobody has taken yet (full audit 2026-12-28, "a shop's 150 link orders used up by
strangers").

The number on the web form is not proven, so somebody whose address changes can fill a shop's live orders with made-up ones.
* A number the shop knows (its customer list, or an order the shop took before) is never held back and never asked about.
* From new numbers at most ``MOST_WAITING`` orders wait at once; then the page says "please call the shop".
* After ``ASK_AFTER`` waiting ones the shop is asked ONCE: are these real? Yes = they stay, no = all of them are turned down,
  change = the shop chooses. Nothing is ever turned down without that answer."""
from __future__ import annotations

import json
import sqlite3
from typing import Any, Dict, Iterable, List, Optional

from app.database.columns import add_columns
from app.services import pay_when
from app.services.pos_store import PosError

MOST_WAITING = 40  # from numbers new to the shop, at one time
ASK_AFTER = 5
DOOR_HOURS = 24  # an order nobody looked at for a day does not shut the door for the next customer

# An order sent from the page INTO the shop's ASKODOX app (front desk): the customer's status page opens by this
# random token only (no sign-in on the web).
TABLE = ("CREATE TABLE IF NOT EXISTS shop_link_orders (token TEXT PRIMARY KEY, order_id TEXT NOT NULL UNIQUE,"
         " business_id TEXT NOT NULL, day TEXT NOT NULL, created_at TEXT NOT NULL)")
COLUMNS = (("shop_link_orders", "visitor", "TEXT NOT NULL DEFAULT ''"),
           # 1 = the shop knew the number when the order came, or said since then that the order is real
           ("shop_link_orders", "known", "INTEGER NOT NULL DEFAULT 0"),
           ("shop_link_orders", "asked", "INTEGER NOT NULL DEFAULT 0"))  # 1 = the shop was asked about it
# A pay-first order of a stranger is accepted by itself and waits for the money: that is not "the shop took it" either.
UNPAID_FIRST = "(d.stage = 'accepted' AND d.pay_when = 'first' AND d.pay_said_at IS NULL)"
NO_WORDS = "షాప్ ఈ ఆర్డర్ ఒప్పుకోలేదు. నిజంగా కావాలంటే షాప్‌కి కాల్ చేయండి (Not taken. Please call the shop)"


def ensure_schema(conn: sqlite3.Connection) -> None:
    conn.execute(TABLE)
    add_columns(conn, COLUMNS)


def knows(conn: sqlite3.Connection, business_id: str, phone: str) -> bool:
    """Whether this ten-digit number is a customer of the shop: in its list, or the shop took an order of it before."""
    if len(phone) != 10:
        return False
    if conn.execute("SELECT 1 FROM pos_customers WHERE business_id = ? AND substr(replace(replace(phone, ' ', ''), '-', ''), -10) = ?"
                    " LIMIT 1", (business_id, phone)).fetchone():
        return True
    return conn.execute(
        "SELECT 1 FROM pos_desk_orders d WHERE d.business_id = ? AND d.is_test = 0 AND substr(d.customer_phone, -10) = ? AND"
        " (d.delivered_at IS NOT NULL OR d.stage IN ('preparing', 'ready', 'packed', 'out_for_delivery', 'served', 'handed',"
        " 'delivered', 'done') OR (d.stage = 'accepted' AND d.pay_when != 'first')) LIMIT 1", (business_id, phone)).fetchone() is not None


def waiting(conn: sqlite3.Connection, business_id: str, since: str = "") -> List[Dict[str, Any]]:
    """The link orders from new numbers the shop has not taken, oldest first. Money that was said or came is never in it."""
    printed = " AND d.id NOT IN (SELECT order_id FROM pos_print_jobs)" \
        if conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'pos_print_jobs'").fetchone() else ""
    rows = conn.execute(
        "SELECT d.*, o.asked AS link_asked FROM pos_desk_orders d JOIN shop_link_orders o ON o.order_id = d.id WHERE d.business_id = ?"
        f" AND d.stage IN ('placed', 'accepted') AND (d.stage = 'placed' OR {UNPAID_FIRST}) AND o.known = 0{printed} AND d.placed_at >= ?"
        " ORDER BY d.placed_at LIMIT 300", (business_id, since)).fetchall()
    return [dict(r) for r in rows if still_waits(conn, r)]


def still_waits(conn: sqlite3.Connection, row: Any) -> bool:
    """Nobody took this order and no money was said or came for it."""
    if row["stage"] == "placed":
        return True
    return (row["stage"] == "accepted" and pay_when.unpaid(conn, row) and not pay_when.said_paise(conn, row)
            and not pay_when.received_paise(conn, row["invoice_id"]))


def question(conn: sqlite3.Connection, business_id: str) -> Optional[Dict[str, Any]]:
    """What the live orders page asks: how many wait and which ones. None = nothing to ask."""
    rows = waiting(conn, business_id)
    if len(rows) < ASK_AFTER:
        return None
    out = []
    for r in rows:
        items = json.loads(r["items_json"] or "[]")
        out.append({"id": r["id"], "name": r["customer_name"], "phone": r["customer_phone"][-10:], "kind": r["kind"], "at": r["placed_at"],
                    "count": len(items), "total_paise": sum(int(i["price_paise"]) * int(i["qty_milli"]) // 1000 for i in items)})
    return {"count": len(out), "orders": out}


def ask_now(conn: sqlite3.Connection, business_id: str) -> int:
    """How many the shop should be asked about now; 0 = not enough, or it was asked already and has not answered. One statement
    decides, so two orders in the same moment ask once."""
    rows = waiting(conn, business_id)
    if len(rows) < ASK_AFTER or any(r["link_asked"] for r in rows):
        return 0
    marks = ",".join("?" * len(rows))
    ids = [r["id"] for r in rows]
    done = conn.execute(f"UPDATE shop_link_orders SET asked = 1 WHERE order_id IN ({marks}) AND NOT EXISTS (SELECT 1 FROM shop_link_orders"
                        f" WHERE order_id IN ({marks}) AND asked = 1)", (*ids, *ids)).rowcount
    return len(rows) if done else 0


def answer(desk: Any, business_id: str, user: str, refuse: Iterable[str], keep: Iterable[str]) -> Dict[str, Any]:
    """The shop's answer. ``refuse`` = not real, turned down now; ``keep`` = real, they stay and are not asked about again.
    An order that was taken, paid or closed in the meantime is left as it is and counted in ``left``."""
    refuse, keep = list(dict.fromkeys(map(str, refuse))), list(dict.fromkeys(map(str, keep)))
    with desk.store._tx() as conn:
        desk._floor(conn, business_id, user)
        desk._may_accept(conn, business_id, user)
        open_now = {r["id"] for r in waiting(conn, business_id)}
        for order_id in keep:
            if order_id in open_now:
                conn.execute("UPDATE shop_link_orders SET known = 1 WHERE order_id = ? AND business_id = ?", (order_id, business_id))
    refused = 0
    for order_id in refuse:
        if order_id not in open_now or order_id in keep:
            continue
        try:
            desk.reject(business_id, user, order_id, NO_WORDS, only_waiting=True)
            refused += 1
        except PosError as gone:
            if gone.status not in (404, 409):
                raise
    with desk.store._connect() as conn:
        return {"refused": refused, "left": len(refuse) - refused, "link_ask": question(conn, business_id)}
