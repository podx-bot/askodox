"""CAMERA JOBS (owner 2026-12-18, docs/designs/camera-jobs/design_draft.md, section 7 is binding).

"A big shop has many staff and many cameras: make each person's work easier, and the MAIN thing is instant alerts
from the cameras they already have, from the CEO down to the sweeper."

* Only signals that already exist make work: the camera phone's counter_wait / arrival hints, and the DVR still
  readings (rack empty, counter with nobody while people wait). Nothing else is claimed.
* Each piece of work goes to the phones of the people who hold that job, else the managers, else the owner.
* Routing is OFF until the owner / a manager says yes. No face, no picture, no person's name; who tapped is not kept.
"""
from __future__ import annotations

import hashlib
import json
import re
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple

from app.database.columns import add_column
from app.services.how_many import how_many

IST = timezone(timedelta(hours=5, minutes=30))
BOSSES = ("owner", "manager")
KEEP_DAYS = 30
PHONE_ITEM_MIN = 20  # an open item from a phone hint closes itself (the phone never says "cleared")
GOING_MIN = 60
NO_REOPEN_MIN = 30
PERSON_HOUR_CAP = 6
SHOP_HOUR_CAP = 30
DEFAULT_EVERY_MIN = 15
# Slice 2b (docs/designs/camera-alerts/, section 8 binding): pass a DVR item on when a NEWER reading still sees it.
PASS_DEFAULT = {"bill": 10, "goods_in": 15, "stock": 30, "floor": 15}
NIGHT_AFTER_MIN = 30     # the day's summary comes this long after the shop's closing time
NIGHT_LATE_MIN = 120     # ... and never later than this after it (server down = no late summary at 3 AM)
NIGHT_BACK_HOURS = 36
# Slice 4 (docs/designs/camera-team-more, section 7 binding): smoke and a person at night are RED and go to everyone.
RED_KINDS = ("smoke", "night_person")
RED_GAP_MIN = 10          # one red alarm a shop per kind per 10 minutes
RED_FRESH_MIN = 10        # the first sighting is confirmed only by a reading of the same camera this fresh
SNOOZE_MIN = 60           # "కాదు": that camera's check sleeps this long
NIGHT_MAX = 6             # night-person alarms a night
EYES_GAP_MIN = 10         # camera eyes rang this recently: no second alarm for the same night
QUEUE_DEFAULT, QUEUE_MIN, QUEUE_MAX = 4, 2, 20
READS_KEEP_DAYS = 30
NIGHT_ROLES = ("door", "gate", "store_room")
# Slice 5: expiry and slow goods rows of the team report; "where is X?" for any member.
EXPIRY_SOON_DAYS = 7
SLOW_MIN_BILL_DAYS = 14
SLOW_FAST_KITS = ("kirana", "supermarket", "vegetables", "bakery", "meat_fish", "restaurant")
SLOW_LONG_KITS = ("jewellery", "hardware", "electronics", "clothing")
RACK_WORDS = {"full": ("నిండుగా", "full"), "half": ("సగం", "half"), "empty": ("ఖాళీ", "empty"),
              "unknown": ("కనిపించలేదు", "not clear")}

# Jobs with a live signal today. te, en, what the person does (te, en).
JOBS: Dict[str, Dict[str, str]] = {
    "bill": {"te": "బిల్లు / కౌంటర్", "en": "Billing counter",
             "do_te": "కౌంటర్ దగ్గర వేచి ఉన్నవారికి బిల్లు వేయండి", "do_en": "Bill the people waiting at the counter"},
    "goods_in": {"te": "సరుకు దించడం", "en": "Goods in",
                 "do_te": "వచ్చిన సరుకు లెక్క చూసి సర్దండి", "do_en": "Count the goods that came and put them away"},
    "stock": {"te": "ర్యాక్ నింపడం", "en": "Fill the racks",
              "do_te": "ఖాళీ అయిన ర్యాక్ నింపండి", "do_en": "Fill the empty rack"},
    "floor": {"te": "నేల శుభ్రత", "en": "Floor",
              "do_te": "కెమెరా చూపిన చోట నేల శుభ్రం చేయండి", "do_en": "Clean the floor where the camera shows"},
    "security": {"te": "సెక్యూరిటీ", "en": "Security",
                 "do_te": "వెంటనే వెళ్ళి చూడండి", "do_en": "Go and look at once"},
}
# Said plainly on the page, never offered as a job (board 24 needs detectors that do not exist yet).
NOT_YET = (
    ("DVR తో క్యాష్ డ్రాయర్ (కౌంటర్ ఫోన్ కెమెరా కళ్ళు చూస్తాయి)", "Cash drawer from the DVR (the counter phone's camera eyes do it)"),
    ("DVR తో టేబుల్స్ (కెమెరా కళ్ళు చూస్తాయి)", "Tables from the DVR (camera eyes do it)"),
    ("గొడవ", "Fights"), ("పాడైన సరుకు", "Spoiled goods"), ("పై కెమెరాతో కార్ట్ vs బిల్లు", "Cart vs bill from a ceiling camera"),
    ("ముఖం గుర్తింపు (ఎప్పటికీ చేయం)", "Face recognition (never)"),
)
ROLE_SUGGEST: Dict[str, Tuple[str, ...]] = {"cashier": ("bill",), "attendant": ("goods_in", "stock")}
KINDS: Dict[str, Dict[str, str]] = {
    "counter_wait": {"job": "bill", "src": "phone", "te": "కౌంటర్ దగ్గర కస్టమర్లు వేచి ఉన్నారు",
                     "en": "Customers are waiting at the counter"},
    "arrival": {"job": "goods_in", "src": "phone", "te": "సరుకు వచ్చింది", "en": "Goods arrived"},
    "counter_empty": {"job": "bill", "src": "dvr", "te": "కౌంటర్‌లో ఎవరూ లేరు, కస్టమర్లు ఉన్నారు",
                      "en": "Nobody at the counter while customers wait"},
    "rack_empty": {"job": "stock", "src": "dvr", "te": "ర్యాక్ ఖాళీ", "en": "Rack is empty"},
    "floor_mess": {"job": "floor", "src": "dvr", "te": "నేల మీద ఏదో ఒలికింది / పగిలింది",
                   "en": "Something spilled or broke on the floor",
                   "after_te": "తుడిచాక కెమెరానే ✓ పెడుతుంది", "after_en": "The camera ticks it once it is clean"},
    "queue": {"job": "bill", "src": "dvr", "te": "కౌంటర్ దగ్గర లైన్ పెద్దగా ఉంది, ఇంకో కౌంటర్ తెరవండి",
              "en": "Long line at the counter: open another counter"},
    "smoke": {"job": "security", "src": "dvr", "te": "కెమెరాలో పొగ / మంట లాగా ఉంది",
              "en": "Smoke or flame seen on a camera"},
    "night_person": {"job": "security", "src": "dvr", "te": "షాపు మూసిన సమయంలో కెమెరాలో మనిషి కనిపించారు",
                     "en": "A person is seen on a camera while the shop is closed"},
}
TO_WORDS = {"job": ("ఆ పని వాళ్ళకు", "to the people with this job"), "manager": ("మేనేజర్‌కు", "to the manager"),
            "owner": ("యజమానికి", "to the owner"), "all": ("అందరికీ", "to everyone")}

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS camera_job_staff (business_id TEXT NOT NULL, phone_key TEXT NOT NULL, job TEXT NOT NULL,"
    " PRIMARY KEY (business_id, phone_key, job))",
    "CREATE TABLE IF NOT EXISTS camera_job_routing (business_id TEXT PRIMARY KEY, on_ INTEGER NOT NULL DEFAULT 0,"
    " by_role TEXT NOT NULL DEFAULT '', at TEXT NOT NULL DEFAULT '')",
    "CREATE TABLE IF NOT EXISTS camera_job_items (id INTEGER PRIMARY KEY AUTOINCREMENT, business_id TEXT NOT NULL,"
    " job TEXT NOT NULL, kind TEXT NOT NULL, place TEXT NOT NULL, src TEXT NOT NULL, status TEXT NOT NULL,"
    " opened_at TEXT NOT NULL, sent_at TEXT, done_at TEXT, done_how TEXT, cams_json TEXT NOT NULL DEFAULT '[]',"
    " to_kind TEXT NOT NULL DEFAULT '', day TEXT NOT NULL)",
    "CREATE UNIQUE INDEX IF NOT EXISTS idx_camera_job_items_open ON camera_job_items(business_id, job, kind, place)"
    " WHERE status IN ('open', 'going')",
    "CREATE INDEX IF NOT EXISTS idx_camera_job_items_day ON camera_job_items(business_id, day)",
    "CREATE TABLE IF NOT EXISTS camera_job_sends (business_id TEXT NOT NULL, user TEXT NOT NULL, at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_camera_job_sends ON camera_job_sends(business_id, at)",
    "CREATE TABLE IF NOT EXISTS camera_job_item_sends (item_id INTEGER NOT NULL, user TEXT NOT NULL,"
    " PRIMARY KEY (item_id, user))",
    "CREATE TABLE IF NOT EXISTS camera_job_nights (business_id TEXT PRIMARY KEY, sent_day TEXT NOT NULL DEFAULT '',"
    " last_at TEXT NOT NULL DEFAULT '')",
    # Slice 3a: a boss's answers to the team report's questions (q='*' = questions stopped for this person).
    "CREATE TABLE IF NOT EXISTS camera_job_team_answers (business_id TEXT NOT NULL, user TEXT NOT NULL,"
    " day TEXT NOT NULL, q TEXT NOT NULL, answer TEXT NOT NULL, at TEXT NOT NULL,"
    " PRIMARY KEY (business_id, user, day, q))",
    # Slice 4: "కాదు" on a red alarm puts that camera's check to sleep; red alarms sent (gap + night cap).
    "CREATE TABLE IF NOT EXISTS camera_job_snooze (business_id TEXT NOT NULL, cam_no INTEGER NOT NULL,"
    " kind TEXT NOT NULL, until TEXT NOT NULL, PRIMARY KEY (business_id, cam_no, kind))",
    "CREATE TABLE IF NOT EXISTS camera_job_red_sends (business_id TEXT NOT NULL, kind TEXT NOT NULL, at TEXT NOT NULL,"
    " night_day TEXT NOT NULL)",
)
# Columns added after slice 2 shipped (ALTER, because CREATE TABLE IF NOT EXISTS never adds a column).
ADDED_COLUMNS = (
    ("camera_job_items", "seen_at", "TEXT"), ("camera_job_items", "step", "INTEGER NOT NULL DEFAULT 0"),
    ("camera_job_items", "stepped_at", "TEXT"), ("camera_job_routing", "night_off", "INTEGER NOT NULL DEFAULT 0"),
    ("camera_job_routing", "smoke_off", "INTEGER NOT NULL DEFAULT 0"),
    ("camera_job_routing", "queue_people", f"INTEGER NOT NULL DEFAULT {QUEUE_DEFAULT}"),
    ("camera_job_routing", "night_watch", "INTEGER NOT NULL DEFAULT 0"),
    ("camera_job_routing", "open_hhmm", "TEXT NOT NULL DEFAULT ''"),
    ("camera_job_routing", "close_hhmm", "TEXT NOT NULL DEFAULT ''"),
)


GOODS_WAIT_DEFAULT = 180  # minutes after a camera-seen arrival before "no supplier bill yet?" is asked
GOODS_BACK_DAYS = 2


def goods_wait_min() -> int:
    """Staff setting (Command Center) `team.goods_wait_min`: supplier bills often come a little later."""
    try:
        from app.services import platform_settings

        return max(0, int(float(platform_settings.get("team.goods_wait_min"))))
    except Exception:
        return GOODS_WAIT_DEFAULT


def pass_min(job: str) -> int:
    """Staff setting (Command Center) `jobs.pass_min_<job>`; never a fixed rule the owner must set."""
    try:
        from app.services import platform_settings

        return max(1, int(float(platform_settings.get(f"jobs.pass_min_{job}"))))
    except Exception:
        return PASS_DEFAULT.get(job, 15)


class JobsError(Exception):
    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _iso(at: datetime) -> str:
    return at.astimezone(timezone.utc).isoformat(timespec="seconds")


def _parse(value: Any) -> Optional[datetime]:
    try:
        at = datetime.fromisoformat(str(value))
    except (TypeError, ValueError):
        return None
    return at if at.tzinfo else at.replace(tzinfo=timezone.utc)


def _checks(value: Any) -> Dict[str, Any]:
    try:
        data = json.loads(value or "{}")
    except (TypeError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def member_id(business_id: str, key: str) -> str:
    """The API never carries a staff member's full number: an opaque id per shop, made with the server's secret."""
    from app.services.person_ref import ref

    return ref(key, f"camera-jobs:{business_id}")


def _older_id(business_id: str, key: str) -> str:
    """The id a page got before 2026-12-28 (a plain hash: beside the last four digits it gives the number away). Only read."""
    return hashlib.sha1(f"{business_id}:{key}".encode("utf-8")).hexdigest()[:12]


def _has(conn: sqlite3.Connection, table: str) -> bool:
    return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (table,)).fetchone() is not None


def night_words(items: Sequence[Any]) -> Optional[str]:
    """The day's summary in plain words; None when the day had no camera work."""
    if not items:
        return None
    n = len(items)
    passed = [i for i in items if int(i["step"] or 0) >= 1]
    te = [f"ఈ రోజు కెమెరా పనులు {n}."]
    en = [f"Camera work today: {n}."]
    if passed:
        lag: Dict[str, int] = {}
        for i in passed:
            lag[i["job"]] = lag.get(i["job"], 0) + 1
        job = max(lag, key=lambda j: (lag[j], j))
        te.append(f"{how_many(len(passed), 'పని', 'పనులు')} మేనేజర్ / మీ దాకా వెళ్ళాయి (ఎక్కువగా {JOBS[job]['te']}).")
        en.append(f"{len(passed)} went on to a manager or you (mostly {JOBS[job]['en']}).")
    took = []
    for i in items:
        if i["done_how"] in ("camera", "hand"):
            a, b = _parse(i["opened_at"]), _parse(i["done_at"])
            if a and b and b >= a:
                took.append((b - a).total_seconds() / 60)
    if took:
        avg = max(1, round(sum(took) / len(took)))
        te.append(f"పూర్తి కావడానికి సుమారు {avg} నిమిషాలు.")
        en.append(f"About {avg} minutes to finish.")
    return " ".join(te) + " " + " ".join(en)


def hhmm(value: Any) -> Optional[str]:
    text = str(value or "").strip()
    parts = text.split(":")
    if len(parts) != 2 or not all(p.isdigit() for p in parts):
        return None
    h, m = int(parts[0]), int(parts[1])
    return f"{h:02d}:{m:02d}" if 0 <= h <= 23 and 0 <= m <= 59 else None


def closed_now(open_at: str, close_at: str, now: Optional[datetime] = None) -> bool:
    """True between the shop's closing and opening time (India time); a shop open past midnight wraps."""
    o, c = hhmm(open_at), hhmm(close_at)
    if not o or not c or o == c:
        return False
    t = (now or _now()).astimezone(IST).strftime("%H:%M")
    if o < c:
        return not (o <= t < c)
    return c <= t < o


def item_level(i: Dict[str, Any]) -> str:
    """red / orange / green / grey, worked out on read (section 8.3), never stored."""
    if i.get("status") == "done":
        return "green"
    if i.get("status") == "closed":
        return "grey"
    if i.get("kind") in RED_KINDS:
        return "red"
    if i.get("status") == "open" and int(i.get("step") or 0) >= 1:
        return "red"
    return "orange"


class CameraJobs:
    def __init__(self, db_path: str, store: Any) -> None:
        self.db_path = db_path
        self.store = store
        with self._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            for table, column, kind in ADDED_COLUMNS:
                have = {r[1] for r in conn.execute(f"PRAGMA table_info({table})")}
                if column not in have:
                    add_column(conn, f"ALTER TABLE {table} ADD COLUMN {column} {kind}")
                    if column == "stepped_at":  # items open before this slice: no pass-on burst at deploy
                        conn.execute("UPDATE camera_job_items SET stepped_at = ? WHERE status IN ('open', 'going')",
                                     (_iso(_now()),))

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=30)
        conn.row_factory = sqlite3.Row
        return conn

    # ------------------------------------------------------------------------------------------ who
    def _role(self, business_id: str, user: str) -> str:
        with self.store._connect() as conn:
            return str(self.store._require(conn, business_id, user, "view"))

    def _owner(self, business_id: str) -> str:
        with self.store._connect() as conn:
            return str(self.store._business_row(conn, business_id)["owner_user_id"])

    def _members(self, business_id: str) -> List[Dict[str, Any]]:
        """Active, not paused members (owner included, flagged)."""
        with self.store._connect() as conn:
            rows = conn.execute("SELECT phone_key, app_user_id, role, label, paused FROM pos_members WHERE"
                                " business_id = ? AND active = 1", (business_id,)).fetchall()
        return [{"key": r["phone_key"], "user": r["app_user_id"], "role": r["role"], "label": r["label"] or "",
                 "paused": bool(r["paused"])} for r in rows]

    def _my_key(self, business_id: str, user: str) -> Optional[str]:
        for m in self._members(business_id):
            if m["user"] == user:
                return str(m["key"])
        return None

    def _jobs_of(self, conn: sqlite3.Connection, business_id: str, key: Optional[str]) -> List[str]:
        if not key:
            return []
        return [r["job"] for r in conn.execute("SELECT job FROM camera_job_staff WHERE business_id = ? AND phone_key = ?",
                                               (business_id, key))]

    def routing_on(self, business_id: str) -> bool:
        with self._connect() as conn:
            row = conn.execute("SELECT on_ FROM camera_job_routing WHERE business_id = ?", (business_id,)).fetchone()
        return bool(row and row["on_"])

    # ------------------------------------------------------------------------------------------ what the shop can get
    def _has_camera(self, business_id: str) -> bool:
        """A DVR / IP camera is set up, or a camera phone is paired (the chat card says "no camera yet" otherwise)."""
        with self._connect() as conn:
            return any(_has(conn, table) and conn.execute(f"SELECT 1 FROM {table} WHERE business_id = ? LIMIT 1",
                                                          (business_id,)).fetchone() is not None
                       for table in ("shop_cameras", "camera_eye_devices"))

    def _offered(self, business_id: str) -> Dict[str, Any]:
        places: List[str] = []
        try:
            from app.services.camera_eyes import CameraEyes

            places = [str(p.get("ref") or p.get("key") or "") for p in CameraEyes(self.db_path, self.store)
                      ._plan(business_id).get("places", [])]
        except Exception:
            places = []
        racks = counter_cam = False
        dvr = counters = 0
        with self._connect() as conn:
            if _has(conn, "shop_cameras"):
                for r in conn.execute("SELECT role, racks FROM shop_cameras WHERE business_id = ?", (business_id,)):
                    racks = racks or bool(json.loads(r["racks"] or "[]"))
                    counter_cam = counter_cam or r["role"] == "counter"
                    dvr += 1
                    counters += 1 if r["role"] == "counter" else 0
        jobs = ["bill"]
        if any(p.startswith("unload") for p in places):
            jobs.append("goods_in")
        if racks:
            jobs.append("stock")
        if dvr:
            jobs.append("floor")
        jobs.append("security")
        needs = []
        if not counter_cam:
            needs.append({"job": "bill", "te": "ఫోన్ కెమెరాతో: కెమెరా కళ్ళలో కౌంటర్ చోటు, స్టాఫ్ చోటు పెట్టి,"
                          " 'వేచి ఉంటే చెప్పు'కి అవును అనండి", "en": "With a phone camera: set the counter spot and the"
                          " staff spot in camera eyes, and say yes to 'tell me when people wait'", "route": "camera-eyes"})
        if "stock" not in jobs:
            needs.append({"job": "stock", "te": "ర్యాక్ ఖాళీ అలర్ట్‌కు DVR కెమెరాలో ర్యాక్ పేర్లు పెట్టండి",
                          "en": "For empty-rack alerts, name the racks on a DVR camera", "route": "cameras"})
        if not dvr:  # section 7.9: say it plainly; camera eyes on a phone already does the counter, tables, the night
            needs.append({"job": "floor", "te": "పొగ / మంట, నేల, పెద్ద లైన్, రాత్రి మనిషి చెక్‌లకు DVR / IP కెమెరా కావాలి."
                          " ఫోన్ కెమెరా కళ్ళు ఇప్పటికే కౌంటర్, సరుకు, టేబుల్స్, రాత్రి చూస్తాయి",
                          "en": "Smoke, floor, long-line and night checks need a DVR / IP camera. Camera eyes on a phone"
                          " already watch the counter, goods, tables and the night", "route": "cameras"})
        return {"jobs": jobs, "needs": needs, "eyes_places": len([p for p in places if p]), "dvr": dvr,
                "counters": counters}

    # ------------------------------------------------------------------------------------------ boss: assignment
    def assign(self, business_id: str, user: str, answer: str, members: Dict[str, Sequence[str]]) -> Dict[str, Any]:
        role = self._role(business_id, user)
        if role not in BOSSES:
            raise JobsError(403, "permission", "Only the owner or a manager gives camera jobs.")
        if answer not in ("yes", "no", "stop"):
            raise JobsError(400, "answer", "Answer yes, no or stop.")
        now = _iso(_now())
        if answer == "no":
            return self.view(business_id, user)
        if answer == "stop":
            with self._connect() as conn:
                conn.execute("INSERT INTO camera_job_routing (business_id, on_, by_role, at) VALUES (?, 0, ?, ?)"
                             " ON CONFLICT(business_id) DO UPDATE SET on_ = 0, by_role = excluded.by_role,"
                             " at = excluded.at", (business_id, role, now))
                conn.execute("UPDATE camera_job_items SET status = 'closed', done_at = ?, done_how = 'time' WHERE"
                             " business_id = ? AND status IN ('open', 'going')", (now, business_id))
            return self.view(business_id, user)
        offered = set(self._offered(business_id)["jobs"])
        by_id = {code(business_id, m["key"]): m for m in self._members(business_id) if m["role"] != "owner"
                 for code in (member_id, _older_id)}
        changes: Dict[str, List[str]] = {}
        for mid, jobs in (members or {}).items():
            m = by_id.get(str(mid))
            if m is None:
                raise JobsError(404, "member", "That staff member is not in this shop.")
            if role == "manager" and m["role"] in BOSSES:
                raise JobsError(403, "permission", "A manager gives jobs only to staff, not to another manager.")
            changes[m["key"]] = sorted({str(j) for j in jobs if str(j) in offered})
        with self._connect() as conn:
            for key, jobs in changes.items():
                conn.execute("DELETE FROM camera_job_staff WHERE business_id = ? AND phone_key = ?", (business_id, key))
                for job in jobs:
                    conn.execute("INSERT OR IGNORE INTO camera_job_staff (business_id, phone_key, job) VALUES (?, ?, ?)",
                                 (business_id, key, job))
            conn.execute("INSERT INTO camera_job_routing (business_id, on_, by_role, at) VALUES (?, 1, ?, ?)"
                         " ON CONFLICT(business_id) DO UPDATE SET on_ = 1, by_role = excluded.by_role,"
                         " at = excluded.at", (business_id, role, now))
        self._give_tile(business_id, [k for k, jobs in changes.items() if jobs])
        return self.view(business_id, user)

    def _give_tile(self, business_id: str, keys: Iterable[str]) -> None:
        """A person given a camera job also gets the page's tile (when the owner ticked tools for them)."""
        with self.store._connect() as conn:
            for key in keys:
                row = conn.execute("SELECT tools FROM pos_members WHERE business_id = ? AND phone_key = ?",
                                   (business_id, key)).fetchone()
                if row is None or row["tools"] is None:
                    continue
                try:
                    tools = list(json.loads(row["tools"]))
                except (TypeError, ValueError):
                    continue
                if "camerajobs" not in tools:
                    tools.append("camerajobs")
                    conn.execute("UPDATE pos_members SET tools = ? WHERE business_id = ? AND phone_key = ?",
                                 (json.dumps(tools), business_id, key))

    # ------------------------------------------------------------------------------------------ reading the page
    def view(self, business_id: str, user: str) -> Dict[str, Any]:
        role = self._role(business_id, user)
        boss = role in BOSSES
        day = _now().astimezone(IST).date().isoformat()
        my_key = self._my_key(business_id, user)
        with self._connect() as conn:
            my_jobs = self._jobs_of(conn, business_id, my_key)
            items = [dict(r) for r in conn.execute("SELECT * FROM camera_job_items WHERE business_id = ? AND day = ?"
                                                   " ORDER BY id DESC LIMIT 200", (business_id, day))]
            routing = conn.execute("SELECT on_, by_role, at, night_off, smoke_off, queue_people, night_watch,"
                                   " open_hhmm, close_hhmm FROM camera_job_routing WHERE business_id = ?",
                                   (business_id,)).fetchone()
            staff_rows = conn.execute("SELECT phone_key, job FROM camera_job_staff WHERE business_id = ?",
                                      (business_id,)).fetchall()
        totals = {"made": len(items), "camera": sum(1 for i in items if i["done_how"] == "camera"),
                  "hand": sum(1 for i in items if i["done_how"] == "hand"),
                  "time": sum(1 for i in items if i["done_how"] == "time"),
                  "open": sum(1 for i in items if i["status"] in ("open", "going")),
                  "passed": sum(1 for i in items if int(i.get("step") or 0) >= 1)}
        took = [(_parse(i["done_at"]) - _parse(i["opened_at"])).total_seconds() / 60 for i in items
                if i["done_how"] in ("camera", "hand") and _parse(i["done_at"]) and _parse(i["opened_at"])]
        totals["avg_fix_min"] = max(1, round(sum(took) / len(took))) if took else None
        shown = items if boss else [i for i in items if (i["job"] in my_jobs or i["kind"] in RED_KINDS)
                                    and i["status"] in ("open", "going")]
        out: Dict[str, Any] = {
            "role": role, "boss": boss, "on": bool(routing and routing["on_"]), "my_jobs": my_jobs,
            "jobs": [{"key": k, **v} for k, v in JOBS.items()], "totals": totals,
            "items": [self._item_out(i) for i in shown],
            "not_yet": [{"te": te, "en": en} for te, en in NOT_YET],
            "gate_ok": boss or "security" in my_jobs,
            "has_camera": self._has_camera(business_id),
        }
        if boss:
            try:
                out["chain_ok"] = len(self._chain_shops(user)) >= 2
            except Exception:
                out["chain_ok"] = False
        if boss:
            offered = self._offered(business_id)
            held: Dict[str, List[str]] = {}
            for r in staff_rows:
                held.setdefault(r["phone_key"], []).append(r["job"])
            people = []
            for m in self._members(business_id):
                if m["role"] == "owner" or m["paused"]:
                    continue
                suggest = [j for j in ROLE_SUGGEST.get(m["role"], ()) if j in offered["jobs"]]
                people.append({"id": member_id(business_id, m["key"]), "label": m["label"], "last4": m["key"][-4:],
                               "role": m["role"], "signed_in": bool(m["user"]), "jobs": sorted(held.get(m["key"], [])),
                               "suggest": suggest, "can_change": role == "owner" or m["role"] not in BOSSES})
            out.update({"offered": offered["jobs"], "needs": offered["needs"], "people": people,
                        "decided": routing is not None, "night_on": not (routing and routing["night_off"]),
                        "waits": {j: pass_min(j) for j in JOBS if j != "security"}, "has_staff": bool(people),
                        "checks": {"dvr": offered["dvr"], "counters": offered["counters"],
                                   "smoke_on": not (routing and routing["smoke_off"]),
                                   "night_watch": bool(routing and routing["night_watch"]),
                                   "open": (routing["open_hhmm"] if routing else "") or "",
                                   "close": (routing["close_hhmm"] if routing else "") or "",
                                   "queue_people": int(routing["queue_people"]) if routing else QUEUE_DEFAULT,
                                   "queue_ready": offered["counters"] >= 2}})
            try:
                out["team"] = self._team(business_id, user, offered, items, day)
            except Exception:  # the report never breaks the jobs page
                out["team"] = None
        return out

    # ------------------------------------------------------------------------------------------ boss: team report
    def _team(self, business_id: str, user: str, offered: Dict[str, Any], items: List[Dict[str, Any]],
              day: str) -> Dict[str, Any]:
        """Board 18/19: each camera is like a helper; shop totals only (no per-person numbers, no faces).

        Scale and cash drawer numbers stay on the counter phone (sealed); this report only links to them."""
        def job_counts(job: str) -> Dict[str, int]:
            mine = [i for i in items if i["job"] == job]
            return {"spotted": len(mine), "camera": sum(1 for i in mine if i["done_how"] == "camera"),
                    "hand": sum(1 for i in mine if i["done_how"] == "hand"),
                    "time": sum(1 for i in mine if i["done_how"] == "time"),
                    "open": sum(1 for i in mine if i["status"] in ("open", "going"))}

        now = _now()
        with self._connect() as conn:
            bills = 0
            if _has(conn, "pos_invoices"):
                bills = int(conn.execute("SELECT COUNT(*) FROM pos_invoices WHERE business_id = ? AND local_date = ?"
                                         " AND doc_kind = 'invoice' AND status != 'cancelled'",
                                         (business_id, day)).fetchone()[0])
            asks = {"yes": 0, "expired": 0, "by_hand": 0}
            if _has(conn, "counter_camera_asks"):
                for r in conn.execute("SELECT status, COUNT(*) AS n FROM counter_camera_asks WHERE business_id = ?"
                                      " AND local_date = ? GROUP BY status", (business_id, day)):
                    key = {"billed": "yes", "expired": "expired", "by_hand": "by_hand"}.get(r["status"])
                    if key:
                        asks[key] += int(r["n"])
            purchases: List[datetime] = []
            if _has(conn, "pos_purchases"):
                since = _iso(now - timedelta(days=GOODS_BACK_DAYS + 1))
                for r in conn.execute("SELECT created_at FROM pos_purchases WHERE business_id = ? AND status = 'recorded'"
                                      " AND created_at >= ?", (business_id, since[:10])):
                    at = _parse(r["created_at"])
                    if at:
                        purchases.append(at)
            racks_now: Dict[str, str] = {}
            if _has(conn, "shop_camera_reads"):
                for r in conn.execute("SELECT racks FROM shop_camera_reads WHERE business_id = ? AND day = ? ORDER BY id",
                                      (business_id, day)):
                    try:
                        racks_now.update({str(k): str(v) for k, v in json.loads(r["racks"] or "{}").items()})
                    except (TypeError, ValueError, AttributeError):
                        continue
            back = (now - timedelta(days=GOODS_BACK_DAYS)).astimezone(IST).date().isoformat()
            arrivals = [dict(r) for r in conn.execute(
                "SELECT id, place, opened_at, day FROM camera_job_items WHERE business_id = ? AND job = 'goods_in'"
                " AND day >= ? ORDER BY id", (business_id, back))]
            answers = {(r["day"], r["q"]): r["answer"] for r in conn.execute(
                "SELECT day, q, answer FROM camera_job_team_answers WHERE business_id = ? AND user = ?",
                (business_id, user))}
        stopped = any(q == "*" for (_d, q) in answers)
        today_bills = sum(1 for at in purchases if at.astimezone(IST).date().isoformat() == day)
        eyes_on = bool(offered.get("eyes_places"))
        rows: List[Dict[str, Any]] = []
        b = job_counts("bill")
        rows.append({"key": "bill", "te": "బిల్లు కెమెరా", "en": "Billing camera", "ready": True,
                     "asks": asks, "bills": bills, "jobs": b, "route": "", "need_te": "", "need_en": ""})
        rows.append({"key": "eyes", "te": "కాటా, క్యాష్ డ్రాయర్ (కౌంటర్ ఫోన్)", "en": "Scale and cash drawer (counter phone)",
                     "ready": eyes_on, "route": "camera-eyes?card=sales",
                     "need_te": "ఈ లెక్కలు కౌంటర్ ఫోన్‌లోనే భద్రంగా ఉంటాయి. చూడటానికి కెమెరా కళ్ళు తెరవండి",
                     "need_en": "These numbers stay locked on the counter phone. Open camera eyes to see them"})
        if "goods_in" in offered.get("jobs", []):
            rows.append({"key": "goods_in", "te": "సరుకు కెమెరా", "en": "Goods-in camera", "ready": True,
                         "jobs": job_counts("goods_in"), "supplier_bills": today_bills, "route": "purchase/new",
                         "need_te": "", "need_en": ""})
        if "stock" in offered.get("jobs", []):
            rows.append({"key": "stock", "te": "ర్యాక్ కెమెరా", "en": "Rack camera", "ready": True,
                         "jobs": job_counts("stock"), "racks_empty": sum(1 for v in racks_now.values() if v == "empty"),
                         "racks": len(racks_now), "route": "", "need_te": "", "need_en": ""})
        try:
            from app.services.gate_check import GateCheck

            g = GateCheck(self).day(business_id, day)
            rows.append({"key": "gate", "te": "గేటు చెక్", "en": "Gate check", "ready": True, "route": "",
                         "need_te": "", "need_en": "", **g})
        except Exception:
            pass
        try:
            rows.append(self._goods_age(business_id, day))
        except Exception:  # an old shop without batch columns: the row is simply left out
            pass
        questions: List[Dict[str, Any]] = []
        wait = goods_wait_min()
        if not stopped and "goods_in" in offered.get("jobs", []):
            for a in arrivals:
                opened = _parse(a["opened_at"])
                if not opened or (now - opened).total_seconds() < wait * 60:
                    continue
                if any(at >= opened for at in purchases):
                    continue  # a supplier bill was entered after the goods came
                q = f"goods:{a['id']}"
                if (day, q) in answers:
                    continue
                when_te = "ఈరోజు" if a["day"] == day else "ముందు రోజు"
                when_en = "today" if a["day"] == day else "earlier"
                questions.append({"q": q, "route": "purchase/new",
                                  "te": f"{when_te} సరుకు వచ్చినట్టు కెమెరా చూసింది, సప్లయర్ బిల్లు ఇంకా ఎంటర్ కాలేదు."
                                        " ఇప్పుడు బిల్లు ఎంటర్ చేద్దామా?",
                                  "en": f"The camera saw goods come in {when_en}; no supplier bill is entered yet."
                                        " Enter the bill now?"})
                break  # one question at a time
        return {"day": day, "rows": rows, "questions": questions[:1], "stopped": stopped,
                "goods_wait_min": wait}

    @staticmethod
    def slow_window(template: str) -> int:
        """Days without a sale before an item in stock is called slow (fast-moving kits sooner, jewellery later)."""
        if template in SLOW_FAST_KITS:
            return 14
        if template in SLOW_LONG_KITS:
            return 60
        return 30

    def _goods_age(self, business_id: str, day: str) -> Dict[str, Any]:
        """Board 26: expired, expiring within 7 days, and slow goods, counted for the boss's own report."""
        soon_until = (datetime.fromisoformat(day) + timedelta(days=EXPIRY_SOON_DAYS)).date().isoformat()
        with self.store._connect() as conn:
            template = str(self.store._business_row(conn, business_id)["template"] or "general")
            batches = conn.execute(
                "SELECT expiry_date, SUM(qty_milli) AS qty FROM pos_stock_moves WHERE business_id = ? AND"
                " expiry_date IS NOT NULL AND expiry_date != '' GROUP BY product_id, batch_no, expiry_date",
                (business_id,)).fetchall()
            first = conn.execute("SELECT MIN(local_date) FROM pos_invoices WHERE business_id = ? AND doc_kind = 'invoice'"
                                 " AND status != 'cancelled'", (business_id,)).fetchone()[0]
            bill_days = (datetime.fromisoformat(day) - datetime.fromisoformat(first)).days if first else 0
            window = min(self.slow_window(template), bill_days)
            slow: Optional[int] = None
            if bill_days >= SLOW_MIN_BILL_DAYS:
                start = (datetime.fromisoformat(day) - timedelta(days=window)).date().isoformat()
                slow = int(conn.execute(
                    "SELECT COUNT(*) FROM pos_products p WHERE p.business_id = ? AND p.active = 1 AND p.track_stock = 1"
                    " AND p.is_service = 0 AND substr(p.created_at, 1, 10) < ? AND (SELECT COALESCE(SUM(m.qty_milli), 0)"
                    " FROM pos_stock_moves m WHERE m.business_id = p.business_id AND m.product_id = p.id) > 0"
                    " AND NOT EXISTS (SELECT 1 FROM pos_invoice_lines l JOIN pos_invoices i ON i.id = l.invoice_id"
                    " WHERE i.business_id = p.business_id AND l.product_id = p.id AND i.local_date >= ?"
                    " AND i.status != 'cancelled')", (business_id, start, start)).fetchone()[0])
        held = [str(b["expiry_date"]) for b in batches if int(b["qty"] or 0) > 0]
        return {"key": "goods_age", "te": "ఎక్స్‌పైరీ, అమ్ముడుపోని సరుకు", "en": "Expiry and slow-selling goods",
                "ready": True, "route": "stock-report", "need_te": "", "need_en": "",
                "dates": bool(batches), "expired": sum(1 for d in held if d < day),
                "soon": sum(1 for d in held if day <= d <= soon_until), "soon_days": EXPIRY_SOON_DAYS,
                "slow": slow, "slow_days": window if slow is not None else self.slow_window(template),
                "bill_days": bill_days}

    def where(self, business_id: str, user: str, q: str) -> Dict[str, Any]:
        """Board 29: "where is sunflower oil 1L?" -> stock from POS and the racks that carry that word. No AI call.

        Exact counts only for people with the stock permission; others see "there / a little / none"."""
        role = self._role(business_id, user)
        q = " ".join(str(q or "").split())[:60]
        words = [w for w in re.findall(r"\w+", q.lower()) if len(w) >= 2][:6]
        if not words:
            raise JobsError(400, "q", "Type the item's name.")
        with self.store._connect() as conn:
            counts = "stock" in self.store.permissions_of(conn, business_id, user, role)
            products = [dict(r) for r in conn.execute(
                "SELECT p.id, p.name, p.name_te, p.unit, p.track_stock, p.low_stock_milli, (SELECT COALESCE(SUM(m.qty_milli), 0)"
                " FROM pos_stock_moves m WHERE m.business_id = p.business_id AND m.product_id = p.id) AS qty"
                " FROM pos_products p WHERE p.business_id = ? AND p.active = 1 AND p.is_service = 0"
                " AND (" + " OR ".join(["lower(p.name) LIKE ? OR p.name_te LIKE ?"] * len(words)) + ") LIMIT 60",
                [business_id] + [f"%{w}%" for w in words for _ in (0, 1)])]
        def score(p: Dict[str, Any]) -> int:
            text = f"{p['name']} {p['name_te']}".lower()
            return sum(1 for w in words if w in text)
        products.sort(key=lambda p: (-score(p), len(p["name"])))
        products = products[:3]
        with self._connect() as conn:
            cams = [dict(r) for r in conn.execute("SELECT cam_no, name, racks FROM shop_cameras WHERE business_id = ?"
                                                  " AND role = 'rack' ORDER BY cam_no", (business_id,))] \
                if _has(conn, "shop_cameras") else []
            since = (_now() - timedelta(days=2)).astimezone(IST).date().isoformat()
            last: Dict[Tuple[int, str], Tuple[str, str]] = {}
            if cams and _has(conn, "shop_camera_reads"):
                for r in conn.execute("SELECT cam_no, at, racks FROM shop_camera_reads WHERE business_id = ? AND day >= ?"
                                      " ORDER BY id", (business_id, since)):
                    try:
                        for name, state in json.loads(r["racks"] or "{}").items():
                            last[(int(r["cam_no"]), str(name))] = (str(state), str(r["at"]))
                    except (TypeError, ValueError, AttributeError):
                        continue

        def racks_for(text: str) -> List[Dict[str, Any]]:
            mine = set(re.findall(r"\w+", text.lower()))
            out = []
            for c in cams:
                try:
                    names = [str(n) for n in json.loads(c["racks"] or "[]")]
                except (TypeError, ValueError):
                    names = []
                for n in names:
                    if mine & {w for w in re.findall(r"\w+", n.lower()) if len(w) >= 2}:
                        state, at = last.get((int(c["cam_no"]), n), ("", ""))
                        out.append({"cam": int(c["cam_no"]), "cam_name": c["name"], "rack": n, "state": state, "at": at})
            return out[:3]

        def rack_words(racks: List[Dict[str, Any]]) -> Tuple[str, str]:
            te, en = [], []
            for r in racks:
                at = _parse(r["at"])
                when = f" ({at.astimezone(IST).strftime('%H:%M')})" if at else ""
                s_te, s_en = RACK_WORDS.get(r["state"], ("", ""))
                te.append(f"{r['cam_name']} కెమెరా, ర్యాక్ '{r['rack']}'" + (f": {s_te}{when}" if s_te else ""))
                en.append(f"{r['cam_name']} camera, rack '{r['rack']}'" + (f": {s_en}{when}" if s_en else ""))
            return " · ".join(te), " · ".join(en)

        found: List[Dict[str, Any]] = []
        for p in products:
            qty = int(p["qty"] or 0)
            if not p["track_stock"]:
                stock_te, stock_en = "స్టాక్ లెక్క పెట్టడం లేదు", "stock is not counted"
            elif counts:
                n = qty / 1000
                num = str(int(n)) if n == int(n) else f"{n:.2f}".rstrip("0")
                stock_te, stock_en = " ".join(x for x in (num, "" if p["unit"] == "pcs" else p["unit"], "ఉన్నాయి") if x), f"{num} {p['unit']} in stock"
            elif qty <= 0:
                stock_te, stock_en = "లేదు", "none left"
            elif qty <= int(p["low_stock_milli"] or 0):
                stock_te, stock_en = "కొంచెమే ఉంది", "a little left"
            else:
                stock_te, stock_en = "ఉంది", "in stock"
            racks = racks_for(f"{p['name']} {p['name_te']} {q}")
            r_te, r_en = rack_words(racks)
            name_te = p["name_te"] or p["name"]
            found.append({"name": p["name"], "racks": racks,
                          "te": f"{name_te}: {stock_te}" + (f" · {r_te}" if r_te else " · ఏ కెమెరా ర్యాక్ పేరులోనూ లేదు" if cams else ""),
                          "en": f"{p['name']}: {stock_en}" + (f" · {r_en}" if r_en else " · not in any camera rack name" if cams else "")})
        if not found:
            racks = racks_for(q)
            r_te, r_en = rack_words(racks)
            if racks:
                found.append({"name": "", "racks": racks, "te": f"ఈ పేరుతో సరుకు లేదు. ర్యాక్: {r_te}",
                              "en": f"No item by this name. Rack: {r_en}"})
        return {"q": q, "counts": counts, "found": found,
                "none_te": "ఈ పేరుతో సరుకు గానీ ర్యాక్ గానీ లేదు. ఇంకో పేరుతో అడగండి.",
                "none_en": "No item or rack by this name. Try another name."}

    def _chain_shops(self, user: str) -> List[Dict[str, Any]]:
        """Shops where this person may read reports (owner: all of theirs; an area manager: only those)."""
        out = []
        with self.store._connect() as conn:
            for b in self.store.my_businesses(user):
                role = str(b.get("role") or "")
                try:
                    perms = self.store.permissions_of(conn, b["id"], user, role)
                except Exception:
                    continue
                if "reports" in perms:
                    out.append({"id": b["id"], "name": b["name"], "role": role, "owned": role == "owner"})
        return out

    def chain(self, user: str) -> Dict[str, Any]:
        """Board 30: "all my shops" for a CEO / area manager. One GROUP BY over today's camera work for every shop."""
        shops = self._chain_shops(user)
        day = _now().astimezone(IST).date().isoformat()
        ids = [s["id"] for s in shops]
        work: Dict[str, Dict[str, Any]] = {}
        bills: Dict[str, int] = {}
        reads: Dict[str, int] = {}
        if ids:
            marks = ",".join("?" * len(ids))
            reds = ",".join("?" * len(RED_KINDS))
            with self._connect() as conn:
                for r in conn.execute(
                        "SELECT business_id, COUNT(*) AS made, SUM(kind IN (" + reds + ")) AS red,"
                        " SUM(kind IN (" + reds + ") AND status IN ('open', 'going')) AS red_open,"
                        " SUM(status IN ('open', 'going')) AS open_, SUM(done_how = 'camera') AS camera,"
                        " SUM(done_how = 'hand') AS hand, SUM(done_how = 'time') AS time_,"
                        " AVG(CASE WHEN done_how IN ('camera', 'hand') AND done_at IS NOT NULL AND done_at != ''"
                        " THEN (julianday(done_at) - julianday(opened_at)) * 1440 END) AS avg_min"
                        " FROM camera_job_items WHERE day = ? AND business_id IN (" + marks + ") GROUP BY business_id",
                        [*RED_KINDS, *RED_KINDS, day, *ids]):
                    work[r["business_id"]] = dict(r)
                if _has(conn, "shop_camera_reads"):
                    for r in conn.execute("SELECT business_id, COUNT(*) AS n FROM shop_camera_reads WHERE day = ?"
                                          " AND business_id IN (" + marks + ") GROUP BY business_id", [day, *ids]):
                        reads[r["business_id"]] = int(r["n"])
            with self.store._connect() as conn:
                for r in conn.execute("SELECT business_id, COUNT(*) AS n FROM pos_invoices WHERE local_date = ?"
                                      " AND doc_kind = 'invoice' AND status != 'cancelled' AND business_id IN (" + marks + ")"
                                      " GROUP BY business_id", [day, *ids]):
                    bills[r["business_id"]] = int(r["n"])
        rows = []
        for s in shops:
            w = work.get(s["id"], {})
            avg = w.get("avg_min")
            rows.append({**s, "made": int(w.get("made") or 0), "red": int(w.get("red") or 0),
                         "red_open": int(w.get("red_open") or 0), "open": int(w.get("open_") or 0),
                         "camera": int(w.get("camera") or 0), "hand": int(w.get("hand") or 0),
                         "time": int(w.get("time_") or 0), "avg_fix_min": max(1, round(avg)) if avg else None,
                         "bills": bills.get(s["id"], 0), "readings": reads.get(s["id"], 0)})
        rows.sort(key=lambda r: (-r["red_open"], -r["open"], -r["time"], r["name"].lower()))
        top = rows[0] if rows and (rows[0]["red_open"] or rows[0]["open"]) else None
        if top:
            help_te = (f"ఇప్పుడు చూడాల్సిన షాపు: {top['name']} (ఎర్ర అలారం {top['red_open']}, తెరిచి ఉన్న పనులు"
                       f" {top['open']})")
            help_en = f"Shop to look at now: {top['name']} (red alarms {top['red_open']}, open work {top['open']})"
        else:
            help_te, help_en = "అన్ని షాపుల్లో ఇప్పుడు తెరిచి ఉన్న పని లేదు.", "No open work in any shop right now."
        return {"day": day, "help_te": help_te, "help_en": help_en,
                "mine": [r for r in rows if r["owned"]], "watched": [r for r in rows if not r["owned"]]}

    def team_answer(self, business_id: str, user: str, q: str, answer: str) -> Dict[str, Any]:
        role = self._role(business_id, user)
        if role not in BOSSES:
            raise JobsError(403, "boss_only", "Only the owner or a manager answers the team report.")
        day = _now().astimezone(IST).date().isoformat()
        with self._connect() as conn:
            if answer == "on":
                conn.execute("DELETE FROM camera_job_team_answers WHERE business_id = ? AND user = ? AND q = '*'",
                             (business_id, user))
            else:
                key = "*" if answer == "stop" else str(q)[:60]
                conn.execute("INSERT OR REPLACE INTO camera_job_team_answers (business_id, user, day, q, answer, at)"
                             " VALUES (?, ?, ?, ?, ?, ?)", (business_id, user, day, key, answer, _iso(_now())))
            conn.execute("DELETE FROM camera_job_team_answers WHERE business_id = ? AND q != '*' AND day < ?",
                         (business_id, (_now() - timedelta(days=KEEP_DAYS)).astimezone(IST).date().isoformat()))
        return self.view(business_id, user)

    @staticmethod
    def _item_out(i: Dict[str, Any]) -> Dict[str, Any]:
        k = KINDS.get(i["kind"], {})
        cams = json.loads(i["cams_json"] or "[]")
        return {"id": int(i["id"]), "job": i["job"], "kind": i["kind"], "place": i["place"], "src": i["src"],
                "status": i["status"], "opened_at": i["opened_at"], "done_at": i["done_at"], "done_how": i["done_how"],
                "cams": len(cams), "te": k.get("te", ""), "en": k.get("en", ""),
                "to_te": TO_WORDS.get(i["to_kind"], ("", ""))[0], "to_en": TO_WORDS.get(i["to_kind"], ("", ""))[1],
                "camera_clears": i["src"] == "dvr", "level": item_level(i), "passed": int(i.get("step") or 0) >= 1,
                "red": i["kind"] in RED_KINDS, "after_te": k.get("after_te", ""), "after_en": k.get("after_en", "")}

    # ------------------------------------------------------------------------------------------ staff taps
    def mark(self, business_id: str, user: str, item_id: int, what: str) -> Dict[str, Any]:
        role = self._role(business_id, user)
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM camera_job_items WHERE id = ? AND business_id = ?",
                               (int(item_id), business_id)).fetchone()
            if row is None:
                raise JobsError(404, "item", "This work is not here any more.")
            if role not in BOSSES and row["kind"] not in RED_KINDS and \
                    row["job"] not in self._jobs_of(conn, business_id, self._my_key(business_id, user)):
                raise JobsError(403, "permission", "This work is for another job.")
            if what == "going":
                cur = conn.execute("UPDATE camera_job_items SET status = 'going' WHERE id = ? AND status = 'open'",
                                   (int(item_id),))
            else:
                cur = conn.execute("UPDATE camera_job_items SET status = 'done', done_at = ?, done_how = 'hand'"
                                   " WHERE id = ? AND status IN ('open', 'going')", (_iso(_now()), int(item_id)))
            changed = cur.rowcount > 0
        return {"changed": changed, **self.view(business_id, user)}

    # ------------------------------------------------------------------------------------------ signals
    def signal(self, business_id: str, kind: str, push: Any = None, place: str = "") -> bool:
        """A camera phone hint. True = routing is on and this module handled the push (the caller sends none)."""
        if kind not in ("counter_wait", "arrival") or not self.routing_on(business_id):
            return False
        place = place or ("counter" if kind == "counter_wait" else "unload")
        made = self._open(business_id, kind, place, None)
        if made:
            self._send(business_id, [made], push)
        return True

    def from_reading(self, business_id: str, cam_no: int, reading: Dict[str, Any], push: Any = None) -> List[int]:
        """A DVR still reading was saved. Two reads in a row decide; unknown never opens or clears."""
        if not self.routing_on(business_id) or self._trial_watching(business_id):
            return []
        with self._connect() as conn:
            if not _has(conn, "shop_cameras"):
                return []
            cam = conn.execute("SELECT role, name FROM shop_cameras WHERE business_id = ? AND cam_no = ?",
                               (business_id, int(cam_no))).fetchone()
            prev = conn.execute("SELECT racks, people, counter_staffed, checks FROM shop_camera_reads WHERE"
                                " business_id = ? AND cam_no = ? ORDER BY id DESC LIMIT 1 OFFSET 1",
                                (business_id, int(cam_no))).fetchone()
            counters = conn.execute("SELECT COUNT(*) FROM shop_cameras WHERE business_id = ? AND role = 'counter'",
                                    (business_id,)).fetchone()[0]
            routing = conn.execute("SELECT queue_people FROM camera_job_routing WHERE business_id = ?",
                                   (business_id,)).fetchone()
            counter_empty_open = conn.execute("SELECT 1 FROM camera_job_items WHERE business_id = ? AND"
                                              " kind = 'counter_empty' AND status IN ('open', 'going')",
                                              (business_id,)).fetchone() is not None
        if cam is None:
            return []
        prev_racks = json.loads(prev["racks"] or "{}") if prev else {}
        prev_checks = _checks(prev["checks"] if prev else None)
        made: List[int] = []
        for name, state in (reading.get("racks") or {}).items():
            if state == "empty" and prev_racks.get(name) == "empty":
                item = self._open(business_id, "rack_empty", str(name)[:40], int(cam_no))
                if item:
                    made.append(item)
            elif state in ("full", "half"):
                self._clear(business_id, "rack_empty", str(name)[:40], int(cam_no))
        if cam["role"] == "counter":
            staffed, people = reading.get("counter_staffed"), reading.get("people")
            place = f"cam{int(cam_no)}"
            if (staffed is False or staffed == 0) and (people or 0) >= 2 and prev is not None and \
                    prev["counter_staffed"] == 0 and (prev["people"] or 0) >= 2:
                item = self._open(business_id, "counter_empty", place, int(cam_no))
                if item:
                    made.append(item)
            elif staffed is True or staffed == 1:
                self._clear(business_id, "counter_empty", place, int(cam_no))
            # section 7.4: a long line only matters when the shop HAS another counter to open
            limit = max(QUEUE_MIN, min(QUEUE_MAX, int(routing["queue_people"]) if routing else QUEUE_DEFAULT))
            queue, prev_queue = reading.get("queue"), prev_checks.get("queue")
            if counters >= 2 and not counter_empty_open and isinstance(queue, int) and queue >= limit and \
                    isinstance(prev_queue, int) and prev_queue >= limit:
                item = self._open(business_id, "queue", "queue", int(cam_no))
                if item:
                    made.append(item)
            elif isinstance(queue, int) and queue < limit:
                self._clear(business_id, "queue", "queue", int(cam_no))
        # section 7.3: a spill / broken thing on the walking floor, seen twice; a clean reading ticks it
        floor, prev_floor = reading.get("floor"), prev_checks.get("floor")
        spot = str(cam["name"] or f"Camera {int(cam_no)}")[:40]
        if floor in ("spill", "broken") and prev_floor in ("spill", "broken"):
            item = self._open(business_id, "floor_mess", spot, int(cam_no))
            if item:
                made.append(item)
        elif floor == "none":
            self._clear(business_id, "floor_mess", spot, int(cam_no))
        if made:
            self._send(business_id, made, push)
        return made

    def _trial_watching(self, business_id: str) -> bool:
        try:
            with self._connect() as conn:
                row = conn.execute("SELECT state FROM camera_trials WHERE business_id = ?", (business_id,)).fetchone()
        except sqlite3.Error:
            return False
        return bool(row and row["state"] == "watching")

    def _open(self, business_id: str, kind: str, place: str, cam: Optional[int]) -> Optional[int]:
        k = KINDS[kind]
        now = _now()
        with self._connect() as conn:
            row = conn.execute("SELECT id, cams_json FROM camera_job_items WHERE business_id = ? AND job = ? AND"
                               " kind = ? AND place = ? AND status IN ('open', 'going')",
                               (business_id, k["job"], kind, place)).fetchone()
            if row is not None:  # one alert for one thing: another camera seeing it only joins the set
                cams = sorted(set(json.loads(row["cams_json"] or "[]")) | ({cam} if cam is not None else set()))
                # a fresh sighting is the proof that lets the tick pass the item on (section 8.1)
                conn.execute("UPDATE camera_job_items SET cams_json = ?, seen_at = ? WHERE id = ?",
                             (json.dumps(cams), _iso(now), row["id"]))
                return None
            recent = conn.execute("SELECT 1 FROM camera_job_items WHERE business_id = ? AND job = ? AND kind = ? AND"
                                  " place = ? AND status = 'done' AND done_at > ?",
                                  (business_id, k["job"], kind, place,
                                   _iso(now - timedelta(minutes=NO_REOPEN_MIN)))).fetchone()
            if recent is not None:
                return None
            cur = conn.execute("INSERT OR IGNORE INTO camera_job_items (business_id, job, kind, place, src, status,"
                               " opened_at, seen_at, cams_json, day) VALUES (?, ?, ?, ?, ?, 'open', ?, ?, ?, ?)",
                               (business_id, k["job"], kind, place, k["src"], _iso(now), _iso(now),
                                json.dumps([] if cam is None else [cam]), now.astimezone(IST).date().isoformat()))
            return int(cur.lastrowid) if cur.rowcount > 0 else None

    def _clear(self, business_id: str, kind: str, place: str, cam: int) -> None:
        with self._connect() as conn:
            row = conn.execute("SELECT id, cams_json FROM camera_job_items WHERE business_id = ? AND kind = ? AND"
                               " place = ? AND status IN ('open', 'going')", (business_id, kind, place)).fetchone()
            if row is None:
                return
            cams = set(json.loads(row["cams_json"] or "[]"))
            if cam not in cams:
                return  # only a camera that saw it empty can say it is filled
            cams.discard(cam)
            if cams:
                conn.execute("UPDATE camera_job_items SET cams_json = ? WHERE id = ?", (json.dumps(sorted(cams)), row["id"]))
            else:
                conn.execute("UPDATE camera_job_items SET status = 'done', done_at = ?, done_how = 'camera' WHERE id = ?"
                             " AND status IN ('open', 'going')", (_iso(_now()), row["id"]))

    # ------------------------------------------------------------------------------------------ red: smoke, night person
    def red_from_reading(self, business_id: str, cam_no: int, reading: Dict[str, Any], push: Any = None) -> Dict[str, Any]:
        """Section 7.2 / 7.5. Never behind routing, a trial, hour caps or the no-reopen wait. A first sighting only asks
        the phone for a second look (``relook``); the second sighting of the same camera rings everyone."""
        trigger = str(reading.get("trigger") or "timer")
        if trigger not in ("timer", "motion", "relook"):
            return {}  # a hand photo never rings an alarm
        now = _now()
        with self._connect() as conn:
            if not _has(conn, "shop_cameras") or not _has(conn, "shop_camera_reads"):
                return {}
            cam = conn.execute("SELECT role, name FROM shop_cameras WHERE business_id = ? AND cam_no = ?",
                               (business_id, int(cam_no))).fetchone()
            prev = conn.execute("SELECT at, people, checks FROM shop_camera_reads WHERE business_id = ? AND cam_no = ?"
                                " ORDER BY id DESC LIMIT 1 OFFSET 1", (business_id, int(cam_no))).fetchone()
            routing = conn.execute("SELECT smoke_off, night_watch, open_hhmm, close_hhmm FROM camera_job_routing"
                                   " WHERE business_id = ?", (business_id,)).fetchone()
            sleeping = {r["kind"] for r in conn.execute(
                "SELECT kind FROM camera_job_snooze WHERE business_id = ? AND cam_no = ? AND until > ?",
                (business_id, int(cam_no), _iso(now)))}
        if cam is None:
            return {}
        name = str(cam["name"] or f"Camera {int(cam_no)}")[:40]
        prev_checks = _checks(prev["checks"] if prev else None)
        prev_at = None
        if prev is not None:
            try:
                prev_at = datetime.fromisoformat(str(prev["at"]))
                prev_at = prev_at if prev_at.tzinfo else prev_at.replace(tzinfo=IST)
            except (TypeError, ValueError):
                prev_at = None
        fresh = prev_at is not None and now - prev_at <= timedelta(minutes=RED_FRESH_MIN)
        out: Dict[str, Any] = {}
        # smoke / flame: every camera (a kitchen too: stove flames are excluded in the reading's own words)
        if not (routing and routing["smoke_off"]) and "smoke" not in sleeping:
            smoke = reading.get("smoke")
            if smoke is True:
                if fresh and prev_checks.get("smoke") is True:
                    out["smoke"] = self._red(business_id, "smoke", int(cam_no), name, push)
                else:
                    out["relook"] = True
            elif smoke is False and prev_checks.get("smoke") is False:
                self._red_gone(business_id, "smoke", int(cam_no))
        # a person while the shop is closed: only after a boss turned it on with the shop's own hours
        if routing and routing["night_watch"] and cam["role"] in NIGHT_ROLES and "night_person" not in sleeping \
                and closed_now(routing["open_hhmm"], routing["close_hhmm"], now):
            people = reading.get("people")
            if isinstance(people, int) and people >= 1:
                if fresh and isinstance(prev["people"], int) and prev["people"] >= 1:
                    if not self._eyes_quiet(business_id, now):
                        out["night_person"] = self._red(business_id, "night_person", int(cam_no), name, push)
                else:
                    out["relook"] = True
            elif people == 0 and prev is not None and prev["people"] == 0:
                self._red_gone(business_id, "night_person", int(cam_no))
        if out.get("relook"):
            try:
                from app.services.shop_cameras import mark_relook

                mark_relook(self.db_path, business_id, int(cam_no))
            except Exception:
                pass
        return out

    def _eyes_quiet(self, business_id: str, now: datetime) -> bool:
        """Camera eyes' "quiet tonight" also stops the night-person alarm, and so does an eyes alarm minutes ago."""
        try:
            from app.services.camera_eyes import night_day
        except Exception:
            return False
        with self._connect() as conn:
            if _has(conn, "camera_eye_quiet") and conn.execute(
                    "SELECT 1 FROM camera_eye_quiet WHERE business_id = ? AND night_day = ?",
                    (business_id, night_day(now))).fetchone():
                return True
            if _has(conn, "camera_eye_alerts") and conn.execute(
                    "SELECT 1 FROM camera_eye_alerts WHERE business_id = ? AND at > ?",
                    (business_id, _iso(now - timedelta(minutes=EYES_GAP_MIN)))).fetchone():
                return True
        return False

    def _red(self, business_id: str, kind: str, cam: int, name: str, push: Any) -> Dict[str, Any]:
        """Open (or join) the shop's one red item of this kind and ring everyone, within the 10-minute gap."""
        k = KINDS[kind]
        now = _now()
        with self._connect() as conn:
            row = conn.execute("SELECT id, cams_json FROM camera_job_items WHERE business_id = ? AND kind = ? AND"
                               " place = 'shop' AND status IN ('open', 'going')", (business_id, kind)).fetchone()
            if row is not None:  # another camera only joins (place is the whole shop)
                cams = sorted(set(json.loads(row["cams_json"] or "[]")) | {cam})
                conn.execute("UPDATE camera_job_items SET cams_json = ?, seen_at = ? WHERE id = ?",
                             (json.dumps(cams), _iso(now), row["id"]))
                item_id = int(row["id"])
            else:
                cur = conn.execute("INSERT OR IGNORE INTO camera_job_items (business_id, job, kind, place, src, status,"
                                   " opened_at, seen_at, cams_json, day, to_kind) VALUES (?, ?, ?, 'shop', 'dvr', 'open',"
                                   " ?, ?, ?, ?, 'all')", (business_id, k["job"], kind, _iso(now), _iso(now),
                                                           json.dumps([cam]), now.astimezone(IST).date().isoformat()))
                item_id = int(cur.lastrowid)
            if conn.execute("SELECT 1 FROM camera_job_red_sends WHERE business_id = ? AND kind = ? AND at > ?",
                            (business_id, kind, _iso(now - timedelta(minutes=RED_GAP_MIN)))).fetchone():
                return {"item": item_id, "sent": 0, "reason": "too_soon"}
            try:
                from app.services.camera_eyes import night_day

                tonight = night_day(now)
            except Exception:
                tonight = now.astimezone(IST).date().isoformat()
            if kind == "night_person" and conn.execute(
                    "SELECT COUNT(*) FROM camera_job_red_sends WHERE business_id = ? AND kind = ? AND night_day = ?",
                    (business_id, kind, tonight)).fetchone()[0] >= NIGHT_MAX:
                return {"item": item_id, "sent": 0, "reason": "night_cap"}
            conn.execute("INSERT INTO camera_job_red_sends (business_id, kind, at, night_day) VALUES (?, ?, ?, ?)",
                         (business_id, kind, _iso(now), tonight))
            conn.execute("UPDATE camera_job_items SET sent_at = ?, to_kind = 'all' WHERE id = ?", (_iso(now), item_id))
        if kind == "smoke":
            title = "పొగ / మంట?"
            text = (f"{name}: కెమెరాలో పొగ / మంట లాగా ఉంది: వెంటనే చూడండి. నిజమైన మంట అయితే 101 కి కాల్ చేయండి."
                    f" ఇది ఫైర్ అలారం కాదు. {name}: smoke or flame seen on camera. Look at once; for a real fire call"
                    " 101. This is not a fire alarm.")
        else:
            title = "రాత్రి షాపులో మనిషి?"
            text = (f"{name}: షాపు మూసిన సమయంలో కెమెరాలో మనిషి కనిపించారు. వెంటనే చూడండి. {name}: a person is seen"
                    " while the shop is closed. Look at once.")
        sent = 0
        if push is not None:
            for u in self._everyone(business_id):
                try:
                    sent += int(push.send_data(u, data={"type": "alarm", "title": title, "text": text,
                                                        "route": f"/pos/{business_id}/camera-jobs"},
                                               event_key=f"camera_red:{business_id}:{item_id}:{_iso(now)}",
                                               ttl_seconds=600) or 0)
                except Exception:
                    pass
        return {"item": item_id, "sent": sent, "reason": "sent"}

    def _everyone(self, business_id: str) -> List[str]:
        """Owner, managers and every active, not paused member with an app login."""
        owner = self._owner(business_id)
        users = [owner] if owner else []
        users += [m["user"] for m in self._members(business_id) if m["user"] and not m["paused"]]
        return sorted(set(users))

    def _red_gone(self, business_id: str, kind: str, cam: int) -> None:
        """Two clear readings of a camera that saw it: it went away (never counted as "done by camera")."""
        with self._connect() as conn:
            row = conn.execute("SELECT id, cams_json FROM camera_job_items WHERE business_id = ? AND kind = ? AND"
                               " place = 'shop' AND status IN ('open', 'going')", (business_id, kind)).fetchone()
            if row is None:
                return
            cams = set(json.loads(row["cams_json"] or "[]"))
            if cam not in cams:
                return
            cams.discard(cam)
            if cams:
                conn.execute("UPDATE camera_job_items SET cams_json = ? WHERE id = ?", (json.dumps(sorted(cams)), row["id"]))
            else:
                conn.execute("UPDATE camera_job_items SET status = 'closed', done_at = ?, done_how = 'gone' WHERE id = ?",
                             (_iso(_now()), row["id"]))

    def red_answer(self, business_id: str, user: str, item_id: int, answer: str) -> Dict[str, Any]:
        """"కాదు" (anyone in the shop): that camera's check sleeps an hour. "పూర్తిగా ముగించు" (a boss; API value
        "stop"): the check is off for the shop until a boss turns it on again on the page. Owner 2026-12-20: no ఆపు."""
        role = self._role(business_id, user)
        if answer not in ("no", "stop"):
            raise JobsError(400, "answer", "Answer no or stop.")
        if answer == "stop" and role not in BOSSES:
            raise JobsError(403, "permission", "Only the owner or a manager stops this check.")
        now = _now()
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM camera_job_items WHERE id = ? AND business_id = ?",
                               (int(item_id), business_id)).fetchone()
            if row is None or row["kind"] not in RED_KINDS:
                raise JobsError(404, "item", "This alarm is not here any more.")
            for cam in json.loads(row["cams_json"] or "[]"):
                conn.execute("INSERT INTO camera_job_snooze (business_id, cam_no, kind, until) VALUES (?, ?, ?, ?)"
                             " ON CONFLICT(business_id, cam_no, kind) DO UPDATE SET until = excluded.until",
                             (business_id, int(cam), row["kind"], _iso(now + timedelta(minutes=SNOOZE_MIN))))
            conn.execute("UPDATE camera_job_items SET status = 'closed', done_at = ?, done_how = 'not' WHERE id = ? AND"
                         " status IN ('open', 'going')", (_iso(now), row["id"]))
            if answer == "stop":
                column = "smoke_off = 1" if row["kind"] == "smoke" else "night_watch = 0"
                conn.execute("INSERT OR IGNORE INTO camera_job_routing (business_id, on_, by_role, at) VALUES"
                             " (?, 0, ?, ?)", (business_id, role, _iso(now)))
                conn.execute(f"UPDATE camera_job_routing SET {column} WHERE business_id = ?", (business_id,))
        return self.view(business_id, user)

    def checks_set(self, business_id: str, user: str, *, smoke: Optional[str] = None, night: Optional[str] = None,
                   open_at: str = "", close_at: str = "", queue_people: Optional[int] = None) -> Dict[str, Any]:
        """A boss turns the smoke check on / off, the night-person check on (with the shop's hours) / off, and sets
        how many people in line count as a long line."""
        role = self._role(business_id, user)
        if role not in BOSSES:
            raise JobsError(403, "permission", "Only the owner or a manager changes camera checks.")
        sets: List[str] = []
        args: List[Any] = []
        if smoke in ("on", "off"):
            sets.append("smoke_off = ?")
            args.append(0 if smoke == "on" else 1)
        if night == "on":
            o, c = hhmm(open_at), hhmm(close_at)
            if not o or not c or o == c:
                raise JobsError(400, "hours", "Give the shop's opening and closing time.")
            sets += ["night_watch = 1", "open_hhmm = ?", "close_hhmm = ?"]
            args += [o, c]
        elif night == "off":
            sets.append("night_watch = 0")
        if queue_people is not None:
            sets.append("queue_people = ?")
            args.append(max(QUEUE_MIN, min(QUEUE_MAX, int(queue_people))))
        with self._connect() as conn:
            conn.execute("INSERT OR IGNORE INTO camera_job_routing (business_id, on_, by_role, at) VALUES (?, 0, ?, ?)",
                         (business_id, role, _iso(_now())))
            if sets:
                conn.execute(f"UPDATE camera_job_routing SET {', '.join(sets)} WHERE business_id = ?",
                             (*args, business_id))
        return self.view(business_id, user)

    # ------------------------------------------------------------------------------------------ who gets the push
    def _targets(self, business_id: str, job: str, after: str = "", skip: Iterable[str] = ()) -> Tuple[List[str], str]:
        """Job holders -> managers -> owner. `after` = the level already told (pass-on starts at the next one); a level
        with nobody free is skipped; people already pushed for the item (`skip`) are left out."""
        skip = set(skip)
        members = [m for m in self._members(business_id) if not m["paused"] and m["user"]]
        with self._connect() as conn:
            holders = {r["phone_key"] for r in conn.execute("SELECT phone_key FROM camera_job_staff WHERE"
                                                            " business_id = ? AND job = ?", (business_id, job))}
            since = _iso(_now() - timedelta(hours=1))
            sent = {}
            for r in conn.execute("SELECT user, COUNT(*) n FROM camera_job_sends WHERE business_id = ? AND at > ?"
                                  " GROUP BY user", (business_id, since)):
                sent[r["user"]] = int(r["n"])
        free = [m for m in members if sent.get(m["user"], 0) < PERSON_HOUR_CAP and m["user"] not in skip]
        owner = self._owner(business_id)
        chain = (("job", [m["user"] for m in free if m["key"] in holders and m["role"] != "owner"]),
                 ("manager", [m["user"] for m in free if m["role"] == "manager"]),
                 ("owner", [owner] if owner and owner not in skip and sent.get(owner, 0) < PERSON_HOUR_CAP else []))
        levels = [k for k, _ in chain]
        start = levels.index(after) + 1 if after in levels else 0
        for kind, users in chain[start:]:
            if users:
                return sorted(set(users)), kind
        return [], (after or "owner")

    def _send(self, business_id: str, item_ids: Sequence[int], push: Any, pass_on: bool = False) -> int:
        """First push for new items (pass_on False) or the pass-on push to the next level. Returns pushes sent."""
        with self._connect() as conn:
            rows = [conn.execute("SELECT * FROM camera_job_items WHERE id = ?", (i,)).fetchone() for i in item_ids]
            shop_sent = conn.execute("SELECT COUNT(*) FROM camera_job_sends WHERE business_id = ? AND at > ?",
                                     (business_id, _iso(_now() - timedelta(hours=1)))).fetchone()[0]
        rows = [r for r in rows if r is not None and r["status"] in ("open", "going")]
        if pass_on:
            rows = [r for r in rows if r["status"] == "open"]
        groups: Dict[Tuple[str, str], List[sqlite3.Row]] = {}
        for r in rows:
            groups.setdefault((r["job"], r["to_kind"] if pass_on else ""), []).append(r)
        pushed = 0
        for (job, after), group in groups.items():
            with self._connect() as conn:
                told = {x["user"] for x in conn.execute(
                    "SELECT user FROM camera_job_item_sends WHERE item_id IN (%s)" % ",".join("?" * len(group)),
                    [r["id"] for r in group])}
            users, to_kind = self._targets(business_id, job, after if pass_on else "", told)
            can = bool(users) and shop_sent < SHOP_HOUR_CAP and push is not None
            now = _iso(_now())
            claimed: List[sqlite3.Row] = []
            with self._connect() as conn:
                for r in group:
                    if pass_on:
                        if not can:
                            continue  # the step moves only when a push really goes (section 8.4)
                        cur = conn.execute("UPDATE camera_job_items SET step = step + 1, stepped_at = ?, to_kind = ?"
                                           " WHERE id = ? AND status = 'open' AND step = ?",
                                           (now, to_kind, r["id"], r["step"]))
                        if cur.rowcount:
                            claimed.append(r)
                    else:
                        conn.execute("UPDATE camera_job_items SET to_kind = ?, sent_at = ? WHERE id = ?",
                                     (to_kind, now if can else None, r["id"]))
                        claimed.append(r)
            if not can or not claimed:
                continue
            first = KINDS[claimed[0]["kind"]]
            place = claimed[0]["place"]
            named = "" if len(claimed) > 1 or place.startswith("cam") or place in ("counter", "unload") else f": {place}"
            if len(claimed) > 1:
                te, en = f"{len(claimed)} {first['te']}", f"{len(claimed)} x {first['en']}"
            else:
                te, en = f"{first['te']}{named}", f"{first['en']}{named}"
            if pass_on:  # no blame: staff may have gone without tapping (section 8.7)
                body = (f"{te}: చివరి కెమెరా చూపులో కూడా అలాగే ఉంది. సహాయం చేయండి. "
                        f"{en}: still like this at the last camera check. Please help.")
            else:
                body = f"{te}. {JOBS[job]['do_te']}. {en}."
                if first.get("after_te"):
                    body += f" {first['after_te']}. {first['after_en']}."
            step = 0 if not pass_on else int(claimed[0]["step"]) + 1
            for u in users:
                try:
                    push.notify_async(u, title="కెమెరా పని", body=body, route=f"/pos/{business_id}/camera-jobs",
                                      event_key=f"camera_jobs:{business_id}:{claimed[0]['id']}:{step}:{u}")
                except Exception:
                    pass
            with self._connect() as conn:
                conn.executemany("INSERT INTO camera_job_sends (business_id, user, at) VALUES (?, ?, ?)",
                                 [(business_id, u, now) for u in users])
                conn.executemany("INSERT OR IGNORE INTO camera_job_item_sends (item_id, user) VALUES (?, ?)",
                                 [(r["id"], u) for r in claimed for u in users])
            shop_sent += len(users)
            pushed += len(users)
        return pushed

    def pass_on(self, push: Any) -> int:
        """DVR items still open (nobody tapped On my way) that a NEWER reading still sees after the job's wait."""
        now = _now()
        out = 0
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT i.id, i.business_id, i.job, i.seen_at, COALESCE(i.stepped_at, i.sent_at) last FROM"
                " camera_job_items i JOIN camera_job_routing r ON r.business_id = i.business_id AND r.on_ = 1"
                " WHERE i.src = 'dvr' AND i.status = 'open' AND i.sent_at IS NOT NULL AND i.to_kind NOT IN ('owner', 'all')"
                " AND i.seen_at > COALESCE(i.stepped_at, i.sent_at)").fetchall()
            every: Dict[str, int] = {}
            if rows and _has(conn, "shop_camera_settings"):
                for r in conn.execute("SELECT business_id, every_min FROM shop_camera_settings"):
                    every[r["business_id"]] = int(r["every_min"] or DEFAULT_EVERY_MIN)
        due: Dict[str, List[int]] = {}
        for r in rows:
            last = _parse(r["last"])
            wait = max(pass_min(r["job"]), every.get(r["business_id"], DEFAULT_EVERY_MIN))
            if last is not None and now - last >= timedelta(minutes=wait):
                due.setdefault(r["business_id"], []).append(int(r["id"]))
        for business_id, ids in due.items():
            if not self._trial_watching(business_id):
                out += self._send(business_id, ids, push, pass_on=True)
        return out

    def resend(self, push: Any) -> int:
        """Items whose first push a cap stopped (sent_at NULL): try again, the billing counter first."""
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT i.id, i.business_id FROM camera_job_items i JOIN camera_job_routing r ON"
                " r.business_id = i.business_id AND r.on_ = 1 WHERE i.status = 'open' AND i.sent_at IS NULL AND"
                " i.kind NOT IN ('smoke', 'night_person') AND"
                " i.opened_at > ? ORDER BY CASE i.job WHEN 'bill' THEN 0 ELSE 1 END, i.id",
                (_iso(_now() - timedelta(hours=1)),)).fetchall()
        by_shop: Dict[str, List[int]] = {}
        for r in rows:
            by_shop.setdefault(r["business_id"], []).append(int(r["id"]))
        return sum(self._send(b, ids, push) for b, ids in by_shop.items())

    # ------------------------------------------------------------------------------------------ night summary
    def night(self, push: Any) -> int:
        """Once a business day, 30 min after closing (pos_closing_time, else 22:00), to the owner + managers."""
        now = _now().astimezone(IST)
        sent = 0
        with self._connect() as conn:
            shops = conn.execute("SELECT business_id FROM camera_job_routing WHERE on_ = 1 AND night_off = 0").fetchall()
            closing: Dict[str, str] = {}
            if _has(conn, "pos_closing_time"):
                for r in conn.execute("SELECT business_id, hhmm FROM pos_closing_time"):
                    closing[r["business_id"]] = r["hhmm"]
        for shop in shops:
            business_id = shop["business_id"]
            h, m = (closing.get(business_id) or "22:00").split(":")
            target = None
            for back in (0, 1):
                day = (now - timedelta(days=back)).date()
                at = datetime(day.year, day.month, day.day, int(h), int(m), tzinfo=IST) + \
                    timedelta(minutes=NIGHT_AFTER_MIN)
                if at <= now <= at + timedelta(minutes=NIGHT_LATE_MIN - NIGHT_AFTER_MIN):
                    target = at
                    break
            if target is None:
                continue
            key = (target - timedelta(minutes=NIGHT_AFTER_MIN) - timedelta(hours=5)).date().isoformat()
            with self._connect() as conn:
                row = conn.execute("SELECT sent_day, last_at FROM camera_job_nights WHERE business_id = ?",
                                   (business_id,)).fetchone()
                if row is not None and row["sent_day"] == key:
                    continue
                since = _parse(row["last_at"]) if row and row["last_at"] else None
                floor = _now() - timedelta(hours=NIGHT_BACK_HOURS)
                since = max(since, floor) if since else floor
                cur = conn.execute("INSERT INTO camera_job_nights (business_id, sent_day, last_at) VALUES (?, ?, ?)"
                                   " ON CONFLICT(business_id) DO UPDATE SET sent_day = excluded.sent_day,"
                                   " last_at = excluded.last_at WHERE camera_job_nights.sent_day != excluded.sent_day",
                                   (business_id, key, _iso(_now())))
                if not cur.rowcount:
                    continue
                items = conn.execute("SELECT job, step, opened_at, done_at, done_how FROM camera_job_items WHERE"
                                     " business_id = ? AND opened_at > ?", (business_id, _iso(since))).fetchall()
            words = night_words(items)
            if words is None or push is None:
                continue
            for u in self._bosses_now(business_id):
                try:
                    push.notify_async(u, title="ఈ రోజు కెమెరా పనులు", body=words, route=f"/pos/{business_id}/camera-jobs",
                                      event_key=f"camera_jobs_night:{business_id}:{key}:{u}")
                    sent += 1
                except Exception:
                    pass
        return sent

    def _bosses_now(self, business_id: str) -> List[str]:
        owner = self._owner(business_id)
        users = [owner] if owner else []
        users += [m["user"] for m in self._members(business_id)
                  if m["role"] == "manager" and m["user"] and not m["paused"]]
        return sorted(set(users))

    def night_switch(self, business_id: str, user: str, answer: str) -> Dict[str, Any]:
        role = self._role(business_id, user)
        if role not in BOSSES:
            raise JobsError(403, "permission", "Only the owner or a manager changes the day's summary.")
        if answer not in ("yes", "stop"):
            raise JobsError(400, "answer", "Answer yes or stop.")
        with self._connect() as conn:
            conn.execute("INSERT INTO camera_job_routing (business_id, on_, by_role, at, night_off) VALUES (?, 0, ?, ?, ?)"
                         " ON CONFLICT(business_id) DO UPDATE SET night_off = excluded.night_off",
                         (business_id, role, _iso(_now()), 1 if answer == "stop" else 0))
        return self.view(business_id, user)

    # ------------------------------------------------------------------------------------------ tick
    def tick(self, push: Any = None) -> Dict[str, int]:
        now = _now()
        closed = 0
        with self._connect() as conn:
            closed += conn.execute("UPDATE camera_job_items SET status = 'closed', done_at = ?, done_how = 'time' WHERE"
                                   " src = 'phone' AND status = 'open' AND opened_at < ?",
                                   (_iso(now), _iso(now - timedelta(minutes=PHONE_ITEM_MIN)))).rowcount
            closed += conn.execute("UPDATE camera_job_items SET status = 'closed', done_at = ?, done_how = 'time' WHERE"
                                   " status = 'going' AND opened_at < ?",
                                   (_iso(now), _iso(now - timedelta(minutes=GOING_MIN)))).rowcount
            dvr = conn.execute("SELECT id, business_id, cams_json FROM camera_job_items WHERE src = 'dvr' AND"
                               " status IN ('open', 'going')").fetchall()
            if dvr and _has(conn, "shop_camera_reads"):
                for r in dvr:
                    every = conn.execute("SELECT every_min FROM shop_camera_settings WHERE business_id = ?",
                                         (r["business_id"],)).fetchone() if _has(conn, "shop_camera_settings") else None
                    gap = 2 * (int(every["every_min"]) if every else DEFAULT_EVERY_MIN)
                    cams = json.loads(r["cams_json"] or "[]")
                    last = None
                    for cam in cams:
                        row = conn.execute("SELECT MAX(at) a FROM shop_camera_reads WHERE business_id = ? AND"
                                           " cam_no = ?", (r["business_id"], int(cam))).fetchone()
                        at = _parse(row["a"]) if row and row["a"] else None
                        last = at if last is None or (at and at > last) else last
                    if last is None or now - last > timedelta(minutes=gap):
                        closed += conn.execute("UPDATE camera_job_items SET status = 'closed', done_at = ?,"
                                               " done_how = 'time' WHERE id = ? AND status IN ('open', 'going')",
                                               (_iso(now), r["id"])).rowcount
            cut = _iso(now - timedelta(days=KEEP_DAYS))
            purged = conn.execute("DELETE FROM camera_job_items WHERE opened_at < ?", (cut,)).rowcount
            conn.execute("DELETE FROM camera_job_sends WHERE at < ?", (_iso(now - timedelta(days=1)),))
            conn.execute("DELETE FROM camera_job_item_sends WHERE item_id NOT IN (SELECT id FROM camera_job_items)")
            conn.execute("DELETE FROM camera_job_snooze WHERE until < ?", (_iso(now),))
            conn.execute("DELETE FROM camera_job_red_sends WHERE at < ?", (_iso(now - timedelta(days=2)),))
            if _has(conn, "shop_camera_reads"):  # section 7.7: camera readings are kept 30 days
                purged += conn.execute("DELETE FROM shop_camera_reads WHERE day < ?",
                                       ((now - timedelta(days=READS_KEEP_DAYS)).astimezone(IST).date().isoformat(),
                                        )).rowcount
        # close-stale ran first, so nothing closed above is passed on (section 8)
        passed = self.pass_on(push) if push is not None else 0
        resent = self.resend(push) if push is not None else 0
        night = self.night(push) if push is not None else 0
        return {"closed": closed, "purged": purged, "passed": passed, "resent": resent, "night": night}


def service(container: Any) -> CameraJobs:
    existing = getattr(container, "camera_jobs", None)
    if existing is None:
        from app.services.pos_store import PosStore

        store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
        existing = CameraJobs(container.settings.database_path, store)
        try:
            container.camera_jobs = existing
        except Exception:
            pass
    return existing
