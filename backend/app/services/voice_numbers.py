"""Money, weights, phone numbers and codes said properly in every language (owner 2026-12-28: "all languages too?").

Telugu has its own page (telugu_aloud.py). Hindi gets its numbers in words; the other languages get the unit in their own
word ("₹1,280" -> "1280 ரூபாய்") and phone numbers / OTPs one figure at a time, and the voice reads the figures in that
language. Code, no model. The screen keeps "₹1,280"; a link and anything not known here stays as it was.
"""
from __future__ import annotations

import re
from typing import Dict, Match, Optional, Tuple

from app.services import telugu_aloud

_HI = ("शून्य एक दो तीन चार पाँच छह सात आठ नौ दस ग्यारह बारह तेरह चौदह पंद्रह सोलह सत्रह अठारह उन्नीस बीस इक्कीस बाईस तेईस चौबीस "
       "पच्चीस छब्बीस सत्ताईस अट्ठाईस उनतीस तीस इकतीस बत्तीस तैंतीस चौंतीस पैंतीस छत्तीस सैंतीस अड़तीस उनतालीस चालीस इकतालीस बयालीस "
       "तैंतालीस चौवालीस पैंतालीस छियालीस सैंतालीस अड़तालीस उनचास पचास इक्यावन बावन तिरपन चौवन पचपन छप्पन सत्तावन अट्ठावन उनसठ साठ "
       "इकसठ बासठ तिरसठ चौंसठ पैंसठ छियासठ सड़सठ अड़सठ उनहत्तर सत्तर इकहत्तर बहत्तर तिहत्तर चौहत्तर पचहत्तर छिहत्तर सतहत्तर अठहत्तर "
       "उन्यासी अस्सी इक्यासी बयासी तिरासी चौरासी पचासी छियासी सत्तासी अट्ठासी नवासी नब्बे इक्यानवे बानवे तिरानवे चौरानवे पचानवे छियानवे "
       "सत्तानवे अट्ठानवे निन्यानवे").split()

# rupees, paise, kilo, gram, litre, millilitre, kilometre, per cent, "bill number"
WORDS: Dict[str, Tuple[str, ...]] = {
    "hi": ("रुपये", "पैसे", "किलो", "ग्राम", "लीटर", "मिलीलीटर", "किलोमीटर", "प्रतिशत", "बिल नंबर"),
    "mr": ("रुपये", "पैसे", "किलो", "ग्रॅम", "लिटर", "मिलीलिटर", "किलोमीटर", "टक्के", "बिल नंबर"),
    "ta": ("ரூபாய்", "பைசா", "கிலோ", "கிராம்", "லிட்டர்", "மில்லி லிட்டர்", "கிலோமீட்டர்", "சதவீதம்", "பில் நம்பர்"),
    "kn": ("ರೂಪಾಯಿ", "ಪೈಸೆ", "ಕಿಲೋ", "ಗ್ರಾಂ", "ಲೀಟರ್", "ಮಿಲಿ ಲೀಟರ್", "ಕಿಲೋಮೀಟರ್", "ಪರ್ಸೆಂಟ್", "ಬಿಲ್ ನಂಬರ್"),
    "ml": ("രൂപ", "പൈസ", "കിലോ", "ഗ്രാം", "ലിറ്റർ", "മില്ലി ലിറ്റർ", "കിലോമീറ്റർ", "ശതമാനം", "ബിൽ നമ്പർ"),
    "bn": ("টাকা", "পয়সা", "কিলো", "গ্রাম", "লিটার", "মিলিলিটার", "কিলোমিটার", "শতাংশ", "বিল নম্বর"),
    "gu": ("રૂપિયા", "પૈસા", "કિલો", "ગ્રામ", "લિટર", "મિલિલિટર", "કિલોમીટર", "ટકા", "બિલ નંબર"),
    "pa": ("ਰੁਪਏ", "ਪੈਸੇ", "ਕਿਲੋ", "ਗ੍ਰਾਮ", "ਲੀਟਰ", "ਮਿਲੀਲੀਟਰ", "ਕਿਲੋਮੀਟਰ", "ਫ਼ੀਸਦੀ", "ਬਿੱਲ ਨੰਬਰ"),
    "or": ("ଟଙ୍କା", "ପଇସା", "କିଲୋ", "ଗ୍ରାମ", "ଲିଟର", "ମିଲିଲିଟର", "କିଲୋମିଟର", "ପ୍ରତିଶତ", "ବିଲ୍ ନମ୍ବର"),
    "ur": ("روپے", "پیسے", "کلو", "گرام", "لیٹر", "ملی لیٹر", "کلومیٹر", "فیصد", "بل نمبر"),
}
_SCRIPT = {"hi": "\u0900-\u097f", "mr": "\u0900-\u097f", "ta": "\u0b80-\u0bff", "kn": "\u0c80-\u0cff", "ml": "\u0d00-\u0d7f",
           "bn": "\u0980-\u09ff", "gu": "\u0a80-\u0aff", "pa": "\u0a00-\u0a7f", "or": "\u0b00-\u0b7f", "ur": "\u0600-\u06ff"}

_NUM = r"\d{1,3}(?:,\d{2,3})++|\d++"
_LEFT, _RIGHT = r"(?<![\w.,:/\-₹])", r"(?![\d:/\-]|[.,]\d)"
_LINK = re.compile(r"(\S*(?:://|www\.)\S*)")
_BILL = re.compile(r"(?<![\w/])(?:INV|CN|DN)/\d{2,8}/0*(\d{1,8})(?![\w/])")
_PHONE = re.compile(r"(?<![\w.,:/\-₹])(?:\+?91[\s-]?)?([6-9]\d{4}[\s-]?\d{5})(?!\d)")
_CODE = re.compile(r"((?:OTP|PIN|code|ओटीपी|पिन|कोड)\s?[:=]?\s?)(\d{3,8})(?!\d|[.,:/]\d)", re.I)
_MONEY = re.compile(rf"(?<![\w.,\-])(?:₹|Rs\.?)\s?({_NUM})(?:\.(\d{{1,2}}))?(?![\d,]\d|\.\d|\s?-\s?[\d₹])(?:/-)?")
_MONEY_RANGE = re.compile(rf"(?<![\w.,\-])₹\s?({_NUM})\s?[-–]\s?₹?({_NUM})(?![\d:/\-]|[.,]\d)")
_UNITS = ((r"kgs?|KGs?|Kgs?", 2), (r"grams?|gms?|g", 3), (r"litres?|liters?|ltr|L", 4), (r"ml|ML", 5), (r"km|KM", 6))
_AMOUNTS = [(re.compile(rf"{_LEFT}({_NUM})(?:\.(\d{{1,3}}))?\s?(?:{pattern})(?![A-Za-z/])"), at) for pattern, at in _UNITS]
_PER = [(re.compile(rf"\s?/\s?(?:{pattern})(?![A-Za-z])"), at) for pattern, at in _UNITS]
_PERCENT = re.compile(rf"{_LEFT}({_NUM})(?:\.(\d))?\s?%")
_CLOCK = re.compile(r"(?:(?:सुबह|दोपहर|शाम|रात)\s)?(?<![\w.,:/\-₹])(\d{1,2})(?::([0-5]\d))?\s?(AM|PM|am|pm|a\.m\.|p\.m\.)(?![A-Za-z])")


def hindi(n: int) -> str:
    """1280 -> "एक हज़ार दो सौ अस्सी"."""
    parts = []
    for size, word in ((10_000_000, "करोड़"), (100_000, "लाख"), (1000, "हज़ार"), (100, "सौ")):
        count, n = divmod(n, size)
        if count:
            parts.append(f"{hindi(count)} {word}")
    if n or not parts:
        parts.append(_HI[n])
    return " ".join(parts)


def _int(text: str) -> int:
    return int(text.replace(",", ""))


def _figure(text: str, lang: str) -> str:
    n = _int(text)
    return hindi(n) if lang == "hi" and n <= 99_99_99_999 else str(n)


def _one_by_one(text: str, lang: str) -> str:
    return " ".join(_HI[int(d)] if lang == "hi" else d for d in text if d.isdigit())


def _decimal(whole: str, part: Optional[str], lang: str) -> str:
    part = (part or "").rstrip("0")
    if not part:
        return _figure(whole, lang)
    if lang != "hi":
        return f"{_int(whole)}.{part}"
    if part == "5":  # as people say it: half, one and a half, two and a half, "साढ़े तीन"
        n = _int(whole)
        return {0: "आधा", 1: "डेढ़", 2: "ढाई"}.get(n) or f"साढ़े {hindi(n)}"
    return f"{_figure(whole, lang)} पॉइंट {_one_by_one(part, lang)}"


def _money(m: Match[str], lang: str) -> str:
    rupees, paise, words = _int(m[1]), int((m[2] or "0").ljust(2, "0")), WORDS[lang]
    small = f"{_figure(str(paise), lang)} {words[1]}" if paise else ""
    if small and not rupees:
        return small
    unit = "रुपया" if lang == "hi" and rupees == 1 else words[0]
    return f"{_figure(m[1], lang)} {unit}" + (f" {small}" if small else "")


def _clock(m: Match[str]) -> str:
    """5 PM -> शाम पाँच बजे (Hindi only: the part of the day is said as people say it)."""
    hour, minute = int(m[1]), int(m[2] or 0)
    if not 1 <= hour <= 12:
        return m[0]
    at = hour % 12 + (12 if m[3].lower().startswith("p") else 0)
    part = "रात" if at < 4 else "सुबह" if at < 12 else "दोपहर" if at < 16 else "शाम" if at < 20 else "रात"
    if minute == 30:
        return f"{part} " + ({1: "डेढ़", 2: "ढाई"}.get(hour) or f"साढ़े {hindi(hour)}") + " बजे"
    return f"{part} {hindi(hour)} " + (f"बजकर {hindi(minute)} मिनट" if minute else "बजे")


def _part(text: str, lang: str) -> str:
    words = WORDS[lang]
    text = _BILL.sub(lambda m: f"{words[8]} {_figure(m[1], lang)}", text)
    text = re.sub(rf"({re.escape(words[8])})(?:\s+{re.escape(words[8])})+", r"\1", text)
    text = _PHONE.sub(lambda m: _one_by_one(m[1], lang), text)
    text = _CODE.sub(lambda m: m[1] + _one_by_one(m[2], lang), text)
    if lang == "hi":
        text = _CLOCK.sub(_clock, text)
        text = _MONEY_RANGE.sub(lambda m: f"{_figure(m[1], lang)} से {_figure(m[2], lang)} {words[0]}", text)
    for pattern, at in _PER:  # "₹60/kg" -> "₹60 प्रति किलो"; elsewhere the slash is left to speech_words
        if lang in ("hi", "mr"):
            text = pattern.sub(lambda m, a=at: f" प्रति {words[a]}", text)
    text = _MONEY.sub(lambda m: _money(m, lang), text)
    for pattern, at in _AMOUNTS:
        text = pattern.sub(lambda m, a=at: f"{_decimal(m[1], m[2], lang)} {words[a]}", text)
    return _PERCENT.sub(lambda m: f"{_decimal(m[1], m[2], lang)} {words[7]}", text)


def aloud(text: Optional[str], locale: str = "") -> str:
    """The line as the voice should say it, in the language it is written in."""
    text = text or ""
    if re.search(r"[\u0c00-\u0c7f]", text):
        return telugu_aloud.aloud(text)
    lang = (locale or "").lower().replace("_", "-").split("-")[0]
    if lang not in WORDS or not re.search(f"[{_SCRIPT[lang]}]", text):
        lang = next((k for k, letters in _SCRIPT.items() if re.search(f"[{letters}]", text)), "")
    if not lang or not re.search(r"\d", text):
        return text
    return "".join(p if _LINK.fullmatch(p) else _part(p, lang) for p in _LINK.split(text))
