"""Owner 2026-12-27: the map wherever a place is needed. A home's exact point is only for the one who must come there: a
person who is only asked never gets it; the one who goes is sent to the shop first and to the home after that; the customer
sees their own order on the map, never a guess of their home."""
import dataclasses
import sqlite3
from contextlib import closing
from datetime import timedelta
from urllib.parse import parse_qs, urlparse

import pytest

from app.api.routes.account_privacy import erase_account
from app.services import fast_order
from app.services.pos_delivery_jobs import erase_in, hide_point, spot
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_returns import PosReturns
from app.services.trip_live import TripLive
from tests.test_counter_delivery import OWNER, RAVI, _order, env  # noqa: F401  (the same small shop)

SITA = "app-phone-9400000803"
HOME, SHOP = (16.37, 80.85), (16.36, 80.84)


def _goes_to(view):
    return parse_qs(urlparse(view.get("way_url") or view["maps_url"]).query).get("destination", [""])[0]


def _delivery(env, txn, **extra):
    store, desk, jobs, shop, item, _ = env
    order = _order(desk, shop, item, txn, kind="delivery", phone="9400000811", **extra)
    return order, jobs.create(shop, OWNER, {"to": order["address"] or "Latha", "ask": [RAVI], "auto_first": True,
                                            "desk_order_id": order["id"]})


def test_half_a_point_a_wild_one_and_zero_zero_are_no_pin():
    assert spot(16.37, 80.85) == HOME and spot("16.37", "80.85") == HOME
    for bad in ((0, 0), (0.0, 0.0), (16.37, None), (None, None), (91, 80), (16, 181), ("x", 1), (float("nan"), 1)):
        assert spot(*bad) is None and PosFrontDesk._pin(*bad) == (None, None)


def test_an_order_saved_at_zero_zero_has_no_pin_anywhere(env):
    store, desk, jobs, shop, item, _ = env
    order = _order(desk, shop, item, "map-zero-0001", kind="delivery", phone="9400000811", address="Main road", lat=0, lng=0)
    assert order["lat"] is None and order["lng"] is None
    with store._tx() as conn:  # the ones already in the book
        conn.execute("UPDATE pos_desk_orders SET lat = 0, lng = 0 WHERE id = ?", (order["id"],))
    seen = desk.order(shop, OWNER, order["id"])
    assert seen["lat"] is None and "0.000000" not in seen["maps_url"]
    assert desk.receivers(shop, OWNER)["receivers"][0]["lat"] is None
    job = jobs.create(shop, OWNER, {"to": "Main road", "ask": [RAVI], "desk_order_id": order["id"]})
    assert _goes_to(job) == "Main road" and job["km"] is None


def test_who_is_only_asked_never_sees_the_home(env):
    store, _, jobs, shop, _, _ = env
    store.set_member(shop, OWNER, "9400000803", "delivery", label="Sita")
    order, job = _delivery(env, "map-ask-0001", address="Main road", lat=HOME[0], lng=HOME[1])
    offer = jobs.mine(RAVI)["offers"][0]
    assert offer["to"] == "Main road" and offer["km"] == 2.1 and offer["shop"] == "Sai Tiffins"  # enough to decide
    assert offer["maps_url"] == "" and "point" not in offer and "way_url" not in offer and "16.37" not in str(offer)
    assert jobs.answer(RAVI, job["id"], "10")["maps_url"] == ""
    for person in (RAVI, SITA):  # the shop's own list, read by its delivery people
        assert all(j["maps_url"] == "" and "point" not in j and "way_url" not in j for j in jobs.jobs(shop, person)["jobs"])
    assert _goes_to(jobs.job(shop, OWNER, job["id"])) == "16.370000,80.850000"


def test_the_shop_first_then_the_home_and_nothing_after(env):
    _, _, jobs, shop, _, _ = env
    order, job = _delivery(env, "map-go-0001", address="Main road", lat=HOME[0], lng=HOME[1])
    given = jobs.answer(RAVI, job["id"], "now")
    assert given["status"] == "given" and _goes_to(given) == "16.360000,80.840000" and given["way_to"] == "shop"
    # An app from before reads maps_url under a plain "Directions": it still leads to the customer.
    assert "16.370000" in given["maps_url"]
    assert given["point"] == {"lat": 16.36, "lng": 80.84, "exact": True}
    assert _goes_to(jobs.of_order(shop, OWNER, order["id"])) == "16.370000,80.850000"  # the shop still sees the home
    picked = jobs.step(RAVI, job["id"], "picked")
    assert _goes_to(picked) == "16.370000,80.850000" and picked["point"] == {"lat": 16.37, "lng": 80.85, "exact": True}
    assert picked["way_to"] == "customer"
    assert jobs.mine(RAVI)["running"][0]["point"]["exact"] is True
    done = jobs.step(RAVI, job["id"], "done", "cash")
    assert done["maps_url"] == "" and "point" not in done and "way_to" not in done


def test_words_are_written_whole_in_the_link_and_a_guess_is_said_to_be_one(env):
    store, _, jobs, shop, _, _ = env
    jobs.trips = TripLive(store.db_path)
    jobs.trips.agree(RAVI)
    jobs.maps.geocode = lambda q: {"latitude": 16.40, "longitude": 80.84}
    words = "గాంధీ రోడ్, H&B stores #4 + 2"
    _, job = _delivery(env, "map-words-0001", address=words)
    assert _goes_to(jobs.job(shop, OWNER, job["id"])) == words
    assert " " not in job["maps_url"]
    assert jobs.answer(RAVI, job["id"], "now")["point"]["exact"] is True  # the shop is marked
    picked = jobs.step(RAVI, job["id"], "picked")
    assert _goes_to(picked) == words and picked["point"] == {"lat": 16.40, "lng": 80.84, "exact": False}


def test_a_shop_without_a_pin_is_found_by_its_name_and_address(env):
    store, _, jobs, shop, _, _ = env
    with store._tx() as conn:
        conn.execute("DELETE FROM shop_profiles")
        conn.execute("UPDATE pos_businesses SET address = 'Main bazaar, Vuyyuru' WHERE id = ?", (shop,))
    _, job = _delivery(env, "map-nopin-0001", address="Main road", lat=HOME[0], lng=HOME[1])
    given = jobs.answer(RAVI, job["id"], "now")
    assert _goes_to(given) == "Sai Tiffins, Main bazaar, Vuyyuru" and "point" not in given


def test_the_way_back_to_a_shop_without_a_pin_has_its_address_too(env):
    store, _, jobs, shop, _, _ = env
    with store._tx() as conn:
        conn.execute("DELETE FROM shop_profiles")
        conn.execute("UPDATE pos_businesses SET address = 'Main bazaar, Vuyyuru' WHERE id = ?", (shop,))
    job = jobs.create(shop, OWNER, {"from": "2-41 Main road", "to": "Sai Tiffins", "ask": [RAVI], "auto_first": True})
    given = jobs.answer(RAVI, job["id"], "now")
    assert _goes_to(given) == "2-41 Main road" and given["way_to"] == "place"
    back = jobs.step(RAVI, job["id"], "picked")
    assert _goes_to(back) == "Sai Tiffins, Main bazaar, Vuyyuru" and back["way_to"] == "shop"


def test_a_place_written_as_numbers_is_read_only_by_who_comes_there(env):
    """An app already on the phones writes "16.36012, 80.84034" as the address when the map knows no name."""
    store, desk, jobs, shop, _, _ = env
    store.set_member(shop, OWNER, "9400000803", "delivery", label="Sita")
    told = []
    jobs.notify = lambda user, *words: told.append((user, " ".join(map(str, words))))
    place = "16.37012, 80.85034, near Temple"
    order, job = _delivery(env, "map-numbers-0001", address=place)
    asks = [w for u, w in told if u == RAVI]
    assert len(asks) == 1 and "near Temple" in asks[0] and "16.37" not in asks[0]
    assert job["to"] == place and jobs.jobs(shop, OWNER)["jobs"][0]["to"] == place  # the shop's own order
    offer = jobs.mine(RAVI)["offers"][0]
    assert "near Temple" in offer["to"] and "16.37" not in str(offer) and "80.85" not in str(offer)
    jobs.ask_again(shop, OWNER, job["id"], [RAVI, SITA])
    given = jobs.answer(RAVI, job["id"], "now")
    assert given["to"] == place  # they must find it
    for view in (jobs.jobs(shop, SITA)["jobs"][0], jobs.live(shop, SITA)["deliveries"][0]):
        assert "16.37" not in str(view) and "near Temple" in str(view)
    jobs.step(RAVI, job["id"], "picked")
    assert "16.37" not in str(jobs.step(RAVI, job["id"], "done", "cash"))
    assert all("16.37" not in words for _, words in told)


def test_only_the_numbers_of_a_point_are_hidden():
    for words in ("4-12 Main road, Temple", "98480 22338", "Plot 12.5, 3rd line", "2.500 kg rice", ""):
        assert hide_point(words) == words
    for words in ("16.37012, 80.85034", "16.37012,80.85034 · ±12 m", "Temple, 16.370123, 80.8"):  # the last one was cut
        assert "16.37" not in hide_point(words)


def test_a_deleted_customers_home_leaves_the_pickup_job_too(env):
    store, _, jobs, shop, _, _ = env
    jobs.trips = TripLive(store.db_path)
    jobs.trips.agree(RAVI)
    PosReturns(store, deliveries=jobs)  # its table
    latha, other = "app-phone-9400000811", "app-phone-9400000822"

    def fetch(who, step=""):
        job = jobs.create(shop, OWNER, {"from": "2-41 Main road", "to": "Sai Tiffins", "ask": [RAVI], "auto_first": True,
                                        "from_lat": HOME[0], "from_lng": HOME[1]})
        for state in {"": (), "given": ("now",), "picked": ("now", "picked")}[step]:
            (jobs.answer if state == "now" else jobs.step)(RAVI, job["id"], state)
        with store._tx() as conn:
            conn.execute("INSERT INTO pos_returns (id, business_id, customer_user, invoice_id, lines, reason, status, job_id, created_at,"
                         " updated_at) VALUES (?,?,?,?,'[]','quality','pickup',?,'','')", (job["id"], shop, who, job["id"], job["id"]))
        return job["id"]

    asked, given, picked, stays = fetch(latha), fetch(latha, "given"), fetch(latha, "picked"), fetch(other, "given")
    erase_account(store.db_path, latha)
    with closing(sqlite3.connect(store.db_path)) as conn:
        for jid, status in ((asked, "cancelled"), (given, "cancelled"), (picked, "picked")):
            assert conn.execute("SELECT status, from_text, from_lat, from_lng FROM pos_dlv_jobs WHERE id = ?", (jid,)).fetchone() == (
                status, "", None, None)
            assert jobs.trips.targets(jobs.trip_key(jid))["pickup"] is None
        assert conn.execute("SELECT from_text, from_lat FROM pos_dlv_jobs WHERE id = ?", (stays,)).fetchone() == ("2-41 Main road", 16.37)
    told = []
    jobs.notify = lambda *a: told.append(a)
    jobs._apply_dispatch(shop, asked, {"new": [{"id": RAVI}], "nobody": True})  # its asking round was still going on
    mine = jobs.mine(RAVI)
    assert told == [] and mine["offers"] == [] and [j["id"] for j in mine["running"]] == [picked, stays]
    assert _goes_to(mine["running"][0]) == "16.360000,80.840000"  # still brought to the shop


def test_deleting_with_no_returns_book_is_nothing(tmp_path):
    with closing(sqlite3.connect(tmp_path / "new.db")) as conn:
        erase_in(conn, "app-phone-9400000811")


def test_a_return_is_fetched_from_the_home_and_brought_to_the_shop(env):
    store, _, jobs, shop, _, maps = env
    jobs.trips = TripLive(store.db_path)
    jobs.trips.agree(RAVI)
    job = jobs.create(shop, OWNER, {"from": "2-41 Main road", "to": "Sai Tiffins", "ask": [RAVI], "auto_first": True,
                                    "from_lat": HOME[0], "from_lng": HOME[1]})
    assert job["km"] == 2.1 and maps.points == [{"latitude": 16.37, "longitude": 80.85}, {"latitude": 16.36, "longitude": 80.84}]
    assert "16.37" not in str(jobs.mine(RAVI)["offers"])
    given = jobs.answer(RAVI, job["id"], "now")
    assert _goes_to(given) == "16.370000,80.850000"
    assert jobs.trips.targets(jobs.trip_key(job["id"])) == {"pickup": HOME, "drop": SHOP}
    assert _goes_to(jobs.step(RAVI, job["id"], "picked")) == "16.360000,80.840000"


def test_half_a_point_on_a_job_is_ignored_and_another_start_is_never_the_shops_pin(env):
    _, _, jobs, shop, _, _ = env
    job = jobs.create(shop, OWNER, {"from": "Uyyuru", "to": "Param", "ask": [RAVI], "auto_first": True, "from_lat": 16.4,
                                    "to_lat": 0, "to_lng": 0})
    assert job["km"] is None and _goes_to(job) == "Param"
    given = jobs.answer(RAVI, job["id"], "now")
    assert _goes_to(given) == "Uyyuru" and "point" not in given
    marked = jobs.create(shop, OWNER, {"from": "Uyyuru", "to": "Param", "ask": [RAVI], "from_lat": 16.4, "from_lng": 80.8,
                                       "to_lat": 16.5, "to_lng": 80.9})
    assert marked["km"] == 2.1 and _goes_to(marked) == "16.500000,80.900000"


def test_a_place_shown_on_the_map_sets_the_way_and_new_words_drop_it(env):
    _, desk, jobs, shop, _, maps = env
    order, job = _delivery(env, "map-say-0001", address="Main road", lat=HOME[0], lng=HOME[1])
    oid = order["id"]
    said = fast_order.say_place(desk, jobs, shop, OWNER, oid, "Bus stand daggara")
    now = desk.order(shop, OWNER, oid)
    assert said["place_marked"] is False and now["lat"] is None and now["address"] == "Bus stand daggara"
    after = jobs.of_order(shop, OWNER, oid)
    assert after["km"] is None and _goes_to(after) == "Bus stand daggara"  # 2.1 km was the way to the old place
    shown = fast_order.say_place(desk, jobs, shop, OWNER, oid, "", lat=16.38, lng=80.86)
    assert shown["place"] == "Bus stand daggara" and shown["place_marked"] is True
    after = jobs.of_order(shop, OWNER, oid)
    assert after["km"] == 2.1 and _goes_to(after) == "16.380000,80.860000" and maps.points[1]["latitude"] == 16.38
    both = fast_order.say_place(desk, jobs, shop, OWNER, oid, "Temple street", lat=16.39, lng=80.87)
    assert both["place"] == "Temple street" and desk.order(shop, OWNER, oid)["lat"] == 16.39
    for nothing in ({}, {"lat": 0, "lng": 0}, {"lat": 16.39}):
        with pytest.raises(Exception):
            fast_order.say_place(desk, jobs, shop, OWNER, oid, "", **nothing)
    with pytest.raises(Exception):  # the shop has the place: the customer's link does not change it
        desk.set_place(oid, 16.0, 80.0, "")


def test_only_the_number_was_said_so_the_place_stays(env):
    _, desk, jobs, shop, _, _ = env
    order, _ = _delivery(env, "map-num-0001", address="Main road", lat=HOME[0], lng=HOME[1])
    fast_order.say_place(desk, jobs, shop, OWNER, order["id"], "", "98480 22338")
    now = desk.order(shop, OWNER, order["id"])
    assert now["lat"] == 16.37 and now["customer_phone"] == "9848022338"
    assert jobs.of_order(shop, OWNER, order["id"])["km"] == 2.1


def test_the_counter_card_says_when_the_place_is_only_a_guess(env):
    store, desk, jobs, shop, _, _ = env
    store.set_member(shop, OWNER, "9400000803", "delivery", label="Sita")
    jobs.trips = TripLive(store.db_path)
    jobs.trips.agree(RAVI)
    jobs.maps.geocode = lambda q: {"latitude": 16.40, "longitude": 80.84}
    assert jobs.live(shop, OWNER)["shop_pin"] == {"lat": 16.36, "lng": 80.84}  # where the counter's map opens
    order, job = _delivery(env, "map-guess-0001", address="Bus stand")
    jobs.answer(RAVI, job["id"], "now")

    def row(user=OWNER):
        return next(r for r in jobs.live(shop, user)["deliveries"] if r["order_id"] == order["id"])

    assert row()["drop"] == {"lat": 16.40, "lng": 80.84} and row()["drop_guess"] is True
    fast_order.say_place(desk, jobs, shop, OWNER, order["id"], "", lat=HOME[0], lng=HOME[1])
    assert row()["drop"] == {"lat": 16.37, "lng": 80.85} and "drop_guess" not in row()
    assert "drop" in row(RAVI) and "drop" not in row(SITA) and "customer_phone" not in row(SITA)


def _customer_map(jobs, desk, shop, oid):
    order = desk.order(shop, OWNER, oid)
    return jobs.for_customer(order)


def test_the_customer_sees_the_person_only_while_they_bring_it(env):
    store, desk, jobs, shop, _, _ = env
    jobs.trips = TripLive(store.db_path)
    jobs.trips.agree(RAVI)
    order, job = _delivery(env, "map-live-0001", address="Main road", lat=HOME[0], lng=HOME[1])
    oid, key = order["id"], jobs.trip_key(job["id"])
    assert _customer_map(jobs, desk, shop, oid) is None  # nobody yet
    jobs.answer(RAVI, job["id"], "now")
    jobs.trips.record(key, RAVI, 16.365, 80.84, on_trip=True, heading_to="pickup")
    seen = _customer_map(jobs, desk, shop, oid)
    assert seen["state"] == "given" and seen["shop"] == {"lat": 16.36, "lng": 80.84} and seen["drop"] == {"lat": 16.37, "lng": 80.85}
    assert seen["rider_at"] == {"lat": 16.365, "lng": 80.84} and "minutes" not in seen  # they go to the shop now
    fast_order.rider_step(desk, jobs.step(RAVI, job["id"], "picked"), "picked")
    assert _customer_map(jobs, desk, shop, oid)["minutes"] >= 1
    real = jobs._now
    jobs._now = lambda: real() + timedelta(minutes=6)
    assert "rider_at" not in _customer_map(jobs, desk, shop, oid)  # an old point is not where they are
    jobs._now = real
    fast_order.rider_step(desk, jobs.step(RAVI, job["id"], "done", "cash"), "done", "cash")
    assert _customer_map(jobs, desk, shop, oid) is None


def test_the_customer_is_never_shown_a_guess_of_their_home(env):
    store, desk, jobs, shop, _, _ = env
    jobs.trips = TripLive(store.db_path)
    jobs.trips.agree(RAVI)
    jobs.maps.geocode = lambda q: {"latitude": 16.40, "longitude": 80.84}
    order, job = _delivery(env, "map-live-0002", address="Bus stand")
    jobs.answer(RAVI, job["id"], "now")
    jobs.step(RAVI, job["id"], "picked")
    jobs.trips.record(jobs.trip_key(job["id"]), RAVI, 16.365, 80.84, on_trip=True, heading_to="drop")
    seen = _customer_map(jobs, desk, shop, order["id"])
    assert "drop" not in seen and "drop_guess" not in seen and "minutes" not in seen and seen["rider_at"]


def test_over_http_only_the_buyer_gets_the_map(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, database_path=str(tmp_path / "http.db")))
    for name in ("pos_store", "pos_frontdesk", "trip_live", "dispatcher"):
        monkeypatch.setattr(container, name, None, raising=False)
    client = TestClient(app)
    buyer, stranger = "app-phone-9811100022", "app-phone-9811100023"

    def who(user):
        return {"Authorization": "Bearer " + issue_token(user, container.settings.session_token_secret)}

    shop = client.post("/api/pos/businesses", headers=who(OWNER), json={"name": "Map Tiffins", "state_code": "37",
                                                                        "address": "Main bazaar"}).json()["id"]
    item = client.post(f"/api/pos/businesses/{shop}/products", headers=who(OWNER), json={
        "name": "Idli", "unit": "plate", "price_paise": 4000, "rate_bp": 0, "category": "exempt", "price_includes_tax": True}).json()["id"]
    from app.api.routes.pos import _store

    store = _store(type("R", (), {"app": app})())
    store.set_member(shop, OWNER, "9400000802", "delivery", label="Ravi")
    with store._tx() as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS shop_profiles (business_id TEXT PRIMARY KEY, data TEXT, updated_at TEXT)")
        conn.execute("INSERT INTO shop_profiles (business_id, data, updated_at) VALUES (?, '{\"lat\": 16.36, \"lng\": 80.84}', '')", (shop,))
    code = client.get(f"/api/pos/businesses/{shop}/desk/qr", headers=who(OWNER)).json()["shop"]
    order = client.post("/api/pos/order-desk/orders", headers=who(buyer), json={
        "code": code, "items": [{"product_id": item, "qty": 2}], "kind": "delivery", "address": "2-41 Main road", "phone": "9400000811",
        "lat": 16.37, "lng": 80.85, "client_txn_id": "http-map-0001"})
    assert order.status_code == 200, order.text
    oid = order.json()["id"]
    url = f"/api/pos/order-desk/mine/{oid}"
    mine = client.get(url, headers=who(buyer)).json()
    assert mine["shop_place"] == {"address": "Main bazaar", "lat": 16.36, "lng": 80.84} and "live" not in mine
    if mine["stage"] == "placed":
        client.post(f"/api/pos/businesses/{shop}/desk/orders/{oid}/confirm", headers=who(OWNER), json={"decisions": {}})
    job = client.post(f"/api/pos/businesses/{shop}/desk/orders/{oid}/ride", headers=who(OWNER), json={"rider": RAVI}).json()["job"]
    assert client.post("/api/dispatch/consent", headers=who(RAVI), json={"agree": True}).status_code == 200
    given = client.post(f"/api/me/delivery-jobs/{job['id']}/answer", headers=who(RAVI), json={"answer": "now"}).json()
    assert given["status"] == "given" and _goes_to(given) == "16.360000,80.840000"
    live = client.get(url, headers=who(buyer)).json()["live"]
    assert live == {"state": "given", "shop": {"lat": 16.36, "lng": 80.84}, "drop": {"lat": 16.37, "lng": 80.85}}
    chosen = client.post(f"{url}/pay-choice", headers=who(buyer), json={"choice": "cash"}).json()
    assert chosen["live"] == live and chosen["pay_choice"] == "cash"  # an open map stays open when they choose how to pay
    assert client.get(url, headers=who(stranger)).status_code == 404
    shown = client.post(f"/api/pos/businesses/{shop}/desk/orders/{oid}/place", headers=who(OWNER), json={"text": "", "lat": 16.38, "lng": 80.86})
    assert shown.status_code == 200 and shown.json()["place_marked"] is True
    assert client.get(url, headers=who(buyer)).json()["live"]["drop"] == {"lat": 16.38, "lng": 80.86}
