"""Live refresh for open shop pages (owner 2026-12-10, speed fix 5): a shop write wakes the shop's waiting pages."""
import asyncio
import threading
import time
import uuid

import pytest

from app.api.shop_changes_middleware import shop_of
from app.services.shop_changes import MAX_SHOPS, ShopChanges


def test_versions_only_go_up_and_unknown_shops_answer_the_floor():
    feed = ShopChanges()
    assert feed.version("a") == 0
    feed.bump("a")
    feed.bump("b")
    feed.bump("a")
    assert feed.version("a") == 3 and feed.version("b") == 2
    for i in range(MAX_SHOPS):  # push both out of memory
        feed.bump(f"s{i}")
    # dropped shops never go backwards: they answer the highest dropped number
    assert feed.version("a") >= 3 and feed.version("b") >= 3
    feed.bump("")
    feed.bump(None)
    feed.bump("x" * 200)  # ignored, never raises


def test_wait_answers_at_once_when_newer_and_wakes_on_a_bump_from_another_thread():
    feed = ShopChanges()
    feed.bump("shop")

    async def run():
        assert await feed.wait("shop", 0, 5) == 1  # already newer: at once
        started = time.monotonic()
        assert await feed.wait("shop", 1, 0.2) == 1  # nothing new: answers after the wait
        assert time.monotonic() - started >= 0.18
        waiter = asyncio.ensure_future(feed.wait("shop", 1, 5))
        await asyncio.sleep(0.05)
        assert feed.waiting() == 1
        t0 = time.monotonic()
        threading.Thread(target=feed.bump, args=("shop",)).start()  # a service in the thread pool
        v = await waiter
        assert v == 2 and time.monotonic() - t0 < 1.0
        assert feed.waiting() == 0

    asyncio.run(run())


def test_close_releases_every_waiting_page():
    feed = ShopChanges()

    async def run():
        waiter = asyncio.ensure_future(feed.wait("shop", 0, 10))
        await asyncio.sleep(0.05)
        feed.close()
        assert await asyncio.wait_for(waiter, 1) == 0

    asyncio.run(run())


@pytest.mark.parametrize("method,path,shop", [
    ("POST", "/api/pos/businesses/b1/desk/orders/o1/confirm", "b1"),
    ("PUT", "/api/pos/businesses/b1/products/p1", "b1"),
    ("DELETE", "/api/pos/businesses/b1/drafts/d1", "b1"),
    ("POST", "/api/pos/payment-webhooks/razorpay/b9", "b9"),
    ("GET", "/api/pos/businesses/b1/desk/orders", ""),
    ("POST", "/api/pos/businesses/b1/desk/assist", ""),
    ("POST", "/api/pos/businesses/b1/desk/menu/photo", ""),
    ("POST", "/api/pos/businesses/b1/desk/menu/video/qa", ""),
    ("POST", "/api/pos/businesses/b1/agents/stock/ask", ""),
    ("POST", "/api/pos/businesses/b1/ask", ""),
    ("POST", "/api/pos/businesses/b1/ask/confirm", "b1"),
    ("POST", "/api/pos/order-desk/orders", ""),  # customer writes are bumped inside the service
    ("POST", "/api/me/follow-ups", ""),
])
def test_which_calls_change_a_shop(method, path, shop):
    assert shop_of(method, path) == shop


def _http():
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    c = TestClient(app)
    auth = lambda u: {"Authorization": f"Bearer {issue_token(u, container.settings.session_token_secret)}"}  # noqa: E731
    return c, auth


def test_only_the_shop_team_may_watch_and_a_shop_write_moves_the_version():
    c, auth = _http()
    owner = f"app-phone-95{uuid.uuid4().int % 10**8:08d}"
    other = f"app-phone-96{uuid.uuid4().int % 10**8:08d}"
    biz = c.post("/api/pos/businesses", headers=auth(owner), json={"name": "Live Hotel", "state_code": "36"}).json()["id"]
    url = f"/api/pos/businesses/{biz}/changes"
    assert c.get(url, headers=auth(other)).status_code == 404  # never reveals the shop
    assert c.get(url).status_code in (401, 403)
    first = c.get(url, headers=auth(owner))  # since=-1: answers at once
    assert first.status_code == 200, first.text
    boot, v = first.json()["boot"], first.json()["v"]
    # a wrong boot (the server restarted) answers at once too
    assert c.get(url, headers=auth(owner), params={"since": v, "boot": "old", "wait": 25}).json()["boot"] == boot
    t0 = time.monotonic()
    same = c.get(url, headers=auth(owner), params={"since": v, "boot": boot, "wait": 0.3}).json()
    assert same["v"] == v and time.monotonic() - t0 >= 0.25  # nothing changed: held, then the same number
    made = c.post(f"/api/pos/businesses/{biz}/products", headers=auth(owner),
                  json={"name": "Tea", "unit": "pcs", "price_paise": 1500})
    assert made.status_code == 200, made.text
    after = c.get(url, headers=auth(owner), params={"since": v, "boot": boot, "wait": 5}).json()
    assert after["v"] > v
    # a refused write does not move it
    bad = c.put(f"/api/pos/businesses/{biz}/products/nope", headers=auth(owner), json={"name": "X"})
    assert bad.status_code >= 400
    assert c.get(url, headers=auth(owner), params={"since": after["v"], "boot": boot, "wait": 0.1}).json()["v"] == after["v"]


def test_a_customer_order_and_table_request_wake_the_shop(tmp_path):
    from app.services import shop_changes as module
    from app.services.pos_frontdesk import QR_PREFIX, PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_store import PosStore

    owner, customer = "app-phone-9400000201", "app-phone-9876500001"
    store = PosStore(str(tmp_path / "pos.db"))
    rest = PosRestaurant(store)
    desk = PosFrontDesk(store, rest, notify=lambda *a, **k: None, pay_to=lambda *a: [])
    biz = store.create_business(owner, {"name": "Murali Hotel", "template": "restaurant", "state_code": "37"})["id"]
    table = rest.add_table(biz, owner, {"name": "T1"})["id"]
    tea = store.add_product(biz, owner, {"name": "Tea", "unit": "pcs", "price_paise": 1500})["id"]
    feed = module.shop_changes()
    v0 = feed.version(biz)
    order = desk.place(customer, f"{QR_PREFIX}{biz}:{table}", {"items": [{"product_id": tea, "qty": 1}],
                                                               "client_txn_id": "txn-live0001"})
    v1 = feed.version(biz)
    assert v1 > v0, "a new customer order must wake the shop's open pages"
    desk.set_pay_choice(customer, order["id"], "online")
    v2 = feed.version(biz)
    assert v2 > v1
    desk.set_pay_choice(customer, order["id"], "online")  # same choice again: nothing changed
    assert feed.version(biz) == v2
    desk.advance(biz, owner, order["id"], "preparing")  # the order moves on (here the shop auto-accepted it)
    assert feed.version(biz) > v2
