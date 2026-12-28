import base64

import httpx

from app.services.openai_image_service import OpenAIImageService


PNG_1PX = base64.b64encode(b"\x89PNG-fake").decode()


def _client(handler):
    return httpx.Client(transport=httpx.MockTransport(handler))


def test_without_key_returns_no_image_and_never_calls_provider():
    calls = []
    service = OpenAIImageService(api_key="", http_client=_client(lambda r: calls.append(r) or httpx.Response(500)))
    result, reason = service.edit([(b"img", "image/jpeg")], "make it blue")
    assert result is None and "OPENAI_API_KEY" in reason
    assert calls == []


def test_edit_sends_all_images_and_returns_decoded_png():
    seen = {}

    def handler(request):
        seen["url"] = str(request.url)
        seen["auth"] = request.headers.get("authorization")
        seen["body"] = request.read()
        return httpx.Response(200, json={"data": [{"b64_json": PNG_1PX}]})

    service = OpenAIImageService(api_key="sk-test", model="gpt-image-2.5", http_client=_client(handler))
    result, reason = service.edit([(b"one", "image/jpeg"), (b"two", "image/png")], "wig on second photo")
    assert reason == "" and result is not None
    assert result.data == b"\x89PNG-fake" and result.mime_type == "image/png"
    assert seen["url"].endswith("/v1/images/edits")
    assert seen["auth"] == "Bearer sk-test"
    assert seen["body"].count(b'name="image[]"') == 2
    assert b"wig on second photo" in seen["body"]


def test_provider_error_is_an_honest_no_result():
    service = OpenAIImageService(api_key="sk-test",
                                 http_client=_client(lambda r: httpx.Response(429, json={"error": "limit"})))
    result, reason = service.generate("a poster")
    assert result is None and reason


def test_unknown_size_falls_back_to_auto_and_empty_answer_is_no_result():
    seen = {}

    def handler(request):
        seen["body"] = request.read()
        return httpx.Response(200, json={"data": []})

    service = OpenAIImageService(api_key="sk-test", http_client=_client(handler))
    result, reason = service.generate("a poster", size="999x999")
    assert result is None and "no image" in reason
    assert b'"size":"auto"' in seen["body"]


def test_default_model_is_a_real_openai_id_and_errors_carry_openais_reason():
    from app.services.openai_image_service import DEFAULT_MODEL

    assert DEFAULT_MODEL == "gpt-image-2.5-sunburst"
    service = OpenAIImageService(api_key="sk-test", http_client=_client(lambda r: httpx.Response(
        400, json={"error": {"code": "invalid_value", "message": "Invalid value: 'gpt-image-2.5'."}})))
    result, reason = service.edit([(b"one", "image/jpeg")], "wig")
    assert result is None
    assert reason.startswith("HTTP 400 invalid_value") and "sk-test" not in reason


def test_gemini_draws_when_openai_is_out_of_credits():
    """Owner 2026-11-24: OpenAI 429 credit_balance_exhausted broke every AI picture -- Gemini is the second provider."""
    import base64 as _b64

    import httpx as _httpx

    from app.services.openai_image_service import OpenAIImageService

    png = b"\x89PNG-gemini"
    calls = []

    def handler(request):
        calls.append(str(request.url))
        if "openai" in str(request.url):
            return _httpx.Response(429, json={"error": {"code": "credit_balance_exhausted", "message": "no credits"}})
        body = request.read().decode()
        assert '"responseModalities": ["IMAGE"]' in body or '"responseModalities":["IMAGE"]' in body
        return _httpx.Response(200, json={"candidates": [{"content": {"parts": [
            {"text": "here"}, {"inlineData": {"mimeType": "image/png", "data": _b64.b64encode(png).decode()}}]}}]})

    service = OpenAIImageService(api_key="sk-x", gemini_api_key="g-x",
                                 http_client=_httpx.Client(transport=_httpx.MockTransport(handler)))
    result, reason = service.generate("a festive poster")
    assert result is not None and result.data == png and result.model == "gemini-3.1-flash-image" and reason == ""
    assert "openai" in calls[0] and "generativelanguage" in calls[1]
    edited, _ = service.edit([(b"jpg", "image/jpeg")], "make it brighter")
    assert edited is not None and edited.data == png
    only_gemini = OpenAIImageService(gemini_api_key="g-x", http_client=_httpx.Client(transport=_httpx.MockTransport(handler)))
    assert only_gemini.configured and only_gemini.generate("x")[0] is not None


# ---- a person is waiting (owner 2026-12-25: a try-on took 55 s + a 3 MB answer) ----

def _jpeg(size=(900, 1600), colour=(180, 40, 60)):
    import io

    from PIL import Image

    out = io.BytesIO()
    Image.new("RGB", size, colour).save(out, "JPEG")
    return out.getvalue()


def _gemini_answer(data):
    return httpx.Response(200, json={"candidates": [{"content": {"parts": [
        {"inlineData": {"mimeType": "image/png", "data": base64.b64encode(data).decode()}}]}}]})


def test_fast_edit_asks_the_quick_model_for_a_small_jpeg_in_the_persons_shape():
    from app.services import openai_image_service as svc

    seen = {}
    made = _jpeg((40, 60))

    def handler(request):
        seen["body"] = request.read()
        return httpx.Response(200, json={"data": [{"b64_json": base64.b64encode(made).decode()}]})

    service = OpenAIImageService(api_key="sk-x", http_client=_client(handler))
    result, reason = service.edit_fast([(_jpeg((2400, 4000)), "image/jpeg"), (_jpeg((500, 500)), "image/jpeg")], "wear it")
    assert reason == "" and result.data == made and result.mime_type == "image/jpeg" and result.model == svc.FAST_MODEL
    body = seen["body"]
    for part in (svc.FAST_MODEL.encode(), b"medium", b"jpeg", b"1024x1536"):
        assert part in body
    assert body.count(b'name="image[]"') == 2 and b"sunburst" not in body and b"input_fidelity" not in body


def test_fast_goes_to_gemini_at_once_when_openai_fails_and_says_why_when_both_do():
    import time

    def handler(request):
        if "openai" in str(request.url):
            return httpx.Response(429, json={"error": {"code": "credit_balance_exhausted", "message": "no credits"}})
        return _gemini_answer(b"\x89PNG-g")

    started = time.monotonic()
    service = OpenAIImageService(api_key="sk-x", gemini_api_key="g", http_client=_client(handler))
    result, _ = service.edit_fast([(_jpeg(), "image/jpeg")], "wear it")
    assert result.data == b"\x89PNG-g" and time.monotonic() - started < 5, "a failure never waits for the head start"
    broken = OpenAIImageService(api_key="sk-x", gemini_api_key="g",
                                http_client=_client(lambda r: httpx.Response(500, json={"error": {"code": "down"}})))
    none, why = broken.generate_fast("a shop")
    assert none is None and "down" in why and "gemini" in why
    assert OpenAIImageService(http_client=_client(handler)).generate_fast("x") == (None, "no image provider is set")


def test_a_slow_first_provider_does_not_hold_the_second_one_back(monkeypatch):
    import threading
    import time

    from app.services import openai_image_service as svc

    monkeypatch.setattr(svc, "FAST_HEAD_START_S", 0.1)
    release = threading.Event()

    def handler(request):
        if "openai" in str(request.url):
            release.wait(5)
            return httpx.Response(500)
        return _gemini_answer(b"\x89PNG-g")

    started = time.monotonic()
    service = OpenAIImageService(api_key="sk-x", gemini_api_key="g", http_client=_client(handler))
    result, _ = service.edit_fast([(_jpeg(), "image/jpeg")], "wear it")
    assert result.data == b"\x89PNG-g" and time.monotonic() - started < 3
    monkeypatch.setattr(svc, "FAST_TOTAL_S", 0.2)
    alone = OpenAIImageService(api_key="sk-x", http_client=_client(handler))
    none, why = alone.edit_fast([(_jpeg(), "image/jpeg")], "wear it")
    assert none is None and "too long" in why
    release.set()


def test_a_cut_out_product_photo_gets_white_behind_it_and_a_broken_one_goes_as_it_came():
    import io

    from PIL import Image

    from app.services.openai_image_service import small_photo

    out = io.BytesIO()
    Image.new("RGBA", (3000, 1000), (0, 0, 0, 0)).save(out, "PNG")
    data, mime = small_photo(out.getvalue(), "image/png")
    small = Image.open(io.BytesIO(data))
    assert mime == "image/jpeg" and max(small.size) == 1280 and small.getpixel((5, 5))[0] > 250
    assert small_photo(b"junk", "image/png") == (b"junk", "image/png")
