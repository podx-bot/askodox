"""Owner 2026-12-22: "I bought goods, upload this bill in my chicken and mutton shop" with the bill photo in the chat was
only talked about. The job now opens: a card on newer apps, the camera page on older ones."""
from types import SimpleNamespace

import pytest

from app.api.routes import in_app_assistant as route
from app.services import ai_choice, chat_actions

CAPS = [chat_actions.CAPABILITY, "phase1_only", "chat_cards", "skill_cards", "purchase_bill_card"]
PHOTO = "Attachment facts: Type: DOCUMENT\nSri Traders bill"


def _payload(message="ఈ బిల్లు నా షాప్‌లో అప్‌లోడ్ చెయ్యి", history=(), caps=CAPS):
    return SimpleNamespace(message=message, history=[SimpleNamespace(role="user", text=t) for t in history],
                           capabilities=caps)


def _act(action, payload, **extra):
    out = route._purchase_by_action({"action": action, "reply": "x", **extra}, payload, "బిల్లు", "te")
    return (out.get("app_action") or {}).get("key")


@pytest.mark.parametrize("action", ["record_stock_in", "enter_purchase_bill", "upload_supplier_bill",
                                    "add_purchase", "save_supplier_invoice"])
def test_the_brains_own_job_name_opens_the_bill_even_when_the_photo_came_earlier(action):
    assert _act(action, _payload(history=[f"ఇది చూడు\n{PHOTO}", "సరే"])) == "shop_purchase_bill"
    assert _act(action, _payload(f"ఎక్కించు\n{PHOTO}")) == "shop_purchase_bill"


def test_stock_with_no_photo_opens_stock_and_talk_opens_nothing():
    assert _act("record_stock_in", _payload()) == "shop_stock_in"
    selfie = "Attachment facts: Type: OTHER\nA man smiling"
    assert _act("record_stock_in", _payload("10 kg onions came", history=[selfie])) == "shop_stock_in"
    for talk in ("explain_attachment", "show_purchases", "explain_steps", "", "compare_stock", "create_purchase_order", "record_stock_out",
                 "add_stock_to_watchlist", "record_stock_trade"):
        assert _act(talk, _payload(PHOTO)) is None
    assert _act("record_stock_in", _payload(PHOTO, caps=["phase1_only"])) is None  # app without actions
    assert _act("record_stock_in", _payload(PHOTO), chat_card="skill") is None  # the AI already chose a card


def test_an_older_app_gets_its_camera_page_instead_of_a_card_it_cannot_draw():
    decision = {"action": "x", "chat_card": "skill", "entities": {"skill": "shop_purchase_bill"}}
    old = route._purchase_by_action(dict(decision), _payload(caps=CAPS[:-1]), "", "te")
    assert old["chat_card"] == "" and old["app_action"]["route"] == "/my-shop/camera-work"
    assert route._purchase_by_action(dict(decision), _payload(), "", "te") == decision


def test_the_brain_is_told_about_the_job_on_both_sides():
    assert "shop_purchase_bill" in ai_choice.cards_block(("skill",))
    assert "shop_purchase_bill" in chat_actions.prompt_block(chat_actions.PHASE1_KEYS)


def test_the_page_guide_opens_the_jobs_page_when_asked_to_do_it():
    pages = [route.GuidePageIn(key="s.purchases", name="కొనుగోళ్లు"), route.GuidePageIn(key="s.details", name="వివరాలు")]
    block = route._guide_pages_block(pages)
    assert "ASK YOU TO DO" in block and "never the shop details" in block
