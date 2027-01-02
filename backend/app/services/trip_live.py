"""LIVE TRIP: location, ETA, arrival, pickup / delivery proof and the location agreement (owner 2026-12-01).

Owner rules, kept by the code (tests in tests/test_trip_live.py):
* Agreeing to "location shared during trips" is part of joining as a driver / delivery partner (``agree``); nobody is
  given a trip without it (``agreed`` is checked by the engines before an accept / give).
* A point is taken ONLY while that person is on an active trip (accept .. delivered): ``record`` refuses anything else,
  so nothing is ever kept while a person is free or off duty. The app sends one every 10-15 s and stops at the end;
  the server keeps at most one per ``MIN_GAP_SECONDS``.
* Trip points are deleted ``KEEP_HOURS`` (24 h) after they were taken (``purge``, periodic job ``trip_live``); the
  finished trip keeps only its km / minutes, never the path.
* ETA = Google Routes from the latest point to the next stop (pickup before pickup, drop after), asked ONCE for a leg (owner
  2027-01-02: every ask is paid): his newest point is laid on the way Google gave, what is left of it is what is left of the
  minutes. Asked again only when he left that way (``OFF_WAY_M``), after ``ASK_AGAIN_MINUTES``, or for the next leg, never twice
  in ``ETA_SECONDS``. No Routes key, or in between -> straight line at ``FALLBACK_KMPH`` and the card says "about".
  A point older than ``OLD_POINT_MINUTES`` is not where he is: no minutes.
* Within ``ARRIVE_METRES`` (100 m) of the next stop the trip is marked "arrived" by itself.
* Pickup / delivery are confirmed by a 4-digit OTP the customer sees, or a photo (kept ``PHOTO_DAYS`` days).
"""
from __future__ import annotations

import hashlib
import math
import secrets
import sqlite3
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.database.columns import add_columns

KEEP_HOURS = 24
MIN_GAP_SECONDS = 8
ETA_SECONDS = 60
ASK_AGAIN_MINUTES = 15
OFF_WAY_M = 150
OLD_POINT_MINUTES = 5
QUICK_ASKS = 6  # of one leg; after that at most one in five minutes (a rider in lanes Google does not know)
ARRIVE_METRES = 100
FALLBACK_KMPH = 22.0
PHOTO_DAYS = 7
MAX_PHOTO_BYTES = 1_500_000
CONSENT_VERSION = "trip-location-v2"  # v2 (2026-12-22): an SOS keeps that ride's points 7 days
CONSENT_TEXT = {
    "te": "ట్రిప్ సమయంలో మాత్రమే (ఆర్డర్ ఒప్పుకున్నప్పటి నుంచి డెలివరీ అయ్యే వరకు) నా లొకేషన్ ASKODOX కస్టమర్‌కి / షాప్‌కి "
          "చూపిస్తుంది. ఖాళీగా ఉన్నప్పుడు, డ్యూటీ ఆఫ్‌లో ఉన్నప్పుడు తీసుకోదు. ట్రిప్ పాయింట్లు 24 గంటల్లో తీసేస్తారు. "
          "ఆ రైడ్‌లో ఎవరైనా SOS నొక్కితే మాత్రం ఆ రైడ్ పాయింట్లు 7 రోజులు ఉంచుతాం (ఫిర్యాదు చూడటానికి).",
    "en": "My location is shared with the customer / shop ONLY during a trip (from accepting until delivered). Never "
          "while I am free or off duty. Trip points are deleted within 24 hours; if someone presses SOS on that ride, "
          "its points are kept 7 days (to look into it).",
}

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS trip_points (id INTEGER PRIMARY KEY AUTOINCREMENT, trip_key TEXT NOT NULL,"
    " person TEXT NOT NULL, lat REAL NOT NULL, lng REAL NOT NULL, at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_trip_points_key ON trip_points(trip_key, at)",
    "CREATE INDEX IF NOT EXISTS idx_trip_points_at ON trip_points(at)",
    "CREATE TABLE IF NOT EXISTS trip_eta (trip_key TEXT PRIMARY KEY, minutes REAL, km REAL, basis TEXT NOT NULL,"
    " target TEXT NOT NULL, at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS trip_proofs (trip_key TEXT NOT NULL, step TEXT NOT NULL, otp TEXT NOT NULL,"
    " done_at TEXT, method TEXT NOT NULL DEFAULT '', PRIMARY KEY (trip_key, step))",
    "CREATE TABLE IF NOT EXISTS trip_photos (trip_key TEXT NOT NULL, step TEXT NOT NULL, mime TEXT NOT NULL,"
    " data BLOB NOT NULL, sha TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (trip_key, step))",
    "CREATE TABLE IF NOT EXISTS trip_targets (trip_key TEXT PRIMARY KEY, pickup_lat REAL, pickup_lng REAL,"
    " drop_lat REAL, drop_lng REAL)",
    "CREATE TABLE IF NOT EXISTS trip_location_consents (user_id TEXT PRIMARY KEY, version TEXT NOT NULL,"
    " at TEXT NOT NULL)",
]


#: What one leg's way needs (owner 2027-01-02); the row goes with the trip, a withdrawal and the 24 h purge.
ETA_COLUMNS = [("trip_eta", "line", "TEXT NOT NULL DEFAULT ''"), ("trip_eta", "asked_at", "TEXT NOT NULL DEFAULT ''"),
               ("trip_eta", "whole_minutes", "REAL"), ("trip_eta", "whole_km", "REAL"), ("trip_eta", "along", "REAL NOT NULL DEFAULT 0"),
               ("trip_eta", "asks", "INTEGER NOT NULL DEFAULT 0"), ("trip_eta", "to_lat", "REAL"), ("trip_eta", "to_lng", "REAL")]


class TripError(ValueError):
    def __init__(self, code: str, message: str, status: int = 409) -> None:
        super().__init__(message)
        self.code = code
        self.status = status


def metres(a: Tuple[float, float], b: Tuple[float, float]) -> float:
    lat1, lng1, lat2, lng2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin((lng2 - lng1) / 2) ** 2
    return 2 * 6371000 * math.asin(math.sqrt(h))


def _point(lat: Any, lng: Any) -> Tuple[float, float]:
    try:
        la, ln = float(lat), float(lng)
    except (TypeError, ValueError):
        raise TripError("point", "Send latitude and longitude.", 400)
    if not (-90 <= la <= 90 and -180 <= ln <= 180) or (la == 0 and ln == 0):
        raise TripError("point", "That is not a real place.", 400)
    return la, ln


def from_segment(p: Tuple[float, float], a: Tuple[float, float], b: Tuple[float, float]) -> float:
    """Metres from point ``p`` to the straight segment a -> b (flat-earth near the trip; plenty for 'off the road?')."""
    lat0 = math.radians((a[0] + b[0]) / 2)
    def xy(q: Tuple[float, float]) -> Tuple[float, float]:
        return (math.radians(q[1]) * math.cos(lat0) * 6371000, math.radians(q[0]) * 6371000)
    (px, py), (ax, ay), (bx, by) = xy(p), xy(a), xy(b)
    dx, dy = bx - ax, by - ay
    t = 0.0 if dx == dy == 0 else max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def way_points(encoded: str) -> List[Tuple[float, float]]:
    """Google's pressed line -> its points; [] when it is broken."""
    out: List[Tuple[float, float]] = []
    lat = lng = i = 0
    try:
        while i < len(encoded):
            for axis in (0, 1):
                shift = value = 0
                while True:
                    b = ord(encoded[i]) - 63
                    i += 1
                    value |= (b & 31) << shift
                    shift += 5
                    if b < 32:
                        break
                step = ~(value >> 1) if value & 1 else value >> 1
                if axis:
                    lng += step
                else:
                    lat += step
            out.append((lat / 1e5, lng / 1e5))
    except IndexError:
        return []
    return out


def on_way(way: List[Tuple[float, float]], here: Tuple[float, float], low: float = 0.0, high: float = float("inf")) -> Tuple[float, float, float]:
    """(metres from the way's start, metres beside it, the way's whole length), looking only between ``low`` and ``high`` metres:
    a way that meets itself must not throw him forward."""
    k = 6371000 * math.pi / 180
    flat = math.cos(math.radians(here[0]))
    best, off, done = 0.0, float("inf"), 0.0
    for a, b in zip(way, way[1:]):
        ax, ay, bx, by = (a[1] - here[1]) * k * flat, (a[0] - here[0]) * k, (b[1] - here[1]) * k * flat, (b[0] - here[0]) * k
        dx, dy = bx - ax, by - ay
        size = math.hypot(dx, dy)
        if size > 0 and done + size >= low and done <= high:
            t = max(0.0, min(1.0, -(ax * dx + ay * dy) / (size * size)))
            d = math.hypot(ax + t * dx, ay + t * dy)
            if d < off:
                best, off = done + t * size, d
        done += size
    return best, off, done


def off_route_limit(trip_km: Optional[float]) -> float:
    """How far from the straight line still counts as 'on the way': max(1.5 km, 25% of the trip)."""
    return max(1500.0, 0.25 * 1000.0 * float(trip_km or 0))


class TripLive:
    def __init__(self, db_path: str, *, maps: Any = None, clock: Optional[Callable[[], datetime]] = None) -> None:
        self.db_path = db_path
        self.maps = maps
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        with self._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            add_columns(conn, ETA_COLUMNS)

    @contextmanager
    def _connect(self):
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        try:
            yield conn
            conn.commit()
        finally:
            conn.close()

    def _now(self) -> datetime:
        return self.clock()

    # ------------------------------------------------------------------ agreement
    def agree(self, user: str) -> Dict[str, Any]:
        with self._connect() as conn:
            conn.execute("INSERT OR REPLACE INTO trip_location_consents (user_id, version, at) VALUES (?,?,?)",
                         (user, CONSENT_VERSION, self._now().isoformat()))
        return self.consent(user)

    def withdraw(self, user: str, keep: Optional[list] = None) -> Dict[str, Any]:
        """Withdrawing = no more trips until agreed again (the owner's rule), and the person's points go at once, except of a
        ride that runs now or had an SOS (``keep``): those go with the 24 h / 7 day purge the consent text names."""
        keep = [k for k in (keep or []) if k][:500]
        with self._connect() as conn:
            conn.execute("DELETE FROM trip_location_consents WHERE user_id = ?", (user,))
            conn.execute("DELETE FROM trip_eta WHERE trip_key IN (SELECT trip_key FROM trip_points WHERE person = ?)"
                         + (f" AND trip_key NOT IN ({','.join('?' * len(keep))})" if keep else ""), (user, *keep))
            conn.execute("DELETE FROM trip_points WHERE person = ?"
                         + (f" AND trip_key NOT IN ({','.join('?' * len(keep))})" if keep else ""), (user, *keep))
        return self.consent(user)

    def agreed(self, user: str) -> bool:
        with self._connect() as conn:
            row = conn.execute("SELECT version FROM trip_location_consents WHERE user_id = ?", (user,)).fetchone()
        return bool(row) and row["version"] == CONSENT_VERSION

    def consent(self, user: str) -> Dict[str, Any]:
        with self._connect() as conn:
            return self.consent_in(conn, user)

    @staticmethod
    def consent_in(conn: sqlite3.Connection, user: str) -> Dict[str, Any]:
        row = conn.execute("SELECT version, at FROM trip_location_consents WHERE user_id = ?", (user,)).fetchone()
        return {"agreed": bool(row) and row[0] == CONSENT_VERSION, "at": row[1] if row else None,
                "version": CONSENT_VERSION, "text": CONSENT_TEXT}

    def require(self, user: str) -> None:
        if not self.agreed(user):
            raise TripError("location_consent", "Agree to 'location shared during trips' first -- nobody gets trips "
                                                "without it. ట్రిప్ సమయంలో లొకేషన్ షేర్‌కి ఒప్పుకోండి.", 409)

    # ------------------------------------------------------------------ targets
    def set_targets(self, trip_key: str, pickup: Optional[Tuple[float, float]], drop: Optional[Tuple[float, float]]) -> None:
        with self._connect() as conn:
            conn.execute("INSERT OR REPLACE INTO trip_targets (trip_key, pickup_lat, pickup_lng, drop_lat, drop_lng)"
                         " VALUES (?,?,?,?,?)", (trip_key, *(pickup or (None, None)), *(drop or (None, None))))

    def targets(self, trip_key: str) -> Dict[str, Optional[Tuple[float, float]]]:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM trip_targets WHERE trip_key = ?", (trip_key,)).fetchone()
        if row is None:
            return {"pickup": None, "drop": None}
        return {"pickup": (row["pickup_lat"], row["pickup_lng"]) if row["pickup_lat"] is not None else None,
                "drop": (row["drop_lat"], row["drop_lng"]) if row["drop_lat"] is not None else None}

    # ------------------------------------------------------------------ points
    def record(self, trip_key: str, person: str, lat: Any, lng: Any, *, on_trip: bool, heading_to: str) -> Dict[str, Any]:
        """``on_trip`` = the engine says this person is the one on this ACTIVE trip right now. ``heading_to`` =
        pickup | drop. Returns the point kept (or skipped as too soon) and whether the person has ARRIVED."""
        if not on_trip:
            raise TripError("not_on_trip", "Location is taken only during your own active trip.", 403)
        self.require(person)
        here = _point(lat, lng)
        now = self._now()
        with self._connect() as conn:
            last = conn.execute("SELECT at FROM trip_points WHERE trip_key = ? AND person = ? ORDER BY id DESC LIMIT 1",
                                (trip_key, person)).fetchone()
            kept = not (last and (now - datetime.fromisoformat(last["at"])).total_seconds() < MIN_GAP_SECONDS)
            if kept:
                conn.execute("INSERT INTO trip_points (trip_key, person, lat, lng, at) VALUES (?,?,?,?,?)",
                             (trip_key, person, round(here[0], 6), round(here[1], 6), now.isoformat()))
        target = self.targets(trip_key).get(heading_to)
        away = round(metres(here, target)) if target else None
        return {"kept": kept, "metres_to_target": away, "arrived": away is not None and away <= ARRIVE_METRES,
                "heading_to": heading_to}

    def latest(self, trip_key: str) -> Optional[Dict[str, Any]]:
        since = (self._now() - timedelta(hours=KEEP_HOURS)).isoformat()
        with self._connect() as conn:
            row = conn.execute("SELECT lat, lng, at FROM trip_points WHERE trip_key = ? AND at >= ? ORDER BY id DESC"
                               " LIMIT 1", (trip_key, since)).fetchone()
        return dict(row) if row else None

    def points_since(self, trip_key: str, since_iso: str, limit: int = 500) -> list:
        """This trip's points from ``since_iso`` on, oldest first (for 'did the partner really come closer?')."""
        with self._connect() as conn:
            rows = conn.execute("SELECT lat, lng, at FROM trip_points WHERE trip_key = ? AND at >= ? ORDER BY id"
                                " LIMIT ?", (trip_key, since_iso, limit)).fetchall()
        return [dict(r) for r in rows]

    def end(self, trip_key: str) -> None:
        """Trip over: the ETA row goes; points stay only until the 24 h purge (a complaint can still be checked)."""
        with self._connect() as conn:
            conn.execute("DELETE FROM trip_eta WHERE trip_key = ?", (trip_key,))

    def purge(self, keep: Optional[list] = None) -> Dict[str, int]:
        """``keep`` = trip keys with an SOS (their points stay SOS days; trip_safety decides which)."""
        now = self._now()
        keep = [k for k in (keep or []) if k][:500]
        marks = ",".join("?" * len(keep))
        with self._connect() as conn:
            points = conn.execute("DELETE FROM trip_points WHERE at < ?" + (f" AND trip_key NOT IN ({marks})" if keep else "")
                                  + " OR at < ?", ((now - timedelta(hours=KEEP_HOURS)).isoformat(), *keep,
                                                   (now - timedelta(days=7)).isoformat())).rowcount
            conn.execute("DELETE FROM trip_eta WHERE at < ?", ((now - timedelta(hours=KEEP_HOURS)).isoformat(),))
            photos = conn.execute("DELETE FROM trip_photos WHERE at < ?",
                                  ((now - timedelta(days=PHOTO_DAYS)).isoformat(),)).rowcount
        return {"points": points, "photos": photos}

    # ------------------------------------------------------------------ ETA
    def eta(self, trip_key: str, heading_to: str) -> Optional[Dict[str, Any]]:
        """Minutes from the latest point to the next stop: what is left of Google's way for this leg, else straight line ("about").
        The first answer of a leg is Google's own, untouched (the cancel rules compare with it)."""
        here = self.latest(trip_key)
        target = self.targets(trip_key).get(heading_to)
        now = self._now()
        if not here or not target or now - datetime.fromisoformat(here["at"]) > timedelta(minutes=OLD_POINT_MINUTES):
            return None
        spot = (here["lat"], here["lng"])
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM trip_eta WHERE trip_key = ?", (trip_key,)).fetchone()
        leg = row if row and row["target"] == heading_to and row["asked_at"] and row["to_lat"] is not None \
            and metres((row["to_lat"], row["to_lng"]), target) < 30 else None
        asked = (now - datetime.fromisoformat(leg["asked_at"])).total_seconds() if leg else 0.0
        if leg and leg["line"] and asked < ASK_AGAIN_MINUTES * 60:
            left = self._left(trip_key, leg, spot, target, asked / 60, now)
            if left:
                return left
        if leg and asked < (ETA_SECONDS if leg["asks"] < QUICK_ASKS else 300):
            if not leg["line"]:
                return {"minutes": leg["minutes"], "km": leg["km"], "basis": leg["basis"], "at": leg["at"]}
            return self._straight(spot, target, now)
        minutes = km = None
        line = ""
        if self.maps is not None and getattr(self.maps, "enabled", False):
            try:
                got = self.maps.compute_route([{"latitude": spot[0], "longitude": spot[1]},
                                               {"latitude": target[0], "longitude": target[1]}]) or {}
                minutes, km, line = got.get("duration_minutes"), got.get("distance_km"), str(got.get("encoded_polyline") or "")
            except Exception:
                minutes = None
        out = {"minutes": minutes, "km": km, "basis": "routes", "at": now.isoformat()} if minutes is not None else self._straight(spot, target, now)
        way = way_points(line) if minutes is not None else []
        if len(way) < 2 or on_way(way, spot)[1] > OFF_WAY_M:
            line = ""  # a way that does not begin where he is tells nothing about what is left
        with self._connect() as conn:
            conn.execute("INSERT OR REPLACE INTO trip_eta (trip_key, minutes, km, basis, target, at, line, asked_at, whole_minutes, whole_km,"
                         " along, asks, to_lat, to_lng) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                         (trip_key, out["minutes"], out["km"], out["basis"], heading_to, out["at"], line, out["at"], minutes, km, 0.0,
                          (leg["asks"] if leg else 0) + 1, *target))
        return out

    @staticmethod
    def _straight(here: Tuple[float, float], target: Tuple[float, float], now: datetime) -> Dict[str, Any]:
        km = round(metres(here, target) / 1000 * 1.3, 2)  # roads are ~1.3x the line
        return {"minutes": round(km / FALLBACK_KMPH * 60, 1), "km": km, "basis": "line", "at": now.isoformat()}

    def _left(self, trip_key: str, leg: Any, here: Tuple[float, float], target: Tuple[float, float], gone: float, now: datetime) -> Optional[Dict[str, Any]]:
        """Where he stands on the way of this leg -> the minutes that are left; None = he is not on it any more. ``gone`` =
        minutes since Google was asked; how he really got on counts for up to half, and a halt never makes hours of it."""
        way = way_points(leg["line"])
        since = max(0.0, (now - datetime.fromisoformat(leg["at"])).total_seconds())
        at, off, whole = on_way(way, here, leg["along"] - 200, leg["along"] + 300 + since * 17)  # 17 m/s = 60 km/h
        if off > OFF_WAY_M:
            at, off, whole = on_way(way, here)
        if whole <= 0 or off > OFF_WAY_M or (at > whole - 30 and metres(here, target) > OFF_WAY_M):
            return None  # another road, or past the end of it
        part = at / whole
        pace = 1.0
        if gone >= 2 and part > 0.02:
            real = max(0.7, min(1.6, gone / max(0.5, leg["whole_minutes"] * part)))
            share = min(0.5, gone / 10)
            pace = 1 - share + share * real
        out = {"minutes": round(max(0.5, leg["whole_minutes"] * (1 - part) * pace), 1),
               "km": round(leg["whole_km"] * (1 - part), 2) if leg["whole_km"] is not None else None, "basis": "routes", "at": now.isoformat()}
        if abs(at - leg["along"]) > 50:
            with self._connect() as conn:
                conn.execute("UPDATE trip_eta SET along = ?, minutes = ?, km = ?, at = ? WHERE trip_key = ? AND asked_at = ?",
                             (at, out["minutes"], out["km"], out["at"], trip_key, leg["asked_at"]))
        return out

    # ------------------------------------------------------------------ proofs
    def make_otps(self, trip_key: str, steps: Tuple[str, ...] = ("pickup", "drop")) -> Dict[str, str]:
        out = {}
        with self._connect() as conn:
            for step in steps:
                row = conn.execute("SELECT otp FROM trip_proofs WHERE trip_key = ? AND step = ?", (trip_key, step)).fetchone()
                if row is None:
                    code = f"{secrets.randbelow(10000):04d}"
                    conn.execute("INSERT INTO trip_proofs (trip_key, step, otp) VALUES (?,?,?)", (trip_key, step, code))
                    out[step] = code
                else:
                    out[step] = row["otp"]
        return out

    def proofs(self, trip_key: str) -> Dict[str, Dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute("SELECT step, otp, done_at, method FROM trip_proofs WHERE trip_key = ?", (trip_key,)).fetchall()
            photos = {r["step"] for r in conn.execute("SELECT step FROM trip_photos WHERE trip_key = ?", (trip_key,))}
        return {r["step"]: {"otp": r["otp"], "done": bool(r["done_at"]), "method": r["method"], "photo": r["step"] in photos}
                for r in rows}

    def prove(self, trip_key: str, step: str, *, otp: str = "", photo: Optional[bytes] = None,
              mime: str = "image/jpeg") -> Dict[str, Any]:
        """OTP said by the customer / recipient, or a photo of the hand-over. Returns the step's proof."""
        if step not in ("pickup", "drop"):
            raise TripError("step", "Step must be pickup or drop.", 400)
        now = self._now().isoformat()
        with self._connect() as conn:
            row = conn.execute("SELECT otp, done_at FROM trip_proofs WHERE trip_key = ? AND step = ?", (trip_key, step)).fetchone()
            if row is None:
                raise TripError("no_proof", "This step needs no proof.", 400)
            if row["done_at"]:
                return {"step": step, "done": True}
            if photo is not None:
                if not photo or len(photo) > MAX_PHOTO_BYTES:
                    raise TripError("photo", "Send one photo under 1.5 MB.", 400)
                conn.execute("INSERT OR REPLACE INTO trip_photos (trip_key, step, mime, data, sha, at) VALUES (?,?,?,?,?,?)",
                             (trip_key, step, mime[:40], photo, hashlib.sha256(photo).hexdigest(), now))
                method = "photo"
            elif otp:
                if not secrets.compare_digest(str(otp).strip(), row["otp"]):
                    raise TripError("otp", "Wrong OTP. Ask the customer for the 4 numbers on their screen.", 400)
                method = "otp"
            else:
                raise TripError("proof", "Enter the OTP or take a photo.", 400)
            conn.execute("UPDATE trip_proofs SET done_at = ?, method = ? WHERE trip_key = ? AND step = ?",
                         (now, method, trip_key, step))
        return {"step": step, "done": True, "method": method}

    def proved(self, trip_key: str, step: str) -> bool:
        return bool(self.proofs(trip_key).get(step, {}).get("done"))

    def photo(self, trip_key: str, step: str) -> Optional[Tuple[bytes, str]]:
        with self._connect() as conn:
            row = conn.execute("SELECT data, mime FROM trip_photos WHERE trip_key = ? AND step = ?", (trip_key, step)).fetchone()
        return (bytes(row["data"]), row["mime"]) if row else None
