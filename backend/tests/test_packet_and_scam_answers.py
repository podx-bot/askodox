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
