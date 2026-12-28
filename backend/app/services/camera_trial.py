"""CAMERA TRIAL (owner 2026-12-18, docs/designs/camera-trial/design_draft.md, section 14 is binding).

"First ask THEIR permission, read 2-3 days, give a detailed report with graphs and a monthly cost estimate up front;
after they accept, give the whole setup plan -- for every Business Kit."

* Only the shop's owner or manager says yes, on their own phone. Nothing is watched before that yes.
* No face identification, ever: counts only (the cameras already work that way).
* No new alerts during the trial; the shop's earlier alarms stay as they were.
* "No" / "stop" deletes what the trial added (cameras added for it, their readings, a camera phone registered for it);
  the shop's own earlier cameras and counts are never touched.
* No invented money: fees and prices are Command Center settings; not decided -> the app says so.
"""
from __future__ import annotations

import base64
import io
import json
import math
import secrets
import sqlite3
from collections import defaultdict
from datetime import date, datetime, timedelta, timezone
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple

IST = timezone(timedelta(hours=5, minutes=30))
CONSENT_VERSION = "2026-12-18.1"
BOSSES = ("owner", "manager")
NO_DATA_HOURS = 48
EXPIRE_DAYS = 30
NOT_NOW_DAYS = 7
LATE_START_HOUR = 18  # a first reading after 6 pm: the trial's day 1 is tomorrow
DEFAULT_CLOSE = "22:00"
STATES = ("none", "watching", "report", "yes", "no", "stopped", "expired")

# Board 36: one row for EVERY camera-eyes plan kind (a test checks camera_eyes.PLANS). cams = (enough, full).
_SMALL = {"cams": (2, 4), "days": 2, "setup_days": 1, "focus": "small"}
_MID = {"cams": (2, 6), "days": 3, "setup_days": 3, "focus": "mid"}
KIT_TRIAL: Dict[str, Dict[str, Any]] = {
    "kirana": _SMALL, "general": _SMALL, "stationery": _SMALL, "vegetables": _SMALL, "bakery": _SMALL,
    "meat_fish": _SMALL,
    "restaurant": {**_MID, "focus": "restaurant"},
    "pharmacy": _MID, "salon": _MID, "repair": _MID, "clothing": _MID, "electronics": _MID, "jewellery": _MID,
    "hardware": _MID,
    "supermarket": {"cams": (10, 70), "days": 3, "setup_days": 10, "focus": "big"},
    "wholesale": {"cams": (4, 20), "days": 3, "setup_days": 7, "focus": "godown"},
}
FOCUS = {
    "small": ("బిల్లు కోసం వేచి ఉండటం, కాటా మీద అమ్మింది బిల్లు అయిందా, సరుకు వచ్చిన లెక్క",
              "waiting at the counter, scale sales vs bills, goods arriving"),
    "mid": ("కౌంటర్ దగ్గర వేచి ఉండటం, వచ్చినవారు vs బిల్లులు", "waiting at the counter, people vs bills"),
    "restaurant": ("టేబుల్స్ ఎంతసేపు నిండి ఉన్నాయి, వంటగది, కౌంటర్ దగ్గర వేచి ఉండటం",
                   "how long tables are busy, kitchen, waiting at the counter"),
    "big": ("క్యూలు, ఖాళీ అయిన ర్యాక్‌లు, కౌంటర్‌లో మనిషి ఉన్నారా", "queues, empty racks, counters staffed"),
    "godown": ("సరుకు దించడం, కాటా, గేటు", "unloading, scale, gate"),
}
NO_BUSY_RULE = ("restaurant", "salon")  # one bill per group / people wait for a chair: people vs bills misleads

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS camera_trials (business_id TEXT PRIMARY KEY, state TEXT NOT NULL DEFAULT 'none',"
    " consent_by TEXT NOT NULL DEFAULT '', consent_role TEXT NOT NULL DEFAULT '', consent_at TEXT NOT NULL DEFAULT '',"
    " consent_version TEXT NOT NULL DEFAULT '', cams_before TEXT NOT NULL DEFAULT '[]',"
    " had_eyes INTEGER NOT NULL DEFAULT 0, kind TEXT NOT NULL DEFAULT 'general', days INTEGER NOT NULL DEFAULT 2,"
    " started_at TEXT NOT NULL DEFAULT '', ends_at TEXT NOT NULL DEFAULT '', ready_at TEXT NOT NULL DEFAULT '',"
    " answer TEXT NOT NULL DEFAULT '', plan INTEGER NOT NULL DEFAULT 0, answered_by TEXT NOT NULL DEFAULT '',"
    " answered_at TEXT NOT NULL DEFAULT '', summary_json TEXT NOT NULL DEFAULT '{}', hide_until TEXT NOT NULL DEFAULT '',"
    " free_day TEXT NOT NULL DEFAULT '', free_n INTEGER NOT NULL DEFAULT 0, updated_at TEXT NOT NULL DEFAULT '')",
    # Slice 1b (moments_1b.md section 6): one-use picture tokens and the few face-blurred, coarse pictures.
    "CREATE TABLE IF NOT EXISTS camera_trial_moment_tokens (token TEXT PRIMARY KEY, business_id TEXT NOT NULL,"
    " trial_at TEXT NOT NULL, user TEXT NOT NULL, cam_no INTEGER NOT NULL, reason TEXT NOT NULL, day TEXT NOT NULL,"
    " people INTEGER NOT NULL DEFAULT 0, rack TEXT NOT NULL DEFAULT '', fp TEXT NOT NULL, expires_at TEXT NOT NULL,"
    " used INTEGER NOT NULL DEFAULT 0)",
    "CREATE TABLE IF NOT EXISTS camera_trial_moments (id INTEGER PRIMARY KEY AUTOINCREMENT, business_id TEXT NOT NULL,"
    " trial_at TEXT NOT NULL, cam_no INTEGER NOT NULL, reason TEXT NOT NULL, day TEXT NOT NULL,"
    " people INTEGER NOT NULL DEFAULT 0, rack TEXT NOT NULL DEFAULT '', at TEXT NOT NULL, jpeg BLOB NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_camera_trial_moments ON camera_trial_moments(business_id, trial_at)",
)

# Moments (slice 1b, moments_1b.md section 6, BINDING). Pictures only for these kinds (fail closed), never from a
# counter camera, never for private / no-guess shops, never from a hand photo.
MOMENT_KINDS = ("kirana", "supermarket", "wholesale", "vegetables", "bakery", "meat_fish", "hardware", "stationery",
                "electronics", "repair", "restaurant")
MOMENT_MAX = 8
MOMENT_CONSENT = "+pictures"  # stored on consent_version when the card read named the pictures
MOMENT_TOKEN_MIN = 10
MOMENT_KEEP_DAYS = 30
MOMENT_MAX_AGE_DAYS = 34
MOMENT_MAX_BYTES = 80_000
MOMENT_MAX_W, MOMENT_MAX_H = 360, 480
MOMENT_FP_DIST = 14
MOMENT_WORDS = {
    "peak": ("ఈ కెమెరాలో ఈ రోజు ఎక్కువ మంది కనిపించిన సమయం", "the most people this camera saw today"),
    "rack_empty": ("ర్యాక్ ఖాళీ అయిన సమయం", "a rack became empty"),
    "counter_alone": ("జనం ఉన్నప్పుడు కౌంటర్ దగ్గర ఎవరూ కనిపించలేదు", "people were inside but nobody was seen at the counter"),
}


def picture_fp(data: bytes) -> Optional[str]:
    """64-bit difference hash of a picture (the same scene after blur / resize stays close). None if unreadable."""
    try:
        from PIL import Image

        with Image.open(io.BytesIO(data)) as pic:
            px = list(pic.convert("L").resize((9, 8)).getdata())
    except Exception:
        return None
    bits = 0
    for row in range(8):
        for col in range(8):
            bits = (bits << 1) | (1 if px[row * 9 + col] > px[row * 9 + col + 1] else 0)
    return f"{bits:016x}"


def fp_distance(a: str, b: str) -> int:
    try:
        return bin(int(a, 16) ^ int(b, 16)).count("1")
    except ValueError:
        return 64


def clean_moment(data: bytes) -> Optional[bytes]:
    """The phone's small JPEG, re-encoded here (EXIF / GPS / comments dropped). None = refused."""
    if not data or len(data) > MOMENT_MAX_BYTES or data[:3] != b"\xff\xd8\xff":
        return None
    try:
        from PIL import Image

        with Image.open(io.BytesIO(data)) as pic:
            if pic.format != "JPEG" or pic.width > MOMENT_MAX_W or pic.height > MOMENT_MAX_H:
                return None
            out = io.BytesIO()
            pic.convert("RGB").save(out, format="JPEG", quality=75)
            return out.getvalue()
    except Exception:
        return None


def day_cap(days: int) -> int:
    return max(1, math.ceil(MOMENT_MAX / max(1, int(days or 1))))


class TrialError(Exception):
    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _iso(at: datetime) -> str:
    return at.astimezone(timezone.utc).isoformat(timespec="seconds")


def _parse(value: Any) -> Optional[datetime]:
    if not value:
        return None
    try:
        at = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except (TypeError, ValueError):
        return None
    return at if at.tzinfo else at.replace(tzinfo=timezone.utc)


def _has(conn: sqlite3.Connection, table: str) -> bool:
    return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (table,)).fetchone() is not None


def kit_row(kind: str) -> Dict[str, Any]:
    row = KIT_TRIAL.get(kind) or KIT_TRIAL["general"]
    te, en = FOCUS[row["focus"]]
    return {"kind": kind if kind in KIT_TRIAL else "general", "cams_min": row["cams"][0], "cams_max": row["cams"][1],
            "days": row["days"], "setup_days": row["setup_days"], "focus_te": te, "focus_en": en}


def trial_end(started: datetime, days: int, close_hhmm: str) -> datetime:
    """The closing time of the trial's last day (IST). A start after 6 pm counts from the next day."""
    local = started.astimezone(IST)
    first = local.date() + timedelta(days=1 if local.hour >= LATE_START_HOUR else 0)
    last = first + timedelta(days=max(1, days) - 1)
    try:
        hh, mm = (int(x) for x in close_hhmm.split(":"))
    except (ValueError, AttributeError):
        hh, mm = 22, 0
    if hh < 6:  # a shop closing after midnight: that close belongs to the next calendar day
        last += timedelta(days=1)
    return datetime(last.year, last.month, last.day, hh, mm, tzinfo=IST)


def _setting(key: str) -> float:
    try:
        from app.services import platform_settings

        return float(platform_settings.get(key))
    except Exception:
        return 0.0


def money_settings() -> Dict[str, Any]:
    return {"fees_decided": _setting("trial.fees_decided") >= 1, "fee_base": int(_setting("trial.fee_base_inr")),
            "fee_per_camera": int(_setting("trial.fee_per_camera_inr")),
            "prices_decided": _setting("trial.prices_decided") >= 1,
            "cam_low": int(_setting("trial.cam_price_low_inr")), "cam_high": int(_setting("trial.cam_price_high_inr"))}


def estimate(kit: Dict[str, Any], joined: int, money: Dict[str, Any]) -> List[Dict[str, Any]]:
    """Board 35: with what you have / enough / full. Equal plans are merged. No price is invented."""
    joined = max(1, int(joined))
    wanted = [("now", joined), ("enough", max(kit["cams_min"], joined + 1)), ("full", max(kit["cams_max"], joined))]
    out: List[Dict[str, Any]] = []
    for key, cams in wanted:
        if any(p["cameras"] == cams for p in out):
            continue
        buy = max(0, cams - joined)
        plan: Dict[str, Any] = {"n": len(out) + 1, "key": key, "cameras": cams, "buy": buy,
                                "setup_days": kit["setup_days"] if buy or cams > 1 else 1}
        if money["prices_decided"] and money["cam_high"] >= money["cam_low"] > 0:
            plan["one_time"] = [buy * money["cam_low"], buy * money["cam_high"]]
        if money["fees_decided"]:
            plan["monthly"] = money["fee_base"] + cams * money["fee_per_camera"]
        out.append(plan)
    return out


def _hour_of(value: Any) -> Optional[Tuple[str, int]]:
    at = _parse(value)
    if at is None:
        return None
    local = at.astimezone(IST)
    return local.date().isoformat(), local.hour


def findings(kind: str, days: Sequence[Dict[str, Any]], every_min: int) -> List[Dict[str, Any]]:
    """Section 5 / 14.10: what was SEEN, each with its number. Words te / en, never "missed sales" or blame."""
    out: List[Dict[str, Any]] = []
    n_days = max(1, len(days))
    bills_total = sum(sum(d["bills"]) for d in days)
    if kind not in NO_BUSY_RULE and bills_total / n_days >= 5:
        best: Optional[Tuple[int, int, int, str]] = None
        for d in days:
            for hour in range(24):
                people, bills = d["people"][hour], d["bills"][hour]
                if people >= 4 and bills * 2 < people and (best is None or people > best[0]):
                    best = (people, bills, hour, d["day"])
        if best:
            people, bills, hour, day = best
            out.append({"rule": "busy_no_bills", "day": day, "hour": hour, "people": people, "bills": bills,
                        "te": f"{hour}-{hour + 1} గంటల మధ్య ఒకేసారి {people} మంది కనిపించారు, ఆ గంటలో {bills} బిల్లులు. ఆ సమయంలో బిల్లుకు ఇంకొకరి సాయం ఉంటే మంచిది.",
                        "en": f"Between {hour}:00 and {hour + 1}:00 up to {people} people were seen at once. Bills made: {bills}. One more person for billing at that hour will help."})
    racks: Dict[str, int] = defaultdict(int)
    alone = 0
    for d in days:
        for name, minutes in d["rack_empty_min"].items():
            racks[name] = max(racks[name], minutes)
        alone += d["counter_alone"]
    for name, minutes in sorted(racks.items(), key=lambda kv: -kv[1])[:3]:
        if minutes >= 30:
            out.append({"rule": "rack_empty", "rack": name, "minutes": minutes,
                        "te": f"'{name}' ర్యాక్ ఒక రోజులో సుమారు {minutes} నిమిషాలు ఖాళీగా కనిపించింది. ఇంకా ముందే నింపవచ్చు.",
                        "en": f"Rack '{name}' looked empty for about {minutes} minutes in a day. It can be refilled earlier."})
    if alone >= 3:
        out.append({"rule": "counter_alone", "times": alone,
                    "te": f"కస్టమర్లు ఉన్నప్పుడు కౌంటర్‌లో ఎవరూ లేరు: {alone} సార్లు కనిపించింది.",
                    "en": f"Nobody at the counter while customers were inside: seen {alone} times."})
    return out


class CameraTrial:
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

    # ------------------------------------------------------------------------------------------ who may
    def _boss(self, business_id: str, user: str) -> str:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            role = self.store.role_of(conn, business_id, user)
        if role not in BOSSES:
            raise TrialError(403, "permission", "Only the owner or a manager decides the camera trial.")
        return str(role)

    def _owner(self, business_id: str) -> str:
        with self.store._connect() as conn:
            return str(self.store._business_row(conn, business_id)["owner_user_id"])

    def _shop_name(self, business_id: str) -> str:
        with self.store._connect() as conn:
            row = self.store._business_row(conn, business_id)
        try:
            return str(row["name"] or "")
        except (IndexError, KeyError):
            return ""

    def _row(self, conn: sqlite3.Connection, business_id: str) -> Optional[sqlite3.Row]:
        return conn.execute("SELECT * FROM camera_trials WHERE business_id = ?", (business_id,)).fetchone()

    def _eyes_plan(self, business_id: str) -> Dict[str, Any]:
        try:
            from app.services.camera_eyes import CameraEyes

            return CameraEyes(self.db_path, self.store)._plan(business_id)
        except Exception:
            return {"kind": "general", "places": []}

    def _close(self, business_id: str) -> str:
        with self._connect() as conn:
            if _has(conn, "pos_closing_time"):
                row = conn.execute("SELECT hhmm FROM pos_closing_time WHERE business_id = ?", (business_id,)).fetchone()
                if row and str(row["hhmm"] or "").count(":") == 1:
                    return str(row["hhmm"])[:5]
        return DEFAULT_CLOSE

    def _joined(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, Any]:
        cams = [int(r["cam_no"]) for r in conn.execute(
            "SELECT cam_no FROM shop_cameras WHERE business_id = ? ORDER BY cam_no", (business_id,))] \
            if _has(conn, "shop_cameras") else []
        dev = conn.execute("SELECT created_at, last_seen FROM camera_eye_devices WHERE business_id = ?",
                           (business_id,)).fetchone() if _has(conn, "camera_eye_devices") else None
        return {"dvr": cams, "eyes": dev is not None, "eyes_created": dev["created_at"] if dev else "",
                "eyes_seen": dev["last_seen"] if dev else ""}

    # ------------------------------------------------------------------------------------------ state
    def state(self, business_id: str, user: str) -> Dict[str, Any]:
        role = self._boss(business_id, user)
        plan = self._eyes_plan(business_id)
        kind = str(plan.get("kind") or "general")
        kit = kit_row(kind)
        now = _now()
        with self._connect() as conn:
            row = self._row(conn, business_id)
            joined = self._joined(conn, business_id)
        n_joined = len(joined["dvr"]) + (1 if joined["eyes"] else 0)
        state = row["state"] if row else "none"
        out: Dict[str, Any] = {
            "state": state, "role": role, "shop": self._shop_name(business_id), "kit": kit,
            "consent_version": CONSENT_VERSION, "private_rooms": bool(plan.get("private_rooms")),
            "no_guess": bool(plan.get("no_guess")), "joined": {"dvr": len(joined["dvr"]), "eyes": joined["eyes"]},
            "estimate": estimate(kit, n_joined, money_settings()), "server_time": _iso(now)}
        if row:
            hide = _parse(row["hide_until"])
            out.update({"hidden": bool(hide and hide > now and state == "none"), "consent_at": row["consent_at"],
                        "consent_role": row["consent_role"], "started_at": row["started_at"],
                        "ends_at": row["ends_at"], "days": int(row["days"]), "answer": row["answer"],
                        "plan": int(row["plan"] or 0), "ready_at": row["ready_at"]})
            if state == "watching":
                started = _parse(row["started_at"])
                consented = _parse(row["consent_at"])
                out["day_n"] = 0 if started is None else min(
                    int(row["days"]), (now.astimezone(IST).date() - started.astimezone(IST).date()).days + 1)
                out["no_camera_yet"] = started is None and consented is not None and \
                    now - consented >= timedelta(hours=NO_DATA_HOURS)
        return out

    def consent(self, business_id: str, user: str, version: str, push: Any = None,
                pictures: bool = False) -> Dict[str, Any]:
        """Rule 1: the owner / manager's own yes, on their phone. Re-trial after no / stop / expired starts fresh.
        [pictures] = the card they read named the trial pictures (slice 1b); an older card never gets pictures."""
        role = self._boss(business_id, user)
        if version != CONSENT_VERSION:
            raise TrialError(409, "version", "The trial card changed. Please read it again.")
        kind = str(self._eyes_plan(business_id).get("kind") or "general")
        now = _now()
        with self._connect() as conn:
            row = self._row(conn, business_id)
            if row and row["state"] in ("watching", "report", "yes"):
                raise TrialError(409, "running", "A camera trial is already on for this shop.")
            joined = self._joined(conn, business_id)
            self._wipe(conn, "business_id = ?", (business_id,))  # a new trial never shows an older trial's pictures
            conn.execute(
                "INSERT INTO camera_trials (business_id, state, consent_by, consent_role, consent_at, consent_version,"
                " cams_before, had_eyes, kind, days, started_at, ends_at, ready_at, answer, plan, answered_by,"
                " answered_at, summary_json, hide_until, free_day, free_n, updated_at) VALUES"
                " (?, 'watching', ?, ?, ?, ?, ?, ?, ?, ?, '', '', '', '', 0, '', '', '{}', '', '', 0, ?)"
                " ON CONFLICT(business_id) DO UPDATE SET state = 'watching', consent_by = excluded.consent_by,"
                " consent_role = excluded.consent_role, consent_at = excluded.consent_at,"
                " consent_version = excluded.consent_version, cams_before = excluded.cams_before,"
                " had_eyes = excluded.had_eyes, kind = excluded.kind, days = excluded.days, started_at = '',"
                " ends_at = '', ready_at = '', answer = '', plan = 0, answered_by = '', answered_at = '',"
                " summary_json = '{}', hide_until = '', free_day = '', free_n = 0, updated_at = excluded.updated_at",
                (business_id, user, role, _iso(now), version + (MOMENT_CONSENT if pictures else ""), json.dumps(joined["dvr"]), 1 if joined["eyes"] else 0,
                 kind, kit_row(kind)["days"], _iso(now)))
        owner = self._owner(business_id)
        if role != "owner" and push is not None:
            self._push(push, owner, business_id, "consent",
                       "మేనేజర్ 3 రోజుల కెమెరా ట్రయల్ మొదలుపెట్టారు. వద్దంటే కాదు నొక్కండి.",
                       "A manager started the camera trial. Tap No if you do not want it.")
        return self.state(business_id, user)

    def not_now(self, business_id: str, user: str) -> Dict[str, Any]:
        self._boss(business_id, user)
        hide = _iso(_now() + timedelta(days=NOT_NOW_DAYS))
        with self._connect() as conn:
            row = self._row(conn, business_id)
            if row and row["state"] in ("watching", "report", "yes"):
                raise TrialError(409, "running", "A camera trial is already on for this shop.")
            conn.execute("INSERT INTO camera_trials (business_id, state, hide_until, updated_at) VALUES"
                         " (?, 'none', ?, ?) ON CONFLICT(business_id) DO UPDATE SET hide_until = excluded.hide_until,"
                         " updated_at = excluded.updated_at", (business_id, hide, _iso(_now())))
        return self.state(business_id, user)

    # ------------------------------------------------------------------------------------------ report
    def _days(self, row: sqlite3.Row, now: datetime) -> List[str]:
        started = _parse(row["started_at"])
        if started is None:
            return []
        end = _parse(row["ends_at"]) or now
        first = started.astimezone(IST).date()
        last = min(end, now).astimezone(IST).date()
        out, day = [], first
        while day <= last and len(out) < 14:
            out.append(day.isoformat())
            day += timedelta(days=1)
        return out

    def _numbers(self, business_id: str, days: Sequence[str], since: Optional[datetime],
                 skip_before: Iterable[int] = ()) -> Tuple[List[Dict[str, Any]], int]:
        """Bills per IST hour + DVR readings per hour for [days]. One camera's count per minute (never summed)."""
        every = 15
        out = []
        with self._connect() as conn:
            if _has(conn, "shop_camera_settings"):
                s = conn.execute("SELECT every_min FROM shop_camera_settings WHERE business_id = ?",
                                 (business_id,)).fetchone()
                every = int(s["every_min"]) if s else 15
            for day in days:
                d: Dict[str, Any] = {"day": day, "bills": [0] * 24, "people": [0] * 24, "rack_empty_min": {},
                                     "counter_alone": 0, "readings": 0}
                if _has(conn, "pos_invoices"):
                    for r in conn.execute("SELECT issued_at FROM pos_invoices WHERE business_id = ? AND local_date = ?"
                                          " AND doc_kind = 'invoice' AND status = 'issued'", (business_id, day)):
                        got = _hour_of(r["issued_at"])
                        if got and got[0] == day:
                            d["bills"][got[1]] += 1
                if _has(conn, "shop_camera_reads"):
                    last_at: Dict[Tuple[int, str], Tuple[datetime, str]] = {}
                    racks: Dict[str, float] = defaultdict(float)
                    rows = conn.execute("SELECT cam_no, at, people, racks, counter_staffed FROM shop_camera_reads"
                                        " WHERE business_id = ? AND day = ? ORDER BY cam_no, id",
                                        (business_id, day)).fetchall()
                    for r in rows:
                        at = _parse(r["at"])
                        if at is None or (since is not None and at < since):
                            continue
                        d["readings"] += 1
                        hour = at.astimezone(IST).hour
                        if r["people"] is not None:
                            d["people"][hour] = max(d["people"][hour], int(r["people"]))
                        if r["counter_staffed"] == 0 and (r["people"] or 0) > 0:
                            d["counter_alone"] += 1
                        try:
                            states = json.loads(r["racks"] or "{}")
                        except ValueError:
                            states = {}
                        for name, value in states.items():
                            key = (int(r["cam_no"]), name)
                            prev = last_at.get(key)
                            if prev is not None and prev[1] == "empty":  # empty from that reading until this one
                                gap = (at - prev[0]).total_seconds() / 60
                                racks[name] += min(max(gap, 0), every)
                            last_at[key] = (at, str(value))
                    d["rack_empty_min"] = {k: int(round(v)) for k, v in racks.items() if v >= 1}
                out.append(d)
        return out, every

    def report(self, business_id: str, user: str) -> Dict[str, Any]:
        self._boss(business_id, user)
        now = _now()
        with self._connect() as conn:
            row = self._row(conn, business_id)
        if row is None or row["state"] in ("none",):
            raise TrialError(404, "no_trial", "No camera trial for this shop yet.")
        kit = kit_row(row["kind"])
        out = self.state(business_id, user)
        if row["state"] in ("no", "stopped", "expired"):
            try:
                out["summary"] = json.loads(row["summary_json"] or "{}")
            except ValueError:
                out["summary"] = {}
            return out
        days = self._days(row, now)
        numbers, every = self._numbers(business_id, days, _parse(row["consent_at"]))
        out.update({"final": row["state"] != "watching", "trial_days": days, "numbers": numbers,
                    "findings": findings(row["kind"], numbers, every), "every_min": every, "kit": kit})
        moments = self._moments_list(business_id, row)
        end = _parse(row["ends_at"])
        out.update({"moments": moments, "moments_max": MOMENT_MAX,
                    "moments_none": "" if moments else self._moments_none(business_id),
                    "moments_delete_on": _iso(end + timedelta(days=MOMENT_KEEP_DAYS)) if end else ""})
        if row["state"] == "yes":
            out["setup"] = setup_plan(kit, next((p for p in out["estimate"] if p["n"] == int(row["plan"] or 0)),
                                                out["estimate"][-1]), out["private_rooms"])
        return out

    # ------------------------------------------------------------------------------------------ answer
    def answer(self, business_id: str, user: str, answer: str, plan: int = 0, push: Any = None) -> Dict[str, Any]:
        """yes (with a plan) / no / stop. No and stop delete what the trial added (section 14.5)."""
        self._boss(business_id, user)
        if answer not in ("yes", "no", "stop"):
            raise TrialError(400, "answer", "Answer yes, no or stop.")
        now = _now()
        with self._connect() as conn:
            row = self._row(conn, business_id)
        if row is None or row["state"] not in ("watching", "report", "yes"):
            raise TrialError(409, "no_trial", "No camera trial is on for this shop.")
        if answer == "yes":
            if row["state"] != "report":
                raise TrialError(409, "not_ready", "The report is not ready yet.")
            plans = self.state(business_id, user)["estimate"]
            if not any(p["n"] == int(plan) for p in plans):
                raise TrialError(400, "plan", "Pick one of the plans.")
            with self._connect() as conn:
                conn.execute("UPDATE camera_trials SET state = 'yes', answer = 'yes', plan = ?, answered_by = ?,"
                             " answered_at = ?, updated_at = ? WHERE business_id = ?",
                             (int(plan), user, _iso(now), _iso(now), business_id))
            return {**self.report(business_id, user), "forget_eyes": False}
        summary = self._summary(business_id, row, now)
        forgot_eyes = self._forget(business_id, row)
        state = "stopped" if answer == "stop" else "no"
        with self._connect() as conn:
            conn.execute("UPDATE camera_trials SET state = ?, answer = ?, answered_by = ?, answered_at = ?,"
                         " summary_json = ?, updated_at = ? WHERE business_id = ?",
                         (state, answer, user, _iso(now), json.dumps(summary), _iso(now), business_id))
        return {**self.state(business_id, user), "summary": summary, "forget_eyes": forgot_eyes}

    def _summary(self, business_id: str, row: sqlite3.Row, now: datetime) -> Dict[str, Any]:
        """Board 36: the owner keeps a small numbers summary (no pictures, no raw readings)."""
        days = self._days(row, now)
        numbers, every = self._numbers(business_id, days, _parse(row["consent_at"]))
        return {"days": days, "bills": sum(sum(d["bills"]) for d in numbers),
                "peak_people": max((max(d["people"]) for d in numbers), default=0),
                "findings": [{"te": f["te"], "en": f["en"]} for f in findings(row["kind"], numbers, every)]}

    def _forget(self, business_id: str, row: sqlite3.Row) -> bool:
        """Delete what the trial added: DVR cameras added since consent (and their readings since consent), and the
        camera phone registered for the trial (only when the shop had none before). Returns whether the eyes phone
        and its boxes were deleted (the app then clears its own camera-eyes book)."""
        consent = row["consent_at"]
        try:
            before = {int(x) for x in json.loads(row["cams_before"] or "[]")}
        except (ValueError, TypeError):
            before = set()
        forgot_eyes = False
        consented = _parse(consent)
        with self._connect() as conn:
            self._wipe(conn, "business_id = ?", (business_id,))  # moment pictures go first (slice 1b)
            if _has(conn, "shop_cameras"):
                added = [int(r["cam_no"]) for r in conn.execute(
                    "SELECT cam_no FROM shop_cameras WHERE business_id = ?", (business_id,)) if int(r["cam_no"]) not in before]
                for cam in added:
                    if _has(conn, "shop_camera_reads") and consented is not None:
                        ids = [r["id"] for r in conn.execute(
                            "SELECT id, at FROM shop_camera_reads WHERE business_id = ? AND cam_no = ?",
                            (business_id, cam)) if (_parse(r["at"]) or consented) >= consented]
                        conn.executemany("DELETE FROM shop_camera_reads WHERE id = ?", [(i,) for i in ids])
                    conn.execute("DELETE FROM shop_cameras WHERE business_id = ? AND cam_no = ?", (business_id, cam))
            if not int(row["had_eyes"]) and _has(conn, "camera_eye_devices"):
                dev = conn.execute("SELECT created_at FROM camera_eye_devices WHERE business_id = ?",
                                   (business_id,)).fetchone()
                if dev is not None:
                    conn.execute("DELETE FROM camera_eye_devices WHERE business_id = ?", (business_id,))
                    if _has(conn, "camera_eye_relay") and consented is not None:
                        ids = [r["id"] for r in conn.execute(
                            "SELECT id, created_at FROM camera_eye_relay WHERE business_id = ?", (business_id,))
                            if (_parse(r["created_at"]) or consented) >= consented]
                        conn.executemany("DELETE FROM camera_eye_relay WHERE id = ?", [(i,) for i in ids])
                    forgot_eyes = True
        return forgot_eyes

    # ------------------------------------------------------------------------------------------ moments (slice 1b)
    def moment_allowed(self, business_id: str) -> str:
        """'' = pictures may be asked for this shop; otherwise the reason none are (fail closed)."""
        try:
            plan = self._eyes_plan(business_id)
        except Exception:
            return "kind"
        if plan.get("private_rooms") or plan.get("no_guess") or str(plan.get("kind") or "") not in MOMENT_KINDS:
            return "kind"
        return ""

    @staticmethod
    def _wipe(conn: sqlite3.Connection, where: str, args: Sequence[Any]) -> int:
        conn.execute("PRAGMA secure_delete = ON")
        conn.execute("DELETE FROM camera_trial_moment_tokens WHERE " + where, args)
        return conn.execute("DELETE FROM camera_trial_moments WHERE " + where, args).rowcount

    def moment_ask(self, business_id: str, user: str, cam_no: int, trigger: str, picture: bytes) -> Optional[Dict[str, Any]]:
        """After a DVR / spare-phone reading: ask the phone for ONE blurred picture when the reading is notable and
        the caps have room. None = no picture wanted. Never raises."""
        try:
            return self._moment_ask(business_id, user, int(cam_no), trigger, picture)
        except Exception:
            return None

    def _moment_ask(self, business_id: str, user: str, cam_no: int, trigger: str,
                    picture: bytes) -> Optional[Dict[str, Any]]:
        if trigger not in ("timer", "motion"):
            return None  # a hand photo never becomes a moment
        with self._connect() as conn:
            row = self._row(conn, business_id)
            if row is None or row["state"] != "watching" or not _has(conn, "shop_cameras") or \
                    not str(row["consent_version"] or "").endswith(MOMENT_CONSENT):
                return None  # only a yes given on the card that named the pictures
            cam = conn.execute("SELECT role FROM shop_cameras WHERE business_id = ? AND cam_no = ?",
                               (business_id, cam_no)).fetchone()
            if cam is None or str(cam["role"] or "") == "counter":
                return None
            reads = conn.execute("SELECT at, people, racks, counter_staffed FROM shop_camera_reads WHERE business_id"
                                 " = ? AND cam_no = ? ORDER BY id DESC LIMIT 400", (business_id, cam_no)).fetchall()
        if not reads or self.moment_allowed(business_id):
            return None
        cur = reads[0]
        at = _parse(cur["at"])
        consented = _parse(row["consent_at"])
        if at is None or consented is None or at < consented:
            return None
        day = at.astimezone(IST).date().isoformat()
        people = int(cur["people"] or 0)
        prev_racks: Dict[str, Any] = {}
        if len(reads) > 1:
            try:
                prev_racks = json.loads(reads[1]["racks"] or "{}")
            except ValueError:
                prev_racks = {}
        try:
            racks = json.loads(cur["racks"] or "{}")
        except ValueError:
            racks = {}
        trial_at = row["consent_at"]
        now = _now()
        with self._connect() as conn:
            kept = conn.execute("SELECT cam_no, reason, day, people FROM camera_trial_moments WHERE business_id = ?"
                                " AND trial_at = ?", (business_id, trial_at)).fetchall()
            waiting = conn.execute("SELECT cam_no, reason, day FROM camera_trial_moment_tokens WHERE business_id = ?"
                                   " AND trial_at = ? AND used = 0 AND expires_at > ?",
                                   (business_id, trial_at, _iso(now))).fetchall()
        taken = {(int(k["cam_no"]), k["reason"], k["day"]) for k in kept} | \
                {(int(w["cam_no"]), w["reason"], w["day"]) for w in waiting}
        reason, rack = "", ""
        for name, state in racks.items():
            if state == "empty" and prev_racks.get(name) in ("full", "half") and \
                    (cam_no, "rack_empty", day) not in taken:
                reason, rack = "rack_empty", str(name)[:60]
                break
        if not reason and cur["counter_staffed"] == 0 and people >= 2 and \
                (cam_no, "counter_alone", day) not in taken:
            reason = "counter_alone"
        replace = False
        if not reason and people >= 2:
            earlier = [int(r["people"] or 0) for r in reads[1:]
                       if (_parse(r["at"]) or at).astimezone(IST).date().isoformat() == day]
            best_kept = max((int(k["people"]) for k in kept if int(k["cam_no"]) == cam_no and k["reason"] == "peak"
                             and k["day"] == day), default=0)
            if people > max(earlier, default=0) and people > best_kept and \
                    not any(int(w["cam_no"]) == cam_no and w["reason"] == "peak" and w["day"] == day for w in waiting):
                reason, replace = "peak", best_kept > 0
        if not reason:
            return None
        if not replace:
            if len(kept) + len(waiting) >= MOMENT_MAX:
                return None
            on_day = sum(1 for k in kept if k["day"] == day) + sum(1 for w in waiting if w["day"] == day)
            if on_day >= day_cap(int(row["days"])):
                return None
        fp = picture_fp(picture)
        if fp is None:
            return None
        token = secrets.token_hex(16)
        with self._connect() as conn:
            conn.execute("INSERT INTO camera_trial_moment_tokens (token, business_id, trial_at, user, cam_no, reason,"
                         " day, people, rack, fp, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                         (token, business_id, trial_at, user, cam_no, reason, day, people, rack, fp,
                          _iso(now + timedelta(minutes=MOMENT_TOKEN_MIN))))
        return {"token": token, "reason": reason}

    def moment_put(self, business_id: str, user: str, token: str, data: bytes) -> Dict[str, Any]:
        """The phone's blurred, coarse picture for one token. Every check and cap in ONE transaction."""
        jpeg = clean_moment(data)
        if jpeg is None:
            raise TrialError(400, "picture", "Send the small blurred picture only.")
        if self.moment_allowed(business_id):
            raise TrialError(403, "kind", "This shop does not keep trial pictures.")
        fp = picture_fp(jpeg)
        now = _now()
        with self._connect() as conn:
            cur = conn.execute("UPDATE camera_trial_moment_tokens SET used = 1 WHERE token = ? AND business_id = ? AND"
                               " user = ? AND used = 0 AND expires_at > ?", (str(token)[:64], business_id, user,
                                                                            _iso(now)))
            if cur.rowcount != 1:
                raise TrialError(410, "token", "This picture is not asked for any more.")
            tok = conn.execute("SELECT * FROM camera_trial_moment_tokens WHERE token = ?", (str(token)[:64],)).fetchone()
            row = self._row(conn, business_id)
            if row is None or row["state"] != "watching" or row["consent_at"] != tok["trial_at"]:
                raise TrialError(409, "no_trial", "The camera trial is not watching now.")
            if fp is None or fp_distance(fp, tok["fp"]) > MOMENT_FP_DIST:
                raise TrialError(400, "picture", "This is not the picture that was read.")
            kept = conn.execute("SELECT id, cam_no, reason, day, people FROM camera_trial_moments WHERE business_id"
                                " = ? AND trial_at = ?", (business_id, tok["trial_at"])).fetchall()
            same = [k for k in kept if int(k["cam_no"]) == int(tok["cam_no"]) and k["reason"] == tok["reason"]
                    and k["day"] == tok["day"]]
            if same and tok["reason"] == "peak" and int(tok["people"]) > int(same[0]["people"]):
                conn.execute("UPDATE camera_trial_moments SET people = ?, at = ?, jpeg = ? WHERE id = ?",
                             (int(tok["people"]), _iso(now), jpeg, same[0]["id"]))
                return {"ok": True, "id": int(same[0]["id"]), "replaced": True}
            if same or len(kept) >= MOMENT_MAX or \
                    sum(1 for k in kept if k["day"] == tok["day"]) >= day_cap(int(row["days"])):
                raise TrialError(409, "full", "Enough pictures for this trial.")
            new = conn.execute("INSERT INTO camera_trial_moments (business_id, trial_at, cam_no, reason, day, people,"
                               " rack, at, jpeg) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                               (business_id, tok["trial_at"], int(tok["cam_no"]), tok["reason"], tok["day"],
                                int(tok["people"]), tok["rack"], _iso(now), jpeg)).lastrowid
        return {"ok": True, "id": int(new), "replaced": False}

    def _moments_list(self, business_id: str, row: sqlite3.Row) -> List[Dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute("SELECT m.id, m.cam_no, m.reason, m.day, m.people, m.rack, m.at, c.name FROM"
                                " camera_trial_moments m LEFT JOIN shop_cameras c ON c.business_id = m.business_id"
                                " AND c.cam_no = m.cam_no WHERE m.business_id = ? AND m.trial_at = ? ORDER BY m.at",
                                (business_id, row["consent_at"])).fetchall() \
                if _has(conn, "shop_cameras") else []
        out = []
        for m in rows:
            te, en = MOMENT_WORDS.get(m["reason"], ("", ""))
            out.append({"id": int(m["id"]), "cam_no": int(m["cam_no"]), "camera": m["name"] or f"Camera {m['cam_no']}",
                        "reason": m["reason"], "te": te, "en": en, "day": m["day"], "people": int(m["people"]),
                        "rack": m["rack"], "at": m["at"]})
        return out

    def _moments_none(self, business_id: str) -> str:
        why = self.moment_allowed(business_id)
        if why:
            return why
        with self._connect() as conn:
            roles = [str(r["role"] or "") for r in conn.execute(
                "SELECT role FROM shop_cameras WHERE business_id = ?", (business_id,))] \
                if _has(conn, "shop_cameras") else []
        if not roles:
            return "phone_only"
        if all(r == "counter" for r in roles):
            return "counter_only"
        return "not_yet"

    def moment_picture(self, business_id: str, user: str, moment_id: int) -> Dict[str, Any]:
        """One picture for the owner / manager only."""
        self._boss(business_id, user)
        with self._connect() as conn:
            row = self._row(conn, business_id)
            pic = conn.execute("SELECT jpeg FROM camera_trial_moments WHERE id = ? AND business_id = ? AND trial_at = ?",
                               (int(moment_id), business_id, row["consent_at"] if row else "")).fetchone()
        if pic is None:
            raise TrialError(404, "no_picture", "This picture is not kept.")
        return {"id": int(moment_id), "mime": "image/jpeg", "data": base64.b64encode(pic["jpeg"]).decode()}

    def _moment_sweep(self) -> int:
        """Any trial state: pictures of an older trial, 30 days after the trial's end, and anything past 34 days."""
        now = _now()
        gone = 0
        with self._connect() as conn:
            conn.execute("PRAGMA secure_delete = ON")
            gone += conn.execute("DELETE FROM camera_trial_moments WHERE at < ?",
                                 (_iso(now - timedelta(days=MOMENT_MAX_AGE_DAYS)),)).rowcount
            conn.execute("DELETE FROM camera_trial_moment_tokens WHERE expires_at < ?", (_iso(now - timedelta(days=1)),))
            shops = [r[0] for r in conn.execute("SELECT DISTINCT business_id FROM camera_trial_moments")]
            for shop in shops:
                row = self._row(conn, shop)
                if row is None or row["state"] in ("none",):
                    gone += self._wipe(conn, "business_id = ?", (shop,))
                    continue
                gone += self._wipe(conn, "business_id = ? AND trial_at != ?", (shop, row["consent_at"]))
                end = _parse(row["ends_at"])
                if end is not None and now >= end + timedelta(days=MOMENT_KEEP_DAYS):
                    gone += self._wipe(conn, "business_id = ?", (shop,))
        return gone

    # ------------------------------------------------------------------------------------------ used by others
    def quiet(self, business_id: str) -> bool:
        """Section 14.2: hold back camera-eyes pushes from a camera phone registered for a watching trial."""
        try:
            with self._connect() as conn:
                row = conn.execute("SELECT t.consent_at, d.created_at FROM camera_trials t JOIN camera_eye_devices d"
                                   " ON d.business_id = t.business_id WHERE t.business_id = ? AND t.state = 'watching'",
                                   (business_id,)).fetchone()
        except sqlite3.Error:
            return False
        if row is None:
            return False
        consented, created = _parse(row["consent_at"]), _parse(row["created_at"])
        return bool(consented and created and created >= consented)

    def free_read(self, business_id: str) -> bool:
        """Section 14.8: a DVR reading during a watching trial is on ASKODOX, up to trial.free_reads_day a day."""
        cap = int(_setting("trial.free_reads_day") or 0)
        today = _now().astimezone(IST).date().isoformat()
        try:
            with self._connect() as conn:
                cur = conn.execute(
                    "UPDATE camera_trials SET free_n = CASE WHEN free_day = ? THEN free_n + 1 ELSE 1 END, free_day = ?"
                    " WHERE business_id = ? AND state = 'watching' AND (free_day != ? OR free_n < ?)",
                    (today, today, business_id, today, cap))
                return cur.rowcount == 1
        except sqlite3.Error:
            return False

    # ------------------------------------------------------------------------------------------ periodic
    def tick(self, push: Any = None) -> Dict[str, int]:
        """Start the clock at the first data; at the end -> report + ONE push; unanswered 30 days -> expired."""
        now = _now()
        started = ready = expired = 0
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM camera_trials WHERE state = 'watching'").fetchall()
        for row in rows:
            business_id = row["business_id"]
            if not row["started_at"]:
                first = self._first_data(business_id, _parse(row["consent_at"]))
                if first is None:
                    continue
                end = trial_end(first, int(row["days"]), self._close(business_id))
                with self._connect() as conn:
                    conn.execute("UPDATE camera_trials SET started_at = ?, ends_at = ?, updated_at = ? WHERE"
                                 " business_id = ? AND state = 'watching' AND started_at = ''",
                                 (_iso(first), _iso(end), _iso(now), business_id))
                started += 1
                continue
            end = _parse(row["ends_at"])
            if end is None or end > now:
                continue
            with self._connect() as conn:
                cur = conn.execute("UPDATE camera_trials SET state = 'report', ready_at = ?, updated_at = ? WHERE"
                                   " business_id = ? AND state = 'watching'", (_iso(now), _iso(now), business_id))
            if cur.rowcount != 1:
                continue
            ready += 1
            if push is not None:
                people = {row["consent_by"], self._owner(business_id)}
                for person in people:
                    self._push(push, person, business_id, "ready", "మీ కెమెరా రిపోర్ట్ రెడీ. చూడండి.",
                               "Your camera report is ready. Have a look.")
        cut = _iso(now - timedelta(days=EXPIRE_DAYS))
        with self._connect() as conn:
            for row in conn.execute("SELECT * FROM camera_trials WHERE state = 'report' AND ready_at != ''"
                                    " AND ready_at < ?", (cut,)).fetchall():
                summary = self._summary(row["business_id"], row, now)
                cur = conn.execute("UPDATE camera_trials SET state = 'expired', summary_json = ?, updated_at = ?"
                                   " WHERE business_id = ? AND state = 'report'",
                                   (json.dumps(summary), _iso(now), row["business_id"]))
                expired += cur.rowcount
        moments_gone = self._moment_sweep()
        return {"started": started, "ready": ready, "expired": expired, "moments_gone": moments_gone}

    def _first_data(self, business_id: str, since: Optional[datetime]) -> Optional[datetime]:
        if since is None:
            return None
        found: List[datetime] = []
        with self._connect() as conn:
            if _has(conn, "shop_camera_reads"):
                for r in conn.execute("SELECT at FROM shop_camera_reads WHERE business_id = ? ORDER BY id DESC LIMIT 500",
                                      (business_id,)):
                    at = _parse(r["at"])
                    if at and at >= since:
                        found.append(at)
            if _has(conn, "camera_eye_relay"):
                for r in conn.execute("SELECT created_at FROM camera_eye_relay WHERE business_id = ? ORDER BY id DESC"
                                      " LIMIT 500", (business_id,)):
                    at = _parse(r["created_at"])
                    if at and at >= since:
                        found.append(at)
        return min(found) if found else None

    @staticmethod
    def _push(push: Any, user: str, business_id: str, what: str, te: str, en: str) -> None:
        try:
            push.notify_async(user, title="కెమెరా ట్రయల్", body=f"{te} {en}",
                              route=f"/pos/{business_id}/camera-trial",
                              event_key=f"camera_trial:{what}:{business_id}:{_now().astimezone(IST):%Y%m%d}")
        except Exception:
            pass


def setup_plan(kit: Dict[str, Any], plan: Dict[str, Any], private_rooms: bool) -> Dict[str, Any]:
    """Board 37: have / buy / we do, day steps by the kit's size, and the flow. Pages that exist only."""
    days = int(plan.get("setup_days") or kit["setup_days"])
    buy = int(plan.get("buy") or 0)
    steps: List[Dict[str, Any]] = []

    def step(day: str, te: str, en: str, page: str = "") -> None:
        steps.append({"day": day, "te": te, "en": en, "page": page})

    if days <= 1:
        step("1", "ఈ ఫోన్‌ను కౌంటర్ దగ్గర ఉంచి కెమెరా కళ్ళు ఆన్ చేయండి", "Keep this phone at the counter and turn on camera eyes", "camera-eyes")
        if buy:
            step("1", f"పాత ఫోన్ / కెమెరా {buy} జత చేయండి", f"Join {buy} old phone(s) / camera(s)", "camera-eyes")
        step("1", "స్టాఫ్‌ను యాప్‌లో చేర్చండి", "Add your staff in the app", "staff")
        step("1", "రాత్రి రిపోర్ట్ చూసి అవును / కాదు చెప్పండి", "See the night report and say yes / no", "camera-eyes")
    elif days <= 3:
        step("1", f"కావాల్సినవి కొనండి ({buy}), మీ CCTV వ్యక్తి పెడతారు" if buy else "ఉన్న కెమెరాలు సరిపోతాయి",
             f"Buy what is needed ({buy}); your CCTV person fits them" if buy else "Your cameras are enough")
        step("2", "కెమెరాలు / DVR కలపండి, ప్రతి కెమెరాకు పని చెప్పండి", "Join the cameras / DVR and give each its job", "cameras")
        step("2", "స్టాఫ్‌ను యాప్‌లో చేర్చండి", "Add your staff in the app", "staff")
        step(str(days), "అంతా ఆన్, మొదటి రాత్రి రిపోర్ట్", "Everything on, first night report", "camera-eyes")
    else:
        step("1-2", f"కొనడం + పెట్టడం ({buy}) మీ CCTV వ్యక్తితో" if buy else "ఉన్న కెమెరాలు సరిచూడటం",
             f"Buy + fit ({buy}) with your CCTV person" if buy else "Check the cameras you have")
        step("3", "కెమెరాలు కలపడం, ప్రతి కెమెరాకు పని", "Join cameras, give each its job", "cameras")
        step("4-5", "స్టాఫ్ ఫోన్లు + 5 నిమిషాల వాయిస్ పరిచయం", "Staff phones + a 5-minute voice intro", "staff")
        step("6-8", "అలర్ట్‌లు పరీక్ష (త్వరలో)", "Alerts test (coming)")
        step("9", "గేటు / సరుకు దించే చోటు", "Gate / unloading spot", "camera-eyes")
        step(str(days), "అంతా ఆన్ + మొదటి రాత్రి రిపోర్ట్ + మీ అవును", "Everything on + first night report + your yes", "camera-eyes")
    notes = [{"te": "స్టాఫ్‌కు చెప్పండి, 'AI కెమెరా చూస్తోంది' బోర్డు పెట్టండి.",
              "en": "Tell your staff and put up an 'AI camera watching' board."},
             {"te": "కొనడం, డబ్బు, ఒప్పందం మీ నిర్ణయమే.", "en": "Buying, money and any contract are your decision."}]
    if private_rooms:
        notes.append({"te": "ట్రయల్ / బట్టలు మార్చే గదిలో ఎప్పుడూ కెమెరా పెట్టవద్దు.",
                      "en": "Never put a camera in a trial / changing room."})
    return {"plan": plan, "days": days,
            "have": {"te": "ఇప్పుడు కలిసిన కెమెరాలు + ఈ ఫోన్", "en": "Cameras joined now + this phone"},
            "buy": buy, "steps": steps, "notes": notes,
            "flow": {"te": "కెమెరా చూస్తుంది → సరైన వ్యక్తి ఫోన్‌కు → పని అయ్యాక ✓ → రాత్రి రిపోర్ట్",
                     "en": "Camera sees → right person's phone → ✓ when done → night report"}}


def service(container: Any) -> CameraTrial:
    existing = getattr(container, "camera_trial", None)
    if existing is None:
        from app.services.pos_store import PosStore

        store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
        existing = CameraTrial(container.settings.database_path, store)
        try:
            container.camera_trial = existing
        except Exception:
            pass
    return existing
