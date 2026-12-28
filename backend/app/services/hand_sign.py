"""ORDER DONE BY A HAND SIGN (owner 2026-12-25, docs/designs/camera-teamwork): wet or dirty hands never touch the phone.

ONE sign only, thumb and little finger out with the three middle fingers folded (the "call me" hand). An open hand, a
fist, a thumb up or two fingers happen all day while working, so none of them means anything. Looked for ONLY while
ASKODOX is waiting for the answer to "shall I make the bill?"; no sign = nothing happens, so there is no "no" sign.
"""
from __future__ import annotations

from typing import Any, Dict

PROMPT = (
    "Look at the hands in this photo. For the clearest hand decide, finger by finger, whether it is stretched OUT or "
    "FOLDED into the palm: thumb, index, middle, ring, little. Return ONLY JSON: {\"hand\": true or false, "
    "\"thumb\": \"out|folded|unsure\", \"index\": \"out|folded|unsure\", \"middle\": \"out|folded|unsure\", "
    "\"ring\": \"out|folded|unsure\", \"little\": \"out|folded|unsure\", \"holding\": true or false}. "
    "hand = a hand is clearly visible. holding = the hand grips or carries something (money, a bag, a knife, an item). "
    "Say unsure when a finger is hidden, cut off or blurred. Never guess."
)
DONE = {"thumb": "out", "index": "folded", "middle": "folded", "ring": "folded", "little": "out"}


def clean(payload: Any) -> Dict[str, Any]:
    """The model only says what each finger does; the decision is made here. One finger unsure = not the sign."""
    data = payload if isinstance(payload, dict) else {}
    fingers = {f: str(data.get(f) or "").strip().lower() for f in DONE}
    hand = data.get("hand") is True
    return {"hand": hand, "done": hand and data.get("holding") is not True and fingers == DONE}
