"""Note check (owner 2026-12-01, after the cash count): look at ONE rupee note in 3 phone photos -- flat, tilted, held
against a light -- and optionally a 4th under a UV torch, and say which of the RBI's visible security features were seen.

What a phone CAN check (RBI "Security Features of Indian Banknotes"): the windowed security thread, the colour shift
(numeral on 200 / 500 / 2000 and the thread on 100+ turn green -> blue when tilted), the watermark and a continuous thread
when held to light, the see-through register; under a UV torch the thread / number panels glow. What it CANNOT: magnetic
ink, infra-red marks, paper feel. So the answer is never "genuine" or "fake": only ``looks_ok`` (every check taken passed),
``doubt`` (a check failed -> take it to a bank) or ``unclear`` (photos not good enough). Nothing is stored.

Reading: Claude Haiku first (the same reader as the cash count), the other photo readers only when Haiku gave nothing.
"""
from __future__ import annotations

import base64
from typing import Any, Dict, List, Sequence, Tuple

KINDS = ("flat", "tilt", "light", "uv")
NOTE_VALUES = (2000, 500, 200, 100, 50, 20, 10, 5)
NUMERAL_SHIFT = {200, 500, 2000}  # colour-shifting ink numeral (RBI)
THREAD_SHIFT_FROM = 100  # 100 and above: thread colour shift green -> blue
STATES = ("pass", "fail", "unclear")

# check id -> photo kind it needs
CHECKS = (
    ("thread_window", "flat"),
    ("numeral_shift", "tilt"),
    ("thread_shift", "tilt"),
    ("watermark", "light"),
    ("thread_line", "light"),
    ("see_through", "light"),
    ("uv_glow", "uv"),
)

PROMPT = (
    "You check ONE Indian rupee banknote from photos. Each photo is labelled before it: FLAT (note lying flat, front), "
    "TILT (same note tilted at an angle), LIGHT (held up against a light), UV (under an ultraviolet torch). Return ONLY "
    "JSON: {\"value\": number or null, \"checks\": {\"thread_window\": s, \"numeral_shift\": s, \"thread_shift\": s, "
    "\"watermark\": s, \"thread_line\": s, \"see_through\": s, \"uv_glow\": s}} where each s is \"pass\", \"fail\" or "
    "\"unclear\". value = the note's denomination you can read. thread_window (FLAT): the windowed security thread is "
    "seen as dashes on the front. numeral_shift (FLAT vs TILT): the big denomination numeral changes from green to blue. "
    "thread_shift (FLAT vs TILT): the thread changes from green to blue. watermark (LIGHT): the Mahatma Gandhi portrait "
    "and the denomination numeral watermark appear in the blank area. thread_line (LIGHT): the thread shows as one "
    "continuous line. see_through (LIGHT): the small floral denomination numeral looks whole. uv_glow (UV): the thread and "
    "the number panels glow while the paper stays dull. Use \"fail\" ONLY when the photo clearly shows the feature missing "
    "or wrong; a blurred, dark, cut or missing photo is \"unclear\". Never say genuine or fake."
)


def _clean_state(value: Any) -> str:
    text = str(value or "").strip().lower()
    return text if text in STATES else "unclear"


def applies(check: str, value: int) -> bool:
    """Whether this feature exists on this note value (RBI)."""
    if check == "numeral_shift":
        return value in NUMERAL_SHIFT
    if check == "thread_shift":
        return value >= THREAD_SHIFT_FROM
    return True


def clean(payload: Any, taken: Sequence[str]) -> Dict[str, Any]:
    """Reader's answer -> bounded result. Checks whose photo was not taken, or that the note does not carry, are left
    out. verdict: doubt (any fail) / looks_ok (3+ checks, all pass) / unclear."""
    data = payload if isinstance(payload, dict) else {}
    raw_value = data.get("value")
    try:
        value = int(float(str(raw_value)))
    except (TypeError, ValueError):
        value = 0
    if value not in NOTE_VALUES:
        value = 0
    raw = data.get("checks") if isinstance(data.get("checks"), dict) else {}
    checks: List[Dict[str, str]] = []
    for check, kind in CHECKS:
        if kind not in taken:
            continue
        if check in ("numeral_shift", "thread_shift") and "flat" not in taken:
            continue
        if value and not applies(check, value):
            continue
        checks.append({"id": check, "photo": kind, "state": _clean_state(raw.get(check))})
    states = [c["state"] for c in checks]
    if "fail" in states:
        verdict = "doubt"
    elif len(states) >= 3 and all(s == "pass" for s in states):
        verdict = "looks_ok"
    else:
        verdict = "unclear"
    return {"read": bool(value or any(s != "unclear" for s in states)), "value": value, "checks": checks,
            "verdict": verdict}


def _claude(image_service: Any, photos: Sequence[Tuple[str, bytes, str]]) -> Any:
    content: List[Dict[str, Any]] = []
    for kind, data, mime in photos:
        content.append({"type": "text", "text": kind.upper()})
        content.append({"type": "image", "source": {"type": "base64", "media_type": mime,
                                                    "data": base64.b64encode(data).decode("ascii")}})
    content.append({"type": "text", "text": PROMPT})
    response = image_service.http.post(
        "https://api.anthropic.com/v1/messages",
        headers={"x-api-key": image_service.anthropic_api_key, "anthropic-version": "2023-06-01",
                 "content-type": "application/json"},
        json={"model": image_service.anthropic_model, "max_tokens": 600,
              "messages": [{"role": "user", "content": content}]},
        timeout=40.0,
    )
    response.raise_for_status()
    text = "\n".join(str(b.get("text") or "") for b in (response.json().get("content") or [])
                     if isinstance(b, dict) and b.get("type") == "text")
    return image_service._parse_json(text)


def check(image_service: Any, photos: Sequence[Tuple[str, bytes, str]]) -> Dict[str, Any]:
    """[(kind, bytes, mime)] -> result. Haiku first, others only when Haiku gave nothing. Never raises."""
    photos = [(k, d, m) for k, d, m in photos if k in KINDS and d]
    taken = [k for k, _d, _m in photos]
    if not photos or image_service is None:
        return clean(None, taken)
    if getattr(image_service, "anthropic_api_key", "") and hasattr(image_service, "http"):
        try:
            out = clean(_claude(image_service, photos), taken)
            print(f"ASKODOX NOTE CHECK: provider=anthropic verdict={out['verdict']} value={out['value']}", flush=True)
            if out["read"]:
                return out
        except Exception as error:
            print(f"ASKODOX NOTE CHECK: provider=anthropic status=failed error={type(error).__name__}", flush=True)
    if hasattr(image_service, "analyze_with_prompt"):
        try:
            labelled = PROMPT + " Photos in order: " + ", ".join(k.upper() for k in taken) + "."
            try:
                payload, _ = image_service.analyze_with_prompt([(d, m) for _k, d, m in photos], labelled, max_models=1,
                                                               allow_second_provider=True, fast=True,
                                                                    claude=False)
            except TypeError:
                payload, _ = image_service.analyze_with_prompt([(d, m) for _k, d, m in photos], labelled, max_models=1,
                                                               allow_second_provider=True)
            out = clean(payload, taken)
            print(f"ASKODOX NOTE CHECK: provider=fallback verdict={out['verdict']}", flush=True)
            return out
        except Exception as error:
            print(f"ASKODOX NOTE CHECK: provider=fallback status=failed error={type(error).__name__}", flush=True)
    return clean(None, taken)
