"""Owner 2027-01-02: a mistake that was found and put right is asked again, so that it does not come back unseen."""
import json
import sqlite3
from datetime import timedelta

import pytest

from app.services import answer_again as ag
from app.services import answer_checker as ck
from app.services import answer_corrections as ac
from app.services import data_notices, ops_alerts, periodic_jobs
from tests.test_answer_checker import ADMIN, ME, box, turn  # noqa: F401

CAPITAL = {"asked": "ఆంధ్రప్రదేశ్ రాజధాని ఏది?", "reply": "చెన్నై"}


def wrong_one(db, kind="fact", **words):
    row = turn(db, **{**CAPITAL, **words})
    with ck._connect(db) as conn:
        conn.execute("UPDATE answer_checks SET state = 'wrong', kind = ?, why = 'తప్పు', right_answer = 'అమరావతి' WHERE id = ?", (kind, row))
    return row


def says(*verdicts):
    left = list(verdicts)
    return lambda prompt, top: json.dumps({"verdict": left.pop(0) if len(left) > 1 else left[0], "why": "ఎందుకంటే"})


def brain(reply="అమరావతి", seen=None):
    def ask(case):
        (seen if seen is not None else []).append(case)
        return {"reply": reply, "action": "answer"}
    return ask


def states(db):
    with ag._connect(db) as conn:
        return {r["id"]: r["state"] for r in conn.execute("SELECT * FROM answer_again")}


def soon(db):
    with ag._connect(db) as conn:
        conn.execute("UPDATE answer_again SET due_at = '2000'")


def test_his_yes_makes_a_case_and_it_is_asked_with_the_talk(box):  # noqa: F811
    container, client, db = box
    seen = []
    client.post(f"/admin/cc/answer-checks/{wrong_one(db)}", json={"answer": "yes"}, headers=ADMIN)
    assert ag.run(container, ask=brain(seen=seen), writer=says("good")) == {"asked": 1, "good": 1}
    assert seen[0]["question"] == CAPITAL["asked"] and seen[0]["talk"][0]["text"] == "బడ్జెట్ ఎంత?"
    assert ag.run(container, ask=brain(), writer=says("good")) == {"asked": 0}  # not before tomorrow
    again = client.get("/admin/cc/answer-checks", headers=ADMIN).json()["again"]
    assert again["cases"] == again["good"] == 1 and not again["back"]


def test_back_needs_two_and_closes_by_itself(box):  # noqa: F811
    container, client, db = box
    client.post(f"/admin/cc/answer-checks/{wrong_one(db)}", json={"answer": "yes"}, headers=ADMIN)
    assert ag.run(container, ask=brain("చెన్నై"), writer=says("back", "good"))["good"] == 1  # one slip
    soon(db)
    assert ag.run(container, ask=brain("చెన్నై"), writer=says("back"))["back"] == 1
    page = client.get("/admin/cc/answer-checks", headers=ADMIN).json()["again"]["back"]
    assert page[0]["answer"] == "చెన్నై" and page[0]["right_answer"] == "అమరావతి"
    assert ag.found_back(db)[0][0].view == "today"
    assert client.get("/admin/cc/company-agents/work", headers=ADMIN).json()["back"]
    soon(db)
    ag.run(container, ask=brain(), writer=says("good"))
    assert not ag.found_back(db)[0]


def test_an_app_fault_waits_for_the_repair(box):  # noqa: F811
    container, client, db = box
    row = wrong_one(db, kind="did_wrong")
    client.post(f"/admin/cc/answer-checks/{row}", json={"answer": "yes"}, headers=ADMIN)
    assert ag.run(container, ask=brain(), writer=says("good")) == {"asked": 0}
    client.post(f"/admin/cc/answer-checks/{row}", json={"answer": "fixed"}, headers=ADMIN)
    assert ag.run(container, ask=brain(), writer=says("good"))["good"] == 1


def test_older_corrections_come_in_and_rejected_ones_go_out(box):  # noqa: F811
    from app.api.routes.platform import platform

    container, _client, db = box
    pf = platform(container)
    made = [pf.resources.create(ac.RESOURCE, {"summary": q[:80], "question": q, "answer": "x", "corrected": "y", "scope": scope}, actor="t")
            for q, scope in (("Activa 7G price?", ""), ("Call [contact hidden]?", ""), ("rule", "everyone"))]
    for r in made:
        pf.resources.action(ac.RESOURCE, r["id"], "approve", actor="t")
    ag.run(container, ask=brain(), writer=says("cannot"))
    assert states(db) == {made[0]["id"]: "cannot"}
    pf.resources.action(ac.RESOURCE, made[0]["id"], "reject", actor="t")
    ag.run(container, ask=brain(), writer=says("good"))
    assert states(db) == {}


def test_a_wrong_sum_is_seen_by_code(box):  # noqa: F811
    container, client, db = box
    client.post(f"/admin/cc/answer-checks/{wrong_one(db)}", json={"answer": "yes"}, headers=ADMIN)
    assert ag.run(container, ask=brain("2 x 240 = 500"), writer=says("good"))["back"] == 1


def test_money_limit_silence_and_a_broken_brain_lose_nothing(box, monkeypatch):  # noqa: F811
    container, client, db = box
    client.post(f"/admin/cc/answer-checks/{wrong_one(db)}", json={"answer": "yes"}, headers=ADMIN)

    def broken(case):
        raise RuntimeError("no net")

    assert ag.run(container, ask=broken, writer=says("good"))["no_answer"] == 1
    assert list(states(db).values()) == ["new"]
    soon(db)
    monkeypatch.setattr(ag, "MOST_PAISE", 1e9)
    assert ag.run(container, ask=brain(), writer=says("good"))["stopped"] == "money"
    assert list(states(db).values()) == ["new"]
    assert ag.run(container, ask=None, writer=says("good")) == {"no_model": True}


def test_the_real_brain_gets_the_lesson_and_no_person(box, monkeypatch):  # noqa: F811
    container, client, db = box
    client.post(f"/admin/cc/answer-checks/{wrong_one(db)}", json={"answer": "yes"}, headers=ADMIN)
    got = {}

    class Brain:
        any_model = True

        def decide(self, message, **more):
            got.update(more, message=message)
            return {"reply": "అమరావతి", "action": "answer"}

    monkeypatch.setattr(container, "universal_ai_assistant_service", Brain())
    assert ag.run(container, writer=says("good"))["good"] == 1
    assert "అమరావతి" in got["lessons"][0] and "user_memory" not in got and "chat_cards" not in got and got["history"]


def test_job_days_and_deleted_account(box):  # noqa: F811
    container, client, db = box
    client.post(f"/admin/cc/answer-checks/{wrong_one(db)}", json={"answer": "yes"}, headers=ADMIN)
    assert "answer_again" in [name for name, _, _ in periodic_jobs.default_jobs()]
    assert next(r for r in data_notices.RETENTION if r["id"] == "answer_again")["days"] == ag.KEEP_DAYS
    with sqlite3.connect(db) as conn:
        ag.erase_in(conn, ME)
    assert ag.run(container, ask=brain(), writer=says("good")) == {"asked": 0}  # the list does not bring it back
    with ag._connect(db) as conn:
        row = conn.execute("SELECT * FROM answer_again").fetchone()
        assert (row["question"], row["talk"], row["user_id"], row["state"]) == ("", "[]", "", "over")
