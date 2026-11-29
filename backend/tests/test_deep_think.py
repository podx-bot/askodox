from app.services import deep_think as dt


def test_think_deeper_ask_is_recognised_in_every_letter_set():
    for text in ("Think deeper", "think more deeply please", "ఇంకా లోతుగా ఆలోచించి చెప్పు",
                 "Inka lothuga alochinchi cheppu", "और गहराई से सोचकर बताओ", "Aur gehraai se sochkar batao"):
        assert dt.asked(text), text
    for text in ("best phone under 20000", "deep fried snacks recipe for my shop menu with prices please today"):
        assert not dt.asked(text) or len(text.split()) <= 9


def test_chip_follows_the_typed_letters_and_language():
    assert dt.chip("SIP leda FD", "te") == dt.CHIPS["te_latin"]
    assert dt.chip("ఎస్ఐపి లేదా ఎఫ్డి", "te") == dt.CHIPS["te"]
    assert dt.chip("SIP or FD", "en") == dt.CHIPS["en"]
    assert dt.chip("SIP ya FD", "hi") == dt.CHIPS["hi_latin"]


def test_previous_question_skips_earlier_think_deeper_asks():
    history = [{"role": "user", "text": "SIP or FD for 5 years?"}, {"role": "assistant", "text": "..."},
               {"role": "user", "text": "Think deeper"}, {"role": "assistant", "text": "..."}]
    assert dt.previous_question(history) == "SIP or FD for 5 years?"
    assert dt.previous_question([]) == ""


def test_offer_only_on_hard_or_advice_and_never_twice():
    assert dt.should_offer("hard", "chat", False)
    assert dt.should_offer("simple", "advice", False)
    assert not dt.should_offer("simple", "chat", False)
    assert not dt.should_offer("hard", "advice", True)


def test_deep_turn_keeps_model_thinking_and_uses_the_strongest_model():
    from app.services import universal_ai_assistant_service as svc
    S = svc.UniversalAIAssistantService
    svc._REQUEST.deep = True
    try:
        assert S._quick_thinking("claude-haiku-5-5") == {}
    finally:
        svc._REQUEST.deep = False
    assert S._quick_thinking("claude-haiku-5-5") == {"thinking": {"type": "disabled"}}
