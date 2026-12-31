"""ASKODOX's own company agents (owner 2026-12-26, docs/designs/full-setup part E). Server + Command Center only, no app page.

ONE engine, the ROLES are data. Each night (03:00-05:30 India) code counts the facts (company_facts.py), ONE Haiku call a role writes a
short report, and the owner answers its proposals: అవును / సరిచెయ్యి / కాదు. NOTHING is posted, sent, called, paid, priced or run from here:
a yes only marks the proposal and gives back the page or the ready text the owner uses himself.

* ON since the owner's yes of 2026-12-29 (setting ``company.on``, a button on the today page); the night's AI money is capped (``company.rupees_a_night``), each call
  reserves its largest possible cost first. A role with nothing new makes no call.
* A line or proposal with a number that is not in the facts, a link, a phone number or a promise is dropped (``clean``).
* ASKED BY DAY (the owner's yes in the AI team meeting, company_meeting.py): ``run(asked=True)`` makes only what is missing today, also when
  ``company.on`` is off; no week of posts, never between 00:00 and 03:30, one at a time, never beside the night's own run.
* An answered proposal, or one still waiting, is not made again for 14 days in any other form either (``skey`` = the thing it is about).
* SOCIAL: the first night of a week writes the week's posts (one a day, from TOPICS = true things of the app); each is a proposal of kind
  ``post``. Pictures are ideas in words. A shop's photo only while its shop's yes for THAT photo stands (``company_photo_ok``); there is
  no page where a shop gives it yet, so for now the ideas are own drawings.

THE ANSWER OF ``latest(db)`` = GET /admin/cc/company-agents (the today page draws it):
  {"on": bool, "rupees_a_night": 10.0, "night": "2026-12-27" | "", "spent_paise": 34.5, "basis": "...", "unread": ["name of a report", ..],
   "roles":     [{"key", "name", "does"}],
   "reports":   [{"role", "name", "state": ok | same | nothing | no_answer | over_cap | not_yet, "note": why there is nothing new,
                  "night": the night its lines are from, "lines": [..], "cost_paise"}],
   "proposals": [PROPOSAL ..]          waiting ones first, then those answered in the last 2 days (posts are not here),
   "week":      {"from", "to", "posts": [PROPOSAL ..]},
   "today":     [PROPOSAL ..]}         today's posts (also in the week)
  PROPOSAL = {"id", "role", "kind": post | call_shop | fix | price | offer, "about", "what", "why", "text": ready words to copy,
              "view": console page of a yes, "state": waiting | yes | no | old, "changes", "at"; a post also: "day", "time", "page",
              "page_name", "picture", "picture_from": own_drawing | shop_photo, "photo_ref"}
  ``names=True`` puts the shop's name where it says "ఒక షాపు": only for staff who may see names (users:view).
POST /admin/cc/company-agents/proposals/{id} {"answer": yes | change | no, "words"} -> {"proposal", "open": {"view", "text"}}
PUT  /admin/cc/company-agents/settings {"on", "rupees_a_night"}
GET  /admin/cc/company-agents/work -> what the owner said yes to and is to be made (``work_list``): Claude reads it at the start of a session;
PUT  /admin/cc/company-agents/work/{id} {"note"} = done.
"""
from __future__ import annotations

import hashlib
import json
import re
import sqlite3
import threading
import uuid
from contextlib import closing
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services import ai_usage_meter, app_checks, platform_settings, shared_memory
from app.services.company_facts import IST, Night, sheet
from app.services.pii_mask import has_contact, mask_sensitive

HOURS = ((3, 0), (5, 30))  # India time; reported is the day that ended at midnight
AGAIN_DAYS = 14
AGREED_DAYS = 30  # what he said yes to stays where he finds it (the meeting shows it: "మీరు అవును అన్నవి")
KEEP_DAYS = 180
STUCK = timedelta(minutes=30)  # a night cut short by a restart is finished by the next look
ASKED_S = 900  # a claim of a run asked by day, if a restart cuts it short
MAX_LINES, MAX_PROPOSALS, MAX_CHANGES = 3, 2, 3
MAX_TOKENS = {"report": 1400, "week": 3000, "change": 900}
LINK = "askodox.com"
BASIS = "AI ఖర్చు అంచనా: provider చెప్పిన వాడకం x మన ధరల పట్టిక"

KINDS = {"post": "పోస్ట్", "call_shop": "షాపుకి ఫోన్", "fix": "సరిచేయాలి", "price": "ధర / ఖర్చు", "offer": "ఆఫర్", "build": "కొత్తది కట్టాలి"}
WORK = ("fix", "build")  # what a developer does after the owner's yes
# key, name, what it does (shown), what it is asked, which proposals it may make. The CEO is last: it reads the others.
ROLES: Tuple[Dict[str, Any], ...] = (
    {"key": "cfo", "name": "CFO", "does": "డబ్బు, AI ఖర్చు, ఒక ఆర్డర్ ఖర్చు, ప్లాన్‌లు, బిల్లులు", "kinds": ("price", "fix", "offer"),
     "ask": "You look after the company's money: what cost the most, what one order costs, which bill or plan needs a look."},
    {"key": "sellers", "name": "షాపుల మేనేజర్", "does": "ఆగిపోయిన షాపులు, చేరడం మధ్యలో ఆగినవాళ్లు, ట్రయల్‌లు", "kinds": ("call_shop", "offer", "fix"),
     "ask": "You help shops succeed: who has stopped or is stuck and needs a call first. The text = kind words the owner can say or send."},
    {"key": "marketing", "name": "మార్కెటింగ్", "does": "జనం అడిగి దొరకనివి, ఏ ఊరిలో ఏం కావాలి", "kinds": ("offer", "post"),
     "ask": "You see what people looked for and did not find, and where. Say which kind of seller to bring first and what to tell them."},
    {"key": "social", "name": "సోషల్ మీడియా", "does": "వారం పోస్టులు, పాత పోస్టుల ఫలితం", "kinds": (),
     "ask": "You look after the company's posts: which page brought people, which did not."},
    {"key": "audit", "name": "క్వాలిటీ", "does": "ఏం పాడైంది, ఎంతమందికి, ఏం సరిచేయాలి", "kinds": ("fix",),
     "ask": "You find what broke for people and what to repair first. The text = the repair written as a clear task."},
    {"key": "care", "name": "కస్టమర్ కేర్", "does": "ఆగి ఉన్న సమస్యలు, చూడని ఆర్డర్లు", "kinds": ("fix", "call_shop"),
     "ask": "You watch what waits longer than promised and who should be spoken to first."},
    # The four who make the app (owner 2026-12-31: "build the ones we do not have"); company_team_facts.py.
    {"key": "pm", "name": "ప్రొడక్ట్ మేనేజర్", "does": "జనం అడిగిన కొత్తవి, ఏది ఇప్పుడు, ఏది తర్వాత", "kinds": ("build",),
     "ask": "You decide what is built next: of what people asked for, which ONE helps the most people soonest, and which can wait. The text = the"
            " thing to build written as a clear task: who needs it, what they do today without it, what the page must do."},
    {"key": "designer", "name": "డిజైనర్", "does": "పేజీలు ఎలా కనిపిస్తున్నాయి, బటన్‌లు, ఫోటోలు", "kinds": ("fix", "offer"),
     "ask": "You look after how the pages look on a phone: buttons big enough for a thumb, letters easy to read, a photo on every item. Say what to"
            " put right first. The text = the change written as a clear task."},
    {"key": "developer", "name": "డెవలపర్", "does": "మీరు అవును అన్న పనులు, ఏది ముందు, ఏది పూర్తయింది", "kinds": ("fix",),
     "ask": "You keep the list of agreed work: what is still open, what is oldest, which to finish first. The text = the order of the work."},
    {"key": "tester", "name": "టెస్టర్", "does": "ప్రతి రాత్రి పరీక్షలు, పాడైన పేజీలు", "kinds": ("fix",),
     "ask": "You check the app every night: which check did not pass, which page looks broken. The text = the fault written as a clear task."},
    {"key": "ceo", "name": "CEO", "does": "ఈ రోజు మూడు పనులు, ఒక నిర్ణయం", "kinds": ("fix", "call_shop", "price", "offer", "build"),
     "ask": "You read the reports of the others. Say the three things that matter most today, the most important first, and at most ONE decision."},
)
BY_KEY = {r["key"]: r for r in ROLES}

PAGES = {"youtube": "YouTube", "facebook": "Facebook", "instagram": "Instagram", "whatsapp": "WhatsApp status"}
TIMES = ("07:30", "12:30", "19:00", "20:30")
# What a post may be about: only true things that are open to everybody today (early_access.dart). A new one = one row.
TOPICS: Dict[str, str] = {
    "pay_voice": "ఫోన్‌కి వచ్చిన UPI / బ్యాంక్ పేమెంట్‌ని ASKODOX పైకి చెబుతుంది: ఎంత వచ్చింది, పేరు ఉంటే ఎవరి దగ్గర నుంచి.",
    "pay_staff": "షాపు పేమెంట్ మాట ఓనర్ ఎంచుకున్న స్టాఫ్ ఫోన్‌లలో కూడా వినిపిస్తుంది; ఒక్కొక్కరికి ఆన్ / ఆఫ్ ఉంది.",
    "pay_offline": "ఇంటర్నెట్ లేనప్పుడు కూడా ఫోన్‌కి వచ్చిన పేమెంట్‌ని పైకి చెబుతుంది.",
    "fake_sms": "డబ్బు వచ్చినట్టు నకిలీ SMS లా కనిపిస్తే హెచ్చరిస్తుంది, దాన్ని పేమెంట్‌గా చెప్పదు. చివరికి బ్యాంక్ యాప్‌లో చూసుకోవాలి.",
    "shop_free": "షాపుకి పేమెంట్ వాయిస్, బిల్లు, బాకీలు, అమ్మకాల రిపోర్ట్ ఎప్పటికీ ఉచితం.",
    "own_money": "కొనేవాళ్ల డబ్బు ASKODOX దగ్గర ఆగదు: నేరుగా షాపు సొంత UPI కి వెళ్తుంది.",
    "rights": "పోలీసులు ఆపితే, FIR తీసుకోకపోతే, అధికారి తనిఖీకి వస్తే మీ హక్కులు ఏంటో చట్టం పేరుతో సులభంగా చెబుతుంది.",
    "money_study": "ఇన్సూరెన్స్, లోన్, క్రెడిట్ కార్డ్, EMI ఎలా పని చేస్తాయో ఉదాహరణ లెక్కలతో ఉచితంగా నేర్పుతుంది.",
    "tricks": "ఆన్‌లైన్ మోసాలు ఎలా జరుగుతాయి, ఎలా తప్పించుకోవాలి, మోసపోతే వెంటనే ఏం చేయాలి అన్నది చెబుతుంది.",
    "tools": "ఫోన్‌తో కొలత, లెక్కలు లాంటి రోజువారీ చిన్న పనిముట్లు ఒకే చోట ఉన్నాయి.",
    "friend": "మాట్లాడే బొమ్మ: మీరు చెప్పింది విని సరదాగా జవాబు చెబుతుంది, పిల్లలకి ప్రత్యేక మోడ్ ఉంది. మీ మాట దాచుకోదు.",
    "problems": "షాపులో ఇబ్బంది ఏంటో ఎంచుకుంటే ఏం చేయాలో వరుసగా చూపిస్తుంది.",
    "languages": "తెలుగు, హిందీ, ఇంగ్లీష్ ఇంకా ఇతర భారతీయ భాషల్లో అడగొచ్చు; మాట్లాడితే చాలు, టైప్ చేసి అడగడం ఉచితం.",
    "photo_ask": "ఫోటో పంపి దాని గురించి అడగొచ్చు: ఏంటి అది, ఎలా వాడాలి.",
    "phone_health": "పేమెంట్ మాట ఆగిపోతే ఫోన్‌లో ఏ సెట్టింగ్ మార్చాలో ఫోన్ కంపెనీ ప్రకారం చూపిస్తుంది.",
    "say_wish": "తయారవుతున్న పేజీ ఎలా కావాలో మీరే మాటల్లో చెప్పొచ్చు; మీ మాట మా టీమ్ చదువుతుంది.",
}

_RULES = """Rules, all of them:
- Write in simple, polite, everyday Telugu, the way people speak; common English words (order, plan, bill) are fine. No heavy words.
- Use ONLY the facts below. Every number you write must be one of the numbers in the facts, in digits. Never add, subtract, divide or
  round numbers yourself, never write a number in words, never invent a reason: say "may be" when it is only a guess.
- A shop is only a code like SHOP_A: write the code exactly, never a made-up name.
- No links, no phone numbers, no promises, no guarantees, no discount or price of your own.
Return ONLY JSON."""

_REPORT = """You are the {name} of ASKODOX, a small Indian company whose app helps shops and people. {ask}
Write tonight's short report for the owner.
{rules}
{{"lines": ["at most 3 short lines, the most important first"],
 "proposals": [{{"about": "one code of the list", "kind": "one kind of that code", "what": "what to do, one short line",
                "why": "why, one short line", "text": "ready words or task the owner can use himself"}}]}}
At most {proposals} proposals, only when something is really worth doing; an empty list is fine. Nothing is done by itself: the owner decides.

FACTS:
{facts}

A PROPOSAL MAY BE ABOUT (code | what | kinds):
{abouts}
"""

_WEEK = """You write the week's posts of ASKODOX, an app for Indian shops and people, for its own social pages.
{rules}
- One post a day for these days: {days}. Time is one of {times}. Page is one of {pages}; use each page at least once in a full week.
- Each post is about ONE topic of the list and says only what the topic's line says. No topic twice.
- "words": 2 to 4 short lines that a shopkeeper stops to read: start from his everyday trouble, then what the app does. No hashtags pile, one is fine.
- "picture": one line: what to draw or film. An own drawing or our own phone screen, never a real person or a real shop{photos}.
{{"posts": [{{"day": "YYYY-MM-DD", "time": "HH:MM", "page": "...", "topic": "topic key", "words": "...", "picture": "...", "photo": ""}}]}}

TOPICS (key: what is true):
{topics}
"""

_CHANGE = """The owner of ASKODOX wants a change in a prepared text. Write it again the way he says; keep what he did not mention.
{rules}
{{"text": "the new text", "picture": "the picture idea, changed only when he spoke about it"}}

FACTS: {facts}
WHAT IT IS FOR: {what}
THE TEXT NOW: {text}
THE PICTURE IDEA NOW: {picture}
THE OWNER SAID: {words}
"""

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS company_nights (night TEXT PRIMARY KEY, state TEXT NOT NULL, started_at TEXT NOT NULL,"
    " spent_paise REAL NOT NULL DEFAULT 0, unread TEXT NOT NULL DEFAULT '[]')",
    "CREATE TABLE IF NOT EXISTS company_reports (night TEXT NOT NULL, role TEXT NOT NULL, state TEXT NOT NULL, lines TEXT NOT NULL,"
    " mark TEXT NOT NULL DEFAULT '', cost_paise REAL NOT NULL DEFAULT 0, at TEXT NOT NULL, PRIMARY KEY (night, role))",
    "CREATE TABLE IF NOT EXISTS company_proposals (id TEXT PRIMARY KEY, night TEXT NOT NULL, role TEXT NOT NULL, kind TEXT NOT NULL,"
    " skey TEXT NOT NULL, about TEXT NOT NULL, business_id TEXT NOT NULL DEFAULT '', view TEXT NOT NULL DEFAULT '', what TEXT NOT NULL,"
    " why TEXT NOT NULL DEFAULT '', text TEXT NOT NULL DEFAULT '', facts TEXT NOT NULL DEFAULT '', state TEXT NOT NULL DEFAULT 'waiting',"
    " changes INTEGER NOT NULL DEFAULT 0, words TEXT NOT NULL DEFAULT '', answered_by TEXT NOT NULL DEFAULT '', at TEXT NOT NULL,"
    " answered_at TEXT NOT NULL DEFAULT '', day TEXT NOT NULL DEFAULT '', time TEXT NOT NULL DEFAULT '', page TEXT NOT NULL DEFAULT '',"
    " picture TEXT NOT NULL DEFAULT '', photo_ref TEXT NOT NULL DEFAULT '')",
    "CREATE INDEX IF NOT EXISTS idx_company_proposals ON company_proposals(state, at)",
    "CREATE INDEX IF NOT EXISTS idx_company_proposals_key ON company_proposals(skey, at)",
    # One yes for ONE photo of a shop, given by its owner; taking it back stops every post that still waits with it.
    "CREATE TABLE IF NOT EXISTS company_photo_ok (business_id TEXT NOT NULL, photo_ref TEXT NOT NULL, user_id TEXT NOT NULL,"
    " given_at TEXT NOT NULL, withdrawn_at TEXT NOT NULL DEFAULT '', PRIMARY KEY (business_id, photo_ref))",
)


class CompanyError(Exception):
    def __init__(self, status: int, message: str) -> None:
        super().__init__(message)
        self.status, self.message = status, message


def _connect(db: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db, timeout=15, isolation_level=None)
    conn.row_factory = sqlite3.Row
    for statement in SCHEMA:
        conn.execute(statement)
    return conn


def _now() -> datetime:
    return datetime.now(timezone.utc)


def night_of(now: datetime) -> str:
    return now.astimezone(IST).date().isoformat()


# --------------------------------------------------------------------------------- what the model wrote, checked --
_TELUGU_DIGITS = str.maketrans("౦౧౨౩౪౫౬౭౮౯०१२३४५६७८९", "01234567890123456789")
_NUMBER = re.compile(r"\d[\d,]*(?:\.\d+)?")
_WORD = re.compile(r"[\u0C00-\u0C7F\u200c]+|[A-Za-z]+")
# Numbers in words cannot be checked against the facts, so they are not let through at all ("one" is an ordinary word).
_NUMBER_WORDS = frozenset(
    "రెండు మూడు నాలుగు ఐదు ఆరు ఏడు ఎనిమిది తొమ్మిది పది పదకొండు పన్నెండు పదిహేను ఇరవై ముప్పై నలభై యాభై అరవై డెబ్భై ఎనభై తొంభై వంద వందల వందలు "
    "వెయ్యి వేల వేలు లక్ష లక్షల లక్షలు కోటి కోట్ల కోట్లు సగం రెట్టింపు రెట్లు ఇద్దరు ఇద్దరికి ముగ్గురు ముగ్గురికి నలుగురు నలుగురికి ఐదుగురు ఐదుగురికి ఆరుగురు "
    "ఏడుగురు పదిమంది పదిమందికి "
    "two three four five six seven eight nine ten twenty thirty fifty hundred thousand lakh lakhs crore crores double triple half".split())
_NEVER = re.compile(r"https?:|www\.|\.(?:com|in|org)\b|guarantee|గ్యారంటీ|గ్యారెంటీ|హామీ|\u0C06\u0C2A\u0C41(?![\u0C00-\u0C7F])", re.I)  # last one: a word we never show
_CODE = re.compile(r"SHOP_[A-Z]+")
_TOKEN = re.compile(r"\{shop:([^}]+)\}")


def numbers(text: Any) -> set:
    out = set()
    for found in _NUMBER.findall(str(text or "").translate(_TELUGU_DIGITS)):
        try:
            out.add(Decimal(found.replace(",", "").rstrip(".")).normalize())
        except InvalidOperation:
            out.add(found)
    return out


def clean(text: Any, allowed: set, limit: int, *, facts: str = "") -> str:
    """The words as they may be shown, or "" when they hold a number the facts do not, a link, a number to call or a promise."""
    words = re.sub(r"[ \t]+", " ", str(text or "").replace("**", "")).strip()
    if not words or len(words) > limit or _NEVER.search(words) or has_contact(words):
        return ""
    if not numbers(_CODE.sub("", words)) <= allowed:
        return ""
    said = {w.lower() for w in _WORD.findall(words)} & _NUMBER_WORDS
    if said - {w.lower() for w in _WORD.findall(facts)}:
        return ""
    return words


def _tokens(text: str, codes: Dict[str, str]) -> Optional[str]:
    """SHOP_A -> {shop:<id>}; None when the model wrote a shop nobody gave it."""
    if any(code not in codes for code in _CODE.findall(text)):
        return None
    return _CODE.sub(lambda m: "{shop:" + codes[m.group(0)] + "}", text)


def _json(text: Any) -> Dict[str, Any]:
    match = re.search(r"\{.*\}", str(text or ""), re.S)
    try:
        data = json.loads(match.group(0)) if match else {}
    except ValueError:
        data = {}
    return data if isinstance(data, dict) else {}


def _dicts(value: Any) -> List[Dict[str, Any]]:
    return [v for v in value if isinstance(v, dict)] if isinstance(value, list) else []


# ------------------------------------------------------------------------------------------- the money of a night --
Writer = Callable[[str, int], str]


def claude(container: Any) -> Tuple[Optional[Writer], str]:
    """(who writes, its model). Claude alone: ``write_text`` goes on to two other companies when Claude does not answer, and then the money set
    aside for one call would have to hold for three."""
    ai = getattr(container, "universal_ai_assistant_service", None)
    model = str(getattr(ai, "anthropic_model", "") or "claude-haiku-5-5")
    if ai is None or not getattr(ai, "any_model", False):
        return None, model
    call = getattr(ai, "_call_claude", None)
    if call is None:  # a stand-in
        return (lambda prompt, top: ai.write_text(prompt, max_tokens=top)), model
    if not getattr(ai, "anthropic_api_key", ""):
        return None, model
    return (lambda prompt, top: call(prompt, max_tokens=top, temperature=0.4, timeout=30.0)), model


def _call(db: str, night: str, writer: Writer, prompt: str, max_tokens: int, model: str) -> Tuple[str, float, bool]:
    """(answer, paise, asked). The largest possible cost is set aside BEFORE the call, so two calls at once cannot pass the cap."""
    prices = ai_usage_meter.prices(db)
    most = 100 * ai_usage_meter.cost_inr(prices, {"provider": "anthropic", "model": model, "feature": "chat", "calls": 1,
                                                  "input_tokens": len(prompt.encode()) // 2, "output_tokens": max_tokens})
    cap = platform_settings.get("company.rupees_a_night") * 100
    with closing(_connect(db)) as conn:
        conn.execute("INSERT OR IGNORE INTO company_nights(night, state, started_at) VALUES(?, 'changes', ?)", (night, _now().isoformat()))
        if not conn.execute("UPDATE company_nights SET spent_paise = spent_paise + ? WHERE night = ? AND spent_paise + ? <= ?",
                            (most, night, most, cap)).rowcount:
            return "", 0.0, False
    text = ""
    with ai_usage_meter.collect() as rows:
        try:
            text = str(writer(prompt, max_tokens) or "")
        except Exception as error:  # noqa: BLE001 - no answer is said as "no answer"
            print(f"ASKODOX COMPANY AGENTS: model failed {type(error).__name__}", flush=True)
    real = sum(100 * ai_usage_meter.cost_inr(prices, {"calls": 1, **r}) for r in rows) if rows else most
    with closing(_connect(db)) as conn:
        conn.execute("UPDATE company_nights SET spent_paise = MAX(0, spent_paise + ?) WHERE night = ?", (real - most, night))
    return text, real, True


def _blocked(conn: sqlite3.Connection, now: datetime) -> set:
    """What was proposed or answered in the last 14 days. A week's post counts from the night it was written (half a day less, so that
    the third week finds the first week's topics free again)."""
    since = now.astimezone(timezone.utc) - timedelta(days=AGAIN_DAYS)
    return {r[0] for r in conn.execute("SELECT skey FROM company_proposals WHERE at >= ? OR (day = '' AND at >= ?) OR (day = '' AND answered_at >= ?)",
                                       ((since + timedelta(hours=12)).isoformat(), since.isoformat(), since.isoformat()))}


def _keep(conn: sqlite3.Connection, **row: Any) -> None:
    row.setdefault("id", uuid.uuid4().hex[:16])
    conn.execute(f"INSERT INTO company_proposals({', '.join(row)}) VALUES({', '.join('?' * len(row))})", tuple(row.values()))


# ------------------------------------------------------------------------------------------------------ the night --
def _report(night: Night, key: str, role: Dict[str, Any], writer: Optional[Writer], model: str) -> Dict[str, Any]:
    s = sheet(night, role["key"])
    facts = "\n".join("- " + f["text"] for f in s.facts)
    mark = hashlib.sha256(facts.encode()).hexdigest()[:24]
    with closing(_connect(night.db)) as conn:
        last = conn.execute("SELECT mark FROM company_reports WHERE role = ? AND state = 'ok' ORDER BY night DESC LIMIT 1", (role["key"],)).fetchone()
        blocked = _blocked(conn, night.now)
    free = {k: dict(a, kinds=[x for x in a["kinds"] if x in role["kinds"]]) for k, a in s.abouts.items() if k not in blocked}
    free = {k: a for k, a in free.items() if a["kinds"]}
    done = {"state": "ok", "lines": [], "mark": mark, "cost": 0.0, "made": []}
    if role["key"] != "ceo":
        night.left.update({k: a for k, a in s.abouts.items()})
    if not any(f["news"] for f in s.facts):
        return dict(done, state="nothing")
    if last and last["mark"] == mark:
        return dict(done, state="same")
    if writer is None:
        return dict(done, state="no_answer")
    # the model picks a letter, never our own key (it holds the shop's id)
    letters = {"T" + chr(97 + i // 26) + chr(97 + i % 26): k for i, k in enumerate(free)}
    top = 1 if role["key"] == "ceo" else MAX_PROPOSALS
    prompt = _REPORT.format(name=role["name"], ask=role["ask"], rules=_RULES, proposals=top if free else 0, facts=facts,
                            abouts="\n".join(f"{c} | {free[k]['label']} | {', '.join(free[k]['kinds'])}" for c, k in letters.items()) or "(nothing)")
    text, cost, asked = _call(night.db, key, writer, prompt, MAX_TOKENS["report"], model)
    if not asked:
        return dict(done, state="over_cap")
    data, allowed = _json(text), numbers(facts)
    codes = {code: biz for biz, code in night.letters.items()}
    raw = data.get("lines") if isinstance(data.get("lines"), list) else []
    ok = [x for x in (clean(line, allowed, 260, facts=facts) for line in raw if isinstance(line, str)) if x]
    lines = [x for x in (_tokens(line, codes) for line in ok) if x][:MAX_LINES]
    if not lines:
        return dict(done, state="no_answer", cost=cost)
    night.lines += [line for line in ok if _tokens(line, codes) is not None][:MAX_LINES]
    made: List[Dict[str, Any]] = []
    for p in _dicts(data.get("proposals")):
        about = letters.get(str(p.get("about") or "").strip())
        kind = str(p.get("kind") or "").strip()
        if len(made) >= top or not about or kind not in free[about]["kinds"] or any(m["about"] == about for m in made):
            continue
        fields = {name: _tokens(clean(p.get(name), allowed, limit, facts=facts), codes) or "" for name, limit in
                  (("what", 200), ("why", 260), ("text", 900))}
        if fields["what"] and fields["why"] and fields["text"]:
            made.append(dict(fields, about=about, kind=kind, view=free[about]["view"], business_id=free[about]["business_id"],
                             facts=_tokens(facts, codes) or ""))
    return dict(done, lines=lines, cost=cost, made=made)


def _monday(day: date) -> date:
    return day - timedelta(days=day.weekday())


def _week_missing(db: str, today: date) -> bool:
    with closing(_connect(db)) as conn:
        return not conn.execute("SELECT 1 FROM company_proposals WHERE kind = 'post' AND day != '' AND day BETWEEN ? AND ? LIMIT 1",
                                (_monday(today).isoformat(), (_monday(today) + timedelta(days=6)).isoformat())).fetchone()


def _week(night: Night, key: str, writer: Optional[Writer], model: str) -> Dict[str, Any]:
    """The posts from today to Sunday, one a day."""
    today = date.fromisoformat(key)
    days = [(today + timedelta(days=i)).isoformat() for i in range(7 - today.weekday())]
    with closing(_connect(night.db)) as conn:
        blocked = _blocked(conn, night.now)
        photos = {f"photo_{chr(97 + i)}": dict(r) for i, r in enumerate(conn.execute(
            "SELECT business_id, photo_ref FROM company_photo_ok WHERE withdrawn_at = '' ORDER BY given_at DESC LIMIT 5"))}
    topics = {k: v for k, v in TOPICS.items() if f"topic:{k}" not in blocked}
    done = {"state": "ok", "lines": [], "mark": "", "cost": 0.0, "made": []}
    if not topics or writer is None:
        return dict(done, state="nothing" if not topics else "no_answer")
    prompt = _WEEK.format(rules=_RULES, days=", ".join(days), times=", ".join(TIMES), pages=", ".join(PAGES),
                          photos=(". Photos of shops that said yes, use one by its code in \"photo\": " + ", ".join(photos)) if photos else "",
                          topics="\n".join(f"{k}: {v}" for k, v in topics.items()))
    text, cost, asked = _call(night.db, key, writer, prompt, MAX_TOKENS["week"], model)
    if not asked:
        return dict(done, state="over_cap")
    made: List[Dict[str, Any]] = []
    for p in _dicts(_json(text).get("posts")):
        day, time_, page, topic = (str(p.get(k) or "").strip() for k in ("day", "time", "page", "topic"))
        if day not in days or page.lower() not in PAGES or topic not in topics or any(m["day"] == day or m["about"] == f"topic:{topic}" for m in made):
            continue
        words = clean(p.get("words"), numbers(topics[topic]), 700, facts=topics[topic])
        picture = clean(p.get("picture"), set(), 260)
        if not words or _CODE.search(words + picture):
            continue
        photo = photos.get(str(p.get("photo") or ""), {})
        made.append({"about": f"topic:{topic}", "kind": "post", "view": "", "what": f"{PAGES[page.lower()]} పోస్ట్", "why": topics[topic],
                     "text": words, "facts": topics[topic], "day": day, "time": time_ if time_ in TIMES else "19:00", "page": page.lower(),
                     "picture": picture, "photo_ref": photo.get("photo_ref", ""), "business_id": photo.get("business_id", "")})
    made.sort(key=lambda m: m["day"])
    if not made:
        return dict(done, state="no_answer", cost=cost)
    return dict(done, lines=[f"ఈ వారం పోస్టులు సిద్ధం: {len(made)}. ఒక్కోటి చూసి అవును / సరిచెయ్యి / కాదు చెప్పండి."], cost=cost, made=made)


def in_hours(now: datetime) -> bool:
    here = now.astimezone(IST)
    return HOURS[0] <= (here.hour, here.minute) < HOURS[1]


def _claim(db: str, key: str, now: datetime) -> bool:
    """One worker does one night, once. A night a restart cut short is taken up again; the roles already written stay."""
    at = now.astimezone(timezone.utc)
    with closing(_connect(db)) as conn:
        conn.execute("BEGIN IMMEDIATE")
        row = conn.execute("SELECT state, started_at FROM company_nights WHERE night = ?", (key,)).fetchone()
        mine = row is None or row["state"] in ("changes", "asked") or (row["state"] == "running" and row["started_at"] < (at - STUCK).isoformat())
        if mine:
            conn.execute("INSERT INTO company_nights(night, state, started_at) VALUES(?, 'running', ?) ON CONFLICT(night) DO UPDATE SET"
                         " state = 'running', started_at = excluded.started_at", (key, at.isoformat()))
        conn.execute("COMMIT")
        return mine


# ----------------------------------------------------------------------------------- asked for by the owner, by day --
ASKED_ROLES = tuple(r["key"] for r in ROLES if r["key"] != "social")  # the week's posts belong to the night
ANSWERED = ("ok", "same", "nothing")  # asking these again would give nothing new today


def may_ask(now: datetime) -> bool:
    """From midnight until the night's first half hour is over there is no day to report yet, and the night's own run has the first right."""
    here = now.astimezone(IST)
    return (here.hour, here.minute) >= (3, 30)


def missing(db: str, night: str) -> List[str]:
    """The roles without an answer today. One the money limit stopped is asked again only when there is money again (he raised the limit)."""
    with closing(_connect(db)) as conn:
        have = {r["role"]: r["state"] for r in conn.execute("SELECT role, state FROM company_reports WHERE night = ?", (night,))}
        spent = conn.execute("SELECT SUM(spent_paise) FROM company_nights WHERE night = ?", (night,)).fetchone()[0] or 0
    money = platform_settings.get("company.rupees_a_night") * 100 - spent >= 100
    return [k for k in ASKED_ROLES if have.get(k) not in ANSWERED and (money or have.get(k) != "over_cap")]


def _night_running(db: str, night: str, now: datetime) -> bool:
    with closing(_connect(db)) as conn:
        return bool(conn.execute("SELECT 1 FROM company_nights WHERE night = ? AND state = 'running' AND started_at >= ?",
                                 (night, (now.astimezone(timezone.utc) - STUCK).isoformat())).fetchone())


def making(db: str, now: datetime, night: str = "") -> bool:
    """``night`` = another day than ``now``'s: a meeting that went past midnight still waits for its own day's reports."""
    night = night or night_of(now)
    return shared_memory.shared().get("company-asked", night) is not None or _night_running(db, night, now)


def claim_asked(db: str, now: datetime, me: str) -> bool:
    """One asked run at a time in all processes, and none beside the night's own. Each side first says "I am here" and then looks for the
    other, so the two never both go on."""
    night, store = night_of(now), shared_memory.shared()
    if store.get("company-asked", night) not in (None, me):
        return False
    if store.change("company-asked", night, lambda old: old or me, ASKED_S) != me:
        return False
    if _night_running(db, night, now):
        store.pop("company-asked", night)
        return False
    return True


def run_asked(container: Any, *, now: Optional[datetime] = None, writer: Optional[Writer] = None, model: str = "") -> Dict[str, Any]:
    """The owner's yes: a thread of its own. The claim is taken here, so two taps are one run."""
    now = now or _now()
    db, me = container.settings.database_path, uuid.uuid4().hex
    if not may_ask(now):
        return {"hours": False}
    if not missing(db, night_of(now)):
        return {"done": True}
    if not claim_asked(db, now, me):
        return {"making": True}
    threading.Thread(target=run if writer else _looked_run, args=(container,),
                     kwargs={"now": now, "writer": writer, "model": model, "asked": True, "me": me}, name="company-agents-asked", daemon=True).start()
    return {"started": True}


def run(container: Any, *, now: Optional[datetime] = None, writer: Optional[Writer] = None, model: str = "", asked: bool = False,
        me: str = "") -> Dict[str, Any]:
    """Tonight's reports (from the runner's thread). Safe to call again: a finished night, or the wrong hour, does nothing.
    ``asked`` = the owner asked for them by day (see the top); ``me`` = the claim ``run_asked`` already holds."""
    now = now or _now()
    db, key = container.settings.database_path, night_of(now)
    if asked:
        me = me or uuid.uuid4().hex
        if not may_ask(now):
            return {"hours": False}
        if not claim_asked(db, now, me):
            return {"night": key, "making": True}
        try:
            return _run(container, now, key, writer, model, asked=True)
        finally:
            shared_memory.shared().pop("company-asked", key)
    if not platform_settings.get("company.on"):
        return {"off": True}
    if not in_hours(now):
        return {"hours": False}
    if shared_memory.shared().get("company-asked", key):
        return {"night": key, "making": True}  # the next look goes on
    if not _claim(db, key, now):
        return {"night": key, "done": True}
    if shared_memory.shared().get("company-asked", key):
        with closing(_connect(db)) as conn:
            conn.execute("UPDATE company_nights SET state = 'asked' WHERE night = ? AND state = 'running'", (key,))
        return {"night": key, "making": True}
    return _run(container, now, key, writer, model)


def _run(container: Any, now: datetime, key: str, writer: Optional[Writer], model: str, *, asked: bool = False) -> Dict[str, Any]:
    db = container.settings.database_path
    if writer is None:
        writer, model = claude(container)
    model = model or "claude-haiku-5-5"
    night, states = Night(container, now), {}
    week = not asked and _week_missing(db, date.fromisoformat(key))
    todo = missing(db, key) if asked else [r["key"] for r in ROLES]
    for role in ROLES:
        with closing(_connect(db)) as conn:
            old = conn.execute("SELECT state, lines FROM company_reports WHERE night = ? AND role = ?", (key, role["key"])).fetchone()
        if role["key"] not in todo and (old is None or old["state"] == "no_answer"):
            continue
        if old and not (asked and role["key"] in todo):  # written before the restart: the CEO still reads it
            states[role["key"]] = old["state"]
            night.lines += [_TOKEN.sub(lambda m: night.shop(m.group(1)), line) for line in json.loads(old["lines"])]
            continue
        try:
            out = _week(night, key, writer, model) if role["key"] == "social" and week else _report(night, key, role, writer, model)
        except Exception as error:  # noqa: BLE001 - one role never stops the others
            print(f"ASKODOX COMPANY AGENTS: {role['key']} failed {type(error).__name__}", flush=True)
            out = {"state": "no_answer", "lines": [], "mark": "", "cost": 0.0, "made": []}
        if role["key"] == "ceo" and out["state"] == "nothing" and {"no_answer", "over_cap"} & {v for k, v in states.items() if k != "social"}:
            out["state"] = "no_answer"  # he had nothing to read because the others did not come: ask him again with them
        states[role["key"]] = out["state"]
        at = now.astimezone(timezone.utc).isoformat()
        with closing(_connect(db)) as conn:
            conn.execute("BEGIN IMMEDIATE")
            conn.execute("INSERT OR REPLACE INTO company_reports(night, role, state, lines, mark, cost_paise, at) VALUES(?,?,?,?,?,?,?)",
                         (key, role["key"], out["state"], json.dumps(out["lines"], ensure_ascii=False), out["mark"], out["cost"], at))
            for p in out["made"]:
                _keep(conn, night=key, role=role["key"], skey=p["about"], at=at, **p)
            conn.execute("COMMIT")
    with closing(_connect(db)) as conn:
        if asked:  # the night's own run may still come (it finds these rows); until then the reports have their night to stand under
            conn.execute("INSERT OR IGNORE INTO company_nights(night, state, started_at) VALUES(?, 'asked', ?)", (key, _now().isoformat()))
        conn.execute("UPDATE company_nights SET state = CASE WHEN ? = 0 THEN 'done' WHEN state = 'changes' THEN 'asked' ELSE state END, unread = ?"
                     " WHERE night = ?", (int(asked), json.dumps(night.unread, ensure_ascii=False), key))
        spent = conn.execute("SELECT spent_paise FROM company_nights WHERE night = ?", (key,)).fetchone()[0]
    purge(db, now)
    print(f"ASKODOX COMPANY AGENTS: night={key} paise={spent:.1f} " + " ".join(f"{k}={v}" for k, v in states.items()), flush=True)
    return {"night": key, "states": states, "spent_paise": round(spent, 1)}


def _looked_run(container: Any, **how: Any) -> Dict[str, Any]:
    """First what the nightly checks on GitHub found (the tester and the designer read it), then the reports."""
    db = container.settings.database_path
    if how.get("asked") or not _night_done(db, night_of(_now())):
        try:
            app_checks.fetch(db)
        except Exception as error:  # noqa: BLE001 - what is kept stays, with its day
            print(f"ASKODOX APP CHECKS: failed {type(error).__name__}", flush=True)
    return run(container, **how)


def _night_done(db: str, night: str) -> bool:
    """The runner looks many times a night: GitHub is asked once."""
    with closing(_connect(db)) as conn:
        return bool(conn.execute("SELECT 1 FROM company_nights WHERE night = ? AND state IN ('done', 'running')", (night,)).fetchone())


def run_soon(container: Any) -> Dict[str, Any]:
    """From the periodic runner: seven model calls are slow, so the night has its own thread. Every other look costs nothing."""
    from app.api.routes.platform import platform

    platform(container)  # the settings of the Command Center are read through it
    if not platform_settings.get("company.on") or not in_hours(_now()):
        return {"waiting": True}
    threading.Thread(target=_looked_run, args=(container,), name="company-agents", daemon=True).start()
    return {"started": True}


def purge(db: str, now: datetime) -> None:
    cut = (now.astimezone(timezone.utc) - timedelta(days=KEEP_DAYS)).isoformat()
    old = (now.astimezone(timezone.utc) - timedelta(days=AGAIN_DAYS)).isoformat()
    with closing(_connect(db)) as conn:
        conn.execute("UPDATE company_proposals SET state = 'old' WHERE state = 'waiting' AND at < ?", (old,))
        conn.execute("DELETE FROM company_proposals WHERE at < ?", (cut,))
        conn.execute("DELETE FROM company_reports WHERE at < ?", (cut,))
        conn.execute("DELETE FROM company_nights WHERE night < ?", (cut[:10],))


# --------------------------------------------------------------------------------------------- the owner's side --
_NOTES = {"same": "కొత్తగా ఏమీ లేదు, ముందు చెప్పిందే.", "nothing": "ఈ రాత్రి చెప్పాల్సింది ఏమీ లేదు.", "no_answer": "AI జవాబు రాలేదు.",
          "over_cap": "రాత్రి ఖర్చు పరిమితి అయిపోయింది.", "not_yet": "ఇంకా రిపోర్ట్ రాలేదు.", "ok": ""}


def _names(conn: sqlite3.Connection, names: bool) -> Callable[[str], str]:
    shops: Dict[str, str] = {}
    if names:
        try:
            shops = {r[0]: r[1] for r in conn.execute("SELECT id, name FROM pos_businesses")}
        except sqlite3.OperationalError:
            pass
    return lambda text: _TOKEN.sub(lambda m: shops.get(m.group(1)) or "ఒక షాపు", str(text or ""))


def _proposal(row: sqlite3.Row, fill: Callable[[str], str], photo_ok: set) -> Dict[str, Any]:
    out = {k: row[k] for k in ("id", "role", "kind", "view", "state", "changes", "at")}
    out.update({k: fill(row[k]) for k in ("what", "why", "text")}, about=KINDS[row["kind"]])
    if row["day"]:
        photo = row["photo_ref"] if (row["business_id"], row["photo_ref"]) in photo_ok else ""  # taken back = not used any more
        out.update(day=row["day"], time=row["time"], page=row["page"], page_name=PAGES.get(row["page"], row["page"]), picture=row["picture"],
                   picture_from="shop_photo" if photo else "own_drawing", photo_ref=photo)
    return out


def _photo_ok(conn: sqlite3.Connection) -> set:
    return {(r[0], r[1]) for r in conn.execute("SELECT business_id, photo_ref FROM company_photo_ok WHERE withdrawn_at = ''")}


def latest(db: str, *, names: bool = False, now: Optional[datetime] = None) -> Dict[str, Any]:
    now = now or _now()
    today = now.astimezone(IST).date()
    monday = _monday(today)
    recent = (now.astimezone(timezone.utc) - timedelta(days=2)).isoformat()
    waiting_from = (now.astimezone(timezone.utc) - timedelta(days=AGAIN_DAYS)).isoformat()
    with closing(_connect(db)) as conn:
        fill, photos = _names(conn, names), _photo_ok(conn)
        night = conn.execute("SELECT * FROM company_nights WHERE state != 'changes' ORDER BY night DESC LIMIT 1").fetchone()
        spent = conn.execute("SELECT SUM(spent_paise) FROM company_nights WHERE night = ?", (night["night"] if night else "",)).fetchone()[0]
        reports = []
        for role in ROLES:
            last = conn.execute("SELECT * FROM company_reports WHERE role = ? ORDER BY night DESC LIMIT 1", (role["key"],)).fetchone()
            said = conn.execute("SELECT * FROM company_reports WHERE role = ? AND state = 'ok' ORDER BY night DESC LIMIT 1", (role["key"],)).fetchone()
            state = last["state"] if last else "not_yet"
            reports.append({"role": role["key"], "name": role["name"], "state": state, "note": _NOTES[state],
                            "night": said["night"] if said else "", "lines": [fill(x) for x in json.loads(said["lines"])] if said else [],
                            "cost_paise": round(last["cost_paise"], 1) if last else 0})
        rows = conn.execute("SELECT * FROM company_proposals WHERE day = '' AND ((state = 'waiting' AND at >= ?) OR answered_at >= ?)"
                            " ORDER BY state != 'waiting', at DESC LIMIT 40", (waiting_from, recent)).fetchall()
        posts = [_proposal(r, fill, photos) for r in conn.execute(
            "SELECT * FROM company_proposals WHERE kind = 'post' AND day BETWEEN ? AND ? ORDER BY day, time",
            (monday.isoformat(), (monday + timedelta(days=6)).isoformat()))]
        proposals = [_proposal(r, fill, photos) for r in rows]
        agreed = [_proposal(r, fill, photos) for r in conn.execute(
            "SELECT * FROM company_proposals WHERE day = '' AND state = 'yes' AND answered_at >= ? ORDER BY answered_at DESC LIMIT 40",
            ((now.astimezone(timezone.utc) - timedelta(days=AGREED_DAYS)).isoformat(),))]
    return {"on": bool(platform_settings.get("company.on")), "rupees_a_night": platform_settings.get("company.rupees_a_night"),
            "night": night["night"] if night else "", "spent_paise": round(spent or 0, 1), "basis": BASIS,
            "unread": json.loads(night["unread"]) if night else [],
            "roles": [{k: r[k] for k in ("key", "name", "does")} for r in ROLES], "reports": reports, "proposals": proposals, "agreed": agreed,
            "week": {"from": monday.isoformat(), "to": (monday + timedelta(days=6)).isoformat(), "posts": posts},
            "today": [p for p in posts if p["day"] == today.isoformat()]}


def work_list(db: str) -> Dict[str, Any]:
    """What is to be made, the oldest yes first: the agreed proposals of the kinds a developer does, and the chat answers that need a change
    in the app. No shop's name is in it (the reader's key may not see names)."""
    from app.services import answer_checker

    with closing(_connect(db)) as conn:
        fill, photos = _names(conn, False), _photo_ok(conn)
        some = lambda state, order: [dict(_proposal(r, fill, photos), note=r["words"] if state == "done" else "") for r in conn.execute(  # noqa: E731
            f"SELECT * FROM company_proposals WHERE day = '' AND state = ? AND kind IN {WORK} ORDER BY answered_at {order} LIMIT 60", (state,))]
        return {"open": some("yes", "ASC"), "done": some("done", "DESC")[:20], "answers": answer_checker.latest(db)["to_fix"]}


def finish(db: str, proposal_id: str, note: str = "", *, now: Optional[datetime] = None) -> Dict[str, Any]:
    at = (now or _now()).astimezone(timezone.utc).isoformat()
    with closing(_connect(db)) as conn:
        if not conn.execute(f"UPDATE company_proposals SET state = 'done', words = ?, answered_at = ? WHERE id = ? AND state = 'yes' AND kind IN {WORK}",
                            (mask_sensitive(" ".join(str(note or "").split()))[:200], at, proposal_id)).rowcount:
            raise CompanyError(409, "ఇది మీరు అవును అన్న పనుల్లో లేదు.")
    return {"id": proposal_id, "state": "done"}


def _one(db: str, proposal_id: str, names: bool) -> Dict[str, Any]:
    with closing(_connect(db)) as conn:
        row = conn.execute("SELECT * FROM company_proposals WHERE id = ?", (proposal_id,)).fetchone()
        return _proposal(row, _names(conn, names), _photo_ok(conn))


def answer(db: str, proposal_id: str, what: str, *, words: str = "", who: str = "", names: bool = False, writer: Optional[Writer] = None,
           model: str = "claude-haiku-5-5", now: Optional[datetime] = None) -> Dict[str, Any]:
    """yes = marked + the page / ready words he uses himself; no = put away; change = written again once the way he said."""
    now = now or _now()
    at = now.astimezone(timezone.utc).isoformat()
    if what not in ("yes", "change", "no"):
        raise CompanyError(422, "అవును / సరిచెయ్యి / కాదు లో ఒకటి చెప్పండి.")
    with closing(_connect(db)) as conn:
        row = conn.execute("SELECT * FROM company_proposals WHERE id = ?", (proposal_id,)).fetchone()
        if row is None:
            raise CompanyError(404, "ఈ సూచన దొరకలేదు.")
        if what != "change" and row["state"] != what:
            if not conn.execute("UPDATE company_proposals SET state = ?, answered_by = ?, answered_at = ? WHERE id = ? AND state = 'waiting'",
                                (what, who[:80], at, proposal_id)).rowcount:
                raise CompanyError(409, "దీనికి ముందే జవాబు చెప్పారు.")
    if what == "change":
        _change(db, row, words, writer, model, now)
    shown = _one(db, proposal_id, names)
    ready = {"view": "", "text": ""}
    if what == "yes":
        ready = {"view": shown["view"], "text": shown["text"] + (f"\n{LINK}" if row["day"] else "")}
    return {"proposal": shown, "open": ready}


def _change(db: str, row: sqlite3.Row, words: str, writer: Optional[Writer], model: str, now: datetime) -> None:
    said = mask_sensitive(" ".join(str(words or "").split()))[:500]
    if row["state"] != "waiting":
        raise CompanyError(409, "దీనికి ముందే జవాబు చెప్పారు.")
    if not said:
        raise CompanyError(422, "ఏం మార్చాలో ఒక మాటలో చెప్పండి.")
    if row["changes"] >= MAX_CHANGES:
        raise CompanyError(409, "దీన్ని ఇప్పటికే చాలాసార్లు మార్చాం. మాటలు కాపీ చేసుకుని మీరే మార్చుకోండి.")
    if writer is None:
        raise CompanyError(503, "ఇప్పుడు AI జవాబు రాలేదు. ముందు మాటలు అలాగే ఉన్నాయి.")
    ids = sorted(set(_TOKEN.findall(row["facts"] + row["what"] + row["text"])))
    codes = {f"SHOP_{chr(65 + i // 26 - 1) if i >= 26 else ''}{chr(65 + i % 26)}": biz for i, biz in enumerate(ids)}
    back = {biz: code for code, biz in codes.items()}
    plain = {k: _TOKEN.sub(lambda m: back[m.group(1)], row[k]) for k in ("facts", "what", "text")}
    base = f"{plain['facts']} {plain['text']} {said}"  # a number he says himself is his to use
    prompt = _CHANGE.format(rules=_RULES, picture=row["picture"], words=said, **plain)
    text, _cost, asked = _call(db, night_of(now), writer, prompt, MAX_TOKENS["change"], model)
    if not asked:
        raise CompanyError(409, "ఈ రోజు AI ఖర్చు పరిమితి అయిపోయింది. రేపు మార్చుకోవచ్చు.")
    data = _json(text)
    new = _tokens(clean(data.get("text"), numbers(base), 900, facts=base), codes)
    if not new:
        raise CompanyError(503, "సరిగ్గా మార్చలేకపోయాను. ముందు మాటలు అలాగే ఉన్నాయి; ఇంకోలా చెప్పి చూడండి.")
    picture = (clean(data.get("picture"), numbers(row["picture"] + said), 260, facts=base) or row["picture"]) if row["day"] else ""
    with closing(_connect(db)) as conn:
        if not conn.execute("UPDATE company_proposals SET text = ?, picture = ?, words = ?, changes = changes + 1 WHERE id = ? AND"
                            " state = 'waiting' AND changes = ?", (new, picture, said, row["id"], row["changes"])).rowcount:
            raise CompanyError(409, "ఇది ఇప్పుడే ఇంకోచోట మారింది. మళ్ళీ తెరిచి చూడండి.")


# ------------------------------------------------------------------------------------- a shop's photo in our posts --
def photo_yes(db: str, business_id: str, photo_ref: str, user_id: str) -> None:
    """The shop's owner says yes to ONE photo (the caller has checked that this user owns the shop)."""
    with closing(_connect(db)) as conn:
        conn.execute("INSERT INTO company_photo_ok(business_id, photo_ref, user_id, given_at) VALUES(?,?,?,?) ON CONFLICT(business_id, photo_ref)"
                     " DO UPDATE SET user_id = excluded.user_id, given_at = excluded.given_at, withdrawn_at = ''",
                     (business_id, photo_ref[:200], user_id, _now().isoformat()))


def photo_back(db: str, business_id: str, photo_ref: str) -> None:
    with closing(_connect(db)) as conn:
        conn.execute("UPDATE company_photo_ok SET withdrawn_at = ? WHERE business_id = ? AND photo_ref = ? AND withdrawn_at = ''",
                     (_now().isoformat(), business_id, photo_ref[:200]))


def erase_in(conn: sqlite3.Connection, user_id: str) -> None:
    """Delete account: what we wrote about this person's shops, and their photo yeses."""
    try:
        conn.execute("DELETE FROM company_photo_ok WHERE user_id = ?", (user_id,))
        shops = [r[0] for r in conn.execute("SELECT id FROM pos_businesses WHERE owner_user_id = ?", (user_id,))]
        for shop in shops:
            conn.execute("DELETE FROM company_proposals WHERE business_id = ?", (shop,))
            # another card may only name the shop in passing: the token goes, the card stays
            for column in ("what", "why", "text", "facts"):
                conn.execute(f"UPDATE company_proposals SET {column} = REPLACE({column}, ?, 'ఒక షాపు')", ("{shop:" + shop + "}",))
            conn.execute("UPDATE company_reports SET lines = REPLACE(lines, ?, 'ఒక షాపు')", ("{shop:" + shop + "}",))
    except sqlite3.OperationalError:  # the tables are made on the first night
        pass
