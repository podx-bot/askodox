"""Night agent (owner 2026-11-29): learns from people's corrections in batches; staff approve; an approved general
rule reaches every answer."""
import dataclasses
import json

from app.services import answer_corrections, correction_agent


def _pf(monkeypatch, tmp_path):
    from server import container
    from app.api.routes.platform import platform

    answer_corrections.clear_cache()
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings,
                                                                   database_path=str(tmp_path / "agent.db")))
    monkeypatch.setattr(container, "platform", None, raising=False)
    return platform(container)


def test_no_model_call_until_three_new_reports(monkeypatch, tmp_path):
    pf = _pf(monkeypatch, tmp_path)
    answer_corrections.report(pf, question="kotta tiffin centre ki 8 perlu", answer="Kottayam lo...", source="typed")

    def boom(prompt):
        raise AssertionError("must not call")

    assert correction_agent.run(pf, boom)["called"] is False


def test_drafts_and_a_general_rule_then_staff_approve_reaches_every_answer(monkeypatch, tmp_path):
    pf = _pf(monkeypatch, tmp_path)
    qs = ["kotta tiffin centre ki 8 perlu", "manchi pustakam cheppu", "chinna shop ki logo idea"]
    ids = [answer_corrections.report(pf, question=q, answer="wrong town guess", source="typed")["id"] for q in qs]

    def writer(prompt):
        assert "kotta tiffin" in prompt
        return json.dumps({"drafts": [{"id": ids[0], "answer": "Kotha Ruchulu, Udayam Tiffins ... call 9876543210"}],
                           "patterns": [{"name": "English-letter word read as a place",
                                         "rule": "Read an English-letter word as an ordinary word of the person's "
                                                 "language first, never as a town or brand.", "ids": ids},
                                        {"name": "too few", "rule": "x", "ids": ids[:1]}]})

    out = correction_agent.run(pf, writer)
    assert out == {"reports": 3, "called": True, "drafts": 1, "patterns": 1}
    rows = pf.repo.list("answer_corrections")
    first = next(r for r in rows if r["id"] == ids[0])["data"]
    assert first["agent_seen"] == "yes" and "Kotha Ruchulu" in first["agent_draft"]
    assert "9876543210" not in first["agent_draft"], "masked"
    rule = next(r for r in rows if r["data"].get("source") == "agent")
    assert rule["status"] == "NEW" and rule["data"]["scope"] == "everyone"
    # Not live before staff approve.
    assert not any("General lesson" in l for l in answer_corrections.lessons_for(pf, "anything else"))
    pf.repo.update(rule["id"], actor="staff", action="approve", status="APPROVED")
    answer_corrections.clear_cache()
    lessons = answer_corrections.lessons_for(pf, "naaku oka phone kavali")
    assert any(l.startswith("General lesson") and "ordinary word" in l for l in lessons)
    # Seen reports are not sent again.
    assert correction_agent.run(pf, writer)["called"] is False
