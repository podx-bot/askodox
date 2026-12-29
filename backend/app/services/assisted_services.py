"""Assisted service requests (owner 2026-12-04): recharge / bill requests done by a nearby SHOP, never by ASKODOX.

ONE generic engine, not recharge-only code. A "service type" (mobile prepaid, DTH, electricity, gas, water, FASTag,
broadband, postpaid ...) is DATA: its fields, its operators / billers, whether an operator lookup and a plan list apply.
Mobile + DTH have plans; the bill types are data rows that only need a number + an amount.

TEAM MODE (owner 2026-12-04, after the distributor idea): the money must always land in ONE place he controls, so
a shop with its OWN staff ("workers") takes the request itself and the user may pay the shop's UPI at once; only the
WORK moves between workers (the free one first, 2 min each, then the next; nobody left = the owner). A paid request
never moves to another shop. Outside retailers (distributor mode) get requests only when staff switch
`svc.outside_shops` on; by default only shops marked `own` serve.

Money rule: ASKODOX NEVER holds money. The user pays the SHOP's own UPI (intent with the amount and a note carrying the
request code); the shop does the recharge in its OWN commission app (Biznext retailer, JioPOS Lite, Airtel retailer
app ...) and keeps the commission. ASKODOX only carries the request, the checks and the trust rules.

Request states (``TRANSITIONS`` is the whole machine):
    created -> offered -> accepted -> paid -> done
    offered  --(no accept in 2 min, user not paid)--> offered to the next shop ("reassigned" is recorded) / expired
    accepted --(shop cannot do it, not paid)--> offered to the next shop / expired
    paid     --(shop cannot do it)--> refunded (shop says it sent the money back)
    paid / done --(user: "not received")--> disputed --(shop sends the money back)--> refunded
    disputed --(24 h, no refund)--> a STRIKE for the shop (2 = recharge service paused, 3 = hidden; admin clears)
    created / offered / accepted --(user cancels)--> cancelled

Pluggable providers (start simple, swap later without touching the flow):
    OperatorLookupProvider -- start: the Command Center prefix table + the user's confirmation (MNP: never trust a
                              prefix alone; the answer is always "guess" until the user says yes).
    PlanListProvider       -- start: the admin-curated plan table in the Command Center.

Privacy: the full number is sealed at rest (``field_crypt``), shown masked everywhere except to the shop that ACCEPTED
the request (and the user who owns it). Saved numbers and requests are deleted with the account (DPDP).
"""
from __future__ import annotations

import copy
import csv
import io
import math
import re
import secrets
import sqlite3
import time
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, Iterable, List, Optional, Protocol, Tuple

from app.database import look_first
from app.database.columns import add_column
from app.services import account_identity

IST = timezone(timedelta(hours=5, minutes=30))
FLAG = "services.assisted"

# ------------------------------------------------------------------------------------------------ data defaults ---

OPERATORS: Dict[str, Dict[str, str]] = {
    "jio": {"en": "Jio", "te": "జియో", "kind": "mobile"},
    "airtel": {"en": "Airtel", "te": "ఎయిర్‌టెల్", "kind": "mobile"},
    "vi": {"en": "Vi", "te": "Vi", "kind": "mobile"},
    "bsnl": {"en": "BSNL", "te": "BSNL", "kind": "mobile"},
    "dish_tv": {"en": "Dish TV", "te": "డిష్ టీవీ", "kind": "dth"},
    "sun_direct": {"en": "Sun Direct", "te": "సన్ డైరెక్ట్", "kind": "dth"},
    "airtel_dth": {"en": "Airtel DTH", "te": "ఎయిర్‌టెల్ DTH", "kind": "dth"},
    "tata_play": {"en": "Tata Play", "te": "టాటా ప్లే", "kind": "dth"},
    "videocon_dth": {"en": "Videocon DTH", "te": "వీడియోకాన్ DTH", "kind": "dth"},
}

# Service types: the Command Center resource ``svc_types`` overrides / extends these rows (keys are stable).
DEFAULT_SERVICE_TYPES: List[Dict[str, Any]] = [
    {"key": "mobile_prepaid", "en": "Mobile recharge (prepaid)", "te": "మొబైల్ రీఛార్జ్", "field": "mobile",
     "field_en": "Mobile number", "field_te": "మొబైల్ నంబర్", "operators": ["jio", "airtel", "vi", "bsnl"],
     "lookup": True, "plans": True, "order": 1},
    {"key": "dth", "en": "DTH recharge", "te": "DTH రీఛార్జ్", "field": "subscriber",
     "field_en": "Subscriber / customer ID", "field_te": "సబ్‌స్క్రైబర్ ID",
     "operators": ["dish_tv", "sun_direct", "airtel_dth", "tata_play", "videocon_dth"], "lookup": False,
     "plans": True, "order": 2},
    {"key": "mobile_postpaid", "en": "Postpaid bill", "te": "పోస్ట్‌పెయిడ్ బిల్", "field": "mobile",
     "field_en": "Mobile number", "field_te": "మొబైల్ నంబర్", "operators": ["jio", "airtel", "vi", "bsnl"],
     "lookup": True, "plans": False, "order": 3},
    {"key": "electricity", "en": "Electricity bill", "te": "కరెంట్ బిల్", "field": "consumer",
     "field_en": "Service / consumer number", "field_te": "సర్వీస్ నంబర్", "operators": [], "lookup": False,
     "plans": False, "order": 4},
    {"key": "gas", "en": "Gas bill / cylinder", "te": "గ్యాస్ బిల్", "field": "consumer",
     "field_en": "Consumer number", "field_te": "కన్స్యూమర్ నంబర్", "operators": [], "lookup": False,
     "plans": False, "order": 5},
    {"key": "water", "en": "Water bill", "te": "నీటి బిల్", "field": "consumer", "field_en": "Connection number",
     "field_te": "కనెక్షన్ నంబర్", "operators": [], "lookup": False, "plans": False, "order": 6},
    {"key": "fastag", "en": "FASTag recharge", "te": "FASTag రీఛార్జ్", "field": "vehicle",
     "field_en": "Vehicle number", "field_te": "వాహనం నంబర్", "operators": [], "lookup": False, "plans": False,
     "order": 7},
    {"key": "broadband", "en": "Broadband / landline bill", "te": "బ్రాడ్‌బ్యాండ్ బిల్", "field": "account",
     "field_en": "Account / phone number", "field_te": "అకౌంట్ నంబర్", "operators": ["jio", "airtel", "bsnl"],
     "lookup": False, "plans": False, "order": 8},
]

# Biznext retailer rates the owner saw on 2026-12-03 (percent of the amount). DATA: staff edit ``svc_commissions``.
DEFAULT_COMMISSIONS: Dict[str, Dict[str, float]] = {
    "jio": {"retailer_pct": 0.65, "distributor_pct": 0.0},
    "airtel": {"retailer_pct": 0.6, "distributor_pct": 0.0},
    "vi": {"retailer_pct": 3.0, "distributor_pct": 0.0},
    "bsnl": {"retailer_pct": 1.5, "distributor_pct": 0.0},
    "dish_tv": {"retailer_pct": 2.5, "distributor_pct": 0.0},
    "sun_direct": {"retailer_pct": 2.5, "distributor_pct": 0.0},
    "airtel_dth": {"retailer_pct": 2.5, "distributor_pct": 0.0},
    "tata_play": {"retailer_pct": 2.25, "distributor_pct": 0.0},
    "videocon_dth": {"retailer_pct": 2.25, "distributor_pct": 0.0},
}

# Shop recharge apps: Android package to open + Play Store fallback (per-shop setting).
RECHARGE_APPS: Dict[str, Dict[str, str]] = {
    "biznext": {"en": "Biznext retailer", "package": "com.biznext.retailer"},
    "jiopos_lite": {"en": "JioPOS Lite", "package": "com.jio.jioposlite"},
    "airtel_retailer": {"en": "Airtel Mitra", "package": "com.airtel.mitra"},
    "vi_smart_connect": {"en": "Vi Smart Connect", "package": "com.ideacellular.smartret"},
    "other": {"en": "Other app", "package": ""},
}

# Official operator pages when no shop can do it (honest hand-off, one tap).
OFFICIAL_LINKS: Dict[str, str] = {
    "jio": "https://www.jio.com/selfcare/recharge/mobility/",
    "airtel": "https://www.airtel.in/recharge-online",
    "vi": "https://www.myvi.in/prepaid/online-mobile-recharge",
    "bsnl": "https://portal.bsnl.in/myportal/quickrecharge.do",
    "dish_tv": "https://www.dishtv.in/recharge",
    "sun_direct": "https://www.sundirect.in/recharge",
    "airtel_dth": "https://www.airtel.in/dth/recharge",
    "tata_play": "https://www.tataplay.com/recharge",
    "videocon_dth": "https://www.d2h.com/recharge",
}

# Timers and trust numbers (Command Center settings; these are the built-in defaults).
SETTINGS: Dict[str, Tuple[float, float, float]] = {
    "svc.accept_seconds": (30, 900, 120),
    "svc.complete_minutes": (2, 120, 10),
    "svc.refund_hours": (1, 168, 24),
    "svc.strikes_pause": (1, 10, 2),
    "svc.strikes_hide": (1, 20, 3),
    "svc.shop_radius_km": (1, 200, 25),
    "svc.match_minutes": (5, 240, 30),
    "svc.outside_shops": (0, 1, 0),
}

FIRST_SHOP = {"seed_key": "vignesh_utility_services", "name": "Vignesh Utility Services",
              "recharge_app": "biznext", "services": ["mobile_prepaid", "dth", "mobile_postpaid"]}

STATES = ("created", "offered", "accepted", "paid", "done", "refunded", "disputed", "expired", "cancelled")
OPEN_STATES = ("created", "offered", "accepted", "paid", "disputed")
# (state, action) -> new state. Anything else is refused (409).
TRANSITIONS: Dict[Tuple[str, str], str] = {
    ("created", "send"): "offered",
    ("created", "cancel"): "cancelled",
    ("offered", "accept"): "accepted",
    ("offered", "reassign"): "offered",
    ("offered", "expire"): "expired",
    ("offered", "cancel"): "cancelled",
    ("offered", "pay"): "paid",          # team mode only (money goes to the shop, the work finds a worker)
    ("offered", "money_seen"): "paid",
    ("paid", "accept"): "paid",          # a worker takes a request that is already paid
    ("accepted", "pay"): "paid",
    ("accepted", "money_seen"): "paid",
    ("accepted", "give_up"): "offered",
    ("accepted", "expire"): "expired",
    ("accepted", "cancel"): "cancelled",
    ("paid", "done"): "done",
    ("paid", "refund"): "refunded",
    ("paid", "not_received"): "disputed",
    ("paid", "money_seen"): "paid",
    ("done", "not_received"): "disputed",
    ("done", "confirm"): "done",
    ("disputed", "refund"): "refunded",
    ("disputed", "done"): "done",
}


class ServiceError(Exception):
    def __init__(self, status: int, code: str, message: str, **extra: Any):
        super().__init__(message)
        self.status, self.code, self.message, self.extra = status, code, message, extra


def transition(state: str, action: str) -> str:
    """The one state machine. Unknown move -> ServiceError 409."""
    nxt = TRANSITIONS.get((state, action))
    if nxt is None:
        raise ServiceError(409, "bad_state", f"Cannot {action} a request that is {state}.", state=state)
    return nxt


# ------------------------------------------------------------------------------------- Command Center sources ---

_SOURCES: Dict[str, Optional[Callable[[], list]]] = {}
_SOURCE_KEYS: Dict[str, Any] = {}
_CACHE: Dict[str, Tuple[float, Any]] = {}


def set_source(resource: str, reader: Optional[Callable[[], list]], key: Any = None) -> None:
    _SOURCES[resource] = reader
    if reader is None or key is None or _SOURCE_KEYS.get(resource) != key:
        _CACHE.pop(resource, None)
    _SOURCE_KEYS[resource] = key


def _rows(resource: str) -> List[Dict[str, Any]]:
    hit = _CACHE.get(resource)
    now = time.monotonic()
    if hit is not None and now - hit[0] < 30:
        return hit[1]
    reader = _SOURCES.get(resource)
    rows: List[Dict[str, Any]] = []
    if reader is not None:
        try:
            for row in list(reader() or []):
                if row.get("archived") or str(row.get("status") or "ACTIVE").upper() != "ACTIVE":
                    continue
                rows.append(dict(row.get("data") or {}))
        except Exception:
            rows = []
    _CACHE[resource] = (now, rows)
    return rows


def _as_list(value: Any) -> List[str]:
    if isinstance(value, str):
        value = re.split(r"[\n,]", value)
    return [str(x).strip() for x in (value or []) if str(x).strip()]


def service_types() -> List[Dict[str, Any]]:
    by_key = {t["key"]: copy.deepcopy(t) for t in DEFAULT_SERVICE_TYPES}
    for data in _rows("svc_types"):
        key = re.sub(r"[^a-z0-9_]", "", str(data.get("key") or "").lower())
        if not key:
            continue
        base = by_key.get(key, {"key": key, "field": "account", "lookup": False, "plans": False, "order": 100})
        for src, dst in (("label_en", "en"), ("label_te", "te"), ("field_en", "field_en"), ("field_te", "field_te")):
            if data.get(src):
                base[dst] = str(data[src])
        if "operators" in data:
            base["operators"] = _as_list(data.get("operators"))
        for flag in ("lookup", "plans"):
            if flag in data:
                base[flag] = bool(data.get(flag))
        if data.get("order") is not None:
            base["order"] = int(data.get("order") or 0)
        base.setdefault("en", key)
        base.setdefault("te", base["en"])
        base.setdefault("operators", [])
        by_key[key] = base
    return sorted(by_key.values(), key=lambda t: (t.get("order", 100), t["key"]))


def service_type(key: str) -> Dict[str, Any]:
    for t in service_types():
        if t["key"] == key:
            return t
    raise ServiceError(400, "service", "Unknown service type.")


def commission_table() -> Dict[str, Dict[str, float]]:
    table = copy.deepcopy(DEFAULT_COMMISSIONS)
    for data in _rows("svc_commissions"):
        op = str(data.get("operator") or "").strip().lower()
        if not op:
            continue
        app = str(data.get("app") or "").strip().lower()  # blank = any app; "jio:jiopos_lite" = that app only
        table[f"{op}:{app}" if app else op] = {"retailer_pct": float(data.get("retailer_pct") or 0),
                                               "distributor_pct": float(data.get("distributor_pct") or 0)}
    return table


def seed_defaults(resources: Any) -> int:
    """Seed the commission table once (the owner's 2026-12-03 Biznext rates); never over staff edits."""
    if resources.repo.list("svc_commissions", include_archived=True):
        return 0
    for op, row in DEFAULT_COMMISSIONS.items():
        resources.create("svc_commissions", {"operator": op, "retailer_pct": row["retailer_pct"],
                                              "distributor_pct": row["distributor_pct"], "seen_on": "2026-12-03"},
                         actor="system:seed", status="ACTIVE")
    return len(DEFAULT_COMMISSIONS)


def commission(operator: str, amount_paise: int, table: Optional[Dict[str, Dict[str, float]]] = None,
               app: str = "") -> Dict[str, int]:
    """Estimated commission in paise (rounded down; an ESTIMATE -- the recharge app's own statement is the truth).
    A row for this operator + app wins (an operator's own retailer app pays differently from Biznext)."""
    rates = table if table is not None else commission_table()
    row = (rates.get(f"{operator}:{app}") if app else None) or rates.get(operator) or {}
    amount = max(0, int(amount_paise or 0))
    retailer = int(math.floor(amount * float(row.get("retailer_pct") or 0) / 100))
    distributor = int(math.floor(amount * float(row.get("distributor_pct") or 0) / 100))
    return {"retailer_paise": retailer, "distributor_paise": distributor}


def setting(key: str) -> float:
    low, high, default = SETTINGS[key]
    try:
        from app.services import platform_settings

        value = float(platform_settings.get(key, default))
    except Exception:
        value = default
    return max(low, min(high, value))


# ------------------------------------------------------------------------------------------------ providers ---

class OperatorLookupProvider(Protocol):
    name: str

    def lookup(self, number: str) -> Optional[Dict[str, Any]]:
        """{operator, circle, kind, sure} or None. ``sure`` False = ask the user to confirm (always, for a prefix)."""


class PlanListProvider(Protocol):
    name: str

    def plans(self, service: str, operator: str, circle: str, today: str) -> List[Dict[str, Any]]:
        """Plans valid TODAY: {id, operator, circle, price_paise, days, data_gb_day, data_gb_total, calls, sms, extras}."""


class PrefixTableLookup:
    """Start provider: the 4-5 digit series table (Command Center ``svc_operator_prefixes``). A GUESS only (MNP)."""
    name = "prefix_table"

    def __init__(self, rows: Optional[Callable[[], List[Dict[str, Any]]]] = None):
        self._rows = rows or (lambda: _rows("svc_operator_prefixes"))

    def lookup(self, number: str) -> Optional[Dict[str, Any]]:
        best: Optional[Dict[str, Any]] = None
        for data in self._rows():
            prefix = re.sub(r"\D", "", str(data.get("prefix") or ""))
            if prefix and number.startswith(prefix) and (best is None or len(prefix) > len(best["prefix"])):
                best = {"prefix": prefix, "operator": str(data.get("operator") or "").lower(),
                        "circle": str(data.get("circle") or "")}
        if best is None or best["operator"] not in OPERATORS:
            return None
        return {"operator": best["operator"], "circle": best["circle"], "kind": "prepaid", "sure": False,
                "source": self.name}


class TablePlanList:
    """Start provider: plans staff keep in the Command Center (``svc_plans``), each with the date it is valid till."""
    name = "plan_table"

    def __init__(self, rows: Optional[Callable[[], List[Dict[str, Any]]]] = None):
        self._rows = rows or (lambda: _rows("svc_plans"))

    def plans(self, service: str, operator: str, circle: str, today: str) -> List[Dict[str, Any]]:
        out = []
        for i, data in enumerate(self._rows()):
            if str(data.get("operator") or "").lower() != operator:
                continue
            if str(data.get("service") or "mobile_prepaid") != service:
                continue
            row_circle = str(data.get("circle") or "").strip()
            if row_circle and circle and row_circle.lower() not in ("all", "all india", circle.lower()):
                continue
            if str(data.get("valid_from") or "")[:10] > today:
                continue
            till = str(data.get("valid_till") or "")[:10]
            if till and till < today:
                continue
            price = int(round(float(data.get("price") or 0) * 100))
            if price <= 0:
                continue
            out.append({"id": str(data.get("plan_id") or f"{operator}-{price // 100}-{i}"), "operator": operator,
                        "circle": row_circle or "All", "price_paise": price, "days": int(data.get("days") or 0),
                        "data_gb_day": float(data.get("data_gb_day") or 0),
                        "data_gb_total": float(data.get("data_gb_total") or 0),
                        "calls": str(data.get("calls") or ""), "sms": str(data.get("sms") or ""),
                        "extras": str(data.get("extras") or "")})
        return sorted(out, key=lambda p: p["price_paise"])


PROVIDERS: Dict[str, Any] = {"operator_lookup": PrefixTableLookup(), "plan_list": TablePlanList()}


def use_provider(kind: str, provider: Any) -> None:
    """Swap a provider (e.g. a Biznext / operator API later) without touching the flow."""
    PROVIDERS[kind] = provider


# --------------------------------------------------------------------------------------------- pure helpers ---

def clean_number(service: Dict[str, Any], raw: Any) -> str:
    text = str(raw or "").strip()
    if service.get("field") == "mobile":
        digits = re.sub(r"\D", "", text)
        if len(digits) == 12 and digits.startswith("91"):
            digits = digits[2:]
        if len(digits) == 11 and digits.startswith("0"):
            digits = digits[1:]
        return digits if re.fullmatch(r"[6-9]\d{9}", digits) else ""
    if service.get("field") == "vehicle":
        v = re.sub(r"[^A-Z0-9]", "", text.upper())
        return v if 6 <= len(v) <= 12 else ""
    v = re.sub(r"[^A-Za-z0-9]", "", text)
    return v if 4 <= len(v) <= 24 else ""


def read_back(number: str) -> str:
    """'9876543210' -> '98765 43210' (read back in groups, then "సరేనా?")."""
    n = str(number or "")
    if len(n) == 10 and n.isdigit():
        return f"{n[:5]} {n[5:]}"
    return " ".join(n[i:i + 4] for i in range(0, len(n), 4))


def mask(number: str) -> str:
    n = str(number or "")
    return ("•" * max(0, len(n) - 4) + n[-4:]) if n else ""


def money(paise: int) -> str:
    p = int(paise or 0)
    return f"₹{p // 100}" if p % 100 == 0 else f"₹{p / 100:.2f}"


def per_day(plan: Dict[str, Any]) -> float:
    return plan["price_paise"] / max(1, int(plan.get("days") or 1))


def rank_plans(plans: List[Dict[str, Any]], *, current_price_paise: int = 0, need_gb_day: float = 0.0,
               te: bool = True) -> List[Dict[str, Any]]:
    """Three picks with a one-line reason: best fit / cheapest per day / same as now (each plan once)."""
    picks: List[Dict[str, Any]] = []
    if not plans:
        return picks
    used: set = set()

    def take(plan: Optional[Dict[str, Any]], why: str, reason: str) -> None:
        if plan is None or plan["id"] in used:
            return
        used.add(plan["id"])
        picks.append({**plan, "pick": why, "reason": reason})

    same = next((p for p in plans if current_price_paise and p["price_paise"] == current_price_paise), None)
    fitting = [p for p in plans if (p.get("data_gb_day") or 0) >= need_gb_day] if need_gb_day else list(plans)
    best = min(fitting or plans, key=lambda p: (per_day(p), -int(p.get("days") or 0)) if need_gb_day else
               (abs(int(p.get("days") or 0) - 28), per_day(p)))
    cheap = min(plans, key=per_day)
    take(best, "best_fit",
         (f"రోజుకి {best.get('data_gb_day') or 0:g} GB, {best.get('days')} రోజులు — మీ వాడకానికి సరిపోతుంది" if te else
          f"{best.get('data_gb_day') or 0:g} GB a day for {best.get('days')} day(s) fits your use"))
    take(cheap, "cheapest_per_day",
         (f"రోజుకి {money(int(per_day(cheap)))} మాత్రమే" if te else f"Only {money(int(per_day(cheap)))} a day"))
    take(same, "same_as_now", "ఇప్పుడు వాడుతున్నదే" if te else "Same as you have now")
    for p in plans:  # always three when there are three plans
        if len(picks) >= 3:
            break
        take(p, "also", "ఇంకో ఆప్షన్" if te else "Another option")
    return picks[:3]


def compare_operators(plans_by_operator: Dict[str, List[Dict[str, Any]]], days: int,
                      signal: Optional[Dict[str, Dict[str, Any]]] = None) -> List[Dict[str, Any]]:
    """The plan closest to ``days`` per operator: price, data, extras; signal only from USER REPORTS (labelled)."""
    rows = []
    for op, plans in plans_by_operator.items():
        if not plans:
            continue
        p = min(plans, key=lambda x: (abs(int(x.get("days") or 0) - days), x["price_paise"]))
        sig = (signal or {}).get(op)
        rows.append({"operator": op, "label": OPERATORS.get(op, {}).get("en", op), "price_paise": p["price_paise"],
                     "days": p["days"], "data_gb_day": p.get("data_gb_day") or 0, "extras": p.get("extras") or "",
                     "per_day_paise": int(per_day(p)),
                     "signal": ({"avg": sig["avg"], "reports": sig["reports"], "label": "users' reports"}
                                if sig else None)})
    return sorted(rows, key=lambda r: r["per_day_paise"])


def verify(service: Dict[str, Any], number: str, operator: str, circle: str, plan: Optional[Dict[str, Any]],
           amount_paise: int, plans_today: List[Dict[str, Any]], *, confirmed: bool, te: bool = True) -> Dict[str, Any]:
    """The card before pay. ANY failed check = no pay button, and the card says what is wrong."""
    checks = []

    def check(key: str, ok: bool, good: str, bad: str) -> None:
        checks.append({"key": key, "ok": bool(ok), "say": good if ok else bad})

    check("number", bool(number), f"నంబర్ {read_back(number)}" if te else f"Number {read_back(number)}",
          "నంబర్ సరిగ్గా లేదు" if te else "The number is not valid")
    ops = service.get("operators") or []
    check("operator", (operator in ops) if ops else True,
          OPERATORS.get(operator, {}).get("te" if te else "en", operator or "—"),
          "ఆపరేటర్ ఎంచుకోండి" if te else "Choose the operator")
    if service.get("lookup"):
        check("confirmed", confirmed, "నంబర్, ఆపరేటర్‌కి మీరు సరే అన్నారు" if te else "You confirmed number + operator",
              "నంబర్ / ఆపరేటర్‌కి ఒకసారి సరే అనండి" if te else "Please confirm the number and operator")
        check("circle", bool(circle), f"సర్కిల్ {circle}" if te else f"Circle {circle}",
              "సర్కిల్ (రాష్ట్రం) చెప్పండి" if te else "Tell us the circle (state)")
    if service.get("plans"):
        today_ids = {p["id"]: p for p in plans_today}
        live = plan is not None and plan.get("id") in today_ids and \
            today_ids[plan["id"]]["price_paise"] == int(amount_paise or 0)
        check("plan", live, (f"ప్లాన్ {money(amount_paise)} ఈ రోజు ఉంది" if te else
                             f"Plan {money(amount_paise)} is valid today"),
              ("ఈ ధరకి ఈ రోజు ప్లాన్ దొరకలేదు — వేరే ప్లాన్ ఎంచుకోండి" if te else
               "No plan at this price today -- choose another plan"))
    check("amount", 1000 <= int(amount_paise or 0) <= 1000000, money(amount_paise),
          "మొత్తం ₹10 నుంచి ₹10,000 మధ్య ఉండాలి" if te else "Amount must be ₹10 to ₹10,000")
    return {"ok": all(c["ok"] for c in checks), "checks": checks}


def strike_effect(strikes: int) -> str:
    """2 strikes = the shop's recharge service paused; 3 = hidden from users (admin can clear)."""
    if strikes >= int(setting("svc.strikes_hide")):
        return "hidden"
    if strikes >= int(setting("svc.strikes_pause")):
        return "paused"
    return "active"


def match_payment(request: Dict[str, Any], event: Dict[str, Any], window_minutes: Optional[float] = None) -> bool:
    """Is this payment notice the money for this request? Same amount, inside the time window after the request was
    accepted; when the notice carries a note, it must carry the request code (two same-amount payments stay apart)."""
    if int(event.get("amount_paise") or 0) != int(request.get("amount_paise") or 0):
        return False
    window = timedelta(minutes=window_minutes if window_minutes is not None else setting("svc.match_minutes"))
    try:
        start = datetime.fromisoformat(str(request.get("accepted_at") or request.get("created_at")))
        at = datetime.fromisoformat(str(event.get("at")))
    except (TypeError, ValueError):
        return False
    if not (start - timedelta(minutes=1) <= at <= start + window):
        return False
    note = str(event.get("note") or "").upper()
    return (str(request.get("code") or "").upper() in note) if note else True


_INTENT = re.compile(
    r"recharge|rechage|recharj|రీఛార్జ్|రిఛార్జ్|రీచార్జ్|ఛార్జ్ చెయ్|ఛార్జ్ చేయ|रिचार्ज|रीचार्ज|ரீசார்ஜ்|ರೀಚಾರ್ಜ್|"
    r"റീചാർജ്|\bdth\b|డీటీహెచ్|fastag|ఫాస్ట్\s*ట్యాగ్|"
    r"(current|electricity|power|eb|కరెంట్|కరెంటు|బిజిలీ|बिजली|gas|గ్యాస్|गैस|water|నీటి|पानी|postpaid|పోస్ట్\s*పెయిడ్|"
    r"broadband|బ్రాడ్\s*బ్యాండ్)\s*(bill|బిల్|बिल)", re.IGNORECASE)


def detect(text: str) -> Optional[str]:
    """Which service the person asks for (any wording / language), or None for ordinary talk."""
    t = str(text or "")
    if not _INTENT.search(t):
        return None
    low = t.lower()
    rules = (("dth", r"\bdth\b|డీటీహెచ్|dish|tata play|sun direct|టాటా ప్లే|డిష్"),
             ("fastag", r"fastag|ఫాస్ట్\s*ట్యాగ్"),
             ("electricity", r"current|electricity|power|\beb\b|కరెంట్|కరెంటు|బిజిలీ|बिजली"),
             ("gas", r"gas|గ్యాస్|गैस"), ("water", r"water|నీటి|पानी"),
             ("mobile_postpaid", r"postpaid|పోస్ట్\s*పెయిడ్"), ("broadband", r"broadband|బ్రాడ్\s*బ్యాండ్"))
    for key, pattern in rules:
        if re.search(pattern, low, re.IGNORECASE):
            return key
    return "mobile_prepaid"


def amount_in(text: str) -> int:
    """'299 recharge' / '₹ 349' -> paise (a 10-digit phone number is never an amount)."""
    for m in re.finditer(r"(?:₹|rs\.?|inr)?\s*(\d{2,5})(?!\d)", str(text or ""), re.IGNORECASE):
        start = m.start(1)
        if start > 0 and str(text)[start - 1].isdigit():
            continue
        value = int(m.group(1))
        if 10 <= value <= 10000:
            return value * 100
    return 0


def number_in(text: str) -> str:
    digits = re.sub(r"[\s-]", "", str(text or ""))
    m = re.search(r"(?:\+?91)?([6-9]\d{9})(?!\d)", digits)
    return m.group(1) if m else ""


def distance_km(a_lat: Any, a_lon: Any, b_lat: Any, b_lon: Any) -> Optional[float]:
    try:
        la1, lo1, la2, lo2 = (math.radians(float(x)) for x in (a_lat, a_lon, b_lat, b_lon))
    except (TypeError, ValueError):
        return None
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 6371.0 * 2 * math.asin(min(1.0, math.sqrt(h)))


def upi_link(vpa: str, payee: str, amount_paise: int, code: str) -> str:
    from urllib.parse import quote

    return (f"upi://pay?pa={quote(vpa)}&pn={quote(payee[:40])}&am={amount_paise / 100:.2f}&cu=INR"
            f"&tn={quote('ASKODOX ' + code)}")


def phone_key(raw: Any) -> str:
    digits = re.sub(r"\D", "", str(raw or ""))
    if len(digits) == 12 and digits.startswith("91"):
        digits = digits[2:]
    return digits if re.fullmatch(r"[6-9]\d{9}", digits) else ""


def phone_of_user(user_id: str) -> str:
    u = str(user_id or "")
    return phone_key(u[len("app-phone-"):]) if u.startswith("app-phone-") else ""


def _seal(value: str) -> str:
    try:
        from app.services import field_crypt

        return str(field_crypt.seal(value))
    except Exception:
        return value


def _open(value: Any) -> str:
    try:
        from app.services import field_crypt

        return str(field_crypt.open_any(value) or "")
    except Exception:
        return str(value or "")


def _now() -> datetime:
    return datetime.now(timezone.utc)


# ------------------------------------------------------------------------------------------------- the store ---

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS svc_shops (id TEXT PRIMARY KEY, seed_key TEXT, name TEXT NOT NULL,"
    " owner_user_id TEXT NOT NULL DEFAULT '', owner_phone TEXT NOT NULL DEFAULT '', business_id TEXT NOT NULL DEFAULT '',"
    " upi_vpa TEXT NOT NULL DEFAULT '', payee_name TEXT NOT NULL DEFAULT '', recharge_app TEXT NOT NULL DEFAULT 'other',"
    " services_json TEXT NOT NULL DEFAULT '[]', lat REAL, lon REAL, area TEXT NOT NULL DEFAULT '',"
    " status TEXT NOT NULL DEFAULT 'active', strikes INTEGER NOT NULL DEFAULT 0, distributor_id TEXT NOT NULL DEFAULT '',"
    " paused_by TEXT NOT NULL DEFAULT '', wallet_paise INTEGER NOT NULL DEFAULT 0, low_alert_paise INTEGER NOT NULL DEFAULT 0,"
    " rating_sum INTEGER NOT NULL DEFAULT 0, rating_count INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL,"
    " updated_at TEXT NOT NULL)",
    "CREATE UNIQUE INDEX IF NOT EXISTS idx_svc_shops_seed ON svc_shops(seed_key) WHERE seed_key IS NOT NULL",
    "CREATE INDEX IF NOT EXISTS idx_svc_shops_owner ON svc_shops(owner_user_id)",
    "CREATE INDEX IF NOT EXISTS idx_svc_shops_dist ON svc_shops(distributor_id)",
    "CREATE TABLE IF NOT EXISTS svc_distributors (id TEXT PRIMARY KEY, user_id TEXT NOT NULL UNIQUE, name TEXT NOT NULL,"
    " created_by TEXT NOT NULL, created_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS svc_requests (id TEXT PRIMARY KEY, code TEXT NOT NULL, user_id TEXT NOT NULL,"
    " service TEXT NOT NULL, number_enc TEXT NOT NULL DEFAULT '', number_tail TEXT NOT NULL DEFAULT '',"
    " label TEXT NOT NULL DEFAULT '', operator TEXT NOT NULL DEFAULT '', circle TEXT NOT NULL DEFAULT '',"
    " confirmed INTEGER NOT NULL DEFAULT 0, plan_json TEXT NOT NULL DEFAULT '', amount_paise INTEGER NOT NULL DEFAULT 0,"
    " state TEXT NOT NULL, shop_id TEXT NOT NULL DEFAULT '', tried_json TEXT NOT NULL DEFAULT '[]', lat REAL, lon REAL,"
    " offered_at TEXT, accepted_at TEXT, paid_at TEXT, money_seen_at TEXT, done_at TEXT, refunded_at TEXT,"
    " refund_due_at TEXT, txn_id TEXT NOT NULL DEFAULT '', proof TEXT NOT NULL DEFAULT '',"
    " payment_request_id TEXT NOT NULL DEFAULT '', reminders INTEGER NOT NULL DEFAULT 0, confirmed_by_user INTEGER"
    " NOT NULL DEFAULT 0, sms_confirmed INTEGER NOT NULL DEFAULT 0, reminder_on INTEGER NOT NULL DEFAULT 0,"
    " end_reason TEXT NOT NULL DEFAULT '', commission_paise INTEGER NOT NULL DEFAULT 0, dist_commission_paise INTEGER"
    " NOT NULL DEFAULT 0, rated INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_svc_req_user ON svc_requests(user_id, created_at)",
    "CREATE INDEX IF NOT EXISTS idx_svc_req_shop ON svc_requests(shop_id, state)",
    "CREATE INDEX IF NOT EXISTS idx_svc_req_state ON svc_requests(state)",
    "CREATE TABLE IF NOT EXISTS svc_events (id INTEGER PRIMARY KEY AUTOINCREMENT, request_id TEXT NOT NULL, at TEXT NOT NULL,"
    " actor TEXT NOT NULL, action TEXT NOT NULL, detail TEXT NOT NULL DEFAULT '')",
    "CREATE INDEX IF NOT EXISTS idx_svc_events_req ON svc_events(request_id)",
    "CREATE TABLE IF NOT EXISTS svc_saved_numbers (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, label TEXT NOT NULL,"
    " service TEXT NOT NULL, number_enc TEXT NOT NULL, number_tail TEXT NOT NULL, operator TEXT NOT NULL DEFAULT '',"
    " circle TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_svc_saved_user ON svc_saved_numbers(user_id)",
    "CREATE TABLE IF NOT EXISTS svc_signal_reports (user_id TEXT NOT NULL, operator TEXT NOT NULL, area TEXT NOT NULL,"
    " stars INTEGER NOT NULL, at TEXT NOT NULL, PRIMARY KEY (user_id, operator, area))",
    "CREATE TABLE IF NOT EXISTS svc_tickets (id TEXT PRIMARY KEY, request_id TEXT NOT NULL, shop_id TEXT NOT NULL,"
    " kind TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'open', note TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL,"
    " closed_at TEXT, closed_by TEXT NOT NULL DEFAULT '')",
    "CREATE TABLE IF NOT EXISTS svc_workers (id TEXT PRIMARY KEY, shop_id TEXT NOT NULL, name TEXT NOT NULL,"
    " phone TEXT NOT NULL, user_id TEXT NOT NULL DEFAULT '', on_duty INTEGER NOT NULL DEFAULT 1,"
    " active INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL, UNIQUE (shop_id, phone))",
    "CREATE INDEX IF NOT EXISTS idx_svc_workers_user ON svc_workers(user_id)",
    "CREATE TABLE IF NOT EXISTS svc_proofs (id TEXT PRIMARY KEY, request_id TEXT NOT NULL, side TEXT NOT NULL,"
    " by_user TEXT NOT NULL, mime TEXT NOT NULL, data BLOB NOT NULL, created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_svc_proofs_req ON svc_proofs(request_id)",
    "CREATE TABLE IF NOT EXISTS svc_demand (day TEXT NOT NULL, service TEXT NOT NULL, operator TEXT NOT NULL,"
    " area TEXT NOT NULL, count INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (day, service, operator, area))",
]


# New columns go here (ALTER TABLE ADD COLUMN), never by recreating a table.
MIGRATIONS = [
    ("svc_requests", "expiry_reminded", "ALTER TABLE svc_requests ADD COLUMN expiry_reminded INTEGER NOT NULL DEFAULT 0"),
    ("svc_requests", "worker_id", "ALTER TABLE svc_requests ADD COLUMN worker_id TEXT NOT NULL DEFAULT ''"),
    ("svc_requests", "worker_offered_at", "ALTER TABLE svc_requests ADD COLUMN worker_offered_at TEXT"),
    ("svc_requests", "workers_tried_json", "ALTER TABLE svc_requests ADD COLUMN workers_tried_json TEXT NOT NULL DEFAULT '[]'"),
    ("svc_requests", "team", "ALTER TABLE svc_requests ADD COLUMN team INTEGER NOT NULL DEFAULT 0"),
    ("svc_shops", "own", "ALTER TABLE svc_shops ADD COLUMN own INTEGER NOT NULL DEFAULT 0"),
    ("svc_shops", "apps_json", "ALTER TABLE svc_shops ADD COLUMN apps_json TEXT NOT NULL DEFAULT '{}'"),
    ("svc_shops", "wallets_json", "ALTER TABLE svc_shops ADD COLUMN wallets_json TEXT NOT NULL DEFAULT '{}'"),
]


def wallets_of(default_app: str, wallet_paise: int, wallets_json: str) -> Dict[str, int]:
    """Each recharge app keeps its OWN wallet (JioPOS Lite, Mitra, Biznext...). The shop's default app's balance stays in
    ``wallet_paise`` (older apps read it); the others live in ``wallets_json``."""
    import json

    try:
        others = {k: max(0, int(v)) for k, v in (json.loads(wallets_json or "{}") or {}).items() if k in RECHARGE_APPS}
    except (ValueError, TypeError, AttributeError):
        others = {}
    others.pop(default_app, None)
    return {default_app: max(0, int(wallet_paise or 0)), **others}


PROOF_MAX_BYTES = 700_000
PROOF_PER_SIDE = 3
PROOF_KEEP_DAYS = 90


def proof_image(data_b64: str) -> Tuple[bytes, str]:
    """A proof picture (recharge-app success screen / payment screenshot): JPEG / PNG / WebP only, <= 700 KB."""
    import base64
    import binascii

    raw = str(data_b64 or "")
    if raw.startswith("data:") and "," in raw:
        raw = raw.split(",", 1)[1]
    try:
        data = base64.b64decode(raw, validate=True)
    except (binascii.Error, ValueError):
        raise ServiceError(400, "image", "That picture could not be read.")
    if not data or len(data) > PROOF_MAX_BYTES:
        raise ServiceError(413, "image_size", "Picture too big (max 700 KB).")
    if data[:3] == b"\xff\xd8\xff":
        return data, "image/jpeg"
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return data, "image/png"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return data, "image/webp"
    raise ServiceError(400, "image", "Only a photo or screenshot (JPEG / PNG / WebP).")


def app_for(default_app: str, apps_json: str, operator: str) -> str:
    """Which recharge app to open for this operator: the shop's per-operator pick (operator's own retailer app pays
    more), else the shop's default app (e.g. Biznext for DTH / bills)."""
    import json

    try:
        picks = json.loads(apps_json or "{}")
    except ValueError:
        picks = {}
    key = str((picks or {}).get(operator) or "")
    return key if key in RECHARGE_APPS else (default_app if default_app in RECHARGE_APPS else "other")


def expiry_reminder_due(done_at: str, plan_days: int, now: datetime) -> bool:
    """The day BEFORE the plan's last day (validity counted from the day the shop finished it): remind ONCE."""
    if not done_at or int(plan_days or 0) <= 0:
        return False
    try:
        start = datetime.fromisoformat(done_at)
    except ValueError:
        return False
    day_before_end = (start + timedelta(days=max(0, int(plan_days) - 2))).astimezone(IST).date()
    return now.astimezone(IST).date() >= day_before_end


class AssistedServices:
    def __init__(self, database_path: str, *,
                 notify: Optional[Callable[[str, str, str, str, str], None]] = None,
                 collect: Any = None, gap: Optional[Callable[[str, Dict[str, Any]], None]] = None,
                 now: Optional[Callable[[], datetime]] = None):
        self.database_path = database_path
        self.notify = notify or (lambda user, title, body, route, key: None)
        self.collect = collect  # PosPaymentAlerts (optional): the shop's own payment-alert matcher
        self.gap = gap or (lambda subject, detail: None)
        self._clock = now or _now
        with closing(self._connect()) as conn:
            for sql in SCHEMA:
                conn.execute(sql)
            for table, col, ddl in MIGRATIONS:
                if col not in {r[1] for r in conn.execute(f"PRAGMA table_info({table})")}:
                    add_column(conn, ddl)
            # the owner's own first shop is "own" (older databases got it before the column existed)
            conn.execute("UPDATE svc_shops SET own = 1 WHERE seed_key = ? AND own = 0", (FIRST_SHOP["seed_key"],))
            conn.commit()
        self.seed_first_shop()

    # ------------------------------------------------------------------------------------------------ plumbing --
    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.database_path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    def now(self) -> datetime:
        return self._clock()

    def _iso(self, dt: Optional[datetime] = None) -> str:
        return (dt or self.now()).isoformat()

    def _event(self, conn: sqlite3.Connection, rid: str, actor: str, action: str, detail: str = "") -> None:
        conn.execute("INSERT INTO svc_events (request_id, at, actor, action, detail) VALUES (?,?,?,?,?)",
                     (rid, self._iso(), actor, action, detail[:200]))

    def _req(self, conn: sqlite3.Connection, rid: str) -> sqlite3.Row:
        row = conn.execute("SELECT * FROM svc_requests WHERE id = ?", (rid,)).fetchone()
        if row is None:
            raise ServiceError(404, "request", "Request not found.")
        return row

    def _shop(self, conn: sqlite3.Connection, shop_id: str) -> sqlite3.Row:
        row = conn.execute("SELECT * FROM svc_shops WHERE id = ?", (shop_id,)).fetchone()
        if row is None:
            raise ServiceError(404, "shop", "Shop not found.")
        return row

    def _move(self, conn: sqlite3.Connection, row: sqlite3.Row, action: str, actor: str, sets: Dict[str, Any],
              detail: str = "") -> str:
        new = transition(row["state"], action)
        cols = {**sets, "state": new, "updated_at": self._iso()}
        conn.execute(f"UPDATE svc_requests SET {', '.join(f'{k} = ?' for k in cols)} WHERE id = ?",
                     (*cols.values(), row["id"]))
        self._event(conn, row["id"], actor, action, detail)
        return new

    def seed_first_shop(self) -> None:
        """The first shop, seeded as a NORMAL seller (no special ranking). It serves nobody until the owner sets its
        UPI VPA + owner phone in the Command Center (a shop with no UPI can never be offered a request)."""
        now = self._iso()
        with closing(self._connect()) as conn:
            if conn.execute("SELECT 1 FROM svc_shops WHERE seed_key = ?", (FIRST_SHOP["seed_key"],)).fetchone():
                return
            import json

            conn.execute("INSERT INTO svc_shops (id, seed_key, name, recharge_app, services_json, status, own, created_at,"
                         " updated_at) VALUES (?,?,?,?,?,?,1,?,?)",
                         (f"svs_{uuid.uuid4().hex[:12]}", FIRST_SHOP["seed_key"], FIRST_SHOP["name"],
                          FIRST_SHOP["recharge_app"], json.dumps(FIRST_SHOP["services"]), "active", now, now))
            conn.commit()

    # --------------------------------------------------------------------------------------------- access rules --
    def can_use(self, user: str, flag_on: bool, owner_phone: str = "") -> bool:
        """Feature flag OFF = only the owner, shop owners and distributors (testing); ON = everyone signed in."""
        if flag_on:
            return True
        if owner_phone and phone_of_user(user) == phone_key(owner_phone):
            return True
        with closing(self._connect()) as conn:
            self._claim(conn, user)
            conn.commit()
            return bool(conn.execute("SELECT 1 FROM svc_shops WHERE owner_user_id = ? LIMIT 1", (user,)).fetchone()
                        or self._dist_row(conn, user)
                        or conn.execute("SELECT 1 FROM svc_workers WHERE user_id = ? AND active = 1", (user,)).fetchone())

    def _claim(self, conn: sqlite3.Connection, user: str) -> None:
        """A retailer a distributor (or staff) added by phone number becomes theirs on their first visit."""
        phone = phone_of_user(user)
        if phone:
            mine = look_first.update(conn, "svc_shops", "owner_user_id = ?, updated_at = ?", (user, self._iso()),
                                     "owner_user_id = '' AND owner_phone = ?", (phone,))
            mine += look_first.update(conn, "svc_workers", "user_id = ?", (user,), "user_id = '' AND phone = ?", (phone,))
            if mine:
                conn.commit()

    def _shop_owned(self, conn: sqlite3.Connection, user: str, shop_id: str) -> sqlite3.Row:
        self._claim(conn, user)
        shop = self._shop(conn, shop_id)
        if shop["owner_user_id"] != user:
            raise ServiceError(403, "not_your_shop", "This is not your shop.")
        return shop

    # ------------------------------------------------------------------------------------------------ out shapes --
    def _shop_public(self, conn: sqlite3.Connection, shop: sqlite3.Row, distance: Optional[float] = None) -> Dict[str, Any]:
        done = conn.execute("SELECT COUNT(*) FROM svc_requests WHERE shop_id = ? AND state = 'done'",
                            (shop["id"],)).fetchone()[0]
        rating = round(shop["rating_sum"] / shop["rating_count"], 1) if shop["rating_count"] else None
        return {"id": shop["id"], "name": shop["name"], "area": shop["area"], "completed": int(done),
                "rating": rating, "ratings": int(shop["rating_count"]),
                "distance_km": None if distance is None else round(distance, 1)}

    def _out(self, conn: sqlite3.Connection, row: sqlite3.Row, viewer: str, *, te: bool = True) -> Dict[str, Any]:
        import json

        shop = conn.execute("SELECT * FROM svc_shops WHERE id = ?", (row["shop_id"],)).fetchone() if row["shop_id"] else None
        is_user = viewer == row["user_id"]
        worker = self._worker_of(conn, row["worker_id"]) if row["worker_id"] else None
        is_worker = worker is not None and worker["user_id"] == viewer
        is_shop = shop is not None and (shop["owner_user_id"] == viewer or is_worker)
        full = is_user or (is_shop and bool(row["accepted_at"]))
        number = _open(row["number_enc"]) if full else ""
        plan = json.loads(row["plan_json"]) if row["plan_json"] else None
        svc = next((t for t in service_types() if t["key"] == row["service"]), {"key": row["service"], "en": row["service"]})
        out: Dict[str, Any] = {
            "id": row["id"], "code": row["code"], "service": row["service"],
            "service_label": svc.get("te" if te else "en") or svc.get("en"), "state": row["state"],
            "number": number if number else (("••••••" + row["number_tail"]) if row["number_tail"] else ""),
            "number_masked": ("••••••" + row["number_tail"]) if row["number_tail"] else "",
            "read_back": read_back(number) if number else "", "label": row["label"],
            "operator": row["operator"], "operator_label": OPERATORS.get(row["operator"], {}).get("te" if te else "en",
                                                                                                 row["operator"]),
            "circle": row["circle"], "confirmed": bool(row["confirmed"]), "plan": plan,
            "amount_paise": int(row["amount_paise"]), "amount": money(row["amount_paise"]),
            "created_at": row["created_at"], "offered_at": row["offered_at"], "accepted_at": row["accepted_at"],
            "paid_at": row["paid_at"], "money_seen": bool(row["money_seen_at"]), "done_at": row["done_at"],
            "refunded_at": row["refunded_at"], "refund_due_at": row["refund_due_at"], "txn_id": row["txn_id"],
            "end_reason": row["end_reason"], "user_confirmed": bool(row["confirmed_by_user"]),
            "sms_confirmed": bool(row["sms_confirmed"]), "reminder_on": bool(row["reminder_on"]),
            # the request is for the user's OWN line: only then can the operator SMS on their phone be about it
            "own_line": bool(is_user and number and number == phone_of_user(viewer)),
        }
        if shop is not None:
            out["shop"] = self._shop_public(conn, shop)
            pay_states = ("offered", "accepted", "paid", "done", "disputed") if row["team"] else \
                ("accepted", "paid", "done", "disputed")
            if is_user and row["state"] in pay_states and shop["upi_vpa"]:
                out["pay"] = {"upi": upi_link(shop["upi_vpa"], shop["payee_name"] or shop["name"], row["amount_paise"],
                                              row["code"]),
                              "line": ("డబ్బు నేరుగా షాప్‌కి వెళ్తుంది, ASKODOX కి కాదు" if te else
                                       "The money goes straight to the shop, not to ASKODOX"),
                              "vpa_masked": re.sub(r"^(.{2}).*(@.*)$", r"\1•••\2", shop["upi_vpa"])}
            out["team"] = bool(row["team"])
            if is_shop:
                out["worker"] = ({"id": worker["id"], "name": worker["name"], "me": is_worker} if worker else None)
                out["accepted"] = bool(row["accepted_at"])
                key = app_for(shop["recharge_app"], shop["apps_json"], row["operator"])
                app = RECHARGE_APPS[key]
                out["recharge_app"] = {"key": key, "label": app["en"], "package": app["package"]}
                out["commission_paise"] = int(row["commission_paise"])
        if is_user or is_shop:
            out["proofs"] = [{"id": p["id"], "side": p["side"], "at": p["created_at"]} for p in
                             conn.execute("SELECT id, side, created_at FROM svc_proofs WHERE request_id = ? ORDER BY"
                                          " created_at", (row["id"],))]
        return out

    # ------------------------------------------------------------------------------------------- user: the flow --
    def start(self, user: str, text: str = "", service: str = "", *, te: bool = True) -> Dict[str, Any]:
        """A new request from words ("అమ్మ నంబర్ కి 299 రీఛార్జ్") or a chosen service. Fills what the words carry."""
        key = service or detect(text) or "mobile_prepaid"
        svc = service_type(key)
        rid, code, now = f"svr_{uuid.uuid4().hex[:16]}", f"R{secrets.token_hex(3).upper()}", self._iso()
        with closing(self._connect()) as conn:
            conn.execute("INSERT INTO svc_requests (id, code, user_id, service, state, created_at, updated_at) VALUES"
                         " (?,?,?,?,?,?,?)", (rid, code, user, key, "created", now, now))
            self._event(conn, rid, user, "create", key)
            conn.commit()
        number, saved_id = "", ""
        if svc.get("field") == "mobile":
            number = number_in(text)
        if not number:  # "అమ్మ నంబర్" -> a saved number by its name
            for saved in self.saved(user):
                if saved["label"] and saved["label"].lower() in str(text).lower() and saved["service"] == key:
                    saved_id = saved["id"]
                    break
        if number or saved_id:
            self.set_number(user, rid, number, saved_id=saved_id, te=te)
        amount = amount_in(re.sub(r"(?:\+?91)?[6-9]\d{9}", " ", str(text)))
        if amount:
            try:
                self.set_amount(user, rid, amount, te=te)
            except ServiceError:
                pass
        return self.card(user, rid, te=te)

    def _own(self, conn: sqlite3.Connection, user: str, rid: str) -> sqlite3.Row:
        row = self._req(conn, rid)
        if row["user_id"] != user:
            raise ServiceError(404, "request", "Request not found.")
        return row

    def set_number(self, user: str, rid: str, raw: str, *, label: str = "", saved_id: str = "", own: bool = False,
                   save: bool = False, te: bool = True) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            row = self._own(conn, user, rid)
            if row["state"] != "created":
                raise ServiceError(409, "bad_state", "This request is already sent.")
            svc = service_type(row["service"])
            operator, circle = "", ""
            if saved_id:
                saved = conn.execute("SELECT * FROM svc_saved_numbers WHERE id = ? AND user_id = ?",
                                     (saved_id, user)).fetchone()
                if saved is None:
                    raise ServiceError(404, "saved", "Saved number not found.")
                raw, label, operator, circle = _open(saved["number_enc"]), saved["label"], saved["operator"], saved["circle"]
            elif own:
                raw = phone_of_user(user)
            number = clean_number(svc, raw)
            if not number:
                raise ServiceError(400, "number", "That number does not look right.")
            if not operator and svc.get("lookup"):
                guess = PROVIDERS["operator_lookup"].lookup(number) if svc.get("field") == "mobile" else None
                past = conn.execute("SELECT operator, circle FROM svc_requests WHERE user_id = ? AND number_tail = ? AND"
                                    " confirmed = 1 AND operator != '' AND id != ? ORDER BY created_at DESC LIMIT 1",
                                    (user, number[-4:], rid)).fetchone()
                if past is not None and _open_eq(conn, user, number, rid):
                    operator, circle = past["operator"], past["circle"]
                elif guess:
                    operator, circle = guess["operator"], guess["circle"]
            conn.execute("UPDATE svc_requests SET number_enc = ?, number_tail = ?, label = ?, operator = ?, circle = ?,"
                         " confirmed = 0, updated_at = ? WHERE id = ?",
                         (_seal(number), number[-4:], label[:30], operator, circle, self._iso(), rid))
            if save and label:
                conn.execute("DELETE FROM svc_saved_numbers WHERE user_id = ? AND label = ? AND service = ?",
                             (user, label[:30], row["service"]))
                conn.execute("INSERT INTO svc_saved_numbers (id, user_id, label, service, number_enc, number_tail,"
                             " operator, circle, created_at) VALUES (?,?,?,?,?,?,?,?,?)",
                             (f"svn_{uuid.uuid4().hex[:12]}", user, label[:30], row["service"], _seal(number),
                              number[-4:], operator, circle, self._iso()))
            self._event(conn, rid, user, "number", number[-4:])
            conn.commit()
        return self.card(user, rid, te=te)

    def set_operator(self, user: str, rid: str, operator: str, circle: str = "", *, confirm: bool = True,
                     te: bool = True) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            row = self._own(conn, user, rid)
            if row["state"] != "created":
                raise ServiceError(409, "bad_state", "This request is already sent.")
            svc = service_type(row["service"])
            op = str(operator or "").lower()
            if svc.get("operators") and op not in svc["operators"]:
                raise ServiceError(400, "operator", "Choose one of the listed operators.")
            circle = str(circle or row["circle"] or "")[:40]
            conn.execute("UPDATE svc_requests SET operator = ?, circle = ?, confirmed = ?, updated_at = ? WHERE id = ?",
                         (op, circle, int(bool(confirm) and bool(row["number_tail"])), self._iso(), rid))
            # the user's answer is remembered on their saved number (the next time it is already known)
            conn.execute("UPDATE svc_saved_numbers SET operator = ?, circle = ? WHERE user_id = ? AND number_tail = ?"
                         " AND service = ?", (op, circle, user, row["number_tail"], row["service"]))
            self._event(conn, rid, user, "operator", f"{op}:{circle}:{int(confirm)}")
            conn.commit()
        return self.card(user, rid, te=te)

    def plans_for(self, service: str, operator: str, circle: str) -> List[Dict[str, Any]]:
        today = self.now().astimezone(IST).strftime("%Y-%m-%d")
        try:
            return list(PROVIDERS["plan_list"].plans(service, operator, circle, today))
        except Exception:
            return []

    def set_plan(self, user: str, rid: str, plan_id: str, *, te: bool = True) -> Dict[str, Any]:
        import json

        with closing(self._connect()) as conn:
            row = self._own(conn, user, rid)
            if row["state"] != "created":
                raise ServiceError(409, "bad_state", "This request is already sent.")
            plan = next((p for p in self.plans_for(row["service"], row["operator"], row["circle"]) if p["id"] == plan_id), None)
            if plan is None:
                raise ServiceError(404, "plan", "That plan is not in today's list.")
            conn.execute("UPDATE svc_requests SET plan_json = ?, amount_paise = ?, updated_at = ? WHERE id = ?",
                         (json.dumps(plan), plan["price_paise"], self._iso(), rid))
            self._event(conn, rid, user, "plan", plan_id)
            conn.commit()
        return self.card(user, rid, te=te)

    def set_amount(self, user: str, rid: str, amount_paise: int, *, te: bool = True) -> Dict[str, Any]:
        """A typed amount: for plan services it must be a plan in today's list (matched by price), else a bill amount."""
        import json

        with closing(self._connect()) as conn:
            row = self._own(conn, user, rid)
            if row["state"] != "created":
                raise ServiceError(409, "bad_state", "This request is already sent.")
            svc = service_type(row["service"])
            plan_json = ""
            if svc.get("plans") and row["operator"]:
                plan = next((p for p in self.plans_for(row["service"], row["operator"], row["circle"])
                             if p["price_paise"] == int(amount_paise)), None)
                plan_json = json.dumps(plan) if plan else ""
            conn.execute("UPDATE svc_requests SET amount_paise = ?, plan_json = ?, updated_at = ? WHERE id = ?",
                         (int(amount_paise), plan_json, self._iso(), rid))
            self._event(conn, rid, user, "amount", str(int(amount_paise)))
            conn.commit()
        return self.card(user, rid, te=te)

    def _current_price(self, conn: sqlite3.Connection, user: str, row: sqlite3.Row) -> int:
        """The last DONE request for the same number = "same as now" (operator SMS reading comes from the phone)."""
        past = conn.execute("SELECT amount_paise FROM svc_requests WHERE user_id = ? AND number_tail = ? AND service = ?"
                            " AND state = 'done' AND id != ? ORDER BY done_at DESC LIMIT 1",
                            (user, row["number_tail"], row["service"], row["id"])).fetchone()
        return int(past["amount_paise"]) if past else 0

    def card(self, user: str, rid: str, *, te: bool = True, need_gb_day: float = 0.0, current_paise: int = 0,
             current_till: str = "") -> Dict[str, Any]:
        """The ONE chat card for this request: what is known, the next step, and (before pay) the verify checks."""
        self.tick()
        with closing(self._connect()) as conn:
            row = self._own(conn, user, rid)
            svc = service_type(row["service"])
            out = self._out(conn, row, user, te=te)
            out["field_label"] = svc.get("field_te" if te else "field_en") or svc.get("field_en")
            out["operators"] = [{"key": k, "label": OPERATORS.get(k, {}).get("te" if te else "en", k)}
                                for k in svc.get("operators") or []]
            if row["state"] == "created":
                if not row["number_tail"]:
                    out["step"] = "number"
                    own = phone_of_user(user) if svc.get("field") == "mobile" else ""
                    out["own_number"] = mask(own) if own else ""
                    out["saved"] = [{k: v for k, v in s.items() if not k.startswith("_")}
                                    for s in self.saved(user) if s["service"] == row["service"]]
                elif svc.get("lookup") and not row["confirmed"]:
                    out["step"] = "confirm"
                    out["ask"] = (f"{read_back(out['number'])} — {out['operator_label'] or 'ఆపరేటర్?'}"
                                  f"{(' · ' + row['circle']) if row['circle'] else ''}. సరేనా?" if te else
                                  f"{read_back(out['number'])} -- {out['operator_label'] or 'operator?'}. Is that right?")
                    out["guess_note"] = ("నంబర్ పోర్ట్ అయి ఉండొచ్చు. ఆపరేటర్ ఏదో మీరే చెప్పండి" if te else
                                         "Numbers can be ported -- please confirm the operator yourself")
                elif svc.get("operators") and not row["operator"]:
                    out["step"] = "operator"
                elif svc.get("plans"):
                    plans = self.plans_for(row["service"], row["operator"], row["circle"])
                    # what they have now: the operator SMS on their own phone (sent only with their yes), else the
                    # last request ASKODOX finished for this number, else unknown (the card asks, never guesses)
                    current = int(current_paise or 0) if out.get("own_line") else 0
                    source = "operator_sms" if current else ""
                    if not current:
                        current = self._current_price(conn, user, row)
                        source = "past_request" if current else ""
                    out["plans"] = rank_plans(plans, current_price_paise=current, need_gb_day=need_gb_day, te=te)
                    out["plans_known"] = bool(plans)
                    out["current_from"] = source
                    if source == "operator_sms":
                        till = re.sub(r"[^0-9-]", "", str(current_till or ""))[:10]
                        out["current_line"] = ((f"ఇప్పుడు {money(current)} ప్లాన్" + (f", {till} వరకు" if till else "") +
                                                " (మీ ఫోన్‌లోని ఆపరేటర్ SMS నుంచి)") if te else
                                               (f"You have the {money(current)} plan" + (f" till {till}" if till else "") +
                                                " (from the operator SMS on your phone)"))
                    if not plans:
                        out["note"] = ("ఈ ఆపరేటర్ ప్లాన్ లిస్ట్ ఈ రోజు ఇంకా చెక్ చేయలేదు — మొత్తం చెప్పండి, ఆ ధరకి ప్లాన్ ఉంటేనే"
                                       " పే చేయగలరు" if te else
                                       "Today's plan list for this operator is not checked yet")
                    out["step"] = "verify" if row["plan_json"] else "plan"
                else:
                    out["step"] = "verify" if row["amount_paise"] else "amount"
                plans_today = self.plans_for(row["service"], row["operator"], row["circle"]) if svc.get("plans") else []
                import json

                out["verify"] = verify(svc, _open(row["number_enc"]) if row["number_tail"] else "", row["operator"],
                                       row["circle"], json.loads(row["plan_json"]) if row["plan_json"] else None,
                                       int(row["amount_paise"]), plans_today, confirmed=bool(row["confirmed"]), te=te)
                out["can_send"] = out["step"] == "verify" and out["verify"]["ok"]
            else:
                out["step"] = "status"
            return out

    def compare(self, user: str, rid: str, *, te: bool = True) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            row = self._own(conn, user, rid)
            svc = service_type(row["service"])
            import json

            plan = json.loads(row["plan_json"]) if row["plan_json"] else None
            days = int((plan or {}).get("days") or 28)
            by_op = {op: self.plans_for(row["service"], op, row["circle"]) for op in svc.get("operators") or []}
            sig = self._signal(conn, row["circle"] or "")
        return {"days": days, "rows": compare_operators(by_op, days, sig),
                "note": ("సిగ్నల్ = ASKODOX వాడేవాళ్ళు చెప్పింది మాత్రమే, ఆపరేటర్ డేటా కాదు" if te else
                         "Signal = what ASKODOX users reported, not operator data")}

    def _signal(self, conn: sqlite3.Connection, area: str) -> Dict[str, Dict[str, Any]]:
        out = {}
        for r in conn.execute("SELECT operator, AVG(stars) AS avg, COUNT(*) AS n FROM svc_signal_reports WHERE area = ?"
                              " GROUP BY operator", (area.lower(),)):
            out[r["operator"]] = {"avg": round(float(r["avg"]), 1), "reports": int(r["n"])}
        return out

    def report_signal(self, user: str, operator: str, area: str, stars: int) -> Dict[str, Any]:
        if operator not in OPERATORS or not (1 <= int(stars) <= 5) or not area.strip():
            raise ServiceError(400, "signal", "operator, area and 1-5 stars are needed.")
        with closing(self._connect()) as conn:
            conn.execute("INSERT OR REPLACE INTO svc_signal_reports (user_id, operator, area, stars, at) VALUES (?,?,?,?,?)",
                         (user, operator, area.strip().lower()[:40], int(stars), self._iso()))
            conn.commit()
        return {"ok": True}

    # -------------------------------------------------------------------------------------- shops: who serves --
    def _candidates(self, conn: sqlite3.Connection, service: str, lat: Any, lon: Any, skip: Iterable[str]) -> List[Tuple[float, sqlite3.Row]]:
        import json

        radius = setting("svc.shop_radius_km")
        outside_ok = setting("svc.outside_shops") >= 1
        out = []
        for shop in conn.execute("SELECT * FROM svc_shops WHERE status = 'active' AND owner_user_id != '' AND"
                                 " upi_vpa != ''"):
            if shop["id"] in skip or strike_effect(int(shop["strikes"])) != "active":
                continue
            if not shop["own"] and not outside_ok:  # owner 2026-12-04: money + work stay with our own shops
                continue
            if service not in json.loads(shop["services_json"] or "[]"):
                continue
            d = distance_km(lat, lon, shop["lat"], shop["lon"])
            if d is not None and d > radius:
                continue
            out.append((9999.0 if d is None else d, shop))
        done = {r[0]: r[1] for r in conn.execute("SELECT shop_id, COUNT(*) FROM svc_requests WHERE state = 'done'"
                                                 " GROUP BY shop_id")}
        # nearest first; equal distance -> more completed (never a hand-picked favourite)
        return sorted(out, key=lambda x: (round(x[0], 1), -done.get(x[1]["id"], 0)))

    def nearest_shop(self, service: str, lat: Any = None, lon: Any = None) -> Optional[Dict[str, Any]]:
        with closing(self._connect()) as conn:
            found = self._candidates(conn, service, lat, lon, ())
            return self._shop_public(conn, found[0][1], None if found[0][0] >= 9999 else found[0][0]) if found else None

    def send(self, user: str, rid: str, lat: Any = None, lon: Any = None, *, te: bool = True) -> Dict[str, Any]:
        """Verify again, then offer to the nearest shop. No shop = the honest answer + the official link + demand counted."""
        card = self.card(user, rid, te=te)
        if card["state"] != "created":
            raise ServiceError(409, "bad_state", "Already sent.")
        if not card.get("can_send"):
            raise ServiceError(409, "verify_failed", "The checks did not pass.", verify=card.get("verify"))
        with closing(self._connect()) as conn:
            row = self._own(conn, user, rid)
            conn.execute("UPDATE svc_requests SET lat = ?, lon = ? WHERE id = ?", (lat, lon, rid))
            found = self._candidates(conn, row["service"], lat, lon, ())
            if not found:
                self._move(conn, row, "send", user, {})
                row = self._req(conn, rid)
                self._move(conn, row, "expire", "system", {"end_reason": "no_shop"}, "no_shop")
                self._demand(conn, row)
                conn.commit()
                out = self.card(user, rid, te=te)
                out["no_shop"] = self._no_shop(row["operator"], te)
                return out
            shop = found[0][1]
            team = self._has_workers(conn, shop["id"])
            self._move(conn, row, "send", user, {"shop_id": shop["id"], "offered_at": self._iso(),
                                                 "tried_json": f'["{shop["id"]}"]', "team": int(team)}, shop["id"])
            if team:  # the money can come at once: the shop's payment-alert matcher watches for it now
                self._payment_request(conn, self._req(conn, rid), shop, user)
            conn.commit()
        if team:
            self._offer_next_worker(rid)
        else:
            self._alert_shop(shop, rid)
        return self.card(user, rid, te=te)

    # --------------------------------------------------------------------------------------------- team mode --
    def _has_workers(self, conn: sqlite3.Connection, shop_id: str) -> bool:
        return conn.execute("SELECT 1 FROM svc_workers WHERE shop_id = ? AND active = 1 LIMIT 1",
                            (shop_id,)).fetchone() is not None

    @staticmethod
    def _worker_of(conn: sqlite3.Connection, worker_id: str) -> Optional[sqlite3.Row]:
        return conn.execute("SELECT * FROM svc_workers WHERE id = ?", (worker_id,)).fetchone()

    def _payment_request(self, conn: sqlite3.Connection, row: sqlite3.Row, shop: sqlite3.Row, actor: str) -> None:
        if row["payment_request_id"] or self.collect is None or not shop["business_id"]:
            return
        try:  # the shop's own payment-alert matcher sees the money (same amount, time window)
            pr = self.collect.create_request(shop["business_id"], shop["owner_user_id"] or actor, {
                "amount_paise": int(row["amount_paise"]), "label": f"రీఛార్జ్ {row['code']}",
                "ref_key": f"svc:{row['id']}"}, any_member=True)
            conn.execute("UPDATE svc_requests SET payment_request_id = ? WHERE id = ?", (pr.get("id", ""), row["id"]))
        except Exception:
            pass

    def _free_workers(self, conn: sqlite3.Connection, shop_id: str, skip: Iterable[str]) -> List[sqlite3.Row]:
        """On duty, signed in, not holding a job they took and have not finished; fewest jobs today first."""
        today = self.now().astimezone(IST).strftime("%Y-%m-%d")
        out = []
        for w in conn.execute("SELECT * FROM svc_workers WHERE shop_id = ? AND active = 1 AND on_duty = 1 AND"
                              " user_id != ''", (shop_id,)):
            if w["id"] in skip:
                continue
            busy = conn.execute("SELECT 1 FROM svc_requests WHERE worker_id = ? AND accepted_at IS NOT NULL AND state IN"
                                " ('accepted','paid') LIMIT 1", (w["id"],)).fetchone()
            if busy:
                continue
            jobs = conn.execute("SELECT COUNT(*) FROM svc_requests WHERE worker_id = ? AND state = 'done' AND"
                                " substr(done_at, 1, 10) = ?", (w["id"], today)).fetchone()[0]
            out.append((int(jobs), w["created_at"], w))
        return [w for _, _, w in sorted(out, key=lambda x: (x[0], x[1]))]

    def _offer_next_worker(self, rid: str, *, reason: str = "") -> Dict[str, Any]:
        """Team mode: the work goes to the next free worker (2 min each). Nobody left = the OWNER is told to do it
        himself; the request never moves to another shop (the money may already be with this shop)."""
        import json

        with closing(self._connect()) as conn:
            row = self._req(conn, rid)
            if row["accepted_at"] or row["state"] not in ("offered", "paid"):
                return {"id": rid, "state": row["state"]}
            tried = json.loads(row["workers_tried_json"] or "[]")
            if row["worker_id"] and row["worker_id"] not in tried:
                tried.append(row["worker_id"])
            free = self._free_workers(conn, row["shop_id"], tried)
            shop = self._shop(conn, row["shop_id"])
            if not free:
                conn.execute("UPDATE svc_requests SET worker_id = '', worker_offered_at = NULL, workers_tried_json = ?"
                             " WHERE id = ?", (json.dumps(tried), rid))
                self._event(conn, rid, "system", "to_owner", reason or "no_free_worker")
                conn.commit()
                try:
                    self.notify(shop["owner_user_id"], f"⚠️ {row['code']} {money(row['amount_paise'])} — స్టాఫ్ ఎవరూ తీసుకోలేదు",
                                "మీరే చేయండి లేదా ఖాళీగా ఉన్నవాళ్ళకి చెప్పండి", "/services/shop", f"svc:{rid}:owner")
                except Exception:
                    pass
                return {"id": rid, "state": row["state"], "worker": None}
            w = free[0]
            tried.append(w["id"])
            conn.execute("UPDATE svc_requests SET worker_id = ?, worker_offered_at = ?, workers_tried_json = ? WHERE id = ?",
                         (w["id"], self._iso(), json.dumps(tried), rid))
            self._event(conn, rid, "system", "to_worker", w["id"] + (f" ({reason})" if reason else ""))
            conn.commit()
        op = OPERATORS.get(row["operator"], {}).get("en", "")
        try:
            self.notify(w["user_id"], f"రీఛార్జ్ రిక్వెస్ట్ — {op} {row['amount_paise'] // 100}",
                        "2 నిమిషాల్లో Accept చేయండి · నంబర్ Accept తర్వాతే కనిపిస్తుంది", "/services/shop",
                        f"svc:{rid}:worker:{w['id']}")
        except Exception:
            pass
        return {"id": rid, "state": row["state"], "worker": w["id"]}

    def _worker_offer_expired(self, row: sqlite3.Row) -> bool:
        return bool(row["worker_id"]) and bool(row["worker_offered_at"]) and (
            self.now() - datetime.fromisoformat(row["worker_offered_at"])).total_seconds() > setting("svc.accept_seconds")

    def workers(self, user: str, shop_id: str) -> List[Dict[str, Any]]:
        with closing(self._connect()) as conn:
            self._shop_owned(conn, user, shop_id)
            return self._workers_out(conn, shop_id)

    def _workers_out(self, conn: sqlite3.Connection, shop_id: str) -> List[Dict[str, Any]]:
        today = self.now().astimezone(IST).strftime("%Y-%m-%d")
        out = []
        for w in conn.execute("SELECT * FROM svc_workers WHERE shop_id = ? AND active = 1 ORDER BY name", (shop_id,)):
            done = conn.execute("SELECT COUNT(*) FROM svc_requests WHERE worker_id = ? AND state = 'done' AND"
                                " substr(done_at, 1, 10) = ?", (w["id"], today)).fetchone()[0]
            busy = conn.execute("SELECT 1 FROM svc_requests WHERE worker_id = ? AND accepted_at IS NOT NULL AND state IN"
                                " ('accepted','paid') LIMIT 1", (w["id"],)).fetchone() is not None
            out.append({"id": w["id"], "name": w["name"], "phone_masked": mask(w["phone"]), "joined": bool(w["user_id"]),
                        "on_duty": bool(w["on_duty"]), "busy": busy, "done_today": int(done)})
        return out

    def add_worker(self, user: str, shop_id: str, name: str, phone: Any) -> List[Dict[str, Any]]:
        """The shop owner adds his OWN staff by phone (they see requests after signing in with that number)."""
        key = phone_key(phone)
        if not key or not str(name or "").strip():
            raise ServiceError(400, "worker", "Name and a 10-digit mobile number are needed.")
        with closing(self._connect()) as conn:
            self._shop_owned(conn, user, shop_id)
            joined = account_identity.account_of(conn, key)
            got = conn.execute("SELECT id FROM svc_workers WHERE shop_id = ? AND phone = ?", (shop_id, key)).fetchone()
            if got:
                conn.execute("UPDATE svc_workers SET active = 1, name = ?, user_id = CASE WHEN ? != '' THEN ? ELSE user_id END"
                             " WHERE id = ?", (str(name).strip()[:60], joined, joined, got["id"]))
            else:
                conn.execute("INSERT INTO svc_workers (id, shop_id, name, phone, user_id, created_at) VALUES (?,?,?,?,?,?)",
                             (f"svw_{uuid.uuid4().hex[:12]}", shop_id, str(name).strip()[:60], key, joined, self._iso()))
            conn.commit()
            return self._workers_out(conn, shop_id)

    def remove_worker(self, user: str, shop_id: str, worker_id: str) -> List[Dict[str, Any]]:
        with closing(self._connect()) as conn:
            self._shop_owned(conn, user, shop_id)
            conn.execute("UPDATE svc_workers SET active = 0, on_duty = 0 WHERE id = ? AND shop_id = ?", (worker_id, shop_id))
            conn.commit()
            return self._workers_out(conn, shop_id)

    def set_duty(self, user: str, on: bool, worker_id: str = "") -> Dict[str, Any]:
        """A worker says "I am working now / not now" (only on-duty workers get requests)."""
        with closing(self._connect()) as conn:
            self._claim(conn, user)
            rows = conn.execute("SELECT * FROM svc_workers WHERE user_id = ? AND active = 1", (user,)).fetchall()
            if not rows:
                raise ServiceError(403, "not_worker", "You are not on a recharge team.")
            shops = []
            for w in rows:
                if not worker_id or w["id"] == worker_id:
                    conn.execute("UPDATE svc_workers SET on_duty = ? WHERE id = ?", (int(bool(on)), w["id"]))
                    shops.append(w["shop_id"])
            waiting = []
            if on and shops:  # requests waiting with the owner (nobody was free) come to the one who just started
                marks = ",".join("?" * len(shops))
                waiting = [r["id"] for r in conn.execute(
                    f"SELECT id FROM svc_requests WHERE team = 1 AND worker_id = '' AND accepted_at IS NULL AND state IN"
                    f" ('offered','paid') AND shop_id IN ({marks})", shops)]
                for rid in waiting:
                    conn.execute("UPDATE svc_requests SET workers_tried_json = '[]' WHERE id = ?", (rid,))
            conn.commit()
        for rid in waiting:
            self._offer_next_worker(rid, reason="on_duty")
        return {"on_duty": bool(on), "picked_up": len(waiting)}

    def my_teams(self, user: str) -> List[Dict[str, Any]]:
        with closing(self._connect()) as conn:
            self._claim(conn, user)
            return [{"worker_id": r["id"], "shop_id": r["shop_id"], "shop": r["sname"], "on_duty": bool(r["on_duty"])}
                    for r in conn.execute("SELECT w.*, s.name AS sname FROM svc_workers w JOIN svc_shops s ON s.id ="
                                          " w.shop_id WHERE w.user_id = ? AND w.active = 1", (user,))]

    def _no_shop(self, operator: str, te: bool) -> Dict[str, Any]:
        return {"say": ("దగ్గర్లో ఈ పని చేసే షాప్ ఇప్పుడు ASKODOX లో లేదు. ఆపరేటర్ అధికారిక యాప్ / సైట్‌లో మీరే చేయొచ్చు." if te else
                        "No nearby shop on ASKODOX can do this right now. You can do it on the operator's official app / site."),
                "link": OFFICIAL_LINKS.get(operator, ""),
                "link_label": (OPERATORS.get(operator, {}).get("en", "") + " official").strip()}

    def _demand(self, conn: sqlite3.Connection, row: sqlite3.Row) -> None:
        day = self.now().astimezone(IST).strftime("%Y-%m-%d")
        area = (row["circle"] or "").lower()[:40]
        conn.execute("INSERT INTO svc_demand (day, service, operator, area, count) VALUES (?,?,?,?,1) ON CONFLICT"
                     " (day, service, operator, area) DO UPDATE SET count = count + 1",
                     (day, row["service"], row["operator"] or "", area))
        try:
            self.gap(f"{row['service']} {row['operator']}".strip(), {"reasons": ["no_shop_for_service"],
                                                                     "area": area})
        except Exception:
            pass

    def _alert_shop(self, shop: sqlite3.Row, rid: str) -> None:
        with closing(self._connect()) as conn:
            row = self._req(conn, rid)
        op = OPERATORS.get(row["operator"], {}).get("en", "")
        title = f"రీఛార్జ్ రిక్వెస్ట్ — {op} {row['amount_paise'] // 100}".replace("  ", " ")
        try:
            self.notify(shop["owner_user_id"], title, "2 నిమిషాల్లో Accept చేయండి · నంబర్ Accept తర్వాతే కనిపిస్తుంది",
                        "/services/shop", f"svc:{rid}:offer:{shop['id']}")
        except Exception:
            pass

    def _tell_user(self, row: sqlite3.Row, title: str, body: str, key: str) -> None:
        try:
            self.notify(row["user_id"], title, body, f"/services/request/{row['id']}", f"svc:{row['id']}:{key}")
        except Exception:
            pass

    # ------------------------------------------------------------------------------------------ user: after send --
    def mark_paid(self, user: str, rid: str, *, te: bool = True) -> Dict[str, Any]:
        """The user came back from the UPI app saying they paid (the shop still checks its own UPI)."""
        with closing(self._connect()) as conn:
            row = self._own(conn, user, rid)
            if row["state"] == "paid":
                return self.card(user, rid, te=te)
            if row["state"] == "offered" and not row["team"]:
                raise ServiceError(409, "not_accepted", "Pay after the shop accepts.")
            self._move(conn, row, "pay", user, {"paid_at": self._iso()})
            shop = self._shop(conn, row["shop_id"])
            conn.commit()
        try:
            self.notify(shop["owner_user_id"], f"{money(row['amount_paise'])} పంపారని కస్టమర్ చెప్పారు · {row['code']}",
                        "మీ UPI లో చూసి రీఛార్జ్ చేయండి", "/services/shop", f"svc:{rid}:paid")
        except Exception:
            pass
        return self.card(user, rid, te=te)

    def not_received(self, user: str, rid: str, *, te: bool = True) -> Dict[str, Any]:
        """"రీఛార్జ్ రాలేదా?": strong alert to the shop, refund to the same UPI within 24 h, an admin ticket."""
        with closing(self._connect()) as conn:
            row = self._own(conn, user, rid)
            due = self.now() + timedelta(hours=setting("svc.refund_hours"))
            self._move(conn, row, "not_received", user, {"refund_due_at": due.isoformat()})
            conn.execute("INSERT INTO svc_tickets (id, request_id, shop_id, kind, created_at) VALUES (?,?,?,?,?)",
                         (f"svt_{uuid.uuid4().hex[:12]}", rid, row["shop_id"], "not_received", self._iso()))
            shop = self._shop(conn, row["shop_id"])
            conn.commit()
        try:
            self.notify(shop["owner_user_id"], f"⚠️ రీఛార్జ్ రాలేదు అంటున్నారు · {row['code']} {money(row['amount_paise'])}",
                        "చెక్ చేయండి. చేయలేకపోతే 24 గంటల్లో అదే UPI కి డబ్బు వెనక్కి పంపండి", "/services/shop",
                        f"svc:{rid}:dispute")
        except Exception:
            pass
        return self.card(user, rid, te=te)

    def user_confirm(self, user: str, rid: str, *, sms: bool = False, sms_consent: bool = False,
                     te: bool = True) -> Dict[str, Any]:
        """The user (or, with their SMS consent, the operator SMS on their phone) says the recharge came."""
        if sms and not sms_consent:
            raise ServiceError(400, "consent", "SMS confirmation needs the user's SMS consent.")
        with closing(self._connect()) as conn:
            row = self._own(conn, user, rid)
            if row["state"] == "disputed":
                self._move(conn, row, "done", user, {"confirmed_by_user": 1, "sms_confirmed": int(sms)})
            else:
                self._move(conn, row, "confirm", user, {"confirmed_by_user": 1, "sms_confirmed": int(sms)})
            conn.execute("UPDATE svc_tickets SET status = 'closed', closed_at = ?, closed_by = ? WHERE request_id = ?"
                         " AND status = 'open'", (self._iso(), user, rid))
            conn.commit()
        return self.card(user, rid, te=te)

    def rate(self, user: str, rid: str, stars: int) -> Dict[str, Any]:
        if not 1 <= int(stars) <= 5:
            raise ServiceError(400, "stars", "1 to 5 stars.")
        with closing(self._connect()) as conn:
            row = self._own(conn, user, rid)
            if row["state"] != "done" or row["rated"]:
                raise ServiceError(409, "rate", "Only a finished request, once.")
            conn.execute("UPDATE svc_requests SET rated = ? WHERE id = ?", (int(stars), rid))
            conn.execute("UPDATE svc_shops SET rating_sum = rating_sum + ?, rating_count = rating_count + 1 WHERE id = ?",
                         (int(stars), row["shop_id"]))
            conn.commit()
        return {"ok": True}

    def reminder(self, user: str, rid: str, on: bool) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            self._own(conn, user, rid)
            conn.execute("UPDATE svc_requests SET reminder_on = ? WHERE id = ?", (int(bool(on)), rid))
            conn.commit()
        return {"ok": True, "reminder_on": bool(on)}

    def cancel(self, user: str, rid: str, *, te: bool = True) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            row = self._own(conn, user, rid)
            self._move(conn, row, "cancel", user, {"end_reason": "user_cancelled"})
            conn.commit()
        return self.card(user, rid, te=te)

    def mine(self, user: str, *, te: bool = True) -> List[Dict[str, Any]]:
        self.tick()
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT * FROM svc_requests WHERE user_id = ? AND state != 'created' ORDER BY created_at"
                                " DESC LIMIT 30", (user,)).fetchall()
            return [self._out(conn, r, user, te=te) for r in rows]

    def saved(self, user: str) -> List[Dict[str, Any]]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT * FROM svc_saved_numbers WHERE user_id = ? ORDER BY label", (user,)).fetchall()
        return [{"id": r["id"], "label": r["label"], "service": r["service"], "number_masked": mask("••••••" + r["number_tail"]),
                 "operator": r["operator"], "circle": r["circle"], "_number": _open(r["number_enc"])} for r in rows]

    def delete_saved(self, user: str, saved_id: str) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM svc_saved_numbers WHERE id = ? AND user_id = ?", (saved_id, user))
            conn.commit()
        return {"ok": True}

    def delete_user(self, user: str) -> None:
        """DPDP: the person's saved numbers go; their requests lose the number (the shop's ledger keeps amounts only)."""
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM svc_saved_numbers WHERE user_id = ?", (user,))
            conn.execute("DELETE FROM svc_signal_reports WHERE user_id = ?", (user,))
            conn.execute("DELETE FROM svc_proofs WHERE side = 'user' AND by_user = ?", (user,))
            conn.execute("UPDATE svc_requests SET number_enc = '', user_id = 'deleted' WHERE user_id = ?", (user,))
            conn.commit()

    # -------------------------------------------------------------------------------------------- shop actions --
    def my_shops(self, user: str) -> List[Dict[str, Any]]:
        import json

        with closing(self._connect()) as conn:
            self._claim(conn, user)
            conn.commit()
            rows = conn.execute("SELECT * FROM svc_shops WHERE owner_user_id = ?", (user,)).fetchall()
            return [{**self._shop_public(conn, r), "status": r["status"], "strikes": int(r["strikes"]),
                     "effect": strike_effect(int(r["strikes"])), "upi_vpa": r["upi_vpa"], "payee_name": r["payee_name"],
                     "recharge_app": r["recharge_app"], "apps": json.loads(r["apps_json"] or "{}"),
                     "services": json.loads(r["services_json"] or "[]"),
                     "wallet_paise": int(r["wallet_paise"]), "low_alert_paise": int(r["low_alert_paise"]),
                     "wallets": wallets_of(r["recharge_app"], r["wallet_paise"], r["wallets_json"]),
                     "business_id": r["business_id"], "has_location": r["lat"] is not None, "own": bool(r["own"]),
                     "workers": self._workers_out(conn, r["id"])} for r in rows]

    def shop_settings(self, user: str, shop_id: str, data: Dict[str, Any]) -> Dict[str, Any]:
        import json

        with closing(self._connect()) as conn:
            shop = self._shop_owned(conn, user, shop_id)
            sets: Dict[str, Any] = {}
            if "upi_vpa" in data:
                vpa = str(data["upi_vpa"] or "").strip()
                if vpa and not re.fullmatch(r"[\w.\-]{2,64}@[A-Za-z][\w.\-]{1,32}", vpa):
                    raise ServiceError(400, "vpa", "That UPI ID does not look right.")
                sets["upi_vpa"] = vpa
            if "payee_name" in data:
                sets["payee_name"] = str(data["payee_name"] or "")[:60]
            if "recharge_app" in data:
                if data["recharge_app"] not in RECHARGE_APPS:
                    raise ServiceError(400, "app", "Unknown recharge app.")
                sets["recharge_app"] = data["recharge_app"]
            if "apps" in data:  # {operator: app key}; empty value = use the default app
                picks = {}
                for op, key in dict(data["apps"] or {}).items():
                    if key and (op not in OPERATORS or key not in RECHARGE_APPS):
                        raise ServiceError(400, "app", "Unknown operator or recharge app.")
                    if key:
                        picks[op] = key
                sets["apps_json"] = json.dumps(picks)
            if "services" in data:
                known = {t["key"] for t in service_types()}
                sets["services_json"] = json.dumps([s for s in data["services"] if s in known])
            if "lat" in data and "lon" in data:
                sets["lat"], sets["lon"] = float(data["lat"]), float(data["lon"])
            if "area" in data:
                sets["area"] = str(data["area"] or "")[:60]
            if "open" in data:  # the shop's own pause (strike pauses stay until the admin clears them)
                sets["status"] = "active" if data["open"] else "paused"
                sets["paused_by"] = "" if data["open"] else "shop"
                if data["open"] and shop["paused_by"] == "distributor":
                    raise ServiceError(403, "paused_by_distributor", "Your distributor paused this shop.")
            if "wallet_paise" in data:
                sets["wallet_paise"] = max(0, int(data["wallet_paise"]))
            if "wallets" in data:  # {app key: paise}; the default app's balance goes to wallet_paise
                default_app = sets.get("recharge_app", shop["recharge_app"])
                others: Dict[str, int] = {}
                for key, value in dict(data["wallets"] or {}).items():
                    if key not in RECHARGE_APPS:
                        raise ServiceError(400, "app", "Unknown recharge app.")
                    if key == default_app:
                        sets["wallet_paise"] = max(0, int(value or 0))
                    else:
                        others[key] = max(0, int(value or 0))
                sets["wallets_json"] = json.dumps(others)
            if "low_alert_paise" in data:
                sets["low_alert_paise"] = max(0, int(data["low_alert_paise"]))
            if sets:
                sets["updated_at"] = self._iso()
                conn.execute(f"UPDATE svc_shops SET {', '.join(f'{k} = ?' for k in sets)} WHERE id = ?",
                             (*sets.values(), shop_id))
                conn.commit()
        return next(s for s in self.my_shops(user) if s["id"] == shop_id)

    def join_as_shop(self, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        """Any seller can offer recharges (a normal seller, no special ranking)."""
        name = str(data.get("name") or "").strip()[:80]
        if not name:
            raise ServiceError(400, "name", "Shop name is needed.")
        sid, now = f"svs_{uuid.uuid4().hex[:12]}", self._iso()
        with closing(self._connect()) as conn:
            if conn.execute("SELECT COUNT(*) FROM svc_shops WHERE owner_user_id = ?", (user,)).fetchone()[0] >= 5:
                raise ServiceError(409, "too_many", "Up to 5 shops.")
            conn.execute("INSERT INTO svc_shops (id, name, owner_user_id, owner_phone, business_id, created_at, updated_at)"
                         " VALUES (?,?,?,?,?,?,?)", (sid, name, user, phone_of_user(user),
                                                     str(data.get("business_id") or "")[:40], now, now))
            conn.commit()
        return self.shop_settings(user, sid, {k: v for k, v in data.items() if k not in ("name", "business_id")})

    def inbox(self, user: str, shop_id: str = "", *, te: bool = True) -> Dict[str, Any]:
        """The shop's open requests (offered ones show a masked number) + today's summary."""
        self.tick()
        with closing(self._connect()) as conn:
            self._claim(conn, user)
            conn.commit()
            shops = [r["id"] for r in conn.execute("SELECT id FROM svc_shops WHERE owner_user_id = ?", (user,))]
            if shop_id:
                shops = [s for s in shops if s == shop_id]
            mine = [r["id"] for r in conn.execute("SELECT id FROM svc_workers WHERE user_id = ? AND active = 1", (user,))]
            teams = self.my_teams(user)
            if not shops and not mine:
                return {"requests": [], "shops": [], "teams": teams}
            rows = []
            if shops:
                marks = ",".join("?" * len(shops))
                rows += conn.execute(f"SELECT * FROM svc_requests WHERE shop_id IN ({marks}) AND state IN"
                                     f" ('offered','accepted','paid','disputed') ORDER BY created_at", shops).fetchall()
            if mine:
                seen = {r["id"] for r in rows}
                marks = ",".join("?" * len(mine))
                rows += [r for r in conn.execute(
                    f"SELECT * FROM svc_requests WHERE worker_id IN ({marks}) AND state IN"
                    f" ('offered','accepted','paid','disputed') ORDER BY created_at", mine) if r["id"] not in seen]
            reqs = []
            for r in rows:
                out = self._out(conn, r, user, te=te)
                if r["team"] and not r["accepted_at"] and r["worker_offered_at"]:
                    out["accept_left_s"] = max(0, int(setting("svc.accept_seconds") - (
                        self.now() - datetime.fromisoformat(r["worker_offered_at"])).total_seconds()))
                elif r["state"] == "offered" and not r["team"]:
                    out["accept_left_s"] = max(0, int(setting("svc.accept_seconds") - (
                        self.now() - datetime.fromisoformat(r["offered_at"])).total_seconds()))
                if r["state"] in ("accepted", "paid") and r["accepted_at"]:
                    out["complete_left_s"] = int(setting("svc.complete_minutes") * 60 - (
                        self.now() - datetime.fromisoformat(r["accepted_at"])).total_seconds())
                reqs.append(out)
        return {"requests": reqs, "shops": self.my_shops(user), "teams": teams}

    def _shop_req(self, conn: sqlite3.Connection, user: str, rid: str) -> Tuple[sqlite3.Row, sqlite3.Row]:
        self._claim(conn, user)
        row = self._req(conn, rid)
        shop = self._shop(conn, row["shop_id"]) if row["shop_id"] else None
        if shop is None:
            raise ServiceError(404, "request", "Request not found.")
        if shop["owner_user_id"] == user:
            return row, shop
        worker = self._worker_of(conn, row["worker_id"]) if row["worker_id"] else None
        if worker is None or worker["user_id"] != user or not worker["active"]:
            raise ServiceError(404, "request", "Request not found.")
        return row, shop

    def accept(self, user: str, rid: str, *, te: bool = True) -> Dict[str, Any]:
        """The shop ACCEPTS (never automatic). Now the full number shows and the user may pay the shop's UPI."""
        with closing(self._connect()) as conn:
            row, shop = self._shop_req(conn, user, rid)
            if row["accepted_at"]:
                raise ServiceError(409, "taken", "Someone already took this request.")
            if row["team"]:
                if shop["owner_user_id"] != user and self._worker_offer_expired(row):
                    raise ServiceError(409, "too_late", "This request went to the next person.")
            elif row["state"] == "offered" and self._offer_expired(row):
                raise ServiceError(409, "too_late", "This request went to another shop.")
            if shop["owner_user_id"] == user and row["team"]:  # the owner takes it himself
                conn.execute("UPDATE svc_requests SET worker_id = '' WHERE id = ?", (rid,))
            self._payment_request(conn, row, shop, user)
            self._move(conn, row, "accept", user, {"accepted_at": self._iso()})
            conn.commit()
            fresh = self._req(conn, rid)
        if not row["team"]:
            self._tell_user(fresh, f"{shop['name']} ఒప్పుకున్నారు · {money(row['amount_paise'])} పే చేయండి",
                            "డబ్బు నేరుగా షాప్‌కి వెళ్తుంది, ASKODOX కి కాదు", "accepted")
        return self._shop_view(user, rid, te)

    def _shop_view(self, user: str, rid: str, te: bool) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            return self._out(conn, self._req(conn, rid), user, te=te)

    def money_received(self, user: str, rid: str, *, te: bool = True) -> Dict[str, Any]:
        """The shop saw the money in its own UPI (or the payment-alert matcher did)."""
        with closing(self._connect()) as conn:
            row, _ = self._shop_req(conn, user, rid)
            sets = {"money_seen_at": self._iso()}
            if row["state"] in ("accepted", "offered"):
                sets["paid_at"] = self._iso()
            self._move(conn, row, "money_seen", user, sets)
            conn.commit()
        return self._shop_view(user, rid, te)

    def done(self, user: str, rid: str, txn_id: str = "", proof: str = "", *, te: bool = True) -> Dict[str, Any]:
        """"రీఛార్జ్ అయింది": only after the money (the user said paid, or the shop saw it)."""
        import json

        with closing(self._connect()) as conn:
            row, shop = self._shop_req(conn, user, rid)
            if row["state"] in ("accepted", "offered"):
                raise ServiceError(409, "not_paid", "Wait for the money first (or tap 'money received').")
            if not row["accepted_at"]:
                raise ServiceError(409, "not_taken", "Accept it first.")
            used = app_for(shop["recharge_app"], shop["apps_json"], row["operator"])
            c = commission(row["operator"], int(row["amount_paise"]), app=used)
            wallets = wallets_of(shop["recharge_app"], shop["wallet_paise"], shop["wallets_json"])
            before = wallets.get(used, 0)
            wallet = max(0, before - int(row["amount_paise"])) if before else 0
            self._move(conn, row, "done", user, {"done_at": self._iso(), "txn_id": str(txn_id or "")[:40],
                                                 "proof": str(proof or "")[:200],
                                                 "commission_paise": c["retailer_paise"],
                                                 "dist_commission_paise": c["distributor_paise"]})
            if used == shop["recharge_app"]:
                conn.execute("UPDATE svc_shops SET wallet_paise = ? WHERE id = ?", (wallet, shop["id"]))
            elif before:
                wallets[used] = wallet
                wallets.pop(shop["recharge_app"], None)
                conn.execute("UPDATE svc_shops SET wallets_json = ? WHERE id = ?", (json.dumps(wallets), shop["id"]))
            conn.execute("UPDATE svc_tickets SET status = 'closed', closed_at = ?, closed_by = ? WHERE request_id = ? AND"
                         " status = 'open'", (self._iso(), user, rid))
            conn.commit()
            fresh = self._req(conn, rid)
        self._tell_user(fresh, f"రీఛార్జ్ అయింది · {money(row['amount_paise'])}",
                        "ఆపరేటర్ SMS వచ్చిందా? రాకపోతే 'రీఛార్జ్ రాలేదా?' నొక్కండి", "done")
        if shop["low_alert_paise"] and 0 < wallet < shop["low_alert_paise"]:
            try:
                self.notify(user, f"{RECHARGE_APPS[used]['en']} బ్యాలెన్స్ తక్కువ: {money(wallet)}", "టాప్-అప్ చేయండి",
                            "/services/shop",
                            f"svc:{shop['id']}:low:{used}:{self.now().astimezone(IST).strftime('%Y-%m-%d')}")
            except Exception:
                pass
        return self._shop_view(user, rid, te)

    def cannot_do(self, user: str, rid: str, refunded: bool = False, *, te: bool = True) -> Dict[str, Any]:
        """"చేయలేకపోయాను": not paid yet -> the next shop gets it; paid -> only with "డబ్బు వెనక్కి పంపాను"."""
        with closing(self._connect()) as conn:
            row, shop = self._shop_req(conn, user, rid)
            if row["team"] and row["state"] in ("offered", "accepted", "paid") and shop["owner_user_id"] != user:
                # a worker gives it back: the NEXT worker gets it, the money stays with this shop
                if row["accepted_at"]:
                    sets = {"accepted_at": None, "updated_at": self._iso()}
                    if row["state"] == "accepted":
                        sets["state"] = "offered"
                    conn.execute(f"UPDATE svc_requests SET {', '.join(f'{k} = ?' for k in sets)} WHERE id = ?",
                                 (*sets.values(), rid))
                self._event(conn, rid, user, "worker_gave_up", row["worker_id"])
                conn.commit()
                self._offer_next_worker(rid, reason="gave_up")
                return self._shop_view(user, rid, te) if self._can_see(user, rid) else {"id": rid, "given_back": True}
            if row["state"] in ("offered", "accepted"):
                conn.commit()
                return self._reassign(rid, actor=user, reason="shop_gave_up", te=te)
            if not refunded:
                raise ServiceError(409, "refund_first", "The customer paid: send the money back to the same UPI first.")
            self._move(conn, row, "refund", user, {"refunded_at": self._iso(), "end_reason": "shop_refunded"})
            conn.execute("UPDATE svc_tickets SET status = 'closed', closed_at = ?, closed_by = ? WHERE request_id = ? AND"
                         " status = 'open'", (self._iso(), user, rid))
            conn.commit()
            fresh = self._req(conn, rid)
        self._tell_user(fresh, f"షాప్ {money(row['amount_paise'])} వెనక్కి పంపామని చెప్పింది",
                        "మీ UPI / బ్యాంక్‌లో చూడండి. రాకపోతే మాకు చెప్పండి", "refunded")
        return self._shop_view(user, rid, te)

    def _can_see(self, user: str, rid: str) -> bool:
        try:
            with closing(self._connect()) as conn:
                self._shop_req(conn, user, rid)
            return True
        except ServiceError:
            return False

    def _offer_expired(self, row: sqlite3.Row) -> bool:
        return bool(row["offered_at"]) and (self.now() - datetime.fromisoformat(row["offered_at"])).total_seconds() > \
            setting("svc.accept_seconds")

    def _reassign(self, rid: str, *, actor: str = "system", reason: str = "no_accept", te: bool = True) -> Dict[str, Any]:
        """Offer to the next nearest shop not tried yet; none left = expired + the honest answer for the user."""
        import json

        with closing(self._connect()) as conn:
            row = self._req(conn, rid)
            if row["paid_at"] or row["team"]:
                return {"id": rid, "state": row["state"]}  # paid money / our own team never moves to another shop
            tried = json.loads(row["tried_json"] or "[]")
            found = self._candidates(conn, row["service"], row["lat"], row["lon"], tried)
            if row["state"] == "accepted":  # the shop gave up before the money: back to "offered"
                self._move(conn, row, "give_up", actor, {"accepted_at": None}, reason)
                row = self._req(conn, rid)
            if not found:
                self._move(conn, row, "expire", actor, {"end_reason": reason}, "no_more_shops")
                self._demand(conn, row)
                conn.commit()
                fresh = self._req(conn, rid)
                self._tell_user(fresh, "షాప్ దొరకలేదు", self._no_shop(row["operator"], True)["say"], "expired")
                return {"id": rid, "state": "expired"}
            shop = found[0][1]
            tried.append(shop["id"])
            self._move(conn, row, "reassign", actor, {"shop_id": shop["id"], "offered_at": self._iso(),
                                                      "tried_json": json.dumps(tried)}, f"{reason}->{shop['id']}")
            conn.commit()
        self._alert_shop(shop, rid)
        return {"id": rid, "state": "offered", "shop_id": shop["id"]}

    def summary(self, user: str, shop_id: str, day: str = "") -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            shop = self._shop_owned(conn, user, shop_id)
            day = day or self.now().astimezone(IST).strftime("%Y-%m-%d")
            rows = [r for r in conn.execute("SELECT * FROM svc_requests WHERE shop_id = ? AND state = 'done'",
                                            (shop_id,)) if r["done_at"] and
                    datetime.fromisoformat(r["done_at"]).astimezone(IST).strftime("%Y-%m-%d") == day]
            wallet, low = int(shop["wallet_paise"]), int(shop["low_alert_paise"])
            wallets = wallets_of(shop["recharge_app"], shop["wallet_paise"], shop["wallets_json"])
        return {"day": day, "count": len(rows), "amount_paise": sum(int(r["amount_paise"]) for r in rows),
                "commission_paise": sum(int(r["commission_paise"]) for r in rows), "estimate": True,
                "wallet_paise": wallet, "low_alert_paise": low, "low": bool(low and wallet < low),
                "wallets": [{"app": k, "label": RECHARGE_APPS[k]["en"], "paise": v,
                             "low": bool(low and v < low)} for k, v in wallets.items() if k != "other"]}

    def ledger_csv(self, user: str, shop_id: str = "", distributor: bool = False) -> str:
        """Per-request ledger for the shop / distributor's CA: amounts, status, txn id, ESTIMATED commission."""
        with closing(self._connect()) as conn:
            if distributor:
                dist = self._dist(conn, user)
                shops = {r["id"]: r["name"] for r in conn.execute("SELECT id, name FROM svc_shops WHERE distributor_id = ?",
                                                                  (dist["id"],))}
            else:
                shop = self._shop_owned(conn, user, shop_id)
                shops = {shop["id"]: shop["name"]}
            marks = ",".join("?" * len(shops)) or "''"
            rows = conn.execute(f"SELECT * FROM svc_requests WHERE shop_id IN ({marks}) AND state IN"
                                f" ('done','refunded','disputed','paid') ORDER BY created_at", list(shops)).fetchall()
        buf = io.StringIO()
        w = csv.writer(buf)
        w.writerow(["date", "request", "shop", "service", "operator", "number_last4", "amount_rs", "status", "txn_id",
                    "est_commission_rs", "est_distributor_rs"])
        for r in rows:
            w.writerow([str(r["created_at"])[:10], r["code"], shops.get(r["shop_id"], ""), r["service"], r["operator"],
                        r["number_tail"], f"{r['amount_paise'] / 100:.2f}", r["state"], r["txn_id"],
                        f"{r['commission_paise'] / 100:.2f}", f"{r['dist_commission_paise'] / 100:.2f}"])
        return buf.getvalue()

    # ------------------------------------------------------------------------------------------------ distributor --
    def make_distributor(self, actor: str, phone: str, name: str) -> Dict[str, Any]:
        """Staff (or the owner) turns an ASKODOX account into a distributor account."""
        key = phone_key(phone)
        if not key or not name.strip():
            raise ServiceError(400, "distributor", "Phone and name are needed.")
        with closing(self._connect()) as conn:
            # The account that signs in with this number, in whichever spelling it was made; nobody yet = the usual one.
            user = account_identity.account_of(conn, key) or f"app-phone-91{key}"
            if self._dist_row(conn, user) is None:
                conn.execute("INSERT INTO svc_distributors (id, user_id, name, created_by, created_at) VALUES (?,?,?,?,?)",
                             (f"svd_{uuid.uuid4().hex[:12]}", user, name.strip()[:80], actor, self._iso()))
                conn.commit()
            row = conn.execute("SELECT * FROM svc_distributors WHERE user_id = ?", (user,)).fetchone()
        return {"id": row["id"], "name": row["name"], "phone_masked": mask(key)}

    @staticmethod
    def _dist_row(conn: sqlite3.Connection, user: str) -> Optional[sqlite3.Row]:
        """This account's distributor row. One that was written for the same number in the other spelling (made before the
        person signed in, or before 2026-12-28) becomes theirs now."""
        row = conn.execute("SELECT * FROM svc_distributors WHERE user_id = ?", (user,)).fetchone()
        phone = phone_of_user(user)
        if row is not None or not phone or account_identity.account_of(conn, phone) not in ("", user):
            return row
        if look_first.update(conn, "svc_distributors", "user_id = ?", (user,), "user_id IN (?, ?)",
                             (f"app-phone-91{phone}", f"app-phone-{phone}")):
            conn.commit()
            row = conn.execute("SELECT * FROM svc_distributors WHERE user_id = ?", (user,)).fetchone()
        return row

    def _dist(self, conn: sqlite3.Connection, user: str) -> sqlite3.Row:
        row = self._dist_row(conn, user)
        if row is None:
            raise ServiceError(403, "not_distributor", "Not a distributor account.")
        return row

    def add_retailer(self, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        """A distributor adds / invites a retailer: name, phone, shop name, UPI VPA, which recharge app."""
        import json

        key = phone_key(data.get("phone"))
        if not key:
            raise ServiceError(400, "phone", "A 10-digit mobile number is needed.")
        shop_name = str(data.get("shop_name") or "").strip()[:80]
        if not shop_name:
            raise ServiceError(400, "shop_name", "Shop name is needed.")
        vpa = str(data.get("upi_vpa") or "").strip()
        if vpa and not re.fullmatch(r"[\w.\-]{2,64}@[A-Za-z][\w.\-]{1,32}", vpa):
            raise ServiceError(400, "vpa", "That UPI ID does not look right.")
        app = str(data.get("recharge_app") or "other")
        if app not in RECHARGE_APPS:
            raise ServiceError(400, "app", "Unknown recharge app.")
        services = [s for s in (data.get("services") or ["mobile_prepaid", "dth"]) if s in {t["key"] for t in service_types()}]
        with closing(self._connect()) as conn:
            dist = self._dist(conn, user)
            sid, now = f"svs_{uuid.uuid4().hex[:12]}", self._iso()
            owner = account_identity.account_of(conn, key)
            conn.execute("INSERT INTO svc_shops (id, name, owner_user_id, owner_phone, upi_vpa, payee_name, recharge_app,"
                         " services_json, distributor_id, area, created_at, updated_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
                         (sid, shop_name, owner, key, vpa, str(data.get("name") or "")[:60], app, json.dumps(services),
                          dist["id"], str(data.get("area") or "")[:60], now, now))
            conn.commit()
        if owner:
            try:
                self.notify(owner, f"{dist['name']} మిమ్మల్ని రీఛార్జ్ రిటైలర్‌గా చేర్చారు", "షాప్ లొకేషన్ సెట్ చేయండి",
                            "/services/shop", f"svc:invite:{sid}")
            except Exception:
                pass
        return next(r for r in self.retailers(user) if r["id"] == sid)

    def retailers(self, user: str) -> List[Dict[str, Any]]:
        with closing(self._connect()) as conn:
            dist = self._dist(conn, user)
            out = []
            for r in conn.execute("SELECT * FROM svc_shops WHERE distributor_id = ? ORDER BY name", (dist["id"],)):
                open_n = conn.execute("SELECT COUNT(*) FROM svc_requests WHERE shop_id = ? AND state IN"
                                      " ('offered','accepted','paid','disputed')", (r["id"],)).fetchone()[0]
                out.append({**self._shop_public(conn, r), "status": r["status"], "paused_by": r["paused_by"],
                            "joined": bool(r["owner_user_id"]), "phone_masked": mask(r["owner_phone"]),
                            "recharge_app": r["recharge_app"], "strikes": int(r["strikes"]), "open": int(open_n),
                            "has_upi": bool(r["upi_vpa"])})
            return out

    def pause_retailer(self, user: str, shop_id: str, paused: bool) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            dist = self._dist(conn, user)
            shop = self._shop(conn, shop_id)
            if shop["distributor_id"] != dist["id"]:
                raise ServiceError(404, "shop", "Not your retailer.")
            conn.execute("UPDATE svc_shops SET status = ?, paused_by = ?, updated_at = ? WHERE id = ?",
                         ("paused" if paused else "active", "distributor" if paused else "", self._iso(), shop_id))
            conn.commit()
        return next(r for r in self.retailers(user) if r["id"] == shop_id)

    def distributor_requests(self, user: str, *, te: bool = True) -> List[Dict[str, Any]]:
        """The distributor sees its retailers' requests -- always with a MASKED number (only the shop sees it)."""
        with closing(self._connect()) as conn:
            dist = self._dist(conn, user)
            rows = conn.execute("SELECT q.* FROM svc_requests q JOIN svc_shops s ON s.id = q.shop_id WHERE"
                                " s.distributor_id = ? ORDER BY q.created_at DESC LIMIT 100", (dist["id"],)).fetchall()
            return [self._out(conn, r, user, te=te) for r in rows]

    # ------------------------------------------------------------------------------------------ timers + trust --
    def tick(self) -> Dict[str, int]:
        """Moves the clocks: 2 min accept -> next shop; 10 min complete -> reminders; 24 h refund -> a strike."""
        moved = {"reassigned": 0, "reminded": 0, "strikes": 0, "expiry": 0}
        try:
            with closing(self._connect()) as conn:
                offered = [r["id"] for r in conn.execute("SELECT * FROM svc_requests WHERE state = 'offered' AND team = 0")
                           if self._offer_expired(r) and not r["paid_at"]]
                team_late = [r["id"] for r in conn.execute("SELECT * FROM svc_requests WHERE team = 1 AND accepted_at IS"
                                                           " NULL AND state IN ('offered','paid') AND worker_id != ''")
                             if self._worker_offer_expired(r)]
                working = conn.execute("SELECT * FROM svc_requests WHERE state IN ('accepted','paid')").fetchall()
                late = conn.execute("SELECT * FROM svc_requests WHERE state = 'disputed' AND refund_due_at IS NOT NULL"
                                    " AND refund_due_at < ?", (self._iso(),)).fetchall()
        except sqlite3.Error:
            return moved
        for rid in offered:
            self._reassign(rid)
            moved["reassigned"] += 1
        for rid in team_late:
            self._offer_next_worker(rid, reason="no_accept")
            moved["reassigned"] += 1
        limit = setting("svc.complete_minutes") * 60
        for r in working:
            if not r["accepted_at"]:
                continue
            gone = (self.now() - datetime.fromisoformat(r["accepted_at"])).total_seconds()
            due_n = 1 if gone >= limit / 2 else 0
            due_n += 1 if gone >= limit else 0
            if due_n > int(r["reminders"]):
                with closing(self._connect()) as conn:
                    conn.execute("UPDATE svc_requests SET reminders = ? WHERE id = ?", (due_n, r["id"]))
                    shop = conn.execute("SELECT owner_user_id FROM svc_shops WHERE id = ?", (r["shop_id"],)).fetchone()
                    conn.commit()
                if shop is not None:
                    try:
                        self.notify(shop["owner_user_id"], f"⏰ {r['code']} {money(r['amount_paise'])} ఇంకా పూర్తి కాలేదు",
                                    "రీఛార్జ్ చేసి 'రీఛార్జ్ అయింది' నొక్కండి", "/services/shop",
                                    f"svc:{r['id']}:remind:{due_n}")
                    except Exception:
                        pass
                moved["reminded"] += 1
        for r in self._expiry_due():
            self._tell_user(r, "రేపు మీ ప్లాన్ గడువు ముగుస్తుంది",
                            f"{OPERATORS.get(r['operator'], {}).get('en', '')} ••{r['number_tail']} · మళ్లీ రీఛార్జ్ చేయాలంటే ఇక్కడ నొక్కండి",
                            "expiry")
            moved["expiry"] += 1
        for r in late:
            with closing(self._connect()) as conn:
                row = self._req(conn, r["id"])
                if row["state"] != "disputed" or not row["refund_due_at"] or row["refund_due_at"] >= self._iso():
                    continue
                conn.execute("UPDATE svc_requests SET refund_due_at = NULL WHERE id = ?", (r["id"],))
                self._add_strike(conn, r["shop_id"], "system", f"no_refund:{r['code']}")
                conn.execute("UPDATE svc_tickets SET kind = 'refund_overdue' WHERE request_id = ? AND status = 'open'",
                             (r["id"],))
                self._event(conn, r["id"], "system", "strike", "refund_overdue")
                conn.commit()
            moved["strikes"] += 1
        try:
            cutoff = (self.now() - timedelta(days=PROOF_KEEP_DAYS)).isoformat()
            with closing(self._connect()) as conn:
                if look_first.delete(conn, "svc_proofs", "created_at < ?", (cutoff,)):
                    conn.commit()
        except sqlite3.Error:
            pass
        return moved

    def _expiry_due(self) -> List[sqlite3.Row]:
        """Done requests whose user asked for the expiry reminder, on the plan's last day; marked so it goes once."""
        import json

        out = []
        try:
            with closing(self._connect()) as conn:
                for r in conn.execute("SELECT * FROM svc_requests WHERE state = 'done' AND reminder_on = 1 AND"
                                      " expiry_reminded = 0 AND plan_json != ''").fetchall():
                    days = int((json.loads(r["plan_json"] or "{}") or {}).get("days") or 0)
                    if expiry_reminder_due(r["done_at"], days, self.now()):
                        conn.execute("UPDATE svc_requests SET expiry_reminded = 1 WHERE id = ?", (r["id"],))
                        out.append(r)
                conn.commit()
        except (sqlite3.Error, ValueError):
            return out
        return out

    def _add_strike(self, conn: sqlite3.Connection, shop_id: str, actor: str, why: str) -> None:
        conn.execute("UPDATE svc_shops SET strikes = strikes + 1, updated_at = ? WHERE id = ?", (self._iso(), shop_id))
        shop = conn.execute("SELECT * FROM svc_shops WHERE id = ?", (shop_id,)).fetchone()
        if shop is not None:
            try:
                self.notify(shop["owner_user_id"], f"స్ట్రైక్ {shop['strikes']} · రీఛార్జ్ డబ్బు వెనక్కి ఇవ్వలేదు",
                            "2 స్ట్రైక్స్ = రీఛార్జ్ సర్వీస్ ఆగుతుంది, 3 = కనిపించదు", "/services/shop",
                            f"svc:{shop_id}:strike:{shop['strikes']}")
            except Exception:
                pass

    # --------------------------------------------------------------------------------------------------- admin --
    # ------------------------------------------------------------------------------------------------- proofs --
    def add_proof(self, user: str, rid: str, side: str, data_b64: str, *, te: bool = True) -> Dict[str, Any]:
        """A picture as proof. Shop staff: the recharge app's success screen (after the money). User: a screenshot
        only when they say it did not come (a dispute) -- never asked for otherwise. Kept 90 days, staff can see it."""
        data, mime = proof_image(data_b64)
        with closing(self._connect()) as conn:
            if side == "shop":
                row, shop = self._shop_req(conn, user, rid)
                if row["state"] not in ("paid", "done", "disputed", "refunded"):
                    raise ServiceError(409, "not_paid", "Proof comes after the money and the recharge.")
            else:
                row = self._own(conn, user, rid)
                shop = self._shop(conn, row["shop_id"]) if row["shop_id"] else None
                if row["state"] != "disputed":
                    raise ServiceError(409, "no_dispute", "A screenshot is needed only when the recharge did not come.")
            count = conn.execute("SELECT COUNT(*) FROM svc_proofs WHERE request_id = ? AND side = ?",
                                 (rid, side)).fetchone()[0]
            if count >= PROOF_PER_SIDE:
                raise ServiceError(409, "too_many", "Already 3 pictures.")
            pid = f"svp_{uuid.uuid4().hex[:16]}"
            conn.execute("INSERT INTO svc_proofs (id, request_id, side, by_user, mime, data, created_at) VALUES"
                         " (?,?,?,?,?,?,?)", (pid, rid, side, user, mime, data, self._iso()))
            self._event(conn, rid, user, "proof", side)
            conn.commit()
        try:
            if side == "user" and shop is not None and shop["owner_user_id"]:
                self.notify(shop["owner_user_id"], f"స్క్రీన్‌షాట్ పంపారు · {row['code']}",
                            "కస్టమర్ రీఛార్జ్ రాలేదని చూపించారు. చెక్ చేయండి", "/services/shop", f"svc:{pid}")
            elif side == "shop" and row["state"] == "disputed" and row["user_id"] not in ("", "deleted"):
                self.notify(row["user_id"], f"షాప్ ప్రూఫ్ పంపింది · {row['code']}",
                            "రీఛార్జ్ అయినట్లు షాప్ ఫోటో పెట్టింది. చూడండి", f"/services/request/{rid}", f"svc:{pid}")
        except Exception:
            pass
        return self.card(user, rid, te=te) if side == "user" else self._shop_view(user, rid, te)

    def proof(self, user: str, rid: str, pid: str) -> Tuple[bytes, str]:
        """The picture, only for the person who asked, the shop (owner / the staff on it) -- or staff via admin."""
        with closing(self._connect()) as conn:
            row = self._req(conn, rid)
            if row["user_id"] != user:
                self._shop_req(conn, user, rid)
            p = conn.execute("SELECT data, mime FROM svc_proofs WHERE id = ? AND request_id = ?", (pid, rid)).fetchone()
        if p is None:
            raise ServiceError(404, "proof", "Picture not found.")
        return bytes(p["data"]), p["mime"]

    def admin_proof(self, pid: str) -> Tuple[bytes, str]:
        with closing(self._connect()) as conn:
            p = conn.execute("SELECT data, mime FROM svc_proofs WHERE id = ?", (pid,)).fetchone()
        if p is None:
            raise ServiceError(404, "proof", "Picture not found.")
        return bytes(p["data"]), p["mime"]

    def admin_overview(self) -> Dict[str, Any]:
        import json

        with closing(self._connect()) as conn:
            shops = [{**self._shop_public(conn, r), "status": r["status"], "strikes": int(r["strikes"]),
                      "effect": strike_effect(int(r["strikes"])), "owner_set": bool(r["owner_user_id"]),
                      "owner_phone_masked": mask(r["owner_phone"]), "has_upi": bool(r["upi_vpa"]),
                      "services": json.loads(r["services_json"] or "[]"), "distributor_id": r["distributor_id"],
                      "seed_key": r["seed_key"], "own": bool(r["own"]), "workers": self._workers_out(conn, r["id"])}
                     for r in conn.execute("SELECT * FROM svc_shops ORDER BY name")]
            tickets = [{**dict(r), "proofs": [{"id": p["id"], "side": p["side"]} for p in conn.execute(
                "SELECT id, side FROM svc_proofs WHERE request_id = ? ORDER BY created_at", (r["request_id"],))]}
                for r in conn.execute("SELECT * FROM svc_tickets WHERE status = 'open' ORDER BY created_at")]
            states = {r[0]: r[1] for r in conn.execute("SELECT state, COUNT(*) FROM svc_requests GROUP BY state")}
            demand = [dict(r) for r in conn.execute("SELECT * FROM svc_demand ORDER BY day DESC, count DESC LIMIT 60")]
            dists = [dict(r) for r in conn.execute("SELECT id, name, created_at FROM svc_distributors")]
        return {"shops": shops, "tickets": tickets, "states": states, "demand": demand, "distributors": dists}

    def admin_shop(self, actor: str, shop_id: str, data: Dict[str, Any]) -> Dict[str, Any]:
        """Staff: set the owner phone / UPI of a seeded shop, clear strikes, pause / unhide."""
        with closing(self._connect()) as conn:
            self._shop(conn, shop_id)
            sets: Dict[str, Any] = {}
            if "owner_phone" in data:
                key = phone_key(data["owner_phone"])
                if not key:
                    raise ServiceError(400, "phone", "10-digit mobile number.")
                sets["owner_phone"] = key
                sets["owner_user_id"] = ""
            if "upi_vpa" in data:
                vpa = str(data["upi_vpa"] or "").strip()
                if vpa and not re.fullmatch(r"[\w.\-]{2,64}@[A-Za-z][\w.\-]{1,32}", vpa):
                    raise ServiceError(400, "vpa", "That UPI ID does not look right.")
                sets["upi_vpa"] = vpa
            if data.get("clear_strikes"):
                sets["strikes"] = 0
            if "own" in data:
                sets["own"] = int(bool(data["own"]))
            if "status" in data and data["status"] in ("active", "paused"):
                sets["status"] = data["status"]
                sets["paused_by"] = "" if data["status"] == "active" else "admin"
            if sets:
                sets["updated_at"] = self._iso()
                conn.execute(f"UPDATE svc_shops SET {', '.join(f'{k} = ?' for k in sets)} WHERE id = ?",
                             (*sets.values(), shop_id))
                conn.commit()
        return next(s for s in self.admin_overview()["shops"] if s["id"] == shop_id)

    def admin_strike(self, actor: str, shop_id: str) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            self._shop(conn, shop_id)
            self._add_strike(conn, shop_id, actor, "admin")
            conn.commit()
        return next(s for s in self.admin_overview()["shops"] if s["id"] == shop_id)

    def close_ticket(self, actor: str, ticket_id: str, note: str = "") -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            conn.execute("UPDATE svc_tickets SET status = 'closed', closed_at = ?, closed_by = ?, note = ? WHERE id = ?",
                         (self._iso(), actor, note[:200], ticket_id))
            conn.commit()
        return {"ok": True}

    # ---------------------------------------------------------------------------------- payment-alert hook --
    def payment_seen(self, rid: str) -> None:
        """Called when the shop's payment-alert matcher matched (or the owner confirmed) this request's money."""
        with closing(self._connect()) as conn:
            payment_seen_in(conn, rid, self._iso())
            conn.commit()


def _open_eq(conn: sqlite3.Connection, user: str, number: str, rid: str) -> bool:
    """The last confirmed request with the same last 4 digits really is this number (sealed values compared opened)."""
    row = conn.execute("SELECT number_enc FROM svc_requests WHERE user_id = ? AND number_tail = ? AND confirmed = 1 AND"
                       " id != ? ORDER BY created_at DESC LIMIT 1", (user, number[-4:], rid)).fetchone()
    return row is not None and _open(row["number_enc"]) == number


def payment_seen_in(conn: sqlite3.Connection, rid: str, at: str) -> bool:
    """The shop's payment-alert matcher saw this request's money (runs on the matcher's OWN connection, same DB):
    accepted -> paid, paid stays paid; the time is kept so the shop card says "₹299 మీ UPI కి వచ్చింది"."""
    try:
        row = conn.execute("SELECT state, money_seen_at FROM svc_requests WHERE id = ?", (rid,)).fetchone()
    except sqlite3.Error:
        return False
    if row is None or row["state"] not in ("offered", "accepted", "paid") or row["money_seen_at"]:
        return False
    conn.execute("UPDATE svc_requests SET state = 'paid', money_seen_at = ?, paid_at = COALESCE(paid_at, ?),"
                 " updated_at = ? WHERE id = ?", (at, at, at, rid))
    conn.execute("INSERT INTO svc_events (request_id, at, actor, action, detail) VALUES (?,?,?,?,?)",
                 (rid, at, "payment_alert", "money_seen", ""))
    return True
