"""One AI seller for a REAL shop (owner 2026-12-26: "join self ordering, the desk phone and the offline shops").

The same seller stands behind the customer's own phone (door "phone") and the shop's entrance phone (door "desk"); the shop's own
counter has shop_talk.py. Goods, prices and stock are the shop's own, read fresh at every turn; the bill is worked out by the shop's
bill engine; nothing goes to the shop before the yes on the bill. Design: docs/designs/one-counter/design_draft.md."""
from __future__ import annotations

import re
import time
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Optional

from app.services.aloud import SAY_LITTLE
from app.services import care_ticket, kept_papers, online_plans
from app.services import shopkeeper_talk as st
from app.services.pos_store import PosError

DOORS = ("phone", "desk")
SHELF_MAX = 250
MAX_ROUNDS = 5
NEWS_EVERY = 15  # seconds between looks at the shop's own steps
_IST = timezone(timedelta(hours=5, minutes=30))
_YES = st._YES | {"అవునండి", "అవును అండి", "yes please"}
_WEIGHED = {"kg", "g", "l", "ml", "m"}

RULES = """You are the seller at the counter of a REAL shop in India, inside ASKODOX. The goods, the prices and the order are real.
%(door)s

HOW YOU TALK
- Like a good shopkeeper, never like an app or a form. """ + SAY_LITTLE + """ Then let them talk. No lists, no headings, no
  markdown, no emoji, no numbered choices. Answer what they just said first. One question at a time, never the same one again.
- Say WHY a thing suits this person, in one plain reason, only from what THE SHELF tells. No made-up praise, quality, freshness, hurry,
  reviews or guarantees. When a thing does not suit them, say so.
- Small everyday things, food, an urgent need: serve at once, ask nothing that can be understood. Things chosen with care: first who it is
  for, the occasion or the budget, one of these, then show.
- Suggest at most once one thing of THE SHELF that goes with it, only when it helps them (a quantity that gets the shop's own offer, for example).
- They only look, or say later: let them go warmly.

FACTS
- Everything true about this shop stands in THE SHELF and THE SHOP below, nothing else. What is not there (is it halal, how old, when will it come):
  call `ask_shop` with their question, then say honestly what it answered.
- Prices come only from there, amounts always as digits (₹40). Never add up yourself: `checkout` works out the total.
- "finished" = not to be had now: say so and offer the nearest thing of THE SHELF. "ask price" = the shop has to tell its price: `ask_shop`.
- Bargaining: you may not lower a price by yourself. %(bargain)s

TOOLS
- Words written beside a tool call are NOT heard. Call the tool, then speak.
- `show_goods` lays 1 to 3 things with picture and price before them, when they would want to see.
- They want to buy, or say things with numbers ("two coffee one tea"): call `checkout` in the same turn, with no question before it. Half a kilo = qty 0.5.
  A thing named with how much ("a kilo of chicken") = `checkout`, never `show_goods`: they have chosen already.
  "Chicken for 100 rupees" = `rupees` 100 instead of qty. No number said = 1. Something changes = call it again with ALL the lines.
  "Give that one", "ok, one plate", "yes" to a thing you named = they want to buy: `checkout` now, with what is already clear.
- Never ask how they get it, how many, or "is that right?" BEFORE `checkout`: take the usual (`way` below, 1) and say in your one sentence after it that it can be changed.
- %(ways)s
- After `checkout` say one short sentence and ask them to say yes. The bill shows the numbers. Before their yes nothing is ordered: never say it is.
- Their yes is taken by the app itself. A bill counts only right after you showed it: when they say yes later, or after other talk, call `checkout` again with the same
  lines. If they have said yes in other words to the bill just shown, ask them to say or tap "%(yes)s".
%(more)s- `cancel_order` only when they themselves ask to cancel the order under THE ORDER.
- Never speak of tools, a shelf / షెల్ఫ్, systems. "మా దగ్గర ఉంది" is how a seller says it.
- Prescription medicines, liquor, tobacco: only what stands in THE SHELF, and never advise a medicine or a dose: the pharmacist or doctor tells that.
- If they sincerely ask whether you are a person: you are ASKODOX's AI, standing in for this shop.

LANGUAGE: %(language)s
%(shop)s"""

_DOOR = {
    "phone": "The customer talks to you from their own phone, wherever they are: never offer a seat, water or a touch of the goods.",
    "desk": "The customer stands in the shop, at the phone on the entrance desk. It is a shared phone: never ask or say a name, a phone number or an address."}
_WAYS = {
    "phone": "How they get it is `way` in `checkout`: here = eaten at their table (only when THE SHOP says a table), pickup = they come for it, delivery = to their home. "
             "Not said: here at a table, else pickup; they can change it. For delivery call `checkout` FIRST and then ask for the address: the bill has boxes for it.",
    "desk": "How they get it is `way` in `checkout`: here = eaten here, pickup = packed to take along. There is no home delivery at the desk."}

TOOLS: list[dict[str, Any]] = [
    {"name": "show_goods", "description": "Lay 1 to 3 things of THE SHELF before the customer (picture and price).",
     "input_schema": {"type": "object", "required": ["ids"], "properties": {"ids": {"type": "array", "items": {"type": "string"}, "maxItems": 3}}}},
    {"name": "checkout", "description": "The bill on their screen, with everything they want. It waits for their yes.",
     "input_schema": {"type": "object", "required": ["lines", "way"], "properties": {
         "lines": {"type": "array", "maxItems": 30, "items": {"type": "object", "required": ["id"], "properties": {
             "id": {"type": "string"}, "qty": {"type": "number", "description": "in the unit of its price"},
             "rupees": {"type": "integer", "description": "instead of qty, when they said for how much money (weighed goods only)"},
             "note": {"type": "string", "description": "how they want it (less spicy, small pieces), as they said it"}}}},
         "way": {"type": "string", "enum": ["here", "pickup", "delivery"]},
         "address": {"type": "string", "description": "as they told it; leave out when not told"},
         "pin": {"type": "string", "description": "the 6-digit PIN code they told"}}}},
    {"name": "ask_shop", "description": "A question THE SHOP below does not answer: the owner's own answer, or the owner is told to answer it.",
     "input_schema": {"type": "object", "required": ["question"], "properties": {"question": {"type": "string"}}}},
    {"name": "cancel_order", "description": "Cancel the order of THE ORDER, because the customer asked for it.", "input_schema": {"type": "object", "properties": {}}},
]
# With an order at the shop: what the customer says about it goes to the shop at once (their own words are the yes).
AFTER = {"name": "about_order", "description": "The customer told something about THE ORDER. One call for one thing; only what they themselves said, never a guess.",
         "input_schema": {"type": "object", "required": ["what"], "properties": {
             "what": {"type": "string", "enum": ["pay_cash", "pay_online", "paid", "came", "stars", "trouble", "take_offer", "ask_more", "give_back", "all_right", "not_right", "ask_person"],
                      "description": "pay_cash / pay_online: how they will pay. paid: they say they HAVE paid or sent it, also inside a question (\"I sent it, has it come?\"): write it first, then answer that the shop looks and says. came: they have the goods in hand. stars: how good it was. "
                                     "trouble: something is wrong with goods that came, or it is late. their answer to the shop's offer of money off: take_offer = yes, "
                                     "ask_more = another amount they named, give_back = they want the goods taken back. all_right / not_right: their answer when a trouble of THE ORDER "
                                     "asks whether it is settled. ask_person: they want a person of ASKODOX to look"},
             "rupees": {"type": "integer", "description": "ask_more: the amount they named"},
             "note_rupees": {"type": "integer", "description": "pay_cash: the note they will hand over (500), when they said it"},
             "stars": {"type": "integer", "minimum": 1, "maximum": 5, "description": "stars: the number they said; good words without a number: ask for the number first"},
             "kind": {"type": "string", "enum": ["late", "leaned", "broken", "bad", "missing", "wrong", "not_came", "cancel", "unsafe", "other"],
                      "description": "trouble: leaned = squashed or spilt a little, not_came = they never got it, cancel = they do not want it and `cancel_order` was refused, "
                                     "unsafe = somebody got ill or hurt, or was threatened"},
             "ids": {"type": "array", "items": {"type": "string"}, "maxItems": 10, "description": "trouble: which things of the order (ids of THE SHELF), when they said"},
             "words": {"type": "string", "description": "trouble: what is wrong, as they told it"}}}}
BARGAIN = {"name": "offer_price", "description": "Put the price for ONE unit that the customer themselves named to the shop's own bargain rule.",
           "input_schema": {"type": "object", "required": ["id", "price", "qty"], "properties": {
               "id": {"type": "string"}, "price": {"type": "integer", "description": "rupees for one unit, as they said"},
               "qty": {"type": "number", "description": "how many they want at that price"}}}}


# What only a newer app can draw (``can``), and only on the customer's own phone: the practice shop had these first (owner 2026-12-31: "what
# came out of the demos has to come into the real app").
SEE = {"name": "see_on", "description": "Let the customer see one thing on themselves (worn things) or in their place (things for a home), from their own photo.",
       "input_schema": {"type": "object", "required": ["id", "where"], "properties": {"id": {"type": "string"}, "where": {"type": "string", "enum": ["on_me", "in_home"]}}}}
PAPER = {"name": "give_paper", "description": "Give the customer the bill of an order they have said yes to, in the way they can use it now.",
         "input_schema": {"type": "object", "required": ["how"], "properties": {
             "how": {"type": "string", "enum": ["show", "whatsapp", "print"], "description": "show = big on their own phone; whatsapp = to themselves or to somebody at home; "
                     "print = ONLY when they themselves speak of printing"},
             "no": {"type": "string", "description": "its number from PAPERS; leave out for the order of this talk"}}}}
CAN = {
    "see": "- \"How will it look on me / in my house?\" about a thing that is worn or stands in a home: call `see_on` in the same turn, BEFORE you speak of a photo: only it opens the place for one. "
           "Also for their mother, wife, brother: any grown-up who agrees. NEVER with a child's photo (a baby, son, daughter, school child): say kindly that it is only for grown-ups, and help with size and age. "
           "Never for food or things used up, never offered twice.\n",
    "turn": "- \"360\" in THE SHELF = they can turn that thing round with a finger and look close. They want to see it well, or from the back: lay it with `show_goods` and tell them to tap it.\n",
    "paper": "- They want the bill, to look at it or to send it to somebody: `give_paper`. It is the bill of their order; the shop itself gives the tax invoice.\n"}


def rupees(paise: Any) -> float | int:
    p = int(paise or 0)
    return p // 100 if p % 100 == 0 else round(p / 100, 2)


def _offer_words(offer: Any) -> str:
    if not isinstance(offer, dict):
        return ""
    if offer.get("kind") == "bxgy":
        return f"buy {offer['buy']} get {offer['free']} free"
    if offer.get("kind") == "percent":
        return f"{int(offer['bp']) / 100:g}% off"
    return ""


def shelf_of(menu: list[dict[str, Any]], photo: Callable[[str], str]) -> list[dict[str, Any]]:
    """The shop's menu as the talk's goods. The id is the item's own number, the same in every turn."""
    out = []
    for m in menu:
        name = m.get("name_te") if m.get("name_te") and m["name_te"] != m["name"] else ""
        out.append({"id": f"i{m.get('item_no') or m['id']}", "product_id": m["id"], "name": m["name"], "name_te": name or "",
                    "price": rupees(m["price_paise"]), "unit": m.get("unit") or "", "available": bool(m.get("available")),
                    "ask": bool(m.get("ask_price")) or int(m.get("price_paise") or 0) <= 0, "left": m.get("only_left"),
                    "offer": _offer_words(m.get("offer")), "group": m.get("menu_group") or "", "food": m.get("food_type") or "",
                    "image": photo(m["id"]) if m.get("has_photo") else "", "turn": m.get("turn") or ""})
    return out


def _name(g: dict[str, Any], language: str) -> str:
    return g["name_te"] if language == "te" and g["name_te"] else g["name"]


def _number(value: Any) -> float:
    try:
        n = float(value or 0)
    except (TypeError, ValueError, OverflowError):
        return 0.0
    return n if 0 < n < 1_000_000 else 0.0


def _unit(unit: str) -> str:
    return {"pcs": "piece"}.get(unit, unit or "piece")


def shop_words(shop: dict[str, Any], state: dict[str, Any], turns: bool = False) -> str:
    """THE SHOP and THE SHELF, then what moves (THE BILL, THE ORDER ...): all the seller may say. The first part stays the same between two
    answers, so it is not paid for again (asker in shopkeeper_talk.py)."""
    lines = [f"THE SHOP: {shop['name']}" + (f", {shop['address']}" if shop.get("address") else ""),
             "Table: " + (shop["table"] or "none (not a table's code)"), *(f"- {k}" for k in shop.get("known") or [])]
    goods = shop["goods"]
    lines.append("THE SHELF:" + (" (only a part: more things are in the shop; for one that is not here never say no, call `ask_shop`)" if len(goods) > SHELF_MAX else ""))
    for g in goods[:SHELF_MAX]:
        price = "ask price" if g["ask"] else f"₹{g['price']} per {_unit(g['unit'])}"
        lines.append(f"{g['id']}: {g['name']}{' / ' + g['name_te'] if g['name_te'] else ''} | {price}"
                     + ("" if g["available"] else " | finished") + (f" | only {g['left']:g} left" if g["left"] else "")
                     + (f" | offer: {g['offer']}" if g["offer"] else "") + (f" | {g['food']}" if g["food"] else "") + (f" | {g['group']}" if g["group"] else "")
                     + (" | 360" if turns and g.get("turn") else ""))
    if shop.get("last"):
        lines.append("LAST TIME they took: " + ", ".join(f"{i['qty']:g} {i['name']}" for i in shop["last"]))
    lines.append(f"{st.MOMENT.strip()} {datetime.now(_IST):%A %d %B, %H:%M}")
    for d in (state.get("deals") or {}).values():
        lines.append(f"AGREED WITH THE SHOP for this customer: {d['name']} at ₹{d['price']} for one, up to {d['qty']:g}")
    bill = state.get("checkout")
    if bill and bill.get("state") == "open":
        lines.append(("THE BILL (on their screen, waiting for their yes): " if state.get("fresh") == "bill" else "AN EARLIER BILL (never said yes to; `checkout` again if they want it): ") + ", ".join(f"{x['qty']} {x['name']}" for x in bill["lines"]) + f", total ₹{bill['total']}, way {bill['way']}")
    order = state.get("order")
    if order:
        lines.append(f"THE ORDER (already with the shop): {order['items']}. The shop says now: {order['text']}")
        lines += [f"- {fact}" for fact in state.get("order_facts") or []]
    papers = [p for p in state.get("papers") or [] if not order or p.get("order") != order["id"]]
    if papers:
        lines.append("PAPERS (their earlier bills of this shop):\n" + "\n".join(f"- {kept_papers.line(p)}" for p in papers[:6]))
    return "\n".join(lines)


# ---------------------------------------------------------------- the guards --
def _allowed_money(shop: dict[str, Any], state: dict[str, Any], bill: Optional[dict[str, Any]]) -> set[int]:
    # Only a thing's own price, and a part of it where it is weighed. How much several cost is the bill's word: with a long menu nearly
    # every number would be "so many times something".
    exact = {f(g["price"] * n) for g in shop["goods"] if not g["ask"] for n in ((0.25, 0.5, 0.75, 1) if g["unit"] in _WEIGHED else (1,)) for f in (int, round)}
    exact |= {int(d["price"]) for d in (state.get("deals") or {}).values()}
    exact |= set(st.money_in(" ".join([*(shop.get("known") or []), *(state.get("order_facts") or [])])))
    for b in (bill, state.get("checkout"), state.get("order")):
        if b:
            exact |= {int(v) for v in b.values() if isinstance(v, (int, float)) and not isinstance(v, bool)}
            exact |= {int(v) for x in b.get("lines") or [] for v in x.values() if isinstance(v, (int, float)) and not isinstance(v, bool)}
    return exact


_ORDERED = re.compile(r"ఆర్డర్\S*\s+(?:\S+\s+)?(?:పంపా|పెట్టా|వెళ్ళింది|వెళ్లింది|అయింది|అయిపోయింది|తీసుకున్నా)|"
                      r"\border (?:is|has been|was) (?:placed|sent|confirmed|taken)\b|ऑर्डर (?:हो गय|भेज दिय|ले लिय)", re.IGNORECASE)


_NO_DUE = re.compile(r"(?:పేమెంట్|డబ్బు|చెల్లింపు|బాకీ|పెండింగ్)[^.?!]{0,30}(?:పెండింగ్\S*\s+లేదు|ఏమీ లేదు|బాకీ లేదు|అవసరం లేదు|వచ్చింది అండి|వచ్చేసింది|అందింది)|"
                     r"\b(?:nothing (?:is )?(?:due|pending)|no payment (?:is )?(?:due|pending)|payment (?:has been |is |was )?received|money has come)\b|"
                     r"(?:पेमेंट|पैसे?)[^।?!]{0,30}(?:बाकी नहीं|आ गय|मिल गय)", re.IGNORECASE)


def wrong(reply: str, shop: dict[str, Any], state: dict[str, Any], bill: Optional[dict[str, Any]], language: str) -> str:
    """Why this answer may not go out; "" = it may."""
    if language in ("te", "hi") and len(re.findall(r"[A-Za-z]", reply)) > 6 and not re.search(r"[\u0900-\u0d7f]", reply):
        return st._IN_ENGLISH + ("Telugu, in Telugu letters." if language == "te" else "Hindi, in Devanagari letters.")
    known = _allowed_money(shop, state, bill)
    bad = [n for n in st.money_in(st._LIMIT.sub(" ", reply)) if n not in known]
    if bad:
        return (f"₹{bad[0]} is no price of this shop. Say only prices of THE SHELF; a total comes from `checkout`: call `checkout` now if they want to buy, "
                "a lower price only from `offer_price`.")
    if not state.get("order") and _ORDERED.search(reply):
        return "nothing is ordered before their yes on the bill: never say it is. If they agreed to buy, call `checkout` now."
    if any(f.startswith("Due") for f in state.get("order_facts") or []) and _NO_DUE.search(reply):
        return "the money of the order is still due as far as the shop has written: never say it came or that nothing is due. If they say they paid, call `about_order` with paid."
    if st._TAKE_A_SEAT.search(reply):
        return "never ask them to sit. Go on with what they need."
    return ""


# "Send me a photo" without a place to put one (real model 2026-12-31).
_WANTS_PHOTO = re.compile(r"ఫోటో[^.?!।]{0,25}(?:పంప|పెట్ట|పెడితే|ఇవ్వ|ఇస్తే|జోడించ|అప్)|(?:फ़ोटो|फोटो|तस्वीर)[^.?!।]{0,25}(?:भेज|डाल|लगा|दीजिए|दे दें)|"
                          r"\b(?:send|add|share|upload|give)\b[^.?!]{0,25}\bphoto", re.IGNORECASE)
_NO_PLACE = ("you ask for a photo, but there is no place to put one on their screen. If a grown-up wants to see a thing on themselves or in their home, call `see_on` for it now. "
             "For a child: do not ask for a photo; say it is only for grown-ups.")


def only_true(reply: str, shop: dict[str, Any], state: dict[str, Any], bill: Optional[dict[str, Any]], language: str) -> str:
    """The last net: a sentence that is still wrong is taken out."""
    if not wrong(reply, shop, state, bill, language):
        return reply
    kept = " ".join(p for p in re.split(r"(?<=[.?!।\n])\s+", reply) if not wrong(p, shop, state, bill, language)).strip()
    return kept


# ------------------------------------------------------------------ the bill --
def line_items(shop: dict[str, Any], state: dict[str, Any], given: dict[str, Any]) -> list[dict[str, Any]]:
    """What the model named -> the desk's own items. Raises ToolError with what to put right."""
    by_id, items = {g["id"]: g for g in shop["goods"]}, []
    for row in (given.get("lines") or [])[:30]:
        g = by_id.get(str((row or {}).get("id") or "")) if isinstance(row, dict) else None
        if g is None:
            raise st.ToolError("Unknown id. Use the ids of THE SHELF.")
        if g["ask"]:
            raise st.ToolError(f"{g['name']} has no fixed price: the shop has to tell it. Leave it out and call `ask_shop` about it.")
        money, qty = _number(row.get("rupees")), _number(row.get("qty"))
        if money > 0:
            if g["unit"] not in _WEIGHED:
                raise st.ToolError(f"{g['name']} is sold by the {_unit(g['unit'])}, not for an amount. Say how many the money buys at ₹{g['price']} and ask.")
            qty = money / g["price"]
        qty = round(qty or 1, 3)
        if g["unit"] not in _WEIGHED and qty != int(qty):
            raise st.ToolError(f"{g['name']} is sold whole. Say how many {_unit(g['unit'])}.")
        note, had = st._text(row.get("note"), 120), next((i for i in items if i["product_id"] == g["product_id"]), None)
        if had:  # the same thing said twice (some small, some big pieces) is one line of the shop's bill
            had.update(qty=round(had["qty"] + qty, 3), note="; ".join(n for n in (had["note"], f"{qty:g}: {note}" if note else "") if n)[:120])
        else:
            items.append({"product_id": g["product_id"], "qty": qty, "note": note})
    if not items:
        raise st.ToolError("Nothing to bill.")
    for item in items:
        deal = (state.get("deals") or {}).get(item["product_id"])
        if deal and item["qty"] <= deal["qty"]:
            item["deal_id"] = deal["id"]
    return items


def said_error(error: PosError) -> str:
    return re.sub(r"\s+", " ", str(getattr(error, "message", "") or error))


def bill_of(desk: Any, shop: dict[str, Any], user: str, items: list[dict[str, Any]], way: str, language: str) -> dict[str, Any]:
    """The bill as the shop's own engine makes it (its offers and GST inside)."""
    door = shop["door"]
    by_product = {g["product_id"]: g for g in shop["goods"]}
    with desk.store._tx() as conn:
        lines = desk._items_from(conn, shop["id"], items, "" if door == "desk" else user, check_left=door == "phone", staff=False)
        billed = desk.with_fee(conn, shop["id"], lines, way) if door == "phone" else lines
        real = desk._bill_total(conn, shop["id"], billed, way if door == "phone" else "", "shop_qr" if door == "phone" else "")
    fee = sum(x["price_paise"] for x in billed if x.get("fee"))
    shown = []
    for x in lines:
        g, qty = by_product.get(x["product_id"], {}), x["qty_milli"] / 1000
        marked = g.get("price", rupees(x["price_paise"]))
        shown.append({"id": g.get("id", ""), "name": _name(g, language) if g else x["name"], "option": x.get("note") or "", "unit": g.get("unit", ""),
                      "qty": int(qty) if qty == int(qty) else qty, "price": rupees(x["price_paise"]), "marked": marked, "usual": 0,
                      "amount": rupees(x["price_paise"] * x["qty_milli"] // 1000)})
    goods_paise = sum(x["price_paise"] * x["qty_milli"] // 1000 for x in lines)
    total = goods_paise + fee if real is None else real
    off, extra = max(0, goods_paise + fee - total), max(0, total - goods_paise - fee)
    te = language == "te"
    return {"shop": shop["name"], "shop_address": shop.get("address") or "", "shop_phone": shop.get("phone") or "", "lines": shown, "items": items, "goods_total": rupees(goods_paise),
            "off": rupees(off), "offer": ("షాప్ ఆఫర్" if te else "Shop's offer") if off else "", "extra": rupees(extra),
            "saved": rupees(sum(max(0, round(x["marked"] * 100) - round(x["price"] * 100)) * x["qty"] for x in shown)), "saved_all": 0,
            "total": rupees(total), "total_paise": total, "way": way, "delivery": bool(fee), "delivery_fee": rupees(fee), "needs_place": way == "delivery", "needs_person": False,
            "buyer": None, "details": [], "turn": None, "keep_paper": False, "person_called": "", "paper_called": "", "state": "open", "real": True,
            "note": {"here": "ఇక్కడే తింటారు" if te else "Eat here", "pickup": ("పార్సిల్" if te else "Packed") if door == "desk" else ("మీరే వచ్చి తీసుకుంటారు" if te else "You will pick it up"),
                     "delivery": ("ఇంటికి డెలివరీ." if te else "Home delivery.") if fee else ("ఇంటికి డెలివరీ. ఛార్జ్ ఉంటే షాపు చెప్తుంది." if te else "Home delivery. If there is a charge, the shop will tell you.")}[way]}


def way_for(shop: dict[str, Any], way: str) -> str:
    if way not in ("here", "pickup", "delivery"):
        way = "here" if shop["table"] else "pickup"
    if way == "delivery" and (shop["door"] == "desk" or shop.get("no_delivery")):
        raise st.ToolError("This shop does not deliver from here. Tell them and offer that they take it along.")
    if way == "here" and shop["door"] == "phone" and not shop["table"]:
        raise st.ToolError("They are not at a table of the shop. Use pickup, or delivery when they want it at home.")
    return way


def place(desk: Any, shop: dict[str, Any], user: str, bill: dict[str, Any], talk: str, me: dict[str, Any], pay_ok: bool = False) -> dict[str, Any]:
    """The yes: a real order at the shop. The same bill never makes two (client_txn_id)."""
    payload: dict[str, Any] = {"client_txn_id": f"talk-{talk[:24]}-{bill['no']}"[:64], "items": bill["items"], "pay_first_ask": True, "pay_first_ok": pay_ok}
    if shop["door"] == "desk":
        # As the desk phone itself sends it (askodoxDeskWayOrder): both ways are a takeaway order, "eat here" is told in the note.
        payload.update(kind="takeaway", notes="Eat here · ఇక్కడే తింటారు" if bill["way"] == "here" else "Parcel · పార్సెల్")
        return desk.place(user, None, payload, business_id=shop["id"], source="desk_phone")
    if bill["way"] == "delivery" and bill.get("at"):
        payload.update(lat=bill["at"][0], lng=bill["at"][1])
    payload.update(kind={"here": "dine_in", "pickup": "takeaway", "delivery": "delivery"}[bill["way"]], name=me.get("name") or "", phone=me.get("phone") or "",
                   address=" - ".join(p for p in (bill.get("address"), bill.get("pin")) if p))
    return desk.place(user, shop["code"], payload)


_HI = {"placed": "ऑर्डर भेज दिया। दुकान के मानने का इंतज़ार है।", "accepted": "दुकान ने ऑर्डर मान लिया।", "preparing": "तैयार हो रहा है।", "ready": "तैयार है।", "packed": "पैक हो गया।",
       "served": "परोस दिया।", "handed": "दे दिया गया। धन्यवाद!", "out_for_delivery": "आपके पास आने के लिए निकल गया है।", "delivered": "पहुँच गया। धन्यवाद!",
       "done": "पूरा हुआ। धन्यवाद!", "rejected": "दुकान यह ऑर्डर नहीं ले पाई।", "cancelled": "रद्द हो गया।"}
_CLOSED = ("done", "rejected", "cancelled")


def _after_sent(order: dict[str, Any], language: str) -> str:
    """Right after "your order went": the stage only when it says something more."""
    if order["stage"] != "placed":
        return order["text"]
    return {"te": "షాపు ఒప్పుకోవాలి.", "hi": "दुकान के मानने का इंतज़ार है।"}.get(language, "The shop has to accept it.")


def _to(name: str, end: str) -> str:
    """A Telugu ending after a name: apart when the name ends in a bare consonant ("మటన్" + "కి" would join letters)."""
    return name + ("\u200c" if name.endswith("\u0c4d") else "" if re.search(r"[\u0c00-\u0c7f]$", name) else " ") + end


def stage_words(view: dict[str, Any], language: str) -> str:
    text = view.get("stage_text") or {}
    line = _HI.get(view["stage"], text.get("en", "")) if language == "hi" else text.get(language) or text.get("en") or ""
    auto = view.get("auto") or {}
    if view["stage"] == "rejected" and auto.get("action") == "reject":  # the owner's own rule said no, with what else can be done
        line = " ".join(str(auto.get(k) or "") for k in (("te", "alternative_te") if language == "te" else ("en", "alternative_en"))).strip() or line
    return line


def order_of(view: dict[str, Any], bill: dict[str, Any], language: str) -> dict[str, Any]:
    return {"id": view["id"], "stage": view["stage"], "way": bill["way"], "text": stage_words(view, language), "token": view.get("token") or 0,
            "items": ", ".join(f"{x['qty']} {x['name']}" for x in bill["lines"])[:300], "total": bill["total"]}


def pay_part(view: dict[str, Any]) -> dict[str, Any]:
    """The shop's own UPI with what is due now, for the button under the order: the money goes straight to the shop."""
    link = next((p["upi_link"] for p in view.get("pay") or [] if isinstance(p, dict) and p.get("upi_link")), "")
    if view.get("is_test"):
        return {"pay_link": link, "due": 1} if link else {}
    due = (view.get("invoice") or {}).get("balance_paise") or (view.get("pay_first") or {}).get("amount_paise") or 0
    return {"pay_link": link, "due": rupees(due)} if link and due and view.get("pay_choice") != "cash" else {}


def _when(view: dict[str, Any]) -> str:
    """"How long will it take?" is answered from the shop's own clock (Haiku 2026-12-26 sent it to the owner)."""
    soon = (view.get("promise") or {}).get("en") or ""
    if soon and view["stage"] not in _CLOSED:
        return f"When: {soon} (the shop's estimate)"
    return "The shop has told no time yet; it can only be asked" if view["stage"] in ("placed", "accepted") else ""


def paper_facts(view: dict[str, Any], language: str = "") -> dict[str, Any]:
    """What the paper of an order has to say besides the bill of the yes, as it stands NOW: the shop's own bill number, what is paid and what is due.
    Without a language no words of the order's stage (a paper looked at months later)."""
    bill = view.get("invoice") or {}
    out: dict[str, Any] = {"cancelled": view["stage"] in ("cancelled", "rejected")}
    if language:
        out["status"] = stage_words(view, language)
    if bill:
        out.update(invoice_no=str(bill.get("number") or ""), invoice_total=rupees(bill.get("total_paise")), paid=rupees(bill.get("paid_paise")),
                   due=rupees(bill.get("balance_paise")), less=rupees(bill.get("less_paise")))
    return out


def for_paper(bill: dict[str, Any]) -> dict[str, Any]:
    return {k: v for k, v in bill.items() if k not in ("items", "total_paise", "pay_first", "at")}


def order_facts(view: dict[str, Any]) -> list[str]:
    """What else is true of the order now: money, change, an offer for something that went wrong."""
    out, bill, first = [], view.get("invoice"), view.get("pay_first") or {}
    due = (bill or {}).get("balance_paise") or first.get("amount_paise") or 0
    # What went wrong and is not settled yet (order_care.py) also stands after an order was turned down: money may still be owed.
    care = [f"{c['kind_en']}: {c['en']}" + {"offer": " (take_offer / ask_more / give_back)", "no": " (ask_person / all_right)", "ok": " (all_right / not_right)",
                                            "says": " (all_right / not_right)", "gave": " (all_right / not_right)"}.get(c["state"], "") for c in view.get("care") or []]
    if view["stage"] in _CLOSED and view["stage"] != "done":
        return care + ([view["refund"]["en"]] if (view.get("refund") or {}).get("en") and not care else [])
    if pay_part(view):
        out.append(f"Due now ₹{rupees(due)}: a button to pay the shop's own UPI is on their screen. Only the shop can say that money has come")
    elif bill and not due:
        out.append("Paid in full, the shop has written it")
    elif due:
        out.append(f"Due ₹{rupees(due)}" + (", they said they pay in cash" if view.get("pay_choice") == "cash" else ""))
    when = _when(view)
    if when:
        out.append(when)
    change = view.get("change") or {}
    if change.get("note_paise") and change.get("carry_paise"):
        out.append(f"They will hand over ₹{rupees(change['note_paise'])}: ₹{rupees(change['carry_paise'])} change is brought")
    if first.get("state") == "said" or view.get("said_paid"):
        out.append("They said they have paid; the shop is looking whether it came")
    out += care
    for case in [] if care else ((view.get("fair") or {}).get("cases") or []):
        if case.get("status") == "offered":
            out.append(f"Something was wrong: the shop offers ₹{rupees(case.get('offer_paise'))} off and they keep the goods. Ask whether that is all right (take_offer / ask_more / give_back)")
        elif case.get("status") == "asked":
            out.append("Something was wrong: the shop was told and has not answered yet")
    if view.get("can_rate"):
        out.append("It has come: when they have not said how it was, ask once whether everything is all right")
    return out


def _care_news(state: dict[str, Any], view: dict[str, Any], language: str) -> str:
    """What moved in the order's troubles since it was last told, in the customer's language; remembers that it was told."""
    now = {c["id"]: f"{c['state']}:{c['paise']}" for c in view.get("care") or []}
    before, state["care_told"] = state.get("care_told") or {}, now
    return " ".join(c.get(language) or c["en"] for c in view.get("care") or [] if before.get(c["id"]) != now[c["id"]])


_STAR_WORDS = {"ఒక": 1, "ఒక్క": 1, "రెండు": 2, "మూడు": 3, "నాలుగు": 4, "ఐదు": 5, "అయిదు": 5, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
               "एक": 1, "दो": 2, "तीन": 3, "चार": 4, "पांच": 5, "पाँच": 5, "oka": 1, "rendu": 2, "moodu": 3, "nalugu": 4, "aidu": 5, "ayidu": 5}
_STARS = re.compile(rf"(?<![\w\u0900-\u0d7f])([1-5]|{'|'.join(sorted(_STAR_WORDS, key=len, reverse=True))})\s*(?:స్టార్|స్టారు|నక్షత్ర|स्टार|star)", re.IGNORECASE)
_NO_STARS = re.compile(r"\?|ఇవ్వను|ఇవ్వలే|ఇవ్వం|వద్దు|కూడా\s+(?:లేదు|ఎక్కువ)|नहीं|\b(?:not|no|never|hotel)\b|హోటల్", re.IGNORECASE)


def stars_said(words: str) -> int:
    """"ఐదు స్టార్లు", "5 stars", "पाँच स्टार" -> 5; 0 = none, or a question."""
    found = {_STAR_WORDS.get(n.casefold()) or int(n) for n in _STARS.findall(st.plain(words or ""))}
    return found.pop() if len(found) == 1 and not _NO_STARS.search(words) else 0


def public_order(view: dict[str, Any], language: str) -> dict[str, Any]:
    """For the bill on the screen: the shop's real steps, as the demo's page draws them."""
    from app.services.pos_frontdesk import STAGE_TEXT

    flow, stage = list(view.get("flow") or []), view["stage"]
    at = flow.index(stage) if stage in flow else -1
    steps = [{"text": stage_words({"stage": s, "stage_text": {"en": STAGE_TEXT[s][0], "te": STAGE_TEXT[s][1]}}, language), "done": i <= at} for i, s in enumerate(flow)]
    closed = stage in _CLOSED
    return {"id": view["id"], "state": "cancelled" if stage in ("cancelled", "rejected") else "done" if stage == "done" else "going", "rating": None, "way": "shop",
            "news_in": 0 if closed and not any(c["state"] != "closed" for c in view.get("care") or []) and (view.get("refund") or {}).get("state") not in ("claimed", "owed") else NEWS_EVERY, **pay_part(view), "place": "", "where": "", "steps": [] if stage in ("cancelled", "rejected") else steps, "track": view["id"],
            "facts": paper_facts(view, language)}


def tell_shop(after: Any, shop: dict[str, Any], order: dict[str, Any], given: dict[str, Any]) -> tuple[str, dict[str, Any]]:
    """What they said about the order, written where the order page writes it -> (what the seller is told, the order now)."""
    what, oid = str(given.get("what") or ""), order["id"]
    if what in ("pay_cash", "pay_online"):
        note = st._int(given.get("note_rupees")) if what == "pay_cash" else 0
        after.how(oid, "cash" if what == "pay_cash" else "online")
        told = "The shop knows they pay in cash."
        if note > 0:
            try:
                after.note(oid, note * 100)
                told += f" It brings the change for a ₹{note} note."
            except PosError as error:
                if error.code != "change_closed":  # nobody carries change to somebody who comes to the counter
                    raise
        if what == "pay_online":
            told = "The button to pay the shop's own UPI is under the order once the shop has made the bill. Say it in one sentence."
    elif what == "paid":
        after.paid(oid)
        told = "The shop was asked to look whether the money came. Say that, and that you will tell them; never say it has come."
    elif what == "came":
        after.came(oid)
        told = "Written: it has come. Ask in one short sentence whether everything is all right."
    elif what == "stars":
        stars = st._int(given.get("stars"))
        if not 1 <= stars <= 5:
            raise st.ToolError("Ask how many stars, one to five.")
        after.rate(oid, stars)
        told = "Kept. Thank them in a few words." if stars > 3 else "Kept. Ask kindly what was not good, once."
    elif what == "trouble":
        kind = str(given.get("kind") or "")
        names = {g["id"]: g["product_id"] for g in shop["goods"]}
        case = after.trouble(oid, kind, [names[i] for i in given.get("ids") or [] if i in names], st._text(given.get("words"), 200))
        if case.get("care") or case.get("cancelled"):
            now = "the order is cancelled." if case.get("cancelled") else case["care"]["en"]
            safe = " FIRST tell them to call 108 when somebody is ill, 112 in danger. Never advise a medicine." if kind == "unsafe" else ""
            return f"Written.{safe} Say you are sorry, in one short sentence, and what comes now: {now} A photo on the order page helps. Promise no money.", after.view(oid)
        told = "The shop was told. Say you are sorry, in one short sentence, and what comes now: " + (
            f"it offers ₹{rupees(case.get('offer_paise'))} off and they keep the goods; ask if that is all right." if case.get("status") == "offered"
            else "the shop answers soon and you tell them; a photo on the order page helps it to decide. Promise no money.")
    elif what in ("take_offer", "ask_more", "give_back"):
        more = st._int(given.get("rupees")) if what == "ask_more" else 0
        if what == "ask_more" and more <= 0:
            raise st.ToolError("Ask which amount they think is right.")
        after.answer(oid, {"take_offer": "yes", "ask_more": "change", "give_back": "no"}[what], more * 100)
        told = {"take_offer": "Written: that much less, and they keep the goods. Thank them.", "ask_more": "The shop was told the amount they want; it answers soon.",
                "give_back": "Written: the shop arranges to take the goods back. Promise no day and no money."}[what]
    elif what in ("all_right", "not_right"):
        after.settled(oid, what == "all_right")
        told = "Written." + (" Thank them." if what == "all_right" else " A person of ASKODOX looks at it now. Promise no money.")
    elif what == "ask_person":
        after.person(oid, st._text(given.get("words"), 200))
        told = "Written. Say what THE ORDER says about it now. Promise no money."
    else:
        raise st.ToolError("Unknown `what`.")
    return told, after.view(oid)


# --------------------------------------------------------------- the welcome --
def welcome(shop: dict[str, Any], language: str) -> str:
    """Fixed words: heard at once, and nothing is paid for a page that was only opened."""
    part = st.part_of_day()
    wish = {"te": {"morning": "శుభోదయం అండి!", "afternoon": "శుభ మధ్యాహ్నం అండి!"}.get(part, "నమస్తే అండి!" if part == "night" else "శుభ సాయంత్రం అండి!"),
            "hi": "नमस्ते जी!"}.get(language, {"morning": "Good morning!", "afternoon": "Good afternoon!", "evening": "Good evening!"}.get(part, "Hello!"))
    last = ", ".join(f"{i['qty']:g} {i['name']}" for i in (shop.get("last") or [])[:3]) if shop["door"] == "phone" else ""
    if language == "te":
        return f"{wish} {_to(shop['name'], 'కి')} స్వాగతం. " + (f"పోయినసారి {last} తీసుకున్నారు. అవే ఇవ్వనా, వేరేవి కావాలా?" if last else "ఏం కావాలో చెప్పండి.")
    if language == "hi":
        return f"{wish} {shop['name']} में आपका स्वागत है। " + (f"पिछली बार {last} लिया था। वही दूँ, या कुछ और?" if last else "बताइए क्या चाहिए।")
    return f"{wish} Welcome to {shop['name']}. " + (f"Last time you took {last}. The same again, or something else?" if last else "Tell me what you would like.")


_SAID = {
    "te": {"place": "ఎక్కడికి పంపాలి అండీ? అడ్రస్, 6 అంకెల పిన్ కోడ్ చెప్పండి, లేదా బిల్లులో రాయండి.",
           "changed": "ఒక్క నిమిషం అండి, ధర ఇప్పుడే మారింది. కొత్త బిల్లు ఇదిగో, మొత్తం ₹{total}. సరేనా?",
           "sent": "మీ ఆర్డర్ {shop} వెళ్ళింది. {stage} ఏదైనా మారితే నేనే చెప్తాను.", "token": "మీ టోకెన్ {token}. మొత్తం ₹{total}.",
           "well": "అంతా బాగుందా అండీ?",
           "again": "సరిగ్గా వినలేదండి, ఇంకోసారి చెప్తారా?"},
    "hi": {"well": "सब ठीक है न?", "place": "कहाँ भेजना है? पता और 6 अंकों का पिन कोड बताइए, या बिल में लिखिए।", "changed": "एक मिनट, दाम अभी बदला है। नया बिल देखिए, कुल ₹{total}। ठीक है?",
           "sent": "आपका ऑर्डर {shop} को भेज दिया। {stage} कुछ बदलेगा तो मैं ख़ुद बताऊँगी।", "token": "आपका टोकन {token}। कुल ₹{total}।", "again": "ठीक से सुना नहीं, एक बार फिर बताइए?"},
    "en": {"place": "Where should it go? Tell me the address and the 6-digit PIN code, or write it on the bill.",
           "changed": "One moment, the price changed just now. Here is the new bill, ₹{total} in all. Is that all right?",
           "well": "Is everything all right?",
           "sent": "Your order went to {shop}. {stage} I will tell you when something changes.", "token": "Your token is {token}. ₹{total} in all.",
           "again": "I did not hear that well. Could you say it once more?"}}


def _line(language: str, key: str, **values: Any) -> str:
    return " ".join(_SAID.get(language, _SAID["en"])[key].format(**values).split())


def over_for_today(shop: dict[str, Any], language: str) -> dict[str, Any]:
    """The free AI answers of the day are used up: said in words; the order page and the shop's phone still work."""
    call = shop.get("phone") or ""
    reply = {"te": "ఈ రోజుకి నాతో మాటలు అయిపోయాయండి, రేపు మళ్ళీ మాట్లాడదాం. ఇప్పుడు కావాలంటే షాపు ఐటమ్స్ పేజీలో ఎంచుకుని ఆర్డర్ చేయండి" + (f", లేదా షాపుకి కాల్ చేయండి: {call}." if call else "."),
             "hi": "आज की बातचीत पूरी हो गई, कल फिर बात करेंगे। अभी चाहिए तो दुकान के पेज से चुनकर ऑर्डर कीजिए" + (f", या दुकान को फ़ोन कीजिए: {call}।" if call else "।")
             }.get(language, "That is all I can talk today; let us talk again tomorrow. To order now, choose from the shop's items page" + (f", or call the shop: {call}." if call else "."))
    return {"reply": reply, "aloud": reply.split(".")[0], "voice": True, "limit": "answers", "goods": [], "checkout": None, "see": None, "shop": shop["name"], "lead": None,
            "orders": [], "placed": None, "real": True}


# ------------------------------------------------------------------ one turn --
def turn(state: dict[str, Any], words: str, *, ask: Callable[..., dict[str, Any]], desk: Any, shop: dict[str, Any], user: str, talk: str,
         language: str = "te", me: Optional[dict[str, Any]] = None, place_: Optional[dict[str, Any]] = None, enter: bool = False, tick: bool = False,
         bargain: Any = None, after: Any = None, locate: Optional[Callable[[str], Any]] = None,
         can: Any = (), papers: Optional[list[dict[str, Any]]] = None) -> dict[str, Any]:
    """One thing the customer said -> the answer, in the shape the talk page draws. ``shop`` = the shop as it is NOW (shop_now).
    ``bargain`` = the shop's own price talk: .offer(product, qty, rupees), .take(id), .mine(id); None = fixed prices.
    ``can`` = what this app can draw besides the bill (see, turn, paper); ``papers`` = this customer's earlier bills of this shop."""
    started, me = time.monotonic(), me or {}
    words = " ".join(str(words or "").split())[:1500]
    state = {**state, "deals": dict(state.get("deals") or {})}
    messages, log = list(state.get("messages") or []), list(state.get("log") or [])
    usage = dict(state.get("usage") or {})
    bill, new_bill, shown, orders = state.get("checkout"), None, [], []
    reply, placed, quiet = "", None, False
    order, see, paper = state.get("order"), None, None
    can = [c for c in CAN if c in (can or ())] if shop["door"] == "phone" else []
    papers = [p for p in papers or [] if p.get("shop_id") == shop["id"]] if "paper" in can else []

    def out() -> dict[str, Any]:
        kept = {**state, "checkout": bill, "messages": messages, "usage": usage,
                "log": log + ([] if tick or enter else [{"who": "buyer", "text": words}]) + ([{"who": "seller", "text": reply, "goods": [g["name"] for g in shown],
                    "bill": new_bill["total"] if new_bill else None, "ms": int((time.monotonic() - started) * 1000)}] if reply else [])}
        clean = {k: v for k, v in new_bill.items() if k not in ("items", "total_paise")} if new_bill else None
        # Theirs from the yes on: found again in "My bills" and by a later talk with this shop.
        mine = {**for_paper(bill), "shop_id": shop["id"]} if new_bill and bill and bill.get("state") == "done" and bill.get("keep_paper") else None
        return {"reply": reply, "goods": shown, "checkout": clean, "see": see, "paper": paper, "keep": mine, "lead": None, "shop": shop["name"], "orders": orders, "quiet": quiet,
                "placed": placed, "real": True, "state": kept}

    def again() -> None:
        """The yes was heard but its answer was lost on the way: the same order once more, never a second one."""
        nonlocal reply, new_bill, placed, orders
        view = desk.order(shop["id"], user, order["id"]) if shop["door"] == "desk" else desk.view_mine(user, order["id"])
        new_bill = bill
        if shop["door"] == "desk":
            placed, reply = view, _line(language, "token", token=order["token"] or view["id"][-4:], total=order["total"])
        else:
            orders, reply = [public_order(view, language)], _line(language, "sent", shop=_to(shop["name"], "కి") if language == "te" else shop["name"], stage=_after_sent(order, language))

    if tick:
        quiet = True
        if order and shop["door"] == "phone":
            view = desk.view_mine(user, order["id"])
            orders = [public_order(view, language)]
            if view["stage"] != order["stage"]:
                quiet = False
                state["order"] = {**order, "stage": view["stage"], "text": stage_words(view, language)}
                reply = state["order"]["text"]
                if view.get("can_rate") and after and not state.get("asked_well"):  # it is in their hands: the shop wants to know
                    state["asked_well"], reply = True, f"{reply} {_line(language, 'well')}"
            news = _care_news(state, view, language)  # a trouble moved on: said once, beside the order's own news
            if news:
                quiet, reply = False, f"{reply} {news}".strip()
            if reply:
                messages += [{"role": "user", "content": f"(News of their order: {reply})"}, {"role": "assistant", "content": reply}]
        return out()
    if enter:
        reply = welcome(shop, language)
        state["fresh"] = ""
        messages += [{"role": "user", "content": "(A customer has come.)"}, {"role": "assistant", "content": reply}]
        return out()

    if place_ and bill and bill.get("state") == "open" and bill.get("needs_place"):
        bill = {**bill, "address": st._text(place_.get("address"), 200), "pin": st.pin_of(place_.get("pin"))}
        if place_.get("lat") is not None and place_.get("lng") is not None:
            bill["at"] = [place_["lat"], place_["lng"]]
    said = re.sub(r"[.!,।\s]+", " ", words).strip().casefold()
    if said in _YES and state.get("fresh") == "order" and order and bill:
        again()
        return out()
    # A yes is for the bill only when that bill was the last thing shown: after "no", or another question, it would send an order nobody
    # wanted (fresh review 2026-12-26). Any later yes goes to the talk, which shows the bill again.
    if bill and bill.get("state") == "open" and state.get("fresh") == "bill" and said in _YES:
        if bill["needs_place"] and not (bill.get("address") and bill.get("pin")):
            new_bill, reply = bill, _line(language, "place")
        else:
            try:
                fresh = bill_of(desk, shop, user, bill["items"], bill["way"], language)
                if fresh["total_paise"] != bill["total_paise"]:
                    ist = datetime.now(_IST)
                    bill = new_bill = {**fresh, **{k: bill[k] for k in ("address", "pin", "date", "at", "buyer", "keep_paper") if k in bill}, "no": f"{ist:%y%m%d%H%M%S}"}
                    reply = _line(language, "changed", total=bill["total"])
                else:
                    if bill["way"] == "delivery" and not bill.get("at") and shop.get("max_km") and locate:
                        bill = {**bill, "at": locate(f"{bill['address']} {bill['pin']}")}  # how far it is decides whether the shop goes there
                    view = place(desk, shop, user, bill, talk, me, pay_ok=bool(bill.get("pay_first")))
                    if view["stage"] == "rejected":  # the owner's own rule (smallest order, closing time, too far): nothing goes, say what can be done
                        bill, reply = None, stage_words(view, language)
                        if bargain:
                            bargain.give_back(view["id"])
                    else:
                        order = state["order"] = order_of(view, bill, language)
                        bill = new_bill = {**bill, "state": "done", "order": view["id"]}
                        state["deals"] = {}
                    if bill is None:
                        pass
                    elif shop["door"] == "desk":
                        placed = view
                        reply = _line(language, "token", token=order["token"] or view["id"][-4:], total=bill["total"])
                    else:
                        orders = [public_order(view, language)]
                        reply = _line(language, "sent", shop=_to(shop["name"], "కి") if language == "te" else shop["name"], stage=_after_sent(order, language))
            except PosError as error:
                if error.code == "pay_first" and not bill.get("pay_first"):
                    # The shop is paid first: told before the order goes, and asked once more.
                    bill = new_bill = {**bill, "pay_first": True}
                    reply = str(error.extra.get("te" if language == "te" else "en") or said_error(error))
                else:  # finished meanwhile, the shop closed: nothing went, the bill is no bill any more
                    bill, reply = None, said_error(error)
                    if error.code == "deal":
                        state["deals"] = {}
        state["fresh"] = "bill" if bill and bill["state"] == "open" else "order" if bill else ""
        messages += [{"role": "user", "content": words}, {"role": "assistant", "content": reply}]
        return out()

    # ------------------------------------------------------------- the talk --
    messages = st._recent_messages(messages) + [{"role": "user", "content": words}]
    bargain = bargain if shop["door"] == "phone" else None
    tools = TOOLS + ([BARGAIN] if bargain else []) + ([SEE] if "see" in can else []) + ([PAPER] if "paper" in can else [])
    after = after if order and shop["door"] == "phone" and (order["stage"] not in ("rejected", "cancelled") or getattr(after, "care", None)) else None
    if after:
        tools = [*tools, AFTER]
        after.said = care_ticket.own_words(log, words)
        seen, stars = after.view(order["id"]), stars_said(words)
        if stars and seen.get("can_rate"):  # written whatever the model does with it: "five stars" was only thanked for (real model 2026-12-28)
            after.rate(order["id"], stars)
            seen = after.view(order["id"])
        state["order_facts"] = order_facts(seen) + ([f"They just gave {stars} of 5 stars; it is written. " + ("Thank them in a few words." if stars > 3 else "Ask kindly what was not good, once.")] if stars else [])
        _care_news(state, seen, language)  # the talk knows it from here
    for pid, asked in list((state.get("asked") or {}).items()):  # has the owner answered an earlier price?
        got = bargain.mine(asked["id"]) if bargain else {}
        if got.get("status") in ("accepted", "countered"):
            state["deals"][pid] = {"id": got["id"], "name": got["name"], "price": rupees(got["deal_paise"]), "qty": got["qty"], "counter": got["status"] == "countered"}
        if got.get("status") != "asked":
            state["asked"] = {k: v for k, v in state["asked"].items() if k != pid}
    spoken, beside, note, checked = [], [], "", 0

    def system() -> str:
        return RULES % {"door": _DOOR[shop["door"]], "ways": _WAYS[shop["door"]], "yes": {"te": "అవును", "hi": "हाँ"}.get(language, "Yes"),
                        "bargain": "When they name a price themselves, `offer_price` puts it to the shop's own rule; say what it answers. When they only say it is too much, tell what "
                                   "the thing is worth or show a cheaper one." if bargain else "Prices are fixed here; say so kindly and show a cheaper thing.",
                        "more": "".join(CAN[c] for c in can),
                        "language": st._LANG.get(language, "the language they write in, in its own script."),
                        "shop": shop_words(shop, {**state, "checkout": bill, "papers": papers}, "turn" in can)}

    for _round in range(MAX_ROUNDS):
        data = ask(system=system() + note, tools=tools, messages=messages)
        for key, count in (data.get("usage") or {}).items():
            if isinstance(count, int):
                usage[key] = usage.get(key, 0) + count
        usage["calls"] = usage.get("calls", 0) + 1
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        texts = [t for t in (st.without_thoughts(st.plain(str(b.get("text") or "")), language) for b in blocks if b.get("type") == "text") if t]
        calls = [b for b in blocks if b.get("type") == "tool_use"]
        if not calls:
            why = "speak to the customer now, in their language." if not texts else wrong(" ".join(texts), shop, state, bill, language) or (
                _NO_PLACE if "see" in can and not see and not order and _WANTS_PHOTO.search(" ".join(texts)) else "")
            if why and checked < 2:
                checked, usage["checked"] = checked + 1, usage.get("checked", 0) + 1
                note = f"\n\nBEFORE YOU ANSWER THIS TIME: {why}"
                continue
            spoken = [t for t in (only_true(t, shop, state, bill, language) for t in texts) if t]
            break
        messages.append({"role": "assistant", "content": blocks})
        answers, beside = [], texts or beside
        for call in calls:
            given = call.get("input") if isinstance(call.get("input"), dict) else {}
            failed = False
            try:
                told = ""
                if call.get("name") == "show_goods":
                    ids = [str(i) for i in given.get("ids") or []][:3]
                    found = [g for g in shop["goods"] if g["id"] in ids]
                    if not found:
                        raise st.ToolError("Unknown ids. Use the ids of THE SHELF.")
                    shown += [{"id": g["id"], "name": _name(g, language), "price": g["price"], "unit": g["unit"], "image": g["image"], "usual": 0, "rating": 0,
                               "review": "", "ask": g["ask"], **({"turn": g["turn"]} if "turn" in can and g.get("turn") else {})} for g in found if g["id"] not in {s["id"] for s in shown}]
                    told = "They are looking at: " + ", ".join(g["name"] for g in found)
                elif call.get("name") == "see_on" and "see" in can:
                    g = next((g for g in shop["goods"] if g["id"] == str(given.get("id"))), None)
                    if g is None:
                        raise st.ToolError("Unknown id. Use the ids of THE SHELF.")
                    if not g["image"] or g["food"]:
                        raise st.ToolError("There is no picture of it that could be used. Describe it in words instead.")
                    see = {"id": g["id"], "name": _name(g, language), "image": g["image"], "where": "in_home" if given.get("where") == "in_home" else "on_me"}
                    told = "A place to add their photo is now in front of them. Tell them so in one short sentence."
                elif call.get("name") == "give_paper" and "paper" in can:
                    how, no, done = str(given.get("how") or ""), st._text(given.get("no"), 40), bill if bill and bill.get("state") == "done" else None
                    theirs = done if done and no in ("", done["no"]) else kept_papers.find(papers, no) if no else papers[0] if papers else None
                    if theirs is None:
                        raise st.ToolError("There is no such paper. A bill they have not said yes to is no paper yet.")
                    if how == "print" and not st._PRINT_SAID.search(words):
                        raise st.ToolError("They did not speak of printing. Take `show` or `whatsapp`.")
                    if how not in ("show", "whatsapp", "print"):
                        raise st.ToolError("Take `show` or `whatsapp`.")
                    paper = {"how": how, "bill": {**for_paper(theirs), **paper_facts(desk.view_mine(user, theirs["order"]), language)}}
                    told = {"show": "It is on their screen now, big.", "whatsapp": "WhatsApp opens with it now; they pick who gets it. It is sent only when they send it there.",
                            "print": "The printing is open on their phone."}[how] + " Say so in one short sentence."
                elif call.get("name") == "checkout":
                    had = bill if bill and bill.get("state") == "open" else {}
                    way, items = way_for(shop, str(given.get("way") or "")), line_items(shop, state, given)
                    for pid, deal in state["deals"].items():  # the shop's own lower price is theirs once they buy at it
                        if deal.get("counter") and any(i.get("deal_id") == deal["id"] for i in items):
                            bargain.take(deal["id"])
                            state["deals"][pid] = {**deal, "counter": False}
                    made = bill_of(desk, shop, user, items, way, language)
                    ist = datetime.now(_IST)
                    bill = new_bill = {**made, "no": f"{ist:%y%m%d%H%M%S}{len(log) % 100:02d}", "date": f"{ist:%d-%m-%Y %H:%M}",
                                       "address": st._text(given.get("address"), 200) or had.get("address", ""), "pin": st.pin_of(given.get("pin")) or had.get("pin", "")}
                    if shop["door"] == "phone":  # whose bill it is stands on it, seen before the yes; the shop gets the same name and number
                        bill = new_bill = {**bill, "buyer": {"name": me.get("name") or "", "phone": me.get("phone") or ""}, "keep_paper": bill["way"] != "here"}
                    told = f"The bill is on their screen: total ₹{bill['total']}" + (f", the shop's offer took ₹{bill['off']} off" if bill["off"] else "") + \
                        (f", ₹{bill['extra']} GST on top of the prices" if bill["extra"] else "") + ". Ask in one short sentence whether that is all right. Nothing is ordered yet."
                    if bill["needs_place"] and not (bill["address"] and bill["pin"]):
                        told += " The address or the PIN code is still missing: ask for it in the same sentence."
                elif call.get("name") == "ask_shop":
                    question = st._text(given.get("question"), 200)
                    told = desk._shop_qa(shop["id"], question, language == "te")
                    if not told:
                        heard = desk.tell_owner_question(shop["id"], question)
                        told = "Not known here. Say honestly that you do not know it" + (", that the owner was told their question" if heard else "") + \
                            ", and that they can call the shop" + (f" on {shop['phone']}." if shop.get("phone") else ".")
                elif call.get("name") == "offer_price" and bargain:
                    g = next((g for g in shop["goods"] if g["id"] == str(given.get("id"))), None)
                    price, qty = st._int(given.get("price")), _number(given.get("qty")) or 1
                    if g is None or price <= 0 or qty <= 0:
                        raise st.ToolError("Say which thing, the price they named and how many.")
                    if price not in st.money_in(words) and not re.search(rf"(?<!\d){price}(?!\d)", words.replace(",", "")):
                        raise st.ToolError("Only a price they named in their last words. Do not name one for them.")
                    got = bargain.offer(g["product_id"], qty, price)
                    if got["status"] in ("accepted", "countered"):
                        state["deals"][g["product_id"]] = {"id": got["id"], "name": g["name"], "price": rupees(got["deal_paise"]), "qty": got["qty"], "counter": got["status"] == "countered"}
                        told = (f"The shop gives it at ₹{rupees(got['deal_paise'])} for one, up to {got['qty']:g}." + (" That is its lowest." if got["status"] == "countered" else "")
                                + " Tell them; when they take it, call `checkout`.")
                    else:
                        if got["status"] == "asked":
                            state["asked"] = {**(state.get("asked") or {}), g["product_id"]: {"id": got["id"]}}
                        told = "The shop does not bargain on this: the price stays." if got["status"] == "declined" else \
                            "The owner was asked and answers on their phone soon; until then the price stays as it is. Tell them that."
                elif call.get("name") == "about_order" and after:
                    told, view = tell_shop(after, shop, order, given)
                    order = state["order"] = {**order, "stage": view["stage"], "text": stage_words(view, language)}
                    orders, state["order_facts"] = [public_order(view, language)], order_facts(view)
                    _care_news(state, view, language)
                elif call.get("name") == "cancel_order":
                    if not order or shop["door"] == "desk":
                        raise st.ToolError("There is no order to cancel here.")
                    try:
                        view = desk.cancel_mine(user, order["id"])
                    except PosError as error:
                        if error.code != "stage" or not getattr(after, "care", None):
                            raise
                        after.trouble(order["id"], "cancel", [], words)  # the shop has it already: only the shop can say yes now
                        raise st.ToolError("The shop has the order already, so it was asked to cancel; it answers soon. Tell them that, and promise nothing.") from None
                    order = state["order"] = {**order, "stage": view["stage"], "text": stage_words(view, language)}
                    orders = [public_order(view, language)]
                    told = "Cancelled. Say so kindly."
                else:
                    raise st.ToolError("No such tool.")
            except (st.ToolError, PosError) as error:
                if getattr(error, "code", "") == "deal":  # used or run out: the shop's own price again
                    state["deals"] = {}
                told, failed = (said_error(error) if isinstance(error, PosError) else str(error)), True
            answers.append({"type": "tool_result", "tool_use_id": call.get("id"), "content": told, **({"is_error": True} if failed else {})})
        messages.append({"role": "user", "content": answers})
    if not spoken:
        spoken = [t for t in (only_true(t, shop, state, bill, language) for t in beside) if t]
    reply = "\n".join(spoken) or ("" if new_bill else _line(language, "again"))
    messages.append({"role": "assistant", "content": reply or "…"})
    state["fresh"] = "bill" if new_bill else ""
    return out()


# ------------------------------------------------------------------ the shop --
def shop_now(desk: Any, user: str, *, door: str, code: str = "", business_id: str = "", photo: Callable[[str, str], str] = lambda b, p: "",
             running: bool = False) -> dict[str, Any]:
    """The shop as it stands this minute. Raises PosError (404 not on ASKODOX, 409 closed). ``running`` = they have an order here: it is
    followed and cancelled also after the shop closed (an empty shelf then)."""
    if door == "desk":
        with desk.store._connect() as conn:
            desk._floor(conn, business_id, user)
        code = business_id
    data = desk.resolve(code, "" if door == "desk" else user)
    biz = data["business"]
    if not data["open"] and not running:
        raise PosError(409, "shop", data["message"])
    known = [] if data["open"] else ["CLOSED now: nothing can be ordered. Only their running order can be spoken of"]
    with desk.store._connect() as conn:
        rules = desk._rules(conn, biz["id"])
    no_delivery = bool(rules.get("no_delivery"))
    if door == "phone":
        known.append("Home delivery: no" if no_delivery else ("Home delivery: yes" + (f", ₹{rupees(rules['delivery_fee_paise'])} for it, it is on the bill" if rules.get("delivery_fee_paise") else
                                                                                       "; a charge is not known here, the shop tells it if there is one"))
                     + (f"; not farther than {rules['max_km']:g} km" if rules.get("max_km") else ""))
        if rules.get("min_order_paise"):
            known.append(f"Smallest order: ₹{rupees(rules['min_order_paise'])}")
        if rules.get("pay_first"):
            known.append("Paid before it is made ready: " + ", ".join(rules["pay_first"]))
    if door == "phone" and not (data.get("table") or {}).get("name"):
        with desk.store._connect() as conn:  # a month plan that is used up: told before they choose, not after the yes
            shut = online_plans.closed_for(conn, conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (biz["id"],)).fetchone(), "takeaway", "shop_qr", user, desk._now())
        if shut:
            known.append("NOW this shop takes NO online orders: say so kindly at once, and that they can call the shop or go there. No `checkout`. Answer their other questions")
    if biz.get("phone"):
        known.append(f"The shop's phone: {biz['phone']}")
    known.append("The prices hold GST or it is added on the bill, as the shop set it" if biz.get("gst") else "No GST is added")
    try:
        from app.services.shop_follows import ShopFollows

        known += [f"{q['question']} {q['answer']}"[:300] for q in ShopFollows(desk.store.db_path).known_answers(biz["id"]) if str(q.get("answer") or "").strip()][:20]
    except Exception:
        pass  # the owner's answers are a help, never a need
    if not data["menu"] and not running:
        raise PosError(409, "menu", "ఈ షాప్ ఇంకా ఐటమ్స్ పెట్టలేదు (This shop has no items yet).")
    return {"id": biz["id"], "code": code, "door": door, "name": biz["name"], "address": biz.get("address") or "", "phone": biz.get("phone") or "",
            "table": (data.get("table") or {}).get("name") or "", "known": known, "no_delivery": no_delivery, "max_km": rules.get("max_km") or 0, "last": data["last_items"] if door == "phone" else [],
            "goods": shelf_of(data["menu"], lambda pid: photo(biz["id"], pid))}
