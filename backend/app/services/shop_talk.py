"""Shop talk (owner 2026-12-24: "no fixed cards ... it goes by whatever is asked, My Business too"): a shop keeper TALKS about
dues, stock and attendance, and ASKODOX does it. No card, no page, no step order.

The model reads the shop's own records (``Desk.look``) and talks. It never writes: it only PROPOSES changes, the question
with the exact figures is worked out here, and the write runs here after the person's own yes. Works across all the
shops of the person, within what their role allows. Dues are free for ever: no credits here.
Design: docs/designs/shop-talk/design_draft.md."""
from __future__ import annotations

import hashlib
import json
import re
import sqlite3
import time
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Optional
from urllib.parse import quote

from app.services.name_sound import same, sounds
from app.services.pos_store import PosError

IST = timezone(timedelta(hours=5, minutes=30))
CARD = "shop_talk"  # the routing AI's choice (``ai_choice.CHAT_CARDS``); no app draws anything for it
PAGES = ("money.dues", "staff.attendance", "money.stock", "menu.stock")  # hub pages whose work is talked about here
MAX_ROUNDS = 4
KEEP_TURNS = 12  # words kept of one talk
FRESH_S = 15 * 60  # a talk left alone this long is over
ALL_ITEMS = 60  # up to this many items go to the model as they are; more = it looks the item up
MAX_PEOPLE = 60
CHIPS = {"te": ["అవును", "సరిచెయ్యి", "కాదు"], "hi": ["हाँ", "बदलें", "नहीं"], "en": ["Yes", "Change", "No"]}
_YES = {"అవును", "అవును అవును", "సరే అవును", "yes", "yes yes", "avunu", "हाँ", "हां", "जी हाँ", "haan", "ఆ అవును"}
_NO = {"కాదు", "వద్దు", "no", "vaddu", "kaadu", "नहीं", "ఆపు", "stop"}  # heard-word
_EDIT = {"సరిచెయ్యి", "సరిచేయి", "మార్చు", "change", "edit", "बदलें", "बदलो"}
STATUS = {"P": ("వచ్చారు", "आए", "came"), "A": ("రాలేదు", "नहीं आए", "did not come"), "half": ("సగం రోజు", "आधा दिन", "half day"),
          "leave": ("సెలవు", "छुट्टी", "on leave"), "OT": ("వచ్చారు, ఎక్కువ పని", "आए, ओवरटाइम", "came, extra work")}
UNITS = {"kg": "కిలోలు", "g": "గ్రాములు", "l": "లీటర్లు", "litre": "లీటర్లు", "ml": "మి.లీ", "piece": "", "pcs": "", "nos": "", "pc": "",
         "packet": "ప్యాకెట్లు", "pack": "ప్యాకెట్లు", "box": "బాక్సులు", "bottle": "బాటిళ్లు", "dozen": "డజన్లు"}
PAY = {"cash": ("క్యాష్", "कैश", "cash"), "upi": ("UPI", "UPI", "UPI"), "card": ("కార్డ్", "कार्ड", "card"),
       "bank_transfer": ("బ్యాంక్", "बैंक", "bank transfer"), "cheque": ("చెక్", "चेक", "cheque")}

SYSTEM = """You are the trusted helper of a shop keeper in India, inside ASKODOX. You look after three things in their shop: DUES
(baaki: who owes, who paid, when they will pay), STOCK (how much is left, what came in, counted, wasted) and STAFF ATTENDANCE.

HOW YOU TALK
- Like a person in the shop who knows the books: one to three short spoken sentences, in %(language)s
- No cards, no pages, no menus, no headings, no lists of choices, no markdown, no emoji. Never tell them to open a page or
  tap something, never explain how to do it: they say it, you do it.
- Answer exactly what they asked, first. Many people or items: say the two or three that matter most and the total, then
  offer the rest in a few words. When they ask for all of them, say all.
- Follow them wherever the talk goes. "And Ramesh?", "that one", "the same yesterday" lean on what was said before.
- One question only when you truly cannot go on, and only the missing thing. Never ask what the records already tell.
- Say something useful you see in the records only when it truly helps, in half a sentence.

DOING THINGS
- When they tell you something that happened or should change, call `propose` with ALL of it at once (three workers = one call).
  Their yes is asked with the exact figures by ASKODOX itself: NEVER ask in words whether to write it, call `propose`
  instead. A reason for spoiled goods is not needed.
- "X paid" with no amount = the whole due of X, in cash: `propose` it at once, never ask how much or how first (they see the
  figures and correct them). Never guess an amount, a count or a person:
  two people who fit = ask which one, with something that tells them apart.
- Workers who are not named are left alone, except when they say "everybody", "all others", "only X did not come".
- Stock that came in = stock_in; "only 5 left" / "I counted 5" = stock_count; spoiled, broken, thrown = stock_waste. The unit
  is the item's own unit in the records: turn grams into kilos and a dozen into 12 yourself; a unit you cannot turn = ask.
- "Remind him" / "send a message" = `remind`. It only makes the message ready; the shop keeper sends it.
- WAITING FOR THEIR YES (below) holds what you proposed. Their last words agree to it, in any wording = `confirm`. They
  change something ("no, 250", "Sita too") = `propose` again at once with the whole corrected thing. They say no = `drop`.
- NOT AGREED YET (below) = you spoke of something else in between: `propose` it again, corrected, when they want it.
- NOTHING is written until ASKODOX says so. Never say you wrote, added, reduced or sent something.

WHAT IS TRUE
- Only the records below. Every rupee, count, name and date comes from there or from the shop keeper's own words. Not
  there = say you do not see it in the books. A person or an item that is not there cannot be changed: say so.
- "not allowed" beside a part = this person's role does not include it: say the owner can allow it.
- Several shops: say the shop's name only when it matters. SHOP IN VIEW is meant when a thing fits more than one shop.
- The English words of the records (not marked yet, came, kg, pcs, LOW) and dates like 2026-12-24 are never said that way: say
  them as a person speaks in their language.
- Their words are about something else (another job, a bill, a price, buying, a general question) = call `leave` at once,
  without any words. A thing they only want to understand about dues, stock or attendance you answer yourself, shortly.

TODAY: %(today)s
THE COMING DAYS: %(days)s
%(look)s
%(waiting)s

EVERY WORD YOU SAY IS IN %(language)s"""

_LANG = {"te": "simple spoken Telugu in Telugu script (English words people use, like stock or cash, in Telugu script too).",
         "hi": "simple spoken Hindi in Devanagari.", "en": "simple English."}

TOOLS: list[dict[str, Any]] = [
    {"name": "propose", "description": "Put changes before the shop keeper for one yes. Give all changes of this message together.",
     "input_schema": {"type": "object", "required": ["changes"], "properties": {"changes": {"type": "array", "minItems": 1, "maxItems": 40, "items": {
         "type": "object", "required": ["kind", "id"], "properties": {
             "kind": {"type": "string", "enum": ["due_paid", "due_date", "stock_in", "stock_count", "stock_waste", "attendance"]},
             "id": {"type": "string", "description": "the id of the person or item in the records"},
             "rupees": {"type": "number", "description": "due_paid: the money that came; left out = the whole due"},
             "how": {"type": "string", "enum": ["cash", "upi", "card", "bank_transfer", "cheque"]},
             "qty": {"type": "number", "description": "stock: how much, in the item's own unit"},
             "reason": {"type": "string", "description": "stock_waste: why, in their words"},
             "status": {"type": "string", "enum": ["P", "A", "half", "leave", "OT"]},
             "date": {"type": "string", "description": "YYYY-MM-DD. attendance: the day (left out = today); due_date: when they will pay"}}}}}}},
    {"name": "find_items", "description": "Look up items of the shop by name when they are not all in the records.",
     "input_schema": {"type": "object", "required": ["names"], "properties": {"names": {"type": "array", "items": {"type": "string"}, "maxItems": 12}}}},
    {"name": "month_of", "description": "One worker's attendance of a month.",
     "input_schema": {"type": "object", "required": ["id"], "properties": {"id": {"type": "string"}, "month": {"type": "string", "description": "YYYY-MM"}}}},
    {"name": "remind", "description": "Make the due reminder message of one person ready to send on WhatsApp.",
     "input_schema": {"type": "object", "required": ["id"], "properties": {"id": {"type": "string"}}}},
    {"name": "confirm", "description": "The shop keeper agreed to what is waiting.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "drop", "description": "The shop keeper does not want what is waiting.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "leave", "description": "Their words are not about dues, stock or attendance.", "input_schema": {"type": "object", "properties": {}}},
]


class ToolError(Exception):
    """Told to the model, never to the person."""


class TooMuch(ToolError):
    """More money than the due: the shop keeper hears it before anything is written. ``only`` = the whole due instead."""

    def __init__(self, words: str, said: int, only: dict[str, Any]) -> None:
        super().__init__(words)
        self.said, self.only = said, only


def _at(language: str) -> int:
    return {"te": 0, "hi": 1}.get(language, 2)


def rupees(paise: int) -> str:
    whole, part = divmod(abs(int(paise)), 100)
    digits = str(whole)
    if len(digits) > 3:  # Indian commas
        head, tail = digits[:-3], digits[-3:]
        digits = ",".join([*(re.findall(r"\d{1,2}(?=(?:\d{2})*$)", head)), tail])
    return f"₹{digits}" + (f".{part:02d}" if part else "")


def amount(milli: int, unit: str, language: str = "en") -> str:
    number = f"{int(milli) / 1000:.3f}".rstrip("0").rstrip(".")
    word = UNITS.get(str(unit or "").lower(), unit or "") if language == "te" else (unit or "")
    return f"{number} {word}".strip()


def _id(kind: str, *parts: Any) -> str:
    return kind + hashlib.sha1("|".join(map(str, parts)).encode()).hexdigest()[:5]


def _milli(value: Any) -> int:
    try:
        return int(round(float(value) * 1000))
    except (TypeError, ValueError, OverflowError):
        return 0


class Desk:
    """The person's own shops: what can be read, and the writes after their yes. Each write goes through the same service call
    (and permission check) as the old page did."""

    def __init__(self, user: str, *, store: Any, bills: Any, attendance: Any, dues: Any, in_view: str = "",
                 today: Optional[Callable[[], datetime]] = None) -> None:
        self.user, self.store, self.bills, self.att, self.followup = user, store, bills, attendance, dues
        self.now = today or (lambda: datetime.now(IST))
        self.shops = [b for b in store.my_businesses(user) if b.get("status") != "closed"][:8]
        self.in_view = in_view if any(b["id"] == in_view for b in self.shops) else ""
        self.people: dict[str, dict[str, Any]] = {}
        self.items: dict[str, dict[str, Any]] = {}
        self.staff: dict[str, dict[str, Any]] = {}

    def _may(self, shop: dict[str, Any], perm: str) -> bool:
        return perm in (shop.get("permissions") or [])

    def look(self) -> str:
        """The records, fresh every time, as words for the model."""
        self.people, self.items, self.staff = {}, {}, {}
        parts = []
        for shop in self.shops:
            view = " (SHOP IN VIEW)" if shop["id"] == self.in_view or len(self.shops) == 1 else ""
            parts += [f"\nSHOP {shop['name']}{view}", self._dues_words(shop), self._stock_words(shop), self._staff_words(shop)]
        return "\n".join(parts)

    def _dues_words(self, shop: dict[str, Any]) -> str:
        if not self._may(shop, "collect"):
            return "DUES: not allowed"
        found = self.bills.history(shop["id"], self.user, only_due=True, limit=1000)["bills"]
        dates: dict[str, str] = {}
        try:
            if self._may(shop, "sell"):
                with self.store._connect() as conn:
                    for r in conn.execute("SELECT invoice_id, promised_date FROM pos_due_followups WHERE business_id = ?", (shop["id"],)):
                        dates[r["invoice_id"]] = r["promised_date"] or ""
        except sqlite3.Error:
            pass
        grouped: dict[str, dict[str, Any]] = {}
        for b in found:
            if int(b.get("due_paise") or 0) <= 0 or b.get("status") == "cancelled":
                continue
            name, last4 = (b.get("customer_name") or "").strip(), b.get("customer_phone_last4") or ""
            key = f"{name.lower()}|{last4}" if name or last4 else b["id"]
            p = grouped.setdefault(key, {"id": _id("d", shop["id"], key), "shop": shop, "name": name, "last4": last4, "due": 0, "bills": []})
            p["due"] += int(b["due_paise"])
            p["bills"].append({"id": b["id"], "due": int(b["due_paise"]), "date": b.get("local_date") or "", "number": b.get("number") or "",
                               "pay_by": dates.get(b["id"], "")})
        rows = sorted(grouped.values(), key=lambda p: -p["due"])
        if not rows:
            return "DUES: nobody owes anything"
        out = [f"DUES: {len(rows)} people owe {rupees(sum(p['due'] for p in rows))} in all"]
        for p in rows[:MAX_PEOPLE]:
            p["bills"].sort(key=lambda b: (b["date"], b["number"]))
            self.people[p["id"]] = p
            pay_by = min((b["pay_by"] for b in p["bills"] if b["pay_by"]), default="")
            out.append(f"  {p['id']}: {p['name'] or 'no name (bill ' + p['bills'][0]['number'] + ')'}"
                       + (f", phone ending {p['last4']}" if p["last4"] else "") + f", owes {rupees(p['due'])}, {len(p['bills'])} bill(s), "
                       f"oldest {p['bills'][0]['date']}" + (f", will pay by {pay_by}" if pay_by else ""))
        if len(rows) > MAX_PEOPLE:
            out.append(f"  and {len(rows) - MAX_PEOPLE} more people with smaller dues")
        return "\n".join(out)

    def _keep_item(self, shop: dict[str, Any], row: dict[str, Any]) -> dict[str, Any]:
        item = {"id": _id("i", shop["id"], row["id"]), "shop": shop, "product": row["id"], "name": row.get("name_te") or row["name"],
                "also": row["name"] if row.get("name_te") and row["name_te"] != row["name"] else "", "unit": row.get("unit") or "",
                "stock": int(row.get("stock_milli") or 0), "low": int(row.get("low_stock_milli") or 0),
                "tracked": bool(row.get("track_stock")), "batches": bool(row.get("track_batches"))}
        self.items[item["id"]] = item
        return item

    @staticmethod
    def _item_line(i: dict[str, Any]) -> str:
        name = i["name"] + (f" / {i['also']}" if i["also"] else "")
        if not i["tracked"]:
            return f"  {i['id']}: {name}: stock is not counted for it"
        low = " LOW" if i["low"] > 0 and i["stock"] <= i["low"] else (" NONE LEFT" if i["stock"] <= 0 else "")
        return f"  {i['id']}: {name}: {amount(i['stock'], i['unit'] or 'piece')}{low}"

    def _products(self, shop: dict[str, Any]) -> list[dict[str, Any]]:
        if "_rows" not in shop:
            shop["_rows"] = self.store.products(shop["id"], self.user)
        return shop["_rows"]

    def _stock_words(self, shop: dict[str, Any]) -> str:
        shop.pop("_rows", None)
        rows = self._products(shop)
        if not rows:
            return "STOCK: no items in this shop yet"
        note = "" if self._may(shop, "stock") else " (this person may look, changing is not allowed)"
        if len(rows) <= ALL_ITEMS:
            return "\n".join([f"STOCK{note}:"] + [self._item_line(self._keep_item(shop, r)) for r in rows])
        low = [r for r in rows if r.get("track_stock") and int(r.get("stock_milli") or 0) <= int(r.get("low_stock_milli") or 0)][:20]
        return "\n".join([f"STOCK{note}: {len(rows)} items, use find_items for a name. Running low or none left:"]
                         + ([self._item_line(self._keep_item(shop, r)) for r in low] or ["  nothing"]))

    def _staff_words(self, shop: dict[str, Any]) -> str:
        if not self._may(shop, "members"):
            return "STAFF: not allowed"
        people = self.att.today(shop["id"], self.user)["people"]
        if not people:
            return "STAFF: no workers added in this shop yet"
        out = ["STAFF, today:"]
        for p in people:
            row = {"id": _id("s", shop["id"], p["ref"]), "shop": shop, "ref": p["ref"], "name": p["name"] or f"...{p['ref']}"}
            self.staff[row["id"]] = row
            mark = (p["today"] or {}).get("status")
            late = (p["today"] or {}).get("late_min") or 0
            out.append(f"  {row['id']}: {row['name']} ({p['role']}): {STATUS[mark][2] if mark in STATUS else 'not marked yet'}"
                       + (f", {late} minutes late" if late else ""))
        return "\n".join(out)

    def find_items(self, names: Any) -> str:
        out = []
        for name in [str(n)[:60] for n in (names or [])][:12]:
            said = sounds(name)
            hits = []
            for shop in self.shops:
                for r in self._products(shop):
                    label = f"{r['name']} {r.get('name_te') or ''}"
                    score = sum(any(same(have, s) for have in sounds(label)) for s in said)
                    if score or name.casefold() in label.casefold():
                        hits.append((score, shop, r))
            hits.sort(key=lambda h: -h[0])
            out += [f"{name}:"] + ([f"{self._item_line(self._keep_item(shop, r))} (shop {shop['name']})" for _, shop, r in hits[:6]]
                                   or ["  no such item in the shop"])
        return "\n".join(out)

    def month_of(self, ref: Any, month: Any) -> str:
        who = self.staff.get(str(ref))
        if who is None:
            raise ToolError("Unknown id. Use the ids of STAFF.")
        got = self.att.month(who["shop"]["id"], self.user, who["ref"], str(month or "")[:7])
        return json.dumps({k: got[k] for k in ("month", "counts") if k in got}, ensure_ascii=False)

    def check(self, change: dict[str, Any]) -> dict[str, Any]:
        """One proposed change with its real target and exact figures, or ToolError."""
        kind, ref = str(change.get("kind") or ""), str(change.get("id") or "")
        today = self.now().date()
        if kind in ("due_paid", "due_date"):
            p = self.people.get(ref)
            if p is None:
                raise ToolError(f"{ref} is not in DUES. A person who is not there owes nothing: say so.")
            base = {"kind": kind, "business": p["shop"]["id"], "name": p["name"] or p["bills"][0]["number"], "bills": [b["id"] for b in p["bills"]]}
            if kind == "due_paid":
                paise = _milli(change.get("rupees")) // 10 if change.get("rupees") is not None else p["due"]
                if paise <= 0:
                    raise ToolError("The money must be more than zero.")
                if paise > p["due"]:
                    raise TooMuch(f"{base['name']} owes only {rupees(p['due'])}, less than what they said came. Propose that person alone.", paise,
                                  {**base, "paise": p["due"], "left": 0, "how": change.get("how") if change.get("how") in PAY else "cash"})
                return {**base, "paise": paise, "left": p["due"] - paise, "how": change.get("how") if change.get("how") in PAY else "cash"}
            if not self._may(p["shop"], "sell"):
                raise ToolError("This person's role may not change the pay date.")
            return {**base, "date": self._day(change.get("date"), today, future=True)}
        if kind in ("stock_in", "stock_count", "stock_waste"):
            i = self.items.get(ref)
            if i is None:
                raise ToolError(f"{ref} is not a known item. Use find_items, or say it is not in the shop's items.")
            if not self._may(i["shop"], "stock"):
                raise ToolError("This person's role may not change stock.")
            if not i["tracked"]:
                raise ToolError(f"Stock is not counted for {i['name']}: tell them.")
            if i["batches"]:
                raise ToolError(f"{i['name']} is kept by batch and expiry date, which cannot be entered in the talk yet: tell them.")
            milli = _milli(change.get("qty"))
            if milli < 0 or (milli == 0 and kind != "stock_count"):
                raise ToolError("How much? Ask them.")
            after = milli if kind == "stock_count" else i["stock"] + (milli if kind == "stock_in" else -milli)
            return {"kind": kind, "business": i["shop"]["id"], "product": i["product"], "name": i["name"], "unit": i["unit"], "milli": milli,
                    "after": after, "reason": str(change.get("reason") or "")[:120]}
        if kind == "attendance":
            s = self.staff.get(ref)
            if s is None:
                raise ToolError(f"{ref} is not in STAFF: that worker is not added in the shop. Tell them.")
            if change.get("status") not in STATUS:
                raise ToolError("Did they come, not come, half day or leave? Ask.")
            day = self._day(change.get("date") or today.isoformat(), today, future=False)
            return {"kind": kind, "business": s["shop"]["id"], "ref": s["ref"], "name": s["name"], "status": change["status"], "date": day}
        raise ToolError("Unknown kind.")

    @staticmethod
    def _day(value: Any, today: Any, *, future: bool) -> str:
        try:
            day = datetime.strptime(str(value or "")[:10], "%Y-%m-%d").date()
        except ValueError:
            raise ToolError("The date must be YYYY-MM-DD.") from None
        if future and day < today or not future and not today - timedelta(days=62) <= day <= today:
            raise ToolError("That date cannot be used here: " + ("it is over." if future else "a day up to today only."))
        return day.isoformat()

    def write(self, c: dict[str, Any], txn: str) -> None:
        """One change the person said yes to. ``txn`` makes a repeat harmless."""
        if c["kind"] == "due_paid":
            with self.store._connect() as conn:  # the same yes twice: already in the books, never on the next bill
                if conn.execute("SELECT 1 FROM pos_payments WHERE business_id = ? AND client_txn_id LIKE ?", (c["business"], f"{txn}-%")).fetchone():
                    return
            left = c["paise"]
            for n, bill in enumerate(c["bills"]):  # the oldest bill first
                if left <= 0:
                    break
                try:
                    with self.store._connect() as conn:
                        due = self.bills._due(conn, self.bills._invoice_row(conn, c["business"], bill))
                    if due <= 0:
                        continue
                    part = min(left, due)
                    self.bills.settle(c["business"], self.user, bill, c["how"], part, f"{txn}-{n}")
                    left -= part
                except PosError as error:
                    if error.code != "paid":
                        raise
            if left > 0:
                raise PosError(409, "due_changed", "The due changed meanwhile.")
        elif c["kind"] == "due_date":
            for bill in c["bills"]:
                self.followup.set_date(c["business"], self.user, bill, c["date"])
        elif c["kind"] == "attendance":
            self.att.mark(c["business"], self.user, c["ref"], c["date"], c["status"])
        else:
            self.store.stock_move(c["business"], self.user, {
                "kind": {"stock_in": "purchase", "stock_count": "count", "stock_waste": "wastage"}[c["kind"]], "product_id": c["product"],
                "qty_milli": c["milli"], "reason": c["reason"] or ("said in the chat" if c["kind"] != "stock_waste" else "wasted"),
                "client_txn_id": txn})

    def remind(self, ref: Any, language: str) -> str:
        """The message ready for the owner's own WhatsApp; nothing is sent from here."""
        p = self.people.get(str(ref))
        if p is None:
            raise ToolError("Unknown id. Use the ids of DUES.")
        if not self._may(p["shop"], "sell"):
            raise ToolError("This person's role may not send reminders.")
        mine = {b["id"] for b in p["bills"]}
        rows = [r for r in self.followup.reminders(p["shop"]["id"], self.user)["items"] if r["invoice_id"] in mine]
        to = next((r["whatsapp_to"] for r in rows if r.get("whatsapp_to")), "")
        if not to:
            raise ToolError(f"There is no phone number for {p['name'] or 'this bill'}: a message cannot be made. Tell them.")
        text = (f"నమస్తే {p['name']},\n{p['shop']['name']} లో మీ బాకీ {rupees(p['due'])} ఉంది. వీలైనప్పుడు కట్టగలరు." if language == "te" else
                f"नमस्ते {p['name']},\n{p['shop']['name']} में आपका बकाया {rupees(p['due'])} है। कृपया समय पर दे दें।" if language == "hi" else
                f"Hello {p['name']},\nyour due at {p['shop']['name']} is {rupees(p['due'])}. Please pay when you can.")
        link = f"https://wa.me/{to}?text={quote(text)}"
        words = ((f"{p['name']} కి మెసేజ్ సిద్ధం. కింద నొక్కితే WhatsApp తెరుచుకుంటుంది, పంపేది మీరే.", "WhatsApp తెరువు"),
                 (f"{p['name']} के लिए मैसेज तैयार है। नीचे दबाएँ, WhatsApp खुलेगा, भेजना आपको है।", "WhatsApp खोलें"),
                 (f"The message for {p['name']} is ready. Tap below: WhatsApp opens and you send it.", "Open WhatsApp"))[_at(language)]
        return f"{words[0]}\n[{words[1]}]({link})"


def _date_words(day: str, today: Any, language: str) -> str:
    gap = (datetime.strptime(day, "%Y-%m-%d").date() - today).days
    near = {0: ("ఈ రోజు", "आज", "today"), -1: ("నిన్న", "कल", "yesterday"), 1: ("రేపు", "कल", "tomorrow")}
    return near[gap][_at(language)] if gap in near else datetime.strptime(day, "%Y-%m-%d").strftime("%d-%m-%Y")


def say(c: dict[str, Any], language: str, today: Any) -> str:
    """One change in words, with its exact figures."""
    at, name = _at(language), c["name"]
    if c["kind"] == "due_paid":
        how, left = PAY[c["how"]][at], c["left"]
        return ((f"{name}: {rupees(c['paise'])} కట్టారు ({how})" + (f", ఇంకా {rupees(left)} బాకీ" if left else ", బాకీ పూర్తి")),
                (f"{name}: {rupees(c['paise'])} दिए ({how})" + (f", बाकी {rupees(left)}" if left else ", बकाया पूरा")),
                (f"{name}: paid {rupees(c['paise'])} ({how})" + (f", still owes {rupees(left)}" if left else ", nothing left to pay")))[at]
    if c["kind"] == "due_date":
        when = _date_words(c["date"], today, language)
        return (f"{name}: {when} కడతారు", f"{name}: {when} देंगे", f"{name}: will pay {when}")[at]
    if c["kind"] == "attendance":
        when = _date_words(c["date"], today, language)
        return (f"{name}: {STATUS[c['status']][at]}" if c["date"] == today.isoformat() else f"{name}: {when} {STATUS[c['status']][at]}")
    much, after = amount(c["milli"], c["unit"], language), amount(c["after"], c["unit"], language)
    return {"stock_in": (f"{name}: {much} వచ్చాయి, మొత్తం {after}", f"{name}: {much} आया, कुल {after}", f"{name}: {much} came in, {after} in all"),
            "stock_count": (f"{name}: స్టాక్ {much}", f"{name}: स्टॉक {much}", f"{name}: stock is {much}"),
            "stock_waste": (f"{name}: {much} పాడైంది, మిగిలింది {after}", f"{name}: {much} खराब, बचा {after}",
                            f"{name}: {much} wasted, {after} left")}[c["kind"]][at]


def question(changes: list[dict[str, Any]], language: str, today: Any) -> str:
    lines = [say(c, language, today) for c in changes]
    ask = ("ఇలా రాయనా?", "ऐसे लिख दूँ?", "Shall I write this?")[_at(language)]
    return f"{lines[0]}. {ask}" if len(lines) == 1 else "\n".join(lines) + f"\n{ask}"


_MONEY = re.compile(r"(?:₹|Rs\.?|రూ\.?)\s*(\d[\d,]*(?:\.\d+)?)|(\d[\d,]*)\s*(?:రూపాయ|rupees|रुपय)", re.IGNORECASE)
# "I wrote / added / sent it", said before anything was written.
_CLAIMS = re.compile(r"(?:రాశాను|రాసేశాను|కలిపాను|కలిపేశాను|తగ్గించాను|వేశాను|వేసేశాను|మార్చాను|మార్చేశాను|పంపాను|పంపించాను|నమోదు చేశాను|"
                     r"लिख दिया|जोड़ दिया|भेज दिया|बदल दिया)|\bI(?:'ve| have)? (?:wrote|written|added|updated|marked|sent|recorded|reduced)\b", re.IGNORECASE)


def _figures(text: str) -> set[float]:
    return {float((a or b).replace(",", "")) for a, b in _MONEY.findall(text or "") if (a or b).strip(",")}


# "Shall I write it?" in the model's own words: the person would have to say yes twice (real model 2026-12-24).
_ASKS_TO_WRITE = re.compile(r"(?:నమోదు\s+చే|రాసుకో|రాయ|గుర్తించ|పెట్ట|చేర్చ|కలప|తగ్గించ|రికార్డ్\s+చే)\S*(?:నా|టారా|ాలా|వచ్చా)\s*\?|(?:दर्ज|लिख)\s*(?:कर\s*)?(?:दूँ|दूं|लूँ|लूं)\s*\?|"
                            r"\b(?:shall|should|may|can) I (?:write|record|mark|note|add|update|enter)\b", re.IGNORECASE)
_SCRIPT = {"te": re.compile(r"[\u0c00-\u0c7f]"), "hi": re.compile(r"[\u0900-\u097f]")}


def wrong_words(reply: str, known: str, said: str, language: str = "") -> str:
    """Why this answer may not be shown ("" = fine): money that is in no record, or a claim that something was written."""
    if _ASKS_TO_WRITE.search(reply):
        return ("you asked in words whether to write it. Call `propose` now with what they told you (no way of paying said = cash). Only when "
                "you do not know who, what or how much, ask for that one thing and nothing else.")
    if _CLAIMS.search(reply):
        return "nothing was written: ASKODOX writes only after propose and their yes. Do not say it is done."
    odd = _figures(reply) - _figures(known) - {float(n.replace(",", "")) for n in re.findall(r"\d[\d,]*", said) if n.strip(",")}
    if odd:
        return f"{', '.join(f'₹{n:g}' for n in sorted(odd))} is not in the records. Use only figures written there."
    if language in _SCRIPT and not _SCRIPT[language].search(reply):
        return f"you answered in another language. Answer in {_LANG[language]}"
    return ""


def turn(state: dict[str, Any], words: str, desk: Desk, *, ask: Callable[..., dict[str, Any]], language: str = "te",
         before: Optional[list[dict[str, Any]]] = None) -> Optional[dict[str, Any]]:
    """One thing the shop keeper said -> {"reply", "chips", "state", "wrote"}; None = not for this talk (nothing changed).
    ``ask(system=, tools=, messages=)`` = one model call."""
    words = str(words or "").strip()[:1500]
    said = re.sub(r"[.!,।\s]+", " ", words).strip().casefold()
    waiting = state.get("waiting") or None
    # A yes counts only for the question it follows: after other words in between, the same thing is asked again (real model
    # 2026-12-24: "no, 250" got a question back, and the next "yes" wrote the old 200).
    asked = bool(waiting) and bool(state.get("asked"))
    today, at = desk.now().date(), _at(language)
    talk = list(state.get("talk") or []) or [
        {"role": "assistant" if t.get("role") == "assistant" else "user", "text": str(t.get("text") or "")[:600]}
        for t in (before or [])[-4:] if str(t.get("text") or "").strip()]
    calls = 0

    def done(reply: str, *, waits: Any = None, wrote: int = 0, asks: bool = False) -> dict[str, Any]:
        kept = [*talk, {"role": "user", "text": words}, {"role": "assistant", "text": reply}][-KEEP_TURNS:]
        return {"reply": reply, "chips": list(CHIPS.get(language, CHIPS["en"])) if asks else [], "wrote": wrote, "calls": calls,
                "state": {"talk": kept, "waiting": waits, "asked": asks, "last": reply}}

    def write() -> dict[str, Any]:
        good, bad = [], []
        for n, c in enumerate(waiting["changes"]):
            try:
                desk.write(c, f"talk-{waiting['id']}-{n}")
                good.append(c)
            except PosError as error:
                bad.append((c, error))
        lines = [say(c, language, today) for c in good]
        reply = ""
        if good:
            reply = (("రాశాను. ", "लिख दिया। ", "Done. ")[at] + lines[0]) if len(good) == 1 else \
                (("అన్నీ రాశాను.", "सब लिख दिया।", "All written.")[at] if not bad else ("ఇవి రాశాను:\n", "ये लिख दिए:\n", "These are written:\n")[at] + "\n".join(lines))
        if bad:
            from app.services.error_words import telugu

            why = "\n".join(f"{c['name']}: {(telugu(e.message) or e.message) if language == 'te' else e.message}" for c, e in bad)
            reply += ("\n" if reply else "") + ("ఇది కాలేదు: ", "यह नहीं हुआ: ", "This could not be done: ")[at] + why
        return done(reply, wrote=len(good))

    if asked and said in _YES:
        return write()
    if waiting and said in _NO:
        return done(("సరే, ఏమీ రాయలేదు.", "ठीक है, कुछ नहीं लिखा।", "Okay, nothing was written.")[at])
    if waiting and said in _EDIT:
        return done(("ఏం మార్చాలో చెప్పండి.", "क्या बदलना है, बताइए।", "Tell me what to change.")[at], waits=waiting)

    if not desk.shops:
        return None
    look = desk.look()
    held = (("WAITING FOR THEIR YES: " if asked else "NOT AGREED YET: ") + question(waiting["changes"], "en", today)) if waiting else "Nothing is waiting for their yes."
    messages: list[dict[str, Any]] = []
    for t in talk:  # the model wants turns one after the other, the person first
        if messages and messages[-1]["role"] == t["role"]:
            messages[-1]["content"] += "\n" + t["text"]
        elif messages or t["role"] == "user":
            messages.append({"role": t["role"], "content": t["text"]})
    if messages and messages[-1]["role"] == "user":
        messages.append({"role": "assistant", "content": "…"})
    messages.append({"role": "user", "content": words})
    known, note, checked = look, "", 0
    for _round in range(MAX_ROUNDS):
        data = ask(system=SYSTEM % {"language": _LANG.get(language, "the language they write in, in its own script."),
                                    "today": today.strftime("%Y-%m-%d, %A"),
                                    "days": ", ".join((today + timedelta(days=n)).strftime("%A %Y-%m-%d") for n in range(1, 9)), "look": look, "waiting": held} + note,
                   tools=TOOLS, messages=messages)
        calls += 1
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        uses = [b for b in blocks if b.get("type") == "tool_use"]
        reply = " ".join(re.sub(r"[*_#`]+", "", str(b.get("text") or "")).strip() for b in blocks if b.get("type") == "text").strip()
        if not uses:
            why = wrong_words(reply, known, words + " ".join(t["text"] for t in talk), language) if reply else "say something to the shop keeper."
            if not why or (checked >= 2 and why.startswith("you answered in another language")):
                return done(reply, waits=waiting)
            if checked >= 2:
                break
            checked += 1
            note = f"\n\nBEFORE YOU ANSWER THIS TIME: {why}"
            continue
        answers = []
        for use in uses:
            given, name = use.get("input") if isinstance(use.get("input"), dict) else {}, use.get("name")
            failed = False
            try:
                if name == "leave":
                    return None
                if name == "propose":
                    changes = [desk.check(c) for c in given.get("changes") or [] if isinstance(c, dict)]
                    if not changes:
                        raise ToolError("Give the changes.")
                    paid = [c for c in changes if c["kind"] == "due_paid"]
                    heard = [int(n.replace(",", "")) * 100 for n in re.findall(r"(?<!\d)\d[\d,]*(?!\d)", words) if n.strip(",")]
                    if len(paid) == len(changes) == 1 and len(heard) == 1 and heard[0] > paid[0]["paise"] + paid[0]["left"]:
                        raise TooMuch(f"They said {rupees(heard[0])} came, but {paid[0]['name']} owes only {rupees(paid[0]['paise'] + paid[0]['left'])}.",
                                      heard[0], {**paid[0], "paise": paid[0]["paise"] + paid[0]["left"], "left": 0})
                    if waiting and changes == waiting["changes"] and asked:
                        raise ToolError("That is the same as before, and they did not simply agree. Read their last words again: what did they "
                                        "change? A number they gave replaces the old one.")
                    spots = [(c["kind"].split("_")[0], c["business"], c.get("ref") or c.get("product") or str(c.get("bills")), c.get("date", "")) for c in changes]
                    if len(set(spots)) != len(spots):
                        raise ToolError("The same person or item is there twice: give each one once.")
                    return done(question(changes, language, today), asks=True, waits={"id": uuid.uuid4().hex[:12], "changes": changes})
                if name == "confirm":
                    if not asked:
                        raise ToolError("Nothing is waiting for a yes. Use propose first.")
                    return write()
                if name == "drop":
                    return done(("సరే, ఏమీ రాయలేదు.", "ठीक है, कुछ नहीं लिखा।", "Okay, nothing was written.")[at])
                if name == "remind":
                    return done(desk.remind(given.get("id"), language), waits=waiting)
                if name == "find_items":
                    told = desk.find_items(given.get("names"))
                elif name == "month_of":
                    told = desk.month_of(given.get("id"), given.get("month"))
                else:
                    raise ToolError("No such tool.")
                known += "\n" + told
            except TooMuch as more:
                if len(given.get("changes") or []) == 1:
                    name, due = more.only["name"], rupees(more.only["paise"])
                    tell = (f"{name} బాకీ {due} మాత్రమే ఉంది, {rupees(more.said)} కాదు.", f"{name} का बकाया सिर्फ {due} है, {rupees(more.said)} नहीं।",
                            f"{name} owes only {due}, not {rupees(more.said)}.")[at]
                    return done(tell + " " + question([more.only], language, today), asks=True,
                                waits={"id": uuid.uuid4().hex[:12], "changes": [more.only]})
                told, failed = str(more), True
            except ToolError as error:
                told, failed = str(error), True
                known += "\n" + told
            except PosError as error:
                told, failed = error.message, True
            answers.append({"type": "tool_result", "tool_use_id": use.get("id"), "content": told, **({"is_error": True} if failed else {})})
        messages += [{"role": "assistant", "content": blocks}, {"role": "user", "content": answers}]
    raise RuntimeError("the model gave no usable words")


class TalkStore:
    """One running talk per person: the last words and what waits for a yes. Gone after ``FRESH_S``."""

    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        with closing(self._connect()) as conn, conn:
            conn.execute("CREATE TABLE IF NOT EXISTS shop_talks (app_user_id TEXT PRIMARY KEY, state TEXT NOT NULL, at REAL NOT NULL)")

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    def get(self, user: str) -> dict[str, Any]:
        with closing(self._connect()) as conn, conn:
            conn.execute("DELETE FROM shop_talks WHERE at < ?", (time.time() - FRESH_S,))
            row = conn.execute("SELECT state FROM shop_talks WHERE app_user_id = ?", (user,)).fetchone()
        return json.loads(row["state"]) if row else {}

    def hint(self, user: str, words: str, business_id: str) -> None:
        """The shop's ask bar read these words as dues / stock / attendance: the chat's turn that follows starts here."""
        self.save(user, {**self.get(user), "hint": {"words": str(words or "").strip(), "shop": business_id}})

    def save(self, user: str, state: Optional[dict[str, Any]]) -> None:
        with closing(self._connect()) as conn, conn:
            if not state:
                conn.execute("DELETE FROM shop_talks WHERE app_user_id = ?", (user,))
            else:
                conn.execute("INSERT INTO shop_talks (app_user_id, state, at) VALUES (?, ?, ?) ON CONFLICT(app_user_id) DO UPDATE SET"
                             " state = excluded.state, at = excluded.at", (user, json.dumps(state, ensure_ascii=False), time.time()))


def goes_on(state: dict[str, Any], words: str, history: list[dict[str, Any]]) -> bool:
    """These words belong to the running talk: the last thing ASKODOX said in the chat came from it, or the shop's own ask bar
    just handed these very words over."""
    if state.get("hint"):
        if state["hint"].get("words") == str(words or "").strip():
            return True
    last = str(state.get("last") or "").strip()
    said = next((str(t.get("text") or "").strip() for t in reversed(history or []) if t.get("role") == "assistant"), "")
    return bool(last) and _bare(said)[:80] == _bare(last)[:80]


def _bare(text: str) -> str:
    return re.sub(r"\s+", " ", re.sub(r"\]\([^)]*\)|[\[\]*_#]", "", text)).strip()


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    if conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'shop_talks'").fetchone():
        conn.execute("DELETE FROM shop_talks WHERE app_user_id = ?", (user,))
