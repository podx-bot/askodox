

def test_skill_cards_match_the_app_and_only_reach_sellers_whose_app_draws_them():
    import re
    from pathlib import Path

    from app.services import ai_choice

    dart = (Path(__file__).resolve().parents[2] / "lib/features/home/presentation/skill_cards.dart").read_text()
    keys = set(re.findall(r"'(\w+)'", re.search(r"askodoxSkillCardKeys = <String>\{([^}]*)\}", dart).group(1)))
    assert keys == set(ai_choice.SKILL_CARD_KEYS)
    from app.services import chat_actions

    # The shop link and today's post are cards only: no page button for them in the chat.
    assert keys - {"shop_link", "shop_post"} <= set(chat_actions._BY_KEY)
    seller = ["chat_cards", "seller_mode", "skill_cards"]
    assert "skill" in ai_choice.allowed_cards(seller, signed_in=True)
    assert "skill" not in ai_choice.allowed_cards(["chat_cards", "seller_mode"], signed_in=True)  # older app
    assert "skill" not in ai_choice.allowed_cards(["chat_cards", "buyer_mode", "skill_cards"], signed_in=True)
    assert "skill" not in ai_choice.allowed_cards(seller, signed_in=False)
    assert "entities.skill" in ai_choice.cards_block(("skill",))


def test_marketing_cards_only_for_apps_that_draw_them():
    from app.services import ai_choice

    old, new = ["chat_cards", "skill_cards", "seller_mode"], ["chat_cards", "skill_cards", "marketing_cards", "seller_mode"]
    before, now = (ai_choice.allowed_cards(c, signed_in=True) for c in (old, new))
    assert "send_offer to" not in ai_choice.cards_block(before) and "send_offer to" in ai_choice.cards_block(now)
    assert "skill_marketing" not in ai_choice.cards_block(now)
    for cards, want in ((before, ""), (now, "send_offer")):
        data = {"chat_card": "skill", "entities": {"skill": "send_offer"}}
        chose, entities = ai_choice.read(data, cards), {"skill": "send_offer"}
        ai_choice.settle_skill(chose, data, entities, cards)
        assert chose["chat_card"] == ("skill" if want else "")
    assert "skill_marketing" not in ai_choice.allowed_cards(new, signed_in=False)


def test_old_bills_and_gst_cards_only_for_apps_that_draw_them():
    from app.services import ai_choice

    old = ["chat_cards", "skill_cards", "marketing_cards", "seller_mode"]
    before, now = (ai_choice.allowed_cards(c, signed_in=True) for c in (old, [*old, "history_cards"]))
    assert "shop_bills to" not in ai_choice.cards_block(before) and "shop_bills to" in ai_choice.cards_block(now)
    assert "skill_history" not in ai_choice.cards_block(now)
    for key in ai_choice.HISTORY_KEYS:
        for cards, want in ((before, ""), (now, "skill")):
            data = {"chat_card": "skill", "entities": {"skill": key}}
            chose = ai_choice.read(data, cards)
            ai_choice.settle_skill(chose, data, {"skill": key}, cards)
            assert chose["chat_card"] == want
