"""Our person calls back (owner 2026-12-27) + the two amounts of home work he changes himself."""
import dataclasses
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.services import call_back, company_today, fare_estimate, platform_settings
from app.services.session_tokens import issue_token

NOON = datetime(2026, 12, 29, 6, 30, tzinfo=timezone.utc)  # 12:00 in India


@pytest.fixture()
def shop(monkeypatch):
    from server import app

    container = app.state.container
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key="call-owner"))
    pushed = []
    from app.services import push_service as ps

    class Push:
        def notify(self, user, **kw):
            pushed.append((user, kw))
            return 1
        notify_async = notify
    monkeypatch.setattr(ps, "push_service", lambda _c: Push())
    return TestClient(app), container, pushed, {"X-ASKODOX-Admin-Key": "call-owner"}


def ticket(client, container, phone):
    user = f"app-phone-{phone}"
    h = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}
    return client.post("/api/in-app/support/escalate", headers=h, json={"issue": "voice does not come", "category": "TECHNICAL"}).json()["case_id"], h


def test_a_ticket_is_called_back_and_the_number_is_seen_by_one_only(shop, monkeypatch):
    client, container, pushed, admin = shop
    db, phone = container.settings.database_path, f"9{uuid.uuid4().int % 10**9:09d}"
    case, _ = ticket(client, container, phone)
    path = f"/admin/cc/call-back/ticket/{case}"
    assert client.post(f"{path}/number").status_code in (401, 403) and client.get("/admin/cc/call-back").status_code in (401, 403)
    listed = client.get("/admin/cc/call-back", headers=admin)
    assert phone not in listed.text and next(w for w in listed.json()["waiting"] if w["id"] == str(case))["number"] is True
    assert client.get("/admin/cc/workspace/me", headers=admin).json()["counts"]["calls"] >= 1
    assert phone not in client.get(f"/admin/cc/escalations/{case}", headers=admin).text
    assert client.post(f"{path}/number", headers=admin).json() == {"phone": phone}
    with sqlite3.connect(db) as conn:
        log = str(conn.execute("SELECT * FROM admin_audit_log ORDER BY rowid DESC LIMIT 5").fetchall())
    assert "customer_number_seen" in log and phone not in log
    assert client.post(path, headers=admin, json={"result": "no_answer"}).json()["calls"][0]["result"] == "no_answer"
    assert any(u.endswith(phone) and "కాల్ చేశాం" in kw["title"] for u, kw in pushed)
    client.post(path, headers=admin, json={"result": "talked"})
    got = client.get(f"/admin/cc/escalations/{case}", headers=admin).json()
    assert got["status"] == "IN_PROGRESS" and [c["result"] for c in got["calls"]] == ["no_answer", "talked"]
    assert client.post(path, headers=admin, json={"result": "maybe"}).status_code == 422
    done = client.post(f"/admin/cc/escalations/{case}/reply", headers=admin, json={"message": "fixed", "status": "RESOLVED"})
    assert done.status_code == 200, done.text
    assert client.post(f"{path}/number", headers=admin).status_code == 409, "closed: the number is not given any more"
    assert client.post("/admin/cc/call-back/other/1/number", headers=admin).status_code == 404


def test_nobody_called_reminds_by_day_only_and_stops_when_they_talked(tmp_path):
    db = str(tmp_path / "c.db")
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE support_escalations (id INTEGER, status TEXT, requester_user_id TEXT, created_at TEXT, first_response_at TEXT)")
        for i, user, ago in ((1, "app-phone-9000000001", 40), (2, "guest", 40), (3, "app-phone-9000000003", 10), (4, "app-phone-9000000004", 60 * 24 * 5)):
            conn.execute("INSERT INTO support_escalations VALUES(?,?,?,?,NULL)", (i, "OPEN", user, (NOON - timedelta(minutes=ago)).isoformat()))
    said = []
    tell = lambda title, body, key: said.append((title, key))  # noqa: E731
    assert call_back.remind(db, tell, NOON) == 1 and "#1" in said[0][0]
    call_back.remind(db, tell, NOON + timedelta(minutes=5))
    assert said[1][1] == said[0][1], "the same key: a phone is told once"
    assert call_back.remind(db, tell, NOON + timedelta(hours=12)) == 0, "midnight: no ringing"
    call_back.write(db, "ticket", "1", "s", "no_answer", NOON)
    assert not [1 for t, _ in said[2:] if "#1" in t] and call_back.remind(db, tell, NOON + timedelta(minutes=15)) == 0
    assert call_back.remind(db, tell, NOON + timedelta(minutes=31)) == 2  # called once in vain, and the third waits too now
    call_back.write(db, "ticket", "1", "s", "talked", NOON + timedelta(minutes=32))
    said.clear()
    call_back.remind(db, tell, NOON + timedelta(minutes=70))
    assert said and all("#3" in t for t, _ in said)


def test_the_owner_is_told_when_no_staff_does_support(monkeypatch):
    from types import SimpleNamespace

    from app.api.routes import command_center as cc

    staff = []
    monkeypatch.setattr(cc, "command_center", lambda _c: SimpleNamespace(list_staff=lambda: staff))
    monkeypatch.setenv("ASKODOX_OWNER_PHONE", "+91 90000 00009")
    assert call_back.people(None) == ["app-phone-9000000009"]
    staff.append({"active": True, "app_user_id": "app-phone-9000000001", "permissions": ["support:view"]})
    assert call_back.people(None) == ["app-phone-9000000001"] and len(call_back.people(None, owner_too=True)) == 2


def test_the_two_amounts_of_home_work_are_his_to_change(monkeypatch):
    assert {"demand.visit_fee", "demand.visit_cancel"} <= set(company_today.OTHER_SETTINGS)
    assert fare_estimate.visit_prices(199)["cancel_fee"] == 50
    real = platform_settings.get
    monkeypatch.setattr(platform_settings, "get", lambda k, d=None: {"demand.visit_cancel": 30}.get(k, real(k, d)))
    assert fare_estimate.visit_prices(199)["cancel_fee"] == 30
