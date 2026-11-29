from app.services import script_match


class _Service:
    def __init__(self, answer: str):
        self.answer = answer
        self.calls = 0

    def write_text(self, prompt: str, *, max_tokens: int = 1024) -> str:
        self.calls += 1
        return self.answer


TELUGU_REPLY = "అవును, ఇంటర్నెట్ లేకుండా చాలా ఫీచర్లు పని చేస్తాయి.\n\n## Steps\n- యాప్ ఓపెన్ చేయండి\n[[more]]\nవివరాలు ఇక్కడ ఉన్నాయి."
LATIN_REPLY = "Avunu, internet lekunda chala features pani chestayi.\n\n## Steps\n- App open cheyandi\n[[more]]\nVivaralu ikkada unnayi."


def test_native_answer_to_english_letters_is_a_mismatch():
    assert script_match.mismatch("internet lekunda app panichestunda?", TELUGU_REPLY)


def test_matching_script_or_native_question_or_bare_ok_is_left_alone():
    assert not script_match.mismatch("internet lekunda app panichestunda?", LATIN_REPLY)
    assert not script_match.mismatch("ఇంటర్నెట్ లేకుండా యాప్ పనిచేస్తుందా?", TELUGU_REPLY)
    assert not script_match.mismatch("ok", TELUGU_REPLY)
    assert not script_match.mismatch("2", TELUGU_REPLY)


def test_rewrite_is_used_only_when_clean():
    service = _Service(LATIN_REPLY)
    assert script_match.rewrite(service, "internet lekunda app panichestunda?", TELUGU_REPLY) == LATIN_REPLY
    assert service.calls == 1


def test_no_model_call_when_scripts_already_match():
    service = _Service(LATIN_REPLY)
    assert script_match.rewrite(service, "internet lekunda app panichestunda?", LATIN_REPLY) == LATIN_REPLY
    assert service.calls == 0


def test_unclean_rewrite_keeps_the_first_answer():
    for bad in ("", "అవును ఇంకా తెలుగులోనే ఉంది " * 5, "Avunu.", LATIN_REPLY.replace("[[more]]", "")):
        service = _Service(bad)
        assert script_match.rewrite(service, "internet lekunda app panichestunda?", TELUGU_REPLY) == TELUGU_REPLY


def test_tags_must_survive_the_rewrite():
    first = "[risk] మోసం కావచ్చు, OTP చెప్పకండి, లింక్ నొక్కకండి, బ్యాంక్ కి కాల్ చేయండి."
    ok = "[risk] Mosam kavachchu, OTP cheppakandi, link nokkakandi, bank ki call cheyandi."
    assert script_match.rewrite(_Service(ok), "otp adigaaru ivvocha", first) == ok
    assert script_match.rewrite(_Service(ok.replace("[risk] ", "")), "otp adigaaru ivvocha", first) == first


def test_a_few_native_words_inside_an_english_letter_answer_also_mismatch():
    mixed = "Chennai ki parcel pampadaniki courier options ఉన్నాయి. Destination kuda cheppandi."
    assert script_match.mismatch("repu Chennai ki parcel pampali.", mixed)
    assert not script_match.mismatch("repu Chennai ki parcel pampali.", "Chennai ki parcel pampadaniki courier options unnayi.")
