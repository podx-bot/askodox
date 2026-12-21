"""Owner test 2026-12-17 21:44: "show cookers under 1500" -> three questions, no option. The real turns replayed."""
from app.services import universal_ai_assistant_service as brain

GOOD = ("Take a 5 litre one for a family of four. About Rs 1,000 to 1,500 gets a good one. "
        "Check the ISI mark and the warranty.")


def _svc(monkeypatch, *answers):
    svc = brain.UniversalAIAssistantService(None, api_key="", model="", http_client=object(), anthropic_api_key="a")
    prompts, left = [], list(answers)
    monkeypatch.setattr(svc, "_plan", lambda *a, **k: {"search": False, "level": "simple", "steps": 0, "queries": []})
    monkeypatch.setattr(svc, "_live_grounding", lambda *a, **k: (None, ""))
    monkeypatch.setattr(svc, "_needs_lookup", lambda *a, **k: True)  # one routing call at a time in this test
    monkeypatch.setattr(svc, "_decision_json", lambda prompt, *a, **k: (prompts.append(prompt), left.pop(0))[1])
    monkeypatch.setattr(svc, "write_text", lambda prompt, max_tokens=0: GOOD)
    return svc, prompts


def _answer(**over):
    return {"reply": "How many people do you cook for?", "domain": "PRODUCT", "transactional": True,
            "action": "search_products", "confidence": 0.9, "entities": {"subject": "pressure cooker"},
            "state": {"facts": {"item": "pressure cooker", "budget_max": "1500"}, "unknown_critical": ["size"]},
            "search_ready": False, "next_question": "How many people do you cook for?", **over}


ASKED = [{"role": "user", "text": "Show pressure cookers under 1500"},
         {"role": "assistant", "text": "They come under 1500. How many people do you cook for? Then I can suggest."}]


def test_thing_and_budget_known_shows_the_options(monkeypatch):
    svc, _ = _svc(monkeypatch, _answer())
    out = svc.decide("Show pressure cookers under 1500", locale="en", capabilities=["suggestions"])
    assert out["search_ready"] is True and out["search_subject"] == "pressure cooker" and "?" not in out["reply"]


def test_only_the_thing_named_still_gets_one_question(monkeypatch):
    svc, _ = _svc(monkeypatch, _answer(state={"facts": {"item": "fridge"}}, entities={"subject": "fridge"}))
    out = svc.decide("I want a fridge", locale="en", capabilities=["suggestions"])
    assert out["search_ready"] is False and "?" in out["reply"]


def test_show_any_after_our_question_keeps_the_need(monkeypatch):
    lost = {"reply": "Which item do you want?", "domain": "UNKNOWN", "transactional": False, "action": "clarify_need",
            "confidence": 0.6, "entities": {}, "search_ready": False, "next_question": "Which item do you want?"}
    svc, prompts = _svc(monkeypatch, lost, _answer())
    out = svc.decide("show any", locale="en", capabilities=["suggestions"], history=ASKED)
    assert len(prompts) == 2 and "Show pressure cookers under 1500" in prompts[1].split("THE NEED OF THIS TALK")[1]
    assert out["search_ready"] is True and out["search_subject"] == "pressure cooker"


def test_never_a_third_question(monkeypatch):
    svc, _ = _svc(monkeypatch, _answer(state={"facts": {"item": "pressure cooker"}}))
    history = ASKED + [{"role": "user", "text": "any"}, {"role": "assistant", "text": "Which size do you want?"}]
    out = svc.decide("in pressure cooker", locale="en", capabilities=["suggestions"], history=history)
    assert out["search_ready"] is True


def test_options_on_screen_are_left_alone(monkeypatch):
    svc, _ = _svc(monkeypatch, _answer())
    out = svc.decide("home delivery please", locale="en", capabilities=["suggestions"], history=ASKED,
                     searched_for={"subject": "pressure cooker"})
    assert out["search_ready"] is False


def test_a_bare_promise_is_not_an_answer(monkeypatch):
    """Real-model run 2026-12-17: ready, but the reply only repeated the request."""
    svc, _ = _svc(monkeypatch)
    facts = {"item": "pressure cooker", "budget_max": "1500"}
    assert svc._buying_answer("I will show pressure cookers under Rs 1,500.", "cookers under fifteen hundred", [], "en",
                              [], "", facts) == GOOD
    helpful = "For five people take a 7 kg one."
    assert svc._buying_answer(helpful, "washing machine under 10000", [], "en", [], "", {"people": "5"}) == helpful
