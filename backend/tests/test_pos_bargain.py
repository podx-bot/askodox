"""Price talk with the shop (owner 2026-12-05, problem 10: no bargaining / bulk price). The owner's own rule said in
words answers by itself (accept / counter at his floor / decline); no rule = the owner says yes / no / his price. An
agreed price is spent once on the buyer's next order and comes off the bill as a line discount."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services.pos_bargain import PosBargain, allowed_bp, deal_discounts, decide, floor_price, parse_said
from app.services.pos_frontdesk import QR_PREFIX, PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000301"
COOK = "app-phone-9400000302"
BUYER = "app-phone-9876500301"
OTHER = "app-phone-9876500302"


@pytest.fixture(autouse=True)
def _owner_accepts_by_hand(monkeypatch):
    from app.services import shop_order_rules

    monkeypatch.setitem(shop_order_rules.DEFAULTS, "auto_accept", False)


@pytest.fixture()
def env(tmp_path):
    now = [datetime(2026, 12, 5, 6, 0, tzinfo=timezone.utc)]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    rest = PosRestaurant(store)
    pushes = []
    notify = lambda u, t, b, r, k: pushes.append((u, t, r, k))
    desk = PosFrontDesk(store, rest, notify=notify, pay_to=lambda *a: [])
    biz = store.create_business(OWNER, {"name": "Rice Mart", "template": "general", "invoice_prefix": "RM",
                                        "state_code": "37"})["id"]
    store.set_member(biz, OWNER, "9400000302", "cashier")
    rice = store.add_product(biz, OWNER, {"name": "Sona Rice 1kg", "unit": "pcs", "price_paise": 6000})["id"]
    bargain = PosBargain(store, notify=notify, clock=lambda: now[0])
    return store, desk, bargain, biz, rice, pushes, now


def test_owner_rule_heard_in_words_and_pure_decision():
    assert parse_said("5% వరకు తగ్గించు")["max_off_bp"] == 500
    assert parse_said("10 kg పైన 8% తగ్గింపు") == {"enabled": True, "bulk_qty_milli": 10000, "bulk_off_bp": 800,
                                                  "found": ["bulk"], "said": "10 kg పైన 8% తగ్గింపు"}
    assert parse_said("no bargaining")["enabled"] is False
    assert parse_said("hello")["found"] == []
    rules = {"enabled": True, "max_off_bp": 500, "bulk_qty_milli": 10000, "bulk_off_bp": 800}
    assert allowed_bp(rules, 2000) == 500 and allowed_bp(rules, 10000) == 800 and allowed_bp(None, 1) is None
    assert floor_price(6000, 500) == 5700 and floor_price(6050, 500) == 5800  # rounded UP to the rupee
    assert decide(rules, 6000, 5800, 1000) == {"status": "accepted", "deal_paise": 5800, "why": "rules"}
    assert decide(rules, 6000, 5000, 1000) == {"status": "countered", "deal_paise": 5700, "why": "rules"}
    assert decide(rules, 6000, 5600, 10000)["status"] == "accepted"  # bulk
    assert decide(None, 6000, 5000, 1000)["status"] == "asked"
    assert decide({"enabled": False}, 6000, 5000, 1000)["status"] == "declined"
    assert decide({"enabled": True, "max_off_bp": 0, "bulk_qty_milli": 10000, "bulk_off_bp": 800}, 6000, 5000,
                  1000)["status"] == "asked"  # bulk-only shop: a small ask goes to the owner
    assert deal_discounts([{"product_id": "p", "deal_id": "d", "price_paise": 5700, "qty_milli": 2000},
                           {"product_id": "q", "price_paise": 100, "qty_milli": 1000}], {"p": 6000, "q": 100}) == {"p": 600}


def test_rule_counters_by_itself_buyer_says_yes_and_the_bill_carries_the_price(env):
    store, desk, bargain, biz, rice, pushes, now = env
    with pytest.raises(PosError):
        bargain.say_rules(biz, COOK, "5% వరకు తగ్గించు")  # a cashier cannot set prices
    bargain.say_rules(biz, OWNER, "5% వరకు తగ్గించు")
    ask = bargain.offer(BUYER, biz, {"product_id": rice, "qty": 2, "price_paise": 5000})
    assert ask["status"] == "countered" and ask["deal_paise"] == 5700 and ask["decided_by"] == "rules"
    assert not [p for p in pushes if p[0] == OWNER]  # the rule answered; the owner was not bothered
    deal = bargain.answer_counter(BUYER, ask["id"], True)
    assert deal["status"] == "accepted" and deal["expires_at"]
    with pytest.raises(PosError):  # someone else cannot use it
        desk.place(OTHER, f"{QR_PREFIX}{biz}", {"items": [{"product_id": rice, "qty": 2, "deal_id": ask["id"]}],
                                                "client_txn_id": "txn-brg-other", "kind": "takeaway"})
    with pytest.raises(PosError):  # more than agreed
        desk.place(BUYER, f"{QR_PREFIX}{biz}", {"items": [{"product_id": rice, "qty": 3, "deal_id": ask["id"]}],
                                                "client_txn_id": "txn-brg-many", "kind": "takeaway"})
    order = desk.place(BUYER, f"{QR_PREFIX}{biz}", {"items": [{"product_id": rice, "qty": 2, "deal_id": ask["id"]}],
                                                    "client_txn_id": "txn-brg-0001", "kind": "takeaway"})
    assert order["estimate_paise"] == 11400
    assert bargain.mine_one(BUYER, ask["id"])["status"] == "used"
    with pytest.raises(PosError):  # spent once
        desk.place(BUYER, f"{QR_PREFIX}{biz}", {"items": [{"product_id": rice, "qty": 1, "deal_id": ask["id"]}],
                                                "client_txn_id": "txn-brg-0002", "kind": "takeaway"})
    desk.confirm(biz, OWNER, order["id"])  # an app parcel order is billed on accept (unpaid, on the buyer)
    desk.bill(biz, COOK, order["id"], [{"method": "cash", "amount_paise": 11400}])
    with store._connect() as conn:
        invoice_id = conn.execute("SELECT invoice_id FROM pos_desk_orders WHERE id = ?", (order["id"],)).fetchone()[0]
        inv = conn.execute("SELECT * FROM pos_invoices WHERE id = ?", (invoice_id,)).fetchone()
    import json

    assert json.loads(inv["totals"])["grand_total_paise"] == 11400  # 2 x 60 = 120, minus the agreed 6 = 114


def test_no_rule_owner_decides_and_deals_end(env):
    store, desk, bargain, biz, rice, pushes, now = env
    ask = bargain.offer(BUYER, biz, {"product_id": rice, "qty": 1, "price_paise": 5000})
    assert ask["status"] == "asked" and pushes[-1][0] == OWNER and pushes[-1][2] == f"/pos/{biz}/bargains"
    with pytest.raises(PosError):
        bargain.owner_decide(biz, COOK, ask["id"], "yes")  # only owner / manager
    countered = bargain.owner_decide(biz, OWNER, ask["id"], "counter", 5500, "best I can")
    assert countered["status"] == "countered" and pushes[-1][0] == BUYER
    assert bargain.answer_counter(BUYER, ask["id"], True)["status"] == "accepted"
    now[0] += timedelta(hours=25)
    assert bargain.mine(BUYER)["bargains"][0]["status"] == "expired"
    with pytest.raises(PosError):
        bargain.offer(OWNER, biz, {"product_id": rice, "qty": 1, "price_paise": 5000})  # own shop
    with pytest.raises(PosError):
        bargain.offer(BUYER, biz, {"product_id": rice, "qty": 1, "price_paise": 500})  # far too low
    bargain.say_rules(biz, OWNER, "బేరం లేదు")
    assert bargain.offer(BUYER, biz, {"product_id": rice, "qty": 1, "price_paise": 5500})["status"] == "declined"


def test_routes_need_sign_in():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    assert client.post("/api/pos/order-desk/b1/bargain", json={"product_id": "p", "price_paise": 100}).status_code == 401
    assert client.get("/api/pos/order-desk/bargains/mine").status_code == 401
    assert client.get("/api/pos/businesses/b1/bargains").status_code == 401
