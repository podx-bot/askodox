"""A deleted account leaves no home behind on the orders it made (2026-12-27).

The shop keeps the order and its bill; the address, the landmark and the point on the map go. An order still on its way
keeps them until it is over (somebody is carrying it there), at most two days. An order on a shop's page without the app
is kept under "weblink-<number>": the same number's account takes it along (2027-01-02)."""
from __future__ import annotations

import sqlite3
from typing import Any

from app.services.account_identity import link_customer

CLOSED = ("done", "rejected", "cancelled")
STILL_COMING = "-2 days"


def _columns(conn: sqlite3.Connection, table: str) -> set:
    return {r[1] for r in conn.execute(f"PRAGMA table_info({table})")}


def _blank(conn: sqlite3.Connection, where: str, values: tuple) -> int:
    orders = [r[0] for r in conn.execute(
        "SELECT id FROM pos_desk_orders WHERE (address != '' OR landmark != '' OR lat IS NOT NULL) AND " + where, values)]
    jobs, trips = _columns(conn, "pos_dlv_jobs"), _columns(conn, "trip_targets")
    pins = ", to_lat = NULL, to_lng = NULL" if "to_lat" in jobs else ""
    for order in orders:
        conn.execute("UPDATE pos_desk_orders SET address = '', landmark = '', lat = NULL, lng = NULL WHERE id = ?", (order,))
        if jobs and trips:
            conn.execute("UPDATE trip_targets SET drop_lat = NULL, drop_lng = NULL WHERE trip_key IN"
                         " (SELECT 'shop:' || id FROM pos_dlv_jobs WHERE desk_order_id = ?)", (order,))
        if jobs:
            conn.execute(f"UPDATE pos_dlv_jobs SET to_text = ''{pins} WHERE desk_order_id = ?", (order,))
    return len(orders)


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    link = link_customer(user)
    if _columns(conn, "pos_desk_orders"):
        _blank(conn, f"customer_user IN (?, ?) AND stage IN ({', '.join('?' * len(CLOSED))})", (user, link, *CLOSED))


def purge(store: Any) -> int:
    """The orders that were still running when their account was deleted. Orders made after coming back stay."""
    with store._tx() as conn:
        if not _columns(conn, "pos_desk_orders") or not _columns(conn, "account_deletions"):
            return 0
        return _blank(conn, f"(stage IN ({', '.join('?' * len(CLOSED))}) OR datetime(placed_at) < datetime('now', ?))"
                            " AND EXISTS (SELECT 1 FROM account_deletions d WHERE d.user_id IN (customer_user, replace(customer_user, 'weblink-', 'app-phone-'),"
                            " replace(customer_user, 'weblink-', 'app-phone-91'))"
                            " AND datetime(placed_at) <= datetime(d.deleted_at, 'unixepoch'))", (*CLOSED, STILL_COMING))
