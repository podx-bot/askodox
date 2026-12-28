"""Owner 2026-12-11 (marketplace gaps 6 + 7): one cart from many shops with one yes, and safe pay through a payment
partner (sandbox = testers only, TEST everywhere; the money is released after delivery proof + the return window)."""
import hashlib
import hmac
from datetime import datetime, timedelta, timezone

import pytest

from app.services.buyer_cart import BuyerCart
from app.services.escrow import RazorpayRoute, SafePay, SandboxProvider
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER_A = "app-phone-9400000301"
OWNER_B = "app-phone-9400000302"
BUYER = "app-phone-9876500101"
T0 = datetime(2026, 12, 11, 6, 0, tzinfo=timezone.utc)  # 11:30 AM India


@pytest.fixture()
def env(tmp_path):
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a, **k: None, pay_to=lambda *a: [])
    desk._now = lambda: now[0]
    a = store.create_business(OWNER_A, {"name": "Sri Kirana", "template": "kirana", "invoice_prefix": "SK",
                                        "state_code": "37"})["id"]
    b = store.create_business(OWNER_B, {"name": "Ravi Mobiles", "template": "electronics", "invoice_prefix": "RM",
                                        "state_code": "37"})["id"]
    oil = store.add_product(a, OWNER_A, {"name": "Sunflower Oil 1L", "unit": "pcs", "price_paise": 15000})["id"]
    rice = store.add_product(a, OWNER_A, {"name": "Rice 5kg", "unit": "pcs", "price_paise": 40000})["id"]
    cable = store.add_product(b, OWNER_B, {"name": "USB-C cable", "unit": "pcs", "price_paise": 25000,
                                           "track_stock": True})["id"]
    store.stock_move(b, OWNER_B, {"kind": "count", "product_id": cable, "qty_milli": 2000})
    cart = BuyerCart(desk, clock=lambda: now[0])
    env_vars = {"ASKODOX_ESCROW_PROVIDER": "sandbox"}
    told = []
    safe = SafePay(desk, cart, providers={"sandbox": SandboxProvider()}, env=env_vars, clock=lambda: now[0],
                   notify=lambda *x: told.append(x))
    return {"desk": desk, "store": store, "a": a, "b": b, "oil": oil, "rice": rice, "cable": cable, "now": now,
            "cart": cart, "safe": safe, "env": env_vars, "told": told}


def _fill(e):
    e["cart"].set_item(BUYER, e["a"], e["oil"], 2)
    e["cart"].set_item(BUYER, e["a"], e["rice"], 1)
    return e["cart"].set_item(BUYER, e["b"], e["cable"], 1)


def test_one_cart_two_shops_one_yes(env):
    e = env
    view = _fill(e)
    assert [s["name"] for s in view["shops"]] == ["Sri Kirana", "Ravi Mobiles"]
    assert view["total_paise"] == 2 * 15000 + 40000 + 25000
    assert view["shops"][1]["lines"][0]["only_left"] == 2  # 2 left of a tracked item -> "only 2 left"
    pre = e["cart"].checkout_preview(BUYER, {"kind": "takeaway"})
    assert pre["orders"] == 2 and pre["reply"].endswith("అవును / సరిచెయ్యి / కాదు")
    with pytest.raises(PosError) as err:  # an old preview is never charged silently
        e["cart"].checkout(BUYER, {"kind": "takeaway", "client_txn_id": "bsk-txn-0001", "totals_hash": "old"})
    assert err.value.code == "changed" and err.value.extra["preview"]["totals_hash"] == pre["totals_hash"]
    basket = e["cart"].checkout(BUYER, {"kind": "takeaway", "client_txn_id": "bsk-txn-0001",
                                        "totals_hash": pre["totals_hash"]})
    assert len(basket["orders"]) == 2 and basket["pay_way"] == "direct" and not basket["refused"]
    assert {o["order"]["source"] for o in basket["orders"]} == {"cart"}
    assert e["cart"].view(BUYER)["shops"] == []  # placed shops leave the cart
    again = e["cart"].checkout(BUYER, {"kind": "takeaway", "client_txn_id": "bsk-txn-0001", "totals_hash": "x"})
    assert again["id"] == basket["id"]  # a re-try is the same basket, never a second order
    # each shop sees only its own order
    shop_b = e["desk"].orders(e["b"], OWNER_B)["orders"]
    assert len(shop_b) == 1 and [i["name"] for i in shop_b[0]["items"]] == ["USB-C cable"]


def test_short_and_closed_are_said_before_the_yes(env):
    e = env
    e["cart"].set_item(BUYER, e["b"], e["cable"], 3)
    e["cart"].set_item(BUYER, e["a"], e["oil"], 1)
    with e["store"]._tx() as conn:
        conn.execute("UPDATE pos_businesses SET status = 'closed' WHERE id = ?", (e["a"],))
    pre = e["cart"].checkout_preview(BUYER, {"kind": "takeaway"})
    by = {s["business_id"]: s for s in pre["shops"]}
    assert by[e["a"]]["will_order"] is False and by[e["a"]]["problems"][0]["code"] == "closed"
    short = by[e["b"]]["problems"][0]
    assert short["code"] == "short" and short["left"] == 2 and "తీసుకోనా" in short["text"]
    assert pre["orders"] == 0 and "ఏ షాప్‌కీ" in pre["reply"]
    with pytest.raises(PosError):
        e["cart"].checkout(BUYER, {"kind": "takeaway", "client_txn_id": "bsk-txn-0002", "totals_hash": pre["totals_hash"]})
    with pytest.raises(PosError):
        e["cart"].set_item(BUYER, e["a"], "no-such-item", 1)


def _escrow_basket(e, txn="bsk-esc-0001"):
    _fill(e)
    ok = lambda user, ids: e["safe"].ok_for(user, ids, flag_on=True, tester=True)
    pre = e["cart"].checkout_preview(BUYER, {"kind": "takeaway", "pay_way": "escrow"}, escrow_ok=ok)
    assert pre["escrow_paise"] == pre["total_paise"]
    basket = e["cart"].checkout(BUYER, {"kind": "takeaway", "pay_way": "escrow", "client_txn_id": txn,
                                        "totals_hash": pre["totals_hash"]}, escrow_ok=ok)
    return basket, e["safe"].start(BUYER, basket["id"])


def test_safe_pay_gates(env):
    e = env
    assert e["safe"].ok_for(BUYER, [e["a"]], flag_on=False, tester=True) == {e["a"]: False}  # flag OFF
    assert e["safe"].ok_for(BUYER, [e["a"]], flag_on=True, tester=False) == {e["a"]: False}  # sandbox: testers only
    e["env"]["ASKODOX_ESCROW_PROVIDER"] = ""
    assert e["safe"].ok_for(BUYER, [e["a"]], flag_on=True, tester=True) == {e["a"]: False}  # no partner
    e["env"]["ASKODOX_ESCROW_PROVIDER"] = "sandbox"
    _fill(e)
    pre = e["cart"].checkout_preview(BUYER, {"kind": "takeaway", "pay_way": "escrow"},
                                     escrow_ok=lambda u, ids: {i: False for i in ids})
    assert pre["escrow_paise"] == 0 and "నేరుగా" in pre["reply"]  # said before the yes


def test_safe_pay_sandbox_whole_life(env):
    e = env
    basket, pay = _escrow_basket(e)
    assert pay["test"] and pay["status"] == "CREATED" and pay["reply"].startswith("TEST")
    assert "ASKODOX దగ్గర కాదు" in pay["reply"]
    # nothing reaches the shops before the money is held
    assert e["desk"].orders(e["a"], OWNER_A)["orders"] == []
    held = e["safe"].pay_sandbox(BUYER, basket["id"], "yes")
    assert held["status"] == "HELD"
    orders_a = e["desk"].orders(e["a"], OWNER_A)["orders"]
    assert len(orders_a) == 1 and orders_a[0]["pay_choice"] == "escrow" and orders_a[0]["pay"] == []
    assert e["safe"].shop_lines(e["a"])[0]["text"].startswith("TEST")
    order_a = orders_a[0]["id"]
    order_b = e["desk"].orders(e["b"], OWNER_B)["orders"][0]["id"]
    # shop B refuses after the money is held -> B's share comes back, A's stays held
    e["desk"].reject(e["b"], OWNER_B, order_b, "out of stock")
    e["safe"].run()
    holds = {h["order_id"]: h for h in e["safe"].view(BUYER, basket["id"])["holds"]}
    assert holds[order_b]["status"] == "REFUNDED" and holds[order_a]["status"] == "HELD"
    # A hands it over; no release without proof
    view = e["desk"].order(e["a"], OWNER_A, order_a)
    if view["stage"] == "placed":
        e["desk"].confirm(e["a"], OWNER_A, order_a)
    for stage in ("ready", "packed", "handed"):
        e["desk"].advance(e["a"], OWNER_A, order_a, stage)
    e["safe"].run()
    assert {h["order_id"]: h for h in e["safe"].view(BUYER, basket["id"])["holds"]}[order_a]["status"] == "HELD"
    e["safe"].buyer_says(BUYER, basket["id"], order_a, "received")
    e["safe"].run()  # proof yes, but the return window (2 days) is still open
    hold = {h["order_id"]: h for h in e["safe"].view(BUYER, basket["id"])["holds"]}[order_a]
    assert hold["status"] == "HELD" and hold["release_after"]
    e["now"][0] = T0 + timedelta(days=3)
    e["safe"].run()
    hold = {h["order_id"]: h for h in e["safe"].view(BUYER, basket["id"])["holds"]}[order_a]
    assert hold["status"] == "RELEASED"
    assert e["safe"].admin_list()["by_status"]["RELEASED"]["n"] == 1


def test_safe_pay_not_paid_lapses_and_dispute_stops(env):
    e = env
    basket, _ = _escrow_basket(e, "bsk-esc-0002")
    no = e["safe"].pay_sandbox(BUYER, basket["id"], "no")
    assert no["status"] == "CANCELLED"
    assert all(o["order"]["stage"] == "cancelled" for o in e["cart"].basket(BUYER, basket["id"])["orders"])
    # a second basket left unpaid lapses by itself
    basket2, _ = _escrow_basket(e, "bsk-esc-0003")
    e["now"][0] = T0 + timedelta(minutes=20)
    e["safe"].run()
    assert e["safe"].view(BUYER, basket2["id"])["status"] == "CANCELLED"
    # a dispute stops the release until staff decide
    e["now"][0] = T0 + timedelta(hours=1)
    basket3, _ = _escrow_basket(e, "bsk-esc-0004")
    e["safe"].pay_sandbox(BUYER, basket3["id"], "yes")
    first = e["safe"].view(BUYER, basket3["id"])["holds"][0]
    e["safe"].buyer_says(BUYER, basket3["id"], first["order_id"], "problem")
    e["now"][0] = T0 + timedelta(days=10)
    e["safe"].run()
    assert e["safe"].view(BUYER, basket3["id"])["holds"][0]["status"] == "DISPUTED"
    out = e["safe"].staff_decide(first["id"], "refund", "staff:test")
    assert out["status"] == "REFUNDED" and out["refunded_paise"] == first["amount_paise"]


class _Registry:
    def config_value(self, provider, key):
        return "rzp_test_abc"

    def secret(self, provider, key):
        return "sekret"


def test_razorpay_route_calls(env):
    e = env
    calls = []

    def http(method, url, **kw):
        calls.append((method, url, kw.get("json"), kw["headers"]["X-Idempotency-Key"]))
        if url.endswith("/orders"):
            return 200, {"id": "order_R1"}
        if url.endswith("/transfers") and method == "GET":
            holds = calls[0][2]["transfers"]
            return 200, {"items": [{"id": f"trf_{i}", "notes": t["notes"]} for i, t in enumerate(holds)]}
        return 200, {}

    route = RazorpayRoute(_Registry(), http, env={})
    e["env"]["ASKODOX_ESCROW_PROVIDER"] = "razorpay_route"
    safe = SafePay(e["desk"], e["cart"], providers={"razorpay_route": route}, env=e["env"], clock=lambda: e["now"][0])
    assert safe.ok_for(BUYER, [e["a"]], flag_on=True, tester=True) == {e["a"]: False}  # no linked account yet
    with e["store"]._tx() as conn:
        conn.execute("UPDATE pos_businesses SET escrow_account = 'acc_TESTSHOPA1' WHERE id = ?", (e["a"],))
    assert safe.ok_for(BUYER, [e["a"], e["b"]], flag_on=True, tester=False) == {e["a"]: True, e["b"]: False}
    e["cart"].set_item(BUYER, e["a"], e["oil"], 1)
    ok = lambda u, ids: safe.ok_for(u, ids, flag_on=True, tester=False)
    pre = e["cart"].checkout_preview(BUYER, {"kind": "takeaway", "pay_way": "escrow"}, escrow_ok=ok)
    basket = e["cart"].checkout(BUYER, {"kind": "takeaway", "pay_way": "escrow", "client_txn_id": "bsk-rzp-0001",
                                        "totals_hash": pre["totals_hash"]}, escrow_ok=ok)
    pay = safe.start(BUYER, basket["id"])
    assert pay["test"] is False and pay["checkout"]["order_id"] == "order_R1"
    body = calls[0][2]
    assert body["transfers"][0] == {"account": "acc_TESTSHOPA1", "amount": 15000, "currency": "INR", "on_hold": 1,
                                    "notes": {"escrow_hold": pay["holds"][0]["id"]}}
    with pytest.raises(PosError):
        safe.confirm(BUYER, basket["id"], "order_R1", "pay_P1", "bad")
    sig = hmac.new(b"sekret", b"order_R1|pay_P1", hashlib.sha256).hexdigest()
    held = safe.confirm(BUYER, basket["id"], "order_R1", "pay_P1", sig)
    assert held["status"] == "HELD"
    order_id = held["holds"][0]["order_id"]
    with e["store"]._tx() as conn:  # the shop could not hand it over
        conn.execute("UPDATE pos_desk_orders SET stage = 'rejected' WHERE id = ?", (order_id,))
    safe.run()
    urls = [c[1] for c in calls]
    assert any(u.endswith("/transfers/trf_0/reversals") for u in urls)
    assert any(u.endswith("/payments/pay_P1/refund") for u in urls)
    assert safe.view(BUYER, basket["id"])["status"] == "REFUNDED"


def test_hosted_safe_pay_page_pays_only_on_a_valid_link_and_signature(env, monkeypatch):
    """The in-app Razorpay checkout for safe pay (flag payments.escrow, OFF by default): the app opens a hosted page
    with a short-lived link for ONE basket; the page shows the server's order and amount, and money counts as held
    only after Razorpay's signature checks out."""
    from types import SimpleNamespace

    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from app.api.routes import buyer_cart as routes

    e = env

    def http(method, url, **kw):
        if url.endswith("/orders"):
            return 200, {"id": "order_R9"}
        if url.endswith("/transfers") and method == "GET":
            return 200, {"items": []}
        return 200, {}

    e["env"]["ASKODOX_ESCROW_PROVIDER"] = "razorpay_route"
    safe = SafePay(e["desk"], e["cart"], providers={"razorpay_route": RazorpayRoute(_Registry(), http, env={})},
                   env=e["env"], clock=lambda: e["now"][0])
    with e["store"]._tx() as conn:
        conn.execute("UPDATE pos_businesses SET escrow_account = 'acc_TESTSHOPA1' WHERE id = ?", (e["a"],))
    e["cart"].set_item(BUYER, e["a"], e["oil"], 1)
    ok = lambda u, ids: safe.ok_for(u, ids, flag_on=True, tester=False)
    pre = e["cart"].checkout_preview(BUYER, {"kind": "takeaway", "pay_way": "escrow"}, escrow_ok=ok)
    basket = e["cart"].checkout(BUYER, {"kind": "takeaway", "pay_way": "escrow", "client_txn_id": "bsk-rzp-0009",
                                        "totals_hash": pre["totals_hash"]}, escrow_ok=ok)
    bid = basket["id"]

    app = FastAPI()
    app.state.container = SimpleNamespace(settings=SimpleNamespace(session_token_secret="unit-secret",
                                                                   public_base_url="https://askodox.example"))
    app.include_router(routes.page_router)
    monkeypatch.setattr(routes, "_safe", lambda request: safe)
    client = TestClient(app)

    req = SimpleNamespace(app=app, headers={}, url=None)
    view = routes._with_pay_url(req, safe.start(BUYER, bid))
    assert view["pay_url"].startswith(f"https://askodox.example/safe-pay/{bid}?t=")
    token = view["pay_url"].split("?t=", 1)[1]
    sandbox_view = {"basket_id": bid, "test": True, "checkout": {"order_id": "x"}}
    assert "pay_url" not in routes._with_pay_url(req, sandbox_view), "TEST baskets use the in-app sheet"

    page = client.get(f"/safe-pay/{bid}?t={token}")
    assert page.status_code == 200 and "order_R9" in page.text and "15000" in page.text and "rzp_test_abc" in page.text
    assert "sekret" not in page.text and "checkout.razorpay.com" in page.headers["content-security-policy"]
    assert page.headers["x-frame-options"] == "DENY"
    assert client.get(f"/safe-pay/{bid}?t=1.forged").status_code == 404
    assert client.get(f"/safe-pay/{bid}?t=1000.{token.split('.', 1)[1]}").status_code == 404, "expired link"
    assert client.get(f"/safe-pay/other-basket?t={token}").status_code == 404, "a link opens only its own basket"

    bad = client.post(f"/api/safe-pay/{bid}/confirm", json={"t": token, "razorpay_order_id": "order_R9",
                                                             "razorpay_payment_id": "pay_P9",
                                                             "razorpay_signature": "0" * 64})
    assert bad.status_code == 400
    assert client.get(f"/api/safe-pay/{bid}/status", params={"t": token}).json()["status"] == "CREATED"
    sig = hmac.new(b"sekret", b"order_R9|pay_P9", hashlib.sha256).hexdigest()
    good = client.post(f"/api/safe-pay/{bid}/confirm", json={"t": token, "razorpay_order_id": "order_R9",
                                                              "razorpay_payment_id": "pay_P9",
                                                              "razorpay_signature": sig})
    assert good.status_code == 200 and good.json()["status"] == "HELD"
    assert client.get(f"/api/safe-pay/{bid}/status", params={"t": token}).json()["status"] == "HELD"
    assert "ఇప్పుడు కట్టు" not in client.get(f"/safe-pay/{bid}?t={token}").text, "no second pay button once held"
    assert safe.pay_sandbox(BUYER, bid, "no")["status"] == "HELD", "a held basket is never un-paid by కాదు"


def test_partner_basket_pays_only_on_its_page_but_no_cancels(env):
    e = env
    http = lambda method, url, **kw: (200, {"id": "order_R7"}) if url.endswith("/orders") else (200, {})
    e["env"]["ASKODOX_ESCROW_PROVIDER"] = "razorpay_route"
    safe = SafePay(e["desk"], e["cart"], providers={"razorpay_route": RazorpayRoute(_Registry(), http, env={})},
                   env=e["env"], clock=lambda: e["now"][0])
    with e["store"]._tx() as conn:
        conn.execute("UPDATE pos_businesses SET escrow_account = 'acc_TESTSHOPA1' WHERE id = ?", (e["a"],))
    e["cart"].set_item(BUYER, e["a"], e["oil"], 1)
    ok = lambda u, ids: safe.ok_for(u, ids, flag_on=True, tester=False)
    pre = e["cart"].checkout_preview(BUYER, {"kind": "takeaway", "pay_way": "escrow"}, escrow_ok=ok)
    basket = e["cart"].checkout(BUYER, {"kind": "takeaway", "pay_way": "escrow", "client_txn_id": "bsk-rzp-0007",
                                        "totals_hash": pre["totals_hash"]}, escrow_ok=ok)
    safe.start(BUYER, basket["id"])
    with pytest.raises(PosError) as err:
        safe.pay_sandbox(BUYER, basket["id"], "yes")
    assert err.value.code == "provider"
    assert safe.pay_sandbox(BUYER, basket["id"], "stop")["status"] == "CANCELLED"


def test_the_cart_sends_the_home_pin_to_the_order(env):
    from app.api.routes.buyer_cart import CheckoutIn

    e = env
    e["cart"].set_item(BUYER, e["a"], e["oil"], 1)
    place = CheckoutIn(kind="delivery", address="4-12, Temple Street", phone="9876500101", lat=16.36012, lng=80.84034).model_dump()
    pre = e["cart"].checkout_preview(BUYER, place)
    basket = e["cart"].checkout(BUYER, {**place, "client_txn_id": "bsk-pin-0001", "totals_hash": pre["totals_hash"]})
    order = basket["orders"][0]["order"]
    assert (order["lat"], order["lng"]) == (16.36012, 80.84034)
