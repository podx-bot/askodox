"""What is said of an answer (services/aloud.py): shorter, never misleading."""
from app.services import aloud, care_talk, counter_talk, demand_talk, join_talk, shop_talk, shopkeeper_talk


def test_a_short_answer_is_said_whole():
    assert aloud.spoken("ఒక్క టీ ₹10. తీసుకుంటారా?") == "ఒక్క టీ ₹10. తీసుకుంటారా?"


def test_a_long_answer_keeps_its_start_the_money_and_the_question():
    text = ("మంచి ఎంపిక చేశారండి. ఇది ఇంట్లో రోజూ వాడుకోవడానికి చాలా బాగా సరిపోతుంది. ఉతకడం కూడా సులభం, రంగు పోదని కంపెనీ చెప్తుంది. "
            "ధర ₹1,200. ఇది ఇవ్వమంటారా?")
    said = aloud.spoken(text)
    assert said == "మంచి ఎంపిక చేశారండి. ధర ₹1,200. ఇది ఇవ్వమంటారా?"
    assert len(said) < len(text) / 2


def test_danger_medicine_and_warnings_are_never_cut():
    for text in ("వెంటనే 108 కి ఫోన్ చేయండి. " + "కంగారు పడకండి, పక్కన ఎవరైనా ఉంటే పిలవండి. " * 4,
                 "డాక్టర్ రాసిన మందు ఇది. " + "భోజనం తర్వాత వేసుకోవాలి అని రాశారు. " * 4,
                 "Never tell the OTP to anyone. " + "The person at the door asks for it only then. " * 4):
        assert aloud.spoken(text) == text.strip()


def test_every_talk_has_the_same_rule_about_length():
    for rules in (shopkeeper_talk.SYSTEM, counter_talk.RULES, shop_talk.SYSTEM, demand_talk.SYSTEM, join_talk.SYSTEM, care_talk.SYSTEM):
        assert aloud.SAY_LITTLE in rules and "ne to three short spoken" not in rules
