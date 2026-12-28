"""Service orders from the app (owner 2026-12-11, marketplace wave 2): pickup -> work -> drop for EVERY shop that takes
things in to work on -- laundry, ironing, tailoring / alteration, printing / xerox, phone / TV / AC / appliance repair,
vehicle service (and any other job-card shop). ONE flow on the existing job card (``pos_work.PosJobs``, table
``pos_jobs``), no per-category code:

1. The customer ASKS from the app: what (item), a photo / short note, a file for printing, pickup or "I'll bring it",
   and for tailoring their saved measurements (a copy goes with the job).            -> status ``asked``
2. The shop QUOTES: "ఇంత అవుతుంది, చేయనా? అవును / సరిచెయ్యి / కాదు" (+ pickup time, ready date, warranty days). -> ``quoted``
3. The customer answers (owner 2026-12-20: no ఆపు): API ``yes`` -> ``pickup`` (the shop collects, or the customer
   brings it); ``no`` -> ``declined``; ``stop`` -> nothing changes (they decide later).
4. The shop moves it on the job card (received -> working -> ready -> drop -> delivered) with BEFORE / AFTER photos as
   proof. Laundry / ironing: one AI look counts the clothes in the before photo; the shop says yes / no to the count
   (or types it) -- the model never decides alone.
5. Delivered with warranty days -> a reminder in the customer's own due reminders before the warranty ends.

ASKODOX never holds the money: the quote is the shop's price, paid to the shop (job card advance / balance are records).
Photos and printing files are kept for 90 days after the job closes, then deleted (``prune``).
"""
from __future__ import annotations

import base64
import io
import json
import re
import sqlite3
import uuid
from datetime import date, datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services.account_identity import phone_key
from app.services.pos_store import IST, PosError
from app.services.shop_directory import pin

KINDS: Dict[str, Tuple[str, str]] = {
    "laundry": ("Laundry / wash", "లాండ్రీ / ఉతుకు"),
    "ironing": ("Ironing", "ఇస్త్రీ"),
    "tailoring": ("Stitching / alteration", "కుట్టు / ఆల్టరేషన్"),
    "printing": ("Printing / xerox", "ప్రింట్ / జిరాక్స్"),
    "repair_phone": ("Phone repair", "ఫోన్ రిపేర్"),
    "repair_tv": ("TV repair", "టీవీ రిపేర్"),
    "repair_ac": ("AC repair / service", "ఏసీ రిపేర్ / సర్వీస్"),
    "repair_appliance": ("Appliance repair", "ఇంటి మెషీన్ల రిపేర్"),
    "vehicle_service": ("Bike / car service", "బైక్ / కారు సర్వీస్"),
    "other_service": ("Other work", "ఇతర పని"),
}
COUNT_KINDS = ("laundry", "ironing")
WHEN = ("now", "morning", "afternoon", "evening", "tomorrow_morning", "tomorrow_evening", "")
STAGES = ("ask", "file", "before", "after")
MAX_PHOTOS_PER_JOB = 12
MAX_OPEN_ASKS = 5
PHOTO_RAW_MAX = 6 * 1024 * 1024
FILE_MAX = 8 * 1024 * 1024
KEEP_DAYS = 90
MAX_WARRANTY_DAYS = 730

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS pos_service_photos (id TEXT PRIMARY KEY, owner_kind TEXT NOT NULL, owner_id TEXT NOT NULL,"
    " business_id TEXT NOT NULL, stage TEXT NOT NULL, mime TEXT NOT NULL, name TEXT NOT NULL DEFAULT '',"
    " data BLOB NOT NULL, by_user TEXT NOT NULL, created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_pos_service_photos_owner ON pos_service_photos(owner_kind, owner_id)",
    "CREATE TABLE IF NOT EXISTS me_measurements (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, label TEXT NOT NULL,"
    " unit TEXT NOT NULL DEFAULT 'in', vals TEXT NOT NULL, note TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_me_measurements_user ON me_measurements(user_id)",
]
# Old-item exchange asks (``shop_extras``) keep their photos here too; the table is made by whichever engine starts first.
EXCHANGE_SCHEMA = (
    "CREATE TABLE IF NOT EXISTS pos_exchange_requests (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, user_id TEXT NOT"
    " NULL, model TEXT NOT NULL, answers TEXT NOT NULL, low_paise INTEGER NOT NULL DEFAULT 0, high_paise INTEGER NOT"
    " NULL DEFAULT 0, look_note TEXT NOT NULL DEFAULT '', offer_paise INTEGER NOT NULL DEFAULT 0, offer_note TEXT NOT"
    " NULL DEFAULT '', offer_until TEXT NOT NULL DEFAULT '', status TEXT NOT NULL, client_txn_id TEXT NOT NULL DEFAULT"
    " '', created_at TEXT NOT NULL, updated_at TEXT NOT NULL)")
SCHEMA.append(EXCHANGE_SCHEMA)
MAX_MEASURE_SETS = 20
MAX_MEASURES = 30

COUNT_PROMPT = (
    "This photo shows clothes handed to a laundry / ironing shop. Count the separate garments you can clearly see "
    "(a pair of socks = 1). If you cannot count them reliably, say null. Answer ONLY JSON: "
    '{"count": <whole number or null>, "seen_en": "<one short line>", "seen_te": "<the same line in simple Telugu>"}')


def _id(prefix: str) -> str:
    return f"{prefix}_{uuid.uuid4().hex[:20]}"


def _clean(value: Any, limit: int) -> str:
    return re.sub(r"\s+", " ", str(value or "")).strip()[:limit]


def _rupees(paise: int) -> str:
    return f"₹{paise // 100}" if paise % 100 == 0 else f"₹{paise / 100:.2f}"


def _mime(data: bytes) -> str:
    if data[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    if data[:5] == b"%PDF-":
        return "application/pdf"
    return ""


def _bytes(value: Any) -> bytes:
    if isinstance(value, (bytes, bytearray)):
        return bytes(value)
    text = str(value or "")
    if text.startswith("data:") and "," in text:
        text = text.split(",", 1)[1]
    try:
        return base64.b64decode(text, validate=False)
    except Exception:
        return b""


def photo_bytes(value: Any) -> Tuple[bytes, str]:
    """A picture from the app -> (jpeg <= ~300 KB, mime); refused when it is not a picture."""
    data = _bytes(value)
    mime = _mime(data)
    if not data or len(data) > PHOTO_RAW_MAX or not mime.startswith("image/"):
        raise PosError(400, "photo", "Send a photo (JPEG / PNG / WebP, up to 6 MB).")
    try:
        from PIL import Image, ImageOps

        img = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
        img.thumbnail((1280, 1280))
        out = io.BytesIO()
        img.save(out, "JPEG", quality=72, optimize=True)
        return out.getvalue(), "image/jpeg"
    except Exception:
        raise PosError(400, "photo", "Send a photo (JPEG / PNG / WebP, up to 6 MB).")


def file_bytes(value: Any) -> Tuple[bytes, str]:
    """A file to print: PDF or a picture, up to 8 MB (kept as sent)."""
    data = _bytes(value)
    mime = _mime(data)
    if not data or len(data) > FILE_MAX or not mime:
        raise PosError(400, "file", "Send a PDF or a photo to print (up to 8 MB).")
    return data, mime


def count_from_photo(image_service: Any, photo: Tuple[bytes, str]) -> Dict[str, Any]:
    """ONE look: how many clothes are in the photo (None when unsure / no key). Never raises."""
    out: Dict[str, Any] = {"count": None, "seen_te": "", "seen_en": ""}
    if image_service is None:
        return out
    raw: Any = None
    try:
        if getattr(image_service, "anthropic_api_key", "") and hasattr(image_service, "_analyze_claude_many"):
            raw = image_service._analyze_claude_many(COUNT_PROMPT, [photo])
        elif hasattr(image_service, "analyze_with_prompt"):
            raw, _ = image_service.analyze_with_prompt([photo], COUNT_PROMPT, fast=True)
    except Exception:
        raw = None
    if not isinstance(raw, dict):
        return out
    try:
        n = int(raw.get("count"))
        out["count"] = n if 0 < n <= 500 else None
    except (TypeError, ValueError):
        pass
    for key in ("seen_te", "seen_en"):
        text = _clean(raw.get(key), 140)
        out[key] = "" if re.search(r"https?://|www\.|\d{6,}", text) else text
    return out


def _warranty_note(days: int) -> str:
    if days <= 0:
        return ""
    if days % 365 == 0:
        return f"{days // 365} సంవత్సరం వారంటీ"
    if days % 30 == 0:
        return f"{days // 30} నెలల వారంటీ"
    return f"{days} రోజుల వారంటీ"


def after_status(store: Any, row: sqlite3.Row, shop: str, status: str, notify: Callable[..., Any],
                 clock: Callable[[], datetime]) -> None:
    """Hooks of the job card for app service orders: drop -> the customer hears it is coming; delivered with warranty
    days -> a reminder in the customer's own due reminders. Never raises (the move already happened)."""
    try:
        user = row["customer_user"]
        if not user:
            return
        if status == "drop":
            notify(user, f"{shop}: వస్తోంది / On the way",
                   f"మీ {row['item']} (టోకెన్ {row['token']}) తీసుకొస్తున్నాం.", "/me/service-orders",
                   f"job-drop:{row['id']}")
        elif status == "delivered" and int(row["warranty_days"] or 0) > 0:
            from app.services.due_reminders import DueReminders

            ends = (clock().astimezone(IST).date() + timedelta(days=int(row["warranty_days"]))).isoformat()
            DueReminders(store.db_path, clock=clock).save(user, {
                "kind": "other", "title": f"{shop} {row['item']} వారంటీ"[:60], "due_on": ends, "marks": [7, 1]})
    except Exception:
        pass


class ServiceOrders:
    def __init__(self, store: Any, *, notify: Optional[Callable[[str, str, str, str, str], Any]] = None,
                 clock: Optional[Callable[[], datetime]] = None, image_service: Any = None) -> None:
        from app.services.pos_work import PosJobs

        self.store = store
        self.notify = notify or (lambda user, title, body, route, key: None)
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        self.image_service = image_service
        self.jobs = PosJobs(store, notify=self.notify, clock=self.clock)  # makes / migrates pos_jobs
        with store._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)

    def _now(self) -> str:
        return self.clock().isoformat()

    # ------------------------------------------------------------ measurements (the customer's own)
    @staticmethod
    def _measure_view(row: sqlite3.Row) -> Dict[str, Any]:
        return {"id": row["id"], "label": row["label"], "unit": row["unit"], "values": json.loads(row["vals"]),
                "note": row["note"], "updated_at": row["updated_at"]}

    def measurements(self, user: str) -> List[Dict[str, Any]]:
        with self.store._connect() as conn:
            return [self._measure_view(r) for r in conn.execute(
                "SELECT * FROM me_measurements WHERE user_id = ? ORDER BY updated_at DESC", (user,))]

    def save_measurement(self, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        label = _clean(data.get("label"), 40)
        if not label:
            raise PosError(400, "label", "Name it (for example: my blouse, father's shirt).")
        unit = str(data.get("unit") or "in")
        if unit not in ("in", "cm"):
            raise PosError(400, "unit", "unit must be in or cm.")
        values: Dict[str, float] = {}
        for key, value in list((data.get("values") or {}).items())[:MAX_MEASURES]:
            name = _clean(key, 30)
            try:
                number = round(float(value), 1)
            except (TypeError, ValueError):
                continue
            if name and 0 < number <= 400:
                values[name] = number
        if not values:
            raise PosError(400, "values", "Give at least one measurement (for example chest 36).")
        now = self._now()
        mid = str(data.get("id") or "")
        with self.store._tx() as conn:
            if mid:
                if conn.execute("SELECT 1 FROM me_measurements WHERE id = ? AND user_id = ?", (mid, user)).fetchone() is None:
                    raise PosError(404, "measurement", "Measurement not found.")
                conn.execute("UPDATE me_measurements SET label = ?, unit = ?, vals = ?, note = ?, updated_at = ? WHERE id = ?",
                             (label, unit, json.dumps(values), _clean(data.get("note"), 120), now, mid))
            else:
                if conn.execute("SELECT COUNT(*) AS n FROM me_measurements WHERE user_id = ?",
                                (user,)).fetchone()["n"] >= MAX_MEASURE_SETS:
                    raise PosError(409, "too_many", f"At most {MAX_MEASURE_SETS} measurement sets.")
                mid = _id("ms")
                conn.execute("INSERT INTO me_measurements (id, user_id, label, unit, vals, note, updated_at) VALUES"
                             " (?, ?, ?, ?, ?, ?, ?)", (mid, user, label, unit, json.dumps(values),
                                                         _clean(data.get("note"), 120), now))
            row = conn.execute("SELECT * FROM me_measurements WHERE id = ?", (mid,)).fetchone()
        return {**self._measure_view(row), "reply": f"సరే, '{label}' కొలతలు ఉంచాను."}

    def delete_measurement(self, user: str, mid: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            gone = conn.execute("DELETE FROM me_measurements WHERE id = ? AND user_id = ?", (mid, user)).rowcount
        if not gone:
            raise PosError(404, "measurement", "Measurement not found.")
        return {"id": mid, "deleted": True}

    # ------------------------------------------------------------ photos / files
    def _save_photo(self, conn: sqlite3.Connection, owner_kind: str, owner_id: str, business_id: str, stage: str,
                    data: bytes, mime: str, by: str, name: str = "") -> str:
        n = conn.execute("SELECT COUNT(*) AS n FROM pos_service_photos WHERE owner_kind = ? AND owner_id = ?",
                         (owner_kind, owner_id)).fetchone()["n"]
        if n >= MAX_PHOTOS_PER_JOB:
            raise PosError(409, "photos", f"At most {MAX_PHOTOS_PER_JOB} photos for one job.")
        pid = _id("sp")
        conn.execute("INSERT INTO pos_service_photos (id, owner_kind, owner_id, business_id, stage, mime, name, data,"
                     " by_user, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                     (pid, owner_kind, owner_id, business_id, stage, mime, _clean(name, 80), data, by, self._now()))
        return pid

    @staticmethod
    def photo_list(conn: sqlite3.Connection, owner_kind: str, owner_id: str) -> List[Dict[str, Any]]:
        return [{"id": r["id"], "stage": r["stage"], "mime": r["mime"], "name": r["name"], "at": r["created_at"]}
                for r in conn.execute("SELECT id, stage, mime, name, created_at FROM pos_service_photos WHERE"
                                      " owner_kind = ? AND owner_id = ? ORDER BY created_at", (owner_kind, owner_id))]

    def _with_photos(self, conn: sqlite3.Connection, view: Dict[str, Any]) -> Dict[str, Any]:
        photos = self.photo_list(conn, "job", view["id"])
        view["photos"] = photos
        view["proof"] = {"before": any(p["stage"] == "before" for p in photos),
                         "after": any(p["stage"] == "after" for p in photos)}
        if view.get("kind"):
            view["kind_te"] = KINDS.get(view["kind"], KINDS["other_service"])[1]
        return view

    # ------------------------------------------------------------ 1. the customer asks
    def ask(self, user: str, business_id: str, data: Dict[str, Any]) -> Dict[str, Any]:
        kind = str(data.get("kind") or "")
        if kind not in KINDS:
            raise PosError(400, "kind", "Pick what work it is (laundry, stitching, printing, repair ...).")
        item = _clean(data.get("item"), 80)
        if not item:
            raise PosError(400, "item", "What is it? (2 shirts, Samsung M31, 20 pages ...)")
        when = str(data.get("pickup_when") or "")
        if when not in WHEN:
            raise PosError(400, "pickup_when", "pickup_when must be now, morning, afternoon, evening, tomorrow_morning"
                                               " or tomorrow_evening.")
        pickup = bool(data.get("pickup"))
        addr = _clean(data.get("pickup_addr"), 200)
        if pickup and not addr:
            raise PosError(400, "pickup_addr", "Where should the shop collect it from?")
        at = pin(data.get("pickup_lat"), data.get("pickup_lng")) if pickup else None
        photos = [photo_bytes(p) for p in list(data.get("photos") or [])[:4]]
        file_part = file_bytes(data.get("file")) if data.get("file") else None
        if kind == "printing" and file_part is None and not photos:
            raise PosError(400, "file", "Send the file or a photo of the page to print.")
        txn = _clean(data.get("client_txn_id"), 64)
        measure_copy = ""
        now = self._now()
        key = phone_key(user)
        phone = key[-10:] if key else ""
        with self.store._tx() as conn:
            shop = self.store._business_row(conn, business_id)
            if (shop["status"] or "open") != "open":
                raise PosError(409, "closed", "This shop is not taking work now.")
            if txn:
                again = conn.execute("SELECT * FROM pos_jobs WHERE business_id = ? AND client_txn_id = ? AND"
                                     " customer_user = ?", (business_id, txn, user)).fetchone()
                if again is not None:
                    return self._mine_view(conn, again, shop["name"])
            open_n = conn.execute("SELECT COUNT(*) AS n FROM pos_jobs WHERE business_id = ? AND customer_user = ? AND"
                                  " status IN ('asked', 'quoted')", (business_id, user)).fetchone()["n"]
            if open_n >= MAX_OPEN_ASKS:
                raise PosError(409, "too_many", "You already have asks waiting at this shop.")
            if kind == "tailoring" and data.get("measurement_id"):
                m = conn.execute("SELECT * FROM me_measurements WHERE id = ? AND user_id = ?",
                                 (str(data.get("measurement_id")), user)).fetchone()
                if m is None:
                    raise PosError(404, "measurement", "Measurement not found.")
                measure_copy = json.dumps({"label": m["label"], "unit": m["unit"], "values": json.loads(m["vals"])})
            token = int(conn.execute("SELECT COALESCE(MAX(token), 0) AS t FROM pos_jobs WHERE business_id = ?",
                                     (business_id,)).fetchone()["t"]) + 1
            job_id = _id("job")
            conn.execute("INSERT INTO pos_jobs (id, business_id, token, customer_name, customer_phone, customer_user, item,"
                         " details, status, history, created_by, created_at, updated_at, client_txn_id, kind, pickup,"
                         " pickup_addr, pickup_when, measurements, pickup_lat, pickup_lng) VALUES (?, ?, ?, '', ?, ?,"
                         " ?, ?, 'asked', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                         (job_id, business_id, token, phone, user, item, _clean(data.get("details"), 600),
                          json.dumps([{"status": "asked", "at": now}]), user, now, now, txn, kind, int(pickup), addr,
                          when, measure_copy, at[0] if at else None, at[1] if at else None))
            for data_bytes, mime in photos:
                self._save_photo(conn, "job", job_id, business_id, "ask", data_bytes, mime, user)
            if file_part:
                self._save_photo(conn, "job", job_id, business_id, "file", file_part[0], file_part[1], user,
                                 name=str(data.get("file_name") or ""))
            row = conn.execute("SELECT * FROM pos_jobs WHERE id = ?", (job_id,)).fetchone()
            owner = shop["owner_user_id"]
            out = self._mine_view(conn, row, shop["name"])
        self.notify(owner, f"కొత్త పని / New work: {KINDS[kind][1]}", f"{item} · టోకెన్ {token}",
                    f"/biz/{business_id}/jobs", f"job-ask:{job_id}")
        out["reply"] = f"{shop['name']} కి పంపాను. ధర చెప్పగానే మీకు చెబుతాను."
        return out

    def _mine_view(self, conn: sqlite3.Connection, row: sqlite3.Row, shop: str) -> Dict[str, Any]:
        view = self.jobs._view(row, shop, for_shop=False)
        view = self._with_photos(conn, view)
        if row["status"] == "quoted":
            view["reply"] = (f"{shop}: {row['item']} కి {_rupees(row['estimate_paise'])} అవుతుంది."
                             + (f" {row['quote_note']}." if row["quote_note"] else "")
                             + (f" {_warranty_note(int(row['warranty_days'] or 0))}." if row["warranty_days"] else "")
                             + " చేయనా? అవును / సరిచెయ్యి / కాదు")
        return view

    def mine(self, user: str) -> List[Dict[str, Any]]:
        with self.store._connect() as conn:
            rows = conn.execute("SELECT j.*, b.name AS shop FROM pos_jobs j JOIN pos_businesses b ON b.id = j.business_id"
                                " WHERE j.customer_user = ? AND j.kind != '' ORDER BY j.created_at DESC LIMIT 50",
                                (user,)).fetchall()
            return [self._mine_view(conn, r, r["shop"]) for r in rows]

    # ------------------------------------------------------------ 2. the shop quotes
    def quote(self, business_id: str, user: str, job_id: str, data: Dict[str, Any]) -> Dict[str, Any]:
        try:
            estimate = int(data.get("estimate_paise") or 0)
        except (TypeError, ValueError):
            estimate = 0
        if not 0 < estimate <= 10_00_00_000_00:
            raise PosError(400, "estimate_paise", "Give the price for this work.")
        try:
            warranty = int(data.get("warranty_days") or 0)
        except (TypeError, ValueError):
            warranty = -1
        if not 0 <= warranty <= MAX_WARRANTY_DAYS:
            raise PosError(400, "warranty_days", f"Warranty days must be 0 to {MAX_WARRANTY_DAYS}.")
        ready_by = str(data.get("ready_by") or "")[:10]
        if ready_by:
            try:
                date.fromisoformat(ready_by)
            except ValueError:
                raise PosError(400, "ready_by", "ready_by must be YYYY-MM-DD.")
        when = str(data.get("pickup_when") or "")
        if when not in WHEN:
            raise PosError(400, "pickup_when", "Unknown pickup time.")
        now = self._now()
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "customers")
            row = conn.execute("SELECT * FROM pos_jobs WHERE id = ? AND business_id = ?", (job_id, business_id)).fetchone()
            if row is None or not row["kind"]:
                raise PosError(404, "job", "Job not found.")
            if row["status"] not in ("asked", "quoted"):
                raise PosError(409, "status", "The customer already answered; change it on the job card.")
            history = json.loads(row["history"] or "[]") + [{"status": "quoted", "at": now}]
            conn.execute("UPDATE pos_jobs SET status = 'quoted', estimate_paise = ?, quote_note = ?, warranty_days = ?,"
                         " ready_by = ?, pickup_when = CASE WHEN ? != '' THEN ? ELSE pickup_when END, history = ?,"
                         " updated_at = ? WHERE id = ?",
                         (estimate, _clean(data.get("note"), 160), warranty, ready_by, when, when,
                          json.dumps(history[-20:]), now, job_id))
            fresh = conn.execute("SELECT * FROM pos_jobs WHERE id = ?", (job_id,)).fetchone()
            shop = self.store._business_row(conn, business_id)["name"]
            customer_view = self._mine_view(conn, fresh, shop)
            out = self._with_photos(conn, self.jobs._view(fresh))
        self.notify(fresh["customer_user"], f"{shop}: ధర / Price", customer_view["reply"], "/me/service-orders",
                    f"job-quote:{job_id}:{len(history)}")
        out["reply"] = "ధర పంపాను. కస్టమర్ అవును / కాదు చెప్పగానే మీకు చెబుతాను."
        return out

    # ------------------------------------------------------------ 3. the customer answers
    def answer(self, user: str, job_id: str, answer: str) -> Dict[str, Any]:
        if answer not in ("yes", "no", "stop"):
            raise PosError(400, "answer", "answer must be yes, no or stop.")
        now = self._now()
        with self.store._tx() as conn:
            row = conn.execute("SELECT j.*, b.name AS shop, b.owner_user_id AS owner FROM pos_jobs j JOIN pos_businesses"
                               " b ON b.id = j.business_id WHERE j.id = ? AND j.customer_user = ?", (job_id, user)).fetchone()
            if row is None:
                raise PosError(404, "job", "Job not found.")
            if answer == "stop":
                out = self._mine_view(conn, row, row["shop"])
                out["reply"] = "సరే, ఇప్పటికి ఏమీ మార్చలేదు. మళ్ళీ చూసి చెప్పండి."
                return out
            if row["status"] != "quoted":
                raise PosError(409, "status", "There is no price waiting for your answer.")
            status = "pickup" if answer == "yes" else "declined"
            history = json.loads(row["history"] or "[]") + [{"status": status, "at": now}]
            conn.execute("UPDATE pos_jobs SET status = ?, history = ?, updated_at = ? WHERE id = ?",
                         (status, json.dumps(history[-20:]), now, job_id))
            fresh = conn.execute("SELECT j.*, b.name AS shop FROM pos_jobs j JOIN pos_businesses b ON b.id ="
                                 " j.business_id WHERE j.id = ?", (job_id,)).fetchone()
            out = self._mine_view(conn, fresh, row["shop"])
        if answer == "yes":
            out["reply"] = ("సరే. షాపు వచ్చి తీసుకుంటుంది." if row["pickup"] else "సరే. షాపుకి తీసుకెళ్ళి ఇవ్వండి.")
            title, body = "అవును చెప్పారు / Customer said yes", f"{row['item']} · టోకెన్ {row['token']}"
        else:
            out["reply"] = "సరే, చేయమని చెప్పలేదు."
            title, body = "వద్దన్నారు / Customer said no", f"{row['item']} · టోకెన్ {row['token']}"
        self.notify(row["owner"], title, body, f"/biz/{row['business_id']}/jobs", f"job-answer:{job_id}")
        return out

    def cancel_mine(self, user: str, job_id: str) -> Dict[str, Any]:
        now = self._now()
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_jobs WHERE id = ? AND customer_user = ?", (job_id, user)).fetchone()
            if row is None or not row["kind"]:
                raise PosError(404, "job", "Job not found.")
            if row["status"] not in ("asked", "quoted", "pickup"):
                raise PosError(409, "too_late", "The shop already has it: ask the shop.")
            history = json.loads(row["history"] or "[]") + [{"status": "cancelled", "at": now}]
            conn.execute("UPDATE pos_jobs SET status = 'cancelled', history = ?, updated_at = ? WHERE id = ?",
                         (json.dumps(history[-20:]), now, job_id))
        return {"id": job_id, "status": "cancelled", "reply": "సరే, ఆపేశాను."}

    # ------------------------------------------------------------ 4. proof photos, counts
    def add_photo(self, business_id: str, user: str, job_id: str, stage: str, photo: Any) -> Dict[str, Any]:
        if stage not in ("before", "after"):
            raise PosError(400, "stage", "stage must be before or after.")
        data, mime = photo_bytes(photo)
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "customers")
            row = conn.execute("SELECT * FROM pos_jobs WHERE id = ? AND business_id = ?", (job_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "job", "Job not found.")
            if row["status"] in ("delivered", "declined", "cancelled"):
                raise PosError(409, "closed", "This job is closed.")
            pid = self._save_photo(conn, "job", job_id, business_id, stage, data, mime, user)
            kind = row["kind"] if "kind" in row.keys() else ""
        out: Dict[str, Any] = {"id": pid, "stage": stage}
        if stage == "before" and kind in COUNT_KINDS:
            seen = count_from_photo(self.image_service, (data, mime))
            out["count_guess"] = seen["count"]
            out["seen_te"] = seen["seen_te"]
            out["reply"] = (f"{seen['count']} బట్టలు కనిపించాయి. సరేనా? అవును / కాదు" if seen["count"]
                            else "లెక్కపెట్టలేకపోయాను. ఎన్ని ఉన్నాయో టైప్ చేయండి.")
        return out

    def set_count(self, business_id: str, user: str, job_id: str, count: int) -> Dict[str, Any]:
        if not 0 < int(count) <= 500:
            raise PosError(400, "count", "Count must be 1 to 500.")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "customers")
            gone = conn.execute("UPDATE pos_jobs SET item_count = ?, updated_at = ? WHERE id = ? AND business_id = ?",
                                (int(count), self._now(), job_id, business_id)).rowcount
            if not gone:
                raise PosError(404, "job", "Job not found.")
        return {"id": job_id, "item_count": int(count), "reply": f"సరే, {int(count)} అని రాశాను."}

    def shop_job(self, business_id: str, user: str, job_id: str) -> Dict[str, Any]:
        from app.services.pos_work import JOB_OPEN

        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "customers")
            row = conn.execute("SELECT * FROM pos_jobs WHERE id = ? AND business_id = ?", (job_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "job", "Job not found.")
            view = self._with_photos(conn, self.jobs._view(row))
            # The exact place: only on the opened job, only while the shop still has to come there or bring it back.
            at = pin(row["pickup_lat"], row["pickup_lng"]) if row["pickup"] and row["status"] in JOB_OPEN else None
            if at:
                view["pickup_lat"], view["pickup_lng"] = at
            return view

    def photo(self, photo_id: str, *, user: str, business_id: str = "") -> Tuple[bytes, str]:
        """A job photo / file for the shop (role) or for the customer who owns the job."""
        with self.store._connect() as conn:
            p = conn.execute("SELECT * FROM pos_service_photos WHERE id = ?", (photo_id,)).fetchone()
            if p is None:
                raise PosError(404, "photo", "Photo not found.")
            if business_id:
                if p["business_id"] != business_id:
                    raise PosError(404, "photo", "Photo not found.")
                self.store._require(conn, business_id, user, "customers")
            else:
                owner = None
                if p["owner_kind"] == "job":
                    owner = conn.execute("SELECT customer_user FROM pos_jobs WHERE id = ?", (p["owner_id"],)).fetchone()
                elif p["owner_kind"] == "exchange":
                    owner = conn.execute("SELECT user_id AS customer_user FROM pos_exchange_requests WHERE id = ?",
                                         (p["owner_id"],)).fetchone()
                if owner is None or owner["customer_user"] != user:
                    raise PosError(404, "photo", "Photo not found.")
            return bytes(p["data"]), p["mime"]

    # ------------------------------------------------------------ housekeeping
    def prune(self, days: int = KEEP_DAYS) -> int:
        """Photos / files of jobs closed more than ``days`` ago go (exchange requests the same)."""
        cut = (self.clock() - timedelta(days=days)).isoformat()
        with self.store._tx() as conn:
            gone = conn.execute(
                "DELETE FROM pos_service_photos WHERE owner_kind = 'job' AND owner_id IN (SELECT id FROM pos_jobs WHERE"
                " status IN ('delivered', 'declined', 'cancelled') AND updated_at < ?)", (cut,)).rowcount
            gone += conn.execute(
                "DELETE FROM pos_service_photos WHERE owner_kind = 'exchange' AND owner_id NOT IN (SELECT id FROM"
                " pos_exchange_requests WHERE status IN ('asked', 'offered') OR updated_at >= ?)", (cut,)).rowcount
        return gone

    def delete_user(self, user: str) -> None:
        """Account erase: measurements go; the customer's own ask photos / files and measurement copies leave jobs."""
        with self.store._tx() as conn:
            conn.execute("DELETE FROM me_measurements WHERE user_id = ?", (user,))
            conn.execute("DELETE FROM pos_service_photos WHERE stage IN ('ask', 'file') AND owner_kind = 'job' AND"
                         " owner_id IN (SELECT id FROM pos_jobs WHERE customer_user = ?)", (user,))
            conn.execute("DELETE FROM pos_service_photos WHERE owner_kind = 'exchange' AND owner_id IN (SELECT id FROM"
                         " pos_exchange_requests WHERE user_id = ?)", (user,))
            conn.execute("UPDATE pos_jobs SET measurements = '', pickup_addr = '', pickup_lat = NULL, pickup_lng = NULL"
                         " WHERE customer_user = ?", (user,))
