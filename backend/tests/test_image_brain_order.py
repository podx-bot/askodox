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
