"""Cash count (owner 2026-12-01, from a cash-counting-machine reel): a photo of notes / coins spread out -> how many of
each rupee value and the total, for the person to check. A simple facility for everyone (home, shop, delivery cash,
wedding covers, collections) -- never a business-only page.

Reading: Claude Haiku first (the owner: "Haiku is enough for this"), then the other photo readers only when Haiku gave
nothing. Nothing is stored: the photo and the slip stay on the person's phone.

Honest limits (shown in the app as hints, never hidden):
- a phone photo cannot say a note is fake -- a note that LOOKS different is only "check this one by hand";
- notes on top of each other / a bundle cannot be counted exactly -- the reader says so (``stacked``).
"""
from __future__ import annotations

from typing import Any, Dict, List, Tuple

# Rupee values in circulation. 2000 notes were withdrawn from circulation (RBI, 2023) but are still legal tender.
NOTE_VALUES = (2000, 500, 200, 100, 50, 20, 10, 5)
COIN_VALUES = (20, 10, 5, 2, 1)
MAX_PIECES_PER_VALUE = 1000

PROMPT = (
    "You count Indian rupee money in ONE photo: paper notes and coins spread on a table or held up. Return ONLY JSON: "
    "{\"notes\": [{\"value\": number, \"count\": number}], \"coins\": [{\"value\": number, \"count\": number}], "
    "\"unclear\": number, \"looks_odd\": number, \"stacked\": true or false, \"not_money\": true or false}. "
    "notes = each note value you can SEE and read (2000, 500, 200, 100, 50, 20, 10, 5) with how many of that value. "
    "coins = each coin value you can read (20, 10, 5, 2, 1) with how many. Count every piece once; a note half under "
    "another counts if you can still read its value. unclear = pieces you can see but cannot read the value of. "
    "looks_odd = notes whose colour, size or print look different from a real note of that value (do NOT call them "
    "fake). stacked = true when notes lie on top of each other or in a bundle so an exact count is not possible. "
    "not_money = true when there is no rupee money in the photo. NEVER guess a value or a count you cannot see; "
    "leave it out and add it to unclear."
)

HINTS = ("not_money", "stacked", "unclear", "odd")


def _int(value: Any) -> int:
    try:
        number = int(float(str(value).replace(",", "").strip()))
    except (TypeError, ValueError):
        return 0
    return number if number > 0 else 0


def _lines(raw: Any, kind: str, allowed: Tuple[int, ...]) -> Dict[int, int]:
    counts: Dict[int, int] = {}
    if not isinstance(raw, list):
        return counts
    for row in raw[:30]:
        if not isinstance(row, dict):
            continue
        value, count = _int(row.get("value")), _int(row.get("count"))
        if value in allowed and count:
            counts[value] = min(MAX_PIECES_PER_VALUE, counts.get(value, 0) + count)
    return counts


def clean(payload: Any) -> Dict[str, Any]:
    """The reader's answer as plain, bounded data. ``read`` False = nothing countable came back."""
    data = payload if isinstance(payload, dict) else {}
    notes = _lines(data.get("notes"), "note", NOTE_VALUES)
    coins = _lines(data.get("coins"), "coin", COIN_VALUES)
    lines: List[Dict[str, Any]] = []
    for kind, counts in (("note", notes), ("coin", coins)):
        for value in sorted(counts, reverse=True):
            lines.append({"kind": kind, "value": value, "count": counts[value],
                          "amount_paise": value * counts[value] * 100})
    unclear = min(MAX_PIECES_PER_VALUE, _int(data.get("unclear")))
    odd = min(MAX_PIECES_PER_VALUE, _int(data.get("looks_odd")))
    hints = []
    if data.get("not_money") is True and not lines:
        hints.append("not_money")
    if data.get("stacked") is True:
        hints.append("stacked")
    if unclear:
        hints.append("unclear")
    if odd:
        hints.append("odd")
    return {"read": bool(lines), "lines": lines, "pieces": sum(line["count"] for line in lines),
            "total_paise": sum(line["amount_paise"] for line in lines), "unclear": unclear, "looks_odd": odd,
            "hints": hints}


def count(image_service: Any, photo: Tuple[bytes, str]) -> Dict[str, Any]:
    """(bytes, mime) -> the count. Haiku first, other readers only when Haiku gave nothing. Never raises."""
    data, mime = photo
    if not data or image_service is None:
        return clean(None)
    if getattr(image_service, "anthropic_api_key", "") and hasattr(image_service, "_analyze_claude"):
        try:
            out = clean(image_service._analyze_claude(PROMPT, data, mime))
            print(f"ASKODOX CASH COUNT: provider=anthropic read={out['read']} pieces={out['pieces']}", flush=True)
            if out["read"] or "not_money" in out["hints"]:
                return out
        except Exception as error:
            print(f"ASKODOX CASH COUNT: provider=anthropic status=failed error={type(error).__name__}", flush=True)
    if hasattr(image_service, "analyze_with_prompt"):
        try:
            try:
                payload, _calls = image_service.analyze_with_prompt([(data, mime)], PROMPT, max_models=1,
                                                                    allow_second_provider=True, fast=True,
                                                                    claude=False)
            except TypeError:
                payload, _calls = image_service.analyze_with_prompt([(data, mime)], PROMPT, max_models=1,
                                                                    allow_second_provider=True)
            out = clean(payload)
            print(f"ASKODOX CASH COUNT: provider=fallback read={out['read']} pieces={out['pieces']}", flush=True)
            return out
        except Exception as error:
            print(f"ASKODOX CASH COUNT: provider=fallback status=failed error={type(error).__name__}", flush=True)
    return clean(None)
