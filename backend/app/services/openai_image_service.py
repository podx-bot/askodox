"""OpenAI image edit / generation (fallback provider).

Truth rules:
* Calls OpenAI's Images API only when an API key is configured; without a key
  it returns None and never fabricates an image.
* The caller supplies the images and the prompt. Nothing here invents facts.
* Failures return None (plus a reason) so the caller can say "not available".
"""
from __future__ import annotations

import base64
import io
import os
import threading
import time
from concurrent.futures import FIRST_COMPLETED, Future, wait
from dataclasses import dataclass
from typing import Any, Sequence

import httpx

from app.services.ai_usage_meter import carry

IMAGES_EDIT_URL = "https://api.openai.com/v1/images/edits"
IMAGES_GENERATE_URL = "https://api.openai.com/v1/images/generations"
DEFAULT_MODEL = "gpt-image-2.5-sunburst"  # OpenAI docs: gpt-image-1 shut down 2026-10-23
ALLOWED_SIZES = ("auto", "1024x1024", "1024x1536", "1536x1024")
# Owner 2026-11-24: the OpenAI account ran out of credits (HTTP 429 credit_balance_exhausted) and every AI picture /
# photo fallback failed. Gemini's image model (Nano Banana 2, GA 2026-05-28) is the second provider on the same
# GEMINI_API_KEY the app already uses: tried when OpenAI is not set or fails. Override with GEMINI_IMAGE_MODEL.
GEMINI_IMAGE_MODEL = "gemini-3.1-flash-image"
# A person WAITING for a picture (owner 2026-12-25: a try-on took 55 s on the server + a 3 MB answer; "people will be
# disappointed"). OpenAI's small, quick model at one fixed quality, a JPEG answer, small input photos. Sunburst with
# quality "auto" stays for work nobody waits for (staff studio). Overrides: ASKODOX_FAST_IMAGE_MODEL / _QUALITY.
FAST_MODEL = "gpt-image-2.5-flare"
FAST_QUALITY = "medium"
FAST_INPUT_PX = 1280       # longest side sent to the provider
FAST_HEAD_START_S = 15.0   # the second provider starts beside the first after this long (or at once when it failed)
FAST_TOTAL_S = 75.0        # the phone waits 150 s; nobody should
GEMINI_URL = "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"


@dataclass(frozen=True)
class ImageResult:
    data: bytes
    mime_type: str
    model: str


class OpenAIImageService:
    def __init__(self, api_key: str = "", model: str = DEFAULT_MODEL,
                 http_client: Any | None = None, timeout: float = 90.0, gemini_api_key: str = "",
                 gemini_model: str = "") -> None:
        self.api_key = str(api_key or "").strip()
        self.model = str(model or DEFAULT_MODEL).strip() or DEFAULT_MODEL
        self.http = http_client or httpx.Client(timeout=timeout)
        self.gemini_api_key = str(gemini_api_key or "").strip()
        self.gemini_model = str(gemini_model or os.getenv("GEMINI_IMAGE_MODEL") or GEMINI_IMAGE_MODEL).strip()

    @property
    def configured(self) -> bool:
        return bool(self.api_key or self.gemini_api_key)

    def edit(self, images: Sequence[tuple[bytes, str]], prompt: str,
             size: str = "auto") -> tuple[ImageResult | None, str]:
        """Edit using 1..n reference images: OpenAI first, Gemini when OpenAI is not set or fails."""
        clean = [(data, str(mime or "image/jpeg").lower()) for data, mime in images if data]
        if not clean or not str(prompt or "").strip():
            return None, "an image and a prompt are required"
        result, reason = self._openai_edit(clean, prompt, size)
        return (result, "") if result else self._gemini(prompt, clean, reason)

    def generate(self, prompt: str, size: str = "1024x1024") -> tuple[ImageResult | None, str]:
        """Text-to-image: OpenAI first, Gemini when OpenAI is not set or fails."""
        if not str(prompt or "").strip():
            return None, "a prompt is required"
        result, reason = self._openai_generate(prompt, size)
        return (result, "") if result else self._gemini(prompt, [], reason)

    def edit_fast(self, images: Sequence[tuple[bytes, str]], prompt: str) -> tuple[ImageResult | None, str]:
        """`edit` for a person who is waiting: quick model, small photos, JPEG back, second provider beside a slow first."""
        clean = [small_photo(data, str(mime or "image/jpeg").lower()) for data, mime in images if data]
        if not clean or not str(prompt or "").strip():
            return None, "an image and a prompt are required"
        return self._race(prompt, clean, _shape(clean[0][0]))

    def generate_fast(self, prompt: str) -> tuple[ImageResult | None, str]:
        if not str(prompt or "").strip():
            return None, "a prompt is required"
        return self._race(prompt, [], "1024x1024")

    def _race(self, prompt: str, images: Sequence[tuple[bytes, str]], size: str) -> tuple[ImageResult | None, str]:
        """OpenAI first; Gemini at once when it failed, or beside it after the head start. The first picture wins."""
        started = time.monotonic()
        model = os.getenv("ASKODOX_FAST_IMAGE_MODEL", "").strip() or FAST_MODEL
        fast = {"model": model, "quality": os.getenv("ASKODOX_FAST_IMAGE_QUALITY", "").strip() or FAST_QUALITY,
                "output_format": "jpeg", "output_compression": "88"}
        lanes: dict[Future, str] = {}
        reasons: list[str] = []
        if self.api_key:
            lanes[_run(lambda: self._openai_edit(images, prompt, size, fast) if images
                       else self._openai_generate(prompt, size, fast))] = "openai"
        waiting_gemini = bool(self.gemini_api_key)
        if not lanes and not waiting_gemini:
            return None, "no image provider is set"
        while lanes or waiting_gemini:
            spent = time.monotonic() - started
            if waiting_gemini and (not lanes or spent >= FAST_HEAD_START_S):
                waiting_gemini = False
                lanes[_run(lambda: self._gemini(prompt, images, ""))] = "gemini"
            left = (FAST_HEAD_START_S if waiting_gemini else FAST_TOTAL_S) - spent
            if not waiting_gemini and left <= 0:
                reasons.append("took too long")
                break
            done, _ = wait(list(lanes), timeout=max(0.01, left), return_when=FIRST_COMPLETED)
            for future in done:
                lane = lanes.pop(future)
                result, reason = future.result()
                if result:
                    print(f"ASKODOX FAST IMAGE: lane={lane} model={result.model} ms={int((time.monotonic() - started) * 1000)} "
                          f"kb={len(result.data) // 1024} photos={len(images)} first_failed={'; '.join(reasons)[:160]}", flush=True)
                    return result, ""
                reasons.append(reason if lane == "openai" or reason.startswith("gemini") else f"{lane}: {reason}")
        return None, "; ".join(r for r in reasons if r)[:300] or "no picture came"

    def _gemini(self, prompt: str, images: Sequence[tuple[bytes, str]], before: str) -> tuple[ImageResult | None, str]:
        if not self.gemini_api_key:
            return None, before or "no image provider is set"
        parts: list[dict[str, Any]] = [{"text": str(prompt).strip()}]
        parts += [{"inline_data": {"mime_type": mime, "data": base64.b64encode(data).decode("ascii")}}
                  for data, mime in images]
        try:
            response = self.http.post(
                GEMINI_URL.format(model=self.gemini_model),
                headers={"x-goog-api-key": self.gemini_api_key, "Content-Type": "application/json"},
                json={"contents": [{"parts": parts}], "generationConfig": {"responseModalities": ["IMAGE"]}},
            )
            response.raise_for_status()
            for candidate in response.json().get("candidates") or []:
                for part in (candidate.get("content") or {}).get("parts") or []:
                    blob = part.get("inlineData") or part.get("inline_data") or {}
                    if blob.get("data"):
                        return ImageResult(data=base64.b64decode(blob["data"]),
                                           mime_type=str(blob.get("mimeType") or blob.get("mime_type") or "image/png"),
                                           model=self.gemini_model), ""
            return None, (before + "; " if before else "") + "gemini: no image in the answer"
        except Exception as error:
            return None, ((before + "; ") if before else "") + "gemini: " + _reason(error)

    def _openai_edit(self, clean: Sequence[tuple[bytes, str]], prompt: str, size: str,
                     fast: dict[str, str] | None = None) -> tuple[ImageResult | None, str]:
        if not self.api_key:
            return None, "OPENAI_API_KEY is not set"
        files = [("image[]", (f"image{i}.{_ext(mime)}", data, mime)) for i, (data, mime) in enumerate(clean)]
        try:
            response = self.http.post(
                IMAGES_EDIT_URL,
                headers={"Authorization": f"Bearer {self.api_key}"},
                data={"model": self.model, "prompt": str(prompt).strip(), "size": _size(size), **(fast or {})},
                files=files,
            )
            response.raise_for_status()
            return self._first_image(response.json(), (fast or {}).get("model", ""))
        except Exception as error:  # provider failure -> honest "no result"
            return None, _reason(error)

    def _openai_generate(self, prompt: str, size: str,
                         fast: dict[str, str] | None = None) -> tuple[ImageResult | None, str]:
        if not self.api_key:
            return None, "OPENAI_API_KEY is not set"
        try:
            response = self.http.post(
                IMAGES_GENERATE_URL,
                headers={"Authorization": f"Bearer {self.api_key}", "Content-Type": "application/json"},
                json={"model": self.model, "prompt": str(prompt).strip(), "size": _size(size), "n": 1,
                      **({**fast, "output_compression": int(fast["output_compression"])} if fast else {})},
            )
            response.raise_for_status()
            return self._first_image(response.json(), (fast or {}).get("model", ""))
        except Exception as error:
            return None, _reason(error)

    def _first_image(self, body: dict[str, Any], model: str = "") -> tuple[ImageResult | None, str]:
        items = body.get("data") or []
        encoded = str(items[0].get("b64_json") or "") if items and isinstance(items[0], dict) else ""
        if not encoded:
            return None, "no image in the provider answer"
        data = base64.b64decode(encoded)
        return ImageResult(data=data, mime_type="image/jpeg" if data[:3] == b"\xff\xd8\xff" else "image/png",
                           model=model or self.model), ""


def _run(work: Any) -> Future:
    """One lane in its own daemon thread: a slow loser never holds the answer (or a restart) back."""
    future: Future = Future()

    def go() -> None:
        try:
            future.set_result(work())
        except BaseException as error:  # noqa: BLE001 - a lane never breaks the other one
            future.set_result((None, type(error).__name__))

    threading.Thread(target=carry(go), daemon=True, name="fast-image").start()
    return future


def small_photo(data: bytes, mime: str, longest: int = FAST_INPUT_PX) -> tuple[bytes, str]:
    """The photo upright, at most `longest` px, as JPEG. Anything unreadable goes as it came."""
    try:
        from PIL import Image, ImageOps

        picture = Image.open(io.BytesIO(data))
        if picture.mode in ("RGBA", "LA", "P"):  # a cut-out product photo: white behind it, never black
            layer = picture.convert("RGBA")
            picture = Image.new("RGB", layer.size, (255, 255, 255))
            picture.paste(layer, mask=layer.getchannel("A"))
        else:
            picture = ImageOps.exif_transpose(picture).convert("RGB")
        picture.thumbnail((longest, longest))
        out = io.BytesIO()
        picture.save(out, "JPEG", quality=90)
        return out.getvalue(), "image/jpeg"
    except Exception:  # noqa: BLE001
        return data, mime


def _shape(data: bytes) -> str:
    """The answer keeps the shape of the person's / place's photo."""
    try:
        from PIL import Image

        width, height = Image.open(io.BytesIO(data)).size
    except Exception:  # noqa: BLE001
        return "auto"
    if height > width * 1.15:
        return "1024x1536"
    return "1536x1024" if width > height * 1.15 else "1024x1024"


def _size(size: str) -> str:
    return size if size in ALLOWED_SIZES else "auto"


def _reason(error: Exception) -> str:
    """Short, secret-free reason: HTTP status + OpenAI's own error code / message."""
    response = getattr(error, "response", None)
    if response is None:
        return type(error).__name__
    detail = ""
    try:
        body = response.json().get("error") or {}
        detail = str(body.get("code") or body.get("type") or "") + ": " + str(body.get("message") or "")
    except Exception:
        detail = response.text[:200]
    return f"HTTP {response.status_code} {detail}".strip()[:300]


def _ext(mime: str) -> str:
    return {"image/png": "png", "image/webp": "webp"}.get(mime, "jpg")
