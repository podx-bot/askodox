"""The order desk reads the customer by MEANING, from the shop's own menu (owner 2026-12-18).

Owner's phone, the entrance desk with Tea Rs 10 / Biscuit Rs 5 / Coffee Rs 15: a customer said "రెండు టీ" and was told
"tea is usually Rs 20 to Rs 30, it depends on the town" -- a market price, not the shop's. The word matcher
(`pos_menu_voice.assist`) also could not join "టీ" / "ఛాయ్" / "chai" to "Tea" and put Tea in the cart for "tea entha".

Here the AI only says WHICH menu lines the customer means and what they want done (order / remove / price / ...).
Every price, total and item name in the reply is written by this code from the menu, never by the model, so the desk
can never say a price the shop did not set. ``None`` = no model answer: the caller falls back to the word matcher.
"""

from __future__ import annotations

import json
import logging
import re
from typing import Any, Callable, Dict, List, Optional, Sequence

from app.services.pos_menu_voice import MOST, _describe, _EN_ONE, _line, _price_of, _t, ask_amount, clean_qty, money_for, rupees, said_line, takes_parts, too_many

logger = logging.getLogger(__name__)

INTENTS = ("order", "remove", "price", "available", "menu", "special", "confirm", "clear", "not_on_menu", "greeting",
           "other")

PROMPT = """You are the order desk of ONE shop. A customer standing at the shop spoke (any language, any script, any
spelling, spoken numbers). Read their MEANING and map it ONLY to this shop's MENU below.

MENU (id | name | price | state):
{menu}

THEIR LIST SO FAR (id x qty): {cart}

CUSTOMER SAID: {said}

Rules:
- A word means a menu line when it is the same thing in any language or a common name for it (chai / ఛాయ్ / టీ = Tea,
  కాఫీ = Coffee, బిస్కెట్ = Biscuit). Never pick a line that is a different thing.
- Asking a price ("ఎంత", "rate", "kitna") or whether something is there is NOT an order: never put it in "add".
- "add" only when they ask to have / give / order it. A number with the item is its quantity (default 1).
- {amounts}
- "remove" = take a line off their list. "clear" = start again. "confirm" = they are done ("అంతే", "that's all",
  "order it").
- Something they want that is not on the MENU = intent "not_on_menu" with the thing in "missing". Never give a
  market price, a usual price or a price from anywhere else: prices exist ONLY in the MENU and this code says them.
- "other" = a question that is not about the menu (washroom, timing, parking): put a short polite answer in "reply"
  with NO price and NO number of rupees. If you do not know the shop's answer, say the staff will help.

Reply with ONE JSON object only:
{{"intent": one of {intents}, "add": [{{"id": "...", "qty": 1}}], "remove": ["id"], "items": ["id asked about"],{ask_key}
"missing": "", "reply": ""}}
"""


WHOLE_AMOUNTS = "Quantities are whole numbers."
PART_AMOUNTS = """"qty" is counted in the unit of that menu line ("per kg", "per dozen", "per piece" ...). Turn what they said into it:
  per kg / l / m / moora: decimals are fine. అర / half = 0.5, పావు / quarter = 0.25, ముప్పావు = 0.75, కిలోన్నర = 1.5, 250 grams = 0.25,
  300 ml = 0.3. Never round it. (moora / మూర = the arm-length flowers are sold by.)
  per dozen: అర డజన్ = 0.5; a plain count is pieces, so 6 bananas = 0.5 and 3 = 0.25.
  per piece / plate / pack / box / bunch / bag / bottle / tray: whole numbers; one dozen = 12, అర డజన్ = 6, జత / a pair = 2.
  When what they said cannot be sold that way (4 pieces of a per kg line, half a packet), do not guess: put that id in "ask_amount"
  and not in "add"."""


def _json_object(text: str) -> Optional[dict]:
    match = re.search(r"\{.*\}", str(text or ""), re.DOTALL)
    if not match:
        return None
    try:
        value = json.loads(match.group(0))
    except Exception:
        return None
    return value if isinstance(value, dict) else None


def _menu_lines(menu: Sequence[Dict[str, Any]], parts: bool = False) -> str:
    rows = []
    for m in menu[:150]:
        names = str(m.get("name") or "")
        if m.get("name_te"):
            names += f" / {m['name_te']}"
        also = [*(m.get("aliases") or []), *(m.get("maybe") or [])][:4]  # other names (owner 2026-12-20, ఛాయ్ = Tea)
        if also:
            names += " (also: " + ", ".join(str(a) for a in also) + ")"
        state = "finished today" if not m.get("available", True) else (
            "price on asking" if m.get("ask_price") else ("today's special" if m.get("today_only") else "available"))
        unit = str(m.get("unit") or "pcs").lower()
        per = f" per {_EN_ONE.get(unit, unit) if unit not in ('kg', 'l', 'm') else unit}" if parts else ""
        rows.append(f"{m['id']} | {names[:140]} | {'-' if m.get('ask_price') else rupees(int(m.get('price_paise') or 0)) + per}"
                    f" | {state}")
    return "\n".join(rows) or "(empty)"


def _over(value: Any) -> bool:
    try:
        return float(value) > MOST
    except (TypeError, ValueError):
        return False


def _qty(value: Any, part: bool = False) -> float:
    if part:
        try:
            exact = float(value)
        except (TypeError, ValueError):
            return 1
        return clean_qty(min(float(MOST), exact)) if exact >= 0.001 else 1  # NaN is not >= 0.001
    try:
        n = int(round(float(value)))
    except (TypeError, ValueError):
        n = 1
    return max(1, min(50, n))


_MONEY = re.compile(r"(₹|rs\.?|inr|రూపాయ|రూ\.|रुपय|रु\.)\s*\d|\d\s*(₹|rs\b|రూపాయ|रुपय)", re.IGNORECASE)


def assist(text: str, menu: Sequence[Dict[str, Any]], *, te: bool = True,
           cart: Optional[Sequence[Dict[str, Any]]] = None,
           writer: Optional[Callable[[str], str]] = None, parts: bool = False) -> Optional[Dict[str, Any]]:
    """Same answer shape as ``pos_menu_voice.assist``; None when the model gave nothing usable."""
    said = str(text or "").strip()
    if writer is None or not said or not menu:
        return None
    cart = list(cart or [])
    cart_line = ", ".join(f"{c.get('product_id')} x {c.get('qty', 1)}" for c in cart) or "(empty)"
    prompt = PROMPT.format(menu=_menu_lines(menu, parts), amounts=PART_AMOUNTS if parts else WHOLE_AMOUNTS,
                           ask_key=' "ask_amount": [],' if parts else "", cart=cart_line, said=said[:400], intents=list(INTENTS))
    try:
        raw = writer(prompt)
    except Exception:  # noqa: BLE001 -- the word matcher answers instead
        logger.exception("desk menu AI failed")
        return None
    out = _json_object(raw)
    if not out:
        return None
    intent = str(out.get("intent") or "").strip().lower()
    if intent not in INTENTS:
        return None
    by_id = {str(m["id"]): m for m in menu}
    live = [m for m in menu if m.get("available", True)]

    def item(pid: Any) -> Optional[Dict[str, Any]]:
        return by_id.get(str(pid or ""))

    asked = [m for m in (item(p) for p in (out.get("items") or [])) if m]
    base: Dict[str, Any] = {"intent": intent, "reply": "", "add": [], "remove": [], "suggest": [], "confirm": False,
                            "clear": False, "name": None, "options": [], "by": "ai"}
    if intent == "order":
        add: List[Dict[str, Any]] = []
        finished: List[str] = []
        ask: List[str] = []
        unsure = [m for m in (item(p) for p in ((out.get("ask_amount") or []) if parts else [])) if m]
        over = False
        for raw_line in out.get("add") or []:
            if not isinstance(raw_line, dict):
                continue
            m = item(raw_line.get("id"))
            if m is None:
                continue
            if not m.get("available", True):
                finished.append(m["name"])
            elif m.get("ask_price"):
                ask.append(m["name"])
            else:
                over = over or (parts and _over(raw_line.get("qty")))
                add.append(_line(m, _qty(raw_line.get("qty"), parts and takes_parts(m))))
        if add:
            said_lines = ", ".join(f"{said_line(a, menu, te, parts)} ({rupees(money_for(a['price_paise'], a['qty']))})" for a in add)
            extra = (too_many(te) if over else "") + (" " + ask_amount(unsure, te) if unsure else "")
            if finished:
                extra += _t(te, f" {finished[0]} is finished for today.", f" {finished[0]} ఈ రోజు అయిపోయింది.")
            base.update(add=add, reply=_t(te, f"Added {said_lines}.{extra} Anything else? Say 'that's all' to order.",
                                          f"చేర్చాను: {said_lines}.{extra} ఇంకేమైనా? ఆర్డర్ చేయాలంటే 'అంతే' అనండి."))
            return base
        if unsure:
            base.update(intent="clarify", reply=ask_amount(unsure, te))
            return base
        if finished:
            base.update(intent="unavailable", reply=_t(te, f"Sorry, {finished[0]} is finished for today.",
                                                       f"క్షమించండి, {finished[0]} ఈ రోజు అయిపోయింది."))
            return base
        if ask:
            base.update(intent="price", reply=_t(te, f"{ask[0]} has no fixed price. Please ask the shop.",
                                                 f"{ask[0]} ధర షాప్‌ని అడగండి."))
            return base
        intent = "not_on_menu"
    if intent == "remove":
        gone = [m for m in (item(p) for p in (out.get("remove") or [])) if m]
        if gone:
            base.update(remove=[m["id"] for m in gone], reply=_t(te, "Removed " + ", ".join(m["name"] for m in gone) + ".",
                                                                 ", ".join(m["name"] for m in gone) + " తీసేశాను."))
            return base
        intent = "not_on_menu"
    if intent in ("price", "available") and asked:
        parts = []
        for m in asked[:5]:
            if not m.get("available", True):
                parts.append(_t(te, f"{m['name']} is finished for today", f"{m['name']} ఈ రోజు అయిపోయింది"))
            else:
                parts.append(_t(te, f"{m['name']} {_price_of(m, False)}", f"{m['name']} {_price_of(m, True)}"))
        lead = _t(te, "Here: ", "మా షాప్‌లో: ")
        tail = _t(te, " Shall I add it?", " చేర్చమంటారా?")
        base.update(intent="price", options=[_line(m, 1) for m in asked if m.get("available", True) and not m.get("ask_price")],
                    reply=lead + "; ".join(parts) + "." + tail)
        return base
    if intent == "confirm":
        if not cart:
            base.update(intent="confirm_empty", reply=_t(te, "Your list is empty. Tell me what you would like first.",
                                                         "మీ లిస్ట్ ఖాళీగా ఉంది. ముందు ఏం కావాలో చెప్పండి."))
            return base
        total = sum(money_for(c.get("price_paise"), c.get("qty", 1)) for c in cart)
        base.update(confirm=True, reply=_t(te, f"Placing your order, total {rupees(total)}.",
                                           f"మీ ఆర్డర్ పెడుతున్నాను, మొత్తం {rupees(total)}."))
        return base
    if intent == "clear":
        base.update(clear=True, reply=_t(te, "Cleared. Tell me again what you want.", "తీసేశాను. మళ్ళీ ఏం కావాలో చెప్పండి."))
        return base
    if intent == "special":
        specials = [m for m in live if m.get("today_only")]
        if specials:
            base.update(options=[_line(m, 1) for m in specials],
                        reply=_t(te, "Today's special: " + _describe(specials, False), "ఈ రోజు స్పెషల్: " + _describe(specials, True)))
            return base
        intent = "menu"
    if intent in ("menu", "greeting", "price", "available"):
        if not live:
            base.update(intent="menu", reply=_t(te, "Nothing is available right now.", "ఇప్పుడు ఏదీ అందుబాటులో లేదు."))
            return base
        lead = _t(te, "Welcome! ", "స్వాగతం! ") if intent == "greeting" else ""
        base.update(intent="menu", options=[_line(m, 1) for m in live[:12]],
                    reply=lead + _t(te, "We have: " + _describe(live, False) + ". What would you like?",
                                    "మా దగ్గర ఇవి ఉన్నాయి: " + _describe(live, True) + ". ఏం కావాలి?"))
        return base
    if intent == "other":
        reply = str(out.get("reply") or "").strip()[:300]
        if reply and not _MONEY.search(reply):
            base["reply"] = reply
            return base
        intent = "not_on_menu"
    # not_on_menu (or nothing usable): say so and read what the shop HAS, never a price from outside
    missing = str(out.get("missing") or "").strip()[:40]
    head = _t(te, f"{missing} is not on our menu." if missing else "That is not on our menu.",
              f"{missing} మా మెనూలో లేదు." if missing else "అది మా మెనూలో లేదు.")
    if live:
        base.update(intent="not_on_menu", options=[_line(m, 1) for m in live[:12]],
                    reply=head + _t(te, " We have: " + _describe(live, False) + ".", " మా దగ్గర: " + _describe(live, True) + "."))
    else:
        base.update(intent="not_on_menu", reply=head)
    return base


__all__ = ["assist", "PROMPT", "INTENTS"]
