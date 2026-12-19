"""Phone test 2026-12-19, questions 51-60 (gold hallmark card, rent redo, page names)."""
from app.services import fraud_awareness, universal_ai_assistant_service as brain
from app.services.fraud_awareness_te import TE


def test_every_english_fraud_card_line_has_telugu():
    lines = [c["name"] for c in fraud_awareness.CHANNELS.values()] + list(fraud_awareness.GENERAL_EVIDENCE)
    for s in fraud_awareness.SCHEMES:
        lines += [s["how_it_works"], s["normal_practice"], *s["verify"], s["consequence"], s["safer"]]
    missing = [line for line in lines if line not in TE]
    assert not missing, missing


def test_telugu_card_has_no_english_sentence():
    card = fraud_awareness.scheme("counterfeit_goods", "te")
    shown = card["verify"] + [r["name"] for r in card["report"]] + [card["safer_alternative"]]
    assert all("Check the" not in line and "file a consumer" not in line for line in shown)
    assert fraud_awareness.scheme("counterfeit_goods", "en")["verify"][0].startswith("Check the serial")


def test_new_number_redoes_the_whole_answer_and_pages_named_in_reply_language():
    text = brain.CONCRETE_LANGUAGE_RULES
    assert "give the WHOLE answer again at once" in text and "never ask which part" in text
    assert "బాకీ గుర్తులు" in text


def test_english_two_word_chips_leave_a_telugu_reply():
    from app.services import reply_suggestions as rs

    reply = "ఇరవై ఐదు వేల లోపు TV లు ఇవి."
    chips = ["Compare top 2", "Cheapest option", "Nearby shops", "Show more", "దగ్గర షాపులు", "Samsung Galaxy"]
    assert rs.one_script(chips, reply) == ["దగ్గర షాపులు", "Samsung Galaxy"]


def test_a_new_number_is_never_a_redo_of_the_old_question():
    assert "gives a NEW number or fact and asks to redo" in brain.PLANNER_PROMPT
