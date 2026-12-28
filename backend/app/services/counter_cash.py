"""MONEY OF ONE SALE AT THE COUNTER (owner 2026-12-25, docs/designs/camera-teamwork): a customer gives 500, gets 420
back, asks for his 500 again and pays 80 -- and keeps the change. The camera above the counter reads the notes of each
hand-over; the sum of ONE sale says at once that money is missing. No person is ever judged or recognised: only the sum.

The model says what it reads AND the colour of each note; code keeps a note only when the two fit. A note that is not
certain is a question for the seller ("is this a 500?"), never a guess and never part of the sum.
"""
from __future__ import annotations

from typing import Any, Dict, List, Sequence, Tuple

# Colours of the notes in use, new and old series, as the model names them. Two values one digit apart (20 / 200,
# 50 / 500, 10 / 100) never share a colour: that is what keeps a missed zero out of the sum.
COLOURS: Dict[int, Tuple[str, ...]] = {
    500: ("grey",), 200: ("orange", "yellow"), 100: ("purple", "blue"), 50: ("cyan",),
    20: ("green", "red", "pink"), 10: ("brown", "orange"), 5: ("green",)}
# 2000 is out of use since 2023 and as pink as an old 20: always a question, never certain.
NAMES = ("grey", "orange", "yellow", "purple", "blue", "cyan", "green", "red", "brown", "pink")
MAX_NOTES = 40

PROMPT = (
    "This photo is taken from above a shop counter. Find every Indian rupee note lying there or held in a hand. Notes "
    "can be turned any way, folded or partly covered. Go note by note: first the main colour of the paper, then the big "
    "number printed on it. Return ONLY JSON: {\"notes\": [{\"colour\": \"" + "|".join(NAMES) + "\", \"value\": number or "
    "null, \"number_seen\": true or false}], \"money\": true or false}. "
    "Colours to expect: 500 stone grey; 200 bright yellow-orange; 100 lavender purple; 50 bright cyan blue; 20 greenish "
    "yellow, older ones pink-red; 10 chocolate brown, older ones pale orange-brown; 2000 magenta pink. "
    "number_seen = you can really read the digits or the words of the value on THIS note. value = null when you are not "
    "certain. List each note once, also the ones you cannot read. Never guess from the other notes."
)


def clean(payload: Any) -> Dict[str, Any]:
    """{value: count} of the notes that are certain (digits read AND the colour fits), and how many are not."""
    data = payload if isinstance(payload, dict) else {}
    sure: Dict[int, int] = {}
    doubt = 0
    raw = data.get("notes") if isinstance(data.get("notes"), list) else []
    for note in raw[:MAX_NOTES]:
        if not isinstance(note, dict):
            continue
        value = note.get("value")
        value = int(value) if isinstance(value, (int, float)) and not isinstance(value, bool) else 0
        if note.get("number_seen") is True and str(note.get("colour") or "").strip().lower() in COLOURS.get(value, ()):
            sure[value] = sure.get(value, 0) + 1
        else:
            doubt += 1
    return {"read": bool(raw) or data.get("money") is False, "notes": sure, "doubt": doubt,
            "rupees": sum(v * n for v, n in sure.items())}


def balance(price_paise: int, moves: Sequence[Dict[str, Any]]) -> Dict[str, Any]:
    """The sum of one sale. ``moves`` = {"way": "in" | "out", "paise": n} in the order they happened. ``short_paise`` =
    what the shop still has to get (minus = it kept too much). 500 in, 420 out, 500 out, 80 in for 80 = 420 short."""
    came = sum(int(m["paise"]) for m in moves if m["way"] == "in")
    went = sum(int(m["paise"]) for m in moves if m["way"] == "out")
    return {"in_paise": came, "out_paise": went, "short_paise": int(price_paise) - (came - went)}


def note_words(notes: Dict[int, int]) -> List[str]:
    return [f"₹{v}" if n == 1 else f"₹{v} × {n}" for v, n in sorted(notes.items(), reverse=True)]
