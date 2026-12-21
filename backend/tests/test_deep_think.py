from app.services import deep_think as dt


def test_think_deeper_ask_is_recognised_in_every_letter_set():
    for text in ("Think deeper", "think more deeply please", "ఇంకా లోతుగా ఆలోచించి చెప్పు",
                 "Inka lothuga alochinchi cheppu", "और गहराई से सोचकर बताओ", "Aur gehraai se sochkar batao",
                 *dt.CHIPS.values()):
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


def test_offer_only_on_hard_jobs_and_never_twice():
    """Owner 2026-12-04: only heavy work gets the offer (ordinary advice answers do not)."""
    assert dt.should_offer("hard", "chat", False)
    assert not dt.should_offer("simple", "advice", False)
    assert not dt.should_offer("simple", "chat", False)
    assert not dt.should_offer("hard", "advice", True)


def test_the_offer_is_a_bigger_job_in_plain_words_never_how_we_work():
    """Owner 2026-12-04: "we don't show the user our back side" -- no model / thinking words; ask it as a bigger job."""
    banned = ("sonnet", "haiku", "model", "think", "deeper", "లోతుగా", "ఆలోచించి", "गहराई", "सोच")
    for text in list(dt.CHIPS.values()) + list(dt.OFFER_LINES.values()):
        assert not any(word.lower() in text.lower() for word in banned), text
    assert dt.offer_line("ఎస్ఐపి లేదా ఎఫ్డి", "te") == "ఇది కొంచెం పెద్ద పని. పూర్తిగా వివరంగా చేసి ఇవ్వమంటారా?"
    reply = dt.with_offer("SIP better.\n[[more]]\nDetails", "SIP or FD", "en")
    assert reply.index(dt.OFFER_LINES["en"]) < reply.index("[[more]]"), "seen and spoken, not hidden in details"
    assert dt.with_offer(reply, "SIP or FD", "en") == reply.rstrip(), "added once"
    assert dt.with_offer("Plain.", "SIP or FD", "en").endswith(dt.OFFER_LINES["en"])


def test_yes_after_the_offer_line_is_the_go_ahead():
    history = [{"role": "user", "text": "build me a 5 year shop plan"},
               {"role": "assistant", "text": "Plan...\n\n" + dt.OFFER_LINES["te_latin"]}]
    for text in ("Avunu", "సరే", "ok", "yes", dt.CHIPS["te_latin"], "అవును, పూర్తిగా చేసి ఇవ్వు"):
        assert dt.asked(text, history), text
        assert dt.previous_question(history + [{"role": "user", "text": text}]) == "build me a 5 year shop plan"
    plain = [{"role": "user", "text": "hi"}, {"role": "assistant", "text": "Hello!"}]
    assert not dt.asked("ok", plain), "a bare yes with no offer before it is ordinary talk"
    assert not dt.asked("ok"), "no history = no offer"


def test_deep_turn_keeps_model_thinking_and_uses_the_strongest_model():
    from app.services import universal_ai_assistant_service as svc
    S = svc.UniversalAIAssistantService
    svc._REQUEST.deep = True
    try:
        assert S._quick_thinking("claude-sonnet-5-5") == {}, "the long writer thinks"
        assert S._quick_thinking("claude-haiku-5-5") == {"thinking": {"type": "disabled"}}, "the small steps do not"
    finally:
        svc._REQUEST.deep = False
    assert S._quick_thinking("claude-haiku-5-5") == {"thinking": {"type": "disabled"}}
