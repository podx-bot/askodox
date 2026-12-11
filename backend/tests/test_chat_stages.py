"""Chat status line (owner 2026-12-10, docs/designs/chat-status-line): the stream says a REAL long step starts --
never a step that is not running, never an unknown name, never at the cost of the answer."""
from __future__ import annotations

import json

from app.services import chat_stages, voice_tags


def _lines(response):
    return [json.loads(line) for line in response.text.splitlines() if line.strip()]


def test_only_known_steps_are_sent_and_a_failing_listener_never_breaks_anything():
    seen = []
    chat_stages.send(seen.append, "web")
    chat_stages.send(seen.append, "invented")
    chat_stages.send(None, "web")

    def broken(name):
        raise RuntimeError("down")

    chat_stages.send(broken, "draw")  # swallowed
    assert seen == ["web"]
    chat_stages.bind(seen.append)
    chat_stages.say("make_file")
    chat_stages.bind(None)
    chat_stages.say("draw")
    assert seen == ["web", "make_file"]


def test_the_voice_tag_wrapper_keeps_the_stage_callback():
    seen = []

    def on_text(piece):
        pass

    on_text.stage = seen.append
    voice_tags.wrap_on_text(on_text).stage("web")
    assert seen == ["web"]


def test_web_is_said_only_right_before_a_real_search(monkeypatch):
    from app.services.universal_ai_assistant_service import UniversalAIAssistantService

    class _Research:
        def research(self, query, limit=5):
            order.append("search")
            return {"sources": []}

    svc = UniversalAIAssistantService(None, api_key="", model="", http_client=object(), anthropic_api_key="a",
                                      research_service=_Research())
    order = []
    monkeypatch.setattr(svc, "_decision_json", lambda *a, **k: {
        "reply": "Gold is about ₹12,500 a gram today.", "domain": "GENERAL", "transactional": False,
        "action": "answer_live_info", "confidence": 0.9, "entities": {}})

    def run(plan, words):
        order.clear()
        monkeypatch.setattr(svc, "_plan", lambda *a, **k: plan)

        def on_text(piece):
            pass

        on_text.stage = lambda name: order.append(("stage", name))
        svc.decide(words, locale="en", on_text=on_text)
        return list(order)

    got = run({"search": True, "query": "gold price today", "level": "simple"}, "gold price today")
    assert ("stage", "web") in got and got.index(("stage", "web")) < got.index("search")
    monkeypatch.setattr(svc, "_needs_lookup", lambda *a, **k: False)
    got = run({"search": False, "query": "", "level": "simple"}, "tell me a joke")
    assert ("stage", "web") not in got and "search" not in got


class _Stager:
    def decide(self, message, *, history=None, locale="", location="", on_text=None, **_):
        if on_text is not None and getattr(on_text, "stage", None):
            on_text.stage("web")
            on_text.stage("nope")
        if on_text is not None:
            on_text("Here it is.")
        return {"reply": "Here it is.", "domain": "GENERAL", "transactional": False, "action": "answer_live_info",
                "confidence": 0.9}


def test_the_stream_route_sends_the_stage_event_and_drops_unknown_names(monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "universal_ai_assistant_service", _Stager(), raising=False)
    events = _lines(TestClient(app).post("/api/in-app/assistant/stream", json={"message": "gold rate", "locale": "en"}))
    stages = [e for e in events if e["type"] == "stage"]
    assert stages == [{"type": "stage", "stage": "web"}]
    assert [e["type"] for e in events][-1] == "final"
