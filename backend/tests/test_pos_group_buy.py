"""Buy together (owner 2026-12-05, problem 7: big families want the wholesale price). A group reaches the shop's OWN
bulk quantity -> every member gets that price as their own one-time deal, used on their own order."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services.pos_bargain import PosBargain
from app.services.pos_frontdesk import QR_PREFIX, PosFrontDesk
from app.services.pos_group_buy import PosGroupBuy
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000401"
A = "app-phone-9876500401"
B = "app-phone-9876500402"
C = "app-phone-9876500403"


@pytest.fixture(autouse=True)
def _owner_accepts_by_hand(monkeypatch):
    from app.services import shop_order_rules

    monkeypatch.setitem(shop_order_rules.DEFAULTS, "auto_accept", False)


@pytest.fixture()
def env(tmp_path):
    now = [datetime(2026, 12, 5, 6, 0, tzinfo=timezone.utc)]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    pushes = []
    notify = lambda u, t, b, r, k: pushes.append((u, t, r, k))
    biz = store.create_business(OWNER, {"name": "Rice Mart", "template": "general", "invoice_prefix": "RM",
                                        "state_code": "37"})["id"]
    rice = store.add_product(biz, OWNER, {"name": "Sona Rice 1kg", "unit": "pcs", "price_paise": 6000})["id"]
    groups = PosGroupBuy(store, notify=notify, clock=lambda: now[0])
    desk = PosFrontDesk(store, PosRestaurant(store), notify=notify, pay_to=lambda *a: [])
    return store, groups, desk, biz, rice, pushes, now


def test_group_reaches_the_shops_bulk_rule_and_each_member_orders_at_that_price(env):
    store, groups, desk, biz, rice, pushes, now = env
    with pytest.raises(PosError) as no_bulk:
        groups.start(A, biz, rice, 3)
    assert no_bulk.value.code == "no_bulk"  # the shop never said a bulk price
    PosBargain(store).say_rules(biz, OWNER, "10 kg పైన 8% తగ్గింపు")
    assert groups.info(biz, rice)["bulk"] == {"qty": 10.0, "price_paise": 5600, "list_paise": 6000}
    g = groups.start(A, biz, rice, 3)
    assert g["status"] == "open" and g["total"] == 3 and g["target"] == 10 and len(g["code"]) == 6
    assert "కోడ్ " + g["code"] in g["share_te"]
    groups.join(B, g["code"], 4)
    assert groups.view(C, g["code"])["total"] == 7 and not pushes
    done = groups.join(C, g["code"], 3)
    assert done["status"] == "reached" and done["my_deal_id"]
    assert {p[0] for p in pushes} == {A, B, C}  # everyone is told to order now
    mine = groups.mine(B)["groups"][0]
    order = desk.place(B, f"{QR_PREFIX}{biz}", {"items": [{"product_id": rice, "qty": 4, "deal_id": mine["my_deal_id"]}],
                                                "client_txn_id": "txn-grp-b-01", "kind": "takeaway"})
    assert order["estimate_paise"] == 4 * 5600  # B pays only for B's own share
    with pytest.raises(PosError):  # A's deal is A's
        desk.place(B, f"{QR_PREFIX}{biz}", {"items": [{"product_id": rice, "qty": 3,
                                                       "deal_id": groups.mine(A)["groups"][0]["my_deal_id"]}],
                                            "client_txn_id": "txn-grp-b-02", "kind": "takeaway"})
    with pytest.raises(PosError):
        groups.leave(A, g["code"])  # already has the price


def test_open_groups_close_after_two_days_and_the_owner_cannot_join(env):
    store, groups, desk, biz, rice, pushes, now = env
    PosBargain(store).say_rules(biz, OWNER, "10 kg పైన 8% తగ్గింపు")
    g = groups.start(A, biz, rice, 2)
    with pytest.raises(PosError):
        groups.join(OWNER, g["code"], 5)
    assert groups.leave(A, g["code"]) == {"left": True}
    now[0] += timedelta(hours=49)
    with pytest.raises(PosError) as closed:
        groups.join(B, g["code"], 9)
    assert closed.value.code == "closed"
    with pytest.raises(PosError):
        groups.join(B, "NOSUCH", 1)


def test_routes_need_sign_in():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    assert client.get("/api/pos/group-buys/mine").status_code == 401
    assert client.post("/api/pos/group-buys/ABC123/join", json={"qty": 1}).status_code == 401
    assert client.post("/api/pos/order-desk/b1/group-buy", json={"product_id": "p", "qty": 1}).status_code == 401
