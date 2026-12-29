"""Owner 2026-12-29: an agent reads the chat's answers again, finds wrong ones before he does, and learns only after his yes."""
import dataclasses
import json
import sqlite3
import uuid
from datetime import timedelta

import pytest
from fastapi.testclient import TestClient

from app.api.app_factory import create_app
from app.services import answer_checker as ck
from app.services import answer_corrections as ac
from app.services import periodic_jobs, platform_settings

KEY = "owner-checker-" + uuid.uuid4().hex[:6]
ADMIN = {"X-ASKODOX-Admin-Key": KEY}
ME = "app-phone-9876500077"


@pytest.fixture()
def box(monkeypatch, tmp_path):
    db = str(tmp_path / "checker.db")
    monkeypatch.setenv("PODX_DATABASE_PATH", db)
    app = create_app()
    container = app.state.container
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=KEY, database_path=db))
    ac.clear_cache()
    yield container, TestClient(app), db
    platform_settings.set_source(lambda: [], key="test-over-" + uuid.uuid4().hex)
    ac.clear_cache()


def turn(db, asked="సీసీ కెమెరా కొనాలి, బడ్జెట్ 10,000 పైన", reply="మొత్తం ₹10,000. సేవ్ చేయనా?", **more):
    return ck.keep(db, ME, asked=asked, history=[{"role": "assistant", "text": "బడ్జెట్ ఎంత?"}], decision={"reply": reply, "action": "calc_bill", **more}, language="te")


def says(*checks):
    return lambda prompt, top: json.dumps({"checks": list(checks)}, ensure_ascii=False)


BAD = {"id": "A", "verdict": "wrong", "kind": "did_wrong", "why": "బడ్జెట్ చెప్తే బిల్లు చేసింది", "right_answer": "ఆ ధరలో కెమెరాలు చూపించాలి"}


@pytest.mark.parametrize("text,right", [
    ("2 కేజీ x ₹240 = ₹500", "480"), ("310 + 410 + 513 = 1,333 అవుతుంది", "1233"), ("1,000 - 250 = 700", "750"), ("3 × 1,20,000 = 3,50,000", "360000"),
])
def test_a_wrong_sum_is_found_by_code(text, right):
    assert [ck._plain(total) for _, total in ck.wrong_sums(text)] == [right]


@pytest.mark.parametrize("text", [
    "2 కేజీ x ₹240 = ₹480", "310 + 410 + 513 = 1,233", "45.5 x 123 = 5,597", "100 + 5 x 2 = 110", "1,000 - 250 = 750", "ఫోన్ 98-765 = పాతది", "18% x 500 = 90",
    "2026-12-29 = ఈ రోజు", "10,000 పైన", "12 x 100 / 5 = 240", "",
])
def test_a_right_or_unclear_sum_is_left_alone(text):
    assert ck.wrong_sums(text) == []


def test_a_wrong_sum_waits_without_any_model(box):
    _container, client, db = box
    turn(db, reply="2 కేజీ x ₹240 = ₹500")
    out = client.get("/admin/cc/answer-checks", headers=ADMIN).json()
    assert out["on"] and out["waiting"][0]["kind"] == "sum" and "480" in out["waiting"][0]["why"]


def test_the_model_finds_it_and_his_yes_teaches_the_brain(box):
    container, client, db = box
    turn(db)
    turn(db, asked="ఈ రోజు టమాటా ధర ఎంత?", reply="₹30 ఉండొచ్చు")
    assert ck.look(container, writer=says(BAD, {"id": "B", "verdict": "unsure"}), model="m") == {"looked": 2, "wrong": 1, "unsure": 1}
    row = client.get("/admin/cc/answer-checks", headers=ADMIN).json()["waiting"][0]
    assert row["about"] == "అడగనిది చేసింది"
    pf = __import__("app.api.routes.platform", fromlist=["platform"]).platform(container)
    assert not ac.lessons_for(pf, "సీసీ కెమెరా కొనాలి")  # nothing is learned before his yes
    assert client.post(f"/admin/cc/answer-checks/{row['id']}", json={"answer": "yes"}, headers=ADMIN).json() == {"state": "to_fix", "learned": True}
    assert "ఆ ధరలో కెమెరాలు" in ac.lessons_for(pf, "సీసీ కెమెరా కొనాలి")[0]
    assert client.post(f"/admin/cc/answer-checks/{row['id']}", json={"answer": "no"}, headers=ADMIN).status_code == 409
    out = client.get("/admin/cc/answer-checks", headers=ADMIN).json()
    assert not out["waiting"] and out["to_fix"][0]["id"] == row["id"] and out["week"] == {"looked": 2, "wrong": 1, "waiting": 0}
    client.post(f"/admin/cc/answer-checks/{row['id']}", json={"answer": "fixed"}, headers=ADMIN)
    assert not client.get("/admin/cc/answer-checks", headers=ADMIN).json()["to_fix"]


def test_change_uses_his_words_and_no_teaches_nothing(box):
    container, client, db = box
    turn(db)
    turn(db, asked="వేరే ప్రశ్న ఇది")
    ck.look(container, writer=says({**BAD, "kind": "fact"}, {**BAD, "id": "B"}), model="m")
    ids = {r["asked"]: r["id"] for r in client.get("/admin/cc/answer-checks", headers=ADMIN).json()["waiting"]}
    first, second = ids.pop("వేరే ప్రశ్న ఇది"), next(iter(ids.values()))
    assert client.post(f"/admin/cc/answer-checks/{first}", json={"answer": "no"}, headers=ADMIN).json() == {"state": "fine", "learned": False}
    assert client.post(f"/admin/cc/answer-checks/{second}", json={"answer": "change"}, headers=ADMIN).status_code == 422
    assert client.post(f"/admin/cc/answer-checks/{second}", json={"answer": "change", "words": "ముందు ఎన్ని కెమెరాలో అడగాలి"}, headers=ADMIN).json()["state"] == "learned"
    pf = __import__("app.api.routes.platform", fromlist=["platform"]).platform(container)
    lessons = ac.lessons_for(pf, "సీసీ కెమెరా కొనాలి")
    assert len(lessons) == 1 and "ఎన్ని కెమెరాలో" in lessons[0]


def test_no_answer_waits_and_the_money_limit_holds(box):
    container, client, db = box
    turn(db)
    assert ck.look(container, writer=lambda p, t: "", model="m")["stopped"] == "answer"
    client.put("/admin/cc/answer-checks/settings", json={"rupees_a_day": 0}, headers=ADMIN)
    asked = []
    assert ck.look(container, writer=lambda p, t: asked.append(p) or "", model="m")["stopped"] == "money" and not asked
    assert client.put("/admin/cc/answer-checks/settings", json={"rupees_a_day": 50, "on": False}, headers=ADMIN).json() == {"on": False, "rupees_a_day": 50}
    assert ck.look(container, writer=says(BAD), model="m") == {"off": True}
    client.put("/admin/cc/answer-checks/settings", json={"on": True}, headers=ADMIN)
    assert ck.look(container, writer=says(BAD), model="m")["wrong"] == 1


def test_a_wrong_without_a_reason_is_not_shown(box):
    container, _client, db = box
    turn(db)
    assert ck.look(container, writer=says({"id": "A", "verdict": "wrong", "kind": "style", "why": "x"}), model="m")["unsure"] == 1


def test_numbers_of_people_are_hidden_and_what_was_done_is_told(box):
    _container, _client, db = box
    card = {"kind": "calc_bill", "saved": False, "plain_sum": False, "total_paise": 1000000, "lines": [{"name": "మొత్తం", "amount_paise": 1000000}]}
    turn(db, asked="9876543210 కి చెప్పు", card=card)
    with sqlite3.connect(db) as conn:
        asked, did = conn.execute("SELECT asked, did FROM answer_checks").fetchone()
    assert "9876543210" not in asked and "a BILL shown" in did and "₹10000" in did


def test_only_staff_and_testers_are_kept_and_the_chat_routes_note(box, monkeypatch):
    container, client, db = box
    from app.api.routes import test_runs
    from app.services.session_tokens import issue_token

    monkeypatch.setattr(ck.threading, "Thread", lambda target, name="", daemon=True, args=(): type("Now", (), {"start": lambda self: target(*args)})())
    head = {"Authorization": f"Bearer {issue_token(ME, container.settings.session_token_secret)}"}
    ask = lambda: client.post("/api/pos/calc-bill", json={"text": "310, 410, 513 ఎంత?", "te": True}, headers=head)  # noqa: E731
    count = lambda: ck._connect(db).execute("SELECT COUNT(*) FROM answer_checks").fetchone()[0]  # noqa: E731
    assert ask().status_code == 200 and count() == 0
    test_runs._store(container).add_tester(ME)
    ask()
    assert count() == 1
    client.post("/api/in-app/assistant", json={"message": "హలో", "locale": "te"}, headers=head)
    assert count() == 2


def test_alert_quality_agent_job_days_and_deleted_account(box):
    container, client, db = box
    from app.services import company_facts as cf
    from app.services import data_notices

    turn(db, reply="2 x 240 = 500")
    found, sure = ck.found_wrong(db)
    assert found[0].view == "today" and sure("answers:wrong")
    s = cf.sheet(cf.Night(container, ck._now()), "audit")
    assert any("తప్పు 1" in f["text"] for f in s.facts)
    assert "answer_checker" in [name for name, _, _ in periodic_jobs.default_jobs()]
    assert next(r for r in data_notices.RETENTION if r["id"] == "answer_checks")["days"] == ck.KEEP_DAYS
    page = client.get("/admin/cc/today", headers=ADMIN).json()
    assert page["checker"]["waiting"] and page["agents"]["on"]
    with sqlite3.connect(db) as conn:
        ck.erase_in(conn, ME)
    assert not ck.found_wrong(db)[0]
    turn(db)
    with sqlite3.connect(db) as conn:
        conn.execute("UPDATE answer_checks SET at = ?", ((ck._now() - timedelta(days=15)).isoformat(),))
    ck.purge(db)
    assert ck.counts(db, 60)["looked"] == 0 and ck.look_soon(container) == {"waiting": 0}
