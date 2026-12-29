"""Shop plans (owner 2026-12-16, docs/designs/shop-plans/design_draft.md).

Owner 2026-12-29: Silver / Gold / Platinum / Diamond and their trials are PUT AWAY (``PUT_AWAY``): shown nowhere, sold to
nobody; a shop that has one keeps it to its last day. On sale = the month plans of online orders, the camera add-on, recharges.

The rule a shop is told: what you do by hand is free for ever; what ASKODOX does for you is the plan. So nothing in
``shop_free_core`` is ever checked here: payment voice, typed bills, dues, reports and stock carry no plan.

* ``PLANS`` / ``TRIALS`` / ``TASTE`` are data. The sale price lives in ``growth_plans`` (audience ``shop``, INACTIVE until
  staff put it on sale); a purchase runs through the ONE billing flow and only a gateway-confirmed payment starts a term.
* OFF (the default) = every check answers yes and writes nothing.
* A plan covers one shop for 30 days (Diamond: up to 3 shops of the same owner). A trial has no days: a number of tries
  per feature. Without either a shop has the taste: a few voice entries and photo fills, once.
* Plan credits sit in ``ai_credit_ledger`` under the mode ``plan:<term>`` and count only while the term runs; recharge
  credits never end.
* FAMILIES (owner 2026-12-26, docs/designs/full-setup part B): ``shop`` = the four above, ``online`` = month plans counted in
  online orders (``online_plans.py``), ``camera`` = the add-on for the smallest online plan. A bigger plan replaces a smaller one
  only inside its own family. A term keeps a snapshot (``snap``) of what it was sold with: a later change never touches it.
"""
from __future__ import annotations

import json
import math
import sqlite3
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional, Tuple

from app.database.columns import add_column

AUDIENCE = "shop"
TERM_DAYS = 30
WARN_PCT = 80
# kind -> (English, Telugu); camera is counted in minutes, night in nights, notice in people.
KINDS: Dict[str, Tuple[str, str]] = {
    "voice": ("Bills, dues and boxes by voice", "గొంతుతో బిల్లు, బాకీ"),
    "photo": ("Filling from a photo", "ఫోటోతో నింపడం"),
    "video_catalogue": ("Item list from a video", "వీడియో నుంచి కేటలాగ్"),
    "auto_reel": ("Auto reels", "ఆటో రీల్స్"),
    "poster": ("Offer posters", "ఆఫర్ పోస్టర్లు"),
    "advice": ("Big business advice", "పెద్ద బిజినెస్ సలహా"),
    "voice_reply": ("ASKODOX voice answers", "ASKODOX వాయిస్ జవాబులు"),
    "notice": ("Offer notices (people)", "ఆఫర్ నోటీసులు (మంది)"),
    "camera": ("Camera eyes", "కెమెరా కళ్ళు"),
    "night": ("Night watch", "రాత్రి కాపలా"),
    "desk": ("ASKODOX Desk orders", "డెస్క్ ఆర్డర్లు"),
    "selfshop": ("Self-shopping", "సెల్ఫ్ షాపింగ్"),
}
ANY = -1  # in the plan, no number of its own
CREDIT_KINDS = {"image": "poster", "reasoning": "advice", "voice": "voice_reply", "notice": "notice"}  # ledger feature
GO_ON_PAISE = {"voice": 50, "photo": 20}  # after the limit, when the owner said "go on with credits": 5 / 2 credits

_GOLD = {"video_catalogue": ANY, "auto_reel": ANY}
_CAMERA = {"camera": ANY, "night": ANY, "desk": ANY, "selfshop": ANY}
PLANS: List[Dict[str, Any]] = [
    {"code": "shop_silver", "name": "Silver", "price": 299, "credits_paise": 100_00, "shops": 1, "soon": False,
     "limits": {"voice": 500, "photo": 100}},
    {"code": "shop_gold", "name": "Gold", "price": 599, "credits_paise": 300_00, "shops": 1, "soon": False,
     "limits": {"voice": 1000, "photo": 300, **_GOLD}},
    {"code": "shop_platinum", "name": "Platinum", "price": 999, "credits_paise": 600_00, "shops": 1, "soon": True,
     "limits": {"voice": 1500, "photo": 300, **_GOLD, **_CAMERA}},
    {"code": "shop_diamond", "name": "Diamond", "price": 1999, "credits_paise": 1500_00, "shops": 3, "soon": True,
     "limits": {"voice": 3000, "photo": 900, **_GOLD, **_CAMERA}},
    # Numbers of orders, credits and camera minutes are staff's boxes (online_plans.BOXES); the ones here are the start.
    {"code": "online_100", "family": "online", "name": "Online 100", "price": 2999, "credits_paise": 300_00, "shops": 1, "soon": False,
     "orders": 100, "limits": {}},
    {"code": "online_300", "family": "online", "name": "Online 300", "price": 7999, "credits_paise": 700_00, "shops": 1, "soon": False,
     "orders": 300, "limits": {"camera": ANY, "night": ANY}},
    {"code": "online_1000", "family": "online", "name": "Online 1000", "price": 24999, "credits_paise": 2000_00, "shops": 1, "soon": False,
     "orders": 1000, "limits": {"camera": ANY, "night": ANY}},
    {"code": "camera_addon", "family": "camera", "name": "Camera add-on", "price": 499, "credits_paise": 0, "shops": 1, "soon": False,
     "needs": "online_100", "limits": {"camera": ANY, "night": ANY}},
]
TRIALS: List[Dict[str, Any]] = [
    {"code": "trial_gold", "plan": "shop_gold", "price": 99, "shops": 1, "soon": False,
     "limits": {"voice": 20, "photo": 5, "video_catalogue": 1, "auto_reel": 1, "poster": 1, "advice": 1,
                "voice_reply": 5, "notice": 10}},
    {"code": "trial_platinum", "plan": "shop_platinum", "price": 199, "shops": 1, "soon": True,
     "limits": {"voice": 40, "photo": 10, "video_catalogue": 2, "auto_reel": 2, "poster": 2, "advice": 2,
                "voice_reply": 10, "notice": 20, "camera": 600, "night": 2, "desk": 10, "selfshop": 10}},
    {"code": "trial_diamond", "plan": "shop_diamond", "price": 299, "shops": 3, "soon": True,
     "limits": {"voice": 60, "photo": 15, "video_catalogue": 3, "auto_reel": 3, "poster": 3, "advice": 3,
                "voice_reply": 15, "notice": 30, "camera": 1800, "night": 6, "desk": 30, "selfshop": 30}},
]
TASTE = {"voice": 20, "photo": 10}
FIRST_SHOPS = 3  # taste and trials are for an owner's first shops: adding shops never farms them
STATES = ("off", "test", "on")  # test = the checks run only for shops owned by a billing tester
# The free trial of online orders: 15 days or 50 orders. Never bought, so it is in no list of the shop.
FREE_TRIAL = {"code": "online_trial", "family": "online", "name": "Online trial", "price": 0, "credits_paise": 50_00, "shops": 1, "soon": False,
              "orders": 50, "days": 15, "limits": {}}
BY_CODE = {p["code"]: {"family": "shop", **p, "kind": kind} for kind, rows in (("plan", PLANS), ("trial", [*TRIALS, FREE_TRIAL])) for p in rows}
RANK = {p["code"]: i for i, p in enumerate(PLANS)}
# Owner 2026-12-29 "hide the old ones": every plan and trial of the family ``shop``. An empty set brings them back.
PUT_AWAY = frozenset(c for c, p in BY_CODE.items() if p["family"] == "shop")

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS shop_plan_terms (id TEXT PRIMARY KEY, owner_user_id TEXT NOT NULL, code TEXT NOT NULL,"
    " kind TEXT NOT NULL, mode TEXT NOT NULL, starts_at TEXT NOT NULL, ends_at TEXT, purchase_id TEXT NOT NULL UNIQUE,"
    " price_paise INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL, replaced_by TEXT NOT NULL DEFAULT '',"
    " created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_shop_plan_terms_owner ON shop_plan_terms(owner_user_id, status)",
    "CREATE TABLE IF NOT EXISTS shop_plan_shops (term_id TEXT NOT NULL, business_id TEXT NOT NULL,"
    " PRIMARY KEY (term_id, business_id))",
    "CREATE INDEX IF NOT EXISTS idx_shop_plan_shops_biz ON shop_plan_shops(business_id)",
    "CREATE TABLE IF NOT EXISTS shop_plan_uses (id INTEGER PRIMARY KEY AUTOINCREMENT, term_id TEXT NOT NULL DEFAULT '',"
    " business_id TEXT NOT NULL DEFAULT '', kind TEXT NOT NULL, n INTEGER NOT NULL, source TEXT NOT NULL,"
    " ref TEXT NOT NULL UNIQUE, created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_shop_plan_uses_term ON shop_plan_uses(term_id, kind)",
    "CREATE INDEX IF NOT EXISTS idx_shop_plan_uses_biz ON shop_plan_uses(business_id, source, kind)",
    "CREATE TABLE IF NOT EXISTS shop_plan_carts (purchase_id TEXT PRIMARY KEY, business_id TEXT NOT NULL,"
    " trial_off_paise INTEGER NOT NULL DEFAULT 0, plan_off_paise INTEGER NOT NULL DEFAULT 0)",
    "CREATE TABLE IF NOT EXISTS shop_plan_prefs (business_id TEXT PRIMARY KEY, go_on INTEGER NOT NULL DEFAULT 0)",
    "CREATE TABLE IF NOT EXISTS shop_plan_settings (id INTEGER PRIMARY KEY CHECK (id = 1), data TEXT NOT NULL,"
    " updated_by TEXT NOT NULL, updated_at TEXT NOT NULL)",
]
# snap = what the term was sold with (limits, credits, orders, price ...); on the cart it is what was on the page when he paid.
_ADDED = (("shop_plan_terms", "snap", "TEXT NOT NULL DEFAULT ''"), ("shop_plan_carts", "snap", "TEXT NOT NULL DEFAULT ''"))


def migrate(conn: sqlite3.Connection) -> None:
    for table, column, kind in _ADDED:
        if column not in {row[1] for row in conn.execute(f"PRAGMA table_info({table})")}:
            add_column(conn, f"ALTER TABLE {table} ADD COLUMN {column} {kind}")


def rows_of(conn: sqlite3.Connection, sql: str, args: Any = ()) -> List[Dict[str, Any]]:
    """Rows by name, whatever row factory the caller's connection has."""
    cursor = conn.execute(sql, args)
    names = [d[0] for d in cursor.description]
    return [dict(zip(names, tuple(row))) for row in cursor.fetchall()]


def spec_of(term: Any) -> Dict[str, Any]:
    """A term's plan as it was SOLD; a term from before the snapshots = the plan as it is written here."""
    row = dict(term)
    try:
        snap = json.loads(row.get("snap") or "{}")
    except ValueError:
        snap = {}
    return {**(BY_CODE.get(row["code"]) or {"limits": {}, "shops": 1}), **snap}


def snapshot(conn: sqlite3.Connection, code: str, price_paise: int = 0) -> Dict[str, Any]:
    from app.services import online_plans

    spec = BY_CODE[code]
    out = {k: spec[k] for k in ("limits", "credits_paise", "shops", "orders", "days") if k in spec}
    out.update(online_plans.plan_numbers(conn, code), gst_bp=online_plans.boxes(conn)["gst.plan_bp"], price_paise=int(price_paise))
    return out


class PlanError(Exception):
    def __init__(self, status: int, code: str, message: str, message_te: str, **more: Any) -> None:
        super().__init__(code)
        self.status, self.code, self.message, self.message_te, self.more = status, code, message, message_te, more

    def detail(self) -> Dict[str, Any]:
        return {"code": self.code, "message": self.message, "message_te": self.message_te, **self.more}


# Owner 2026-12-29 "free until March, hide the word plans, begin in April": ONE switch, `shown` in the staff settings (Command
# Center, shop plans). Not shown = no page, no button and no word of plans in the app, nothing sold, and NO limit runs for
# anybody, whatever the other switches say. Prices, credits and data stay as they are.
SHOWN = False
_SEEN: Dict[str, bool] = {}  # what the settings said last in this process: for words that are made without a database


def plans_shown(conn: sqlite3.Connection) -> bool:
    try:
        row = conn.execute("SELECT data FROM shop_plan_settings WHERE id = 1").fetchone()
    except sqlite3.OperationalError:  # no plan was ever opened on this database
        row = None
    _SEEN["shown"] = (json.loads(row[0]) if row else {}).get("shown", SHOWN) is True
    return _SEEN["shown"]


def shown_last() -> bool:
    return _SEEN.get("shown", SHOWN)


def on_sale() -> Dict[str, Dict[str, Any]]:
    """What a shop may be shown and may buy."""
    return {c: p for c, p in BY_CODE.items() if p["price"] and c not in PUT_AWAY}


def needs_a_plan(kind: str) -> bool:
    """Can a shop get this feature by a plan or the free taste at all? No = it is paid with AI Credits, as with the plans off."""
    return kind in TASTE or any(kind in p["limits"] for p in on_sale().values())


def _now() -> datetime:
    return datetime.now(timezone.utc)


def plan_mode(term_id: str) -> str:
    return f"plan:{term_id}"


_COVERS = " AND (? = '' OR id IN (SELECT term_id FROM shop_plan_shops WHERE business_id = ?))"


def running_plan_modes(conn: sqlite3.Connection, owner: str, now: datetime, business_id: str = "") -> List[str]:
    """The ledger modes of this owner's plans running right now (covering the shop, when one is named), the one that ends
    first first."""
    at = now.isoformat()
    try:
        rows = conn.execute("SELECT id FROM shop_plan_terms WHERE owner_user_id = ? AND (kind = 'plan' OR code = 'online_trial') AND status = 'ACTIVE' AND"
                            " starts_at <= ? AND ends_at > ?" + _COVERS + " ORDER BY ends_at, id",
                            (owner, at, at, business_id, business_id)).fetchall()
    except sqlite3.OperationalError:  # no plan was ever opened on this database
        return []
    return [plan_mode(r[0]) for r in rows]


def take_credit_try(conn: sqlite3.Connection, owner: str, feature: str, ref: str, n: int, now: datetime,
                    business_id: str = "") -> bool:
    """A poster / big advice / voice answer / notice inside the owner's trial: a try is used, no credits."""
    kind = CREDIT_KINDS.get(feature)
    if not kind or n <= 0:
        return False
    try:
        rows = rows_of(conn, "SELECT * FROM shop_plan_terms WHERE owner_user_id = ? AND kind = 'trial' AND ends_at IS NULL AND"
                       " status = 'ACTIVE'" + _COVERS + " ORDER BY created_at, id", (owner, business_id, business_id))
    except sqlite3.OperationalError:
        return False
    for term in rows:
        term_id, limit = term["id"], spec_of(term)["limits"].get(kind, 0)
        if limit - _used(conn, term_id, kind) >= n:
            conn.execute("INSERT OR IGNORE INTO shop_plan_uses(term_id, kind, n, source, ref, created_at)"
                         " VALUES(?, ?, ?, 'trial', ?, ?)", (term_id, kind, n, f"credit:{ref}", now.isoformat()))
            return True
    return False


def shop_owner(conn: sqlite3.Connection, business_id: str) -> str:
    try:
        row = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
    except sqlite3.OperationalError:
        return ""
    return str(row[0]) if row else ""


def owner_tests(conn: sqlite3.Connection, business_id: str) -> bool:
    """Is this shop's owner a billing tester (the state "test")?"""
    try:
        return conn.execute("SELECT 1 FROM billing_testers WHERE user_id = ?", (shop_owner(conn, business_id),)).fetchone() is not None
    except sqlite3.OperationalError:
        return False


def give_back_credit_try(conn: sqlite3.Connection, ref: str) -> bool:
    try:
        return conn.execute("DELETE FROM shop_plan_uses WHERE ref = ?", (f"credit:{ref}",)).rowcount > 0
    except sqlite3.OperationalError:
        return False


def _used(conn: sqlite3.Connection, term_id: str, kind: str) -> int:
    return int(conn.execute("SELECT COALESCE(SUM(n), 0) FROM shop_plan_uses WHERE term_id = ? AND kind = ?",
                            (term_id, kind)).fetchone()[0])


def seed_plans(growth: Any) -> None:
    """Into the one plan list, ONCE and INACTIVE; what staff change there is never overwritten."""
    for row in on_sale().values():
        if growth.plan(row["code"]) is None:
            name = row.get("name") or BY_CODE[row["plan"]]["name"] + " trial"
            growth.upsert_plan(row["code"], name=name, audience=AUDIENCE, price=row["price"],
                               period_days=TERM_DAYS if row["kind"] == "plan" else 0, entitlements={}, active=False)


class ShopPlans:
    def __init__(self, db_path: str, *, clock=_now) -> None:
        self.db_path, self.clock = db_path, clock
        with closing(sqlite3.connect(db_path)) as conn:
            from app.services import online_plans

            online_plans.ensure_schema(conn)
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=10, isolation_level=None)
        conn.row_factory = sqlite3.Row
        return conn

    # ------------------------------------------------------------ settings
    def settings(self) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            return self._settings(conn)

    @staticmethod
    def _settings(conn: sqlite3.Connection) -> Dict[str, Any]:
        row = conn.execute("SELECT data, updated_by, updated_at FROM shop_plan_settings WHERE id = 1").fetchone()
        data = json.loads(row["data"]) if row else {}
        soon = data.get("soon")
        from app.services import online_plans

        return {"shown": plans_shown(conn), "online": online_plans.boxes(conn), "state": data.get("state") if data.get("state") in STATES else "off",
                "play_ready": bool(data.get("play_ready", False)),
                "soon": [c for c in soon if c in BY_CODE] if isinstance(soon, list)
                else [c for c, p in BY_CODE.items() if p["soon"]],
                "updated_by": row["updated_by"] if row else "", "updated_at": row["updated_at"] if row else ""}

    def update_settings(self, data: Dict[str, Any], *, actor: str, charging: bool = False) -> Dict[str, Any]:
        from app.services import online_plans

        now = self.settings()
        new = {"state": data.get("state", now["state"]), "play_ready": bool(data.get("play_ready", now["play_ready"])),
               "soon": now["soon"], "shown": bool(data.get("shown", now["shown"]))}
        from app.services import plan_invoice

        boxes = online_plans.checked(data.get("online") or {}, play_ready=new["play_ready"], lacks=bool(plan_invoice.lacks(self.db_path)))
        if not new["play_ready"] and {**now["online"], **boxes}["state"] == "on":
            raise PlanError(409, "play_not_ready", "Switch the online plans off or to test first.", "ముందు ఆన్‌లైన్ ప్లాన్‌లు off లేదా test చేయండి.")
        if new["state"] not in STATES:
            raise PlanError(400, "state", "Choose off, test or on.", "off, test, on లో ఒకటి ఎంచుకోండి.")
        if new["state"] == "on" and not charging:
            raise PlanError(409, "charging_off", "Switch AI Credits charging on first.", "ముందు AI Credits charging ఆన్ చేయాలి.")
        if new["state"] == "on" and not new["play_ready"]:
            raise PlanError(409, "play_not_ready", "Play users cannot buy yet: finish Google Play Billing first.",
                            "Play యాప్‌లో ఇంకా కొనలేరు: ముందు Google Play Billing పూర్తవ్వాలి.")
        if isinstance(data.get("soon"), list):
            new["soon"] = [c for c in data["soon"] if c in BY_CODE]
        with closing(self._connect()) as conn:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute("SELECT data FROM shop_plan_settings WHERE id = 1").fetchone()
            saved = json.loads(row[0]) if row else {}  # what this version does not know stays as it was
            new = {**saved, **new, "online": {**(saved.get("online") or {}), **boxes}}
            conn.execute("INSERT INTO shop_plan_settings(id, data, updated_by, updated_at) VALUES(1, ?, ?, ?) ON CONFLICT(id)"
                         " DO UPDATE SET data = excluded.data, updated_by = excluded.updated_by,"
                         " updated_at = excluded.updated_at", (json.dumps(new), actor, self.clock().isoformat()))
            conn.execute("COMMIT")
        return self.settings()

    # ------------------------------------------------------------ reading
    @staticmethod
    def _owner(conn: sqlite3.Connection, business_id: str) -> str:
        return shop_owner(conn, business_id)

    def _checks(self, conn: sqlite3.Connection, business_id: str) -> bool:
        """Do the limits run for this shop? test = only when its owner is a billing tester."""
        settings = self._settings(conn)
        state = settings["state"] if settings["shown"] else "off"
        return state == "on" or (state == "test" and owner_tests(conn, business_id))

    def _first_shop(self, conn: sqlite3.Connection, business_id: str) -> bool:
        rows = conn.execute("SELECT id FROM pos_businesses WHERE owner_user_id = ? ORDER BY created_at, id LIMIT ?",
                            (self._owner(conn, business_id), FIRST_SHOPS)).fetchall()
        return business_id in [r[0] for r in rows]

    def _terms(self, conn: sqlite3.Connection, business_id: str, *, later: bool = False) -> List[sqlite3.Row]:
        """The shop's terms that count now (plan before trial); ``later`` = also plans paid for and not begun."""
        at = self.clock().isoformat()
        rows = conn.execute("SELECT t.* FROM shop_plan_terms t JOIN shop_plan_shops s ON s.term_id = t.id WHERE"
                            " s.business_id = ? AND t.status = 'ACTIVE' ORDER BY t.kind, t.starts_at, t.id",
                            (business_id,)).fetchall()
        return [r for r in rows if r["code"] in BY_CODE and (r["ends_at"] is None or
                                                              (r["ends_at"] > at and (later or r["starts_at"] <= at)))]

    @staticmethod
    def _tasted(conn: sqlite3.Connection, business_id: str, kind: str) -> int:
        return int(conn.execute("SELECT COALESCE(SUM(n), 0) FROM shop_plan_uses WHERE business_id = ? AND source = 'taste'"
                                " AND kind = ?", (business_id, kind)).fetchone()[0])

    def _credits_left(self, conn: sqlite3.Connection, term_id: str) -> Tuple[int, int]:
        """(left, given) of a plan's own credits, in paise."""
        try:
            row = conn.execute("SELECT COALESCE(SUM(delta_paise), 0), COALESCE(SUM(CASE WHEN kind = 'plan' THEN delta_paise"
                               " ELSE 0 END), 0) FROM ai_credit_ledger WHERE mode = ?", (plan_mode(term_id),)).fetchone()
        except sqlite3.OperationalError:
            return 0, 0
        return max(0, int(row[0])), int(row[1])

    def _go_on(self, conn: sqlite3.Connection, business_id: str) -> bool:
        row = conn.execute("SELECT go_on FROM shop_plan_prefs WHERE business_id = ?", (business_id,)).fetchone()
        return bool(row and row[0])

    def _term_view(self, conn: sqlite3.Connection, term: sqlite3.Row) -> Dict[str, Any]:
        spec = spec_of(term)
        now = self.clock()
        starts = datetime.fromisoformat(term["starts_at"])
        kinds = []
        for kind, limit in spec["limits"].items():
            used = _used(conn, term["id"], kind)
            row = {"kind": kind, "label": KINDS[kind][0], "label_te": KINDS[kind][1], "limit": limit, "used": used,
                   "left": None if limit == ANY else max(0, limit - used),
                   "near": limit != ANY and used * 100 >= limit * WARN_PCT}
            if term["kind"] == "plan" and limit > 0 and used > 0 and starts <= now:
                # The bar's second line: "at this pace it ends on the 24th" -- only when that is before the month ends.
                gone = max((now - starts).total_seconds(), 86400.0)
                ends = now + timedelta(seconds=(limit - used) * gone / used) if used < limit else now
                if ends < datetime.fromisoformat(term["ends_at"]) - timedelta(days=1):
                    row["ends_on"] = ends.isoformat()
            kinds.append(row)
        left, given = self._credits_left(conn, term["id"]) if term["ends_at"] else (0, 0)
        return {"family": spec["family"], "id": term["id"], "code": term["code"], "kind": term["kind"], "mode": term["mode"],
                "name": spec.get("name") or BY_CODE[spec["plan"]]["name"], "starts_at": term["starts_at"],
                "ends_at": term["ends_at"], "running": starts <= now, "kinds": kinds,
                "credits_left_paise": left, "credits_paise": given,
                "shops_max": spec["shops"],
                "shops": [r[0] for r in conn.execute("SELECT business_id FROM shop_plan_shops WHERE term_id = ? ORDER BY"
                                                     " rowid", (term["id"],))]}

    def view(self, business_id: str, user: str) -> Dict[str, Any]:
        from app.services import online_plans

        with closing(self._connect()) as conn:
            settings, on, first = self._settings(conn), self._checks(conn, business_id), self._first_shop(conn, business_id)
            terms = [self._term_view(conn, t) for t in self._terms(conn, business_id, later=True)]
            trials_done = {r[0] for r in conn.execute(
                "SELECT t.code FROM shop_plan_terms t JOIN shop_plan_shops s ON s.term_id = t.id WHERE s.business_id = ?"
                " AND t.kind = 'trial' AND (t.mode = 'live' OR ?)", (business_id, settings["state"] == "test"))}
            taste = [{"kind": k, "label": KINDS[k][0], "label_te": KINDS[k][1], "limit": n,
                      "left": max(0, n - self._tasted(conn, business_id, k)) if first else 0} for k, n in TASTE.items()]
            out = {"on": on, "owner": self._owner(conn, business_id) == user, "terms": terms, "taste": taste,
                   "go_on": self._go_on(conn, business_id), "go_on_paise": GO_ON_PAISE, "term_days": TERM_DAYS,
                   "can": {}, "plans": [], "trials": []}
            for kind in KINDS:
                out["can"][kind] = not on or not needs_a_plan(kind) or self._source(conn, business_id, kind, 1) is not None
            out["online"] = online_plans.view(conn, business_id, self.clock())
            for row in on_sale().values() if settings["shown"] else ():
                row = {**row, **online_plans.plan_numbers(conn, row["code"])}
                item = {"family": row["family"], "orders": row.get("orders", 0), **{k: row[k] for k in ("code", "shops", "limits", "over_paise", "a_day") if k in row}}
                item.update(soon=row["code"] in settings["soon"])
                if row["kind"] == "plan":
                    out["plans"].append({**item, "name": row["name"], "credits_paise": row["credits_paise"]})
                else:
                    out["trials"].append({**item, "plan": row["plan"], "taken": row["code"] in trials_done or not first})
        return out

    # ------------------------------------------------------------ using
    def _source(self, conn: sqlite3.Connection, business_id: str, kind: str, n: int) -> Optional[Tuple[str, str]]:
        """(where this use comes from, term id): the plan, else the trial, else the taste; None = over."""
        for term in self._terms(conn, business_id):
            spec = spec_of(term)
            limit, a_day = spec["limits"].get(kind, 0), (spec.get("a_day") or {}).get(kind)
            if limit and a_day is not None and self._used_today(conn, term["id"], kind) + n > a_day:
                continue
            if limit == ANY or limit - _used(conn, term["id"], kind) >= n:
                return term["kind"], term["id"]
        if TASTE.get(kind, 0) - self._tasted(conn, business_id, kind) >= n and self._first_shop(conn, business_id):
            return "taste", ""
        return None

    def _used_today(self, conn: sqlite3.Connection, term_id: str, kind: str) -> int:
        ist = timezone(timedelta(hours=5, minutes=30))
        start = datetime.combine(self.clock().astimezone(ist).date(), datetime.min.time(), ist).astimezone(timezone.utc).isoformat()
        return int(conn.execute("SELECT COALESCE(SUM(n), 0) FROM shop_plan_uses WHERE term_id = ? AND kind = ? AND created_at >= ?",
                                (term_id, kind, start)).fetchone()[0])

    # ------------------------------------------------------------ online orders (online_plans.py)
    def _online(self, job: Any) -> Any:
        with closing(self._connect()) as conn:
            conn.execute("BEGIN IMMEDIATE")
            try:
                out = job(conn, self.clock())
                conn.execute("COMMIT")
                return out
            except BaseException:
                conn.execute("ROLLBACK")
                raise

    def online_ok(self, business_id: str) -> Dict[str, Any]:
        """May this shop take one more online order now? {"ok", "why"}"""
        from app.services import online_plans

        return self._online(lambda conn, now: online_plans.online_ok(conn, business_id, now))

    def count_order(self, order_row: Any) -> Optional[str]:
        from app.services import online_plans

        return self._online(lambda conn, now: online_plans.count_order(conn, order_row, now))

    def give_back_order(self, order_id: str) -> bool:
        from app.services import online_plans

        return self._online(lambda conn, now: online_plans.give_back_order(conn, order_id, now))

    def start_trial(self, business_id: str, *, phone: str = "", upi: str = "", gstin: str = "") -> Dict[str, Any]:
        """The free trial, once for a shop, a phone, a UPI id and a GSTIN. {"ok", "state": started | running | later | waiting | taken, "te", "en"}"""
        from app.services import online_plans

        return self._online(lambda conn, now: online_plans.start_trial(conn, business_id, now, phone=phone, upi=upi, gstin=gstin))

    def allow(self, business_id: str, kind: str, ref: str, *, n: int = 1, credits: Any = None,
              done: bool = False) -> Dict[str, Any]:
        """One use of ``kind`` by the shop. OFF = yes, nothing written. ``done`` = it already happened (a bill made by
        voice, maybe with no net): it is counted and never refused. The same ``ref`` is one use however often it comes."""
        if kind not in KINDS or n <= 0:
            raise PlanError(400, "plan_kind", "Unknown feature.", "ఈ ఫీచర్ తెలియదు.")
        key = f"{business_id}:{kind}:{ref}"
        conn = self._connect()
        try:
            from app.services import online_plans

            if not self._checks(conn, business_id) and not (kind == "camera" and online_plans.camera_counts(conn, business_id, self.clock())):
                return {"ok": True, "source": "off"}
            conn.execute("BEGIN IMMEDIATE")
            before = conn.execute("SELECT source FROM shop_plan_uses WHERE ref = ?", (key,)).fetchone()
            if before:
                conn.execute("COMMIT")
                return {"ok": True, "source": before[0], "repeat": True}
            found = self._source(conn, business_id, kind, n)
            if found:
                self._write(conn, found[1], business_id, kind, n, found[0], key)
                conn.execute("COMMIT")
                return {"ok": True, "source": found[0]}
            if not needs_a_plan(kind):
                conn.execute("COMMIT")
                return {"ok": True, "source": "off"}
            go_on, owner = self._go_on(conn, business_id), self._owner(conn, business_id)
            conn.execute("COMMIT")
        finally:
            conn.close()
        if go_on and credits is not None and kind in GO_ON_PAISE and owner and credits.can_spend(owner, GO_ON_PAISE[kind] * n):
            from app.services.ai_credits import CreditsError

            try:
                credits.spend(owner, GO_ON_PAISE[kind] * n, f"shopplan:{key}", feature=f"shop_{kind}", note=KINDS[kind][0])
                with closing(self._connect()) as conn:
                    self._write(conn, "", business_id, kind, n, "credits", key)
                return {"ok": True, "source": "credits"}
            except CreditsError:
                pass
        if done:
            with closing(self._connect()) as conn:
                self._write(conn, "", business_id, kind, n, "over", key)
            return {"ok": True, "source": "over", "over": True}
        raise self.over(kind)

    @staticmethod
    def over(kind: str) -> PlanError:
        en, te = KINDS[kind]
        by_hand = kind in ("voice", "photo")
        return PlanError(402, "PLAN_LIMIT",
                         f"{en}: your plan's share is used up." + (" Typing is always free." if by_hand else ""),
                         f"{te}: మీ ప్లాన్‌లో ఉన్నవి అయిపోయాయి." + (" టైప్ చేస్తే ఎప్పుడూ ఫ్రీ." if by_hand else ""), kind=kind)

    def _write(self, conn: sqlite3.Connection, term_id: str, business_id: str, kind: str, n: int, source: str,
               key: str) -> None:
        conn.execute("INSERT OR IGNORE INTO shop_plan_uses(term_id, business_id, kind, n, source, ref, created_at)"
                     " VALUES(?, ?, ?, ?, ?, ?, ?)", (term_id, business_id, kind, n, source, key, self.clock().isoformat()))

    def give_back(self, business_id: str, kind: str, ref: str, *, credits: Any = None) -> None:
        """Nothing came out of it: the use (or the credits) goes back."""
        key = f"{business_id}:{kind}:{ref}"
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT source FROM shop_plan_uses WHERE ref = ?", (key,)).fetchone()
            if not row:
                return
            conn.execute("DELETE FROM shop_plan_uses WHERE ref = ?", (key,))
            owner = self._owner(conn, business_id)
        if row[0] == "credits" and credits is not None:
            credits.release(owner, f"shopplan:{key}")

    def set_go_on(self, business_id: str, user: str, on: bool) -> None:
        with closing(self._connect()) as conn:
            self._owner_only(conn, business_id, user)
            conn.execute("INSERT INTO shop_plan_prefs(business_id, go_on) VALUES(?, ?) ON CONFLICT(business_id) DO UPDATE SET"
                         " go_on = excluded.go_on", (business_id, 1 if on else 0))

    def _owner_only(self, conn: sqlite3.Connection, business_id: str, user: str) -> None:
        owner = self._owner(conn, business_id)
        if not owner:
            raise PlanError(404, "business", "Business not found.", "ఈ వ్యాపారం దొరకలేదు.")
        if owner != user:
            raise PlanError(403, "owner_only", "Only the shop's owner can do this.", "ఇది షాపు ఓనర్ మాత్రమే చేయగలరు.")

    def add_shop(self, business_id: str, user: str, other_id: str) -> None:
        """Diamond: one more shop of the same owner under the running plan (or trial)."""
        with closing(self._connect()) as conn:
            self._owner_only(conn, business_id, user)
            self._owner_only(conn, other_id, user)
            conn.execute("BEGIN IMMEDIATE")
            for term in self._terms(conn, business_id, later=True):
                shops = [r[0] for r in conn.execute("SELECT business_id FROM shop_plan_shops WHERE term_id = ?", (term["id"],))]
                if other_id in shops:
                    conn.execute("COMMIT")
                    return
                if len(shops) < spec_of(term)["shops"]:
                    conn.execute("INSERT INTO shop_plan_shops(term_id, business_id) VALUES(?, ?)", (term["id"], other_id))
                    conn.execute("COMMIT")
                    return
            conn.execute("COMMIT")
        raise PlanError(409, "shops_full", "This plan has no room for one more shop.",
                        "ఈ ప్లాన్‌లో ఇంకో షాపుకి చోటు లేదు.")

    # ------------------------------------------------------------ buying
    def _unused(self, conn: sqlite3.Connection, term: sqlite3.Row) -> int:
        """What is left of a paid plan, in paise: the smallest share left of its days, voice, photos, orders and credits."""
        from app.services import online_plans

        now = self.clock()
        starts, ends = datetime.fromisoformat(term["starts_at"]), datetime.fromisoformat(term["ends_at"])
        share = min(1.0, max(0.0, (ends - max(now, starts)).total_seconds() / (TERM_DAYS * 86400)))
        spec = spec_of(term)
        for kind, limit in spec["limits"].items():
            if limit > 0:
                share = min(share, max(0.0, 1 - _used(conn, term["id"], kind) / limit))
        if spec.get("orders"):
            share = min(share, max(0.0, 1 - online_plans.used(conn, term["id"]) / spec["orders"]))
        left, given = self._credits_left(conn, term["id"])
        if given:
            share = min(share, left / given)
        return int(math.floor(int(term["price_paise"]) * share / 100) * 100)

    def price_for(self, business_id: str, user: str, code: str, price_paise: int, *, mode: str) -> Dict[str, Any]:
        """What this owner pays for ``code`` now. Raises when it cannot be bought."""
        from app.services import online_plans

        spec = BY_CODE.get(code)
        if spec is None or not spec["price"]:
            raise PlanError(404, "UNKNOWN_PLAN", "This plan does not exist.", "ఈ ప్లాన్ లేదు.")
        with closing(self._connect()) as conn:
            self._owner_only(conn, business_id, user)
            if code in PUT_AWAY:  # a payment already begun still starts its plan (``start``)
                raise PlanError(409, "PLAN_PUT_AWAY", "This plan is not sold any more.", "ఈ ప్లాన్ ఇప్పుడు అమ్మకంలో లేదు.")
            if not plans_shown(conn) or code in self._settings(conn)["soon"] or (spec["family"] != "shop" and online_plans.boxes(conn)["state"] == "off"):
                raise PlanError(409, "PLAN_SOON", "This plan opens soon.", "ఈ ప్లాన్ త్వరలో తెరుస్తాం.")
            if spec["kind"] == "trial":
                if conn.execute("SELECT 1 FROM shop_plan_terms t JOIN shop_plan_shops s ON s.term_id = t.id WHERE"
                                " s.business_id = ? AND t.code = ? AND t.mode = ?",
                                (business_id, code, mode)).fetchone() or not self._first_shop(conn, business_id):
                    raise PlanError(409, "TRIAL_TAKEN", "This shop has already used this trial.", "ఈ షాపు ఈ ట్రయల్ వాడేసింది.")
                return {"price_paise": price_paise, "trial_off_paise": 0, "plan_off_paise": 0, "starts_after": None,
                        "snap": snapshot(conn, code, price_paise)}
            if spec.get("needs") and not any(t["code"] == spec["needs"] for t in self._terms(conn, business_id)):
                raise PlanError(409, "ADDON_NEEDS_PLAN", "This goes with the smallest online plan; the bigger ones already include it.",
                                "ఇది చిన్న ఆన్‌లైన్ ప్లాన్‌తో మాత్రమే; పెద్ద ప్లాన్‌లలో ఇది ఉంటుంది.")
            mine = [t for t in self._family(conn, business_id, spec["family"]) if t["mode"] == mode]
            up = bool(mine) and all(RANK[t["code"]] < RANK[code] for t in mine)
            plan_off = sum(self._unused(conn, t) for t in mine) if up else 0
            trial = conn.execute(
                "SELECT t.price_paise FROM shop_plan_terms t JOIN shop_plan_shops s ON s.term_id = t.id WHERE s.business_id = ?"
                " AND t.kind = 'trial' AND t.mode = ? AND t.status != 'REFUNDED' AND t.code IN (SELECT value FROM json_each(?))",
                (business_id, mode, json.dumps([x["code"] for x in TRIALS if x["plan"] == code]))).fetchone()
            spent = conn.execute("SELECT 1 FROM shop_plan_carts c JOIN shop_plan_terms t ON t.purchase_id = c.purchase_id WHERE"
                                 " c.business_id = ? AND c.trial_off_paise > 0 AND t.code = ? AND t.mode = ? AND"
                                 " t.status != 'REFUNDED'", (business_id, code, mode)).fetchone()
            trial_off = int(trial[0]) if trial and not spent else 0
            return {"price_paise": max(100, price_paise - trial_off - plan_off), "trial_off_paise": trial_off,
                    "plan_off_paise": plan_off, "snap": snapshot(conn, code, price_paise),
                    "starts_after": max(t["ends_at"] for t in mine) if mine and not up else None}

    def note_cart(self, purchase_id: str, business_id: str, quote: Dict[str, Any]) -> None:
        with closing(self._connect()) as conn:
            conn.execute("INSERT OR REPLACE INTO shop_plan_carts(purchase_id, business_id, trial_off_paise, plan_off_paise, snap)"
                         " VALUES(?, ?, ?, ?, ?)", (purchase_id, business_id, quote["trial_off_paise"], quote["plan_off_paise"],
                                                    json.dumps(quote["snap"]) if quote.get("snap") else ""))

    def purchases(self, business_id: str) -> List[str]:
        """The payments made for this shop's plans, the newest first."""
        with closing(self._connect()) as conn:
            return [r[0] for r in conn.execute("SELECT purchase_id FROM shop_plan_carts WHERE business_id = ? ORDER BY rowid DESC LIMIT 24", (business_id,))]

    def _family(self, conn: sqlite3.Connection, business_id: str, family: str) -> List[sqlite3.Row]:
        """The paid plans of one family, running or paid ahead."""
        return [t for t in self._terms(conn, business_id, later=True) if t["kind"] == "plan" and BY_CODE[t["code"]]["family"] == family]

    def start(self, *, purchase_id: str, user: str, code: str, mode: str, price_paise: int) -> Dict[str, Any]:
        """The gateway says PAID: the term begins (once per purchase), with its own credits."""
        spec = BY_CODE[code]
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            old = conn.execute("SELECT * FROM shop_plan_terms WHERE purchase_id = ?", (purchase_id,)).fetchone()
            if old:
                conn.execute("COMMIT")
                return dict(old)
            cart = conn.execute("SELECT business_id, trial_off_paise, snap FROM shop_plan_carts WHERE purchase_id = ?", (purchase_id,)).fetchone()
            if not cart:
                conn.execute("COMMIT")
                raise PlanError(409, "no_cart", "The shop of this purchase is not known.", "ఈ కొనుగోలు ఏ షాపుకో తెలియలేదు.")
            business_id, now = cart[0], self.clock()
            snap = json.loads(cart["snap"] or "{}") or snapshot(conn, code, price_paise)
            spec, price_paise = {**spec, **snap}, snap["price_paise"]
            term_id, starts, shops = f"spt_{uuid.uuid4().hex[:16]}", now, [business_id]
            if spec["kind"] == "plan":
                mine = [t for t in self._family(conn, business_id, spec["family"]) if t["mode"] == mode]
                if mine and all(RANK[t["code"]] < RANK[code] for t in mine):
                    for t in mine:
                        conn.execute("UPDATE shop_plan_terms SET status = 'REPLACED', replaced_by = ? WHERE id = ?",
                                     (term_id, t["id"]))
                elif mine:
                    last = max(mine, key=lambda t: t["ends_at"])
                    starts = datetime.fromisoformat(last["ends_at"])
                    if last["code"] == code:  # a renewed Diamond keeps its shops
                        shops = [r[0] for r in conn.execute("SELECT business_id FROM shop_plan_shops WHERE term_id = ?",
                                                            (last["id"],))]
            ends = (starts + timedelta(days=TERM_DAYS)).isoformat() if spec["kind"] == "plan" else None
            conn.execute("INSERT INTO shop_plan_terms(id, owner_user_id, code, kind, mode, starts_at, ends_at, purchase_id, price_paise,"
                         " status, created_at, snap) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, 'ACTIVE', ?, ?)",
                         (term_id, user, code, spec["kind"], mode, starts.isoformat(), ends, purchase_id,
                          max(0, price_paise - int(cart[1])),
                          now.isoformat(), json.dumps(snap)))
            conn.executemany("INSERT INTO shop_plan_shops(term_id, business_id) VALUES(?, ?)", [(term_id, b) for b in shops])
            if spec.get("credits_paise"):
                conn.execute("INSERT OR IGNORE INTO ai_credit_ledger(user_id, mode, delta_paise, kind, feature, ref, note,"
                             " created_at) VALUES(?, ?, ?, 'plan', '', ?, ?, ?)",
                             (user, plan_mode(term_id), spec["credits_paise"], f"plan:{purchase_id}", spec["name"], now.isoformat()))
            conn.execute("COMMIT")
            return {"id": term_id, "code": code, "business_id": business_id, "starts_at": starts.isoformat(), "ends_at": ends}
        except sqlite3.Error:
            if conn.in_transaction:
                conn.execute("ROLLBACK")
            raise
        finally:
            conn.close()

    def refund(self, purchase_id: str) -> None:
        """Money given back: the term ends and a plan it had replaced runs on."""
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT id, code FROM shop_plan_terms WHERE purchase_id = ? AND status != 'REFUNDED'",
                               (purchase_id,)).fetchone()
            if not row:
                return
            conn.execute("BEGIN IMMEDIATE")
            conn.execute("UPDATE shop_plan_terms SET status = 'REFUNDED' WHERE id = ?", (row[0],))
            conn.execute("UPDATE shop_plan_terms SET status = 'ACTIVE', replaced_by = '' WHERE replaced_by = ? AND"
                         " status = 'REPLACED'", (row[0],))
            shops = [r[0] for r in conn.execute("SELECT business_id FROM shop_plan_shops WHERE term_id = ?", (row[0],))]
            later = self._family(conn, shops[0], BY_CODE[row["code"]]["family"]) if shops else []
            now = self.clock()
            if later and all(t["starts_at"] > now.isoformat() for t in later):  # a month paid ahead begins now
                at = now
                for t in later:
                    end = at + timedelta(days=TERM_DAYS)
                    conn.execute("UPDATE shop_plan_terms SET starts_at = ?, ends_at = ? WHERE id = ?",
                                 (at.isoformat(), end.isoformat(), t["id"]))
                    at = end
            conn.execute("COMMIT")

    # ------------------------------------------------------------ staff
    def counts(self) -> Dict[str, Any]:
        at = self.clock().isoformat()
        with closing(self._connect()) as conn:
            terms = [dict(r) for r in conn.execute(
                "SELECT code, mode, COUNT(*) AS n, SUM(price_paise) AS paise FROM shop_plan_terms WHERE status = 'ACTIVE' AND"
                " (ends_at IS NULL OR ends_at > ?) GROUP BY code, mode ORDER BY code", (at,))]
            uses = [dict(r) for r in conn.execute(
                "SELECT kind, source, COUNT(DISTINCT business_id) AS shops, SUM(n) AS n FROM shop_plan_uses WHERE created_at >= ?"
                " GROUP BY kind, source ORDER BY kind", ((self.clock() - timedelta(days=30)).isoformat(),))]
        return {"terms": terms, "uses_30_days": uses}
