"""Photo reader provider order (owner 2026-11-29): Claude first, OpenAI second, Gemini third.
No network: every provider is a fake."""
import json
import types

from app.services.universal_image_service import UniversalImageService

GOOD = {"subject": "washing machine", "confidence": 0.9}


class FakeResponse:
    def __init__(self, payload=None, status=200):
        self._payload = payload or {}
        self.status_code = status

    def raise_for_status(self):
        if self.status_code >= 400:
            raise RuntimeError(f"HTTP {self.status_code}")

    def json(self):
        return self._payload


class FakeHttp:
    def __init__(self, anthropic=None, openai=None):
        self.anthropic = anthropic  # None = succeed with GOOD, "fail" = raise
        self.openai = openai
        self.urls = []

    def post(self, url, headers=None, json=None, timeout=None):  # noqa: A002 - httpx keyword
        self.urls.append(url)
        if "anthropic" in url:
            if self.anthropic == "fail":
                raise RuntimeError("anthropic down")
            return FakeResponse({"content": [{"type": "text", "text": json_text(GOOD)}]})
        if self.openai == "fail":
            raise RuntimeError("openai down")
        return FakeResponse({"output_text": json_text(GOOD)})


def json_text(payload):
    return json.dumps(payload)


class FakeGemini:
    def __init__(self):
        self.calls = 0
        self.models = types.SimpleNamespace(generate_content=self._generate)

    def _generate(self, **kwargs):
        self.calls += 1
        return types.SimpleNamespace(text=json.dumps(GOOD))


def service(http, gemini=None):
    return UniversalImageService(
        api_key="", model="", pending_repository=None, live_capture_service=None,
        client=gemini, openai_api_key="openai-test", openai_model="gpt-5",
        http_client=http, anthropic_api_key="anthropic-test", anthropic_model="claude-haiku-5-5",
    )


def test_claude_answers_first_and_the_others_are_not_called():
    http = FakeHttp()
    gemini = FakeGemini()
    payload = service(http, gemini)._analyze_multi_ai(b"\xff\xd8jpeg", "image/jpeg", None)
    assert payload["subject"] == "washing machine"
    assert http.urls == ["https://api.anthropic.com/v1/messages"]
    assert gemini.calls == 0


def test_openai_is_second_when_claude_fails():
    http = FakeHttp(anthropic="fail")
    gemini = FakeGemini()
    payload = service(http, gemini)._analyze_multi_ai(b"\xff\xd8jpeg", "image/jpeg", None)
    assert payload["subject"] == "washing machine"
    assert http.urls == ["https://api.anthropic.com/v1/messages", "https://api.openai.com/v1/responses"]
    assert gemini.calls == 0


def test_gemini_is_third_when_claude_and_openai_fail():
    http = FakeHttp(anthropic="fail", openai="fail")
    gemini = FakeGemini()
    payload = service(http, gemini)._analyze_multi_ai(b"\xff\xd8jpeg", "image/jpeg", None)
    assert payload["subject"] == "washing machine"
    assert gemini.calls >= 1


def test_no_claude_key_keeps_openai_then_gemini():
    http = FakeHttp()
    svc = UniversalImageService(
        api_key="", model="", pending_repository=None, live_capture_service=None,
        client=FakeGemini(), openai_api_key="openai-test", openai_model="gpt-5",
        http_client=http, anthropic_api_key="",
    )
    payload = svc._analyze_multi_ai(b"\xff\xd8jpeg", "image/jpeg", None)
    assert payload["subject"] == "washing machine"
    assert http.urls == ["https://api.openai.com/v1/responses"]


# Speed fix 9 (owner 2026-12-10): a slow OpenAI no longer holds the photo up; Gemini starts after OpenAI's head start
# and the first good read wins.
import time as _time


class SlowHttp(FakeHttp):
    def __init__(self, openai_delay, openai_payload=None):
        super().__init__(anthropic="fail")
        self.openai_delay = openai_delay
        self.openai_payload = openai_payload or GOOD

    def post(self, url, headers=None, json=None, timeout=None):  # noqa: A002
        if "openai" in url:
            self.urls.append(url)
            _time.sleep(self.openai_delay)
            return FakeResponse({"output_text": json_text(self.openai_payload)})
        return super().post(url, headers=headers, json=json, timeout=timeout)


def test_a_slow_openai_does_not_hold_the_photo_up(monkeypatch):
    monkeypatch.setattr(UniversalImageService, "OPENAI_HEAD_START_S", 0.1)
    gemini = FakeGemini()
    started = _time.monotonic()
    payload = service(SlowHttp(openai_delay=1.0), gemini)._analyze_multi_ai(b"\xff\xd8jpeg", "image/jpeg", None)
    assert payload["subject"] == "washing machine" and gemini.calls == 1
    assert _time.monotonic() - started < 0.9


def test_a_weak_openai_read_brings_gemini_in_at_once(monkeypatch):
    monkeypatch.setattr(UniversalImageService, "OPENAI_HEAD_START_S", 5.0)
    gemini = FakeGemini()
    started = _time.monotonic()
    weak = {"subject": "machine", "confidence": 0.3}
    payload = service(SlowHttp(openai_delay=0.0, openai_payload=weak), gemini)._analyze_multi_ai(
        b"\xff\xd8jpeg", "image/jpeg", None)
    assert payload["confidence"] == 0.9 and gemini.calls == 1
    assert _time.monotonic() - started < 2.0


def test_when_no_read_is_good_the_best_one_is_still_used(monkeypatch):
    monkeypatch.setattr(UniversalImageService, "OPENAI_HEAD_START_S", 0.05)

    class WeakGemini(FakeGemini):
        def _generate(self, **kwargs):
            self.calls += 1
            return types.SimpleNamespace(text=json.dumps({"subject": "fan", "confidence": 0.5}))

    gemini = WeakGemini()
    weak = {"subject": "machine", "confidence": 0.3}
    payload = service(SlowHttp(openai_delay=0.2, openai_payload=weak), gemini)._analyze_multi_ai(
        b"\xff\xd8jpeg", "image/jpeg", None)
    assert payload["subject"] == "fan" and gemini.calls == 2  # both Gemini models tried, OpenAI's answer waited for


class DocGemini(FakeGemini):
    def _generate(self, **kwargs):
        self.calls += 1
        return types.SimpleNamespace(text=json.dumps({"subject": "bill", "domain": "DOCUMENT", "confidence": 0.9}))


def test_exact_text_reads_wait_for_openai(monkeypatch):
    monkeypatch.setattr(UniversalImageService, "OPENAI_HEAD_START_S", 0.05)
    gemini = FakeGemini()
    payload = service(SlowHttp(openai_delay=0.3), gemini)._analyze_multi_ai(
        b"\xff\xd8jpeg", "image/jpeg", "Read every printed field of this document exactly.")
    assert payload["subject"] == "washing machine" and gemini.calls == 0  # OpenAI's read, Gemini never asked


def test_a_gemini_document_read_waits_for_a_running_openai(monkeypatch):
    monkeypatch.setattr(UniversalImageService, "OPENAI_HEAD_START_S", 0.05)
    gemini = DocGemini()
    payload = service(SlowHttp(openai_delay=0.4), gemini)._analyze_multi_ai(b"\xff\xd8jpeg", "image/jpeg", None)
    assert payload["subject"] == "washing machine" and gemini.calls == 1  # OpenAI's good read wins for a document


def test_a_gemini_document_read_is_used_when_openai_fails(monkeypatch):
    monkeypatch.setattr(UniversalImageService, "OPENAI_HEAD_START_S", 0.05)
    gemini = DocGemini()
    weak = {"subject": "paper", "confidence": 0.2}
    payload = service(SlowHttp(openai_delay=0.3, openai_payload=weak), gemini)._analyze_multi_ai(
        b"\xff\xd8jpeg", "image/jpeg", None)
    assert payload["subject"] == "bill"


def test_haiku_reads_a_bill_without_thinking_and_retries_plain_when_refused():
    """Production 2026-12-22: thinking used up the 1024 tokens of a bill photo -> empty answer, "no json"."""
    import httpx

    from app.services.universal_image_service import UniversalImageService

    sent = []

    class Http:
        def __init__(self, refuse):
            self.refuse = refuse

        def post(self, url, headers=None, json=None, **_):
            sent.append(json)
            request = httpx.Request("POST", url)
            if self.refuse and "thinking" in json:
                return httpx.Response(400, json={"error": {"message": "thinking is not supported"}}, request=request)
            return httpx.Response(200, json={"content": [{"type": "text", "text": '{"domain": "DOCUMENT"}'}]},
                                  request=request)

    for refuse in (False, True):
        sent.clear()
        service = UniversalImageService.__new__(UniversalImageService)
        service.http, service.anthropic_api_key, service.anthropic_model = Http(refuse), "k", "m"
        assert service._analyze_claude("p", b"x", "image/jpeg") == {"domain": "DOCUMENT"}
        assert sent[0]["thinking"] == {"type": "disabled"} and sent[0]["max_tokens"] == 4096
        assert len(sent) == (2 if refuse else 1)
