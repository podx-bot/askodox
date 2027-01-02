from app.services import romanized_reading as rr, universal_ai_assistant_service as svc


class _Resp:
    def __init__(self, code, body):
        self.status_code, self._b = code, body

    def json(self):
        return self._b


def test_reads_tenglish_into_telugu_script_once_and_caches():
    calls = []

    def post(url, json, headers, timeout):
        calls.append(json)
        return _Resp(200, {"transliterated_text": "కొత్త టిఫిన్ సెంటర్ కి 8 పేర్లు సూచించండి"})

    text = "kotta tiffin centre ki 8 perlu suchinchandi"
    assert rr.language_of(text, "te") == "te"
    assert rr.language_of("please tell me the best phone", "te") is None
    out = rr.read("k", text, "te", post=post)
    assert "కొత్త" in out and calls[0]["target_language_code"] == "te-IN"
    assert rr.read("k", text, "te", post=post) == out and len(calls) == 1
    assert "UNDERSTAND" in rr.prompt_block(out) and "కొత్త" in rr.prompt_block(out)


def test_no_call_for_english_native_script_no_key_or_errors():
    def boom(*a, **k):
        raise AssertionError("must not call")

    assert rr.read("k", "where is the nearest bank", post=boom) == ""
    assert rr.read("k", "కొత్త టిఫిన్", post=boom) == ""
    assert rr.read("", "nenu ika bathakalani ledu", post=boom) == ""
    assert rr.read("k", "naaku oka manchi phone kavali bro", post=lambda *a, **k: _Resp(429, {})) == ""
    assert rr.prompt_block("") == ""


def test_brain_accepts_reading_in_both_prompts():
    import inspect
    src = inspect.getsource(svc)
    assert src.count("romanized_reading.prompt_block(reading)") == 2
    assert "reading" in inspect.signature(svc.UniversalAIAssistantService.decide).parameters


def test_the_words_and_the_guess_go_together_and_the_words_win():
    """Live server 2027-01-02: "ee roju enta ammanu" (how much did I sell today) was guessed as something else, and only the guess was given."""
    block = rr.prompt_block(rr.both("ఈ రోజు ఎంత అమ్మాను", "how much is it today"))
    assert "ఈ రోజు ఎంత అమ్మాను" in block and "how much is it today" in block and "that line is right" in block
    assert rr.prompt_block(rr.both("", "deep freezer")).startswith("WHAT THE PERSON MEANS") and "QUICK GUESS" not in rr.prompt_block(rr.both("", "deep freezer"))
    assert "QUICK GUESS" not in rr.prompt_block(rr.both("ఈ రోజు", "")) and rr.both("", "") == ""


def test_read_beside_the_hearing_and_again_when_it_was_another_language():
    asked = []

    def post(url, json, headers, timeout):
        asked.append(json["target_language_code"])
        return _Resp(200, {"transliterated_text": {"te-IN": "ఈ వారం ఎంత", "hi-IN": "आज कितना"}[json["target_language_code"]]})

    assert rr.Reading("k", "ee vaaram entha ammanu", "te", post=post).result("te") == "ఈ వారం ఎంత" and asked == ["te-IN"]
    asked.clear()
    assert rr.Reading("k", "dukan bikri kitna hua", "te", post=post).result("hi") == "आज कितना" and asked[-1] == "hi-IN"
    assert rr.Reading("", "ee vaaram entha ammanu", "te", post=post).result("te") == ""
    assert rr.Reading("k", "where is the nearest bank", "te", post=post).result("en") == ""
