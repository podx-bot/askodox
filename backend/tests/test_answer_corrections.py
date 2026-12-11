"""Self-correction loop (owner 2026-11-10): a reply marked wrong (button or the user's next message)
goes to staff review masked; once staff write the right answer and approve it, the brain gets it for
the same question; approved corrections are listed as regression cases; repeated brain failures
alert staff once per hour."""
import dataclasses
from datetime import datetime, timezone

from app.repositories.command_center_repository import CommandCenterRepository
from app.repositories.platform_repository import PlatformRepository
from app.services import answer_corrections, owner_alerts


def _app(monkeypatch, tmp_path, brain):
    from fastapi.testclient import TestClient
    from server import app, container

    from app.services import rate_limit

    rate_limit.reset_for_tests()
    answer_corrections.clear_cache()
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings,
                                                                   database_path=str(tmp_path / "acr.db")))
    monkeypatch.setattr(container, "platform", None, raising=False)
    monkeypatch.setattr(container, "universal_ai_assistant_service", brain)
    return TestClient(app), container


def test_content_words_ignore_glue_words_and_keep_telugu():
    assert answer_corrections.content_words("What is the price of Activa 7G in Vijayawada?") == {"activa", "vijayawada"}
    assert "ఉల్లిపాయలు" in answer_corrections.content_words("ఉల్లిపాయలు ధర ఎంత?")


def test_wrong_answer_button_typed_correction_review_then_the_brain_learns(monkeypatch, tmp_path):
    seen = []

    class Brain:
        def decide(self, message, *, history=None, locale="", location="", lessons=None, **kwargs):
            seen.append(list(lessons or []))
            # The routing AI marks a complaint about its last answer (owner 2026-12-11: never a word list).
            return {"reply": "Activa 7G is not released.", "domain": "GENERAL", "transactional": False,
                    "action": "answer", "confidence": 0.8, "entities": {}, "corrected": "wrong" in message}

    client, container = _app(monkeypatch, tmp_path, Brain())
    from app.api.routes.platform import platform

    # 1. The "Wrong answer" button: masked, no identity.
    r = client.post("/api/in-app/answer-feedback", json={
        "question": "Activa 7G launch date? call me 9876543210", "answer": "Activa 7G is not released.",
        "reason": "outdated", "locale": "en"})
    assert r.status_code == 200 and r.json()["ok"]
    # 2. The user's next message says it was wrong.
    client.post("/api/in-app/assistant", json={"message": "that's wrong, it launched", "locale": "en", "history": [
        {"role": "user", "text": "Activa 7G launch date?"}, {"role": "assistant", "text": "Activa 7G is not released."}]})
    pf = platform(container)
    rows = pf.repo.list("answer_corrections")
    assert {r["data"]["source"] for r in rows} == {"button", "typed"}
    assert all(r["status"] == "NEW" for r in rows)
    assert not any("9876543210" in str(r) for r in rows), "phone masked"
    typed = next(r["data"] for r in rows if r["data"]["source"] == "typed")
    assert typed["question"] == "Activa 7G launch date?" and "not released" in typed["answer"]

    # Nothing is learned before staff approve (a user can be wrong too).
    client.post("/api/in-app/assistant", json={"message": "When did Activa 7G launch?", "locale": "en"})
    assert seen[-1] == []

    # 3. Staff write the right answer and approve.
    row = rows[0]
    pf.resources.update("answer_corrections", row["id"], {"corrected": "Activa 7G launched; check the Honda site."},
                        actor="staff")
    pf.resources.action("answer_corrections", row["id"], "approve", actor="staff")
    answer_corrections.clear_cache()
    client.post("/api/in-app/assistant", json={"message": "When did Activa 7G launch?", "locale": "en"})
    assert seen[-1] and "Activa 7G launched" in seen[-1][0]
    # Unrelated questions carry nothing.
    client.post("/api/in-app/assistant", json={"message": "tomato price today", "locale": "en"})
    assert seen[-1] == []
    # 4. Proof list.
    assert answer_corrections.regression_cases(pf)[0]["must_follow"].startswith("Activa 7G launched")


def test_the_lesson_reaches_the_real_prompt():
    block = answer_corrections.prompt_block(["Q: Activa 7G? -> correct answer: launched"])
    assert "STAFF-CHECKED CORRECTIONS" in block and "launched" in block
    assert answer_corrections.prompt_block([]) == ""


def test_brain_failures_alert_staff_once_an_hour(monkeypatch, tmp_path):
    class Silent:
        def decide(self, message, **kwargs):
            return None

    client, container = _app(monkeypatch, tmp_path, Silent())
    from app.api.routes.platform import platform

    for _ in range(3):
        assert client.post("/api/in-app/assistant", json={"message": "hello", "locale": "en"}).json()["source"] == "fallback"
    repo = platform(container).repo
    assert owner_alerts.brain_failures(repo) == 3
    cc = CommandCenterRepository(str(tmp_path / "cc.db"))

    class CC:
        def list_staff(self):
            return [{"app_user_id": "app-phone-919811111111", "active": True, "permissions": ["demand:view"]}]

        def notify_once(self, *a, **k):
            return cc.notify_once(*a, **k)

    sent = []
    at = datetime.now(timezone.utc)
    result = owner_alerts.run(repo, CC(), at=at, notify=lambda user, **kw: sent.append(kw["title"]) or 1)
    assert result == {"alerts": 1, "pushed": 1} and "AI" in sent[0]
    assert owner_alerts.run(repo, CC(), at=at, notify=lambda *a, **k: 1) == {"alerts": 0, "pushed": 0}


def test_below_threshold_no_brain_alert(tmp_path):
    repo = PlatformRepository(str(tmp_path / "p.db"))
    repo.record_event("brain_failure", detail={"reason": "no_answer"})
    assert owner_alerts.brain_failures(repo) == 1


def test_a_complaint_in_any_wording_is_fixed_in_the_same_turn_reported_and_forgotten(monkeypatch, tmp_path):
    """Owner 2026-12-05: "idi kaadu / that's not what I asked" -> the brain re-answers at once (COMPLAINT_FIX_RULES,
    flag corrected), the old answer goes to staff review, and the library never gives the wrong answer again."""
    from app.services import universal_ai_assistant_service as brain_module
    from app.services import answer_library, live_lookup

    class Brain:
        def decide(self, message, **kwargs):
            return {"reply": "Sorry, I missed it. Tomato is about Rs 30 a kg today.", "domain": "GENERAL",
                    "transactional": False, "action": "answer", "confidence": 0.8, "entities": {},
                    "corrected": True}

    client, container = _app(monkeypatch, tmp_path, Brain())
    forgotten = []
    monkeypatch.setattr(answer_library.AnswerLibrary, "forget", lambda self, words: forgotten.append(words) or 1)
    words = "ade cheppav, nenu tomato rate adiganu"  # no word of the old list: only the brain's meaning catches it
    assert not live_lookup.is_user_correction("ade cheppav") and live_lookup.is_user_correction("idi kaadu")
    r = client.post("/api/in-app/assistant", json={"message": words, "locale": "en", "history": [
        {"role": "user", "text": "tomato rate today?"}, {"role": "assistant", "text": "Onions are Rs 40."}]})
    assert r.status_code == 200 and "Rs 30" in r.json()["reply"]
    from app.api.routes.platform import platform

    rows = platform(container).repo.list("answer_corrections")
    assert [r["data"]["source"] for r in rows] == ["typed"] and "Onions" in rows[0]["data"]["answer"]
    assert forgotten == ["tomato rate today?"]
    # The rule is in BOTH prompts (routing and advice) and says when "no" is not a complaint.
    source = open(brain_module.__file__, encoding="utf-8").read()
    assert source.count("+ COMPLAINT_FIX_RULES") == 2
    assert "NOT a complaint" in brain_module.COMPLAINT_FIX_RULES


def test_complaint_words_cover_off_topic_in_four_languages_but_not_a_plain_no():
    from app.services import live_lookup

    for said in ("idi kaadu ra", "నేను అడిగింది అది కాదు", "ఇదేంటి ఇలా చెప్తున్నావ్", "sambandham ledu",
                 "ye galat hai", "maine ye nahi poocha", "that's not what I asked", "this is off topic"):
        assert live_lookup.is_user_correction(said), said
    for said in ("కాదు", "no", "Kadapa lo tiffin", "tomato price", "not now"):
        assert not live_lookup.is_user_correction(said), said
