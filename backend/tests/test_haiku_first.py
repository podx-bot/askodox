"""The switch ASKODOX_AUTO_STRONG_MODEL=no (off since 2027-01-02). Owner 2026-12-02 ("Haiku best for us, run everything on it; deep only with permission"): every chat answer and
every photo read goes to Haiku first. A bigger model runs only after the person taps "think deeper"."""
import pytest

from app.services import universal_ai_assistant_service as svc
from app.services import universal_image_service as img


class _Resp:
    def __init__(self, body, status=200):
        self._body, self.status_code = body, status

    def json(self):
        return self._body

    def raise_for_status(self):
        if self.status_code >= 400:
            raise RuntimeError(self.status_code)


class _ChatHttp:
    def __init__(self, level):
        self.level = level
        self.models = []

    def post(self, url, *, headers=None, json=None, timeout=None):
        prompt = svc.UniversalAIAssistantService.content_text((json or {}).get("messages", [{}])[0].get("content", ""))
        planning = "You plan ONE turn of ASKODOX" in prompt
        self.models.append(((json or {}).get("model"), "plan" if planning else "answer"))
        if planning:
            text = __import__("json").dumps({"search": False, "query": "", "level": self.level})
        elif "Return ONLY the JSON object" in prompt:
            text = __import__("json").dumps({"reply": "ok", "domain": "GENERAL", "transactional": False,
                                             "action": "chat", "confidence": 0.9, "entities": {}})
        else:
            text = "answer"
        return _Resp({"content": [{"type": "text", "text": text}]})


def _brain(level):
    return svc.UniversalAIAssistantService(
        delegate=None, api_key="", model="", http_client=_ChatHttp(level),
        anthropic_api_key="sk-ant", anthropic_model="claude-haiku-5-5", anthropic_reasoning_model="claude-sonnet-5-5")


@pytest.fixture(autouse=True)
def _default_policy(monkeypatch):
    monkeypatch.setenv("ASKODOX_AUTO_STRONG_MODEL", "no")
    monkeypatch.delenv("ANTHROPIC_HARD_MODEL", raising=False)


@pytest.mark.parametrize("level", ["simple", "medium", "hard"])
def test_every_level_is_answered_by_haiku(level):
    brain = _brain(level)
    brain.decide("razorpay ఎందుకు ఓపెన్ అవ్వట్లేదు", locale="te")
    used = {model for model, _kind in brain.http.models}
    assert used == {"claude-haiku-5-5"}, brain.http.models


def test_written_answers_use_haiku_unless_think_deeper():
    brain = _brain("hard")
    svc._REQUEST.deep = False
    assert brain._model_for("hard", answer=True) == "claude-haiku-5-5"
    assert brain._model_for("medium", answer=True) == "claude-haiku-5-5"
    svc._REQUEST.deep = True
    try:
        assert brain._model_for("simple", answer=True) == "claude-sonnet-5-5"
    finally:
        svc._REQUEST.deep = False


def test_a_bigger_job_pays_the_strong_model_once_only_for_the_long_answer():
    """Owner 2026-12-16: the costly model ran twice (reading the question, ~Rs 9, then the answer)."""
    from app.services import askodox_self, deep_think

    brain = _brain("hard")
    prompts = []
    post = brain.http.post

    def spy(url, *, headers=None, json=None, timeout=None):
        prompts.append((json["model"], svc.UniversalAIAssistantService.content_text(json["messages"][0]["content"])))
        return post(url, headers=headers, json=json, timeout=timeout)

    brain.http.post = spy
    history = [{"role": "user", "text": "5 లక్షల లోన్ తీసుకుని షాపు పెట్టాలా?"}, {"role": "assistant", "text": "ఆలోచించండి."}]
    out = brain.decide(deep_think.CHIPS["te"], locale="te", history=history)
    strong = [p for model, p in prompts if model == "claude-sonnet-5-5"]
    assert len(strong) == 1 and out["deep"] is True and out["reply"].startswith("answer")
    assert askodox_self.prompt_block() not in strong[0]
    svc._REQUEST.deep = False


def test_without_the_switch_the_model_is_chosen_by_itself(monkeypatch):
    monkeypatch.delenv("ASKODOX_AUTO_STRONG_MODEL")
    brain = _brain("hard")
    svc._REQUEST.deep = False
    assert brain._model_for("hard", answer=True) == "claude-sonnet-5-5"
    assert brain._model_for("simple") == "claude-haiku-5-5"


class _PhotoHttp:
    def __init__(self, text):
        self.text = text
        self.calls = []

    def post(self, url, *, headers=None, json=None, timeout=None):
        self.calls.append((url, (json or {}).get("model"), len((json or {}).get("messages", [{}])[0].get("content", []))))
        return _Resp({"content": [{"type": "text", "text": self.text}]})


class _Gemini:
    def __init__(self):
        self.asked = 0

        class _Models:
            def generate_content(inner, **kwargs):
                self.asked += 1
                return type("R", (), {"text": '{"items": [{"name": "from gemini"}]}'})()

        self.models = _Models()


def _reader(text, gemini=None):
    return img.UniversalImageService(
        api_key="", model="", pending_repository=None, live_capture_service=None, client=gemini,
        http_client=_PhotoHttp(text), anthropic_api_key="sk-ant", anthropic_model="claude-haiku-5-5")


def test_photo_reads_ask_haiku_first_with_every_picture():
    gemini = _Gemini()
    reader = _reader('{"items": [{"name": "idli"}]}', gemini)
    payload, calls = reader.analyze_with_prompt([(b"a", "image/jpeg"), (b"b", "image/png")], "Read the menu.",
                                                max_models=2)
    assert payload == {"items": [{"name": "idli"}]}
    assert calls == 1 and gemini.asked == 0
    assert reader.http.calls[0][1] == "claude-haiku-5-5"
    assert reader.http.calls[0][2] == 3, "two pictures + the words in ONE call"


def test_gemini_only_when_haiku_read_nothing():
    gemini = _Gemini()
    reader = _reader("sorry, cannot read", gemini)
    payload, _calls = reader.analyze_with_prompt([(b"a", "image/jpeg")], "Read the menu.", max_models=1)
    assert payload == {"items": [{"name": "from gemini"}]}
    assert gemini.asked == 1


def test_video_still_goes_to_gemini_and_callers_can_skip_haiku():
    gemini = _Gemini()
    reader = _reader('{"items": []}', gemini)
    reader.analyze_with_prompt([(b"v", "video/mp4")], "Study the clip.", max_models=1)
    assert reader.http.calls == [] and gemini.asked == 1
    reader.analyze_with_prompt([(b"a", "image/jpeg")], "Count.", max_models=1, claude=False)
    assert reader.http.calls == [] and gemini.asked == 2


def test_only_words_are_written_again_never_a_card_a_search_or_a_question_back():
    brain = _brain("medium")
    base = {"domain": "GENERAL", "transactional": False, "action": "chat"}
    assert brain._plain_answer(base) and brain._plain_answer({**base, "action": "advise"}) and brain._plain_answer({**base, "action": "explain_term"})
    for other in ({"transactional": True}, {"domain": "PRODUCT"}, {"action": "clarify_need"}, {"action": "open_page"}, {"action": "answer_app_question"},
                  {"make": "poster"}, {"chat_card": "skill"}, {"app_action": "money"}, {"unsafe": "x"}):
        assert not brain._plain_answer({**base, **other}), other


def test_the_writer_thinks_first_and_the_reader_does_not(monkeypatch):
    monkeypatch.delenv("ASKODOX_AUTO_STRONG_MODEL")
    brain = _brain("medium")
    sent = []
    post = brain.http.post
    brain.http.post = lambda url, **kw: (sent.append(kw["json"]), post(url, **kw))[1]
    brain.decide("టర్మ్ ఇన్సూరెన్స్ అంటే ఏంటి", locale="te")
    assert {m["model"]: m.get("thinking") for m in sent} == {"claude-haiku-5-5": {"type": "disabled"}, "claude-sonnet-5-5": None}
    assert [m.get("output_config") for m in sent if "sonnet" in m["model"]] == [{"effort": "low"}]
