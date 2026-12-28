"""The second step after a cheap drawing (owner 2026-12-03): when the person wants it "like a real photo" (3D house,
real look), make a photo-like picture. The person never sees which AI made it or what it cost: one 'image' use is
taken from their AI Credits silently (free while charging is off, inside the daily picture limit)."""
from __future__ import annotations

import re
from typing import Any

_REAL = re.compile(
    r"\b(real\s?photo|realistic|photo\s?real|photorealistic|3d|3-d|real\s?look|real\s?image|render)\b|"
    r"నిజమైన\s?ఫోటో|రియల్|3డి|త్రీడీ|ఫోటోలా|ఫోటో\s?లాగా|असली|रियल|3डी|फोटो\s?जैसा",
    re.IGNORECASE)

_PROMPT = """Write ONE English prompt (max 90 words) for a photorealistic picture of what the person wants, using the
details from the conversation (sizes, rooms, colours, style). No text, letters or logos in the picture, no real
people, no brand names. Return only the prompt.

USER MESSAGE:
%(user)s

CONVERSATION (latest last):
%(context)s
"""

LINES = {
    "te": {"sign_in": "ఫోటోలా బొమ్మ కోసం ముందు సైన్ ఇన్ చేయండి.",
           "limit": "ఈ రోజు ఫోటో బొమ్మలు అయిపోయాయి. రేపు మళ్ళీ అడగండి.",
           "credits": "ఫోటో బొమ్మ కోసం AI Credits రీఛార్జ్ చేయండి.",
           "failed": "ఇప్పుడు ఫోటో బొమ్మ కుదరలేదు. కొంచెం సేపటి తర్వాత మళ్ళీ అడగండి.",
           "label": "ఫోటో చూడు", "ready": "ఫోటో బొమ్మ రెడీ, కింద బటన్ నొక్కండి."},
    "en": {"sign_in": "Please sign in first for a photo-like picture.",
           "limit": "Today's photo pictures are used up. Ask again tomorrow.",
           "credits": "Please recharge AI Credits for a photo-like picture.",
           "failed": "The photo picture could not be made right now. Please ask again in a little while.",
           "label": "Open photo", "ready": "Your photo picture is ready, tap the button below."},
}


_PICTURE = re.compile(r"\b(photo|picture|image|pic|3d|3-d|render|look)\b|ఫోటో|బొమ్మ|ఇమేజ్|3డి|త్రీడీ|"
                      r"फोटो|तस्वीर|चित्र|3डी", re.IGNORECASE)


def wanted(user_text: str) -> bool:
    """A real-photo look asked for a picture ("realistic budget" alone is not a picture ask)."""
    words = str(user_text or "")
    return bool(_REAL.search(words) and _PICTURE.search(words))


def prompt_for(writer: Any, user_text: str, context: str) -> str:
    text = ""
    if writer is not None:
        try:
            text = str(writer(_PROMPT % {"user": str(user_text or "")[:800],
                                         "context": str(context or "")[-3000:]}) or "").strip()
        except Exception:
            text = ""
    if len(text) < 15:
        text = f"Photorealistic picture: {context[-600:]} {user_text}".strip()
    return text[:900]
