"""Tuition mode (owner 2026-11-30): lessons draw small pictures the app renders (flows and bars), never AI images."""

from app.services import universal_ai_assistant_service as svc


def test_learning_rules_ask_for_drawn_flows_and_bars():
    rules = svc.OUTSIDE_SERVICES_AND_LEARNING_RULES
    assert "'>> step one -> step two" in rules and "'%% label: number'" in rules
    assert "never say you made an image" in rules


def test_card_carries_the_picture_lines_of_the_reply():
    # Owner 2026-12-01: "what is the sun" got a card answer with no picture; the card now carries them.
    from app.services import answer_card

    reply = ("The Sun is a star.\n[[more]]\n>> hydrogen -> fusion -> light and heat -> Earth in 8 minutes\n"
             "%% Sun: 109\n%% Earth: 1\n- It is about 4.6 billion years old.\n- Plants need its light.")
    card = answer_card.build(None, reply=reply, user_text="what is the sun")
    assert card["pictures"] == [">> hydrogen -> fusion -> light and heat -> Earth in 8 minutes", "%% Sun: 109",
                                "%% Earth: 1"]
    plain = answer_card.build(None, reply="The Sun is a star.\n[[more]]\n- one\n- two\n- three point here", user_text="x")
    assert plain is None or "pictures" not in plain


def test_explain_answers_must_draw_even_outside_a_lesson():
    from app.services.universal_ai_assistant_service import OUTSIDE_SERVICES_AND_LEARNING_RULES as rules

    assert "EVERY answer that explains" in rules and "even a short one-line question" in rules


def test_picture_story_lines_ride_on_the_card():
    # Owner 2026-12-01 (explainer video reference): journeys become picture stories, voiced, no video cost.
    from app.services import answer_card
    from app.services.universal_ai_assistant_service import OUTSIDE_SERVICES_AND_LEARNING_RULES as rules

    assert "PICTURE STORY" in rules and "'@@" in rules
    reply = ("Goods go by ship.\n[[more]]\n@@ 🏭 | Factory & packing | Rice and spices are packed.\n"
             "@@ 🚚 | Road | Trucks take containers to the port.\n@@ 🚢 | Sea | The ship sails to the USA.\n- more")
    card = answer_card.build(None, reply=reply, user_text="how do exports reach the USA")
    assert [p.split("|")[1].strip() for p in card["pictures"]] == ["Factory & packing", "Road", "Sea"]


def test_law_questions_get_a_plain_summary_and_boxes_explain():
    # Owner 2026-12-01 (bike mirrors chat): say what the law says in short, and every box explains, not only names.
    from app.services import answer_card
    from app.services.universal_ai_assistant_service import CARE_AND_FORM_RULES as care

    assert "LAW or RULE" in care and "SUMMARY in 2-3 plain sentences" in care and "never the whole legal text" in care
    assert "a box must EXPLAIN" in answer_card._CARD_PROMPT


def test_recipes_and_step_lessons_get_a_picture_story():
    # Owner 2026-12-01 (porota recipe + tan / cos screenshots): he got only a '>>' chip row, no slides with voice.
    from app.services import universal_ai_assistant_service as brain

    rules = " ".join(str(v) for k, v in vars(brain).items() if isinstance(v, str) and "PICTURE STORY" in v)
    assert "recipe" in rules and "whenever in doubt" in rules
