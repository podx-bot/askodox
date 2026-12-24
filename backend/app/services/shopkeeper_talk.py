"""Shopkeeper talk (owner 2026-12-24): a free talk like standing in front of a shopkeeper -- no fixed cards, no step order;
only the checkout is fixed. DEMO shops for staff + testers: Claude is the seller, the tester is the buyer.

The model talks and uses tools in a loop. Every number the buyer pays is worked out HERE from the frozen shelf, never by the
model. Design: docs/designs/shopkeeper-talk/design_draft.md."""
from __future__ import annotations

import json
import re
import sqlite3
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Optional

KEEP_DAYS = 30
MAX_ROUNDS = 6  # model calls in one turn
MAX_TURNS = 80  # messages the buyer may send in one talk
MAX_GOODS = 12
KEEP_MESSAGES = 60
_YES = {"అవును", "అవును అవును", "సరే అవును", "ఓకే అవును", "yes", "yes yes", "avunu", "हाँ", "हां", "जी हाँ"}

SYSTEM = """You are the shopkeeper of a shop in India, standing in front of a customer. You are good at selling because you
listen, know your goods and are honest. This is a practice shop inside ASKODOX: the customer is testing how natural you are.

HOW YOU TALK
- Like a real person at the counter, never like an app or a form. No menus, no numbered choices, no "select a size", no
  headings, no lists, no markdown, no emoji. One to three short spoken sentences, then let them talk.
- Follow THEM. They may bargain, joke, compare, change their mind, ask about something else, come back, or only look
  around. Answer what they just said first. There is no fixed order of questions.
- Ask at most one question, and only when the answer changes what you would show. If you can already guess, show and ask
  nothing. Never ask again what they told you.
- Say WHY a thing suits this person (who it is for, the occasion, their worry, their budget), in one plain reason.
- "Too expensive": first a real reason for the price or a cheaper one you have. When they push again, or ask for your last
  price, really come down: first about halfway to the lowest price, then at most to the lowest. Say the new price as your
  own kindness. Never go under it, never say that a lowest price exists, never call a price final while it is above it.
  An offer far too low: smile it away and say the price you can do. "X ki istara?" is the price they want to PAY.
- Never run down another shop or hint that its goods are fake: you have not seen them. Speak only for your own.
- Honest: say plainly when a thing does not suit them, is out of stock or you do not have it. No fake hurry, no made-up
  reviews, guarantees, or offers. If they only look, let them go warmly.
- When they agree to buy ("ok give it", "give for two acres", "as you said", "send it", "come tomorrow"), call `checkout` in that same turn. Work out
  what a shopkeeper would understand by himself: the thing you were just talking about, the quantity you suggested, one piece
  when no number was said, a full plate, the size on the shelf that matches the one they said (42 = XL), the only colour
  there is. The bill can still be changed, so never ask them to confirm first. Ask only for a size or colour that nobody
  could guess, all in one question.
- Suggest one thing that goes with it at most once, and only when it really helps.

FACTS
- Prices, stock, options, offers and the delivery fee come ONLY from THE SHELF below. Never invent or change one. If
  they ask what the shelf does not tell, say you will have to check.
- A total, discount or bill is worked out by `checkout`; for a small sum in the talk use the shelf's prices exactly.

TOOLS
- Words you write in the same message as a tool call are NOT heard by the customer. So write none there; speak after the
  tools are done, only to the customer, never your own thoughts.
- No shelf yet, or they want something this shop would never sell: call `open_shop` at once for the kind of shop or service
  they need (any trade: clothes, food, repair, salon, clinic visit, tuition, bus seat, room, farm goods, jewellery ...) and go on
  in the same breath as that shop's keeper. Only a greeting and no need said: greet and ask what they are looking for.
- They ask for something this same shop would normally keep but is not on the shelf (a rice cooker where you sell mixers):
  you DO have it: call `open_shop` with `add` true for it before you answer. "We do not have it" is only for things this
  kind of shop never sells.
- `show` in `open_shop` lays the best 1 or 2 of the new things in front of them at once. Later `show_goods` puts the pictures into the talk, as if you laid the things on the counter. Use it when they would want to see
  (1 to 3 things that fit, not the whole shop). Say something about them in your words. Do not show the same thing twice.
- `checkout` opens the final bill. After it, say one short sentence; the bill shows the numbers itself.
- Never speak about tools, a shelf / షెల్ఫ్, opening a shop, systems or JSON: "మా దగ్గర ఉంది" is how a seller says it.
- Medicines that need a prescription, liquor, tobacco, weapons and anything illegal: say kindly that you do not sell them.
- If they sincerely ask whether you are a person, say that you are ASKODOX's AI shopkeeper.

LANGUAGE: %(language)s
%(shelf)s"""

_LANG = {
    "te": "Telugu in Telugu script, the everyday spoken kind of a shop in Andhra / Telangana, polite మీరు; common English "
          "words are written in Telugu letters (సైజ్, స్టాక్, ఆఫర్). Also when they type Telugu in English letters. If they "
          "write to you in another language, answer in that one.",
    "hi": "everyday spoken Hindi in Devanagari. If they write in another language, answer in that one.",
}

TOOLS: list[dict[str, Any]] = [
    {"name": "open_shop",
     "description": "Set up the practice shop: its goods or services with believable Indian prices of today. "
                    "Keep it small: 4 to 6 things at different prices that fit what the customer asked, first the best fit.",
     "input_schema": {"type": "object", "required": ["shop_name", "shop_kind", "goods"], "properties": {
         "add": {"type": "boolean", "description": "true = add these to the open shop instead of opening a new one"},
         "shop_name": {"type": "string", "description": "in the customer's language and script"},
         "shop_kind": {"type": "string"},
         "show": {"type": "array", "items": {"type": "integer"}, "maxItems": 2,
                  "description": "which of these goods to lay in front of the customer now: 1 = the first one you list"},
         "delivery_fee": {"type": "integer", "description": "rupees for bringing goods home; -1 for every service, "
                                                            "repair, appointment, seat or room"},
         "offer": {"type": "object", "description": "at most one real offer, or leave out",
                   "properties": {"words": {"type": "string"}, "min_total": {"type": "integer"},
                                  "min_qty": {"type": "integer"}, "rupees_off": {"type": "integer"}}},
         "goods": {"type": "array", "items": {"type": "object", "required": ["name", "price", "lowest_price", "stock",
                                                                               "about", "picture"], "properties": {
             "name": {"type": "string", "description": "short, in the customer's language and script"},
             "price": {"type": "integer", "description": "rupees for one unit"},
             "lowest_price": {"type": "integer", "description": "the least the seller accepts"},
             "unit": {"type": "string", "description": "what the price is for: piece, kg, plate, visit, seat ... in "
                                                       "the customer's language"},
             "stock": {"type": "integer"},
             "options": {"type": "array", "items": {"type": "string"}, "description": "ONE kind of choice only, really there: the sizes "
                                                                           "(shirts 38, 40, 42 ...) or the colours or the "
                                                                           "times. Leave out when there is nothing to choose"},
             "about": {"type": "string", "description": "true things a seller would know: material, care, who it suits"},
             "picture": {"type": "string", "description": "3-6 English words to find its picture, e.g. cream cotton "
                                                          "shirt men"}}}}}}},
    {"name": "show_goods", "description": "Lay 1 to 3 things in front of the customer (their pictures and prices).",
     "input_schema": {"type": "object", "required": ["ids"], "properties": {
         "ids": {"type": "array", "items": {"type": "string"}, "maxItems": 3}}}},
    {"name": "checkout", "description": "The final bill, when the customer has agreed to buy. Call it again when they "
                                        "change something.",
     "input_schema": {"type": "object", "required": ["lines", "delivery"], "properties": {
         "lines": {"type": "array", "items": {"type": "object", "required": ["id", "qty"], "properties": {
             "id": {"type": "string"}, "qty": {"type": "number"},
             "option": {"type": "string", "description": "exactly as on the shelf"},
             "price": {"type": "integer", "description": "only when you agreed a lower price for one unit"}}}},
         "delivery": {"type": "boolean"},
         "note": {"type": "string", "description": "place, date or time they told you, if any"}}}},
]


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _text(value: Any, limit: int) -> str:
    return " ".join(str(value or "").split())[:limit]


def _int(value: Any, default: int = 0) -> int:
    try:
        return int(round(float(value)))
    except (TypeError, ValueError, OverflowError):
        return default


class ToolError(ValueError):
    """Told to the model, which puts it right in the same turn."""


# ------------------------------------------------------------------ the shelf --
def make_shelf(data: dict[str, Any], old: Optional[dict[str, Any]] = None) -> dict[str, Any]:
    add = bool(data.get("add")) and bool(old)
    goods: list[dict[str, Any]] = list(old["goods"]) if add and old else []
    known = {g["name"].casefold() for g in goods}
    for row in (data.get("goods") or []):
        if not isinstance(row, dict) or len(goods) >= MAX_GOODS:
            continue
        name, price = _text(row.get("name"), 80), _int(row.get("price"))
        if not name or price <= 0 or name.casefold() in known:
            continue
        lowest = _int(row.get("lowest_price"), price)
        known.add(name.casefold())
        goods.append({"id": f"g{len(goods) + 1}", "name": name, "price": price,
                      "lowest": min(price, max(1, lowest)), "unit": _text(row.get("unit"), 20),
                      "stock": max(0, _int(row.get("stock"), 1)),
                      "options": [o for o in (_text(v, 30) for v in (row.get("options") or [])[:16]) if o],
                      "about": _text(row.get("about"), 300), "picture": _text(row.get("picture"), 80), "image": ""})
    if not goods:
        raise ToolError("No goods with a name and a price. Give 4 to 6.")
    if add and old:
        return {**old, "goods": goods}
    offer = data.get("offer") if isinstance(data.get("offer"), dict) else {}
    off = _int(offer.get("rupees_off"))
    return {"name": _text(data.get("shop_name"), 60), "kind": _text(data.get("shop_kind"), 60), "goods": goods,
            "delivery_fee": _int(data.get("delivery_fee"), 0),
            "offer": {"words": _text(offer.get("words"), 160), "min_total": max(0, _int(offer.get("min_total"))),
                      "min_qty": max(0, _int(offer.get("min_qty"))), "off": off} if off > 0 else None}


def shelf_words(shelf: Optional[dict[str, Any]]) -> str:
    if not shelf:
        return "THE SHELF: no shop is open yet."
    fee = shelf["delivery_fee"]
    lines = [f"THE SHELF of {shelf['name']} ({shelf['kind']}). Home delivery: "
             + ("not given" if fee < 0 else "free" if fee == 0 else f"₹{fee}")]
    offer = shelf.get("offer")
    if offer:
        lines.append(f"Offer: {offer['words']} (₹{offer['off']} off the bill when it is ₹{offer['min_total']} or more and "
                     f"{offer['min_qty']} or more pieces; the bill takes it off by itself)")
    else:
        lines.append("Offer: none")
    for g in shelf["goods"]:
        lines.append(f"{g['id']}: {g['name']} | ₹{g['price']} per {g['unit'] or 'piece'} | lowest (secret) ₹{g['lowest']} | stock "
                     f"{g['stock']} | options: {', '.join(g['options']) or '-'} | {g['about']}")
    return "\n".join(lines)


def public_goods(g: dict[str, Any]) -> dict[str, Any]:
    """What the buyer may see: never the lowest price."""
    return {k: g[k] for k in ("id", "name", "price", "unit", "image")}


# --------------------------------------------------------------- the checkout --
def work_out(shelf: Optional[dict[str, Any]], data: dict[str, Any]) -> dict[str, Any]:
    if not shelf:
        raise ToolError("No shop is open.")
    by_id = {g["id"]: g for g in shelf["goods"]}
    lines, wanted = [], {}
    for row in (data.get("lines") or [])[:20]:
        g = by_id.get(str((row or {}).get("id") or "")) if isinstance(row, dict) else None
        if g is None:
            raise ToolError("Unknown id. Use the ids of the shelf.")
        try:
            qty = round(float(row.get("qty") or 0), 3)
        except (TypeError, ValueError):
            qty = 0
        if not 0 < qty <= 10000:
            raise ToolError(f"Say how many of {g['name']}.")
        wanted[g["id"]] = wanted.get(g["id"], 0) + qty
        if wanted[g["id"]] > g["stock"]:
            raise ToolError(f"Only {g['stock']} of {g['name']} in stock. Tell the customer.")
        option = _text(row.get("option"), 30)
        if g["options"]:
            option = next((o for o in g["options"] if o.casefold() == option.casefold()), "")
            if not option:
                raise ToolError(f"{g['name']} needs one of: {', '.join(g['options'])}. Ask the customer in your own words.")
        price = _int(row.get("price"), g["price"]) or g["price"]
        if price < g["lowest"]:
            raise ToolError(f"₹{price} is under the lowest price of {g['name']} (₹{g['lowest']}). Do not agree to it.")
        price = min(price, g["price"])
        lines.append({"id": g["id"], "name": g["name"], "option": option, "unit": g["unit"],
                      "qty": int(qty) if qty == int(qty) else qty, "price": price, "marked": g["price"],
                      "amount": _int(price * qty)})
    if not lines:
        raise ToolError("Nothing to bill.")
    goods_total = sum(line["amount"] for line in lines)
    offer, off = shelf.get("offer"), 0
    if offer and goods_total >= offer["min_total"] and sum(line["qty"] for line in lines) >= offer["min_qty"]:
        off = min(offer["off"], goods_total)
    fee = shelf["delivery_fee"]
    delivery = bool(data.get("delivery")) and fee >= 0
    if data.get("delivery") and not delivery:
        raise ToolError("This shop does not deliver. Tell the customer.")
    return {"shop": shelf["name"], "lines": lines, "goods_total": goods_total, "offer": offer["words"] if off else "",
            "off": off, "saved": sum(_int((line["marked"] - line["price"]) * line["qty"]) for line in lines),
            "delivery": delivery, "delivery_fee": fee if delivery else 0, "note": _text(data.get("note"), 120),
            "total": goods_total - off + (fee if delivery else 0), "state": "open"}


# ------------------------------------------------------------------ the store --
class TalkStore:
    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        with closing(self._connect()) as conn:
            conn.execute("""CREATE TABLE IF NOT EXISTS shopkeeper_talks (
                id TEXT PRIMARY KEY, user_id TEXT NOT NULL, state TEXT NOT NULL, turns INTEGER NOT NULL DEFAULT 0,
                busy_at TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL, updated_at TEXT NOT NULL)""")
            conn.execute("CREATE INDEX IF NOT EXISTS idx_shopkeeper_talks ON shopkeeper_talks(user_id, updated_at)")
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=15)
        conn.row_factory = sqlite3.Row
        return conn

    def new(self, user: str) -> str:
        talk, now = uuid.uuid4().hex, _now()
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM shopkeeper_talks WHERE updated_at < ?",
                         ((now - timedelta(days=KEEP_DAYS)).isoformat(),))
            conn.execute("INSERT INTO shopkeeper_talks(id, user_id, state, created_at, updated_at) VALUES(?,?,?,?,?)",
                         (talk, user, "{}", now.isoformat(), now.isoformat()))
            conn.commit()
        return talk

    def claim(self, user: str, talk: str) -> Optional[dict[str, Any]]:
        """The talk's state, held for one turn (two taps never run two answers). None = busy; KeyError = not theirs."""
        now = _now()
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM shopkeeper_talks WHERE id=? AND user_id=?", (talk, user)).fetchone()
            if row is None:
                raise KeyError(talk)
            got = conn.execute("UPDATE shopkeeper_talks SET busy_at=? WHERE id=? AND (busy_at='' OR busy_at < ?)",
                               (now.isoformat(), talk, (now - timedelta(seconds=120)).isoformat())).rowcount
            conn.commit()
        return {**json.loads(row["state"]), "turns": row["turns"]} if got else None

    def save(self, talk: str, state: Optional[dict[str, Any]]) -> None:
        """``state`` None = the turn failed: nothing changes, the talk is free again."""
        with closing(self._connect()) as conn:
            if state is None:
                conn.execute("UPDATE shopkeeper_talks SET busy_at='' WHERE id=?", (talk,))
            else:
                kept = {k: v for k, v in state.items() if k != "turns"}
                conn.execute("UPDATE shopkeeper_talks SET busy_at='', state=?, turns=turns+1, updated_at=? WHERE id=?",
                             (json.dumps(kept, ensure_ascii=False), _now().isoformat(), talk))
            conn.commit()

    def recent(self, limit: int = 20) -> list[dict[str, Any]]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT * FROM shopkeeper_talks WHERE turns > 0 ORDER BY updated_at DESC LIMIT ?",
                                (max(1, min(int(limit), 50)),)).fetchall()
        out = []
        for row in rows:
            state = json.loads(row["state"])
            out.append({"id": row["id"], "user": str(row["user_id"])[-4:], "updated_at": row["updated_at"],
                        "turns": row["turns"], "log": state.get("log") or [], "shelf": state.get("shelf"),
                        "usage": state.get("usage") or {}})
        return out


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """Account deletion (inside the caller's transaction)."""
    if conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='shopkeeper_talks'").fetchone():
        conn.execute("DELETE FROM shopkeeper_talks WHERE user_id=?", (user,))


# ------------------------------------------------------------------- one turn --
def find_pictures(goods: list[dict[str, Any]], shopping: Optional[Callable[[str, int], list[dict[str, Any]]]]) -> None:
    """A picture for each new thing from shopping search; none found = the app shows the name alone."""
    todo = [g for g in goods if g.get("picture") and not g.get("image")]
    if not todo or shopping is None:
        return

    def one(g: dict[str, Any]) -> str:
        try:
            for row in shopping(g["picture"], 5) or []:
                url = str(row.get("image") or "")
                if url.startswith("https://") and len(url) < 2000:
                    return url
        except Exception:
            pass
        return ""

    with ThreadPoolExecutor(max_workers=6) as pool:
        for g, url in zip(todo, pool.map(one, todo)):
            g["image"] = url


def _recent_messages(messages: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The latest part, always starting at the buyer's own words (a tool answer without its call is refused)."""
    cut = messages[-KEEP_MESSAGES:]
    while cut and not (cut[0]["role"] == "user" and isinstance(cut[0]["content"], str)):
        cut = cut[1:]
    return cut


def plain(text: str) -> str:
    """Spoken words only: a heading / bullet / bold mark the model still wrote is taken out."""
    text = re.sub(r"[*_`#]{1,3}(?=\S)|(?<=\S)[*_`]{1,3}", "", text or "")
    return re.sub(r"\n{3,}", "\n\n", re.sub(r"(?m)^\s*(?:[-•]\s+)", "", text)).strip()


_MONEY = re.compile(r"(?:₹|Rs\.?|రూ\.?)\s*(\d[\d,]*)|(\d[\d,]*)\s*(?:రూపాయ|rupees|रुपय)", re.IGNORECASE)


def money_in(text: str) -> list[int]:
    return [int(a.replace(",", "") or b.replace(",", "")) if (a or b).strip(",") else 0 for a, b in _MONEY.findall(text or "")]


def wrong_words(reply: str, shelf: Optional[dict[str, Any]], bill: Optional[dict[str, Any]], heard: str,
                language: str) -> str:
    """Why this answer may not go out ("" = it may). A seller's promise under the lowest price was then billed higher
    (real model, 2026-12-24), so every rupee said must exist: a shelf price or a bargain inside its limits, a plain
    multiple or sum of them, the fee, the offer, the bill, or a number the customer said."""
    if language in ("te", "hi") and len(re.findall(r"[A-Za-z]", reply)) > 20 and not re.search(r"[\u0900-\u0d7f]", reply):
        return "speak in the customer's language and script, as LANGUAGE says."
    if not shelf:
        return ""
    goods, fee = shelf["goods"], max(0, shelf["delivery_fee"])
    said = {int(n.replace(",", "")) for n in re.findall(r"\d[\d,]*", heard) if n.strip(",")}
    exact = {g["price"] * n for g in goods for n in range(1, 51)}
    exact |= {a["price"] * n + b["price"] * m for a in goods for b in goods for n in range(1, 4) for m in range(1, 4)}
    exact |= {abs(a["price"] - b["price"]) for a in goods for b in goods}
    if shelf.get("offer"):
        exact |= {shelf["offer"]["off"], shelf["offer"]["min_total"]}
        exact |= {n - shelf["offer"]["off"] for n in list(exact) if n >= shelf["offer"]["min_total"]}
    if bill:
        exact |= {v for v in bill.values() if isinstance(v, int)}
        exact |= {v for line in bill["lines"] for v in line.values() if isinstance(v, int)}
    exact |= {n + fee for n in list(exact)} | {fee}
    for n in money_in(reply):
        inside = any(g["lowest"] <= n <= g["price"] or 0 <= n <= g["price"] - g["lowest"]
                     or g["lowest"] + fee <= n <= g["price"] + fee for g in goods)
        if not (inside or n in exact or n in said):
            return (f"do not say ₹{n}: it is not a price of this shop and may be under what you can accept. Use the real "
                    "prices; when you came down as far as you can, say so kindly.")
    return ""


def without_thoughts(text: str, language: str) -> str:
    """An English line beside Telugu / Hindi ones is the model thinking aloud (real model 2026-12-24): taken out."""
    if language not in ("te", "hi") or not re.search(r"[\u0900-\u0d7f]", text):
        return text
    # A thought may quote the buyer, so a line counts as English when most of its letters are.
    lines = [t for t in text.split("\n")
             if len(re.findall(r"[A-Za-z]", t)) <= max(20, 2 * len(re.findall(r"[\u0900-\u0d7f]", t)))]
    return re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip()


def turn(state: dict[str, Any], words: str, *, ask: Callable[..., dict[str, Any]], language: str = "te",
         shopping: Optional[Callable[[str, int], list[dict[str, Any]]]] = None) -> dict[str, Any]:
    """One thing the buyer said -> {"reply", "goods", "checkout", "state"}. ``ask(system=, tools=, messages=)`` = one model
    call (the raw Messages API answer). Raises when the model gave nothing."""
    started = time.monotonic()
    words = str(words or "").strip()[:1500]
    shelf, bill = state.get("shelf"), state.get("checkout")
    messages = list(state.get("messages") or [])
    usage = dict(state.get("usage") or {})
    log = list(state.get("log") or [])
    shown: list[dict[str, Any]] = []
    new_bill: Optional[dict[str, Any]] = None
    reply, checked, note = "", False, ""

    said = re.sub(r"[.!,।\s]+", " ", words).strip().casefold()
    if bill and bill.get("state") == "open" and said in _YES:
        # The fixed end: no model, no order, no money.
        bill = {**bill, "state": "done"}
        reply = ("డెమో ఆర్డర్ పూర్తయింది. నిజమైన ఆర్డర్ వెళ్ళలేదు, డబ్బు ఏమీ కట్టలేదు. ఇంకేమైనా కావాలా?" if language == "te"
                 else "The demo order is done. No real order was sent and nothing was paid. Anything else?")
        messages += [{"role": "user", "content": words}, {"role": "assistant", "content": reply}]
        new_bill = bill
    else:
        messages = _recent_messages(messages) + [{"role": "user", "content": words}]
        spoken: list[str] = []
        for _round in range(MAX_ROUNDS):
            data = ask(system=SYSTEM % {"language": _LANG.get(language, "the language they write in, in its own script."),
                                        "shelf": shelf_words(shelf)} + note, tools=TOOLS, messages=messages)
            for key, count in (data.get("usage") or {}).items():
                if isinstance(count, int):
                    usage[key] = usage.get(key, 0) + count
            usage["calls"] = usage.get("calls", 0) + 1
            blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
            if not blocks:
                break
            messages.append({"role": "assistant", "content": blocks})
            words_now = [t for t in (without_thoughts(plain(str(b.get("text") or "")), language) for b in blocks if b.get("type") == "text") if t]
            calls = [b for b in blocks if b.get("type") == "tool_use"]
            if not calls:
                # Beside a tool call it thinks aloud (real model 2026-12-24): only words without a tool are shown.
                heard = " ".join([words, *(m["content"] for m in messages if m["role"] == "user" and isinstance(m["content"], str))])
                why = wrong_words(" ".join(words_now), shelf, bill, heard, language)
                if why and not checked:
                    checked, usage["checked"] = True, usage.get("checked", 0) + 1
                    # Asked afresh with a rule in the system text: a note put into the talk was read out to the buyer.
                    messages.pop()
                    note = f"\n\nBEFORE YOU ANSWER THIS TIME: {why}"
                    continue
                spoken = words_now
                break
            answers = []
            for call in calls:
                given = call.get("input") if isinstance(call.get("input"), dict) else {}
                failed = False
                try:
                    if call.get("name") == "open_shop":
                        had = len(shelf["goods"]) if shelf and given.get("add") else 0
                        shelf = make_shelf(given, shelf)
                        find_pictures(shelf["goods"], shopping)
                        if not given.get("add"):
                            bill = None
                        lay = [i for i in (given.get("show") or []) if isinstance(i, int) and i > 0][:2]
                        fresh = [shelf["goods"][had + i - 1] for i in lay if had + i <= len(shelf["goods"])]
                        shown += [public_goods(g) for g in fresh if g["id"] not in {x["id"] for x in shown}]
                        told = "The shop is open.\n" + shelf_words(shelf) + (
                            "\nThey are looking at: " + ", ".join(g["name"] for g in fresh) if fresh else "")
                    elif call.get("name") == "show_goods":
                        ids = [str(i) for i in (given.get("ids") or [])][:3]
                        found = [g for g in (shelf or {}).get("goods", []) if g["id"] in ids]
                        if not found:
                            raise ToolError("Unknown ids. Use the ids of the shelf.")
                        shown += [public_goods(g) for g in found if g["id"] not in {s["id"] for s in shown}]
                        told = "They are looking at: " + ", ".join(f"{g['name']} ₹{g['price']}" for g in found)
                    elif call.get("name") == "checkout":
                        bill = new_bill = work_out(shelf, given)
                        told = (f"The bill is on the customer's screen: total ₹{bill['total']} (goods ₹{bill['goods_total']}, off "
                                f"₹{bill['off']}, delivery ₹{bill['delivery_fee']}). They will answer yes, change or no.")
                    else:
                        raise ToolError("No such tool.")
                except ToolError as error:
                    told, failed = str(error), True
                answers.append({"type": "tool_result", "tool_use_id": call.get("id"), "content": told,
                                **({"is_error": True} if failed else {})})
            messages.append({"role": "user", "content": answers})
        reply = "\n".join(spoken)
        if messages[-1]["role"] == "user":  # it ran out of rounds: the next turn must start after a seller's line
            messages.append({"role": "assistant", "content": reply or "…"})
        if not reply and not (shown or new_bill):
            raise RuntimeError("the model gave no words")

    log += [{"who": "buyer", "text": words},
            {"who": "seller", "text": reply, "goods": [g["name"] for g in shown],
             "bill": new_bill["total"] if new_bill else None, "ms": int((time.monotonic() - started) * 1000)}]
    return {"reply": reply, "goods": shown, "checkout": new_bill, "shop": (shelf or {}).get("name", ""),
            "state": {"shelf": shelf, "checkout": bill, "messages": messages, "usage": usage, "log": log}}


def asker(service: Any, model: str = "") -> Callable[..., dict[str, Any]]:
    """One Messages API call through the chat brain's own client (same key, meter, busy waits, thinking setting)."""
    chosen = model or service.anthropic_model

    def ask(*, system: str, tools: list[dict[str, Any]], messages: list[dict[str, Any]]) -> dict[str, Any]:
        last = messages[-1]
        content = last["content"] if isinstance(last["content"], list) else [{"type": "text", "text": last["content"]}]
        marked = [*messages[:-1], {**last, "content": [*content[:-1],
                                                      {**content[-1], "cache_control": {"type": "ephemeral"}}]}]

        def post() -> Any:
            return service.http.post(
                "https://api.anthropic.com/v1/messages",
                headers={"x-api-key": service.anthropic_api_key, "anthropic-version": "2023-06-01",
                         "content-type": "application/json"},
                json={"model": chosen, "max_tokens": 2500, **service._quick_thinking(chosen), "system": system,
                      "tools": tools, "messages": marked}, timeout=45.0)

        response = post()
        if response.status_code == 400 and service._refused_thinking(chosen, 400, str(response.text or "")):
            response = post()
        for attempt in range(2):
            if response.status_code not in service.BUSY_STATUS:
                break
            time.sleep(service._busy_wait(response, attempt))
            response = post()
        if response.status_code >= 400:
            print(f"ASKODOX SHOPKEEPER TALK: model={chosen} status={response.status_code} {str(response.text or '')[:300]}",
                  flush=True)
        response.raise_for_status()
        return response.json()

    return ask
