"""What ASKODOX's own company agents read each night (docs/designs/full-setup part E; company_agents.py runs them).

FACTS ARE COUNTED HERE, by code, from reports that already exist (usage_report, shop_retention, support_desk, ops_alerts,
ai_usage_meter, demand_insights, own_bills ...). Nothing is counted twice here and nothing is written.

* A fact = one line in words with its numbers. ``basis`` = measured / estimate, said in the line when it is an estimate.
* A SHOP is only a letter for the model (SHOP_A); code puts the name back when a staff member who may see names reads it.
* No free text of customers or shops goes to the model: only counts, kinds, and search subjects two or more searches share
  (masked by ``pii_mask`` and cut short). Names inside a complaint cannot be removed for sure, so complaints are only counted.
* A source that is not there yet (trials, care cases, GST owed: other parts of the same design) is skipped; one that fails is
  named in ``unread`` and never shown as 0.
"""
from __future__ import annotations

import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List

from app.services.account_identity import phone_key
from app.services.pii_mask import mask_sensitive

IST = timezone(timedelta(hours=5, minutes=30))
SHOPS_A_LIST = 3  # shops named to an agent from one list
_SERVICES = {"chat": "AI జవాబులు", "voice_out": "AI మాట", "voice_in": "మాట వినడం", "image": "ఫోటోలు / కెమెరా", "web_search": "వెతకడం"}
_PAGES = {"yt": "YouTube", "fb": "Facebook", "ig": "Instagram", "wa": "WhatsApp"}


def rupees(value: float) -> str:
    """Whole rupees from Rs 10 up, paise under it: a figure the agent can repeat as it stands."""
    return f"₹{value:,.0f}" if abs(value) >= 10 else f"₹{value:,.2f}"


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

    def add(self, text: str, *, basis: str = "measured", news: bool = True) -> None:
        """``news`` False = background only: alone it is no reason to ask the AI."""
        self.facts.append({"text": text + (" (అంచనా)" if basis == "estimate" else ""), "basis": basis, "news": news})

    def about(self, key: str, label: str, kinds: tuple, view: str, business_id: str = "") -> None:
        """One thing a proposal may be about. ``key`` stays the same every night, so an answered one is not asked again."""
        self.abouts.setdefault(key, {"key": key, "label": label, "kinds": kinds, "view": view, "business_id": business_id})

    def read(self, name: str, reader: Callable[[Night, "Sheet"], None]) -> None:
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
    s.add(f"నిన్న AI ఖర్చు {rupees(total(day))}, గత 7 రోజుల్లో {rupees(total(week))}", basis="estimate")
    for f in sorted(week["features"], key=lambda f: -f["cost_inr"])[:3]:
        if f["cost_inr"] > 0:
            name = _SERVICES.get(f["feature"], f["feature"])
            s.add(f"{name}: 7 రోజుల్లో {rupees(f['cost_inr'])}, {f['calls']} సార్లు", basis="estimate")
            s.about(f"cost:{f['feature']}", f"{name} ఖర్చు", ("fix", "price"), "aicredits")
    talks = meter.talk_report(n.db, days=7)["rows"]
    count, paise = sum(r["talks"] for r in talks), sum(r["total"] for r in talks)
    if count:
        orders = sum(r["talks"] for r in talks if r["ordered"])
        s.add(f"7 రోజుల్లో {count} మాటలు (talks), ఒక్కోదానికి {rupees(paise / count / 100)}, ఆర్డర్ అయినవి {orders}")
        if orders:
            s.add(f"ఒక ఆర్డర్‌కి మాటల ఖర్చు {rupees(paise / orders / 100)}")


def _money_in(n: Night, s: Sheet) -> None:
    rows = n.rows("SELECT kind, COUNT(*) AS n, SUM(amount) AS inr FROM billing_purchases WHERE LOWER(mode) = 'live' AND status = 'ACTIVE'"
                  " AND updated_at >= ? GROUP BY kind", (n.ago(30),))
    for r in rows:
        s.add(f"గత 30 రోజుల్లో వచ్చిన డబ్బు ({r['kind']}): {rupees(r['inr'] or 0)}, {r['n']} కొనుగోళ్లు")
    owed = n.columns("gst_owed")
    column = next((c for c in ("paise", "amount_paise", "gst_paise") if c in owed), "")
    if column:
        for r in n.rows(f"SELECT SUM({column}) AS p FROM gst_owed"):
            if r["p"]:
                s.add(f"ప్రభుత్వానికి కట్టాల్సిన GST లెక్క {rupees(r['p'] / 100)} (మన డబ్బు కాదు)")


def _own_bills(n: Night, s: Sheet) -> None:
    from app.services.own_bills import own_bills

    month = own_bills(n.container).month()
    if month["count"]:
        s.add(f"ఈ నెల మన బిల్లులు {month['count']}, రూపాయల్లో {rupees(month['inr_paise'] / 100)}")
    if month["missing"]:
        s.add(f"ఈ నెల ఇంకా రాని బిల్లులు {len(month['missing'])}")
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
        s.add(f"3 రోజుల్లో అయిపోయే ట్రయల్‌లు {len({r['id'] for r in soon})}")
    for r in soon[:SHOPS_A_LIST]:
        s.add(f"{n.shop(r['business_id'])}: ట్రయల్ 3 రోజుల్లో అయిపోతుంది")
        s.about(f"shop:{r['business_id']}", f"{n.shop(r['business_id'])}, ట్రయల్ ముగుస్తోంది", ("call_shop", "offer"), "shopplans", r["business_id"])


def _shops(n: Night, s: Sheet) -> None:
    from app.services.shop_retention import shop_retention

    report = shop_retention(n.container).report(lists=True)
    t = report["totals"]
    if not t["shops"]:
        return
    s.add(f"మొత్తం షాపులు {t['shops']}, ఈ 7 రోజుల్లో పని చేసినవి {t['active_7']}, కొత్తవి {t['new_7']}", news=False)
    for key, word in (("quiet", "నెమ్మదించింది"), ("never_used", "చేరింది కానీ ఇంకా వాడలేదు"), ("stopped", "వాడడం ఆపేసింది")):
        rows = report["lists"][key]
        if rows:
            s.add(f"{word}: {len(rows)} {'షాపు' if len(rows) == 1 else 'షాపులు'}")
        for r in rows[:SHOPS_A_LIST]:
            days = f", {r['silent_days']} రోజులుగా పని లేదు" if r["silent_days"] else ""
            s.add(f"{n.shop(r['id'])} ({short(r['kind'], 20)}): {word}{days}")
            s.about(f"shop:{r['id']}", f"{n.shop(r['id'])}, {word}", ("call_shop", "offer"), "shopretention", r["id"])


def _joining(n: Night, s: Sheet) -> None:
    now = n.now.timestamp()
    rows = n.rows("SELECT answers FROM signup_interviews WHERE status = 'open' AND updated_at BETWEEN ? AND ?", (now - 14 * 86400, now - 86400))
    if rows:
        s.add(f"చేరడం మధ్యలో ఆగినవాళ్లు {len(rows)} (గత 14 రోజులు)")
        s.about("join:stopped", "చేరడం మధ్యలో ఆగినవాళ్లు", ("fix", "offer"), "usage")
    for r in n.rows("SELECT flow, step, COUNT(*) AS n FROM flow_progress WHERE state IN ('open', 'asked') AND step != '' AND step_since < ? GROUP BY flow, step"
                    " ORDER BY n DESC LIMIT 3", (n.ago(1),)):
        s.add(f"సెటప్ ఆగిన చోటు {r['flow']} / {r['step']}: {r['n']} మంది")
        s.about(f"step:{r['flow']}:{r['step']}", f"సెటప్ {r['flow']} / {r['step']}", ("fix",), "usage")


def _orders(n: Night, s: Sheet) -> None:
    week = (n.now.astimezone(IST).date() - timedelta(days=6)).isoformat()
    days = [d for day, d in n.orders_by_day().items() if day >= week]
    total, lost = sum(d["all"] for d in days), sum(d["lost"] for d in days)
    if total:
        s.add(f"7 రోజుల్లో ఆర్డర్లు {total}, రద్దు / కాదన్నవి {lost}")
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
        s.add(f"{shop}: లింక్ చూసినవి {r['looks']}, ఆర్డర్ రాలేదు")
        s.about(f"shop:{r['business_id']}", f"{shop}, చూస్తున్నారు కానీ ఆర్డర్ లేదు", ("call_shop", "offer"), "shopretention", r["business_id"])


def _demand(n: Night, s: Sheet) -> None:
    from app.api.routes.platform import platform
    from app.services.demand_insights import insights

    data = insights(platform(n.container).repo, days=7)
    if data["totals"]["searches"]:
        s.add(f"7 రోజుల్లో వెతికినవి {data['totals']['searches']}, దగ్గర్లో అమ్మేవాళ్లు దొరకనివి {data['totals']['no_local_supply_searches']}")
    for r in [r for r in data["unmet"] if r["count"] >= 2][:4]:
        what = short(r["subject"])
        s.add(f"అడిగారు, దగ్గర్లో అమ్మేవాళ్లు లేరు: {what}, {r['count']} సార్లు")
        s.about(f"need:{r['subject'][:60]}", f"{what}: అమ్మేవాళ్లు కావాలి", ("offer", "post"), "demand")
    for r in [r for r in data["rising"] if r["now"] >= 3][:3]:
        s.add(f"ఎక్కువ అడుగుతున్నారు: {short(r['subject'])}, {r['now']} సార్లు (ముందు వారం {r['before']})")
    for r in [r for r in data["by_area"] if r["count"] >= 2 and not r["area"].startswith("(")][:3]:
        s.add(f"ఊరు {short(r['area'], 30)}: {r['count']} వెతుకులాటలు", news=False)


def _gaps(n: Night, s: Sheet) -> None:
    from app.api.routes.platform import platform
    from app.services.demand_insights import knowledge_gaps

    for r in [r for r in knowledge_gaps(platform(n.container).repo, since=n.ago(7), top=10) if r["count"] >= 2][:3]:
        what = short(r["subject"])
        s.add(f"AI సరిగా చెప్పలేకపోయింది: {what}, {r['count']} సార్లు")
        s.about(f"gap:{r['subject'].casefold()[:60]}", f"AI కి తెలియనిది: {what}", ("fix",), "outcomes")


def _alerts(n: Night, s: Sheet) -> None:
    from app.services.ops_alerts import ops_alerts

    for r in ops_alerts(n.container).list(lambda _perm: True)["open"][:5]:
        title = short(r["title"], 90)
        s.add(f"హెచ్చరిక ({'ఎరుపు' if r['level'] == 'red' else 'నారింజ'}): {title}")
        s.about(f"alert:{r['id']}", title, ("fix",), "alerts")


def _pages(n: Night, s: Sheet) -> None:
    for r in n.rows("SELECT page, SUM(understood = 0) AS no, COUNT(DISTINCT user_id) AS people FROM page_feedback WHERE created_at >= ?"
                    " GROUP BY page HAVING no > 0 ORDER BY no DESC LIMIT 3", (n.ago(7),)):
        s.add(f"పేజీ {r['page'][:50]}: అర్థం కాలేదన్నవి {r['no']}, చెప్పినవాళ్లు {r['people']}")
        s.about(f"page:{r['page'][:60]}", f"పేజీ {r['page'][:50]}", ("fix",), "pagefeedback")


def _unhappy(n: Night, s: Sheet) -> None:
    from app.services.fair_deal import WORDS

    for r in n.rows("SELECT kind, COUNT(*) AS n FROM pos_fair WHERE created_at >= ? GROUP BY kind ORDER BY n DESC LIMIT 4", (n.ago(7),)):
        s.add(f"ఆర్డర్ సమస్య, {WORDS.get(r['kind'], r['kind']).split(' · ')[0]}: {r['n']}")
        s.about(f"trouble:{r['kind']}", f"ఆర్డర్ సమస్య {r['kind']}", ("fix",), "fairdesk")


def _ai_failures(n: Night, s: Sheet) -> None:
    from app.services import ai_usage_meter as meter

    rows = meter.report(n.db, days=1, before=n.today)["rows"]
    calls, bad = sum(r["calls"] for r in rows), sum(r["errors"] for r in rows)
    if bad:
        s.add(f"నిన్న AI / వాయిస్ / వెతకడం {calls} సార్లు, అందులో పని చేయనివి {bad}")
        s.about("ai:errors", "పని చేయని AI కాల్స్", ("fix",), "apibilling")


def _support(n: Night, s: Sheet) -> None:
    from app.services.support_desk import desk

    data = desk(n.db, lambda _perm: True, now=n.now)
    for b in data["blocks"]:
        if b["count"]:
            s.add(f"ఆగి ఉన్నవి, {b['label']}: {b['count']}")
            s.about(f"care:{b['id']}", b["label"], ("fix",), b["view"])
    if data["overdue"]:
        s.add(f"చెప్పిన సమయం దాటినవి {data['overdue']}")
    days = max([(w["hours"] or 0) // 24 for w in data["waiting"]] or [0])
    if days:
        s.add(f"ఎక్కువ రోజులు ఆగినది {days} రోజులు")


def _care_cases(n: Night, s: Sheet) -> None:
    try:
        from app.services import order_care  # part D
    except ImportError:
        return
    waiting = list(order_care.waiting(n.db))
    if waiting:
        s.add(f"ఆర్డర్ సమస్యలు మన మనిషి కోసం ఆగినవి {len(waiting)}")
        s.about("care:orders", "ఆర్డర్ సమస్యలు", ("fix",), "fairdesk")


def _silent_shops(n: Night, s: Sheet) -> None:
    old, limit = n.ago(2), n.ago(15 / 1440)
    rows = n.rows(f"SELECT business_id, COUNT(*) AS n FROM {n.desk_orders()} AND stage = 'placed' AND placed_at BETWEEN ? AND ?"
                  " GROUP BY business_id ORDER BY n DESC", (old, limit))
    if rows:
        s.add(f"షాపు చూడకుండా ఆగిన ఆర్డర్లు {sum(r['n'] for r in rows)}, షాపులు {len(rows)}")
    for r in rows[:SHOPS_A_LIST]:
        shop = n.shop(r["business_id"])
        s.add(f"{shop}: చూడని ఆర్డర్లు {r['n']}")
        s.about(f"shop:{r['business_id']}", f"{shop}, ఆర్డర్లు చూడలేదు", ("call_shop",), "shopretention", r["business_id"])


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
    if p["people"]["days_7"]:
        s.add(f"7 రోజుల్లో వాడినవాళ్లు {p['people']['days_7']}, నిన్నటి వరకు రోజూ వాడేవాళ్లు {p['daily']['people']}", news=False)


def _others(n: Night, s: Sheet) -> None:
    for line in n.lines:
        s.add(line)
    s.abouts.update(n.left)


READS: Dict[str, tuple] = {
    "cfo": (("AI ఖర్చు", _ai_cost), ("వచ్చిన డబ్బు", _money_in), ("మన బిల్లులు", _own_bills), ("ప్లాన్‌లు", _trials)),
    "sellers": (("షాపులు", _shops), ("చేరడం", _joining), ("ట్రయల్‌లు", _trials), ("షాప్ లింక్‌లు", _links_without_orders)),
    "marketing": (("డిమాండ్", _demand),),
    "social": (("పోస్టులు", _posts),),
    "audit": (("హెచ్చరికలు", _alerts), ("AI తెలియనివి", _gaps), ("పేజీ సలహాలు", _pages), ("ఆర్డర్లు", _orders),
              ("ఆర్డర్ సమస్యలు", _unhappy), ("AI కాల్స్", _ai_failures)),
    "care": (("సపోర్ట్", _support), ("ఆర్డర్ కేర్", _care_cases), ("చూడని ఆర్డర్లు", _silent_shops)),
    "ceo": (("వాడినవాళ్లు", _people), ("మిగతా రిపోర్టులు", _others)),
}


def sheet(night: Night, role: str) -> Sheet:
    out = Sheet(night)
    for name, reader in READS[role]:
        out.read(name, reader)
    return out
