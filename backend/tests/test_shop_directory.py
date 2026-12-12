"""Marketplace wave 2 B3 (owner 2026-12-11): the shops directory -- every ASKODOX shop by kind (Business Kit
category / sub-category) and area, nearest first, with distance, open now and the stars buyers gave."""

import json
from datetime import datetime, timezone

from app.services import business_kit
from app.services.pos_store import PosStore
from app.services.shop_directory import ShopDirectory
from app.services.shop_follows import ShopFollows

OWNER = "app-phone-9400000951"
T0 = datetime(2026, 12, 11, 4, 30, tzinfo=timezone.utc)
HOME = (17.3850, 78.4867)


def _shop(store, name, template, lat, sub="", category=""):
    biz = store.create_business(OWNER, {"name": name, "state_code": "36", "template": template})["id"]
    ShopFollows(store.db_path)
    with store._tx() as conn:
        conn.execute("INSERT OR REPLACE INTO shop_profiles (business_id, data, updated_at) VALUES (?, ?, ?)",
                     (biz, json.dumps({"lat": str(lat), "lng": str(HOME[1]), "subcategory": sub,
                                       "category": category, "address": f"{name} street"}), T0.isoformat()))
    return biz


def test_directory_by_kind_distance_open_and_stars(tmp_path):
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: T0)
    pharmacy = _shop(store, "Sai Medicals", "pharmacy", HOME[0] + 0.02)
    lodge = _shop(store, "Green Lodge", "general", HOME[0] + 0.01, sub="hotel_lodge", category="travel")
    far = _shop(store, "Far Lodge", "general", HOME[0] + 0.3, sub="hotel_lodge")  # ~33 km
    shut = _shop(store, "Shut Shop", "kirana", HOME[0] + 0.005)
    store.set_status(shut, OWNER, "closed")
    paused = _shop(store, "Tea Point", "restaurant", HOME[0] + 0.003)
    store.set_status(paused, OWNER, "paused")
    d = ShopDirectory(store)
    near = d.find(lat=HOME[0], lng=HOME[1], km=10)
    assert [s["id"] for s in near["shops"]] == [paused, lodge, pharmacy]  # closed and far shops are left out
    assert near["shops"][0]["open_now"] is False and near["shops"][1]["distance_km"] == 1.1
    assert near["shops"][1]["rating"] is None and near["shops"][1]["ratings"] == 0
    assert "owner" not in near["shops"][0]
    lodges = d.find(kind="hotel_lodge", lat=HOME[0], lng=HOME[1], km=50)
    assert [s["id"] for s in lodges["shops"]] == [lodge, far]
    assert [s["id"] for s in d.find(kind="medical_shop", lat=HOME[0], lng=HOME[1])["shops"]] == [pharmacy]
    assert [s["id"] for s in d.find(q="sai")["shops"]] == [pharmacy]
    assert all(s["open_now"] for s in d.find(open_now=True)["shops"])
    assert {k["key"] for k in d.kinds()} == {c["key"] for c in business_kit.categories()}


def test_lodges_and_day_rentals_book_by_day():
    assert business_kit.shop_kit("", "hotel_lodge")["book_mode"] == "day"
    assert business_kit.shop_kit("", "resort_homestay")["book_mode"] == "day"
    assert business_kit.shop_kit("", "salon")["book_mode"] == "slot"
    assert business_kit.shop_kit("", "")["book_mode"] == "slot"
