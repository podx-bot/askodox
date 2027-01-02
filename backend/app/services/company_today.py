"""ASKODOX today: the owner's ONE page of the company (owner 2026-12-26, docs/designs/full-setup part C).

Money in, what every service cost, what one order costs, the free trials, where new shops and buyers stop, who waits for care, the
company agents' reports, and every price / limit / switch in boxes. It counts nothing twice: money = the ledger and the plan terms,
AI = ``ai_usage_meter``, orders = ``online_plans``, tickets = ``support_desk``, bills that came = ``own_bills``.

* Every figure = one INDIA day, or the month up to that day.
* Every row says what it is: ``measured`` (counted), ``estimate``, or ``typed`` (a month's bill a person wrote here).
* A thing with nothing recorded is None = "no data", never 0.
"""
from __future__ import annotations

import importlib
import logging
import sqlite3
from calendar import monthrange
from contextlib import closing
from datetime import date, datetime, time, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Set

from app.services import ai_usage_meter as meter
from app.services import online_plans, platform_settings
from app.services import shop_plans as sp
from app.services.account_identity import phone_key

log = logging.getLogger(__name__)
IST = online_plans.IST

# What a month's bill can be typed for -> (name, is its use counted by the meter too: then the bill is only to compare).
SERVICES = {
    "claude": ("Claude (Haiku)", True), "elevenlabs": ("ElevenLabs గొంతు", True), "sarvam": ("Sarvam వినడం", True), "search": ("వెతకడం (Brave, Serper)", True),
    "pictures": ("OpenAI, Gemini", True), "maps": ("Google Maps", False), "sms": ("OTP SMS (Firebase)", False), "server": ("Railway సర్వర్", False),
    "shorebird": ("Shorebird", False), "other": ("మిగతావి", False),
}
# The settings of other parts shown here when they exist (key -> words); they live in the platform settings.
OTHER_SETTINGS = {
    "demand.visit_fee": "ఇంటికి వచ్చి చూడటానికి ₹ (పనివాళ్ళు తమ ధర చెప్పకపోతే)", "demand.visit_cancel": "పనివాళ్ళు బయల్దేరాక రద్దు చేస్తే ₹ (0 = ఏమీ లేదు)",
    "care.food_minutes": "ఫుడ్ ఆర్డర్ ఫిర్యాదు: షాపు ఇన్ని నిమిషాల్లో చెప్పాలి", "care.other_hours": "వేరే ఆర్డర్ ఫిర్యాదు: ఇన్ని గంటల్లో",
    "care.close_days": "జవాబు లేకపోతే ఇన్ని రోజులకి ఫిర్యాదు ముగుస్తుంది", "care.everybody": "కేర్ అందరికీ (0 = staff, testers మాత్రమే)",
    "chief.on": "కొనుగోలు అమ్మకాల CEO (1 = on)", "company.on": "కంపెనీ ఏజెంట్లు (1 = on)", "company.rupees_a_night": "కంపెనీ ఏజెంట్లకి రాత్రికి ₹ హద్దు",
    "checker.on": "జవాబులు చెక్ చేసే ఏజెంట్ (1 = on)", "checker.rupees_a_day": "జవాబులు చెక్ చేయడానికి రోజుకి ₹ హద్దు",
    "checker.again_rupees_a_day": "సరిచేసిన తప్పులు మళ్లీ అడిగి చూడటానికి రోజుకి ₹ హద్దు",
    "company.meeting_rupees_a_day": "AI టీమ్ మీటింగ్‌కి రోజుకి ₹ హద్దు (వినడం, జవాబులు, వాయిస్)",
}
SCHEMA = "CREATE TABLE IF NOT EXISTS company_month_bills (month TEXT NOT NULL, service TEXT NOT NULL, paise INTEGER NOT NULL, by TEXT NOT NULL," \
         " at TEXT NOT NULL, PRIMARY KEY (month, service))"
CAME = ("handed", "delivered", "done", "served")


def _row(label: str, day: Any, month: Any, basis: str, note: str = "", unit: str = "paise") -> Dict[str, Any]:
    return {"label": label, "day": day, "month": month, "unit": unit, "basis": basis, "note": note}


class _Read:
    """Reads for one day and its month so far; a table nobody made yet = nothing recorded."""

    def __init__(self, conn: sqlite3.Connection, day: date) -> None:
        self.conn, self.day, self.first = conn, day.isoformat(), day.replace(day=1).isoformat()
        utc = lambda d: datetime.combine(d, time(), IST).astimezone(timezone.utc).isoformat()  # noqa: E731
        self.from_day, self.from_month, self.till = utc(day), utc(day.replace(day=1)), utc(day + timedelta(days=1))

    def all(self, sql: str, args: Any = ()) -> List[tuple]:
        try:
            return [tuple(r) for r in self.conn.execute(sql, args).fetchall()]
        except sqlite3.OperationalError:
            return []

    def both(self, sql: str) -> List[Any]:
        """[day, month so far] of a query with ``:a`` <= x < ``:b`` in UTC; nothing recorded = None."""
        out = []
        for start in (self.from_day, self.from_month):
            got = self.all(sql, {"a": start, "b": self.till})
            out.append(int(got[0][0]) if got and got[0][0] is not None else None)
        return out


def money_in(r: _Read) -> List[Dict[str, Any]]:
    live = "t.mode = 'live' AND t.created_at >= :a AND t.created_at < :b"
    plans = r.both(f"SELECT SUM(price_paise) FROM shop_plan_terms t WHERE t.purchase_id NOT LIKE 'trial:%' AND {live}")
    recharge = r.both(f"SELECT SUM(delta_paise) FROM ai_credit_ledger t WHERE t.kind = 'topup' AND {live}")
    gst = r.both(f"SELECT SUM(p.gst_paise) FROM shop_plan_terms t JOIN billing_purchases p ON p.id = t.purchase_id WHERE {live}")
    back = r.both("SELECT CAST(ROUND(SUM(amount) * 100) AS INTEGER) FROM billing_purchases WHERE status = 'REFUNDED' AND mode = 'live' AND updated_at >= :a AND updated_at < :b")
    over = r.both(f"SELECT -SUM(delta_paise) FROM ai_credit_ledger t WHERE t.feature = '{online_plans.FEATURE}' AND {live}")
    return [_row("షాపు ప్లాన్‌లు (GST కాకుండా)", *plans, "measured"),
            _row("రీఛార్జ్‌లు", *recharge, "measured", "కట్టినంత. ఇందులో GST ఉందా లేదా మీ CA చెప్పాలి"),
            _row("ప్లాన్‌ల మీద GST", *gst, "measured", "ఇది మనది కాదు, ప్రభుత్వానికి కట్టాలి"),
            _row("తిరిగి ఇచ్చినవి", *back, "measured", "పైన ప్లాన్‌లు, రీఛార్జ్‌ల నుంచి తీసేయాలి"),
            _row("ప్లాన్ దాటిన ఆర్డర్లకి రీఛార్జ్ నుంచి వాడినది (GST తో)", *over, "measured", "పైన రీఛార్జ్‌లోదే, మళ్ళీ కలపకూడదు")]


_METERED = (  # (words, which rows of the meter)
    ("Claude (Haiku): మాటలు", "claude", lambda p, f: p == "anthropic" and f != "image"), ("Claude (Haiku): ఫోటోలు, కెమెరా చదవడం", "claude", lambda p, f: p == "anthropic" and f == "image"),
    ("గొంతు (చెప్పడం)", "elevenlabs", lambda p, f: f == "voice_out"), ("వినడం (మాట నుంచి రాత)", "sarvam", lambda p, f: f == "voice_in"),
    ("వెతకడం", "search", lambda p, f: f == "web_search"), ("OpenAI, Gemini: ఫోటోలు, బ్యాకప్", "pictures", lambda p, f: p in ("openai", "gemini") and f in ("chat", "image")),
)


def costs(r: _Read, db_path: str) -> Dict[str, Any]:
    prices, names = meter.prices(db_path), ("day", "provider", "feature", "model", "calls", "input_tokens", "output_tokens", "chars", "seconds", "cache_read_tokens", "cache_write_tokens")
    used = [dict(zip(names, x)) for x in r.all(f"SELECT {', '.join(names)} FROM ai_usage_daily WHERE day >= ? AND day <= ?", (r.first, r.day))]
    typed = {s: int(p) for s, p in r.all("SELECT service, paise FROM company_month_bills WHERE month = ?", (r.day[:7],))}
    days = monthrange(int(r.day[:4]), int(r.day[5:7]))[1]
    out, seen, total = [], set(), [0, 0]
    for label, service, mine in _METERED:
        rows = [x for x in used if mine(x["provider"], x["feature"])]
        both = [round(sum(meter.cost_inr(prices, x) for x in part) * 100) if part else None for part in ([x for x in rows if x["day"] == r.day], rows)]
        note = "వాడకం లెక్కపెట్టింది × మన ధరల పట్టిక"
        if service in typed and service not in seen:
            note += f". వచ్చిన నెల బిల్లు ₹{typed[service] / 100:,.0f}"
        seen.add(service)
        out.append(_row(label, *both, "measured", note))
        total = [a + (b or 0) for a, b in zip(total, both)]
    camera = [r.all("SELECT SUM(cost_paise) FROM camera_ai_costs WHERE day >= ? AND day <= ?", (start, r.day)) for start in (r.day, r.first)]
    out.append(_row("అందులో కెమెరా", *[round(c[0][0]) if c and c[0][0] is not None else None for c in camera], "measured", "పైన Claude లోదే, మళ్ళీ కలపలేదు"))
    maps = [r.all("SELECT SUM(calls) FROM growth_api_usage WHERE provider LIKE 'google%' AND day >= ? AND day <= ?", (start, r.day)) for start in (r.day, r.first)]
    out.append(_row("Google Maps ఎన్నిసార్లు అడిగాం", *[c[0][0] if c else None for c in maps], "measured", "రోజు ఉదయం 5:30 కి మొదలవుతుంది (UTC)", "count"))
    for service, (label, metered) in SERVICES.items():
        if metered:
            continue
        share = round(typed[service] / days) if service in typed else None
        month = share * int(r.day[8:]) if share is not None else None
        out.append(_row(label, share, month, "typed", f"నెల బిల్లు ₹{typed[service] / 100:,.0f}, రోజులకి పంచాం" if service in typed else "నెల బిల్లు కింద రాయండి"))
        total = [a + (b or 0) for a, b in zip(total, (share, month))]
    missing = [SERVICES[s][0] for s in SERVICES if not SERVICES[s][1] and s not in typed]
    known = any(x["day"] is not None or x["month"] is not None for x in out)
    out.append(_row("మొత్తం (తెలిసినవి)", *(total if known else (None, None)), "estimate", ("ఇందులో లేనివి: " + ", ".join(missing)) if missing else ""))
    return {"rows": out, "typed": typed}


def order_cost(r: _Read) -> List[Dict[str, Any]]:
    orders = [r.all("SELECT COUNT(*) FROM online_orders WHERE back_at IS NULL AND day >= ? AND day <= ?", (start, r.day)) for start in (r.day, r.first)]
    count = [(o[0][0] or None) if o else None for o in orders]
    talks = [r.all("SELECT SUM(chat_paise + voice_out_paise + voice_in_paise + other_paise), COUNT(*) FROM ai_talk_costs WHERE kind = 'counter' AND turns > 0 AND"
                   " day >= ? AND day <= ?", (start, r.day)) for start in (r.day, r.first)]
    spent = [t[0][0] if t and t[0][1] else None for t in talks]
    each = [round(s / c) if s is not None and c else None for s, c in zip(spent, count)]
    rest = online_plans.boxes(r.conn)["trial.rest_paise"]
    return [_row("ఆన్‌లైన్ ఆర్డర్లు", *count, "measured", "కస్టమర్ ఫోన్ నుంచి, షాపు ఒప్పుకున్నవి", "count"),
            _row("ఒక ఆర్డర్‌కి మాటల ఖర్చు", *each, "measured", "ఆ రోజు షాపు మాటలన్నీ (కొననివి కూడా) ÷ ఆర్డర్లు"),
            _row("ఒక ఆర్డర్‌కి మిగతా ఖర్చు", rest, rest, "estimate", "SMS, మ్యాప్, వెతకడం, కేర్: కింద బాక్స్‌లో మార్చండి"),
            _row("ఒక ఆర్డర్‌కి మొత్తం", *[e + rest if e is not None else None for e in each], "estimate")]


def trials(r: _Read, now: datetime, names: bool) -> Dict[str, Any]:
    cost, box = online_plans.trial_cost(r.conn), online_plans.boxes(r.conn)
    running = []
    for term_id, business_id, starts, ends, snap, mode in r.all(
            "SELECT t.id, s.business_id, t.starts_at, t.ends_at, t.snap, t.mode FROM shop_plan_terms t JOIN shop_plan_shops s ON s.term_id = t.id WHERE t.code = ? AND"
            " t.status = 'ACTIVE' AND t.ends_at > ? ORDER BY t.ends_at", (sp.FREE_TRIAL["code"], now.isoformat())):
        name = r.all("SELECT name FROM pos_businesses WHERE id = ?", (business_id,))
        running.append({"shop": name[0][0] if names and name else f"షాపు …{business_id[-4:]}", "days_left": max(0, (datetime.fromisoformat(ends) - now).days),
                        "used": online_plans.used(r.conn, term_id), "orders": sp.spec_of({"code": sp.FREE_TRIAL["code"], "snap": snap}).get("orders"), "mode": mode})
    waiting = r.all("SELECT state, COUNT(*) FROM online_trial_waits GROUP BY state")
    return {"running": running, "began": cost["shops"], "limit_paise": box["trial.cap_rupees"] * 100, **{k: cost[k] for k in ("paise", "measured_paise", "estimate_paise")},
            "waiting": dict(waiting).get("waiting", 0), "later": dict(waiting).get("later", 0)}


def _way(steps: List[str], people: List[tuple]) -> List[Dict[str, Any]]:
    """people = (joined on the day itself?, how many of the steps they did, one after the other)."""
    out = []
    for i, label in enumerate(steps):
        came = [sum(1 for on_day, far in people if far > i and (on_day or not only)) for only in (True, False)]
        stopped = [sum(1 for on_day, far in people if far == i + 1 and (on_day or not only)) for only in (True, False)]
        last = i == len(steps) - 1
        out.append({"label": label, "day": came[0], "month": came[1], "stopped_day": None if last else stopped[0], "stopped_month": None if last else stopped[1]})
    return out


def _far(*done: bool) -> int:
    n = 0
    for step in done:
        if not step:
            break
        n += 1
    return n


SHOP_STEPS = ["షాపు మొదలుపెట్టారు", "ఐటమ్స్ పెట్టారు", "మొదటి బిల్లు లేదా ఆర్డర్", "కస్టమర్ ఫోన్ నుంచి ఆర్డర్ వచ్చింది", "3 రోజులు వాడారు"]
BUYER_STEPS = ["యాప్‌లో చేరారు", "షాపుకి ఆర్డర్ పెట్టారు", "ఆర్డర్ అందింది", "మళ్ళీ ఆర్డర్ పెట్టారు"]


def ways(r: _Read, team: Set[str]) -> Dict[str, Any]:
    """New shops and new buyers of the month so far: how far each came. Our own staff are left out."""
    shops, args = [], (r.from_month, r.till)
    for business_id, owner, at in r.all("SELECT id, owner_user_id, created_at FROM pos_businesses WHERE created_at >= ? AND created_at < ?", args):
        if phone_key(owner) in team:
            continue
        has = lambda sql: bool(r.all(sql, (business_id,)))  # noqa: E731
        days = r.all("SELECT COUNT(*) FROM shop_activity_days WHERE business_id = ?", (business_id,))
        shops.append((at >= r.from_day, _far(True, has("SELECT 1 FROM pos_products WHERE business_id = ? LIMIT 1"),
                                             has("SELECT 1 FROM pos_invoices WHERE business_id = ? LIMIT 1") or has("SELECT 1 FROM pos_desk_orders WHERE business_id = ? LIMIT 1"),
                                             has("SELECT 1 FROM online_orders WHERE business_id = ? LIMIT 1"), bool(days and days[0][0] >= 3))))
    owners = {o for (o,) in r.all("SELECT owner_user_id FROM pos_businesses")}
    buyers = []
    for user, at in r.all("SELECT user_id, created_at FROM auth_accounts WHERE created_at >= ? AND created_at < ?", args):
        if user in owners or phone_key(user) in team:
            continue
        stages = [s for (s,) in r.all("SELECT stage FROM pos_desk_orders WHERE customer_user = ?", (user,))]
        buyers.append((at >= r.from_day, _far(True, bool(stages), any(s in CAME for s in stages), len(stages) > 1)))
    return {"shops": _way(SHOP_STEPS, shops) if shops else [], "buyers": _way(BUYER_STEPS, buyers) if buyers else []}


def _part(module: str, job: Callable[[Any], Any]) -> Any:
    """Another part's own function; None = that part is not here yet."""
    try:
        return job(importlib.import_module(f"app.services.{module}"))
    except ModuleNotFoundError:
        return None
    except Exception:
        log.exception("company_today: %s could not be read", module)
        return None


def care(r: _Read, db_path: str) -> Dict[str, Any]:
    from app.services.support_desk import desk

    cases = _part("order_care", lambda m: m.waiting(db_path))
    desk_now = desk(db_path, lambda _p: True)
    return {"built": cases is not None, "cases": (cases or [])[:50], "count": len(cases or []), "longest_minutes": max((c.get("minutes") or 0 for c in cases or []), default=None),
            "desk_total": desk_now["total"], "desk_overdue": desk_now["overdue"]}


def boxes(conn: sqlite3.Connection, plan_of: Callable[[str], Optional[Dict[str, Any]]]) -> Dict[str, Any]:
    now = online_plans.boxes(conn)
    prices = []
    for code, spec in sp.on_sale().items():
        row = plan_of(code)
        if row:
            prices.append({"code": code, "name": row["name"], "price": row["price"], "active": bool(row["active"]), "family": spec["family"], "kind": spec["kind"]})
    known = platform_settings.SETTING_BOUNDS
    return {"state": now["state"], "food_by_app": now["gst.food_by_app"], "prices": prices,
            "online": [{"key": k, "value": now[k], "least": lo, "most": hi, "label": words, "unit": unit} for k, (_s, lo, hi, words, unit) in online_plans.BOXES.items()],
            "settings": [{"key": k, "value": platform_settings.get(k), "least": known[k][0], "most": known[k][1], "label": words} for k, words in OTHER_SETTINGS.items() if k in known],
            "services": [{"key": k, "label": v[0]} for k, v in SERVICES.items()]}


def save_bills(db_path: str, month: str, bills: Dict[str, Any], who: str, now: datetime) -> None:
    """A month's bills in rupees; an empty box = not known any more."""
    datetime.strptime(month, "%Y-%m")
    clean = {}
    for service, rupees in bills.items():
        if service not in SERVICES:
            raise ValueError("service")
        clean[service] = None if rupees in (None, "") else round(float(rupees) * 100)
        if clean[service] is not None and not 0 <= clean[service] <= 10**11:
            raise ValueError("rupees")
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        conn.execute(SCHEMA)
        for service, paise in clean.items():
            if paise is None:
                conn.execute("DELETE FROM company_month_bills WHERE month = ? AND service = ?", (month, service))
            else:
                conn.execute("INSERT OR REPLACE INTO company_month_bills VALUES(?, ?, ?, ?, ?)", (month, service, paise, who, now.isoformat()))
        conn.commit()


def today(db_path: str, *, day: str = "", now: Optional[datetime] = None, names: bool = False, team: Set[str] = frozenset(),
          plan_of: Callable[[str], Optional[Dict[str, Any]]] = lambda _c: None) -> Dict[str, Any]:
    now = now or datetime.now(timezone.utc)
    last = now.astimezone(IST).date()
    wanted = min(date.fromisoformat(day), last) if day else last
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        online_plans.ensure_schema(conn)
        conn.execute(SCHEMA)
        conn.commit()
        r = _Read(conn, wanted)
        cost = costs(r, db_path)
        out = {"day": r.day, "month": r.day[:7], "is_today": wanted == last, "money_in": money_in(r), "costs": cost["rows"], "month_bills": cost["typed"],
               "order": order_cost(r), "trials": trials(r, now, names), "ways": ways(r, set(team)), "boxes": boxes(conn, plan_of)}
    out["care"] = care(r, db_path)
    out["checker"] = _part("answer_checker", lambda m: m.latest(db_path))
    out["agents"] = _part("company_agents", lambda m: m.latest(db_path))
    return out
