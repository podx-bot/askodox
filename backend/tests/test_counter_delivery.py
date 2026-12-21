"""Counter delivery made in one place (owner 2026-12-16): earlier customers fill the order, the map pin is where the
rider goes, the chosen person shows on the order, a parcel gets a token instead of a name."""
import json

import pytest

from app.services.pos_delivery_jobs import PosDeliveryJobs
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000801"
RAVI = "app-phone-9400000802"


class _Maps:
    enabled = True

    def geocode(self, q):
        raise AssertionError("the pin is known: the typed place is never looked up")

    def compute_route(self, points):
        self.points = points
        return {"distance_km": 2.1, "duration_minutes": 8}


@pytest.fixture()
def env(tmp_path):
    store = PosStore(str(tmp_path / "pos.db"))
    shop = store.create_business(OWNER, {"name": "Sai Tiffins", "state_code": "37"})["id"]
    store.set_member(shop, OWNER, "9400000802", "delivery", label="Ravi")
    item = store.add_product(shop, OWNER, {"name": "Idli", "unit": "plate", "price_paise": 4000, "rate_bp": 0,
                                           "category": "exempt", "price_includes_tax": True})["id"]
    with store._tx() as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS shop_profiles (business_id TEXT PRIMARY KEY, data TEXT, updated_at TEXT)")
        conn.execute("INSERT INTO shop_profiles (business_id, data, updated_at) VALUES (?, ?, '')",
                     (shop, json.dumps({"lat": 16.36, "lng": 80.84})))
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a, **k: None)
    maps = _Maps()
    jobs = PosDeliveryJobs(store, notify=lambda *a: None, maps=maps)
    return store, desk, jobs, shop, item, maps


def _order(desk, shop, item, txn, **extra):
    return desk.place(OWNER, None, {"items": [{"product_id": item, "qty": 2}], "client_txn_id": txn, **extra},
                      business_id=shop, source="counter")


def test_parcel_needs_no_name_and_gets_a_token(env):
    _, desk, _, shop, item, _ = env
    first = _order(desk, shop, item, "ctr-00000001", kind="takeaway")
    second = _order(desk, shop, item, "ctr-00000002", kind="takeaway")
    assert (first["token"], second["token"]) == (1, 2)
    assert first["notes"].startswith("Token 1.")


def test_delivered_once_then_one_tap_fills_the_next(env):
    store, desk, _, shop, item, _ = env
    _order(desk, shop, item, "ctr-00000003", kind="delivery", name="Latha", phone="9400000811",
           address="Main road", landmark="Temple", lat=16.37, lng=80.85)
    store.add_customer(shop, OWNER, {"name": "Kiran", "phone": "9400000822", "address": "Bus stand"})
    out = desk.receivers(shop, OWNER)
    latha = out["receivers"][0]
    assert (latha["phone"], latha["name"], latha["address"], latha["landmark"], latha["lat"]) == (
        "9400000811", "Latha", "Main road", "Temple", 16.37)
    assert latha["km"] and latha["km"] < 3 and out["shop_pin"] == {"lat": 16.36, "lng": 80.84}
    assert [r["name"] for r in desk.receivers(shop, OWNER, "94000008")["receivers"]] == ["Latha", "Kiran"]
    assert [r["name"] for r in desk.receivers(shop, OWNER, "940000082")["receivers"]] == ["Kiran"]
    with pytest.raises(PosError):
        desk.receivers(shop, "app-phone-9400000999")


def test_the_rider_goes_to_the_pin_and_the_order_shows_them(env):
    _, desk, jobs, shop, item, maps = env
    order = _order(desk, shop, item, "ctr-00000004", kind="delivery", name="Latha", phone="9400000811", lat=16.37, lng=80.85)
    jobs.set_status(RAVI, "free")
    job = jobs.create(shop, OWNER, {"to": "Latha", "ask": [RAVI], "collect_paise": 8000, "auto_first": True,
                                    "desk_order_id": order["id"]})
    assert (job["km"], job["minutes"], job["desk_order_id"]) == (2.1, 8, order["id"])
    assert maps.points[1] == {"latitude": 16.37, "longitude": 80.85}
    assert job["maps_url"].endswith("destination=16.370000,80.850000")
    jobs.answer(RAVI, job["id"], "now")
    assert desk.order(shop, OWNER, order["id"])["assignee"] == "Ravi"


def test_another_shops_order_is_never_used(env):
    store, desk, jobs, shop, item, _ = env
    order = _order(desk, shop, item, "ctr-00000005", kind="delivery", phone="9400000811", lat=16.37, lng=80.85)
    other = store.create_business(OWNER, {"name": "Second", "state_code": "37"})["id"]
    store.set_member(other, OWNER, "9400000802", "delivery", label="Ravi")
    job = jobs.create(other, OWNER, {"to": "Latha", "ask": [RAVI], "desk_order_id": order["id"]})
    assert job["km"] is None and job["desk_order_id"] == ""
