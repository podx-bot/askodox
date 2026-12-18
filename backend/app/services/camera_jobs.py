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
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple

IST = timezone(timedelta(hours=5, minutes=30))
BOSSES = ("owner", "manager")
KEEP_DAYS = 30
PHONE_ITEM_MIN = 20  # an open item from a phone hint closes itself (the phone never says "cleared")
GOING_MIN = 60
NO_REOPEN_MIN = 30
PERSON_HOUR_CAP = 6
SHOP_HOUR_CAP = 30
DEFAULT_EVERY_MIN = 15

# Jobs with a live signal today. te, en, what the person does (te, en).
JOBS: Dict[str, Dict[str, str]] = {
    "bill": {"te": "బిల్లు / కౌంటర్", "en": "Billing counter",
             "do_te": "కౌంటర్ దగ్గర వేచి ఉన్నవారికి బిల్లు వేయండి", "do_en": "Bill the people waiting at the counter"},
    "goods_in": {"te": "సరుకు దించడం", "en": "Goods in",
                 "do_te": "వచ్చిన సరుకు లెక్క చూసి సర్దండి", "do_en": "Count the goods that came and put them away"},
    "stock": {"te": "ర్యాక్ నింపడం", "en": "Fill the racks",
              "do_te": "ఖాళీ అయిన ర్యాక్ నింపండి", "do_en": "Fill the empty rack"},
}
# Said plainly on the page, never offered as a job (board 24 needs detectors that do not exist yet).
NOT_YET = (
    ("గేటు", "Gate"), ("క్యాష్ డ్రాయర్", "Cash drawer"), ("వంటగది", "Kitchen"), ("టేబుల్స్", "Tables"),
    ("ఫ్లోర్ శుభ్రత", "Floor cleaning"), ("మంట / పొగ", "Fire / smoke"), ("గొడవ", "Fights"),
    ("కార్ట్ vs బిల్లు", "Cart vs bill"), ("ఎక్స్‌పైరీ", "Expiry"),
)
ROLE_SUGGEST: Dict[str, Tuple[str, ...]] = {"cashier": ("bill",), "attendant": ("goods_in", "stock")}
KINDS: Dict[str, Dict[str, str]] = {
    "counter_wait": {"job": "bill", "src": "phone", "te": "కౌంటర్ దగ్గర కస్టమర్లు వేచి ఉన్నారు",
                     "en": "Customers are waiting at the counter"},
    "arrival": {"job": "goods_in", "src": "phone", "te": "సరుకు వచ్చింది", "en": "Goods arrived"},
    "counter_empty": {"job": "bill", "src": "dvr", "te": "కౌంటర్‌లో ఎవరూ లేరు, కస్టమర్లు ఉన్నారు",
                      "en": "Nobody at the counter while customers wait"},
    "rack_empty": {"job": "stock", "src": "dvr", "te": "ర్యాక్ ఖాళీ", "en": "Rack is empty"},
}
TO_WORDS = {"job": ("ఆ పని వాళ్ళకు", "to the people with this job"), "manager": ("మేనేజర్‌కు", "to the manager"),
            "owner": ("యజమానికి", "to the owner")}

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
)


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


def member_id(business_id: str, key: str) -> str:
    """The API never carries a staff member's full number: an opaque id per shop."""
    return hashlib.sha1(f"{business_id}:{key}".encode("utf-8")).hexdigest()[:12]


def _has(conn: sqlite3.Connection, table: str) -> bool:
    return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (table,)).fetchone() is not None


class CameraJobs:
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
    def _offered(self, business_id: str) -> Dict[str, Any]:
        places: List[str] = []
        try:
            from app.services.camera_eyes import CameraEyes

            places = [str(p.get("ref") or p.get("key") or "") for p in CameraEyes(self.db_path, self.store)
                      ._plan(business_id).get("places", [])]
        except Exception:
            places = []
        racks = counter_cam = False
        with self._connect() as conn:
            if _has(conn, "shop_cameras"):
                for r in conn.execute("SELECT role, racks FROM shop_cameras WHERE business_id = ?", (business_id,)):
                    racks = racks or bool(json.loads(r["racks"] or "[]"))
                    counter_cam = counter_cam or r["role"] == "counter"
        jobs = ["bill"]
        if any(p.startswith("unload") for p in places):
            jobs.append("goods_in")
        if racks:
            jobs.append("stock")
        needs = []
        if not counter_cam:
            needs.append({"job": "bill", "te": "ఫోన్ కెమెరాతో: కెమెరా కళ్ళలో కౌంటర్ చోటు, స్టాఫ్ చోటు పెట్టి,"
                          " 'వేచి ఉంటే చెప్పు'కి అవును అనండి", "en": "With a phone camera: set the counter spot and the"
                          " staff spot in camera eyes, and say yes to 'tell me when people wait'", "route": "camera-eyes"})
        if "stock" not in jobs:
            needs.append({"job": "stock", "te": "ర్యాక్ ఖాళీ అలర్ట్‌కు DVR కెమెరాలో ర్యాక్ పేర్లు పెట్టండి",
                          "en": "For empty-rack alerts, name the racks on a DVR camera", "route": "cameras"})
        return {"jobs": jobs, "needs": needs}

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
            return self.view(business_id, user)
        offered = set(self._offered(business_id)["jobs"])
        by_id = {member_id(business_id, m["key"]): m for m in self._members(business_id) if m["role"] != "owner"}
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
            routing = conn.execute("SELECT on_, by_role, at FROM camera_job_routing WHERE business_id = ?",
                                   (business_id,)).fetchone()
            staff_rows = conn.execute("SELECT phone_key, job FROM camera_job_staff WHERE business_id = ?",
                                      (business_id,)).fetchall()
        totals = {"made": len(items), "camera": sum(1 for i in items if i["done_how"] == "camera"),
                  "hand": sum(1 for i in items if i["done_how"] == "hand"),
                  "time": sum(1 for i in items if i["done_how"] == "time"),
                  "open": sum(1 for i in items if i["status"] in ("open", "going"))}
        shown = items if boss else [i for i in items if i["job"] in my_jobs and i["status"] in ("open", "going")]
        out: Dict[str, Any] = {
            "role": role, "boss": boss, "on": bool(routing and routing["on_"]), "my_jobs": my_jobs,
            "jobs": [{"key": k, **v} for k, v in JOBS.items()], "totals": totals,
            "items": [self._item_out(i) for i in shown],
            "not_yet": [{"te": te, "en": en} for te, en in NOT_YET],
        }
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
                        "decided": routing is not None})
        return out

    @staticmethod
    def _item_out(i: Dict[str, Any]) -> Dict[str, Any]:
        k = KINDS.get(i["kind"], {})
        cams = json.loads(i["cams_json"] or "[]")
        return {"id": int(i["id"]), "job": i["job"], "kind": i["kind"], "place": i["place"], "src": i["src"],
                "status": i["status"], "opened_at": i["opened_at"], "done_at": i["done_at"], "done_how": i["done_how"],
                "cams": len(cams), "te": k.get("te", ""), "en": k.get("en", ""),
                "to_te": TO_WORDS.get(i["to_kind"], ("", ""))[0], "to_en": TO_WORDS.get(i["to_kind"], ("", ""))[1],
                "camera_clears": i["src"] == "dvr"}

    # ------------------------------------------------------------------------------------------ staff taps
    def mark(self, business_id: str, user: str, item_id: int, what: str) -> Dict[str, Any]:
        role = self._role(business_id, user)
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM camera_job_items WHERE id = ? AND business_id = ?",
                               (int(item_id), business_id)).fetchone()
            if row is None:
                raise JobsError(404, "item", "This work is not here any more.")
            if role not in BOSSES and row["job"] not in self._jobs_of(conn, business_id, self._my_key(business_id, user)):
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
            cam = conn.execute("SELECT role FROM shop_cameras WHERE business_id = ? AND cam_no = ?",
                               (business_id, int(cam_no))).fetchone()
            prev = conn.execute("SELECT racks, people, counter_staffed FROM shop_camera_reads WHERE business_id = ? AND"
                                " cam_no = ? ORDER BY id DESC LIMIT 1 OFFSET 1", (business_id, int(cam_no))).fetchone()
        if cam is None:
            return []
        prev_racks = json.loads(prev["racks"] or "{}") if prev else {}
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
                if cam is not None:
                    cams = sorted(set(json.loads(row["cams_json"] or "[]")) | {cam})
                    conn.execute("UPDATE camera_job_items SET cams_json = ? WHERE id = ?", (json.dumps(cams), row["id"]))
                return None
            recent = conn.execute("SELECT 1 FROM camera_job_items WHERE business_id = ? AND job = ? AND kind = ? AND"
                                  " place = ? AND status = 'done' AND done_at > ?",
                                  (business_id, k["job"], kind, place,
                                   _iso(now - timedelta(minutes=NO_REOPEN_MIN)))).fetchone()
            if recent is not None:
                return None
            cur = conn.execute("INSERT OR IGNORE INTO camera_job_items (business_id, job, kind, place, src, status,"
                               " opened_at, cams_json, day) VALUES (?, ?, ?, ?, ?, 'open', ?, ?, ?)",
                               (business_id, k["job"], kind, place, k["src"], _iso(now),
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

    # ------------------------------------------------------------------------------------------ who gets the push
    def _targets(self, business_id: str, job: str) -> Tuple[List[str], str]:
        members = [m for m in self._members(business_id) if not m["paused"] and m["user"]]
        with self._connect() as conn:
            holders = {r["phone_key"] for r in conn.execute("SELECT phone_key FROM camera_job_staff WHERE"
                                                            " business_id = ? AND job = ?", (business_id, job))}
            since = _iso(_now() - timedelta(hours=1))
            sent = {}
            for r in conn.execute("SELECT user, COUNT(*) n FROM camera_job_sends WHERE business_id = ? AND at > ?"
                                  " GROUP BY user", (business_id, since)):
                sent[r["user"]] = int(r["n"])
        free = [m for m in members if sent.get(m["user"], 0) < PERSON_HOUR_CAP]
        chain = (("job", [m["user"] for m in free if m["key"] in holders and m["role"] != "owner"]),
                 ("manager", [m["user"] for m in free if m["role"] == "manager"]))
        for kind, users in chain:
            if users:
                return sorted(set(users)), kind
        owner = self._owner(business_id)
        return ([owner] if sent.get(owner, 0) < PERSON_HOUR_CAP else []), "owner"

    def _send(self, business_id: str, item_ids: Sequence[int], push: Any) -> None:
        with self._connect() as conn:
            rows = [conn.execute("SELECT * FROM camera_job_items WHERE id = ?", (i,)).fetchone() for i in item_ids]
            shop_sent = conn.execute("SELECT COUNT(*) FROM camera_job_sends WHERE business_id = ? AND at > ?",
                                     (business_id, _iso(_now() - timedelta(hours=1)))).fetchone()[0]
        rows = [r for r in rows if r is not None]
        by_job: Dict[str, List[sqlite3.Row]] = {}
        for r in rows:
            by_job.setdefault(r["job"], []).append(r)
        for job, group in by_job.items():
            users, to_kind = self._targets(business_id, job)
            now = _iso(_now())
            with self._connect() as conn:
                for r in group:
                    conn.execute("UPDATE camera_job_items SET to_kind = ?, sent_at = ? WHERE id = ?",
                                 (to_kind, now if users and shop_sent < SHOP_HOUR_CAP else None, r["id"]))
            if not users or shop_sent >= SHOP_HOUR_CAP or push is None:
                continue
            first = KINDS[group[0]["kind"]]
            if len(group) > 1:
                te, en = f"{len(group)} {first['te']}", f"{len(group)} x {first['en']}"
            else:
                place = group[0]["place"]
                te = f"{first['te']}" + ("" if place.startswith("cam") or place in ("counter", "unload") else f": {place}")
                en = f"{first['en']}" + ("" if place.startswith("cam") or place in ("counter", "unload") else f": {place}")
            body = f"{te}. {JOBS[job]['do_te']}. {en}."
            for u in users:
                try:
                    push.notify_async(u, title="కెమెరా పని", body=body, route=f"/pos/{business_id}/camera-jobs",
                                      event_key=f"camera_jobs:{business_id}:{group[0]['id']}:{u}")
                except Exception:
                    pass
            with self._connect() as conn:
                conn.executemany("INSERT INTO camera_job_sends (business_id, user, at) VALUES (?, ?, ?)",
                                 [(business_id, u, now) for u in users])
            shop_sent += len(users)

    # ------------------------------------------------------------------------------------------ tick
    def tick(self) -> Dict[str, int]:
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
        return {"closed": closed, "purged": purged}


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
