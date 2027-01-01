"""What ASKODOX's own company agents read each night (docs/designs/full-setup part E; company_agents.py runs them).

FACTS ARE COUNTED HERE, by code, from reports that already exist (usage_report, shop_retention, support_desk, ops_alerts,
ai_usage_meter, demand_insights, own_bills ...). Nothing is counted twice here and nothing is written.

* A fact = one line in words with its numbers, and a second one for the mouth (``mouth``): the same counts the way a person says them, for the
  meeting (company_meeting.py). ``basis`` = measured / estimate, said in the line when it is an estimate.
* A SHOP is only a letter for the model (SHOP_A); code puts the name back when a staff member who may see names reads it.
* No free text of customers or shops goes to the model: only counts, kinds, and search subjects two or more searches share
  (masked by ``pii_mask``, cut short, and without the name of a shop or a person: company_names.py). Names inside a complaint cannot be removed for sure, so complaints are only counted.
* A source that is not there yet (trials, care cases, GST owed: other parts of the same design) is skipped; one that fails is
  named in ``unread`` and never shown as 0.
"""
from __future__ import annotations

import functools
import json
import re
import sqlite3
from contextlib import closing
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional

from app.services import company_names
from app.services.account_identity import phone_key
from app.services.pii_mask import mask_sensitive

IST = timezone(timedelta(hours=5, minutes=30))
SHOPS_A_LIST = 3  # shops named to an agent from one list
GAP_WORDS = 4  # what the AI could not answer goes on as words only when it is a thing ("washing machine"), not a sentence
_SERVICES = {"chat": "AI జవాబులు", "voice_out": "AI మాట", "voice_in": "మాట వినడం", "image": "ఫోటోలు / కెమెరా", "web_search": "వెతకడం"}
_FOR = {"chat": "AI జవాబులకి", "voice_out": "వాయిస్‌కి", "voice_in": "మాట వినడానికి", "image": "ఫోటోలు చూడడానికి", "web_search": "వెతకడానికి"}
_BOUGHT = {"credits": "AI క్రెడిట్స్", "shop_plan": "షాపు ప్లాన్‌లు", "subscription": "ప్లాన్‌లు", "radio": "రేడియో"}
_ABOUT = (("PAY", "పేమెంట్"), ("REFUND", "పేమెంట్"), ("SELLER", "షాపు జవాబు ఇవ్వకపోవడం"), ("ORDER", "ఆర్డర్"), ("DELIVER", "డెలివరీ"), ("TECH", "యాప్ పని చేయకపోవడం"),
          ("ACCOUNT", "అకౌంట్"), ("SAFE", "భద్రత"), ("DISPUTE", "గొడవ"))  # a support ticket's own category
_PEOPLE = ("", "ఒకరు", "ఇద్దరు", "ముగ్గురు", "నలుగురు", "ఐదుగురు")
_TROUBLE = {"leaned": "వస్తువు చెదిరింది", "broken": "వస్తువు పగిలింది", "bad": "వస్తువు బాగాలేదు", "missing": "ఒకటి రాలేదు", "wrong": "వేరేది వచ్చింది"}
_WEEK = "గత వారం రోజుల్లో"  # seven days as he says them
_PAGES = {"yt": "YouTube", "fb": "Facebook", "ig": "Instagram", "wa": "WhatsApp"}


def rupees(value: float) -> str:
    """Whole rupees from Rs 10 up, paise under it: a figure the agent can repeat as it stands."""
    return f"₹{value:,.0f}" if abs(value) >= 10 else f"₹{value:,.2f}"


def neat(value: float) -> float:
    """The figure as ``rupees`` says it, so that a bar and a sentence show the same."""
    return round(value) if abs(value) >= 10 else round(value, 2)


def part_word(share: float) -> str:
    return "పావు" if 22 <= share <= 28 else "సగం" if 45 <= share <= 55 else "ముప్పావు" if 72 <= share <= 78 else ""


def people(n: int) -> str:
    """ఒకరు, ఇద్దరు .. ఐదుగురు, then "6 మంది"."""
    return _PEOPLE[n] if 0 < n < len(_PEOPLE) else f"{n} మంది"


def many(n: int, one: str, more: str) -> str:
    return f"ఒక {one}" if n == 1 else f"{n} {more}"


def more_said(n: int, more: str) -> str:
    """The count of a list whose shops are told by name right after it: with one shop the count alone would say the same thing twice."""
    return "" if n == 1 else f"{n} {more}"


@functools.lru_cache(maxsize=1)
def _page_names() -> Dict[str, str]:
    """Route -> the page's Telugu name (made from the app's own screen help and shop_page_names.dart; held against them by a test)."""
    return json.loads((Path(__file__).resolve().parents[1] / "assets" / "page_names_te.json").read_text("utf-8"))


def page_name(route: str) -> str:
    """"/me/bills" -> "నా బిల్లులు"; "" when the app has no name for it."""
    asked = re.split(r"[?#]", route)[0].rstrip("/").split("/")
    for known, name in sorted(_page_names().items(), key=lambda kv: kv[0].count(":")):
        parts = known.rstrip("/").split("/")
        if len(parts) == len(asked) and all(a == b or a.startswith(":") for a, b in zip(parts, asked)):
            return name
    return ""


def short(text: Any, limit: int = 40) -> str:
    return " ".join(mask_sensitive(text).split())[:limit]


class Night:
    """One night's reading: the letters given to shops and what could not be read, shared by all roles."""

    def __init__(self, container: Any, now: datetime) -> None:
        self.container, self.now = container, now
        self.today = now.astimezone(IST).date().isoformat()  # not over yet: "yesterday" is the day before it
        self.db = container.settings.database_path
        self.letters: Dict[str, str] = {}
        self.unread: List[str] = []
        self.lines: List[str] = []  # tonight's report lines of the roles before (the CEO reads them)
        self.shop_names: Optional[List[Dict[str, Any]]] = None  # company_names.py reads each once a night
        self.people_names: Optional[frozenset] = None
        self.left: Dict[str, Dict[str, Any]] = {}  # things the roles before could have proposed (the CEO may take one)

    def shop(self, business_id: str) -> str:
        if business_id not in self.letters:
            n, name = len(self.letters), ""
            while True:
                name, n = chr(65 + n % 26) + name, n // 26 - 1
                if n < 0:
                    break
            self.letters[business_id] = "SHOP_" + name
        return self.letters[business_id]

    def rows(self, sql: str, args: tuple = ()) -> List[Dict[str, Any]]:
        """Rows of a table that may not be there yet (made on first use, or by another part): then nothing."""
        with closing(sqlite3.connect(self.db, timeout=10)) as conn:
            conn.row_factory = sqlite3.Row
            try:
                return [dict(r) for r in conn.execute(sql, args)]
            except sqlite3.OperationalError as error:
                if "no such" in str(error):
                    return []
                raise

    def columns(self, table: str) -> set:
        return {r["name"] for r in self.rows(f"SELECT name FROM pragma_table_info('{table}')")}

    def ago(self, days: float) -> str:
        return (self.now.astimezone(timezone.utc) - timedelta(days=days)).isoformat()

    def desk_orders(self) -> str:
        """The front desk's orders without the test ones (the mark comes with part A)."""
        return "pos_desk_orders WHERE " + ("COALESCE(is_test, 0) = 0" if "is_test" in self.columns("pos_desk_orders") else "1 = 1")

    def orders_by_day(self) -> Dict[str, Dict[str, int]]:
        """India day -> {"all", "lost"}: the last seven whole days and today so far, without test orders and without orders our own staff or
        a tester made. Online orders are desk orders too, so they are in it once. A sentence and a chart both read this."""
        since = (self.now.astimezone(IST).date() - timedelta(days=7)).isoformat()
        rows = self.rows("SELECT date(placed_at, '+330 minutes') AS day, stage, customer_user, customer_phone FROM "
                         f"{self.desk_orders()} AND placed_at >= ?", (self.ago(8.1),))
        ours = self._ours() if rows else set()
        out: Dict[str, Dict[str, int]] = {}
        for r in rows:
            if (r["day"] or "") >= since and not {phone_key(r["customer_user"]), phone_key(r["customer_phone"])} & ours:
                day = out.setdefault(r["day"], {"all": 0, "lost": 0})
                day["all"] += 1
                day["lost"] += r["stage"] in ("rejected", "cancelled")
        return out

    def typed(self, text: Any, limit: int = 40) -> str:
        """Words a customer wrote, as an AI may read them: without the name of a shop or a person."""
        return company_names.typed(self, " ".join(mask_sensitive(text).split()))[:limit].strip()

    def _ours(self) -> set:
        from app.api.routes.usage_report import _team

        staff, testers = _team(self.container)
        return staff | testers


class Sheet:
    """What one role is given tonight."""

    def __init__(self, night: Night) -> None:
        self.night = night
        self.facts: List[Dict[str, Any]] = []
        self.abouts: Dict[str, Dict[str, Any]] = {}
        self.reader = ""

    def add(self, text: str, *, basis: str = "measured", news: bool = True, mouth: Optional[str] = None, first: bool = False, say: bool = False,
            private: bool = False) -> None:
        """``news`` False = background only: alone it is no reason to ask the AI. For the meeting: ``mouth`` = the same as a person says it
        ("" = another line says it already), ``first`` = before everything else, ``say`` = said there though it is no news, ``private`` = words
        a customer typed are in it, so its voice is never kept."""
        self.facts.append({"text": text + (" (అంచనా)" if basis == "estimate" else ""), "basis": basis, "news": news, "reader": self.reader,
                           "mouth": text if mouth is None else mouth, "first": first, "say": say, "private": private})

    def about(self, key: str, label: str, kinds: tuple, view: str, business_id: str = "") -> None:
        """One thing a proposal may be about. ``key`` stays the same every night, so an answered one is not asked again."""
        self.abouts.setdefault(key, {"key": key, "label": label, "kinds": kinds, "view": view, "business_id": business_id})

    def read(self, name: str, reader: Callable[[Night, "Sheet"], None]) -> None:
        self.reader = name
        try:
            reader(self.night, self)
        except Exception as error:  # noqa: BLE001 - one report that cannot be read never stops the night
            if name not in self.night.unread:
                self.night.unread.append(name)
            print(f"ASKODOX COMPANY AGENTS: cannot read {name}: {type(error).__name__}", flush=True)


# ------------------------------------------------------------------------------------------------- readers --
def _ai_cost(n: Night, s: Sheet) -> None:
    from app.services import ai_usage_meter as meter

    day, week = meter.report(n.db, days=1, before=n.today), meter.report(n.db, days=7, before=n.today)
    total = lambda r: sum(f["cost_inr"] for f in r["features"])  # noqa: E731
    if total(week) <= 0:
        return
    earlier = meter.report(n.db, days=1, before=(date.fromisoformat(n.today) - timedelta(days=1)).isoformat())
    s.add(f"నిన్న AI ఖర్చు {rupees(total(day))}, గత 7 రోజుల్లో {rupees(total(week))}", basis="estimate", mouth=_cost_said(day, total(earlier), total(week)))
    for f in sorted(week["features"], key=lambda f: -f["cost_inr"])[:3]:
        if f["cost_inr"] > 0:
            name = _SERVICES.get(f["feature"], f["feature"])
            s.add(f"{name}: 7 రోజుల్లో {rupees(f['cost_inr'])}, {f['calls']} సార్లు", basis="estimate",
                  mouth=f"{_WEEK} {_FOR.get(f['feature'], 'మిగతా వాటికి')} సుమారు {rupees(f['cost_inr'])} అయింది")
            s.about(f"cost:{f['feature']}", f"{name} ఖర్చు", ("fix", "price"), "aicredits")
    talks = meter.talk_report(n.db, days=7)["rows"]
    count, paise = sum(r["talks"] for r in talks), sum(r["total"] for r in talks)
    if count:
        orders = sum(r["talks"] for r in talks if r["ordered"])
        s.add(f"7 రోజుల్లో {count} మాటలు (talks), ఒక్కోదానికి {rupees(paise / count / 100)}, ఆర్డర్ అయినవి {orders}",
              mouth=f"{_WEEK} AI తో {count} సార్లు మాట్లాడారు, ఒక్కోసారి సుమారు {rupees(paise / count / 100)} అయింది")
        if orders:
            s.add(f"ఒక ఆర్డర్‌కి మాటల ఖర్చు {rupees(paise / orders / 100)}", mouth=f"ఒక ఆర్డర్ రావడానికి మాటలకి సుమారు {rupees(paise / orders / 100)} అవుతోంది")


def _cost_said(day: Dict[str, Any], before: float, week: float) -> str:
    """"నిన్న AI కి సుమారు ₹312 ఖర్చయింది. అందులో సగం వాయిస్‌కే అయింది. మొన్నటి కన్నా ₹72 ఎక్కువ." """
    whole = sum(f["cost_inr"] for f in day["features"])
    if whole <= 0:
        return f"నిన్న AI కి ఖర్చేమీ కాలేదు. {_WEEK} సుమారు {rupees(week)} అయింది"
    top = max(day["features"], key=lambda f: f["cost_inr"])
    share, out = 100 * top["cost_inr"] / whole, f"నిన్న AI కి సుమారు {rupees(whole)} ఖర్చయింది"
    if top["feature"] in _FOR and share >= 45:
        out += f". అందులో {part_word(share) or 'ఎక్కువ'} {_FOR[top['feature']][:-1]}ే అయింది"
    gap = neat(neat(whole) - neat(before))
    if before > 0:
        out += ". మొన్న కూడా అంతే" if not gap else f". మొన్నటి కన్నా {rupees(abs(gap))} {'ఎక్కువ' if gap > 0 else 'తక్కువ'}"
    return out


def _money_in(n: Night, s: Sheet) -> None:
    rows = n.rows("SELECT kind, COUNT(*) AS n, SUM(amount) AS inr FROM billing_purchases WHERE LOWER(mode) = 'live' AND status = 'ACTIVE'"
                  " AND updated_at >= ? GROUP BY kind", (n.ago(30),))
    count, whole = sum(r["n"] for r in rows), sum(r["inr"] or 0 for r in rows)
    for i, r in enumerate(rows):
        kind = _BOUGHT.get(r["kind"], "మిగతావి")
        s.add(f"గత 30 రోజుల్లో వచ్చిన డబ్బు ({r['kind']}): {rupees(r['inr'] or 0)}, {r['n']} కొనుగోళ్లు", first=not i,
              mouth=f"గత నెల రోజుల్లో మనకి {rupees(whole)} వచ్చింది, {'ఒకసారి' if count == 1 else f'{count} సార్లు'} కొన్నారు" if not i
              else f"అందులో {kind} కొన్నందుకు {rupees(r['inr'] or 0)}")
    owed = n.columns("gst_owed")
    column = next((c for c in ("paise", "amount_paise", "gst_paise") if c in owed), "")
    if column:
        for r in n.rows(f"SELECT SUM({column}) AS p FROM gst_owed"):
            if r["p"]:
                s.add(f"ప్రభుత్వానికి కట్టాల్సిన GST లెక్క {rupees(r['p'] / 100)} (మన డబ్బు కాదు)",
                      mouth=f"ప్రభుత్వానికి {rupees(r['p'] / 100)} GST కట్టాలి. అది మన డబ్బు కాదు")


def _own_bills(n: Night, s: Sheet) -> None:
    from app.services.own_bills import own_bills

    month = own_bills(n.container).month()
    if month["count"]:
        s.add(f"ఈ నెల మన బిల్లులు {month['count']}, రూపాయల్లో {rupees(month['inr_paise'] / 100)}",
              mouth=f"ఈ నెల మనకి {many(month['count'], 'బిల్లు వచ్చింది', 'బిల్లులు వచ్చాయి')}, మొత్తం {rupees(month['inr_paise'] / 100)}")
    if month["missing"]:
        left = len(month["missing"])
        s.add(f"ఈ నెల ఇంకా రాని బిల్లులు {left}", mouth=f"ఈ నెల {many(left, 'బిల్లు', 'బిల్లులు')} ఇంకా రాలేదు")
        s.about("bills:missing", "రాని బిల్లులు", ("fix",), "ownbills")


def _trials(n: Night, s: Sheet) -> None:
    """Trials and month plans running now, and those that end within three days (part B may add its own kinds here)."""
    now = n.now.astimezone(timezone.utc)
    rows = n.rows("SELECT t.id, t.code, t.kind, t.ends_at, x.business_id FROM shop_plan_terms t LEFT JOIN shop_plan_shops x ON x.term_id = t.id"
                  " WHERE t.status = 'ACTIVE' AND (t.ends_at IS NULL OR t.ends_at > ?)", (now.isoformat(),))
    for kind, word in (("trial", "ట్రయల్‌లు"), ("plan", "నెల ప్లాన్‌లు")):
        ids = {r["id"] for r in rows if r["kind"] == kind}
        if ids:
            s.add(f"నడుస్తున్న {word} {len(ids)}", news=False)
    end = (now + timedelta(days=3)).isoformat()
    soon = [r for r in rows if r["kind"] == "trial" and r["ends_at"] and r["ends_at"] <= end and r["business_id"]]
    if soon:
        count = len({r["id"] for r in soon})
        s.add(f"3 రోజుల్లో అయిపోయే ట్రయల్‌లు {count}", mouth=more_said(count, "షాపుల ట్రయల్ 3 రోజుల్లో అయిపోతుంది"))
    for r in soon[:SHOPS_A_LIST]:
        s.add(f"{n.shop(r['business_id'])}: ట్రయల్ 3 రోజుల్లో అయిపోతుంది", mouth=f"{n.shop(r['business_id'])} ట్రయల్ 3 రోజుల్లో అయిపోతుంది")
        s.about(f"shop:{r['business_id']}", f"{n.shop(r['business_id'])}, ట్రయల్ ముగుస్తోంది", ("call_shop", "offer"), "shopplans", r["business_id"])


def best_shops(n: Night) -> List[Dict[str, Any]]:
    """The three shops that worked most in the last seven whole days: {"id", "days", "bills", "orders"}. So "ఏ షాపు బాగా నడుస్తోంది?" has an answer."""
    since = (date.fromisoformat(n.today) - timedelta(days=7)).isoformat()
    rows = n.rows("SELECT a.business_id AS id, COUNT(*) AS days, SUM(a.bills) AS bills FROM shop_activity_days a JOIN pos_businesses b ON b.id = a.business_id"
                  " WHERE a.day >= ? AND a.day < ? GROUP BY a.business_id ORDER BY bills DESC, days DESC, a.business_id LIMIT ?", (since, n.today, SHOPS_A_LIST))
    orders = {r["b"]: r["n"] for r in n.rows(f"SELECT business_id AS b, COUNT(*) AS n FROM {n.desk_orders()} AND date(placed_at, '+330 minutes') >= ?"
                                           " AND date(placed_at, '+330 minutes') < ? GROUP BY business_id", (since, n.today))}
    return [dict(r, bills=r["bills"] or 0, orders=orders.get(r["id"], 0)) for r in rows]


def _shops(n: Night, s: Sheet) -> None:
    from app.services.shop_retention import shop_retention

    report = shop_retention(n.container).report(lists=True)
    t = report["totals"]
    if not t["shops"]:
        return
    well = t["active_7"] > 0 and not any(report["lists"][k] for k in ("quiet", "never_used", "stopped"))
    good = f"{_WEEK} మన {many(t['shops'], 'షాపు', 'షాపులు')} పని {'చేసింది' if t['shops'] == 1 else 'చేశాయి'}" if t["active_7"] == t["shops"] else \
        f"{_WEEK} {many(t['active_7'], 'షాపు పని చేసింది', 'షాపులు పని చేశాయి')}"
    best = next((b for b in best_shops(n) if b["bills"]), None) if well else None
    if best:
        good += f". ఎక్కువ బిల్లులు {n.shop(best['id'])} వేసింది, {many(best['bills'], 'బిల్లు', 'బిల్లులు')}"
    s.add(f"మొత్తం షాపులు {t['shops']}, ఈ 7 రోజుల్లో పని చేసినవి {t['active_7']}, కొత్తవి {t['new_7']}", news=False, say=well, mouth=good)
    not_used = "యాప్ వాడలేదు"
    for key, word, more in (
            ("quiet", "నెమ్మదించింది", f"షాపులు వారానికి పైగా {not_used}"),
            ("never_used", "చేరింది కానీ ఇంకా వాడలేదు", "షాపులు చేరాయి, కానీ ఇంకా వాడలేదు"),
            ("stopped", "వాడడం ఆపేసింది", f"షాపులు నెలకి పైగా {not_used}")):
        rows = report["lists"][key]
        if rows:
            s.add(f"{word}: {len(rows)} {'షాపు' if len(rows) == 1 else 'షాపులు'}", mouth=more_said(len(rows), more))
        for r in rows[:SHOPS_A_LIST]:
            days = f", {r['silent_days']} రోజులుగా పని లేదు" if r["silent_days"] else ""
            s.add(f"{n.shop(r['id'])} ({short(r['kind'], 20)}): {word}{days}",
                  mouth=f"{n.shop(r['id'])} {r['silent_days']} రోజులుగా {not_used}" if r["silent_days"] else f"{n.shop(r['id'])} చేరింది, కానీ ఇంకా వాడలేదు")
            s.about(f"shop:{r['id']}", f"{n.shop(r['id'])}, {word}", ("call_shop", "offer"), "shopretention", r["id"])


def _joining(n: Night, s: Sheet) -> None:
    from app.services.flow_watch import STEP_NAMES

    now = n.now.timestamp()
    rows = n.rows("SELECT answers FROM signup_interviews WHERE status = 'open' AND updated_at BETWEEN ? AND ?", (now - 14 * 86400, now - 86400))
    if rows:
        s.add(f"చేరడం మధ్యలో ఆగినవాళ్లు {len(rows)} (గత 14 రోజులు)", mouth=f"గత రెండు వారాల్లో {people(len(rows))} చేరుతూ మధ్యలో ఆగిపోయారు")
        s.about("join:stopped", "చేరడం మధ్యలో ఆగినవాళ్లు", ("fix", "offer"), "usage")
    for r in n.rows("SELECT flow, step, COUNT(*) AS n FROM flow_progress WHERE state IN ('open', 'asked') AND step != '' AND step_since < ? GROUP BY flow, step"
                    " ORDER BY n DESC LIMIT 3", (n.ago(1),)):
        step = STEP_NAMES.get(r["step"], {}).get("te", "").split(" (")[0]
        s.add(f"సెటప్ ఆగిన చోటు {r['flow']} / {r['step']}: {r['n']} మంది",
              mouth=f"{people(r['n'])} షాపు పెట్టుకుంటూ {f'“{step}” దగ్గర' if step else 'మధ్యలో'} ఆగిపోయారు")
        s.about(f"step:{r['flow']}:{r['step']}", f"సెటప్ {r['flow']} / {r['step']}", ("fix",), "usage")


def _orders(n: Night, s: Sheet) -> None:
    days = [d for day, d in n.orders_by_day().items() if day < n.today]  # the same seven whole days as the chart
    total, lost = sum(d["all"] for d in days), sum(d["lost"] for d in days)
    if total:
        gone = f", అందులో {'ఒకటి రద్దయింది' if lost == 1 else f'{lost} రద్దయ్యాయి'}" if lost else ""
        s.add(f"7 రోజుల్లో ఆర్డర్లు {total}, రద్దు / కాదన్నవి {lost}", mouth=f"{_WEEK} {many(total, 'ఆర్డర్ వచ్చింది', 'ఆర్డర్లు వచ్చాయి')}{gone}")
        if lost:
            s.about("orders:lost", "రద్దయిన ఆర్డర్లు", ("fix",), "analytics")


def _links_without_orders(n: Night, s: Sheet) -> None:
    """Shops people looked at (their link) this week and nobody ordered from."""
    since = (n.now.astimezone(IST).date() - timedelta(days=6)).isoformat()
    rows = n.rows("SELECT business_id, SUM(n) AS looks FROM shop_link_counts WHERE day >= ? GROUP BY business_id HAVING looks >= 5"
                  " ORDER BY looks DESC LIMIT 20", (since,))
    sold = {r["business_id"] for r in n.rows(f"SELECT DISTINCT business_id FROM {n.desk_orders()} AND placed_at >= ?", (n.ago(7),))}
    for r in [r for r in rows if r["business_id"] not in sold][:SHOPS_A_LIST]:
        shop = n.shop(r["business_id"])
        s.add(f"{shop}: లింక్ చూసినవి {r['looks']}, ఆర్డర్ రాలేదు", mouth=f"{shop} లింక్‌ని {r['looks']} సార్లు చూశారు, కానీ ఒక్క ఆర్డర్ కూడా రాలేదు")
        s.about(f"shop:{r['business_id']}", f"{shop}, చూస్తున్నారు కానీ ఆర్డర్ లేదు", ("call_shop", "offer"), "shopretention", r["business_id"])


def _demand(n: Night, s: Sheet) -> None:
    from app.api.routes.platform import platform
    from app.services.demand_insights import insights

    data = insights(platform(n.container).repo, days=7)
    looked, none = data["totals"]["searches"], data["totals"]["no_local_supply_searches"]
    if looked:
        s.add(f"7 రోజుల్లో వెతికినవి {looked}, దగ్గర్లో అమ్మేవాళ్లు దొరకనివి {none}",
              mouth=f"{_WEEK} జనం {looked} సార్లు వెతికారు" + (
                  ", కానీ దగ్గర్లో అమ్మేవాళ్లు ఒక్కసారి కూడా దొరకలేదు" if none == looked else f", {none} సార్లు దగ్గర్లో అమ్మేవాళ్లు దొరకలేదు" if none else ""))
    for r in [r for r in data["unmet"] if r["count"] >= 2][:4]:
        what = n.typed(r["subject"])
        s.add(f"అడిగారు, దగ్గర్లో అమ్మేవాళ్లు లేరు: {what}, {r['count']} సార్లు", private=True,
              mouth=f"{what} కావాలని {r['count']} సార్లు అడిగారు, దగ్గర్లో అమ్మేవాళ్లు లేరు")
        s.about(f"need:{r['subject'][:60]}", f"{what}: అమ్మేవాళ్లు కావాలి", ("offer", "post"), "demand")
    for r in [r for r in data["rising"] if r["now"] >= 3][:3]:
        what = n.typed(r["subject"])
        s.add(f"ఎక్కువ అడుగుతున్నారు: {what}, {r['now']} సార్లు (ముందు వారం {r['before']})", private=True,
              mouth=f"{what} గురించి ఈ మధ్య ఎక్కువ అడుగుతున్నారు, {_WEEK} {r['now']} సార్లు")
    for r in [r for r in data["by_area"] if r["count"] >= 2 and not r["area"].startswith("(")][:3]:
        s.add(f"ఊరు {n.typed(r['area'], 30)}: {r['count']} వెతుకులాటలు", news=False, private=True)


def _gaps(n: Night, s: Sheet) -> None:
    from app.api.routes.platform import platform
    from app.services.demand_insights import knowledge_gaps

    for r in [r for r in knowledge_gaps(platform(n.container).repo, since=n.ago(7), top=10) if r["count"] >= 2][:3]:
        what = n.typed(r["subject"])
        if len(what.split()) > GAP_WORDS:  # a whole sentence of a customer: what it holds cannot be known
            what = "ఒక ప్రశ్న"
        s.add(f"AI సరిగా చెప్పలేకపోయింది: {what}, {r['count']} సార్లు", private=True,
              mouth=(f"ఒక ప్రశ్నకి AI {r['count']} సార్లు సరిగా జవాబు ఇవ్వలేదు" if what == "ఒక ప్రశ్న" else f"{what} గురించి {r['count']} సార్లు అడిగారు, AI సరిగా చెప్పలేకపోయింది"))
        s.about(f"gap:{r['subject'].casefold()[:60]}", f"AI కి తెలియనిది: {what}", ("fix",), "outcomes")


def _alerts(n: Night, s: Sheet) -> None:
    from app.services.ops_alerts import ops_alerts

    for r in ops_alerts(n.container).list(lambda _perm: True)["open"][:5]:
        title = company_names.hide(n, short(r["title"], 90))
        s.add(f"హెచ్చరిక ({'ఎరుపు' if r['level'] == 'red' else 'నారింజ'}): {title}", private=True,
              mouth=f"{'ముందు ఇది చూడాలి' if r['level'] == 'red' else 'ఇది కూడా చూడాలి'}: {title}")
        s.about(f"alert:{r['id']}", title, ("fix",), "alerts")


def _checked(n: Night, s: Sheet) -> None:
    """The answer checker's count (answer_checker.py)."""
    from app.services.answer_checker import counts

    c = counts(n.db)
    if c["wrong"]:
        s.add(f"గత 7 రోజుల్లో సరిచూసిన చాట్ జవాబులు {c['looked']}, అందులో తప్పు {c['wrong']}", private=True,
              mouth=f"ఈ వారం {many(c['looked'], 'చాట్ జవాబు', 'చాట్ జవాబులు')} సరిచూశాం, అందులో {many(c['wrong'], 'తప్పు', 'తప్పులు')} దొరికాయి" if c["wrong"] > 1
              else "ఈ వారం చాట్‌లో ఒక జవాబు తప్పు వెళ్ళింది")
        if c["waiting"]:
            s.about("answers:wrong", "తప్పు అనిపించిన చాట్ జవాబులు", ("fix",), "today")


def _pages(n: Night, s: Sheet) -> None:
    for r in n.rows("SELECT page, SUM(understood = 0) AS no, COUNT(DISTINCT user_id) AS people, COUNT(DISTINCT CASE WHEN understood = 0 THEN user_id END) AS lost"
                    " FROM page_feedback WHERE created_at >= ? GROUP BY page HAVING no > 0 ORDER BY no DESC LIMIT 3", (n.ago(7),)):
        name = page_name(r["page"])
        s.add(f"పేజీ {r['page'][:50]}{f' ({name})' if name else ''}: అర్థం కాలేదన్నవి {r['no']}, చెప్పినవాళ్లు {r['people']}",
              mouth=f"{f'“{name}” పేజీ' if name else 'ఒక పేజీ'} అర్థం కాలేదని {people(max(1, r['lost']))} చెప్పారు")
        s.about(f"page:{r['page'][:60]}", f"పేజీ {r['page'][:50]}", ("fix",), "pagefeedback")


def _unhappy(n: Night, s: Sheet) -> None:
    from app.services.fair_deal import WORDS

    for r in n.rows("SELECT kind, COUNT(*) AS n FROM pos_fair WHERE created_at >= ? GROUP BY kind ORDER BY n DESC LIMIT 4", (n.ago(7),)):
        s.add(f"ఆర్డర్ సమస్య, {WORDS.get(r['kind'], r['kind']).split(' · ')[0]}: {r['n']}",
              mouth=many(r["n"], "ఆర్డర్ ఆలస్యంగా వెళ్ళింది", "ఆర్డర్లు ఆలస్యంగా వెళ్ళాయి") if r["kind"] == "late"
              else f"{many(r['n'], 'ఆర్డర్‌లో', 'ఆర్డర్లలో')} {_TROUBLE.get(r['kind'], 'సమస్య వచ్చింది')}")
        s.about(f"trouble:{r['kind']}", f"ఆర్డర్ సమస్య {r['kind']}", ("fix",), "fairdesk")


def _ai_failures(n: Night, s: Sheet) -> None:
    from app.services import ai_usage_meter as meter

    rows = meter.report(n.db, days=1, before=n.today)["rows"]
    calls, bad = sum(r["calls"] for r in rows), sum(r["errors"] for r in rows)
    if bad:
        s.add(f"నిన్న AI / వాయిస్ / వెతకడం {calls} సార్లు, అందులో పని చేయనివి {bad}",
              mouth=f"నిన్న AI ని {'ఒకసారి' if calls == 1 else f'{calls} సార్లు'} వాడాం, అందులో {'ఒకసారి' if bad == 1 else f'{bad} సార్లు'} పని చేయలేదు")
        s.about("ai:errors", "పని చేయని AI కాల్స్", ("fix",), "apibilling")


LONGEST = "ఎక్కువ రోజులు ఆగినది"  # the meeting offers its question only when this line is there


def _support(n: Night, s: Sheet) -> None:
    from app.services.support_desk import desk

    data = desk(n.db, lambda _perm: True, now=n.now)
    late = data["overdue"]
    longest = max(data["waiting"], key=lambda w: w["hours"] or 0, default=None)
    days = (longest["hours"] or 0) // 24 if longest else 0
    if days:  # what this seat is for comes first: who waits longest, and what we promised and did not do
        kind = (n.rows("SELECT category FROM support_escalations WHERE id = ?", (longest["id"],)) or [{"category": ""}])[0]["category"]
        about = next((word for key, word in _ABOUT if key in str(kind).upper()), "")
        s.add(f"{LONGEST} {days} రోజులు{f', {about} గురించి' if about else ''}",
              mouth=f"{f'{about} గురించి అడిగిన ఒకరు' if about else 'ఒకరు'} {'నిన్నటి నుంచి' if days == 1 else f'{days} రోజులుగా'} మన జవాబు కోసం చూస్తున్నారు"
              + (f". {_LATE.get(late) or f'{late} మందికి'} చెప్పిన సమయం దాటిపోయింది" if late else ""))
    if late:
        s.add(f"చెప్పిన సమయం దాటినవి {late}", mouth="" if days else f"{_LATE.get(late) or f'{late} మందికి'} చెప్పిన సమయం దాటిపోయింది")
    for b in data["blocks"]:
        if b["count"] and b["id"] == "phones":  # nobody waits: phones that sent their settings this week
            s.add(f"గత 7 రోజుల్లో ఫోన్‌లు పంపిన రిపోర్టులు: {b['count']}", news=False)
        elif b["count"]:
            tickets = b["id"] == "tickets"
            s.add(f"ఆగి ఉన్నవి, {b['label']}: {b['count']}", mouth=many(b["count"], "ఫిర్యాదుకి", "ఫిర్యాదులకి") + " ఇంకా జవాబు ఇవ్వలేదు" if tickets
                  else f"మనం ఇంకా చూడని {b['label']} {'ఒకటి ఉంది' if b['count'] == 1 else str(b['count']) + ' ఉన్నాయి'}")
            s.about(f"care:{b['id']}", b["label"], ("fix",), b["view"])


_LATE = {1: "ఒకరికి", 2: "ఇద్దరికి", 3: "ముగ్గురికి", 4: "నలుగురికి", 5: "ఐదుగురికి"}


def _care_cases(n: Night, s: Sheet) -> None:
    try:
        from app.services import order_care  # part D
    except ImportError:
        return
    waiting = list(order_care.waiting(n.db))
    if waiting:
        s.add(f"ఆర్డర్ సమస్యలు మన మనిషి కోసం ఆగినవి {len(waiting)}",
              mouth=many(len(waiting), "ఆర్డర్ సమస్య మనలో ఒకరు చూడాలని ఆగి ఉంది", "ఆర్డర్ సమస్యలు మనలో ఒకరు చూడాలని ఆగి ఉన్నాయి"))
        s.about("care:orders", "ఆర్డర్ సమస్యలు", ("fix",), "fairdesk")


def _silent_shops(n: Night, s: Sheet) -> None:
    old, limit = n.ago(2), n.ago(15 / 1440)
    rows = n.rows(f"SELECT business_id, COUNT(*) AS n FROM {n.desk_orders()} AND stage = 'placed' AND placed_at BETWEEN ? AND ?"
                  " GROUP BY business_id ORDER BY n DESC", (old, limit))
    if rows:
        left = sum(r["n"] for r in rows)
        s.add(f"షాపు చూడకుండా ఆగిన ఆర్డర్లు {left}, షాపులు {len(rows)}",
              mouth=more_said(len(rows), f"షాపులు {many(left, 'ఆర్డర్', 'ఆర్డర్లు')} ఇంకా చూడలేదు"))
    for r in rows[:SHOPS_A_LIST]:
        shop = n.shop(r["business_id"])
        s.add(f"{shop}: చూడని ఆర్డర్లు {r['n']}", mouth=f"{shop} {many(r['n'], 'ఆర్డర్', 'ఆర్డర్లు')} ఇంకా చూడలేదు")
        s.about(f"shop:{r['business_id']}", f"{shop}, ఆర్డర్లు చూడలేదు", ("call_shop",), "shopretention", r["business_id"])


def _sale_stops(n: Night, s: Sheet) -> None:
    """What the buy-and-sell CEO found and put right (commerce_chief.py), the last day."""
    rows = n.rows("SELECT trouble, how, solved_at FROM chief_troubles WHERE found_at >= ? OR solved_at = ''", (n.ago(1),))
    if rows:
        still = sum(not r["solved_at"] for r in rows)
        s.add(f"అమ్మకాల్లో ఆగినవి {len(rows)}, సరైనవి {len(rows) - still}, ఇంకా ఆగి ఉన్నవి {still}")


def _posts(n: Night, s: Sheet) -> None:
    since = (n.now.astimezone(IST).date() - timedelta(days=7)).isoformat()
    for r in n.rows("SELECT page, COUNT(*) AS n FROM company_proposals WHERE kind = 'post' AND state = 'yes' AND day >= ? GROUP BY page", (since,)):
        s.add(f"7 రోజుల్లో పెట్టిన పోస్టులు {r['page']}: {r['n']}")
    for r in n.rows("SELECT source, SUM(n) AS n FROM product_page_clicks WHERE day >= ? GROUP BY source ORDER BY n DESC", (since,)):
        if r["source"] in _PAGES:
            s.add(f"{_PAGES[r['source']]} నుంచి వచ్చి చూసినవి / నొక్కినవి {r['n']}")


def _people(n: Night, s: Sheet) -> None:
    from app.api.routes.usage_report import _team
    from app.services.usage_report import usage_report

    staff, testers = _team(n.container)
    p = usage_report(n.container).report(days=7, staff=staff, testers=testers)
    week, daily = p["people"]["days_7"], p["daily"]["people"]
    if week:
        day = (date.fromisoformat(n.today) - timedelta(days=1)).isoformat()
        used = next((t["people"] for t in p["trend"] if t["day"] == day), 0)
        s.add(f"7 రోజుల్లో వాడినవాళ్లు {week}, వారంలో 5 రోజులైనా వాడినవాళ్లు {daily}", news=False,
              mouth=f"నిన్న {people(used)} యాప్ వాడారు" + (f", వాళ్లలో {people(daily)} దాదాపు రోజూ వాడుతున్నారు" if daily else "") if used == week else
              (f"నిన్న {people(used)} యాప్ వాడారు. " if used else "నిన్న ఎవరూ యాప్ వాడలేదు. ") + f"{_WEEK} {people(week)} వాడారు"
              + (f", అందులో {people(daily)} దాదాపు రోజూ వాడుతున్నారు" if daily else ""))


def _others(n: Night, s: Sheet) -> None:
    for line in n.lines:
        s.add(line)
    s.abouts.update(n.left)


READS: Dict[str, tuple] = {
    "cfo": (("AI ఖర్చు", _ai_cost), ("వచ్చిన డబ్బు", _money_in), ("మన బిల్లులు", _own_bills), ("ప్లాన్‌లు", _trials)),
    "sellers": (("షాపులు", _shops), ("చేరడం", _joining), ("ట్రయల్‌లు", _trials), ("షాప్ లింక్‌లు", _links_without_orders)),
    "marketing": (("డిమాండ్", _demand),),
    "social": (("పోస్టులు", _posts),),
    "audit": (("హెచ్చరికలు", _alerts), ("చాట్ జవాబులు", _checked), ("AI తెలియనివి", _gaps), ("పేజీ సలహాలు", _pages), ("ఆర్డర్లు", _orders),
              ("ఆర్డర్ సమస్యలు", _unhappy), ("AI కాల్స్", _ai_failures)),
    "care": (("సపోర్ట్", _support), ("ఆర్డర్ కేర్", _care_cases), ("చూడని ఆర్డర్లు", _silent_shops), ("అమ్మకాల CEO", _sale_stops)),
    "ceo": (("వాడినవాళ్లు", _people), ("మిగతా రిపోర్టులు", _others)),
}


# The four who make the app: their readers live in company_team_facts.py (it reads this file).
TEAM: Dict[str, tuple] = {
    "pm": (("కొత్తవి అడిగినవి", "wishes"), ("తయారవుతున్న పేజీలు", "pages_wanted")),
    "designer": (("పేజీల రూపం", "pages_look"), ("ఐటమ్ ఫోటోలు", "items_without_photo")),
    "developer": (("చేయాల్సిన పనులు", "work"),),
    "tester": (("పరీక్షలు", "tests"), ("పేజీల పరీక్ష", "pages_broken")),
    "law": (("చట్టం, ప్లే స్టోర్ పరీక్ష", "law_check"),),
}


def sheet(night: Night, role: str) -> Sheet:
    out = Sheet(night)
    if role in TEAM:
        from app.services import company_team_facts

        for name, reader in TEAM[role]:
            out.read(name, getattr(company_team_facts, reader))
        return out
    for name, reader in READS[role]:
        out.read(name, reader)
    return out
