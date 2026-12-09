"""ElevenLabs speech-to-text (Scribe) -- the app mic's listening engine.

Owner 2026-12-09: "stop Sarvam completely, we have ElevenLabs -- use ElevenLabs". The reply voice was already
ElevenLabs only; this moves listening (the mic) off Sarvam too. Sarvam listening comes back only when the
environment says ASKODOX_SARVAM_STT=yes (an emergency switch, off by default).

Never raises: every failure is a result with ``success=False`` and a status. The key and the audio are never logged.
"""

from __future__ import annotations

import os
from typing import Any, Dict, Optional

import httpx

from app.services.elevenlabs_tts import api_key

API_URL = "https://api.elevenlabs.io/v1/speech-to-text"
DEFAULT_MODEL = "scribe_v1"
MAX_AUDIO_BYTES = 25 * 1024 * 1024

# App locale -> ISO 639-1 hint. Scribe detects the language itself; the hint only helps short clips.
_LANG = {"te", "hi", "en", "ta", "kn", "ml", "mr", "bn", "gu", "pa", "or", "ur", "as"}


def language_hint(locale: str) -> str:
    code = str(locale or "").strip().lower().replace("_", "-").split("-", 1)[0]
    return code if code in _LANG else ""


def sarvam_listening_allowed() -> bool:
    return os.getenv("ASKODOX_SARVAM_STT", "").strip().lower() in {"1", "yes", "true", "on"}


def transcribe(audio_bytes: bytes, *, mime_type: str = "audio/mp4", locale: str = "",
               key: Optional[str] = None, client: Optional[httpx.Client] = None,
               timeout_seconds: float = 30.0) -> Dict[str, Any]:
    if not audio_bytes:
        return {"success": False, "status": "EMPTY_AUDIO"}
    if len(audio_bytes) > MAX_AUDIO_BYTES:
        return {"success": False, "status": "AUDIO_TOO_LARGE"}
    secret = key if key is not None else api_key()
    if not secret:
        return {"success": False, "status": "ELEVENLABS_NOT_CONFIGURED"}
    model = os.environ.get("ELEVENLABS_STT_MODEL", "").strip() or DEFAULT_MODEL
    data = {"model_id": model, "tag_audio_events": "false", "diarize": "false"}
    hint = language_hint(locale)
    if hint:
        data["language_code"] = hint
    own = client is None
    http = client or httpx.Client()
    try:
        response = http.post(
            API_URL,
            headers={"xi-api-key": secret},
            data=data,
            files={"file": ("voice", audio_bytes, mime_type or "audio/mp4")},
            timeout=httpx.Timeout(timeout_seconds, connect=3.0),
        )
    except httpx.TimeoutException:
        return {"success": False, "status": "ELEVENLABS_STT_TIMEOUT"}
    except Exception:
        return {"success": False, "status": "ELEVENLABS_STT_ERROR"}
    finally:
        if own:
            http.close()
    if response.status_code != 200:
        return {"success": False, "status": "ELEVENLABS_STT_HTTP_ERROR", "status_code": response.status_code}
    try:
        body = response.json()
    except Exception:
        return {"success": False, "status": "ELEVENLABS_STT_BAD_JSON"}
    text = str((body or {}).get("text") or "").strip()
    if not text:
        return {"success": False, "status": "ELEVENLABS_STT_EMPTY"}
    return {
        "success": True,
        "status": "TRANSCRIBED_ELEVENLABS",
        "transcript": text,
        "language_code": str((body or {}).get("language_code") or ""),
        "provider": "elevenlabs",
        "transcription_path": f"elevenlabs_{model}",
        "model": model,
    }


class ElevenLabsFirstVoice:
    """Wraps the old (Sarvam) voice service so EVERY listening caller -- spoken menu import, ask links, WhatsApp --
    hears with ElevenLabs. Sarvam is asked only when ASKODOX_SARVAM_STT=yes. Everything else is passed through."""

    def __init__(self, inner: Any):
        self.inner = inner

    def __getattr__(self, name: str) -> Any:
        return getattr(self.inner, name)

    def transcribe(self, audio_bytes: bytes = b"", mime_type: str = "audio/mp4", **kwargs: Any) -> Dict[str, Any]:
        result = transcribe(audio_bytes, mime_type=mime_type, locale=str(kwargs.get("locale") or ""))
        if result.get("success"):
            return result
        if sarvam_listening_allowed():
            return self.inner.transcribe(audio_bytes=audio_bytes, mime_type=mime_type)
        return {**result, "transcript": "", "text": ""}
