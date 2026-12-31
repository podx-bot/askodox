"""The side follows the words (owner 2026-12-30, docs/designs/side-chips/)."""
from app.services import one_setup
from app.services import universal_ai_assistant_service as svc

ME = ["buyer_mode", "one_setup", "auto_side", "side_on_button"]
SHOP = ["seller_mode", "one_setup", "auto_side", "side_on_button"]


def test_the_brain_moves_the_side_by_itself_only_for_apps_that_follow():
    assert 'switch_mode = "seller"' in svc.app_mode_rules(ME).split("THE SIDE FOLLOWS")[1]
    assert 'switch_mode = "buyer"' in svc.app_mode_rules(SHOP).split("THE SIDE FOLLOWS")[1]
    assert "THE SIDE FOLLOWS" not in svc.app_mode_rules(["buyer_mode"]) + svc.app_mode_rules(["seller_mode"])
    assert svc.app_mode_rules(["auto_side"]) == ""
    assert svc.switch_mode_offer("seller", ME) == "seller" and svc.switch_mode_offer("seller", SHOP) is None


def test_no_way_goes_through_the_three_lines_for_a_side():
    for lang in ("te", "hi", "en"):
        way = one_setup.way("s.dues", lang, ME)
        assert "☰" not in way and "“" in way and one_setup._word(["నా బిజినెస్", "My Business"], lang) in way
        assert one_setup.way("s.dues", lang, SHOP) == one_setup.way("s.dues", lang, SHOP[:2])
        assert "☰" in one_setup.way("s.dues", lang, ME[:2])  # an older phone keeps its way
        assert "☰" in one_setup.way("set.language", lang, ME)  # settings stay under the three lines


def test_a_side_chosen_by_hand_still_gets_the_new_way():
    kept = [c for c in ME if c != "auto_side"]
    assert "THE SIDE FOLLOWS" not in svc.app_mode_rules(kept)
    assert one_setup.way("s.dues", "te", kept) == one_setup.way("s.dues", "te", ME)


def test_the_layout_told_to_the_brain():
    new, old = one_setup.prompt_block(ME), one_setup.prompt_block(ME[:2])
    assert "My Business (నా బిజినెస్) switch" in old and "My Business (నా బిజినెస్) switch" not in new
    assert "gold tab" in new and "gold tab" not in old


def test_more_abilities_than_twenty_are_taken():
    from app.api.routes.in_app_assistant import AssistantRequest

    AssistantRequest(message="hi", capabilities=[f"c{i}" for i in range(24)])


def test_a_buyer_who_has_a_shop_is_never_answered_from_its_books():
    """Owner 2026-12-30: he wanted to buy chicken and was told that his own shop has no broiler rate."""
    from app.services import ai_choice

    assert not ai_choice.unsure_of_shop({"action": "ask_side", "reply": "కొనడానికా, అమ్మడానికా?"})
    assert not ai_choice.unsure_of_shop({"action": "clarify_need", "reply": "ఎన్ని కిలోలు?", "switch_mode": "buyer"})
    assert ai_choice.unsure_of_shop({"action": "clarify_need", "reply": "ఎన్ని కిలోలు?"})
    for side in (ME, SHOP):
        assert "ask_side" in svc.app_mode_rules(side) and "= BUYING, whatever their own" in svc.app_mode_rules(side)
    assert "NEVER this card" in ai_choice.cards_block(("shop_talk", "skill", "order_rule"))
