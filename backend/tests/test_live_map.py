"""The live map on the link pages (services/live_map.py, owner 2026-12-30)."""
import os
import re

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.services import live_map
from app.services.delivery_track_page import render
from app.services.trip_share_page import render as ride_page
from app.services.trip_share_page import render_map

HOME = {"lat": 16.3701, "lng": 80.8502}


def _data(**more):
    return {"shop": "Sai Bakery", "order_no": 7, "item": "cake", "to": "Param", "status": "picked", "person": "Ravi", "minutes": 18,
            "collect_paise": 0, "map": {"at": {"lat": 16.36, "lng": 80.84}, "shop": {"lat": 16.35, "lng": 80.83}, "minutes": 6}, **more}


def test_the_page_draws_the_way_and_asks_by_itself():
    page = render(_data(), "tok123456789")
    assert 'data-url="/t/tok123456789/live"' in page and 'data-lat="16.360000"' in page and 'data-shop-lat="16.350000"' in page
    assert '<span id="mins">6</span>' in page, "the minutes from where they are now"
    assert 'content="300"' in page and 'content="30"' not in page, "a page that asks by itself is not thrown away every 30 s"
    for words in (_data(status="given", map=None), _data(map=None)):
        plain = render(words, "tok123456789")
        assert "live-map.js" not in plain and 'content="30"' in plain


def test_off_switch_and_no_place_yet(monkeypatch):
    monkeypatch.setenv("ASKODOX_FREE_MAP", "off")
    assert "live-map.js" not in render(_data(), "tok123456789")
    monkeypatch.delenv("ASKODOX_FREE_MAP")
    assert "live-map.js" not in render(_data(ask_place=True), "tok123456789"), "the place form is never disturbed"


def test_stamp_changes_with_a_step_not_with_a_move():
    first = _data()
    moved = _data(minutes=3, map={"at": {"lat": 1, "lng": 1}})
    assert live_map.stamp(first) == live_map.stamp(moved)
    assert live_map.stamp(first) != live_map.stamp(_data(status="done"))


def test_ride_page_stays_without_script_and_the_map_is_its_own():
    ride = {"from": "A", "to": "B", "step": 2, "how": "", "driver": "Ravi", "vehicle_number": "", "minutes": 5, "sos": None,
            "point": {"lat": 16.4, "lng": 80.9, "at": "2020-01-01T00:00:00+00:00"}}
    page = ride_page(ride, "tok1")
    assert 'href="/r/tok1/map"' in page and "<script" not in page and 'content="20"' in page
    shown = render_map(ride, "tok1")
    assert 'data-url="/r/tok1/live"' in shown and 'data-is-old="1"' in shown, "an old place is never told as now"
    assert "SOS" not in shown and "SOS" in render_map({**ride, "sos": {"at": "x"}}, "tok1")


def test_real_job_shows_the_person_only_on_the_way_and_never_the_home(tmp_path):
    from test_pos_delivery_jobs import OWNER, RAVI, T0, _Maps

    from app.services.pos_delivery_jobs import PosDeliveryJobs
    from app.services.pos_store import PosStore
    from app.services.trip_live import TripLive

    path = str(tmp_path / "pos.db")
    store = PosStore(path, clock=lambda: T0)
    trips = TripLive(path, clock=lambda: T0)
    shop = store.create_business(OWNER, {"name": "Sai Bakery", "state_code": "37"})["id"]
    store.set_member(shop, OWNER, "9400000702", "delivery", label="Ravi")
    jobs = PosDeliveryJobs(store, notify=lambda *a: None, maps=_Maps(), clock=lambda: T0, trips=trips)
    trips.agree(RAVI)
    jobs.set_status(RAVI, "free")
    job = jobs.create(shop, OWNER, {"from": "Uyyuru", "to": "Param", "item": "cake"})
    with store._connect() as conn:
        conn.execute("UPDATE pos_dlv_jobs SET status = 'given', assignee_user = ? WHERE id = ?", (RAVI, job["id"]))
        token = conn.execute("SELECT track_token FROM pos_dlv_jobs WHERE id = ?", (job["id"],)).fetchone()[0]
        conn.commit()
    key = jobs.trip_key(job["id"])
    trips.set_targets(key, (16.35, 80.83), (HOME["lat"], HOME["lng"]))
    trips.record(key, RAVI, 16.36, 80.84, on_trip=True, heading_to="pickup")
    assert "map" not in jobs.public(token), "before the parcel is taken they may be anywhere"
    with store._connect() as conn:
        conn.execute("UPDATE pos_dlv_jobs SET status = 'picked' WHERE id = ?", (job["id"],))
        conn.commit()
    got = jobs.public(token)
    assert got["map"]["at"] == {"lat": 16.36, "lng": 80.84} and got["map"]["shop"] == {"lat": 16.35, "lng": 80.83}
    page = render(got, token)
    assert "16.37" not in page and "80.85" not in page, "the home is not in a page that can be forwarded"


@pytest.fixture()
def client():
    from app.api.routes import pos_delivery

    app = FastAPI()
    app.include_router(pos_delivery.router)
    return TestClient(app)


def test_files(client):
    for name in live_map.FILES:
        got = client.get(f"/t/static/map/{live_map.tag()}/{name}")
        assert got.status_code == 200 and "immutable" in got.headers["cache-control"], name
        assert got.headers["content-type"].startswith(live_map.FILES[name])
    assert client.get("/t/static/map/1.0.0/maplibre-gl.mjs").status_code == 404
    assert client.get(f"/t/static/map/{live_map.tag()}/LICENSE.txt").status_code == 404
    assert client.get("/t/static/where.js").status_code == 200


def test_the_website_lets_the_map_load():
    caddy = open(os.path.join(os.path.dirname(__file__), "..", "..", "website", "server", "Caddyfile"), encoding="utf-8").read()
    said = re.findall(r'header Content-Security-Policy "([^"]*openfreemap[^"]*)"', caddy)
    assert said == [live_map.CSP + "; frame-ancestors 'none'; base-uri 'none'"] * 2
