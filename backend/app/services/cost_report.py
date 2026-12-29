"""What ASKODOX really cost, in rupees, and what the same use costs at our rates (owner 2026-12-29, docs/designs/users-and-cost section 2).

Reads only: the cost book of ``ai_usage_meter`` (sums from ``ai_cost_hours``, which has nobody in it), ``ai_talk_costs``, sign-in traces, Google
Maps calls, the typed bills of the month. One INDIA day, or one month so far. Nothing recorded = None ("no data"), never 0. Our own staff and
testers are in it: it is real money. Nobody is named: people and shops are only counted, a town with few shops is not told.
"""
from __future__ import annotations

import re
import sqlite3
from calendar import monthrange
from collections import defaultdict
from contextlib import closing
from datetime import date, datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services import ai_usage_meter as meter
from app.services import company_today, online_plans
from app.services import shop_plans as sp
from app.services.ai_credits import MIN_RATE_PAISE

IST = online_plans.IST
# work -> (words, the AI Credits feature whose rate it carries; "" = nobody ever pays for it)
WORKS = {
    "chat": ("చాట్, చిన్న జవాబులు", "chat"), "reasoning": ("పెద్ద పనులు (పూర్తిగా చేయమన్నవి)", "reasoning"), "voice_out": ("గొంతుతో చెప్పడం", "voice"),
    "voice_in": ("మాట వినడం", ""), "photo": ("ఫోటో చదవడం (బిల్లు, కెమెరా)", "photo_read"), "picture": ("బొమ్మ, పోస్టర్ చేయడం", "image"),
    "video": ("పెంపుడు జంతువు వీడియో", "pet_video"), "web_search": ("వెతకడం", "web_search"),
}
PLACES = {
    "own": "మామూలు యూజర్లు", "shopchat": "షాపువాళ్ళు చాట్‌లో", "shop": "షాపు పేజీల్లో", "customer": "షాపు AI తో మాట్లాడిన కస్టమర్లు", "join": "షాపు పెట్టుకుంటూ",
    "none": "ఎవరిదో తెలియనివి",
}
PAYING = ("own", "shopchat", "shop")  # a customer talking with a shop and a shop joining never pay
# Shop addresses are free words ("door 5, Main Road, Vuyyuru"): only a town of this list is told, anything else is "other towns".
TOWNS = {
    "vijayawada": "విజయవాడ", "bezawada": "విజయవాడ", "vuyyuru": "ఉయ్యూరు", "uyyuru": "ఉయ్యూరు", "gudivada": "గుడివాడ", "machilipatnam": "మచిలీపట్నం", "kankipadu": "కంకిపాడు",
    "penamaluru": "పెనమలూరు", "gannavaram": "గన్నవరం", "nuzvid": "నూజివీడు", "jaggayyapeta": "జగ్గయ్యపేట", "nandigama": "నందిగామ", "guntur": "గుంటూరు", "tenali": "తెనాలి",
    "mangalagiri": "మంగళగిరి", "narasaraopet": "నరసరావుపేట", "chilakaluripet": "చిలకలూరిపేట", "bapatla": "బాపట్ల", "repalle": "రేపల్లె", "ongole": "ఒంగోలు", "chirala": "చీరాల",
    "nellore": "నెల్లూరు", "kavali": "కావలి", "tirupati": "తిరుపతి", "chittoor": "చిత్తూరు", "madanapalle": "మదనపల్లె", "kadapa": "కడప", "proddatur": "ప్రొద్దుటూరు",
    "kurnool": "కర్నూలు", "nandyal": "నంద్యాల", "adoni": "ఆదోని", "anantapur": "అనంతపురం", "hindupur": "హిందూపురం", "eluru": "ఏలూరు", "bhimavaram": "భీమవరం", "tanuku": "తణుకు",
    "tadepalligudem": "తాడేపల్లిగూడెం", "palakollu": "పాలకొల్లు", "rajahmundry": "రాజమండ్రి", "rajamahendravaram": "రాజమండ్రి", "kakinada": "కాకినాడ", "amalapuram": "అమలాపురం",
    "visakhapatnam": "విశాఖపట్నం", "vizag": "విశాఖపట్నం", "anakapalle": "అనకాపల్లి", "vizianagaram": "విజయనగరం", "srikakulam": "శ్రీకాకుళం", "hyderabad": "హైదరాబాద్",
    "secunderabad": "సికింద్రాబాద్", "warangal": "వరంగల్", "hanamkonda": "హనుమకొండ", "khammam": "ఖమ్మం", "karimnagar": "కరీంనగర్", "nizamabad": "నిజామాబాద్", "nalgonda": "నల్గొండ",
    "suryapet": "సూర్యాపేట", "mahabubnagar": "మహబూబ్‌నగర్", "adilabad": "ఆదిలాబాద్", "bengaluru": "బెంగళూరు", "bangalore": "బెంగళూరు", "chennai": "చెన్నై", "mumbai": "ముంబై",
}
_TELUGU = frozenset(TOWNS.values())
PARTS = (("morning", "ఉదయం (5 - 11)", range(5, 11)), ("noon", "మధ్యాహ్నం (11 - 4)", range(11, 16)), ("evening", "సాయంత్రం (4 - 9)", range(16, 21)),
         ("night", "రాత్రి (9 - 5)", (21, 22, 23, 0, 1, 2, 3, 4)))
MIN_TOWN = 3        # different owners: a smaller town goes into "other towns"
MIN_ORDERS = 30     # orders by talk before a plan price is judged


def _span(day: str, month: str, last: date) -> Tuple[str, str, str]:
    """(kind, first day, last day); a day or month to come = the one of today."""
    if month:
        first = datetime.strptime(month, "%Y-%m").date()
        if first > last:
            first = last.replace(day=1)
        end = first.replace(day=monthrange(first.year, first.month)[1])
        return "month", first.isoformat(), min(end, last).isoformat()
    wanted = min(date.fromisoformat(day), last) if day else last
    return "day", wanted.isoformat(), wanted.isoformat()


def _value(uses: Dict[str, int], rates: Dict[str, int]) -> Dict[str, Optional[int]]:
    """work -> paise at our rates. A long spoken answer is asked in pieces, so an answer is spoken once at most."""
    answers = uses.get("chat", 0) + uses.get("reasoning", 0)
    out: Dict[str, Optional[int]] = {}
    for work, n in uses.items():
        feature = WORKS.get(work, ("", ""))[1]
        rate = max(int(rates.get(feature) or 0), MIN_RATE_PAISE.get(feature, 0)) if feature else 0
        out[work] = (min(n, answers) if work == "voice_out" else n) * rate
    return out


def _sms(r: "_Read", first: str, last: str, prices: Dict[str, Any]) -> Dict[str, Any]:
    utc = lambda d: datetime.combine(date.fromisoformat(d), datetime.min.time(), IST).astimezone(timezone.utc).isoformat()  # noqa: E731
    rows = r.all("SELECT at FROM pf_events WHERE event = 'signin_trace' AND at >= ? AND at < ? AND (detail_json LIKE '%\"outcome\": \"code_sent\"%'"
                 " OR detail_json LIKE '%\"outcome\": \"late_code_sent\"%')", (utc(first), utc((date.fromisoformat(last) + timedelta(days=1)).isoformat())))
    if not rows:
        return {"count": None, "paise": None}
    per: Dict[str, int] = defaultdict(int)
    for (at,) in rows:
        per[datetime.fromisoformat(str(at)).astimezone(IST).date().isoformat()] += 1
    paid = sum(max(0, n - int(prices.get("sms_free_a_day", 10))) for n in per.values())
    each = float(prices.get("sms_usd_each", 0.07)) * float(prices["usd_inr"]) * (1 + float(prices["gst_on_imports_pct"]) / 100) * 100
    return {"count": len(rows), "paise": round(paid * each)}


class _Read:
    def __init__(self, conn: sqlite3.Connection) -> None:
        self.conn = conn

    def all(self, sql: str, args: Any = ()) -> List[tuple]:
        """A table nobody made yet = no rows."""
        try:
            return [tuple(x) for x in self.conn.execute(sql, args).fetchall()]
        except sqlite3.OperationalError:
            return []


def town_of(address: Any) -> str:
    """The town of a shop's address, told last in it as a rule; "" = none we know."""
    for part in reversed(re.split(r"[,\n;/|]+", str(address or "").casefold())):
        words = re.split(r"[^\w\u0C00-\u0C7F\u200c]+", part)
        for word in reversed(words):
            if word in TOWNS:
                return TOWNS[word]
            if word in _TELUGU:
                return word
    return ""


def _towns(r: _Read, first: str, last: str) -> List[Dict[str, Any]]:
    """Shops' cost by the town their shop address tells (the address customers see). Ordinary people's towns are not kept."""
    spent = {b: float(p) for b, p in r.all("SELECT who, SUM(cost_paise) FROM ai_cost_days WHERE place IN ('shop', 'customer') AND day >= ? AND day <= ? GROUP BY who",
                                           (first, last))}
    towns: Dict[str, List[tuple]] = defaultdict(list)
    for business_id, owner, address in r.all("SELECT id, owner_user_id, address FROM pos_businesses"):
        if business_id in spent:
            towns[town_of(address)].append((owner, spent[business_id]))
    out, rest = [], [0, 0.0]
    for town, shops in towns.items():
        costs = [paise for _owner, paise in shops]
        if town and len({owner for owner, _paise in shops}) >= MIN_TOWN:
            out.append({"town": town, "shops": len(costs), "paise": round(sum(costs))})
        else:
            rest = [rest[0] + len(costs), rest[1] + sum(costs)]
    out.sort(key=lambda t: -t["paise"])
    if rest[0]:
        out.append({"town": "", "shops": rest[0], "paise": round(rest[1])})
    return out


def _orders(r: _Read, conn: sqlite3.Connection, first: str, last: str, plan_of: Callable[[str], Optional[Dict[str, Any]]]) -> Dict[str, Any]:
    talks = r.all("SELECT COUNT(*), COUNT(DISTINCT CASE WHEN order_id != '' THEN order_id END), SUM(chat_paise + voice_out_paise + voice_in_paise + other_paise)"
                  " FROM ai_talk_costs WHERE kind = 'counter' AND turns > 0 AND day >= ? AND day <= ?", (first, last))
    n, by_talk, spent = talks[0] if talks else (0, 0, None)
    counted = r.all("SELECT COUNT(*) FROM online_orders WHERE back_at IS NULL AND day >= ? AND day <= ?", (first, last))
    each = round(spent / by_talk) if by_talk else None
    rest = online_plans.boxes(conn)["trial.rest_paise"]
    plans = []
    for code, spec in sp.on_sale().items():
        spec = {**spec, **online_plans.plan_numbers(conn, code)}  # the numbers of the boxes in the Command Center
        if spec.get("orders") and each is not None:
            price = round(float((plan_of(code) or spec)["price"]) * 100)  # the price of today: staff may have changed it
            cost = spec["orders"] * (each + rest) + spec.get("credits_paise", 0)
            plans.append({"name": spec["name"], "orders": spec["orders"], "price_paise": price, "cost_paise": cost, "left_paise": price - cost,
                          "camera": bool((spec.get("a_day") or {}).get("camera"))})
    return {"talks": n or None, "by_talk": by_talk or None, "online": (counted[0][0] or None) if counted else None, "talk_paise": each, "rest_paise": rest,
            "order_paise": each + rest if each is not None else None, "need": MIN_ORDERS, "enough": (by_talk or 0) >= MIN_ORDERS,
            "plans": plans if (by_talk or 0) >= MIN_ORDERS else []}


def report(db_path: str, rates: Dict[str, int], *, day: str = "", month: str = "", now: Optional[datetime] = None, charging: bool = False,
           plan_of: Callable[[str], Optional[Dict[str, Any]]] = lambda _c: None) -> Dict[str, Any]:
    now = now or datetime.now(timezone.utc)
    today = now.astimezone(IST).date()
    kind, first, last = _span(day, month, today)
    prices = meter.prices(db_path)
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        online_plans.ensure_schema(conn)
        conn.execute(company_today.SCHEMA)
        conn.commit()
        r = _Read(conn)
        since = (r.all("SELECT MIN(day) FROM ai_cost_hours") or [(None,)])[0][0]
        start = max(first, since) if since and since <= last else first  # bills and SMS of the same days as the AI cost
        rows = r.all("SELECT day, hour, place, work, uses, calls, cost_paise FROM ai_cost_hours WHERE day >= ? AND day <= ?", (first, last))
        works: Dict[str, List[float]] = defaultdict(lambda: [0, 0.0])
        places: Dict[str, float] = defaultdict(float)
        hours, days = [0.0] * 24, defaultdict(float)
        paying: Dict[tuple, Dict[str, int]] = defaultdict(lambda: defaultdict(int))
        for d, hour, place, work, uses, _calls, paise in rows:
            works[work][0] += uses
            works[work][1] += paise
            places[place] += paise
            hours[int(hour) % 24] += paise
            days[d] += paise
            if place in PAYING:
                paying[(d, place)][work] += uses
        value: Dict[str, int] = defaultdict(int)
        paid_uses: Dict[str, int] = defaultdict(int)
        for group in paying.values():
            for work, paise in _value(group, rates).items():
                value[work] += paise or 0
                paid_uses[work] += group[work]
        ai = sum(places.values()) if rows else None
        whose = []
        for place, words in PLACES.items():
            if place in places:
                count = r.all("SELECT COUNT(DISTINCT who) FROM ai_cost_days WHERE place = ? AND who != '' AND day >= ? AND day <= ?", (place, first, last))
                whose.append({"place": place, "label": words, "paise": round(places[place]), "count": (count[0][0] or None) if count and place != "none" else None})
        each = {}
        for name, among in (("person", ("own", "shopchat", "join")), ("shop", ("shop", "customer"))):
            got = r.all(f"SELECT COUNT(DISTINCT who), SUM(cost_paise) FROM ai_cost_days WHERE place IN ({','.join('?' * len(among))}) AND who != '' AND day >= ? AND day <= ?",
                        (*among, first, last))
            n, spent = got[0] if got else (0, 0)
            each[name] = {"count": n, "paise": round(spent / n)} if n else None
        sms = _sms(r, start, last, prices)
        maps = r.all("SELECT SUM(calls) FROM growth_api_usage WHERE provider LIKE 'google%' AND day >= ? AND day <= ?", (start, last))
        typed = dict(r.all("SELECT service, paise FROM company_month_bills WHERE month = ?", (first[:7],)))
        in_month = monthrange(int(first[:4]), int(first[5:7]))[1]
        passed = (date.fromisoformat(last) - date.fromisoformat(start)).days + 1
        bills = []
        for service, (words, metered) in company_today.SERVICES.items():
            if not metered:
                full = typed.get(service)
                bills.append({"key": service, "label": words, "paise": round(full / in_month * passed) if full is not None else None, "bill_paise": full})
        towns, orders = _towns(r, first, last), _orders(r, conn, first, last, plan_of)
    typed_sms = typed.get("sms") is not None  # his real bill beats our guess
    other = sum(b["paise"] or 0 for b in bills) + (0 if typed_sms else sms["paise"] or 0)
    known = ai is not None or any(b["paise"] is not None for b in bills) or bool(sms["paise"])
    return {
        "kind": kind, "day": last if kind == "day" else "", "month": first[:7], "first": first, "last": last, "is_now": last == today.isoformat(),
        "read_at": now.astimezone(IST).strftime("%H:%M"), "since": since, "before_book": bool(since and last < since), "part_book": bool(since and first < since <= last),
        "this_month": today.isoformat()[:7], "charging": charging, "missing": [b["label"] for b in bills if b["paise"] is None and not (b["key"] == "sms" and sms["paise"] is not None)],
        "cost_paise": round((ai or 0) + other) if known else None, "ai_paise": round(ai) if ai is not None else None, "other_paise": round(other),
        "value_paise": sum(value.values()) if rows else None,
        "works": sorted(({"work": w, "label": WORKS.get(w, (w, ""))[0], "uses": int(n), "cost_paise": round(p),
                          "rate_paise": (max(int(rates.get(WORKS[w][1]) or 0), MIN_RATE_PAISE.get(WORKS[w][1], 0)) if w in WORKS and WORKS[w][1] else 0),
                          "paying_uses": paid_uses.get(w, 0), "value_paise": value.get(w, 0)} for w, (n, p) in works.items()), key=lambda x: -x["cost_paise"]),
        "hours": [round(h) for h in hours] if rows else None,
        "parts": [{"key": k, "label": words, "paise": round(sum(hours[h] for h in among))} for k, words, among in PARTS] if rows else None,
        "days": [{"day": d, "paise": round(days.get(d, 0))} for d in _days(start, last)] if kind == "month" and rows else None,
        "whose": whose, "each": each, "towns": towns, "orders": orders, "sms": {**sms, "typed": typed_sms}, "maps": maps[0][0] if maps and maps[0][0] is not None else None,
        "bills": bills,
    }


def _days(first: str, last: str) -> List[str]:
    a, b = date.fromisoformat(first), date.fromisoformat(last)
    return [(a + timedelta(days=i)).isoformat() for i in range((b - a).days + 1)]


def csv_rows(out: Dict[str, Any]) -> List[List[Any]]:
    """The same numbers as lines for a sheet, rupees."""
    rupees = lambda p: "" if p is None else round(p / 100, 2)  # noqa: E731
    span = out["day"] or out["month"]
    rows: List[List[Any]] = [["ఎప్పుడు", "ఏది", "వివరం", "ఎన్ని", "మనకి ఖర్చు ₹", "మన రేటుకి ₹"], [span, "మొత్తం", "", "", rupees(out["cost_paise"]), rupees(out["value_paise"])]]
    rows += [[span, "పని", w["label"], w["uses"], rupees(w["cost_paise"]), rupees(w["value_paise"])] for w in out["works"]]
    rows += [[span, "ఎవరిది", w["label"], w["count"] or "", rupees(w["paise"]), ""] for w in out["whose"]]
    rows += [[span, "గంట", f"{h:02d}:00", "", rupees(p), ""] for h, p in enumerate(out["hours"] or [])]
    rows += [[span, "రోజు", d["day"], "", rupees(d["paise"]), ""] for d in out["days"] or []]
    rows += [[span, "ఊరు (షాపులు)", t["town"] or "మిగతా ఊళ్ళు", t["shops"], rupees(t["paise"]), ""] for t in out["towns"]]
    rows += [[span, "బిల్లు", b["label"], "", rupees(b["paise"]), ""] for b in out["bills"] if b["paise"] is not None]
    return rows
