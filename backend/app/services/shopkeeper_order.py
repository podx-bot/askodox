"""After the yes on the demo shop's bill (owner 2026-12-25: "your bill is ready, I will tell you when it is sent, and where it
is now"): the order's journey. Where it stands is worked out HERE from the clock; the seller only tells it in his own words.
A demo: nothing is sent, and the whole way passes in about two minutes."""
from __future__ import annotations

import math
import random
import re
from datetime import datetime
from typing import Any, Optional

KEEP = 3  # orders of one talk that are still spoken of

# way -> (seconds after the yes, key, what is true now, the words on the bill). A new way of getting a thing = one row here.
WAYS: dict[str, list[tuple[int, str, str, dict[str, str]]]] = {
    "home": [
        (0, "packing", "it is being made ready and packed in the shop", {"te": "సిద్ధం చేసి ప్యాక్ చేస్తున్నాం", "hi": "तैयार करके पैक कर रहे हैं", "en": "Being packed"}),
        (30, "left", "it has left the shop with the delivery person", {"te": "షాప్ నుంచి బయలుదేరింది", "hi": "दुकान से निकल गया", "en": "Left the shop"}),
        (60, "half", "it is on the way", {"te": "దారిలో ఉంది", "hi": "रास्ते में है", "en": "On the way"}),
        (90, "near", "it is close to their place, somebody should be there to take it", {"te": "మీ దగ్గరికి వచ్చేస్తోంది", "hi": "आपके पास पहुँच रहा है", "en": "Close to you"}),
        (120, "done", "it was handed over at their place", {"te": "మీకు చేరింది", "hi": "आपको मिल गया", "en": "Delivered"})],
    "parcel": [
        (0, "packing", "it is being packed in the shop", {"te": "ప్యాక్ చేస్తున్నాం", "hi": "पैक कर रहे हैं", "en": "Being packed"}),
        (30, "left", "it was given to the courier", {"te": "కొరియర్‌కి ఇచ్చాం", "hi": "कूरियर को दे दिया", "en": "Given to the courier"}),
        (60, "half", "it is travelling between the towns", {"te": "ఊళ్ళ మధ్య దారిలో ఉంది", "hi": "शहरों के बीच रास्ते में है", "en": "On the way between towns"}),
        (90, "near", "it has reached their town and goes out for delivery today", {"te": "మీ ఊరికి చేరింది, ఈ రోజే ఇస్తారు", "hi": "आपके शहर पहुँच गया, आज मिलेगा", "en": "In your town, arriving today"}),
        (120, "done", "it was handed over at their place", {"te": "మీకు చేరింది", "hi": "आपको मिल गया", "en": "Delivered"})],
    "visit": [
        (0, "packing", "the work is noted and the person who will come is getting ready", {"te": "వచ్చే మనిషి సిద్ధమవుతున్నారు", "hi": "हमारे आदमी तैयार हो रहे हैं", "en": "Our person is getting ready"}),
        (30, "left", "our person has started for their place", {"te": "మా మనిషి బయలుదేరారు", "hi": "हमारे आदमी निकल गए", "en": "Our person has started"}),
        (60, "near", "our person is close to their place", {"te": "మీ దగ్గరికి వచ్చేస్తున్నారు", "hi": "आपके पास पहुँच रहे हैं", "en": "Close to you"}),
        (90, "there", "our person has arrived and the work has begun", {"te": "వచ్చారు, పని మొదలైంది", "hi": "पहुँच गए, काम शुरू हुआ", "en": "Arrived, work begun"}),
        (120, "done", "the work is finished", {"te": "పని పూర్తయింది", "hi": "काम पूरा हुआ", "en": "Work finished"})],
    "pickup": [
        (0, "packing", "it is being made ready", {"te": "సిద్ధం చేస్తున్నాం", "hi": "तैयार कर रहे हैं", "en": "Being made ready"}),
        (35, "ready", "it is ready and kept aside in their name, they may come for it", {"te": "సిద్ధంగా ఉంది, మీ పేరు మీద ఉంచాం", "hi": "तैयार है, आपके नाम से रखा है", "en": "Ready, kept in your name"}),
        (75, "done", "they have taken it from the shop", {"te": "మీరు తీసుకున్నారు", "hi": "आपने ले लिया", "en": "Collected by you"})],
    "booked": [
        (0, "packing", "it is booked", {"te": "బుక్ అయింది", "hi": "बुक हो गया", "en": "Booked"}),
        (35, "ready", "their turn is near: remind them to come", {"te": "వంతు దగ్గర పడింది", "hi": "बारी पास आ गई", "en": "Your turn is near"}),
        (75, "done", "what they booked is over", {"te": "పూర్తయింది", "hi": "पूरा हुआ", "en": "Over"})],
}
_MOVING = ("left", "half", "near")


def way_of(bill: dict[str, Any], given: dict[str, Any], delivery_fee: int) -> str:
    if given.get("visit"):
        return "visit"
    if isinstance(given.get("turn"), dict):
        return "booked"  # they come and are seen: nothing is made ready or taken away (owner's phone 2026-12-25: "you have taken it" on an OP slip)
    if bill["delivery"]:
        return "parcel" if given.get("by_courier") else "home"
    return "booked" if delivery_fee < 0 else "pickup"


def new(bill: dict[str, Any], number: int, now: datetime) -> dict[str, Any]:
    items = ", ".join(" ".join(str(p) for p in (line["qty"], line["name"], line["option"]) if p) for line in bill["lines"])
    where = " - ".join(p for p in (bill.get("address"), bill.get("pin")) if p) if bill.get("needs_place") else ""
    return {"id": f"o{number}", "shop": bill["shop"], "way": bill.get("way") or "pickup", "items": items[:300], "for": "; ".join([
                *([f"{bill['person_called']}: {bill['buyer']['name']}"] if bill.get("person_called") and (bill.get("buyer") or {}).get("name") else []),
                *([f"{bill['turn']['called']} {bill['turn']['number']}, estimated {bill['turn']['at']}"] if bill.get("turn") else []),
                *(f"{d['label']}: {d['value']}" for d in bill.get("details") or [] if d.get("value"))])[:400], "where": where,
            "note": bill.get("note") or "", "at": now.isoformat(), "km": random.randint(15, 55) / 10, "told": 0, "state": "going", "rating": None}


def _age(order: dict[str, Any], now: datetime) -> float:
    return max(0.0, (now - datetime.fromisoformat(order["at"])).total_seconds())


def step_at(order: dict[str, Any], now: datetime) -> int:
    age = _age(order, now)
    return max(i for i, row in enumerate(WAYS[order["way"]]) if age >= row[0])


def position(order: dict[str, Any], now: datetime) -> tuple[float, int]:
    """(km still to go, minutes still to go) while somebody is on the way; (0, 0) when it is no question of km."""
    rows = WAYS[order["way"]]
    if order["way"] not in ("home", "visit") or order["state"] != "going" or rows[step_at(order, now)][1] not in _MOVING:
        return 0, 0
    start = next(r[0] for r in rows if r[1] == "left")
    end = next(r[0] for r in rows if r[1] in ("there", "done"))
    km = max(0.2, round(order["km"] * (1 - (_age(order, now) - start) / (end - start)), 1))
    return km, max(1, math.ceil(km * 3))


def _where(order: dict[str, Any], now: datetime, language: str) -> str:
    km, minutes = position(order, now)
    if not km:
        return ""
    return {"te": f"మీ నుంచి {km} కి.మీ దూరంలో, సుమారు {minutes} నిమిషాల్లో", "hi": f"आपसे {km} कि.मी. दूर, लगभग {minutes} मिनट में"}.get(
        language, f"{km} km from you, about {minutes} minutes")


def fact(order: dict[str, Any], now: datetime) -> str:
    km, minutes = position(order, now)
    return WAYS[order["way"]][step_at(order, now)][2] + (f"; {km} km from them, about {minutes} minutes" if km else "")


def words(orders: list[dict[str, Any]], now: datetime) -> str:
    """What the seller knows about what was already ordered."""
    if not orders:
        return ""
    lines = ["\nORDERS of this customer (a practice: the whole way passes in about two minutes). Where an order is, the km and the minutes come ONLY from "
             "here; never invent a name, a phone number, a place or a time for the person who brings it. You tell them yourself at each new step."]
    for o in orders:
        if o["state"] == "cancelled":
            now_words = "cancelled at their wish"
        else:
            now_words = fact(o, now) + (" (NEWS: they do not know this yet, say it in this answer too)" if o["state"] == "going" and step_at(o, now) > o["told"] else "")
        lines.append(f"{o['id']} ({o['shop']}): {o['items']}" + (f" ({o['for']})" if o.get("for") else "") + (f", to {o['where']}" if o["where"] else "") + (f", {o['note']}" if o["note"] else "")
                     + f" | NOW: {now_words}" + ("" if o["state"] != "going" else " | it can still be cancelled or sent elsewhere" if can_change(o, now)
                                                 else " | the address can NOT be changed and it can NOT be cancelled any more") + (f" | they gave {o['rating']['stars']} stars" if o.get("rating") else ""))
    lines.append("\"Where is it?\", \"when will it come?\": answer from NOW at once. They want to cancel or give another address: call `change_order`. "
                 "Something is wrong with it after it came: say sorry first, ask what, and put it right as the shop's rules allow.")
    return "\n".join(lines)


def placed_note(order: dict[str, Any], kept: str = "") -> str:
    """``kept`` = what the paper is called that now stays in their own ASKODOX ("" = nobody needs that paper)."""
    later = {"home": "tell them yourself as soon as it leaves the shop, and where it is on the way",
             "parcel": "tell them yourself when it goes to the courier, and which town it has reached",
             "visit": "tell them yourself when your person starts, and how far they are",
             "pickup": "tell them yourself the moment it is ready to be taken", "booked": "remind them yourself when the time comes near"}[order["way"]]
    return (f"(They said yes: the bill is final and the order {order['id']} is taken. Now: {WAYS[order['way']][0][2]}. Thank them, say that their bill is "
            f"ready and what you are doing with it now, and that you will {later}."
            + (f" The {kept} is kept for them in their own ASKODOX, in నా బిల్లులు: when it is asked for they only show the phone. Say this in a few words, "
               "and never speak of printing it." if kept else "") + " This is a practice, so say in a few words that here it all passes in "
            "about two minutes. No rupees, no question.)")


def step_note(order: dict[str, Any], now: datetime) -> str:
    end = " Say it gladly, a good wish that fits what they bought it for, and ask how they found it." if step_at(order, now) == len(WAYS[order["way"]]) - 1 \
        else " No question."
    return (f"(They said nothing; you speak by yourself because there is news of their order {order['id']} from {order['shop']}. NOW: {fact(order, now)}. Tell them this "
            f"in one or two short sentences, in new words, as a shopkeeper who rings his customer.{end} No rupees.)")


def due(orders: list[dict[str, Any]], now: datetime) -> Optional[dict[str, Any]]:
    """The order with a step nobody told them yet."""
    return next((o for o in orders if o["state"] == "going" and step_at(o, now) > o["told"]), None)


def told(order: dict[str, Any], now: datetime, end_too: bool = True) -> dict[str, Any]:
    """The step they know of now. The last step is told by itself (``end_too`` False leaves it for that)."""
    if order["state"] != "going":
        return order
    last, at = len(WAYS[order["way"]]) - 1, step_at(order, now)
    if at == last and not end_too:
        at = max(order["told"], last - 1)
    return {**order, "told": max(order["told"], at), "state": "done" if at == last else "going"}


def can_change(order: dict[str, Any], now: datetime) -> bool:
    return order["state"] == "going" and (step_at(order, now) == 0 or (order["way"] in ("pickup", "booked") and step_at(order, now) < len(WAYS[order["way"]]) - 1))


def change(order: dict[str, Any], given: dict[str, Any], address: str, pin: str, now: datetime) -> dict[str, Any]:
    """Cancel, or another place, while it is still in the shop. Raises ValueError with what to tell them."""
    if order["state"] != "going":
        raise ValueError("That order is already " + ("cancelled." if order["state"] == "cancelled" else "over: a return or exchange goes by the shop's rules."))
    if not can_change(order, now):
        raise ValueError("It cannot be changed any more: " + fact(order, now) + ". Say so kindly; they may refuse it at the door, and the shop's rules hold.")
    if given.get("cancel"):
        return {**order, "state": "cancelled"}
    if not (address or pin):
        raise ValueError("Say what to change: cancel, or the new address.")
    return {**order, "where": " - ".join(p for p in (address, pin) if p)}


def public(orders: list[dict[str, Any]], now: datetime, language: str) -> list[dict[str, Any]]:
    """For the bill on the screen: the steps, where it is, and in how many seconds there is news (0 = none)."""
    out = []
    for o in orders:
        rows, at = WAYS[o["way"]], step_at(o, now)
        going = o["state"] == "going"
        news = 0
        if going:
            news = 1 if at > o["told"] else math.ceil(rows[at + 1][0] - _age(o, now)) + 1 if at + 1 < len(rows) else 1
        reached = o["told"] if going else at
        out.append({"id": o["id"], "state": o["state"], "rating": o.get("rating"), "way": o["way"], "news_in": news, "place": o["where"],
                    "where": _where(o, now, language) if going and at == o["told"] else "",
                    "steps": [] if o["state"] == "cancelled" else
                    [{"text": r[3].get(language, r[3]["en"]), "done": i <= reached} for i, r in enumerate(rows)]})
    return out


_KM = re.compile(r"(\d+(?:\.\d+)?)\s*(?:కి\.?\s*మీ|కిలోమీటర|కిమీ|कि\.?\s*मी|किलोमीटर|km\b)", re.IGNORECASE)
_MINUTES = re.compile(r"(\d+)\s*(?:నిమిష|मिनट|minutes?\b|mins?\b)", re.IGNORECASE)


def made_up_way(reply: str, orders: list[dict[str, Any]], now: datetime, shelf: str = "") -> str:
    """Km or minutes that nobody gave ("5 minutes away" while it is still being packed). The shop's own rules may hold some."""
    going = [position(o, now) for o in orders if o["state"] == "going"]
    if not going:
        return ""
    km = {k for spot in going for k in (spot[0], float(round(spot[0])))} | {float(n) for n in _KM.findall(shelf)}
    minutes = {float(spot[1]) for spot in going} | {float(n) for n in _MINUTES.findall(shelf)} | {2.0}
    bad = [n for n in _KM.findall(reply) if float(n) not in km - {0.0}] + [n for n in _MINUTES.findall(reply) if float(n) not in minutes - {0.0}]
    return (f"do not say {bad[0]}: the km and the minutes of an order come only from ORDERS. Say what stands under NOW, without a number if there is none."
            if bad else "")


def plain_line(order: dict[str, Any], now: datetime, language: str, first: bool = False) -> str:
    """Only when the model gave nothing."""
    if first:
        later = {"te": {"pickup": "సిద్ధం కాగానే నేనే చెప్తాను.", "booked": "సమయం దగ్గర పడగానే నేనే గుర్తు చేస్తాను."}.get(
                     order["way"], "బయలుదేరగానే నేనే చెప్తాను, ఎక్కడి దాకా వచ్చిందో కూడా చెప్తుంటాను."),
                 "hi": "आगे की ख़बर मैं ख़ुद बताती रहूँगी।"}
        return {"te": f"థాంక్యూ అండీ! మీ బిల్లు రెడీ. {later['te']} ఇది డెమో, నిజమైన ఆర్డర్ వెళ్ళలేదు.",
                "hi": f"धन्यवाद जी! आपका बिल तैयार है। {later['hi']} यह डेमो है, असली ऑर्डर नहीं गया।"}.get(
            language, "Thank you! Your bill is ready. I will tell you myself at each step. This is a demo, no real order was sent.")
    row = WAYS[order["way"]][step_at(order, now)]
    return ". ".join(t for t in (row[3].get(language, row[3]["en"]), _where(order, now, language)) if t) + "."
