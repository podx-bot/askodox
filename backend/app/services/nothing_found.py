"""When a chat search finds nothing to buy (owner 2026-12-20 "కట్టు"; design docs/designs/nothing-found section 8).

Two helpers, both on the person's own yes in the chat card:

* ``similar_names`` -- up to three closest items / services to search instead (one small model call, cached in the
  database). Never for health asks: a model "substitute" for a medicine is unsafe (8.2).
* ``ask_sellers`` -- tell nearby ASKODOX shops that "someone near <area> wants <subject>": shops whose online listing
  names it, shops that BILL it (their POS items), then shops whose kind fits. Subject + area only, never the buyer's
  name or phone; the existing interest -> buyer consent -> contact flow is unchanged (8.6).
"""
from __future__ import annotations

import concurrent.futures
import json
import re
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple
from app.services.ai_usage_meter import carry

LANGS = ("en", "te", "hi", "ta", "kn", "ml", "mr", "bn", "gu", "or", "pa")
LANG_NAMES = {"en": "English", "te": "Telugu", "hi": "Hindi", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam",
              "mr": "Marathi", "bn": "Bengali", "gu": "Gujarati", "or": "Odia", "pa": "Punjabi"}
MAX_NAMES = 3
NAME_KEEP_DAYS = 30
EMPTY_KEEP_DAYS = 1
MODEL_WAIT_SECONDS = 8.0
NEAR_KM = 15.0
MAX_TARGETS = 25
BUYER_ASKS_A_DAY = 5
SHOP_WANTS_A_DAY = 10
PUSH_HOURS = (8, 21)  # India time; a lead outside these hours is saved without a push
IST = timezone(timedelta(hours=5, minutes=30))

_HEALTH = re.compile(r"\b(medicine|medicines|tablet|tablets|syrup|capsule|injection|ointment|drug|drugs|"
                     r"prescription|antibiotic)\b|మందు|మాత్ర|సిరప్|ఇంజక్షన్|दवा|दवाई|गोली|सिरप", re.I)

# Strict domain -> POS shop kinds (pos_store.TEMPLATES). No wide fallback: nothing matched = no kind targets.
DOMAIN_TEMPLATES: Dict[str, Tuple[str, ...]] = {
    "ONDC:RET10": ("kirana", "supermarket", "general", "wholesale", "vegetables"),
    "ONDC:RET11": ("restaurant", "bakery"),
    "ONDC:RET12": ("clothing",),
    "ONDC:RET13": ("general", "supermarket", "pharmacy"),
    "ONDC:RET14": ("electronics", "repair"),
    "ONDC:RET15": ("electronics",),
    "ONDC:RET16": ("general", "hardware", "supermarket"),
    "ONDC:RET17": ("general", "stationery"),
    "ONDC:RET18": ("vegetables", "hardware"),
    "ONDC:RET19": ("pharmacy",),
    "ONDC:RET1A": ("hardware", "repair"),
    "ONDC:RET1B": ("hardware",),
    "ONDC:RET1C": ("hardware", "wholesale"),
    "ONDC:RET1D": ("hardware",),
}
WORD_TEMPLATES: Tuple[Tuple[re.Pattern, Tuple[str, ...]], ...] = (
    (re.compile(r"\b(meat|chicken|mutton|fish|prawns?|eggs?)\b|చికెన్|మటన్|చేప|రొయ్య|గుడ్డు|मांस|मुर्गा|मछली", re.I),
     ("meat_fish",)),
    (re.compile(r"\b(gold|silver|jewel+ery|jewelry|ring|chain|bangles?)\b|నగ|బంగారం|వెండి|गहने|सोना", re.I),
     ("jewellery",)),
    (re.compile(r"\b(books?|pens?|pencils?|notebooks?|stationery)\b|పుస్తక|పెన్|किताब", re.I), ("stationery",)),
    (re.compile(r"\b(haircut|salon|parlour|parlor|facial|waxing|threading)\b|సెలూన్|కటింగ్|पार्लर", re.I), ("salon",)),
    (re.compile(r"\b(repair|service|servicing|fix|fixing)\b|రిపేర్|सर्विस|मरम्मत", re.I), ("repair",)),
    (re.compile(r"\b(vegetables?|fruits?|onions?|tomato(es)?|potato(es)?)\b|కూరగాయ|పండ్లు|उल्ली|सब्जी", re.I),
     ("vegetables", "kirana")),
)


def _now() -> datetime:
    return datetime.now(timezone.utc)


def is_health(subject: str, demand: Optional[Dict[str, Any]] = None) -> bool:
    if _HEALTH.search(subject or ""):
        return True
    from app.services.ondc import domains

    return "ONDC:RET19" in domains.pick({**(demand or {}), "subject": subject}, strict=True)


# ------------------------------------------------------------------------------------------------ similar names ---
def _ensure(db) -> None:
    db.execute("CREATE TABLE IF NOT EXISTS similar_item_names (key TEXT PRIMARY KEY, names TEXT NOT NULL,"
               " at TEXT NOT NULL)")
    db.execute("CREATE TABLE IF NOT EXISTS want_asks (deal_id INTEGER PRIMARY KEY, user_id TEXT NOT NULL,"
               " at TEXT NOT NULL, sent INTEGER NOT NULL DEFAULT 0)")


def clean_subject(subject: Any) -> str:
    return " ".join(str(subject or "").split())[:80]


def parse_names(text: str, subject: str) -> List[str]:
    """Model lines -> up to three plain names (bullets, numbers, quotes, links, junk dropped)."""
    out: List[str] = []
    seen = {subject.casefold().strip()}
    for line in str(text or "").splitlines():
        name = re.sub(r"^\s*(?:[-*•·]|\d+[.)])\s*", "", line).strip().strip("\"'`“”‘’.,;:").strip()
        if not name or len(name) > 40 or "http" in name.lower() or "www." in name.lower() or "/" in name:
            continue
        if not re.search(r"[^\W\d_]", name):  # digits / symbols only
            continue
        if name.casefold() in seen:
            continue
        seen.add(name.casefold())
        out.append(name)
        if len(out) >= MAX_NAMES:
            break
    return out


def _prompt(subject: str, lang: str) -> str:
    return (
        "A customer in India searched a shopping app for this and NOTHING was found to buy:\n"
        f"{subject}\n\n"
        f"Give up to 3 closest similar items or services that ordinary shops in India sell and that could do the "
        f"same job. Write them in {LANG_NAMES.get(lang, 'English')}. One per line, only the name (max 5 words). "
        "No brands you are unsure of, no prices, no numbers, no links, no explanation. If nothing is truly similar, "
        "answer with nothing."
    )


def similar_names(container, subject: str, lang: str = "en", *,
                  write_text: Optional[Callable[[str], str]] = None) -> Dict[str, Any]:
    subject = clean_subject(subject)
    lang = lang if lang in LANGS else "en"
    if is_health(subject):
        return {"for": subject, "names": [], "skip": "health"}
    db = container.database
    _ensure(db)
    key = f"{lang}|{subject.casefold()}"
    row = db.fetchone("SELECT names, at FROM similar_item_names WHERE key = ?", (key,))
    if row is not None:
        try:
            names = list(json.loads(row["names"]) or [])
            age = _now() - datetime.fromisoformat(row["at"])
            if age < timedelta(days=NAME_KEEP_DAYS if names else EMPTY_KEEP_DAYS):
                from app.services import external_call_budget

                external_call_budget._bump("similar_items", "cache_hits")
                return {"for": subject, "names": names[:MAX_NAMES], "cached": True}
        except (TypeError, ValueError):
            pass
    write = write_text
    if write is None:
        ai = getattr(container, "universal_ai_assistant_service", None)
        if ai is None or not callable(getattr(ai, "write_text", None)):
            return {"for": subject, "names": []}
        write = lambda prompt: ai.write_text(prompt, max_tokens=120)  # noqa: E731
    from app.services import external_call_budget

    pool = concurrent.futures.ThreadPoolExecutor(max_workers=1)
    try:
        future = pool.submit(carry(write), _prompt(subject, lang))
        text = future.result(timeout=MODEL_WAIT_SECONDS)
    except concurrent.futures.TimeoutError:
        external_call_budget._bump("similar_items", "errors")
        return {"for": subject, "names": [], "late": True}  # late: not cached, the next ask tries again
    except Exception:
        external_call_budget._bump("similar_items", "errors")
        return {"for": subject, "names": []}
    finally:
        pool.shutdown(wait=False)
    external_call_budget._bump("similar_items", "calls")
    names = parse_names(text, subject)
    db.execute("INSERT INTO similar_item_names (key, names, at) VALUES (?, ?, ?) ON CONFLICT(key) DO UPDATE SET"
               " names = excluded.names, at = excluded.at", (key, json.dumps(names, ensure_ascii=False),
                                                           _now().isoformat()))
    return {"for": subject, "names": names}


# -------------------------------------------------------------------------------------------------- ask sellers ---
def _tokens(text: Any) -> set:
    from app.services.universal_external_result_service import _tokens as tokens

    return tokens(str(text or ""))


def templates_for(demand: Dict[str, Any]) -> List[str]:
    """Shop kinds that may stock the ask: strict domain match + word lists. [] = no kind targets."""
    from app.services.ondc import domains

    subject = str(demand.get("subject") or "")
    picked: List[str] = []
    for code in domains.pick(demand, strict=True):
        for kind in DOMAIN_TEMPLATES.get(code, ()):
            if kind not in picked:
                picked.append(kind)
    for pattern, kinds in WORD_TEMPLATES:
        if pattern.search(subject):
            for kind in kinds:
                if kind not in picked:
                    picked.append(kind)
    return picked


def _area_label(demand: Dict[str, Any]) -> str:
    place = str(demand.get("location_text") or "").split(",")[0].strip()
    return place[:40]


def lead_message(demand: Dict[str, Any]) -> str:
    subject = clean_subject(demand.get("subject"))
    area = _area_label(demand)
    if area:
        return f"ASKODOX: {area} దగ్గర ఒకరికి '{subject}' కావాలి / Someone near {area} wants '{subject}'"
    return f"ASKODOX: దగ్గర్లో ఒకరికి '{subject}' కావాలి / Someone nearby wants '{subject}'"


def _pos(container):
    from app.services.pos_store import PosStore

    store = getattr(container, "pos_store", None)
    if store is None:
        store = PosStore(container.settings.database_path)
        try:
            container.pos_store = store
        except Exception:
            pass
    return store


def _point(lat: Any, lon: Any) -> Optional[Tuple[float, float]]:
    try:
        a, b = float(lat), float(lon)
    except (TypeError, ValueError):
        return None
    if not (-90 <= a <= 90 and -180 <= b <= 180) or (a, b) == (0.0, 0.0):
        return None
    return a, b


def _pins(store, ids: List[str]) -> Dict[str, Tuple[float, float]]:
    """Map pins the owners set in their shop profile (same reading as PosFrontDesk.shop_pins)."""
    pins: Dict[str, Tuple[float, float]] = {}
    if not ids:
        return pins
    try:
        with store._connect() as conn:
            marks = ",".join("?" for _ in ids)
            for r in conn.execute(f"SELECT business_id, data FROM shop_profiles WHERE business_id IN ({marks})", ids):
                try:
                    data = json.loads(r["data"] or "{}")
                except ValueError:
                    continue
                point = _point(data.get("lat"), data.get("lng"))
                if point is not None:
                    pins[r["business_id"]] = point
    except sqlite3.Error:
        return {}
    return pins


def shop_targets(container, demand: Dict[str, Any], requester: str) -> List[Dict[str, Any]]:
    """Open ASKODOX POS shops near the ask that bill it (b) or whose kind fits (c); nearest first, b before c."""
    from app.services.notice_broadcast import distance_km
    from app.services.universal_external_result_service import relevant_to

    store = _pos(container)
    kinds = templates_for(demand)
    subject = str(demand.get("subject") or "")
    here = _point(demand.get("latitude"), demand.get("longitude"))
    place_tokens = _tokens(demand.get("location_text"))
    if here is None and not place_tokens:
        return []
    try:
        with store._connect() as conn:
            shops = [dict(r) for r in conn.execute(
                "SELECT id, owner_user_id, name, address, template FROM pos_businesses"
                " WHERE COALESCE(status, 'open') = 'open' AND owner_user_id LIKE 'app-%' AND owner_user_id != ?",
                (requester,))]
            billed: set = set()
            if shops:
                rows = conn.execute("SELECT business_id, name, name_te FROM pos_products WHERE active = 1")
                for r in rows:
                    if r["business_id"] not in billed and relevant_to(subject, r["name"], r["name_te"] or ""):
                        billed.add(r["business_id"])
    except sqlite3.Error:
        return []
    pins = _pins(store, [s["id"] for s in shops])
    picked: List[Dict[str, Any]] = []
    for shop in shops:
        why = "bills" if shop["id"] in billed else ("kind" if shop["template"] in kinds else "")
        if not why:
            continue
        pin = pins.get(shop["id"])
        km: Optional[float] = None
        if here is not None and pin is not None:
            km = distance_km(here[0], here[1], pin[0], pin[1])
            if km > NEAR_KM:
                continue
        elif not (place_tokens and place_tokens & _tokens(shop["address"])):
            continue
        picked.append({"user_id": shop["owner_user_id"], "business_id": shop["id"], "why": why,
                       "km": round(km, 1) if km is not None else None})
    picked.sort(key=lambda t: (t["why"] != "bills", t["km"] if t["km"] is not None else NEAR_KM))
    return picked


def _today_start_utc() -> str:
    day = datetime.now(IST).replace(hour=0, minute=0, second=0, microsecond=0)
    return day.astimezone(timezone.utc).isoformat()


class AskError(Exception):
    def __init__(self, status: int, detail: str) -> None:
        super().__init__(detail)
        self.status = status
        self.detail = detail


def _push_hours(now: Optional[datetime] = None) -> bool:
    hour = (now or datetime.now(IST)).astimezone(IST).hour
    return PUSH_HOURS[0] <= hour < PUSH_HOURS[1]


def ask_sellers(container, demand: Dict[str, Any], caller: str, *,
                notify: Optional[Callable[..., None]] = None, now: Optional[datetime] = None) -> Dict[str, Any]:
    """Send "someone near <area> wants <subject>" leads. Idempotent per deal; caps per buyer and per shop."""
    from app.services.app_demand_broadcast import candidate_providers

    deal_id = int(demand["id"])
    db = container.database
    _ensure(db)
    repo = container.universal_notification_repository
    told_before = {str(r["target_user_id"]) for r in db.fetchall(
        "SELECT target_user_id FROM universal_notifications WHERE request_id = ? AND status = 'SENT'", (deal_id,))}
    done = db.fetchone("SELECT sent FROM want_asks WHERE deal_id = ?", (deal_id,))
    if done is not None:
        return {"sent": 0, "already": len(told_before), "shops": len(told_before), "repeat": True}
    since = _today_start_utc()
    asked_today = db.fetchone("SELECT COUNT(*) AS n FROM want_asks WHERE user_id = ? AND at >= ?", (caller, since))
    if asked_today is not None and int(asked_today["n"]) >= BUYER_ASKS_A_DAY:
        raise AskError(429, "ask_limit")
    targets: List[Dict[str, Any]] = []
    seen = set(told_before) | {caller}
    catalog = getattr(container, "product_catalog_repository", None)
    if catalog is not None:
        for t in candidate_providers(catalog, demand):
            if t["user_id"] not in seen:
                seen.add(t["user_id"])
                targets.append({"user_id": t["user_id"], "km": None})
    for t in shop_targets(container, demand, caller):
        if t["user_id"] not in seen:
            seen.add(t["user_id"])
            targets.append(t)
    message = lead_message(demand)
    area = _area_label(demand)
    subject = clean_subject(demand.get("subject"))
    sent = 0
    for target in targets:
        if sent >= MAX_TARGETS:
            break
        seller = target["user_id"]
        shop_today = db.fetchone(
            "SELECT COUNT(*) AS n FROM universal_notifications WHERE target_user_id = ? AND created_at >= ?"
            " AND (provider_message_id LIKE 'want:%' OR provider_message_id LIKE 'staffcall:%')", (seller, since))
        if shop_today is not None and int(shop_today["n"]) >= SHOP_WANTS_A_DAY:
            continue
        lead_id = repo.reserve_notification(deal_id, caller, seller, 1, target.get("km"), None, message)
        if lead_id is None:
            continue
        repo.mark_sent(lead_id, f"want:{deal_id}:{seller}")
        sent += 1
        if notify is not None and _push_hours(now):
            try:
                notify(seller, title="ఒకరికి ఇది కావాలి / Someone wants this",
                       body=(f"{subject} · {area}" if area else subject), route="/updates",
                       event_key=f"order:want-{deal_id}-{seller}:request")
            except Exception:
                pass
    db.execute("INSERT OR IGNORE INTO want_asks (deal_id, user_id, at, sent) VALUES (?, ?, ?, ?)",
               (deal_id, caller, _now().isoformat(), sent))
    return {"sent": sent, "already": len(told_before), "shops": sent + len(told_before)}
