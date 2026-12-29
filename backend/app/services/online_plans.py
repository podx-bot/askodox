"""Online orders of a shop's month plan: the free trial, the count, what is over the count (owner 2026-12-26,
docs/designs/full-setup part B; the plans themselves are ``shop_plans.PLANS`` of the family ``online``).

* AN ONLINE ORDER = a customer's own order from their own phone, to take along or sent home. Never counted: table orders, the
  counter, the entrance phone, print, test orders (and bookings, tokens, job cards, enquiries).
* Counted ONCE, in the same transaction in which the shop accepts it; given back when it ends before the goods left, or when the
  customer's money went back.
* Over the plan's number: Rs 30 + GST from the owner's own RECHARGE (never plan or TEST credits). No money there: this order still
  goes through and is written as owed; the shop takes no new online orders until a recharge or a plan. The counter and all free
  work are never touched.
* ``online.state``: off = counts only, stops nobody, no trial begins; test = shops of billing testers; on = everybody.

Every function takes the caller's own connection, so the order and its count stand or fall together. ``stage_changed`` and
``refuse`` are what the front desk calls: counting never fails an order."""
from __future__ import annotations

import hashlib
import hmac
import json
import logging
import sqlite3
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services import shop_plans as sp

log = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))
FAMILY, TRIAL = "online", "online_trial"
KINDS = ("takeaway", "delivery")
SOURCES = ("shop_qr", "shop_link", "cart")  # the customer's own phone; a table's QR is a table order
LEFT = ("handed", "out_for_delivery", "delivered", "done")  # the goods went: the order was really used
FEATURE = "online_order"
FOOD_GST_BP = 500  # law, not a setting

# Every number the owner may change (Command Center): key -> (start, least, most, words, unit).
BOXES: Dict[str, Tuple[int, int, int, str, str]] = {
    "orders.online_100": (100, 1, 100_000, "చిన్న ప్లాన్: నెలకి ఆన్‌లైన్ ఆర్డర్లు", "ఆర్డర్లు"),
    "orders.online_300": (300, 1, 100_000, "మధ్య ప్లాన్: నెలకి ఆన్‌లైన్ ఆర్డర్లు", "ఆర్డర్లు"),
    "orders.online_1000": (1000, 1, 100_000, "పెద్ద ప్లాన్: నెలకి ఆన్‌లైన్ ఆర్డర్లు", "ఆర్డర్లు"),
    "credits.online_100": (3000, 0, 1_000_000, "చిన్న ప్లాన్: క్రెడిట్స్", "credits"),
    "credits.online_300": (7000, 0, 1_000_000, "మధ్య ప్లాన్: క్రెడిట్స్", "credits"),
    "credits.online_1000": (20000, 0, 1_000_000, "పెద్ద ప్లాన్: క్రెడిట్స్", "credits"),
    "camera.online_300": (600, 0, 1440, "మధ్య ప్లాన్: కెమెరా, రోజుకి", "నిమిషాలు"),
    "camera.online_1000": (1200, 0, 1440, "పెద్ద ప్లాన్: కెమెరా, రోజుకి", "నిమిషాలు"),
    "over.paise": (3000, 0, 100_000, "ప్లాన్ దాటిన ఒక ఆర్డర్ (GST కాకుండా)", "పైసలు"),
    "trial.days": (15, 1, 90, "ట్రయల్ రోజులు", "రోజులు"),
    "trial.orders": (50, 1, 1000, "ట్రయల్ ఆర్డర్లు", "ఆర్డర్లు"),
    "trial.credits": (500, 0, 10_000, "ట్రయల్ credits", "credits"),
    "trial.cap_rupees": (27_000, 0, 10_000_000, "అన్ని ట్రయల్స్‌కి కలిపి మన ఖర్చు హద్దు", "₹"),
    "trial.rest_paise": (650, 0, 100_000, "ఒక ఆర్డర్‌కి మాటల ఖర్చు కాకుండా మిగతా ఖర్చు (అంచనా)", "పైసలు"),
    "gst.plan_bp": (1800, 0, 2800, "ప్లాన్ మీద GST (1800 = 18%)", "bp"),
    "gst.owed_most": (500, 0, 100_000, "ఫుడ్ GST: ఒక షాపు ఇంత బాకీ దాటితే ఆన్‌లైన్ ఆర్డర్లు ఆగుతాయి", "₹"),
    "talk.free_a_day": (200, 1, 10_000, "ఒక కస్టమర్‌కి రోజుకి AI జవాబులు", "జవాబులు"),
    "talk.voice_free_a_day": (60, 0, 10_000, "అందులో గొంతుతో చెప్పేవి", "జవాబులు"),
}

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS online_orders (order_id TEXT PRIMARY KEY, business_id TEXT NOT NULL, term_id TEXT NOT NULL DEFAULT '',"
    " kind TEXT NOT NULL, charge_paise INTEGER NOT NULL DEFAULT 0, gst_paise INTEGER NOT NULL DEFAULT 0, money TEXT NOT NULL DEFAULT '',"
    " times INTEGER NOT NULL DEFAULT 1, counted_at TEXT NOT NULL, back_at TEXT, day TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_online_orders_term ON online_orders(term_id, back_at)",
    "CREATE INDEX IF NOT EXISTS idx_online_orders_biz ON online_orders(business_id, money)",
    "CREATE INDEX IF NOT EXISTS idx_online_orders_day ON online_orders(day)",
    # Who had the free trial, as codes only (no number, no UPI id): one trial for a shop, a phone, a UPI id and a GSTIN.
    "CREATE TABLE IF NOT EXISTS online_trial_ids (code TEXT PRIMARY KEY, business_id TEXT NOT NULL, at TEXT NOT NULL)",
    # later = the switch was off; waiting = the money limit for all trials was reached.
    "CREATE TABLE IF NOT EXISTS online_trial_waits (business_id TEXT PRIMARY KEY, state TEXT NOT NULL, codes TEXT NOT NULL, at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS online_notices (key TEXT PRIMARY KEY, business_id TEXT NOT NULL, what TEXT NOT NULL, data TEXT NOT NULL DEFAULT '{}',"
    " at TEXT NOT NULL, sent_at TEXT)",
    "CREATE TABLE IF NOT EXISTS online_salt (id INTEGER PRIMARY KEY CHECK (id = 1), salt TEXT NOT NULL)",
    # A shopper's talk is free, with a day limit: counts only, 7 days.
    "CREATE TABLE IF NOT EXISTS talk_days (user_id TEXT NOT NULL, day TEXT NOT NULL, answers INTEGER NOT NULL DEFAULT 0,"
    " spoken INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (user_id, day))",
]


def ensure_schema(conn: sqlite3.Connection) -> None:
    from app.services import ai_credits

    for statement in (*ai_credits.SCHEMA, *sp.SCHEMA, *SCHEMA):
        conn.execute(statement)
    sp.migrate(conn)


def _day(now: datetime) -> str:
    return now.astimezone(IST).date().isoformat()


# ------------------------------------------------------------------ settings --
def boxes(conn: sqlite3.Connection) -> Dict[str, Any]:
    """{state, food_by_app, <every number>}: what staff saved, else the start value."""
    row = conn.execute("SELECT data FROM shop_plan_settings WHERE id = 1").fetchone()
    saved = (json.loads(row[0]) if row else {}).get("online") or {}
    shown = sp.plans_shown(conn)  # plans put out of sight: nothing is counted against a shop, whatever was saved
    out: Dict[str, Any] = {"state": saved.get("state") if shown and saved.get("state") in sp.STATES else "off",
                           "gst.food_by_app": shown and saved.get("gst.food_by_app") is True}
    for key, (start, least, most, _words, _unit) in BOXES.items():
        value = saved.get(key)
        out[key] = value if isinstance(value, int) and least <= value <= most else start
    return out


def checked(new: Dict[str, Any], *, play_ready: bool, lacks: bool = False) -> Dict[str, Any]:
    """Staff's boxes before they are saved. Raises PlanError."""
    out: Dict[str, Any] = {}
    for key, value in new.items():
        if key == "state":
            if value not in sp.STATES:
                raise sp.PlanError(400, "state", "Choose off, test or on.", "off, test, on లో ఒకటి ఎంచుకోండి.")
            if value == "on" and not play_ready:
                raise sp.PlanError(409, "play_not_ready", "Play users cannot buy yet: finish Google Play Billing first.",
                                   "Play యాప్‌లో ఇంకా కొనలేరు: ముందు Google Play Billing పూర్తవ్వాలి.")
            out[key] = value
        elif key == "gst.food_by_app":
            if value and lacks:  # we may only pay a tax in our own GST number
                raise sp.PlanError(409, "gst_details_missing", "Type ASKODOX's own GST details first (My bills & GST).",
                                   "ముందు \"మన బిల్లులు & GST\" పేజీలో ASKODOX GST వివరాలు నింపండి.")
            out[key] = bool(value)
        elif key in BOXES:
            _start, least, most, words, _unit = BOXES[key]
            try:
                number = int(value)
            except (TypeError, ValueError):
                number = -1
            if not least <= number <= most:
                raise sp.PlanError(400, "out_of_range", f"{key}: {least} to {most}.", f"{words}: {least} నుంచి {most} వరకు.")
            out[key] = number
        else:
            raise sp.PlanError(400, "unknown_setting", f"Unknown setting {key[:40]}.", "ఈ సెట్టింగ్ తెలియదు.")
    return out


def plan_numbers(conn: sqlite3.Connection, code: str) -> Dict[str, Any]:
    """What a plan of this family gives when it is sold today."""
    b = boxes(conn)
    if code == TRIAL:
        return {"orders": b["trial.orders"], "credits_paise": b["trial.credits"] * 10, "days": b["trial.days"]}
    if f"orders.{code}" not in b:
        return {}
    out: Dict[str, Any] = {"orders": b[f"orders.{code}"], "credits_paise": b[f"credits.{code}"] * 10, "over_paise": b["over.paise"]}
    if f"camera.{code}" in b:
        out["a_day"] = {"camera": b[f"camera.{code}"]}
    return out


def gst_of(paise: int, bp: int) -> int:
    """GST on top of an amount without GST."""
    return (max(0, int(paise)) * int(bp) + 5000) // 10000


def food_gst_inside(total_paise: int, bp: int = FOOD_GST_BP) -> int:
    """The food GST that stands INSIDE the price the customer paid (Rs 105 holds Rs 5)."""
    return (max(0, int(total_paise)) * bp + (10000 + bp) // 2) // (10000 + bp)


def _on(conn: sqlite3.Connection, business_id: str) -> Tuple[bool, str]:
    """(do the limits run for this shop, the ledger / term mode)."""
    state = boxes(conn)["state"]
    if state == "on":
        return True, "live"
    return state == "test" and sp.owner_tests(conn, business_id), "test"


# --------------------------------------------------------------------- terms --
def used(conn: sqlite3.Connection, term_id: str) -> int:
    return int(conn.execute("SELECT COUNT(*) FROM online_orders WHERE term_id = ? AND back_at IS NULL", (term_id,)).fetchone()[0])


def term_now(conn: sqlite3.Connection, business_id: str, now: datetime) -> Optional[Dict[str, Any]]:
    """The online plan that runs now, else the trial that runs now."""
    at = now.isoformat()
    rows = [r for r in sp.rows_of(conn, "SELECT t.* FROM shop_plan_terms t JOIN shop_plan_shops s ON s.term_id = t.id WHERE s.business_id = ? AND"
                                  " t.status = 'ACTIVE' AND t.starts_at <= ? AND t.ends_at > ? ORDER BY t.kind, t.starts_at", (business_id, at, at))
            if (sp.BY_CODE.get(r["code"]) or {}).get("family") == FAMILY]
    if not rows:
        return None
    term, spec = rows[0], sp.spec_of(rows[0])
    return {"id": term["id"], "code": term["code"], "kind": term["kind"], "name": spec.get("name") or "", "ends_at": term["ends_at"],
            "starts_at": term["starts_at"], "orders": int(spec.get("orders") or 0), "used": used(conn, term["id"]),
            "over_paise": int(spec.get("over_paise") or 0), "gst_bp": int(spec.get("gst_bp") or 0)}


def camera_counts(conn: sqlite3.Connection, business_id: str, now: datetime) -> bool:
    """The camera time of a month plan is counted once these plans run and the shop bought one. In the free trial, or without a plan,
    a camera look is paid in credits as before."""
    on, _mode = _on(conn, business_id)
    term = term_now(conn, business_id, now) if on else None
    return bool(term) and term["kind"] == "plan"


def owed_paise(conn: sqlite3.Connection, business_id: str) -> int:
    return int(conn.execute("SELECT COALESCE(SUM(charge_paise + gst_paise), 0) FROM online_orders WHERE business_id = ? AND money = 'owed'",
                            (business_id,)).fetchone()[0])


def _live(conn: sqlite3.Connection, business_id: str) -> int:
    from app.services.ai_credits import AiCredits

    owner = sp.shop_owner(conn, business_id)
    return AiCredits._balance(conn, owner, "live") if owner else 0


def online_ok(conn: sqlite3.Connection, business_id: str, now: datetime) -> Dict[str, Any]:
    """May this shop take one more online order? {"ok", "why"}."""
    from app.services import food_gst

    owed = food_gst.owed(conn, business_id)
    if owed and boxes(conn)["gst.food_by_app"] and owed > boxes(conn)["gst.owed_most"] * 100:
        return {"ok": False, "why": "food_gst"}
    on, mode = _on(conn, business_id)
    if not on:
        return {"ok": True, "why": "off"}
    term = term_now(conn, business_id, now)
    if term and term["used"] < term["orders"]:
        return {"ok": True, "why": term["kind"]}
    if term and term["kind"] == "plan":
        if owed_paise(conn, business_id):
            return {"ok": False, "why": "owed"}
        cost = term["over_paise"] + gst_of(term["over_paise"], term["gst_bp"])
        return {"ok": True, "why": "over"} if _live(conn, business_id) >= cost else {"ok": False, "why": "recharge"}
    if term:
        return {"ok": False, "why": "trial_over"}
    may = _may_try(conn, business_id, _codes(conn, business_id, mode), mode, now)
    if may == "yes":
        return {"ok": True, "why": "first_order"}
    had = conn.execute("SELECT kind FROM shop_plan_terms t JOIN shop_plan_shops s ON s.term_id = t.id WHERE s.business_id = ? AND t.code IN"
                       f" ({','.join('?' * len(_CODES))}) ORDER BY t.ends_at DESC LIMIT 1", (business_id, *_CODES)).fetchone()
    return {"ok": False, "why": "trial_wait" if may == "wait" else "plan_over" if had and had[0] == "plan" else "trial_over" if had else "no_plan"}


_CODES = tuple(c for c, p in sp.BY_CODE.items() if p.get("family") == FAMILY)


# --------------------------------------------------------------------- trial --
def _code(conn: sqlite3.Connection, what: str, value: str, mode: str) -> str:
    row = conn.execute("SELECT salt FROM online_salt WHERE id = 1").fetchone()
    if row is None:
        conn.execute("INSERT OR IGNORE INTO online_salt(id, salt) VALUES(1, ?)", (uuid.uuid4().hex + uuid.uuid4().hex,))
        row = conn.execute("SELECT salt FROM online_salt WHERE id = 1").fetchone()
    return hmac.new(str(row[0]).encode(), f"{mode}:{what}:{value}".encode(), hashlib.sha256).hexdigest()


def _codes(conn: sqlite3.Connection, business_id: str, mode: str, *, phone: str = "", upi: str = "", gstin: str = "") -> List[str]:
    """The codes of this shop: itself, its owner's number, the UPI id and the GSTIN it uses (told, or found with its own things)."""
    from app.services.tester_identity import phone_key

    owner = sp.shop_owner(conn, business_id)
    phones, upis, gstins = {phone_key(phone), phone_key(owner)}, {upi.strip().lower()}, {gstin.strip().upper()}
    try:
        upis |= {str(r[0]).strip().lower() for r in conn.execute("SELECT upi_id FROM user_payment_methods WHERE user_id = ? AND active = 1", (owner,))}
    except sqlite3.OperationalError:
        pass
    try:
        gstins |= {str(r[0] or "").strip().upper() for r in conn.execute("SELECT gstin FROM pos_businesses WHERE id = ?", (business_id,))}
    except sqlite3.OperationalError:
        pass
    kept = conn.execute("SELECT codes FROM online_trial_waits WHERE business_id = ?", (business_id,)).fetchone()
    out = {_code(conn, "shop", business_id, mode)} | {_code(conn, w, v, mode) for w, vs in (("phone", phones), ("upi", upis), ("gstin", gstins)) for v in vs if v}
    return sorted(out | (set(json.loads(kept[0]).get(mode) or []) if kept else set()))


def trial_cost(conn: sqlite3.Connection) -> Dict[str, int]:
    """What all trials together have used, in paise: the talks as MEASURED + the rest of an order as an ESTIMATE."""
    rest = boxes(conn)["trial.rest_paise"]
    shops = conn.execute("SELECT s.business_id, t.id, t.starts_at, t.ends_at FROM shop_plan_terms t JOIN shop_plan_shops s ON s.term_id = t.id"
                         " WHERE t.code = ? AND t.status != 'REFUNDED'", (TRIAL,)).fetchall()
    talks, orders = 0.0, 0
    for business_id, term_id, starts, ends in shops:
        orders += int(conn.execute("SELECT COUNT(*) FROM online_orders WHERE term_id = ?", (term_id,)).fetchone()[0])
        try:
            talks += float(conn.execute("SELECT COALESCE(SUM(chat_paise + voice_out_paise + voice_in_paise + other_paise), 0) FROM ai_talk_costs"
                                        " WHERE business_id = ? AND day >= ? AND day <= ?", (business_id, _day(datetime.fromisoformat(starts)), _day(datetime.fromisoformat(ends)))).fetchone()[0])
        except sqlite3.OperationalError:  # no talk was ever measured here
            pass
    return {"measured_paise": round(talks), "estimate_paise": orders * rest, "paise": round(talks) + orders * rest, "orders": orders, "shops": len(shops)}


def _may_try(conn: sqlite3.Connection, business_id: str, codes: List[str], mode: str, now: datetime) -> str:
    """yes | wait (the limit for all trials is reached) | taken."""
    marks = ",".join("?" * len(codes))
    if conn.execute(f"SELECT 1 FROM online_trial_ids WHERE code IN ({marks}) LIMIT 1", codes).fetchone():
        return "taken"
    if conn.execute("SELECT 1 FROM shop_plan_terms t JOIN shop_plan_shops s ON s.term_id = t.id WHERE s.business_id = ? AND t.kind = 'plan'"
                    f" AND t.mode = ? AND t.code IN ({','.join('?' * len(_CODES))}) LIMIT 1", (business_id, mode, *_CODES)).fetchone():
        return "taken"  # it had a plan: the free days are for shops that never did
    return "yes" if trial_cost(conn)["paise"] < boxes(conn)["trial.cap_rupees"] * 100 else "wait"


def start_trial(conn: sqlite3.Connection, business_id: str, now: datetime, *, phone: str = "", upi: str = "", gstin: str = "") -> Dict[str, Any]:
    """Once for a shop, a phone, a UPI id and a GSTIN. -> {"ok", "state": started | running | later | waiting | taken, "te", "en"}."""
    owner = sp.shop_owner(conn, business_id)
    if not owner:
        raise sp.PlanError(404, "business", "Business not found.", "ఈ వ్యాపారం దొరకలేదు.")
    on, mode = _on(conn, business_id)
    term = term_now(conn, business_id, now)
    if term:
        return {"ok": True, "state": "running", "ends_at": term["ends_at"], "orders": term["orders"], **_words("running", term)}
    codes = _codes(conn, business_id, mode, phone=phone, upi=upi, gstin=gstin)
    if not on:  # nothing is limited: his free days do not run out before they are worth something
        both = {m: _codes(conn, business_id, m, phone=phone, upi=upi, gstin=gstin) for m in ("live", "test")}
        conn.execute("INSERT INTO online_trial_waits(business_id, state, codes, at) VALUES(?, 'later', ?, ?) ON CONFLICT(business_id) DO UPDATE SET"
                     " codes = excluded.codes", (business_id, json.dumps(both), now.isoformat()))
        return {"ok": True, "state": "later", **_words("later", {})}
    may = _may_try(conn, business_id, codes, mode, now)
    if may == "taken":
        return {"ok": False, "state": "taken", **_words("taken", {})}
    if may == "wait":
        conn.execute("INSERT INTO online_trial_waits(business_id, state, codes, at) VALUES(?, 'waiting', ?, ?) ON CONFLICT(business_id) DO UPDATE SET"
                     " state = 'waiting', codes = excluded.codes", (business_id, json.dumps({mode: codes}), now.isoformat()))
        _note(conn, f"wait:{business_id}", business_id, "waiting", now)
        return {"ok": False, "state": "waiting", **_words("waiting", {})}
    snap = sp.snapshot(conn, TRIAL)
    term_id, ends = f"spt_{uuid.uuid4().hex[:16]}", (now + timedelta(days=int(snap["days"]))).isoformat()
    conn.execute("INSERT INTO shop_plan_terms(id, owner_user_id, code, kind, mode, starts_at, ends_at, purchase_id, price_paise, status, created_at, snap)"
                 " VALUES(?, ?, ?, 'trial', ?, ?, ?, ?, 0, 'ACTIVE', ?, ?)",
                 (term_id, owner, TRIAL, mode, now.isoformat(), ends, f"trial:{mode}:{business_id}", now.isoformat(), json.dumps(snap)))
    conn.execute("INSERT INTO shop_plan_shops(term_id, business_id) VALUES(?, ?)", (term_id, business_id))
    conn.executemany("INSERT OR IGNORE INTO online_trial_ids(code, business_id, at) VALUES(?, ?, ?)", [(c, business_id, now.isoformat()) for c in codes])
    if snap["credits_paise"]:
        conn.execute("INSERT OR IGNORE INTO ai_credit_ledger(user_id, mode, delta_paise, kind, feature, ref, note, created_at) VALUES(?, ?, ?, 'plan', '', ?, ?, ?)",
                     (owner, sp.plan_mode(term_id), snap["credits_paise"], f"plan:{term_id}", "Free trial", now.isoformat()))
    conn.execute("DELETE FROM online_trial_waits WHERE business_id = ?", (business_id,))
    data = {"orders": snap["orders"], "ends_at": ends}
    _note(conn, f"day1:{term_id}", business_id, "day1", now, data)
    return {"ok": True, "state": "started", **data, **_words("day1", data)}


# --------------------------------------------------------------------- count --
def is_online(conn: sqlite3.Connection, row: Any) -> bool:
    """A customer's own order from their own phone, to take along or sent home."""
    got = dict(row)
    if got.get("is_test") or got.get("kind") not in KINDS or got.get("source") not in SOURCES or not got.get("customer_user"):
        return False
    try:
        return conn.execute("SELECT 1 FROM pos_print_jobs WHERE order_id = ?", (got["id"],)).fetchone() is None
    except sqlite3.OperationalError:
        return True


def count_order(conn: sqlite3.Connection, row: Any, now: datetime) -> Optional[str]:
    """The shop accepted this order. -> plan | trial | over | none, or None when it is not an online order."""
    row = dict(row)
    if not is_online(conn, row):
        return None
    before = conn.execute("SELECT kind, back_at, times FROM online_orders WHERE order_id = ?", (row["id"],)).fetchone()
    if before is not None and before[1] is None:
        return str(before[0])
    business_id, times = row["business_id"], int(before[2]) + 1 if before is not None else 1
    on, _mode = _on(conn, business_id)
    term = term_now(conn, business_id, now)
    if on and term is None and start_trial(conn, business_id, now)["ok"]:
        term = term_now(conn, business_id, now)
    kind, charge, gst, money = term["kind"] if term else "none", 0, 0, ""
    if on and term and term["kind"] == "plan" and term["used"] >= term["orders"]:
        kind, charge = "over", term["over_paise"]
        gst = gst_of(charge, term["gst_bp"])
        money = "taken" if _take(conn, business_id, row["id"], times, charge + gst, now) else "owed"
    conn.execute("INSERT OR REPLACE INTO online_orders(order_id, business_id, term_id, kind, charge_paise, gst_paise, money, times, counted_at, back_at, day)"
                 " VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?)",
                 (row["id"], business_id, term["id"] if term else "", kind, charge, gst, money, times, now.isoformat(), _day(now)))
    if on and term:
        done, most = term["used"] + 1, term["orders"]
        data = {"used": done, "orders": most, "over_paise": term["over_paise"], "gst_paise": gst_of(term["over_paise"], term["gst_bp"]), "kind": term["kind"]}
        if done >= most:
            _note(conn, f"full:{term['id']}", business_id, "full" if term["kind"] == "plan" else "trial_full", now, data)
        elif done * 100 >= most * sp.WARN_PCT:
            _note(conn, f"near:{term['id']}", business_id, "near", now, data)
        ok = online_ok(conn, business_id, now)
        if not ok["ok"] and term["kind"] == "plan":
            _note(conn, f"paused:{term['id']}:{_day(now)}", business_id, "paused", now, {**data, "owed_paise": owed_paise(conn, business_id)})
    return kind


def _take(conn: sqlite3.Connection, business_id: str, order_id: str, times: int, paise: int, now: datetime) -> bool:
    from app.services.ai_credits import AiCredits

    owner = sp.shop_owner(conn, business_id)
    return paise <= 0 or bool(owner) and AiCredits.take_live(conn, owner, paise, f"online:{order_id}:{times}", feature=FEATURE,
                                                             note=f"Online order {order_id[-5:]}, GST included", at=now.isoformat())


def give_back_order(conn: sqlite3.Connection, order_id: str, now: datetime) -> bool:
    """The order did not happen: it leaves the count, and its Rs 30 goes back (or is owed no more)."""
    row = conn.execute("SELECT business_id, money, charge_paise, gst_paise, times FROM online_orders WHERE order_id = ? AND back_at IS NULL", (order_id,)).fetchone()
    if row is None:
        return False
    conn.execute("UPDATE online_orders SET back_at = ?, money = CASE WHEN money = '' THEN '' ELSE 'back' END WHERE order_id = ?", (now.isoformat(), order_id))
    if row[1] == "taken":
        from app.services.ai_credits import AiCredits

        AiCredits.give_live(conn, sp.shop_owner(conn, row[0]), int(row[2]) + int(row[3]), f"online:{order_id}:{row[4]}", feature=FEATURE,
                            note=f"Online order {order_id[-5:]} did not happen", at=now.isoformat())
    return True


def collect_owed(conn: sqlite3.Connection, owner: str, now: datetime) -> int:
    """A recharge came: what is owed is taken first (the food GST, then the oldest order). -> paise taken."""
    from app.services import food_gst

    gst = food_gst.collect(conn, owner, now)
    try:
        rows = conn.execute("SELECT o.order_id, o.business_id, o.charge_paise + o.gst_paise, o.times FROM online_orders o JOIN pos_businesses b ON b.id ="
                            " o.business_id WHERE b.owner_user_id = ? AND o.money = 'owed' ORDER BY o.counted_at", (owner,)).fetchall()
    except sqlite3.OperationalError:  # no online order was ever counted here
        return gst
    taken, shops = 0, set()
    for order_id, business_id, paise, times in rows:
        if not _take(conn, business_id, order_id, times, int(paise), now):
            break
        conn.execute("UPDATE online_orders SET money = 'taken' WHERE order_id = ?", (order_id,))
        taken += int(paise)
        shops.add(business_id)
    for business_id in shops:
        if online_ok(conn, business_id, now)["ok"]:
            _note(conn, f"again:{business_id}:{now.isoformat()}", business_id, "again", now, {"taken_paise": taken})
    return taken + gst


# ------------------------------------------------------- what the front desk calls --
def _quietly(conn: sqlite3.Connection, job: Callable[[], Any]) -> Any:
    """Inside the order's own transaction, and never able to spoil it."""
    try:
        conn.execute("SAVEPOINT online_plans")
    except sqlite3.Error:
        return None
    try:
        out = job()
        conn.execute("RELEASE online_plans")
        return out
    except Exception:
        log.exception("online_plans: an order was not counted")
        try:
            conn.execute("ROLLBACK TO online_plans")
            conn.execute("RELEASE online_plans")
        except sqlite3.Error:
            pass
        return None


def stage_changed(conn: sqlite3.Connection, row: Any, stage: str, now: datetime) -> None:
    """An order moved to ``stage`` (its event is already written)."""
    if stage == "accepted":
        _quietly(conn, lambda: count_order(conn, row, now))
    elif stage in ("rejected", "cancelled"):
        def back() -> None:
            left = conn.execute(f"SELECT 1 FROM pos_desk_events WHERE order_id = ? AND stage IN ({','.join('?' * len(LEFT))}) LIMIT 1",
                                (row["id"], *LEFT)).fetchone()
            if left is None:
                give_back_order(conn, row["id"], now)
        _quietly(conn, back)


def money_returned(conn: sqlite3.Connection, order_id: str, now: datetime) -> None:
    """The shop said the customer's money went back: whatever left the shop, the order is not counted."""
    _quietly(conn, lambda: give_back_order(conn, order_id, now))


def bill_returned(conn: sqlite3.Connection, invoice_id: str, now: datetime) -> None:
    """Everything of an online order's bill came back (credit notes make up the whole of it): the order is not counted."""
    def back() -> None:
        order = conn.execute("SELECT id FROM pos_desk_orders WHERE invoice_id = ?", (invoice_id,)).fetchone()
        whole = lambda rows: sum(int(json.loads(r[0]).get("grand_total_paise") or 0) for r in rows)  # noqa: E731
        bill = whole(conn.execute("SELECT totals FROM pos_invoices WHERE id = ?", (invoice_id,)))
        gone = whole(conn.execute("SELECT totals FROM pos_invoices WHERE original_invoice_id = ? AND status = 'issued'", (invoice_id,)))
        if order is not None and bill > 0 and gone > bill - 100:  # a rupee: each paper is rounded by itself
            give_back_order(conn, order[0], now)
    _quietly(conn, back)


NO_ORDERS = "ఈ షాపు ఇప్పుడు ఆన్‌లైన్ ఆర్డర్లు తీసుకోవడం లేదు. షాపుకి కాల్ చేయండి, లేదా నేరుగా వెళ్ళండి (This shop takes no online orders now. Please call the shop or go there)."


def closed_for(conn: sqlite3.Connection, business: Any, kind: str, source: str, user: str, now: datetime) -> str:
    """What a customer is told when this shop takes no online order now; "" = it takes them. The owner's own order always goes."""
    if kind not in KINDS or source not in SOURCES or user == business["owner_user_id"]:
        return ""
    got = _quietly(conn, lambda: online_ok(conn, business["id"], now))
    return NO_ORDERS if got is not None and not got["ok"] else ""


# --------------------------------------------------------------------- words --
def _rs(paise: Any) -> str:
    paise = int(paise or 0)
    return f"₹{paise // 100}" if paise % 100 == 0 else f"₹{paise / 100:.2f}"


def _date(iso: Any) -> str:
    return datetime.fromisoformat(str(iso)).astimezone(IST).strftime("%d-%m") if iso else ""


def _words(what: str, d: Dict[str, Any]) -> Dict[str, str]:
    """{te, en}: what the shop is told, with the way out."""
    orders, ends = d.get("orders"), _date(d.get("ends_at"))
    over = f"{_rs(d.get('over_paise'))} + GST {_rs(d.get('gst_paise'))}"
    table = {
        "running": (f"మీ ఆన్‌లైన్ ప్లాన్ నడుస్తోంది, {ends} వరకు.", f"Your online plan runs until {ends}."),
        "later": ("ఇప్పుడు ఆన్‌లైన్ ఆర్డర్లకి హద్దు లేదు. మీ ఫ్రీ ట్రయల్ ప్లాన్‌లు మొదలయ్యాకే లెక్కపెడతాం.",
                  "Online orders have no limit now. Your free trial will be counted only after the plans begin."),
        "taken": ("ఈ ఫ్రీ ట్రయల్ ఒకసారే. ఈ షాపు, ఫోన్, UPI లేదా GSTIN కి ఇదివరకే ఇచ్చాం.", "The free trial is given only once. This shop, phone, UPI id or GSTIN has already had it."),
        "waiting": ("ఫ్రీ ట్రయల్స్ ఇప్పుడు నిండిపోయాయి. చోటు రాగానే మీది దానంతట అదే మొదలై మీకు చెప్తాం. కౌంటర్ పని అంతా ఫ్రీ.",
                    "The free trials are full now. Yours will begin by itself when there is room, and we will tell you. All counter work is free."),
        "day1": (f"మీ ఫ్రీ ట్రయల్ మొదలైంది: {ends} వరకు, లేదా {orders} ఆన్‌లైన్ ఆర్డర్లు, ఏది ముందైతే అది.", f"Your free trial has begun: until {ends} or {orders} online orders, whichever comes first."),
        "day7": (f"వారం అయింది: {d.get('used')} ఆన్‌లైన్ ఆర్డర్లు వచ్చాయి. ఇంకా {ends} వరకు ఫ్రీ.", f"One week is over. Online orders so far: {d.get('used')}. Free until {ends}."),
        "day13": (f"ట్రయల్ {ends} న అవుతుంది. ఇప్పటిదాకా {d.get('used')} ఆర్డర్లు. ప్లాన్‌లు చూడండి.", f"The trial ends on {ends}. Orders so far: {d.get('used')}. See the plans."),
        "trial_end": ("ఫ్రీ ట్రయల్ అయింది. ప్లాన్ తీసుకునే వరకు ఆన్‌లైన్ ఆర్డర్లు ఆగుతాయి. కౌంటర్ పని అంతా ఎప్పటిలాగే ఫ్రీ, ఏదీ పోదు.",
                      "The free trial is over. Online orders wait until you take a plan. All counter work stays free, nothing is lost."),
        "trial_full": (f"ట్రయల్‌లోని {orders} ఆర్డర్లు అయ్యాయి. ప్లాన్ తీసుకునే వరకు ఆన్‌లైన్ ఆర్డర్లు ఆగుతాయి. కౌంటర్ పని అంతా ఫ్రీ.",
                       f"All {orders} orders of the trial are used. Online orders wait until you take a plan. All counter work is free."),
        "near": (f"{orders} ఆన్‌లైన్ ఆర్డర్లలో {d.get('used')} అయ్యాయి.", f"{d.get('used')} of {orders} online orders are used."),
        "full": (f"ప్లాన్‌లోని {orders} ఆర్డర్లు అయ్యాయి. ఇక ఒక్కో ఆర్డర్‌కి {over} మీ రీఛార్జ్ నుంచి. లేదా పెద్ద ప్లాన్ తీసుకోండి.",
                 f"All {orders} orders of your plan are used. From now on, {over} per order is taken from your recharge. Or take a bigger plan."),
        "paused": (f"రీఛార్జ్ అయిపోయింది, ఆన్‌లైన్ ఆర్డర్లు ఆగాయి. బాకీ {_rs(d.get('owed_paise'))}. రీఛార్జ్ చేస్తే దానంతట అదే మొదలవుతాయి.",
                   f"The recharge is used up, so online orders wait. Owed {_rs(d.get('owed_paise'))}. They begin again by themselves after a recharge."),
        "food_gst": (f"ఆన్‌లైన్ ఫుడ్ ఆర్డర్ల 5% GST {_rs(d.get('owed_paise'))} బాకీ ఉంది, ఆన్‌లైన్ ఆర్డర్లు ఆగాయి. రీఛార్జ్ చేస్తే అందులోంచి కట్టి మళ్ళీ మొదలవుతాయి. కౌంటర్ మామూలే.",
                     f"The 5% GST on online food orders, {_rs(d.get('owed_paise'))}, is owed, so online orders wait. After a recharge it is paid from the recharge and the orders begin again. The counter runs as usual."),
        "again": ("ఆన్‌లైన్ ఆర్డర్లు మళ్ళీ మొదలయ్యాయి.", "Online orders are on again."),
        "plan_end": ("ఆన్‌లైన్ ప్లాన్ అయింది. కొత్త నెల తీసుకునే వరకు ఆన్‌లైన్ ఆర్డర్లు ఆగుతాయి. కౌంటర్ పని అంతా ఫ్రీ.",
                     "The online plan has ended. Online orders wait until you take a new month. All counter work is free."),
    }
    te, en = table[what]
    return {"te": te, "en": en}


def _note(conn: sqlite3.Connection, key: str, business_id: str, what: str, now: datetime, data: Optional[Dict[str, Any]] = None) -> None:
    """Told once: the same key is never told again."""
    conn.execute("INSERT OR IGNORE INTO online_notices(key, business_id, what, data, at) VALUES(?, ?, ?, ?, ?)",
                 (key, business_id, what, json.dumps(data or {}), now.isoformat()))


AT_ONCE = ("full", "trial_full", "paused", "food_gst", "again")
_ENDS = {"trial": "trial_end", "plan": "plan_end"}


def tick(db_path: str, now: datetime, notify: Callable[..., Any]) -> Dict[str, int]:
    """Every minute: the day words of trials, ends of plans, shops that waited for a trial, and the pushes to the owners."""
    with closing(sqlite3.connect(db_path, timeout=10, isolation_level=None)) as conn:
        ensure_schema(conn)
        conn.execute("BEGIN IMMEDIATE")
        began = 0
        for (business_id,) in conn.execute("SELECT business_id FROM online_trial_waits WHERE state = 'waiting' ORDER BY at LIMIT 20").fetchall():
            if not start_trial(conn, business_id, now)["ok"]:
                break
            began += 1
        for r in conn.execute("SELECT t.id, t.code, t.kind, t.starts_at, t.ends_at, t.snap, s.business_id FROM shop_plan_terms t JOIN shop_plan_shops s ON"
                              f" s.term_id = t.id WHERE t.status = 'ACTIVE' AND t.ends_at > ? AND t.code IN ({','.join('?' * len(_CODES))})",
                              ((now - timedelta(days=2)).isoformat(), *_CODES)).fetchall():
            term_id, _c, kind, starts, ends, snap, business_id = r
            if not _on(conn, business_id)[0]:
                continue
            starts_at, ends_at = datetime.fromisoformat(starts), datetime.fromisoformat(ends)
            data = {"ends_at": ends, "used": used(conn, term_id), "orders": json.loads(snap or "{}").get("orders") or 0}
            if ends_at <= now:
                told_full = kind == "trial" and data["used"] >= data["orders"]  # its last order said it already
                if term_now(conn, business_id, now) is None and not told_full:
                    _note(conn, f"end:{term_id}", business_id, _ENDS[kind], now, data)
            elif kind == "trial":
                days, whole = (now - starts_at).days, (ends_at - starts_at).days
                if whole > 9 and days >= whole - 2:
                    _note(conn, f"day13:{term_id}", business_id, "day13", now, data)
                elif whole > 9 and days >= 7:
                    _note(conn, f"day7:{term_id}", business_id, "day7", now, data)
        conn.execute("DELETE FROM talk_days WHERE day < ?", (_day(now - timedelta(days=7)),))
        conn.execute("DELETE FROM online_notices WHERE at < ?", ((now - timedelta(days=180)).isoformat(),))
        quiet = not 8 <= now.astimezone(IST).hour < 21
        send = [r for r in conn.execute("SELECT key, business_id, what, data FROM online_notices WHERE sent_at IS NULL ORDER BY at LIMIT 100").fetchall()
                if not quiet or r[2] in AT_ONCE]
        conn.executemany("UPDATE online_notices SET sent_at = ? WHERE key = ?", [(now.isoformat(), r[0]) for r in send])
        owners = {r[1]: sp.shop_owner(conn, r[1]) for r in send}
        conn.execute("COMMIT")
    for key, business_id, what, data in send:
        words = _words(what, json.loads(data))
        if owners[business_id]:
            notify(owners[business_id], title="ఆన్‌లైన్ ఆర్డర్లు · Online orders", body=f"{words['te']} {words['en']}"[:300], route=f"/pos/{business_id}/plans",
                   event_key=f"online:{key}")
    return {"trials_begun": began, "told": len(send)}


# ---------------------------------------------------------------- the plan page --
def view(conn: sqlite3.Connection, business_id: str, now: datetime) -> Dict[str, Any]:
    """The online part of the shop's plan page."""
    b, (on, mode) = boxes(conn), _on(conn, business_id)
    ok, term = online_ok(conn, business_id, now), term_now(conn, business_id, now)
    owed = owed_paise(conn, business_id)
    over = term["over_paise"] if term and term["kind"] == "plan" else b["over.paise"]
    bp = term["gst_bp"] if term and term["kind"] == "plan" else b["gst.plan_bp"]
    out: Dict[str, Any] = {"on": on, "ok": ok["ok"], "why": ok["why"], "term": term, "owed_paise": owed, "over_paise": over, "over_gst_paise": gst_of(over, bp),
                           "trial_days": b["trial.days"], "trial_orders": b["trial.orders"], "te": "", "en": ""}
    month = _day(now)[:8] + "01"
    out["this_month"] = int(conn.execute("SELECT COUNT(*) FROM online_orders WHERE business_id = ? AND back_at IS NULL AND day >= ?", (business_id, month)).fetchone()[0])
    say = {"owed": "paused", "recharge": "paused", "trial_over": "trial_end", "plan_over": "plan_end", "trial_wait": "waiting", "no_plan": "trial_end"}.get(ok["why"])
    from app.services import food_gst

    out["food_gst"] = {"on": b["gst.food_by_app"], "owed_paise": food_gst.owed(conn, business_id)}
    if ok["why"] == "food_gst":
        out.update(_words("food_gst", out["food_gst"]))
    elif say:
        out.update(_words(say, {"owed_paise": owed}))
    elif ok["why"] == "over" and term:
        out.update(_words("full", {**term, "gst_paise": out["over_gst_paise"]}))
    return out


# ---------------------------------------------------------- a shopper's free talk --
def talk_left(db_path: str, user: str, now: datetime) -> Dict[str, bool]:
    """May this shopper get one more AI answer today, and may it be spoken?"""
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        ensure_schema(conn)
        row = conn.execute("SELECT answers, spoken FROM talk_days WHERE user_id = ? AND day = ?", (user, _day(now))).fetchone() or (0, 0)
        b = boxes(conn)
    return {"answers": row[0] < b["talk.free_a_day"], "voice": row[1] < b["talk.voice_free_a_day"]}


def talked(db_path: str, user: str, now: datetime, *, spoken: bool) -> None:
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        conn.execute("INSERT INTO talk_days(user_id, day, answers, spoken) VALUES(?, ?, 1, ?) ON CONFLICT(user_id, day) DO UPDATE SET answers = answers + 1,"
                     " spoken = spoken + excluded.spoken", (user, _day(now), int(spoken)))
        conn.commit()


def erase_in(conn: sqlite3.Connection, user_id: str) -> None:
    """Account deletion. The trial's codes stay: they hold no number, and one trial stays one trial."""
    try:
        conn.execute("DELETE FROM talk_days WHERE user_id = ?", (user_id,))
    except sqlite3.OperationalError:
        pass
