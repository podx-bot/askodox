"""Auto delivery & rides end to end over HTTP (owner 2026-12-01): request from the chat -> the dispatcher asks ONE
partner with 3 suggested prices -> quote between the minimum and the 2x peak -> booked -> live location (only on the
trip), auto "arrived" within 100 m, pickup OTP before "picked up" -> done -> rate. Nobody -> honest line, Uber link
with the route, other apps open-only, the join invite, and the demand counted for the Command Center."""
import dataclasses
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.repositories.command_center_repository import CommandCenterRepository
from app.services.dispatch import Dispatcher
from app.services.session_tokens import issue_token

OWNER_KEY = "owner-dsp-key-" + uuid.uuid4().hex[:6]
ADMIN = {"X-ASKODOX-Admin-Key": OWNER_KEY}


@pytest.fixture()
def env(monkeypatch, tmp_path):
    from server import app, container

    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=OWNER_KEY))
    monkeypatch.setattr(container, "command_center_repository", CommandCenterRepository(str(tmp_path / "m.db")),
                        raising=False)
    container.command_center_repository.set_flag("delivery.matching", True, "test")
    now = [datetime.now(timezone.utc)]
    monkeypatch.setattr(container, "dispatcher", Dispatcher(container.settings.database_path, clock=lambda: now[0]),
                        raising=False)
    return TestClient(app), container, now


def _user(container):
    uid = "app-phone-91" + str(uuid.uuid4().int)[:10]
    return uid, {"Authorization": f"Bearer {issue_token(uid, container.settings.session_token_secret)}"}


def _town():
    lat = 10 + (uuid.uuid4().int % 6000) / 1000
    lng = 75 + (uuid.uuid4().int % 6000) / 1000
    return {"label": "Pickup", "latitude": round(lat, 4), "longitude": round(lng, 4)}, \
        {"label": "Drop", "latitude": round(lat + 0.03, 4), "longitude": round(lng + 0.03, 4)}


def _driver(client, headers, at, services=("ride_auto",)):
    no = client.post("/api/delivery/partners/apply", headers=headers, json={
        "name": "Ravi", "services": list(services), "vehicle": "three_wheeler"})
    assert no.status_code == 422 and no.json()["detail"]["code"] == "location_consent", "joining = agreeing"
    body = client.post("/api/delivery/partners/apply", headers=headers, json={
        "name": "Ravi", "services": list(services), "vehicle": "three_wheeler", "trip_location_consent": True}).json()
    client.post(f"/admin/cc/platform/r/delivery_partners/{body['id']}/actions/approve", headers=ADMIN, json={})
    client.patch(f"/admin/cc/platform/r/delivery_partners/{body['id']}", headers=ADMIN, json={
        "data": {"docs_checked": ["driving_licence", "vehicle_rc", "insurance"]}})
    on = client.post("/api/delivery/partners/me/availability", headers=headers,
                     json={"available": True, "latitude": at["latitude"], "longitude": at["longitude"]})
    assert on.status_code == 200, on.text
    return body["id"]


def test_ride_from_the_chat_quote_booked_live_otp_done_and_rated(env):
    client, container, now = env
    pickup, drop = _town()
    _, customer = _user(container)
    _, d1 = _user(container)
    _, d2 = _user(container)
    p1 = _driver(client, d1, pickup)
    _driver(client, d2, {**pickup, "latitude": pickup["latitude"] + 0.02})
    card = client.post("/api/dispatch/request", headers=customer,
                       json={"vehicle": "auto", "pickup": pickup, "drop": drop}).json()
    assert card["status"] == "PARTNER_SEARCH" and card["step"] == 0 and card["dispatch"]["asked_now"] == 1
    assert card["prices"]["fair"] < card["prices"]["medium"] < card["prices"]["high"] <= card["prices"]["max"]
    offers = client.get("/api/dispatch/me", headers=d1).json()["offers"]
    assert len(offers) == 1 and offers[0]["prices"]["minimum"] and offers[0]["seconds_left"] > 10
    assert client.get("/api/dispatch/me", headers=d2).json()["offers"] == [], "the second person waits his turn"
    low = client.post(f"/api/dispatch/offers/network/{card['job_id']}/answer", headers=d1,
                      json={"answer": "quote", "amount": 1})
    assert low.status_code == 422 and low.json()["detail"]["code"] == "below_minimum"
    rate = card["prices"]["medium"]
    assert client.post(f"/api/dispatch/offers/network/{card['job_id']}/answer", headers=d1,
                       json={"answer": "quote", "amount": rate}).json()["state"] == "quoting"
    seen = client.get(f"/api/dispatch/trips/{card['job_id']}", headers=customer).json()
    assert [q["amount"] for q in seen["dispatch"]["quotes"]] == [rate]
    booked = client.post(f"/api/dispatch/trips/{card['job_id']}/choose", headers=customer, json={"partner_id": p1}).json()
    assert booked["status"] == "PARTNER_ACCEPTED" and booked["agreed_fare"] == rate and booked["step"] == 1
    assert set(booked["otp"]) == {"pickup"}, "a ride: pickup OTP only (the customer is in the vehicle)"
    assert booked["person"]["name"] == "Ravi"
    # owner 2026-12-22: the driver decides when the fare is paid; said with the quote, frozen on the trip
    assert seen["dispatch"]["quotes"][0]["pay_when"] == "after" and booked["pay_when"] == "after"
    assert "దిగిన తర్వాత" in booked["pay_text"]
    assert client.put("/api/dispatch/pay-when", headers=d1, json={"when": "before"}).json() == {"pay_when": "before"}
    assert client.get(f"/api/dispatch/trips/{card['job_id']}", headers=customer).json()["pay_when"] == "after"
    assert client.get("/api/dispatch/me", headers=d1).json()["partner"]["pay_when"] == "before"
    # location: only the person on this trip; arriving within 100 m marks "arrived" by itself
    assert client.post(f"/api/dispatch/trips/network/{card['job_id']}/location", headers=d2,
                       json={"latitude": pickup["latitude"], "longitude": pickup["longitude"]}).status_code == 403
    far = client.post(f"/api/dispatch/trips/network/{card['job_id']}/location", headers=d1,
                      json={"latitude": pickup["latitude"] + 0.01, "longitude": pickup["longitude"]}).json()
    assert far["status"] == "EN_ROUTE_PICKUP" and far["arrived"] is False
    pill = client.get("/api/dispatch/me", headers=customer).json()["trip"]
    assert pill["pill"].endswith("min") and pill["driver"]["lat"]
    now[0] += timedelta(seconds=10)
    there = client.post(f"/api/dispatch/trips/network/{card['job_id']}/location", headers=d1,
                        json={"latitude": pickup["latitude"] + 0.0005, "longitude": pickup["longitude"]}).json()
    assert there["status"] == "ARRIVED_PICKUP"
    blocked = client.post(f"/api/dispatch/trips/network/{card['job_id']}/step", headers=d1, json={"to": "PICKED_UP"})
    assert blocked.status_code == 409 and blocked.json()["detail"]["code"] == "needs_proof"
    assert client.post(f"/api/dispatch/trips/network/{card['job_id']}/proof", headers=d1,
                       json={"step": "pickup", "otp": booked["otp"]["pickup"]}).status_code == 200
    for to in ("PICKED_UP", "IN_TRANSIT", "DELIVERED"):
        out = client.post(f"/api/dispatch/trips/network/{card['job_id']}/step", headers=d1, json={"to": to}).json()
        assert out["status"] == to
    assert out["share_location"] is False, "location stops at the end of the trip"
    assert client.post(f"/api/dispatch/trips/{card['job_id']}/rate", headers=customer,
                       json={"stars": 5}).json()["rating"] == 5.0


def test_nobody_found_is_honest_with_outside_apps_invite_and_demand(env):
    client, container, _ = env
    pickup, drop = _town()
    _, customer = _user(container)
    # Another test may have switched the taxi service OFF in the shared database: keep one taxi rate ACTIVE here.
    assert client.post("/admin/cc/platform/r/mobility_services", headers=ADMIN, json={"data": {
        "name": "Taxi", "kind": "ride_taxi", "base_fare": 50, "per_km": 12, "minimum_fare": 80}}).status_code == 200
    card = client.post("/api/dispatch/request", headers=customer,
                       json={"vehicle": "cab", "pickup": pickup, "drop": drop}).json()
    assert card["nobody"] is True and "ASKODOX" in card["honest"]
    apps = {a["id"]: a for a in card["outside"]}
    assert set(apps) == {"uber", "ola", "rapido", "nammayatri"}
    assert apps["uber"]["url"].startswith("https://m.uber.com/ul/?action=setPickup") and apps["uber"]["route_filled"]
    assert apps["ola"]["url"] == "" and apps["ola"]["package"] == "com.olacabs.customer", "open the app only"
    assert card["invite"]["commission_pct"] == 0 and card["invite"]["ask_line"]
    assert client.post("/api/dispatch/outside/tap", json={"app": "uber", "kind": "ride_taxi", "area": card["area"]}).json()
    summary = client.get("/admin/cc/mobility/dispatch", headers=ADMIN).json()["outside_demand"]
    assert summary["nobody_found"] >= 1 and summary["taps_by_app"].get("uber", 0) >= 1
    goods = client.post("/api/dispatch/request", headers=customer,
                        json={"vehicle": "tata_ace", "pickup": pickup, "drop": drop}).json()
    assert [a["id"] for a in goods["outside"]] == ["porter"]
    food = client.post("/api/dispatch/request", headers=customer,
                       json={"kind": "medical", "pickup": pickup, "drop": drop}).json()
    assert food["nobody"] and food["outside"] == [], "no outside app is pushed for a medicine delivery"
    assert client.get("/api/dispatch/join-invite?te=false").json()["title"].startswith("Become a driver")


def test_decline_needs_no_reason_from_old_apps_and_passes_to_the_next(env):
    client, container, _ = env
    pickup, drop = _town()
    _, customer = _user(container)
    _, d1 = _user(container)
    _, d2 = _user(container)
    _driver(client, d1, pickup, services=("parcel",))
    _driver(client, d2, {**pickup, "latitude": pickup["latitude"] + 0.02}, services=("parcel",))
    card = client.post("/api/dispatch/request", headers=customer,
                       json={"kind": "parcel", "item": "documents", "pickup": pickup, "drop": drop}).json()
    client.post(f"/api/dispatch/offers/network/{card['job_id']}/answer", headers=d1,
                json={"answer": "decline", "reason": "price_low"})
    assert len(client.get("/api/dispatch/me", headers=d2).json()["offers"]) == 1
    took = client.post(f"/api/dispatch/offers/network/{card['job_id']}/answer", headers=d2, json={"answer": "accept"}).json()
    assert took["kind"] == "driving" and took["status"] == "PARTNER_ACCEPTED"
    mine = client.get(f"/api/dispatch/trips/{card['job_id']}", headers=customer).json()
    assert set(mine["otp"]) == {"pickup", "drop"}, "a parcel is handed over: OTP at both ends"
    assert mine["agreed_fare"] == card["prices"]["fair"]


def test_withdrawing_location_agreement_takes_the_partner_offline(env):
    client, container, _ = env
    pickup, _ = _town()
    _, d1 = _user(container)
    _driver(client, d1, pickup)
    assert client.delete("/api/dispatch/consent", headers=d1).json()["agreed"] is False
    assert client.get("/api/delivery/partners/me", headers=d1).json()["partner"]["available"] is False
    back = client.post("/api/delivery/partners/me/availability", headers=d1,
                       json={"available": True, "latitude": pickup["latitude"], "longitude": pickup["longitude"]})
    assert back.status_code == 409 and back.json()["detail"]["code"] == "location_consent"
