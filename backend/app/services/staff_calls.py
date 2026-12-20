"""Staff seller calls (owner 2026-12-20 "స్టాఫ్ కాల్ కట్టు"; design docs/designs/staff-seller-calls, section 7 binding).

No ASKODOX seller has what a real buyer searched for, but Google shows nearby shops with a phone: ASKODOX staff
get ONE task (item + area a day) with up to 3 of those shops, a short Telugu script, and one-tap call buttons. The
staff member dials from their own phone (never an automatic call, SMS or WhatsApp from the server) and answers
"joined?" with yes / no. A joined shop gets the buyer's request as a normal ASKODOX lead; the buyer's contact is
shared only through the existing consent flow. Staff never see the buyer's name or number.
"""
from __future__ import annotations

import json
import os
import re
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional, Tuple

IST = timezone(timedelta(hours=5, minutes=30))
SHOPS_PER_TASK = 3
TASKS_A_DAY = 30
BUYER_TASKS_A_DAY = 3
NO_ANSWER_RETRY = timedelta(hours=20)
MAX_TRIES = 3
PENDING_DAYS = 7
KEEP_PLACE_DAYS = 30  # Google Places: names / phones / addresses are not kept longer than 30 days
PUSH_HOURS = (8, 21)
CALL_HOURS = (10, 19)
OUTCOMES = ("joined", "not_interested", "no_answer", "wrong_number")
FINAL = ("joined", "not_interested", "wrong_number")  # a shop with one of these is never called again by this path
ROLE_ORDER = ("seller_support", "demand_staff", "supervisor", "admin")

_OUR_SEGMENTS = {"registered", "individual", "ondc"}
_OUR_SOURCES = {"interest", "registered", "ondc"}
_SERVICE_WORDS = re.compile(r"\b(repair|service|servicing|plumber|electrician|carpenter|painter|tutor|tuition|"
                            r"driver|cleaning|cleaner|mechanic|technician|salon|cook|catering|maid)\b|రిపేర్|సర్వీస్|"
                            r"ప్లంబర్|ఎలక్ట్రీషియన్|ట్యూషన్|డ్రైవర్", re.I)


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _day(now: Optional[datetime] = None) -> str:
    return (now or _now()).astimezone(IST).strftime("%Y-%m-%d")


def _norm(text: Any) -> str:
    return " ".join(re.sub(r"[^\w\s]", " ", str(text or "").lower()).split())[:60]


def _ensure(db) -> None:
    db.execute("CREATE TABLE IF NOT EXISTS staff_call_days (key TEXT PRIMARY KEY, user_id TEXT NOT NULL, day TEXT NOT"
               " NULL, task_id TEXT, at TEXT NOT NULL)")
    db.execute("CREATE TABLE IF NOT EXISTS staff_call_shops (place_id TEXT PRIMARY KEY, tries INTEGER NOT NULL DEFAULT"
               " 0, outcome TEXT, outcome_at TEXT, last_task_at TEXT, task_id TEXT, staff_id TEXT)")
    db.execute("CREATE TABLE IF NOT EXISTS staff_call_pending (task_id TEXT NOT NULL, place_id TEXT NOT NULL, phone_key"
               " TEXT NOT NULL, deal_id INTEGER NOT NULL, staff_id TEXT NOT NULL, at TEXT NOT NULL, done_at TEXT,"
               " PRIMARY KEY (task_id, place_id))")
    db.execute("CREATE TABLE IF NOT EXISTS staff_call_scrubbed (task_id TEXT PRIMARY KEY, at TEXT NOT NULL)")


# ------------------------------------------------------------------------------------------------- who / when ---
def flag_on(container) -> bool:
    try:
        from app.api.routes.universal_deals import _result_flags

        return bool(_result_flags(container).get("staff.seller_calls", True))
    except Exception:
        return True


def _staff_or_tester(container, user_id: str) -> bool:
    try:
        from app.api.routes.command_center import command_center

        if command_center(container).staff_by_app_user(user_id):
            return True
        from app.services.test_runs import TestRunsStore

        return bool(TestRunsStore(container.settings.database_path).is_tester(user_id))
    except Exception:
        return True  # unsure = no task (never send staff to real shops for a test)


def place_id_of(row: Dict[str, Any]) -> str:
    """Google's place id from a nearby row ("external-<place_id>"); '' for a row Google gave no id."""
    raw = str(row.get("id") or "")
    pid = raw.removeprefix("external-") if raw.startswith("external-") else ""
    return "" if (not pid or pid.isdigit()) else pid


def our_seller_shown(matches: List[Dict[str, Any]]) -> bool:
    for m in matches:
        if m.get("demo"):
            continue
        if str(m.get("segment") or "") in _OUR_SEGMENTS or str(m.get("match_source") or "") in _OUR_SOURCES:
            return True
    return False


def callable_rows(matches: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    rows = [m for m in matches if str(m.get("source") or m.get("match_source") or "") == "external"
            and str(m.get("phone") or "").strip() and place_id_of(m)]
    return sorted(rows, key=lambda m: m.get("distance_km") if m.get("distance_km") is not None else 999)


def _eligible(db, pid: str, now: datetime) -> bool:
    row = db.fetchone("SELECT tries, outcome, outcome_at, last_task_at FROM staff_call_shops WHERE place_id = ?",
                      (pid,))
    if row is None:
        return True
    if row["outcome"] in FINAL:
        return False
    if row["outcome"] is None and row["last_task_at"]:
        return False  # already in a task that nobody answered yet
    if row["outcome"] == "no_answer":
        if int(row["tries"] or 0) >= MAX_TRIES:
            return False
        try:
            return now - datetime.fromisoformat(row["outcome_at"]) >= NO_ANSWER_RETRY
        except (TypeError, ValueError):
            return False
    return True


def script(item: str, area: str, *, service: bool) -> str:
    sells = "ఈ పని చేస్తుంటే" if service else "మీ దగ్గర ఇది ఉంటే"
    where = f"{area} దగ్గర" if area else "మీ దగ్గర్లో"
    return (f"నమస్తే, నేను ASKODOX యాప్ నుంచి మాట్లాడుతున్నాను. {where} ఒకరు మా యాప్‌లో '{item}' కావాలి అని అడిగారు. "
            f"మీ నంబర్ Google లో చూశాము. మీరు {sells}, ASKODOX లో చేరడం ఫ్రీ. చేరితే ఈ కస్టమర్ అడిగింది మీకు "
            "నేరుగా వస్తుంది. వద్దంటే మళ్ళీ కాల్ చేయము.")


def _role(container) -> str:
    """Who gets the calls: env ASKODOX_STAFF_CALL_ROLE, else the first role that has an active staff member."""
    wanted = os.getenv("ASKODOX_STAFF_CALL_ROLE", "").strip()
    try:
        from app.api.routes.command_center import command_center

        staff = [s for s in command_center(container).list_staff() if s.get("active")]
    except Exception:
        staff = []
    roles = {str(s.get("role") or "").lower() for s in staff}
    for role in ((wanted,) if wanted else ()) + ROLE_ORDER:
        if role and role in roles:
            return role
    return wanted or ROLE_ORDER[0]


# ------------------------------------------------------------------------------------------------------ queue ---
def maybe_queue(container, demand: Dict[str, Any], matches: List[Dict[str, Any]], *,
                now: Optional[datetime] = None, push: bool = True) -> Optional[Dict[str, Any]]:
    """One task for item + area a day when no ASKODOX seller has it and Google shows shops with a phone."""
    now = now or _now()
    if str(demand.get("side") or "NEED").upper() != "NEED" or str(demand.get("status") or "ACTIVE").upper() != "ACTIVE":
        return None
    if our_seller_shown(matches):
        return None
    rows = callable_rows(matches)
    if not rows:
        return None
    from app.repositories.universal_demand_repository import UniversalDemandRepository
    from app.services.nothing_found import is_health, clean_subject

    buyer = str(demand.get("user_id") or "")
    item = clean_subject(demand.get("subject"))
    if not item or not buyer.startswith("app-") or UniversalDemandRepository.is_test_record(demand):
        return None
    if is_health(item, demand) or not flag_on(container) or _staff_or_tester(container, buyer):
        return None
    from app.services.talk_moderation import mask_words

    if mask_words(item)[1]:
        return None  # rude words are never read out to a shop
    db = container.database
    _ensure(db)
    day = _day(now)
    area = str(demand.get("location_text") or "").split(",")[0].strip()[:40]
    key = f"call:{_norm(item)}:{_norm(area)}:{day}"
    if db.fetchone("SELECT 1 FROM staff_call_days WHERE key = ?", (key,)) is not None:
        return None
    if int(db.fetchone("SELECT COUNT(*) AS n FROM staff_call_days WHERE day = ?", (day,))["n"]) >= TASKS_A_DAY:
        return None
    if int(db.fetchone("SELECT COUNT(*) AS n FROM staff_call_days WHERE day = ? AND user_id = ?",
                       (day, buyer))["n"]) >= BUYER_TASKS_A_DAY:
        return None
    shops = []
    for row in rows:
        pid = place_id_of(row)
        if _eligible(db, pid, now):
            km = row.get("distance_km")
            shops.append({"place_id": pid, "name": str(row.get("title") or "")[:80],
                          "phone": str(row.get("phone") or ""), "address": str(row.get("subtitle") or "")[:120],
                          "km": round(float(km), 1) if km is not None else None,
                          "maps": str(row.get("destination_url") or "")})
        if len(shops) >= SHOPS_PER_TASK:
            break
    if not shops:
        return None
    # The unique day key claims the task (two searches at once never make two tasks).
    cur = db.execute("INSERT OR IGNORE INTO staff_call_days (key, user_id, day, at) VALUES (?, ?, ?, ?)",
                     (key, buyer, day, now.isoformat()))
    if not cur.rowcount:
        return None
    service = bool(_SERVICE_WORDS.search(item))
    data = {
        "title": f"షాప్‌లకు కాల్: {item}" + (f" ({area})" if area else ""),
        "kind": "seller_call",
        "why": "ఒక కస్టమర్ ఇది వెతికారు, ASKODOX లో ఇంకా ఎవరూ అమ్మడం లేదు. Google లో దగ్గర్లో ఉన్న షాప్‌లు ఇవి.",
        "expected_action": "ఒక్కో షాప్‌కి 📞 నొక్కి ఫోన్ చేయండి, క్రింది మాటలు చదవండి, తర్వాత 'చేరారా?' కి జవాబు ఇవ్వండి."
                           " ఉదయం 10 నుంచి సాయంత్రం 7 లోపు మాత్రమే కాల్ చేయండి.",
        "priority": "normal",
        "assignee_role": _role(container),
        "region": area,
        "dedupe_key": key,
        "evidence": {"deal_id": int(demand["id"]), "item": item, "area": area, "service": service,
                     "script": script(item, area, service=service), "shops": shops},
    }
    try:
        from app.api.routes.platform import platform

        record = platform(container).resources.create("staff_tasks", data, actor="system:staff_calls")
    except Exception:
        db.execute("DELETE FROM staff_call_days WHERE key = ?", (key,))
        return None
    db.execute("UPDATE staff_call_days SET task_id = ? WHERE key = ?", (record["id"], key))
    for shop in shops:
        db.execute("INSERT INTO staff_call_shops (place_id, last_task_at, task_id) VALUES (?, ?, ?) ON CONFLICT(place_id)"
                   " DO UPDATE SET last_task_at = excluded.last_task_at, task_id = excluded.task_id, outcome = NULL",
                   (shop["place_id"], now.isoformat(), record["id"]))
    hour = now.astimezone(IST).hour
    if push and PUSH_HOURS[0] <= hour < PUSH_HOURS[1]:
        try:
            from app.api.routes.staff_workspace import alert_new_task

            alert_new_task(container, record)
        except Exception:
            pass
    return record


# ----------------------------------------------------------------------------------------------------- results ---
class CallError(Exception):
    def __init__(self, status: int, detail: str) -> None:
        super().__init__(detail)
        self.status = status
        self.detail = detail


def _digits(raw: Any) -> str:
    digits = re.sub(r"\D", "", str(raw or ""))
    if len(digits) == 12 and digits.startswith("91"):
        digits = digits[2:]
    if len(digits) == 11 and digits.startswith("0"):
        digits = digits[1:]
    return digits if len(digits) == 10 else ""


def account_for_phone(container, raw: Any) -> str:
    from app.services.app_calls import callee_for_phone

    digits = _digits(raw)
    if not digits:
        return ""
    conn = sqlite3.connect(container.settings.database_path)
    conn.row_factory = sqlite3.Row
    try:
        return callee_for_phone(conn, digits)
    finally:
        conn.close()


def send_lead(container, deal_id: int, seller: str, *, notify=None) -> bool:
    """The buyer's request as a normal lead (status SENT, so "I can do this" works). False if the deal is gone."""
    demand = container.universal_demand_repository.get(deal_id)
    if (not demand or str(demand.get("status") or "ACTIVE").upper() != "ACTIVE"
            or str(demand.get("user_id") or "") == seller):
        return False
    from app.services.nothing_found import lead_message

    repo = container.universal_notification_repository
    lead_id = repo.reserve_notification(deal_id, str(demand.get("user_id") or ""), seller, 1, None, None,
                                        lead_message(demand))
    if lead_id is None:  # already a row for this shop: make sure it can answer
        row = container.database.fetchone("SELECT id, status FROM universal_notifications WHERE request_id = ? AND"
                                          " target_user_id = ?", (deal_id, seller))
        if row is None:
            return False
        if row["status"] != "SENT":
            repo.mark_sent(row["id"], f"staffcall:{deal_id}:{seller}")
    else:
        repo.mark_sent(lead_id, f"staffcall:{deal_id}:{seller}")
    if notify is not None:
        try:
            item = str(demand.get("subject") or "")[:60]
            notify(seller, title="ఒకరికి ఇది కావాలి / Someone wants this", body=item, route="/updates",
                   event_key=f"order:staffcall-{deal_id}-{seller}:request")
        except Exception:
            pass
    return True


def record_result(container, task: Dict[str, Any], place_id: str, outcome: str, *, staff_id: str,
                  phone: str = "", notify=None, now: Optional[datetime] = None) -> Dict[str, Any]:
    """Staff's answer for one shop of a seller_call task."""
    now = now or _now()
    data = task.get("data") or {}
    evidence = data.get("evidence") or {}
    if data.get("kind") != "seller_call":
        raise CallError(404, "not a call task")
    shop = next((s for s in evidence.get("shops") or [] if s.get("place_id") == place_id), None)
    if shop is None:
        raise CallError(404, "this shop is not in this task")
    if outcome not in OUTCOMES:
        raise CallError(422, "outcome must be joined, not_interested, no_answer or wrong_number")
    db = container.database
    _ensure(db)
    result: Dict[str, Any] = {"place_id": place_id, "outcome": outcome}
    if outcome == "joined":
        digits = _digits(phone or shop.get("phone"))
        if not digits:
            raise CallError(422, "the shop's 10-digit mobile number is needed")
        seller = account_for_phone(container, digits)
        deal_id = int(evidence.get("deal_id") or 0)
        if seller:
            result["lead_sent"] = send_lead(container, deal_id, seller, notify=notify)
        else:
            db.execute("INSERT OR REPLACE INTO staff_call_pending (task_id, place_id, phone_key, deal_id, staff_id, at,"
                       " done_at) VALUES (?, ?, ?, ?, ?, ?, NULL)", (task["id"], place_id, digits, deal_id, staff_id,
                                                                     now.isoformat()))
            result["pending"] = True  # sent by itself once that number signs in to ASKODOX (within 7 days)
    db.execute("INSERT INTO staff_call_shops (place_id, tries, outcome, outcome_at, task_id, staff_id) VALUES"
               " (?, 1, ?, ?, ?, ?) ON CONFLICT(place_id) DO UPDATE SET tries = staff_call_shops.tries + 1,"
               " outcome = excluded.outcome, outcome_at = excluded.outcome_at, task_id = excluded.task_id,"
               " staff_id = excluded.staff_id", (place_id, outcome, now.isoformat(), task["id"], staff_id))
    answered = {r["place_id"]: r["outcome"] for r in db.fetchall(
        "SELECT place_id, outcome FROM staff_call_shops WHERE task_id = ?", (task["id"],))}
    result["task_done"] = all(answered.get(s["place_id"]) for s in evidence.get("shops") or [])
    result["answers"] = answered
    return result


def answers_for(container, task_id: str) -> Dict[str, str]:
    db = container.database
    _ensure(db)
    return {r["place_id"]: r["outcome"] for r in db.fetchall(
        "SELECT place_id, outcome FROM staff_call_shops WHERE task_id = ? AND outcome IS NOT NULL", (task_id,))}


def tick(container, *, notify=None, now: Optional[datetime] = None) -> int:
    """Joined shops that signed in to ASKODOX later get the buyer's request (every few minutes, 7 days)."""
    now = now or _now()
    db = container.database
    _ensure(db)
    sent = 0
    since = (now - timedelta(days=PENDING_DAYS)).isoformat()
    for row in db.fetchall("SELECT task_id, place_id, phone_key, deal_id FROM staff_call_pending WHERE done_at IS NULL"
                           " AND at >= ?", (since,)):
        seller = account_for_phone(container, row["phone_key"])
        if not seller:
            continue
        if send_lead(container, int(row["deal_id"]), seller, notify=notify):
            sent += 1
        db.execute("UPDATE staff_call_pending SET done_at = ? WHERE task_id = ? AND place_id = ?",
                   (now.isoformat(), row["task_id"], row["place_id"]))
    scrub_old(container, now=now)
    return sent


def scrub_old(container, *, now: Optional[datetime] = None) -> int:
    """After 30 days a task keeps only Google's place ids (Places terms): shop names, phones and addresses go."""
    now = now or _now()
    db = container.database
    _ensure(db)
    before = (now - timedelta(days=KEEP_PLACE_DAYS)).isoformat()
    done = 0
    for row in db.fetchall("SELECT d.task_id FROM staff_call_days d LEFT JOIN staff_call_scrubbed s ON s.task_id ="
                           " d.task_id WHERE d.task_id IS NOT NULL AND d.at < ? AND s.task_id IS NULL LIMIT 50",
                           (before,)):
        task_id = row["task_id"]
        try:
            from app.api.routes.platform import platform

            service = platform(container).resources
            task = service.get("staff_tasks", task_id)
            evidence = dict((task.get("data") or {}).get("evidence") or {})
            evidence["shops"] = [{"place_id": s.get("place_id"), "name": "", "phone": "", "address": "",
                                  "km": s.get("km"), "maps": ""} for s in evidence.get("shops") or []]
            service.update("staff_tasks", task_id, {"evidence": evidence}, actor="system:staff_calls")
        except KeyError:
            pass  # task deleted: nothing left to scrub
        except Exception:
            continue
        db.execute("INSERT OR IGNORE INTO staff_call_scrubbed (task_id, at) VALUES (?, ?)", (task_id, now.isoformat()))
        done += 1
    return done


def evidence_json(task: Dict[str, Any]) -> str:
    return json.dumps((task.get("data") or {}).get("evidence") or {}, ensure_ascii=False)
