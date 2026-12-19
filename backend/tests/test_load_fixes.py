"""Load test 2026-12-19 (demo world): what made the server slow under many customers, kept fixed.

1. A buyer's tracking read moves only the shops of that buyer's own orders; every shop is moved by the periodic
   job ``desk_escalate`` (it used to lock and scan EVERY shop's orders on every buyer's look).
2. PosStore connections are reused (a new connection reads the whole schema first, ~2.5 ms): ``close()`` gives one
   back, an open transaction is rolled back first, a replaced database file never gets old connections.
"""
import os
import sqlite3
from datetime import timedelta

from app.services import periodic_jobs
from app.services.pos_frontdesk import QR_PREFIX, PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosStore, _pool_for

from tests.test_pos_frontdesk import CUSTOMER, OWNER, T0


def _shop(store, rest, name):
    biz = store.create_business(OWNER, {"name": name, "template": "restaurant", "state_code": "37"})["id"]
    item = store.add_product(biz, OWNER, {"name": "Tea", "unit": "pcs", "price_paise": 1000})["id"]
    return biz, item


def test_a_buyers_look_moves_only_their_own_shop(tmp_path):
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    rest = PosRestaurant(store)
    pushes = []
    desk = PosFrontDesk(store, rest, notify=lambda u, t, b, r, k: pushes.append((u, k)), pay_to=lambda *a: [])
    biz_a, tea_a = _shop(store, rest, "Shop A")
    biz_b, tea_b = _shop(store, rest, "Shop B")
    mine = desk.place(CUSTOMER, f"{QR_PREFIX}{biz_a}", {"items": [{"product_id": tea_a}], "client_txn_id": "txn-a-000001",
                                                       "kind": "takeaway"})
    other = desk.place("app-phone-9000000077", f"{QR_PREFIX}{biz_b}", {"items": [{"product_id": tea_b}],
                                                                      "client_txn_id": "txn-b-000001", "kind": "takeaway"})
    now[0] = T0 + timedelta(seconds=75)
    desk.view_mine(CUSTOMER, mine["id"])  # the buyer of shop A looks
    assert desk.order(biz_a, OWNER, mine["id"])["escalated"] is True  # their shop's owner was told
    assert desk.order(biz_b, OWNER, other["id"])["escalated"] is False  # shop B was not touched by that look

    class Box:  # the periodic job finds the order desk on the container
        pos_frontdesk = desk

    assert periodic_jobs._desk_escalate(Box())["owners_told"] == 1  # shop B's owner is told by the job
    assert desk.order(biz_b, OWNER, other["id"])["escalated"] is True
    assert ("desk_escalate", 20.0) in [(n, s) for n, s, _ in periodic_jobs.default_jobs()]


def test_connections_are_reused_safely(tmp_path):
    path = str(tmp_path / "pool.db")
    store = PosStore(path)
    pool = _pool_for(path)
    c1 = store._connect()
    c1.execute("SELECT 1").fetchone()
    c1.close()
    c2 = store._connect()
    assert c2 is c1  # given back, reused
    c3 = store._connect()
    assert c3 is not c2  # one in use is never handed out twice
    c2.execute("BEGIN IMMEDIATE")
    c2.execute("CREATE TABLE IF NOT EXISTS t (x INTEGER)")
    c2.close()  # closed inside a transaction = rolled back, as a real close would
    c4 = store._connect()
    assert c4.in_transaction is False
    assert c4.execute("SELECT name FROM sqlite_master WHERE name = 't'").fetchone() is None
    c4.close()
    c3.close()
    with store._tx() as conn:  # a transaction's connection goes back too
        conn.execute("SELECT 1")
    assert len(pool.idle) >= 1
    # the file is replaced: old connections are never handed out for the new file
    os.remove(path)
    PosStore(path)
    fresh = store._connect()
    assert all(fresh is not c for c in (c1, c3, c4))
    assert fresh.execute("SELECT COUNT(*) FROM pos_businesses").fetchone()[0] == 0
    fresh.close()


def test_store_still_works_through_many_open_close_rounds(tmp_path):
    store = PosStore(str(tmp_path / "rounds.db"))
    biz = store.create_business(OWNER, {"name": "Rounds", "state_code": "36"})["id"]
    for n in range(80):
        store.add_product(biz, OWNER, {"name": f"Item {n}", "unit": "pcs", "price_paise": 100 + n})
    with sqlite3.connect(str(tmp_path / "rounds.db")) as raw:
        assert raw.execute("SELECT COUNT(*) FROM pos_products WHERE business_id = ?", (biz,)).fetchone()[0] == 80
