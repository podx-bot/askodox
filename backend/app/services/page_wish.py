"""Early Access page interview (owner 2026-12-09).

A page that is not ready yet opens "🚧 being built" in the app. There ASKODOX asks the person, one question at a
time, how THEY want that page: their daily work around it, numbers in their own words, what goes wrong today, what
the page must do. The app saves the whole talk to page feedback (kind ``page_wish``) with any photos / videos, so the
owner reads it with the other advice ("సలహాలు చూడు").

``turn`` = ONE small-model call (Haiku). No model = the fixed questions below, in order. Nothing is stored here.
"""
from __future__ import annotations

import json
import re
from typing import Any, Callable, Dict, List, Optional

MAX_TURNS = 8
LANGS = ("te", "en", "hi")
_URL = re.compile(r"https?://\S+|www\.\S+", re.I)
_LONG_NUMBER = re.compile(r"\b\d{10,16}\b")

FALLBACK = [
    {"te": "ఈ పని మీరు ఇప్పుడు ఎలా చేస్తున్నారు? నోట్ బుక్, కాగితం, వేరే యాప్, లేక గుర్తుపెట్టుకుని?",
     "en": "How do you do this work today? A notebook, paper, another app, or from memory?",
     "hi": "यह काम आप आज कैसे करते हैं? कॉपी, कागज़, कोई और ऐप, या याद से?"},
    {"te": "ఇందులో రోజూ ఎక్కడ ఇబ్బంది వస్తుంది, ఎక్కడ డబ్బు / సమయం పోతుంది?",
     "en": "Where does it go wrong every day -- where do money or time get lost?",
     "hi": "इसमें रोज़ कहाँ दिक्कत आती है, कहाँ पैसा या समय जाता है?"},
    {"te": "ఈ పేజీ మీకు ఏం చేసి పెడితే బాగుంటుంది? ఒక ఉదాహరణ చెప్పండి.",
     "en": "What should this page do for you? Tell me one example.",
     "hi": "यह पेज आपके लिए क्या करे तो अच्छा हो? एक उदाहरण बताइए।"},
    {"te": "మీ నోట్ బుక్ / బిల్ / షాప్ ఫొటో లేదా చిన్న వీడియో ఉంటే కింద 📷 నొక్కి పెట్టండి. ఇంకేమైనా చెప్పాలా?",
     "en": "If you have a photo or short video (notebook, bill, shop), add it with 📷 below. Anything else?",
     "hi": "कॉपी / बिल / दुकान की फ़ोटो या छोटा वीडियो हो तो नीचे 📷 से जोड़िए। और कुछ बताना है?"},
]
THANKS = {
    "te": "చాలా థ్యాంక్స్! మీరు చెప్పింది ASKODOX టీమ్‌కి చేరింది. ఈ పేజీ రెడీ అవగానే మీకు చెబుతాం.",
    "en": "Thank you! What you said has reached the ASKODOX team. We will tell you when this page is ready.",
    "hi": "बहुत धन्यवाद! आपकी बात ASKODOX टीम तक पहुँच गई। यह पेज तैयार होते ही बताएँगे।",
}

_PROMPT = """You are ASKODOX, a friendly AI helper app in India. The page "%(title)s" (%(what)s) is still being built
(Early Access). Interview this person so the team builds it exactly for their real work. Speak in %(lang_name)s,
short and warm, like a good interviewer friend.

The talk so far:
%(talk)s

Their latest words: %(said)s

Rules:
- ONE question at a time, following what they just said (a flow, not a form). If they asked something, answer it in
  one or two lines first.
- If they ask what this page is or will do ("tell me about the page"), SAY it first in one or two plain lines from
  what it will do: %(what)s -- never only "I will tell you" without telling. Then ask your next question.
- In their words "you" (మీరు / आप) means ASKODOX. When they ask how ASKODOX will do, make or prepare this page, or
  say "first tell me what you do, then I will tell", that is a question ABOUT THE PAGE, not about their own work:
  answer it from what the page will do, in two plain lines with ONE small everyday example (say it is an example),
  then ask your next question. Never turn it into a question about how they buy, prepare or sell.
- Cover, in the order that fits: how they do this work today (notebook, paper, another app), their day around it,
  numbers in THEIR words (buying / selling price a unit, what comes out after waste, daily costs -- ranges are fine,
  never push for exact money), where money / stock / time leaks or frauds happen, what this page must do for them
  (one example), and ask for a reference photo or short video (button 📷 below) once.
- Never ask for or keep: OTP, PIN, card / account / ID / phone numbers, health, caste, religion, politics, salary.
- No promises of dates. Never say the page works now.
- When the main points are covered (or after %(max)d questions, or they say stop / enough), thank them and end.

Answer ONLY JSON: {"reply": "<your next line>", "done": true|false}"""

# Tester advice 29 / 30 / 32 (2026-12-13): "first tell me what you do and how, then I will tell" -- the talk opens
# with what the page will do, with one example, BEFORE the first question.
_OPEN_PROMPT = """You are ASKODOX, a friendly AI helper app in India. The page "%(title)s" is still being built (Early
Access). What it will do: %(what)s

Open the talk with this person in %(lang_name)s, short and warm, in plain words a shopkeeper or a mother understands
(no app words like "tap", "switch", "list view"):
1. One short line: this page is being built and comes soon.
2. One or two lines: what this page will do for them, with ONE small everyday example (say it is an example, e.g.
   "for example, when Ramesh sends ₹500 ..."). Never say it works now, never a date.
3. One question: how they do this work today -- a notebook, paper, another app, or from memory?

Answer ONLY JSON: {"reply": "<these lines>", "done": false}"""

_LANG_NAMES = {"te": "Telugu", "en": "English", "hi": "Hindi"}


def _lang(lang: str) -> str:
    return lang if lang in LANGS else "en" if not lang else ("te" if lang.startswith("te") else "en")


def _clean(text: Any, limit: int = 600) -> str:
    out = _LONG_NUMBER.sub("****", _URL.sub("", str(text or ""))).strip()
    return out[:limit]


def _parse(raw: str) -> Optional[Dict[str, Any]]:
    m = re.search(r"\{.*\}", raw or "", re.S)
    if not m:
        return None
    try:
        data = json.loads(m.group(0))
    except Exception:
        return None
    reply = _clean(data.get("reply"), 800)
    return {"reply": reply, "done": bool(data.get("done"))} if reply else None


def first_question(lang: str) -> str:
    return FALLBACK[0][_lang(lang)]


def turn(*, title: str, what: str, lang: str, talk: List[Dict[str, Any]], said: str,
         write_text: Optional[Callable[[str], str]] = None) -> Dict[str, Any]:
    """The next interviewer line for this page. ``talk`` = [{who: askodox|me, text}] so far (the app keeps it)."""
    lang = _lang(lang)
    asked = sum(1 for t in talk if t.get("who") == "askodox")
    words = _clean(said)
    if not words and not talk:
        return _opening(title=title, what=what, lang=lang, write_text=write_text)
    if re.search(r"^(ఆపు|చాలు|stop|enough|बस|रुको)\W*$", words, re.I) or asked >= MAX_TURNS:  # heard-word
        return {"reply": THANKS[lang], "done": True, "used_ai": False}
    if write_text is not None:
        lines = "\n".join(f"{'ASKODOX' if t.get('who') == 'askodox' else 'Person'}: {_clean(t.get('text'), 400)}"
                          for t in talk[-16:])
        prompt = _PROMPT % {"title": _clean(title, 80), "what": _clean(what, 900) or "a page of the app",
                            "lang_name": _LANG_NAMES[lang], "talk": lines or "(nothing yet)", "said": words or "(none)",
                            "max": MAX_TURNS}
        try:
            data = _parse(write_text(prompt) or "")
        except Exception:
            data = None
        if data:
            if data["done"]:
                data["reply"] = data["reply"] if data["reply"] else THANKS[lang]
            return {**data, "used_ai": True}
    if asked >= len(FALLBACK):
        return {"reply": THANKS[lang], "done": True, "used_ai": False}
    return {"reply": FALLBACK[asked][lang], "done": False, "used_ai": False}


def _opening(*, title: str, what: str, lang: str, write_text: Optional[Callable[[str], str]]) -> Dict[str, Any]:
    """The first line of the talk: what the page will do (with one example), then the first question. No model =
    an empty reply: the app opens with its own line built from the page help in the person's language."""
    if write_text is not None:
        prompt = _OPEN_PROMPT % {"title": _clean(title, 80), "what": _clean(what, 900) or "a page of the app",
                                 "lang_name": _LANG_NAMES[lang]}
        try:
            data = _parse(write_text(prompt) or "")
        except Exception:
            data = None
        if data:
            return {"reply": data["reply"], "done": False, "used_ai": True, "opening": True}
    return {"reply": "", "done": False, "used_ai": False, "opening": True}
