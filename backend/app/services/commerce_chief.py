"""The buy-and-sell CEO (owner 2027-01-01: "an agent, a CEO for e-commerce: is buying and selling going right from A to Z, and a solution to every
problem, at once"). Design: docs/designs/commerce-chief/design.md.

The company's CEO (company_agents.py) reads yesterday at night. This one walks the whole way of every sale that runs NOW, every minute:
open shop -> order -> the shop's yes -> getting ready -> sending -> arrived -> money / return. A stop is found by a plain database FACT (no AI, no
cost), gets its first help in the same minute, the next step when that did not help, and a person of ASKODOX last.

* What it may do by itself: ring the shop again, ask delivery people again, tell the buyer the truth and a way out (a near shop that has the
  same things, free cancelling), give a person the work. What it NEVER does: say yes for a shop, cancel, touch money or a price, blame anybody.
* A trouble counts as solved only when the fact is gone; an order that ended cancelled / refused is counted as a sale that was lost.
* It never doubles another watcher: an order with an open care case (order_care.py) is only shown here; the first ring after a minute stays the
  desk's (``escalate_due``), unpaid counter bills stay with unpaid_watch.py.
* A new kind of trouble = one finder + one row in ``TROUBLES``.
"""
from __future__ import annotations

import functools
import json
import logging
import re
import sqlite3
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services.order_care import FOOD, SHOWN, WORDS as CARE_WORDS, _when, is_test
from app.services.pos_store import PosError

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))
LOOK_BACK, KEEP_DAYS, AGAIN = timedelta(days=2), 180, timedelta(days=3)
DAY_HOURS = (9, 20)  # a word about the shop itself waits for the day; a running order never waits
MAX_KM = 10.0

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS chief_troubles (id TEXT PRIMARY KEY, trouble TEXT NOT NULL, thing TEXT NOT NULL, business_id TEXT NOT NULL,"
    " found_at TEXT NOT NULL, step INTEGER NOT NULL DEFAULT 0, acted TEXT NOT NULL DEFAULT '[]', solved_at TEXT NOT NULL DEFAULT '', how TEXT NOT NULL DEFAULT '')",
    "CREATE UNIQUE INDEX IF NOT EXISTS chief_one_open ON chief_troubles (trouble, thing) WHERE solved_at = ''",
    "CREATE INDEX IF NOT EXISTS chief_by_day ON chief_troubles (found_at)",
    # A buyer whose order could not be placed: the shop, why, when. Nobody's name or number.
    "CREATE TABLE IF NOT EXISTS chief_refused (business_id TEXT NOT NULL, code TEXT NOT NULL, product TEXT NOT NULL DEFAULT '', at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS chief_refused_at ON chief_refused (at)",
)

# The way of a sale, as the page shows it. key -> name
STEPS: Tuple[Tuple[str, str], ...] = (
    ("shop", "షాపు అమ్మడానికి సిద్ధం"), ("order", "ఆర్డర్ పెట్టడం"), ("accept", "షాపు ఒప్పుకోవడం"), ("make", "సిద్ధం చేయడం"),
    ("send", "పంపడం, అందడం"), ("after", "డబ్బు, తిరిగి ఇవ్వడం"))

# trouble -> its step, its name, and the help: (minutes after it was found, what is done). Order: from the fastest help to a person.
TROUBLES: Dict[str, Dict[str, Any]] = {
    "unseen": {"step": "accept", "te": "షాపు ఆర్డర్ చూడలేదు", "help": ((0, "ring_shop"), (5, "tell_buyer"), (12, "person"))},
    "not_ready": {"step": "make", "te": "చెప్పిన సమయం దాటింది, ఇంకా సిద్ధం కాలేదు", "help": ((0, "ask_shop"), (15, "tell_buyer"), (45, "person"))},
    "no_rider": {"step": "send", "te": "డెలివరీకి ఎవరూ దొరకలేదు", "help": ((0, "ask_riders"), (5, "ask_shop"), (20, "tell_buyer"), (45, "person"))},
    "not_arrived": {"step": "send", "te": "బయల్దేరింది, చాలాసేపైనా అందినట్టు లేదు", "help": ((0, "ask_shop"), (15, "tell_buyer"), (60, "person"))},
    "not_taken": {"step": "send", "te": "సిద్ధంగా ఉంది, కస్టమర్ ఇంకా తీసుకోలేదు", "help": ((0, "tell_buyer"), (120, "ask_shop"))},
    "return_waits": {"step": "after", "te": "రిటర్న్ అడిగారు, షాపు జవాబు ఇవ్వలేదు", "help": ((0, "ask_shop"), (1440, "person"))},
    "care": {"step": "after", "te": "కస్టమర్ సమస్య చెప్పారు", "help": ()},  # order_care.py does the work; here it is seen
    "refused": {"step": "order", "te": "కొనేవాళ్ళు ఆర్డర్ పెట్టబోతే కుదరలేదు", "help": ((0, "ask_shop"),)},
    "no_rate": {"step": "shop", "te": "రేటు లేని ఐటమ్స్ ఉన్నాయి, ఎవరూ కొనలేరు", "help": ((0, "ask_shop"), (4320, "ask_shop")), "day": True},
    "left_closed": {"step": "shop", "te": "షాపు ఆపి చాలాసేపైంది, మళ్ళీ తెరవలేదు", "help": ((0, "ask_shop"), (4320, "ask_shop")), "day": True},
}
DID = {"ring_shop": "షాపుకి మళ్ళీ గట్టిగా చెప్పాను", "ask_shop": "షాపుని అడిగాను", "ask_riders": "డెలివరీ వాళ్ళని మళ్ళీ అడిగాను",
       "tell_buyer": "కస్టమర్‌కి నిజం చెప్పి దారి చూపాను", "person": "ASKODOX మనిషికి పని ఇచ్చాను"}
NEXT = {"ring_shop": "షాపుకి మళ్ళీ చెప్తాను", "ask_shop": "షాపుని అడుగుతాను", "ask_riders": "డెలివరీ వాళ్ళని అడుగుతాను",
        "tell_buyer": "కస్టమర్‌కి చెప్తాను", "person": "ASKODOX మనిషికి ఇస్తాను"}
HOW = {"agent": "నా సాయంతో సరైంది", "self": "తనంతట సరైంది", "person": "మనిషి చూశాక సరైంది", "lost": "అమ్మకం పోయింది", "care": "కేర్‌లో తేలింది"}

# Refusals a shop can put right. The rest (a missing phone number, no address) is the buyer's own page's work.
REFUSED = {"unavailable": "అడిగిన ఐటమ్ లేదు", "short": "అడిగినంత స్టాక్ లేదు", "ask_price": "ఐటమ్‌కి రేటు లేదు", "online_paused": "ఆన్‌లైన్ ఆర్డర్లు ఆపి ఉన్నాయి",
           "shop": "షాపు తెరిచి లేదు"}
RUNNING = ("placed", "accepted", "preparing", "ready", "packed", "out_for_delivery")
MADE = ("served", "handed", "delivered", "done")
LOST = ("rejected", "cancelled")


def ensure_schema(conn: sqlite3.Connection) -> None:
    for sql in SCHEMA:
        conn.execute(sql)


def _has(conn: sqlite3.Connection, table: str) -> bool:
    return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (table,)).fetchone() is not None


# ------------------------------------------------------------------------------------------------ an order that could not be placed --
def noting(place: Callable[..., Any]) -> Callable[..., Any]:
    """Around ``PosFrontDesk.place``: a buyer's order the shop's own state refused is counted (never who it was)."""
    @functools.wraps(place)
    def wrapped(self: Any, user: str, code: Any, payload: Any, **more: Any) -> Any:
        try:
            return place(self, user, code, payload, **more)
        except PosError as error:
            if code and error.code in REFUSED and not more.get("business_id"):
                try:
                    shop = re.sub(r"^ASKODOX-ORDER:", "", str(code)).split(":")[0].split("/")[0]
                    with self.store._tx() as conn:
                        if conn.execute("SELECT 1 FROM pos_businesses WHERE id = ?", (shop,)).fetchone():
                            ensure_schema(conn)
                            conn.execute("INSERT INTO chief_refused (business_id, code, product, at) VALUES (?, ?, ?, ?)",
                                         (shop, error.code, str(error.extra.get("name") or "")[:80], _utc(self.store.clock()).isoformat()))
                except Exception:  # noqa: BLE001 - counting never changes what the buyer is told
                    logger.exception("commerce_chief: a refusal was not counted")
            raise
    return wrapped


def _utc(when: datetime) -> datetime:
    return when.replace(tzinfo=timezone.utc) if when.tzinfo is None else when.astimezone(timezone.utc)


# ------------------------------------------------------------------------------------------------------- what stands still right now --
def trouble_of(order: Dict[str, Any], now: datetime, food: bool, job: Optional[Dict[str, Any]], waits_money: bool) -> str:
    """The one trouble of a running order, or ''. Only times and states; nobody is judged."""
    stage, kind = order["stage"], order["kind"]
    placed, moved, promise = _when(order["placed_at"]) or now, _when(order["updated_at"]) or now, _when(order.get("promise_by"))
    still = now - moved
    if stage == "placed":
        return "unseen" if now - placed >= timedelta(minutes=3 if food else 10) else ""
    if waits_money:
        return ""  # the shop waits for the buyer's money, as both agreed
    if stage in ("accepted", "preparing"):
        late = now > promise + timedelta(minutes=10) if promise else still > (timedelta(minutes=60) if food else timedelta(hours=24))
        return "not_ready" if late else ""
    if stage in ("ready", "packed"):
        if kind == "delivery":
            going = bool(order.get("courier")) or bool(order.get("assignee")) or (job is not None and job["status"] in ("given", "picked"))
            return "no_rider" if not going and still >= timedelta(minutes=10) else ""
        return "not_taken" if kind == "takeaway" and still >= (timedelta(hours=1) if food else timedelta(hours=24)) else ""
    if stage == "out_for_delivery":
        most = timedelta(days=7) if order.get("courier") else timedelta(minutes=90) if food else timedelta(hours=8)
        return "not_arrived" if still >= most or (promise is not None and not order.get("courier") and now > promise + timedelta(minutes=30)) else ""
    return ""


class CommerceChief:
    _said: Tuple[int, ...] = ()

    def __init__(self, desk: Any, *, riders: Any = None, person: Optional[Callable[[Dict[str, Any], str], Any]] = None,
                 finished: Optional[Callable[[str], Any]] = None, on: Callable[[], bool] = lambda: True) -> None:
        self.desk, self.store, self.riders, self.person, self.finished, self.on = desk, desk.store, riders, person, finished, on
        with self.store._connect() as conn:
            ensure_schema(conn)

    def _now(self) -> datetime:
        return _utc(self.store.clock())

    def look(self, conn: sqlite3.Connection, now: datetime) -> Dict[Tuple[str, str], Dict[str, Any]]:
        """(trouble, thing) -> what it is about, for everything that stands still at this moment."""
        from app.services import pay_when

        out: Dict[Tuple[str, str], Dict[str, Any]] = {}
        kinds: Dict[str, bool] = {}

        def food(business_id: str) -> bool:
            if business_id not in kinds:
                row = conn.execute("SELECT template FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
                kinds[business_id] = bool(row) and row["template"] in FOOD
            return kinds[business_id]

        cared = {}
        if _has(conn, "care_cases"):
            for c in conn.execute("SELECT order_id, business_id, kind FROM care_cases WHERE closed_at = '' LIMIT 1000"):
                cared[c["order_id"]] = c
        jobs = {}
        if _has(conn, "pos_dlv_jobs"):
            jobs = {r["desk_order_id"]: dict(r) for r in conn.execute("SELECT id, desk_order_id, status FROM pos_dlv_jobs WHERE desk_order_id != '' AND status != 'cancelled'"
                                                                       " AND created_at >= ? ORDER BY created_at", ((now - LOOK_BACK).isoformat(),))}
        if _has(conn, "pos_desk_orders"):
            marks = ",".join("?" * len(RUNNING))
            for r in conn.execute(f"SELECT * FROM pos_desk_orders WHERE stage IN ({marks}) AND customer_user != '' AND placed_at >= ? LIMIT 2000",
                                  (*RUNNING, (now - LOOK_BACK).isoformat())):
                o = dict(r)
                if is_test(o) or o["id"] in cared:
                    continue
                job = jobs.get(o["id"])
                key = trouble_of(o, now, food(o["business_id"]), job, pay_when.unpaid(conn, o))
                if key:
                    out[(key, o["id"])] = {"business_id": o["business_id"], "order": o, "job": job}
        for oid, c in cared.items():
            out[("care", oid)] = {"business_id": c["business_id"], "said": CARE_WORDS.get(c["kind"], ("", ""))[0]}
        if _has(conn, "pos_returns"):
            for r in conn.execute("SELECT id, business_id FROM pos_returns WHERE status = 'asked' AND created_at <= ? AND created_at >= ? LIMIT 300",
                                  ((now - timedelta(hours=6)).isoformat(), (now - timedelta(days=30)).isoformat())):
                out[("return_waits", r["id"])] = {"business_id": r["business_id"]}
        for r in conn.execute("SELECT business_id, code, COUNT(*) AS n, MAX(product) AS product FROM chief_refused WHERE at >= ? GROUP BY business_id, code HAVING n >= 2",
                              ((now - timedelta(hours=2)).isoformat(),)):
            out[("refused", f"{r['business_id']}:{r['code']}")] = {"business_id": r["business_id"], "code": r["code"], "n": r["n"], "product": r["product"]}
        self._shops(conn, now, out)
        return out

    def _shops(self, conn: sqlite3.Connection, now: datetime, out: Dict[Tuple[str, str], Dict[str, Any]]) -> None:
        """A shop buyers can reach (its link is on, or a buyer ordered there this month) that cannot sell."""
        reach = set()
        if _has(conn, "shop_links"):
            reach |= {r[0] for r in conn.execute("SELECT business_id FROM shop_links WHERE enabled = 1")}
        if _has(conn, "pos_desk_orders"):
            reach |= {r[0] for r in conn.execute("SELECT DISTINCT business_id FROM pos_desk_orders WHERE customer_user != '' AND placed_at >= ?",
                                                 ((now - timedelta(days=30)).isoformat(),))}
        for business_id in sorted(reach):
            shop = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
            if shop is None:
                continue
            state, since = (shop["status"] or "open"), _when(shop["status_changed_at"])
            if state == "paused" and since and now - since >= timedelta(hours=24):
                out[("left_closed", business_id)] = {"business_id": business_id}
            bare = conn.execute("SELECT COUNT(*) AS n FROM pos_products WHERE business_id = ? AND active = 1 AND price_paise <= 0 AND COALESCE(ask_price, 0) = 0"
                                " AND COALESCE(buy_only, 0) = 0", (business_id,)).fetchone()["n"]
            if state == "open" and bare:
                out[("no_rate", business_id)] = {"business_id": business_id, "n": bare}

    # ------------------------------------------------------------------------------------------------------------------ every minute --
    def tick(self) -> Dict[str, int]:
        if not self.on():
            return {"off": 1}
        now = self._now()
        iso = now.isoformat()
        with self.store._connect() as conn:
            seen = self.look(conn, now)
            rows = [dict(r) for r in conn.execute("SELECT * FROM chief_troubles WHERE solved_at = ''")]
            quiet = {(r["trouble"], r["thing"]) for r in conn.execute(
                "SELECT trouble, thing FROM chief_troubles WHERE solved_at >= ?", ((now - AGAIN).isoformat(),)) if TROUBLES.get(r["trouble"], {}).get("day")}
        known = {(r["trouble"], r["thing"]): r for r in rows}
        fresh = [k for k in seen if k not in known and k not in quiet]
        gone = [r for k, r in known.items() if k not in seen]
        if fresh or gone:
            with self.store._tx() as conn:
                for key, thing in fresh:
                    row = {"id": f"chf_{uuid.uuid4().hex[:16]}", "trouble": key, "thing": thing, "business_id": seen[(key, thing)]["business_id"], "found_at": iso, "step": 0,
                           "acted": "[]"}
                    if conn.execute("INSERT OR IGNORE INTO chief_troubles (id, trouble, thing, business_id, found_at) VALUES (?, ?, ?, ?, ?)",
                                    (row["id"], key, thing, row["business_id"], iso)).rowcount:
                        known[(key, thing)] = row
                for r in gone:
                    conn.execute("UPDATE chief_troubles SET solved_at = ?, how = ? WHERE id = ?", (iso, self._how(conn, r), r["id"]))
            for r in gone:
                if self.finished is not None and '"person"' in (r["acted"] or ""):
                    try:
                        self.finished(r["id"])  # the person's task closes by itself: the sale goes on
                    except Exception:  # noqa: BLE001
                        logger.exception("commerce_chief: the task of %s stays", r["id"])
        done = 0
        for key, row in known.items():
            if key in seen:
                done += self._help(row, seen[key], now)
        with self.store._tx() as conn:
            conn.execute("DELETE FROM chief_troubles WHERE solved_at != '' AND solved_at < ?", ((now - timedelta(days=KEEP_DAYS)).isoformat(),))
            conn.execute("DELETE FROM chief_refused WHERE at < ?", ((now - timedelta(days=30)).isoformat(),))
        if (len(seen), len(fresh), len(gone)) != CommerceChief._said:  # the log shows it is at work, and every change
            CommerceChief._said = (len(seen), len(fresh), len(gone))
            print(f"ASKODOX CHIEF: stopped={len(seen)} found={len(fresh)} solved={len(gone)}", flush=True)
        return {"open": len(seen), "found": len(fresh), "solved": len(gone), "helped": done}

    @staticmethod
    def _how(conn: sqlite3.Connection, row: Dict[str, Any]) -> str:
        if row["trouble"] == "care":
            return "care"
        if _has(conn, "pos_desk_orders"):
            order = conn.execute("SELECT stage FROM pos_desk_orders WHERE id = ?", (row["thing"],)).fetchone()
            if order is not None and order["stage"] in LOST:
                return "lost"
        acts = [a["what"] for a in json.loads(row["acted"] or "[]")]
        return "person" if "person" in acts else "agent" if acts else "self"

    def _help(self, row: Dict[str, Any], info: Dict[str, Any], now: datetime) -> int:
        """The next help whose minute has come (one a look, so a server that slept never does three things at once)."""
        plan = TROUBLES[row["trouble"]]
        steps = plan["help"]
        if row["step"] >= len(steps) or (plan.get("day") and not DAY_HOURS[0] <= now.astimezone(IST).hour < DAY_HOURS[1]):
            return 0
        after, what = steps[row["step"]]
        acts = json.loads(row["acted"] or "[]")
        if now - (_when(row["found_at"]) or now) < timedelta(minutes=after):
            return 0
        acts.append({"what": what, "at": now.isoformat()})
        with self.store._tx() as conn:  # claimed first: a push that fails is never sent twice
            if not conn.execute("UPDATE chief_troubles SET step = step + 1, acted = ? WHERE id = ? AND step = ?", (json.dumps(acts), row["id"], row["step"])).rowcount:
                return 0
        try:
            getattr(self, f"_{what}")(row, info, len(acts))
        except Exception:  # noqa: BLE001 - one trouble never stops the others; the next step still comes
            logger.exception("commerce_chief: %s of %s", what, row["id"])
        print(f"ASKODOX CHIEF: {row['trouble']} {what}", flush=True)
        return 1

    # ------------------------------------------------------------------------------------------------------------------- the help --
    def _words(self, row: Dict[str, Any], info: Dict[str, Any]) -> Tuple[str, str, str]:
        """(title, body, page) for the shop."""
        biz, short = row["business_id"], f"#{str(row['thing'])[-5:]}"
        return {
            "unseen": ("కొత్త ఆర్డర్ మీ కోసం ఆగింది", f"{short}: కస్టమర్ ఎదురుచూస్తున్నారు. అవును లేదా కాదు చెప్పండి · An order waits for your yes", f"/desk/{biz}"),
            "not_ready": ("ఈ ఆర్డర్ సమయం దాటింది", f"{short}: సిద్ధమైతే 'సిద్ధం' నొక్కండి. ఇంకా సమయం కావాలంటే కస్టమర్‌కి చెప్పండి · Is this order ready?", f"/desk/{biz}"),
            "no_rider": ("డెలివరీకి ఎవరూ లేరు", f"{short}: మీరే పంపండి, లేదా ఫోన్‌లో ఉన్న డెలివరీ యాప్ వాడండి · Nobody is free to deliver", f"/pos/{biz}/deliveries"),
            "not_arrived": ("ఈ డెలివరీ అందిందా?", f"{short}: అందితే 'అందింది' నొక్కండి. లేకపోతే ఎక్కడుందో చూడండి · Has it arrived?", f"/desk/{biz}"),
            "not_taken": ("పార్సిల్ ఇంకా ఇక్కడే ఉంది", f"{short}: కస్టమర్‌కి ఒక్క కాల్ చేయండి · The parcel is not collected yet", f"/desk/{biz}"),
            "return_waits": ("రిటర్న్ అడిగారు, మీ జవాబు కావాలి", "ఒప్పుకుంటారా లేదా చెప్పండి · A return waits for your answer", f"/pos/{biz}/returns"),
            "refused": (f"{info.get('n', 2)} మంది కొనబోతే కుదరలేదు", f"{REFUSED.get(info.get('code', ''), '')}{': ' + info['product'] if info.get('product') else ''} · Buyers could not order",
                        "/mode?shop=" + biz if info.get("code") in ("online_paused", "shop") else f"/biz/{biz}/menu"),
            "no_rate": (f"{info.get('n', 1)} ఐటమ్స్‌కి రేటు లేదు", "రేటు లేకపోతే ఎవరూ కొనలేరు. నేను నింపుతాను, మీరు చూసి అవును అనండి · Items without a rate", f"/pos/{biz}/ready"),
            "left_closed": ("మీ షాపు ఇంకా ఆపి ఉంది", "కొనేవాళ్ళు ఆర్డర్ పెట్టలేరు. తెరవాలంటే ఒక్క నొక్కు · Your shop is still paused", f"/mode?shop={biz}"),
        }[row["trouble"]]

    def _shop_people(self, row: Dict[str, Any]) -> List[str]:
        with self.store._connect() as conn:
            if row["trouble"] in ("unseen", "not_ready", "not_arrived", "not_taken"):
                return self.desk._targets(conn, row["business_id"], "new")
            owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (row["business_id"],)).fetchone()
            return [owner["owner_user_id"]] if owner else []

    def _ask_shop(self, row: Dict[str, Any], info: Dict[str, Any], nth: int, speak: bool = False) -> None:
        title, body, page = self._words(row, info)
        self.desk._push(self._shop_people(row), title, body, page, f"chief:{row['id']}:{nth}", speak=speak)

    def _ring_shop(self, row: Dict[str, Any], info: Dict[str, Any], nth: int) -> None:
        self._ask_shop(row, info, nth, speak=True)  # the phone says it aloud

    def _ask_riders(self, row: Dict[str, Any], info: Dict[str, Any], nth: int) -> None:
        """The same delivery goes round the free people once more; nobody free -> the shop hears it at the next step."""
        job = info.get("job")
        if self.riders is None or not job or job["status"] != "asking":
            return
        with self.store._connect() as conn:
            owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (row["business_id"],)).fetchone()
        try:
            self.riders.ask_again(row["business_id"], owner["owner_user_id"], job["id"], "auto")
        except PosError:
            pass  # nobody is free

    def _tell_buyer(self, row: Dict[str, Any], info: Dict[str, Any], nth: int) -> None:
        order = info.get("order") or {}
        buyer = str(order.get("customer_user") or "")
        if not buyer or buyer.startswith("weblink-"):
            return  # a customer of the shop's link reads the same on the page that is open
        if row["trouble"] == "unseen":
            other = self.other_shop(order)
            body = "ఉచితంగా రద్దు చేయొచ్చు." + (f" దగ్గర్లో '{other}' షాపులో కూడా ఇవి ఉన్నాయి." if other else "") + " · The shop has not answered yet. You can cancel free."
            title = "షాపు ఇంకా చూడలేదు, మళ్ళీ చెప్పాం"
        else:
            title, body = {
                "not_ready": ("మీ ఆర్డర్‌కి కొంచెం ఆలస్యం", "షాపుని అడిగాం. ఎక్కడుందో ఇక్కడ చూడండి · Your order is taking longer. We asked the shop."),
                "no_rider": ("డెలివరీకి మనిషిని వెతుకుతున్నాం", "సిద్ధంగా ఉంది. తొందరైతే మీరే వచ్చి తీసుకోవచ్చు · Ready; we are finding someone to bring it."),
                "not_arrived": ("మీ ఆర్డర్ అందిందా?", "అందితే 'అందింది' నొక్కండి. అందకపోతే ఇక్కడే చెప్పండి, మేము చూస్తాం · Has your order arrived?"),
                "not_taken": ("మీ పార్సిల్ సిద్ధంగా ఉంది", "షాపుకి వచ్చి తీసుకోండి · Your parcel is ready to collect."),
            }[row["trouble"]]
        self.desk._push([buyer], title, body[:200], f"/order-desk/track/{order['id']}", f"chief:{row['id']}:{nth}")

    def _person(self, row: Dict[str, Any], info: Dict[str, Any], nth: int) -> None:
        if self.person is not None:
            self.person(row, TROUBLES[row["trouble"]]["te"])

    def other_shop(self, order: Dict[str, Any]) -> str:
        """The nearest OTHER open shop within ``MAX_KM`` that sells every one of these items today; '' when there is none or a place is not known."""
        from app.services import pos_menu_voice
        from app.services.shop_seo import _TEST_NAME

        names = {pos_menu_voice.normalize(i.get("name") or "") for i in json.loads(order.get("items_json") or "[]")} - {""}
        if not names:
            return ""
        with self.store._connect() as conn:
            hidden = f" AND {SHOWN}" if _has(conn, "care_hidden") else ""
            shops = {r["id"]: r["name"] for r in conn.execute(f"SELECT id, name, status FROM pos_businesses WHERE COALESCE(status, 'open') = 'open'{hidden} LIMIT 3000")
                     if not _TEST_NAME.search(r["name"] or "")}
            have: Dict[str, set] = {}
            for r in conn.execute("SELECT business_id, name FROM pos_products WHERE active = 1 AND price_paise > 0 AND COALESCE(buy_only, 0) = 0"):
                if r["business_id"] in shops and r["business_id"] != order["business_id"]:
                    found = pos_menu_voice.normalize(r["name"])
                    if found in names:
                        have.setdefault(r["business_id"], set()).add(found)
        able = [b for b, got in have.items() if got == names]
        pins = self.desk.shop_pins([*able, order["business_id"]]) if able else {}
        here = (order["lat"], order["lng"]) if order.get("lat") is not None and order.get("lng") is not None else pins.get(order["business_id"])
        near = sorted((self.desk._km(here, pins[b]), shops[b]) for b in able if b in pins) if here else []
        return near[0][1] if near and near[0][0] <= MAX_KM else ""

    # ------------------------------------------------------------------------------------------------------------ what the owner sees --
    def board(self, names: bool = True) -> Dict[str, Any]:
        now = self._now()
        day = datetime.combine(now.astimezone(IST).date(), datetime.min.time(), IST).astimezone(timezone.utc).isoformat()
        with closing(self.store._connect()) as conn:
            orders = [dict(r) for r in conn.execute("SELECT * FROM pos_desk_orders WHERE customer_user != '' AND placed_at >= ?", (day,))
                      if not is_test(dict(r))] if _has(conn, "pos_desk_orders") else []
            running = [dict(r) for r in conn.execute(f"SELECT * FROM pos_desk_orders WHERE customer_user != '' AND placed_at >= ? AND stage IN ({','.join('?' * len(RUNNING))})",
                                                     ((now - LOOK_BACK).isoformat(), *RUNNING)) if not is_test(dict(r))] if _has(conn, "pos_desk_orders") else []
            refused = conn.execute("SELECT COUNT(*) AS n FROM chief_refused WHERE at >= ?", (day,)).fetchone()["n"]
            rows = [dict(r) for r in conn.execute("SELECT * FROM chief_troubles WHERE solved_at = '' OR solved_at >= ? ORDER BY found_at", (day,))]
            shops = {r["business_id"]: (conn.execute("SELECT name FROM pos_businesses WHERE id = ?", (r["business_id"],)).fetchone() or {"name": ""})["name"] for r in rows}
        open_, solved = [], []
        for r in rows:
            plan, acts = TROUBLES.get(r["trouble"]), json.loads(r["acted"] or "[]")
            if plan is None:
                continue
            found, end = _when(r["found_at"]) or now, _when(r["solved_at"]) or now
            item = {"id": r["id"], "step": plan["step"], "what": plan["te"], "shop": shops[r["business_id"]] if names else "ఒక షాపు", "business_id": r["business_id"],
                    "order": str(r["thing"])[-5:] if r["trouble"] not in ("refused", "no_rate", "left_closed") else "", "minutes": int((end - found).total_seconds() // 60),
                    "did": [DID[a["what"]] for a in acts]}
            if r["solved_at"]:
                solved.append({**item, "how": HOW.get(r["how"], r["how"]), "how_key": r["how"]})
            else:
                left = plan["help"][r["step"]] if r["step"] < len(plan["help"]) else None
                open_.append({**item, "next": NEXT[left[1]] if left else "", "with_person": any(a["what"] == "person" for a in acts) or r["trouble"] == "care"})
        at = {"placed": "accept", "accepted": "make", "preparing": "make", "ready": "send", "packed": "send", "out_for_delivery": "send"}
        helped = [s["minutes"] for s in solved if s["how_key"] in ("agent", "self")]
        return {"on": bool(self.on()),
                "today": {"orders": len(orders), "made": sum(o["stage"] in MADE for o in orders), "lost": sum(o["stage"] in LOST for o in orders), "running": len(running),
                          "refused": refused, "troubles": len(open_) + len(solved), "solved": len(solved), "by_agent": sum(s["how_key"] == "agent" for s in solved),
                          "minutes": round(sum(helped) / len(helped)) if helped else None},
                "steps": [{"key": k, "name": n, "running": sum(at[o["stage"]] == k for o in running), "stopped": sum(i["step"] == k for i in open_)} for k, n in STEPS],
                "open": open_, "solved": solved[::-1][:40]}
