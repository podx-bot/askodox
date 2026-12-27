"""Owner 2026-12-27: the shop's place is taken by itself where the bills are made (docs/designs/shop-place-auto/ V2). A home,
or a customer's home, never reaches customers without a yes; "no" leaves nothing behind. Made-up places only."""
import dataclasses
import json
import sqlite3

import pytest

from app.api.routes.account_privacy import erase_account
from app.services import business_kit, shop_autosetup
from app.services.pos_attendance import PosAttendance
from app.services.pos_store import PosError, PosStore
from app.services.shop_follows import ShopFollows

OWNER, OTHER = "app-phone-9400000701", "app-phone-9400000702"
AT, NEAR, FAR = (16.36, 80.84), (16.36045, 80.84), (16.37, 80.85)  # NEAR is about 50 m away


@pytest.fixture
def env(tmp_path):
    store = PosStore(str(tmp_path / "s.db"))
    follows = ShopFollows(store.db_path)

    def make(sub="", template="general", **fields):
        shop = store.create_business(OWNER, {"name": "Test shop", "state_code": "37", "template": template})
        if sub or fields:
            follows.save_profile(shop["id"], OWNER, {"category": (business_kit.sub(sub) or {}).get("parent", ""), "subcategory": sub, **fields})
        return shop["id"]

    return store, follows, make


def _raw(store, shop):
    with sqlite3.connect(store.db_path) as conn:
        row = conn.execute("SELECT data FROM shop_profiles WHERE business_id = ?", (shop,)).fetchone()
    return json.loads(row[0]) if row else {}


def test_every_kind_named_is_real_and_none_is_in_both_lists():
    for key in (*business_kit.WALK_IN_SUBS, *business_kit.VISIT_SUBS):
        assert business_kit.sub(key), key
    assert not set(business_kit.WALK_IN_SUBS) & set(business_kit.VISIT_SUBS)
    # Often run from a home, or no shop at all: one yes first.
    for key in ("tailor", "ladies_tailor_maggam_work", "sarees", "pickles_podis", "mess_home_food", "cloud_kitchen", "beauty_parlour",
                "tuition", "cakes", "milk", "flowers", "tiffin", "meals", "clothes", "readymade", "salon"):
        assert business_kit.sub(key) and key not in business_kit.WALK_IN_SUBS, key


@pytest.mark.parametrize("sub, template, says", [
    ("chicken", "general", "save"), ("tailor", "general", "ask"),
    # Only the short setup's broad kind, never a pick of his own: "Clothes" may be sarees sold at home.
    ("", "meat_fish", "ask"), ("", "kirana", "ask"), ("", "salon", "ask"), ("", "clothing", "ask"), ("other:home sarees", "clothing", "ask"),
    ("", "restaurant", "ask"), ("", "general", "ask"), ("plumber", "general", ""), ("cab", "general", "")])
def test_who_is_shown_by_itself_who_is_asked_and_who_never(env, sub, template, says):
    store, follows, make = env
    shop = make(sub, template)
    assert follows.get(shop, OWNER)["take_place"] == says
    assert "take_place" not in follows.get(shop, OTHER) and "place_by" not in follows.get(shop, OTHER)
    out = follows.save_pin(shop, OWNER, *AT, "Near the temple", "work")
    assert out["taken"] is (says == "save") and out["has_pin"] is (says == "save")
    if says != "save":
        assert "lat" not in _raw(store, shop)


def test_taken_by_itself_its_words_stay_private_until_his_yes(env):
    store, follows, make = env
    shop = make("chicken")
    out = follows.save_pin(shop, OWNER, *AT, "Near the temple", "work")
    assert out["place_by"] == "work" and out["place_words"] == "Near the temple" and out["take_place"] == ""
    seen = follows.get(shop, OTHER)
    assert seen["address"] == "" and "temple" not in json.dumps(seen) and seen["has_pin"] is True
    yes = follows.save_pin(shop, OWNER, *AT, out["place_words"])
    assert yes["place_by"] == "" and yes["address"] == "Near the temple" and yes["taken"] is True


def test_never_over_a_place_or_an_address_he_gave(env):
    _, follows, make = env
    placed, written = make("chicken"), make("kirana", address="Main bazaar")
    follows.save_pin(placed, OWNER, *AT)
    assert follows.save_pin(placed, OWNER, *FAR, "", "work")["profile"]["fields"]["lat"] == "16.360000"
    assert follows.get(written, OWNER)["take_place"] == "ask"
    assert follows.save_pin(written, OWNER, *FAR, "", "work")["taken"] is False


def test_the_spot_of_his_other_shop_is_not_this_shops(env):
    _, follows, make = env
    first, second = make("chicken"), make("kirana")
    follows.save_pin(first, OWNER, *AT)
    assert follows.save_pin(second, OWNER, *NEAR, "", "work")["taken"] is False
    assert follows.save_pin(second, OWNER, *FAR, "", "work")["taken"] is True


@pytest.mark.parametrize("sub, more, says", [("chicken", "mutton", "save"), ("electrical", "electrician", "ask"), ("footwear", "tailor", "ask")])
def test_every_pick_of_a_mixed_shop_counts(env, sub, more, says):
    _, follows, make = env
    assert follows.get(make(sub, more=more), OWNER)["take_place"] == says


def test_no_leaves_nothing_and_is_never_taken_again_by_itself(env):
    store, follows, make = env
    shop = make("chicken")
    follows.save_pin(shop, OWNER, *AT, "Near the temple", "work")
    out = follows.remove_pin(shop, OWNER)
    assert out["has_pin"] is False and out["take_place"] == "" and out["place_words"] == "" and out["place_off"] is True
    assert "place_off" not in follows.get(shop, OTHER)
    assert "temple" not in json.dumps(_raw(store, shop)) and "16.36" not in json.dumps(_raw(store, shop))
    assert follows.save_pin(shop, OWNER, *AT, "", "work")["taken"] is False
    follows.save_profile(shop, OWNER, {"subcategory": "chicken", "hours": "9 to 9"})  # any later save: still no
    assert follows.get(shop, OWNER)["take_place"] == ""
    assert follows.save_pin(shop, OWNER, *FAR)["has_pin"] is True  # his own hand always may
    assert "place_off" not in _raw(store, shop)


def test_only_the_owner_writes_or_removes(env):
    _, follows, make = env
    shop = make("chicken")
    for call in (lambda: follows.save_pin(shop, OTHER, *AT, "", "work"), lambda: follows.remove_pin(shop, OTHER)):
        with pytest.raises(PosError) as error:
            call()
        assert error.value.status == 403


def test_a_save_from_a_page_that_never_showed_the_place_is_no_answer(env):
    store, follows, make = env
    shop = make("chicken")
    follows.save_pin(shop, OWNER, *AT, "Near the temple", "work")
    follows.save_profile(shop, OWNER, {"subcategory": "chicken", "offers": "10% off"})  # opened before the place was taken
    state = follows.get(shop, OWNER)
    assert state["has_pin"] is True and state["place_by"] == "work" and state["place_words"] == "Near the temple"
    follows.save_profile(shop, OWNER, {"subcategory": "chicken", "lat": "16.360000", "lng": "80.840000"})  # sent back unseen
    assert follows.get(shop, OWNER)["place_by"] == "work"
    follows.save_profile(shop, OWNER, {"subcategory": "chicken", "lat": "16.370000", "lng": "80.850000"})  # another place: his
    assert follows.get(shop, OWNER)["place_by"] == "" and "place_words" not in _raw(store, shop)
    follows.save_profile(shop, OWNER, {"subcategory": "chicken"})  # his own pin taken out of the page, as before
    state = follows.get(shop, OWNER)
    assert state["has_pin"] is False and state["take_place"] == "ask"  # his own place went: never back by itself


def test_attendance_never_measures_from_a_place_he_has_not_looked_at(env):
    store, follows, make = env
    att, shop = PosAttendance(store), make("chicken")
    follows.save_pin(shop, OWNER, *AT, "", "work")
    assert att.get_settings(shop, OWNER)["pin"] is None
    assert att.set_settings(shop, OWNER, {"grace_min": 20})["shop_pin"] is False
    follows.save_pin(shop, OWNER, *AT)
    assert att.set_settings(shop, OWNER, {"grace_min": 25})["pin"] == {"lat": 16.36, "lng": 80.84}
    follows.save_pin(shop, OWNER, *FAR)  # the shop moved: no old copy stays in the attendance settings
    assert att.get_settings(shop, OWNER)["pin"] == {"lat": 16.37, "lng": 80.85}
    follows.remove_pin(shop, OWNER)  # nobody works there but him: nothing is kept
    assert att.get_settings(shop, OWNER)["pin"] is None and "80.85" not in json.dumps(_raw(store, shop))
    att.set_settings(shop, OWNER, {"pin_lat": 16.36, "pin_lng": 80.84})
    assert att.set_settings(shop, OWNER, {"grace_min": 5})["pin"] == {"lat": 16.36, "lng": 80.84}


def test_off_the_public_map_the_staff_still_check_in_there(env):
    store, follows, make = env
    att, shop = PosAttendance(store), make("chicken")  # attendance settings never opened
    store.set_member(shop, OWNER, "9400000703", "cashier")
    follows.save_pin(shop, OWNER, *AT)
    follows.remove_pin(shop, OWNER)
    assert att.get_settings(shop, OWNER)["pin"] == {"lat": 16.36, "lng": 80.84}
    assert "16.36" not in json.dumps(follows.get(shop, OTHER)) and "16.36" not in json.dumps(follows.get(shop, OWNER))
    follows.save_profile(shop, OWNER, {"subcategory": "chicken", "hours": "9 to 9"})
    assert att.get_settings(shop, OWNER)["pin"] == {"lat": 16.36, "lng": 80.84}
    follows.save_pin(shop, OWNER, *FAR)  # the place he marks next wins at once: they stand there now
    assert att.get_settings(shop, OWNER)["pin"] == {"lat": 16.37, "lng": 80.85}
    follows.remove_pin(shop, OWNER)
    follows.save_pin(shop, OWNER, *AT, "", "work")
    assert follows.get(shop, OWNER)["has_pin"] is False
    erase_account(store.db_path, OWNER)
    assert "16.37" not in json.dumps(_raw(store, shop))
    # Found by the phone, maybe his home: never kept for anybody.
    other = make("mutton")
    store.set_member(other, OWNER, "9400000703", "cashier")
    follows.save_pin(other, OWNER, *FAR, "", "work")
    follows.remove_pin(other, OWNER)
    assert att.get_settings(other, OWNER)["pin"] is None


def test_a_place_he_said_no_to_is_asked_about_never_shown_by_itself(env):
    store, follows, make = env
    # "Is my shop here?" no, while making it by name.
    made = shop_autosetup.create(store, follows, OWNER, {"name": "Test chicken", "state_code": "37", "subcategory": "chicken", "not_here": True})["id"]
    assert follows.get(made, OWNER)["take_place"] == "ask"
    assert follows.save_pin(made, OWNER, *AT, "", "work")["taken"] is False
    plain = shop_autosetup.create(store, follows, OWNER, {"name": "Test fish", "state_code": "37", "subcategory": "fish"})["id"]
    assert follows.get(plain, OWNER)["take_place"] == "save"
    # His own pin taken away by a save of nothing (an older app has no other way).
    shop = make("chicken", lat="16.36", lng="80.84")
    follows.save_profile(shop, OWNER, {"subcategory": "chicken"})
    assert follows.get(shop, OWNER)["take_place"] == "ask"
    follows.save_pin(shop, OWNER, *AT)
    assert "place_ask" not in _raw(store, shop)


def test_a_deleted_account_leaves_no_place_on_the_map(env):
    store, follows, make = env
    shop = make("chicken", hours="9 to 9")
    follows.save_pin(shop, OWNER, *AT, "Near the temple", "work")
    PosAttendance(store).set_settings(shop, OWNER, {"pin_lat": 16.36, "pin_lng": 80.84})
    erase_account(store.db_path, OWNER)
    with sqlite3.connect(store.db_path) as conn:
        assert conn.execute("SELECT pin_lat, pin_lng FROM pos_att_settings").fetchall() == [(None, None)]
    assert "16.36" not in json.dumps(_raw(store, shop)) and "temple" not in json.dumps(_raw(store, shop))
    assert _raw(store, shop).get("hours") == "9 to 9"


def test_over_http(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, database_path=str(tmp_path / "http.db")))
    monkeypatch.setattr(container, "pos_store", None, raising=False)
    client = TestClient(app)
    head = {"Authorization": "Bearer " + issue_token(OWNER, container.settings.session_token_secret)}
    shop = client.post("/api/pos/businesses", json={"name": "Test chicken", "state_code": "37", "template": "meat_fish"}, headers=head).json()["id"]
    url = f"/api/shops/{shop}/pin"
    assert client.get(f"/api/shops/{shop}", headers=head).json()["take_place"] == "ask"  # he picked no kind yet
    picked = client.put(f"/api/shops/{shop}/profile", json={"category": "meat", "subcategory": "chicken"}, headers=head)
    assert picked.status_code == 200 and picked.json()["take_place"] == "save", picked.text
    out = client.put(url, json={"lat": 16.36, "lng": 80.84, "address": "Near the temple", "by": "work"}, headers=head).json()
    assert out["taken"] is True and out["place_by"] == "work"
    assert client.put(url, json={"lat": 16.36, "lng": 80.84, "by": "else"}, headers=head).status_code == 422
    assert client.delete(url).status_code == 401
    assert client.delete(url, headers=head).json()["has_pin"] is False
    # An app from before says nothing about who found it: his own hand.
    assert client.put(url, json={"lat": 16.36, "lng": 80.84, "address": "Main road"}, headers=head).json()["place_by"] == ""
