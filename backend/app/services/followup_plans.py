"""Follow-up plans (owner 2026-12-01, design canvas 5E4FtB1dRehbMJ8nAFRGa8): ONE engine for every business.

A doctor gives tablets and says "do the exercise at home", a showroom sells a bike, an AC man fits a filter -- and
nobody asks again. A follow-up plan keeps asking, for EVERY business (no per-category code: plans are DATA):

* a plan = the shop + the customer (10-digit phone, the same number they sign in with) + steps;
* a step = a task + when (daily at times / every N days / once on a date / at a meter reading) + the proof asked
  (a tick, a photo kept on the phone, a number such as pain 0-10 or the km reading);
* the customer sees ONE "today" list from every shop, taps done or "can't" with a reason (forgot / no time / pain /
  no money / not needed), and gets help that fits the reason;
* the reminder ladder (periodic job ``followup_nudges``): a push at the time, a second (spoken) push 30 min later,
  next day a WhatsApp DRAFT on the shop's board (the shop sends it from its own WhatsApp), after 3 missed days the
  shop's people are told and -- only when the customer said yes -- one family member. The customer picks normal /
  less / off; off stops everything at once. No push at night (22:00-07:00 India time);
* progress = how much was followed and the customer's own numbers over the weeks;
* the shop's board = on track / slipping / dropped / visit due, the reasons, one tap to remind.

Safety: a plan from a doctor or a medicine / farm-chemical label is written by the shop as THEY wrote it -- the
engine never makes up or changes a dose; a template step that still holds a "[...]" blank is refused until filled.
Nothing here charges money or sends WhatsApp by itself.
"""
from __future__ import annotations

import re
import sqlite3
import uuid
from datetime import date, datetime, time, timedelta, timezone
from typing import Any, Callable, Dict, Iterable, List, Optional, Tuple

from app.services.account_identity import phone_key
from app.services.pos_store import IST, PosError

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS fu_plans (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, customer_user TEXT NOT NULL"
    " DEFAULT '', phone TEXT NOT NULL DEFAULT '', name TEXT NOT NULL, title TEXT NOT NULL, template TEXT NOT NULL"
    " DEFAULT '', source TEXT NOT NULL DEFAULT 'owner', status TEXT NOT NULL DEFAULT 'active', start_date TEXT NOT NULL,"
    " end_date TEXT NOT NULL DEFAULT '', reward TEXT NOT NULL DEFAULT '', remind TEXT NOT NULL DEFAULT 'normal',"
    " family_phone TEXT NOT NULL DEFAULT '', family_ok INTEGER NOT NULL DEFAULT 0, visit_date TEXT NOT NULL DEFAULT '',"
    " created_by TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_fu_plans_biz ON fu_plans(business_id, status)",
    "CREATE INDEX IF NOT EXISTS idx_fu_plans_phone ON fu_plans(phone, status)",
    "CREATE TABLE IF NOT EXISTS fu_steps (id TEXT PRIMARY KEY, plan_id TEXT NOT NULL, task TEXT NOT NULL,"
    " every TEXT NOT NULL DEFAULT 'daily', times TEXT NOT NULL DEFAULT '', every_days INTEGER NOT NULL DEFAULT 1,"
    " due_date TEXT NOT NULL DEFAULT '', due_km INTEGER NOT NULL DEFAULT 0, proof TEXT NOT NULL DEFAULT 'tick',"
    " value_label TEXT NOT NULL DEFAULT '', sort INTEGER NOT NULL DEFAULT 0, active INTEGER NOT NULL DEFAULT 1)",
    "CREATE INDEX IF NOT EXISTS idx_fu_steps_plan ON fu_steps(plan_id)",
    "CREATE TABLE IF NOT EXISTS fu_checks (step_id TEXT NOT NULL, plan_id TEXT NOT NULL, day TEXT NOT NULL,"
    " slot TEXT NOT NULL DEFAULT '', state TEXT NOT NULL, reason TEXT NOT NULL DEFAULT '', value TEXT NOT NULL"
    " DEFAULT '', at TEXT NOT NULL, by_user TEXT NOT NULL, PRIMARY KEY (step_id, day, slot))",
    "CREATE INDEX IF NOT EXISTS idx_fu_checks_plan ON fu_checks(plan_id, day)",
    # one row per reminder rung sent (never twice)
    "CREATE TABLE IF NOT EXISTS fu_nudges (key TEXT PRIMARY KEY, plan_id TEXT NOT NULL, level INTEGER NOT NULL,"
    " at TEXT NOT NULL)",
]

EVERY = ("daily", "every_days", "once", "km")
PROOFS = ("tick", "photo", "value", "km")
STATES = ("done", "skipped")
STATUSES = ("active", "paused", "stopped", "done")
REMIND = ("normal", "less", "off")
SOURCES = ("owner", "doctor", "label", "template", "manual")
REASONS: Dict[str, Dict[str, str]] = {
    "forgot": {"en": "Forgot", "te": "మర్చిపోయా",
               "help_en": "Pick a time that suits you -- the reminder moves there.",
               "help_te": "మీకు వీలైన టైమ్ చెప్పండి -- రిమైండర్ అక్కడికి మారుతుంది."},
    "no_time": {"en": "No time", "te": "టైమ్ లేదు",
                "help_en": "Do a short version today, or move it to tomorrow.",
                "help_te": "ఈ రోజు చిన్నగా చేయండి, లేదా రేపటికి మార్చండి."},
    "pain": {"en": "Pain / not well", "te": "నొప్పి / బాగాలేదు",
             "help_en": "We told the shop. If it stays two days, see your doctor.",
             "help_te": "షాప్‌కి చెప్పాం. రెండు రోజులు అలాగే ఉంటే డాక్టర్‌ని కలవండి."},
    "no_money": {"en": "No money / no stock", "te": "డబ్బు / సామాను లేదు",
                 "help_en": "Ask the shop for a smaller pack or a later date.",
                 "help_te": "చిన్న ప్యాక్ లేదా తర్వాత తేదీ కోసం షాప్‌ని అడగండి."},
    "not_needed": {"en": "Felt it was not needed", "te": "అవసరం లేదనిపించింది",
                   "help_en": "Finishing it is what gives the result. It is your choice.",
                   "help_te": "పూర్తి చేస్తేనే ఫలితం వస్తుంది. మీ ఇష్టం."},
    "other": {"en": "Other", "te": "వేరే కారణం", "help_en": "Noted. The shop will see it.",
              "help_te": "రాసుకున్నాం. షాప్‌కి కనిపిస్తుంది."},
}
TELL_SHOP_REASONS = ("pain",)  # a reason the shop hears at once (not after 3 days)
MAX_STEPS = 12
MAX_TIMES = 4
SECOND_NUDGE_MIN = 30
DROPPED_DAYS = 7
SLIPPING_MISSES = 2
FAMILY_AFTER_DAYS = 3
QUIET_FROM, QUIET_TO = time(22, 0), time(7, 0)
HISTORY_DAYS = 30
BLANK = re.compile(r"\[[^\]]*\]")

# Ready plans: DATA, one per kind of follow-up, used by every business whose kit sub-category is in ``subs``
# (a shop not in any list still sees them all). "[...]" = the shop must fill it before saving (never guessed).
TEMPLATES: List[Dict[str, Any]] = [
    {"key": "medicine", "en": "Medicine course", "te": "మందుల కోర్సు", "source": "doctor", "days": 5,
     "subs": ["clinic", "hospital", "dental_clinic", "medical_shop", "ayurveda_homeopathy", "veterinary_pet_clinic",
              "home_nursing_elder_care"],
     "steps": [{"te": "[మందు పేరు] — డాక్టర్ రాసినట్టే", "en": "[medicine] -- exactly as the doctor wrote", "every": "daily",
                "times": "09:00,21:00"},
               {"te": "ఈ రోజు ఎలా ఉంది? (0 = బాగుంది, 10 = చాలా ఇబ్బంది)", "en": "How are you today? (0 = fine, 10 = very bad)",
                "every": "daily", "times": "20:00", "proof": "value", "value_label": "0-10"}],
     "visit_days": 7},
    {"key": "physio", "en": "Exercise at home", "te": "ఇంట్లో exercise", "source": "owner", "days": 30,
     "subs": ["physiotherapy", "clinic", "hospital", "yoga_zumba", "gym", "sports_academy_turf"],
     "steps": [{"te": "[exercise] — 15 నిమి", "en": "[exercise] -- 15 min", "every": "daily", "times": "07:00"},
               {"te": "నొప్పి ఎంత? (0-10)", "en": "Pain now? (0-10)", "every": "daily", "times": "20:00", "proof": "value",
                "value_label": "0-10"}],
     "visit_days": 14},
    {"key": "gym", "en": "Workout plan", "te": "వర్కౌట్ ప్లాన్", "source": "owner", "days": 28,
     "subs": ["gym", "yoga_zumba", "swimming_pool", "sports_academy_turf"],
     "steps": [{"te": "వర్కౌట్", "en": "Workout", "every": "every_days", "every_days": 2, "times": "18:00"},
               {"te": "బరువు (kg)", "en": "Weight (kg)", "every": "every_days", "every_days": 7, "times": "07:00",
                "proof": "value", "value_label": "kg"}]},
    {"key": "vehicle", "en": "Vehicle service", "te": "వాహనం సర్వీస్", "source": "label", "days": 365,
     "subs": ["bike_car_showroom", "used_vehicles", "bike_repair", "car_repair", "tyres", "tractor_harvester_rental",
              "spare_parts"],
     "steps": [{"te": "మొదటి సర్వీస్ — km మీటర్ ఫోటో", "en": "First service -- photo of the km meter", "every": "km",
                "due_km": 0, "proof": "km"},
               {"te": "టైర్ గాలి చెక్", "en": "Check tyre air", "every": "every_days", "every_days": 7, "times": "08:00"},
               {"te": "ఇన్సూరెన్స్ రెన్యువల్", "en": "Insurance renewal", "every": "once", "due_date": ""}]},
    {"key": "appliance", "en": "Appliance care", "te": "అప్లయెన్స్ కేర్", "source": "label", "days": 365,
     "subs": ["ac_ro_service", "water_tanks_ro_purifiers", "electronics", "small_appliances", "inverter_battery_solar",
              "appliance_repair", "geysers_water_heaters", "motors_pumps"],
     "steps": [{"te": "ఫిల్టర్ కడగాలి", "en": "Wash the filter", "every": "every_days", "every_days": 30, "times": "10:00",
                "proof": "photo"},
               {"te": "సర్వీస్ / AMC", "en": "Service / AMC", "every": "once", "due_date": ""}]},
    {"key": "phone", "en": "Phone / laptop care", "te": "ఫోన్ / ల్యాప్‌టాప్ కేర్", "source": "owner", "days": 365,
     "subs": ["mobile_shop", "computer", "mobile_repair", "mobile_accessories"],
     "steps": [{"te": "అప్‌డేట్ + బ్యాకప్", "en": "Update + backup", "every": "every_days", "every_days": 30, "times": "10:00"},
               {"te": "Warranty ముగింపు", "en": "Warranty ends", "every": "once", "due_date": ""}]},
    {"key": "study", "en": "Homework & study", "te": "హోంవర్క్ & చదువు", "source": "owner", "days": 30,
     "subs": ["tuition", "coaching", "school", "computer_institute", "music_dance_arts_classes"],
     "steps": [{"te": "హోంవర్క్", "en": "Homework", "every": "daily", "times": "18:30"},
               {"te": "చదివిన నిమిషాలు", "en": "Minutes studied", "every": "daily", "times": "21:00", "proof": "value",
                "value_label": "min"}]},
    {"key": "beauty", "en": "Skin / hair routine", "te": "స్కిన్ / హెయిర్ రొటీన్", "source": "owner", "days": 30,
     "subs": ["salon", "beauty_parlour", "bridal_makeup_mehendi", "cosmetics", "spa_massage"],
     "steps": [{"te": "[రొటీన్]", "en": "[routine]", "every": "daily", "times": "21:00"}], "visit_days": 30},
    {"key": "farm", "en": "Field schedule (label only)", "te": "పొలం షెడ్యూల్ (లేబుల్ ప్రకారమే)", "source": "label",
     "days": 30, "subs": ["fertilizers", "pesticides", "aqua_feed_seed", "cattle_feed", "dairy_farm", "poultry_farm"],
     "steps": [{"te": "[ఎరువు / మందు] — లేబుల్ మీద రాసినట్టే", "en": "[product] -- exactly as the label says", "every": "once",
                "due_date": ""}]},
    {"key": "pet_plant", "en": "Pet / plant care", "te": "పెట్ / మొక్క కేర్", "source": "owner", "days": 90,
     "subs": ["pet_shop_pet_food", "veterinary_pet_clinic", "plant_nursery"],
     "steps": [{"te": "[ఆహారం / నీళ్ళు]", "en": "[food / water]", "every": "daily", "times": "08:00"},
               {"te": "టీకా / చెకప్", "en": "Vaccine / check-up", "every": "once", "due_date": ""}]},
    {"key": "curing", "en": "Concrete curing", "te": "క్యూరింగ్ నీళ్ళు", "source": "owner", "days": 14,
     "subs": ["cement_steel", "building_contractor", "mason_labour_contractor", "tiles_granite"],
     "steps": [{"te": "క్యూరింగ్ నీళ్ళు పోయాలి", "en": "Water the concrete", "every": "daily", "times": "07:00,17:00",
                "proof": "photo"}]},
    {"key": "refill", "en": "Refill before it runs out", "te": "అయిపోయే ముందే రీఫిల్", "source": "owner", "days": 180,
     "subs": ["gas_agency_stove_repair", "water_cans", "kirana", "supermarket", "milk", "medical_shop"],
     "steps": [{"te": "[వస్తువు] రీఫిల్", "en": "Refill [item]", "every": "every_days", "every_days": 30, "times": "10:00"}]},
]


def _id(prefix: str) -> str:
    return f"{prefix}_{uuid.uuid4().hex[:20]}"


def _clean(value: Any, limit: int) -> str:
    return re.sub(r"\s+", " ", str(value or "")).strip()[:limit]


def _phone(value: Any) -> str:
    return (phone_key(value) or "")[-10:]


def _times(value: Any) -> List[str]:
    out: List[str] = []
    for part in re.split(r"[,\s]+", str(value or "")):
        match = re.fullmatch(r"(\d{1,2}):(\d{2})", part.strip())
        if match and int(match.group(1)) < 24 and int(match.group(2)) < 60:
            slot = f"{int(match.group(1)):02d}:{match.group(2)}"
            if slot not in out:
                out.append(slot)
    return sorted(out)[:MAX_TIMES]


def _day(value: Any) -> Optional[date]:
    try:
        return date.fromisoformat(str(value or "")[:10])
    except ValueError:
        return None


def templates_for(sub: str = "", te: bool = True) -> List[Dict[str, Any]]:
    """Ready plans, the ones that fit the shop's kit sub-category first (every shop may use every one)."""
    lang = "te" if te else "en"
    rows = sorted(TEMPLATES, key=lambda t: 0 if sub and sub in t["subs"] else 1)
    return [{"key": t["key"], "title": t[lang], "source": t["source"], "days": t["days"], "fits": bool(sub and sub in t["subs"]),
             "visit_days": t.get("visit_days", 0),
             "steps": [{"task": s[lang], "every": s.get("every", "daily"), "times": s.get("times", ""),
                        "every_days": s.get("every_days", 1), "due_date": s.get("due_date", ""), "due_km": s.get("due_km", 0),
                        "proof": s.get("proof", "tick"), "value_label": s.get("value_label", ""),
                        "needs_fill": bool(BLANK.search(s[lang]))} for s in t["steps"]]} for t in rows]


def step_slots(step: Dict[str, Any], start: date, day: date) -> List[str]:
    """The times a step is due on ``day`` ('' = any time that day); [] = not due. Pure (tests + the app agree)."""
    every = step.get("every") or "daily"
    if day < start:
        return []
    slots = _times(step.get("times")) or [""]
    if every == "daily":
        return slots
    if every == "every_days":
        n = max(1, int(step.get("every_days") or 1))
        return slots if (day - start).days % n == 0 else []
    if every == "once":
        due = _day(step.get("due_date"))
        return slots[:1] if due and due == day else []
    return []  # "km" steps have no day: they sit in "coming up" until the customer sends the reading


class FollowUpPlans:
    def __init__(self, store: Any, *, notify: Optional[Callable[[str, str, str, str, str], None]] = None,
                 clock: Optional[Callable[[], datetime]] = None) -> None:
        self.store = store
        self.notify = notify or (lambda user, title, body, route, key: None)
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        with self.store._connect() as conn:
            for sql in SCHEMA:
                conn.execute(sql)

    # ------------------------------------------------------------------ helpers
    def _now(self) -> datetime:
        return self.clock().astimezone(IST)

    def _today(self) -> date:
        return self._now().date()

    def _plan(self, conn: sqlite3.Connection, plan_id: str, business_id: str = "") -> sqlite3.Row:
        row = conn.execute("SELECT * FROM fu_plans WHERE id = ?", (plan_id,)).fetchone()
        if row is None or (business_id and row["business_id"] != business_id):
            raise PosError(404, "plan", "Plan not found.")
        return row

    def _mine(self, conn: sqlite3.Connection, user: str, plan_id: str) -> sqlite3.Row:
        row = self._plan(conn, plan_id)
        key = _phone(user)
        if row["customer_user"] != user and not (key and row["phone"] == key):
            raise PosError(404, "plan", "Plan not found.")
        return row

    @staticmethod
    def _user_of_phone(conn: sqlite3.Connection, key: str) -> str:
        if not key:
            return ""
        if conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'auth_accounts'").fetchone():
            row = conn.execute("SELECT user_id FROM auth_accounts WHERE phone_key = ? ORDER BY rowid DESC LIMIT 1",
                               (key,)).fetchone()
            if row and row[0]:
                return str(row[0])
        return f"app-phone-{key}"

    def _clean_steps(self, steps: Iterable[Dict[str, Any]]) -> List[Dict[str, Any]]:
        out = []
        for raw in list(steps or [])[:MAX_STEPS]:
            task = _clean(raw.get("task"), 120)
            if not task:
                continue
            if BLANK.search(task):
                raise PosError(400, "fill", "Fill the [ ] part first (as the doctor / label says).", task=task)
            every = raw.get("every") if raw.get("every") in EVERY else "daily"
            proof = raw.get("proof") if raw.get("proof") in PROOFS else ("km" if every == "km" else "tick")
            due = _day(raw.get("due_date"))
            if every == "once" and due is None:
                raise PosError(400, "due_date", "Pick the date for this step.", task=task)
            out.append({"task": task, "every": every, "times": ",".join(_times(raw.get("times"))),
                        "every_days": max(1, min(365, int(raw.get("every_days") or 1))),
                        "due_date": due.isoformat() if due else "", "due_km": max(0, int(raw.get("due_km") or 0)),
                        "proof": proof, "value_label": _clean(raw.get("value_label"), 12)})
        if not out:
            raise PosError(400, "steps", "Add at least one step.")
        return out

    @staticmethod
    def _steps(conn: sqlite3.Connection, plan_id: str) -> List[Dict[str, Any]]:
        return [dict(r) for r in conn.execute(
            "SELECT * FROM fu_steps WHERE plan_id = ? AND active = 1 ORDER BY sort", (plan_id,))]

    # ------------------------------------------------------------------ shop side
    def templates(self, business_id: str, user: str, te: bool = True) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "customers")
            sub = ""
            try:
                from app.services.shop_follows import ShopFollows

                sub = str(ShopFollows._fields(conn, business_id).get("subcategory", "") or "")
            except Exception:
                sub = ""
        return {"templates": templates_for(sub, te), "reasons": [{"key": k, "label": v["te" if te else "en"]}
                                                                  for k, v in REASONS.items()]}

    def create(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        name = _clean(data.get("name"), 60)
        key = _phone(data.get("phone"))
        if not name or not key:
            raise PosError(400, "customer", "Give the customer's name and 10-digit phone.")
        title = _clean(data.get("title"), 80) or "Follow-up"
        steps = self._clean_steps(data.get("steps") or [])
        source = data.get("source") if data.get("source") in SOURCES else "owner"
        start = _day(data.get("start_date")) or self._today()
        days = max(1, min(730, int(data.get("days") or 30)))
        visit = _day(data.get("visit_date"))
        now = self._now().isoformat()
        plan_id = _id("fup")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "customers")
            customer = self._user_of_phone(conn, key)
            conn.execute(
                "INSERT INTO fu_plans (id, business_id, customer_user, phone, name, title, template, source, status,"
                " start_date, end_date, reward, remind, visit_date, created_by, created_at, updated_at)"
                " VALUES (?,?,?,?,?,?,?,?, 'active', ?,?,?, 'normal', ?,?,?,?)",
                (plan_id, business_id, customer, key, name, title, _clean(data.get("template"), 20), source,
                 start.isoformat(), (start + timedelta(days=days - 1)).isoformat(), _clean(data.get("reward"), 120),
                 visit.isoformat() if visit else "", user, now, now))
            for n, step in enumerate(steps):
                conn.execute("INSERT INTO fu_steps (id, plan_id, task, every, times, every_days, due_date, due_km, proof,"
                             " value_label, sort) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                             (_id("fus"), plan_id, step["task"], step["every"], step["times"], step["every_days"],
                              step["due_date"], step["due_km"], step["proof"], step["value_label"], n))
            shop = conn.execute("SELECT name FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        self.notify(customer, f"{shop['name'] if shop else 'Your shop'}: {title}",
                    "Your follow-up plan is ready. Open it to see today's steps.", "/me/follow-ups", f"fu_new:{plan_id}")
        return self.plan(business_id, user, plan_id)

    def _view(self, conn: sqlite3.Connection, row: sqlite3.Row, today: date) -> Dict[str, Any]:
        steps = self._steps(conn, row["id"])
        start = _day(row["start_date"]) or today
        end = _day(row["end_date"]) or today
        due = done = 0
        missed_days: List[str] = []
        last_reason = ""
        for back in range(HISTORY_DAYS):
            day = today - timedelta(days=back + 1)
            if day < start or day > end:
                continue
            checks = {(c["step_id"], c["slot"]): c for c in conn.execute(
                "SELECT * FROM fu_checks WHERE plan_id = ? AND day = ?", (row["id"], day.isoformat()))}
            day_missed = False
            for step in steps:
                for slot in step_slots(step, start, day):
                    due += 1
                    check = checks.get((step["id"], slot))
                    if check and check["state"] == "done":
                        done += 1
                    else:
                        day_missed = True
                        if check and check["reason"] and not last_reason:
                            last_reason = check["reason"]
            if day_missed:
                missed_days.append(day.isoformat())
        followed = round(done * 100 / due) if due else None
        streak_miss = 0
        for back in range(1, HISTORY_DAYS + 1):
            if (today - timedelta(days=back)).isoformat() in missed_days:
                streak_miss += 1
            else:
                break
        visit = _day(row["visit_date"])
        if row["status"] != "active":
            band = row["status"]
        elif visit and visit <= today:
            band = "visit_due"
        elif streak_miss >= DROPPED_DAYS:
            band = "dropped"
        elif streak_miss >= SLIPPING_MISSES:
            band = "slipping"
        else:
            band = "on_track"
        last = conn.execute("SELECT state, reason, value, at FROM fu_checks WHERE plan_id = ? ORDER BY at DESC LIMIT 1",
                            (row["id"],)).fetchone()
        return {"id": row["id"], "business_id": row["business_id"], "name": row["name"], "phone_last4": row["phone"][-4:],
                "title": row["title"], "source": row["source"], "status": row["status"], "start_date": row["start_date"],
                "end_date": row["end_date"], "visit_date": row["visit_date"], "reward": row["reward"],
                "remind": row["remind"], "followed_pct": followed, "missed_in_a_row": streak_miss, "band": band,
                "last_reason": last_reason, "last": dict(last) if last else None,
                "steps": [{k: s[k] for k in ("id", "task", "every", "times", "every_days", "due_date", "due_km", "proof",
                                             "value_label")} for s in steps]}

    def board(self, business_id: str, user: str) -> Dict[str, Any]:
        today = self._today()
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "customers")
            rows = conn.execute("SELECT * FROM fu_plans WHERE business_id = ? AND status IN ('active', 'paused')"
                                " ORDER BY updated_at DESC LIMIT 300", (business_id,)).fetchall()
            plans = [self._view(conn, r, today) for r in rows]
        counts = {b: sum(1 for p in plans if p["band"] == b) for b in ("on_track", "slipping", "dropped", "visit_due")}
        reasons: Dict[str, int] = {}
        for p in plans:
            if p["band"] in ("slipping", "dropped") and p["last_reason"]:
                reasons[p["last_reason"]] = reasons.get(p["last_reason"], 0) + 1
        order = {"dropped": 0, "slipping": 1, "visit_due": 2, "on_track": 3, "paused": 4}
        plans.sort(key=lambda p: (order.get(p["band"], 5), p["name"]))
        return {"counts": counts, "plans": plans,
                "reasons": [{"key": k, "count": n, "label": REASONS.get(k, REASONS["other"])["te"]}
                            for k, n in sorted(reasons.items(), key=lambda kv: -kv[1])]}

    def plan(self, business_id: str, user: str, plan_id: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "customers")
            return self._view(conn, self._plan(conn, plan_id, business_id), self._today())

    def set_status(self, business_id: str, user: str, plan_id: str, status: str) -> Dict[str, Any]:
        if status not in STATUSES:
            raise PosError(400, "status", "Unknown status.")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "customers")
            self._plan(conn, plan_id, business_id)
            conn.execute("UPDATE fu_plans SET status = ?, updated_at = ? WHERE id = ?", (status, self._now().isoformat(), plan_id))
        return self.plan(business_id, user, plan_id)

    def remind(self, business_id: str, user: str, plan_ids: List[str]) -> Dict[str, Any]:
        """The shop's "remind" tap: one push to each chosen customer (never one whose reminders are off), once a day."""
        today = self._today().isoformat()
        sent = 0
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "customers")
            shop = conn.execute("SELECT name FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
            for plan_id in list(dict.fromkeys(plan_ids))[:200]:
                row = conn.execute("SELECT * FROM fu_plans WHERE id = ? AND business_id = ? AND status = 'active'",
                                   (plan_id, business_id)).fetchone()
                if row is None or row["remind"] == "off":
                    continue
                key = f"shop:{plan_id}:{today}"
                if conn.execute("SELECT 1 FROM fu_nudges WHERE key = ?", (key,)).fetchone():
                    continue
                conn.execute("INSERT INTO fu_nudges (key, plan_id, level, at) VALUES (?,?,0,?)",
                             (key, plan_id, self._now().isoformat()))
                self.notify(row["customer_user"], f"{shop['name'] if shop else 'Your shop'}: {row['title']}",
                            "A gentle reminder -- open today's steps.", "/me/follow-ups", key)
                sent += 1
        return {"sent": sent}

    def wa_draft(self, business_id: str, user: str, plan_id: str) -> Dict[str, Any]:
        """A WhatsApp DRAFT the shop sends from its own WhatsApp (never sent by ASKODOX)."""
        import urllib.parse

        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "customers")
            row = self._plan(conn, plan_id, business_id)
            shop = conn.execute("SELECT name FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        text = (f"నమస్తే {row['name']} గారు, {shop['name'] if shop else ''} నుంచి. మీ {row['title']} ఎలా జరుగుతోంది? "
                "ఏదైనా ఇబ్బంది ఉంటే చెప్పండి.")
        return {"text": text, "url": f"https://wa.me/91{row['phone']}?text={urllib.parse.quote(text)}"}

    # ------------------------------------------------------------------ customer side
    def _my_rows(self, conn: sqlite3.Connection, user: str) -> List[sqlite3.Row]:
        key = _phone(user)
        return conn.execute(
            "SELECT p.*, b.name AS shop FROM fu_plans p JOIN pos_businesses b ON b.id = p.business_id"
            " WHERE p.status = 'active' AND (p.customer_user = ? OR (? != '' AND p.phone = ?)) ORDER BY p.created_at",
            (user, key, key)).fetchall()

    def today(self, user: str, te: bool = True) -> Dict[str, Any]:
        today = self._today()
        items: List[Dict[str, Any]] = []
        upcoming: List[Dict[str, Any]] = []
        with self.store._connect() as conn:
            rows = self._my_rows(conn, user)
            for row in rows:
                start, end = _day(row["start_date"]) or today, _day(row["end_date"]) or today
                if today > end:
                    continue
                checks = {(c["step_id"], c["slot"]): dict(c) for c in conn.execute(
                    "SELECT * FROM fu_checks WHERE plan_id = ? AND day = ?", (row["id"], today.isoformat()))}
                for step in self._steps(conn, row["id"]):
                    base = {"plan_id": row["id"], "step_id": step["id"], "shop": row["shop"], "title": row["title"],
                            "task": step["task"], "proof": step["proof"], "value_label": step["value_label"],
                            "source": row["source"]}
                    for slot in step_slots(step, start, today):
                        check = checks.get((step["id"], slot))
                        items.append({**base, "slot": slot, "state": check["state"] if check else "open",
                                      "reason": check["reason"] if check else "", "value": check["value"] if check else ""})
                    if step["every"] == "once":
                        due = _day(step["due_date"])
                        if due and today < due <= today + timedelta(days=7):
                            upcoming.append({**base, "due_date": due.isoformat()})
                    if step["every"] == "km" and not conn.execute(
                            "SELECT 1 FROM fu_checks WHERE step_id = ? AND state = 'done'", (step["id"],)).fetchone():
                        upcoming.append({**base, "due_km": step["due_km"]})
        items.sort(key=lambda i: (i["state"] != "open", i["slot"] or "99", i["shop"]))
        done = sum(1 for i in items if i["state"] == "done")
        return {"day": today.isoformat(), "done": done, "total": len(items), "items": items, "upcoming": upcoming,
                "reasons": [{"key": k, "label": v["te" if te else "en"]} for k, v in REASONS.items()],
                "shops": len({r["business_id"] for r in rows})}

    def check(self, user: str, plan_id: str, step_id: str, data: Dict[str, Any]) -> Dict[str, Any]:
        state = data.get("state")
        if state not in STATES:
            raise PosError(400, "state", "done or skipped")
        reason = data.get("reason") if data.get("reason") in REASONS else ("" if state == "done" else "other")
        value = _clean(data.get("value"), 20)
        today = self._today()
        day = _day(data.get("day")) or today
        if day > today or day < today - timedelta(days=2):
            raise PosError(400, "day", "Only today or the last two days.")
        slot = (_times(data.get("slot")) or [""])[0]
        with self.store._tx() as conn:
            row = self._mine(conn, user, plan_id)
            step = conn.execute("SELECT * FROM fu_steps WHERE id = ? AND plan_id = ?", (step_id, plan_id)).fetchone()
            if step is None:
                raise PosError(404, "step", "Step not found.")
            if step["proof"] in ("value", "km") and state == "done" and not re.fullmatch(r"\d{1,7}(\.\d{1,2})?", value):
                raise PosError(400, "value", "Type the number.")
            conn.execute("INSERT OR REPLACE INTO fu_checks (step_id, plan_id, day, slot, state, reason, value, at, by_user)"
                         " VALUES (?,?,?,?,?,?,?,?,?)", (step_id, plan_id, day.isoformat(), slot, state,
                                                         reason if state == "skipped" else "", value,
                                                         self._now().isoformat(), user))
            conn.execute("UPDATE fu_plans SET updated_at = ? WHERE id = ?", (self._now().isoformat(), plan_id))
            people = self._shop_people(conn, row["business_id"]) if state == "skipped" and reason in TELL_SHOP_REASONS else []
        for person in people:
            self.notify(person, f"{row['name']}: {REASONS[reason]['te']}", f"{row['title']} — {step['task']}",
                        f"/biz/{row['business_id']}/follow-ups", f"fu_reason:{plan_id}:{today.isoformat()}:{person}")
        help_ = REASONS.get(reason) if state == "skipped" else None
        return {"ok": True, "help_te": help_["help_te"] if help_ else "", "help_en": help_["help_en"] if help_ else "",
                "told_shop": bool(people)}

    def settings(self, user: str, plan_id: str, data: Dict[str, Any]) -> Dict[str, Any]:
        sets, args = [], []
        if data.get("remind") in REMIND:
            sets.append("remind = ?"), args.append(data["remind"])
        if "family_phone" in data:
            fam = _phone(data.get("family_phone"))
            sets.append("family_phone = ?"), args.append(fam)
            sets.append("family_ok = ?"), args.append(1 if fam and data.get("family_ok") else 0)
        elif "family_ok" in data:
            sets.append("family_ok = ?"), args.append(1 if data.get("family_ok") else 0)
        if data.get("stop"):
            sets.append("status = ?"), args.append("stopped")
        with self.store._tx() as conn:
            self._mine(conn, user, plan_id)
            if sets:
                conn.execute(f"UPDATE fu_plans SET {', '.join(sets)}, updated_at = ? WHERE id = ?",
                             (*args, self._now().isoformat(), plan_id))
            row = conn.execute("SELECT remind, family_phone, family_ok, status FROM fu_plans WHERE id = ?", (plan_id,)).fetchone()
        return {"remind": row["remind"], "family_last4": row["family_phone"][-4:], "family_ok": bool(row["family_ok"]),
                "status": row["status"]}

    def progress(self, user: str) -> Dict[str, Any]:
        today = self._today()
        out = []
        with self.store._connect() as conn:
            for row in self._my_rows(conn, user):
                view = self._view(conn, row, today)
                series: List[Dict[str, Any]] = []
                for step in self._steps(conn, row["id"]):
                    if step["proof"] not in ("value", "km"):
                        continue
                    weeks: Dict[int, List[float]] = {}
                    for c in conn.execute("SELECT day, value FROM fu_checks WHERE step_id = ? AND state = 'done'", (step["id"],)):
                        d = _day(c["day"])
                        try:
                            v = float(c["value"])
                        except ValueError:
                            continue
                        if d:
                            weeks.setdefault((d - (_day(row["start_date"]) or d)).days // 7, []).append(v)
                    series.append({"task": step["task"], "label": step["value_label"],
                                   "weeks": [{"week": w + 1, "avg": round(sum(v) / len(v), 1)} for w, v in sorted(weeks.items())]})
                out.append({"plan_id": row["id"], "shop": row["shop"], "title": row["title"], "followed_pct": view["followed_pct"],
                            "reward": row["reward"], "end_date": row["end_date"], "series": series})
        return {"plans": out}

    # ------------------------------------------------------------------ reminder ladder (periodic job)
    def _shop_people(self, conn: sqlite3.Connection, business_id: str) -> List[str]:
        people = []
        biz = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        if biz and biz[0]:
            people.append(str(biz[0]))
        try:
            for r in conn.execute("SELECT app_user_id, role FROM pos_members WHERE business_id = ? AND active = 1"
                                  " AND app_user_id IS NOT NULL", (business_id,)):
                if r["role"] in ("manager",) and r["app_user_id"] not in people:
                    people.append(r["app_user_id"])
        except sqlite3.Error:
            pass
        return people

    def _quiet(self, at: datetime) -> bool:
        t = at.time()
        return t >= QUIET_FROM or t < QUIET_TO

    def nudges(self) -> Dict[str, int]:
        """One pass of the ladder: every rung at most once (``fu_nudges``)."""
        now = self._now()
        today = now.date()
        sent = {"at_time": 0, "second": 0, "shop": 0, "family": 0}
        if self._quiet(now):
            return sent
        out: List[Tuple[str, str, str, str, str]] = []
        with self.store._tx() as conn:
            rows = conn.execute("SELECT p.*, b.name AS shop FROM fu_plans p JOIN pos_businesses b ON b.id = p.business_id"
                                " WHERE p.status = 'active' AND p.remind != 'off'").fetchall()
            for row in rows:
                start, end = _day(row["start_date"]) or today, _day(row["end_date"]) or today
                if today > end or today < start:
                    continue

                def once(key: str, level: int) -> bool:
                    if conn.execute("SELECT 1 FROM fu_nudges WHERE key = ?", (key,)).fetchone():
                        return False
                    conn.execute("INSERT INTO fu_nudges (key, plan_id, level, at) VALUES (?,?,?,?)",
                                 (key, row["id"], level, now.isoformat()))
                    return True

                checks = {(c["step_id"], c["slot"]) for c in conn.execute(
                    "SELECT step_id, slot FROM fu_checks WHERE plan_id = ? AND day = ?", (row["id"], today.isoformat()))}
                first_today = True
                for step in self._steps(conn, row["id"]):
                    for slot in step_slots(step, start, today):
                        if (step["id"], slot) in checks or not slot:
                            continue
                        hh, mm = map(int, slot.split(":"))
                        at = now.replace(hour=hh, minute=mm, second=0, microsecond=0)
                        if now < at:
                            continue
                        if row["remind"] == "less" and not first_today:
                            continue
                        first_today = False
                        key = f"{row['id']}:{step['id']}:{today.isoformat()}:{slot}"
                        if once(f"{key}:1", 1):
                            out.append((row["customer_user"], f"{row['shop']}: {step['task']}",
                                        f"{row['title']} — {slot}", "/me/follow-ups", f"{key}:1"))
                            sent["at_time"] += 1
                        elif row["remind"] == "normal" and now >= at + timedelta(minutes=SECOND_NUDGE_MIN) and once(f"{key}:2", 2):
                            out.append((row["customer_user"], f"🔊 {step['task']}",
                                        f"{row['shop']} — still to do today", "/me/follow-ups?speak=1", f"{key}:2"))
                            sent["second"] += 1
                view = self._view(conn, row, today)
                if view["missed_in_a_row"] >= FAMILY_AFTER_DAYS:
                    week = (today - timedelta(days=today.weekday())).isoformat()
                    if once(f"{row['id']}:shop:{week}", 4):
                        for person in self._shop_people(conn, row["business_id"]):
                            out.append((person, f"{row['name']}: {view['missed_in_a_row']} days missed",
                                        f"{row['title']} — remind or call", f"/biz/{row['business_id']}/follow-ups",
                                        f"fu_shop:{row['id']}:{week}:{person}"))
                            sent["shop"] += 1
                    if row["family_ok"] and row["family_phone"] and once(f"{row['id']}:family:{week}", 5):
                        out.append((self._user_of_phone(conn, row["family_phone"]), f"{row['name']}: {row['title']}",
                                    f"{view['missed_in_a_row']} days missed -- a word from you may help.", "/me/follow-ups",
                                    f"fu_family:{row['id']}:{week}"))
                        sent["family"] += 1
        for args in out:
            self.notify(*args)
        return sent

    # ------------------------------------------------------------------ account deletion
    def delete_user(self, user: str) -> int:
        """The person's own plans stop and lose the number; the shop keeps a nameless record."""
        key = _phone(user)
        with self.store._tx() as conn:
            n = conn.execute("UPDATE fu_plans SET status = 'stopped', customer_user = '', phone = '', family_phone = '',"
                             " name = '—' WHERE customer_user = ? OR (? != '' AND phone = ?)", (user, key, key)).rowcount
            conn.execute("UPDATE fu_plans SET family_phone = '', family_ok = 0 WHERE ? != '' AND family_phone = ?", (key, key))
        return n
