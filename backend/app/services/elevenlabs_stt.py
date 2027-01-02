"""ElevenLabs speech-to-text (Scribe) -- the app mic's listening engine.

Owner 2026-12-09: "stop Sarvam completely, we have ElevenLabs -- use ElevenLabs". The reply voice was already
ElevenLabs only; this moves listening (the mic) off Sarvam too. Sarvam listening comes back only when the
environment says ASKODOX_SARVAM_STT=yes (an emergency switch, off by default).

Never raises: every failure is a result with ``success=False`` and a status. The key and the audio are never logged.
"""

from __future__ import annotations

import os
import threading
from typing import Any, Dict, Optional

import httpx

from app.services.elevenlabs_tts import api_key

API_URL = "https://api.elevenlabs.io/v1/speech-to-text"
DEFAULT_MODEL = "scribe_v2"  # 2026-12-10: scribe_v1 is deprecated; every mic turn came back an HTTP error
OLDER_MODELS = ("scribe_v1",)
MAX_AUDIO_BYTES = 25 * 1024 * 1024

# The listener hears the language itself (owner 2027-01-01: whoever speaks any language, no setting). Before, the language of the SCREENS went
# with every clip, so Telugu said to an app with English buttons was listened to as English. A language goes along only for a clip too short to
# tell ("అవును"), and once more when the listener is not sure; English never does, it is what a phone says when nobody chose.
_LANG = {"te": "tel", "hi": "hin", "ta": "tam", "kn": "kan", "ml": "mal", "mr": "mar", "bn": "ben", "gu": "guj", "pa": "pan", "or": "ori",
         "ur": "urd", "as": "asm"}
_KNOWN = {**{three: two for two, three in _LANG.items()}, "ory": "or", "eng": "en", "en": "en", **{two: two for two in _LANG}}
SHORT_BYTES = 12_000  # about a second and a half of the app's recording
SURE = 0.6


def language_hint(locale: str) -> str:
    code = str(locale or "").strip().lower().replace("_", "-").split("-", 1)[0]
    return code if code in _LANG else ""


def _unsure(body: Any, hint: str) -> bool:
    """Heard as a language nobody here speaks, or not surely heard as another than theirs."""
    body = body if isinstance(body, dict) else {}
    heard = _KNOWN.get(str(body.get("language_code") or "").lower(), "")
    try:
        sure = float(body["language_probability"])
    except (KeyError, TypeError, ValueError):
        sure = 1.0
    return bool(body.get("language_code")) and heard != hint and (not heard or sure < SURE)


def sarvam_listening_allowed() -> bool:
    return os.getenv("ASKODOX_SARVAM_STT", "").strip().lower() in {"1", "yes", "true", "on"}


_shared: Optional[httpx.Client] = None
_shared_lock = threading.Lock()


def _http() -> httpx.Client:
    """One set of kept connections for everybody's mic: before, every spoken message opened a new one (audit 2026-12-28)."""
    global _shared
    with _shared_lock:
        if _shared is None or _shared.is_closed:
            _shared = httpx.Client(limits=httpx.Limits(max_connections=64, max_keepalive_connections=8, keepalive_expiry=20.0))
        return _shared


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
    first = os.environ.get("ELEVENLABS_STT_MODEL", "").strip() or DEFAULT_MODEL
    models = [first] + [m for m in (DEFAULT_MODEL, *OLDER_MODELS) if m != first]
    hint = language_hint(locale)
    # Each try: (model, with the language hint?). A refused request (400 / 404 / 422) moves on to the next try;
    # auth / quota / server errors stop at once (another model would fail the same way).
    short = bool(hint) and len(audio_bytes) < SHORT_BYTES
    tries = [(m, short) for m in models] + ([(models[0], False)] if short else [])
    http = client or _http()
    response = None
    model = models[0]

    def ask(data: Dict[str, str]) -> Any:
        return http.post(API_URL, headers={"xi-api-key": secret}, data=data,
                         files={"file": ("voice.m4a", audio_bytes, mime_type or "audio/mp4")},
                         timeout=httpx.Timeout(timeout_seconds, connect=3.0))

    for model, with_hint in tries:
        data = {"model_id": model, "tag_audio_events": "false", "diarize": "false"}
        if with_hint:
            data["language_code"] = hint
        try:
            try:
                response = ask(data)
            except httpx.RemoteProtocolError:  # a kept connection the other side had closed meanwhile: a new one, once
                response = ask(data)
        except httpx.TimeoutException:
            return {"success": False, "status": "ELEVENLABS_STT_TIMEOUT"}
        except Exception:
            return {"success": False, "status": "ELEVENLABS_STT_ERROR"}
        if response.status_code == 200 or response.status_code not in (400, 404, 422):
            break
    if response is None or response.status_code != 200:
        code = getattr(response, "status_code", 0)
        return {"success": False, "status": "ELEVENLABS_STT_HTTP_ERROR", "status_code": code,
                "reason": _reason(response), "model": model}
    try:
        body = response.json()
    except Exception:
        return {"success": False, "status": "ELEVENLABS_STT_BAD_JSON"}
    again = False
    if hint and not short and _unsure(body, hint):
        try:
            second = ask({"model_id": model, "tag_audio_events": "false", "diarize": "false", "language_code": hint})
            if second.status_code == 200 and str((second.json() or {}).get("text") or "").strip():
                body, again = second.json(), True
        except Exception:  # noqa: BLE001 - the first reading stays
            pass
    text = str((body or {}).get("text") or "").strip()
    if not text:
        return {"success": False, "status": "ELEVENLABS_STT_EMPTY"}
    return {
        "success": True,
        "status": "TRANSCRIBED_ELEVENLABS",
        "transcript": text,
        "language_code": str((body or {}).get("language_code") or ""),
        "sure": (body or {}).get("language_probability", ""),
        "asked_again": again,
        "provider": "elevenlabs",
        "transcription_path": f"elevenlabs_{model}",
        "model": model,
    }


def _reason(response: Any) -> str:
    """ElevenLabs' own short error code (e.g. model_not_found, quota_exceeded, missing_permissions) -- never the key."""
    try:
        detail = (response.json() or {}).get("detail")
    except Exception:
        return ""
    if isinstance(detail, dict):
        return str(detail.get("status") or detail.get("code") or "")[:60]
    if isinstance(detail, list) and detail and isinstance(detail[0], dict):
        return str(detail[0].get("type") or detail[0].get("msg") or "")[:60]
    return str(detail or "")[:60]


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
