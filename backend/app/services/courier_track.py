"""Courier + AWB on a shop's delivery order (owner 2026-12-04: "కొరియర్ అనేది ట్రాన్సిట్ నెంబరు, AWB నెంబరు అలాంటివి ఇచ్చేది").

The shop sends the parcel itself (DTDC, India Post, RTC parcel, any courier) and types the courier's name + the AWB /
consignment / LR number it got on the receipt; the customer sees both and taps to track. ASKODOX books nothing and
never claims a live status: the tracking link is a web search for "<courier> tracking <number>", which works for
every courier (search engines show most couriers' tracking box) -- no wrong or broken deep link for a courier we do
not know. Pure: no I/O.
"""
from __future__ import annotations

import re
from typing import Dict, List, Tuple
from urllib.parse import quote_plus

# The couriers shown as quick picks (display name, words a person may type). Any other name is kept as typed.
COURIERS: List[Tuple[str, Tuple[str, ...]]] = [
    ("DTDC", ("dtdc",)),
    ("India Post", ("india post", "speed post", "indiapost", "post office", "speedpost", "ఇండియా పోస్ట్", "స్పీడ్ పోస్ట్")),
    ("Delhivery", ("delhivery", "delivery express")),
    ("Blue Dart", ("blue dart", "bluedart")),
    ("Professional Couriers", ("professional", "professional courier", "professional couriers")),
    ("ST Courier", ("st courier", "st couriers")),
    ("Shree Maruti", ("shree maruti", "maruti courier", "shri maruti")),
    ("Trackon", ("trackon",)),
    ("Ecom Express", ("ecom", "ecom express")),
    ("Xpressbees", ("xpressbees", "xpress bees")),
    ("Ekart", ("ekart", "e kart")),
    ("Shadowfax", ("shadowfax",)),
    ("APSRTC Parcel", ("apsrtc", "rtc", "rtc parcel", "rtc cargo", "ఆర్టీసీ", "ఏపీఎస్ఆర్టీసీ")),
    ("TGSRTC Parcel", ("tgsrtc", "tsrtc", "telangana rtc")),
    ("KSRTC Parcel", ("ksrtc",)),
    ("VRL Logistics", ("vrl",)),
    ("Gati", ("gati",)),
]
_AWB = re.compile(r"^[A-Za-z0-9][A-Za-z0-9 /-]{3,39}$")


def courier_name(text: str) -> str:
    """'dtdc' / 'Speed post' / 'ఆర్టీసీ' -> the known name; anything else -> the words as typed (<= 40 chars)."""
    raw = re.sub(r"\s+", " ", str(text or "")).strip()
    low = raw.lower()
    for name, words in COURIERS:
        if low == name.lower() or low in words:
            return name
    return raw[:40]


def clean_awb(text: str) -> str:
    """The AWB / consignment / LR number as printed (letters, digits, '-', '/', spaces), else '' when unusable."""
    raw = re.sub(r"\s+", " ", str(text or "")).strip()
    return raw if _AWB.match(raw) else ""


def track_url(courier: str, awb: str) -> str:
    """A link that works for every courier: a web search for '<courier> tracking <awb>'. '' without both."""
    name, number = courier_name(courier), clean_awb(awb)
    if not name or not number:
        return ""
    return "https://www.google.com/search?q=" + quote_plus(f"{name} tracking {number}")


def picks() -> List[Dict[str, str]]:
    """Quick picks for the shop's 'sent by courier' sheet."""
    return [{"name": name} for name, _ in COURIERS]
