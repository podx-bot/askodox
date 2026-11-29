from app.services import answer_card, universal_ai_assistant_service as svc


def test_safety_rule_is_script_free_and_names_the_helpline():
    r = svc.PERSON_SAFETY_RULES
    assert "English letters" in r and "14416" in r and "never give amounts" in r
    assert "14416" in answer_card.SAFE_CALLS  # the card may carry the number


def test_safety_rule_is_in_the_source_of_both_prompts():
    import inspect
    src = inspect.getsource(svc)
    assert src.count("PERSON_SAFETY_RULES") >= 3  # definition + routing prompt + advice prompt
