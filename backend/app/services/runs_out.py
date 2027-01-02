"""Their goods run out this week (owner agreed 2027-01-02; docs/designs/runs-out/, V2 binding).

A medical shop gives tablets for a month; a few days before they run out the shop can tell that customer. Every shop whose goods run out (water
cans, pet food, ink, oil), never a list of goods: what runs out is seen from the customer's own bills, or the shop says the days.

Read only until somebody in the shop says yes, and nothing is ever sent from here: a message opens in the shop's own WhatsApp.
What was bought is never given to the AI here and never stands in the message: a medicine beside a name is health data."""
from __future__ import annotations

import hashlib
import hmac
import os
import re
import sqlite3
from datetime import date, timedelta
from statistics import median
from typing import Any, Iterable
from urllib.parse import quote

from app.services.account_identity import indian_key
from app.services.name_sound import same, sounds
from app.services.pos_bills import whatsapp_number

KINDS = ("lasts", "no_messages")
OFFER = "running_out"  # ASKODOX's own question once a day; never proposed by the model
LOOK_BACK = 200
BEFORE, AFTER = 3, 4  # "this week": from 3 days before the day they run out to 4 days after
EARLY, LATE = 7, 10  # a bill this close to the told day starts the next round
ONCE_IN = 25  # days between two messages made for one person
QUIET = 7  # days without asking after a no
SHOWN = 8
DAYS = (5, 180)

SCHEMA = (
    # The shop told how long it lasts ("Raju, tablets for 30 days"). Never what it is.
    "CREATE TABLE IF NOT EXISTS pos_runs_out (business_id TEXT NOT NULL, phone_key TEXT NOT NULL, name TEXT NOT NULL, days INTEGER NOT NULL, from_day TEXT NOT NULL,"
    " by_user TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (business_id, phone_key))",
    "CREATE TABLE IF NOT EXISTS pos_runs_out_made (business_id TEXT NOT NULL, phone_key TEXT NOT NULL, day TEXT NOT NULL, PRIMARY KEY (business_id, phone_key))",
    "CREATE TABLE IF NOT EXISTS pos_runs_out_asked (business_id TEXT PRIMARY KEY, day TEXT NOT NULL, quiet_until TEXT NOT NULL DEFAULT '')",
    # "Do not send me such messages": only a keyed hash of the number, so it still holds after that person deleted the account.
    "CREATE TABLE IF NOT EXISTS pos_no_messages (business_id TEXT NOT NULL, phone_hash TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (business_id, phone_hash))",
)

SYSTEM = """
- GOODS THAT RUN OUT: the RUNS OUT SOON line names customers whose goods are used up about now. "Whose medicines / cans are finishing?" = say the names and the day from
  that line. "Make the message" / "tell them" = `running_out` at once. It is a guess from their bills: say "may run out", never that it is sure, and never name what they
  bought. Told how long something lasts ("gave Raju tablets for 30 days", "a month's supply for Sita", also with "remind me before it is over": yours, never `leave`) = lasts with the shop's id, `name` and `days`. A customer does not want such
  messages = no_messages with `name`; they may be sent again = no_messages with `on` false."""

CHANGE_FIELDS = {"days": {"type": "integer", "description": "lasts: how many days what this customer took will last"}}

TOOLS: list[dict[str, Any]] = [
    {"name": "running_out", "description": "The message for customers whose goods run out soon, ready for the shop's own WhatsApp. Only when they want it made or sent.",
     "input_schema": {"type": "object", "properties": {"id": {"type": "string", "description": "the id of one person of RUNS OUT SOON; left out = everybody there who was not told yet"}}}},
]

_kept: dict[tuple[str, str, str], list[dict[str, Any]]] = {}  # (file, shop, day) -> who; in this process only


def _hashes(phone: str) -> list[str]:
    """The newest key first; a number put away under an older key is still found."""
    keys = [os.getenv("ASKODOX_FIELD_KEY") or os.getenv("ASKODOX_SECRETS_KEY") or "askodox", *(os.getenv("ASKODOX_FIELD_KEY_PREVIOUS") or "").split(",")]
    return [hmac.new(k.strip().encode(), f"no-messages|{phone}".encode(), hashlib.sha256).hexdigest() for k in keys if k.strip()]


def _day(text: str) -> date:
    return date.fromisoformat(str(text)[:10])


def _key(name: Any) -> str:
    return re.sub(r"\s+", " ", str(name or "")).strip().casefold()


def rhythm(bought: dict[str, float]) -> date | None:
    """The day it runs out, from the days it was bought ({day: how much}); None = no steady rhythm, so nothing is said."""
    days = sorted(d for d, much in bought.items() if much > 0)
    if len(days) < 3:
        return None
    gaps = [(_day(b) - _day(a)).days for a, b in zip(days, days[1:])]
    usual = median(gaps)
    if not 10 <= usual <= 120 or any(abs(g - usual) > usual / 2 for g in gaps):
        return None
    last = bought[days[-1]]
    if last > 2 * median(bought[d] for d in days):  # once for many months, or for a wedding: how long it lasts is not known
        return None
    one = median(g / bought[d] for g, d in zip(gaps, days))
    return _day(days[-1]) + timedelta(days=round(one * last))


class RunsOut:
    def __init__(self, store: Any) -> None:
        self.store = store
        with store._connect() as conn:
            there = conn.execute("SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name IN ('pos_runs_out', 'pos_runs_out_made', 'pos_runs_out_asked', 'pos_no_messages')").fetchone()[0]
        if there < len(SCHEMA):
            with store._tx() as conn:
                for line in SCHEMA:
                    conn.execute(line)

    # ---------------------------------------------------------------- who --
    def _bills(self, conn: sqlite3.Connection, shop: str, since: str) -> tuple[dict[str, dict[str, dict[str, float]]], dict[str, set[str]], dict[str, str]]:
        """phone -> item -> day -> how much is left of it after returns; phone -> days of any bill; phone -> the newest name."""
        back = {(r["original_invoice_id"], r["original_line_no"]): r["q"] for r in conn.execute(
            "SELECT n.original_invoice_id, l.original_line_no, SUM(COALESCE(l.base_qty_milli, l.qty_milli)) AS q FROM pos_invoices n JOIN pos_invoice_lines l ON l.invoice_id = n.id"
            " WHERE n.business_id = ? AND n.local_date >= ? AND n.doc_kind = 'credit_note' AND n.status != 'cancelled' GROUP BY 1, 2", (shop, since))}
        phones, names = {}, {}
        for c in conn.execute("SELECT id, name, phone FROM pos_customers WHERE business_id = ? AND phone != '' ORDER BY updated_at", (shop,)):
            if key := indian_key(c["phone"]):
                phones[c["id"]], names[key] = key, c["name"]
        goods: dict[str, dict[str, dict[str, float]]] = {}
        seen: dict[str, set[str]] = {}
        for r in conn.execute(
                "SELECT i.id, i.local_date, i.customer_id, l.line_no, l.name, COALESCE(l.base_qty_milli, l.qty_milli) AS q, COALESCE(p.active, 1) AS active, COALESCE(p.is_service, 0) AS work"
                " FROM pos_invoices i JOIN pos_invoice_lines l ON l.invoice_id = i.id LEFT JOIN pos_products p ON p.id = l.product_id"
                " WHERE i.business_id = ? AND i.local_date >= ? AND i.customer_id IS NOT NULL AND i.doc_kind = 'invoice' AND i.status != 'cancelled'", (shop, since)):
            phone = phones.get(r["customer_id"])
            if not phone:
                continue
            seen.setdefault(phone, set()).add(r["local_date"])
            if r["active"] and not r["work"]:
                day = goods.setdefault(phone, {}).setdefault(_key(r["name"]), {})
                day[r["local_date"]] = day.get(r["local_date"], 0) + int(r["q"] or 0) - int(back.get((r["id"], r["line_no"])) or 0)
        return goods, seen, names

    def _work_out(self, shop: str, today: date) -> list[dict[str, Any]]:
        since = (today - timedelta(days=LOOK_BACK)).isoformat()
        with self.store._connect() as conn:
            goods, seen, names = self._bills(conn, shop, since)
            told = [dict(r) for r in conn.execute("SELECT * FROM pos_runs_out WHERE business_id = ?", (shop,))]
            plans: set[str] = set()  # these are reminded by their own plan already
            if conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'fu_plans'").fetchone():
                plans = {indian_key(r["phone"]) for r in conn.execute(
                    "SELECT phone FROM fu_plans WHERE business_id = ? AND status = 'active' AND template IN ('refill', 'medicine')", (shop,))}
        out: dict[str, dict[str, Any]] = {}
        for phone, items in goods.items():
            ends = [(end, item) for item, days in items.items() if (end := rhythm(days)) is not None and -AFTER <= (end - today).days <= BEFORE]
            if ends:
                end, item = min(ends)
                out[phone] = {"phone": phone, "name": names[phone], "day": end.isoformat(), "item": item}
        for row in told:
            end = self._told_end(row, seen.get(row["phone_key"], set()))
            if (today - end).days > LATE:
                continue  # it rests until the shop says it again; the bills may still tell
            out.pop(row["phone_key"], None)  # what the shop said is surer than the guess
            if -AFTER <= (end - today).days <= BEFORE:
                out[row["phone_key"]] = {"phone": row["phone_key"], "name": names.get(row["phone_key"]) or row["name"], "day": end.isoformat(), "item": ""}
        return sorted((p for p in out.values() if p["phone"] not in plans), key=lambda p: (p["day"], p["name"]))

    @staticmethod
    def _told_end(row: dict[str, Any], bills: Iterable[str]) -> date:
        """Bought again about that day = the next round has begun."""
        start, days = _day(row["from_day"]), int(row["days"])
        for bill in sorted(_day(b) for b in bills):
            if bill > start and -EARLY <= (bill - (start + timedelta(days=days))).days <= LATE:
                start = bill
        return start + timedelta(days=days)

    def _bought_since(self, conn: sqlite3.Connection, shop: str, person: dict[str, Any], today: date) -> bool:
        """A bill made after the list was worked out this morning."""
        for c in conn.execute("SELECT id, phone FROM pos_customers WHERE business_id = ? AND phone LIKE ?", (shop, f"%{person['phone'][-4:]}")).fetchall():
            if indian_key(c["phone"]) != person["phone"]:
                continue
            lines = conn.execute("SELECT l.name FROM pos_invoices i JOIN pos_invoice_lines l ON l.invoice_id = i.id WHERE i.business_id = ? AND i.customer_id = ? AND i.local_date >= ?"
                                 " AND i.doc_kind = 'invoice' AND i.status != 'cancelled'", (shop, c["id"], today.isoformat())).fetchall()
            if any(not person["item"] or _key(r["name"]) == person["item"] for r in lines):
                return True
        return False

    def soon(self, shop: str, today: date) -> list[dict[str, Any]]:
        """Who may run out about now, with ``made`` = the day a message was made ready for them lately ("" = not)."""
        at = (str(self.store.db_path), shop, today.isoformat())
        if at not in _kept:
            for old in [k for k in _kept if k[2] != at[2] or len(_kept) > 2000]:
                _kept.pop(old, None)
            _kept[at] = self._work_out(shop, today)
        if not _kept[at]:
            return []
        with self.store._connect() as conn:
            no = {r["phone_hash"] for r in conn.execute("SELECT phone_hash FROM pos_no_messages WHERE business_id = ?", (shop,))}
            made = {r["phone_key"]: r["day"] for r in conn.execute("SELECT phone_key, day FROM pos_runs_out_made WHERE business_id = ?", (shop,))}
            return [{**p, "made": made[p["phone"]] if p["phone"] in made and (today - _day(made[p["phone"]])).days < ONCE_IN else ""} for p in _kept[at]
                    if not no.intersection(_hashes(p["phone"])) and not self._bought_since(conn, shop, p, today)]

    def knows(self, shop: str) -> bool:
        """Any bill with a customer's name and number yet?"""
        with self.store._connect() as conn:
            return conn.execute("SELECT 1 FROM pos_invoices i JOIN pos_customers c ON c.id = i.customer_id AND c.phone != '' WHERE i.business_id = ? AND i.customer_id IS NOT NULL LIMIT 1",
                                (shop,)).fetchone() is not None

    def leave_out(self, shop: str, phones: Iterable[Any], today: date) -> set[str]:
        """For "regulars not seen": who still has goods at home, was told lately or wants no messages ("you have not come" on day 15 of a month's supply)."""
        wanted = {indian_key(p) for p in phones} - {""}
        if not wanted:
            return set()
        with self.store._connect() as conn:
            no = {r["phone_hash"] for r in conn.execute("SELECT phone_hash FROM pos_no_messages WHERE business_id = ?", (shop,))}
            made = {r["phone_key"] for r in conn.execute("SELECT phone_key FROM pos_runs_out_made WHERE business_id = ? AND day > ?",
                                                         (shop, (today - timedelta(days=ONCE_IN)).isoformat()))}
            goods, seen, _names = self._bills(conn, shop, (today - timedelta(days=LOOK_BACK)).isoformat())
            told = {r["phone_key"]: dict(r) for r in conn.execute("SELECT * FROM pos_runs_out WHERE business_id = ?", (shop,))}

        def has_goods(phone: str) -> bool:
            if phone in told and self._told_end(told[phone], seen.get(phone, set())) > today:
                return True
            return any((end := rhythm(days)) is not None and end > today for days in goods.get(phone, {}).values())
        return {p for p in wanted if p in made or no.intersection(_hashes(p)) or has_goods(p)}

    # -------------------------------------------------------------- writes --
    def forget(self, shop: str) -> None:
        for k in [k for k in _kept if k[1] == shop]:
            _kept.pop(k, None)

    def lasts(self, shop: str, user: str, phone: str, name: str, days: int, from_day: str, at: str) -> None:
        with self.store._tx() as conn:
            conn.execute("INSERT INTO pos_runs_out(business_id, phone_key, name, days, from_day, by_user, at) VALUES(?,?,?,?,?,?,?) ON CONFLICT(business_id, phone_key) DO UPDATE SET"
                         " name = excluded.name, days = excluded.days, from_day = excluded.from_day, by_user = excluded.by_user, at = excluded.at", (shop, phone, name, days, from_day, user, at))
            conn.execute("DELETE FROM pos_runs_out_made WHERE business_id = ? AND phone_key = ?", (shop, phone))  # a new supply, a new round
        self.forget(shop)

    def no_messages(self, shop: str, phone: str, on: bool, at: str) -> None:
        marks = _hashes(phone)
        with self.store._tx() as conn:
            conn.executemany("DELETE FROM pos_no_messages WHERE business_id = ? AND phone_hash = ?", [(shop, m) for m in marks])
            if on:
                conn.execute("INSERT INTO pos_no_messages(business_id, phone_hash, at) VALUES(?,?,?)", (shop, marks[0], at))

    def made(self, shop: str, phones: Iterable[str], today: date) -> None:
        with self.store._tx() as conn:
            conn.executemany("INSERT INTO pos_runs_out_made(business_id, phone_key, day) VALUES(?,?,?) ON CONFLICT(business_id, phone_key) DO UPDATE SET day = excluded.day",
                             [(shop, p, today.isoformat()) for p in phones])

    def may_ask(self, shop: str, today: date) -> bool:
        with self.store._connect() as conn:
            row = conn.execute("SELECT day, quiet_until FROM pos_runs_out_asked WHERE business_id = ?", (shop,)).fetchone()
        return row is None or (row["day"] < today.isoformat() and row["quiet_until"] < today.isoformat())

    def asked(self, shop: str, today: date, quiet: int = 0) -> None:
        until = (today + timedelta(days=quiet)).isoformat() if quiet else ""
        with self.store._tx() as conn:
            conn.execute("INSERT INTO pos_runs_out_asked(business_id, day, quiet_until) VALUES(?,?,?) ON CONFLICT(business_id) DO UPDATE SET day = excluded.day, quiet_until = excluded.quiet_until",
                         (shop, today.isoformat(), until))


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """The person's own account goes: how long their goods last and when a message was made. Their "no messages" stays (a hash)."""
    phone = indian_key(user)
    if phone and conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'pos_runs_out'").fetchone():
        for table in ("pos_runs_out", "pos_runs_out_made"):
            conn.execute(f"DELETE FROM {table} WHERE phone_key = ?", (phone,))
        _kept.clear()


# ------------------------------------------------------------------ the talk --
def _error() -> type[Exception]:
    from app.services.shop_talk import ToolError

    return ToolError


def _people(desk: Any, shop: dict[str, Any]) -> list[dict[str, Any]]:
    if desk.out is None or not desk._may(shop, "customers"):
        return []
    return desk.out.soon(shop["id"], desk.now().date())


def look(desk: Any, shop: dict[str, Any]) -> str:
    """One line for the model: names and days, never what they bought."""
    from app.services.shop_talk import _id

    if desk.out is None or not desk._may(shop, "customers"):
        return ""
    rows = _people(desk, shop)[:10]
    if not rows:
        return ("RUNS OUT SOON: nobody that the bills show now" if desk.out.knows(shop["id"]) else
                "RUNS OUT SOON: not known, no bill has a customer's name and number yet; they can tell it (\"Raju took tablets for 30 days\")")
    for p in rows:
        desk.finishing[_id("r", shop["id"], p["phone"])] = {**p, "shop": shop}
    return "RUNS OUT SOON (may be, from their bills): " + "; ".join(
        f"{_id('r', shop['id'], p['phone'])} {p['name']}, about {p['day']}" + (f" (message made on {p['made']})" if p["made"] else "") for p in rows)


def messages(desk: Any, ref: Any, language: str) -> str:
    """Ready for the shop's own WhatsApp; nothing is sent from here."""
    from app.services.shop_talk import _at, _date_words

    at, today = _at(language), desk.now().date()
    if ref:
        rows = [p for k, p in desk.finishing.items() if k == str(ref)]
        if not rows:
            raise _error()("Unknown id. Use the ids of RUNS OUT SOON.")
    else:
        here = [p for p in desk.finishing.values() if p["shop"]["id"] == desk.in_view] or list(desk.finishing.values())
        rows = [p for p in here if not p["made"]][:SHOWN]
        if here and not rows:
            return ("వీళ్ళందరికీ మెసేజ్ ఇదివరకే సిద్ధం చేశాను. ఎవరికైనా మళ్ళీ కావాలంటే పేరు చెప్పండి.", "इन सबके लिए मैसेज पहले ही बना दिया था। किसी के लिए फिर चाहिए तो नाम बताइए।",
                    "I already made the message for all of them. Say a name if you need one again.")[at]
    if not rows:
        return ("ఇప్పుడు ఎవరికీ అయిపోతున్నట్టు బిల్లుల్లో కనిపించడం లేదు. ఎవరికి ఎన్ని రోజులకి ఇచ్చారో చెప్తే గుర్తు పెట్టుకుంటాను.",
                "बिलों से अभी किसी का सामान ख़त्म होता नहीं दिखता। किसको कितने दिन का दिया, बताइए, याद रखूँगी।",
                "The bills show nobody running out now. Tell me whom you gave how many days' supply and I will remember.")[at]

    def link(p: dict[str, Any]) -> str:
        text = (f"నమస్తే {p['name']},\n{p['shop']['name']} నుంచి. మీరు మా దగ్గర ఎప్పుడూ తీసుకునేవి ఈ వారం అయిపోవచ్చు. కావాలంటే చెప్పండి, సిద్ధంగా పెడతాను.\nఇలాంటి మెసేజ్‌లు వద్దంటే కూడా చెప్పండి.",
                f"नमस्ते {p['name']},\n{p['shop']['name']} से। आप जो हमेशा लेते हैं, वह इस हफ़्ते ख़त्म हो सकता है। चाहिए तो बताइए, तैयार रखूँगा।\nऐसे मैसेज नहीं चाहिए तो भी बता दीजिए।",
                f"Hello {p['name']},\nthis is {p['shop']['name']}. What you always take from us may run out this week. Tell me if you need it and I will keep it ready.\nIf you do not want such messages, just say so.")[at]
        return f"[{p['name']} · {_date_words(p['day'], today, language)}](https://wa.me/{whatsapp_number(p['phone'])}?text={quote(text)})"

    lines = [link(p) for p in rows]
    for shop in {p["shop"]["id"] for p in rows}:
        desk.out.made(shop, [p["phone"] for p in rows if p["shop"]["id"] == shop], today)
    return "\n".join([("మెసేజ్‌లు సిద్ధం. పేరు నొక్కితే WhatsApp తెరుచుకుంటుంది, పంపేది మీరే.", "मैसेज तैयार हैं। नाम दबाएँ, WhatsApp खुलेगा, भेजना आपको है।",
                       "The messages are ready. Tap a name: WhatsApp opens and you send it.")[at], *lines])


def check(desk: Any, kind: str, change: dict[str, Any]) -> dict[str, Any]:
    from app.services.shop_reach import _shop

    stop = _error()
    if desk.out is None:
        raise stop("Unknown kind.")
    shop = _shop(desk, change.get("id"))
    if not desk._may(shop, "customers"):
        raise stop("This person's role may not see the customers.")
    who = _who(desk, shop, change, stop, new=kind == "lasts")
    base = {"kind": kind, "business": shop["id"], "shop": shop["name"] if len(desk.shops) > 1 else "", **who}
    if kind == "no_messages":
        return {**base, "on": change.get("on") is not False}
    try:
        days = int(change.get("days") or 0)
    except (TypeError, ValueError):
        days = 0
    if not DAYS[0] <= days <= DAYS[1]:
        raise stop(f"Ask for how many days it is ({DAYS[0]} to {DAYS[1]}).")
    today = desk.now().date()
    try:
        start = _day(change["date"]) if change.get("date") else today
    except ValueError:
        start = today
    if not 0 <= (today - start).days < days:
        raise stop("That day does not fit: the goods would be used up already, or the day is still to come.")
    return {**base, "days": days, "from": start.isoformat(), "end": (start + timedelta(days=days)).isoformat()}


def _who(desk: Any, shop: dict[str, Any], change: dict[str, Any], stop: type[Exception], *, new: bool) -> dict[str, Any]:
    """The one customer meant, by number or by name in any script; two who fit = ask."""
    name, phone = " ".join(str(change.get("name") or "").split())[:80], indian_key(change.get("phone"))
    ends = re.sub(r"\D", "", str(change.get("number_ends") or ""))[-4:]
    rows = desk.store.customers(shop["id"], desk.user)
    if phone:
        fits = [r for r in rows if indian_key(r["phone"]) == phone]
    else:
        if not name:
            raise stop("Which customer? Ask the name.")
        fits = [r for r in rows if _key(r["name"]) == _key(name)]
        said = sounds(name)
        fits = fits or [r for r in rows if said and all(any(same(has, one) for has in sounds(r["name"])) for one in said)]
        fits = [r for r in fits if not ends or re.sub(r"\D", "", str(r["phone"])).endswith(ends)]
    people = {indian_key(r["phone"]) or r["id"]: r for r in fits}
    if len(people) > 1:
        raise stop("Several customers fit: " + "; ".join(f"{r['name']} (number ends {re.sub(chr(92) + 'D', '', str(r['phone']))[-4:] or 'not there'})" for r in list(people.values())[:5])
                   + ". Ask which one and give `number_ends`.")
    row = next(iter(people.values()), None)
    key = phone or (indian_key(row["phone"]) if row else "")
    if not key:
        raise stop("There is no phone number for this customer: ask the 10-digit number." if row or new else "That customer is not in the list. Ask the name or the number.")
    if row is None and not name:
        raise stop("Ask the customer's name.")
    return {"name": row["name"] if row else name, "phone": key, "new": row is None}


def write(desk: Any, c: dict[str, Any]) -> None:
    at = desk.now().isoformat()
    if c["kind"] == "no_messages":
        desk.out.no_messages(c["business"], c["phone"], c["on"], at)
        return
    if c["new"]:
        desk.store.add_customer(c["business"], desk.user, {"name": c["name"], "phone": c["phone"]})
    desk.out.lasts(c["business"], desk.user, c["phone"], c["name"], c["days"], c["from"], at)


def say(c: dict[str, Any], language: str, today: date) -> str:
    from app.services.shop_talk import _at, _date_words

    at = _at(language)
    head = f"{c['shop']}: " if c.get("shop") else ""
    if c["kind"] == OFFER:
        n = len(c["people"])
        return head + ((f"ఈ వారం {n} మందికి మీ దగ్గర కొన్నవి అయిపోవచ్చు" if n > 1 else f"ఈ వారం {c['who']} కి మీ దగ్గర కొన్నవి అయిపోవచ్చు"),
                       (f"इस हफ़्ते {n} लोगों का आपसे लिया सामान ख़त्म हो सकता है" if n > 1 else f"इस हफ़्ते {c['who']} का आपसे लिया सामान ख़त्म हो सकता है"),
                       (f"What {n} people bought from you may run out this week" if n > 1 else f"What {c['who']} bought from you may run out this week"))[at]
    if c["kind"] == "no_messages":
        return head + ((f"{c['name']} కి ఇలాంటి మెసేజ్‌లు వద్దు", f"{c['name']} को ऐसे मैसेज नहीं", f"No such messages to {c['name']}") if c["on"] else
                       (f"{c['name']} కి మళ్ళీ మెసేజ్ పంపొచ్చు", f"{c['name']} को फिर मैसेज भेज सकते हैं", f"{c['name']} may get messages again"))[at]
    new = (f" (కొత్త కస్టమర్, {c['phone']})", f" (नया ग्राहक, {c['phone']})", f" (new customer, {c['phone']})")[at] if c["new"] else ""
    end = _date_words(c["end"], today, language)
    return head + (f"{c['name']}{new}: {c['days']} రోజులకి సరిపోతుంది, {end} కి అయిపోతుంది", f"{c['name']}{new}: {c['days']} दिन चलेगा, {end} को ख़त्म",
                   f"{c['name']}{new}: lasts {c['days']} days, runs out on {end}")[at]


ASK = {OFFER: ("మెసేజ్‌లు సిద్ధం చేశాను, చూపించనా?", "मैसेज तैयार हैं, दिखाऊँ?", "I have the messages ready. Shall I show them?"),
       "lasts": ("గుర్తు పెట్టుకోనా?", "याद रखूँ?", "Shall I remember it?"), "no_messages": ("అలాగే ఉంచనా?", "ऐसे ही रखूँ?", "Shall I keep it so?")}
DONE = {"lasts": ("గుర్తు పెట్టుకున్నాను. ", "याद रख लिया। ", "I will remember. "), "no_messages": ("సరే. ", "ठीक है। ", "Okay. ")}


def also(out: dict[str, Any], desk: Any, language: str) -> dict[str, Any]:
    """Once a day, after an answer that asks nothing: who may run out, and the messages are ready ("I have prepared this for you")."""
    from app.services.shop_talk import CHIPS, _at, question

    if desk.out is None or out.get("chips") or out.get("page") or out.get("billed") or out["state"].get("waiting"):  # never beside a bill: the counter is busy
        return out
    today = desk.now().date()
    shops = sorted((s for s in desk.shops if desk._may(s, "customers")), key=lambda s: s["id"] != desk.in_view)
    for shop in shops:
        if not desk.out.may_ask(shop["id"], today):
            continue
        rows = [p for p in desk.out.soon(shop["id"], today) if not p["made"]][:SHOWN]
        if not rows:
            continue
        change = {"kind": OFFER, "business": shop["id"], "shop": shop["name"] if len(desk.shops) > 1 else "", "name": shop["name"], "who": rows[0]["name"], "people": [p["phone"] for p in rows]}
        at = _at(language)
        said = all(p["name"] in out["reply"] for p in rows)  # they asked about these very people: only the message is new
        more = ASK[OFFER][at] if said else ("ఇంకోటి: ", "एक और बात: ", "One more thing: ")[at] + question([change], language, today)
        reply = out["reply"] + "\n\n" + more
        talk = [*out["state"]["talk"][:-1], {"role": "assistant", "text": reply}]
        desk.out.asked(shop["id"], today)
        return {**out, "reply": reply, "chips": list(CHIPS.get(language, CHIPS["en"])),
                "state": {**out["state"], "talk": talk, "last": reply, "asked": True, "waiting": {"id": "runsout", "changes": [change]}}}
    return out


def answer(desk: Any, c: dict[str, Any], yes: bool, language: str) -> str:
    """Their yes or no to that question."""
    from app.services.shop_talk import _at

    if not yes:
        desk.out.asked(c["business"], desk.now().date(), QUIET)
        return ("సరే. వారం పాటు దీని గురించి అడగను.", "ठीक है। एक हफ़्ता इसके बारे में नहीं पूछूँगी।", "Okay. I will not ask about it for a week.")[_at(language)]
    desk.in_view = c["business"]
    desk.look()
    return messages(desk, "", language)
