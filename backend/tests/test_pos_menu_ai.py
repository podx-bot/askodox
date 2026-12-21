"""Owner 2026-12-18: the desk must answer from the shop's own menu, never a market price."""

import json

from app.services import pos_menu_ai, pos_menu_voice

MENU = [
    {"id": "t", "name": "Tea", "price_paise": 1000},
    {"id": "b", "name": "Biscuit", "price_paise": 500},
    {"id": "c", "name": "Coffee", "price_paise": 1500},
    {"id": "s", "name": "Samosa", "price_paise": 1500, "available": False},
]


def _writer(answer):
    seen = {}

    def write(prompt):
        seen["prompt"] = prompt
        return json.dumps(answer) if isinstance(answer, dict) else answer

    write.seen = seen
    return write


def test_two_tea_in_telugu_adds_the_shops_tea_at_its_own_price():
    w = _writer({"intent": "order", "add": [{"id": "t", "qty": 2}]})
    out = pos_menu_ai.assist("రెండు టీ", MENU, writer=w)
    assert out["add"] == [{"product_id": "t", "name": "Tea", "qty": 2, "price_paise": 1000}]
    assert "₹20" in out["reply"] and "Tea" in out["reply"]
    assert "Tea | ₹10" in w.seen["prompt"]  # the menu (with the shop's prices) reaches the model


def test_price_question_never_adds_and_says_only_the_menu_price():
    w = _writer({"intent": "price", "items": ["t"], "reply": "Tea is usually Rs 20 to Rs 30"})
    out = pos_menu_ai.assist("టీ ఎంత", MENU, writer=w)
    assert out["add"] == []
    assert "₹10" in out["reply"]
    assert "20" not in out["reply"] and "30" not in out["reply"]  # the model's market price is never said


def test_other_reply_with_a_price_is_dropped():
    w = _writer({"intent": "other", "reply": "Milk tea costs ₹25 usually"})
    out = pos_menu_ai.assist("milk tea", MENU, writer=w)
    assert "25" not in out["reply"]
    assert out["intent"] == "not_on_menu"
    assert "Tea" in out["reply"]  # reads what the shop has


def test_unknown_ids_and_finished_items_are_never_added():
    w = _writer({"intent": "order", "add": [{"id": "zzz", "qty": 1}, {"id": "s", "qty": 1}]})
    out = pos_menu_ai.assist("one samosa", MENU, te=False, writer=w)
    assert out["add"] == []
    assert "finished" in out["reply"]


def test_not_on_menu_lists_what_the_shop_has():
    w = _writer({"intent": "not_on_menu", "missing": "Idli"})
    out = pos_menu_ai.assist("ఇడ్లీ", MENU, writer=w)
    assert "Idli" in out["reply"] and "₹10" in out["reply"] and "Coffee" in out["reply"]


def test_no_model_answer_falls_back():
    assert pos_menu_ai.assist("రెండు టీ", MENU, writer=None) is None
    assert pos_menu_ai.assist("రెండు టీ", MENU, writer=_writer("")) is None
    assert pos_menu_ai.assist("రెండు టీ", MENU, writer=_writer({"intent": "fly"})) is None


def test_confirm_uses_the_cart_total():
    w = _writer({"intent": "confirm"})
    out = pos_menu_ai.assist("అంతే", MENU, cart=[{"product_id": "t", "qty": 2, "price_paise": 1000}], writer=w)
    assert out["confirm"] is True and "₹20" in out["reply"]


def test_word_matcher_price_question_is_not_an_order():
    out = pos_menu_voice.assist("tea entha", MENU)
    assert out["add"] == [] and out["intent"] == "price"
