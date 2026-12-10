"""Owner 2026-12-09: "stop Sarvam completely -- ElevenLabs". The mic listens with ElevenLabs Scribe; Sarvam is never
called unless ASKODOX_SARVAM_STT=yes, and the phone's robot voice is never a reply fallback."""
import httpx
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.api.routes.in_app_assistant import router
from app.services import elevenlabs_stt


class _NoSarvam:
    def __init__(self):
        self.calls = 0

    def transcribe(self, audio_bytes, mime_type):
        self.calls += 1
        return {"transcript": "sarvam", "provider": "sarvam"}


def _client(voice):
    app = FastAPI()
    app.include_router(router)
    app.state.container = type("C", (), {"voice_assistant_service": voice})()
    return TestClient(app)


def test_mic_uses_elevenlabs_and_never_sarvam(monkeypatch):
    monkeypatch.delenv("ASKODOX_SARVAM_STT", raising=False)
    seen = {}

    def fake(audio_bytes, *, mime_type, locale):
        seen.update(bytes=audio_bytes, mime=mime_type, locale=locale)
        return {"success": True, "transcript": "నాకు చికెన్ కావాలి", "provider": "elevenlabs",
                "transcription_path": "elevenlabs_scribe_v1"}

    monkeypatch.setattr(elevenlabs_stt, "transcribe", fake)
    sarvam = _NoSarvam()
    body = _client(sarvam).post("/api/in-app/voice/transcribe", data={"locale": "te"},
                                files={"audio": ("v.m4a", b"\x00\x01", "application/octet-stream")}).json()
    assert body["transcript"] == "నాకు చికెన్ కావాలి" and body["provider"] == "elevenlabs"
    assert seen == {"bytes": b"\x00\x01", "mime": "audio/mp4", "locale": "te"}
    assert sarvam.calls == 0


def test_elevenlabs_failure_does_not_fall_to_sarvam(monkeypatch):
    monkeypatch.delenv("ASKODOX_SARVAM_STT", raising=False)
    monkeypatch.setattr(elevenlabs_stt, "transcribe", lambda *a, **k: {"success": False, "status": "X"})
    sarvam = _NoSarvam()
    response = _client(sarvam).post("/api/in-app/voice/transcribe",
                                    files={"audio": ("v.m4a", b"\x00", "audio/mp4")})
    assert response.status_code == 422 and sarvam.calls == 0


def test_scribe_request_shape():
    seen = {}

    def handler(request: httpx.Request) -> httpx.Response:
        seen["url"] = str(request.url)
        seen["key"] = request.headers.get("xi-api-key")
        seen["body"] = request.content
        return httpx.Response(200, json={"text": " హలో ", "language_code": "tel"})

    client = httpx.Client(transport=httpx.MockTransport(handler))
    out = elevenlabs_stt.transcribe(b"abc", mime_type="audio/mp4", locale="te-IN", key="k", client=client)
    assert out["success"] and out["transcript"] == "హలో" and out["provider"] == "elevenlabs"
    assert seen["url"] == elevenlabs_stt.API_URL and seen["key"] == "k"
    assert b"scribe_v2" in seen["body"] and b'name="language_code"' in seen["body"] and b"te\r\n" in seen["body"]
    assert elevenlabs_stt.transcribe(b"abc", key="")["status"] == "ELEVENLABS_NOT_CONFIGURED"
    bad = httpx.Client(transport=httpx.MockTransport(lambda r: httpx.Response(401)))
    assert elevenlabs_stt.transcribe(b"abc", key="k", client=bad)["success"] is False


def test_language_hint():
    assert elevenlabs_stt.language_hint("te-IN") == "te"
    assert elevenlabs_stt.language_hint("xx") == ""


def test_a_refused_model_moves_on_to_the_next_and_the_reason_is_kept():
    import httpx
    from app.services import elevenlabs_stt

    seen = []

    def handler(request):
        body = request.content.decode("latin-1")
        model = "scribe_v2" if 'name="model_id"\r\n\r\nscribe_v2' in body else "scribe_v1"
        seen.append(model)
        if model == "scribe_v2":
            return httpx.Response(400, json={"detail": {"status": "model_not_found"}})
        return httpx.Response(200, json={"text": "namaste", "language_code": "te"})

    with httpx.Client(transport=httpx.MockTransport(handler)) as client:
        out = elevenlabs_stt.transcribe(b"x" * 100, locale="te", key="k", client=client)
    assert out["success"] and out["transcript"] == "namaste"
    assert seen[:2] == ["scribe_v2", "scribe_v1"]

    with httpx.Client(transport=httpx.MockTransport(lambda r: httpx.Response(401, json={"detail": {
            "status": "missing_permissions"}}))) as client:
        out = elevenlabs_stt.transcribe(b"x" * 100, locale="te", key="k", client=client)
    assert out["status_code"] == 401 and out["reason"] == "missing_permissions"
