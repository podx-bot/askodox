"""Sign-up interview (owner 2026-12-06, design canvas MC1YHDS7tk8E5CFjG8H333).

After the person gives their name, ASKODOX talks with them in the chat like a short interview: what they do, their
shops, staff, delivery, dues, their day, vehicle and family. From the answers it fills a DRAFT of both sides of the app
(Me + My Business), shows what it built, and saves everything only after ONE yes. Then it names the features that fit
what the person said (cameras, cash count, payment voice ...), each with a one-line "why for you".

Rules:
* the questions are NOT a script: each turn the model sees what is known and asks the ONE thing still unclear. With no
  model, a plain question list is used (``FALLBACK``) and businesses are guessed from the words (``shop_autosetup``);
* nothing is created before ``confirm`` (shops, closing times, "about me" facts). A business that already exists on the
  account is never made twice;
* never asked, never kept: health, caste, religion, politics, salary / debts, ID / card / account numbers, OTPs
  (prompt + ``memory_facts._blocked`` in code);
* free for the person (ASKODOX pays the few small model calls), at most ``MAX_TURNS`` answers a session;
* the feature list is DATA (``FEATURES``): each row says when it fits (``when``) and where it opens. A new feature = one
  row, never per-category code.
"""
from __future__ import annotations

import json
import re
import sqlite3
import time
from contextlib import closing
from typing import Any, Callable, Dict, List, Optional

from app.services import business_kit, memory_facts, shop_autosetup
from app.services.pii_mask import mask_sensitive

MAX_TURNS = 14
MAX_BUSINESSES = 4
MAX_FACTS = 12
LANGS = ("te", "en", "hi")
TIME = re.compile(r"^([01]?\d|2[0-3]):([0-5]\d)$")

GREETING = {
    "te": "నమస్తే {name} గారు! నేను ASKODOX. మీ గురించి 2-3 నిమిషాలు మాట్లాడుకుందాం. మీరు చెప్పేదాన్ని బట్టి యాప్ మొత్తం "
          "మీ కోసం నేనే రెడీ చేస్తాను. మాటతో చెప్పొచ్చు, టైప్ చేయొచ్చు. ఏదైనా చెప్పకూడదనిపిస్తే 'వద్దు' అనండి.",
    "en": "Namaste {name}! I am ASKODOX. Let us talk for 2-3 minutes about you. From what you tell me I will set up the "
          "whole app for you myself. Speak or type. If you do not want to answer something, just say 'skip'.",
    "hi": "नमस्ते {name} जी! मैं ASKODOX हूँ। 2-3 मिनट आपके बारे में बात करते हैं। आप जो बताएँगे उसके हिसाब से पूरा ऐप मैं "
          "आपके लिए तैयार कर दूँगा। बोलकर या लिखकर बताइए। कुछ न बताना हो तो 'छोड़ो' कहिए।",
}
FIRST = {
    "te": "మీరు ఏం చేస్తుంటారు? ఉద్యోగమా, వ్యాపారమా, చదువా, పని వెతుకుతున్నారా?",
    "en": "What do you do? A job, a business, studies, or looking for work?",
    "hi": "आप क्या करते हैं? नौकरी, व्यापार, पढ़ाई, या काम ढूँढ रहे हैं?",
}
# Used only when no model answers: one plain question per topic, in this order.
FALLBACK = [
    ("work", FIRST),
    ("place", {"te": "మీరు ఏ ఊళ్లో ఉంటారు? వ్యాపారం ఉంటే ఏ ఊళ్లో, ఏ రాష్ట్రంలో?",
               "en": "Which town do you live in? If you have a business, which town and State is it in?",
               "hi": "आप किस शहर में रहते हैं? व्यापार है तो किस शहर और राज्य में?"}),
    ("team", {"te": "మీ పనిలో ఎవరైనా సహాయం చేస్తారా? ఎంత మంది? ఇంటికి డెలివరీ చేస్తారా? బాకీ ఇస్తారా?",
              "en": "Does anyone help you at work? How many? Do you deliver to homes? Do you give credit?",
              "hi": "काम में कोई मदद करता है? कितने लोग? घर पर डिलीवरी करते हैं? उधार देते हैं?"}),
    ("routine", {"te": "మీ రోజు ఎలా ఉంటుంది? ఎప్పుడు లేస్తారు, ఎప్పుడు మొదలుపెడతారు, ఎప్పుడు మూసేస్తారు?",
                 "en": "How does your day go? When do you wake up, start work and close?",
                 "hi": "आपका दिन कैसा होता है? कब उठते हैं, काम कब शुरू और कब बंद करते हैं?"}),
    ("me", {"te": "బైక్ / కారు ఉందా? ఇంట్లో ఎవరెవరు ఉంటారు?",
            "en": "Do you have a bike or car? Who lives with you at home?",
            "hi": "बाइक या कार है? घर में कौन-कौन रहता है?"}),
]
DONE_LINE = {
    "te": "బాగుంది, అర్థమైంది! మీరు చెప్పిన దాన్ని బట్టి మీ కోసం రెడీ చేశాను. ఒకసారి చూడండి.",
    "en": "Thank you, I have understood! I have set things up from what you told me. Please have a look.",
    "hi": "धन्यवाद, समझ गया! आपने जो बताया उसके हिसाब से तैयार कर दिया है। एक बार देख लीजिए।",
}

# Features that fit what the person said. ``when`` keys: shop, staff, delivery, dues, upi, cash, food, meat, vehicle,
# family, kids, always. ``{shop}`` in a route = the first new / matched shop id (rows with it are dropped when no shop).
FEATURES: List[Dict[str, Any]] = [
    {"id": "payment_voice", "when": "shop", "route": "/payment-voice?shop={shop}", "act": "on",
     "te": "పేమెంట్ వాయిస్", "en": "Payment voice",
     "why_te": "UPI పడగానే 'ఇంత వచ్చింది' అని గట్టిగా చెబుతుంది — ఎప్పటికీ ఉచితం",
     "why_en": "Says 'this much came' aloud the moment a UPI payment lands — free for ever"},
    {"id": "shop_cameras", "when": "shop", "route": "/pos/{shop}/cameras", "act": "show",
     "te": "షాప్ CCTV కెమెరాలు + AI", "en": "Shop CCTV cameras + AI",
     "why_te": "మీ DVR కి ఒక పాత ఫోన్ చాలు — ఖాళీ ర్యాక్, కౌంటర్ దగ్గర ఎవరూ లేకపోతే, రద్దీ సమయం చెబుతుంది",
     "why_en": "One spare phone on your DVR — tells you about empty racks, an unattended counter and busy hours"},
    {"id": "dues", "when": "dues", "route": "/pos/{shop}/dues", "act": "show",
     "te": "బాకీ గుర్తులు", "en": "Dues reminders",
     "why_te": "మీరు బాకీ ఇస్తారు కదా — ఇచ్చే రోజుకి ముందే గుర్తు, WhatsApp డ్రాఫ్ట్ రెడీ",
     "why_en": "You give credit — reminders before the pay date, a WhatsApp draft ready"},
    {"id": "cash_count", "when": "cash", "route": "/me/cash-count", "act": "show",
     "te": "క్యాష్ లెక్క కెమెరాతో", "en": "Cash count with the camera",
     "why_te": "రాత్రి నోట్లను వీడియో తీస్తే ఏ నోట్లు ఎన్నో తనే లెక్కిస్తుంది",
     "why_en": "Film the notes at night and it counts each note value for you"},
    {"id": "note_check", "when": "cash", "route": "/me/note-check", "act": "show",
     "te": "నోట్ చెక్", "en": "Note check",
     "why_te": "అనుమానం ఉన్న నోటు — ఫోటోలతో గుర్తులు చూసి చెబుతుంది",
     "why_en": "A doubtful note — checks its marks from photos"},
    {"id": "deliveries", "when": "delivery", "route": "/pos/{shop}/deliveries", "act": "show",
     "te": "డెలివరీ + ట్రాకింగ్ కోడ్", "en": "Delivery + tracking code",
     "why_te": "ఇంటికి పంపుతారు కదా — మీ బాయ్‌కి పని, కస్టమర్‌కి ట్రాకింగ్ లింక్ + కోడ్",
     "why_en": "You deliver — jobs for your delivery person, a tracking link + code for the customer"},
    {"id": "staff_today", "when": "staff", "route": "/biz/{shop}/staff/today", "act": "show",
     "te": "స్టాఫ్ హాజరు", "en": "Staff attendance",
     "why_te": "పనివాళ్ళ హాజరు, జీతం లెక్క తనే",
     "why_en": "Your helpers' attendance and pay worked out for you"},
    {"id": "yield", "when": "meat", "route": "/pos/{shop}/yield", "act": "show",
     "te": "కిలో అసలు ఖర్చు", "en": "Real cost of a kg",
     "why_te": "కొన్న బరువు → అమ్మే బరువు నుంచి కిలో ఖర్చు, లాభం తనే",
     "why_en": "From what you bought to what you sell: the cost and profit of a kg"},
    {"id": "purchase_photo", "when": "shop", "route": "/pos/{shop}/purchase/new", "act": "show",
     "te": "సరుకు బిల్లు ఫోటో", "en": "Supplier bill photo",
     "why_te": "హోల్‌సేల్ బిల్లు ఫోటో → స్టాక్, సప్లయర్ లెక్క తనే",
     "why_en": "A wholesale bill photo becomes stock and the supplier account"},
    {"id": "shop_link", "when": "shop", "route": "/pos/{shop}/link", "act": "show",
     "te": "షాప్ లింక్ పేజీ", "en": "Shop link page",
     "why_te": "WhatsApp లో పంపితే కస్టమర్ మెనూ చూసి ఆర్డర్ చేస్తాడు",
     "why_en": "Send it on WhatsApp: customers see your menu and order"},
    {"id": "desk_phone", "when": "food", "route": "/pos/{shop}/desk-phone", "act": "later",
     "te": "ఎంట్రన్స్ డెస్క్ ఫోన్", "en": "Entrance desk phone",
     "why_te": "పాత ఫోన్ కౌంటర్ మీద — కస్టమర్ తనే ఆర్డర్ చెప్పి UPI కడతాడు",
     "why_en": "A spare phone at the counter: customers order and pay by UPI themselves"},
    {"id": "meeting", "when": "shop", "route": "/pos/{shop}/meeting", "act": "show",
     "te": "ఏజెంట్ల మీటింగ్", "en": "Agents meeting",
     "why_te": "ఉదయం లెక్కలు, స్టాక్, స్టాఫ్, ఆర్డర్లు — ఒక్కో దానికి ఒక్క అవును / కాదు",
     "why_en": "Each morning: accounts, stock, staff, orders — one yes / no each"},
    {"id": "glasses", "when": "shop", "route": "/glasses", "act": "later",
     "te": "గ్లాసెస్ మోడ్", "en": "Glasses mode",
     "why_te": "చేతులు బిజీగా ఉన్నా బ్లూటూత్ గ్లాసెస్ / ఇయర్‌బడ్స్ బటన్‌తో మాట్లాడొచ్చు",
     "why_en": "Hands busy? Talk with the button of your Bluetooth glasses or earbuds"},
    {"id": "vault", "when": "vehicle", "route": "/me/vault", "act": "show",
     "te": "బిల్లులు & వారంటీ", "en": "Bills & warranty",
     "why_te": "వాహనం, వస్తువుల బిల్లు ఫోటో తీస్తే — వారంటీ అయిపోయే ముందు గుర్తు",
     "why_en": "Photo the bills of your vehicle and things — reminded before a warranty ends"},
    {"id": "family_list", "when": "family", "route": "/me/family-list", "act": "show",
     "te": "కుటుంబ లిస్ట్", "en": "Family list",
     "why_te": "ఇంట్లో అందరి ఫోన్‌లో అదే సరుకుల లిస్ట్ — కొన్నది టిక్",
     "why_en": "The same shopping list on everyone's phone at home — tick what is bought"},
    {"id": "rights", "when": "always", "route": "/rights", "act": "show",
     "te": "హక్కుల సహాయం", "en": "Rights help",
     "why_te": "పోలీస్ / అధికారి ఆపితే మైక్ నొక్కండి — మీ హక్కులు చట్టం సెక్షన్లతో",
     "why_en": "Stopped by police or an officer? Press the mic for your rights with the law sections"},
    {"id": "face_talk", "when": "shop", "route": "/face-talk", "act": "later",
     "te": "ఫేస్ టు ఫేస్ అనువాదం", "en": "Face to face translation",
     "why_te": "వేరే భాష కస్టమర్‌తో — ఫోన్ మధ్యలో పెడితే ఇద్దరికీ వాళ్ళ భాషలో",
     "why_en": "A customer with another language: each hears the other in their own language"},
]
FEATURES_MAX = 8  # for the shop; the Me side adds up to ME_FEATURES_MAX of its own
ME_FEATURES_MAX = 4
ME_WHENS = ("vehicle", "family", "kids", "always")


class InterviewError(Exception):
    def __init__(self, code: str, message: str = "", status: int = 400) -> None:
        super().__init__(code)
        self.code, self.message, self.status = code, message or code, status


def _lang(value: str) -> str:
    value = str(value or "te").lower()[:2]
    return value if value in LANGS else "en"


def _now() -> float:
    return time.time()


def _connect(db_path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db_path)
    conn.row_factory = sqlite3.Row
    conn.execute("""CREATE TABLE IF NOT EXISTS signup_interviews (
        user_id TEXT PRIMARY KEY, status TEXT NOT NULL DEFAULT 'open', language TEXT NOT NULL DEFAULT 'te',
        name TEXT NOT NULL DEFAULT '', turns_json TEXT NOT NULL DEFAULT '[]', draft_json TEXT NOT NULL DEFAULT '{}',
        answers INTEGER NOT NULL DEFAULT 0, result_json TEXT NOT NULL DEFAULT '{}',
        created_at REAL NOT NULL, updated_at REAL NOT NULL)""")
    return conn


def empty_draft() -> Dict[str, Any]:
    return {"facts": [], "businesses": [], "routine": {}, "flags": {}}


def _clean_time(value: Any) -> str:
    text = str(value or "").strip()
    return text if TIME.match(text) else ""


def _clean_fact(row: Any) -> Optional[Dict[str, str]]:
    if not isinstance(row, dict):
        return None
    kind = str(row.get("kind") or "").strip().lower()
    label = " ".join(str(row.get("label") or "").split())[:40]
    value = " ".join(str(row.get("value") or "").split())[:120]
    if kind not in memory_facts.KINDS or not label or not value:
        return None
    if memory_facts._blocked(label) or memory_facts._blocked(value):
        return None
    return {"kind": kind, "label": label, "value": mask_sensitive(value)}


def _clean_business(row: Any, place: str = "") -> Optional[Dict[str, Any]]:
    """A business the model (or the fallback) understood -> a checked row. Its kind must be a real Business Kit key;
    an unknown one is guessed from the name and words with the same data the shop auto-setup uses."""
    if not isinstance(row, dict):
        return None
    name = " ".join(str(row.get("name") or "").split())[:80]
    words = " ".join(str(row.get("words") or row.get("what") or "").split())[:120]
    key = str(row.get("subcategory") or "").strip()
    if business_kit.sub(key) is None:
        guessed = shop_autosetup.guess(name or words, words=words, place=place)
        key = guessed.get("subcategory") or ""
    if not name and not key:
        return None
    sub = business_kit.sub(key) if key else None
    state = str(row.get("state_code") or "").strip()
    from app.services import pos_tax

    state = state.zfill(2) if state.isdigit() else ""
    if state not in pos_tax.STATE_CODES:
        state = shop_autosetup._state_from(f"{row.get('town') or ''} {row.get('state') or ''} {place}")
    staff = row.get("staff")
    try:
        staff = max(0, min(200, int(staff)))
    except (TypeError, ValueError):
        staff = None
    pay = str(row.get("pay") or "").lower()
    out = {
        "name": name or (sub or {}).get("te") or (sub or {}).get("en") or "",
        "subcategory": key if sub else "",
        "kind_en": (sub or {}).get("en", ""),
        "kind_te": (sub or {}).get("te", ""),
        "town": " ".join(str(row.get("town") or "").split())[:60],
        "state_code": state,
        "staff": staff,
        "delivery": row.get("delivery") if isinstance(row.get("delivery"), bool) else None,
        "dues": row.get("dues") if isinstance(row.get("dues"), bool) else None,
        "pay": pay if pay in ("upi", "cash", "both") else "",
        "open": _clean_time(row.get("open")),
        "close": _clean_time(row.get("close")),
    }
    return out


def _merge_business(old: Dict[str, Any], new: Dict[str, Any]) -> Dict[str, Any]:
    merged = dict(old)
    for key, value in new.items():
        if key in ("ref", "existing_id"):
            continue
        if value not in (None, "", []):
            merged[key] = value
    return merged


def _same_name(a: str, b: str) -> bool:
    ta, tb = set(business_kit.tokens(a)), set(business_kit.tokens(b))
    return bool(ta and tb) and (ta <= tb or tb <= ta)


def merge(draft: Dict[str, Any], understood: Dict[str, Any], place: str = "") -> Dict[str, Any]:
    """Fold one turn's understanding into the draft. Later words win; nothing is guessed beyond what was said."""
    draft = json.loads(json.dumps(draft or empty_draft()))
    for key in ("facts", "businesses"):
        draft.setdefault(key, [])
    draft.setdefault("routine", {})
    draft.setdefault("flags", {})
    for raw in (understood.get("facts") or [])[:6]:
        fact = _clean_fact(raw)
        if not fact:
            continue
        key = memory_facts._label_key(fact["label"])
        draft["facts"] = [f for f in draft["facts"] if memory_facts._label_key(f["label"]) != key]
        draft["facts"].append(fact)
    draft["facts"] = draft["facts"][-MAX_FACTS:]
    for raw in (understood.get("businesses") or [])[:MAX_BUSINESSES]:
        biz = _clean_business(raw, place)
        if not biz:
            continue
        hit = None
        for i, old in enumerate(draft["businesses"]):
            if (old.get("name") and _same_name(old["name"], biz["name"])) or (
                    biz["subcategory"] and old.get("subcategory") == biz["subcategory"] and not raw.get("name")):
                hit = i
                break
        if hit is None:
            if len(draft["businesses"]) >= MAX_BUSINESSES:
                continue
            biz["ref"] = f"b{len(draft['businesses']) + 1}"
            draft["businesses"].append(biz)
        else:
            draft["businesses"][hit] = _merge_business(draft["businesses"][hit], biz)
    routine = understood.get("routine") or {}
    if isinstance(routine, dict):
        for key in ("wake", "open", "close", "quiet_from", "quiet_to"):
            value = _clean_time(routine.get(key))
            if value:
                draft["routine"][key] = value
    for biz in draft["businesses"]:  # a shop without its own close time takes the person's day
        if not biz.get("close") and draft["routine"].get("close"):
            biz["close"] = draft["routine"]["close"]
        if not biz.get("open") and draft["routine"].get("open"):
            biz["open"] = draft["routine"]["open"]
    for flag in ("vehicle", "family", "kids", "job", "student", "seeking_work"):
        if understood.get(flag) is True:
            draft["flags"][flag] = True
    return draft


_PROMPT = """You are ASKODOX, a friendly helper app in India, interviewing a NEW user right after sign-up so you can set
up the app for them. Speak like a polite friend, in %(lang_name)s (the script that language uses). Their name: %(name)s.

What is known so far (JSON draft):
%(draft)s

The talk so far:
%(talk)s

Their latest answer: %(answer)s

Business Kit keys you may use for a business (key: English name):
%(kits)s

Do this:
1. Read the latest answer. Pick out ONLY what they plainly said (never guess): their businesses (name, kind, town, the
   2-digit Indian GST State code of the town if you know it, number of helpers/staff, home delivery yes/no, gives credit
   (baaki/udhar) yes/no, paid mostly by upi/cash/both, open and close time HH:MM 24h), their day (wake, open, close,
   quiet_from, quiet_to as HH:MM), and facts about them (kind one of %(kinds)s: e.g. vehicle -> kind "other" label
   "Vehicle"; family members, kids' school, work, town, food habit).
2. Then ask the ONE most useful thing still unclear, building on their answer (not a fixed script). Cover over the talk:
   what they do -> each business's town/State, helpers, delivery, credit, payment -> their day -> vehicle and family.
   Not a business person (job / student / looking for work)? Ask about that instead, no shop questions.
3. NEVER ask about or keep: health, caste, religion, politics, salary, income, debts, loans, any ID / card / account /
   phone number, OTP. Never guess prices.
4. Set "done": true when the main things are known (or %(left)s answers are left, or they want to stop). Then "reply"
   is a short thank-you only, no question.

Return ONLY JSON:
{"understood": {"businesses": [{"name": "", "subcategory": "<key from the list or empty>", "words": "<what it sells>",
"town": "", "state_code": "", "staff": null, "delivery": null, "dues": null, "pay": "", "open": "", "close": ""}],
"routine": {"wake": "", "open": "", "close": "", "quiet_from": "", "quiet_to": ""},
"facts": [{"kind": "", "label": "", "value": ""}], "vehicle": false, "family": false, "kids": false, "job": false,
"student": false, "seeking_work": false},
"reply": "<one short line about what you understood + ONE question>", "chips": ["<up to 4 short tap answers>"],
"done": false}
"""
_LANG_NAMES = {"te": "Telugu", "en": "simple English", "hi": "Hindi"}


def _kits_text() -> str:
    rows = [f"{s['key']}: {s['en']}" for c in business_kit.categories() for s in c["subs"]]
    return "; ".join(rows)[:9000]


def _parse(text: str) -> Optional[Dict[str, Any]]:
    match = re.search(r"\{.*\}", str(text or ""), re.S)
    if not match:
        return None
    try:
        data = json.loads(match.group(0))
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def _safe_line(text: Any, limit: int = 400) -> str:
    line = " ".join(str(text or "").split())[:limit]
    line = re.sub(r"https?://\S+|www\.\S+", "", line)
    return mask_sensitive(line).strip()


class SignupInterview:
    """One interview per person. ``write_text(prompt) -> str`` is the small model (None = the fallback questions)."""

    def __init__(self, db_path: str, *, write_text: Optional[Callable[[str], str]] = None) -> None:
        self.db_path = db_path
        self.write_text = write_text

    # ----- storage -----
    def _row(self, conn: sqlite3.Connection, user: str) -> Optional[sqlite3.Row]:
        return conn.execute("SELECT * FROM signup_interviews WHERE user_id=?", (user,)).fetchone()

    def _save(self, conn: sqlite3.Connection, user: str, **fields: Any) -> None:
        sets = ", ".join(f"{k}=?" for k in fields)
        conn.execute(f"UPDATE signup_interviews SET {sets}, updated_at=? WHERE user_id=?",
                     (*fields.values(), _now(), user))
        conn.commit()

    def _view(self, row: Optional[sqlite3.Row]) -> Dict[str, Any]:
        if row is None:
            return {"status": "none", "turns": [], "draft": empty_draft(), "preview": None}
        draft = json.loads(row["draft_json"] or "{}") or empty_draft()
        lang = row["language"]
        out = {
            "status": row["status"],
            "language": lang,
            "name": row["name"],
            "turns": json.loads(row["turns_json"] or "[]"),
            "answers": row["answers"],
            "answers_left": max(0, MAX_TURNS - row["answers"]),
            "draft": draft,
            "filled": filled(draft, lang),
            "preview": preview(draft, lang) if row["status"] in ("review", "done") else None,
        }
        if row["status"] == "done":
            out["result"] = json.loads(row["result_json"] or "{}")
        return out

    # ----- the talk -----
    def state(self, user: str) -> Dict[str, Any]:
        with closing(_connect(self.db_path)) as conn:
            return self._view(self._row(conn, user))

    def start(self, user: str, *, name: str = "", language: str = "te", restart: bool = False) -> Dict[str, Any]:
        """Open (or reopen) the interview: the greeting and the first question. No model call."""
        lang = _lang(language)
        clean = " ".join(str(name or "").split())[:40] or {"te": "మిత్రమా", "hi": "दोस्त", "en": "friend"}[lang]
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is not None and not restart and row["status"] in ("open", "review"):
                return self._view(row)
            turns = [{"who": "askodox", "text": GREETING[lang].format(name=clean)},
                     {"who": "askodox", "text": FIRST[lang], "chips": _first_chips(lang)}]
            now = _now()
            conn.execute(
                "INSERT INTO signup_interviews(user_id, status, language, name, turns_json, draft_json, answers,"
                " result_json, created_at, updated_at) VALUES(?,?,?,?,?,?,?,?,?,?) ON CONFLICT(user_id) DO UPDATE SET"
                " status='open', language=excluded.language, name=excluded.name, turns_json=excluded.turns_json,"
                " draft_json=excluded.draft_json, answers=0, result_json='{}', updated_at=excluded.updated_at",
                (user, "open", lang, clean, json.dumps(turns, ensure_ascii=False), json.dumps(empty_draft()), 0, "{}",
                 now, now))
            conn.commit()
            return self._view(self._row(conn, user))

    def answer(self, user: str, text: str, *, place: str = "") -> Dict[str, Any]:
        """The person's answer -> what was understood + the next question (or the review when enough is known)."""
        said = " ".join(str(text or "").split())[:1200]
        if not said:
            raise InterviewError("empty", "Say or type an answer.")
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None:
                raise InterviewError("not_started", "Start the interview first.", 409)
            if row["status"] == "done":
                raise InterviewError("done", "This interview is finished.", 409)
            lang = row["language"]
            turns = json.loads(row["turns_json"] or "[]")
            draft = json.loads(row["draft_json"] or "{}") or empty_draft()
            answers = row["answers"] + 1
            turns.append({"who": "person", "text": mask_sensitive(said)})
            result = self._think(lang, row["name"], turns, draft, said, answers, place)
            draft = merge(draft, result.get("understood") or {}, place)
            done = bool(result.get("done")) or answers >= MAX_TURNS
            reply = _safe_line(result.get("reply")) or (DONE_LINE[lang] if done else "")
            if done:
                reply = DONE_LINE[lang]
            chips = [_safe_line(c, 40) for c in (result.get("chips") or []) if _safe_line(c, 40)][:4]
            turns.append({"who": "askodox", "text": reply, **({"chips": chips} if chips and not done else {})})
            status = "review" if done else "open"
            self._save(conn, user, turns_json=json.dumps(turns[-40:], ensure_ascii=False),
                       draft_json=json.dumps(draft, ensure_ascii=False), answers=answers, status=status)
            print(f"ASKODOX INTERVIEW: answer n={answers} businesses={len(draft['businesses'])} "
                  f"facts={len(draft['facts'])} done={done} model={'yes' if result.get('_model') else 'no'}",
                  flush=True)
            return self._view(self._row(conn, user))

    def _think(self, lang: str, name: str, turns: List[Dict[str, Any]], draft: Dict[str, Any], said: str,
               answers: int, place: str) -> Dict[str, Any]:
        if self.write_text is not None:
            talk = "\n".join(f"{'ASKODOX' if t['who'] == 'askodox' else 'PERSON'}: {t['text']}" for t in turns[-12:])
            prompt = _PROMPT % {
                "lang_name": _LANG_NAMES[lang], "name": name, "draft": json.dumps(draft, ensure_ascii=False)[:3000],
                "talk": talk[-4000:], "answer": said, "kits": _kits_text(), "kinds": ", ".join(memory_facts.KINDS),
                "left": max(0, MAX_TURNS - answers),
            }
            try:
                data = _parse(self.write_text(prompt) or "")
            except Exception as error:  # the fallback question keeps the talk going
                print(f"ASKODOX INTERVIEW: model failed error={type(error).__name__}", flush=True)
                data = None
            if data and isinstance(data.get("understood"), dict) and _safe_line(data.get("reply")):
                data["_model"] = True
                return data
        return _fallback(lang, said, answers, place)

    def back_to_talk(self, user: str, said: str = "", *, place: str = "") -> Dict[str, Any]:
        """'ఇలా కాదు' on the review: back to the talk; with words, they are taken as the next answer."""
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None or row["status"] == "done":
                raise InterviewError("not_open", "There is no interview to change.", 409)
            self._save(conn, user, status="open")
        if said.strip():
            return self.answer(user, said, place=place)
        return self.state(user)

    def finish_talk(self, user: str) -> Dict[str, Any]:
        """'చాలు, చూపించు' -- go to the review with what is known."""
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None or row["status"] == "done":
                raise InterviewError("not_open", "There is no interview to show.", 409)
            self._save(conn, user, status="review")
            return self._view(self._row(conn, user))

    def remove(self, user: str, ref: str) -> Dict[str, Any]:
        """✕ on one line of the review: a business (``biz:b1``), a fact (``fact:<label>``) or a routine time."""
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None or row["status"] == "done":
                raise InterviewError("not_open", "There is no interview to change.", 409)
            draft = json.loads(row["draft_json"] or "{}") or empty_draft()
            kind, _, key = str(ref or "").partition(":")
            if kind == "biz":
                draft["businesses"] = [b for b in draft.get("businesses", []) if b.get("ref") != key]
            elif kind == "fact":
                target = memory_facts._label_key(key)
                draft["facts"] = [f for f in draft.get("facts", []) if memory_facts._label_key(f["label"]) != target]
            elif kind == "routine":
                draft.get("routine", {}).pop(key, None)
            else:
                raise InterviewError("ref", "Unknown line.")
            self._save(conn, user, draft_json=json.dumps(draft, ensure_ascii=False))
            return self._view(self._row(conn, user))

    def set_state(self, user: str, ref: str, state_code: str) -> Dict[str, Any]:
        """The review asks the State of a shop the talk did not place: one tap fills it (never guessed)."""
        from app.services import pos_tax

        code = str(state_code or "").strip().zfill(2)
        if code not in pos_tax.STATE_CODES:
            raise InterviewError("state_code", "Choose the State / UT.")
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None or row["status"] == "done":
                raise InterviewError("not_open", "There is no interview to change.", 409)
            draft = json.loads(row["draft_json"] or "{}") or empty_draft()
            key = str(ref or "").partition(":")[2]
            hit = [b for b in draft.get("businesses", []) if b.get("ref") == key]
            if not hit:
                raise InterviewError("ref", "Unknown line.")
            hit[0]["state_code"] = code
            self._save(conn, user, draft_json=json.dumps(draft, ensure_ascii=False))
            return self._view(self._row(conn, user))

    def skip(self, user: str) -> Dict[str, Any]:
        with closing(_connect(self.db_path)) as conn:
            if self._row(conn, user) is None:
                now = _now()
                conn.execute("INSERT INTO signup_interviews(user_id, status, created_at, updated_at) VALUES(?,?,?,?)",
                             (user, "skipped", now, now))
                conn.commit()
            else:
                self._save(conn, user, status="skipped")
            return self._view(self._row(conn, user))

    def delete(self, user: str) -> int:
        with closing(_connect(self.db_path)) as conn:
            n = conn.execute("DELETE FROM signup_interviews WHERE user_id=?", (user,)).rowcount
            conn.commit()
            return n

    # ----- the one yes -----
    def confirm(self, user: str, store: Any, follows: Any, closing_time: Any = None) -> Dict[str, Any]:
        """The person said yes: make the shops (never one that exists), save the closing times and the 'about me'
        facts. Returns what was made, what was skipped and the features that fit, with real routes."""
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None or row["status"] not in ("review", "open"):
                raise InterviewError("not_open", "There is no interview to save.", 409)
            draft = json.loads(row["draft_json"] or "{}") or empty_draft()
            lang = row["language"]
        made: List[Dict[str, Any]] = []
        skipped: List[Dict[str, Any]] = []
        mine = []
        try:
            mine = list(store.my_businesses(user) or [])
        except Exception:
            mine = []
        for biz in draft.get("businesses", []):
            found = next((m for m in mine if _same_name(str(m.get("name") or ""), biz.get("name", ""))), None)
            if found:
                made.append({"id": found["id"], "name": found.get("name", ""), "existing": True,
                             "subcategory": biz.get("subcategory", "")})
                continue
            if not biz.get("state_code"):
                skipped.append({"ref": biz.get("ref"), "name": biz.get("name"), "reason": "state"})
                continue
            hours = ""
            if biz.get("open") and biz.get("close"):
                hours = f"{biz['open']} - {biz['close']}"
            try:
                shop = shop_autosetup.create(store, follows, user, {
                    "name": biz["name"], "subcategory": biz.get("subcategory", ""), "state_code": biz["state_code"],
                    "place": biz.get("town", ""), "hours": hours,
                    "description": (shop_autosetup.guess(biz["name"], place=biz.get("town", "")) or {}).get(
                        "description_te" if lang == "te" else "description_en", ""),
                })
            except Exception as error:
                print(f"ASKODOX INTERVIEW: shop create failed error={type(error).__name__}", flush=True)
                skipped.append({"ref": biz.get("ref"), "name": biz.get("name"), "reason": "create"})
                continue
            made.append({"id": shop["id"], "name": shop.get("name", biz["name"]), "existing": False,
                         "subcategory": biz.get("subcategory", "")})
            if closing_time is not None and biz.get("close"):
                try:
                    closing_time.set(shop["id"], user, biz["close"])
                except Exception as error:  # the shop exists; its closing time can be set on its page
                    print(f"ASKODOX INTERVIEW: closing time failed error={type(error).__name__}", flush=True)
        facts = [f for f in (_clean_fact(f) for f in draft.get("facts", [])) if f]
        routine = draft.get("routine", {})
        if routine.get("wake"):
            facts.append({"kind": "other", "label": "Wakes up", "value": routine["wake"]})
        saved_facts = memory_facts.save(self.db_path, user, facts[:MAX_FACTS], said="signup interview")
        result = {"shops": made, "skipped": skipped, "facts": saved_facts,
                  "features": features(draft, lang, shop_id=(made[0]["id"] if made else ""))}
        with closing(_connect(self.db_path)) as conn:
            self._save(conn, user, status="done", result_json=json.dumps(result, ensure_ascii=False))
            print(f"ASKODOX INTERVIEW: confirm shops={len(made)} skipped={len(skipped)} facts={saved_facts}", flush=True)
            return self._view(self._row(conn, user))


def _first_chips(lang: str) -> List[str]:
    return {"te": ["వ్యాపారం", "ఉద్యోగం", "చదువు", "పని వెతుకుతున్నా"],
            "en": ["Business", "Job", "Studies", "Looking for work"],
            "hi": ["व्यापार", "नौकरी", "पढ़ाई", "काम ढूँढ रहा हूँ"]}[lang]


def _fallback(lang: str, said: str, answers: int, place: str) -> Dict[str, Any]:
    """No model: guess businesses from the words (same data as the shop auto-setup) and ask the next plain question."""
    understood: Dict[str, Any] = {"businesses": [], "facts": []}
    ranked = shop_autosetup._score_subs(said)
    if ranked and ranked[0][0] >= 2.0:
        key = ranked[0][1]
        understood["businesses"].append({"name": "", "subcategory": key, "words": said[:120]})
    if answers >= len(FALLBACK):
        return {"understood": understood, "reply": "", "done": True}
    return {"understood": understood, "reply": FALLBACK[answers][1][lang], "done": False}


def _has(draft: Dict[str, Any], when: str) -> bool:
    biz = draft.get("businesses") or []
    flags = draft.get("flags") or {}
    facts_text = " ".join(f"{f.get('label', '')} {f.get('value', '')}" for f in draft.get("facts") or []).casefold()
    if when == "always":
        return True
    if when == "shop":
        return bool(biz)
    if when == "staff":
        return any((b.get("staff") or 0) > 0 for b in biz)
    if when == "delivery":
        return any(b.get("delivery") is True for b in biz)
    if when == "dues":
        return any(b.get("dues") is True for b in biz)
    if when == "upi":
        return any(b.get("pay") in ("upi", "both") for b in biz)
    if when == "cash":
        return any(b.get("pay") in ("cash", "both", "") for b in biz)
    if when in ("food", "meat"):
        kinds = {(business_kit.sub(b.get("subcategory", "")) or {}).get("kind", "") for b in biz}
        if when == "meat":
            return "meat_fish" in kinds
        return bool(kinds & {"restaurant", "bakery"})
    if when == "vehicle":
        return bool(flags.get("vehicle")) or bool(re.search(r"bike|car|scooter|vehicle|బైక్|కారు|స్కూటీ|बाइक|गाड़ी",
                                                            facts_text))
    if when in ("family", "kids"):
        return bool(flags.get(when)) or (when == "family" and bool(
            re.search(r"wife|husband|son|daughter|mother|father|family|భార్య|భర్త|పిల్ల|అమ్మ|నాన్న|पत्नी|बच्च", facts_text)))
    return False


def features(draft: Dict[str, Any], lang: str, *, shop_id: str = "", need_route: bool = True) -> List[Dict[str, Any]]:
    """The features that fit what the person said, each with its one-line reason and where it opens. Before the yes
    there is no shop yet: ``need_route`` False keeps a shop feature with an empty route (shown, not opened)."""
    lang = _lang(lang)
    shop_side: List[Dict[str, Any]] = []
    me_side: List[Dict[str, Any]] = []
    for row in FEATURES:
        if not _has(draft, row["when"]):
            continue
        route = row["route"]
        if "{shop}" in route:
            if not shop_id and need_route:
                continue
            route = route.replace("{shop}", shop_id) if shop_id else ""
        te = lang == "te"
        side = me_side if row["when"] in ME_WHENS else shop_side
        side.append({"id": row["id"], "name": row["te"] if te else row["en"], "why": row["why_te"] if te else row["why_en"],
                     "route": route, "act": row["act"], "side": "me" if side is me_side else "business"})
    return shop_side[:FEATURES_MAX] + me_side[:ME_FEATURES_MAX]


def _pages_for(biz: Dict[str, Any], lang: str) -> List[str]:
    te = lang == "te"
    sub = business_kit.sub(biz.get("subcategory", "")) or {}
    flows = sub.get("flows") or ["1"]
    pages = [business_kit.FLOWS[f]["te" if te else "en"] for f in flows if f in business_kit.FLOWS]
    pages.append("బిల్లు · రిపోర్ట్స్" if te else "Bills · reports")
    if biz.get("dues"):
        pages.append("బాకీ గుర్తులు" if te else "Dues reminders")
    if biz.get("delivery"):
        pages.append("డెలివరీ + ట్రాకింగ్ కోడ్" if te else "Delivery + tracking code")
    if (biz.get("staff") or 0) > 0:
        pages.append(f"{biz['staff']} స్టాఫ్ హాజరు" if te else f"Attendance for {biz['staff']} staff")
    if biz.get("close"):
        pages.append(f"రాత్రి {biz['close']} కి లెక్క గుర్తు" if te else f"Closing reminder at {biz['close']}")
    return pages


def filled(draft: Dict[str, Any], lang: str) -> Dict[str, List[str]]:
    """The 'filling for you' strip: short ticks for Me and My Business."""
    te = lang == "te"
    me = [f"{f['value']}" if len(f["value"]) <= 24 else f["label"] for f in draft.get("facts") or []][:6]
    if (draft.get("routine") or {}).get("wake"):
        me.append(("లేచేది " if te else "wakes ") + draft["routine"]["wake"])
    biz = []
    for b in draft.get("businesses") or []:
        label = b.get("name") or (b.get("kind_te") if te else b.get("kind_en")) or ""
        if b.get("town"):
            label += f" · {b['town']}"
        biz.append(label)
        if b.get("staff"):
            biz.append(f"{b['staff']} {'పనివాళ్ళు' if te else 'staff'}")
        if b.get("delivery"):
            biz.append("డెలివరీ" if te else "delivery")
    return {"me": me[:8], "business": biz[:8]}


def preview(draft: Dict[str, Any], lang: str) -> Dict[str, Any]:
    """What ASKODOX built from the talk, line by line with the ✕ refs. Nothing here is saved yet."""
    te = lang == "te"
    me_lines = [{"ref": f"fact:{f['label']}", "text": f"{f['label']}: {f['value']}"} for f in draft.get("facts") or []]
    routine = draft.get("routine") or {}
    if routine.get("wake"):
        me_lines.append({"ref": "routine:wake", "text": ("ఉదయం లేచేది " if te else "Wakes up ") + routine["wake"]})
    if routine.get("quiet_from") and routine.get("quiet_to"):
        me_lines.append({"ref": "routine:quiet_from",
                         "text": (f"నిశ్శబ్ద సమయం {routine['quiet_from']}–{routine['quiet_to']}" if te
                                  else f"Quiet time {routine['quiet_from']}–{routine['quiet_to']}")})
    shops = []
    for b in draft.get("businesses") or []:
        missing = [] if b.get("state_code") else ["state"]
        shops.append({"ref": f"biz:{b.get('ref', '')}", "name": b.get("name", ""),
                      "kind": b.get("kind_te") if te else b.get("kind_en"), "town": b.get("town", ""),
                      "pages": _pages_for(b, lang), "missing": missing})
    return {"me": me_lines, "shops": shops, "features": features(draft, lang, need_route=False)}
