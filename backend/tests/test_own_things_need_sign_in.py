"""Full audit 2026-12-28: a person's id is just "app-phone-<number>", so an id written by the caller proves nothing."""
from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

ANNA, RAVI = "app-phone-919000000001", "app-phone-919000000002"


@pytest.fixture(scope="module")
def client():
    import server

    yield TestClient(server.app)  # no `with`: the shared app's jobs and database stay as they are


def _signed(client: TestClient, user: str) -> dict:
    from app.services.session_tokens import issue_token

    secret = client.app.state.container.settings.session_token_secret
    return {"authorization": "Bearer " + issue_token(user, secret)}


def _reminder(client: TestClient, headers: dict, **more) -> object:
    at = (datetime.now(timezone.utc) + timedelta(days=1)).isoformat()
    return client.post("/tasks", headers=headers, json={"title": "Medicine", "prompt": "Take it", "run_at": at, **more})


def test_reminders_belong_to_the_signed_in_person(client):
    assert _reminder(client, {}, user_id=ANNA).status_code == 401
    assert _reminder(client, _signed(client, RAVI), user_id=ANNA).status_code == 403
    made = _reminder(client, _signed(client, ANNA), user_id=ANNA)  # older apps still send the id: it must be their own
    assert made.status_code == 200, made.text
    task = made.json()["task"]["id"]
    for call in (lambda h: client.get("/tasks", params={"user_id": ANNA}, headers=h),
                 lambda h: client.get("/tasks/inbox", params={"user_id": ANNA}, headers=h),
                 lambda h: client.get(f"/tasks/{task}", params={"user_id": ANNA}, headers=h),
                 lambda h: client.post("/tasks/inbox/1/read", json={"user_id": ANNA}, headers=h),
                 lambda h: client.post(f"/tasks/{task}/cancel", json={"user_id": ANNA}, headers=h)):
        assert call({}).status_code == 401
        assert call(_signed(client, RAVI)).status_code == 403
    assert client.get(f"/tasks/{task}", headers=_signed(client, RAVI)).status_code == 404  # not hers, and not told
    assert client.get("/tasks", headers=_signed(client, ANNA)).json()["count"] >= 1
    assert client.post(f"/tasks/{task}/cancel", json={}, headers=_signed(client, ANNA)).status_code == 200


def test_connected_actions_belong_to_the_signed_in_person(client):
    body = {"user_id": ANNA, "action_type": "message.send", "target": "x", "payload": {}, "idempotency_key": "audit-1"}
    assert client.post("/actions", json=body).status_code == 401
    assert client.post("/actions", json=body, headers=_signed(client, RAVI)).status_code == 403
    made = client.post("/actions", json=body, headers=_signed(client, ANNA))
    assert made.status_code == 200, made.text
    action = made.json()["action"]["id"]
    for call in (lambda h: client.get("/actions", params={"user_id": ANNA}, headers=h),
                 lambda h: client.get(f"/actions/{action}", params={"user_id": ANNA}, headers=h),
                 lambda h: client.post(f"/actions/{action}/approve", json={"user_id": ANNA}, headers=h),
                 lambda h: client.post(f"/actions/{action}/execute", json={"user_id": ANNA}, headers=h)):
        assert call({}).status_code == 401
        assert call(_signed(client, RAVI)).status_code == 403


@pytest.mark.parametrize("address, shown", [
    ("/api/orders/mine?buyer_user_id=app-phone-919000001234&limit=30", "/api/orders/mine?buyer_user_id=app-phone-..1234&limit=30"),
    ("/api/flags?subject=phone-919000001234", "/api/flags?subject=phone-..1234"),
    ("/api/x?phone=9000001234", "/api/x?phone=..1234"),
    ("/api/x?token=verysecret&a=1", "/api/x?token=[redacted]&a=1"),
    ("/t/AbCdEfGhIjKl", "/t/AbCdEf.."),
    ("/s/tea-shop/o/AbCdEfGhIjKl", "/s/tea-shop/o/AbCdEf.."),
    ("/api/pos/businesses/biz_1a56d17fb4b249eea736/hub", "/api/pos/businesses/biz_1a56d17fb4b249eea736/hub"),
    ("/api/reels?since=2026-12-28T07:18:45", "/api/reels?since=2026-12-28T07:18:45"),
])
def test_the_server_log_holds_no_whole_number_or_key(address, shown):
    from app.services import log_safety

    assert log_safety.safe_address(address) == shown
    import server  # noqa: F401  (installs the filter)

    log = logging.getLogger("uvicorn.access")
    assert any(isinstance(f, log_safety.AccessLogSafety) for f in log.filters)
    record = logging.LogRecord("uvicorn.access", 20, "", 0, '%s - "%s %s HTTP/%s" %d', ("1.2.3.4:5", "GET", address, "1.1", 200), None)
    for f in log.filters:
        f.filter(record)
    assert shown in record.getMessage() and "919000001234" not in record.getMessage()
