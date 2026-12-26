"""What is SAID of an answer (owner 2026-12-26: "the voice at half the cost, not a worse voice").

Two parts: ``SAY_LITTLE`` = one line every talking helper has in its rules, so the answer itself is short; ``spoken`` = of an answer that
is still long, the sentences that must be heard. The whole answer is always on the screen, and "hear it all" says it all."""
from __future__ import annotations

import re

SAY_LITTLE = ("HOW LONG: mostly one short sentence, two when a question follows (about 15 words together), as people really speak. Never say again what they "
              "just said or what the screen shows. More only when they ask why, how or which, or when leaving it out would mislead them.")
WHOLE = 110  # letters: up to here everything is said
# Never shortened: danger and its numbers, medicine, a warning about money.
_ALL_OF_IT = re.compile(r"(?<!\d)(?:112|108|101|1098|1906|1930|14416)(?!\d)|ప్రమాద|జాగ్రత్త|OTP|ఓటీపీ|మందు|మాత్ర|డోస్|खतर|सावधान|दवा|danger|careful|warning|medicine|tablet", re.IGNORECASE)
_MUST = re.compile(r"[?？]|₹|\d|రూపాయ|रुपय|rupee", re.IGNORECASE)


def sentences(text: str) -> list[str]:
    return [p.strip() for p in re.split(r"(?<=[.?!।])\s+|\n+", text or "") if p.strip()]


def spoken(reply: str) -> str:
    """The first sentence, every one with a number or a question, nothing changed inside a sentence."""
    text = (reply or "").strip()
    if len(text) <= WHOLE or _ALL_OF_IT.search(text):
        return text
    parts = sentences(text)
    kept = [p for i, p in enumerate(parts) if i == 0 or _MUST.search(p)]
    return " ".join(kept) if kept else text
