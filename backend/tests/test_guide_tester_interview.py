"""Tester work interview (design docs/designs/page-feedback 4b / 10.10): a floor of topics per tester group,
model follows up; money only ranges; badge for taking part; group only from the tester list."""
import json

from app.services.guide_session import (TESTER_FALLBACK, TESTER_KEYS, TESTER_PLAN, TESTER_RULES, GuideSessions,
                                        plan_for_tester)


def test_every_group_has_a_plan_with_fallback_questions():
    for group, keys in TESTER_PLAN.items():
        assert keys and set(keys) <= set(TESTER_KEYS), group
        assert plan_for_tester(group)[0] == "who"
    assert plan_for_tester("") == [] and plan_for_tester("boss") == []
    for key in TESTER_KEYS:
        assert TESTER_FALLBACK[key]["te"] and TESTER_FALLBACK[key]["en"]
    # Never a rating / review reward, money only as an optional range.
    assert "rating" not in json.dumps(TESTER_FALLBACK).lower()
    assert "range" in TESTER_RULES.lower() and "never promise ratings" in TESTER_RULES.lower()


def test_tester_session_follows_the_group_and_gives_the_badge(tmp_path):
    prompts = []

    def write(prompt):
        prompts.append(prompt)
        return json.dumps({"understood": True, "facts": [{"key": "note", "value": "busy mornings"}], "question": "next?"})

    g = GuideSessions(str(tmp_path / "g.db"), write_text=write)
    g.set_consent("u1", True)
    st = g.start("u1", 10, tester_group="delivery")
    assert st["plan"] == ["who", "work_day", "pricing", "fraud", "app_pages", "references"]
    assert st["current"] == "who" and st["tester_group"] == "delivery" and not st["badge"]
    assert g.status("u1", "te")["question"]
    for _ in range(4):
        g.turn("u1", "I deliver food in Vijayawada, mornings are busy", "en")
    st = g.status("u1")
    assert st["badge"] is True and "work_day" in st["done"]
    assert "early tester" in prompts[-1]
    # A normal guide session never gets the tester rules or the badge.
    g.start("u2", 10)
    g.set_consent("u2", True)
    g.turn("u2", "Ravi", "en")
    assert "early tester" not in prompts[-1] and g.status("u2")["badge"] is False


def test_skipping_the_money_topic_is_fine(tmp_path):
    g = GuideSessions(str(tmp_path / "g.db"))
    g.start("u1", 10, tester_group="shop_owner")
    g.turn("u1", "Lakshmi", "te")
    assert g.status("u1")["current"] == "work_day"
    g.turn("u1", "", "te", skip=True)
    assert g.status("u1")["current"] == "pricing"
    r = g.turn("u1", "", "te", skip=True)
    assert r["topic"] == "yield" and "pricing" in g.status("u1")["skipped"]


def test_tester_start_needs_a_tester_number():
    from fastapi.testclient import TestClient

    from app.api.routes.page_feedback import feedback
    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    client = TestClient(app)
    auth = {"Authorization": f"Bearer {issue_token('app-phone-9222222222', container.settings.session_token_secret)}"}
    resp = client.post("/api/me/guide-session/start", json={"minutes": 30, "tester": True}, headers=auth)
    assert resp.status_code == 403 and resp.json()["detail"]["code"] == "not_tester"
    feedback(container).set_group("9222222222", "buyer")
    resp = client.post("/api/me/guide-session/start", json={"minutes": 30, "tester": True, "tester_group": "tech"},
                       headers=auth)
    assert resp.status_code == 200, resp.text
    assert resp.json()["tester_group"] == "buyer" and resp.json()["plan"][1] == "work_day"
