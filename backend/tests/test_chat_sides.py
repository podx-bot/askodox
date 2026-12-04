from app.api.routes.in_app_assistant import chat_is_free_on_side
from app.services import universal_ai_assistant_service as svc


def test_me_side_chat_is_free_business_side_is_not():
    assert chat_is_free_on_side(["buyer_mode"])
    assert not chat_is_free_on_side(["seller_mode"])
    assert not chat_is_free_on_side(["buyer_mode", "seller_mode"])
    assert not chat_is_free_on_side([])


def test_me_scope_and_caution_rules_reach_the_prompt():
    assert "My Business side" in svc.app_mode_rules(["buyer_mode"])
    assert "Me side scope" in svc.app_mode_rules(["buyer_mode"])
    assert "Me side scope" not in svc.app_mode_rules(["seller_mode"])
    assert "never accuse" in svc.CAUTION_RULES
