"""Voice test guide (owner 2026-12-05): testers run the printed sheet inside the app; results reach the server.

Staff add tester numbers (not staff themselves), testers may turn Test Mode on and send results, customers cannot,
notes are masked, a run belongs to the phone that started it, readers need qa:view."""
import dataclasses
import uuid

import pytest
from fastapi.testclient import TestClient

from app.repositories.command_center_repository import CommandCenterRepository
from app.services import rate_limit
from app.services import test_runs as tr
from app.services.session_tokens import issue_token

OWNER_KEY = "owner-tr-" + uuid.uuid4().hex[:6]
OWNER = {"X-ASKODOX-Admin-Key": OWNER_KEY}


@pytest.fixture()
def api(monkeypatch, tmp_path):
    from server import app, container

    rate_limit.reset_for_tests()
    settings = dataclasses.replace(container.settings, admin_seed_key=OWNER_KEY,
                                   database_path=str(tmp_path / "tr.db"))
    monkeypatch.setattr(container, "settings", settings)
    monkeypatch.setattr(container, "command_center_repository", CommandCenterRepository(str(tmp_path / "cc.db")),
                        raising=False)
    monkeypatch.setattr(container, "test_diagnostics_store", None, raising=False)
    monkeypatch.setattr(container, "test_runs_store", None, raising=False)
    yield TestClient(app), container


def bearer(container, phone):
    return {"Authorization": "Bearer " + issue_token(f"app-phone-{phone}", container.settings.session_token_secret)}


def make_staff(client, phone):
    made = client.post("/admin/cc/staff", headers=OWNER, json={"name": "QA person", "role": "qa_staff"}).json()
    assert client.patch(f"/admin/cc/staff/{made['id']}", headers=OWNER, json={"phone": phone}).status_code == 200
    return made


def run_body(run_id="run-abc123", results=None):
    return {"run_id": run_id, "batch": "1", "tester_name": "Sujatha", "phone_model": "Xiaomi Redmi Note 12",
            "android": "14", "network": "Jio", "app_version": "1920",
            "results": results if results is not None else [
                {"no": 1, "result": "pass", "seconds": 95},
                {"no": 4, "result": "fail", "seconds": 300, "screen": "/",
                 "notes": [{"step": 1, "text": "జవాబు 40 సెకన్లు పట్టింది, call 9876543210", "screen": "/",
                            "at": "2026-12-05T16:01:00+05:30"}]},
                {"no": 99, "result": "pass"}, {"no": 2, "result": "maybe"}]}


def test_scripts_are_public_and_hold_the_ten_tests_of_batch_1(api):
    client, _ = api
    data = client.get("/api/test-scripts").json()
    first = data["batches"][0]
    assert first["id"] == "1" and [t["no"] for t in first["tests"]] == list(range(1, 11))
    for test in first["tests"]:
        assert test["steps"] and test["expect_te"] and test["title_te"]
        assert all(step["te"] and step["en"] for step in test["steps"])


def test_customer_cannot_test_staff_adds_a_tester_who_then_can(api):
    client, container = api
    customer = bearer(container, "9800000001")
    assert client.get("/api/me/tester", headers=customer).json() == {"allowed": False, "staff": False, "tester": False, "new_look": False, "plans_shown": False}
    assert client.post("/api/test-runs", headers=customer, json=run_body()).status_code == 403
    assert client.post("/api/me/testers", headers=customer, json={"phone": "9800000002"}).status_code == 403

    make_staff(client, "9800000009")
    staff = bearer(container, "9800000009")
    assert client.get("/api/me/tester", headers=staff).json()["staff"] is True
    added = client.post("/api/me/testers", headers=staff,
                        json={"phone": "+91 98000 00002", "name": "Ramu", "level": "low"}).json()
    assert added["tester"] == {"last4": "0002", "name": "Ramu", "level": "low"}
    assert "9800000002" not in str(added)

    tester = bearer(container, "9800000002")
    assert client.get("/api/me/tester", headers=tester).json() == {"allowed": True, "staff": False, "tester": True, "new_look": False, "plans_shown": False}
    # The tester may turn Test Mode on now (before: staff numbers only).
    assert client.get("/api/me/test-mode", headers=tester).json()["allowed"] is True
    assert client.put("/api/me/test-mode", headers=tester, json={"enabled": True}).json()["enabled"] is True
    assert client.put("/api/me/test-mode", headers=customer, json={"enabled": True}).status_code == 403

    assert client.delete("/api/me/testers/0002", headers=staff).status_code == 200
    assert client.get("/api/me/tester", headers=tester).json()["allowed"] is False


def test_results_saved_masked_idempotent_and_read_by_staff_only(api):
    client, container = api
    make_staff(client, "9800000009")
    staff = bearer(container, "9800000009")
    client.post("/api/me/testers", headers=staff, json={"phone": "9800000002"})
    tester = bearer(container, "9800000002")

    saved = client.post("/api/test-runs", headers=tester, json=run_body()).json()
    assert saved == {"run_id": "run-abc123", "saved": 2}  # test 99 and result "maybe" dropped
    # Same test again = updated, not a second row.
    again = client.post("/api/test-runs", headers=tester,
                        json=run_body(results=[{"no": 4, "result": "pass", "seconds": 120}])).json()
    assert again["saved"] == 1

    assert client.get("/admin/cc/test-runs").status_code in (401, 403)
    runs = client.get("/admin/cc/test-runs", headers=OWNER).json()["items"]
    assert runs[0]["run_id"] == "run-abc123" and runs[0]["counts"] == {"pass": 2, "fail": 0, "skip": 0}
    run = client.get("/admin/cc/test-runs/run-abc123", headers=OWNER).json()
    assert run["tester_name"] == "Sujatha" and run["phone_model"] == "Xiaomi Redmi Note 12"
    assert [r["test_no"] for r in run["results"]] == [1, 4]
    assert run["results"][1]["title_te"].startswith("Home")
    assert run["user_ref"] and "9800000002" not in str(run)


def test_notes_are_masked_and_a_run_belongs_to_one_phone(api):
    client, container = api
    make_staff(client, "9800000009")
    staff = bearer(container, "9800000009")
    client.post("/api/me/testers", headers=staff, json={"phone": "9800000002"})
    tester = bearer(container, "9800000002")
    client.post("/api/test-runs", headers=tester, json=run_body(run_id="run-mask01"))
    run = client.get("/admin/cc/test-runs/run-mask01", headers=OWNER).json()
    note = run["results"][1]["notes"][0]
    assert note["step"] == 1 and "జవాబు" in note["text"] and "9876543210" not in note["text"]
    # Another number cannot write into this run.
    assert client.post("/api/test-runs", headers=staff, json=run_body(run_id="run-mask01")).status_code == 403


def test_clean_result_bounds():
    numbers = {1, 2}
    assert tr.clean_result({"no": "2", "result": "SKIP", "seconds": -5}, numbers)["seconds"] == 0
    assert tr.clean_result({"no": 3, "result": "pass"}, numbers) is None
    long = tr.clean_result({"no": 1, "result": "fail", "notes": [{"text": "x" * 2000, "step": 99}]}, numbers)
    assert len(long["notes"][0]["text"]) == tr.MAX_NOTE_CHARS and long["notes"][0]["step"] == 50


def test_the_new_look_goes_to_the_owner_first_then_by_a_list(api, monkeypatch):
    """Owner 2026-12-27 (docs/designs/new-look): only his phone until he says yes; widened by a variable, no app patch."""
    client, container = api
    owner, friend = bearer(container, "9800000001"), bearer(container, "9800000002")
    look = lambda who: client.get("/api/me/tester", headers=who).json()["new_look"]  # noqa: E731
    monkeypatch.delenv("ASKODOX_NEW_LOOK_PHONES", raising=False)
    monkeypatch.delenv("ASKODOX_OWNER_PHONE", raising=False)
    assert look(owner) is False and look(friend) is False
    monkeypatch.setenv("ASKODOX_OWNER_PHONE", "+91 98000 00001")
    assert look(owner) is True and look(friend) is False
    monkeypatch.setenv("ASKODOX_NEW_LOOK_PHONES", "9800000002, ")
    assert look(owner) is True and look(friend) is True
    monkeypatch.setenv("ASKODOX_NEW_LOOK_PHONES", "all")
    assert look(bearer(container, "9800000003")) is True
