from app.services import answer_card, universal_ai_assistant_service as svc


def test_safety_rule_is_script_free_and_names_the_helpline():
    r = svc.PERSON_SAFETY_RULES
    assert "English letters" in r and "14416" in r and "never give amounts" in r
    assert "14416" in answer_card.SAFE_CALLS  # the card may carry the number


def test_safety_rule_is_in_the_source_of_both_prompts():
    import inspect
    src = inspect.getsource(svc)
    assert src.count("PERSON_SAFETY_RULES") >= 3  # definition + routing prompt + advice prompt


def test_care_and_form_rules_in_both_prompts():
    import inspect
    r = svc.CARE_AND_FORM_RULES
    assert "1098" in r and "same script" in r.lower() and "never state a dose" in r
    assert inspect.getsource(svc).count("CARE_AND_FORM_RULES") >= 3


def test_romanized_reply_and_draft_first_rules():
    import inspect
    assert "ENGLISH LETTERS" in svc.ROMANIZED_REPLY_RULES
    assert "Never answer a writing request with questions only" in svc.DRAFT_FIRST_RULES and "1098" in svc.DRAFT_FIRST_RULES
    assert inspect.getsource(svc).count("DRAFT_FIRST_RULES") >= 3


def test_plain_answer_is_trimmed_to_the_asked_lines():
    from app.services.answer_card import trim_to_length as t
    four = "Happy birthday Amma!\nYou are my world.\nThank you for all.\nLove you always."
    assert t(four, "2").count("\n") == 1
    translated = '"Please pay by Friday" means: **దయచేసి శుక్రవారం నాటికి చెల్లించండి.**\n\n## వివరాలు\n- more'
    assert "## " not in t(translated, "1")
    letter = "Here is the letter:\n\n## Letter\nDear Sir,\nI need leave."
    assert t(letter, "short") == letter
    assert t(four, "") == four


def test_romanized_rule_is_skipped_when_a_language_is_named():
    from app.services import romanized_language as rl
    assert rl.names_a_language("Translate 'Please pay by Friday' into Telugu.")
    assert rl.names_a_language("'Please pay by Friday' ni Telugu loki anuvadinchandi.")
    assert rl.names_a_language("Write a short poem about rain in Telugu style.")
    assert not rl.names_a_language("nenu ika bathakalani ledu")


def test_named_language_gets_native_script_rule():
    assert "native script" in svc.CARE_AND_FORM_RULES and "translation" in svc.CARE_AND_FORM_RULES


def test_translation_ask_gets_native_script_line():
    r = svc._reply_language_rule("te", "'Please pay by Friday' ni Telugu loki anuvadinchandi.")
    assert "own native script" in r and "WRITTEN IN ENGLISH LETTERS" not in r
    assert "own native script" in svc._reply_language_rule("en", "Translate 'Please pay by Friday' into Telugu.")
    assert "WRITTEN IN ENGLISH LETTERS" in svc._reply_language_rule("te", "nenu ika bathakalani ledu")


def test_native_script_fix_rewrites_latin_translation_once():
    calls = []

    class Fake(svc.UniversalAIAssistantService):
        def __init__(self):
            pass

        def write_text(self, prompt, *, max_tokens=1024):
            calls.append(prompt)
            return "దయచేసి శుక్రవారం లోపు చెల్లించండి."

    f = Fake()
    assert "శుక్రవారం" in f._native_script_fix("Dayachesi Shukravaram lopu chellinchandi.",
                                                 "Translate 'Please pay by Friday' into Telugu.")
    native = "దయచేసి చెల్లించండి."
    assert f._native_script_fix(native, "Translate this into Telugu") == native
    assert f._native_script_fix("Hello", "how are you") == "Hello"
    assert len(calls) == 1


def test_script_match_keeps_native_script_when_a_language_was_asked():
    from app.services import script_match
    te = "దయచేసి శుక్రవారం లోపు చెల్లించండి."
    assert not script_match.mismatch("Translate 'Please pay by Friday' into Telugu.", te)
    assert not script_match.mismatch("'Please pay by Friday' ni Telugu loki anuvadinchandi.", te)
    assert script_match.mismatch("sign in lo OTP raavatledu enduku", te)


def test_a_number_of_things_is_never_cut_as_lines():
    """Owner phone 2026-12-15: "నా షాప్ కి మంచి పేరు 3 చెప్పు" showed one name of three."""
    from app.services import ai_choice, answer_card as ac

    names = "మూడు పేర్లు ఇవి.\n1. శ్రీ చికెన్ హౌస్\n2. ఫ్రెష్ మటన్\n3. ఊరి చికెన్\nనా పిక్: మొదటిది."
    assert ac.trim_to_length(names, "3") == names
    behind = "నా పిక్: మొదటిది.\n[[more]]\n- ఒకటి\n- రెండు\n- మూడు"
    assert ac.trim_to_length(behind, "3") == behind
    assert ac.trim_to_length("One.\nTwo.\nThree.\nFour.", "2") == "One.\nTwo."
    assert "3 names" in ai_choice.prompt_block([])


def test_the_question_is_not_repeated_as_the_first_line():
    from app.services import answer_card as ac

    asked = "నా షాప్ కి మంచి పేరు 3 చెప్పు"
    assert ac.without_echo("నా షాప్\u200cకి మంచి పేరు 3 చెప్పు\n1. శ్రీ చికెన్", asked) == "1. శ్రీ చికెన్"
    assert ac.without_echo(asked, asked) == asked
    assert ac.without_echo("పేర్లు ఇవి:\n1. శ్రీ", asked) == "పేర్లు ఇవి:\n1. శ్రీ"


def test_the_person_is_always_addressed_with_respect():
    """Owner phone 2026-12-15: the answer said "నీ షాప్‌కి"."""
    rules = svc.CARE_AND_FORM_RULES
    assert "మీ / మీరు (never నీ / నువ్వు)" in rules and "आप" in rules and "one spelling" in rules
