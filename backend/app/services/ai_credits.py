"""ASKODOX AI Credits -- optional pay-as-you-go for the AI assistant (owner decision 2026-10-27).

Not a wallet: credits are ASKODOX's own prepaid service units. They are spent only on ASKODOX AI features, are never
transferable to another user, never paid out as cash and never used for buyer <-> seller payments (those always go
person to person; see payment_methods.py). Rupee values are shown so the user understands the balance.

* Packs = ``growth_plans`` rows with audience ``ai_credits`` (seeded ONCE, INACTIVE; staff set price / credits /
  on-sale in Growth -> Plans). Bought through the ONE billing flow (billing.py, Razorpay / Cashfree). Credits are added
  ONLY by ``billing.on_payment`` after the gateway confirms PAID -- never because the app says so.
* TEST gateway (sandbox money, billing testers only): credits land in the separate ``test`` balance, labelled TEST, so
  the whole flow can be rehearsed. LIVE credits only after every owner approval (billing.eligibility).
* Ledger ``ai_credit_ledger`` is append-only; every row has a UNIQUE ``ref`` (idempotent: a repeated webhook / retried
  request can never add or deduct twice). Balance = SUM(delta) per user + mode.
* Charging is OFF until staff switch it on and set per-feature rates (paise per use) after checking real costs;
  ``free_per_day`` uses per feature stay free. A charge is RESERVED before the AI call (atomic: never below zero, no
  double spend under concurrency) and released if the AI call produced nothing.
* Refund of a pack (gateway REFUNDED) deducts the pack's credits again (the balance may go negative; spending then
  stops until the next recharge) -- recorded, never hidden.
* CREDITS ARE SHOWN x10 (owner 2026-12-16): Rs 1 = 10 credits (Rs 100 -> 1,000), always next to the rupee price.
  New plan the same day: typing free (chat rate 0), no daily rupee part, first recharge +50%, no daily 10%.
* AI PLAN (owner 2026-11-26, every number a Command Center setting, ``plan``): every signed-in person gets
  ``daily_free_paise`` of AI use each INDIA day (use it or lose it at midnight IST; ``daily_free_days`` 0 = for ever,
  N = the person's first N days); a use takes the day's free part FIRST, then the pack. The account's FIRST recharge
  gets ``first_bonus_pct`` extra (100 = double, once for ever, a refund never brings it back); after that the first
  recharge of each India day gets ``daily_bonus_pct`` extra and later recharges that day are 1:1. A friend joining
  refills the day's free part once a day. People who paid have no other limit. The free part lives in the ledger as
  mode ``free`` rows (never a balance: only today's rows count).
"""
from __future__ import annotations

import json
import sqlite3
from contextlib import closing
from datetime import datetime, time, timedelta, timezone
from typing import Any, Dict, List, Optional

from app.services import shop_free_core, shop_plans

AUDIENCE = "ai_credits"
FEATURES = ("chat", "reasoning", "voice", "web_search", "image", "radio", "video_study", "shop_message",
            "auto_dub", "skill_run", "photo_read", "pet_video")
# pet_video (owner 2026-12-17): one AI video of the person's own pet. The engine bills ASKODOX per second, so it is never sold
# under the floor below, even when staff left the rate at 0.
# (shop plans, owner 2026-12-16: a plan's own credits sit in the same ledger under the mode "plan:<term>"; a shop's voice
# bill / photo after its limit is a ``spend`` with the feature shop_voice / shop_photo, only on the owner's "go on".)
# photo_read (owner 2026-12-16): the AI only READS a photo (bill, notes, count, shelf, camera still). ``image`` = a
# picture or reel is MADE. They cost very different money, so they never share one rate.
# skill_run (owner 2026-12-04, Skill Engine): ONE run of a skill ASKODOX made for the person that reads the web, uses AI
# or runs a code tool. Making the skill is free (ASKODOX pays); only its runs are charged, free until staff set a rate.
# auto_dub (owner 2026-12-04): rate = paise PER VIDEO MINUTE of an Auto Dub video, taken when the person taps Dub
# (never shown before the tap, only in the credits history). Staff set it above the real cost.
# video_study (owner 2026-11-27): the uploader's one-time AI study of their own ASKODOX video. Free (rate 0) until
# staff set a rate; a viewer never pays for it.
# shop_message (owner 2026-11-27): ONE automatic message ASKODOX sends for a shop -- a bill or a baaki reminder -- when
# the shop OWNER switched "send by itself" on. The owner's own manual sending (his WhatsApp, one tap) stays free for
# ever. One price per message (staff set it; Meta's charge, when there is one, is part of it). While charging is ON a
# message never costs less than MIN_RATE_PAISE, even when staff left the rate at 0.
MIN_RATE_PAISE = {"shop_message": 5, "pet_video": 4500}
# Costly to ASKODOX per use: never given by "free uses a day", never for less than the whole price.
FULL_PRICE = frozenset({"pet_video"})
# Owner 2026-11-23: the shop's everyday tools (payment voice, quick bill, dues, sales reports) are free for ever --
# they are never a credits feature, never carry a rate, and a reserve for one always answers free.
assert not set(FEATURES) & set(shop_free_core.keys()), "a free-forever shop tool can never be an AI Credits feature"
MODES = ("live", "test")
FREE_MODE = "free"  # the day's free part: ledger rows only, never added to a balance
IST = timezone(timedelta(hours=5, minutes=30))
CREDITS_PER_RUPEE = 10  # owner 2026-12-16: Rs 100 is SHOWN as 1,000 credits; the ledger itself stays in paise
# Owner 2026-12-16: typing is free everywhere (chat 0), big jobs / made pictures / the ASKODOX voice are paid.
RATE_DEFAULTS: Dict[str, int] = {"reasoning": 750, "voice": 200, "image": 1000}
PLAN_VERSION = 2  # settings saved before 2026-12-16 take the new plan + these rates once; ``charging`` is never touched
PLAN_DEFAULTS: Dict[str, Any] = {  # owner 2026-11-26; staff change them in Command Center -> AI ప్లాన్
    "daily_free_paise": 0,  # typed use is free by itself (rate 0), so no daily rupee part any more
    "daily_free_days": 0,  # 0 = for ever; N = only a person's first N days
    "first_bonus_pct": 50,  # the account's first recharge: 1,000 -> 1,500 credits
    "daily_bonus_pct": 0,  # removed by the owner 2026-12-16
    "friend_refill": True,  # a friend joined -> the day's free part is full again (once a day)
    "play_fee_pct": 15,  # ESTIMATE only: the store's share of a recharge made through Play billing
}
PLAN_LIMITS = {"daily_free_paise": 1_000_00, "daily_free_days": 3650, "first_bonus_pct": 500, "daily_bonus_pct": 100,
               "play_fee_pct": 50}
PACKS = [  # owner 2026-12-16: 100 -> 1,000, 250 -> 2,500, 500 -> 5,000 credits (``credits`` is stored in rupees)
    {"code": "ai_credits_100", "name": "1,000 AI Credits", "price": 100.0},
    {"code": "ai_credits_250", "name": "2,500 AI Credits", "price": 250.0},
    {"code": "ai_credits_500", "name": "5,000 AI Credits", "price": 500.0},
]
DEFAULT_SETTINGS: Dict[str, Any] = {
    "charging": False,  # nothing is ever deducted until staff turn this on
    "rates_paise": {f: RATE_DEFAULTS.get(f, 0) for f in FEATURES},
    "free_per_day": {f: 0 for f in FEATURES},
    # Trial meter (owner 2026-11-24): each signed-in user sees what their AI use WOULD cost (ai_usage_meter.user_usage)
    # while nothing is deducted. Independent of ``charging``. ON by default.
    "show_usage": True,
}
MAX_RATE_PAISE = 100_00  # ₹100 per use is far above any real cost; guards a typo
SCHEMA = [
    "CREATE TABLE IF NOT EXISTS ai_credit_ledger (id INTEGER PRIMARY KEY AUTOINCREMENT, user_id TEXT NOT NULL,"
    " mode TEXT NOT NULL, delta_paise INTEGER NOT NULL, kind TEXT NOT NULL, feature TEXT NOT NULL DEFAULT '',"
    " ref TEXT NOT NULL UNIQUE, note TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_ai_credit_ledger_user ON ai_credit_ledger(user_id, mode)",
    "CREATE TABLE IF NOT EXISTS ai_credit_settings (id INTEGER PRIMARY KEY CHECK (id = 1), data TEXT NOT NULL,"
    " updated_by TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS ai_credit_first_day (user_id TEXT PRIMARY KEY, day TEXT NOT NULL)",
]


class CreditsError(Exception):
    def __init__(self, code: str, status: int = 409, detail: Optional[Dict[str, Any]] = None) -> None:
        super().__init__(code)
        self.code, self.status, self.detail = code, status, detail or {}


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _plan_of(data: Any) -> Dict[str, Any]:
    data = data if isinstance(data, dict) else {}
    return {key: (bool(data.get(key, default)) if isinstance(default, bool) else int(data.get(key, default)))
            for key, default in PLAN_DEFAULTS.items()}


def _percent(part: int, whole: int) -> int:
    return max(0, min(100, round(100 * part / whole))) if whole > 0 else 0


def seed_packs(growth: Any) -> None:
    """Store the proposed packs ONCE, INACTIVE; a staff edit is never overwritten."""
    for pack in PACKS:
        if growth.plan(pack["code"]) is None:
            growth.upsert_plan(pack["code"], name=pack["name"], audience=AUDIENCE, price=pack["price"], period_days=0,
                               credits=pack["price"], entitlements={"ai_credits": True}, active=False)


def to_credits(paise: int) -> float:
    """Ledger paise -> the credits people see (5 paise = 0.5 credit)."""
    credits = paise * CREDITS_PER_RUPEE / 100
    return int(credits) if credits == int(credits) else round(credits, 1)


def on_show(plan: Dict[str, Any]) -> bool:
    """Today's packs, plus any pack staff really put on sale (the old 200 / 300 / 1000 rows stay hidden)."""
    return plan["code"] in {p["code"] for p in PACKS} or bool(plan.get("active"))


def pack_credits_paise(plan: Dict[str, Any]) -> int:
    credits = float(plan.get("credits") or 0) or float(plan.get("price") or 0)
    return int(round(credits * 100))


class AiCredits:
    def __init__(self, db_path: str, *, clock=_now) -> None:
        self.db_path = db_path
        self.clock = clock
        with closing(sqlite3.connect(db_path)) as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=10, isolation_level=None)
        conn.row_factory = sqlite3.Row
        return conn

    # ---------------------------------------------------------- settings --
    def settings(self) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT data, updated_by, updated_at FROM ai_credit_settings WHERE id = 1").fetchone()
        data = json.loads(row["data"]) if row else {}
        if int(data.get("plan_version", 1)) < PLAN_VERSION:
            data = {**data, "plan": {}, "rates_paise": dict(RATE_DEFAULTS)}
        out = {"charging": bool(data.get("charging", False)),
               "rates_paise": {f: int((data.get("rates_paise") or {}).get(f, 0)) for f in FEATURES},
               "free_per_day": {f: int((data.get("free_per_day") or {}).get(f, 0)) for f in FEATURES},
               "show_usage": bool(data.get("show_usage", DEFAULT_SETTINGS["show_usage"])),
               "plan": _plan_of(data.get("plan"))}
        out["updated_by"] = row["updated_by"] if row else ""
        out["updated_at"] = row["updated_at"] if row else ""
        return out

    def update_settings(self, data: Dict[str, Any], *, actor: str) -> Dict[str, Any]:
        current = self.settings()
        new = {"charging": bool(data.get("charging", current["charging"])),
               "rates_paise": dict(current["rates_paise"]), "free_per_day": dict(current["free_per_day"]),
               "show_usage": bool(data.get("show_usage", current["show_usage"])),
               "plan": dict(current["plan"]), "plan_version": PLAN_VERSION}
        for key, value in (data.get("plan") or {}).items():
            if key not in PLAN_DEFAULTS:
                raise CreditsError("unknown_plan_field", 400, {"field": key})
            if isinstance(PLAN_DEFAULTS[key], bool):
                new["plan"][key] = bool(value)
                continue
            number = int(value if value not in (None, "") else 0)  # an empty box = 0 (for the days: for ever)
            if number < 0 or number > PLAN_LIMITS[key]:
                raise CreditsError("out_of_range", 400, {"field": f"plan.{key}", "max": PLAN_LIMITS[key]})
            new["plan"][key] = number
        for key, limit in (("rates_paise", MAX_RATE_PAISE), ("free_per_day", 10_000)):
            for feature, value in (data.get(key) or {}).items():
                if shop_free_core.is_free(feature):
                    raise CreditsError("free_forever", 400, {"feature": feature})
                if feature not in FEATURES:
                    raise CreditsError("unknown_feature", 400, {"feature": feature})
                number = int(value)
                if number < 0 or number > limit:
                    raise CreditsError("out_of_range", 400, {"field": f"{key}.{feature}", "max": limit})
                new[key][feature] = number
        if new["charging"] and not any(new["rates_paise"].values()):
            raise CreditsError("no_rates", 400)
        with closing(self._connect()) as conn:
            conn.execute("INSERT INTO ai_credit_settings(id, data, updated_by, updated_at) VALUES(1, ?, ?, ?)"
                         " ON CONFLICT(id) DO UPDATE SET data = excluded.data, updated_by = excluded.updated_by,"
                         " updated_at = excluded.updated_at", (json.dumps(new), actor, self.clock().isoformat()))
        return self.settings()

    # ------------------------------------------------------------ ledger --
    def _insert(self, conn: sqlite3.Connection, user_id: str, mode: str, delta: int, kind: str, ref: str, *,
                feature: str = "", note: str = "") -> bool:
        try:
            conn.execute("INSERT INTO ai_credit_ledger(user_id, mode, delta_paise, kind, feature, ref, note, created_at)"
                         " VALUES(?,?,?,?,?,?,?,?)",
                         (user_id, mode, int(delta), kind, feature, ref, note[:200], self.clock().isoformat()))
            return True
        except sqlite3.IntegrityError:
            return False  # same ref already recorded: idempotent

    @staticmethod
    def _balance(conn: sqlite3.Connection, user_id: str, mode: str) -> int:
        return int(conn.execute("SELECT COALESCE(SUM(delta_paise), 0) FROM ai_credit_ledger WHERE user_id = ? AND"
                                " mode = ?", (user_id, mode)).fetchone()[0])

    @classmethod
    def take_live(cls, conn: sqlite3.Connection, user_id: str, paise: int, ref: str, *, feature: str, note: str, at: str) -> bool:
        """From the RECHARGE only (never plan or TEST credits), also while AI charging is OFF: an online order over the plan.
        In the caller's transaction, all or nothing, once per ``ref``."""
        if conn.execute("SELECT 1 FROM ai_credit_ledger WHERE ref = ?", (f"take:{ref}",)).fetchone():
            return True
        if cls._balance(conn, user_id, "live") < paise:
            return False
        conn.execute("INSERT INTO ai_credit_ledger(user_id, mode, delta_paise, kind, feature, ref, note, created_at) VALUES(?,'live',?,'usage',?,?,?,?)",
                     (user_id, -int(paise), feature, f"take:{ref}", note[:200], at))
        return True

    @staticmethod
    def give_live(conn: sqlite3.Connection, user_id: str, paise: int, ref: str, *, feature: str, note: str, at: str) -> None:
        """What ``take_live`` took goes back, once."""
        conn.execute("INSERT OR IGNORE INTO ai_credit_ledger(user_id, mode, delta_paise, kind, feature, ref, note, created_at) VALUES(?,'live',?,'release',?,?,?,?)",
                     (user_id, int(paise), feature, f"giveback:{ref}", note[:200], at))

    def balance(self, user_id: str) -> Dict[str, int]:
        with closing(self._connect()) as conn:
            return {m: self._balance(conn, user_id, m) for m in MODES}

    def topup(self, user_id: str, *, paise: int, purchase_id: str, mode: str) -> bool:
        """Called ONLY from billing.on_payment after a gateway-confirmed PAID. True when newly added. The plan's
        extra (first recharge / first of the day) is added in the same transaction as its own ``bonus`` row."""
        if mode not in MODES or paise <= 0:
            raise CreditsError("bad_topup", 400)
        plan = self.settings()["plan"]
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            pct, why = self._bonus_now(conn, user_id, mode, plan)
            added = self._insert(conn, user_id, mode, paise, "topup", f"topup:{purchase_id}",
                                 note=f"purchase {purchase_id}")
            if added and pct > 0:
                self._insert(conn, user_id, mode, paise * pct // 100, "bonus", f"bonus:{purchase_id}", note=why)
            if added and mode == "live":  # online orders over the plan that were not paid yet: taken first (owner 2026-12-26)
                from app.services import online_plans

                online_plans.collect_owed(conn, user_id, self.clock())
            conn.execute("COMMIT")
            return added
        finally:
            conn.close()

    def _bonus_now(self, conn: sqlite3.Connection, user_id: str, mode: str, plan: Dict[str, Any]) -> tuple:
        """(percent, reason) the NEXT recharge would get. A refunded recharge still counts as made (no second double)."""
        ever = int(conn.execute("SELECT COUNT(*) FROM ai_credit_ledger WHERE user_id = ? AND mode = ? AND kind ="
                                " 'topup'", (user_id, mode)).fetchone()[0])
        if ever == 0:
            return int(plan["first_bonus_pct"]), "first_recharge"
        if int(plan["daily_bonus_pct"]) <= 0:
            return 0, "none"
        today = int(conn.execute("SELECT COUNT(*) FROM ai_credit_ledger WHERE user_id = ? AND mode = ? AND kind ="
                                 " 'topup' AND created_at >= ?", (user_id, mode, self._day_start())).fetchone()[0])
        return (int(plan["daily_bonus_pct"]), "daily_first") if today == 0 else (0, "used_today")

    def reverse_topup(self, user_id: str, *, purchase_id: str) -> bool:
        """Gateway REFUNDED: take the pack's credits back (once), and the extra that came with it."""
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT mode, delta_paise FROM ai_credit_ledger WHERE ref = ?",
                               (f"topup:{purchase_id}",)).fetchone()
            if not row:
                return False
            done = self._insert(conn, user_id, row["mode"], -int(row["delta_paise"]), "refund",
                                f"refund:{purchase_id}", note=f"purchase {purchase_id} refunded")
            bonus = conn.execute("SELECT delta_paise FROM ai_credit_ledger WHERE ref = ?",
                                 (f"bonus:{purchase_id}",)).fetchone()
            if done and bonus:
                self._insert(conn, user_id, row["mode"], -int(bonus["delta_paise"]), "refund",
                             f"refundbonus:{purchase_id}", note=f"extra of purchase {purchase_id} taken back")
            return done

    # ------------------------------------------------------ the day's free --
    def _today(self):
        return self.clock().astimezone(IST).date()

    def _day_start(self, day=None) -> str:
        """The India day's first moment, as the UTC text the ledger stores (rows compare as text)."""
        return datetime.combine(day or self._today(), time.min, IST).astimezone(timezone.utc).isoformat()

    def _free(self, conn: sqlite3.Connection, user_id: str, plan: Dict[str, Any]) -> Dict[str, int]:
        """Today's free part: {total, left, used}. Yesterday's rows never count (use it or lose it)."""
        total = int(plan["daily_free_paise"])
        today = self._today()
        if conn.execute("SELECT 1 FROM ai_credit_first_day WHERE user_id = ?", (user_id,)).fetchone() is None:  # once in a life
            conn.execute("INSERT OR IGNORE INTO ai_credit_first_day(user_id, day) VALUES(?, ?)", (user_id, today.isoformat()))
        days = int(plan["daily_free_days"])
        if total > 0 and days > 0:
            first = conn.execute("SELECT day FROM ai_credit_first_day WHERE user_id = ?", (user_id,)).fetchone()[0]
            if (today - datetime.fromisoformat(first).date()).days >= days:
                total = 0
        if total <= 0:
            return {"total": 0, "left": 0, "used": 0}
        moved = int(conn.execute("SELECT COALESCE(SUM(delta_paise), 0) FROM ai_credit_ledger WHERE user_id = ? AND"
                                 " mode = ? AND created_at >= ?", (user_id, FREE_MODE, self._day_start())).fetchone()[0])
        left = max(0, min(total, total + moved))
        return {"total": total, "left": left, "used": total - left}

    def friend_joined(self, user_id: str) -> bool:
        """A friend this person invited joined: today's free part is full again -- once per India day."""
        settings = self.settings()
        if not settings["plan"]["friend_refill"]:
            return False
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            free = self._free(conn, user_id, settings["plan"])
            done = free["total"] > 0 and self._insert(conn, user_id, FREE_MODE, free["used"], "refill",
                                                      f"refill:{user_id}:{self._today().isoformat()}", note="friend joined")
            conn.execute("COMMIT")
            return bool(done)
        finally:
            conn.close()

    def _used_today(self, conn: sqlite3.Connection, user_id: str, feature: str) -> int:
        return int(conn.execute("SELECT COUNT(*) FROM ai_credit_ledger WHERE user_id = ? AND feature = ? AND kind IN"
                                " ('usage', 'free') AND ref LIKE 'use:%' AND created_at >= ?",
                                (user_id, feature, self._day_start())).fetchone()[0])

    def price(self, feature: str) -> int:
        """What ONE use of this feature costs right now, in paise: 0 while charging is OFF or the tool is free."""
        if shop_free_core.is_free(feature) or feature not in FEATURES:
            return 0
        settings = self.settings()
        if not settings["charging"]:
            return 0
        return max(int(settings["rates_paise"][feature]), MIN_RATE_PAISE.get(feature, 0))

    def _pots(self, conn: sqlite3.Connection, user_id: str, need: int, business_id: str) -> Optional[List[tuple]]:
        """Who pays ``need`` paise: [(user, mode, paise)...], or None. A running shop plan's credits first (they end with
        the month), then the recharge; TEST money only by itself. Shop work is paid by the plan of the shop's OWNER."""
        payer = (shop_plans.shop_owner(conn, business_id) or user_id) if business_id else user_id
        parts, rest = [], need
        for mode in shop_plans.running_plan_modes(conn, payer, self.clock(), business_id):
            take = min(rest, max(0, self._balance(conn, payer, mode)))
            if take:
                parts.append((payer, mode, take))
                rest -= take
        if rest == 0:
            return parts
        who = payer if parts else user_id  # no plan runs: the person who does it pays, as before
        if self._balance(conn, who, "live") >= rest:
            return parts + [(who, "live", rest)]
        return [(user_id, "test", need)] if self._balance(conn, user_id, "test") >= need else None

    def _pay(self, conn: sqlite3.Connection, parts: List[tuple], ref: str, *, feature: str, note: str = "") -> str:
        """The charge as ledger rows: the last pot is the ``use:`` row, any before it are ``usepart<i>:`` rows."""
        for i, (who, mode, paise) in enumerate(parts[:-1]):
            self._insert(conn, who, mode, -paise, "usage", f"usepart{i}:{ref}", feature=feature, note=note)
        who, mode, paise = parts[-1]
        self._insert(conn, who, mode, -paise, "usage", f"use:{ref}", feature=feature, note=note)
        return mode

    def can_spend(self, user_id: str, paise: int) -> bool:
        """Charging is ON and this person's credits cover it."""
        if not self.settings()["charging"]:
            return False
        with closing(self._connect()) as conn:
            return self._pots(conn, user_id, paise, "") is not None

    def reserve(self, user_id: str, feature: str, ref: str, *, business_id: str = "") -> Dict[str, Any]:
        """Before one AI use. Returns {charged, paise, mode, free}; raises CreditsError('insufficient', 402).
        ``business_id`` = work for that shop: its owner's plan or trial pays first. Atomic (BEGIN IMMEDIATE): two parallel requests can never both spend the last credits."""
        if shop_free_core.is_free(feature):  # payment voice / quick bill / dues / sales reports: free for ever
            return {"charged": False, "reason": "free_forever", "paise": 0}
        if feature not in FEATURES:
            raise CreditsError("unknown_feature", 400)
        settings = self.settings()
        if not settings["charging"]:
            return {"charged": False, "reason": "charging_off", "paise": 0}
        rate = max(int(settings["rates_paise"][feature]), MIN_RATE_PAISE.get(feature, 0))
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            existing = conn.execute("SELECT kind, delta_paise, mode FROM ai_credit_ledger WHERE ref = ?",
                                    (f"use:{ref}",)).fetchone()
            if existing:  # retried request: never charged twice
                conn.execute("COMMIT")
                return {"charged": existing["kind"] == "usage", "paise": -int(existing["delta_paise"]),
                        "mode": existing["mode"], "repeat": True}
            if rate <= 0 or (feature not in FULL_PRICE
                             and self._used_today(conn, user_id, feature) < settings["free_per_day"][feature]):
                self._insert(conn, user_id, "live", 0, "free", f"use:{ref}", feature=feature)
                conn.execute("COMMIT")
                return {"charged": False, "free": True, "paise": 0}
            owner = (shop_plans.shop_owner(conn, business_id) or user_id) if business_id else user_id
            if shop_plans.take_credit_try(conn, owner, feature, ref, 1, self.clock(), business_id):
                self._insert(conn, user_id, "live", 0, "free", f"use:{ref}", feature=feature)
                conn.execute("COMMIT")
                return {"charged": False, "free": True, "paise": 0, "trial": True}
            from_free = min(rate, self._free(conn, user_id, settings["plan"])["left"])  # the day's free FIRST
            rest = rate - from_free
            if rest == 0:
                self._insert(conn, user_id, FREE_MODE, -rate, "usage", f"use:{ref}", feature=feature)
                conn.execute("COMMIT")
                return {"charged": True, "paise": rate, "mode": FREE_MODE, "pack_paise": 0}
            parts = self._pots(conn, user_id, rest, business_id)  # plan, then recharge; TEST credits by themselves
            if parts:
                mode = self._pay(conn, parts, ref, feature=feature)
                if from_free:
                    self._insert(conn, user_id, FREE_MODE, -from_free, "usage", f"usefree:{ref}", feature=feature)
                conn.execute("COMMIT")
                out = {"charged": True, "paise": rate, "mode": mode}
                return {**out, "pack_paise": rest} if from_free else out
            if from_free and feature not in FULL_PRICE:  # the last of today's free part still gives one whole use
                self._insert(conn, user_id, FREE_MODE, -from_free, "usage", f"use:{ref}", feature=feature)
                conn.execute("COMMIT")
                return {"charged": True, "paise": from_free, "mode": FREE_MODE, "pack_paise": 0}
            conn.execute("COMMIT")  # keeps the first-day row
        finally:
            conn.close()
        raise CreditsError("insufficient", 402, {"needed_paise": rate, "balance": self.balance(user_id)})

    def spend(self, user_id: str, paise: int, ref: str, *, feature: str, note: str = "", people: int = 0) -> Dict[str, Any]:
        """One charge of any size (e.g. a notification to N people at a few paise each). Free while charging is OFF;
        atomic like ``reserve``; a repeated ``ref`` is never charged twice. Raises CreditsError('insufficient', 402)."""
        if not self.settings()["charging"] or paise <= 0:
            return {"charged": False, "reason": "charging_off" if paise > 0 else "free", "paise": 0}
        conn = self._connect()
        try:
            conn.execute("BEGIN IMMEDIATE")
            if conn.execute("SELECT 1 FROM ai_credit_ledger WHERE ref = ?", (f"use:{ref}",)).fetchone():
                conn.execute("COMMIT")
                return {"charged": True, "paise": paise, "repeat": True}
            if people and shop_plans.take_credit_try(conn, user_id, feature, ref, people, self.clock()):
                self._insert(conn, user_id, "live", 0, "free", f"use:{ref}", feature=feature, note=note)
                conn.execute("COMMIT")
                return {"charged": False, "free": True, "paise": 0, "trial": True}
            parts = self._pots(conn, user_id, paise, "")
            if parts:
                mode = self._pay(conn, parts, ref, feature=feature, note=note)
                conn.execute("COMMIT")
                return {"charged": True, "paise": paise, "mode": mode}
            conn.execute("ROLLBACK")
        finally:
            conn.close()
        raise CreditsError("insufficient", 402, {"needed_paise": paise, "balance": self.balance(user_id)})

    def refund_unused(self, user_id: str, ref: str, paise: int, *, feature: str) -> bool:
        """Part of a ``spend`` was not used (e.g. fewer phones reached): give that part back, once."""
        if paise <= 0:
            return False
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT mode FROM ai_credit_ledger WHERE ref = ? AND kind = 'usage'",
                               (f"use:{ref}",)).fetchone()
            if not row:
                return False
            return self._insert(conn, user_id, row["mode"], paise, "release", f"release:{ref}", feature=feature,
                                note="not delivered")

    def release(self, user_id: str, ref: str) -> bool:
        """The AI call produced nothing: give the reserved charge back (once)."""
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT user_id, mode, delta_paise, feature, kind FROM ai_credit_ledger WHERE ref = ?",
                               (f"use:{ref}",)).fetchone()
            if row and row["kind"] == "free":
                return shop_plans.give_back_credit_try(conn, ref)  # a trial's try goes back (False = it was simply free)
            if not row or row["kind"] != "usage":
                return False
            for i in range(20):  # the other pots of a use paid from more than one
                part = conn.execute("SELECT user_id, mode, delta_paise FROM ai_credit_ledger WHERE ref = ?",
                                    (f"usepart{i}:{ref}",)).fetchone()
                if not part:
                    break
                self._insert(conn, part["user_id"], part["mode"], -int(part["delta_paise"]), "release",
                             f"releasepart{i}:{ref}", feature=row["feature"], note="AI gave no answer")
            part = conn.execute("SELECT delta_paise FROM ai_credit_ledger WHERE ref = ?", (f"usefree:{ref}",)).fetchone()
            if part:  # the free part of a use paid from both
                self._insert(conn, user_id, FREE_MODE, -int(part["delta_paise"]), "release", f"releasefree:{ref}",
                             feature=row["feature"], note="AI gave no answer")
            return self._insert(conn, row["user_id"], row["mode"], -int(row["delta_paise"]), "release",
                                f"release:{ref}", feature=row["feature"], note="AI gave no answer")

    def history(self, user_id: str, *, limit: int = 100) -> List[Dict[str, Any]]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT id, mode, delta_paise, kind, feature, note, created_at FROM ai_credit_ledger"
                                " WHERE user_id = ? AND kind != 'free' AND mode != ? ORDER BY id DESC LIMIT ?",
                                (user_id, FREE_MODE, int(limit))).fetchall()
        return [dict(r) for r in rows]

    def usage_today(self, user_id: str) -> Dict[str, int]:
        with closing(self._connect()) as conn:
            return {f: self._used_today(conn, user_id, f) for f in FEATURES}

    def status(self, user_id: str) -> Dict[str, Any]:
        """What the person's AI screen shows: two bars in PERCENT (today's free, my pack), a pace warning, and
        whether the next recharge carries an extra. Rupees are for the recharge screen only."""
        settings = self.settings()
        plan = settings["plan"]
        now = self.clock()
        midnight = datetime.combine(self._today() + timedelta(days=1), time.min, IST)
        with closing(self._connect()) as conn:
            free = self._free(conn, user_id, plan)
            mode = "live" if self._balance(conn, user_id, "live") > 0 or self._balance(conn, user_id, "test") <= 0 \
                else "test"
            balance = self._balance(conn, user_id, mode)
            last = conn.execute("SELECT MAX(id) FROM ai_credit_ledger WHERE user_id = ? AND mode = ? AND kind IN"
                                " ('topup', 'bonus')", (user_id, mode)).fetchone()[0]
            base = int(conn.execute("SELECT COALESCE(SUM(delta_paise), 0) FROM ai_credit_ledger WHERE user_id = ? AND"
                                    " mode = ? AND id <= ?", (user_id, mode, last)).fetchone()[0]) if last else 0
            week = self._day_start(self._today() - timedelta(days=6))
            spent = -int(conn.execute("SELECT COALESCE(SUM(delta_paise), 0) FROM ai_credit_ledger WHERE user_id = ? AND"
                                      " mode = ? AND kind IN ('usage', 'release') AND created_at >= ?",
                                      (user_id, mode, week)).fetchone()[0])
            first = conn.execute("SELECT MIN(created_at) FROM ai_credit_ledger WHERE user_id = ? AND mode = ? AND kind ="
                                 " 'usage' AND created_at >= ?", (user_id, mode, week)).fetchone()[0]
            pct, why = self._bonus_now(conn, user_id, "live", plan)
            conn.commit()
        out_free = {"percent_left": _percent(free["left"], free["total"]), "on": free["total"] > 0,
                    "resets_at": midnight.isoformat(), "runs_out_at": None}
        since = (now.astimezone(IST) - datetime.combine(self._today(), time.min, IST)).total_seconds()
        if free["used"] > 0 and free["left"] > 0 and since > 0:  # at this pace, before midnight?
            ends = now + timedelta(seconds=free["left"] * since / free["used"])
            if ends < midnight:
                out_free["runs_out_at"] = ends.astimezone(IST).isoformat()
        pack = {"percent_left": _percent(balance, base), "has": balance > 0, "test": mode == "test", "days_left": None}
        if spent > 0 and balance > 0 and first:
            days = max(1.0, (now - datetime.fromisoformat(first)).total_seconds() / 86400)
            pack["days_left"] = int(balance / (spent / days))
        return {"charging": settings["charging"], "free": out_free, "pack": pack,
                "bonus": {"percent": pct, "kind": why, "left_today": pct > 0}}

    def plan_estimate(self, *, days: int = 7) -> Dict[str, Any]:
        """Command Center "AI ప్లాన్": what the plan gave away and brought in over the last days (ledger facts; the
        free part is counted at the RATES people are charged, so it is the value given, not ASKODOX's own AI bill)."""
        days = max(1, min(int(days), 90))
        plan = self.settings()["plan"]
        since = self._day_start(self._today() - timedelta(days=days - 1))
        with closing(self._connect()) as conn:
            people, used = conn.execute("SELECT COUNT(DISTINCT user_id), COALESCE(-SUM(delta_paise), 0) FROM"
                                        " ai_credit_ledger WHERE mode = ? AND kind IN ('usage', 'release') AND"
                                        " created_at >= ?", (FREE_MODE, since)).fetchone()
            sums = {r[0]: (r[1], r[2]) for r in conn.execute(
                "SELECT kind, COUNT(*), COALESCE(SUM(delta_paise), 0) FROM ai_credit_ledger WHERE mode = 'live' AND kind"
                " IN ('topup', 'bonus', 'refund') AND created_at >= ? GROUP BY kind", (since,))}
            refills = conn.execute("SELECT COUNT(*) FROM ai_credit_ledger WHERE mode = ? AND kind = 'refill' AND"
                                   " created_at >= ?", (FREE_MODE, since)).fetchone()[0]
        paid = sums.get("topup", (0, 0))[1]
        return {"days": days, "plan": plan, "estimate": True,
                "free": {"people": int(people or 0), "used_paise": int(used or 0),
                         "most_paise": int(people or 0) * int(plan["daily_free_paise"]) * days, "refills": int(refills)},
                "recharges": {"count": sums.get("topup", (0, 0))[0], "paid_paise": int(paid),
                              "extra_given_paise": int(sums.get("bonus", (0, 0))[1]),
                              "refunded_paise": -int(sums.get("refund", (0, 0))[1]),
                              "store_fee_paise": int(paid) * int(plan["play_fee_pct"]) // 100}}

    def summary(self) -> Dict[str, Any]:
        """Staff reconciliation: totals per mode and kind (rupee values; no user detail)."""
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT mode, kind, COUNT(*) AS n, COALESCE(SUM(delta_paise), 0) AS paise FROM"
                                " ai_credit_ledger GROUP BY mode, kind").fetchall()
            users = conn.execute("SELECT COUNT(DISTINCT user_id) FROM ai_credit_ledger WHERE kind = 'topup'").fetchone()[0]
            negative = conn.execute("SELECT COUNT(*) FROM (SELECT user_id, mode, SUM(delta_paise) AS b FROM"
                                    " ai_credit_ledger WHERE mode != 'free' GROUP BY user_id, mode HAVING b < 0)").fetchone()[0]
        by: Dict[str, Dict[str, Any]] = {m: {} for m in MODES}
        for r in rows:
            by.setdefault(r["mode"], {})[r["kind"]] = {"count": r["n"], "paise": r["paise"]}
        outstanding = {m: sum(v["paise"] for v in by.get(m, {}).values()) for m in MODES}
        return {"by_mode": by, "outstanding_paise": outstanding, "buyers": users, "negative_balances": negative}
