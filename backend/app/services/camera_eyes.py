"""Camera eyes, phase 1 (owner 2026-12-10, design docs/designs/camera-eyes/design_draft.md).

The shop's spare phone ("camera phone") watches the shop's DVR itself: it counts moving things crossing a drawn line
(trips at unloading, cutting, the door), reads the scale display, and guards the shop at night. EVERYTHING is worked
out on that phone. This server only:

* gives the plan for the shop's kind of business (which camera can do which job) and tonight's guard hours;
* keeps SEALED boxes of counts (AES-GCM, the key never comes here) for 7 days, so the owner's own phone can take them;
* turns a night "movement" from the camera phone into ONE loud alarm on the owner's phone (never on the camera phone,
  never more than 6 a night, never after "ఈ రాత్రికి వద్దు"; owner 2026-12-20: no ఆపు word);
* says once a night when an armed camera phone has gone quiet;
* looks at ONE setup picture (faces already blurred on the phone) to guess each camera's job, and at ONE small crop of
  a scale display the phone could not read. Both pictures are read and dropped -- never kept, never logged.

Never "thief", never "missing", never a person's identity: counts are numbers, alarms are "movement at <camera>".
"""
from __future__ import annotations

import hashlib
import json
import re
import secrets
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple

from app.database.columns import add_column
from app.services import ai_usage_meter, camera_plan_look

IST = timezone(timedelta(hours=5, minutes=30))
BOX_DAYS = 7
MAX_BOXES = 2100            # a box only when something happened; 7 days of a busy shop fits
MAX_BOX_CHARS = 16_000
ALERTS_A_NIGHT = 6
# Camera AI (owner 2026-12-11): the camera phone's other alarms, each with its own cap a night-day and least gap
# (minutes). "Quiet tonight" silences only ``motion``; a missing animal, a birth or a breaking-glass sound still rings.
ALERT_KINDS: Dict[str, Tuple[int, int]] = {"motion": (ALERTS_A_NIGHT, 0), "herd_missing": (2, 60), "birth": (6, 30),
                                           "sound": (10, 3)}
# Owner 2026-12-20: alerts from the person's OWN phone while it records (a rush at the counter), only as ASKODOX app
# alarms (never WhatsApp). kind -> (cap a day, gap minutes).
OWN_ALERT_KINDS: Dict[str, Tuple[int, int]] = {"rush": (6, 30)}
ALERT_DAYS = 30
GUESSES_A_SHOP_DAY = 24
GUESSES_AN_ACCOUNT_DAY = 48
ASKS_A_SHOP_DAY = 60
# event clips (owner 2026-12-22, design event-clips): at most this many clip pictures a shop a day go to the AI
EVENTS_A_SHOP_DAY = 300
# "this camera must do this" (owner 2026-12-25): one short text question to the AI, no picture
SAYS_A_SHOP_DAY = 60
# "what happened in this video" (owner 2026-12-25): one look at a recorded video's stills
CLIPS_A_SHOP_DAY = 30
# "what I see from here" while a phone is being stood (owner 2026-12-25): it looks again until the place is right
VIEWS_A_SHOP_DAY = 80
# the live look (owner 2026-12-27): one picture each time the held phone shows something else
LIVES_A_SHOP_DAY = 400
# ONE SCREEN (owner 2026-12-28): what he says to the live camera, looks at the spot he ordered, one display's digits
ORDERS_A_SHOP_DAY = 200
WATCHES_A_SHOP_DAY = 1500
READS_A_SHOP_DAY = 2000
DOWN_AFTER_MIN = 15
DEFAULT_NIGHT = ("22:00", "06:00")
MAX_PICTURE_BYTES = 1_500_000
READERS = ("owner", "manager")
# phase 2 (design docs/designs/camera-eyes-2/)
SALES_ROWS = 200            # camera weighings turned into bills in one call
TABLE_CALLS_A_DAY = 60      # sat / left calls a table a day from the camera phone
TABLE_ORDERS_DAYS = 14      # the camera sits a table only in a shop that took a table order in this many days
TABLE_FREE_AFTER_TURN_MIN = 15
WEIGH_BEFORE_MIN = 2        # a bill line matches a weighing from 2 min before ...
WEIGH_AFTER_MIN = 30        # ... to 30 min after it
HINTS = {
    "arrival": ("కెమెరా కళ్ళు: సరుకు వచ్చింది", "Camera eyes: stock arrived"),
    "practice": ("కెమెరా కళ్ళు: ప్రాక్టీస్ లెక్క వచ్చింది", "Camera eyes: practice count ready"),
    "offline": ("కెమెరా కళ్ళు: DVR కనబడలేదు", "Camera eyes: the DVR cannot be reached"),
    "blind": ("ఒక కెమెరాకి ఏమీ కనిపించడం లేదు, లేదా ఎవరో తిప్పారు. ఒకసారి చూడండి", "A camera sees nothing, or it was turned. Please check"),
    "day_report": ("కెమెరా కళ్ళు: ఈ రోజు రిపోర్ట్ సిద్ధం", "Camera eyes: today's report is ready"),
    "counter_wait": ("కెమెరా కళ్ళు: కౌంటర్ దగ్గర వేచి ఉన్నారు", "Camera eyes: people are waiting at the counter"),
}
DAY_HINTS = ("day_report",)

# ------------------------------------------------------------------------------------------------ pieces + plans
PIECES: Tuple[Dict[str, Any], ...] = (
    {"key": "line", "ready": True, "te": "గీత దాటినవి", "en": "Line crossings"},
    {"key": "zone", "ready": True, "te": "ఒక చోట ఎంతమంది", "en": "How many in a spot"},
    {"key": "display", "ready": True, "te": "కాటా అంకె", "en": "Scale display"},
    {"key": "motion", "ready": True, "te": "రాత్రి కదలిక", "en": "Night movement"},
    {"key": "ask", "ready": True, "te": "సందేహం ఉంటే AI కి ఒక ఫోటో", "en": "When in doubt, one picture to the AI"},
    {"key": "fill", "ready": True, "te": "ర్యాక్ నిండిందా (ఇప్పటికే ఉంది)", "en": "Rack fullness (already there)"},
    # Phase 2 (owner 2026-12-11): a spot's own empty picture -> busy / free, how long (design camera-eyes-2 R3).
    {"key": "dwell", "ready": True, "te": "ఎంతసేపు ఉన్నారు", "en": "How long a spot is busy"},
    {"key": "occupy", "ready": True, "te": "చోటు ఖాళీనా, నిండిందా", "en": "Is a spot free or taken"},
    {"key": "people", "ready": False, "te": "ఒక్కొక్కరిని లెక్కపెట్టడం (త్వరలో)", "en": "Counting each person (soon)"},
)

PLACES: Dict[str, Dict[str, Any]] = {
    "unload_meat": {"key": "unload", "pieces": ["line", "display"], "te": "కాటా + బండి దించే చోటు",
                    "en": "Scale + unloading spot",
                    "what_te": "ఎన్ని ట్రిప్స్ దించారు, కాటా అంకె", "what_en": "Trips unloaded and the scale number",
                    "fills_te": "సరుకు వచ్చింది -> yield / purchase card", "fills_en": "Arrivals -> yield / purchase card"},
    "unload": {"key": "unload", "pieces": ["line"], "te": "సరుకు దించే చోటు", "en": "Unloading spot",
               "what_te": "బస్తాలు / బాక్సులు ఎన్ని ట్రిప్స్", "what_en": "Trips of sacks / boxes",
               "fills_te": "సరుకు వచ్చింది -> కొనుగోలు రాయనా?", "fills_en": "Arrivals -> enter the purchase?"},
    "cut": {"key": "cut", "pieces": ["line"], "te": "కోసే చోటు", "en": "Cutting spot",
            "what_te": "కోసే చోటుకి ఎన్ని ట్రిప్స్", "what_en": "Trips to the cutting spot",
            "fills_te": "రోజు report లో trips", "fills_en": "Trips in the day report"},
    "door": {"key": "door", "pieces": ["line"], "te": "లోపలికి వచ్చే దారి", "en": "Door",
             "what_te": "లోపలికి / బయటకి ఎంతమంది (సుమారు)", "what_en": "About how many came in / went out",
             "fills_te": "షాప్ తెరిచిన సమయం, వచ్చినవాళ్లు vs బిల్లులు", "fills_en": "Opening time, visitors vs bills"},
    "counter": {"key": "counter", "pieces": ["zone", "dwell"], "te": "బిల్లింగ్ కౌంటర్", "en": "Billing counter",
                "what_te": "కౌంటర్ దగ్గర ఎంతమంది, ఎంతసేపు వేచి ఉన్నారు", "what_en": "How many wait at the counter, how long",
                "fills_te": "వేచి ఉంటే చెబుతుంది, రోజు రిపోర్ట్", "fills_en": "Tells when people wait; day report"},
    "counter_scale": {"key": "counter_scale", "pieces": ["display", "dwell"], "te": "అమ్మే కాటా", "en": "Selling scale",
                      "what_te": "అమ్మిన ప్రతి కాటా (kg)", "what_en": "Every weighing sold (kg)",
                      "fills_te": "బిల్లులో లేని కాటాలు -> బిల్లులు చేయనా?", "fills_en": "Weighings with no bill -> make bills?"},
    "kitchen": {"key": "kitchen", "pieces": ["motion"], "te": "వంటగది", "en": "Kitchen",
                "what_te": "షాప్ మూసిన తర్వాత కదలిక", "what_en": "Movement after closing",
                "fills_te": "రాత్రి కాపలా", "fills_en": "Night guard"},
    "night": {"key": "night", "pieces": ["motion"], "te": "రాత్రి కాపలా", "en": "Night guard",
              "what_te": "షాప్ మూసిన తర్వాత కదలిక వస్తే అలర్ట్", "what_en": "Alert on movement after closing",
              "fills_te": "రాత్రి అలారం", "fills_en": "Night alarm"},
    "staff": {"key": "staff", "pieces": ["dwell"], "te": "పని చేసే చోటు", "en": "Staff spot", "opt_in": True,
              "what_te": "ఆ చోటు ఎంతసేపు ఖాళీగా ఉంది (షాప్ లెక్క మాత్రమే)", "what_en": "How long the spot was empty (shop number only)",
              "fills_te": "కౌంటర్ దగ్గర వేచి ఉంటే చెబుతుంది", "fills_en": "Tells when people wait at the counter"},
    "drawer": {"key": "drawer", "pieces": ["dwell"], "te": "గల్లా పెట్టె", "en": "Cash drawer", "opt_in": True,
               "what_te": "డ్రాయర్ ఎన్నిసార్లు తెరిచారు (సుమారు)", "what_en": "About how often the drawer was opened",
               "fills_te": "రోజు report: drawer vs cash bills", "fills_en": "Day report: drawer vs cash bills"},
    # counter camera (owner 2026-12-18): goods put down for a customer -> "bill it?" on the owner's phone. Never on by
    # itself; not offered where children / patients / private rooms are (design counter-camera 2).
    "counter_bill": {"key": "counter_bill", "pieces": ["dwell"], "te": "బిల్లు అడిగే కౌంటర్", "en": "Counter that asks to bill",
                     "opt_in": True,
                     "what_te": "కౌంటర్ మీద పెట్టిన సరుకు చూసి \"బిల్లు వేయనా?\" అడుగుతుంది",
                     "what_en": "Sees goods put on the counter and asks \"make the bill?\"",
                     "fills_te": "మీ ఫోన్‌లో అవును / సరిచెయ్యి / కాదు", "fills_en": "Yes / change / no on your phone"},
    "queue": {"key": "queue", "pieces": ["dwell", "zone"], "te": "వేచి ఉండే చోటు", "en": "Waiting area",
              "what_te": "ఎంతమంది, ఎంతసేపు వేచి ఉన్నారు", "what_en": "How many wait and for how long",
              "fills_te": "రోజు రిపోర్ట్: సగటు వేచి ఉన్న సమయం", "fills_en": "Day report: average wait"},
    "table": {"key": "table", "pieces": ["occupy", "dwell"], "te": "టేబుల్స్", "en": "Tables", "many": True,
              "what_te": "ఏ టేబుల్ నిండింది, ఎంతసేపు", "what_en": "Which table is taken, for how long",
              "fills_te": "కూర్చున్నారు / వెళ్ళిపోయారు టేబుల్ వాచ్‌లో (మీ అవును తర్వాత)",
              "fills_en": "Marks seated / left in table watch (after your yes)"},
    "chair": {"key": "chair", "pieces": ["occupy", "dwell"], "te": "కుర్చీలు", "en": "Chairs", "many": True,
              "what_te": "ఏ chair ఎంతసేపు busy", "what_en": "How long each chair is busy",
              "fills_te": "రోజు report: chair busy గంటలు", "fills_en": "Day report: chair busy hours"},
    "bay": {"key": "bay", "pieces": ["occupy", "dwell"], "te": "బండి పని చేసే చోట్లు", "en": "Work bays", "many": True,
            "what_te": "ఏ చోట బండి ఉంది, ఎంతసేపు", "what_en": "Which bay has a vehicle, for how long",
            "fills_te": "రోజు report: bay busy గంటలు", "fills_en": "Day report: bay busy hours"},
    "floor": {"key": "floor", "pieces": ["zone", "dwell"], "te": "హాల్ / floor", "en": "Hall / floor",
              "what_te": "ఒకేసారి ఎక్కువమంది ఎప్పుడు", "what_en": "When the most people were inside",
              "fills_te": "రోజు report: busy గంటలు", "fills_en": "Day report: busy hours"},
}

# Every pos_store.TEMPLATES key has its own row (a test checks); an unknown kind gets "general".
PLANS: Dict[str, Dict[str, Any]] = {
    "meat_fish": {"places": ["unload_meat", "counter_scale", "cut", "door", "night"], "night_on": True,
                  "scale_on": True},
    "kirana": {"places": ["unload", "door", "counter", "counter_scale", "night"], "night_on": True},
    "supermarket": {"places": ["unload", "door", "counter", "night"], "night_on": True},
    "wholesale": {"places": ["unload", "door", "counter", "counter_scale", "night"], "night_on": True, "scale_max_kg": 500},
    "vegetables": {"places": ["unload", "door", "counter", "counter_scale", "night"], "night_on": False,
                   "scale_on": True},
    "bakery": {"places": ["unload", "door", "counter", "counter_scale", "night"], "night_on": True},
    "hardware": {"places": ["unload", "door", "counter", "night"], "night_on": True},
    "stationery": {"places": ["unload", "door", "counter", "night"], "night_on": False},
    "restaurant": {"places": ["door", "counter", "kitchen", "night"], "night_on": True},
    "jewellery": {"places": ["door", "counter", "night"], "night_on": True},
    "pharmacy": {"places": ["door", "counter", "night"], "night_on": True},
    "electronics": {"places": ["door", "counter", "night"], "night_on": True},
    "salon": {"places": ["door", "counter", "night"], "night_on": False, "private_rooms": True},
    "clothing": {"places": ["door", "counter", "night"], "night_on": False, "private_rooms": True},
    "repair": {"places": ["door", "counter", "night"], "night_on": False},
    "general": {"places": ["door", "counter", "night"], "night_on": False},
}
SCALE_MAX_KG = 50
# Places a business's ways of working add (business_kit FLOWS), on top of its kind's row. Categories that hold
# children, patients or private rooms never get the AI setup guess (boxes are drawn by hand) -- design section 0.
NO_GUESS_CATEGORIES = ("health", "education")
NO_GUESS_FLOWS = ("7", "9")
PRIVATE_SUBS = ("spa_massage", "tattoo_piercing", "hotel_lodge", "resort_homestay", "guest_house_service_apartment",
                "pg_hostel")
CHAIR_CATEGORIES = ("beauty", "health")
BAY_CATEGORIES = ("vehicles",)

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS camera_eye_devices (business_id TEXT PRIMARY KEY, secret_hash TEXT NOT NULL,"
    " kid TEXT NOT NULL DEFAULT '', push_token TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL,"
    " last_seen TEXT, guard_from TEXT, guard_to TEXT, down_sent_night TEXT NOT NULL DEFAULT '')",
    "CREATE TABLE IF NOT EXISTS camera_eye_relay (id INTEGER PRIMARY KEY AUTOINCREMENT, business_id TEXT NOT NULL,"
    " box TEXT NOT NULL, created_at TEXT NOT NULL, expires_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_camera_eye_relay_shop ON camera_eye_relay(business_id, id)",
    "CREATE TABLE IF NOT EXISTS camera_eye_alerts (id TEXT PRIMARY KEY, business_id TEXT NOT NULL,"
    " cam_name TEXT NOT NULL, at TEXT NOT NULL, night_day TEXT NOT NULL, kind TEXT NOT NULL DEFAULT 'motion')",
    "CREATE INDEX IF NOT EXISTS idx_camera_eye_alerts_night ON camera_eye_alerts(business_id, night_day)",
    "CREATE TABLE IF NOT EXISTS camera_eye_quiet (business_id TEXT NOT NULL, night_day TEXT NOT NULL,"
    " PRIMARY KEY (business_id, night_day))",
    "CREATE TABLE IF NOT EXISTS camera_eye_listeners (business_id TEXT NOT NULL, listener TEXT NOT NULL,"
    " on_ INTEGER NOT NULL, PRIMARY KEY (business_id, listener))",
    "CREATE TABLE IF NOT EXISTS camera_eye_usage (business_id TEXT NOT NULL, day TEXT NOT NULL,"
    " guesses INTEGER NOT NULL DEFAULT 0, asks INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (business_id, day))",
    "CREATE TABLE IF NOT EXISTS camera_eye_account_usage (who TEXT NOT NULL, day TEXT NOT NULL,"
    " guesses INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (who, day))",
    # phase 2: how often the camera phone moved a table's state today (a flickering spot cannot flood table watch)
    "CREATE TABLE IF NOT EXISTS camera_eye_table_calls (business_id TEXT NOT NULL, table_id TEXT NOT NULL,"
    " day TEXT NOT NULL, n INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (business_id, table_id, day))",
)

GUESS_PROMPT = """You are looking at ONE still picture from a shop's CCTV camera (faces are blurred on purpose).
Never describe, name or identify any person. Decide which ONE job this camera is best placed for.
Jobs you may pick (key: meaning): %(places)s
Reply ONLY with JSON:
{"place": one key from the list,
 "line": [x1, y1, x2, y2] a line across the path things move through (0..1 of width / height), or null,
 "inside": "a" if the shop's inside is on the left of the line going from (x1,y1) to (x2,y2), "b" if on the right,
 "display": [left, top, right, bottom] of a weighing scale's WEIGHT digits (0..1), or null if no scale display,
 "handover": [left, top, right, bottom] of the counter top where goods are put down for a customer (0..1), or null,
 "pin": [left, top, right, bottom] of a card machine / PIN pad / phone keypad on that counter (0..1), or null}"""

EVENT_PROMPT = """ONE still picture from a shop camera, taken just as something changed in front of it (faces and writing are
blurred on purpose). The camera watches: %(place)s.
Never describe, name or identify any person: no gender, age, clothes, skin, face or body. Only what happened.
Say in at most 10 plain words what is happening (someone came to the counter, goods were moved, a shelf looks empty,
a vehicle arrived, an animal came in, the light changed, nothing clear).
%(job)sReply ONLY with JSON: {"te": the line in simple Telugu, "en": the same line in simple English,
 "kind": one of "person", "goods", "vehicle", "animal", "light", "nothing"%(job_field)s}"""

# one camera page (owner 2026-12-25): the moments of the work he gave this camera are kept apart from every movement
EVENT_JOB = """The owner gave this camera ONE work: "%s". Say in "job" whether this picture shows that work happening: true only
when it can be seen, false when it is something else or not clear. Never guess it from the place.
"""

EVENT_KINDS = ("person", "goods", "vehicle", "animal", "light", "nothing")


def clean_event(payload: Any) -> Dict[str, str]:
    """The AI's event line: two short texts and a known kind; anything else becomes empty."""
    data = payload if isinstance(payload, dict) else {}

    def line(key: str) -> str:
        text = re.sub(r"\s+", " ", str(data.get(key) or "")).strip()
        return text[:120]

    kind = str(data.get("kind") or "").strip().lower()
    return {"te": line("te"), "en": line("en"), "kind": kind if kind in EVENT_KINDS else ""}


ASK_PROMPT = """This is a small crop of a weighing scale's display. It may be tilted, dim or have glare on it.
Copy the lit digits of the weight window one by one, left to right; keep zeros at the end. Do not count unlit (ghost)
digits. Put a point only where one is clearly lit. Do not guess: if any digit is not clear, answer null.
Reply ONLY with JSON: {"shown": "the digits as text"} or {"shown": null}"""


class EyesError(Exception):
    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _now() -> datetime:
    return datetime.now(IST)


def _iso(at: datetime) -> str:
    return at.astimezone(IST).isoformat(timespec="seconds")


def _hash(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def night_day(at: datetime) -> str:
    """The date a night STARTED (India time): 02:00 on the 11th belongs to the night of the 10th."""
    local = at.astimezone(IST)
    return (local.date() - timedelta(days=1)).isoformat() if local.hour < 12 else local.date().isoformat()


def _hhmm(value: Any) -> Optional[str]:
    m = re.fullmatch(r"(\d{1,2}):(\d{2})", str(value or "").strip())
    if not m or int(m.group(1)) > 23 or int(m.group(2)) > 59:
        return None
    return f"{int(m.group(1)):02d}:{m.group(2)}"


def guard_window(start: str, end: str, at: datetime) -> Tuple[datetime, datetime]:
    """Tonight's guard window around ``at`` as two moments (start may be today or yesterday; end after start).
    A FROM time before 12:00 is a closing after midnight (a late hotel closing at 01:30): it belongs to the morning
    AFTER the night's date (phase 2 fix; before, 01:30 was read as 01:30 of the night's own date)."""
    local = at.astimezone(IST)
    sh, sm = (int(x) for x in start.split(":"))
    eh, em = (int(x) for x in end.split(":"))
    base = datetime.fromisoformat(night_day(local)).replace(tzinfo=IST)
    begin = base.replace(hour=sh, minute=sm)
    if sh < 12:
        begin += timedelta(days=1)
    finish = begin.replace(hour=eh, minute=em)
    if finish <= begin:
        finish += timedelta(days=1)  # past midnight (the usual case)
    return begin, finish


def business_day(start: str, end: str, at: datetime) -> Dict[str, str]:
    """The shop's working day around ``at``: from the end of last night's guard to the start of tonight's, so a hotel
    that closes at 01:30 keeps its after-midnight sales on the day they belong to."""
    begin, finish = guard_window(start, end, at)
    if at.astimezone(IST) >= finish:
        # in the morning the window around ``at`` is the night that just ENDED: the day's own night is the next one
        begin, _ = guard_window(start, end, begin + timedelta(hours=25))
    _, last_end = guard_window(start, end, begin - timedelta(hours=25))
    return {"from": _iso(last_end), "to": _iso(begin), "day": last_end.date().isoformat()}


def _place(ref: str, plan: Dict[str, Any], *, default_on: Optional[bool] = None) -> Dict[str, Any]:
    p = PLACES[ref]
    if default_on is None:
        if p["key"] == "night":
            default_on = bool(plan.get("night_on"))
        elif p["key"] == "counter_scale":
            default_on = bool(plan.get("scale_on"))  # packed goods are common: kirana / bakery say yes themselves
        else:
            default_on = not p.get("opt_in")
    return {"key": p["key"], "te": p["te"], "en": p["en"], "pieces": list(p["pieces"]),
            "what_te": p["what_te"], "what_en": p["what_en"], "fills_te": p["fills_te"], "fills_en": p["fills_en"],
            "opt_in": bool(p.get("opt_in")), "many": bool(p.get("many")),
            # phase 1 field (the app reads it for the night row)
            "night_default": bool(plan["night_on"]) if p["key"] == "night" else False,
            "default_on": bool(default_on)}


def plan_for(kind: str, flows: Iterable[str] = (), subs: Iterable[str] = (), has_weighed: bool = False) -> Dict[str, Any]:
    """What each camera can do in this business: its kind's row + what its ways of working (kit flows) add.
    ``subs`` are the shop's kit sub-categories (first = main), ``has_weighed`` = it sells an item by kg / g."""
    from app.services import business_kit

    plan = PLANS.get(kind) or PLANS["general"]
    flows = {str(f) for f in flows or ()}
    sub_rows = [r for r in (business_kit.sub(k) for k in subs or ()) if r]
    cats = {str(r.get("parent") or "") for r in sub_rows}
    sub_keys = {r["key"] for r in sub_rows}
    refs: List[str] = list(plan["places"])

    def add(*names: str) -> None:
        for name in names:
            if name not in refs and not (name == "unload" and "unload_meat" in refs):
                refs.insert(len(refs) - 1 if refs and refs[-1] == "night" else len(refs), name)

    if "1" in flows:
        add("counter")
    if has_weighed and "counter_scale" not in refs:
        add("counter_scale")
    if "2" in flows:
        add("table", "kitchen")
    if "3" in flows and cats & set(CHAIR_CATEGORIES) and not sub_keys & set(PRIVATE_SUBS):
        add("chair")
    if "4" in flows and cats & set(BAY_CATEGORIES):
        add("bay")
    if "5" in flows and "fitness" in cats:
        add("floor")
    if "6" in flows:
        add("door", "counter")
    if "7" in flows:
        add("floor")
    if "8" in flows:
        add("floor", "queue")
    if "9" in flows:
        add("queue")
    add("staff", "drawer")
    no_guess = bool(flows & set(NO_GUESS_FLOWS) or cats & set(NO_GUESS_CATEGORIES))
    private = bool(plan.get("private_rooms") or "9" in flows or sub_keys & set(PRIVATE_SUBS)
                   or ("3" in flows and "beauty" in cats))
    if not no_guess and not private:
        add("counter_bill")
    places = [_place(ref, plan) for ref in refs]
    # Owner 2026-12-22 (design kit-camera-tasks): this kit's own camera tasks beside today's places, never instead.
    from app.services import camera_tasks

    tasks = camera_tasks.tasks_for(subs or (), [p["key"] for p in places], no_guess=no_guess, private_rooms=private)
    return {"kind": kind if kind in PLANS else "general", "places": places, "tasks": tasks,
            "private_rooms": private, "no_guess": no_guess,
            "scale_max_kg": int(plan.get("scale_max_kg") or SCALE_MAX_KG),
            "pieces": [dict(p) for p in PIECES]}


def _unit(value: Any) -> Optional[float]:
    try:
        v = float(value)
    except (TypeError, ValueError):
        return None
    if v != v:  # NaN
        return None
    return round(min(1.0, max(0.0, v)), 4)


def clean_guess(payload: Any, place_keys: Sequence[str]) -> Dict[str, Any]:
    """The AI's guess, kept to the plan's places and to numbers between 0 and 1. Anything else becomes null."""
    data = payload if isinstance(payload, dict) else {}
    place = str(data.get("place") or "").strip().lower()
    out: Dict[str, Any] = {"place": place if place in place_keys else None, "line": None, "inside": None,
                           "display": None}
    line = data.get("line")
    if isinstance(line, list) and len(line) == 4:
        pts = [_unit(v) for v in line]
        if None not in pts and (abs(pts[0] - pts[2]) + abs(pts[1] - pts[3])) >= 0.1:
            out["line"] = pts
            out["inside"] = "b" if str(data.get("inside") or "").lower() == "b" else "a"
    for name, least in (("display", 0.02), ("handover", 0.1), ("pin", 0.02)):
        box = data.get(name)
        out.setdefault(name, None)
        if isinstance(box, list) and len(box) == 4:
            b = [_unit(v) for v in box]
            if None not in b and b[2] > b[0] + least and b[3] > b[1] + least:
                out[name] = b
    return out


def clean_kg(payload: Any, decimals: int) -> Optional[float]:
    """The weight the AI copied from a display. A real shop photo of 3.605 kg came back as 36.95 (2026-12-23), so the
    point is never the AI's word alone: [decimals] = how many digits this scale shows after its point (the owner said
    it at setup). Another count is not trusted (None, never a weight ten times too big); a missing point is put back
    from it, the same rule as the phone's own reader."""
    data = payload if isinstance(payload, dict) else {}
    raw = data.get("shown")
    text = raw.strip() if isinstance(raw, str) else ""
    if not re.fullmatch(r"\d{1,6}(\.\d{1,4})?", text):
        return None
    _, point, after = text.partition(".")
    if point and len(after) != decimals:
        return None
    kg = float(text) if point else int(text) / (10 ** decimals)
    return round(kg, 3) if 0.05 <= kg <= 500 else None


def alarm_text(cam_name: str, at: datetime) -> Dict[str, str]:
    when = at.astimezone(IST).strftime("%I:%M %p").lstrip("0")
    cam = cam_name or "కెమెరా"
    return {"title": "కెమెరా కళ్ళు · రాత్రి కాపలా",
            "text": f"{cam} దగ్గర కదలిక, {when}. Camera eyes: movement at {cam}, {when}."}


def kind_text(kind: str, cam_name: str, at: datetime) -> Dict[str, str]:
    """Fixed words per alarm kind (never free text from the phone)."""
    if kind not in ("herd_missing", "birth", "sound"):
        return alarm_text(cam_name, at)
    when = at.astimezone(IST).strftime("%I:%M %p").lstrip("0")
    cam = cam_name or "కెమెరా"
    if kind == "herd_missing":
        return {"title": "కెమెరా కళ్ళు · పశువుల లెక్క",
                "text": f"పశువులు అన్నీ తిరిగి రాలేదు ({cam}), {when}. "
                        f"Camera eyes: not all the animals are back ({cam}), {when}."}
    if kind == "birth":
        return {"title": "కెమెరా కళ్ళు · ఈనే సమయం",
                "text": f"{cam} దగ్గర ఒక జంతువు చాలా అశాంతిగా ఉంది, ఈనే సమయం కావచ్చు, {when}. "
                        f"Camera eyes: an animal at {cam} is very restless, it may be close to giving birth, {when}."}
    return {"title": "కెమెరా కళ్ళు · శబ్దం",
            "text": f"{cam} దగ్గర అద్దం పగిలిన లేదా అలారం శబ్దం, {when}. "
                    f"Camera eyes: glass breaking or an alarm sound at {cam}, {when}."}


def rush_text(people: int, at: datetime) -> Dict[str, str]:
    """Fixed words for a rush seen by a phone that records in the shop (the count only, never free text)."""
    when = at.astimezone(IST).strftime("%I:%M %p").lstrip("0")
    return {"title": "కెమెరా కళ్ళు · రద్దీ",
            "text": f"షాప్‌లో రద్దీ: ఒకేసారి {people} మంది ఉన్నారు (ఫోన్ వీడియో), {when}. "
                    f"Camera eyes: a rush at the shop, {people} people at once (phone video), {when}."}


def down_text(at: datetime) -> Dict[str, str]:
    when = at.astimezone(IST).strftime("%I:%M %p").lstrip("0")
    return {"title": "కెమెరా కళ్ళు · రాత్రి కాపలా",
            "text": f"కెమెరా phone ఆగిపోయింది లేదా DVR కనిపించడం లేదు, {when}. "
                    f"Camera eyes: the camera phone stopped or cannot see the DVR, {when}."}


class CameraEyes:
    def __init__(self, db_path: str, store: Any) -> None:
        self.db_path = db_path
        self.store = store
        with self._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            # event clips (2026-12-22): older databases get the day's event-picture count
            cols = {r[1] for r in conn.execute("PRAGMA table_info(camera_eye_usage)").fetchall()}
            if "events" not in cols:
                add_column(conn, "ALTER TABLE camera_eye_usage ADD COLUMN events INTEGER NOT NULL DEFAULT 0")
            if "says" not in cols:
                add_column(conn, "ALTER TABLE camera_eye_usage ADD COLUMN says INTEGER NOT NULL DEFAULT 0")
            if "clips" not in cols:
                add_column(conn, "ALTER TABLE camera_eye_usage ADD COLUMN clips INTEGER NOT NULL DEFAULT 0")
            if "views" not in cols:
                add_column(conn, "ALTER TABLE camera_eye_usage ADD COLUMN views INTEGER NOT NULL DEFAULT 0")
            for name in ("lives", "orders", "watches", "reads"):
                if name not in cols:
                    add_column(conn, f"ALTER TABLE camera_eye_usage ADD COLUMN {name} INTEGER NOT NULL DEFAULT 0")
            for statement in camera_plan_look.SCHEMA:
                conn.execute(statement)

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=30)
        conn.row_factory = sqlite3.Row
        return conn

    # ---------------------------------------------------------------------------------------------- who may
    def _role(self, business_id: str, user: str, permission: str = "view") -> str:
        with self.store._connect() as conn:
            return self.store._require(conn, business_id, user, permission)

    def _reader(self, business_id: str, user: str) -> str:
        role = self._role(business_id, user)
        if role not in READERS:
            raise EyesError(403, "permission", "Only the owner or a manager sees camera eyes.")
        return role

    def _device(self, business_id: str, user: str, secret: Optional[str]) -> sqlite3.Row:
        """A call from the shop's registered camera phone: the right secret AND a member who is still in the shop."""
        self._role(business_id, user)
        if not secret:
            raise EyesError(403, "device", "This phone is not the shop's camera phone.")
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM camera_eye_devices WHERE business_id = ?", (business_id,)).fetchone()
        if row is None or not secrets.compare_digest(row["secret_hash"], _hash(secret)):
            raise EyesError(403, "device", "This phone is not the shop's camera phone.")
        return row

    def _shape(self, business_id: str) -> Dict[str, Any]:
        """The business's kind + kit flows + kit sub-categories + whether it sells by kg / g (decides the places)."""
        with self.store._connect() as conn:
            row = self.store._business_row(conn, business_id)
            try:
                kit = self.store._kit(conn, business_id, row["template"] or "")
            except Exception:
                kit = {}
            weighed = conn.execute("SELECT 1 FROM pos_products WHERE business_id = ? AND active = 1 AND unit IN ('kg', 'g')"
                                   " LIMIT 1", (business_id,)).fetchone() is not None
        kind = str(kit.get("kind") or "")
        kind = kind if kind in PLANS else (row["template"] if row["template"] in PLANS else "general")
        return {"kind": kind, "flows": list(kit.get("flows") or []), "subs": list(kit.get("subs") or []),
                "weighed": weighed}

    def _kind(self, business_id: str) -> str:
        return self._shape(business_id)["kind"]

    def _plan(self, business_id: str) -> Dict[str, Any]:
        shape = self._shape(business_id)
        return plan_for(shape["kind"], shape["flows"], shape["subs"], shape["weighed"])

    def _night_hours(self, business_id: str) -> Dict[str, str]:
        start, source = None, "default"
        with self._connect() as conn:
            try:
                row = conn.execute("SELECT hhmm FROM pos_closing_time WHERE business_id = ?", (business_id,)).fetchone()
            except sqlite3.OperationalError:
                row = None
        if row and _hhmm(row["hhmm"]):
            start, source = _hhmm(row["hhmm"]), "closing_time"
        return {"from": start or DEFAULT_NIGHT[0], "to": DEFAULT_NIGHT[1], "source": source}

    # ---------------------------------------------------------------------------------------------- plan
    def plan(self, business_id: str, user: str) -> Dict[str, Any]:
        self._reader(business_id, user)
        out = self._plan(business_id)
        out["night"] = self._night_hours(business_id)
        out["business_day"] = business_day(out["night"]["from"], out["night"]["to"], _now())
        out["server_time"] = _iso(_now())
        with self._connect() as conn:
            dev = conn.execute("SELECT created_at, last_seen, guard_from, guard_to FROM camera_eye_devices"
                               " WHERE business_id = ?", (business_id,)).fetchone()
        out["device"] = dict(dev) if dev else None
        out["listening"] = self._listens(business_id, user)
        # the one plan card (owner 2026-12-22): what a camera here may be given, and whether a shop plan decides it
        out["plan_options"] = camera_plan_look.options(out)
        out["shop_plan"] = camera_plan_look.plan_name(self.db_path, business_id)
        with self.store._connect() as conn:
            out["tables"] = [{"id": r["id"], "name": r["name"]} for r in conn.execute(
                "SELECT id, name FROM pos_tables WHERE business_id = ? AND active = 1 ORDER BY area, name LIMIT 200",
                (business_id,))] if _has(conn, "pos_tables") else []
            # price per kg / g, so a sale with no bill shows its rough amount (owner's yes / no needs the rupees)
            out["products_kg"] = [{"id": r["id"], "name": r["name"], "unit": r["unit"],
                                   "price_paise": int(r["price_paise"] or 0)} for r in conn.execute(
                "SELECT id, name, unit, price_paise FROM pos_products WHERE business_id = ? AND active = 1"
                " AND unit IN ('kg', 'g')"
                " ORDER BY name LIMIT 100", (business_id,))]
        return out

    # ---------------------------------------------------------------------------------------------- device
    def register_device(self, business_id: str, user: str, push_token: str = "", kid: str = "") -> Dict[str, Any]:
        """This phone becomes the shop's camera phone (a new one replaces the old: the old secret stops working)."""
        self._reader(business_id, user)
        secret = secrets.token_urlsafe(32)
        with self._connect() as conn:
            conn.execute("INSERT INTO camera_eye_devices (business_id, secret_hash, kid, push_token, created_at,"
                         " last_seen) VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(business_id) DO UPDATE SET"
                         " secret_hash = excluded.secret_hash, kid = excluded.kid, push_token = excluded.push_token,"
                         " created_at = excluded.created_at, last_seen = excluded.last_seen, guard_from = NULL,"
                         " guard_to = NULL, down_sent_night = ''",
                         (business_id, _hash(secret), str(kid or "")[:32], str(push_token or "")[:400],
                          _iso(_now()), _iso(_now())))
        return {"secret": secret, "server_time": _iso(_now())}

    def alive(self, business_id: str, user: str, secret: Optional[str], guard_from: Optional[str] = None,
              guard_to: Optional[str] = None, push_token: Optional[str] = None) -> Dict[str, Any]:
        self._device(business_id, user, secret)
        gf, gt = self._clean_moment(guard_from), self._clean_moment(guard_to)
        if gf and gt and gt <= gf:
            gf = gt = None
        with self._connect() as conn:
            conn.execute("UPDATE camera_eye_devices SET last_seen = ?, guard_from = ?, guard_to = ?"
                         + (", push_token = ?" if push_token else "") + " WHERE business_id = ?",
                         (_iso(_now()), gf, gt, *( [str(push_token)[:400]] if push_token else []), business_id))
        return {"server_time": _iso(_now())}

    @staticmethod
    def _clean_moment(value: Optional[str]) -> Optional[str]:
        if not value:
            return None
        try:
            at = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
        except ValueError:
            return None
        if at.tzinfo is None:
            at = at.replace(tzinfo=IST)
        now = _now()
        if not (now - timedelta(days=1) <= at <= now + timedelta(days=2)):
            return None
        return _iso(at)

    # ---------------------------------------------------------------------------------------------- relay
    def relay_put(self, business_id: str, user: str, secret: Optional[str], box: str,
                  push: Any = None, news: bool = False, hint: Optional[str] = None) -> Dict[str, Any]:
        """Keep ONE sealed box (the server cannot open it). ``news`` = it holds an arrival or night event: the
        readers get at most one tray line an hour."""
        self._device(business_id, user, secret)
        text = str(box or "")
        if not text or len(text) > MAX_BOX_CHARS or not re.fullmatch(r"[A-Za-z0-9_\-.:=]+", text):
            raise EyesError(422, "box", "The sealed box is not valid.")
        now = _now()
        with self._connect() as conn:
            cur = conn.execute("INSERT INTO camera_eye_relay (business_id, box, created_at, expires_at)"
                               " VALUES (?, ?, ?, ?)", (business_id, text, _iso(now),
                                                         _iso(now + timedelta(days=BOX_DAYS))))
            box_id = int(cur.lastrowid)
            extra = conn.execute("SELECT COUNT(*) FROM camera_eye_relay WHERE business_id = ?",
                                 (business_id,)).fetchone()[0] - MAX_BOXES
            if extra > 0:
                conn.execute("DELETE FROM camera_eye_relay WHERE id IN (SELECT id FROM camera_eye_relay WHERE"
                             " business_id = ? ORDER BY id LIMIT ?)", (business_id, extra))
            conn.execute("UPDATE camera_eye_devices SET last_seen = ? WHERE business_id = ?", (_iso(now), business_id))
        hint = hint if hint in HINTS else None
        if hint in ("counter_wait", "arrival") and not self._trial_quiet(business_id):
            try:  # camera jobs (owner 2026-12-18): routing ON -> the work goes to the job's people instead
                from app.services.camera_jobs import CameraJobs

                if CameraJobs(self.db_path, self.store).signal(business_id, hint, push):
                    return {"id": box_id, "server_time": _iso(now)}
            except Exception:
                pass
        if (news or hint) and push is not None and not self._trial_quiet(business_id):
            # A hint picks fixed words and its own once-a-day / once-an-hour key; the box itself stays sealed.
            if hint:
                te, en = HINTS[hint]
                stamp = now.astimezone(IST).strftime("%Y%m%d" if hint in DAY_HINTS else "%Y%m%d%H")
                if hint == "blind":  # a second camera a quarter of an hour later is news too
                    stamp += str(now.minute // 10)
                title, body, key = "కెమెరా కళ్ళు", f"{te}. {en}.", f"camera_eyes:{hint}:{business_id}:{stamp}"
            else:
                hour = now.astimezone(IST).strftime("%Y%m%d%H")
                title, body = "కెమెరా కళ్ళు", "కొత్త లెక్క వచ్చింది. Camera eyes: new counts."
                key = f"camera_eyes:box:{business_id}:{hour}"
            for reader in self._readers(business_id):
                try:
                    push.notify_async(reader, title=title, body=body, route=f"/pos/{business_id}/camera-eyes",
                                      event_key=key)
                except Exception:
                    pass
        return {"id": box_id, "server_time": _iso(now)}

    def relay_get(self, business_id: str, user: str, after: int = 0, limit: int = 200) -> Dict[str, Any]:
        """Boxes newer than this phone's own cursor. Nothing is deleted on read (2 owner phones both get them)."""
        self._reader(business_id, user)
        limit = max(1, min(int(limit or 200), 500))
        now = _iso(_now())
        with self._connect() as conn:
            rows = conn.execute("SELECT id, box, created_at FROM camera_eye_relay WHERE business_id = ? AND id > ?"
                                " AND expires_at > ? ORDER BY id LIMIT ?",
                                (business_id, max(0, int(after or 0)), now, limit)).fetchall()
            oldest = conn.execute("SELECT MIN(id) FROM camera_eye_relay WHERE business_id = ?",
                                  (business_id,)).fetchone()[0]
        boxes = [{"id": int(r["id"]), "box": r["box"], "at": r["created_at"]} for r in rows]
        return {"boxes": boxes, "last": boxes[-1]["id"] if boxes else max(0, int(after or 0)),
                "more": len(boxes) == limit,
                # the phone's cursor fell behind the kept boxes: some were dropped (expired / over the cap)
                "gap": bool(after and oldest and int(oldest) > int(after) + 1)}

    # ---------------------------------------------------------------------------------------------- night
    def _owner(self, business_id: str) -> str:
        with self.store._connect() as conn:
            return str(self.store._business_row(conn, business_id)["owner_user_id"])

    def _readers(self, business_id: str) -> List[str]:
        out = [self._owner(business_id)]
        with self.store._connect() as conn:
            for r in conn.execute("SELECT app_user_id FROM pos_members WHERE business_id = ? AND active = 1 AND"
                                  " role IN ('owner', 'manager') AND app_user_id IS NOT NULL", (business_id,)):
                if r["app_user_id"] and r["app_user_id"] not in out:
                    out.append(r["app_user_id"])
        return out

    def _listens(self, business_id: str, user: str) -> bool:
        with self._connect() as conn:
            row = conn.execute("SELECT on_ FROM camera_eye_listeners WHERE business_id = ? AND listener = ?",
                               (business_id, user)).fetchone()
        if row is not None:
            return bool(row["on_"])
        return user == self._owner(business_id)  # default: the owner hears night alarms, managers say yes themselves

    def listeners(self, business_id: str) -> List[str]:
        return [u for u in self._readers(business_id) if self._listens(business_id, u)]

    def listen(self, business_id: str, user: str, on: bool) -> Dict[str, Any]:
        self._reader(business_id, user)
        with self._connect() as conn:
            conn.execute("INSERT INTO camera_eye_listeners (business_id, listener, on_) VALUES (?, ?, ?)"
                         " ON CONFLICT(business_id, listener) DO UPDATE SET on_ = excluded.on_",
                         (business_id, user, 1 if on else 0))
        return {"listening": bool(on)}

    def quiet(self, business_id: str, user: str) -> Dict[str, Any]:
        """"ఈ రాత్రికి వద్దు": no more alarms this night for the shop."""
        self._reader(business_id, user)
        day = night_day(_now())
        with self._connect() as conn:
            conn.execute("INSERT OR IGNORE INTO camera_eye_quiet (business_id, night_day) VALUES (?, ?)",
                         (business_id, day))
        return {"quiet_night": day}

    def alerts(self, business_id: str, user: str, days: int = 7) -> Dict[str, Any]:
        self._reader(business_id, user)
        since = (_now() - timedelta(days=max(1, min(days, 30)))).date().isoformat()
        with self._connect() as conn:
            rows = conn.execute("SELECT id, cam_name, at, night_day, kind FROM camera_eye_alerts WHERE business_id = ?"
                                " AND night_day >= ? ORDER BY at DESC LIMIT 100", (business_id, since)).fetchall()
            quiet = conn.execute("SELECT 1 FROM camera_eye_quiet WHERE business_id = ? AND night_day = ?",
                                 (business_id, night_day(_now()))).fetchone()
        return {"alerts": [dict(r) for r in rows], "quiet_tonight": bool(quiet)}

    def _send_alarm(self, business_id: str, push: Any, alert_id: str, text: Dict[str, str],
                    skip_token: str) -> int:
        sent = 0
        if push is None:
            return 0
        route = f"/pos/{business_id}/camera-eyes"
        for user in self.listeners(business_id):
            try:
                sent += int(push.send_data(user, data={"type": "alarm", "title": text["title"], "text": text["text"],
                                                       "route": route},
                                           event_key=f"camera_alarm:{alert_id}", ttl_seconds=600,
                                           exclude_tokens=[skip_token] if skip_token else []) or 0)
            except Exception:
                pass
        return sent

    def alert(self, business_id: str, user: str, secret: Optional[str], cam_name: str,
              push: Any = None, kind: str = "motion") -> Dict[str, Any]:
        """Something the camera phone saw or heard. ONE alarm, within that kind's caps. ``motion`` = movement while
        the shop is closed (quiet tonight stops it); camera AI adds herd_missing / birth / sound."""
        device = self._device(business_id, user, secret)
        kind = kind if kind in ALERT_KINDS else "motion"
        cap, gap = ALERT_KINDS[kind]
        now = _now()
        day = night_day(now)
        name = re.sub(r"\s+", " ", str(cam_name or "")).strip()[:40]
        if self._trial_quiet(business_id):  # camera trial (owner 2026-12-18): no alerts from a trial's phone
            return {"sent": 0, "reason": "trial"}
        with self._connect() as conn:
            if kind == "motion" and conn.execute("SELECT 1 FROM camera_eye_quiet WHERE business_id = ? AND"
                                                 " night_day = ?", (business_id, day)).fetchone():
                return {"sent": 0, "reason": "quiet"}
            count = conn.execute("SELECT COUNT(*) FROM camera_eye_alerts WHERE business_id = ? AND night_day = ?"
                                 " AND kind = ?", (business_id, day, kind)).fetchone()[0]
            if count >= cap:
                return {"sent": 0, "reason": "night_cap"}
            if gap and conn.execute("SELECT 1 FROM camera_eye_alerts WHERE business_id = ? AND kind = ? AND at > ?",
                                    (business_id, kind, _iso(now - timedelta(minutes=gap)))).fetchone():
                return {"sent": 0, "reason": "too_soon"}
            alert_id = uuid.uuid4().hex
            conn.execute("INSERT INTO camera_eye_alerts (id, business_id, cam_name, at, night_day, kind)"
                         " VALUES (?, ?, ?, ?, ?, ?)", (alert_id, business_id, name, _iso(now), day, kind))
            conn.execute("UPDATE camera_eye_devices SET last_seen = ? WHERE business_id = ?", (_iso(now), business_id))
        sent = self._send_alarm(business_id, push, alert_id, kind_text(kind, name, now), device["push_token"])
        return {"sent": sent, "id": alert_id, "reason": "sent", "kind": kind}

    def own_alert(self, business_id: str, user: str, kind: str, people: int, push: Any = None,
                  skip_token: str = "") -> Dict[str, Any]:
        """A shop member's own phone, recording on the own-phone page, saw something worth one loud ASKODOX alarm
        (owner 2026-12-20: "అలర్ట్స్ వెంటనే మన ఫోన్‌కి ... కోడర్స్‌లోనే నోటిఫికేషన్"). No device secret: any member of
        the shop may record; fixed words only; capped per day and spaced; the recording phone itself is skipped."""
        self._role(business_id, user)
        if kind not in OWN_ALERT_KINDS:
            raise EyesError(400, "kind", "Unknown alert.")
        cap, gap = OWN_ALERT_KINDS[kind]
        people = max(1, min(int(people or 0), 500))
        now = _now()
        day = night_day(now)
        with self._connect() as conn:
            count = conn.execute("SELECT COUNT(*) FROM camera_eye_alerts WHERE business_id = ? AND night_day = ?"
                                 " AND kind = ?", (business_id, day, kind)).fetchone()[0]
            if count >= cap:
                return {"sent": 0, "reason": "day_cap"}
            if conn.execute("SELECT 1 FROM camera_eye_alerts WHERE business_id = ? AND kind = ? AND at > ?",
                            (business_id, kind, _iso(now - timedelta(minutes=gap)))).fetchone():
                return {"sent": 0, "reason": "too_soon"}
            alert_id = uuid.uuid4().hex
            conn.execute("INSERT INTO camera_eye_alerts (id, business_id, cam_name, at, night_day, kind)"
                         " VALUES (?, ?, ?, ?, ?, ?)", (alert_id, business_id, str(people), _iso(now), day, kind))
        sent = self._send_alarm(business_id, push, alert_id, rush_text(people, now), str(skip_token or "")[:400])
        return {"sent": sent, "id": alert_id, "reason": "sent", "kind": kind}

    def _trial_quiet(self, business_id: str) -> bool:
        """Camera trial (docs/designs/camera-trial 14.2): a camera phone registered after the shop's yes to a watching
        trial sends no tray lines or alarms; a phone the shop had before keeps its alarms."""
        from app.services.camera_trial import CameraTrial

        try:
            return CameraTrial(self.db_path, self.store).quiet(business_id)
        except Exception:
            return False

    def watch(self, push: Any = None) -> Dict[str, Any]:
        """Periodic: an ARMED camera phone that went quiet inside its guard hours -> ONE alarm a night; purge."""
        now = _now()
        now_iso = _iso(now)
        down = 0
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM camera_eye_devices WHERE guard_from IS NOT NULL AND guard_to IS NOT NULL"
                                " AND guard_from <= ? AND guard_to >= ?", (now_iso, now_iso)).fetchall()
        for row in rows:
            seen = row["last_seen"]
            day = night_day(now)
            if not seen or seen >= _iso(now - timedelta(minutes=DOWN_AFTER_MIN)) or row["down_sent_night"] == day:
                continue
            if self._trial_quiet(row["business_id"]):
                continue
            with self._connect() as conn:
                if conn.execute("SELECT 1 FROM camera_eye_quiet WHERE business_id = ? AND night_day = ?",
                                (row["business_id"], day)).fetchone():
                    continue
                conn.execute("UPDATE camera_eye_devices SET down_sent_night = ? WHERE business_id = ?",
                             (day, row["business_id"]))
                alert_id = uuid.uuid4().hex
                conn.execute("INSERT INTO camera_eye_alerts (id, business_id, cam_name, at, night_day, kind)"
                             " VALUES (?, ?, '', ?, ?, 'down')", (alert_id, row["business_id"], now_iso, day))
            self._send_alarm(row["business_id"], push, alert_id, down_text(now), row["push_token"])
            down += 1
        purged = self.purge()
        return {"down": down, **purged}

    def purge(self) -> Dict[str, int]:
        now = _now()
        with self._connect() as conn:
            boxes = conn.execute("DELETE FROM camera_eye_relay WHERE expires_at <= ?", (_iso(now),)).rowcount
            cut = (now - timedelta(days=ALERT_DAYS)).date().isoformat()
            alerts = conn.execute("DELETE FROM camera_eye_alerts WHERE night_day < ?", (cut,)).rowcount
            conn.execute("DELETE FROM camera_eye_table_calls WHERE day < ?", (cut,))
            conn.execute("DELETE FROM camera_eye_quiet WHERE night_day < ?", (cut,))
            conn.execute("DELETE FROM camera_eye_usage WHERE day < ?", (cut,))
            conn.execute("DELETE FROM camera_eye_account_usage WHERE day < ?", (cut,))
            conn.execute("DELETE FROM camera_plan_looks WHERE day < ?", (cut,))
            conn.execute("DELETE FROM camera_ai_costs WHERE day < ?",
                         ((now - timedelta(days=camera_plan_look.COST_DAYS)).date().isoformat(),))
        return {"boxes": boxes, "alerts": alerts}

    # ---------------------------------------------------------------------------------------------- phase 2: sales
    def _day_bounds(self, business_id: str, day: str) -> Tuple[str, str]:
        if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", str(day or "")):
            raise EyesError(400, "day", "Day must be YYYY-MM-DD.")
        return day, (datetime.fromisoformat(day) + timedelta(days=1)).date().isoformat()

    def weighed(self, business_id: str, user: str, day: str) -> Dict[str, Any]:
        """That day's weighed bill lines, for the owner phone to match against the camera's sales weighings
        (design F1). Cancelled bills come too (marked): their weighing happened, so it is not "missing a bill"."""
        self._reader(business_id, user)
        self._role(business_id, user, "reports")
        start, _ = self._day_bounds(business_id, day)
        lines: List[Dict[str, Any]] = []
        with self.store._connect() as conn:
            closed = conn.execute("SELECT 1 FROM pos_day_close WHERE business_id = ? AND local_date = ?",
                                  (business_id, start)).fetchone() is not None
            rows = conn.execute(
                "SELECT i.issued_at, i.status, i.client_txn_id, l.product_id, l.unit, l.qty_milli, l.weight"
                " FROM pos_invoices i JOIN pos_invoice_lines l ON l.invoice_id = i.id WHERE i.business_id = ?"
                " AND i.local_date = ? AND i.doc_kind = 'invoice' ORDER BY i.issued_at LIMIT 5000",
                (business_id, start)).fetchall()
        for r in rows:
            grams = _grams(r["unit"], r["qty_milli"], r["weight"])
            if grams is None:
                continue
            lines.append({"at": r["issued_at"], "kg": round(grams / 1000, 3), "product_id": r["product_id"] or "",
                          "cancelled": r["status"] == "cancelled", "txn": r["client_txn_id"] or ""})
        return {"day": start, "closed": closed, "lines": lines}

    def sales_bills(self, business_id: str, user: str, day: str, rows: Sequence[Dict[str, Any]]) -> Dict[str, Any]:
        """Bills for camera weighings the owner / manager said yes to, row by row with the way it was paid (design F1).
        Each bill: the item's own price and tax (the store works the total out), the weighing's own time (an offline
        bill, so hours and the day stay right), weight marked "camera estimate", fully paid by the chosen method."""
        self._reader(business_id, user)
        self._role(business_id, user, "sell")
        start, _ = self._day_bounds(business_id, day)
        if not rows or len(rows) > SALES_ROWS:
            raise EyesError(400, "rows", f"Send 1-{SALES_ROWS} weighings.")
        with self.store._connect() as conn:
            if conn.execute("SELECT 1 FROM pos_day_close WHERE business_id = ? AND local_date = ?",
                            (business_id, start)).fetchone():
                raise EyesError(409, "day_closed", "This day is closed. Camera weighings can no longer become bills.")
        made, already, failed = [], [], []
        for row in rows:
            key = re.sub(r"[^A-Za-z0-9_-]", "", str(row.get("key") or ""))[:40]
            if len(key) < 4:
                failed.append({"key": key, "reason": "key"})
                continue
            method = str(row.get("method") or "")
            if method not in ("cash", "upi"):
                failed.append({"key": key, "reason": "method"})
                continue
            try:
                kg = float(row.get("kg"))
            except (TypeError, ValueError):
                failed.append({"key": key, "reason": "kg"})
                continue
            if not (0.005 <= kg <= 1000):
                failed.append({"key": key, "reason": "kg"})
                continue
            at = self._clean_weigh_time(row.get("at"), start)
            if at is None:
                failed.append({"key": key, "reason": "at"})
                continue
            with self.store._connect() as conn:
                product = conn.execute("SELECT id, unit FROM pos_products WHERE id = ? AND business_id = ? AND active = 1",
                                       (str(row.get("product_id") or ""), business_id)).fetchone()
            if product is None or product["unit"] not in ("kg", "g"):
                failed.append({"key": key, "reason": "product"})
                continue
            grams = int(round(kg * 1000))
            gross = grams if product["unit"] == "kg" else grams * 1000
            data = {"client_txn_id": f"eyes-{key}", "offline": True, "issued_at": at,
                    "lines": [{"product_id": product["id"], "qty_milli": gross,
                               "weight": {"gross_milli": gross, "tare_milli": 0, "source": "camera"}}],
                    "pay_full_method": method, "notes": "కెమెరా కాటా (camera estimate)"}
            try:
                out = self.store.create_invoice(business_id, user, data)
            except Exception as error:  # PosError and friends: one row never stops the rest
                code = getattr(error, "code", "error")
                if code == "client_txn_id":
                    already.append(key)
                else:
                    failed.append({"key": key, "reason": str(code)[:40]})
                continue
            if out.get("replayed"):
                already.append(key)
            else:
                made.append({"key": key, "invoice_id": out.get("id"), "number": out.get("number")})
        return {"made": made, "already": already, "failed": failed}

    @staticmethod
    def _clean_weigh_time(value: Any, day: str) -> Optional[str]:
        try:
            at = datetime.fromisoformat(str(value or "").replace("Z", "+00:00"))
        except ValueError:
            return None
        if at.tzinfo is None:
            at = at.replace(tzinfo=IST)
        local = at.astimezone(IST)
        now = _now()
        if local > now or local < now - timedelta(days=6):
            return None
        if local.date().isoformat() != day:
            return None
        return local.isoformat(timespec="seconds")

    # ---------------------------------------------------------------------------------------------- phase 2: tables
    def _table_call(self, business_id: str, user: str, secret: Optional[str], table_id: str) -> None:
        self._device(business_id, user, secret)
        now = _now()
        day = now.date().isoformat()
        with self.store._connect() as conn:
            if not self.store.is_open(business_id):
                raise EyesError(409, "closed", "The business is not open.")
            if not _has(conn, "pos_tables") or conn.execute(
                    "SELECT 1 FROM pos_tables WHERE id = ? AND business_id = ? AND active = 1",
                    (table_id, business_id)).fetchone() is None:
                raise EyesError(404, "table", "Table not found.")
            since = (now - timedelta(days=TABLE_ORDERS_DAYS)).isoformat()
            orders = (_has(conn, "pos_orders") and conn.execute(
                "SELECT 1 FROM pos_orders WHERE business_id = ? AND table_id IS NOT NULL AND table_id != ''"
                " AND created_at > ? LIMIT 1", (business_id, since)).fetchone() is not None) or (
                _has(conn, "pos_desk_orders") and conn.execute(
                    "SELECT 1 FROM pos_desk_orders WHERE business_id = ? AND table_id IS NOT NULL AND table_id != ''"
                    " AND placed_at > ? LIMIT 1", (business_id, since)).fetchone() is not None)
            if not orders:
                raise EyesError(409, "no_table_orders", "This shop takes no table orders yet.")
        night = self._night_hours(business_id)
        begin, finish = guard_window(night["from"], night["to"], now)
        if begin <= now < finish:
            raise EyesError(409, "night", "The shop is closed for the night.")
        with self._connect() as conn:
            conn.execute("INSERT OR IGNORE INTO camera_eye_table_calls (business_id, table_id, day) VALUES (?, ?, ?)",
                         (business_id, table_id, day))
            n = conn.execute("SELECT n FROM camera_eye_table_calls WHERE business_id = ? AND table_id = ? AND day = ?",
                             (business_id, table_id, day)).fetchone()[0]
            if n >= TABLE_CALLS_A_DAY:
                raise EyesError(429, "daily_cap", "Today's limit for this table is reached.")
            conn.execute("UPDATE camera_eye_table_calls SET n = n + 1 WHERE business_id = ? AND table_id = ? AND day = ?",
                         (business_id, table_id, day))

    def _watch(self) -> Any:
        from app.services.pos_table_watch import PosTableWatch

        return PosTableWatch(self.store, clock=_now)

    def table_sat(self, business_id: str, user: str, secret: Optional[str], table_id: str) -> Dict[str, Any]:
        """The camera saw a free table become busy (the owner turned this on at setup): a sitting with source
        ``cam`` -- never within 15 minutes of the table's last turn (people leaving / cleaning)."""
        self._table_call(business_id, user, secret, table_id)
        changed = self._watch().sat(business_id, table_id, source="cam",
                                    quiet_minutes=TABLE_FREE_AFTER_TURN_MIN)
        return {"changed": bool(changed)}

    def table_left(self, business_id: str, user: str, secret: Optional[str], table_id: str) -> Dict[str, Any]:
        """The camera saw a table it had marked busy become free again with no order: ends ONLY a ``cam`` sitting
        (a customer's QR sitting is never ended by the camera)."""
        self._table_call(business_id, user, secret, table_id)
        return {"changed": bool(self._watch().cam_left(business_id, table_id))}

    # ---------------------------------------------------------------------------------------------- pictures
    def _use(self, business_id: str, user: str, what: str) -> None:
        day = _now().date().isoformat()
        cap = {"guesses": GUESSES_A_SHOP_DAY, "asks": ASKS_A_SHOP_DAY, "events": EVENTS_A_SHOP_DAY,
               "says": SAYS_A_SHOP_DAY, "clips": CLIPS_A_SHOP_DAY, "views": VIEWS_A_SHOP_DAY, "lives": LIVES_A_SHOP_DAY,
               "orders": ORDERS_A_SHOP_DAY, "watches": WATCHES_A_SHOP_DAY, "reads": READS_A_SHOP_DAY}[what]
        with self._connect() as conn:
            conn.execute("INSERT OR IGNORE INTO camera_eye_usage (business_id, day) VALUES (?, ?)", (business_id, day))
            used = conn.execute(f"SELECT {what} FROM camera_eye_usage WHERE business_id = ? AND day = ?",
                                (business_id, day)).fetchone()[0]
            if used >= cap:
                raise EyesError(429, "daily_cap", "Today's limit for this is reached. Tomorrow again.")
            if what == "guesses":
                who = _hash("camera-eyes:" + user)
                conn.execute("INSERT OR IGNORE INTO camera_eye_account_usage (who, day) VALUES (?, ?)", (who, day))
                mine = conn.execute("SELECT guesses FROM camera_eye_account_usage WHERE who = ? AND day = ?",
                                    (who, day)).fetchone()[0]
                if mine >= GUESSES_AN_ACCOUNT_DAY:
                    raise EyesError(429, "daily_cap", "Today's limit for this is reached. Tomorrow again.")
                conn.execute("UPDATE camera_eye_account_usage SET guesses = guesses + 1 WHERE who = ? AND day = ?",
                             (who, day))
            conn.execute(f"UPDATE camera_eye_usage SET {what} = {what} + 1 WHERE business_id = ? AND day = ?",
                         (business_id, day))

    def _unuse(self, business_id: str, what: str) -> None:
        """The AI was busy: that was no look, tomorrow's count must not suffer for it."""
        with self._connect() as conn:
            conn.execute(f"UPDATE camera_eye_usage SET {what} = MAX(0, {what} - 1) WHERE business_id = ? AND day = ?",
                         (business_id, _now().date().isoformat()))

    @staticmethod
    def _picture(picture: bytes) -> None:
        if not picture or len(picture) > MAX_PICTURE_BYTES:
            raise EyesError(422, "picture", "Picture could not be read.")

    def _ask(self, business_id: str, way: str, images: Any, pictures: Sequence[Tuple[bytes, str]], prompt: str,
             think: bool = True) -> Any:
        """One AI look for this shop, written into the camera cost book. {} when the AI gave nothing. ``think`` False = the
        person is waiting in front of the live picture (only the live look; the others were measured as they are)."""
        with ai_usage_meter.collect() as rows:
            try:
                payload, _ = images.analyze_with_prompt([(d, m or "image/jpeg") for d, m in pictures], prompt,
                                                        max_models=1, allow_second_provider=False, fast=True,
                                                        **({} if think else {"think": False}))
            except Exception:
                payload = {}
        camera_plan_look.note_cost(self.db_path, business_id, way, _now().date().isoformat(), rows)
        return _json(payload)

    def plan_look(self, business_id: str, user: str, cams: Sequence[Dict[str, Any]], images: Any, *, setup: str,
                  given: Sequence[str] = (), moved: bool = False) -> Dict[str, Any]:
        """The one plan card: one blurred picture of each camera -> which of this shop's tasks it fits. Pictures dropped.
        cams: [{no, picture, mime, picked}] (``picked`` = the owner himself chose this camera to be looked at)."""
        self._role(business_id, user, "reports")
        nos = [int(c["no"]) for c in cams]
        setup = camera_plan_look.clean_setup(setup)
        if not nos or len(nos) > camera_plan_look.CAMS_A_CALL or len(set(nos)) != len(nos) or not setup:
            raise EyesError(422, "cams", "These cameras could not be read.")
        plan = self._plan(business_id)
        if plan["no_guess"]:
            raise EyesError(403, "no_guess", "In this business the camera boxes are placed by hand.")
        if plan.get("private_rooms") and not all(c.get("picked") is True for c in cams):
            raise EyesError(403, "pick_cameras", "Choose the hall, counter or door cameras first.")
        if any(not c["picture"] or len(c["picture"]) > camera_plan_look.MAX_LOOK_BYTES for c in cams):
            raise EyesError(422, "picture", "Picture could not be read.")
        opts = camera_plan_look.options(plan)
        if images is None:
            return {"cams": camera_plan_look.clean_look({}, nos, opts), "read": False}
        with self._connect() as conn:
            if not camera_plan_look.take(conn, business_id, _hash("camera-eyes:" + user), _now().date().isoformat(), setup,
                                         nos, moved):
                raise EyesError(429, "daily_cap", "Today's limit for this is reached. Tomorrow again.")
        payload = self._ask(business_id, "plan_look", images, [(c["picture"], c.get("mime") or "") for c in cams],
                            camera_plan_look.prompt_for(len(nos), opts, given))
        read = isinstance(payload, dict) and isinstance(payload.get("cams"), list) and bool(payload["cams"])
        return {"cams": camera_plan_look.clean_look(payload, nos, opts), "read": read}

    def say(self, business_id: str, user: str, words: str, writer: Any) -> Dict[str, Any]:
        """The owner says what a camera must do -> the ONE job of this shop that does it (owner 2026-12-25). Nothing is
        switched on here and the words are not kept."""
        self._reader(business_id, user)
        words = " ".join(str(words or "").split())[:camera_plan_look.SAY_CHARS]
        if not words:
            raise EyesError(422, "words", "Say what the camera should do.")
        opts = camera_plan_look.sayable(self._plan(business_id))
        if writer is None:
            return camera_plan_look.clean_say("", opts)
        self._use(business_id, user, "says")
        with ai_usage_meter.collect() as rows:
            try:
                raw = writer(camera_plan_look.say_prompt(words, opts))
            except Exception:
                raw = ""
        camera_plan_look.note_cost(self.db_path, business_id, "say", _now().date().isoformat(), rows)
        return camera_plan_look.clean_say(raw, opts)

    def clip_look(self, business_id: str, user: str, pictures: Sequence[Tuple[bytes, str]], times: Sequence[int],
                  seconds: int, images: Any) -> Dict[str, Any]:
        """The stills of ONE recorded video (faces blurred on the phone) -> what happened in it (owner 2026-12-25). The
        owner or a manager; never where children / patients / private rooms are. Pictures dropped."""
        from app.services import camera_clip_look

        self._reader(business_id, user)
        if (not pictures or len(pictures) > camera_clip_look.PICTURES or len(times) != len(pictures)
                or list(times) != sorted(times) or any(not d or len(d) > camera_clip_look.MAX_BYTES for d, _ in pictures)):
            raise EyesError(422, "picture", "The video's pictures could not be read.")
        plan = self._plan(business_id)
        if plan["no_guess"] or plan.get("private_rooms"):
            raise EyesError(403, "no_guess", "In this business no camera picture goes to an AI.")
        opts = camera_plan_look.options(plan)
        if images is None:
            return camera_clip_look.clean({}, times, opts)
        self._use(business_id, user, "clips")
        out = camera_clip_look.clean(
            self._ask(business_id, "clip", images, pictures, camera_clip_look.prompt_for(times, seconds, opts)), times, opts)
        print(f"ASKODOX CLIP LOOK: pictures={len(pictures)} seconds={seconds} read={out['read']} "
              f"moments={len(out['moments'])} jobs={len(out['jobs'])} kind={out['kind']}", flush=True)
        return out

    def view_look(self, business_id: str, user: str, picture: bytes, mime: str, want: str, images: Any) -> Dict[str, Any]:
        """The picture of a phone just stood somewhere (faces blurred on the phone) -> what it sees, can and cannot catch
        from there, and whether the wanted work (a key of this shop's list) fits (owner 2026-12-25). Picture dropped."""
        from app.services import camera_view

        self._role(business_id, user, "reports")
        self._picture(picture)
        plan = self._plan(business_id)
        if plan["no_guess"] or plan.get("private_rooms"):
            raise EyesError(403, "no_guess", "In this business no camera picture goes to an AI.")
        job = next((o for o in camera_plan_look.options(plan) if o["key"] == want), None) if want else None
        if want and job is None:
            raise EyesError(422, "want", "This camera work is not on this shop's list.")
        if images is None:
            return camera_view.clean({}, job)
        self._use(business_id, user, "views")
        out = camera_view.clean(self._ask(business_id, "view", images, [(picture, mime)], camera_view.prompt_for(job)), job)
        print(f"ASKODOX CAMERA VIEW: want={want or '-'} read={out['read']} fits={out['fits']} found={out['found']} "
              f"moves={','.join(out['moves']) or '-'}", flush=True)
        return out

    def live_look(self, business_id: str, user: str, picture: bytes, mime: str, want: str, images: Any,
                  marks: Sequence[Dict[str, Any]] = ()) -> Dict[str, Any]:
        """The live look (owner 2026-12-27): ONE picture of what he shows right now (faces blurred on the phone) -> where the
        things of this kind of shop are, what to ask and what to do. ASKODOX pays (capped). Picture dropped."""
        from app.services import camera_live_look

        plan = self._open_shop(business_id, user)
        self._picture(picture)
        rows = camera_live_look.things_of(plan)
        if images is None:
            return camera_live_look.clean({}, rows)
        self._use(business_id, user, "lives")
        out = camera_live_look.clean(
            self._ask(business_id, "live", images, [(picture, mime)], camera_live_look.prompt_for(rows, want, marks), think=False), rows,
            [int(m["n"]) for m in marks])
        if not out["read"]:
            self._unuse(business_id, "lives")
        print("ASKODOX LIVE LOOK: read=%s dark=%s %s others=%d" % (
            out["read"], out["dark"], " ".join(f"{p['key']}={p['state']}{'' if p['sure'] else '?'}" for p in out["places"]
                                               if p["box"]) or "-", len(out["things"])), flush=True)
        return out

    # ONE SCREEN (owner 2026-12-28, docs/designs/live-camera/one_screen.md): he speaks to the live camera, it watches and reads
    def _open_shop(self, business_id: str, user: str) -> Dict[str, Any]:
        """The owner or a manager, and a kind of shop whose pictures may go to an AI."""
        self._reader(business_id, user)
        plan = self._plan(business_id)
        if plan["no_guess"] or plan.get("private_rooms"):
            raise EyesError(403, "no_guess", "In this business no camera picture goes to an AI.")
        return plan

    def live_order(self, business_id: str, user: str, words: str, marks: Sequence[Dict[str, Any]], orders: Sequence[Dict[str, Any]],
                   facts: Sequence[str], asked: str, about: int, writer: Any, changing: str = "", sums: bool = False,
                   talk: Sequence[Dict[str, Any]] = (), picture: bytes = b"", images: Any = None) -> Dict[str, Any]:
        """What he said to the live camera -> names put right, orders for it, or an answer to whatever he asked. ``picture`` = what
        the camera saw when he spoke (faces blurred on the phone); neither it nor the words are kept."""
        from app.services import camera_live_look, camera_live_order as lo

        plan = self._open_shop(business_id, user)
        words = " ".join(str(words or "").split())[:lo.WORDS]
        if not words:
            raise EyesError(422, "words", "Say what the camera should do.")
        things = camera_live_look.things_of(plan)
        if picture:
            self._picture(picture)
        if writer is None and (images is None or not picture):
            return lo.clean_order(None, marks, [], [])
        self._use(business_id, user, "orders")

        def answer(seen: bool) -> Dict[str, Any]:
            def ask(prompt: str) -> Any:
                if seen:
                    return self._ask(business_id, "live_order", images, [(picture, "image/jpeg")], prompt, think=False)
                with ai_usage_meter.collect() as rows:
                    try:
                        raw = writer(prompt)
                    except Exception:
                        raw = ""
                camera_plan_look.note_cost(self.db_path, business_id, "live_order", _now().date().isoformat(), rows)
                return raw

            return lo.understood(ask, lo.order_prompt(words, marks, orders, facts, asked, things, about, changing, talk, seen), marks, [str(o.get("id") or "") for o in orders], [t["key"] for t in things], words,
                                  [f"{(o.get('calc') or {}).get('f') or ''} {(o.get('calc') or {}).get('only_if') or ''}" for o in orders], sums, seen, [str(t.get(k) or "") for t in talk for k in ("he", "you")], facts)

        seen = bool(picture) and images is not None
        out = answer(seen)
        if seen and not out["read"] and writer is not None:
            out = answer(False)  # the one who looks was busy: the words alone are still understood
        if not out["read"]:
            self._unuse(business_id, "orders")
        print("ASKODOX LIVE ORDER: read=%s seen=%s sums=%d yes=%s names=%d orders=%s stop=%d look=%s other=%s" % (
            out["read"], seen, sum(1 for o in out["orders"] if o.get("calc")), out["yes"], len(out["names"]), ",".join(o["kind"] for o in out["orders"]) or "-", len(out["stop"]), out["look"],
            out["not_camera"]), flush=True)
        return out

    def live_watch(self, business_id: str, user: str, pictures: Sequence[bytes], ago: Sequence[float], orders: Sequence[Dict[str, Any]],
                   marks: Sequence[Dict[str, Any]], told: Sequence[Dict[str, Any]], images: Any, people: Sequence[int] = (),
                   hand: Optional[bool] = None, wrong: Sequence[str] = ()) -> Dict[str, Any]:
        """Up to three pictures of the ordered spot, in time order (faces blurred on the phone) -> what happened there, what goes
        on now. Whatever is claimed is looked at a second time before he hears it. Pictures dropped."""
        from app.services import camera_live_order as lo

        self._open_shop(business_id, user)
        if (not pictures or len(pictures) > lo.PICTURES or len(ago) != len(pictures) or any(not p or len(p) > lo.MAX_BYTES for p in pictures)
                or list(ago) != sorted(ago, reverse=True) or not orders):
            raise EyesError(422, "picture", "The pictures could not be read.")
        if any(lo.about_looks(o.get("what")) or not str(o.get("what") or "").strip() for o in orders):
            raise EyesError(422, "order", "A camera does not tell who somebody is.")
        ids = [str(o.get("id") or "") for o in orders]
        if images is None:
            return lo.clean_watch(None, ids)
        self._use(business_id, user, "watches")
        out = lo.watch(lambda some, prompt: self._ask(business_id, "live_watch", images, [(p, "image/jpeg") for p in some], prompt, think=False),
                       pictures, ago, orders, marks, told, people, hand, wrong)
        if not out["read"]:
            self._unuse(business_id, "watches")
        print("ASKODOX LIVE WATCH: pictures=%d orders=%d read=%s hand=%s people=%s claimed=%d told=%d" % (
            len(pictures), len(orders), out["read"], hand, "/".join(str(n) for n in people) or "-", out.pop("claimed", 0), len(out["events"])), flush=True)
        return out

    def live_read(self, business_id: str, user: str, picture: bytes, mime: str, name: str, images: Any) -> Dict[str, str]:
        """One display the phone could not read itself -> its digits, or ''. Trusted only when two reads in a row agree (the
        phone compares). Picture dropped."""
        from app.services import camera_live_order as lo

        self._open_shop(business_id, user)
        self._picture(picture)
        if images is None:
            return {"shown": ""}
        self._use(business_id, user, "reads")
        shown = lo.clean_read(self._ask(business_id, "live_read", images, [(picture, mime)], lo.read_prompt(name), think=False))
        print(f"ASKODOX LIVE READ: read={bool(shown)}", flush=True)
        return {"shown": shown}

    def guess(self, business_id: str, user: str, picture: bytes, mime: str, images: Any) -> Dict[str, Any]:
        """ONE setup picture (faces blurred on the phone) -> which job this camera does. Picture dropped."""
        self._role(business_id, user, "reports")
        self._picture(picture)
        plan = self._plan(business_id)
        if plan["no_guess"] or plan.get("private_rooms"):
            # children / patients / private rooms: boxes are drawn by hand, no picture goes to an AI (design 0). A shop
            # with trial or treatment rooms too (owner 2026-12-22), until the owner can pick which cameras may be looked at.
            raise EyesError(403, "no_guess", "In this business the camera boxes are placed by hand.")
        keys = [p["key"] for p in plan["places"]]
        if images is None:
            return clean_guess({}, keys)
        self._use(business_id, user, "guesses")
        listing = "; ".join(f"{p['key']}: {p['what_en']}" for p in plan["places"])
        payload = self._ask(business_id, "guess", images, [(picture, mime)], GUESS_PROMPT % {"places": listing})
        return clean_guess(payload, keys)

    def event_look(self, business_id: str, user: str, secret: Optional[str], picture: bytes, mime: str,
                   images: Any, place: str = "", task: str = "") -> Dict[str, str]:
        """ONE picture of an event clip (faces + writing blurred on the phone) -> a short line on what happened.
        Camera phone only; never where children / patients / private rooms are. Picture dropped."""
        self._device(business_id, user, secret)
        self._picture(picture)
        plan = self._plan(business_id)
        if plan["no_guess"] or plan.get("private_rooms"):
            raise EyesError(403, "no_guess", "In this business no camera picture goes to an AI.")
        if images is None:
            return clean_event({})
        self._use(business_id, user, "events")
        known = {p["key"]: p.get("what_en") or p["key"] for p in plan["places"]}
        where = known.get(place) or "the shop"
        from app.services import camera_plan_look

        # only a work of this shop's own list, in the list's words: nothing the phone sends reaches the prompt
        work = next((o["en"] for o in camera_plan_look.options(plan) if o["key"] == task), "") if task else ""
        payload = self._ask(business_id, "event", images, [(picture, mime)], EVENT_PROMPT % {
            "place": where, "job": EVENT_JOB % work if work else "", "job_field": ', "job": true or false' if work else ""})
        out = clean_event(payload)
        said = payload.get("job") if isinstance(payload, dict) else None
        if work and isinstance(said, bool):
            out["job"] = "yes" if said else "no"
        return out

    def ask(self, business_id: str, user: str, secret: Optional[str], picture: bytes, mime: str,
            images: Any, decimals: Optional[int] = None) -> Dict[str, Any]:
        """ONE crop of a scale display the phone could not read -> the weight, or null. Picture dropped."""
        self._device(business_id, user, secret)
        self._picture(picture)
        if images is None or decimals is None:  # an older app does not say it: no read rather than a wrong one
            return {"kg": None}
        self._use(business_id, user, "asks")
        # read twice, trusted only when both agree: a speck of dirt on a real display turned 3.605 into 3.695 now and then
        first: Optional[float] = None
        for turn in range(2):
            kg = clean_kg(self._ask(business_id, "scale_doubt", images, [(picture, mime)], ASK_PROMPT), decimals)
            if kg is None or (turn and kg != first):
                return {"kg": None}
            first = kg
        return {"kg": first}


def _has(conn: sqlite3.Connection, table: str) -> bool:
    return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (table,)).fetchone() is not None


def _grams(unit: Any, qty_milli: Any, weight: Any) -> Optional[int]:
    """Grams on a bill line: kg / g units, or any line that carries a weight (gross - tare in the line's unit)."""
    unit = str(unit or "")
    try:
        qty = int(qty_milli or 0)
    except (TypeError, ValueError):
        return None
    if unit == "kg":
        return qty
    if unit == "g":
        return qty // 1000
    if weight:
        try:
            w = json.loads(weight) if isinstance(weight, str) else dict(weight)
            net = int(w.get("net_milli") or 0)
        except (TypeError, ValueError):
            return None
        return net if net > 0 else None
    return None


def _json(payload: Any) -> Any:
    if isinstance(payload, (dict, list)):
        return payload
    text = str(payload or "")
    m = re.search(r"\{.*\}", text, re.S)
    if not m:
        return {}
    try:
        return json.loads(m.group(0))
    except ValueError:
        return {}


def service(container: Any) -> CameraEyes:
    existing = getattr(container, "camera_eyes", None)
    if existing is None:
        from app.services.pos_store import PosStore

        store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
        existing = CameraEyes(container.settings.database_path, store)
        try:
            container.camera_eyes = existing
        except Exception:
            pass
    return existing

