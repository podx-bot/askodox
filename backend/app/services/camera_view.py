"""WHAT THIS CAMERA CAN DO FROM HERE (owner 2026-12-25, docs/designs/camera-teamwork): the phone is stood somewhere; it
says what it sees from there, what it can and cannot catch, and whether the work the owner wants can be done from this
place. The AI only tells what is in the picture and where; which way to move the phone is worked out here, in code.
"""
from __future__ import annotations

import json
from typing import Any, Dict, List, Optional, Sequence

LINES = 3
# How the phone stands for a kind of work: the drawing the app shows, and how much of the picture's width the wanted
# thing must fill (digits and money need to be near, a door or a queue does not).
STAND = {"scale": ("near", 0.22), "counter": ("above", 0.40), "line": ("high", 0.0), "spot": ("high", 0.0),
         "people": ("high", 0.0), "night": ("high", 0.0)}
EDGE = 0.02
OFF_CENTRE = 0.22

PROMPT = """This is ONE still picture from a phone just put up as a fixed camera in a shop (faces are blurred on purpose).
Never describe, name or identify any person. Say only what is really visible.
%(want)sReply ONLY with JSON:
{"sees": up to 5 things or places clearly in the picture, each {"te": "...", "en": "..."} (1-3 words),
 "can": up to 3 HAPPENINGS useful to a shop owner that a camera left exactly here would catch (customers coming, goods handed
   over, a scale used, money put down, a place left empty ...), each {"te": "...", "en": "..."} (2-5 words),
 "cannot": up to 3 things a shop owner may want that can NOT be read from here (too far, hidden, too small, turned away),
   each {"te": "...", "en": "..."} (2-5 words),
 "where": [left, top, right, bottom] of the wanted thing in the picture (0..1 of width / height), or null when it is not
   in the picture or no work was named,
 "clear": true only when the wanted thing is close, sharp and not hidden enough for that work, else false}
Never list who people are, their looks, clothes, height or gestures, serial numbers, or whether money is genuine.
Telugu must be simple everyday spoken Telugu in Telugu script, respectful."""


def prompt_for(want: Optional[Dict[str, Any]]) -> str:
    line = ""
    if want:
        line = f"The owner wants this camera to do ONE work: {json.dumps(want['look'] or want['en'], ensure_ascii=False)}\n"
    return PROMPT % {"want": line}


def _pairs(raw: Any, limit: int) -> List[Dict[str, str]]:
    from app.services.camera_clip_look import _pair

    out = []
    for item in raw if isinstance(raw, list) else ():
        words = _pair(item, 40)
        if words["te"] and words["en"] and words not in out:
            out.append(words)
    return out[:limit]


def moves(box: Sequence[float], least: float) -> List[str]:
    """Which way to move the phone so the wanted thing fits, the most important first, at most two."""
    left, top, right, bottom = box
    # a near thing cut by the edge must come inside; a floor or a queue may well run out of the picture
    cut = [least > 0 and c for c in (left <= EDGE, top <= EDGE, right >= 1 - EDGE, bottom >= 1 - EDGE)]
    if (cut[0] and cut[2]) or (cut[1] and cut[3]):
        return []  # it fills the picture: near enough
    out = ["closer"] if right - left < least else []
    x, y = (left + right) / 2 - 0.5, (top + bottom) / 2 - 0.5
    if abs(x) > OFF_CENTRE or cut[0] or cut[2]:
        out.append("left" if x < 0 else "right")
    if abs(y) > OFF_CENTRE or cut[1] or cut[3]:
        out.append("up" if y < 0 else "down")
    return out[:2]


def clean(payload: Any, want: Optional[Dict[str, Any]]) -> Dict[str, Any]:
    """``fits`` None = no work named; False = move it (``moves`` empty + ``found`` False = not in the picture at all)."""
    from app.services.camera_plan_look import _unit_box

    data = payload if isinstance(payload, dict) else {}
    sees = _pairs(data.get("sees"), 5)
    out: Dict[str, Any] = {"read": bool(sees), "sees": sees, "can": _pairs(data.get("can"), LINES),
                           "cannot": _pairs(data.get("cannot"), LINES), "fits": None, "found": False, "moves": [],
                           "stand": ""}
    if want is None or not sees:
        return out
    stand, least = STAND.get(str(want.get("way") or ""), ("high", 0.0))
    box = _unit_box(data.get("where"), 0.01)
    out["stand"] = stand
    out["found"] = box is not None
    out["moves"] = moves(box, least) if box else []
    out["fits"] = box is not None and not out["moves"] and data.get("clear") is True
    return out
