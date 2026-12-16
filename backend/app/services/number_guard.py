"""Phone numbers in a chat answer: never one the model only "remembers" (tester 2026-12-16: a question about money sent
to a wrong number got a customer-care number that is not on the company's own page).

Fake customer-care numbers are how people lose their money, so the rule is in code, not only in the prompt. A number
stays when it is (a) a public help line / a number checked on the company's own page, (b) in the person's own words or
anything else they or their shop gave, or (c) in the live evidence -- for help lines / customer care only from the
company's own site or a government / bank site, for any other number (a nearby clinic) from any source. Every other
number is replaced by where the right one is. Universal: no company is special, TRUSTED is data.
"""
from __future__ import annotations

import re
from urllib.parse import urlparse

from app.services.answer_card import SAFE_CALLS

# Checked 2026-12-16 on the owner's own page (phonepe.com/grievance-policy); RBI ombudsman contact centre.
TRUSTED = {"8068727374", "2268727374", "14448"} | set(SAFE_CALLS)

_NUMBER = re.compile(
    r"(?<![\w₹.,/=&?-])(?:\+?91[\s-]?|0)?(?:"
    r"1[89]\d{2}[\s-]?\d{3}[\s-]?\d{3,4}"      # toll free
    r"|[6-9]\d{4}[\s-]?\d{5}"                  # mobile
    r"|\d{2,4}[\s-]\d{3,4}[\s-]?\d{4}"         # land line with a gap
    r"|[2-8]\d{9}"                             # land line in one piece
    r")(?![\w-]|[.,]\d)")
_CARE = re.compile(
    r"help\s*-?\s*line|customer\s*-?\s*(?:care|support|service)|toll\s*-?\s*free|support|complain|helpdesk|nodal|grievance|"
    r"హెల్ప్|కస్టమర్|సపోర్ట్|టోల్|ఫిర్యాదు|కంప్లైంట్|हेल्प|कस्टमर|सपोर्ट|टोल|शिकायत|ग्राहक", re.IGNORECASE)
_PUBLIC_HOST = re.compile(r"(?:^|\.)(?:gov\.in|nic\.in|bank\.in|rbi\.org\.in|npci\.org\.in)$")

INSTEAD = {
    "te": "వాళ్ళ సొంత యాప్ / వెబ్‌సైట్‌లో ఉన్న నంబర్",
    "hi": "उनके अपने ऐप / वेबसाइट पर दिया नंबर",
    "en": "the number shown in their own app / website",
}


def _key(number: str) -> str:
    digits = re.sub(r"\D", "", number)
    if len(digits) > 10 and digits.startswith("91"):
        digits = digits[2:]
    return digits[1:] if len(digits) > 10 and digits.startswith("0") else digits


def _keys(text: str) -> set[str]:
    """Every number in ``text``, also one written in pieces."""
    return {_key(m.group(0)) for m in re.finditer(r"\+?\d[\d\s-]{6,16}\d", text or "")} | {
        _key(m.group(0)) for m in _NUMBER.finditer(text or "")}


def _evidence_keys(evidence: str, words: str) -> tuple[set[str], set[str]]:
    """(numbers on the company's own / a public site, numbers on any site)."""
    named = {w.casefold() for w in re.findall(r"[A-Za-z][A-Za-z0-9]{2,}", words)}
    own: set[str] = set()
    every: set[str] = set()
    for line in (evidence or "").splitlines():
        found = _keys(line)
        if not found:
            continue
        every |= found
        link = re.search(r"https?://\S+", line)
        host = (urlparse(link.group(0)).hostname or "").casefold() if link else ""
        host = host[4:] if host.startswith("www.") else host
        parts = host.split(".")
        # the company's name must BE the site's name: "phonepe-care.com" is not phonepe
        site = parts[-3] if len(parts) > 2 and parts[-2] in {"co", "com", "org", "net"} else parts[-2] if len(parts) > 1 else ""
        if _PUBLIC_HOST.search(host) or (site and site in named):
            own |= found
    return own, every


def clean(reply: str, *, known: str = "", evidence: str = "", words: str = "") -> str:
    """``known`` = everything the person gave (words, chat, files, own shop); ``evidence`` = the live search block."""
    text = str(reply or "")
    if not _NUMBER.search(text):
        return text
    given = _keys(known)
    own, every = _evidence_keys(evidence, f"{words} {text}")
    letters = "te" if re.search(r"[ఀ-౿]", text) else "hi" if re.search(r"[ऀ-ॿ]", text) else "en"
    dropped = 0
    lines = []
    for line in text.split("\n"):
        care = bool(_CARE.search(line))

        def keep(match: re.Match[str]) -> str:
            nonlocal dropped
            key = _key(match.group(0))
            if key in TRUSTED or key in given or key in own or (key in every and not care):
                return match.group(0)
            dropped += 1
            return INSTEAD[letters]

        lines.append(_NUMBER.sub(keep, line))
    if dropped:
        print(f"ASKODOX NUMBER GUARD dropped={dropped}", flush=True)
    return "\n".join(lines)
