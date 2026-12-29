"""Who uses ASKODOX, how much, and for what (owner 2026-12-16; design docs/designs/command-center-map/).

CAPTURE -- ``note`` is called by ``AiUsageUserMiddleware`` after a signed-in request: memory only, so nothing waits on the
database. A USE = one successful POST / PUT / PATCH / DELETE a person makes by hand. Reads are not counted (open pages
ask again by themselves) and neither are the calls a phone sends alone (``BACKGROUND``). Only counts are kept: day,
person, own / business side, which kind of work, which shop -- never words, amounts, names or pages.

MINUTES = different clock minutes with at least one use. It is a floor ("at least this long"), never exact time.

The periodic job ``usage_flush`` writes the counts once a minute (and at shutdown; a crash loses only what was not written yet). Days are India
days. Rows go after ``KEEP_DAYS``, with the account, and with the owner's test reset.
"""
from __future__ import annotations

import json
import re
import sqlite3
import threading
from collections import Counter, defaultdict
from contextlib import closing
from datetime import date, datetime, timedelta, timezone
from typing import Any, Callable, Dict, Iterable, List, Optional, Tuple

from app.services import shared_memory

IST = timedelta(hours=5, minutes=30)
KEEP_DAYS = 400
DAILY_DAYS = 5      # "uses it daily" = used on this many of the last 7 days
TOP_LIMIT = 50
MAX_PENDING = 200_000

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS usage_days (day TEXT NOT NULL, user_id TEXT NOT NULL, business_id TEXT NOT NULL"
    " DEFAULT '', side TEXT NOT NULL, area TEXT NOT NULL, uses INTEGER NOT NULL DEFAULT 0,"
    " PRIMARY KEY (day, user_id, business_id, side, area))",
    "CREATE INDEX IF NOT EXISTS idx_usage_days_user ON usage_days(user_id, day)",
    "CREATE TABLE IF NOT EXISTS usage_minutes (day TEXT NOT NULL, user_id TEXT NOT NULL, side TEXT NOT NULL,"
    " minutes INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (day, user_id, side))",
]

# Work inside a shop: /api/pos/businesses/{id}/<first part>. Anything not named is still shop work ("other").
SHOP_AREAS: Dict[str, str] = {
    **dict.fromkeys(("invoices", "bills", "quick-bill", "drafts", "collect", "returns", "exchange", "day-close",
                     "cashbook"), "bills"),
    **dict.fromkeys(("products", "stock", "catalogue", "prices", "purchases", "purchase-orders", "suppliers", "recipes",
                     "combos", "listing", "size-charts", "camera-work"), "items"),
    **dict.fromkeys(("orders", "kitchen", "tables", "reservations", "bookings", "book-items", "jobs", "delivery-jobs",
                     "shows", "tickets", "seat-units", "print", "rx", "selfshop", "desk"), "orders"),
    **dict.fromkeys(("customers", "dues", "crm", "follow-ups", "bargains", "monthly", "memberships", "school"),
                    "customers"),
    **dict.fromkeys(("staff", "members", "attendance", "tasks", "op"), "staff"),
    **dict.fromkeys(("payment-sound", "payment-alerts"), "payment_voice"),
    **dict.fromkeys(("cameras", "camera-eyes", "camera-study", "counter-camera", "counter-asks"), "cameras"),
    **dict.fromkeys(("care", "fair", "unpaid"), "orders"), **dict.fromkeys(("ask", "agents", "agent-actions"), "shop_ai"),
    **dict.fromkeys(("link", "online", "order-rules", "closing-time", "welcome", "status"), "setup"),
}
# Everything else, longest prefix first: (side, area).
AREAS: Tuple[Tuple[str, str, str], ...] = (
    ("/api/in-app/assistant", "chat", "chat"),            # the side comes from the chat itself (note_side)
    # Talking with a shop's AI, joining, asking for work or care by talk, and the mic (owner 2026-12-29: "how do they use it?";
    # until that day these stood under "other").
    ("/api/me/counter-talk", "own", "shop_talk"), ("/api/me/shopkeeper-talk", "own", "shop_talk"),
    ("/api/me/join-talk", "business", "join"), ("/api/pos/businesses", "business", "join"), ("/api/pos/auto-setup/create", "business", "join"),
    ("/api/me/demand-talk", "own", "works"), ("/api/me/care-talk", "own", "health"), ("/api/hospital/", "own", "health"),
    ("/api/in-app/voice/transcribe", "own", "mic"), ("/api/radio/", "own", "radio"), ("/api/referrals", "own", "invite"),
    ("/api/me/delivery-jobs/", "own", "rides"), ("/api/me/order-care", "own", "support"), ("/api/ondc/", "own", "shopping"),
    ("/api/me/escrow/", "own", "shopping"), ("/api/me/cloth-views", "own", "photos"), ("/api/vision/", "own", "photos"),
    ("/api/me/cash-count/", "own", "money"), ("/api/intel/", "own", "money"), ("/api/me/follow-ups", "own", "health"),
    ("/api/in-app/face-talk", "own", "talk"), ("/api/talk/", "own", "talk"), ("/api/calls", "own", "talk"),
    ("/api/me/ask-links", "own", "talk"), ("/api/ptt/", "own", "talk"),
    ("/api/attachments/", "own", "photos"), ("/api/images/", "own", "photos"), ("/api/me/photo-count", "own", "photos"),
    ("/api/me/product-check", "own", "photos"), ("/api/camera-study/", "business", "cameras"),
    ("/api/me/reels", "own", "videos"), ("/api/me/auto-dub", "own", "videos"), ("/api/videos", "own", "videos"),
    ("/api/buddy/", "own", "videos"), ("/api/creators", "own", "videos"),
    ("/api/pos/order-desk", "own", "shopping"), ("/api/orders", "own", "shopping"), ("/api/me/cart", "own", "shopping"),
    ("/api/me/returns", "own", "shopping"), ("/api/pos/group-buys", "own", "shopping"), ("/api/pos/book", "own", "shopping"),
    ("/api/pos/shops/", "own", "shopping"), ("/deals", "own", "shopping"), ("/api/safe-pay", "own", "shopping"),
    ("/api/offers", "own", "shopping"), ("/api/benefits", "own", "shopping"), ("/api/hire", "own", "shopping"),
    ("/api/posts", "own", "shopping"), ("/api/me/availability-watches", "own", "shopping"),
    ("/api/dispatch", "own", "rides"), ("/api/mobility", "own", "rides"), ("/api/delivery", "own", "rides"),
    ("/api/services/shop", "business", "recharge"), ("/api/services/worker", "business", "recharge"),
    ("/api/services/distributor", "business", "recharge"), ("/api/services", "own", "recharge"),
    ("/api/me/due", "own", "money"), ("/api/me/payment-methods", "own", "money"), ("/api/money-study", "own", "money"),
    ("/api/finance", "own", "money"), ("/api/me/paymail", "own", "money"), ("/api/billing", "own", "money"),
    ("/api/me/family-lists", "own", "home"), ("/api/me/memory", "own", "home"), ("/api/me/vault", "own", "home"),
    ("/api/me/skills", "own", "home"), ("/api/me/profile", "own", "home"), ("/api/me/mentor", "own", "home"),
    ("/api/me/interview", "own", "home"), ("/api/me/work", "own", "home"), ("/api/rights", "own", "home"),
    ("/api/products/mine", "business", "items"), ("/api/catalog", "business", "items"),
    ("/api/shops/", "business", "items"), ("/api/merchant", "business", "items"), ("/api/business/", "business", "items"),
    # a person's own side of shops (bills sent to me, my bookings, tickets, prescriptions) and the owner's own three
    ("/api/pos/me", "own", "shopping"), ("/api/pos/me/branches", "business", "other"),
    ("/api/pos/me/order-rules", "business", "orders"), ("/api/pos/me/advances", "business", "staff"),
    ("/api/pos/auto-setup", "business", "other"),
    ("/api/pos/selfshop", "own", "shopping"), ("/api/pos/", "business", "other"),
    ("/api/in-app/support", "own", "support"), ("/api/feedback", "own", "support"),
    ("/api/me/page-feedback", "own", "support"), ("/api/me/feature-requests", "own", "support"),
)
_SORTED = tuple(sorted(AREAS, key=lambda a: -len(a[0])))
# A customer of the shop does these, not the shop.
_CUSTOMER_SHOP = re.compile(r"^/api/(shops/[^/]+/(follow|ask)|pos/shops/[^/]+/)")
_SHOP_ID = re.compile(r"^/api/(?:pos/businesses|shops)/([^/]+)")
# Sent by the phone or the page on its own, or only a look / guess before the real work.
# (design review 2026-12-16, each one checked against the app's own callers). A new timer / start-up call = one line here.
_B = r"/api/pos/businesses/[^/]+/"
BACKGROUND: Tuple[str, ...] = (
    # sent alone by the phone
    r"/api/me/(push-token|push-test|session/renew|payment-shapes|conversations/|paymail/events/|interview/state"
    r"|page-feedback/seen|notification-channels|logout|test-mode|cash-count/one)",
    r"/api/me$", r"/api/pos/me/payment-alerts/", r"/api/pos/(shop-links/installed|payment-webhooks/)",
    _B + r"payment-alerts/(events|devices$|listening)", _B + r"camera-eyes/(alive|relay|alert|ask|guess|table/|device|live-(look|watch|read)$)",
    _B + r"cameras/\d+/read", r"/api/camera-ai/alert", r"/api/dispatch/trips/[^/]+/[^/]+/location",
    r"/api/companion/guide/(step|resume|end)", r"/api/(app-counts|app-integrity|selfheal|diagnostics|eye|inbound|track|test-runs)\b",
    r"/api/results/rendered", r"/deals/trace-event", r"/api/videos/[^/]+/event", r"/api/partners/event",
    r"/api/payments/webhook", r"/api/billing/(pay/webhook|razorpay)", r"/api/out/click",
    r"/api/in-app/(voice/speak|assistant/localize|guide)",
    # only a look, a guess or a price before the real work
    r".*/(preview|quote-preview|guess|assist)$", r"/api/mobility/estimate", r"/api/discover/route",
    r"/api/pos/(form-fill|auto-setup/(guess|board)|calc-bill|chat-bill)", r"/api/pos/order-desk/[^/]+/print/quote",
    _B + r"(delivery-jobs/draft|desk/menu/(parse|photo|video)|(purchases|products)/photo)",
)
_BACKGROUND_RE = re.compile("^(?:" + "|".join(BACKGROUND) + ")")

AREA_NAMES = {
    "chat": "చాట్", "talk": "మాట్లాడటం & కాల్స్", "photos": "ఫోటోలు", "videos": "వీడియోలు & రీల్స్", "shopping": "కొనడం, ఆర్డర్లు",
    "rides": "డెలివరీ, రైడ్స్", "recharge": "రీఛార్జ్ & బిల్లులు", "money": "డబ్బు & బాకీలు", "home": "ఇల్లు & నా పనులు",
    "support": "సాయం & సలహాలు", "bills": "బిల్లింగ్", "items": "ఐటమ్స్, స్టాక్", "orders": "షాపు ఆర్డర్లు",
    "customers": "కస్టమర్లు, బాకీలు", "staff": "స్టాఫ్", "payment_voice": "డబ్బు వచ్చిందని చెప్పే గొంతు", "cameras": "కెమెరాలు",
    "shop_talk": "షాపు AI తో మాట్లాడి కొనడం", "join": "షాపు పెట్టుకోవడం", "works": "పనివాళ్ళు, రైడ్, పార్సిల్ అడగడం", "health": "ఆరోగ్యం, హాస్పిటల్",
    "mic": "మైక్‌లో చెప్పడం", "radio": "రేడియో", "invite": "వేరేవాళ్ళని పిలవడం", "shop_ai": "షాపు లెక్కలు AI ని అడగడం", "setup": "షాపు సెట్టింగ్స్",
    "other": "ఇతర పనులు",
}


_CUSTOMER_OF = re.compile(r"^/api/(?:pos/)?shops/([^/]+)/")


def shop_of(path: str) -> Tuple[str, str]:
    """(place, shop) for the cost book: whose shop an AI call of this address works for, and whether its people or a customer asked."""
    if _CUSTOMER_SHOP.match(path):
        found = _CUSTOMER_OF.match(path)
        return ("customer", found.group(1)[:80]) if found else ("", "")
    found = _SHOP_ID.match(path)
    return ("shop", found.group(1)[:80]) if found else ("", "")


def classify(method: str, path: str, chat_side: str = "") -> Optional[Tuple[str, str, str]]:
    """(side, area, business id) of one write, or None when it is not a person's own work."""
    if str(method).upper() not in ("POST", "PUT", "PATCH", "DELETE") or not path.startswith(("/api/", "/deals")):
        return None
    if chat_side == "none" or _BACKGROUND_RE.match(path):  # "none" = the route itself said this was only a look
        return None
    if _CUSTOMER_SHOP.match(path):
        return ("own", "shopping", "")
    if path.startswith("/api/pos/businesses/"):
        parts = path.split("/")
        shop = parts[4][:80] if len(parts) > 4 else ""
        return ("business", SHOP_AREAS.get(parts[5] if len(parts) > 5 else "", "other"), shop)
    for prefix, side, area in _SORTED:
        if path.startswith(prefix):
            if side == "chat":
                return ("business" if chat_side == "business" else "own", "chat", "")
            found = _SHOP_ID.match(path) if side == "business" else None
            return (side, area, found.group(1)[:80] if found else "")
    return ("own", "other", "")


class UsageReport:
    def __init__(self, db_path: str, *, clock: Callable[[], datetime] = lambda: datetime.now(timezone.utc)) -> None:
        self.db_path = db_path
        self.clock = clock
        self._lock = threading.Lock()
        self._uses: Counter = Counter()
        self._issued: Dict[str, int] = {}  # newest sign-in seen per person: an old token of a deleted account never counts
        self._minutes: set = set()      # (day, user, side, "HH:MM") not written yet
        self._written: set = set()      # this minute and the one before: never counted twice
        self._write = threading.Lock()  # one flush / forget at a time
        with closing(sqlite3.connect(db_path)) as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            conn.commit()

    def _now(self) -> datetime:
        return self.clock().astimezone(timezone.utc) + IST

    # ------------------------------------------------------------ capture --
    def note(self, user: str, method: str, path: str, status: int, chat_side: str = "", issued: int = 0) -> None:
        if not user or not 200 <= int(status or 0) < 400:
            return
        found = classify(method, path, chat_side)
        if found is None:
            return
        side, area, shop = found
        now = self._now()
        day = now.date().isoformat()
        with self._lock:
            if len(self._uses) >= MAX_PENDING:
                return
            self._uses[(day, user, shop, side, area)] += 1
            self._issued[user] = max(issued, self._issued.get(user, 0))
            mark = (day, user, side, now.strftime("%H:%M"))
            if mark not in self._written and mark not in self._minutes and not (
                    shared_memory.many() and shared_memory.shared().count("usage-minute", "|".join(mark), 180, limit=1)[1]):
                self._minutes.add(mark)  # (another process of the server may have noted this minute already)

    def flush(self) -> Dict[str, int]:
        with self._write:
            with self._lock:
                uses, self._uses = self._uses, Counter()
                minutes, self._minutes = self._minutes, set()
                issued, self._issued = self._issued, {}
                now = self._now()
                near = {(now - timedelta(minutes=m)).strftime("%H:%M") for m in (0, 1)}
                self._written = {m for m in self._written | minutes if m[3] in near}
            if not uses and not minutes:
                return {"uses": 0, "minutes": 0}
            try:
                with closing(sqlite3.connect(self.db_path, timeout=10)) as conn, conn:
                    gone = self._deleted(conn, issued)
                    uses = Counter({k: n for k, n in uses.items() if k[1] not in gone})
                    minutes = {m for m in minutes if m[1] not in gone}
                    per = Counter((d, u, s) for d, u, s, _ in minutes)
                    conn.executemany(
                        "INSERT INTO usage_days(day, user_id, business_id, side, area, uses) VALUES(?,?,?,?,?,?)"
                        " ON CONFLICT(day, user_id, business_id, side, area) DO UPDATE SET uses = uses + excluded.uses",
                        [(*key, n) for key, n in uses.items()])
                    conn.executemany(
                        "INSERT INTO usage_minutes(day, user_id, side, minutes) VALUES(?,?,?,?)"
                        " ON CONFLICT(day, user_id, side) DO UPDATE SET minutes = minutes + excluded.minutes",
                        [(*key, n) for key, n in per.items()])
            except sqlite3.Error:
                with self._lock:  # keep them for the next minute
                    self._uses.update(uses)
                    self._minutes |= minutes
                    for user, at in issued.items():
                        self._issued[user] = max(at, self._issued.get(user, 0))
                    self._written -= minutes
                raise
            return {"uses": sum(uses.values()), "minutes": len(minutes)}

    @staticmethod
    def _deleted(conn: sqlite3.Connection, issued: Dict[str, int]) -> set:
        """People whose account was deleted after the sign-in they used: nothing about them is written again."""
        try:
            return {r[0] for r in conn.execute("SELECT user_id, deleted_at FROM account_deletions")
                    if r[0] in issued and issued[r[0]] <= int(r[1] or 0)}
        except sqlite3.OperationalError:
            return set()

    def forget(self, user: str) -> None:
        """Counts of a deleted person that were not written yet (the rows go with the account)."""
        with self._write, self._lock:
            for key in [k for k in self._uses if k[1] == user]:
                del self._uses[key]
            self._minutes = {m for m in self._minutes if m[1] != user}

    def purge(self) -> int:
        cut = (self._now().date() - timedelta(days=KEEP_DAYS)).isoformat()
        with closing(sqlite3.connect(self.db_path, timeout=10)) as conn, conn:
            return sum(conn.execute(f"DELETE FROM {t} WHERE day < ?", (cut,)).rowcount
                       for t in ("usage_days", "usage_minutes"))

    # ------------------------------------------------------------- report --
    def report(self, *, days: int = 7, staff: Iterable[str] = (), testers: Iterable[str] = (),
               with_testers: bool = True, names: bool = False) -> Dict[str, Any]:
        """``staff`` / ``testers`` = phone keys. Our own staff never count; testers can be left out."""
        from app.services.account_identity import phone_key

        self.flush()
        days = days if days in (1, 7, 30) else 7
        today = self._now().date()
        d30 = (today - timedelta(days=29)).isoformat()
        d7 = (today - timedelta(days=6)).isoformat()
        start = (today - timedelta(days=days - 1)).isoformat()
        staff, testers = set(staff), set(testers)
        with closing(sqlite3.connect(self.db_path, timeout=10)) as conn:
            conn.row_factory = sqlite3.Row
            since = conn.execute("SELECT MIN(day) FROM usage_days").fetchone()[0]
            rows = conn.execute("SELECT day, user_id, business_id, side, area, uses FROM usage_days WHERE day >= ?",
                                (d30,)).fetchall()
            mins = conn.execute("SELECT day, user_id, side, minutes FROM usage_minutes WHERE day >= ?", (d30,)).fetchall()
            shops = self._shops(conn)
            work = self._shop_work(conn, d7, d30)
        keys: Dict[str, str] = {}

        def counted(user: str) -> bool:
            key = keys.setdefault(user, phone_key(user))
            return key not in staff and (with_testers or key not in testers)

        rows = [r for r in rows if counted(r["user_id"])]
        mins = [m for m in mins if counted(m["user_id"])]
        shops = {k: s for k, s in shops.items() if counted(s["owner"])}

        active = {"today": set(), "days_7": set(), "days_30": set()}
        sides: Dict[str, set] = defaultdict(set)
        areas: Dict[Tuple[str, str], List[Any]] = {}
        per_day: Dict[str, Dict[str, set]] = defaultdict(lambda: {"own": set(), "business": set()})
        week_days: Dict[str, set] = defaultdict(set)
        people: Dict[str, Dict[str, Any]] = {}
        shop_uses: Counter = Counter()
        for r in rows:
            user, day = r["user_id"], r["day"]
            active["days_30"].add(user)
            per_day[day][r["side"]].add(user)
            if day >= d7:
                active["days_7"].add(user)
                week_days[user].add(day)
            if day == today.isoformat():
                active["today"].add(user)
            if day < start:
                continue
            sides[user].add(r["side"])
            spot = areas.setdefault((r["side"], r["area"]), [0, set()])
            spot[0] += r["uses"]
            spot[1].add(user)
            p = people.setdefault(user, {"own": 0, "business": 0, "days": set(), "shops": set(), "minutes": 0})
            p[r["side"]] += r["uses"]
            p["days"].add(day)
            if r["business_id"] in shops:
                p["shops"].add(r["business_id"])
                shop_uses[r["business_id"]] += r["uses"]
        for m in mins:
            if m["day"] >= start and m["user_id"] in people:
                people[m["user_id"]]["minutes"] += m["minutes"]
        daily = {u for u, d in week_days.items() if len(d) >= DAILY_DAYS}
        n = len(people)
        person_days = sum(len(p["days"]) for p in people.values())
        kinds = self._kinds(shops, work, shop_uses)
        both = sum(1 for s in sides.values() if len(s) == 2)
        out: Dict[str, Any] = {
            "as_of": today.isoformat(), "days": days, "since": since, "with_testers": with_testers,
            "people": {"today": len(active["today"]), "days_7": len(active["days_7"]), "days_30": len(active["days_30"]),
                       "own_only": sum(1 for s in sides.values() if s == {"own"}),
                       "business_only": sum(1 for s in sides.values() if s == {"business"}), "both": both},
            "daily": {"people": len(daily), "of": len(active["days_7"]), "rule_days": DAILY_DAYS},
            "average": {"uses_a_day": round(sum(p["own"] + p["business"] for p in people.values()) / person_days, 1)
                        if person_days else None,
                        "minutes_a_day": round(sum(p["minutes"] for p in people.values()) / person_days, 1)
                        if person_days else None},
            "uses": {"own": sum(p["own"] for p in people.values()),
                     "business": sum(p["business"] for p in people.values())},
            "areas": sorted(({"side": side, "area": area, "name": AREA_NAMES.get(area, area), "uses": v[0],
                              "people": len(v[1])} for (side, area), v in areas.items()), key=lambda a: -a["uses"]),
            "trend": [{"day": d, "own": len(per_day[d]["own"]), "business": len(per_day[d]["business"]),
                       "people": len(per_day[d]["own"] | per_day[d]["business"])}
                      for d in ((today - timedelta(days=i)).isoformat() for i in range(29, -1, -1))],
            "kinds": kinds,
            "people_count": n,
            "top": [],
        }
        ranked = sorted(people.items(), key=lambda kv: -(kv[1]["own"] + kv[1]["business"]))[:TOP_LIMIT]
        for user, p in ranked:
            row = {"who": "••••" + phone_key(user)[-4:], "uses": p["own"] + p["business"], "own": p["own"],
                   "business": p["business"], "days": len(p["days"]), "minutes": p["minutes"], "daily": user in daily,
                   "tester": keys.get(user, "") in testers}
            if names:
                row["kinds"] = sorted({shops[s]["kind_name"] for s in p["shops"]})
                row["shops"] = sorted(shops[s]["name"] for s in p["shops"])
            out["top"].append(row)
        out["questions"] = self._questions(out)
        return out

    @staticmethod
    def _shops(conn: sqlite3.Connection) -> Dict[str, Dict[str, Any]]:
        """Every shop with its kind of business: the owner's Business Kit pick, else its counter type."""
        from app.services import business_kit

        try:
            rows = conn.execute("SELECT id, owner_user_id, name, template FROM pos_businesses").fetchall()
        except sqlite3.OperationalError:
            return {}
        picks: Dict[str, Dict[str, Any]] = {}
        try:
            for r in conn.execute("SELECT business_id, data FROM shop_profiles"):
                try:
                    picks[r["business_id"]] = json.loads(r["data"] or "{}")
                except ValueError:
                    pass
        except sqlite3.OperationalError:
            pass
        out = {}
        for r in rows:
            pick = picks.get(r["id"], {})
            cat = business_kit.category(str(pick.get("category") or ""))
            kit = business_kit.shop_kit(str(pick.get("category") or ""), str(pick.get("subcategory") or ""),
                                        pick.get("more") or "", r["template"] or "")
            main = kit["names"][0] if kit["names"] else None
            kind = (main["key"], main["te"] or main["en"]) if main else (
                (cat["key"], cat.get("te") or cat.get("en")) if cat else ("", "ఏ వ్యాపారమో చెప్పలేదు"))
            out[r["id"]] = {"name": r["name"], "owner": r["owner_user_id"] or "", "kind": kind[0], "kind_name": kind[1]}
        return out

    @staticmethod
    def _shop_work(conn: sqlite3.Connection, d7: str, d30: str) -> Dict[str, Dict[str, int]]:
        """Real counter work (bills, payments ...) per shop from shop_retention's own day table: full history."""
        try:
            return {r["business_id"]: {"a7": r["a7"], "bills": r["bills"], "payments": r["payments"]} for r in conn.execute(
                "SELECT business_id, SUM(day >= ?) AS a7, SUM(bills) AS bills, SUM(payments) AS payments"
                " FROM shop_activity_days WHERE day >= ? GROUP BY business_id", (d7, d30))}
        except sqlite3.OperationalError:
            return {}

    @staticmethod
    def _kinds(shops: Dict[str, Dict[str, Any]], work: Dict[str, Dict[str, int]], uses: Counter) -> List[Dict[str, Any]]:
        out: Dict[str, Dict[str, Any]] = {}
        for sid, s in shops.items():
            k = out.setdefault(s["kind"], {"kind": s["kind"], "name": s["kind_name"], "shops": 0, "active_7": 0,
                                            "active_30": 0, "bills_30": 0, "payments_30": 0, "uses": 0})
            w = work.get(sid)
            k["shops"] += 1
            k["uses"] += uses.get(sid, 0)
            if w:
                k["active_30"] += 1
                k["active_7"] += 1 if w["a7"] else 0
                k["bills_30"] += int(w["bills"] or 0)
                k["payments_30"] += int(w["payments"] or 0)
        return sorted(out.values(), key=lambda k: (-k["active_7"], -k["bills_30"], -k["uses"], -k["shops"]))

    @staticmethod
    def _questions(r: Dict[str, Any]) -> List[Dict[str, Any]]:
        """What we must know to grow, answered from the numbers only. No number yet = said so, never a guess."""
        unknown = "ఇంకా తెలియదు. లెక్క ఇప్పుడే మొదలైంది, కొన్ని రోజులు ఆగాలి."
        seen, daily = r["daily"]["of"], r["daily"]["people"]
        kinds = [k for k in r["kinds"] if k["kind"]]
        best = next((k for k in kinds if k["active_7"]), None)
        idle = sorted((k for k in kinds if k["shops"] > k["active_7"]), key=lambda k: k["active_7"] - k["shops"])
        unnamed = sum(k["shops"] for k in r["kinds"] if not k["kind"])
        area = r["areas"][0] if r["areas"] else None
        out = [
            {"ask": "వచ్చినవాళ్ళు రోజూ వాడుతున్నారా?", "view": "shopretention", "btn": "షాపుల వాడకం చూడండి",
             "answer": f"ఈ 7 రోజుల్లో వాడిన {seen} మందిలో {daily} మంది {DAILY_DAYS} రోజులైనా వాడారు." if seen else unknown},
            {"ask": "ఏ వ్యాపారం మీద ముందు దృష్టి పెట్టాలి?", "view": "insights", "btn": "AI సూచనలు చూడండి",
             "answer": f"ఈ వారం ఎక్కువగా పని చేసినది {best['name']}: మొత్తం షాపులు {best['shops']}, పని చేసినవి {best['active_7']}." if best else
             "ఈ వారం ఏ షాపూ బిల్ / పేమెంట్ పని చేయలేదు."},
            {"ask": "ఎవరు ఆగిపోయారు?", "view": "automations", "btn": "Call list తెరవండి",
             "answer": f"{idle[0]['name']}: ఈ వారం వాడని షాపులు {idle[0]['shops'] - idle[0]['active_7']}." if idle else
             "ఈ వారం ఆగిపోయిన షాపులు కనిపించలేదు."},
            {"ask": "జనం ఎక్కువగా ఏం వాడుతున్నారు?", "view": "pagefeedback", "btn": "పేజీ సలహాలు చూడండి",
             "answer": f"{area['name']}: {area['people']} మంది, {area['uses']} పనులు." if area else unknown},
        ]
        if unnamed:
            out.append({"ask": "ఏ వ్యాపారమో చెప్పని షాపులు ఉన్నాయా?", "view": "shopretention", "btn": "షాపులు చూడండి",
                        "answer": f"తమ వ్యాపారం ఎంచుకోని షాపులు: {unnamed}. వాళ్ళని అడిగితే లెక్క సరిగ్గా వస్తుంది."})
        return out


def erase_in(conn: sqlite3.Connection, user_id: str) -> None:
    """Delete account / test reset: the person's counts go."""
    for table in ("usage_days", "usage_minutes"):
        try:
            conn.execute(f"DELETE FROM {table} WHERE user_id = ?", (user_id,))
        except sqlite3.OperationalError:
            pass


_MAKE = threading.Lock()


def usage_report(container: Any) -> UsageReport:
    service = getattr(container, "usage_report", None)
    if service is None:
        with _MAKE:
            service = getattr(container, "usage_report", None)
            if service is None:
                service = UsageReport(container.settings.database_path)
                container.usage_report = service
    return service
