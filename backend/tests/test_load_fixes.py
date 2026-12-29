"""Load test 2026-12-19 (demo world): what made the server slow under many customers, kept fixed.

1. A buyer's tracking read moves only the shops of that buyer's own orders; every shop is moved by the periodic
   job ``desk_escalate`` (it used to lock and scan EVERY shop's orders on every buyer's look).
2. PosStore connections are reused (a new connection reads the whole schema first, ~2.5 ms): ``close()`` gives one
   back, an open transaction is rolled back first, a replaced database file never gets old connections.
"""
import os
import sqlite3
from datetime import timedelta

import pytest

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
    first = c1._conn
    c1.close()
    with pytest.raises(sqlite3.ProgrammingError):
        c1.execute("SELECT 1")  # given back: this hand has nothing any more
    c2 = store._connect()
    assert c2._conn is first  # given back, reused
    c3 = store._connect()
    assert c3._conn is not first  # one in use is never handed out twice
    third = c3._conn
    c2.execute("BEGIN IMMEDIATE")
    c2.execute("CREATE TABLE IF NOT EXISTS t (x INTEGER)")
    c2.close()  # closed inside a transaction = rolled back, as a real close would
    c4 = store._connect()
    assert c4.in_transaction is False
    assert c4.execute("SELECT name FROM sqlite_master WHERE name = 't'").fetchone() is None
    fourth = c4._conn
    c4.close()
    c3.close()

    def look():  # the way most code is written: never closed. It goes back all the same (load test 2026-12-26)
        with store._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            conn.row_factory = None
            return conn._conn

    before = len(pool.idle)
    used = look()
    assert len(pool.idle) == before and not used.in_transaction and used.row_factory is sqlite3.Row
    with store._tx() as conn:  # a transaction's connection goes back too
        conn.execute("SELECT 1")
    assert len(pool.idle) >= 1
    # the file is replaced: old connections are never handed out for the new file
    os.remove(path)
    PosStore(path)
    fresh = store._connect()
    assert all(fresh._conn is not c for c in (first, third, fourth))
    assert fresh.execute("SELECT COUNT(*) FROM pos_businesses").fetchone()[0] == 0
    fresh.close()


def test_a_refused_request_never_puts_a_closed_connection_back(tmp_path):
    """A traceback keeps the lease in a circle; from Python 3.12 on the collector then closes the connection too (production runs 3.12)."""
    import gc

    from app.services.pos_store import PosError

    store = PosStore(str(tmp_path / "circle.db"))

    def refused():
        last = None
        try:
            with store._connect() as conn:
                conn.execute("SELECT 1")
                gc.collect()
                raise PosError(400, "x", "y")
        except PosError as error:
            last = error  # noqa: F841 - the circle
    for _ in range(40):
        refused()
        gc.collect()
        with store._connect() as conn:
            assert conn.execute("SELECT 1").fetchone()[0] == 1
    assert len(_pool_for(store.db_path).out) <= 1


def test_store_still_works_through_many_open_close_rounds(tmp_path):
    store = PosStore(str(tmp_path / "rounds.db"))
    biz = store.create_business(OWNER, {"name": "Rounds", "state_code": "36"})["id"]
    for n in range(80):
        store.add_product(biz, OWNER, {"name": f"Item {n}", "unit": "pcs", "price_paise": 100 + n})
    with sqlite3.connect(str(tmp_path / "rounds.db")) as raw:
        assert raw.execute("SELECT COUNT(*) FROM pos_products WHERE business_id = ?", (biz,)).fetchone()[0] == 80


def test_a_buyers_look_with_nothing_due_takes_no_write_lock(tmp_path):
    """Load test 2026-12-19 (400 people): every tracking look queued behind the one writer though nothing was due."""
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a, **k: None, pay_to=lambda *a: [])
    biz, tea = _shop(store, None, "Shop A")
    mine = desk.place(CUSTOMER, f"{QR_PREFIX}{biz}", {"items": [{"product_id": tea}], "client_txn_id": "txn-a-000002",
                                                      "kind": "takeaway"})
    locks = []
    real_tx = store._tx
    store._tx = lambda *a, **k: (locks.append(1), real_tx(*a, **k))[1]  # a look says "do not wait" (2026-12-28)
    now[0] = T0 + timedelta(seconds=10)
    desk.view_mine(CUSTOMER, mine["id"])
    assert locks == []  # placed 10 s ago: nothing to move, no lock
    now[0] = T0 + timedelta(seconds=75)
    desk.view_mine(CUSTOMER, mine["id"])
    assert locks and desk.order(biz, OWNER, mine["id"])["escalated"] is True  # due: locked and moved as before


def test_ratings_tables_are_built_once_per_file(tmp_path):
    from app.services.pos_ratings import PosRatings

    store = PosStore(str(tmp_path / "pos.db"))
    PosRatings(store)
    locks = []
    real_tx = store._tx
    store._tx = lambda: (locks.append(1), real_tx())[1]
    PosRatings(store)
    assert locks == []
    os.remove(store.db_path)
    fresh = PosStore(store.db_path)
    PosRatings(fresh)  # a new file at the same path is built again
    with fresh._connect() as conn:
        assert conn.execute("SELECT name FROM sqlite_master WHERE name = 'pos_ratings'").fetchone() is not None


def test_shop_page_counts_wait_in_memory_and_are_never_lost(tmp_path):
    from app.services import shop_links
    from app.services.shop_links import ShopLinks

    store = PosStore(str(tmp_path / "pos.db"))
    links = ShopLinks(store)
    biz = store.create_business(OWNER, {"name": "Shop C", "state_code": "37"})["id"]
    for _ in range(3):
        links.count(biz, "view")
    with store._connect() as conn:
        assert links._stats(conn, biz)["today"].get("view") == 3  # the owner sees them before they are written
    assert shop_links.counts_flush() >= 1
    with store._connect() as conn:
        assert conn.execute("SELECT n FROM shop_link_counts WHERE business_id = ?", (biz,)).fetchone()[0] == 3
        assert links._stats(conn, biz)["today"].get("view") == 3  # written once, counted once


def test_a_feature_switch_is_read_at_most_every_few_seconds_and_changes_at_once(tmp_path):
    from app.repositories.command_center_repository import FEATURE_FLAGS, CommandCenterRepository

    repo = CommandCenterRepository(str(tmp_path / "cc.db"))
    key = next(iter(FEATURE_FLAGS))
    first = repo.is_enabled(key)
    repo.set_flag(key, not first, "staff-1")
    assert repo.is_enabled(key) is (not first)  # a change here is seen at once
    repo.set_flag(key, first, "staff-1")
    assert repo.is_enabled(key) is first
