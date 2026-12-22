

def test_skill_cards_match_the_app_and_only_reach_sellers_whose_app_draws_them():
    import re
    from pathlib import Path

    from app.services import ai_choice

    dart = (Path(__file__).resolve().parents[2] / "lib/features/home/presentation/skill_cards.dart").read_text()
    keys = set(re.findall(r"'(\w+)'", re.search(r"askodoxSkillCardKeys = <String>\{([^}]*)\}", dart).group(1)))
    assert keys == set(ai_choice.SKILL_CARD_KEYS)
    from app.services import chat_actions

    assert keys <= set(chat_actions._BY_KEY)
    seller = ["chat_cards", "seller_mode", "skill_cards"]
    assert "skill" in ai_choice.allowed_cards(seller, signed_in=True)
    assert "skill" not in ai_choice.allowed_cards(["chat_cards", "seller_mode"], signed_in=True)  # older app
    assert "skill" not in ai_choice.allowed_cards(["chat_cards", "buyer_mode", "skill_cards"], signed_in=True)
    assert "skill" not in ai_choice.allowed_cards(seller, signed_in=False)
    assert "entities.skill" in ai_choice.cards_block(("skill",))
