"""Rides & deliveries: heat, no double booking, fair cancelling (owner 2026-12-22; design docs/designs/rides-safety/,
section V2 binding).

* HEAT = distinct people asking near this pickup in the last 15 min (same family: passenger ride / goods / parcel)
  against free partners whose base point is near it. Worked out ONCE when a job is made and kept on the job, so the
  offer, the accept and the booking all see the same three numbers (fare_estimate.heat_prices).
* BUSY = a partner with a LIVE network job or a running shop delivery (one database, both engines). A busy partner is
  never asked, cannot answer, and a win that arrives while busy is dropped (checked again right before booking).
* CANCEL FEE = a RECORD of a small amount the customer owes the partner (ASKODOX never holds money). Free before
  accept, within ``FREE_SECONDS`` after it, when the partner made no real progress, or when the partner is late.
"""
from __future__ import annotations

import hashlib
import sqlite3
import uuid
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Iterable, List, Optional, Tuple

from app.services import delivery_jobs as dj
from app.services.trip_live import metres

HEAT_MINUTES = 15
HEAT_KM = 3.0
QUICK_CANCEL_SECONDS = 60  # a request cancelled this soon is not counted as demand
FREE_SECONDS = 120
PROGRESS_METRES = 200
LATE_GRACE_MINUTES = 10
NO_SHOW_MINUTES = 5
UNPAID_ALERT = 3
SOS_GAP_SECONDS = 120
# Owner 2026-12-28 (docs/designs/four-videos/night_ride.md, V2 binding).
NIGHT_FROM, NIGHT_TO = 21, 5  # India time
END_NEAR_METRES = 700
END_FRESH_MINUTES = 5
END_HOURS = 2  # how long after the driver's end the passenger can still say "I am in the vehicle"
IN_HOURS = 24  # "still in it" holds until they say they got down; a forgotten one ends after a day
SHARE_AFTER_END = 60  # minutes the family page goes on telling how the ride ended
WHYS = ("not_needed", "late", "driver_asked")
DRIVER_ASKED_PEOPLE = 3  # different customers in WHY_DAYS days: staff look at the driver
DRIVER_ASKED_FREE = 2
WHY_DAYS = 30
IST = timezone(timedelta(hours=5, minutes=30))
SOS_KEEP_DAYS = 7
CHECK_GAP_MINUTES = 15
CHECK_ANSWER_MINUTES = 3
STOPPED_MINUTES = 5
STOPPED_METRES = 50
OFF_POINTS = 2
LIVE = {dj.PARTNER_ACCEPTED, dj.EN_ROUTE_PICKUP, dj.ARRIVED_PICKUP, dj.PICKED_UP, dj.IN_TRANSIT, dj.ARRIVED_DROP}
OPEN_FOR_CUSTOMER = {dj.REQUESTED, dj.PARTNER_SEARCH} | LIVE
FEE_STATES = ("due", "paid", "waived")

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS trip_cancel_fees (id TEXT PRIMARY KEY, job_id TEXT NOT NULL UNIQUE, customer TEXT NOT"
    " NULL, partner_user TEXT NOT NULL, amount INTEGER NOT NULL, why TEXT NOT NULL DEFAULT 'late_cancel', state TEXT"
    " NOT NULL DEFAULT 'due', shown_at TEXT, created_at TEXT NOT NULL, settled_at TEXT)",
    "CREATE INDEX IF NOT EXISTS idx_trip_cancel_fees_customer ON trip_cancel_fees(customer, state)",
    "CREATE INDEX IF NOT EXISTS idx_trip_cancel_fees_partner ON trip_cancel_fees(partner_user, state)",
    # SOS (rides only): who pressed it, where the ride was. Kept SOS_KEEP_DAYS days with the trip's points.
    "CREATE TABLE IF NOT EXISTS trip_sos (id TEXT PRIMARY KEY, job_id TEXT NOT NULL, by_user TEXT NOT NULL, side TEXT"
    " NOT NULL, lat REAL, lng REAL, at TEXT NOT NULL, handled_at TEXT)",
    "CREATE INDEX IF NOT EXISTS idx_trip_sos_job ON trip_sos(job_id, at)",
    # Share my ride: an unguessable token the customer sends to family; dies at the trip end or when stopped.
    "CREATE TABLE IF NOT EXISTS trip_shares (token TEXT PRIMARY KEY, job_id TEXT NOT NULL, customer TEXT NOT NULL,"
    " created_at TEXT NOT NULL, revoked INTEGER NOT NULL DEFAULT 0)",
    "CREATE INDEX IF NOT EXISTS idx_trip_shares_job ON trip_shares(job_id)",
    # "అంతా బాగుందా?": one row per ride; asked at most once per CHECK_GAP_MINUTES.
    "CREATE TABLE IF NOT EXISTS trip_checks (job_id TEXT PRIMARY KEY, customer TEXT NOT NULL DEFAULT '', off_count"
    " INTEGER NOT NULL DEFAULT 0, asked_at TEXT, reason TEXT NOT NULL DEFAULT '', answer TEXT NOT NULL DEFAULT '',"
    " alerted_at TEXT)",
    # The driver ended a passenger ride and nothing shows it was at the drop: did the passenger get down? open | in | out.
    "CREATE TABLE IF NOT EXISTS trip_ends (job_id TEXT PRIMARY KEY, customer TEXT NOT NULL, asked_at TEXT NOT NULL,"
    " state TEXT NOT NULL DEFAULT 'open', answered_at TEXT)",
    # Why a customer cancelled after a driver had accepted. Never shown to the driver, never in a push, note or details.
    "CREATE TABLE IF NOT EXISTS trip_cancel_whys (job_id TEXT PRIMARY KEY, customer TEXT NOT NULL, partner_user TEXT NOT NULL,"
    " why TEXT NOT NULL, fee INTEGER NOT NULL DEFAULT 0, at TEXT NOT NULL)",
    # "Send this ride home?" was answered with no: not asked again on this ride.
    "CREATE TABLE IF NOT EXISTS trip_share_no (job_id TEXT PRIMARY KEY, customer TEXT NOT NULL, at TEXT NOT NULL)",
]


def is_night(now: Optional[datetime] = None) -> bool:
    hour = (now or datetime.now(timezone.utc)).astimezone(IST).hour
    return hour >= NIGHT_FROM or hour < NIGHT_TO


def end_is_proven(point: Optional[Dict[str, Any]], drop: Dict[str, Any], now: datetime) -> bool:
    """The driver's own last point is fresh and at the drop. Far, old, missing or no drop on the map = not proven."""
    there = _point(drop or {})
    if there is None or not point:
        return False
    try:
        old = (now - datetime.fromisoformat(point["at"])).total_seconds()
    except (KeyError, ValueError):
        return False
    return old <= END_FRESH_MINUTES * 60 and metres((point["lat"], point["lng"]), there) <= END_NEAR_METRES


def family(kind: str) -> str:
    if kind in dj.RIDE_KINDS:
        return "ride"
    return "goods" if kind in dj.GOODS_KINDS else "parcel"


def is_passenger(kind: str) -> bool:
    return kind in dj.RIDE_KINDS


def _point(p: Dict[str, Any]) -> Optional[Tuple[float, float]]:
    try:
        return float(p["latitude"]), float(p["longitude"])
    except (KeyError, TypeError, ValueError):
        return None


def _fee_view(row: Any) -> Dict[str, Any]:
    """A cancel fee as the two people see it: never the other one's id (it is their number)."""
    return {k: row[k] for k in row.keys() if k not in ("customer", "partner_user")}


class TripSafety:
    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        with self._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)

    @contextmanager
    def _connect(self):
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        try:
            yield conn
            conn.commit()
        finally:
            conn.close()

    # ------------------------------------------------------------------ heat
    def demand_near(self, kind: str, pickup: Dict[str, Any], requester: str,
                    now: Optional[datetime] = None) -> int:
        """Distinct OTHER people who asked for the same family near this pickup in the last 15 min (a request cancelled
        within a minute is not demand)."""
        here = _point(pickup)
        if here is None:
            return 0
        now = now or datetime.now(timezone.utc)
        since = (now - timedelta(minutes=HEAT_MINUTES)).isoformat()
        fam = family(kind)
        people = set()
        import json

        with self._connect() as conn:
            if not conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='delivery_jobs'").fetchone():
                return 0
            rows = conn.execute("SELECT * FROM delivery_jobs"
                                " WHERE created_at >= ?", (since,)).fetchall()
        for r in rows:
            if r["requester"] == requester or family(r["kind"]) != fam or ("is_test" in r.keys() and r["is_test"]):
                continue
            if r["status"] == dj.CANCELLED:
                try:
                    quick = (datetime.fromisoformat(r["updated_at"]) - datetime.fromisoformat(r["created_at"])
                             ).total_seconds() < QUICK_CANCEL_SECONDS
                except ValueError:
                    quick = True
                if quick:
                    continue
            there = _point(json.loads(r["pickup_json"] or "{}"))
            if there is not None and metres(here, there) <= HEAT_KM * 1000:
                people.add(r["requester"])
        return len(people)

    def free_near(self, partners: Iterable[Dict[str, Any]], pickup: Dict[str, Any]) -> int:
        """Partners (already filtered: ACTIVE, docs complete, serve this) whose base point is near and who are free."""
        here = _point(pickup)
        if here is None:
            return 0
        count = 0
        for p in partners:
            d = p.get("data") or {}
            there = _point(d)
            if there is None or not d.get("available") or metres(here, there) > HEAT_KM * 1000:
                continue
            if not self.busy_partner(p["id"], self.partner_user_of(p["id"])):
                count += 1
        return count

    # ------------------------------------------------------------------ busy
    def partner_user_of(self, partner_id: str) -> str:
        with self._connect() as conn:
            if not conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='dispatch_partner_users'"
                                ).fetchone():
                return ""
            row = conn.execute("SELECT user_id FROM dispatch_partner_users WHERE partner_id = ?", (partner_id,)).fetchone()
        return row["user_id"] if row else ""

    def busy_partner(self, partner_id: str = "", user: str = "", *, skip_job: str = "") -> bool:
        """A LIVE network job as this partner / user, or a running shop delivery for this user (both engines)."""
        live = tuple(sorted(LIVE))
        marks = ",".join("?" * len(live))
        with self._connect() as conn:
            names = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
            if "delivery_jobs" in names and (partner_id or user):
                row = conn.execute(f"SELECT 1 FROM delivery_jobs WHERE status IN ({marks}) AND id != ? AND"
                                   " ((partner_id = ? AND ? != '') OR (partner_user = ? AND ? != '')) LIMIT 1",
                                   (*live, skip_job, partner_id, partner_id, user, user)).fetchone()
                if row:
                    return True
            if "pos_dlv_jobs" in names and user:
                row = conn.execute("SELECT 1 FROM pos_dlv_jobs WHERE assignee_user = ? AND status IN ('given','picked')"
                                   " LIMIT 1", (user,)).fetchone()
                if row:
                    return True
        return False

    def open_ride_of(self, customer: str) -> Optional[str]:
        """The customer's passenger ride that is still open (asking / coming / on the way), if any."""
        states = tuple(sorted(OPEN_FOR_CUSTOMER))
        kinds = tuple(dj.RIDE_KINDS)
        with self._connect() as conn:
            if not conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='delivery_jobs'").fetchone():
                return None
            row = conn.execute(f"SELECT id FROM delivery_jobs WHERE requester = ? AND status IN ({','.join('?' * len(states))})"
                               f" AND kind IN ({','.join('?' * len(kinds))}) ORDER BY created_at DESC LIMIT 1",
                               (customer, *states, *kinds)).fetchone()
        return row["id"] if row else None

    # ------------------------------------------------------------------ cancel fee
    @staticmethod
    def fee_due(job: Dict[str, Any], *, fee: int, first_metres: Optional[float], last_metres: Optional[float],
                now: Optional[datetime] = None) -> int:
        """The fee this cancel costs the customer (0 = free). Pure; the route gives the distances to the pickup of the
        first and the latest trip point after accept."""
        if fee <= 0 or job.get("status") not in (dj.PARTNER_ACCEPTED, dj.EN_ROUTE_PICKUP, dj.ARRIVED_PICKUP):
            return 0
        if not job.get("partner_user") or not job.get("accepted_at"):
            return 0
        now = now or datetime.now(timezone.utc)
        try:
            accepted = datetime.fromisoformat(job["accepted_at"])
        except ValueError:
            return 0
        if (now - accepted).total_seconds() < FREE_SECONDS:
            return 0
        eta = (job.get("details") or {}).get("eta_first")
        if isinstance(eta, (int, float)) and job.get("status") != dj.ARRIVED_PICKUP:
            if now > accepted + timedelta(minutes=float(eta) + LATE_GRACE_MINUTES):
                return 0  # the partner is late: the customer may cancel free
        if job.get("status") == dj.ARRIVED_PICKUP:
            return fee  # the partner is at the door
        if first_metres is None or last_metres is None or first_metres - last_metres < PROGRESS_METRES:
            return 0  # no real progress toward the pickup
        return fee

    def record_fee(self, job: Dict[str, Any], amount: int, why: str = "late_cancel") -> Dict[str, Any]:
        now = datetime.now(timezone.utc).isoformat()
        with self._connect() as conn:
            conn.execute("INSERT OR IGNORE INTO trip_cancel_fees (id, job_id, customer, partner_user, amount, why,"
                         " created_at) VALUES (?,?,?,?,?,?,?)",
                         ("fee_" + uuid.uuid4().hex[:16], job["id"], job["requester"], job.get("partner_user") or "",
                          int(amount), why, now))
            row = conn.execute("SELECT * FROM trip_cancel_fees WHERE job_id = ?", (job["id"],)).fetchone()
        return dict(row)

    def fees_of(self, *, customer: str = "", partner_user: str = "", state: str = "due") -> List[Dict[str, Any]]:
        with self._connect() as conn:
            if customer:
                rows = conn.execute("SELECT * FROM trip_cancel_fees WHERE customer = ? AND state = ? ORDER BY"
                                    " created_at DESC LIMIT 20", (customer, state)).fetchall()
            else:
                rows = conn.execute("SELECT * FROM trip_cancel_fees WHERE partner_user = ? AND state = ? ORDER BY"
                                    " created_at DESC LIMIT 20", (partner_user, state)).fetchall()
        return [_fee_view(r) for r in rows]

    def settle(self, fee_id: str, partner_user: str, state: str) -> Dict[str, Any]:
        if state not in ("paid", "waived"):
            raise ValueError("state")
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM trip_cancel_fees WHERE id = ?", (fee_id,)).fetchone()
            if row is None or row["partner_user"] != partner_user:
                raise LookupError("fee")
            conn.execute("UPDATE trip_cancel_fees SET state = ?, settled_at = ? WHERE id = ? AND state = 'due'",
                         (state, datetime.now(timezone.utc).isoformat(), fee_id))
            row = conn.execute("SELECT * FROM trip_cancel_fees WHERE id = ?", (fee_id,)).fetchone()
        return _fee_view(row)

    def unpaid_once(self, customer: str) -> Optional[Dict[str, Any]]:
        """The customer's oldest unpaid fee, shown ONCE (then only in their history)."""
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM trip_cancel_fees WHERE customer = ? AND state = 'due' AND shown_at IS NULL"
                               " ORDER BY created_at LIMIT 1", (customer,)).fetchone()
            if row is None:
                return None
            conn.execute("UPDATE trip_cancel_fees SET shown_at = ? WHERE id = ?",
                         (datetime.now(timezone.utc).isoformat(), row["id"]))
        return dict(row)

    def unpaid_count(self, customer: str) -> int:
        with self._connect() as conn:
            return int(conn.execute("SELECT COUNT(*) FROM trip_cancel_fees WHERE customer = ? AND state = 'due'",
                                    (customer,)).fetchone()[0])

    def forget(self, user: str) -> None:
        """Account deletion: the person's fee records go (both sides)."""
        with self._connect() as conn:
            conn.execute("DELETE FROM trip_cancel_fees WHERE customer = ? OR partner_user = ?", (user, user))


    # ------------------------------------------------------------------ SOS
    def sos(self, job_id: str, by_user: str, side: str, point: Optional[Dict[str, Any]]) -> Tuple[Dict[str, Any], bool]:
        """One SOS row per ride per SOS_GAP_SECONDS (a second press inside the gap is the same SOS). (row, new)."""
        now = datetime.now(timezone.utc)
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute("SELECT * FROM trip_sos WHERE job_id = ? ORDER BY at DESC LIMIT 1", (job_id,)).fetchone()
            if row and (now - datetime.fromisoformat(row["at"])).total_seconds() < SOS_GAP_SECONDS:
                return dict(row), False
            sid = "sos_" + uuid.uuid4().hex[:16]
            conn.execute("INSERT INTO trip_sos (id, job_id, by_user, side, lat, lng, at) VALUES (?,?,?,?,?,?,?)",
                         (sid, job_id, by_user, side, (point or {}).get("lat"), (point or {}).get("lng"), now.isoformat()))
            row = conn.execute("SELECT * FROM trip_sos WHERE id = ?", (sid,)).fetchone()
        return dict(row), True

    def sos_trips(self, days: int = SOS_KEEP_DAYS) -> List[str]:
        """Trip keys with an SOS in the last ``days`` days: their points are kept that long."""
        since = (datetime.now(timezone.utc) - timedelta(days=days)).isoformat()
        with self._connect() as conn:
            rows = conn.execute("SELECT DISTINCT job_id FROM trip_sos WHERE at >= ?", (since,)).fetchall()
        return [f"network:{r['job_id']}" for r in rows]

    def open_sos(self, hours: int = 6) -> List[Dict[str, Any]]:
        since = (datetime.now(timezone.utc) - timedelta(hours=hours)).isoformat()
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM trip_sos WHERE at >= ? AND handled_at IS NULL ORDER BY at DESC",
                                (since,)).fetchall()
        return [dict(r) for r in rows]

    def sos_of(self, job_id: str) -> bool:
        with self._connect() as conn:
            return conn.execute("SELECT 1 FROM trip_sos WHERE job_id = ? LIMIT 1", (job_id,)).fetchone() is not None

    # ------------------------------------------------------------------ share my ride
    def share(self, job_id: str, customer: str) -> str:
        with self._connect() as conn:
            row = conn.execute("SELECT token FROM trip_shares WHERE job_id = ? AND customer = ? AND revoked = 0",
                               (job_id, customer)).fetchone()
            if row:
                return row["token"]
            import secrets

            token = secrets.token_urlsafe(16)[:22]
            conn.execute("INSERT INTO trip_shares (token, job_id, customer, created_at) VALUES (?,?,?,?)",
                         (token, job_id, customer, datetime.now(timezone.utc).isoformat()))
        return token

    def stop_share(self, job_id: str, customer: str) -> int:
        with self._connect() as conn:
            return conn.execute("UPDATE trip_shares SET revoked = 1 WHERE job_id = ? AND customer = ?",
                                (job_id, customer)).rowcount

    def share_owner(self, token: str) -> str:
        with self._connect() as conn:
            row = conn.execute("SELECT customer FROM trip_shares WHERE token = ? AND revoked = 0", (str(token)[:40],)).fetchone()
        return row["customer"] if row else ""

    def no_share(self, job_id: str, customer: str) -> None:
        with self._connect() as conn:
            conn.execute("INSERT OR IGNORE INTO trip_share_no (job_id, customer, at) VALUES (?,?,?)",
                         (job_id, customer, datetime.now(timezone.utc).isoformat()))

    def said_no_share(self, job_id: str, customer: str) -> bool:
        with self._connect() as conn:
            return conn.execute("SELECT 1 FROM trip_share_no WHERE job_id = ? AND customer = ?", (job_id, customer)).fetchone() is not None

    # ------------------------------------------------------------------ "did you get down?"
    def ask_end(self, job_id: str, customer: str) -> bool:
        with self._connect() as conn:
            return conn.execute("INSERT OR IGNORE INTO trip_ends (job_id, customer, asked_at) VALUES (?,?,?)",
                                (job_id, customer, datetime.now(timezone.utc).isoformat())).rowcount == 1

    def end_row(self, job_id: str) -> Dict[str, Any]:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM trip_ends WHERE job_id = ?", (job_id,)).fetchone()
        return dict(row) if row else {}

    def end_state(self, job_id: str) -> str:
        """open (END_HOURS) | in (until they say out, IN_HOURS at most), 'out', or '' (never asked / long over)."""
        row = self.end_row(job_id)
        if not row or row["state"] == "out":
            return row.get("state", "")
        since = datetime.now(timezone.utc) - datetime.fromisoformat(row["asked_at"])
        return row["state"] if since <= timedelta(hours=IN_HOURS if row["state"] == "in" else END_HOURS) else ""

    def ends_waiting(self) -> List[str]:
        """Trip keys whose passenger has not said they got down: the last place stays, whatever the driver switches off."""
        now = datetime.now(timezone.utc)
        with self._connect() as conn:
            rows = conn.execute("SELECT job_id FROM trip_ends WHERE (state = 'in' AND asked_at >= ?) OR (state = 'open' AND asked_at >= ?)",
                                ((now - timedelta(hours=IN_HOURS)).isoformat(), (now - timedelta(hours=END_HOURS)).isoformat())).fetchall()
        return [f"network:{r['job_id']}" for r in rows]

    def answer_end(self, job_id: str, customer: str, state: str) -> bool:
        with self._connect() as conn:
            return conn.execute("UPDATE trip_ends SET state = ?, answered_at = ? WHERE job_id = ? AND customer = ?",
                                (state, datetime.now(timezone.utc).isoformat(), job_id, customer)).rowcount == 1

    def still_in(self) -> List[Dict[str, Any]]:
        since = (datetime.now(timezone.utc) - timedelta(hours=IN_HOURS)).isoformat()
        with self._connect() as conn:
            return [dict(r) for r in conn.execute("SELECT * FROM trip_ends WHERE state = 'in' AND asked_at >= ?", (since,))]

    # ------------------------------------------------------------------ why it was cancelled
    def cancelled_why(self, job: Dict[str, Any], why: str, fee: int) -> None:
        with self._connect() as conn:
            conn.execute("INSERT OR IGNORE INTO trip_cancel_whys (job_id, customer, partner_user, why, fee, at) VALUES (?,?,?,?,?,?)",
                         (job["id"], job["requester"], job.get("partner_user") or "", why, int(fee), datetime.now(timezone.utc).isoformat()))

    def driver_asked_free(self, customer: str) -> bool:
        """The driver's own wish costs the customer nothing; said too often by one person, the ordinary rule holds again."""
        since = (datetime.now(timezone.utc) - timedelta(days=WHY_DAYS)).isoformat()
        with self._connect() as conn:
            n = conn.execute("SELECT COUNT(*) FROM trip_cancel_whys WHERE customer = ? AND why = 'driver_asked' AND fee > 0"
                             " AND at >= ?", (customer, since)).fetchone()[0]
        return n < DRIVER_ASKED_FREE

    def drivers_who_ask(self) -> List[Tuple[str, int, str]]:
        """(a key of the driver without their number, how many different customers, the newest such ride)."""
        since = (datetime.now(timezone.utc) - timedelta(days=WHY_DAYS)).isoformat()
        with self._connect() as conn:
            rows = conn.execute("SELECT partner_user, COUNT(DISTINCT customer) AS n, MAX(at) AS newest, job_id AS job FROM trip_cancel_whys WHERE"
                                " why = 'driver_asked' AND at >= ? AND partner_user != '' GROUP BY partner_user HAVING n >= ?",
                                (since, DRIVER_ASKED_PEOPLE)).fetchall()
        return [(hashlib.sha256(r["partner_user"].encode()).hexdigest()[:12], r["n"], r["job"]) for r in rows]

    def shared_job(self, token: str) -> Optional[str]:
        if not token or len(token) > 40:
            return None
        with self._connect() as conn:
            row = conn.execute("SELECT job_id FROM trip_shares WHERE token = ? AND revoked = 0", (token,)).fetchone()
        return row["job_id"] if row else None

    def sharing(self, job_id: str, customer: str) -> bool:
        with self._connect() as conn:
            return conn.execute("SELECT 1 FROM trip_shares WHERE job_id = ? AND customer = ? AND revoked = 0",
                                (job_id, customer)).fetchone() is not None

    # ------------------------------------------------------------------ "అంతా బాగుందా?"
    @staticmethod
    def ride_signal(points: List[Dict[str, Any]], pickup: Optional[Tuple[float, float]],
                    drop: Optional[Tuple[float, float]], trip_km: Optional[float], now: datetime) -> str:
        """'' = fine; 'off_route' = the last OFF_POINTS points far from the straight pickup->drop line; 'stopped' = no
        move over STOPPED_METRES for STOPPED_MINUTES; 'silent' = no point at all for STOPPED_MINUTES. Pure."""
        from app.services.trip_live import from_segment, off_route_limit

        if not points or (now - datetime.fromisoformat(points[-1]["at"])).total_seconds() >= STOPPED_MINUTES * 60:
            return "silent"
        if pickup and drop and len(points) >= OFF_POINTS:
            limit = max(2000.0, 0.35 * 1000.0 * float(trip_km or 0), off_route_limit(trip_km))
            if all(from_segment((p["lat"], p["lng"]), pickup, drop) > limit for p in points[-OFF_POINTS:]):
                return "off_route"
        window = [p for p in points if (now - datetime.fromisoformat(p["at"])).total_seconds() <= STOPPED_MINUTES * 60]
        first_in = (now - datetime.fromisoformat(points[0]["at"])).total_seconds() >= STOPPED_MINUTES * 60
        if first_in and window and all(metres((p["lat"], p["lng"]), (window[-1]["lat"], window[-1]["lng"]))
                                       <= STOPPED_METRES for p in window):
            return "stopped"
        return ""

    def check_row(self, job_id: str) -> Dict[str, Any]:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM trip_checks WHERE job_id = ?", (job_id,)).fetchone()
        return dict(row) if row else {}

    def ask_check(self, job_id: str, customer: str, reason: str) -> bool:
        """True = ask now (nothing asked in the last CHECK_GAP_MINUTES)."""
        now = datetime.now(timezone.utc)
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute("SELECT asked_at FROM trip_checks WHERE job_id = ?", (job_id,)).fetchone()
            if row and row["asked_at"] and (now - datetime.fromisoformat(row["asked_at"])).total_seconds() \
                    < CHECK_GAP_MINUTES * 60:
                return False
            conn.execute("INSERT INTO trip_checks (job_id, customer, asked_at, reason, answer, alerted_at) VALUES"
                         " (?,?,?,?,'',NULL) ON CONFLICT(job_id) DO UPDATE SET asked_at = excluded.asked_at,"
                         " reason = excluded.reason, answer = '', alerted_at = NULL",
                         (job_id, customer, now.isoformat(), reason))
        return True

    def answer_check(self, job_id: str, customer: str, answer: str) -> Dict[str, Any]:
        with self._connect() as conn:
            conn.execute("UPDATE trip_checks SET answer = ? WHERE job_id = ? AND customer = ?",
                         (answer, job_id, customer))
        return self.check_row(job_id)

    def unanswered_checks(self) -> List[Dict[str, Any]]:
        """Asked more than CHECK_ANSWER_MINUTES ago, no answer, staff not yet told."""
        before = (datetime.now(timezone.utc) - timedelta(minutes=CHECK_ANSWER_MINUTES)).isoformat()
        since = (datetime.now(timezone.utc) - timedelta(hours=6)).isoformat()
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM trip_checks WHERE answer = '' AND asked_at <= ? AND asked_at >= ?",
                                (before, since)).fetchall()
        return [dict(r) for r in rows]

    def mark_alerted(self, job_id: str) -> None:
        with self._connect() as conn:
            conn.execute("UPDATE trip_checks SET alerted_at = ? WHERE job_id = ?",
                         (datetime.now(timezone.utc).isoformat(), job_id))

    def many_unpaid(self) -> List[Tuple[str, int]]:
        with self._connect() as conn:
            rows = conn.execute("SELECT customer, COUNT(*) AS n FROM trip_cancel_fees WHERE state = 'due' GROUP BY"
                                " customer HAVING n >= ?", (UNPAID_ALERT,)).fetchall()
        return [(r["customer"], r["n"]) for r in rows]

    def forget_all(self, user: str) -> None:
        """Account deletion: fees, SOS rows, shares and checks of this person."""
        self.forget(user)
        with self._connect() as conn:
            conn.execute("DELETE FROM trip_sos WHERE by_user = ?", (user,))
            conn.execute("DELETE FROM trip_shares WHERE customer = ?", (user,))
            conn.execute("DELETE FROM trip_checks WHERE customer = ?", (user,))
            conn.execute("DELETE FROM trip_ends WHERE customer = ?", (user,))
            conn.execute("DELETE FROM trip_share_no WHERE customer = ?", (user,))
            conn.execute("DELETE FROM trip_cancel_whys WHERE customer = ? OR partner_user = ?", (user, user))


def check_trips(db_path: str):
    """For ops_alerts: open SOS (red), a ride check nobody answered, a customer with many unpaid fees. Ride / customer
    ids only, never names or numbers."""
    from app.services.ops_alerts import Found

    s = TripSafety(db_path)
    found = []
    for row in s.open_sos():
        found.append(Found(f"sos:{row['job_id']}", "red", "SOS: ఒక రైడ్‌లో SOS నొక్కారు",
                           f"రైడ్ {row['job_id']} · {row['side']} నొక్కారు · ఫోన్‌లో 112 డయలర్ తెరుచుకుంది. ట్రిప్ చూడండి.",
                           view="mobility"))
    for row in s.unanswered_checks():
        found.append(Found(f"ride_check:{row['job_id']}", "red", "రైడ్‌లో జవాబు లేదు",
                           f"రైడ్ {row['job_id']}: 'అంతా బాగుందా?' కి 3 నిమిషాలు జవాబు లేదు ({row['reason']}).",
                           view="mobility"))
        s.mark_alerted(row["job_id"])
    for row in s.still_in():
        found.append(Found(f"ride_in:{row['job_id']}", "red", "డ్రైవర్ రైడ్ ముగించారు, కస్టమర్ ఇంకా బండిలో ఉన్నారు",
                           f"రైడ్ {row['job_id']}: ఇంకా బండిలోనే ఉన్నానని కస్టమర్ చెప్పారు. వెంటనే కాల్ చేయండి.", view="mobility"))
    for key, n, job in s.drivers_who_ask():
        found.append(Found(f"driver_asks:{key}", "orange", "రద్దు చేయమని అడిగే డ్రైవర్",
                           f"{WHY_DAYS} రోజుల్లో {n} మంది కస్టమర్లు 'డ్రైవర్ రద్దు చేయమన్నారు' అన్నారు. చివరి రైడ్ {job}.", view="mobility", looks=1))
    for customer, n in s.many_unpaid():
        found.append(Found(f"fees:{customer}", "orange", "రద్దు ఫీజులు ఇవ్వలేదు",
                           f"ఒక కస్టమర్ {n} రద్దు ఫీజులు ఇవ్వలేదు.", view="mobility", looks=1))
    keys = {f.key for f in found}
    return found, (lambda key: key.split(":")[0] in ("sos", "ride_check", "ride_in", "driver_asks", "fees") and key not in keys)
