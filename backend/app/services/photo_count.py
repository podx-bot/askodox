"""Photo count (owner 2026-12-01): one phone photo -> how many of a thing (bricks, bottles, eggs, sacks, pipes,
items on a counter / shelf / in a basket), with a dot on each one so the person can fix the count by tapping.
Same reader as cash count (Claude Haiku first, other readers only when Haiku gave nothing). The photo is never
kept. Used by Tools, self-shopping exit check and shelf / stock checks -- one engine, never per category."""
from __future__ import annotations

import re
from typing import Any, Dict, List, Sequence, Tuple

MAX_POINTS = 400

PROMPT = """Count things in this photo.
What to count: %(what)s
Rules:
- Count each separate, visible %(target)s once. Partly hidden ones count when you can see they are there.
- Give the centre of EACH one as [x, y], numbers 0-1000 across and down the photo.
- If items are stacked or packed so deep that you cannot see each one, say so in hints ("stacked") and count only
  what you can see.
- Never guess a number you did not point at.
Answer JSON only:
{"what": "<the thing counted, 1-3 words, in the language of the request>", "count": <int>,
 "points": [[x, y], ...], "hints": ["stacked" | "blurry" | "too_many" | "nothing_found"]}"""

HINTS = ("stacked", "blurry", "too_many", "nothing_found")

# Camera AI (owner 2026-12-11): produce / fish sorting asks for a grade per item (ripe / half / raw / spoiled ...).
GRADES_PROMPT = """
Also give EACH one its grade, exactly one of: %(grades)s. Then each point is [x, y, "<grade>"]."""
MAX_GRADES = 6


def grades_of(raw: Any) -> List[str]:
    """The asked grades: short plain words, at most 6, no repeats."""
    out: List[str] = []
    for g in raw if isinstance(raw, (list, tuple)) else []:
        word = re.sub(r"[^a-z_ -]", "", str(g or "").lower()).strip()[:20]
        if word and word not in out:
            out.append(word)
        if len(out) >= MAX_GRADES:
            break
    return out


def _prompt(what: str, grades: Sequence[str] = ()) -> str:
    w = " ".join(str(what or "").split())[:60]
    if w:
        out = PROMPT % {"what": w, "target": w}
    else:
        out = PROMPT % {"what": "the main kind of item that repeats in the photo (decide it and name it)",
                        "target": "item of that kind"}
    if grades:
        out += GRADES_PROMPT % {"grades": ", ".join(grades)}
    return out


def clean(payload: Any, what: str = "", grades: Sequence[str] = ()) -> Dict[str, Any]:
    """Model answer -> {read, what, count, points, hints}. Count = the dots (never a number without dots).
    With [grades]: also ``point_grades`` (one per point, "" when the model gave none of the asked grades) and
    ``groups`` (count per grade)."""
    points: List[List[int]] = []
    point_grades: List[str] = []
    hints: List[str] = []
    name = " ".join(str(what or "").split())[:60]
    if isinstance(payload, dict):
        raw = payload.get("points")
        for p in raw if isinstance(raw, list) else []:
            if isinstance(p, (list, tuple)) and len(p) >= 2:
                try:
                    x, y = int(round(float(p[0]))), int(round(float(p[1])))
                except (TypeError, ValueError):
                    continue
                if 0 <= x <= 1000 and 0 <= y <= 1000:
                    points.append([x, y])
                    g = str(p[2]).strip().lower() if len(p) >= 3 else ""
                    point_grades.append(g if g in grades else "")
            if len(points) >= MAX_POINTS:
                hints.append("too_many")
                break
        for h in payload.get("hints") if isinstance(payload.get("hints"), list) else []:
            if str(h) in HINTS and str(h) not in hints:
                hints.append(str(h))
        if not name:
            name = " ".join(str(payload.get("what") or "").split())[:60]
    if not points and "nothing_found" not in hints and isinstance(payload, dict):
        hints.append("nothing_found")
    out: Dict[str, Any] = {"read": bool(points), "what": name, "count": len(points), "points": points,
                           "hints": hints}
    if grades:
        out["point_grades"] = point_grades
        out["groups"] = {g: point_grades.count(g) for g in grades}
        if "" in point_grades:
            out["groups"]["other"] = point_grades.count("")
    return out


def count(image_service: Any, photo: Tuple[bytes, str], what: str = "",
          grades: Sequence[str] = ()) -> Dict[str, Any]:
    """(bytes, mime) + what to count (+ grades) -> the count with a dot per item. Never raises."""
    data, mime = photo
    if not data or image_service is None:
        return clean(None, what, grades)
    prompt = _prompt(what, grades)
    if getattr(image_service, "anthropic_api_key", "") and hasattr(image_service, "_analyze_claude"):
        try:
            out = clean(image_service._analyze_claude(prompt, data, mime), what, grades)
            print(f"ASKODOX PHOTO COUNT: provider=anthropic read={out['read']} count={out['count']}", flush=True)
            if out["read"]:
                return out
        except Exception as error:
            print(f"ASKODOX PHOTO COUNT: provider=anthropic status=failed error={type(error).__name__}", flush=True)
    if hasattr(image_service, "analyze_with_prompt"):
        try:
            try:
                payload, _calls = image_service.analyze_with_prompt([(data, mime)], prompt, max_models=1,
                                                                    allow_second_provider=True, fast=True,
                                                                    claude=False)
            except TypeError:
                payload, _calls = image_service.analyze_with_prompt([(data, mime)], prompt, max_models=1,
                                                                    allow_second_provider=True)
            out = clean(payload, what, grades)
            print(f"ASKODOX PHOTO COUNT: provider=fallback read={out['read']} count={out['count']}", flush=True)
            return out
        except Exception as error:
            print(f"ASKODOX PHOTO COUNT: provider=fallback status=failed error={type(error).__name__}", flush=True)
    return clean(None, what, grades)
