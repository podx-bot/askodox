"""Owner test 2026-12-17 (questions 1-3): letters chip, scam verdict first, a packet photo is a plain answer."""
import json

from fastapi.testclient import TestClient

from app.services import answer_card as ac
from app.services import read_script
from app.services import universal_ai_assistant_service as brain


def test_letters_chip_when_only_the_answer_shows_the_language():
    reply = "Pressure cooker kosam, \u20b91500 lopu manchi options unnaayi. Mee kutumbaniki 5 lit cooker saripothundi"
    assert read_script.offer("1500 rupayala lopu pressure cooker chupinchu", "te", reply) == read_script.CHIPS["te"]
    assert read_script.offer("Show me pressure cookers under 1500", "te",
                             "Here are good cookers under 1500. A 5 litre one suits four people.") == ""
    assert read_script.offer("\u0c15\u0c41\u0c15\u0c4d\u0c15\u0c30\u0c4d", "te", reply) == ""


def test_rules_say_verdict_first_and_printed_price_is_the_price():
    assert "FIRST words are the verdict" in brain.DRAFT_FIRST_RULES and "1930" in brain.DRAFT_FIRST_RULES
    assert "MRP" in brain.PRINTED_PRICE_RULES and "never call it uncertain" in brain.PRINTED_PRICE_RULES


def _photo(monkeypatch, card):
    from server import app, container

    class _Brain:
        any_model = True

        def decide(self, message, **kwargs):
            return {"reply": "Sunfeast Glucose biscuits. MRP Rs 10.\n- No shop may charge more than the printed price.",
                    "domain": "GENERAL", "transactional": False, "action": "explain_attachment", "confidence": 0.9,
                    "entities": {}, "suggestions": []}

        def split_app_context(self, message):
            return message, "", False

        def attachment_facts_of(self, message):
            return "Type: PRODUCT. Price visible: INR 10"

        def write_text(self, prompt, max_tokens=1024):
            return json.dumps(card)

    monkeypatch.delenv("ASKODOX_ANSWER_CARD", raising=False)
    monkeypatch.setattr(container, "universal_ai_assistant_service", _Brain())
    return TestClient(app).post("/api/in-app/assistant", json={
        "message": "what is this", "locale": "en", "capabilities": ["suggestions", "answer_card"]}).json()


def test_only_a_judged_photo_gets_the_risk_card(monkeypatch):
    plain = _photo(monkeypatch, {"kind": "answer", "headline": "Rs 10"})
    if plain["source"] != "universal_ai":  # ai.assistant flag off in this DB
        return
    assert plain["card"] is None and "MRP Rs 10" in plain["reply"]
    judged = _photo(monkeypatch, {"kind": "check", "headline": "Do not pay", "risk": "danger"})
    assert judged["card"]["risk"] == "danger"
    assert ac.KINDS == ("answer", "check")


def test_typed_letters_are_never_a_choice():
    assert not read_script.really_asked("1500 rupayala lopu pressure cooker chupinchu")
    assert not read_script.really_asked("50000 phone 999 esthamani message vachindhi konacha")
    for said in ("telugu lo rayi", "naku english lo chadavadam radu", "తెలుగు అక్షరాల్లో చెప్పు", "हिंदी में लिखो"):
        assert read_script.really_asked(said)


def test_over_budget_never_leads_the_cards():
    from app.services.result_orchestrator import _usefulness

    over = {"price": 2499, "destination_url": "https://s.in/p/cooker-10l", "segment": "deals", "budget_fit": "over"}
    unknown = {"price": None, "destination_url": "https://s.in/search?q=x", "segment": "deals", "budget_fit": "unknown"}
    within = {"price": 1299, "destination_url": "https://s.in/p/cooker-5l", "segment": "online", "budget_fit": "within"}
    assert sorted([over, unknown, within], key=lambda r: _usefulness(r, False)) == [within, unknown, over]


def test_thin_buying_answer_is_written_again_once():
    svc = brain.UniversalAIAssistantService.__new__(brain.UniversalAIAssistantService)
    calls = []
    svc.write_text = lambda prompt, max_tokens=0: calls.append(prompt) or (
        "Take a 5 litre one for a family of four. About Rs 1,000 to 1,500 gets a good one. Check the ISI mark and the warranty.")
    out = svc._buying_answer("I am looking. Is it 5 litre?", "cooker under 1500", [], "en", [], "")
    assert out.startswith("Take a 5 litre") and len(calls) == 1
    full = "Take a 5 litre one. " * 10
    assert svc._buying_answer(full, "x", [], "en", [], "") == full.strip() and len(calls) == 1
    svc.write_text = lambda prompt, max_tokens=0: ""
    assert svc._buying_answer("Is it 5?", "x", [], "en", [], "") == "Is it 5?"


def test_the_whole_turn_gives_a_buying_answer(monkeypatch):
    """The production turn of 2026-12-17 11:52: action search_products, ready, reply = a promise + a question."""
    svc = brain.UniversalAIAssistantService(None, api_key="", model="", http_client=object(), anthropic_api_key="a")
    monkeypatch.setattr(svc, "_plan", lambda *a, **k: {"search": False, "level": "simple", "steps": 0, "queries": []})
    monkeypatch.setattr(svc, "_live_grounding", lambda *a, **k: (None, ""))
    monkeypatch.setattr(svc, "_decision_json", lambda *a, **k: {
        "reply": "I am looking in your budget. Is it 5 litre? Then I will show.", "domain": "PRODUCT", "transactional": True,
        "action": "search_products", "confidence": 0.9, "entities": {"subject": "pressure cooker"},
        "search_ready": True, "next_question": None, "search_subject": "pressure cooker"})
    good = ("Take a 5 litre steel one for a family of four. About Rs 1,000 to 1,500 gets a good one. "
            "Check the ISI mark and a 5 year warranty.")
    monkeypatch.setattr(svc, "write_text", lambda prompt, max_tokens=0: good)
    out = svc.decide("Show pressure cookers under 1500", locale="en", capabilities=["suggestions"])
    assert out["reply"].startswith("Take a 5 litre") and out["search_ready"] is True
