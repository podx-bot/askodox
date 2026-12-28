"""Reel Machine / ఆటో రీల్ (owner 2026-12-07): schedule -> the reel gets ready by itself -> the person says yes -> it goes out.

Design: docs/designs/reel-machine/design_draft.md (Elephant draft + fresh Goldfish reviews).

* A plan = which shop (or Me), what kind (``KINDS`` -- data, a floor, never a script), when (daily / weekly / once,
  India time), language, and the person's own wish words ("only biryani", "say our Sunday offer").
* ``plan_from_words`` fills the plan card from what the person said (ONE ``write_text`` call, cleaned in code; no model
  = a word guess). Nothing is saved until the person says yes.
* The periodic job makes the reel ``LEAD_MINUTES`` before its time with the existing ``photo_video`` pipeline (item
  photos, one line each, zoom, ASKODOX mark, app voice) and sends ONE push at the time: yes / no / stop.
* Truth (sales psychology = trust, never pressure): names, prices and offers come ONLY from the shop's own records,
  written by code. The model may only word ONE opening line, which is cleaned of numbers, links and pressure words.
  No "only 2 left", no timer, no invented discount.
* Cost: one AI Credits ``image`` use per reel (free while charging is OFF), released when nothing came out.
* ASKODOX never posts on anyone's outside accounts: on yes the reel goes to ASKODOX Videos (normal staff review) and the
  person's OWN share sheet opens (WhatsApp status / Instagram / YouTube / Facebook).
"""
from __future__ import annotations

import json
import re
import sqlite3
import threading
import uuid
from contextlib import closing
from datetime import date, datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple
from zoneinfo import ZoneInfo
from app.services.how_many import how_many

from app.database.columns import add_column

IST = ZoneInfo("Asia/Kolkata")
LEAD_MINUTES = 20            # made this long before its time, so it is ready at the time
MAX_PLANS = 5                # per person
MAX_PER_DAY = 10             # reels per person per India day
MAX_ITEMS = 5                # items in one reel: opening + 5 + closing = 7 scenes, about 30 s
LATE_SKIP_HOURS = 2          # after a long downtime a reel more than this late is skipped (no catch-up burst)
QUIET_PAUSE = 2              # this many reels in a row with no answer -> the plan pauses and asks once
MAX_MY_PHOTOS = 6
MAX_PHOTO_BYTES = 3 * 1024 * 1024
DRAFT_HOURS = 23             # photo_video keeps its files 24 h (counted from the file); the draft says 23 h
MAKING_STALE_MINUTES = 20    # a 'making' draft older than this = the server restarted mid-way -> failed
MAX_WORDS = 400

KINDS: Dict[str, Dict[str, str]] = {
    "new_items": {"side": "shop", "te": "కొత్తగా వచ్చినవి", "en": "New arrivals", "hi": "नए आइटम"},
    "offers": {"side": "shop", "te": "ఆఫర్లు ఉన్నవి", "en": "Items on offer", "hi": "ऑफर वाले आइटम"},
    "best_sellers": {"side": "shop", "te": "ఎక్కువ అమ్ముడయ్యేవి", "en": "Best sellers", "hi": "सबसे ज़्यादा बिकने वाले आइटम"},
    # Tester 2026-12-11: "వంతుల వారీగా" was not understood -- said plainly now.
    "all_items": {"side": "shop", "te": "మా ఐటమ్స్ అన్నీ (ప్రతిసారి వేరే ఐటమ్స్)", "en": "All our items (different ones each time)",
                  "hi": "हमारे सारे आइटम (हर बार अलग)"},
    "my_photos": {"side": "me", "te": "నా ఫోటోలతో", "en": "From my photos", "hi": "मेरी फोटो"},
}
EVERY = ("daily", "weekly", "once")
DAYS_TE = ("సోమవారం", "మంగళవారం", "బుధవారం", "గురువారం", "శుక్రవారం", "శనివారం", "ఆదివారం")
DAYS_EN = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
DAYS_HI = ("सोमवार", "मंगलवार", "बुधवार", "गुरुवार", "शुक्रवार", "शनिवार", "रविवार")
LANGS = ("te", "en", "hi")

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS reel_plans (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, side TEXT NOT NULL,"
    " business_id TEXT NOT NULL DEFAULT '', kind TEXT NOT NULL, words TEXT NOT NULL DEFAULT '',"
    " schedule TEXT NOT NULL, lang TEXT NOT NULL DEFAULT 'te', voice INTEGER NOT NULL DEFAULT 1,"
    " status TEXT NOT NULL DEFAULT 'on', next_at TEXT, making_at TEXT, shown_ids TEXT NOT NULL DEFAULT '[]',"
    " last_made_at TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_reel_plans_due ON reel_plans(status, next_at)",
    "CREATE INDEX IF NOT EXISTS idx_reel_plans_user ON reel_plans(user_id)",
    "CREATE TABLE IF NOT EXISTS reel_drafts (id TEXT PRIMARY KEY, plan_id TEXT NOT NULL, user_id TEXT NOT NULL,"
    " business_id TEXT NOT NULL DEFAULT '', token TEXT NOT NULL DEFAULT '', caption TEXT NOT NULL DEFAULT '',"
    " item_ids TEXT NOT NULL DEFAULT '[]', status TEXT NOT NULL, reason TEXT NOT NULL DEFAULT '',"
    " credit_ref TEXT NOT NULL DEFAULT '', show_at TEXT NOT NULL, pushed_at TEXT, created_at TEXT NOT NULL,"
    " ready_at TEXT, answered_at TEXT, video_id TEXT NOT NULL DEFAULT '', day TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_reel_drafts_user ON reel_drafts(user_id, created_at)",
    "CREATE INDEX IF NOT EXISTS idx_reel_drafts_push ON reel_drafts(status, pushed_at)",
    "CREATE TABLE IF NOT EXISTS reel_plan_photos (id TEXT PRIMARY KEY, plan_id TEXT NOT NULL, user_id TEXT NOT NULL,"
    " image BLOB NOT NULL, created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_reel_plan_photos ON reel_plan_photos(plan_id)",
    # ONE ON / OFF switch per person for the whole Reel Machine (owner 2026-12-08: "user ki kavali antey on leda off").
    # No row = ON (plans only exist when the person made one). OFF = no reel made, no push, no credit; plans are kept
    # as they are and come back when it is switched ON again.
    "CREATE TABLE IF NOT EXISTS reel_switch (user_id TEXT PRIMARY KEY, is_on INTEGER NOT NULL, updated_at TEXT NOT NULL)",
)

# Added after the first release (ALTER TABLE ADD COLUMN, never a table rebuild).
MIGRATIONS = (
    ("prices", "TEXT NOT NULL DEFAULT '{}'"),   # {item id: [price_paise, ask_price]} as shown in the reel
    ("wish", "TEXT NOT NULL DEFAULT ''"),        # words for THIS reel only ("change it": add / remove items, a line)
)
MAX_REMAKES = 3                 # "change it" remakes of one plan's reel per India day (each is a new reel = one use)

# Words that mean "leave this item out" when said next to an item's name (te / hi / en).
_REMOVE = re.compile(r"తీసే|తీసివే|వద్దు|లేకుండా|తొలగ|remove|without|drop|skip|not\s+the|no\s+more|हटा|नहीं\s*चाहिए|बिना",
                     re.IGNORECASE)

# The opening line the model may word: never numbers, links, phone numbers or pressure.
_PRESSURE = re.compile(
    r"only\s+\d|last\s+chance|hurry|limited\s+(time|stock)|today\s+only|offer\s+ends|few\s+left|"
    r"తొందర|త్వరపడండి|కొన్ని\s*మాత్రమే|చివరి\s*అవకాశం|ఈ\s*రోజు\s*మాత్రమే|जल्दी|आखिरी\s*मौका|सिर्फ\s*आज",
    re.IGNORECASE)
_LINKISH = re.compile(r"https?://\S+|www\.\S+|\S+@\S+|\+?\d[\d\s-]{6,}\d")
_DIGITS = re.compile(r"[0-9०-९౦-౯₹%]")


class ReelError(Exception):
    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _iso(value: Optional[datetime]) -> Optional[str]:
    """UTC, whole seconds, one fixed shape: SQL string compares stay correct."""
    return value.astimezone(timezone.utc).replace(microsecond=0).isoformat() if value else None


def _parse(value: Optional[str]) -> Optional[datetime]:
    if not value:
        return None
    try:
        parsed = datetime.fromisoformat(str(value))
    except ValueError:
        return None
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def _lang(value: Any) -> str:
    value = str(value or "").lower()[:2]
    return value if value in LANGS else "te"


# ---------- when ----------

def clean_schedule(raw: Any, today: Optional[date] = None) -> Dict[str, Any]:
    """{every, time 'HH:MM', day 0-6 (Monday = 0) for weekly, date 'YYYY-MM-DD' for once}. Bad parts get the default."""
    raw = raw if isinstance(raw, dict) else {}
    every = str(raw.get("every") or "weekly").lower()
    if every not in EVERY:
        every = "weekly"
    m = re.match(r"^(\d{1,2}):(\d{2})$", str(raw.get("time") or ""))
    hour, minute = (int(m.group(1)), int(m.group(2))) if m else (9, 0)
    if not (0 <= hour <= 23 and 0 <= minute <= 59):
        hour, minute = 9, 0
    out: Dict[str, Any] = {"every": every, "time": f"{hour:02d}:{minute:02d}"}
    if every == "weekly":
        try:
            day = int(raw.get("day"))
        except (TypeError, ValueError):
            day = 0
        out["day"] = day if 0 <= day <= 6 else 0
    if every == "once":
        try:
            when = date.fromisoformat(str(raw.get("date") or ""))
        except ValueError:
            when = (today or datetime.now(IST).date()) + timedelta(days=1)
        out["date"] = when.isoformat()
    return out


def next_time(schedule: Dict[str, Any], after: datetime) -> Optional[datetime]:
    """The next moment (aware, India time) STRICTLY after ``after`` when the reel should be ready; None = never again."""
    local = after.astimezone(IST)
    hour, minute = (int(x) for x in str(schedule.get("time") or "09:00").split(":"))
    every = schedule.get("every")
    if every == "once":
        try:
            day = date.fromisoformat(str(schedule.get("date")))
        except ValueError:
            return None
        at = datetime(day.year, day.month, day.day, hour, minute, tzinfo=IST)
        return at if at > local else None
    candidate = local.replace(hour=hour, minute=minute, second=0, microsecond=0)
    if every == "weekly":
        candidate += timedelta(days=(int(schedule.get("day") or 0) - candidate.weekday()) % 7)
        if candidate <= local:
            candidate += timedelta(days=7)
        return candidate
    if candidate <= local:
        candidate += timedelta(days=1)
    return candidate


def when_words(schedule: Dict[str, Any], lang: str) -> str:
    time_ = schedule.get("time") or "09:00"
    every = schedule.get("every")
    if lang == "en":
        if every == "daily":
            return f"Every day at {time_}"
        if every == "weekly":
            return f"Every {DAYS_EN[int(schedule.get('day') or 0)]} at {time_}"
        return f"Once, on {schedule.get('date')} at {time_}"
    if lang == "hi":
        if every == "daily":
            return f"हर दिन {time_} बजे"
        if every == "weekly":
            return f"हर {DAYS_HI[int(schedule.get('day') or 0)]} {time_} बजे"
        return f"एक बार, {schedule.get('date')} को {time_} बजे"
    if every == "daily":
        return f"ప్రతి రోజు {time_} కి"
    if every == "weekly":
        return f"ప్రతి {DAYS_TE[int(schedule.get('day') or 0)]} {time_} కి"
    return f"ఒక్కసారి, {schedule.get('date')} న {time_} కి"


# ---------- the plan card from words ----------

# "Make it now" in the person's words (tester 2026-12-11: "ఇప్పుడు చేయలేరా?" became "once, today 09:00" -- a time
# already gone, so no reel ever came).
_NOW_WORDS = re.compile(r"ఇప్పుడు|ఇప్పుడే|వెంటనే|\bippud\w*|\bright\s+now\b|\bnow\b|\bimmediately\b|\babhi\b|"
                        r"\bturant\b|अभी|तुरंत", re.IGNORECASE)
NOW_LEAD_MINUTES = {"shop": 10, "me": 60}  # the 'once' time a now-plan keeps (the reel itself starts at the yes)


def wants_now(text: Any) -> bool:
    """The person asked for a reel right away."""
    return bool(_NOW_WORDS.search(str(text or "")))


_REPEAT_WORDS = re.compile(r"\b(daily|every|weekly|monday|tuesday|wednesday|thursday|friday|saturday|sunday|roju|"
                           r"prathi)\b|ప్రతి|రోజూ|వారం|సోమవారం|మంగళవారం|బుధవారం|గురువారం|శుక్రవారం|శనివారం|"
                           r"ఆదివారం|हर|रोज|हफ्त|सप्ताह|सोमवार|मंगलवार|बुधवार|गुरुवार|शुक्रवार|शनिवार|रविवार",
                           re.IGNORECASE)


def _repeat_said(text: Any) -> bool:
    """The person named a repeat (every day / every Monday ...), not only 'now'."""
    return bool(_REPEAT_WORDS.search(str(text or "")))


def now_schedule(side: str, now: datetime) -> Dict[str, Any]:
    """A one-time plan a few minutes from now (same India day). The yes makes the reel at once; the plan never makes a
    second one that day (one reel per plan per day)."""
    local = now.astimezone(IST)
    at = local + timedelta(minutes=NOW_LEAD_MINUTES.get(side, 10))
    if at.date() != local.date():
        at = local.replace(hour=23, minute=59, second=0, microsecond=0)
    return {"every": "once", "date": local.date().isoformat(), "time": at.strftime("%H:%M")}

_DAY_WORDS = (
    (("monday", "mon ", "సోమ", "सोम"), 0), (("tuesday", "tue ", "మంగళ", "मंगल"), 1),
    (("wednesday", "wed ", "బుధ", "बुध"), 2), (("thursday", "thu ", "గురు", "गुरु"), 3),
    (("friday", "fri ", "శుక్ర", "शुक्र"), 4), (("saturday", "sat ", "శని", "शनि"), 5),
    (("sunday", "sun ", "ఆది", "रवि", "इतवार"), 6),
)


def guess_plan(text: str, side: str) -> Dict[str, Any]:
    """The word guess used when no model answered. Only a starting point: the person corrects it by saying it again."""
    words = f" {str(text or '').lower()} "
    kind = "my_photos" if side == "me" else "new_items"
    if side != "me":
        if re.search(r"offer|ఆఫర్|తగ్గింపు|discount|ऑफर|छूट", words):
            kind = "offers"
        elif re.search(r"best|ఎక్కువ\s*అమ్ము|బాగా\s*అమ్ము|top|सबसे\s*ज़्यादा", words):
            kind = "best_sellers"
        elif re.search(r"అన్నీ|all\s+items|every\s+item|सारे", words):
            kind = "all_items"
    every = "weekly"
    if re.search(r"daily|every\s*day|ప్రతి\s*రోజు|రోజూ|రోజు\s|हर\s*दिन|रोज़|रोज", words):
        every = "daily"
    elif re.search(r"once|one\s*time|ఒక్కసారి|ఒకసారి|एक\s*बार|tomorrow|రేపు|कल", words):
        every = "once"
    day = 0
    for keys, number in _DAY_WORDS:
        if any(k in words for k in keys):
            day = number
            break
    hour, minute = 9, 0
    m = re.search(r"(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|గం|కి|ki|బజే|बजे)?", words)
    if m:
        hour = int(m.group(1)) % 24
        minute = int(m.group(2) or 0) % 60
        evening = bool(re.search(r"pm|సాయంత్రం|రాత్రి|evening|night|शाम|रात", words))
        if (evening or (m.group(3) is None and 1 <= hour <= 6)) and hour < 12:
            hour += 12
    lang = "hi" if re.search(r"[ऀ-ॿ]|hindi|హిందీ", words) and not re.search(r"[ఀ-౿]", text or "") \
        else ("en" if re.search(r"\benglish\b|ఇంగ్లీష్", words) else "te")
    schedule = {"every": every, "time": f"{hour:02d}:{minute:02d}", "day": day}
    if every == "once":
        schedule["date"] = (datetime.now(IST).date() + timedelta(days=1)).isoformat()
    return {"kind": kind, "schedule": schedule, "lang": lang, "wish": ""}


_PLAN_PROMPT = """A person wants ASKODOX to make short vertical reels for them on a schedule. Read their words and
fill the plan. Words: "{words}"
Side: {side} ({side_note}). Today in India: {today} ({weekday}).
Answer ONLY JSON: {{"kind": one of {kinds}, "every": "daily"|"weekly"|"once", "time": "HH:MM" 24-hour India time,
"day": 0-6 (Monday=0, weekly only), "date": "YYYY-MM-DD" (once only), "lang": "te"|"en"|"hi",
"wish": "the person's own extra wish in their words, short, or empty",
"now": true only when they want a reel made right away}}
Rules: pick the kind that fits the words; nothing said about time -> weekly Monday 09:00; "morning" alone = 09:00,
"evening" = 18:00, "night" = 20:00; the language = the language they spoke unless they asked another; never invent a
wish."""


def _json(raw: Any) -> Optional[Dict[str, Any]]:
    text = str(raw or "")
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        data = json.loads(text[start:end + 1])
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def plan_from_words(writer: Optional[Callable[..., str]], text: str, side: str, lang: str = "te",
                    now: Optional[datetime] = None) -> Dict[str, Any]:
    """The plan card filled from the person's words (nothing saved). ``source`` = model | words."""
    side = "me" if side == "me" else "shop"
    now = now or _utc_now()
    data, source = None, "words"
    if writer is not None and str(text or "").strip():
        kinds = [k for k, v in KINDS.items() if v["side"] == side]
        local = now.astimezone(IST)
        prompt = _PLAN_PROMPT.format(
            words=str(text)[:MAX_WORDS].replace('"', "'"), side=side,
            side_note="a shop: reels of the shop's own items" if side == "shop" else "a person: reels of their own photos",
            today=local.date().isoformat(), weekday=DAYS_EN[local.weekday()], kinds=json.dumps(kinds))
        try:
            data = _json(writer(prompt))
        except Exception:
            data = None
        if data:
            source = "model"
    guess = guess_plan(text, side)
    data = data or guess
    kind = str(data.get("kind") or guess["kind"])
    if kind not in KINDS or KINDS[kind]["side"] != side:
        kind = guess["kind"]
    schedule = clean_schedule({k: data.get(k) for k in ("every", "time", "day", "date")} if source == "model"
                              else data.get("schedule"), now.astimezone(IST).date())
    wish = re.sub(r"\s+", " ", _LINKISH.sub("", str(data.get("wish") or ""))).strip()[:160]
    # "Now": said so, or a one-time reel whose time has already gone today (it would never be made).
    right_now = wants_now(text) or (source == "model" and data.get("now") is True) or (
        schedule["every"] == "once" and next_time(schedule, now) is None)
    if right_now:
        if schedule["every"] == "once" or not _repeat_said(text):
            schedule = now_schedule(side, now)  # only "now" was said: one reel now, no repeat made up
        if wants_now(wish):
            wish = ""  # "can't you make it now?" is the timing, not a wish for the reel
    out_lang = _lang(data.get("lang") or lang)
    return {"kind": kind, "side": side, "schedule": schedule, "lang": out_lang, "wish": wish,
            "words": str(text or "").strip()[:MAX_WORDS], "source": source, "now": right_now,
            "card": card_lines(kind, schedule, out_lang, wish, now=right_now, side=side)}


def card_lines(kind: str, schedule: Dict[str, Any], lang: str, wish: str = "", shop: str = "", *, now: bool = False,
               side: str = "shop") -> Dict[str, str]:
    """What the plan card says (the person only says yes / no / stop)."""
    label = KINDS.get(kind, KINDS["new_items"]).get(lang) or KINDS.get(kind, KINDS["new_items"])["en"]
    when = when_words(schedule, lang)
    if now:
        later = "" if schedule.get("every") == "once" else f" · {when}"
        if side == "me":
            when = {"en": "Now: add your photos, then tap 'Make one now'", "hi": "अभी: फोटो डालें, फिर 'अभी बनाओ' दबाएँ"}.get(
                lang, "ఇప్పుడే: మీ ఫోటోలు పెట్టి 'ఇప్పుడే చేసి చూపించు' నొక్కండి") + later
        else:
            when = {"en": "Right now: you can watch it here in 2-3 minutes",
                    "hi": "अभी: 2-3 मिनट में यहीं देख सकते हैं"}.get(lang, "ఇప్పుడే: 2-3 నిమిషాల్లో ఇక్కడే చూడొచ్చు") + later
        how = {"en": "You see it first; it goes out only after your yes.",
               "hi": "पहले आप देखेंगे; आपकी हाँ के बाद ही बाहर जाएगी।"}.get(
            lang, "ముందు మీరు చూస్తారు; మీరు అవును అంటేనే బయటికి వెళ్తుంది.")
        what = (f"A short reel of {label.lower()}" + (f" of {shop}" if shop else "")) if lang == "en" else (
            f"{label} की छोटी रील" + (f" ({shop})" if shop else "")) if lang == "hi" else (
            f"{label} తో చిన్న రీల్" + (f" ({shop})" if shop else ""))
        return {"what": what, "when": when, "how": how, "wish": wish}
    if lang == "en":
        what = f"A short reel of {label.lower()}" + (f" of {shop}" if shop else "")
        how = "Ready by itself at that time. You see it first; it goes out only after your yes."
    elif lang == "hi":
        what = f"{label} की छोटी रील" + (f" ({shop})" if shop else "")
        how = "उस समय अपने आप तैयार। पहले आप देखेंगे; आपकी हाँ के बाद ही बाहर जाएगी।"
    else:
        what = f"{label} తో చిన్న రీల్" + (f" ({shop})" if shop else "")
        how = "ఆ టైమ్‌కి దానంతట అదే రెడీ అవుతుంది. ముందు మీరు చూస్తారు; మీరు అవును అంటేనే బయటికి వెళ్తుంది."
    return {"what": what, "when": when, "how": how, "wish": wish}


# ---------- money / item words (code only, never the model) ----------

def rupees(paise: int) -> str:
    rupees_ = int(paise) // 100
    paisa = int(paise) % 100
    digits = str(rupees_)
    if len(digits) > 3:
        head, tail = digits[:-3], digits[-3:]
        head = re.sub(r"(\d)(?=(\d\d)+$)", r"\1,", head)
        digits = f"{head},{tail}"
    return f"₹{digits}" + (f".{paisa:02d}" if paisa else "")


def offer_words(offer: Any, lang: str) -> str:
    if not isinstance(offer, dict):
        return ""
    if offer.get("kind") == "bxgy":
        buy, free = int(offer.get("buy") or 0), int(offer.get("free") or 0)
        if buy <= 0 or free <= 0:
            return ""
        return {"en": f"buy {buy} get {free} free", "hi": f"{buy} खरीदें {free} मुफ्त"}.get(
            lang, f"{buy} కొంటే {free} ఉచితం")
    if offer.get("kind") == "percent":
        bp = int(offer.get("bp") or 0)
        if bp <= 0:
            return ""
        pct = f"{bp // 100}" if bp % 100 == 0 else f"{bp / 100:.1f}"
        return {"en": f"{pct}% off", "hi": f"{pct}% छूट"}.get(lang, f"{pct}% తగ్గింపు")
    return ""


def item_line(item: Dict[str, Any], lang: str) -> str:
    """'<name> — ₹<price> · <offer>' from the record. ask_price -> 'ask the price'."""
    name = re.sub(r"\s+", " ", str(item.get("name") or "")).strip()[:70]
    if item.get("ask_price"):
        price = {"en": "ask the price", "hi": "दाम पूछें"}.get(lang, "ధర అడగండి")
    else:
        price = rupees(int(item.get("price_paise") or 0)) if int(item.get("price_paise") or 0) > 0 else ""
    if price and item.get("plus_tax") and not item.get("ask_price"):
        price += " + GST"
    parts = [p for p in (name, price) if p]
    line = " — ".join(parts)
    deal = offer_words(item.get("offer"), lang)
    return (f"{line} · {deal}" if deal else line)[:150]


def opening_fixed(kind: str, shop: str, area: str, lang: str) -> str:
    where = f", {area}" if area else ""
    lines = {
        "te": {"new_items": f"{shop}{where} — కొత్తగా వచ్చినవి చూడండి", "offers": f"{shop}{where} — ఆఫర్లు ఉన్నవి",
               "best_sellers": f"{shop}{where} — మా దగ్గర ఎక్కువ మంది కొనేవి",
               "all_items": f"{shop}{where} — మా దగ్గర ఉన్నవి"},
        "en": {"new_items": f"{shop}{where} — see what's new", "offers": f"{shop}{where} — items on offer",
               "best_sellers": f"{shop}{where} — what most people buy here",
               "all_items": f"{shop}{where} — from our shop"},
        "hi": {"new_items": f"{shop}{where} — नया क्या आया देखिए", "offers": f"{shop}{where} — ऑफर वाले आइटम",
               "best_sellers": f"{shop}{where} — यहाँ सबसे ज़्यादा लिए जाने वाले",
               "all_items": f"{shop}{where} — हमारी दुकान से"},
    }
    return lines.get(lang, lines["te"]).get(kind, lines.get(lang, lines["te"])["all_items"])[:150]


def closing_line(shop: str, lang: str) -> str:
    """How to order -- works for a viewer WITHOUT the app too (reply to the status), never a phone number in the video."""
    return {"en": f"To order: reply to this status, or ask for '{shop}' on ASKODOX",
            "hi": f"ऑर्डर: इस स्टेटस पर रिप्लाई करें, या ASKODOX पर '{shop}' पूछें"}.get(
        lang, f"ఆర్డర్: ఈ స్టేటస్‌కి రిప్లై ఇవ్వండి, లేదా ASKODOX లో '{shop}' అని అడగండి")[:150]


def named_to_remove(words: str, name: str) -> bool:
    """True when the person's words ask to leave this item out: a removal word in the same clause as its name."""
    words, name = f"{words or ''}".lower(), f"{name or ''}".lower().strip()
    if not words or len(name) < 3 or name not in words:
        return False
    for part in re.split(r"[,.;!?\n]|\band\b|\bbut\b|కానీ|మరియు|और|लेकिन", words):
        if name in part and _REMOVE.search(part):
            return True
    return False


def clean_hook(raw: Any) -> str:
    """The ONE line the model may word: no digits / ₹ / % (prices come from code), no links, no pressure."""
    line = re.sub(r"\s+", " ", _LINKISH.sub("", str(raw or ""))).strip().strip('"\'')
    if not line or _DIGITS.search(line) or _PRESSURE.search(line):
        return ""
    return line[:110]


_HOOK_PROMPT = """Write ONE short friendly opening line (max 12 words) for a shop's reel, in {language}.
Shop: {shop} ({kind_label}). Area: {area}. The owner's wish: "{wish}". Items: {items}.
Rules: no numbers, no prices, no %, no phone numbers, no links, no "hurry / last chance / only today / few left",
no claims not in the item names. Say who the shop is and why a new customer should look. Answer with the line only."""


def write_hook(writer: Optional[Callable[..., str]], shop: str, kind: str, area: str, wish: str, names: List[str],
               lang: str) -> str:
    if writer is None:
        return ""
    language = {"te": "Telugu", "hi": "Hindi"}.get(lang, "English")
    prompt = _HOOK_PROMPT.format(language=language, shop=shop, kind_label=KINDS.get(kind, {}).get("en", ""),
                                 area=area or "-", wish=(wish or "-").replace('"', "'"),
                                 items=", ".join(names[:MAX_ITEMS]) or "-")
    try:
        return clean_hook(writer(prompt))
    except Exception:
        return ""


# ---------- the store ----------

def erase_in(conn: sqlite3.Connection, user: str) -> int:
    """Account deletion (in the caller's transaction): plans, reels, the photos given for them and the switch. Before
    2026-12-28 nobody asked this, so a deleted person's plan went on making reels from their photos."""
    there = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'reel_%'")}
    gone = 0
    for table in ("reel_plans", "reel_drafts", "reel_plan_photos", "reel_switch"):
        if table in there:
            count = conn.execute(f"DELETE FROM {table} WHERE user_id = ?", (user,)).rowcount
            gone += count if table == "reel_plans" else 0
    return gone


class ReelMachine:
    def __init__(self, database_path: str, *, write_text: Optional[Callable[..., str]] = None,
                 clock: Callable[[], datetime] = _utc_now) -> None:
        self.database_path = database_path
        self.write_text = write_text
        self.clock = clock
        self._lock = threading.Lock()
        with closing(self._connect()) as conn, conn:
            for sql in SCHEMA:
                conn.execute(sql)
            have = {r[1] for r in conn.execute("PRAGMA table_info(reel_drafts)")}
            for column, ddl in MIGRATIONS:
                if column not in have:
                    add_column(conn, f"ALTER TABLE reel_drafts ADD COLUMN {column} {ddl}")

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.database_path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    # ----- shops -----

    @staticmethod
    def _owned_shop(conn: sqlite3.Connection, business_id: str, user: str) -> sqlite3.Row:
        try:
            row = conn.execute("SELECT id, owner_user_id, name, address FROM pos_businesses WHERE id = ?",
                               (business_id,)).fetchone()
        except sqlite3.OperationalError:
            row = None
        if row is None:
            raise ReelError(404, "shop_not_found", "Shop not found.")
        if row["owner_user_id"] != user:
            raise ReelError(403, "not_owner", "Only the shop owner can make reels for this shop.")
        return row

    def owned_shops(self, user: str) -> List[Dict[str, Any]]:
        with closing(self._connect()) as conn:
            try:
                rows = conn.execute("SELECT id, name FROM pos_businesses WHERE owner_user_id = ? ORDER BY created_at",
                                    (user,)).fetchall()
            except sqlite3.OperationalError:
                rows = []
        return [{"id": r["id"], "name": r["name"]} for r in rows]

    # ----- plans -----

    def _plan_view(self, row: sqlite3.Row, shop_name: str = "") -> Dict[str, Any]:
        schedule = json.loads(row["schedule"] or "{}")
        return {"id": row["id"], "side": row["side"], "business_id": row["business_id"], "shop": shop_name,
                "kind": row["kind"], "words": row["words"], "schedule": schedule, "lang": row["lang"],
                "voice": bool(row["voice"]), "status": row["status"], "next_at": row["next_at"],
                "card": card_lines(row["kind"], schedule, row["lang"], "", shop_name)}

    def save_plan(self, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        side = "me" if data.get("side") == "me" else "shop"
        kind = str(data.get("kind") or "")
        if kind not in KINDS or KINDS[kind]["side"] != side:
            raise ReelError(400, "kind", "Unknown reel kind.")
        now = self.clock()
        schedule = clean_schedule(data.get("schedule"), now.astimezone(IST).date())
        first = next_time(schedule, now)
        if first is None:
            raise ReelError(400, "time_passed", "That time has already passed. Say another time.")
        words = str(data.get("words") or "").strip()[:MAX_WORDS]
        lang = _lang(data.get("lang"))
        plan_id = str(data.get("id") or "")
        with closing(self._connect()) as conn, conn:
            business_id, shop_name = "", ""
            if side == "shop":
                shop = self._owned_shop(conn, str(data.get("business_id") or ""), user)
                business_id, shop_name = shop["id"], shop["name"]
            if plan_id:
                row = conn.execute("SELECT id FROM reel_plans WHERE id = ? AND user_id = ?", (plan_id, user)).fetchone()
                if row is None:
                    raise ReelError(404, "plan_not_found", "Plan not found.")
                conn.execute("UPDATE reel_plans SET side=?, business_id=?, kind=?, words=?, schedule=?, lang=?,"
                             " voice=?, status='on', next_at=?, updated_at=? WHERE id=?",
                             (side, business_id, kind, words, json.dumps(schedule), lang,
                              1 if data.get("voice", True) else 0, _iso(first), _iso(now), plan_id))
            else:
                count = conn.execute("SELECT COUNT(*) FROM reel_plans WHERE user_id = ? AND status != 'stopped'",
                                     (user,)).fetchone()[0]
                if count >= MAX_PLANS:
                    raise ReelError(409, "too_many_plans", f"Up to {MAX_PLANS} reel plans. Stop one first.")
                plan_id = f"rplan_{uuid.uuid4().hex[:20]}"
                conn.execute("INSERT INTO reel_plans (id, user_id, side, business_id, kind, words, schedule, lang,"
                             " voice, status, next_at, created_at, updated_at) VALUES (?,?,?,?,?,?,?,?,?,'on',?,?,?)",
                             (plan_id, user, side, business_id, kind, words, json.dumps(schedule), lang,
                              1 if data.get("voice", True) else 0, _iso(first), _iso(now), _iso(now)))
            # Saving a plan IS the person's yes: the machine is switched ON with it.
            conn.execute("INSERT INTO reel_switch (user_id, is_on, updated_at) VALUES (?,1,?) ON CONFLICT(user_id)"
                         " DO UPDATE SET is_on=1, updated_at=excluded.updated_at", (user, _iso(now)))
            row = conn.execute("SELECT * FROM reel_plans WHERE id = ?", (plan_id,)).fetchone()
            return self._plan_view(row, shop_name)

    def set_status(self, user: str, plan_id: str, status: str) -> Dict[str, Any]:
        if status not in ("on", "paused", "stopped"):
            raise ReelError(400, "status", "Status is on, paused or stopped.")
        now = self.clock()
        with closing(self._connect()) as conn, conn:
            row = conn.execute("SELECT * FROM reel_plans WHERE id = ? AND user_id = ?", (plan_id, user)).fetchone()
            if row is None:
                raise ReelError(404, "plan_not_found", "Plan not found.")
            next_at = row["next_at"]
            if status == "on":
                upcoming = next_time(json.loads(row["schedule"] or "{}"), now)
                if upcoming is None:
                    raise ReelError(400, "time_passed", "That one-time reel's time has passed. Say a new time.")
                next_at = _iso(upcoming)
            conn.execute("UPDATE reel_plans SET status=?, next_at=?, updated_at=? WHERE id=?",
                         (status, next_at, _iso(now), plan_id))
            if status == "stopped":  # a stopped plan keeps no photos (data notice)
                conn.execute("DELETE FROM reel_plan_photos WHERE plan_id = ?", (plan_id,))
            row = conn.execute("SELECT * FROM reel_plans WHERE id = ?", (plan_id,)).fetchone()
            return self._plan_view(row)

    def delete_plan(self, user: str, plan_id: str) -> bool:
        with closing(self._connect()) as conn, conn:
            gone = conn.execute("DELETE FROM reel_plans WHERE id = ? AND user_id = ?", (plan_id, user)).rowcount
            if gone:
                conn.execute("DELETE FROM reel_plan_photos WHERE plan_id = ?", (plan_id,))
            return bool(gone)

    def add_photo(self, user: str, plan_id: str, data: bytes) -> Dict[str, Any]:
        if not data or len(data) > MAX_PHOTO_BYTES:
            raise ReelError(400, "photo", "Send a photo up to 3 MB.")
        try:
            import io

            from PIL import Image, ImageOps

            image = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
            image.thumbnail((1600, 1600))
            out = io.BytesIO()
            image.save(out, format="JPEG", quality=85)
            jpeg = out.getvalue()
        except Exception:
            raise ReelError(400, "photo", "That is not a photo.") from None
        with closing(self._connect()) as conn, conn:
            row = conn.execute("SELECT side FROM reel_plans WHERE id = ? AND user_id = ?", (plan_id, user)).fetchone()
            if row is None:
                raise ReelError(404, "plan_not_found", "Plan not found.")
            count = conn.execute("SELECT COUNT(*) FROM reel_plan_photos WHERE plan_id = ?", (plan_id,)).fetchone()[0]
            if count >= MAX_MY_PHOTOS:
                raise ReelError(409, "too_many_photos", f"Up to {MAX_MY_PHOTOS} photos. Remove one first.")
            photo_id = f"rphoto_{uuid.uuid4().hex[:16]}"
            conn.execute("INSERT INTO reel_plan_photos (id, plan_id, user_id, image, created_at) VALUES (?,?,?,?,?)",
                         (photo_id, plan_id, user, sqlite3.Binary(jpeg), _iso(self.clock())))
            return {"id": photo_id, "count": count + 1}

    def remove_photo(self, user: str, plan_id: str, photo_id: str) -> bool:
        with closing(self._connect()) as conn, conn:
            return bool(conn.execute("DELETE FROM reel_plan_photos WHERE id = ? AND plan_id = ? AND user_id = ?",
                                     (photo_id, plan_id, user)).rowcount)

    # ----- the ON / OFF switch -----

    def is_on(self, user: str) -> bool:
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT is_on FROM reel_switch WHERE user_id = ?", (user,)).fetchone()
        return True if row is None else bool(row["is_on"])

    def set_on(self, user: str, on: bool) -> Dict[str, Any]:
        """OFF stops everything for this person at once (reels being made finish, but are never pushed); ON brings
        the plans back from their NEXT time -- a missed time is never made late."""
        now = self.clock()
        with closing(self._connect()) as conn, conn:
            conn.execute("INSERT INTO reel_switch (user_id, is_on, updated_at) VALUES (?,?,?) ON CONFLICT(user_id)"
                         " DO UPDATE SET is_on=excluded.is_on, updated_at=excluded.updated_at",
                         (user, 1 if on else 0, _iso(now)))
            if on:
                for row in conn.execute("SELECT id, schedule FROM reel_plans WHERE user_id = ? AND status = 'on'",
                                        (user,)).fetchall():
                    upcoming = next_time(json.loads(row["schedule"] or "{}"), now)
                    conn.execute("UPDATE reel_plans SET next_at=?, status=?, updated_at=? WHERE id=?",
                                 (_iso(upcoming), "on" if upcoming else "done", _iso(now), row["id"]))
        return {"on": bool(on)}

    def overview(self, user: str) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            plans = conn.execute("SELECT * FROM reel_plans WHERE user_id = ? AND status != 'stopped'"
                                 " ORDER BY created_at", (user,)).fetchall()
            names = {s["id"]: s["name"] for s in self.owned_shops(user)}
            photo_counts = {r[0]: r[1] for r in conn.execute(
                "SELECT plan_id, COUNT(*) FROM reel_plan_photos WHERE user_id = ? GROUP BY plan_id", (user,))}
            drafts = conn.execute("SELECT * FROM reel_drafts WHERE user_id = ? ORDER BY created_at DESC LIMIT 10",
                                  (user,)).fetchall()
        views = []
        for row in plans:
            view = self._plan_view(row, names.get(row["business_id"], ""))
            view["photos"] = photo_counts.get(row["id"], 0)
            views.append(view)
        return {"on": self.is_on(user), "kinds": [{"key": k, **v} for k, v in KINDS.items()], "plans": views,
                "drafts": [self._draft_view(d) for d in drafts],
                "shops": [{"id": k, "name": v} for k, v in names.items()], "max_plans": MAX_PLANS}

    # ----- drafts -----

    def _draft_view(self, row: sqlite3.Row) -> Dict[str, Any]:
        status = row["status"]
        if status == "ready" and (_parse(row["ready_at"]) or self.clock()) < self.clock() - timedelta(hours=DRAFT_HOURS):
            status = "expired"
        return {"id": row["id"], "plan_id": row["plan_id"], "business_id": row["business_id"], "status": status,
                "reason": row["reason"], "caption": row["caption"],
                "video_path": f"/api/in-app/photo-video/{row['token']}/video" if row["token"] and status == "ready"
                else "", "show_at": row["show_at"], "created_at": row["created_at"], "video_id": row["video_id"],
                "wish": row["wish"] if "wish" in row.keys() else ""}

    def draft(self, user: str, draft_id: str) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM reel_drafts WHERE id = ? AND user_id = ?", (draft_id, user)).fetchone()
        if row is None:
            raise ReelError(404, "draft_not_found", "Reel not found.")
        return self._draft_view(row)

    def answer(self, user: str, draft_id: str, choice: str) -> Dict[str, Any]:
        """yes = mark it going out (the route publishes it); no = drop this one; stop = drop + stop the plan."""
        if choice not in ("yes", "no", "stop"):
            raise ReelError(400, "choice", "Say yes, no or stop.")
        now = self.clock()
        with closing(self._connect()) as conn, conn:
            row = conn.execute("SELECT * FROM reel_drafts WHERE id = ? AND user_id = ?", (draft_id, user)).fetchone()
            if row is None:
                raise ReelError(404, "draft_not_found", "Reel not found.")
            view = self._draft_view(row)
            if choice == "yes":
                if view["status"] == "expired":
                    raise ReelError(410, "expired", "This reel is older than a day. The next one comes at its time.")
                if view["status"] != "ready":
                    raise ReelError(409, "not_ready", "This reel is not ready.")
                changed = self._changed_items(conn, row)
                if changed:
                    raise ReelError(409, "price_changed", "Since this reel was made: " + ", ".join(changed[:5]) +
                                    ". Say 'make again' for a reel with today's prices.")
            if choice in ("no", "stop") and view["status"] in ("ready", "expired", "empty", "failed", "no_credits"):
                conn.execute("UPDATE reel_drafts SET status='no', answered_at=? WHERE id=?", (_iso(now), draft_id))
            if choice == "stop":
                conn.execute("UPDATE reel_plans SET status='stopped', updated_at=? WHERE id=? AND user_id=?",
                             (_iso(now), row["plan_id"], user))
            if choice == "yes":
                conn.execute("UPDATE reel_drafts SET status='yes', answered_at=? WHERE id=?", (_iso(now), draft_id))
            row = conn.execute("SELECT * FROM reel_drafts WHERE id = ?", (draft_id,)).fetchone()
        out = self._draft_view(row)
        out["token"] = row["token"]
        return out

    def set_video_id(self, draft_id: str, video_id: str) -> None:
        with closing(self._connect()) as conn, conn:
            conn.execute("UPDATE reel_drafts SET video_id=? WHERE id=?", (video_id, draft_id))

    def _changed_items(self, conn: sqlite3.Connection, draft: sqlite3.Row) -> List[str]:
        """Items of a shop reel whose price / ask-price changed, or that went off sale / sold out today, since the reel
        was made. A reel must never go out with a price the shop no longer asks (rule: prices from records only)."""
        try:
            shown = json.loads(draft["prices"] or "{}") if "prices" in draft.keys() else {}
        except ValueError:
            shown = {}
        if not shown or not draft["business_id"]:
            return []
        today = self.clock().astimezone(IST).date().isoformat()
        out = []
        for item_id, (price, ask) in shown.items():
            try:
                now = conn.execute("SELECT name, price_paise, ask_price, active, sold_out_on, COALESCE(buy_only, 0)"
                                   " AS buy_only FROM pos_products WHERE id = ? AND business_id = ?",
                                   (item_id, draft["business_id"])).fetchone()
            except sqlite3.OperationalError:
                return []
            if now is None:
                out.append("an item was removed")
            elif not now["active"] or now["buy_only"] or (now["sold_out_on"] or "") == today:
                out.append(f"{now['name']} is not on sale today")
            elif bool(now["ask_price"]) != bool(ask) or (not ask and int(now["price_paise"] or 0) != int(price)):
                out.append(f"{now['name']} price is now {rupees(int(now['price_paise'] or 0))}"
                           if not now["ask_price"] else f"{now['name']} is now 'ask the price'")
        return out

    def remake(self, user: str, draft_id: str, words: str) -> Dict[str, Any]:
        """'Change it': a new reel of the same plan with these words for THIS reel only (add / leave out items, a
        line). The old reel is set aside. Counts toward the day's reels; at most MAX_REMAKES a plan a day."""
        words = re.sub(r"\s+", " ", f"{words or ''}").strip()[:MAX_WORDS]
        now = self.clock()
        day = now.astimezone(IST).date().isoformat()
        with self._lock, closing(self._connect()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            old = conn.execute("SELECT * FROM reel_drafts WHERE id = ? AND user_id = ?", (draft_id, user)).fetchone()
            if old is None:
                raise ReelError(404, "draft_not_found", "Reel not found.")
            if old["status"] == "making":
                raise ReelError(409, "making", "This reel is still being made. It comes in a few minutes.")
            if old["status"] == "yes":
                raise ReelError(409, "already_out", "This reel already went out. The next one can be changed.")
            plan_id = old["plan_id"]
            if conn.execute("SELECT 1 FROM reel_plans WHERE id = ? AND user_id = ?", (plan_id, user)).fetchone() is None:
                raise ReelError(404, "plan_not_found", "Plan not found.")
            if conn.execute("SELECT 1 FROM reel_drafts WHERE plan_id = ? AND status = 'making'", (plan_id,)).fetchone():
                raise ReelError(409, "making", "A reel of this plan is being made. It comes in a few minutes.")
            if conn.execute("SELECT COUNT(*) FROM reel_drafts WHERE user_id = ? AND day = ?",
                            (user, day)).fetchone()[0] >= MAX_PER_DAY:
                raise ReelError(429, "daily_cap", f"Up to {MAX_PER_DAY} reels a day. More tomorrow.")
            if conn.execute("SELECT COUNT(*) FROM reel_drafts WHERE plan_id = ? AND day = ? AND wish != ''",
                            (plan_id, day)).fetchone()[0] >= MAX_REMAKES:
                raise ReelError(429, "remake_cap", f"Up to {MAX_REMAKES} changes a day for one plan. More tomorrow.")
            if old["status"] in ("ready", "empty", "failed", "no_credits"):
                conn.execute("UPDATE reel_drafts SET status='no', answered_at=? WHERE id=?", (_iso(now), draft_id))
            new_id = f"rdraft_{uuid.uuid4().hex[:20]}"
            conn.execute("INSERT INTO reel_drafts (id, plan_id, user_id, business_id, status, show_at, created_at, day,"
                         " wish) VALUES (?,?,?,?,'making',?,?,?,?)",
                         (new_id, plan_id, user, old["business_id"], _iso(now), _iso(now), day,
                          words or "same, with today's prices"))
        return {"draft_id": new_id, "plan_id": plan_id, "user": user}

    def forget(self, user: str) -> int:
        with closing(self._connect()) as conn, conn:
            return erase_in(conn, user)

    # ----- picking what goes in -----

    def _shop_items(self, conn: sqlite3.Connection, plan: sqlite3.Row, now: datetime,
                    wish_words: str = "") -> List[Dict[str, Any]]:
        biz = plan["business_id"]
        try:
            rows = conn.execute(
                "SELECT p.id, p.name, p.price_paise, p.offer, p.ask_price, p.updated_at, p.created_at,"
                " p.price_includes_tax, p.sold_out_on"
                " FROM pos_products p JOIN pos_product_photos f ON f.product_id = p.id AND f.business_id = p.business_id"
                " WHERE p.business_id = ? AND p.active = 1 AND COALESCE(p.buy_only, 0) = 0"
                " AND COALESCE(p.channel, '') != 'online'", (biz,)).fetchall()
        except sqlite3.OperationalError:
            return []
        today = now.astimezone(IST).date().isoformat()
        from app.services.pos_print import rate_product_ids

        print_rates = rate_product_ids(conn, biz)  # QR print rates are a service price, never a reel item
        items = []
        for r in rows:
            if r["id"] in print_rates:
                continue
            if (r["sold_out_on"] or "") == today:  # out of stock today: never in a reel
                continue
            try:
                offer = json.loads(r["offer"] or "null")
            except ValueError:
                offer = None
            items.append({"id": r["id"], "name": r["name"], "price_paise": int(r["price_paise"] or 0),
                          "offer": offer, "ask_price": bool(r["ask_price"]), "updated_at": r["updated_at"] or "",
                          "created_at": r["created_at"] or "", "plus_tax": not bool(r["price_includes_tax"])})
        if not items:
            return []
        shown = set(json.loads(plan["shown_ids"] or "[]"))
        wish = f"{plan['words'] or ''} {wish_words}".lower()
        removed = {i["id"] for i in items if len(i["name"]) >= 3 and named_to_remove(wish_words, i["name"])}
        items = [i for i in items if i["id"] not in removed]
        if not items:
            return []
        wanted = [i for i in items if len(i["name"]) >= 3 and i["name"].lower() in wish]
        kind = plan["kind"]
        if kind == "offers":
            pool = [i for i in items if offer_words(i["offer"], "en")]
        elif kind == "best_sellers":
            since = (now - timedelta(days=7)).astimezone(IST).date().isoformat()
            try:
                sold = {r[0]: r[1] for r in conn.execute(
                    "SELECT l.product_id, SUM(l.qty_milli) FROM pos_invoice_lines l JOIN pos_invoices i ON i.id ="
                    " l.invoice_id WHERE i.business_id = ? AND i.status != 'cancelled' AND i.local_date >= ?"
                    " AND l.product_id IS NOT NULL GROUP BY l.product_id", (biz, since))}
            except sqlite3.OperationalError:
                sold = {}
            pool = sorted((i for i in items if sold.get(i["id"])), key=lambda i: -sold[i["id"]])
        elif kind == "new_items":
            last = plan["last_made_at"] or ""
            fresh = [i for i in items if max(i["updated_at"], i["created_at"]) > last] if last else []
            pool = sorted(fresh or items, key=lambda i: max(i["updated_at"], i["created_at"]), reverse=True)
        else:  # all_items: oldest first
            pool = sorted(items, key=lambda i: i["created_at"])
        # Every kind rotates: items not shown in this plan's earlier reels come first (a stable sort keeps the kind's
        # own order inside each group), so followers do not see the same reel twice.
        pool = sorted(pool, key=lambda i: i["id"] in shown)
        # At most one "ask the price" item, unless the whole shop works that way.
        priced = [i for i in pool if not i["ask_price"]]
        if priced:
            asks = [i for i in pool if i["ask_price"]][:1]
            pool = [i for i in pool if not i["ask_price"]] + asks
        picked = wanted[:MAX_ITEMS] + [i for i in pool if i not in wanted]
        return picked[:MAX_ITEMS]

    def _photo(self, conn: sqlite3.Connection, product_id: str) -> Optional[bytes]:
        row = conn.execute("SELECT image FROM pos_product_photos WHERE product_id = ?", (product_id,)).fetchone()
        return bytes(row["image"]) if row else None

    def preview(self, business_id: str, kind: str, words: str, lang: str, limit: int = 3) -> Dict[str, Any]:
        """The concept before the yes (tester 2026-12-11: "concept అయినా చూపించాలి కదా"): the first items the reel
        would show, each with its own photo and price line, and how the reel goes. Read only: nothing is made."""
        plan = {"business_id": business_id, "kind": kind, "words": words, "shown_ids": "[]", "last_made_at": ""}
        with closing(self._connect()) as conn:
            items = self._shop_items(conn, plan, self.clock())
        shown = [{"id": i["id"], "line": item_line(i, lang),
                  "photo": f"/api/pos/shops/{business_id}/photo/product/{i['id']}"} for i in items[:limit]]
        if not shown:
            reason = {"offers": "no_offers", "best_sellers": "no_sales"}.get(kind, "no_photos")
            return {"items": [], "reason": reason, "flow": ""}
        flow = {"en": f"About 30 seconds: each item's photo with its price, said in a voice; your shop's name on top; at "
                      f"the end, how to order. {len(items)} items this time.",
                "hi": f"करीब 30 सेकंड: हर आइटम की फोटो और दाम, आवाज़ में; ऊपर आपकी दुकान का नाम; आखिर में ऑर्डर कैसे करें। "
                      f"इस बार {len(items)} आइटम।"}.get(
            lang, "సుమారు 30 సెకన్లు: ఒక్కో ఐటమ్ ఫోటో, దాని ధర, వాయిస్‌లో చెప్తుంది; పైన మీ షాప్ పేరు; చివర్లో "
                  f"ఆర్డర్ ఎలా చేయాలో. ఈసారి {how_many(len(items), 'ఐటమ్', 'ఐటమ్స్')}.")
        return {"items": shown, "reason": "", "flow": flow}

    # ----- the clock: claim, make, push -----

    def claim_due(self, limit: int = 3) -> List[Dict[str, Any]]:
        """Plans whose reel should start now. Claimed atomically (two workers never make the same reel); next_at moves
        on at claim, so a crash never loops; a person over MAX_PER_DAY waits for tomorrow."""
        now = self.clock()
        start_before = _iso(now + timedelta(minutes=LEAD_MINUTES))
        stale = _iso(now - timedelta(minutes=MAKING_STALE_MINUTES))
        day = now.astimezone(IST).date().isoformat()
        out = []
        with self._lock, closing(self._connect()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            rows = conn.execute("SELECT * FROM reel_plans WHERE status = 'on' AND next_at IS NOT NULL AND next_at <= ?"
                                " AND (making_at IS NULL OR making_at < ?)"
                                " AND user_id NOT IN (SELECT user_id FROM reel_switch WHERE is_on = 0)"
                                " ORDER BY next_at LIMIT ?",
                                (start_before, stale, limit)).fetchall()
            for plan in rows:
                show_at = _parse(plan["next_at"]) or now
                following = next_time(json.loads(plan["schedule"] or "{}"), show_at)
                made_today = conn.execute("SELECT COUNT(*) FROM reel_drafts WHERE user_id = ? AND day = ?",
                                          (plan["user_id"], day)).fetchone()[0]
                plan_today = conn.execute("SELECT 1 FROM reel_drafts WHERE plan_id = ? AND day = ?",
                                          (plan["id"], day)).fetchone()
                conn.execute("UPDATE reel_plans SET making_at=?, next_at=?, status=?, updated_at=? WHERE id=?",
                             (_iso(now), _iso(following), "on" if following else "done", _iso(now), plan["id"]))
                if made_today >= MAX_PER_DAY or plan_today or show_at < now - timedelta(hours=LATE_SKIP_HOURS):
                    conn.execute("UPDATE reel_plans SET making_at=NULL WHERE id=?", (plan["id"],))
                    continue
                last = conn.execute("SELECT status, answered_at FROM reel_drafts WHERE plan_id = ? AND status !="
                                    " 'making' ORDER BY created_at DESC LIMIT ?", (plan["id"], QUIET_PAUSE)).fetchall()
                if len(last) >= QUIET_PAUSE and all(r["answered_at"] is None for r in last):
                    # Nobody answered the last reels: stop spending, ask once (the push says how to switch it back on).
                    conn.execute("UPDATE reel_plans SET status='paused', making_at=NULL WHERE id=?", (plan["id"],))
                    conn.execute("INSERT INTO reel_drafts (id, plan_id, user_id, business_id, status, reason, show_at,"
                                 " created_at, day) VALUES (?,?,?,?,'empty','paused_quiet',?,?,?)",
                                 (f"rdraft_{uuid.uuid4().hex[:20]}", plan["id"], plan["user_id"], plan["business_id"],
                                  _iso(now), _iso(now), day))
                    continue
                draft_id = f"rdraft_{uuid.uuid4().hex[:20]}"
                conn.execute("INSERT INTO reel_drafts (id, plan_id, user_id, business_id, status, show_at, created_at,"
                             " day) VALUES (?,?,?,?,'making',?,?,?)",
                             (draft_id, plan["id"], plan["user_id"], plan["business_id"], _iso(max(show_at, now)),
                              _iso(now), day))
                out.append({"draft_id": draft_id, "plan_id": plan["id"], "user": plan["user_id"]})
        return out

    def claim_now(self, user: str, plan_id: str) -> Dict[str, Any]:
        """'Make one now' from the page (to see what it will look like). Counts toward the day's reels."""
        now = self.clock()
        day = now.astimezone(IST).date().isoformat()
        with self._lock, closing(self._connect()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            plan = conn.execute("SELECT * FROM reel_plans WHERE id = ? AND user_id = ?", (plan_id, user)).fetchone()
            if plan is None:
                raise ReelError(404, "plan_not_found", "Plan not found.")
            off = conn.execute("SELECT 1 FROM reel_switch WHERE user_id = ? AND is_on = 0", (user,)).fetchone()
            if off:
                raise ReelError(409, "machine_off", "Reel Machine is OFF. Switch it ON first.")
            if conn.execute("SELECT 1 FROM reel_drafts WHERE plan_id = ? AND status = 'making'", (plan_id,)).fetchone():
                raise ReelError(409, "making", "This reel is already being made. It comes in a few minutes.")
            if conn.execute("SELECT COUNT(*) FROM reel_drafts WHERE user_id = ? AND day = ?",
                            (user, day)).fetchone()[0] >= MAX_PER_DAY:
                raise ReelError(429, "daily_cap", f"Up to {MAX_PER_DAY} reels a day. More tomorrow.")
            draft_id = f"rdraft_{uuid.uuid4().hex[:20]}"
            conn.execute("INSERT INTO reel_drafts (id, plan_id, user_id, business_id, status, show_at, created_at, day)"
                         " VALUES (?,?,?,?,'making',?,?,?)",
                         (draft_id, plan_id, user, plan["business_id"], _iso(now), _iso(now), day))
        return {"draft_id": draft_id, "plan_id": plan_id, "user": user}

    def prepare(self, draft_id: str) -> Dict[str, Any]:
        """What the reel will hold: the photo_video job (photos + scenes) and the caption. status 'empty' + reason when
        there is nothing to show (no photos / no offers / no sales)."""
        with closing(self._connect()) as conn:
            draft = conn.execute("SELECT * FROM reel_drafts WHERE id = ?", (draft_id,)).fetchone()
            plan = conn.execute("SELECT * FROM reel_plans WHERE id = ?", (draft["plan_id"],)).fetchone() \
                if draft else None
            if draft is None or plan is None:
                return {"status": "empty", "reason": "plan_gone"}
            lang = plan["lang"] or "te"
            if plan["side"] == "me":
                photos = [bytes(r["image"]) for r in conn.execute(
                    "SELECT image FROM reel_plan_photos WHERE plan_id = ? ORDER BY created_at", (plan["id"],))]
                if not photos:
                    return {"status": "empty", "reason": "no_my_photos"}
                plan_view = dict(plan)
                if draft["wish"] if "wish" in draft.keys() else "":
                    plan_view["words"] = f"{plan['words'] or ''} {draft['wish']}".strip()[:MAX_WORDS]
                return {"status": "ok", "lang": lang, "side": "me", "plan": plan_view, "photos": photos[:MAX_MY_PHOTOS],
                        "items": [], "shop": "", "area": ""}
            try:
                shop = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (plan["business_id"],)).fetchone()
            except sqlite3.OperationalError:
                shop = None
            if shop is None or shop["owner_user_id"] != plan["user_id"]:
                return {"status": "empty", "reason": "not_owner"}
            if (shop["status"] if "status" in shop.keys() else "open") not in ("open", None, ""):
                # Paused / closed shop: no reel, no credit, no push (the owner closed it himself).
                return {"status": "empty", "reason": "shop_closed"}
            wish_words = draft["wish"] if "wish" in draft.keys() else ""
            items = self._shop_items(conn, plan, self.clock(), wish_words)
            if not items:
                reason = {"offers": "no_offers", "best_sellers": "no_sales"}.get(plan["kind"], "no_photos")
                return {"status": "empty", "reason": reason}
            photos = [self._photo(conn, i["id"]) for i in items]
            keep = [(i, p) for i, p in zip(items, photos) if p]
            if not keep:
                return {"status": "empty", "reason": "no_photos"}
            area = str(shop["address"] or "").split(",")[-1].strip()[:40] if shop["address"] else ""
            plan_view = dict(plan)
            if wish_words:
                plan_view["words"] = f"{plan['words'] or ''} {wish_words}".strip()[:MAX_WORDS]
            return {"status": "ok", "lang": lang, "side": "shop", "plan": plan_view,
                    "items": [i for i, _ in keep], "photos": [p for _, p in keep], "shop": shop["name"], "area": area}

    def scenes_for(self, prepared: Dict[str, Any]) -> Tuple[List[Dict[str, Any]], str, str]:
        """(scenes for photo_video, caption, top mark). Facts come from code; the model words only the hook.

        Order (Goldfish review, new-customer eyes): 0-2 s = the first item with its price and WHY to look; then the
        items, one line each; then where the shop is; end = how to order (works without the app: reply to the status,
        or ask for the shop on ASKODOX). The shop's name rides on the top strip the whole time, with an honest label.
        """
        lang = prepared["lang"]
        plan = prepared["plan"]
        moves = ("out", "left", "in", "right", "out", "left", "in", "right")
        today = self.clock().astimezone(IST)
        if prepared["side"] == "me":
            hook = write_hook(self.write_text, "", "my_photos", "", plan.get("words") or "", [], lang) or {
                "en": "A little something from me", "hi": "मेरी ओर से"}.get(lang, "నా నుంచి మీకోసం")
            scenes = [{"photo": n + 1, "line": hook if n == 0 else " ", "speaker": "female", "move": moves[n % 8]}
                      for n in range(len(prepared["photos"]))]
            mark = {"en": "My photos · AI voice", "hi": "मेरी फोटो · AI आवाज़"}.get(lang, "నా ఫోటోలు · AI వాయిస్")
            return scenes[:8], hook[:300], mark
        shop, area, kind = prepared["shop"], prepared["area"], plan["kind"]
        items = prepared["items"]
        hook = write_hook(self.write_text, shop, kind, area, plan.get("words") or "", [i["name"] for i in items], lang)
        reason = hook or {
            "te": {"new_items": "కొత్తగా వచ్చింది", "offers": "ఆఫర్ ఉంది", "best_sellers": "ఎక్కువ మంది కొనేది",
                   "all_items": "మా దగ్గర ఉంది"},
            "en": {"new_items": "New here", "offers": "On offer", "best_sellers": "Most bought here",
                   "all_items": "At our shop"},
            "hi": {"new_items": "नया आया", "offers": "ऑफर में", "best_sellers": "सबसे ज़्यादा बिकने वाला",
                   "all_items": "हमारे यहाँ"},
        }.get(lang, {}).get(kind, "")
        scenes = [{"photo": 1, "line": f"{reason}: {item_line(items[0], lang)}"[:150], "speaker": "female",
                   "move": "out"}]
        for n, item in enumerate(items[1:], start=2):
            scenes.append({"photo": n, "line": item_line(item, lang), "speaker": "female", "move": moves[n % 8]})
        where = opening_fixed(kind, shop, area, lang) if area else ""
        if where and len(items) > 1:
            scenes.append({"photo": 1, "line": where, "speaker": "female", "move": "in"})
        scenes.append({"photo": len(items), "line": closing_line(shop, lang), "speaker": "female", "move": "in"})
        stamp = {"en": f"Prices as on {today.day} {today.strftime('%b')}",
                 "hi": f"{today.day}/{today.month} के दाम"}.get(lang, f"ధరలు {today.day}/{today.month} నాటికి")
        caption = "\n".join([f"{shop}" + (f" — {area}" if area else ""), *(item_line(i, lang) for i in items),
                              stamp, closing_line(shop, lang)])
        mark = (f"{shop} · " + {"en": "shop photos · AI voice", "hi": "दुकान की फोटो · AI आवाज़"}.get(
            lang, "షాప్ ఫోటోలు · AI వాయిస్"))[:60]
        return scenes[:8], caption[:900], mark

    def finish(self, draft_id: str, *, status: str, token: str = "", caption: str = "", item_ids: Optional[List[str]]
               = None, reason: str = "", credit_ref: str = "", prices: Optional[Dict[str, Any]] = None) -> None:
        now = self.clock()
        with closing(self._connect()) as conn, conn:
            draft = conn.execute("SELECT plan_id FROM reel_drafts WHERE id = ?", (draft_id,)).fetchone()
            conn.execute("UPDATE reel_drafts SET status=?, token=?, caption=?, item_ids=?, reason=?, credit_ref=?,"
                         " ready_at=?, prices=? WHERE id=?",
                         (status, token, caption, json.dumps(item_ids or []), reason, credit_ref,
                          _iso(now) if status == "ready" else None, json.dumps(prices or {}), draft_id))
            if draft:
                if status == "ready":
                    plan = conn.execute("SELECT shown_ids FROM reel_plans WHERE id = ?", (draft["plan_id"],)).fetchone()
                    shown = list(dict.fromkeys((json.loads(plan["shown_ids"] or "[]") if plan else []) +
                                               list(item_ids or [])))[-200:]
                    conn.execute("UPDATE reel_plans SET last_made_at=?, shown_ids=?, making_at=NULL WHERE id=?",
                                 (_iso(now), json.dumps(shown), draft["plan_id"]))
                else:
                    conn.execute("UPDATE reel_plans SET making_at=NULL WHERE id=?", (draft["plan_id"],))

    def fail_stale(self) -> List[Dict[str, Any]]:
        """Drafts stuck in 'making' (server restarted mid-way) -> failed; returns them so their credit is released."""
        stale = _iso(self.clock() - timedelta(minutes=MAKING_STALE_MINUTES))
        with closing(self._connect()) as conn, conn:
            rows = conn.execute("SELECT id, user_id, credit_ref, plan_id FROM reel_drafts WHERE status = 'making'"
                                " AND created_at < ?", (stale,)).fetchall()
            for r in rows:
                conn.execute("UPDATE reel_drafts SET status='failed', reason='stopped_midway' WHERE id=?", (r["id"],))
                conn.execute("UPDATE reel_plans SET making_at=NULL WHERE id=?", (r["plan_id"],))
        return [dict(r) for r in rows]

    def due_pushes(self) -> List[Dict[str, Any]]:
        """Drafts whose news should reach the person now: ready (at its time), or empty / no_credits (once)."""
        now = _iso(self.clock())
        with closing(self._connect()) as conn:
            rows = conn.execute(
                "SELECT d.*, p.lang, p.kind, p.side FROM reel_drafts d JOIN reel_plans p ON p.id = d.plan_id"
                " WHERE d.pushed_at IS NULL AND d.status IN ('ready', 'empty', 'no_credits', 'failed')"
                " AND d.reason != 'shop_closed'"
                " AND d.user_id NOT IN (SELECT user_id FROM reel_switch WHERE is_on = 0)"
                " AND d.show_at <= ? LIMIT 50", (now,)).fetchall()
        return [dict(r) for r in rows]

    def mark_pushed(self, draft_id: str) -> None:
        with closing(self._connect()) as conn, conn:
            conn.execute("UPDATE reel_drafts SET pushed_at=? WHERE id=?", (_iso(self.clock()), draft_id))


# ---------- the push words (tell + the way out) ----------

_WAY_OUT = {
    "no_photos": ("/my-shop/menu", {"te": "మీ ఐటమ్స్‌కి ఫోటోలు లేవు. ఫోటోలు పెడితే వచ్చేసారి రీల్ వస్తుంది.",
                                    "en": "Your items have no photos yet. Add photos and the next reel will be made.",
                                    "hi": "आपके आइटम की फोटो नहीं हैं। फोटो डालें, अगली रील आ जाएगी।"}),
    "no_offers": ("/my-shop/menu", {"te": "ఇప్పుడు ఏ ఐటమ్‌కీ ఆఫర్ లేదు. ఒక ఐటమ్‌కి ఆఫర్ పెడితే ఆఫర్ రీల్ వస్తుంది.",
                                    "en": "No item has an offer now. Put an offer on an item for the offer reel.",
                                    "hi": "अभी किसी आइटम पर ऑफर नहीं है। ऑफर लगाएं, रील बनेगी।"}),
    "no_sales": ("/reels/auto", {"te": "గత 7 రోజుల్లో బిల్లులు లేవు, అందుకే 'ఎక్కువ అమ్ముడయ్యేవి' రీల్ చేయలేదు.",
                                 "en": "No bills in the last 7 days, so no best-seller reel this time.",
                                 "hi": "पिछले 7 दिनों में कोई बिल नहीं बना, इसलिए बेस्ट-सेलर रील नहीं बनी।"}),
    "no_my_photos": ("/reels/auto", {"te": "రీల్ కోసం ఫోటోలు పెట్టలేదు. ఫోటోలు పెట్టండి.",
                                     "en": "No photos added for this reel. Add photos.",
                                     "hi": "रील के लिए फोटो नहीं डाली। फोटो डालें।"}),
    "no_credits": ("/ai-credits", {"te": "AI Credits అయిపోయాయి. కొంచెం రీఛార్జ్ చేస్తే రీల్స్ మళ్ళీ వస్తాయి.",
                                   "en": "AI Credits ran out. A small recharge brings the reels back.",
                                   "hi": "AI Credits खत्म हो गए। थोड़ा रिचार्ज करें, रीलें फिर आएंगी।"}),
    "no_plan": ("/my-shop/plans", {"te": "మీ ప్లాన్‌లో ఆటో రీల్స్ లేవు లేదా అయిపోయాయి. ప్లాన్‌లు చూడండి.",
                                    "en": "Auto reels are not in your plan, or they are used up. See the plans.",
                                    "hi": "आपके प्लान में ऑटो रील नहीं है या खत्म हो गई। प्लान देखें।"}),
    "not_owner": ("/reels/auto", {"te": "ఈ షాప్ రీల్స్ ఓనర్ మాత్రమే చేయగలరు.", "en": "Only the shop owner can make this shop's reels.",
                                  "hi": "इस दुकान की रील सिर्फ मालिक बना सकते हैं।"}),
    "paused_quiet": ("/reels/auto", {"te": "చివరి రీల్స్‌కి జవాబు రాలేదు, అందుకే ఆపాను. కావాలంటే రీల్ పేజీలో మళ్ళీ ఆన్ చేయండి.",
                                     "en": "No answer to the last reels, so I paused them. Switch them on again on the reel page.",
                                     "hi": "पिछली रीलों का जवाब नहीं आया, इसलिए रीलें रोक दीं। रील पेज पर फिर चालू करें।"}),
    "shop_closed": ("/reels/auto", {"te": "షాప్ మూసి ఉంది, అందుకే ఈ రీల్ చేయలేదు.",
                                    "en": "The shop is closed, so no reel this time.",
                                    "hi": "दुकान बंद है, इसलिए इस बार रील नहीं बनी।"}),
    "failed": ("/reels/auto", {"te": "ఈసారి రీల్ తయారవలేదు. తర్వాతి టైమ్‌కి మళ్ళీ చేస్తాను.",
                               "en": "This reel could not be made. We will try again next time.",
                               "hi": "इस बार रील नहीं बनी। अगले समय फिर कोशिश करेंगे।"}),
}


def push_text(row: Dict[str, Any]) -> Dict[str, str]:
    lang = _lang(row.get("lang"))
    status = row.get("status")
    if status == "ready":
        title = {"en": "Your reel is ready", "hi": "आपकी रील तैयार है"}.get(lang, "మీ రీల్ రెడీ")
        body = {"en": "Watch it and say yes — it goes out only after your yes.",
                "hi": "देखिए और हाँ कहिए — आपकी हाँ के बाद ही जाएगी।"}.get(
            lang, "చూసి అవును చెప్పండి — మీరు అవును అంటేనే బయటికి వెళ్తుంది.")
        return {"title": title, "body": body, "route": f"/reels/auto?draft={row['id']}",
                "key": f"reel:{row['id']}"}
    reason = row.get("reason") or ("no_credits" if status == "no_credits" else "failed")
    route, words = _WAY_OUT.get(reason, _WAY_OUT["failed"])
    title = {"en": "About your reel", "hi": "आपकी रील के बारे में"}.get(lang, "మీ రీల్ గురించి")
    return {"title": title, "body": words.get(lang) or words["te"], "route": route, "key": f"reel:{row['id']}"}
