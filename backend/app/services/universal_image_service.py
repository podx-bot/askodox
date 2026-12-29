"""Multi-AI image understanding -> structured request -> matching flow."""
from __future__ import annotations

import base64
import json
import re
import time
from typing import Any, Dict, Optional

import httpx
from google.genai import types

from app.services.gemini_client import LONG, gemini_client, wait
from app.services.image_normalization_service import ImageNormalizationService
from app.services import openai_models



# Long bills / menus: room for every row (a 27-line bill needs several thousand tokens of JSON).
PHOTO_MAX_OUTPUT_TOKENS = 32768
# Haiku photo reads (owner 2026-12-02): pictures Claude takes, and room for a long menu.
CLAUDE_IMAGE_TYPES = {"image/jpeg", "image/png", "image/gif", "image/webp"}
CLAUDE_PHOTO_MAX_TOKENS = 16000
# The live camera page waits 25 s for a look, its picture's way here included.
LIVE_WAIT_S = 15.0


def _close_cut_json(text: str) -> str:
    """JSON cut off by the model's length limit -> the same JSON up to the last COMPLETE value inside a list or object,
    with the open brackets closed. Raises ValueError when nothing complete is left."""
    stack: list = []
    in_string = escaped = False
    cut = -1
    cut_stack: list = []
    for i, ch in enumerate(text):
        if in_string:
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_string = False
            continue
        if ch == '"':
            in_string = True
        elif ch in "{[":
            stack.append("}" if ch == "{" else "]")
        elif ch in "}]":
            if not stack:
                break
            stack.pop()
            if stack:
                cut, cut_stack = i + 1, list(stack)
            else:
                return text[: i + 1]
    if cut < 0:
        raise ValueError("cut json")
    return text[:cut] + "".join(reversed(cut_stack))

class UniversalImageService:
    NEED_WORDS = {
        "need", "want", "buy", "కావాలి", "కొనాలి", "కొంటాను", "వెతుకుతున్నాను",
        "chahiye", "lena hai", "kharidna", "వద్దు కాదు కావాలి",
    }
    OFFER_WORDS = {
        "sell", "selling", "have", "offer", "అమ్మాలి", "అమ్ముతాను", "నా దగ్గర ఉంది",
        "ఇస్తాను", "bechna", "bechunga", "available",
    }
    GEMINI_IMAGE_MODELS = ("gemini-3.6-flash", "gemini-3.5-flash")

    def __init__(
        self,
        api_key: str,
        model: str,
        pending_repository,
        live_capture_service,
        client: Any | None = None,
        openai_api_key: str = "",
        openai_model: str = openai_models.TEXT_MODEL,
        min_confidence: float = 0.65,
        http_client: Any | None = None,
        image_normalizer: ImageNormalizationService | None = None,
        anthropic_api_key: str = "",
        anthropic_model: str = "claude-haiku-5-5",
    ) -> None:
        self.pending = pending_repository
        self.live = live_capture_service
        self.client = client or (gemini_client(api_key) if api_key else None)
        self.openai_api_key = str(openai_api_key or "").strip()
        self.openai_model = str(openai_model or openai_models.TEXT_MODEL).strip()
        # Owner 2026-11-29: the photo reader asks Claude FIRST, then OpenAI, then Gemini.
        self.anthropic_api_key = str(anthropic_api_key or "").strip()
        self.anthropic_model = str(anthropic_model or "claude-haiku-5-5").strip()
        self.min_confidence = max(0.0, min(float(min_confidence or 0.65), 1.0))
        self.http = http_client or httpx.Client(timeout=20.0, limits=httpx.Limits(max_connections=100, max_keepalive_connections=20,
                                                                                 keepalive_expiry=30))
        self.image_normalizer = image_normalizer or ImageNormalizationService()

    def analyze(
        self,
        image_bytes: bytes,
        mime_type: str = "image/jpeg",
        caption: str | None = None,
    ) -> Optional[Dict[str, Any]]:
        """Public app-facing image analysis contract.

        Provider orchestration stays private so API routes and clients do not depend
        on implementation details such as Gemini/OpenAI fallback ordering.
        """
        if not image_bytes:
            return None
        normalized_mime = str(mime_type or "image/jpeg").strip().lower()
        if not normalized_mime.startswith("image/"):
            return None
        return self._analyze_multi_ai(
            image_bytes=image_bytes,
            mime_type=normalized_mime,
            caption=caption,
        )

    # Gemini accepts inline media up to ~20 MB per request; larger videos go
    # through the Files API (upload -> wait until ACTIVE -> reference).
    INLINE_MEDIA_LIMIT = 15 * 1024 * 1024
    FILE_ACTIVE_TIMEOUT_SECONDS = 90.0

    def analyze_video(
        self,
        video_bytes: bytes,
        mime_type: str = "video/mp4",
        caption: str | None = None,
    ) -> Optional[Dict[str, Any]]:
        """Analyze short-video visual and spoken evidence with the same brain."""
        if not video_bytes or not str(mime_type).lower().startswith("video/"):
            return None
        prompt = self._prompt(caption) + (
            "\nThis is a short video. Inspect visual frames and listen to spoken audio. "
            "Return both visual evidence and a spoken transcript when present. "
            "Keep the user's current request intent separate from observed facts.\n"
        ) + _video_study_schema()
        payload = self._generate_from_media(video_bytes, mime_type, prompt) if self.client is not None else {}
        if not payload and self.anthropic_api_key:
            # Owner 2026-12-02: a chat video must not fail when the video model is down -- read still frames with Haiku
            # (no audio then: the answer says so instead of inventing what was said).
            payload = self._video_frames_with_claude(video_bytes, mime_type, prompt)
        if not payload:
            return None
        return {
            **payload,
            "visual_summary": payload.get("visual_summary") or payload.get("summary"),
            "spoken_transcript": payload.get("spoken_transcript") or payload.get("transcript"),
        }

    def _video_frames_with_claude(self, video_bytes: bytes, mime_type: str, prompt: str) -> Dict[str, Any]:
        try:
            from app.services.cash_video import video_study_frames

            frames = video_study_frames(video_bytes, str(mime_type).lower())
            if not frames:
                return {}
            payload = self._analyze_claude_many(
                prompt + "\nYou get still FRAMES from the video in time order, without its sound: leave "
                         "spoken_transcript empty and never guess what was said.",
                [(frame, "image/jpeg") for frame in frames])
            print(f"ASKODOX MEDIA BRAIN: provider=anthropic frames={len(frames)} status={'ok' if payload else 'empty'}",
                  flush=True)
            return payload if isinstance(payload, dict) else {}
        except Exception as error:
            print(f"ASKODOX MEDIA BRAIN: provider=anthropic mime={mime_type} status=failed error={type(error).__name__}",
                  flush=True)
            return {}

    def analyze_pdf(self, pdf_bytes: bytes, caption: str | None = None) -> Optional[Dict[str, Any]]:
        """Read a PDF that has no text layer (a scanned bill, a photographed
        catalogue) with the multimodal brain. Only what is visible is used."""
        if not pdf_bytes or self.client is None:
            return None
        prompt = self._prompt(caption) + (
            "\nThis is a PDF document (possibly scanned). Read it. Put the readable text in visible_text, "
            "a short factual summary in summary and the document type (invoice, price list, catalogue, "
            "certificate ...) in document_type. Do not invent values that are not visible."
        )
        return self._generate_from_media(pdf_bytes, "application/pdf", prompt) or None

    def _generate_from_media(self, data: bytes, mime_type: str, prompt: str) -> Dict[str, Any]:
        """Gemini call for video/PDF bytes: inline when small, Files API when
        large; the second model is tried when the first fails."""
        uploaded = None
        try:
            if len(data) > self.INLINE_MEDIA_LIMIT:
                uploaded = self._upload_media(data, mime_type)
                if uploaded is None:
                    return {}
                part: Any = uploaded
            else:
                part = types.Part.from_bytes(data=data, mime_type=mime_type)
            for model in self.GEMINI_IMAGE_MODELS:
                try:
                    response = self.client.models.generate_content(
                        model=model,
                        contents=[part, prompt],  # a video / a long file: it may take minutes, a photo may not
                        config=types.GenerateContentConfig(response_mime_type="application/json", http_options=wait(LONG)),
                    )
                except Exception as error:
                    print(f"ASKODOX MEDIA BRAIN: model={model} mime={mime_type} status=failed "
                          f"error={type(error).__name__}", flush=True)
                    continue
                payload = self._parse_json(str(getattr(response, "text", "") or ""))
                if payload:
                    print(f"ASKODOX MEDIA BRAIN: model={model} mime={mime_type} bytes={len(data)} "
                          f"via={'files' if uploaded is not None else 'inline'} status=success", flush=True)
                    return payload
            return {}
        finally:
            if uploaded is not None:
                try:
                    self.client.files.delete(name=uploaded.name)
                except Exception:
                    pass

    def _upload_media(self, data: bytes, mime_type: str) -> Any | None:
        import io
        import time

        files = getattr(self.client, "files", None)
        if files is None:
            return None
        try:
            uploaded = files.upload(file=io.BytesIO(data), config={"mime_type": mime_type, "http_options": wait(LONG)})
            deadline = time.monotonic() + self.FILE_ACTIVE_TIMEOUT_SECONDS
            while str(getattr(getattr(uploaded, "state", None), "name", getattr(uploaded, "state", ""))
                      ).upper().endswith("PROCESSING"):
                if time.monotonic() > deadline:
                    print("ASKODOX MEDIA BRAIN: upload still processing at timeout", flush=True)
                    return None
                time.sleep(2)
                uploaded = files.get(name=uploaded.name)
            state = str(getattr(getattr(uploaded, "state", None), "name", getattr(uploaded, "state", ""))).upper()
            return None if state.endswith("FAILED") else uploaded
        except Exception as error:
            print(f"ASKODOX MEDIA BRAIN: upload failed error={type(error).__name__}", flush=True)
            return None

    def process_image(
        self,
        sender_mobile: str,
        image_bytes: bytes,
        mime_type: str | None,
        media_ref: str,
        caption: str | None = None,
    ) -> str:
        if not image_bytes:
            return "ఫోటో రాలేదు. మళ్ళీ పంపండి."

        normalized = None
        normalize_started = time.perf_counter()
        try:
            normalized = self.image_normalizer.normalize(image_bytes)
        finally:
            print(
                f"IMAGE LATENCY: id={media_ref or 'unknown'} stage=normalize "
                f"ms={round((time.perf_counter() - normalize_started) * 1000)} "
                f"success={bool(normalized)}",
                flush=True,
            )

        analysis_bytes = normalized.analysis_bytes if normalized else image_bytes
        analysis_mime = normalized.analysis_mime_type if normalized else (mime_type or "image/jpeg")

        ai_started = time.perf_counter()
        payload = self.analyze(
            image_bytes=analysis_bytes,
            mime_type=analysis_mime,
            caption=caption,
        )
        print(
            f"IMAGE LATENCY: id={media_ref or 'unknown'} stage=multimodal_analysis "
            f"ms={round((time.perf_counter() - ai_started) * 1000)} success={bool(payload)}",
            flush=True,
        )
        if payload is None:
            return "ఫోటో అర్థం కాలేదు. మళ్ళీ పంపండి, లేదా అది ఏమిటో ఒక మాట రాయండి."

        subject = " ".join(str(payload.get("subject") or "").strip().split())
        if not subject:
            return "ఫోటో చదవలేకపోయాను. దగ్గరగా, వెలుతురులో తీయండి."

        constraints = payload.get("constraints") if isinstance(payload.get("constraints"), list) else []
        constraints = [str(item).strip() for item in constraints if str(item).strip()]
        brand = self._text(payload.get("brand"))
        model = self._text(payload.get("model"))
        if brand:
            constraints.append(f"brand:{brand}")
        if model:
            constraints.append(f"model:{model}")
        if normalized and normalized.visual_signature:
            constraints.append(f"visual_signature:{normalized.visual_signature}")
            constraints.append(
                f"analysis_size:{normalized.analysis_width}x{normalized.analysis_height}"
            )
            constraints.append(f"preview_bytes:{len(normalized.preview_bytes)}")

        side = str(payload.get("side") or "UNKNOWN").upper()
        request = {
            "side": side,
            "domain": str(payload.get("domain") or "PRODUCT").upper(),
            "subject": subject,
            "quantity": self._number(payload.get("quantity")),
            "unit": self._text(payload.get("unit")),
            "price": self._number(payload.get("price")),
            "currency": self._text(payload.get("currency")) or ("INR" if payload.get("price") is not None else None),
            "when_text": self._text(payload.get("when_text")),
            "location_text": self._text(payload.get("location_text")),
            "location_required": not bool(self._text(payload.get("location_text"))),
            "constraints": constraints,
            "confidence": self._confidence(payload),
        }

        match_started = time.perf_counter()
        if side in {"NEED", "OFFER"}:
            reply = self.live.process_structured(
                sender_mobile,
                request,
                source="image",
                media_ref=media_ref,
            )
            print(
                f"IMAGE LATENCY: id={media_ref or 'unknown'} stage=match_route "
                f"ms={round((time.perf_counter() - match_started) * 1000)}",
                flush=True,
            )
            return reply or f"'{subject}' ఫోటో అర్థమైంది, కానీ మీరు అడిగింది ఇప్పుడు కాలేదు. ఒకసారి టైప్ చేసి చెప్పండి."

        self.pending.save(sender_mobile, media_ref, request)
        print(
            f"IMAGE LATENCY: id={media_ref or 'unknown'} stage=clarification_hold "
            f"ms={round((time.perf_counter() - match_started) * 1000)}",
            flush=True,
        )
        return f"📷 ఫోటోలో '{subject}' అని అర్థమైంది. ఇది మీకు కావాలా, లేక మీరు అమ్మాలా/ఇవ్వాలా?"

    def _analyze_multi_ai(self, image_bytes: bytes, mime_type: str, caption: str | None) -> Optional[Dict[str, Any]]:
        # Owner 2026-11-29 order: Claude first, OpenAI second, Gemini third. The first answer that is
        # acceptable wins; a weaker answer is kept and only used when every provider fails to be acceptable.
        prompt = self._prompt(caption)
        best: Optional[Dict[str, Any]] = None
        best_confidence = -1.0

        def keep(payload: Dict[str, Any], label: str) -> bool:
            nonlocal best, best_confidence
            confidence = self._confidence(payload)
            print(f"ASKODOX IMAGE BRAIN: provider={label} confidence={confidence:.2f} status=success", flush=True)
            if confidence > best_confidence:
                best, best_confidence = payload, confidence
            return self._acceptable(payload)

        if self.anthropic_api_key:
            try:
                payload = self._analyze_claude(prompt, image_bytes, mime_type)
                if keep(payload, f"anthropic model={self.anthropic_model}"):
                    return payload
            except Exception as error:
                print(
                    f"ASKODOX IMAGE BRAIN: provider=anthropic model={self.anthropic_model} status=failed "
                    f"error={type(error).__name__}: {error}",
                    flush=True,
                )

        # Speed fix 9 (owner 2026-12-10, "photo read 13-25 s"): the order stays Claude, OpenAI, Gemini, but OpenAI no
        # longer holds the photo up. Railway logs showed OpenAI taking 6-20 s (often timing out at 20 s) while Gemini
        # answered in 2-3 s. OpenAI now gets a head start of OPENAI_HEAD_START_S; if it has no good read by then,
        # Gemini starts beside it and the FIRST good read wins. A fast OpenAI answer still means Gemini is never asked.
        lanes = self._race_lanes(prompt, image_bytes, mime_type, exact_text=self._wants_exact_text(caption))
        try:
            for payload, label in lanes:
                if keep(payload, label):
                    return payload
        finally:
            lanes.close()

        if best and str(best.get("subject") or "").strip():
            print(f"ASKODOX IMAGE BRAIN: status=best_effort confidence={best_confidence:.2f}", flush=True)
            return best
        return None

    def analyze_with_prompt(
        self,
        images: list[tuple[bytes, str]] | tuple[tuple[bytes, str], ...],
        prompt: str,
        max_models: int = 1,
        allow_second_provider: bool = False,
        fast: bool = False,
        claude: bool = True,
        think: bool = True,
    ) -> tuple[Dict[str, Any], int]:
        """One bounded JSON call over 1..n images with a caller's prompt
        (Vision Inspection). Returns (payload, model_calls). Tries at most
        ``max_models`` Gemini models, then OpenAI only when allowed. Never
        raises for a provider failure: an empty payload means no answer. ``fast`` turns the model's thinking off
        (reading printed text needs none; owner 2026-11-16: a menu photo took 44-75 s with thinking on).
        ``think`` False = the same for Claude, only for a caller whose person waits in front of a live picture (the other
        readers of money, bills and medicines were measured as they are). He is not made to wait for a second reader
        either when Claude itself was slow; when it refused at once, the next one still answers in time."""
        parts = [(data, str(mime or "image/jpeg").lower()) for data, mime in images if data]
        if not parts:
            return {}, 0
        calls = 0
        # Owner 2026-12-02 ("Haiku best, run everything on it"): Haiku reads photos for about a fifteenth of
        # Gemini Flash / GPT-5, so it goes FIRST; Gemini / OpenAI only when Haiku gave nothing or failed. Videos and
        # other files still go to Gemini (Claude reads pictures only). ``claude=False`` = the caller already asked it.
        if claude and self.anthropic_api_key and all(m in CLAUDE_IMAGE_TYPES for _d, m in parts):
            calls += 1
            began = time.monotonic()
            try:
                payload = self._analyze_claude_many(prompt, parts, **({} if think else {"think": False}))
                if payload:
                    print(f"ASKODOX INSPECT BRAIN: provider=anthropic model={self.anthropic_model} "
                          f"images={len(parts)} status=success", flush=True)
                    return payload, calls
                print("ASKODOX INSPECT BRAIN: provider=anthropic status=empty", flush=True)
            except Exception as error:
                print(f"ASKODOX INSPECT BRAIN: provider=anthropic status=failed error={type(error).__name__}",
                      flush=True)
            if not think and time.monotonic() - began > LIVE_WAIT_S / 2:
                return {}, calls
        if self.client is not None:
            for model in self.GEMINI_IMAGE_MODELS[: max(1, int(max_models))]:
                calls += 1
                try:
                    response = self.client.models.generate_content(
                        model=model,
                        contents=[*(types.Part.from_bytes(data=d, mime_type=m) for d, m in parts), prompt],
                        config=(types.GenerateContentConfig(response_mime_type="application/json",
                                                            max_output_tokens=PHOTO_MAX_OUTPUT_TOKENS,
                                                            thinking_config=types.ThinkingConfig(thinking_budget=0))
                                if fast else types.GenerateContentConfig(response_mime_type="application/json", http_options=wait(60),
                                                                         max_output_tokens=PHOTO_MAX_OUTPUT_TOKENS)),
                    )
                    payload = self._parse_json(str(getattr(response, "text", "") or ""))
                    print(f"ASKODOX INSPECT BRAIN: provider=gemini model={model} images={len(parts)} status=success",
                          flush=True)
                    return payload, calls
                except Exception as error:
                    print(f"ASKODOX INSPECT BRAIN: provider=gemini model={model} status=failed "
                          f"error={type(error).__name__}", flush=True)
        if allow_second_provider and self.openai_api_key:
            calls += 1
            try:
                content: list[Dict[str, Any]] = [{"type": "input_text", "text": prompt}]
                for data, mime in parts:
                    encoded = base64.b64encode(data).decode("ascii")
                    content.append({"type": "input_image", "image_url": f"data:{mime};base64,{encoded}",
                                    "detail": "high"})
                response = self.http.post(
                    "https://api.openai.com/v1/responses",
                    headers={"Authorization": f"Bearer {self.openai_api_key}", "Content-Type": "application/json"},
                    json={"model": self.openai_model, "input": [{"role": "user", "content": content}]},
                )
                response.raise_for_status()
                return self._parse_json(self._openai_output_text(response.json())), calls
            except Exception as error:
                print(f"ASKODOX INSPECT BRAIN: provider=openai status=failed error={type(error).__name__}", flush=True)
        return {}, calls

    def _analyze_gemini(self, model: str, prompt: str, image_bytes: bytes, mime_type: str,
                        fast: bool = False) -> Dict[str, Any]:
        response = self.client.models.generate_content(
            model=model,
            contents=[types.Part.from_bytes(data=image_bytes, mime_type=mime_type), prompt],
            config=(types.GenerateContentConfig(response_mime_type="application/json",
                                                thinking_config=types.ThinkingConfig(thinking_budget=0))
                    if fast else types.GenerateContentConfig(response_mime_type="application/json")),
        )
        return self._parse_json(str(getattr(response, "text", "") or ""))

    def _analyze_openai(self, prompt: str, image_bytes: bytes, mime_type: str,
                        timeout: float | None = None) -> Dict[str, Any]:
        encoded = base64.b64encode(image_bytes).decode("ascii")
        data_url = f"data:{mime_type};base64,{encoded}"
        response = self.http.post(
            "https://api.openai.com/v1/responses",
            headers={"Authorization": f"Bearer {self.openai_api_key}", "Content-Type": "application/json"},
            json={
                "model": self.openai_model,
                "input": [{
                    "role": "user",
                    "content": [
                        {"type": "input_text", "text": prompt},
                        {"type": "input_image", "image_url": data_url, "detail": "high"},
                    ],
                }],
            },
            **({"timeout": timeout} if timeout else {}),
        )
        response.raise_for_status()
        return self._parse_json(self._openai_output_text(response.json()))

    def _analyze_claude_many(self, prompt: str, parts: list[tuple[bytes, str]], think: bool = True) -> Dict[str, Any]:
        """One Haiku call over 1..n pictures; the JSON it wrote ({} when none). Long output allowed (a full menu)."""
        content: list[Dict[str, Any]] = [
            {"type": "image", "source": {"type": "base64", "media_type": mime,
                                         "data": base64.b64encode(data).decode("ascii")}}
            for data, mime in parts
        ]
        if not think and len(content) > 1:
            # the live camera compares picture with picture: without a number before each, first and last were mixed up
            # (real model, 2026-12-28)
            content = [b for i, picture in enumerate(content, 1) for b in ({"type": "text", "text": f"Picture {i}:"}, picture)]
        content.append({"type": "text", "text": prompt + "\nReturn ONLY the JSON object, no markdown."})

        def ask(**extra: Any) -> Any:
            return self.http.post(
                "https://api.anthropic.com/v1/messages",
                headers={"x-api-key": self.anthropic_api_key, "anthropic-version": "2023-06-01",
                         "content-type": "application/json"},
                json={"model": self.anthropic_model, "max_tokens": CLAUDE_PHOTO_MAX_TOKENS, **extra,
                      "messages": [{"role": "user", "content": content}]},
                timeout=75.0 if think else LIVE_WAIT_S,
            )

        response = ask() if think else ask(thinking={"type": "disabled"})
        if not think and getattr(response, "status_code", 200) == 400 and "thinking" in str(getattr(response, "text", "")):
            response = ask()
        response.raise_for_status()
        data = response.json()
        text = "\n".join(
            str(block.get("text") or "")
            for block in (data.get("content") or [])
            if isinstance(block, dict) and block.get("type") == "text"
        ).strip()
        payload = self._parse_json(text)
        return payload if isinstance(payload, dict) else {}

    OPENAI_HEAD_START_S = 4.0
    OPENAI_RACE_TIMEOUT_S = 12.0
    _EXACT_TEXT = re.compile(r"read every|printed field|exactly|aadhaar|aadhar|pan card|kyc|licen[cs]e|passport|"
                             r"\bbill\b|invoice|receipt|document|statement|ఆధార్|బిల్లు|రసీదు", re.IGNORECASE)
    _TEXT_DOMAINS = {"DOCUMENT", "SCREEN"}

    @classmethod
    def _wants_exact_text(cls, caption: str | None) -> bool:
        return bool(caption) and bool(cls._EXACT_TEXT.search(str(caption)))

    def _race_lanes(self, prompt: str, image_bytes: bytes, mime_type: str, exact_text: bool = False):
        """Yields (payload, label) from OpenAI and Gemini as they arrive: OpenAI first, Gemini once OpenAI has had
        its head start (or failed). The caller stops at the first acceptable read; lanes still running are left to
        finish on their own (their answers are dropped).

        Text-heavy reads keep the old order in full (review 2026-12-11): when the caption asks for exact text (ID,
        bill, document) Gemini waits for OpenAI to finish, and a Gemini read of a DOCUMENT / SCREEN is held back while
        OpenAI is still reading, so OpenAI's high-detail read still wins there when it is good."""
        import concurrent.futures as cf
        import contextvars

        if not self.openai_api_key and self.client is None:
            return

        def openai_lane() -> list:
            try:
                payload = self._analyze_openai(prompt, image_bytes, mime_type,
                                               timeout=None if exact_text else self.OPENAI_RACE_TIMEOUT_S)
                return [(payload, f"openai model={self.openai_model}")]
            except Exception as error:
                print(f"ASKODOX IMAGE BRAIN: provider=openai model={self.openai_model} status=failed "
                      f"error={type(error).__name__}: {error}", flush=True)
                return []

        def gemini_lane() -> list:
            out: list = []
            for index, model in enumerate(self.GEMINI_IMAGE_MODELS):
                try:
                    # Owner 2026-11-22: the first read runs without thinking -- it only reads what the photo shows; a
                    # weak read still goes to the next model WITH thinking, so quality never drops.
                    payload = self._analyze_gemini(model, prompt, image_bytes, mime_type, fast=index == 0)
                    out.append((payload, f"gemini model={model}"))
                    if self._acceptable(payload):
                        break
                except Exception as error:
                    print(f"ASKODOX IMAGE BRAIN: provider=gemini model={model} status=failed "
                          f"error={type(error).__name__}: {error}", flush=True)
            return out

        pool = cf.ThreadPoolExecutor(max_workers=2, thread_name_prefix="image-brain")
        try:
            def start(lane):
                return pool.submit(contextvars.copy_context().run, lane)

            pending: dict = {}
            held: list = []  # Gemini text reads waiting for OpenAI
            if self.openai_api_key:
                openai = start(openai_lane)
                pending[openai] = "openai"
                head = None if exact_text or self.client is None else self.OPENAI_HEAD_START_S
                done, _ = cf.wait([openai], timeout=head)
                if done:
                    pending.pop(openai)
                    for row in openai.result():
                        yield row
            if self.client is not None:
                pending[start(gemini_lane)] = "gemini"
            while pending:
                done, _ = cf.wait(list(pending), return_when=cf.FIRST_COMPLETED)
                # OpenAI first when both finished together (owner order).
                for future in sorted(done, key=lambda f: pending[f] != "openai"):
                    lane = pending.pop(future)
                    for row in future.result():
                        text_read = str(row[0].get("domain") or "").upper() in self._TEXT_DOMAINS
                        if lane == "gemini" and text_read and "openai" in pending.values():
                            held.append(row)
                        else:
                            yield row
            for row in held:
                yield row
        finally:
            pool.shutdown(wait=False)

    def _analyze_claude(self, prompt: str, image_bytes: bytes, mime_type: str) -> Dict[str, Any]:
        encoded = base64.b64encode(image_bytes).decode("ascii")
        # Production 2026-12-22: the model thinks by default and used up all 1024 tokens on a bill photo, so its answer was
        # empty ("no json") and two more readers had to run. Reading needs no thinking, and a full bill needs the room.
        def ask(**extra: Any):
            return self.http.post(
                "https://api.anthropic.com/v1/messages",
                headers={"x-api-key": self.anthropic_api_key, "anthropic-version": "2023-06-01",
                         "content-type": "application/json"},
                json={
                    "model": self.anthropic_model,
                    "max_tokens": 4096,
                    **extra,
                    "messages": [{
                        "role": "user",
                        "content": [
                            {"type": "image", "source": {"type": "base64", "media_type": mime_type, "data": encoded}},
                            {"type": "text", "text": prompt},
                        ],
                    }],
                },
                timeout=30.0,
            )

        response = ask(thinking={"type": "disabled"})
        if getattr(response, "status_code", 200) == 400 and "thinking" in str(getattr(response, "text", "")):
            response = ask()
        response.raise_for_status()
        data = response.json()
        text = "\n".join(
            str(block.get("text") or "")
            for block in (data.get("content") or [])
            if isinstance(block, dict) and block.get("type") == "text"
        ).strip()
        return self._parse_json(text)

    def _acceptable(self, payload: Dict[str, Any]) -> bool:
        subject = str(payload.get("subject") or "").strip()
        return bool(subject) and self._confidence(payload) >= self.min_confidence

    @staticmethod
    def _openai_output_text(data: Dict[str, Any]) -> str:
        direct = data.get("output_text")
        if isinstance(direct, str) and direct.strip():
            return direct.strip()
        chunks = []
        for item in data.get("output") or []:
            if not isinstance(item, dict):
                continue
            for content in item.get("content") or []:
                if isinstance(content, dict) and content.get("type") == "output_text" and content.get("text"):
                    chunks.append(str(content["text"]))
        return "\n".join(chunks).strip()

    def process_text(self, sender_mobile: str, message: str) -> Optional[str]:
        pending = self.pending.get(sender_mobile)
        if not pending:
            return None
        side = self._side_from_text(message)
        if side is None:
            return None
        request = dict(pending.get("request") or {})
        request["side"] = side
        self.pending.clear(sender_mobile)
        reply = self.live.process_structured(
            sender_mobile=sender_mobile,
            request=request,
            source="image",
            media_ref=str(pending.get("media_ref") or ""),
        )
        return reply or "సేవ్ కాలేదు. మీకు ఏం కావాలో చిన్నగా టైప్ చేసి చెప్పండి."

    @classmethod
    def _side_from_text(cls, message: str) -> Optional[str]:
        text = " ".join(str(message or "").casefold().strip().split())
        if not text:
            return None
        if any(word in text for word in cls.NEED_WORDS):
            return "NEED"
        if any(word in text for word in cls.OFFER_WORDS):
            return "OFFER"
        return None

    @staticmethod
    def _prompt(caption: str | None) -> str:
        cap = str(caption or "").strip()
        return (
            "You are ASKODOX universal visual intelligence. Analyze the attached photo or screenshot across any supported domain, not only commerce. "
            "Return exactly one JSON object and no markdown. Preserve meaningful text that is actually visible in the image in visible_text; do not paraphrase or invent it. "
            "Identify the most useful subject for the user's context, including products, services, work/jobs, documents, vehicles, places, appointments or other visible subjects. "
            "Use caption only to infer user intent. If caption clearly means wants/buys/needs, side=NEED. "
            "If caption clearly means sells/has/offers/provides, side=OFFER. Otherwise side=UNKNOWN. "
            "A list, slip, notebook page, table, scale or calculator tape with FIGURES: visible_text holds EVERY row in reading order, none left out and none twice, "
            "column by column when the page has columns, rows parted by ' ; ', a serial number as '1) 45.5', what the figures are (weight, count, rupees) first; a "
            "decimal point exactly where it stands; a digit you are not sure of gets '?' after the figure; a total written there as 'TOTAL written: ...', never a "
            "total of your own. "
            "domain SCREEN = a photo or screenshot of a phone / computer screen, website, app, online form or portal page "
            "(put its headings, field labels, selected options and buttons in visible_text, in reading order). "
            "Choose the closest domain. Never invent price, quantity, brand, model, location, intent or visible text. Confidence should reflect certainty.\n"
            "image_request comes from the caption ONLY, in any language: EDIT when the caption asks to change, retouch, combine or restyle the attached photo(s) "
            "(for example put something from one photo onto another person, remove or add a beard, change hair, clothes, background or colour); "
            "CREATE when it asks to make a new picture, poster or design from it; VIDEO when it asks to make a video / reel from the photo(s); "
            "STEPS when it asks how to use, operate, set up or fix the thing in the photo (the steps are drawn on the photo); "
            "NONE for anything else (questions about what it is, buying, selling, no caption).\n"
            "Schema: {\"side\":\"NEED|OFFER|UNKNOWN\",\"domain\":\"PRODUCT|SERVICE|WORK|WORKERS|DOCUMENT|SCREEN|VEHICLE|PLACE|APPOINTMENT|OTHER\","
            "\"subject\":\"short free-form name\",\"visible_text\":string|null,\"brand\":string|null,\"model\":string|null,"
            "\"quantity\":number|null,\"unit\":string|null,\"price\":number|null,\"currency\":string|null,"
            "\"when_text\":string|null,\"location_text\":string|null,\"constraints\":[string],\"image_request\":\"EDIT|CREATE|VIDEO|STEPS|NONE\",\"confidence\":0..1}.\n"
            f"Caption: {cap if cap else '<none>'}"
        )

    @staticmethod
    def _parse_json(raw: str) -> Dict[str, Any]:
        text = str(raw or "").strip()
        if text.startswith("```"):
            text = re.sub(r"^```(?:json)?\s*", "", text, flags=re.I)
            text = re.sub(r"\s*```$", "", text)
        try:
            data = json.loads(text)
        except json.JSONDecodeError:
            start, end = text.find("{"), text.rfind("}")
            if start < 0 or end <= start:
                raise ValueError("no json")
            try:
                data = json.loads(text[start:end + 1])
            except json.JSONDecodeError:
                # Owner 2026-11-24: a 27-line purchase bill came back cut off mid-row -> "could not read" twice. Keep
                # every COMPLETE row: cut after the last finished object and close what is still open.
                data = json.loads(_close_cut_json(text[start:]))
        if not isinstance(data, dict):
            raise ValueError("invalid json")
        return data

    @staticmethod
    def _confidence(payload: Dict[str, Any]) -> float:
        try:
            return max(0.0, min(float(payload.get("confidence") or 0.0), 1.0))
        except (TypeError, ValueError):
            return 0.0

    @staticmethod
    def _text(value: Any) -> Optional[str]:
        if value is None:
            return None
        value = " ".join(str(value).strip().split())
        return value or None

    @staticmethod
    def _number(value: Any) -> Optional[float]:
        if value is None or value == "" or isinstance(value, bool):
            return None
        if isinstance(value, (int, float)):
            return float(value)
        cleaned = re.sub(r"[^0-9.\-]", "", str(value))
        if not cleaned:
            return None
        try:
            return float(cleaned)
        except ValueError:
            return None


def _video_study_schema() -> str:
    """The grounded study fields, returned by the SAME video call."""
    from app.services.video_study import STUDY_SCHEMA

    return "In the same JSON object also return these fields. " + STUDY_SCHEMA
