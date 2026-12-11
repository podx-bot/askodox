"""Camera eyes, phase 1 (owner 2026-12-10, design docs/designs/camera-eyes/design_draft.md).

The shop's spare phone ("camera phone") watches the shop's DVR itself: it counts moving things crossing a drawn line
(trips at unloading, cutting, the door), reads the scale display, and guards the shop at night. EVERYTHING is worked
out on that phone. This server only:

* gives the plan for the shop's kind of business (which camera can do which job) and tonight's guard hours;
* keeps SEALED boxes of counts (AES-GCM, the key never comes here) for 7 days, so the owner's own phone can take them;
* turns a night "movement" from the camera phone into ONE loud alarm on the owner's phone (never on the camera phone,
  never more than 6 a night, never after "ఈ రాత్రికి ఆపు");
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

IST = timezone(timedelta(hours=5, minutes=30))
BOX_DAYS = 7
MAX_BOXES = 2100            # a box only when something happened; 7 days of a busy shop fits
MAX_BOX_CHARS = 16_000
ALERTS_A_NIGHT = 6
ALERT_DAYS = 30
GUESSES_A_SHOP_DAY = 24
GUESSES_AN_ACCOUNT_DAY = 48
ASKS_A_SHOP_DAY = 60
DOWN_AFTER_MIN = 15
DEFAULT_NIGHT = ("22:00", "06:00")
MAX_PICTURE_BYTES = 1_500_000
READERS = ("owner", "manager")

# ------------------------------------------------------------------------------------------------ pieces + plans
PIECES: Tuple[Dict[str, Any], ...] = (
    {"key": "line", "ready": True, "te": "గీత దాటినవి", "en": "Line crossings"},
    {"key": "zone", "ready": True, "te": "ఒక చోట ఎంతమంది", "en": "How many in a spot"},
    {"key": "display", "ready": True, "te": "కాటా అంకె", "en": "Scale display"},
    {"key": "motion", "ready": True, "te": "రాత్రి కదలిక", "en": "Night movement"},
    {"key": "ask", "ready": True, "te": "సందేహం ఉంటే AI కి ఒక ఫోటో", "en": "One doubt picture to the AI"},
    {"key": "fill", "ready": True, "te": "rack నిండిందా (ఇప్పటికే ఉంది)", "en": "Rack fullness (already there)"},
    {"key": "dwell", "ready": False, "te": "ఎంతసేపు నిలబడ్డారు (త్వరలో)", "en": "How long someone waits (soon)"},
)

PLACES: Dict[str, Dict[str, Any]] = {
    "unload_meat": {"key": "unload", "pieces": ["line", "display"], "te": "కాటా + బండి దించే చోటు",
                    "en": "Scale + unloading spot",
                    "what_te": "ఎన్ని trips దించారు, కాటా అంకె", "what_en": "Trips unloaded and the scale number"},
    "unload": {"key": "unload", "pieces": ["line"], "te": "సరుకు దించే చోటు", "en": "Unloading spot",
               "what_te": "బస్తాలు / బాక్సులు ఎన్ని trips", "what_en": "Trips of sacks / boxes"},
    "cut": {"key": "cut", "pieces": ["line"], "te": "కోసే చోటు", "en": "Cutting spot",
            "what_te": "కోసే చోటుకి ఎన్ని trips", "what_en": "Trips to the cutting spot"},
    "door": {"key": "door", "pieces": ["line"], "te": "లోపలికి వచ్చే దారి", "en": "Door",
             "what_te": "లోపలికి / బయటకి ఎంతమంది (సుమారు)", "what_en": "About how many came in / went out"},
    "counter": {"key": "counter", "pieces": ["zone"], "te": "billing counter", "en": "Billing counter",
                "what_te": "counter దగ్గర ఎంతమంది వేచి ఉన్నారు", "what_en": "How many wait at the counter"},
    "kitchen": {"key": "kitchen", "pieces": ["motion"], "te": "వంటగది", "en": "Kitchen",
                "what_te": "shop మూసిన తర్వాత కదలిక", "what_en": "Movement after closing"},
    "night": {"key": "night", "pieces": ["motion"], "te": "రాత్రి కాపలా", "en": "Night guard",
              "what_te": "shop మూసిన తర్వాత కదలిక వస్తే alert", "what_en": "Alert on movement after closing"},
}

# Every pos_store.TEMPLATES key has its own row (a test checks); an unknown kind gets "general".
PLANS: Dict[str, Dict[str, Any]] = {
    "meat_fish": {"places": ["unload_meat", "cut", "door", "night"], "night_on": True},
    "kirana": {"places": ["unload", "door", "counter", "night"], "night_on": True},
    "supermarket": {"places": ["unload", "door", "counter", "night"], "night_on": True},
    "wholesale": {"places": ["unload", "door", "counter", "night"], "night_on": True},
    "vegetables": {"places": ["unload", "door", "counter", "night"], "night_on": False},
    "bakery": {"places": ["unload", "door", "counter", "night"], "night_on": True},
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
)

GUESS_PROMPT = """You are looking at ONE still picture from a shop's CCTV camera (faces are blurred on purpose).
Never describe, name or identify any person. Decide which ONE job this camera is best placed for.
Jobs you may pick (key: meaning): %(places)s
Reply ONLY with JSON:
{"place": one key from the list,
 "line": [x1, y1, x2, y2] a line across the path things move through (0..1 of width / height), or null,
 "inside": "a" if the shop's inside is on the left of the line going from (x1,y1) to (x2,y2), "b" if on the right,
 "display": [left, top, right, bottom] of a weighing scale's WEIGHT digits (0..1), or null if no scale display}"""

ASK_PROMPT = """This is a small crop of a weighing scale's display. Read ONLY the weight it shows, in kg.
Reply ONLY with JSON: {"kg": the number with its decimal point, or null if you cannot read it for sure}"""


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
    """Tonight's guard window around ``at`` as two moments (start may be today or yesterday; end after start)."""
    local = at.astimezone(IST)
    sh, sm = (int(x) for x in start.split(":"))
    eh, em = (int(x) for x in end.split(":"))
    base = datetime.fromisoformat(night_day(local)).replace(tzinfo=IST)
    begin = base.replace(hour=sh, minute=sm)
    finish = base.replace(hour=eh, minute=em)
    if finish <= begin:
        finish += timedelta(days=1)  # past midnight (the usual case)
    return begin, finish


def plan_for(kind: str) -> Dict[str, Any]:
    plan = PLANS.get(kind) or PLANS["general"]
    places = []
    for ref in plan["places"]:
        p = PLACES[ref]
        places.append({"key": p["key"], "te": p["te"], "en": p["en"], "pieces": list(p["pieces"]),
                       "what_te": p["what_te"], "what_en": p["what_en"],
                       "night_default": bool(plan["night_on"]) if p["key"] == "night" else False})
    return {"kind": kind if kind in PLANS else "general", "places": places,
            "private_rooms": bool(plan.get("private_rooms")),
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
    box = data.get("display")
    if isinstance(box, list) and len(box) == 4:
        b = [_unit(v) for v in box]
        if None not in b and b[2] > b[0] + 0.02 and b[3] > b[1] + 0.02:
            out["display"] = b
    return out


def clean_kg(payload: Any) -> Optional[float]:
    data = payload if isinstance(payload, dict) else {}
    try:
        kg = float(data.get("kg"))
    except (TypeError, ValueError):
        return None
    return round(kg, 3) if 0.05 <= kg <= 500 else None


def alarm_text(cam_name: str, at: datetime) -> Dict[str, str]:
    when = at.astimezone(IST).strftime("%I:%M %p").lstrip("0")
    cam = cam_name or "కెమెరా"
    return {"title": "కెమెరా కళ్ళు · రాత్రి కాపలా",
            "text": f"{cam} దగ్గర కదలిక, {when}. Camera eyes: movement at {cam}, {when}."}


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

    def _kind(self, business_id: str) -> str:
        with self.store._connect() as conn:
            row = self.store._business_row(conn, business_id)
            try:
                kit = self.store._kit(conn, business_id, row["template"] or "")
                kind = str(kit.get("kind") or "")
            except Exception:
                kind = ""
        return kind if kind in PLANS else (row["template"] if row["template"] in PLANS else "general")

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
        out = plan_for(self._kind(business_id))
        out["night"] = self._night_hours(business_id)
        out["server_time"] = _iso(_now())
        with self._connect() as conn:
            dev = conn.execute("SELECT created_at, last_seen, guard_from, guard_to FROM camera_eye_devices"
                               " WHERE business_id = ?", (business_id,)).fetchone()
        out["device"] = dict(dev) if dev else None
        out["listening"] = self._listens(business_id, user)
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
                  push: Any = None, news: bool = False) -> Dict[str, Any]:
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
        if news and push is not None:
            hour = now.astimezone(IST).strftime("%Y%m%d%H")
            for reader in self._readers(business_id):
                try:
                    push.notify_async(reader, title="కెమెరా కళ్ళు", body="కొత్త లెక్క వచ్చింది. Camera eyes: new counts.",
                                      route=f"/pos/{business_id}/camera-eyes",
                                      event_key=f"camera_eyes:box:{business_id}:{hour}")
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
        """"ఈ రాత్రికి ఆపు": no more alarms this night for the shop."""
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
              push: Any = None) -> Dict[str, Any]:
        """Movement while the shop is closed, seen by the camera phone. ONE alarm, within the caps."""
        device = self._device(business_id, user, secret)
        now = _now()
        day = night_day(now)
        name = re.sub(r"\s+", " ", str(cam_name or "")).strip()[:40]
        with self._connect() as conn:
            if conn.execute("SELECT 1 FROM camera_eye_quiet WHERE business_id = ? AND night_day = ?",
                            (business_id, day)).fetchone():
                return {"sent": 0, "reason": "quiet"}
            count = conn.execute("SELECT COUNT(*) FROM camera_eye_alerts WHERE business_id = ? AND night_day = ?"
                                 " AND kind = 'motion'", (business_id, day)).fetchone()[0]
            if count >= ALERTS_A_NIGHT:
                return {"sent": 0, "reason": "night_cap"}
            alert_id = uuid.uuid4().hex
            conn.execute("INSERT INTO camera_eye_alerts (id, business_id, cam_name, at, night_day, kind)"
                         " VALUES (?, ?, ?, ?, ?, 'motion')", (alert_id, business_id, name, _iso(now), day))
            conn.execute("UPDATE camera_eye_devices SET last_seen = ? WHERE business_id = ?", (_iso(now), business_id))
        sent = self._send_alarm(business_id, push, alert_id, alarm_text(name, now), device["push_token"])
        return {"sent": sent, "id": alert_id, "reason": "sent"}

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
            conn.execute("DELETE FROM camera_eye_quiet WHERE night_day < ?", (cut,))
            conn.execute("DELETE FROM camera_eye_usage WHERE day < ?", (cut,))
            conn.execute("DELETE FROM camera_eye_account_usage WHERE day < ?", (cut,))
        return {"boxes": boxes, "alerts": alerts}

    # ---------------------------------------------------------------------------------------------- pictures
    def _use(self, business_id: str, user: str, what: str) -> None:
        day = _now().date().isoformat()
        cap = GUESSES_A_SHOP_DAY if what == "guesses" else ASKS_A_SHOP_DAY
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

    @staticmethod
    def _picture(picture: bytes) -> None:
        if not picture or len(picture) > MAX_PICTURE_BYTES:
            raise EyesError(422, "picture", "Picture could not be read.")

    def guess(self, business_id: str, user: str, picture: bytes, mime: str, images: Any) -> Dict[str, Any]:
        """ONE setup picture (faces blurred on the phone) -> which job this camera does. Picture dropped."""
        self._role(business_id, user, "reports")
        self._picture(picture)
        plan = plan_for(self._kind(business_id))
        keys = [p["key"] for p in plan["places"]]
        if images is None:
            return clean_guess({}, keys)
        self._use(business_id, user, "guesses")
        listing = "; ".join(f"{p['key']}: {p['what_en']}" for p in plan["places"])
        try:
            payload, _ = images.analyze_with_prompt([(picture, mime or "image/jpeg")], GUESS_PROMPT % {"places": listing},
                                                    max_models=1, allow_second_provider=False, fast=True)
        except Exception:
            payload = {}
        return clean_guess(_json(payload), keys)

    def ask(self, business_id: str, user: str, secret: Optional[str], picture: bytes, mime: str,
            images: Any) -> Dict[str, Any]:
        """ONE crop of a scale display the phone could not read -> the weight, or null. Picture dropped."""
        self._device(business_id, user, secret)
        self._picture(picture)
        if images is None:
            return {"kg": None}
        self._use(business_id, user, "asks")
        try:
            payload, _ = images.analyze_with_prompt([(picture, mime or "image/jpeg")], ASK_PROMPT, max_models=1,
                                                    allow_second_provider=False, fast=True)
        except Exception:
            payload = {}
        return {"kg": clean_kg(_json(payload))}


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

