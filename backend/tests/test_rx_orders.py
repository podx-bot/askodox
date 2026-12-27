"""Marketplace wave 2 B1 (owner 2026-12-11): a prescription photo goes privately to the nearest (at most 3) open
pharmacies; the pharmacist checks it and replies with items + prices or "not available"; the buyer says yes / no /
stop on one reply and it becomes a normal desk order there; Schedule H/X means pickup in person with the original;
the AI only reads names for the pharmacist; photos go after 30 days and with the account."""

import base64
import io
import json
import sqlite3
from datetime import datetime, timedelta, timezone

import pytest
from PIL import Image

from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore
from app.services.rx_orders import PHARMACIST_LINE, RxOrders
from app.services.shop_follows import ShopFollows

OWNERS = ["app-phone-9400000801", "app-phone-9400000802", "app-phone-9400000803", "app-phone-9400000804"]
BUYER = "app-phone-9400000811"
OTHER = "app-phone-9400000812"
T0 = datetime(2026, 12, 11, 4, 30, tzinfo=timezone.utc)
HOME = (17.3850, 78.4867)


def _photo() -> str:
    out = io.BytesIO()
    Image.new("RGB", (64, 48), (250, 250, 240)).save(out, "PNG")
    return base64.b64encode(out.getvalue()).decode()


class FakeEyes:
    anthropic_api_key = "x"

    def __init__(self):
        self.prompts = []

    def _analyze_claude_many(self, prompt, photos):
        self.prompts.append(prompt)
        return {"names": ["Paracetamol 650", "Call 9848022334 now", "http://x.example", "Azithromycin 500"]}


def _profile(store, biz, lat, lng, **extra):
    ShopFollows(store.db_path)
    with store._tx() as conn:
        conn.execute("INSERT OR REPLACE INTO shop_profiles (business_id, data, updated_at) VALUES (?, ?, ?)",
                     (biz, json.dumps({"lat": str(lat), "lng": str(lng), **extra}), T0.isoformat()))


@pytest.fixture()
def env(tmp_path):
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    pushes = []
    notify = lambda u, t, b, r, k: pushes.append((u, t, b, r, k))  # noqa: E731
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a, **k: None)
    shops = []
    for i, owner in enumerate(OWNERS):
        template = "pharmacy" if i < 3 else "general"
        biz = store.create_business(owner, {"name": f"Shop {i}", "state_code": "36", "template": template})["id"]
        _profile(store, biz, HOME[0] + 0.01 * (i + 1), HOME[1])
        shops.append(biz)
    # a fifth pharmacy far away (about 110 km) and one general shop whose kit says "medical shop"
    far = store.create_business("app-phone-9400000805", {"name": "Far Pharma", "state_code": "36",
                                                           "template": "pharmacy"})["id"]
    _profile(store, far, HOME[0] + 1.0, HOME[1])
    eyes = FakeEyes()
    rx = RxOrders(store, place=desk.place, notify=notify, clock=lambda: now[0], image_service=eyes)
    return store, rx, desk, shops, far, pushes, now, eyes


def _ask(rx, **extra):
    return rx.ask(BUYER, {"photos": [_photo()], "lat": HOME[0], "lng": HOME[1], "area": "Abids",
                          "client_txn_id": "rx-t1", **extra})


def test_ask_goes_to_the_three_nearest_open_pharmacies_only(env):
    store, rx, desk, shops, far, pushes, now, eyes = env
    out = _ask(rx)
    assert out["status"] == "open" and out["pharmacist_line"] == PHARMACIST_LINE
    assert [r["business_id"] for r in out["replies"]] == shops[:3]  # nearest first, never the general shop / far one
    assert {p[0] for p in pushes} == set(OWNERS[:3]) and all(p[3].endswith("/rx") for p in pushes)
    assert _ask(rx)["id"] == out["id"]  # a double tap makes one ask
    assert "ఫార్మసిస్ట్" in out["reply"]


def test_a_shop_is_told_about_how_far_never_the_exact_distance(env):
    """The exact distance, asked for from a few places, would give the person's home away."""
    away = [r["distance_km"] for r in _ask(env[1])["replies"]]
    assert away and all(d == int(d) and d >= 1 for d in away)


def test_a_shop_the_owner_marked_as_medical_shop_counts_and_closed_shops_do_not(env):
    store, rx, desk, shops, far, pushes, now, eyes = env
    _profile(store, shops[3], HOME[0] + 0.001, HOME[1], subcategory="medical_shop")
    store.set_status(shops[0], OWNERS[0], "paused")
    out = _ask(rx)
    assert [r["business_id"] for r in out["replies"]] == [shops[3], shops[1], shops[2]]


def test_ai_reads_names_for_the_pharmacist_only_and_never_doses(env):
    store, rx, desk, shops, far, pushes, now, eyes = env
    out = _ask(rx)
    assert "Do not" in eyes.prompts[0] and "doses" in eyes.prompts[0]
    assert "ai_names" not in json.dumps(out)  # the buyer never gets an AI medicine list
    shop_view = rx.shop_list(shops[0], OWNERS[0])["requests"][0]
    assert shop_view["ai_names"] == ["Paracetamol 650", "Azithromycin 500"]  # no numbers / links slip in
    assert "check" in shop_view["ai_note"].lower()


def test_pharmacist_must_check_then_buyer_yes_makes_a_desk_order(env):
    store, rx, desk, shops, far, pushes, now, eyes = env
    rid = _ask(rx)["id"]
    dolo = store.add_product(shops[0], OWNERS[0], {"name": "Dolo 650 strip", "price_paise": 3200})["id"]
    with pytest.raises(PosError) as e:
        rx.reply(shops[0], OWNERS[0], rid, {"items": [{"product_id": dolo, "qty": 2}]})
    assert e.value.code == "checked"
    with pytest.raises(PosError):  # a stranger cannot reply for the shop
        rx.reply(shops[0], OTHER, rid, {"checked": True, "items": [{"product_id": dolo, "qty": 2}]})
    reply = rx.reply(shops[0], OWNERS[0], rid, {"checked": True, "items": [
        {"product_id": dolo, "qty": 2}, {"name": "Azithral 500", "qty": 1, "price_paise": 11800}]})
    assert reply["total_paise"] == 2 * 3200 + 11800
    assert pushes[-1][0] == BUYER
    rx.reply(shops[1], OWNERS[1], rid, {"available": False})
    view = rx.view(BUYER, rid)
    first = view["replies"][0]
    assert first["status"] == "replied" and first["choices"] == ["yes", "no", "stop"]
    assert first["checked_by_pharmacist"] is True and "అవును / సరిచెయ్యి / కాదు" in first["question"]
    assert view["replies"][1]["status"] == "not_available"
    assert rx.answer(BUYER, rid, shops[0], "stop")["status"] == "open"  # stop changes nothing
    picked = rx.answer(BUYER, rid, shops[0], "yes")
    assert picked["status"] == "picked" and picked["order"]["id"]
    with store._connect() as conn:
        order = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (picked["order"]["id"],)).fetchone()
        assert order["business_id"] == shops[0] and order["customer_user"] == BUYER and order["kind"] == "takeaway"
        assert {i["name"] for i in json.loads(order["items_json"])} == {"Dolo 650 strip", "Azithral 500"}
    assert [r["status"] for r in rx.view(BUYER, rid)["replies"]] == ["picked", "not_available", "closed"]
    with pytest.raises(PosError):  # closed now
        rx.reply(shops[2], OWNERS[2], rid, {"checked": True, "items": [{"name": "X", "price_paise": 100}]})


def test_schedule_h_means_pickup_with_the_original(env):
    store, rx, desk, shops, far, pushes, now, eyes = env
    rid = _ask(rx)["id"]
    rx.reply(shops[1], OWNERS[1], rid, {"checked": True, "schedule_hx": True,
                                         "items": [{"name": "Alprax 0.25", "qty": 1, "price_paise": 4500}]})
    reply = rx.view(BUYER, rid)["replies"][1]
    assert reply["schedule_hx"] and "original" in reply["hx_line"]
    out = rx.answer(BUYER, rid, shops[1], "yes", {"kind": "delivery", "address": "4-12 Gandhi Road",
                                                   "phone": "9400000811"})
    with store._connect() as conn:
        order = conn.execute("SELECT kind, notes FROM pos_desk_orders WHERE id = ?", (out["order"]["id"],)).fetchone()
    assert order["kind"] == "takeaway" and "original prescription" in order["notes"]


def test_buyer_no_and_photo_privacy(env):
    store, rx, desk, shops, far, pushes, now, eyes = env
    out = _ask(rx)
    rid, photo = out["id"], out["photos"][0]
    assert rx.photo(photo, user=BUYER)[1] == "image/jpeg"
    assert rx.photo(photo, business_id=shops[0], staff_user=OWNERS[0])
    for kwargs in ({"user": OTHER}, {"business_id": shops[3], "staff_user": OWNERS[3]}):
        with pytest.raises(PosError):
            rx.photo(photo, **kwargs)
    rx.reply(shops[0], OWNERS[0], rid, {"checked": True, "items": [{"name": "ORS", "qty": 2, "price_paise": 2000}]})
    assert rx.answer(BUYER, rid, shops[0], "no")["replies"][0]["status"] == "declined"
    with pytest.raises(PosError):
        rx.answer(BUYER, rid, shops[1], "yes")  # that shop has not replied yet


def test_open_asks_expire_and_photos_go_after_30_days_and_with_the_account(env):
    store, rx, desk, shops, far, pushes, now, eyes = env
    rid = _ask(rx)["id"]
    now[0] = T0 + timedelta(hours=49)
    rx.prune()
    assert rx.view(BUYER, rid)["status"] == "expired" and rx.view(BUYER, rid)["photos"]
    now[0] = T0 + timedelta(days=31)
    assert rx.prune() == 1
    assert rx.view(BUYER, rid)["photos"] == []
    rx.ask(BUYER, {"photos": [_photo()], "lat": HOME[0], "lng": HOME[1], "client_txn_id": "rx-t2"})
    from app.api.routes.account_privacy import erase_account

    erase_account(store.db_path, BUYER)
    with sqlite3.connect(store.db_path) as conn:
        assert conn.execute("SELECT COUNT(*) FROM rx_requests").fetchone()[0] == 0
        assert conn.execute("SELECT COUNT(*) FROM rx_photos").fetchone()[0] == 0
        assert conn.execute("SELECT COUNT(*) FROM rx_targets").fetchone()[0] == 0


def test_no_pharmacy_nearby_and_limits(env):
    store, rx, desk, shops, far, pushes, now, eyes = env
    with pytest.raises(PosError) as e:
        rx.ask(BUYER, {"photos": [_photo()], "lat": 12.97, "lng": 77.59})
    assert e.value.code == "no_pharmacy"
    with pytest.raises(PosError):
        rx.ask(BUYER, {"photos": [], "lat": HOME[0], "lng": HOME[1]})
    with pytest.raises(PosError):  # a chosen shop must be a pharmacy
        rx.ask(BUYER, {"photos": [_photo()], "business_ids": [shops[3]]})
    chosen = rx.ask(BUYER, {"photos": [_photo()], "business_ids": [far]})
    assert [r["business_id"] for r in chosen["replies"]] == [far]
    near = rx.pharmacies(*HOME)
    assert [p["id"] for p in near] == shops[:3]


def test_the_home_pin_goes_with_the_yes_and_no_pin_stays_no_pin(env):
    from app.api.routes.marketplace_people import RxAnswerIn

    store, rx, desk, shops, far, pushes, now, eyes = env

    def order(txn, **place):
        rid = _ask(rx, client_txn_id=txn)["id"]
        rx.reply(shops[0], OWNERS[0], rid, {"checked": True, "items": [{"name": "Dolo", "qty": 1, "price_paise": 3200}]})
        body = RxAnswerIn(business_id=shops[0], answer="yes", kind="delivery", address="4-12, Temple Street", phone="9400000811",
                          **place).model_dump()
        oid = rx.answer(BUYER, rid, shops[0], "yes", body)["order"]["id"]
        with store._connect() as conn:
            return tuple(conn.execute("SELECT lat, lng FROM pos_desk_orders WHERE id = ?", (oid,)).fetchone())

    assert order("pin1", lat=HOME[0], lng=HOME[1]) == HOME
    assert order("pin2") == (None, None)  # this used to be 0,0: a pin in the sea
    assert order("pin3", lat=0, lng=0) == (None, None)
