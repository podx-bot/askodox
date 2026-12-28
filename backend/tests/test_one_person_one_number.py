"""Full audit 2026-12-28: a person is found by their WHOLE Indian number. Not by "the last ten digits" (a foreign number
that ends the same got their staff rights and hospital visits), and not by an id built from the number (whoever signs in
by Firebase has another id, so news from a shop reached nobody)."""
from __future__ import annotations

import re
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.services import account_identity as ids

INDIA, FOREIGN = "app-phone-919848012345", "app-phone-19848012345"  # +1 984 801 2345 ends like 98480 12345


@pytest.mark.parametrize("value, key", [
    ("9848012345", "9848012345"), ("+91 98480 12345", "9848012345"), ("098480 12345", "9848012345"),
    (INDIA, "9848012345"), ("app-phone-9848012345", "9848012345"),
    ("+1 984 801 2345", ""), (FOREIGN, ""), ("app-phone-9607123456", "9607123456"), ("", ""), (None, ""),
    ("app-guest-9848012345", ""), ("1234567890", ""), ("98480", "")])
def test_only_a_whole_indian_number_is_a_number(value, key):
    assert ids.indian_key(value) == key


@pytest.mark.parametrize("number, bad", [("+919607123456", False), ("+9607123456", True), ("+9613123456", True),
                                         ("+6581234567", True), ("+19848012345", False), ("+447911123456", False)])
def test_a_short_foreign_number_is_seen(number, bad):
    assert ids.foreign_lookalike(number) is bad


@pytest.fixture(scope="module")
def client():
    import server

    yield TestClient(server.app)


def _token(client, user):
    from app.services.session_tokens import issue_token

    return {"authorization": "Bearer " + issue_token(user, client.app.state.container.settings.session_token_secret)}


def test_a_foreign_number_never_opens_an_indian_account(client, monkeypatch):
    from app.services import firebase_id_token

    claims = {"phone_number": "+919607123456", "auth_time": 4102444800}
    monkeypatch.setattr(firebase_id_token, "project_id", lambda: "p")
    monkeypatch.setattr(firebase_id_token, "verify", lambda token, project: dict(claims))
    first = client.post("/onboarding/firebase/verify", json={"id_token": "x"})
    assert first.status_code == 200 and first.json()["app_user_id"] == "app-phone-919607123456"
    claims["phone_number"] = "+9607123456"  # the Maldives: another person
    other = client.post("/onboarding/firebase/verify", json={"id_token": "x"})
    assert other.status_code == 422 and "app-phone" not in other.text
    assert client.post("/api/me/session/renew", json={"id_token": "x"}).status_code == 401
    claims["phone_number"] = "+919607123456"
    assert client.post("/api/me/session/renew", json={"id_token": "x"}).status_code == 200


def test_staff_rights_are_not_given_to_a_foreign_number_with_the_same_ending(client):
    from app.api.routes.command_center import command_center

    cc = command_center(client.app.state.container)
    made = cc.create_staff("Ravi", "supervisor", ["payments:view"], "test")
    cc.link_staff_app_user(int(made.get("id") or made["staff"]["id"]), "app-phone-9848012345")
    assert cc.staff_by_app_user(INDIA)["name"] == "Ravi"  # the two Indian spellings are one person
    assert cc.staff_by_app_user(FOREIGN) is None


@pytest.fixture()
def shop(tmp_path):
    from app.services.pos_store import PosStore

    store = PosStore(str(tmp_path / "pos.db"))
    made = store.create_business("app-phone-919848000001", {"name": "Test shop", "business_type": "other",
                                                             "state_code": "37", "gst_mode": "unregistered"})
    return store, made["id"], []


def test_the_shop_reaches_the_customer_who_signed_in_by_firebase(shop):
    from app.services.pos_work import PosBookings, PosJobs

    store, business, told = shop
    owner = "app-phone-919848000001"
    tell = lambda *a: told.append(a)  # noqa: E731
    ids.resolve(store.db_path, "919848012345")
    bookings, jobs = PosBookings(store, notify=tell), PosJobs(store, notify=tell)
    chair = bookings.save_item(business, owner, {"name": "Chair 1", "mode": "slot", "minutes": 30, "price_paise": 10000})
    chair = chair.get("id") or chair["items"][-1]["id"]
    from datetime import datetime, timedelta, timezone

    at = (datetime.now(timezone.utc) + timedelta(days=1)).replace(hour=6, minute=0, second=0, microsecond=0)
    booking = bookings.add(business, owner, {"item_id": chair, "at": at.isoformat(), "phone": "98480 12345", "name": "Lakshmi"})
    assert [b["id"] for b in bookings.mine(INDIA)] == [booking["id"]]
    assert bookings.mine(FOREIGN) == []
    job = jobs.create(business, owner, {"item": "Phone repair", "phone": "9848012345"})
    jobs.update(business, owner, job["id"], {"status": "working"})
    ready = jobs.update(business, owner, job["id"], {"status": "ready"})
    assert ready["in_app"] is True and told[-1][0] == INDIA
    assert jobs.mine(FOREIGN) == [] and [j["id"] for j in jobs.mine(INDIA)] == [job["id"]]
    nobody = jobs.create(business, owner, {"item": "Blouse", "phone": "9848099999"})
    assert nobody["in_app"] is False, "not on ASKODOX: WhatsApp opens"


def test_call_backs_and_the_advisor_desk_know_a_firebase_number(monkeypatch):
    from app.services import advisor_desk, finance_items

    assert finance_items.phone_of(INDIA) == advisor_desk.phone_of(INDIA) == "9848012345"
    assert finance_items.phone_of(FOREIGN) == advisor_desk.phone_of(FOREIGN) == ""
    monkeypatch.setenv("ASKODOX_ADVISOR_SELLERS", "9848012345")
    assert advisor_desk.may_join(INDIA) and not advisor_desk.may_join(FOREIGN)


def test_a_push_to_a_number_finds_the_real_account(tmp_path):
    from app.services.push_service import PushService

    db = str(tmp_path / "p.db")
    push = PushService(db, service_account_json='{"project_id":"p","client_email":"e","private_key":"k"}')
    ids.resolve(db, "919848012345")
    push.register(INDIA, "phone-1")
    assert push._person("app-phone-9848012345") == INDIA
    assert push._person("app-phone-9848055555") == "app-phone-9848055555"
    push.register("app-phone-9848055555", "phone-2")
    assert push._person("app-phone-9848055555") == "app-phone-9848055555"


# ---- the same mistake must not come back ---------------------------------------------------------------------------
_SIGNED_IN = re.compile(r"(phone_key\((user|app_user|user_id|customer)\)|app_user_id|\buser_id\b)[^\n]{0,60}\[-10:\]")


def test_nobody_matches_a_signed_in_person_by_the_last_ten_digits():
    found = []
    for path in Path(__file__).resolve().parents[1].joinpath("app").rglob("*.py"):
        for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if _SIGNED_IN.search(line):
                found.append(f"{path.name}:{n}: {line.strip()[:100]}")
    assert not found, "use account_identity.indian_key(user): " + "; ".join(found)
