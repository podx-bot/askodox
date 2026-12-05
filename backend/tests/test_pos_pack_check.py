"""Packing photo + the customer's yes / no before the order leaves (owner 2026-12-05, problem 1: damaged fruits /
vegetables found only at the door). The AI only says what it sees; a customer's "no" holds the order until a new
photo; no answer never blocks."""
import base64
import io
from datetime import datetime, timezone

import pytest
from PIL import Image

from app.services.pos_frontdesk import QR_PREFIX, PosFrontDesk
from app.services.pos_pack_check import PosPackCheck, blocked, clean_check, read_pack
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000201"
PACKER = "app-phone-9400000202"
CUSTOMER = "app-phone-9876500001"
STRANGER = "app-phone-9876500002"
T0 = datetime(2026, 12, 5, 6, 0, tzinfo=timezone.utc)


def _photo() -> str:
    out = io.BytesIO()
    Image.new("RGB", (1600, 1200), (30, 160, 60)).save(out, "JPEG")
    return base64.b64encode(out.getvalue()).decode()


@pytest.fixture(autouse=True)
def _owner_accepts_by_hand(monkeypatch):
    from app.services import shop_order_rules

    monkeypatch.setitem(shop_order_rules.DEFAULTS, "auto_accept", False)


@pytest.fixture()
def env(tmp_path):
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: T0)
    rest = PosRestaurant(store)
    pushes = []
    notify = lambda u, t, b, r, k: pushes.append((u, t, r, k))
    desk = PosFrontDesk(store, rest, notify=notify, pay_to=lambda *a: [])
    biz = store.create_business(OWNER, {"name": "Fresh Veg", "template": "general", "invoice_prefix": "FV",
                                        "state_code": "37"})["id"]
    store.set_member(biz, OWNER, "9400000202", "kitchen", accepts_orders=True)
    tomato = store.add_product(biz, OWNER, {"name": "Tomato 1kg", "unit": "pcs", "price_paise": 4000})["id"]
    order = desk.place(CUSTOMER, f"{QR_PREFIX}{biz}", {"items": [{"product_id": tomato, "qty": 2}],
                                                       "client_txn_id": "txn-pack-0001", "kind": "delivery",
                                                       "address": "4-12 Gandhi Road, Vuyyuru"})
    desk.confirm(biz, PACKER, order["id"])
    seen = []

    def reader(photos, items):
        seen.append((len(photos), items))
        return {"verdict": "issue", "seen_en": "One tomato looks soft.", "seen_te": "ఒక టమాటా మెత్తగా ఉంది."}

    pack = PosPackCheck(store, notify=notify, reader=reader, clock=lambda: T0)
    return desk, pack, store, biz, order, pushes, seen


def test_photo_reaches_the_customer_and_no_holds_the_order_until_a_new_photo(env):
    desk, pack, store, biz, order, pushes, seen = env
    with pytest.raises(PosError):
        pack.send(biz, STRANGER, order["id"], [_photo()])  # not the shop's person
    sent = pack.send(biz, PACKER, order["id"], [_photo()])["pack"]
    assert sent["verdict"] == "issue" and sent["seen_te"] == "ఒక టమాటా మెత్తగా ఉంది." and len(sent["photos"]) == 1
    assert seen == [(1, ["Tomato 1kg x 2"])]
    assert pushes[-1][0] == CUSTOMER and pushes[-1][2] == f"/order-desk/track/{order['id']}"
    with pytest.raises(PosError):
        pack.latest_for_customer(STRANGER, order["id"])  # only the customer of this order
    mine = pack.latest_for_customer(CUSTOMER, order["id"])["pack"]
    photo = pack.photo_for_customer(CUSTOMER, order["id"], mine["photos"][0])
    assert photo["mime"] == "image/jpeg" and base64.b64decode(photo["image_base64"])[:3] == b"\xff\xd8\xff"
    pushes.clear()
    assert pack.answer(CUSTOMER, order["id"], False, "change the soft one")["pack"]["answer"] == "no"
    assert {p[0] for p in pushes} == {OWNER}  # the shop is told at once
    with pytest.raises(PosError):
        pack.answer(CUSTOMER, order["id"], True)  # one answer per photo
    desk.advance(biz, PACKER, order["id"], "ready")
    desk.advance(biz, PACKER, order["id"], "packed")
    with pytest.raises(PosError) as held:
        desk.advance(biz, PACKER, order["id"], "out_for_delivery", assignee="Ravi")
    assert held.value.code == "pack_no"
    pack.send(biz, PACKER, order["id"], [_photo()])  # changed it: a new photo clears the hold
    with store._connect() as conn:
        assert not blocked(conn, order["id"])
    assert desk.advance(biz, PACKER, order["id"], "out_for_delivery", assignee="Ravi")["stage"] == "out_for_delivery"
    with pytest.raises(PosError):
        pack.send(biz, PACKER, order["id"], [_photo()])  # already left


def test_no_answer_never_blocks_and_the_check_text_is_clean(env):
    desk, pack, store, biz, order, pushes, seen = env
    pack.send(biz, PACKER, order["id"], [_photo()])
    desk.advance(biz, PACKER, order["id"], "ready")
    desk.advance(biz, PACKER, order["id"], "packed")
    assert desk.advance(biz, PACKER, order["id"], "out_for_delivery", assignee="Ravi")["stage"] == "out_for_delivery"
    assert clean_check({"verdict": "LOOKS_OK"})["verdict"] == "looks_ok"
    assert clean_check({"verdict": "bad", "seen_en": "this is a fraud shop"}) == {"verdict": "unclear", "seen_te": "",
                                                                                 "seen_en": ""}
    assert read_pack(None, [(b"x", "image/jpeg")], ["Tomato"])["verdict"] == "unclear"


def test_link_order_page_shows_the_photo_and_takes_the_answer_without_script():
    from app.services.shop_link_pages import _pack_block

    pack = {"photos": ["ppp_1"], "verdict": "issue", "seen_te": "ఒక టమాటా మెత్తగా ఉంది.", "answer": ""}
    html = _pack_block("fresh-veg", "tok123", pack)
    assert "/s/fresh-veg/o/tok123/pack/ppp_1" in html and 'action="/s/fresh-veg/o/tok123/pack"' in html
    assert "<script" not in html and "సమస్య" in html
    assert "కాదు అన్నారు" in _pack_block("fresh-veg", "tok123", {**pack, "answer": "no"})
    assert _pack_block("fresh-veg", "tok123", None) == ""


def test_routes_need_sign_in():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    assert client.post("/api/pos/businesses/b1/desk/orders/o1/pack-photo", json={"photos": ["x"]}).status_code == 401
    assert client.get("/api/pos/order-desk/mine/o1/pack").status_code == 401
    assert client.post("/api/pos/order-desk/mine/o1/pack/answer", json={"yes": True}).status_code == 401
