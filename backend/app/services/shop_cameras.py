"""Shop CCTV + AI, phase 1 (owner 2026-12-01, canvas boards 15-19).

The shop's own spare phone reads a still picture from the shop's DVR / NVR every few minutes (the DVR address and
password stay on that phone -- never sent here). It sends the picture to ``read``: one cheap vision call says how many
people are seen and how full each marked rack is. Only those NUMBERS are kept; the picture is dropped at once.

* Never who a person is: no faces, no names, no clothes -- a count only (DPDP: no biometrics without consent).
* Never "thief": a camera reading is a number, not a judgement.
* ``today`` puts the counts beside the shop's own bills (how many came vs how many bills).
* Learning (owner 2026-12-01): a shop that said yes (``learn_ok``) adds its counts to what ASKODOX learns about its
  KIND of business. ``draft_lessons`` turns patterns into NEW lessons; ASKODOX staff approve; approved lessons for the
  person's kind of business go into chat answers -- never naming or counting other shops.
"""
from __future__ import annotations

import json
import re
import sqlite3
import uuid
from collections import Counter, defaultdict
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, Iterable, List, Optional, Sequence, Tuple

from app.database.columns import add_column

IST = timezone(timedelta(hours=5, minutes=30))
ROLES = ("door", "rack", "counter", "gate", "kitchen", "store_room", "other")
RACK_STATES = ("full", "half", "empty", "unknown")
MIN_EVERY_MIN, MAX_EVERY_MIN, DEFAULT_EVERY_MIN = 5, 120, 15
MAX_CAMERAS = 16
MOTION_MIN_GAP_MIN, MOTION_DAILY_MAX = 2, 300  # a picture sent because the scene MOVED: still capped
MAX_RACKS = 8
MAX_PICTURE_BYTES = 1_500_000
MIN_SHOPS_FOR_LESSON = 5
BRANDS = ("hikvision", "cpplus", "dahua", "godrej", "other")

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS shop_camera_settings (business_id TEXT PRIMARY KEY, brand TEXT NOT NULL DEFAULT 'other',"
    " every_min INTEGER NOT NULL DEFAULT 15, learn_ok INTEGER NOT NULL DEFAULT 0, updated_by TEXT, updated_at TEXT)",
    "CREATE TABLE IF NOT EXISTS shop_cameras (business_id TEXT NOT NULL, cam_no INTEGER NOT NULL, name TEXT NOT NULL,"
    " role TEXT NOT NULL, racks TEXT NOT NULL DEFAULT '[]', updated_at TEXT, PRIMARY KEY (business_id, cam_no))",
    "CREATE TABLE IF NOT EXISTS shop_camera_reads (id INTEGER PRIMARY KEY AUTOINCREMENT, business_id TEXT NOT NULL,"
    " cam_no INTEGER NOT NULL, at TEXT NOT NULL, day TEXT NOT NULL, hour INTEGER NOT NULL, people INTEGER,"
    " racks TEXT NOT NULL DEFAULT '{}', counter_staffed INTEGER)",
    "CREATE INDEX IF NOT EXISTS idx_shop_camera_reads_day ON shop_camera_reads(business_id, day)",
    "CREATE TABLE IF NOT EXISTS business_lessons (id TEXT PRIMARY KEY, kit_key TEXT NOT NULL, te TEXT NOT NULL,"
    " en TEXT NOT NULL, route TEXT NOT NULL DEFAULT '', status TEXT NOT NULL DEFAULT 'NEW', source TEXT NOT NULL,"
    " fingerprint TEXT NOT NULL UNIQUE, created_at TEXT NOT NULL, decided_by TEXT, decided_at TEXT)",
)
# Camera team slice 4 (docs/designs/camera-team-more, section 7.7): the smoke / floor / queue answers of a reading.
ADDED_COLUMNS = (("shop_camera_reads", "checks", "TEXT NOT NULL DEFAULT '{}'"),
                 # Rack areas (owner 2026-12-20, camera demo: an empty rack read as "half / full" because the camera did
                 # not know which part of the picture is which rack): {rack name: [x1, y1, x2, y2]} as 0..1 fractions.
                 ("shop_cameras", "areas", "TEXT NOT NULL DEFAULT '{}'"))
MIN_AREA_SIDE = 0.04
CROP_MAX_SIDE = 640
TRIGGERS = ("timer", "motion", "relook", "manual")
FLOOR_STATES = ("spill", "broken", "none")

PROMPT = """You are looking at ONE still picture from a shop's CCTV camera.
Count only. Never describe, name or identify any person; never judge anyone (no "thief", no "suspicious").
Reply ONLY with JSON:
{"people": number of people you can see (0 if none),
 "counter_staffed": true if someone stands behind a billing counter, false if a counter is seen with nobody, null if no counter,
 "racks": {%(racks)s},
 "smoke": true ONLY for smoke or flames where they should not be (a burning box, wire, rack, bin or wall), else false,
 "floor": "spill" for a liquid spill or "broken" for broken glass / a fallen broken item on the walking floor, else "none",
 "queue": number of people standing in line at a billing counter (0 if none, null if no counter)}
For each rack name give "full", "half", "empty" or "unknown" (unknown when you cannot see it).
Racks to judge: %(names)s.%(closeups)s
NOT smoke: a puja lamp, aarti, diyas, agarbatti / incense, camphor, candles, mosquito coils, a stove / tandoor / kadai
flame or cooking, steam, or dust. NOT a spill: a floor that is being mopped or is wet from mopping."""


FIND_PROMPT = """You are looking at ONE still picture from a shop's CCTV camera, taken when the owner set the camera up.
Find each rack / shelf unit / stack of goods that can be seen. %(ask)s
Reply ONLY with JSON:
{"racks": [{"name": short name of what the rack holds, "box": [x1, y1, x2, y2]}]}
box = the rack's area as fractions of the picture width / height (0 = left / top, 1 = right / bottom), covering the
whole rack from its top shelf to its bottom shelf. At most 8 racks. Leave out walls, people, the counter and the floor.
A rack you cannot find: leave it out. Never describe or name any person."""

CLOSEUP_LINE = """
After the whole picture come close-up pictures, one per rack, in this order: %s.
Judge each of those racks ONLY from its own close-up: "full" = shelves mostly stocked, "half" = about half the shelf
space bare, "empty" = mostly bare shelves. Use the whole picture only for people, the counter, smoke and the floor."""


def clean_box(value: Any) -> Optional[List[float]]:
    """[x1, y1, x2, y2] as 0..1 fractions, sorted, at least MIN_AREA_SIDE wide and tall; else None."""
    if not isinstance(value, (list, tuple)) or len(value) != 4:
        return None
    try:
        x1, y1, x2, y2 = (max(0.0, min(1.0, float(v))) for v in value)
    except (TypeError, ValueError):
        return None
    x1, x2 = sorted((x1, x2))
    y1, y2 = sorted((y1, y2))
    if x2 - x1 < MIN_AREA_SIDE or y2 - y1 < MIN_AREA_SIDE:
        return None
    return [round(x1, 4), round(y1, 4), round(x2, 4), round(y2, 4)]


def clean_areas(value: Any, racks: Sequence[str]) -> Dict[str, List[float]]:
    """The owner's drawn (or ASKODOX's found, owner-said-yes) rack areas, only for this camera's rack names."""
    out: Dict[str, List[float]] = {}
    if not isinstance(value, dict):
        return out
    lowered = {str(k).strip().lower(): v for k, v in value.items()}
    for name in racks:
        box = clean_box(lowered.get(name.lower()))
        if box:
            out[name] = box
    return out


def rack_closeups(picture: bytes, areas: Dict[str, List[float]]) -> List[Tuple[str, bytes]]:
    """One small JPEG per drawn rack area (a little margin around it). Pictures stay in memory only."""
    if not areas:
        return []
    try:
        import io

        from PIL import Image

        im = Image.open(io.BytesIO(picture)).convert("RGB")
    except Exception:
        return []
    w, h = im.size
    out: List[Tuple[str, bytes]] = []
    for name, (x1, y1, x2, y2) in areas.items():
        mx, my = (x2 - x1) * 0.04, (y2 - y1) * 0.04
        box = (int(max(0.0, x1 - mx) * w), int(max(0.0, y1 - my) * h), int(min(1.0, x2 + mx) * w),
               int(min(1.0, y2 + my) * h))
        if box[2] - box[0] < 8 or box[3] - box[1] < 8:
            continue
        crop = im.crop(box)
        crop.thumbnail((CROP_MAX_SIDE, CROP_MAX_SIDE))
        buf = io.BytesIO()
        crop.save(buf, format="JPEG", quality=85)
        out.append((name, buf.getvalue()))
    return out


def clean_found(payload: Any, names: Sequence[str]) -> List[Dict[str, Any]]:
    """The vision answer of ``find_racks`` -> [{name, box}] (the owner's names when given, at most MAX_RACKS)."""
    data = payload if isinstance(payload, dict) else {}
    items = data.get("racks") if isinstance(data.get("racks"), list) else []
    wanted = {n.lower(): n for n in names}
    out: List[Dict[str, Any]] = []
    for item in items:
        if not isinstance(item, dict):
            continue
        name = _clean_name(item.get("name"))
        box = clean_box(item.get("box"))
        if not name or not box:
            continue
        if wanted:
            name = wanted.get(name.lower(), "")
            if not name:
                continue
        if name.lower() in [x["name"].lower() for x in out]:
            continue
        out.append({"name": name, "box": box})
    return out[:MAX_RACKS]


def _suspect(checks: Any) -> bool:
    """The last reading saw smoke or asked for a second look (night person): a relook may come before the floor."""
    try:
        data = json.loads(checks or "{}")
    except (TypeError, ValueError):
        return False
    return bool(isinstance(data, dict) and (data.get("smoke") is True or data.get("relook")))


def mark_relook(db_path: str, business_id: str, cam_no: int) -> None:
    """camera_jobs asked the phone for a second look at this camera: let the next picture come early once."""
    with sqlite3.connect(db_path, timeout=30) as conn:
        row = conn.execute("SELECT id, checks FROM shop_camera_reads WHERE business_id = ? AND cam_no = ? ORDER BY id"
                           " DESC LIMIT 1", (business_id, int(cam_no))).fetchone()
        if row is None:
            return
        try:
            data = json.loads(row[1] or "{}")
        except (TypeError, ValueError):
            data = {}
        data["relook"] = True
        conn.execute("UPDATE shop_camera_reads SET checks = ? WHERE id = ?", (json.dumps(data), row[0]))


class CameraError(Exception):
    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _now() -> datetime:
    return datetime.now(IST)


def _clean_name(value: Any, limit: int = 40) -> str:
    return re.sub(r"\s+", " ", str(value or "")).strip()[:limit]


def clean_racks(value: Any) -> List[str]:
    """Rack names the owner gave a camera (what is on it), max 8, no repeats."""
    out: List[str] = []
    for item in value if isinstance(value, list) else []:
        name = _clean_name(item)
        if name and name.lower() not in [x.lower() for x in out]:
            out.append(name)
    return out[:MAX_RACKS]


def clean_reading(payload: Any, racks: Sequence[str]) -> Dict[str, Any]:
    """The vision answer -> {people, counter_staffed, racks{name: state}}; anything odd becomes unknown / None."""
    data = payload if isinstance(payload, dict) else {}
    try:
        people = int(data.get("people"))
        people = people if 0 <= people <= 500 else None
    except (TypeError, ValueError):
        people = None
    staffed = data.get("counter_staffed")
    staffed = staffed if isinstance(staffed, bool) else None
    seen = data.get("racks") if isinstance(data.get("racks"), dict) else {}
    lowered = {str(k).strip().lower(): str(v).strip().lower() for k, v in seen.items()}
    states = {name: (lowered.get(name.lower()) if lowered.get(name.lower()) in RACK_STATES else "unknown")
              for name in racks}
    smoke = data.get("smoke")
    smoke = smoke if isinstance(smoke, bool) else None
    floor = str(data.get("floor") or "").strip().lower()
    floor = floor if floor in FLOOR_STATES else None
    try:
        queue = int(data.get("queue"))
        queue = queue if 0 <= queue <= 200 else None
    except (TypeError, ValueError):
        queue = None
    return {"people": people, "counter_staffed": staffed, "racks": states, "smoke": smoke, "floor": floor,
            "queue": queue}


def _ask(image_service: Any, images: List[Tuple[bytes, str]], prompt: str) -> Any:
    """One bounded vision call; any failure is "no answer"."""
    if image_service is None or not hasattr(image_service, "analyze_with_prompt"):
        return None
    try:
        try:
            payload, _calls = image_service.analyze_with_prompt(images, prompt, max_models=1,
                                                                allow_second_provider=False, fast=True)
        except TypeError:
            payload, _calls = image_service.analyze_with_prompt(images, prompt, max_models=1,
                                                                allow_second_provider=False)
    except Exception:
        return None
    return payload


class ShopCameras:
    def __init__(self, db_path: str, store: Any) -> None:
        self.db_path = db_path
        self.store = store
        with self._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            for table, column, kind in ADDED_COLUMNS:
                if column not in {r[1] for r in conn.execute(f"PRAGMA table_info({table})")}:
                    add_column(conn, f"ALTER TABLE {table} ADD COLUMN {column} {kind}")

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=30)
        conn.row_factory = sqlite3.Row
        return conn

    def _allow(self, business_id: str, user: str, permission: str) -> None:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, permission)

    def _look(self, business_id: str, image_service: Any, images: List[Tuple[bytes, str]], prompt: str) -> Any:
        """One look, written into the camera cost book (what the cameras really cost a shop a day)."""
        from app.services import ai_usage_meter, camera_plan_look

        with ai_usage_meter.collect() as rows:
            payload = _ask(image_service, images, prompt)
        if rows:
            camera_plan_look.note_cost(self.db_path, business_id, "rack", _now().date().isoformat(), rows)
        return payload

    def _picture_may_go(self, business_id: str) -> None:
        """No fixed camera's picture goes to an AI where children or patients are (owner 2026-12-22). When the shop's
        kind cannot be read, nothing goes either."""
        from app.services.camera_eyes import CameraEyes

        try:
            closed = CameraEyes(self.db_path, self.store)._plan(business_id)["no_guess"]
        except Exception:
            closed = True
        if closed:
            raise CameraError(403, "no_guess", "In this business no camera picture goes to an AI.")

    # ---- setup (owner / manager) ----
    def setup(self, business_id: str, user: str) -> Dict[str, Any]:
        self._allow(business_id, user, "reports")
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM shop_camera_settings WHERE business_id = ?", (business_id,)).fetchone()
            cams = conn.execute("SELECT * FROM shop_cameras WHERE business_id = ? ORDER BY cam_no",
                                (business_id,)).fetchall()
        return {
            "brand": row["brand"] if row else "",
            "every_min": int(row["every_min"]) if row else DEFAULT_EVERY_MIN,
            "learn_ok": bool(row["learn_ok"]) if row else False,
            "cameras": [{"cam_no": int(c["cam_no"]), "name": c["name"], "role": c["role"],
                         "racks": json.loads(c["racks"] or "[]"), "areas": json.loads(c["areas"] or "{}")}
                        for c in cams],
            "brands": list(BRANDS),
        }

    def save(self, business_id: str, user: str, *, brand: str, every_min: int, learn_ok: bool,
             cameras: Iterable[Dict[str, Any]]) -> Dict[str, Any]:
        self._allow(business_id, user, "settings")
        brand = brand if brand in BRANDS else "other"
        every = max(MIN_EVERY_MIN, min(MAX_EVERY_MIN, int(every_min or DEFAULT_EVERY_MIN)))
        rows: List[Tuple[int, str, str, str, str]] = []
        for cam in list(cameras)[:MAX_CAMERAS]:
            try:
                no = int(cam.get("cam_no"))
            except (TypeError, ValueError):
                continue
            if not 1 <= no <= 64 or any(r[0] == no for r in rows):
                continue
            role = cam.get("role") if cam.get("role") in ROLES else "other"
            racks = clean_racks(cam.get("racks")) if role == "rack" else []
            areas = clean_areas(cam.get("areas"), racks)
            rows.append((no, _clean_name(cam.get("name")) or f"Camera {no}", role, json.dumps(racks, ensure_ascii=False),
                         json.dumps(areas, ensure_ascii=False)))
        now = _now().isoformat()
        with self._connect() as conn:
            conn.execute("INSERT INTO shop_camera_settings (business_id, brand, every_min, learn_ok, updated_by,"
                         " updated_at) VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(business_id) DO UPDATE SET brand ="
                         " excluded.brand, every_min = excluded.every_min, learn_ok = excluded.learn_ok, updated_by ="
                         " excluded.updated_by, updated_at = excluded.updated_at",
                         (business_id, brand, every, 1 if learn_ok else 0, user, now))
            conn.execute("DELETE FROM shop_cameras WHERE business_id = ?", (business_id,))
            conn.executemany("INSERT INTO shop_cameras (business_id, cam_no, name, role, racks, areas, updated_at)"
                             " VALUES (?, ?, ?, ?, ?, ?, ?)", [(business_id, *r, now) for r in rows])
        return self.setup(business_id, user)

    # ---- the shop phone's reading ----
    def read(self, business_id: str, user: str, cam_no: int, picture: bytes, mime: str,
             image_service: Any, trigger: str = "timer") -> Dict[str, Any]:
        """One picture -> numbers. Any member of the shop (the spare phone signs in as one). Picture never stored."""
        self._allow(business_id, user, "view")
        if not picture or len(picture) > MAX_PICTURE_BYTES:
            raise CameraError(413, "picture_size", "Send one small picture.")
        with self._connect() as conn:
            cam = conn.execute("SELECT * FROM shop_cameras WHERE business_id = ? AND cam_no = ?",
                               (business_id, int(cam_no))).fetchone()
            settings = conn.execute("SELECT every_min FROM shop_camera_settings WHERE business_id = ?",
                                    (business_id,)).fetchone()
            last = conn.execute("SELECT at, checks FROM shop_camera_reads WHERE business_id = ? AND cam_no = ? ORDER BY"
                                " id DESC LIMIT 1", (business_id, int(cam_no))).fetchone()
        if cam is None:
            raise CameraError(404, "no_camera", "Set this camera up first.")
        self._picture_may_go(business_id)
        every = int(settings["every_min"]) if settings else DEFAULT_EVERY_MIN
        now = _now()
        trigger = trigger if trigger in TRIGGERS else "timer"
        if trigger == "relook" and not (last is not None and _suspect(last["checks"])):
            trigger = "timer"  # a second look is only for a camera that just saw smoke / someone at night
        motion = trigger in ("motion", "relook")  # the phone saw the picture change (or the server asked again)
        if last is not None:
            gap = (now - datetime.fromisoformat(last["at"])).total_seconds() / 60
            floor = MOTION_MIN_GAP_MIN if motion else max(MIN_EVERY_MIN, every)
            if gap < floor - 0.5:  # the cost guard: never faster than the shop's own setting (motion: 2 min)
                raise CameraError(429, "too_soon", f"Next reading after {every} minutes.")
        if motion:
            with self._connect() as conn:
                today_n = conn.execute("SELECT COUNT(*) FROM shop_camera_reads WHERE business_id = ? AND cam_no = ?"
                                       " AND day = ?", (business_id, int(cam_no), now.date().isoformat())).fetchone()[0]
            if today_n >= MOTION_DAILY_MAX:
                raise CameraError(429, "daily_cap", "Enough readings for this camera today.")
        racks = json.loads(cam["racks"] or "[]")
        closeups = rack_closeups(picture, clean_areas(json.loads(cam["areas"] or "{}"), racks))
        order = ", ".join(f'picture {i + 2} = "{name}"' for i, (name, _jpeg) in enumerate(closeups))
        prompt = PROMPT % {"racks": ", ".join(f'"{r}": "full|half|empty|unknown"' for r in racks),
                           "names": ", ".join(racks) or "none",
                           "closeups": (CLOSEUP_LINE % order) if closeups else ""}
        images = [(picture, mime or "image/jpeg")] + [(jpeg, "image/jpeg") for _name, jpeg in closeups]
        payload = self._look(business_id, image_service, images, prompt)
        reading = clean_reading(payload, racks)
        staffed = reading["counter_staffed"]
        checks = {k: reading[k] for k in ("smoke", "floor", "queue") if reading.get(k) is not None}
        with self._connect() as conn:
            conn.execute("INSERT INTO shop_camera_reads (business_id, cam_no, at, day, hour, people, racks,"
                         " counter_staffed, checks) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                         (business_id, int(cam_no), now.isoformat(), now.date().isoformat(), now.hour,
                          reading["people"], json.dumps(reading["racks"], ensure_ascii=False),
                          None if staffed is None else (1 if staffed else 0), json.dumps(checks)))
        return {"cam_no": int(cam_no), "at": now.isoformat(), **reading, "next_in_min": every, "trigger": trigger,
                "role": cam["role"], "name": cam["name"]}

    # ---- rack areas at setup: ASKODOX finds the racks, the owner says yes or draws ----
    def find_racks(self, business_id: str, user: str, picture: bytes, mime: str, names: Sequence[str],
                   image_service: Any) -> Dict[str, Any]:
        """One setup picture -> where each rack is ([{name, box}]). Nothing is saved until the owner says yes."""
        self._allow(business_id, user, "settings")
        if not picture or len(picture) > MAX_PICTURE_BYTES:
            raise CameraError(413, "picture_size", "Send one small picture.")
        self._picture_may_go(business_id)
        names = clean_racks(list(names or []))
        ask = ("Find these racks by what they hold: " + ", ".join(f'"{n}"' for n in names) + ". Use exactly these names."
               if names else "Name each rack by what it holds, in 1-3 English words (e.g. \"Rice bags\", \"Biscuits\").")
        payload = self._look(business_id, image_service, [(picture, mime or "image/jpeg")], FIND_PROMPT % {"ask": ask})
        found = clean_found(payload, names)
        return {"racks": found, "missing": [n for n in names if n.lower() not in [f["name"].lower() for f in found]],
                "read": bool(found)}

    # ---- what the owner sees ----
    def today(self, business_id: str, user: str, day: Optional[str] = None) -> Dict[str, Any]:
        self._allow(business_id, user, "reports")
        day = day or _now().date().isoformat()
        with self._connect() as conn:
            reads = conn.execute("SELECT r.*, c.role, c.name FROM shop_camera_reads r LEFT JOIN shop_cameras c ON"
                                 " c.business_id = r.business_id AND c.cam_no = r.cam_no WHERE r.business_id = ? AND"
                                 " r.day = ? ORDER BY r.id", (business_id, day)).fetchall()
            bills = 0
            try:
                bills = int(conn.execute("SELECT COUNT(*) FROM pos_invoices WHERE business_id = ? AND local_date = ?"
                                         " AND doc_kind = 'invoice' AND status != 'cancelled'",
                                         (business_id, day)).fetchone()[0])
            except sqlite3.Error:
                bills = 0
        hourly: Dict[int, int] = defaultdict(int)
        per_reading: Dict[str, int] = defaultdict(int)
        rack_now: Dict[str, Dict[str, Any]] = {}
        empties: Counter = Counter()
        unstaffed = 0
        for r in reads:
            if r["people"] is not None and r["role"] in ("door", "counter", "gate", "other", None):
                per_reading[r["at"][:16]] += int(r["people"])
            for name, state in json.loads(r["racks"] or "{}").items():
                if state == "empty" and (rack_now.get(name) or {}).get("state") != "empty":
                    empties[name] += 1
                rack_now[name] = {"name": name, "state": state, "at": r["at"], "camera": r["name"] or ""}
            if r["counter_staffed"] == 0:
                unstaffed += 1
        for at, people in per_reading.items():
            hour = int(at[11:13])
            hourly[hour] = max(hourly[hour], people)
        busy = sorted(hourly.items(), key=lambda kv: (-kv[1], kv[0]))
        busy_hour = busy[0][0] if busy and busy[0][1] > 0 else None
        return {
            "day": day,
            "readings": len(reads),
            "bills": bills,
            "peak_people": max(hourly.values()) if hourly else 0,
            "busy_hour": busy_hour,
            "hourly": [{"hour": h, "people": hourly.get(h, 0)} for h in range(6, 24)],
            "racks": list(rack_now.values()),
            "rack_empty_times": dict(empties),
            "counter_unstaffed_times": unstaffed,
            "note": "Counts from pictures every few minutes -- people seen at a time, not everyone who came in.",
        }

    def brief_line(self, business_id: str, user: str, day: str) -> Optional[Dict[str, Any]]:
        """Yesterday in one line for the morning brief; None when no camera read that day."""
        try:
            out = self.today(business_id, user, day)
        except Exception:
            return None
        if not out["readings"]:
            return None
        empties = out["rack_empty_times"]
        top = max(empties.items(), key=lambda kv: kv[1]) if empties else None
        return {"busy_hour": out["busy_hour"], "peak_people": out["peak_people"], "bills": out["bills"],
                "rack": top[0] if top else "", "rack_empty_times": top[1] if top else 0,
                "route": f"/pos/{business_id}/cameras"}

    # ---- learning across shops (consented, kind-level, staff-approved) ----
    def draft_lessons(self, kit_of: Callable[[str], str], days: int = 28) -> int:
        """Patterns from consenting shops -> NEW lessons for their kind of business (no shop names, no counts).
        ``kit_of(business_id)`` gives the shop's kind key. Returns how many drafts were added."""
        since = (_now() - timedelta(days=days)).date().isoformat()
        with self._connect() as conn:
            shops = [r["business_id"] for r in conn.execute(
                "SELECT business_id FROM shop_camera_settings WHERE learn_ok = 1").fetchall()]
            peaks: Dict[str, Counter] = defaultdict(Counter)
            racky: Dict[str, int] = defaultdict(int)
            members: Dict[str, int] = defaultdict(int)
            for shop in shops:
                kind = kit_of(shop)
                if not kind:
                    continue
                rows = conn.execute("SELECT hour, MAX(people) AS p FROM shop_camera_reads WHERE business_id = ? AND"
                                    " day >= ? AND people IS NOT NULL GROUP BY hour", (shop, since)).fetchall()
                if not rows:
                    continue
                members[kind] += 1
                best = max(rows, key=lambda r: (r["p"] or 0))
                if best["p"]:
                    peaks[kind][int(best["hour"])] += 1
                empty = conn.execute("SELECT COUNT(*) FROM shop_camera_reads WHERE business_id = ? AND day >= ? AND"
                                     " racks LIKE '%\"empty\"%' AND hour BETWEEN ? AND ?",
                                     (shop, since, max(0, int(best["hour"]) - 2), int(best["hour"]))).fetchone()[0]
                if empty:
                    racky[kind] += 1
            added = 0
            now = _now().isoformat()
            for kind, count in members.items():
                if count < MIN_SHOPS_FOR_LESSON:
                    continue
                if peaks[kind]:
                    hour, votes = peaks[kind].most_common(1)[0]
                    if votes * 2 >= count:
                        end = (hour + 2) % 24
                        added += self._add(conn, kind, (
                            f"ఈ రకం బిజినెస్‌లో ఎక్కువ రద్దీ సాధారణంగా {hour}–{end} గంటల మధ్య ఉంటుంది. ఆ టైమ్‌కి ముందే"
                            f" ర్యాక్స్ నింపి, కౌంటర్ దగ్గర ఇంకొకరిని ఉంచితే అమ్మకం తగ్గదు.",
                            f"In this kind of business the rush usually comes between {hour}:00 and {end}:00. Fill the"
                            f" racks before it and keep one more person at the counter so no sale is lost."),
                            "/pos/{id}/cameras", f"peak:{kind}:{hour}", now)
                if racky[kind] * 2 >= count:
                    added += self._add(conn, kind, (
                        "రద్దీకి ముందే ర్యాక్ ఖాళీ అవుతోంది — ఆ ర్యాక్ వస్తువులకు తక్కువ స్టాక్ గుర్తు పెడితే ముందే ఆర్డర్ వేయవచ్చు.",
                        "Racks run empty just before the rush -- set a low-stock level for those items so the order"
                        " goes out early."), "/pos/{id}/automations", f"rack:{kind}", now)
        return added

    @staticmethod
    def _add(conn: sqlite3.Connection, kind: str, texts: Tuple[str, str], route: str, fingerprint: str,
             now: str) -> int:
        cur = conn.execute("INSERT OR IGNORE INTO business_lessons (id, kit_key, te, en, route, status, source,"
                           " fingerprint, created_at) VALUES (?, ?, ?, ?, ?, 'NEW', 'cameras', ?, ?)",
                           (uuid.uuid4().hex[:16], kind, texts[0], texts[1], route, fingerprint, now))
        return cur.rowcount or 0

    def lessons(self, status: str = "NEW") -> List[Dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM business_lessons WHERE status = ? ORDER BY created_at DESC LIMIT 200",
                                (status,)).fetchall()
        return [dict(r) for r in rows]

    def decide(self, lesson_id: str, staff: str, approve: bool) -> Dict[str, Any]:
        with self._connect() as conn:
            cur = conn.execute("UPDATE business_lessons SET status = ?, decided_by = ?, decided_at = ? WHERE id = ?",
                               ("APPROVED" if approve else "REJECTED", staff, _now().isoformat(), lesson_id))
            if not cur.rowcount:
                raise CameraError(404, "no_lesson", "Lesson not found.")
            row = conn.execute("SELECT * FROM business_lessons WHERE id = ?", (lesson_id,)).fetchone()
        return dict(row)

    def approved_for(self, kinds: Iterable[str], limit: int = 4) -> List[Dict[str, Any]]:
        """Approved lessons for these kinds of business, for chat answers (never names / counts other shops)."""
        keys = [k for k in kinds if k]
        if not keys:
            return []
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT te, en, route, kit_key FROM business_lessons WHERE status = 'APPROVED' AND kit_key IN (%s)"
                " ORDER BY decided_at DESC LIMIT ?" % ",".join("?" * len(keys)), (*keys, limit)).fetchall()
        return [dict(r) for r in rows]
