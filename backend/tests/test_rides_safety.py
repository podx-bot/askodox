"""Rides safety PR1 (owner 2026-12-22, docs/designs/rides-safety V2): heat-moved prices kept on the job, numbers only,
never above 2x, no double bookings (customer one ride, partner one trip), accept = the first number, fair cancel fee."""
import os
import sys
from datetime import datetime, timedelta, timezone

import pytest

sys.path.insert(0, os.path.dirname(__file__))
from test_dispatch_http import ADMIN, _driver, _town, _user, env  # noqa: E402,F401

from app.services import delivery_jobs as dj  # noqa: E402
from app.services import fare_estimate as fares  # noqa: E402
from app.services.trip_safety import TripSafety  # noqa: E402

BANNED = ("సరైన", "మధ్యస్థ", "రద్దీలో", "పీక్‌లో", "Medium", "at peak", "when busy")


def test_heat_levels_need_real_counts():
    assert fares.heat_level(2, 0) == "calm", "fewer than 3 people = not enough to say anything"
    assert fares.heat_level(3, 5) == "calm"
    assert fares.heat_level(5, 3) == "busy"
    assert fares.heat_level(6, 3) == "heavy"


@pytest.mark.parametrize("km", [0.5, 1, 2.3, 7, 19, 63])
@pytest.mark.parametrize("vehicle", list(fares.VEHICLES))
def test_prices_never_above_twice_the_base_even_by_rounding(km, vehicle):
    base = fares.price(fares.VEHICLES[vehicle], km)["fair"]
    for heat in ("calm", "busy", "heavy"):
        p = fares.heat_prices(fares.price(fares.VEHICLES[vehicle], km), heat)
        assert p["p1"] < p["p2"] < p["p3"] <= p["max"] <= 2 * base, (heat, p)
        assert (p["fair"], p["medium"], p["high"]) == (p["p1"], p["p2"], p["p3"]), "older apps read the same numbers"
        assert p["pick"] == {"calm": 0, "busy": 1, "heavy": 2}[heat]
        assert ("hint_te" in p) == (heat != "calm"), "no hint without a real rush"


def test_estimate_text_shows_numbers_only():
    for te in (True, False):
        out = fares.estimate("auto ఎంత", 8, None, te=te, heat="busy")
        assert not any(w in out["reply"] for w in BANNED), out["reply"]
        assert out["card"]["hint"]


def test_cancel_fee_rules():
    now = datetime.now(timezone.utc)
    job = {"id": "j", "status": dj.EN_ROUTE_PICKUP, "partner_user": "d", "accepted_at": (now - timedelta(minutes=5)).isoformat(),
           "details": {"eta_first": 8}}
    assert TripSafety.fee_due(job, fee=25, first_metres=3000, last_metres=1500, now=now) == 25
    assert TripSafety.fee_due(job, fee=25, first_metres=3000, last_metres=2900, now=now) == 0, "no real progress"
    assert TripSafety.fee_due(job, fee=25, first_metres=None, last_metres=None, now=now) == 0, "no points"
    early = {**job, "accepted_at": (now - timedelta(seconds=90)).isoformat()}
    assert TripSafety.fee_due(early, fee=25, first_metres=3000, last_metres=1000, now=now) == 0, "first 2 minutes free"
    late = {**job, "accepted_at": (now - timedelta(minutes=30)).isoformat()}
    assert TripSafety.fee_due(late, fee=25, first_metres=3000, last_metres=1000, now=now) == 0, "the driver is late"
    there = {**job, "status": dj.ARRIVED_PICKUP}
    assert TripSafety.fee_due(there, fee=25, first_metres=None, last_metres=None, now=now) == 25
    assert TripSafety.fee_due({**job, "status": dj.PARTNER_SEARCH}, fee=25, first_metres=3000, last_metres=0, now=now) == 0


def _book(client, container, customer, driver_headers, pickup, drop):
    card = client.post("/api/dispatch/request", headers=customer,
                       json={"vehicle": "auto", "pickup": pickup, "drop": drop}).json()
    got = client.post(f"/api/dispatch/offers/network/{card['job_id']}/answer", headers=driver_headers,
                      json={"answer": "accept", "amount": 999999})
    assert got.status_code == 200, got.text
    job = client.get(f"/api/dispatch/trips/{card['job_id']}", headers=customer).json()
    return card, job


def test_accept_is_the_first_number_and_one_ride_and_one_trip(env):
    client, container, now = env
    pickup, drop = _town()
    _, customer = _user(container)
    d1, h1 = _user(container)
    _driver(client, h1, pickup)
    card, job = _book(client, container, customer, h1, pickup, drop)
    assert job["status"] == "PARTNER_ACCEPTED"
    assert job["agreed_fare"] == card["prices"]["p1"], "accept = ASKODOX's first number, never an amount sent with it"
    again = client.post("/api/dispatch/request", headers=customer, json={"vehicle": "auto", "pickup": pickup, "drop": drop})
    assert again.status_code == 409 and again.json()["detail"]["code"] == "one_ride"
    assert again.json()["detail"]["message_te"]
    # another customer's ride is never offered to the busy driver
    _, other = _user(container)
    card2 = client.post("/api/dispatch/request", headers=other,
                        json={"vehicle": "auto", "pickup": pickup, "drop": drop}).json()
    assert card2["status"] != "PARTNER_SEARCH" or client.get("/api/dispatch/me", headers=h1).json()["offers"] == []


def test_cancel_free_early_and_old_apps_never_charged(env):
    client, container, now = env
    pickup, drop = _town()
    _, customer = _user(container)
    _, h1 = _user(container)
    _driver(client, h1, pickup)
    card, job = _book(client, container, customer, h1, pickup, drop)
    out = client.post(f"/api/dispatch/trips/{card['job_id']}/cancel", headers=customer, json={"reason": "x"})
    assert out.status_code == 200 and out.json()["cancelled"]
    assert client.get("/api/dispatch/fees", headers=customer).json()["owe"] == []


def test_cancel_after_progress_asks_then_records_the_fee(env):
    client, container, now = env
    pickup, drop = _town()
    _, customer = _user(container)
    d1, h1 = _user(container)
    _driver(client, h1, {**pickup, "latitude": pickup["latitude"] + 0.03})
    card, job = _book(client, container, customer, h1, pickup, drop)
    js = __import__("app.api.routes.delivery", fromlist=["jobs"]).jobs(container)
    old = (datetime.now(timezone.utc) - timedelta(minutes=5)).isoformat()
    with js._connect() as conn:
        conn.execute("UPDATE delivery_jobs SET accepted_at=? WHERE id=?", (old, card["job_id"]))
    from app.api.routes.dispatch import trips

    t = trips(container)
    with t._connect() as conn:
        for i, lat in enumerate((pickup["latitude"] + 0.03, pickup["latitude"] + 0.01)):
            conn.execute("INSERT INTO trip_points (trip_key, person, lat, lng, at) VALUES (?,?,?,?,?)",
                         (f"network:{card['job_id']}", d1, lat, pickup["longitude"],
                          (datetime.now(timezone.utc) - timedelta(minutes=3 - i)).isoformat()))
    asked = client.post(f"/api/dispatch/trips/{card['job_id']}/cancel", headers=customer,
                        json={"reason": "", "accept_fee": False})
    assert asked.status_code == 409 and asked.json()["detail"]["code"] == "fee"
    amount = asked.json()["detail"]["amount"]
    assert amount == fares.cancel_fee("auto") and asked.json()["detail"]["message_te"]
    done = client.post(f"/api/dispatch/trips/{card['job_id']}/cancel", headers=customer,
                       json={"reason": "", "accept_fee": True})
    assert done.status_code == 200
    owed = client.get("/api/dispatch/fees", headers=h1).json()["owed"]
    assert [f["amount"] for f in owed] == [amount]
    paid = client.post(f"/api/dispatch/fees/{owed[0]['id']}", headers=h1, json={"state": "paid"}).json()
    assert paid["state"] == "paid"
    assert client.post(f"/api/dispatch/fees/{owed[0]['id']}", headers=customer, json={"state": "waived"}).status_code == 404


def test_fake_gps_points_are_refused(env):
    client, container, now = env
    pickup, drop = _town()
    _, customer = _user(container)
    _, h1 = _user(container)
    _driver(client, h1, pickup)
    card, _ = _book(client, container, customer, h1, pickup, drop)
    out = client.post(f"/api/dispatch/trips/network/{card['job_id']}/location", headers=h1,
                      json={"latitude": pickup["latitude"], "longitude": pickup["longitude"], "mocked": True})
    assert out.status_code == 422 and out.json()["detail"]["code"] == "mock_location"


def test_heat_counts_distinct_other_people_only(tmp_path):
    db = str(tmp_path / "h.db")
    js = dj.DeliveryJobs(db)
    s = TripSafety(db)
    pick = {"label": "a", "latitude": 16.5, "longitude": 80.6}
    drop = {"label": "b", "latitude": 16.52, "longitude": 80.62}
    for who in ("shop", "shop", "shop", "a", "b"):
        js.create(requester=who, kind="ride_auto", pickup=pick, drop=drop, partners=[], matching_enabled=True,
                  integration_ready=lambda k: False)
    assert s.demand_near("ride_auto", pick, "me") == 3, "one shop sending many counts once"
    assert s.demand_near("ride_auto", pick, "shop") == 2, "never your own requests"
    assert s.demand_near("parcel", pick, "me") == 0, "a different family"
    assert s.demand_near("ride_auto", {"latitude": 17.5, "longitude": 80.6}, "me") == 0, "far away"
