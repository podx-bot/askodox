"""Delivery jobs for a shop's own people (owner-approved plan 2026-11-24, design 5wns7Bm9FEEnr4ug3E9PQv, step 1).

a. The owner says ONE line ("ఉయ్యూరు నుంచి పారం కి కేక్ ఒకటి డెలివరీ, 250 రూపాయలు ఇస్తారు") -> a job card: the shop
   order number (#12 -- ONE order, ONE number: the job, the person, the QR, the cash, the bill and complaints all hang
   on it), from, to, item, ₹ to the delivery person, amount to collect, ≈ km / minutes (Google Routes on the server,
   cached per from -> to pair so the same trip is never asked twice).
b. "Who should go": the shop's people by their own colour -- 🟢 free first, then 🟠 on a job, then 🔴 busy / off, grey
   = not set for 3 h. Ask all free people or one person (free FCM push, never a paid call / SMS).
c. Each person answers on their phone: now / 10 / 20 / 30 min / can't. Calls = their own dialer (the app shows tel:).
d. The owner sees the answers and taps "give"; or the switch "give it to the first 'now' by itself".
e. The person's status page: big colour buttons, the current job, directions (the phone's Google Maps), money =
   cash / UPI (the OWNER's own UPI QR with the amount -- ASKODOX never holds money) / paid before -> "done" -> green.

Status colours are SET BY THE PERSON (no GPS tracking): accept a job -> orange; done -> green; no change for 3 h -> grey;
from 23:00 IST -> red, until the person sets a colour again.
"""
from __future__ import annotations

import json
import re
import secrets
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional
from urllib.parse import quote_plus

from app.services import change_money, fair_deal, pay_when
from app.services.pos_store import IST, PosError, tables_once

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS pos_order_numbers (business_id TEXT PRIMARY KEY, n INTEGER NOT NULL DEFAULT 0)",
    "CREATE TABLE IF NOT EXISTS pos_dlv_jobs (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, order_no INTEGER NOT NULL,"
    " from_text TEXT NOT NULL, to_text TEXT NOT NULL, item TEXT NOT NULL DEFAULT '', fee_paise INTEGER NOT NULL DEFAULT 0,"
    " collect_paise INTEGER NOT NULL DEFAULT 0, km REAL, minutes INTEGER, status TEXT NOT NULL DEFAULT 'asking',"
    " assignee_user TEXT NOT NULL DEFAULT '', auto_first INTEGER NOT NULL DEFAULT 0, money_mode TEXT NOT NULL DEFAULT '',"
    " request_id TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '', created_by TEXT NOT NULL,"
    " created_at TEXT NOT NULL, updated_at TEXT NOT NULL, done_at TEXT)",
    "CREATE INDEX IF NOT EXISTS idx_pos_dlv_jobs_biz ON pos_dlv_jobs(business_id, created_at)",
    "CREATE INDEX IF NOT EXISTS idx_pos_dlv_jobs_user ON pos_dlv_jobs(assignee_user, status)",
    "CREATE TABLE IF NOT EXISTS pos_dlv_asks (job_id TEXT NOT NULL, user_id TEXT NOT NULL, answer TEXT NOT NULL DEFAULT"
    " 'waiting', asked_at TEXT NOT NULL, answered_at TEXT, PRIMARY KEY (job_id, user_id))",
    "CREATE INDEX IF NOT EXISTS idx_pos_dlv_asks_user ON pos_dlv_asks(user_id)",
    "CREATE TABLE IF NOT EXISTS pos_work_status (user_id TEXT PRIMARY KEY, colour TEXT NOT NULL, reason TEXT NOT NULL"
    " DEFAULT '', set_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_route_cache (pair TEXT PRIMARY KEY, km REAL, minutes INTEGER, at TEXT NOT NULL)",
]

COLOURS = ("free", "busy", "off")  # 🟢 ఖాళీ / 🟠 పనిలో / 🔴 బిజీ-ఆఫ్ ; "unknown" (grey) is only ever computed
ANSWERS = ("now", "10", "20", "30", "no")
OPEN = ("asking", "given", "picked")
# Customer tracking link + drop code (owner list 2026-11-30, wave 1): added to older databases by _migrate.
MIGRATIONS = [
    ("pos_dlv_jobs", "track_token", "TEXT NOT NULL DEFAULT ''"),
    ("pos_dlv_jobs", "drop_code", "TEXT NOT NULL DEFAULT ''"),
    ("pos_dlv_jobs", "code_shared_at", "TEXT"),
    ("pos_dlv_jobs", "code_tries", "INTEGER NOT NULL DEFAULT 0"),
    ("pos_dlv_jobs", "proof", "TEXT NOT NULL DEFAULT ''"),
    # Owner 2026-12-11: a delivery job made from a buyer's order -> the buyer's order page shows the live tracking.
    ("pos_dlv_jobs", "desk_order_id", "TEXT NOT NULL DEFAULT ''"),
    # Owner 2026-12-27: the map points of the two ends, when somebody marked them (a return is fetched from a home).
    ("pos_dlv_jobs", "from_lat", "REAL"),
    ("pos_dlv_jobs", "from_lng", "REAL"),
    ("pos_dlv_jobs", "to_lat", "REAL"),
    ("pos_dlv_jobs", "to_lng", "REAL"),
]
CODE_TRIES = 5

STEPS = {"given": ("picked", "done", "cancelled"), "picked": ("done", "cancelled"), "asking": ("cancelled",)}
MONEY = ("cash", "upi", "prepaid")
GREY_AFTER = timedelta(hours=3)
NIGHT_HOUR = 23
MAX_PAISE = 10_00_000_00  # ₹10 lakh per job, a sanity cap
ROUTE_DAYS = 30

_NUM = r"((?:\d[\d,]*\d|\d)(?:\.\d+)?)"
_RUPEE = r"(?:రూపాయలు|రూపాయిలు|రూ\.?|rupees?|rs\.?|₹|rupaye|रुपये|रुपए)"


_PLACE_WORD = re.compile(r"(?:రోడ్(?:డు)?|రోడ్డు|వీధి|కాలనీ|నగర్|సెంటర్|స్టాండ్|పేట|బజార్|జంక్షన్|గేట్|road|street|colony|nagar|"
                         r"center|centre|stand|bazaar|junction|gate|रोड|नगर|कॉलोनी|गली)", re.I)
_PERSON_WORD = re.compile(r"అతని|ఆమె|వాడి|కస్టమర్|డబ్బు|ఇప్పటి|రేపటి|వాళ్ళ|వాళ్ల")


def _clean(value: Any, limit: int) -> str:
    return re.sub(r"\s+", " ", str(value or "")).strip()[:limit]


def spot(lat: Any, lng: Any) -> Optional[tuple]:
    """A real map point, or None: half a point, one out of range and 0,0 (an empty box, not a place) are no pin."""
    try:
        a, b = float(lat), float(lng)
    except (TypeError, ValueError):
        return None
    return (a, b) if -90 <= a <= 90 and -180 <= b <= 180 and (a, b) != (0.0, 0.0) else None


# A place the map could not name is written as its numbers ("16.36012, 80.84034, near the temple").
_NUMBERS = re.compile(r"-?\d{1,3}\.\d{3,}\s*,\s*-?\d{1,3}\.\d{3,}|\b\d{1,3}\.\d{4,}")


def hide_point(words: str) -> str:
    """The words of a place without the exact numbers: who may not see a home's point may not read it either."""
    return _NUMBERS.sub("మ్యాప్‌లో చోటు · place on the map", words or "")


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """Delete account: the home a return was to be fetched from leaves the delivery job too; one nobody has fetched yet ends."""
    tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
    if not {"pos_returns", "pos_dlv_jobs"} <= tables:
        return
    pins = ", from_lat = NULL, from_lng = NULL" if "from_lat" in {r[1] for r in conn.execute("PRAGMA table_info(pos_dlv_jobs)")} else ""
    now = datetime.now(timezone.utc).isoformat()
    for job, status, person in conn.execute("SELECT id, status, assignee_user FROM pos_dlv_jobs WHERE id IN (SELECT job_id FROM"
                                            " pos_returns WHERE customer_user = ? AND job_id != '')", (user,)).fetchall():
        waiting = status in ("asking", "given")
        conn.execute(f"UPDATE pos_dlv_jobs SET from_text = '', status = ?, updated_at = ?{pins} WHERE id = ?",
                     ("cancelled" if waiting else status, now, job))
        if status == "given":
            conn.execute("UPDATE pos_work_status SET colour = 'free', reason = 'job_cancelled', set_at = ? WHERE user_id = ?"
                         " AND colour = 'busy'", (now, person))
        if "trip_targets" in tables:
            conn.execute("UPDATE trip_targets SET pickup_lat = NULL, pickup_lng = NULL WHERE trip_key = ?", (f"shop:{job}",))


def _paise(value: Any, field: str) -> int:
    try:
        amount = int(value or 0)
    except (TypeError, ValueError):
        raise PosError(400, field, f"{field} must be a whole number of paise.")
    if amount < 0 or amount > MAX_PAISE:
        raise PosError(400, field, f"{field} is out of range.")
    return amount


def parse_line(text: str) -> Dict[str, Any]:
    """One spoken / typed line -> the job's boxes (Telugu, Hindi, English, mixed). Never guesses a box it cannot read:
    the box stays empty and is listed in ``missing`` (the owner fills it)."""
    line = _clean(text, 400)
    low = line.lower()
    out: Dict[str, Any] = {"from": "", "to": "", "item": "", "fee_paise": 0, "collect_paise": 0, "missing": []}
    end = r"(?=\s|[,.]|$)"
    m = re.search(r"\b(?i:from)\s+(.+?)\s+(?i:to)\s+([A-Z][\w-]*(?:\s[A-Z][\w-]*)?|\S+)", line)
    if m:
        out["from"], out["to"] = m.group(1).strip(" ,"), m.group(2).strip(" ,")
    else:
        m = re.search(r"(\S+)\s*(?:నుంచి|నుండి|నుంచీ|నుండీ|nunchi|nundi|unchi|se|से)\s+(\S+?)\s*"
                      r"(?:కి|కు|కీ|ki|ku|ke|tak|तक|को)" + end, line, re.I)
        if m:
            out["from"], out["to"] = m.group(1).strip(" ,"), m.group(2).strip(" ,")
        else:  # only where to ("గుడివాడ కి పార్సిల్"): from = the shop itself (left empty, the app shows the shop)
            m = re.search(r"(\S+?)\s+(?:కి|కు|కీ|ki|ku|tak|तक|को)" + end, line, re.I)
            if m:
                out["to"] = m.group(1).strip(" ,")
                # "గాంధీ రోడ్ కి": a road / colony / centre is nothing without the name in front of it.
                named = re.search(r"([^\s,.]+)\s+" + re.escape(out["to"]) + "$", line[:m.end(1)])
                if named and _PLACE_WORD.fullmatch(out["to"]):
                    out["to"] = f"{named.group(1)} {out['to']}"
            else:  # "ఉయ్యూరుకి కేక్ పంపు": the ending is written on the place
                m = re.search(r"([^\s,.]{3,}?)(?:కి|కు)(?=\s)", line)
                if m and not _PERSON_WORD.search(m.group(0)):
                    out["to"] = m.group(1)
    # The item: words between the place and the word "delivery" / "parcel".
    place = re.escape(out["to"]) if out["to"] else r"\S+"
    item = re.search(place + r"\s*(?:కి|కు|కీ|ki|ku|tak|तक|को)?(?=\s)\s+(.+?)\s*(?:డెలివరీ|delivery|deliver|పార్సిల్|parcel|डिलीवरी|పంప|తీసుకెళ్|send\b|भेज)",
                     line, re.I)
    if item:
        out["item"] = re.sub(r"^(?:కి|కు|కీ|ki|ku|tak|तक|को)(?:\s+|$)", "", item.group(1).strip(" ,"), flags=re.I)
    for amount in re.finditer(_NUM + r"\s*" + _RUPEE + r"|" + _RUPEE + r"\s*" + _NUM, low, re.I):
        raw = (amount.group(1) or amount.group(2) or "0").replace(",", "")
        try:
            paise = int(round(float(raw) * 100))
        except ValueError:
            continue
        after = re.split(r"[,.;]", low[amount.end():amount.end() + 40])[0]
        before = re.split(r"[,.;]", low[max(0, amount.start() - 40):amount.start()])[-1]
        if re.search(r"కూలి|కిరాయి|charge|fee|kooli|kirayi|bhada|भाड़ा|delivery boy ki|అతనికి|వాడికి", before + after):
            out["fee_paise"] = paise
        else:  # "250 రూపాయలు ఇస్తారు / kattali / collect" = the customer pays it
            out["collect_paise"] = out["collect_paise"] or paise
    if not out["collect_paise"] and not out["fee_paise"]:  # "150 తీసుకో" with no word for rupees
        bare = re.search(_NUM + r"\s*(?:తీసుకో|తీస్కో|వసూలు|కట్టించుకో|collect|lena|लेना|ले लेना)|(?:collect|take)\s+" + _NUM, low, re.I)
        if bare:
            out["collect_paise"] = int(round(float((bare.group(1) or bare.group(2)).replace(",", "")) * 100))
    if not out["to"]:
        out["missing"].append("to")
    return out


def _all_read(out: Dict[str, Any], text: str) -> bool:
    """Every part of the line landed in a box: where, what, and an amount when a number of 2+ digits was said."""
    money = out["fee_paise"] or out["collect_paise"]
    return bool(out["to"] and out["item"] and (money or not re.search(r"\d{2,}", text)))


def read_line(text: str, phrase: Optional[Callable[[str], str]]) -> Dict[str, Any]:
    """What the rules could not read (demo test 2026-12-23), read by the AI through the page form filler. Only words
    and numbers the person said are taken; nothing is made up."""
    from app.services import form_fill

    out = parse_line(text)
    if phrase is None:
        return out
    got = form_fill.fill([
        {"key": "from", "label": "Pick up from (place; empty when not said)", "kind": "text", "options": []},
        {"key": "to", "label": "Deliver to (place or address)", "kind": "text", "options": []},
        {"key": "item", "label": "What is sent (thing and count)", "kind": "text", "options": []},
        {"key": "collect", "label": "Rupees to collect from the customer", "kind": "number", "options": []},
        {"key": "fee", "label": "Rupees paid to the delivery person", "kind": "number", "options": []},
    ], text, phrase=phrase)
    if not got["used_ai"]:
        return out
    said = re.sub(r"\s+", "", text).lower()
    digits = {n.replace(",", "") for n in re.findall(r"\d[\d,]*", text)}
    for key in ("from", "to", "item"):
        value = _clean(got["values"].get(key), 160).strip(" ,.")
        # A name may lose its ending (ఉయ్యూరుకి > ఉయ్యూరు), so each word must begin a said word.
        if value and all(w.lower() in said for w in value.split()):
            out[key] = value
    for key, box in (("collect", "collect_paise"), ("fee", "fee_paise")):
        value = str(got["values"].get(key) or "")
        if value.split(".")[0] in digits:
            out[box] = int(round(float(value) * 100))
    out["missing"] = [] if out["to"] else ["to"]
    return out


class PosDeliveryJobs:
    def __init__(self, store: Any, *, notify: Optional[Callable[..., Any]] = None, maps: Any = None,
                 collect: Any = None, clock: Optional[Callable[[], datetime]] = None, dispatcher: Any = None,
                 trips: Any = None) -> None:
        self.store = store
        # Owner 2026-12-01: ONE dispatcher loop for both engines (dispatch.py) and the live trip (trip_live.py). None =
        # the old behaviour (ask everyone chosen at once, no location agreement checked).
        self.dispatcher = dispatcher
        self.trips = trips
        self.notify = notify or (lambda *a, **k: None)
        self.maps = maps
        self.collect = collect  # PosPaymentAlerts (owner-UPI collect requests)
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        tables_once(store, "pos_delivery_jobs", [*SCHEMA, change_money.SCHEMA], MIGRATIONS)

    def _now(self) -> datetime:
        return self.clock()

    # ------------------------------------------------------------------ order numbers
    @staticmethod
    def next_order_no(conn: sqlite3.Connection, business_id: str) -> int:
        """ONE order, ONE number per shop (#12): the job card, the person, the QR, cash, bill and complaints use it."""
        conn.execute("INSERT OR IGNORE INTO pos_order_numbers (business_id, n) VALUES (?, 0)", (business_id,))
        conn.execute("UPDATE pos_order_numbers SET n = n + 1 WHERE business_id = ?", (business_id,))
        return int(conn.execute("SELECT n FROM pos_order_numbers WHERE business_id = ?", (business_id,)).fetchone()["n"])

    # ------------------------------------------------------------------ status colours
    def status_of(self, conn: sqlite3.Connection, user: str) -> Dict[str, Any]:
        row = conn.execute("SELECT colour, reason, set_at FROM pos_work_status WHERE user_id = ?", (user,)).fetchone()
        now = self._now()
        if row is None:
            return {"colour": "unknown", "set_at": None, "reason": "never_set"}
        set_at = datetime.fromisoformat(row["set_at"])
        colour, reason = row["colour"], row["reason"]
        local = now.astimezone(IST)
        night_start = local.replace(hour=NIGHT_HOUR, minute=0, second=0, microsecond=0)
        if colour != "off" and local >= night_start and set_at.astimezone(IST) < night_start:
            colour, reason = "off", "night"
        elif colour == "free" and now - set_at > GREY_AFTER:
            colour, reason = "unknown", "not_set_3h"
        return {"colour": colour, "set_at": row["set_at"], "reason": reason}

    def _set_status(self, conn: sqlite3.Connection, user: str, colour: str, reason: str) -> None:
        conn.execute("INSERT INTO pos_work_status (user_id, colour, reason, set_at) VALUES (?,?,?,?) ON CONFLICT(user_id)"
                     " DO UPDATE SET colour = excluded.colour, reason = excluded.reason, set_at = excluded.set_at",
                     (user, colour, reason, self._now().isoformat()))

    def set_status(self, user: str, colour: str) -> Dict[str, Any]:
        if colour not in COLOURS:
            raise PosError(400, "colour", "Choose free, busy or off.")
        with self.store._tx() as conn:
            self._set_status(conn, user, colour, "self")
            return self.status_of(conn, user)

    def my_status(self, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            return self.status_of(conn, user)

    # ------------------------------------------------------------------ people
    def _people(self, conn: sqlite3.Connection, business_id: str) -> List[Dict[str, Any]]:
        from app.services.account_identity import account_of

        owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        people: List[Dict[str, Any]] = []
        if owner:
            people.append({"id": owner["owner_user_id"], "role": "owner", "label": "Owner", "phone": ""})
        for r in conn.execute("SELECT role, app_user_id, label, phone_key FROM pos_members WHERE business_id = ?"
                              " AND active = 1 AND role != 'owner'", (business_id,)):
            phone = re.sub(r"\D", "", str(r["phone_key"] or ""))[-10:]
            # An account id is 'app-phone-<number>': staff who never opened the app yet still get the push later.
            pid = r["app_user_id"] or account_of(conn, phone) or (f"app-phone-{phone}" if len(phone) == 10 else "")
            if not pid:
                continue
            people.append({"id": pid, "role": r["role"], "phone": phone,
                           "label": r["label"] or (f"••{phone[-4:]}" if phone else r["role"])})
        # Owner 2026-11-24 (branches): the delivery people of the owner's OTHER branches in the same group are one pool.
        from app.services.pos_branches import sibling_ids

        seen = {p["id"] for p in people}
        for other in sibling_ids(conn, business_id):
            shop = conn.execute("SELECT name FROM pos_businesses WHERE id = ?", (other,)).fetchone()
            for r in conn.execute("SELECT app_user_id, label, phone_key FROM pos_members WHERE business_id = ? AND active = 1"
                                  " AND role = 'delivery'", (other,)):
                phone = re.sub(r"\D", "", str(r["phone_key"] or ""))[-10:]
                pid = r["app_user_id"] or account_of(conn, phone) or (f"app-phone-{phone}" if len(phone) == 10 else "")
                if pid and pid not in seen:
                    seen.add(pid)
                    people.append({"id": pid, "role": "delivery", "phone": phone,
                                   "label": f"{r['label'] or phone[-4:] or 'delivery'} · {shop['name'] if shop else ''}"[:60]})
        return people

    def people(self, business_id: str, user: str) -> Dict[str, Any]:
        """The shop's people, free first: 🟢, then 🟠, then grey, then 🔴 (each with its own phone for a tel: call)."""
        order = {"free": 0, "busy": 1, "unknown": 2, "off": 3}
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "sell")  # who sends a delivery: every colleague's own number is in it (full audit 2026-12-28)
            people = self._people(conn, business_id)
            for p in people:
                p.update(self.status_of(conn, p["id"]))
                p["on_job"] = conn.execute("SELECT COUNT(*) AS n FROM pos_dlv_jobs WHERE business_id = ? AND"
                                           " assignee_user = ? AND status IN ('given','picked')",
                                           (business_id, p["id"])).fetchone()["n"]
        people.sort(key=lambda p: (order.get(p["colour"], 9), p["role"] == "owner"))
        return {"people": people}

    # ------------------------------------------------------------------ route (cached per pair)
    def route(self, from_text: str, to_text: str, near: str = "") -> Dict[str, Any]:
        pair = f"{_clean(from_text, 80).lower()}|{_clean(to_text, 80).lower()}|{_clean(near, 60).lower()}"
        with self.store._connect() as conn:
            row = conn.execute("SELECT km, minutes, at FROM pos_route_cache WHERE pair = ?", (pair,)).fetchone()
        if row and self._now() - datetime.fromisoformat(row["at"]) < timedelta(days=ROUTE_DAYS):
            return {"km": row["km"], "minutes": row["minutes"], "cached": True}
        if self.maps is None or not getattr(self.maps, "enabled", False) or not from_text or not to_text:
            return {"km": None, "minutes": None, "cached": False}
        try:
            suffix = f", {near}" if near else ""
            a, b = self.maps.geocode(from_text + suffix), self.maps.geocode(to_text + suffix)
            if not a or not b or a.get("latitude") is None or b.get("latitude") is None:
                return {"km": None, "minutes": None, "cached": False}
            route = self.maps.compute_route([{"latitude": a["latitude"], "longitude": a["longitude"]},
                                             {"latitude": b["latitude"], "longitude": b["longitude"]}]) or {}
        except Exception:
            return {"km": None, "minutes": None, "cached": False}
        km, minutes = route.get("distance_km"), route.get("duration_minutes")
        if km is not None:
            with self.store._tx() as conn:
                conn.execute("INSERT OR REPLACE INTO pos_route_cache (pair, km, minutes, at) VALUES (?,?,?,?)",
                             (pair, km, minutes, self._now().isoformat()))
        return {"km": km, "minutes": minutes, "cached": False}

    def draft(self, business_id: str, user: str, text: str,
              reader: Optional[Callable[[], Optional[Callable[[str], str]]]] = None) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "sell")
            town = str(self.store._business_row(conn, business_id)["name"] or "")
        out = parse_line(text)
        if reader is not None and not _all_read(out, text):  # the AI only for what the rules cannot read
            out = read_line(text, reader())
        out.update(self.route(out["from"], out["to"]))
        out["town"] = town
        return out

    # ------------------------------------------------------------------ the order this delivery is for
    @staticmethod
    def _order_pin(conn: sqlite3.Connection, order_id: str) -> Optional[tuple]:
        """The map pin on the order (owner 2026-12-16: the rider goes to the pin, not to a typed line). None = no pin."""
        if not order_id:
            return None
        try:
            row = conn.execute("SELECT lat, lng FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
        except sqlite3.OperationalError:
            return None
        return spot(row["lat"], row["lng"]) if row else None

    @staticmethod
    def _shop_pin(conn: sqlite3.Connection, business_id: str) -> Optional[tuple]:
        try:
            row = conn.execute("SELECT data FROM shop_profiles WHERE business_id = ?", (business_id,)).fetchone()
            shop = json.loads(row["data"] or "{}") if row else {}
        except (sqlite3.OperationalError, ValueError):
            return None
        return spot(shop.get("lat"), shop.get("lng")) if isinstance(shop, dict) else None

    def _ends(self, conn: sqlite3.Connection, row: Dict[str, Any]) -> tuple:
        """The REAL points of pickup and drop, never a guess from words: the job's own, the order's, or the shop's where
        that end is the shop itself."""
        name = _clean(self.store._business_row(conn, row["business_id"])["name"], 80).lower()
        shop, order = self._shop_pin(conn, row["business_id"]), row.get("desk_order_id") or ""
        start = spot(row.get("from_lat"), row.get("from_lng")) or (shop if order or row["from_text"].lower() == name else None)
        end = spot(row.get("to_lat"), row.get("to_lng")) or self._order_pin(conn, order) or (
            shop if row["to_text"].lower() == name else None)
        return start, end

    def _order_phone(self, conn: sqlite3.Connection, row: Dict[str, Any]) -> str:
        """The customer's number, only for the person who is bringing it, only until it is delivered."""
        if not row.get("desk_order_id") or row["status"] not in ("given", "picked") or not self._has_desk(conn):
            return ""
        order = conn.execute("SELECT customer_phone FROM pos_desk_orders WHERE id = ?", (row["desk_order_id"],)).fetchone()
        return (order["customer_phone"] if order else "") or ""

    def _pin_route(self, ends: tuple) -> Dict[str, Any]:
        """Road km / minutes between two real points; nothing when either is missing."""
        if not all(ends) or self.maps is None or not getattr(self.maps, "enabled", False):
            return {}
        try:
            got = self.maps.compute_route([{"latitude": lat, "longitude": lng} for lat, lng in ends]) or {}
        except Exception:
            return {}
        return {"km": got.get("distance_km"), "minutes": got.get("duration_minutes")}

    def _to_collect(self, conn: sqlite3.Connection, row: Dict[str, Any]) -> int:
        """The money to take at the door NOW: what is still due on the order's bill (it may have been paid online after the
        person was asked). A job with nothing to collect stays so; one without an order keeps its typed amount."""
        asked = int(row["collect_paise"] or 0)
        if not asked or not row.get("desk_order_id") or row["status"] in ("done", "cancelled") or not self._has_desk(conn):
            return asked
        order = conn.execute("SELECT invoice_id FROM pos_desk_orders WHERE id = ?", (row["desk_order_id"],)).fetchone()
        due = pay_when.due_paise(conn, order["invoice_id"]) if order else None
        return asked if due is None else due

    # ------------------------------------------------------------------ jobs
    def _view(self, conn: sqlite3.Connection, row: Dict[str, Any], viewer: str) -> Dict[str, Any]:
        asks = [{"user": a["user_id"], "answer": a["answer"], "answered_at": a["answered_at"]}
                for a in conn.execute("SELECT user_id, answer, answered_at FROM pos_dlv_asks WHERE job_id = ?"
                                      " ORDER BY answered_at IS NULL, answered_at", (row["id"],))]
        names = {p["id"]: p for p in self._people(conn, row["business_id"])}
        for a in asks:
            a["label"] = names.get(a["user"], {}).get("label", "")
            a["phone"] = names.get(a["user"], {}).get("phone", "")
        shop = self.store._business_row(conn, row["business_id"])
        role = names.get(viewer, {}).get("role", "")
        if self._his_only(conn, row["business_id"], viewer):
            role = "delivery"
        everybody = {a["user"] for a in asks}
        if role in ("", "delivery"):  # a person who was asked sees their own answer, not the colleagues' numbers
            asks = [a for a in asks if a["user"] == viewer]
        said = (lambda words: words) if self._sees_home(row, viewer, role) else \
            hide_point if viewer in everybody or viewer == row["assignee_user"] else (lambda words: "")  # not asked: whose home it is stays unsaid
        if row.get("desk_order_id") and self._order_pin(conn, row["desk_order_id"]) is None and self._has_desk(conn):
            place = conn.execute("SELECT address FROM pos_desk_orders WHERE id = ?", (row["desk_order_id"],)).fetchone()
            row = {**row, "ask_place": place is not None and len(place["address"] or "") < 6}
        request = None
        if row["request_id"] and self.collect is not None:
            got = conn.execute("SELECT * FROM pos_payment_requests WHERE id = ?", (row["request_id"],)).fetchone()
            if got:
                request = self.collect._request_out(got)
        return {
            "id": row["id"], "business_id": row["business_id"], "shop": shop["name"], "order_no": row["order_no"],
            "label": f"#{row['order_no']}", "from": said(row["from_text"]), "to": said(row["to_text"]), "item": row["item"],
            "fee_paise": row["fee_paise"], "collect_paise": self._to_collect(conn, row), "km": row["km"],
            "minutes": row["minutes"], "status": row["status"], "assignee_user": row["assignee_user"] if role not in ("", "delivery") or row["assignee_user"] == viewer else "",
            "assignee_label": names.get(row["assignee_user"], {}).get("label", ""), "auto_first": bool(row["auto_first"]),
            "money_mode": row["money_mode"], "request": request, "asks": asks, "mine": row["assignee_user"] == viewer,
            "created_at": row["created_at"], "done_at": row["done_at"],
            **self._way(conn, row, viewer, role, dict(shop)),
            "desk_order_id": row.get("desk_order_id") or "",
            "customer_phone": self._order_phone(conn, row) if row["assignee_user"] == viewer else "",
            **self._customer_part(row, viewer, shop["name"], everybody, self._may_share(conn, row["business_id"], viewer)),
            "change": self._change(conn, row, viewer, everybody),
        }

    HIS = " AND (j.assignee_user = ? OR EXISTS (SELECT 1 FROM pos_dlv_asks a WHERE a.job_id = j.id AND a.user_id = ?))"

    def _his_only(self, conn: sqlite3.Connection, business_id: str, viewer: str) -> bool:
        """A member of the shop to whom the owner gave neither the orders nor deliveries: he sees the ones he was asked for or given,
        as a delivery person sees them. Any helper read each customer's number, home and pin and his colleagues' numbers here (full
        audit 2026-12-28)."""
        role = self.store.role_of(conn, business_id, viewer)
        return role not in (None, "delivery") and not self.store.works_desk(conn, business_id, viewer, role)

    @staticmethod
    def _sees_home(row: Dict[str, Any], viewer: str, role: str) -> bool:
        return role not in ("", "delivery") or (row["assignee_user"] == viewer and row["status"] in ("given", "picked"))

    def _way(self, conn: sqlite3.Connection, row: Dict[str, Any], viewer: str, role: str, shop: Dict[str, Any]) -> Dict[str, Any]:
        """Owner 2026-12-27: a home's exact point is only for the one who must come there. The person who has the job gets
        the place to go NOW (the shop until picked, then the home) as ``way_url`` + ``way_to`` (whose place that is);
        ``maps_url`` stays the way to the end for apps from before. The shop gets the home; somebody who is only asked, or
        whose work is over, gets no point and no link."""
        def at_shop(words: str) -> bool:
            return words.lower() == _clean(shop["name"], 80).lower()

        def link(pin: Optional[tuple], words: str) -> str:
            if at_shop(words) and shop.get("address"):  # a name alone may be another shop's
                words = f"{words}, {shop['address']}"
            to = f"{pin[0]:.6f},{pin[1]:.6f}" if pin else quote_plus(words)
            return f"https://www.google.com/maps/dir/?api=1&destination={to}"

        start, end = self._ends(conn, row)
        if row["assignee_user"] != viewer:
            return {"maps_url": link(end, row["to_text"]) if role not in ("", "delivery") else ""}
        if row["status"] not in ("given", "picked"):
            return {"maps_url": ""}
        first = row["status"] == "given"
        pin, words = (start, row["from_text"]) if first else (end, row["to_text"])
        out: Dict[str, Any] = {"maps_url": link(end, row["to_text"]), "way_url": link(pin, words), "way_to": "shop" if at_shop(words) else
                               "customer" if row.get("desk_order_id") and not first else "place"}
        point = pin
        if point is None and self.trips is not None:  # where the map found the words: said as "about here"
            try:
                point = self.trips.targets(self.trip_key(row["id"]))["pickup" if first else "drop"]
            except Exception:
                point = None
        if point:
            out["point"] = {"lat": point[0], "lng": point[1], "exact": pin is not None}
        return out

    def _offer(self, conn: sqlite3.Connection, row: Dict[str, Any], user: str) -> Dict[str, Any]:
        """The job as somebody who is asked sees it: never the others' answers, never the way to a home before a yes."""
        view = self._view(conn, row, user)
        view["my_answer"] = next((a["answer"] for a in view["asks"] if a["user"] == user), "waiting")
        view.pop("asks", None)
        if row["assignee_user"] != user:
            view["maps_url"] = ""
            view.pop("way_url", None)
        return view

    def _change(self, conn: sqlite3.Connection, row: Dict[str, Any], viewer: str, carriers: set) -> Optional[Dict[str, Any]]:
        """The note / change of the order: the person who goes and the shop, never the others who were only asked."""
        if not row.get("desk_order_id") or (viewer in carriers and viewer != row["assignee_user"]) or not self._has_desk(conn):
            return None
        order = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (row["desk_order_id"],)).fetchone()
        if order is None or (not row["collect_paise"] and row["status"] != "done"):  # nothing to take at the door
            return None
        return change_money.view(conn, dict(order))

    def _may_share(self, conn: sqlite3.Connection, business_id: str, viewer: str) -> bool:
        role = self.store.role_of(conn, business_id, viewer)
        return role is not None and "sell" in self.store.permissions_of(conn, business_id, viewer, role)

    @staticmethod
    def _customer_part(row: Dict[str, Any], viewer: str, shop: str, carriers: set, may: bool) -> Dict[str, Any]:
        """Tracking link + drop code for the CUSTOMER. The person carrying the parcel never sees the code: they get it
        from the customer at the door, which proves the hand-over (owner list 2026-11-30). ``may``: they send it to the customer; a
        colleague could read it before he was asked, or tell it to the one who goes (full audit 2026-12-28)."""
        token = row.get("track_token") or ""
        carries = not may or viewer == row.get("assignee_user") or viewer in carriers  # they could answer in the customer's name
        out: Dict[str, Any] = {"track_path": f"/t/{token}" if token and not carries else "", "code_needed": bool(row.get("code_shared_at")),
                               "proof": row.get("proof") or ""}
        if token and row.get("drop_code") and not carries:
            out["drop_code"] = row["drop_code"]
            # a fast order may have no address yet: the same link asks the customer for it
            where = "ఈ లింక్‌లో మీ చోటు పెట్టండి · Mark your place here: " if row.get("ask_place") else \
                "మీ ఆర్డర్ ఎక్కడ ఉందో ఇక్కడ చూడండి · Track your order: "
            out["share_text"] = (
                f"{shop} #{row['order_no']}: {where}"
                f"https://askodox.com/t/{token}\nడెలివరీ కోడ్ · Delivery code: {row['drop_code']}\n"
                "సరుకు చేతికి వచ్చాకే ఈ కోడ్ చెప్పండి · Tell this code only after you get the parcel.")
        return out

    @staticmethod
    def _has_desk(conn: sqlite3.Connection) -> bool:
        return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'pos_desk_orders'").fetchone() is not None

    def create(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        from_text, to_text = _clean(data.get("from"), 80), _clean(data.get("to"), 80)
        if not to_text:
            raise PosError(400, "places", "Say where it goes.")
        if not from_text:  # "గుడివాడ కి పార్సిల్" = from the shop itself
            with self.store._connect() as conn:
                from_text = _clean(self.store._business_row(conn, business_id)["name"], 80)
        fee, collect = _paise(data.get("fee_paise"), "fee_paise"), _paise(data.get("collect_paise"), "collect_paise")
        desk_order = _clean(data.get("desk_order_id"), 64)
        start, end = spot(data.get("from_lat"), data.get("from_lng")), spot(data.get("to_lat"), data.get("to_lng"))
        if data.get("km") is None and (desk_order or start or end):  # worked out before the write lock is taken
            with self.store._connect() as conn:
                mine = conn.execute("SELECT 1 FROM pos_desk_orders WHERE id = ? AND business_id = ?",
                                    (desk_order, business_id)).fetchone() if desk_order and self._has_desk(conn) else None
                ends = self._ends(conn, {"business_id": business_id, "from_text": from_text, "to_text": to_text,
                                         "desk_order_id": desk_order if mine else "", "from_lat": start and start[0],
                                         "from_lng": start and start[1], "to_lat": end and end[0], "to_lng": end and end[1]})
            data = {**data, **self._pin_route(ends)}
        ask = data.get("ask") or "free"
        from app.services import said_once

        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "sell")
            was = said_once.seen(conn, business_id, "delivery", "", data.get("client_txn_id"))
            if was is not None:  # the same yes after a lost answer: nobody is asked a second time
                return self._view(conn, dict(conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ?", (was["id"],)).fetchone()), user)
            people = {p["id"]: p for p in self._people(conn, business_id)}
            auto = ask == "auto" and self.dispatcher is not None
            if ask in ("free", "auto"):
                targets = [pid for pid in people if pid != user and self.status_of(conn, pid)["colour"] == "free"]
            elif ask == "none":  # only the tracking link: the shop chooses a person (or an outside app) itself
                targets = []
            elif ask == "all":
                targets = [pid for pid in people if pid != user]
            else:
                targets = [pid for pid in (ask if isinstance(ask, list) else [ask]) if pid in people]
            if data.get("once") and desk_order:  # two taps at once on one order = one delivery
                made = conn.execute("SELECT id FROM pos_dlv_jobs WHERE business_id = ? AND desk_order_id = ? AND status !="
                                    " 'cancelled'", (business_id, desk_order)).fetchone()
                if made:
                    existing = made["id"]
                    return self._view(conn, dict(conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ?", (existing,)).fetchone()), user)
            if not targets and ask != "none":
                raise PosError(409, "nobody", "Nobody is free (green) right now. Choose a person, or ask everyone.")
            jid = f"dlv_{uuid.uuid4().hex[:16]}"
            no = self.next_order_no(conn, business_id)
            now = self._now().isoformat()
            km, minutes = data.get("km"), data.get("minutes")
            conn.execute("INSERT INTO pos_dlv_jobs (id, business_id, order_no, from_text, to_text, item, fee_paise,"
                         " collect_paise, km, minutes, auto_first, note, created_by, created_at, updated_at, track_token,"
                         " drop_code, from_lat, from_lng, to_lat, to_lng) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                         (jid, business_id, no, from_text, to_text, _clean(data.get("item"), 80), fee, collect,
                          float(km) if isinstance(km, (int, float)) else None,
                          int(minutes) if isinstance(minutes, (int, float)) else None,
                          1 if data.get("auto_first") else 0, _clean(data.get("note"), 200), user, now, now,
                          secrets.token_urlsafe(12), f"{secrets.randbelow(10000):04d}", *(start or (None, None)),
                          *(end or (None, None))))
            said_once.keep(conn, business_id, "delivery", "", data.get("client_txn_id"), {"id": jid}, now)
            if data.get("desk_order_id"):
                try:
                    conn.execute("UPDATE pos_dlv_jobs SET desk_order_id = ? WHERE id = ? AND EXISTS (SELECT 1 FROM"
                                 " pos_desk_orders WHERE id = ? AND business_id = ?)",
                                 (_clean(data.get("desk_order_id"), 64), jid, _clean(data.get("desk_order_id"), 64),
                                  business_id))
                except sqlite3.OperationalError:
                    pass
            if not auto:
                for pid in targets:
                    conn.execute("INSERT OR IGNORE INTO pos_dlv_asks (job_id, user_id, asked_at) VALUES (?,?,?)",
                                 (jid, pid, now))
            shop = self.store._business_row(conn, business_id)["name"]
        if auto:  # the AI dispatcher: one person at a time, 20 s each, then three at once
            ratings = self.dispatcher.ratings("shop", targets)
            got = self.dispatcher.start("shop", jid, [{"id": pid, "label": people[pid]["label"], "km": None,
                                                       "rating": ratings.get(pid)} for pid in targets],
                                        {"business_id": business_id})
            self._apply_dispatch(business_id, jid, got)
            return self.job(business_id, user, jid)
        rupees = f" · ₹{fee // 100}" if fee else ""
        for pid in targets:
            self._push(pid, f"#{no} {hide_point(from_text)} → {hide_point(to_text)}{rupees}", f"{shop}: వస్తారా? · Can you go?",
                       "/me/deliveries", f"dlv:{jid}:ask")
        return self.job(business_id, user, jid)

    # ------------------------------------------------------------------ AI dispatcher (owner 2026-12-01)
    def _apply_dispatch(self, business_id: str, job_id: str, got: Dict[str, Any]) -> None:
        """What the loop changed -> asks + pushes (new people), the job given (winner), the owner told (nobody)."""
        if not got:
            return
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ?", (job_id,)).fetchone()
            if row is None or row["status"] == "cancelled":
                return
            now = self._now().isoformat()
            for entry in got.get("new") or []:
                conn.execute("INSERT OR IGNORE INTO pos_dlv_asks (job_id, user_id, asked_at) VALUES (?,?,?)",
                             (job_id, entry["id"], now))
            for person in got.get("expired") or []:
                conn.execute("UPDATE pos_dlv_asks SET answer = 'no', answered_at = ? WHERE job_id = ? AND user_id = ? AND"
                             " answer = 'waiting'", (now, job_id, person))
            shop = self.store._business_row(conn, business_id)
            row = dict(row)
        rupees = f" · ₹{row['fee_paise'] // 100}" if row["fee_paise"] else ""
        for entry in got.get("new") or []:
            self._push(entry["id"], f"#{row['order_no']} {hide_point(row['from_text'])} → {hide_point(row['to_text'])}{rupees}",
                       f"{shop['name']}: 20 సెకన్లలో చెప్పండి · Answer in 20 s", "/", f"dlv:{job_id}:ask")
        won = got.get("won")
        if won and row["status"] == "asking":
            try:
                self.give(business_id, won["id"], job_id, won["id"], by_rule=True)
            except PosError:
                pass
        if got.get("nobody") and row["status"] == "asking":
            for target in dict.fromkeys([row["created_by"], shop["owner_user_id"]]):
                self._push(target, f"#{row['order_no']} ఎవరూ దొరకలేదు · Nobody took it",
                           "ఒకరిని ఎంచుకోండి లేదా అందరినీ అడగండి · Choose a person or ask everyone",
                           f"/pos/{business_id}/deliveries", f"dlv:{job_id}:nobody")

    def tick(self, job_id: str) -> None:
        """Advance this job's offer loop (called on every read and by the periodic job)."""
        if self.dispatcher is None:
            return
        run = self.dispatcher.get("shop", job_id)
        if not run or run["state"] not in ("running", "quoting"):
            return
        got = self.dispatcher.tick("shop", job_id)
        self._apply_dispatch(run["meta"].get("business_id", ""), job_id, got)

    def tick_open(self, business_id: str = "", user: str = "", only: str = "") -> None:
        if self.dispatcher is None:
            return
        with self.store._connect() as conn:
            if business_id:
                rows = conn.execute("SELECT id FROM pos_dlv_jobs WHERE business_id = ? AND status = 'asking'",
                                    (business_id,)).fetchall()
            else:
                rows = conn.execute("SELECT DISTINCT j.id FROM pos_dlv_jobs j JOIN pos_dlv_asks a ON a.job_id = j.id"
                                    " WHERE a.user_id = ? AND j.status = 'asking'", (user,)).fetchall()
        for r in rows:
            if only and r["id"] != only:
                continue
            try:
                self.tick(r["id"])
            except Exception:
                continue

    def trip_key(self, job_id: str) -> str:
        return f"shop:{job_id}"

    def _push(self, user: str, title: str, body: str, route: str, key: str) -> None:
        try:
            self.notify(user, title, body, route, f"{key}:{user}")
        except Exception:
            pass

    def job(self, business_id: str, user: str, job_id: str) -> Dict[str, Any]:
        self.tick(job_id)
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            only = self._his_only(conn, business_id, user)
            row = conn.execute("SELECT j.* FROM pos_dlv_jobs j WHERE j.id = ? AND j.business_id = ?" + (self.HIS if only else ""),
                               (job_id, business_id, *([user, user] if only else []))).fetchone()
            if row is None:
                raise PosError(404, "job", "Job not found.")
            return self._view(conn, dict(row), user)

    def jobs(self, business_id: str, user: str, job_id: str = "") -> Dict[str, Any]:
        """``job_id`` = only that one: a page that waits for ONE delivery asked for all 60 every five seconds (full audit 2026-12-28)."""
        since = (self._now() - timedelta(days=2)).isoformat()
        self.tick_open(business_id=business_id, only=job_id)
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            only = self._his_only(conn, business_id, user)
            rows = conn.execute("SELECT j.* FROM pos_dlv_jobs j WHERE j.business_id = ? AND (j.status IN ('asking','given','picked') OR"
                                " j.created_at >= ?)" + (self.HIS if only else "") + (" AND j.id = ?" if job_id else "")
                                + " ORDER BY j.created_at DESC LIMIT 60",
                                (business_id, since, *([user, user] if only else []), *([job_id] if job_id else []))).fetchall()
            return {"jobs": [self._view(conn, dict(r), user) for r in rows]}

    def give(self, business_id: str, user: str, job_id: str, person: str, *, by_rule: bool = False) -> Dict[str, Any]:
        with self.store._tx() as conn:
            if not by_rule:
                self.store._require(conn, business_id, user, "sell")
            row = conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ? AND business_id = ?", (job_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "job", "Job not found.")
            if row["status"] != "asking":
                raise PosError(409, "taken", "This job is already given.")
            if person not in {p["id"] for p in self._people(conn, business_id)}:
                raise PosError(400, "person", "Choose a person of this shop.")
            if self.trips is not None and not self.trips.agreed(person):
                # Owner 2026-12-01: nobody gets a trip without agreeing to "location shared during trips".
                raise PosError(409, "location_consent", "This person has not agreed to share location during trips yet."
                               " They agree once in the app (ట్రిప్ సమయంలో లొకేషన్ షేర్).")
            conn.execute("UPDATE pos_dlv_jobs SET status = 'given', assignee_user = ?, updated_at = ? WHERE id = ?",
                         (person, self._now().isoformat(), job_id))
            self._set_status(conn, person, "busy", "job")
            if row["desk_order_id"]:  # the order in Live orders shows who is taking it (a name typed there stays)
                label = next((p["label"] for p in self._people(conn, business_id) if p["id"] == person), "")
                conn.execute("UPDATE pos_desk_orders SET assignee = ?, assignee_user = ?, updated_at = ? WHERE id = ? AND"
                             " business_id = ? AND assignee = ''",
                             (label[:40], person, self._now().isoformat(), row["desk_order_id"], business_id))
            others = [a["user_id"] for a in conn.execute("SELECT user_id FROM pos_dlv_asks WHERE job_id = ? AND user_id != ?",
                                                          (job_id, person))]
            no, to_text = row["order_no"], row["to_text"]
        if self.dispatcher is not None:
            self.dispatcher.stop("shop", job_id)
        self._set_trip_targets(business_id, job_id, to_text)
        with self.store._connect() as conn:
            carry = change_money.carry_line(self._change(conn, dict(conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ?", (job_id,)).fetchone()), person, set()))
        self._push(person, f"#{no} మీకే · It's yours", f"→ {hide_point(to_text)}" + (f"\n{carry}" if carry else ""), "/me/deliveries", f"dlv:{job_id}:given")
        for other in others:
            self._push(other, f"#{no} వేరే వాళ్ళకి ఇచ్చారు · Given to someone else", "", "/me/deliveries", f"dlv:{job_id}:closed")
        return self.job(business_id, user if not by_rule else person, job_id)

    # ------------------------------------------------------------------ the person's side
    def _member_job(self, conn: sqlite3.Connection, user: str, job_id: str) -> Dict[str, Any]:
        row = conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ?", (job_id,)).fetchone()
        if row is None:
            raise PosError(404, "job", "Job not found.")
        asked = conn.execute("SELECT 1 FROM pos_dlv_asks WHERE job_id = ? AND user_id = ?", (job_id, user)).fetchone()
        if not asked and row["assignee_user"] != user:
            raise PosError(404, "job", "Job not found.")
        return dict(row)

    def _mine_one(self, user: str, job_id: str) -> Dict[str, Any]:
        """The same answer with one job in it, wherever it stands: the change at the door asks every three seconds."""
        self.tick_open(user=user, only=job_id)
        out: Dict[str, Any] = {"offers": [], "running": [], "change_open": []}
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ?", (job_id,)).fetchone()
            if row is not None and row["assignee_user"] == user and row["status"] in ("given", "picked"):
                out["running"] = [self._view(conn, dict(row), user)]
            elif row is not None and row["assignee_user"] == user and row["status"] == "done" and self._has_desk(conn):
                out["change_open"] = [c for c in change_money.ChangeMoney.open_for(self, conn, user) if c["id"] == job_id]
            elif row is not None and row["status"] == "asking" and conn.execute(
                    "SELECT 1 FROM pos_dlv_asks WHERE job_id = ? AND user_id = ?", (job_id, user)).fetchone():
                out["offers"] = [self._offer(conn, dict(row), user)]
        return out

    def mine(self, user: str, job_id: str = "") -> Dict[str, Any]:
        """Offers waiting for my answer and my own running jobs, from every shop I work for (``job_id`` = only that one)."""
        if job_id:
            return self._mine_one(user, job_id)
        self.tick_open(user=user)
        with self.store._connect() as conn:
            offers = conn.execute("SELECT j.* FROM pos_dlv_jobs j JOIN pos_dlv_asks a ON a.job_id = j.id WHERE"
                                  " a.user_id = ? AND j.status = 'asking' ORDER BY j.created_at DESC LIMIT 20",
                                  (user,)).fetchall()
            running = conn.execute("SELECT * FROM pos_dlv_jobs WHERE assignee_user = ? AND status IN ('given','picked')"
                                   " ORDER BY created_at", (user,)).fetchall()
            today = self._now().astimezone(IST).replace(hour=0, minute=0, second=0, microsecond=0)
            cash: Dict[str, Dict[str, Any]] = {}
            for r in conn.execute("SELECT business_id, desk_order_id, money_mode, collect_paise FROM pos_dlv_jobs WHERE"
                                  " assignee_user = ? AND status = 'done' AND done_at >= ?",
                                  (user, today.astimezone(timezone.utc).isoformat())).fetchall():
                own = int(r["collect_paise"]) if r["money_mode"] == "cash" else 0
                extra = change_money.extra_cash(conn, r["desk_order_id"]) if self._has_desk(conn) else 0
                if own or extra or r["money_mode"] == "cash":
                    line = cash.setdefault(r["business_id"], {"business_id": r["business_id"], "paise": 0, "jobs": 0})
                    line["paise"] += own + extra
                    line["jobs"] += 1
            out = {"offers": [], "running": [self._view(conn, dict(r), user) for r in running],
                   "status": self.status_of(conn, user),
                   "cash_today": list(cash.values()),
                   "change_open": change_money.ChangeMoney.open_for(self, conn, user) if self._has_desk(conn) else []}
            out["offers"] = [self._offer(conn, dict(r), user) for r in offers]
            return out

    def answer(self, user: str, job_id: str, answer: str, reason: str = "") -> Dict[str, Any]:
        if answer not in ANSWERS:
            raise PosError(400, "answer", "Answer now, 10, 20, 30 minutes or can't.")
        run = self.dispatcher.get("shop", job_id) if self.dispatcher is not None else None
        if run and run["state"] in ("running", "quoting"):
            return self._answer_dispatch(user, job_id, answer, reason, run)
        with self.store._tx() as conn:
            row = self._member_job(conn, user, job_id)
            if row["status"] != "asking":
                raise PosError(409, "taken", "This job is already given.")
            if answer != "no" and self.trips is not None and not self.trips.agreed(user):
                # Found 2026-12-17: a "yes" without the one-time agreement was kept but never given, and nobody was told.
                raise PosError(409, "location_consent", "Agree to 'location shared during trips' first.")
            conn.execute("UPDATE pos_dlv_asks SET answer = ?, answered_at = ? WHERE job_id = ? AND user_id = ?",
                         (answer, self._now().isoformat(), job_id, user))
            label = next((p["label"] for p in self._people(conn, row["business_id"]) if p["id"] == user), "")
            owner = self.store._business_row(conn, row["business_id"])["owner_user_id"]
        words = {"now": "వెంటనే · now", "no": "కుదరదు · can't"}.get(answer, f"{answer} ని. · {answer} min")
        self._push(row["created_by"], f"#{row['order_no']} {label} – {words}", "", f"/pos/{row['business_id']}/deliveries",
                   f"dlv:{job_id}:ans:{answer}")
        if owner and owner != row["created_by"]:
            self._push(owner, f"#{row['order_no']} {label} – {words}", "", f"/pos/{row['business_id']}/deliveries",
                       f"dlv:{job_id}:ans:{answer}")
        if answer == "now" and row["auto_first"]:
            try:
                self.give(row["business_id"], user, job_id, user, by_rule=True)
            except PosError:
                pass  # someone else was first
        with self.store._connect() as conn:
            return self._offer(conn, dict(conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ?", (job_id,)).fetchone()), user)

    def _answer_dispatch(self, user: str, job_id: str, answer: str, reason: str, run: Dict[str, Any]) -> Dict[str, Any]:
        """now = accept (first wins); 10 / 20 / 30 = "I can in N min" (the soonest wins when the 20 s window ends);
        can't = a decline with a one-tap reason (old apps send none -> "busy")."""
        from app.services.dispatch import DECLINE_REASONS, DispatchError

        if answer in ("now", "10", "20", "30") and self.trips is not None:
            if not self.trips.agreed(user):
                raise PosError(409, "location_consent", "Agree to 'location shared during trips' first.")
        with self.store._tx() as conn:
            row = self._member_job(conn, user, job_id)
            conn.execute("UPDATE pos_dlv_asks SET answer = ?, answered_at = ? WHERE job_id = ? AND user_id = ?",
                         (answer, self._now().isoformat(), job_id, user))
        try:
            if answer == "now":
                got = self.dispatcher.answer("shop", job_id, user, "accept")
            elif answer == "no":
                got = self.dispatcher.answer("shop", job_id, user, "decline",
                                             reason=reason if reason in DECLINE_REASONS else "busy")
            else:
                got = self.dispatcher.answer("shop", job_id, user, "quote", amount=float(answer))
        except DispatchError as error:
            raise PosError(409, error.code, str(error))
        self._apply_dispatch(row["business_id"], job_id, got)
        with self.store._connect() as conn:
            return self._offer(conn, dict(conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ?", (job_id,)).fetchone()), user)

    def _set_trip_targets(self, business_id: str, job_id: str, to_text: str) -> None:
        """The marked points; a drop nobody marked = the typed place on the map (best effort)."""
        if self.trips is None:
            return
        pickup = drop = None
        with self.store._connect() as conn:
            job = conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ?", (job_id,)).fetchone()
            if job is not None:
                pickup, drop = self._ends(conn, dict(job))
        if drop is None and self.maps is not None and getattr(self.maps, "enabled", False):
            try:
                with self.store._connect() as conn:
                    address = str(self.store._business_row(conn, business_id)["address"] or "")
                near = f", {address}" if address else ""
            except Exception:
                near = ""
            try:
                hit = self.maps.geocode(to_text + near) or {}
                if hit.get("latitude") is not None:
                    drop = (float(hit["latitude"]), float(hit["longitude"]))
            except Exception:
                drop = None
        try:
            self.trips.set_targets(self.trip_key(job_id), pickup, drop)
        except Exception:
            pass

    def on_trip(self, user: str, job_id: str) -> Dict[str, Any]:
        """Is this person on this job's ACTIVE trip right now, and where are they heading (pickup = the shop)."""
        with self.store._connect() as conn:
            row = conn.execute("SELECT status, assignee_user, business_id FROM pos_dlv_jobs WHERE id = ?", (job_id,)).fetchone()
        if row is None:
            return {"on_trip": False, "heading_to": "drop"}
        return {"on_trip": row["assignee_user"] == user and row["status"] in ("given", "picked"),
                "heading_to": "pickup" if row["status"] == "given" else "drop", "business_id": row["business_id"],
                "status": row["status"]}

    def step(self, user: str, job_id: str, step: str, money: str = "", code: str = "",
             no_code: str = "") -> Dict[str, Any]:
        """picked -> done (money cash / upi / prepaid) or cancelled. Done turns the person green again.
        When the shop sent the customer the drop code, "done" needs that code (from the customer at the door), or a
        reason why it could not be had (``no_code``) -- then the owner is told the parcel went without the code."""
        wrong = ask_change = False
        change_order: Dict[str, Any] = {}
        with self.store._tx() as conn:
            row = self._member_job(conn, user, job_id)
            if row["assignee_user"] != user:
                raise PosError(403, "not_yours", "This job is not given to you.")
            if step not in STEPS.get(row["status"], ()):
                raise PosError(409, "step", f"A {row['status']} job cannot go to {step}.")
            fields = {"status": step, "updated_at": self._now().isoformat()}
            if step == "done" and row.get("code_shared_at") and row.get("drop_code"):
                typed = re.sub(r"\D", "", str(code or ""))
                reason = _clean(no_code, 80)
                if typed:
                    if int(row.get("code_tries") or 0) >= CODE_TRIES:
                        raise PosError(429, "drop_code_locked", "Too many wrong codes. Ask the owner, or finish without the code.")
                    if not secrets.compare_digest(typed, row["drop_code"]):
                        conn.execute("UPDATE pos_dlv_jobs SET code_tries = code_tries + 1 WHERE id = ?", (job_id,))
                        wrong = True
                    else:
                        fields["proof"] = "code"
                elif reason:
                    fields["proof"] = "no_code: " + reason
                else:
                    raise PosError(400, "drop_code", "Ask the customer for the 4-digit delivery code.")
        if wrong:
            raise PosError(400, "drop_code_wrong", "That code is not right. Ask the customer again.")
        with self.store._tx() as conn:
            row = self._member_job(conn, user, job_id)
            if step not in STEPS.get(row["status"], ()):
                raise PosError(409, "step", f"A {row['status']} job cannot go to {step}.")
            if step in ("picked", "done") and row.get("desk_order_id") and self._has_desk(conn):
                pay_when.gate(conn, conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (row["desk_order_id"],)).fetchone())
            if step == "done":
                collect = self._to_collect(conn, row)
                if row.get("desk_order_id") and collect != row["collect_paise"]:
                    fields["collect_paise"] = collect
                if collect and row.get("desk_order_id") and money == "prepaid":
                    raise PosError(400, "not_prepaid", "The money is still due. Take cash or UPI, then finish.")
                if collect and money not in MONEY:
                    raise PosError(400, "money", "How was it paid: cash, UPI or paid before?")
                if money == "upi" and row["request_id"]:
                    got = conn.execute("SELECT status FROM pos_payment_requests WHERE id = ?", (row["request_id"],)).fetchone()
                    fields["note"] = (row["note"] + " · UPI: owner check pending").strip(" ·") \
                        if not got or got["status"] != "confirmed" else row["note"]
                fields["money_mode"] = money or "prepaid"
                if collect and money == "cash" and row.get("desk_order_id") and self._has_desk(conn):
                    order = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (row["desk_order_id"],)).fetchone()
                    if order is not None:
                        ask_change = change_money.on_finish(conn, dict(order), collect, self._now().isoformat())
                        change_order = dict(order)
                fields["done_at"] = self._now().isoformat()
                self._set_status(conn, user, "free", "job_done")
            if step == "cancelled":
                self._set_status(conn, user, "free", "job_cancelled")
                if row.get("desk_order_id") and self._has_desk(conn):  # the next person says for themselves
                    conn.execute("UPDATE pos_change SET has = '', from_shop_paise = 0 WHERE order_id = ? AND door = ''", (row["desk_order_id"],))
            sets = ", ".join(f"{k} = ?" for k in fields)
            conn.execute(f"UPDATE pos_dlv_jobs SET {sets} WHERE id = ?", (*fields.values(), job_id))
            owner = self.store._business_row(conn, row["business_id"])["owner_user_id"]
            label = next((p["label"] for p in self._people(conn, row["business_id"]) if p["id"] == user), "")
        if ask_change and change_order.get("customer_user") and not str(change_order["customer_user"]).startswith("weblink-"):
            self._push(change_order["customer_user"], "చిల్లర వచ్చిందా? · Did the change come?",
                       "రాసుకున్న లెక్క ఒకసారి చూడండి · Check what was written", f"/order-desk/track/{change_order['id']}", f"change:{change_order['id']}:finish")
        if step == "done" and str(fields.get("proof", "")).startswith("no_code"):
            for target in dict.fromkeys([row["created_by"], owner]):
                self._push(target, f"#{row['order_no']} కోడ్ లేకుండా ఇచ్చారు · Delivered WITHOUT the code",
                           f"{label}: {fields['proof'][9:]}", f"/pos/{row['business_id']}/deliveries", f"dlv:{job_id}:nocode")
        if step in ("done", "cancelled") and self.trips is not None:
            self.trips.end(self.trip_key(job_id))
        if step == "done":
            money_words = {"cash": f"₹{collect // 100} క్యాష్ {label} దగ్గర",
                           "upi": "UPI – మీ ఫోన్‌లో చూడండి", "prepaid": "ముందే కట్టారు"}.get(fields.get("money_mode", ""), "")
            for target in dict.fromkeys([row["created_by"], owner]):
                self._push(target, f"#{row['order_no']} అయింది · Delivered", money_words,
                           f"/pos/{row['business_id']}/deliveries", f"dlv:{job_id}:done")
        with self.store._connect() as conn:
            view = self._view(conn, dict(conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ?", (job_id,)).fetchone()), user)
        return view

    def ask_again(self, business_id: str, user: str, job_id: str, ask: Any) -> Dict[str, Any]:
        """The same delivery (same link, same code) asks people again: nobody was there, all said no, or one was chosen."""
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "sell")
            row = conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ? AND business_id = ?", (job_id, business_id)).fetchone()
            if row is None or row["status"] != "asking":
                raise PosError(409, "taken", "This job is already given.")
            people = {p["id"]: p for p in self._people(conn, business_id)}
            auto = ask == "auto" and self.dispatcher is not None
            targets = [p for p in people if p != user and self.status_of(conn, p)["colour"] == "free"] if ask == "auto" \
                else [p for p in (ask if isinstance(ask, list) else []) if p in people]
            if not targets:
                raise PosError(409, "nobody", "Nobody is free (green) right now. Choose a person, or ask everyone.")
            now = self._now().isoformat()
            if not auto:
                for pid in targets:
                    conn.execute("DELETE FROM pos_dlv_asks WHERE job_id = ? AND user_id = ?", (job_id, pid))
                    conn.execute("INSERT INTO pos_dlv_asks (job_id, user_id, asked_at) VALUES (?,?,?)", (job_id, pid, now))
            else:
                conn.execute("DELETE FROM pos_dlv_asks WHERE job_id = ?", (job_id,))
            shop = self.store._business_row(conn, business_id)["name"]
        if auto:
            ratings = self.dispatcher.ratings("shop", targets)
            got = self.dispatcher.start("shop", job_id, [{"id": p, "label": people[p]["label"], "km": None,
                                                          "rating": ratings.get(p)} for p in targets], {"business_id": business_id})
            self._apply_dispatch(business_id, job_id, got)
        else:
            if self.dispatcher is not None:
                self.dispatcher.stop("shop", job_id)  # a chosen person: the one-by-one round is over
            for pid in targets:
                self._push(pid, f"#{row['order_no']} {hide_point(row['from_text'])} → {hide_point(row['to_text'])}", f"{shop}: వస్తారా? · Can you go?",
                           "/me/deliveries", f"dlv:{job_id}:ask:{now[:16]}")
        return self.job(business_id, user, job_id)

    def of_order(self, business_id: str, user: str, order_id: str) -> Optional[Dict[str, Any]]:
        """The delivery already made for this order (a fast order sent again never makes a second one)."""
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_dlv_jobs WHERE business_id = ? AND desk_order_id = ? AND status !="
                               " 'cancelled' ORDER BY created_at DESC LIMIT 1", (business_id, order_id)).fetchone()
            return self._view(conn, dict(row), user) if row else None

    def live(self, business_id: str, user: str) -> Dict[str, Any]:
        """The shop's deliveries going on now, for the counter page (owner 2026-12-17: the cashier sends it and the card
        says the rest): who is asked, who goes, where they are, done. Read every few seconds while one is open, so it makes
        no paid map call: the minutes are "about", from the person's own point (only during their trip, as agreed)."""
        self.tick_open(business_id=business_id)
        now = self._now()
        with self.store._connect() as conn:
            role = self.store._require(conn, business_id, user, "view")
            if not self._has_desk(conn):
                return {"deliveries": []}
            only = self._his_only(conn, business_id, user)
            role = "delivery" if only else role
            rows = [dict(r) for r in conn.execute(
                "SELECT j.*, o.notes AS o_notes, o.stage AS o_stage, o.assignee AS o_assignee, o.address AS o_address,"
                " o.customer_phone AS o_phone, o.lat AS o_lat, o.lng AS o_lng, o.bill_paise AS o_bill FROM pos_dlv_jobs j"
                " JOIN pos_desk_orders o ON o.id = j.desk_order_id WHERE j.business_id = ? AND ((j.status IN ('asking',"
                " 'given', 'picked') AND j.created_at >= ?) OR (j.status = 'done' AND j.done_at >= ?))" + (self.HIS if only else "") +
                " ORDER BY j.created_at DESC LIMIT 12",
                (business_id, (now - timedelta(hours=12)).isoformat(), (now - timedelta(minutes=2)).isoformat(),
                 *([user, user] if only else [])))]
            people = {p["id"]: p for p in self._people(conn, business_id)}
            shop_pin = self._shop_pin(conn, business_id)
            may = self._may_share(conn, business_id, user)
            asks: Dict[str, List[str]] = {r["id"]: [a["user_id"] for a in conn.execute(
                "SELECT user_id FROM pos_dlv_asks WHERE job_id = ? AND answer != 'no' ORDER BY asked_at", (r["id"],))] for r in rows}
        out = []
        for r in rows:
            if r["status"] != "done" and r["o_stage"] in ("delivered", "done", "cancelled", "rejected"):
                continue  # closed from Live orders
            rider = people.get(r["assignee_user"], {})
            state = {"asking": "asking" if asks[r["id"]] else "nobody"}.get(r["status"], r["status"])
            name = rider.get("label", "")
            if r["status"] == "asking" and r["o_stage"] == "out_for_delivery":
                state, name = "picked", r["o_assignee"] or ""  # gone with an outside app
            token = re.match(r"Token (\d+)\.", str(r["o_notes"] or ""))
            run = self.dispatcher.get("shop", r["id"]) if self.dispatcher is not None and state == "asking" else None
            until = [a["until"] for a in (run or {}).get("asked", []) if a["state"] == "waiting"] if (run or {}).get("state") == "running" else []
            left = round((datetime.fromisoformat(min(until)) - now).total_seconds()) if until else 0
            view = self._customer_part({**r, "ask_place": spot(r["o_lat"], r["o_lng"]) is None and len(r["o_address"] or "") < 6}, user,
                                       self._shop_name(business_id), set(asks[r["id"]]), may)
            out.append({
                "order_id": r["desk_order_id"], "job_id": r["id"], "token": int(token.group(1)) if token else 0,
                "order_no": r["order_no"], "item": r["item"], "total_paise": r["o_bill"] or 0,
                "collect_paise": r["collect_paise"], "money_mode": r["money_mode"], "state": state, "rider": name,
                "rider_phone": rider.get("phone", "") if state in ("given", "picked") else "",
                "asking": [people[p]["label"] for p in asks[r["id"]] if p in people] if state == "asking" else [],
                "seconds_left": max(0, left), "place": r["o_address"] or "", "customer_phone": r["o_phone"] or "",
                "created_at": r["created_at"], "done_at": r["done_at"] or "",
                "share_text": view.get("share_text", ""),
                **self._where(r, state, spot(r["to_lat"], r["to_lng"]) or spot(r["o_lat"], r["o_lng"]))})
            if not self._sees_home(r, user, role):
                out[-1]["place"] = hide_point(out[-1]["place"]) if user in asks[r["id"]] or user == r["assignee_user"] else ""
                for key in ("drop", "drop_guess", "customer_phone"):  # another person's customer
                    out[-1].pop(key, None)
        return {"deliveries": out, "shop_pin": {"lat": shop_pin[0], "lng": shop_pin[1]} if shop_pin else None}

    def _shop_name(self, business_id: str) -> str:
        with self.store._connect() as conn:
            return str(self.store._business_row(conn, business_id)["name"] or "")

    def _where(self, row: Dict[str, Any], state: str, pin: Optional[tuple], *, for_customer: bool = False) -> Dict[str, Any]:
        """Shop, place and the person's newest point + about how many minutes; {} when nothing is known. ``drop_guess`` =
        the drop is only where the map found the words; the customer is never shown such a guess of their own home."""
        if self.trips is None or state not in ("given", "picked") or not row["assignee_user"]:
            return {}
        from app.services.trip_live import FALLBACK_KMPH, metres

        key = self.trip_key(row["id"])
        try:
            target, here = self.trips.targets(key), self.trips.latest(key)
        except Exception:
            return {}
        if here and self._now() - datetime.fromisoformat(here["at"]) > timedelta(minutes=5):
            here = None  # their app is closed: an old point is not where they are
        shop, drop = target.get("pickup"), pin or (None if for_customer else target.get("drop"))
        goal = shop if state == "given" else drop
        out: Dict[str, Any] = {k: {"lat": p[0], "lng": p[1]} for k, p in (("shop", shop), ("drop", drop)) if p}
        if drop and not pin:
            out["drop_guess"] = True
        if here:
            out["rider_at"] = {"lat": here["lat"], "lng": here["lng"]}
            if for_customer:
                out["seen_at"] = here["at"]  # an older point is shown as an older one
            if goal:
                km = metres((here["lat"], here["lng"]), goal) / 1000 * 1.3  # roads are ~1.3x the line
                out["minutes"] = max(1, round(km / FALLBACK_KMPH * 60))
        return out

    def for_customer(self, order: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        """The map of the order's OWN customer (the caller has checked whose order it is) while somebody has it or is on
        the way: shop, their marked place, the person's point of the last 5 minutes. No paid map call. None = no map."""
        if order.get("kind") != "delivery" or order.get("stage") in ("delivered", "done", "cancelled", "rejected"):
            return None
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_dlv_jobs WHERE desk_order_id = ? AND business_id = ? AND status IN ('given',"
                               " 'picked') ORDER BY created_at DESC LIMIT 1", (order["id"], order["business_id"])).fetchone()
            others = conn.execute("SELECT 1 FROM pos_dlv_jobs WHERE assignee_user = ? AND assignee_user != '' AND status = 'picked' AND id != ? LIMIT 1",
                                  (row["assignee_user"] if row else "", row["id"] if row else "")).fetchone()
        if row is None:
            return None
        where = self._where(dict(row), row["status"], spot(order.get("lat"), order.get("lng")), for_customer=True)
        if row["status"] == "given":
            where.pop("minutes", None)  # to the shop, not to the customer
        elif others and where:  # he may go to another home first: no minutes that would only be wrong
            where.pop("minutes", None)
            where["more_stops"] = True
        return {"state": row["status"], **where} if where else None

    def token_of(self, job_id: str) -> str:
        """The tracking token, for the server's own steps (a person who carries the parcel is never shown it)."""
        with self.store._connect() as conn:
            return conn.execute("SELECT track_token FROM pos_dlv_jobs WHERE id = ?", (job_id,)).fetchone()["track_token"]

    def order_of(self, token: str) -> str:
        """The order behind a live tracking link ('' = none): its customer may mark the place."""
        if not re.fullmatch(r"[A-Za-z0-9_-]{12,40}", str(token or "")):
            return ""
        with self.store._connect() as conn:
            row = conn.execute("SELECT desk_order_id, status, created_at FROM pos_dlv_jobs WHERE track_token = ?", (token,)).fetchone()
        if row is None or row["status"] in ("done", "cancelled") \
                or row["created_at"] < (self._now() - timedelta(days=3)).isoformat():
            return ""
        return row["desk_order_id"] or ""

    def place_came(self, token: str, order: Dict[str, Any], *, by_shop: bool = False) -> None:
        """The customer marked the place (or the cashier said it, ``by_shop``): km, the trip's target and the people who are asked / going follow it."""
        with self.store._connect() as conn:
            row = dict(conn.execute("SELECT * FROM pos_dlv_jobs WHERE track_token = ?", (token,)).fetchone())
            ends = self._ends(conn, {**row, "to_lat": None, "to_lng": None})  # the order holds the place from now on
            asked = [a["user_id"] for a in conn.execute("SELECT user_id FROM pos_dlv_asks WHERE job_id = ? AND answer != 'no'",
                                                        (row["id"],))]
        way = self._pin_route(ends)
        to_text = _clean(order.get("address"), 80) or row["to_text"]
        with self.store._tx() as conn:  # the km of the old place are wrong for the new one
            conn.execute("UPDATE pos_dlv_jobs SET to_text = ?, km = ?, minutes = ?, to_lat = NULL, to_lng = NULL,"
                         " updated_at = ? WHERE id = ?", (to_text, way.get("km"), way.get("minutes"), self._now().isoformat(), row["id"]))
        if row["assignee_user"]:
            self._set_trip_targets(row["business_id"], row["id"], to_text)
        km = f"{way['km']} km" if way.get("km") else ""
        for person in dict.fromkeys([row["assignee_user"]] if row["assignee_user"] else asked):
            self._push(person, f"#{row['order_no']} చోటు వచ్చింది · The place is marked", km or hide_point(to_text), "/me/deliveries",
                       f"dlv:{row['id']}:place")
        if by_shop:
            return
        self._push(row["created_by"], f"#{row['order_no']} కస్టమర్ చోటు పెట్టారు · The customer marked the place", km or hide_point(to_text),
                   f"/desk/{row['business_id']}", f"dlv:{row['id']}:place")

    def mark_shared(self, business_id: str, user: str, job_id: str) -> Dict[str, Any]:
        """The shop sent the tracking text (with the code) to the customer: from now on "done" needs the code."""
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "sell")
            row = conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ? AND business_id = ?", (job_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "job", "Job not found.")
            if not row["code_shared_at"]:
                conn.execute("UPDATE pos_dlv_jobs SET code_shared_at = ? WHERE id = ?", (self._now().isoformat(), job_id))
        return self.job(business_id, user, job_id)

    def _on_the_way(self, row: Dict[str, Any], order: Optional[Dict[str, Any]]) -> Optional[Dict[str, Any]]:
        """The map of the public page: where the person is and the shop. Never the customer's own place: a link can be
        forwarded. Only while the parcel is on the way: before that they may be anywhere."""
        where = self._where(row, "picked", spot(order.get("lat"), order.get("lng")) if order else None, for_customer=True)
        if not where.get("rider_at"):
            return None
        return {"at": where["rider_at"], "shop": where.get("shop"), "minutes": where.get("minutes")}

    def public(self, token: str) -> Optional[Dict[str, Any]]:
        """What the customer's tracking page shows: no phone numbers, no code, no money of the person."""
        if not re.fullmatch(r"[A-Za-z0-9_-]{12,40}", str(token or "")):
            return None
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_dlv_jobs WHERE track_token = ?", (token,)).fetchone()
            if row is None:
                return None
            row = dict(row)
            if row["created_at"] < (self._now() - timedelta(days=3)).isoformat():
                return None  # old links stop showing anything
            shop = self.store._business_row(conn, row["business_id"])["name"]
            names = {p["id"]: p for p in self._people(conn, row["business_id"])}
            order = change = fair = None
            if row.get("desk_order_id") and self._has_desk(conn):
                order = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (row["desk_order_id"],)).fetchone()
                if order is not None and dict(order).get("invoice_id"):
                    fair = fair_deal.peek(self.store, conn, dict(order))
                if order is not None and row["collect_paise"]:
                    change = change_money.view(conn, dict(order))
                    row["collect_paise"] = self._to_collect(conn, row)
        extra: Dict[str, Any] = {}
        if order is not None:
            order = dict(order)
            # Sent with an outside app / courier or moved by the shop: the page follows the order, not only the person.
            status = {"out_for_delivery": "picked", "delivered": "done", "done": "done", "cancelled": "cancelled",
                      "rejected": "cancelled"}.get(order["stage"], "")
            rank = ("asking", "given", "picked", "done", "cancelled")
            if status and rank.index(status) > rank.index(row["status"]):
                row["status"] = status
            extra = {"ask_place": spot(order["lat"], order["lng"]) is None and len(order["address"] or "") < 6
                     and row["status"] not in ("done", "cancelled"),
                     "change": change, "fair": fair,
                     "ready_by": (order.get("ready_by") or "") if order["stage"] in ("accepted", "preparing") else ""}
            if extra["ask_place"]:
                row["to_text"] = ""  # no place is known yet
        person = str(names.get(row["assignee_user"], {}).get("label", "")).split(" ")[0]
        if sum(c.isdigit() for c in row["to_text"]) >= 10:  # never a phone number on a public page
            row["to_text"] = ""
        live = self._on_the_way(row, order) if row["status"] == "picked" else None
        return {**extra, **({"map": live} if live else {}), "shop": shop, "order_no": row["order_no"], "item": row["item"], "to": row["to_text"],
                "status": row["status"], "person": person, "minutes": row["minutes"],
                "collect_paise": row["collect_paise"], "done_at": row["done_at"], "created_at": row["created_at"]}

    def collect_upi(self, user: str, job_id: str) -> Dict[str, Any]:
        """The person taps "UPI / QR": the OWNER's own UPI QR with the bill amount and the order number in the note.
        A notice of that money on the owner's phone tells BOTH (pos_payment_alerts)."""
        if self.collect is None:
            raise PosError(503, "collect", "UPI collect is not available.")
        with self.store._connect() as conn:
            row = self._member_job(conn, user, job_id)
            row = {**row, "collect_paise": self._to_collect(conn, row)}
        if row["assignee_user"] != user or not row["collect_paise"]:
            raise PosError(409, "collect", "Nothing to collect on this job.")
        if row["request_id"]:
            with self.store._connect() as conn:
                got = conn.execute("SELECT * FROM pos_payment_requests WHERE id = ?", (row["request_id"],)).fetchone()
            if got is not None and got["status"] in ("pending", "matched", "confirmed") \
                    and row["collect_paise"] <= got["amount_paise"] < row["collect_paise"] + 100:
                return self.collect._request_out(got)
        request = self.collect.create_request(row["business_id"], user, {
            "amount_paise": row["collect_paise"], "label": f"#{row['order_no']} {row['item']}".strip()[:60],
            # the shop's yes then closes THIS order's bill (owner 2026-12-22); a job with no order has nothing to close
            "ref_key": f"{pay_when.REF}{row['desk_order_id']}" if row.get("desk_order_id") else ""}, any_member=True)
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_dlv_jobs SET request_id = ?, updated_at = ? WHERE id = ?",
                         (request["id"], self._now().isoformat(), job_id))
        return request

    def day(self, business_id: str, user: str, day: str = "") -> Dict[str, Any]:
        """Day report per person: jobs done, cash each one is holding, UPI, paid before -- by order number. Who may not see the
        shop's bills sees his own line only."""
        with self.store._connect() as conn:
            role = self.store._require(conn, business_id, user, "view")
            everybody = self.store.may_see(conn, business_id, user, role, "bills")
            start = self._now().astimezone(IST).replace(hour=0, minute=0, second=0, microsecond=0)
            if day:
                try:
                    start = datetime.fromisoformat(day[:10]).replace(tzinfo=IST)
                except ValueError:
                    raise PosError(400, "day", "Day must be YYYY-MM-DD.")
            end = start + timedelta(days=1)
            rows = conn.execute("SELECT * FROM pos_dlv_jobs WHERE business_id = ? AND status = 'done' AND done_at >= ?"
                                " AND done_at < ? ORDER BY done_at", (business_id, start.astimezone(timezone.utc).isoformat(),
                                                                      end.astimezone(timezone.utc).isoformat())).fetchall()
            names = {p["id"]: p["label"] for p in self._people(conn, business_id)}
            # change from the shop, or change that could not be given: the person still has it
            extra = {r["id"]: change_money.extra_cash(conn, r["desk_order_id"]) for r in rows} if self._has_desk(conn) else {}
        per: Dict[str, Dict[str, Any]] = {}
        for r in rows:
            if not everybody and r["assignee_user"] != user:
                continue
            p = per.setdefault(r["assignee_user"], {"user": r["assignee_user"], "label": names.get(r["assignee_user"], ""),
                                                    "jobs": 0, "cash_paise": 0, "upi_paise": 0, "prepaid": 0,
                                                    "fee_paise": 0, "orders": []})
            p["jobs"] += 1
            p["fee_paise"] += r["fee_paise"]
            p["orders"].append(f"#{r['order_no']}")
            p["cash_paise"] += extra.get(r["id"], 0)
            if r["money_mode"] == "cash":
                p["cash_paise"] += r["collect_paise"]
            elif r["money_mode"] == "upi":
                p["upi_paise"] += r["collect_paise"]
            else:
                p["prepaid"] += 1
        return {"day": start.date().isoformat(), "people": list(per.values())}
