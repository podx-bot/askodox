"""Hospital Kit (owner 2026-12-01, design canvas 7GstVrCKoiX5eHPG39xk3L): the patient's journey, for every clinic /
hospital / dental / physio / ayurveda / vet (Business Kit way 9), on top of the follow-up engine.

* OP: the patient (own phone, or the entrance tab) says what happened in their own words; the words are matched to a
  DEPARTMENT (data, te + en) -> that hospital's own doctors of that department with the next token and the wait.
  Danger words (chest pain, can't breathe, unconscious, blood in vomit, accident, snake bite, poison ...) = "go to
  Emergency now, no queue" + the shop's people are told when a token is taken. This is NOT a diagnosis: it only
  points to the right doctor.
* Token queue per doctor per day (waiting -> in -> done), wait = people ahead x the doctor's minutes per patient.
* Doctor: 30-second history (earlier tokens + prescriptions here + allergies), prescription lines written as the
  doctor says them; a medicine that matches a recorded allergy needs the doctor's own confirm. The pharmacy stock of
  each line is read from the shop's own POS items (stock book), never guessed.
* The prescription becomes a follow-up plan (source doctor): one reminder step per regular medicine at the doctor's
  times + "how are you" 0-10; "only when needed" medicines are listed, never reminded; the follow-up date = visit due.
  ASKODOX never writes or changes a dose.
* The patient's own history across hospitals (GET /api/me/health-history).
"""
from __future__ import annotations

import json
import re
import sqlite3
import uuid
from datetime import date, datetime, timezone
from typing import Any, Callable, Dict, List, Optional

from app.services import said_once
from app.services.account_identity import account_of, indian_key
from app.services.pos_store import IST, PosError

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS hk_doctors (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, name TEXT NOT NULL,"
    " department TEXT NOT NULL, room TEXT NOT NULL DEFAULT '', fee_paise INTEGER NOT NULL DEFAULT 0, days TEXT NOT NULL"
    " DEFAULT '', start TEXT NOT NULL DEFAULT '09:00', until TEXT NOT NULL DEFAULT '17:00', minutes INTEGER NOT NULL"
    " DEFAULT 10, active INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_hk_doctors_biz ON hk_doctors(business_id, active)",
    "CREATE TABLE IF NOT EXISTS hk_tokens (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, doctor_id TEXT NOT NULL,"
    " day TEXT NOT NULL, number INTEGER NOT NULL, name TEXT NOT NULL, phone TEXT NOT NULL DEFAULT '', customer_user TEXT"
    " NOT NULL DEFAULT '', complaint TEXT NOT NULL DEFAULT '', department TEXT NOT NULL DEFAULT '', status TEXT NOT NULL"
    " DEFAULT 'waiting', emergency INTEGER NOT NULL DEFAULT 0, source TEXT NOT NULL DEFAULT 'app', created_at TEXT NOT NULL,"
    " by_user TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_hk_tokens_day ON hk_tokens(business_id, day, doctor_id)",
    "CREATE INDEX IF NOT EXISTS idx_hk_tokens_phone ON hk_tokens(phone)",
    "CREATE TABLE IF NOT EXISTS hk_patients (business_id TEXT NOT NULL, phone TEXT NOT NULL, allergies TEXT NOT NULL"
    " DEFAULT '', notes TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL, PRIMARY KEY (business_id, phone))",
    "CREATE TABLE IF NOT EXISTS hk_prescriptions (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, token_id TEXT NOT NULL,"
    " doctor_id TEXT NOT NULL, phone TEXT NOT NULL, lines TEXT NOT NULL, tests TEXT NOT NULL DEFAULT '', follow_up TEXT"
    " NOT NULL DEFAULT '', plan_id TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL, by_user TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_hk_rx_biz ON hk_prescriptions(business_id, created_at)",
    "CREATE INDEX IF NOT EXISTS idx_hk_rx_phone ON hk_prescriptions(phone)",
]

# Departments (DATA): words a patient may use, in Telugu script, English letters and English. Add a row, never code.
DEPARTMENTS: List[Dict[str, Any]] = [
    {"key": "general_medicine", "en": "General Medicine", "te": "జనరల్ మెడిసిన్",
     "words": ["జ్వరం", "jvaram", "fever", "దగ్గు", "daggu", "cough", "జలుబు", "cold", "షుగర్", "sugar", "diabetes", "bp",
               "నీరసం", "weakness", "వాంతి", "vomit", "విరేచనాలు", "loose motion", "diarrhoea"]},
    {"key": "general_surgery", "en": "General Surgery", "te": "జనరల్ సర్జరీ",
     "words": ["కడుపు నొప్పి", "kadupu noppi", "stomach pain", "abdominal pain", "hernia", "piles", "మొలలు", "గడ్డ",
               "lump", "appendix", "కుడి కింద"]},
    {"key": "orthopaedics", "en": "Orthopaedics", "te": "ఎముకల విభాగం",
     "words": ["మోకాలి", "mokaali", "knee", "నడుము", "back pain", "నడుం నొప్పి", "ఎముక", "bone", "fracture", "విరిగింది",
               "భుజం", "shoulder", "joint", "కీళ్ళ", "మెడ నొప్పి", "neck pain"]},
    {"key": "pulmonology", "en": "Pulmonology (chest)", "te": "ఊపిరితిత్తుల విభాగం",
     "words": ["ఆయాసం", "aayasam", "breathless", "wheezing", "asthma", "ఉబ్బసం", "కఫం", "phlegm"]},
    {"key": "cardiology", "en": "Cardiology (heart)", "te": "గుండె విభాగం",
     "words": ["గుండె", "heart", "palpitation", "దడ", "bp high"]},
    {"key": "neurology", "en": "Neurology", "te": "నరాల విభాగం",
     "words": ["తలనొప్పి", "talanoppi", "headache", "migraine", "fits", "ఫిట్స్", "తిమ్మిర్లు", "numbness", "giddiness",
               "కళ్ళు తిరగడం"]},
    {"key": "paediatrics", "en": "Paediatrics (children)", "te": "పిల్లల విభాగం",
     "words": ["పిల్ల", "పాప", "బాబు", "baby", "child", "kid", "infant", "చిన్నారి"]},
    {"key": "gynaecology", "en": "Gynaecology", "te": "స్త్రీల విభాగం",
     "words": ["pregnant", "pregnancy", "గర్భం", "periods", "నెలసరి", "white discharge", "delivery"]},
    {"key": "dermatology", "en": "Skin", "te": "చర్మ విభాగం",
     "words": ["చర్మం", "skin", "rash", "దురద", "itching", "pimples", "మొటిమలు", "hair fall", "జుట్టు ఊడటం"]},
    {"key": "ent", "en": "ENT (ear, nose, throat)", "te": "చెవి-ముక్కు-గొంతు",
     "words": ["చెవి", "ear", "ముక్కు", "nose", "గొంతు", "throat", "tonsil", "sinus"]},
    {"key": "eye", "en": "Eye", "te": "కంటి విభాగం", "words": ["కన్ను", "కళ్ళు", "eye", "vision", "చూపు"]},
    {"key": "dental", "en": "Dental", "te": "పళ్ళ విభాగం", "words": ["పన్ను", "పళ్ళు", "tooth", "teeth", "gum", "చిగుళ్ళు"]},
    {"key": "physiotherapy", "en": "Physiotherapy", "te": "ఫిజియోథెరపీ", "words": ["physio", "exercise", "stiffness"]},
    {"key": "veterinary", "en": "Veterinary", "te": "పశువుల డాక్టర్",
     "words": ["dog", "కుక్క", "cat", "పిల్లి", "cow", "ఆవు", "గేదె", "buffalo", "goat", "మేక", "pet"]},
]
DEPARTMENT_KEYS = {d["key"] for d in DEPARTMENTS}
# Danger words: no queue, go to Emergency now (not a diagnosis). Shown in the patient's language.
RED_FLAGS = ["ఛాతి నొప్పి", "chest pain", "గుండె నొప్పి", "ఊపిరి ఆడటం లేదు", "ఊపిరి ఆడట్లేదు", "can't breathe",
             "cannot breathe", "not breathing", "స్పృహ", "unconscious", "fainted", "రక్తం వాంతి", "blood vomit",
             "vomiting blood", "యాక్సిడెంట్", "accident", "పాము", "snake bite", "విషం", "poison", "heavy bleeding",
             "రక్తం ఆగట్లేదు", "stroke", "మూతి వంకర", "fits not stopping", "burns", "కాలిన"]
STATUSES = ("waiting", "in", "done", "cancelled")
FOOD = {"before": ("భోజనం ముందు", "before food"), "after": ("భోజనం తర్వాత", "after food"), "any": ("", "")}
MAX_LINES = 15


def _id(prefix: str) -> str:
    return f"{prefix}_{uuid.uuid4().hex[:20]}"


def _clean(value: Any, limit: int) -> str:
    return re.sub(r"\s+", " ", str(value or "")).strip()[:limit]


def _phone(value: Any) -> str:
    return indian_key(value)


def _time(value: Any, default: str) -> str:
    match = re.fullmatch(r"(\d{1,2}):(\d{2})", str(value or "").strip())
    if not match or int(match.group(1)) > 23 or int(match.group(2)) > 59:
        return default
    return f"{int(match.group(1)):02d}:{match.group(2)}"


def match_words(text: str) -> Dict[str, Any]:
    """Pure: the departments the patient's own words point to (best first) + whether a danger word is there."""
    low = f" {str(text or '').casefold()} "
    scores: Dict[str, int] = {}
    for dept in DEPARTMENTS:
        hits = sum(1 for w in dept["words"] if w.casefold() in low)
        if hits:
            scores[dept["key"]] = hits
    emergency = any(w.casefold() in low for w in RED_FLAGS)
    return {"departments": [k for k, _ in sorted(scores.items(), key=lambda kv: -kv[1])], "emergency": emergency}


def dept_name(key: str, te: bool = True) -> str:
    row = next((d for d in DEPARTMENTS if d["key"] == key), None)
    return (row["te"] if te else row["en"]) if row else key


class HospitalKit:
    def __init__(self, store: Any, followups: Any = None, *, notify: Optional[Callable[[str, str, str, str, str], None]] = None,
                 clock: Optional[Callable[[], datetime]] = None) -> None:
        self.store = store
        self.followups = followups
        self.notify = notify or (lambda user, title, body, route, key: None)
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        with self.store._connect() as conn:
            for sql in SCHEMA:
                conn.execute(sql)

    def _now(self) -> datetime:
        return self.clock().astimezone(IST)

    def _today(self) -> str:
        return self._now().date().isoformat()

    @staticmethod
    def _biz(conn: sqlite3.Connection, business_id: str) -> sqlite3.Row:
        row = conn.execute("SELECT id, name, owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        if row is None:
            raise PosError(404, "business", "Business not found.")
        return row

    # ------------------------------------------------------------------ doctors (shop)
    def doctors(self, business_id: str, user: str, te: bool = True) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            rows = [self._doctor_view(conn, r, te) for r in conn.execute(
                "SELECT * FROM hk_doctors WHERE business_id = ? AND active = 1 ORDER BY department, name", (business_id,))]
        return {"doctors": rows, "departments": [{"key": d["key"], "label": d["te" if te else "en"]} for d in DEPARTMENTS]}

    def save_doctor(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        name = _clean(data.get("name"), 60)
        dept = str(data.get("department") or "")
        if not name or dept not in DEPARTMENT_KEYS:
            raise PosError(400, "doctor", "Give the doctor's name and department.")
        days = ",".join(d for d in re.split(r"[,\s]+", str(data.get("days") or "").casefold())
                        if d in ("mon", "tue", "wed", "thu", "fri", "sat", "sun"))
        values = (name, dept, _clean(data.get("room"), 30), max(0, int(data.get("fee_paise") or 0)), days,
                  _time(data.get("start"), "09:00"), _time(data.get("until"), "17:00"),
                  max(3, min(60, int(data.get("minutes") or 10))))
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "settings")
            doctor_id = str(data.get("id") or "")
            if doctor_id:
                if conn.execute("UPDATE hk_doctors SET name=?, department=?, room=?, fee_paise=?, days=?, start=?, until=?,"
                                " minutes=?, active=1 WHERE id = ? AND business_id = ?",
                                (*values, doctor_id, business_id)).rowcount == 0:
                    raise PosError(404, "doctor", "Doctor not found.")
            else:
                doctor_id = _id("hkd")
                conn.execute("INSERT INTO hk_doctors (id, business_id, name, department, room, fee_paise, days, start, until,"
                             " minutes, created_at) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                             (doctor_id, business_id, *values, self._now().isoformat()))
        return {"id": doctor_id}

    def remove_doctor(self, business_id: str, user: str, doctor_id: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "settings")
            conn.execute("UPDATE hk_doctors SET active = 0 WHERE id = ? AND business_id = ?", (doctor_id, business_id))
        return {"ok": True}

    def _doctor_view(self, conn: sqlite3.Connection, row: sqlite3.Row, te: bool) -> Dict[str, Any]:
        today = self._today()
        waiting = conn.execute("SELECT COUNT(*) FROM hk_tokens WHERE doctor_id = ? AND day = ? AND status IN ('waiting', 'in')",
                               (row["id"], today)).fetchone()[0]
        weekday = ("mon", "tue", "wed", "thu", "fri", "sat", "sun")[self._now().weekday()]
        sits_today = not row["days"] or weekday in row["days"].split(",")
        now = self._now().strftime("%H:%M")
        return {"id": row["id"], "name": row["name"], "department": row["department"],
                "department_label": dept_name(row["department"], te), "room": row["room"], "fee_paise": row["fee_paise"],
                "start": row["start"], "until": row["until"], "minutes": row["minutes"], "days": row["days"],
                "today": sits_today, "open_now": sits_today and row["start"] <= now < row["until"],
                "waiting": waiting, "wait_minutes": waiting * row["minutes"]}

    # ------------------------------------------------------------------ OP (patient / entrance tab)
    def suggest(self, business_id: str, text: str, te: bool = True) -> Dict[str, Any]:
        """The patient's words -> this hospital's doctors to see (nothing stored, never a diagnosis)."""
        found = match_words(text)
        with self.store._connect() as conn:
            biz = self._biz(conn, business_id)
            docs = [self._doctor_view(conn, r, te) for r in conn.execute(
                "SELECT * FROM hk_doctors WHERE business_id = ? AND active = 1", (business_id,))]
        order = found["departments"] + ["general_medicine"]
        rank = {k: i for i, k in enumerate(order)}
        picked = sorted([d for d in docs if d["department"] in rank],
                        key=lambda d: (rank[d["department"]], not d["today"], d["wait_minutes"]))
        if not picked:
            picked = sorted(docs, key=lambda d: (not d["today"], d["wait_minutes"]))
        msg = ""
        if found["emergency"]:
            msg = ("ఇది ప్రమాదకరం కావచ్చు. క్యూ వద్దు, వెంటనే ఎమర్జెన్సీకి వెళ్ళండి / 108 కి కాల్ చేయండి."
                   if te else "This may be serious -- skip the queue, go to Emergency now / call 108.")
        return {"hospital": biz["name"], "emergency": found["emergency"], "message": msg,
                "departments": [{"key": k, "label": dept_name(k, te)} for k in found["departments"]],
                "doctors": picked[:4], "note": ("ఇది జబ్బు తేల్చడం కాదు, సరైన డాక్టర్‌ని చూపించడం మాత్రమే." if te else
                                                 "This is not a diagnosis -- only the right doctor to see.")}

    def take_token(self, business_id: str, user: str, data: Dict[str, Any], *, by_staff: bool = False) -> Dict[str, Any]:
        name = _clean(data.get("name"), 60)
        complaint = _clean(data.get("complaint"), 300)
        key = _phone(data.get("phone")) if by_staff else _phone(user)
        if not name:
            raise PosError(400, "name", "Give the patient's name.")
        if by_staff and data.get("phone") and not key:
            raise PosError(400, "phone", "10-digit phone, or leave it empty.")
        found = match_words(complaint)
        today = self._today()
        with self.store._tx() as conn:
            biz = self._biz(conn, business_id)
            if by_staff:
                self.store._require(conn, business_id, user, "customers")
            # Tapped again because the answer was lost: the token that was given, never a second number for one patient.
            was = said_once.seen(conn, business_id, "op.token", "desk" if by_staff else "own", data.get("client_txn_id"))
            if was is not None:
                return self._same_token(conn, business_id, was, "" if by_staff else user)
            doc = conn.execute("SELECT * FROM hk_doctors WHERE id = ? AND business_id = ? AND active = 1",
                               (str(data.get("doctor_id") or ""), business_id)).fetchone()
            if doc is None:
                raise PosError(404, "doctor", "Doctor not found.")
            if not by_staff and conn.execute(
                    "SELECT 1 FROM hk_tokens WHERE business_id = ? AND day = ? AND status IN ('waiting', 'in') AND"
                    " (customer_user = ? OR (? != '' AND phone = ?))", (business_id, today, user, key, key)).fetchone():
                raise PosError(409, "token", "You already have a token here today.")
            number = conn.execute("SELECT COALESCE(MAX(number), 0) + 1 FROM hk_tokens WHERE doctor_id = ? AND day = ?",
                                  (doc["id"], today)).fetchone()[0]
            ahead = conn.execute("SELECT COUNT(*) FROM hk_tokens WHERE doctor_id = ? AND day = ? AND status IN ('waiting', 'in')",
                                 (doc["id"], today)).fetchone()[0]
            token_id = _id("hkt")
            conn.execute("INSERT INTO hk_tokens (id, business_id, doctor_id, day, number, name, phone, customer_user, complaint,"
                         " department, emergency, source, created_at, by_user) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                         (token_id, business_id, doc["id"], today, number, name, key, account_of(conn, key) if by_staff else user, complaint,
                          doc["department"], 1 if found["emergency"] else 0, "desk" if by_staff else "app",
                          self._now().isoformat(), user))
            said_once.keep(conn, business_id, "op.token", "desk" if by_staff else "own", data.get("client_txn_id"),
                           {"id": token_id, "ahead": ahead}, self._now().isoformat())
            people = [biz["owner_user_id"]] if found["emergency"] and biz["owner_user_id"] else []
        for person in people:
            self.notify(person, f"⚠️ Emergency words · token #{number}", f"{name}: {complaint[:80]}",
                        f"/biz/{business_id}/op", f"hk_emergency:{token_id}")
        return {"id": token_id, "number": number, "doctor": doc["name"], "room": doc["room"], "fee_paise": doc["fee_paise"],
                "ahead": ahead, "wait_minutes": ahead * doc["minutes"], "emergency": found["emergency"], "day": today}

    def _same_token(self, conn: sqlite3.Connection, business_id: str, was: Dict[str, Any], own: str) -> Dict[str, Any]:
        row = conn.execute("SELECT t.*, d.name AS doctor, d.room, d.fee_paise, d.minutes FROM hk_tokens t JOIN hk_doctors d ON"
                           " d.id = t.doctor_id WHERE t.id = ? AND t.business_id = ?", (was["id"], business_id)).fetchone()
        if row is None or (own and row["customer_user"] != own):
            raise PosError(409, "client_txn_id", "This transaction id was already used.")
        return {"id": row["id"], "number": row["number"], "doctor": row["doctor"], "room": row["room"], "fee_paise": row["fee_paise"],
                "ahead": was["ahead"], "wait_minutes": was["ahead"] * row["minutes"], "emergency": bool(row["emergency"]), "day": row["day"]}

    def queue(self, business_id: str, user: str, doctor_id: str = "") -> Dict[str, Any]:
        today = self._today()
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "customers")
            sql = "SELECT * FROM hk_tokens WHERE business_id = ? AND day = ? AND status != 'cancelled'"
            args: List[Any] = [business_id, today]
            if doctor_id:
                sql += " AND doctor_id = ?"
                args.append(doctor_id)
            rows = [dict(r) for r in conn.execute(sql + " ORDER BY emergency DESC, number", args)]
        for r in rows:
            r["phone_last4"] = r.pop("phone")[-4:]
            r.pop("customer_user", None)
        return {"day": today, "tokens": rows, "waiting": sum(1 for r in rows if r["status"] == "waiting")}

    def set_token(self, business_id: str, user: str, token_id: str, status: str) -> Dict[str, Any]:
        if status not in STATUSES:
            raise PosError(400, "status", "Unknown status.")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "customers")
            row = conn.execute("SELECT * FROM hk_tokens WHERE id = ? AND business_id = ?", (token_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "token", "Token not found.")
            conn.execute("UPDATE hk_tokens SET status = ? WHERE id = ?", (status, token_id))
            nxt = conn.execute("SELECT customer_user, number FROM hk_tokens WHERE doctor_id = ? AND day = ? AND status = 'waiting'"
                               " ORDER BY emergency DESC, number LIMIT 1", (row["doctor_id"], row["day"])).fetchone()
        if status == "in" and row["customer_user"]:
            self.notify(row["customer_user"], f"Token #{row['number']}: your turn", "Please go in now.", "/me/health-history",
                        f"hk_turn:{token_id}")
        if status == "done" and nxt and nxt["customer_user"]:
            self.notify(nxt["customer_user"], f"Token #{nxt['number']}: you are next", "Please be near the room.",
                        "/me/health-history", f"hk_next:{token_id}")
        return {"ok": True, "status": status}

    # ------------------------------------------------------------------ doctor
    def patient(self, business_id: str, user: str, token_id: str) -> Dict[str, Any]:
        """30-second history for the doctor: this visit + earlier visits / prescriptions HERE + allergies."""
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "customers")
            tok = conn.execute("SELECT * FROM hk_tokens WHERE id = ? AND business_id = ?", (token_id, business_id)).fetchone()
            if tok is None:
                raise PosError(404, "token", "Token not found.")
            key = tok["phone"]
            visits, rx, allergies, notes = [], [], "", ""
            if key:
                visits = [dict(r) for r in conn.execute(
                    "SELECT day, complaint, department FROM hk_tokens WHERE business_id = ? AND phone = ? AND id != ?"
                    " ORDER BY day DESC LIMIT 10", (business_id, key, token_id))]
                rx = [{"day": r["created_at"][:10], "lines": json.loads(r["lines"]), "tests": r["tests"]} for r in conn.execute(
                    "SELECT * FROM hk_prescriptions WHERE business_id = ? AND phone = ? ORDER BY created_at DESC LIMIT 5",
                    (business_id, key))]
                p = conn.execute("SELECT allergies, notes FROM hk_patients WHERE business_id = ? AND phone = ?",
                                 (business_id, key)).fetchone()
                allergies, notes = (p["allergies"], p["notes"]) if p else ("", "")
        return {"token": {k: tok[k] for k in ("id", "number", "name", "complaint", "department", "emergency", "status")},
                "visits": visits, "prescriptions": rx, "allergies": allergies, "notes": notes, "known": bool(key)}

    def set_allergies(self, business_id: str, user: str, token_id: str, allergies: str, notes: str = "") -> Dict[str, Any]:
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "customers")
            tok = conn.execute("SELECT phone FROM hk_tokens WHERE id = ? AND business_id = ?", (token_id, business_id)).fetchone()
            if tok is None or not tok["phone"]:
                raise PosError(400, "phone", "This token has no phone number.")
            conn.execute("INSERT OR REPLACE INTO hk_patients (business_id, phone, allergies, notes, updated_at) VALUES (?,?,?,?,?)",
                         (business_id, tok["phone"], _clean(allergies, 200), _clean(notes, 300), self._now().isoformat()))
        return {"ok": True}

    @staticmethod
    def _lines(raw: Any) -> List[Dict[str, Any]]:
        out = []
        for line in list(raw or [])[:MAX_LINES]:
            medicine = _clean(line.get("medicine"), 80)
            if not medicine:
                continue
            times = ",".join(sorted({_time(t, "") for t in re.split(r"[,\s]+", str(line.get("times") or "")) if _time(t, "")}))
            prn = bool(line.get("when_needed"))
            if not prn and not times:
                raise PosError(400, "times", "Give the times for each medicine (or mark it 'only when needed').",
                               medicine=medicine)
            out.append({"medicine": medicine, "dose": _clean(line.get("dose"), 40), "times": times,
                        "food": line.get("food") if line.get("food") in FOOD else "any",
                        "days": max(1, min(365, int(line.get("days") or 1))), "when_needed": prn,
                        "note": _clean(line.get("note"), 80)})
        if not out:
            raise PosError(400, "lines", "Add at least one medicine.")
        return out

    def _stock(self, conn: sqlite3.Connection, business_id: str, medicine: str) -> Dict[str, Any]:
        word = re.split(r"\s+", medicine.strip())[0].casefold()
        if len(word) < 3:
            return {"state": "unknown"}
        rows = conn.execute("SELECT id, name, track_stock FROM pos_products WHERE business_id = ? AND active = 1", (business_id,)).fetchall()
        hit = next((r for r in rows if word in r["name"].casefold()), None)
        if hit is None:
            return {"state": "not_listed"}
        if not hit["track_stock"]:
            return {"state": "unknown", "item": hit["name"]}
        qty = conn.execute("SELECT COALESCE(SUM(qty_milli), 0) FROM pos_stock_moves WHERE business_id = ? AND product_id = ?",
                           (business_id, hit["id"])).fetchone()[0]
        return {"state": "in_stock" if qty > 0 else "out", "item": hit["name"], "qty_milli": qty}

    def prescribe(self, business_id: str, user: str, token_id: str, data: Dict[str, Any], te: bool = True) -> Dict[str, Any]:
        lines = self._lines(data.get("lines"))
        follow_up = str(data.get("follow_up") or "")[:10]
        if follow_up:
            try:
                date.fromisoformat(follow_up)
            except ValueError:
                raise PosError(400, "follow_up", "Pick the follow-up date.")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "customers")
            tok = conn.execute("SELECT * FROM hk_tokens WHERE id = ? AND business_id = ?", (token_id, business_id)).fetchone()
            if tok is None:
                raise PosError(404, "token", "Token not found.")
            p = conn.execute("SELECT allergies FROM hk_patients WHERE business_id = ? AND phone = ?",
                             (business_id, tok["phone"])).fetchone() if tok["phone"] else None
            words = [w for w in re.split(r"[,;/]+", (p["allergies"] if p else "").casefold()) if len(w.strip()) >= 3]
            risky = [ln["medicine"] for ln in lines if any(w.strip() in ln["medicine"].casefold() for w in words)]
            if risky and not data.get("confirm_allergy"):
                raise PosError(409, "allergy", "This patient has a recorded allergy that matches.", medicines=risky)
            stock = [self._stock(conn, business_id, ln["medicine"]) for ln in lines]
            rx_id = _id("hkr")
            conn.execute("INSERT INTO hk_prescriptions (id, business_id, token_id, doctor_id, phone, lines, tests, follow_up,"
                         " created_at, by_user) VALUES (?,?,?,?,?,?,?,?,?,?)",
                         (rx_id, business_id, token_id, tok["doctor_id"], tok["phone"], json.dumps(lines, ensure_ascii=False),
                          _clean(data.get("tests"), 200), follow_up, self._now().isoformat(), user))
            conn.execute("UPDATE hk_tokens SET status = 'done' WHERE id = ?", (token_id,))
        plan_id = ""
        regular = [ln for ln in lines if not ln["when_needed"]]
        if self.followups is not None and tok["phone"] and regular:
            steps = []
            for ln in regular:
                food = FOOD[ln["food"]][0 if te else 1]
                steps.append({"task": " — ".join(x for x in (f"{ln['medicine']} {ln['dose']}".strip(), food) if x),
                              "every": "daily", "times": ln["times"]})
            steps.append({"task": "ఈ రోజు ఎలా ఉంది? (0 = బాగుంది, 10 = చాలా ఇబ్బంది)" if te else "How are you today? (0-10)",
                          "every": "daily", "times": "20:00", "proof": "value", "value_label": "0-10"})
            plan = self.followups.create(business_id, user, {
                "name": tok["name"], "phone": tok["phone"], "title": ("మందుల కోర్సు" if te else "Medicine course"),
                "template": "medicine", "source": "doctor", "days": max(ln["days"] for ln in regular),
                "visit_date": follow_up, "steps": steps[:12]})
            plan_id = plan["id"]
            with self.store._tx() as conn:
                conn.execute("UPDATE hk_prescriptions SET plan_id = ? WHERE id = ?", (plan_id, rx_id))
        return {"id": rx_id, "lines": [{**ln, "stock": s} for ln, s in zip(lines, stock)], "plan_id": plan_id,
                "allergy_confirmed": bool(risky)}

    def pharmacy(self, business_id: str, user: str) -> Dict[str, Any]:
        """Today's prescriptions for the counter, each line with the stock the shop's own book shows."""
        day = self._today()
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "customers")
            rows = conn.execute("SELECT r.*, t.number, t.name FROM hk_prescriptions r JOIN hk_tokens t ON t.id = r.token_id"
                                " WHERE r.business_id = ? AND substr(r.created_at, 1, 10) >= ? ORDER BY r.created_at DESC",
                                (business_id, day)).fetchall()
            out = []
            for r in rows:
                lines = json.loads(r["lines"])
                out.append({"id": r["id"], "token": r["number"], "name": r["name"], "tests": r["tests"],
                            "follow_up": r["follow_up"], "plan_id": r["plan_id"],
                            "lines": [{**ln, "stock": self._stock(conn, business_id, ln["medicine"])} for ln in lines]})
        return {"day": day, "prescriptions": out}

    # ------------------------------------------------------------------ the patient's own history
    def history(self, user: str) -> Dict[str, Any]:
        key = _phone(user)
        with self.store._connect() as conn:
            tokens = [dict(r) for r in conn.execute(
                "SELECT t.id, t.business_id, b.name AS hospital, t.day, t.number, t.complaint, t.department, t.status,"
                " d.name AS doctor FROM hk_tokens t JOIN pos_businesses b ON b.id = t.business_id"
                " LEFT JOIN hk_doctors d ON d.id = t.doctor_id WHERE (t.customer_user = ? OR (? != '' AND t.phone = ?))"
                " ORDER BY t.created_at DESC, t.rowid DESC LIMIT 50", (user, key, key))]
            rx = {r["token_id"]: {"lines": json.loads(r["lines"]), "tests": r["tests"], "follow_up": r["follow_up"],
                                  "plan_id": r["plan_id"]}
                  for r in conn.execute("SELECT * FROM hk_prescriptions WHERE ? != '' AND phone = ?", (key, key))}
        for t in tokens:
            t["prescription"] = rx.get(t["id"])
        return {"visits": tokens}

    def delete_user(self, user: str) -> int:
        key = _phone(user)
        with self.store._tx() as conn:
            n = conn.execute("UPDATE hk_tokens SET phone = '', customer_user = '', name = '—' WHERE customer_user = ?"
                             " OR (? != '' AND phone = ?)", (user, key, key)).rowcount
            conn.execute("UPDATE hk_prescriptions SET phone = '' WHERE ? != '' AND phone = ?", (key, key))
            conn.execute("DELETE FROM hk_patients WHERE ? != '' AND phone = ?", (key, key))
        return n
