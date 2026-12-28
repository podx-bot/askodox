"""The part of the shop talk that reaches people (owner 2026-12-27: "change the old cards to the AI brain"): an offer to the people near
the shop, the shop's own web link, and its customer list. Nothing here writes before the person's own yes (``shop_talk.turn``).

``Reach`` = what the route gives: ``offers`` (NoticeOffers), ``links`` (ShopLinks), ``send(draft, txn)`` (stores, charges and sends one
offer), ``credits()`` (what is left in paise, None = nothing is charged), ``waiting(shop)`` (people who bought and are not in the list)."""
from __future__ import annotations

import re
from typing import Any
from urllib.parse import quote

from app.services.notice_broadcast import NoticeError
from app.services.pos_store import PosError
from app.services.shop_links import PUBLIC_BASE

KINDS = ("offer", "link", "customer_new")

SYSTEM = """
- TELLING PEOPLE ("send an offer", "tell everybody chicken is 200 today") = offer with the shop's id and their own words in `words`; they did not say what =
  leave `words` out: ASKODOX makes one from the shop's items. The words, how many people and the cost are shown for their yes. Never promise how many will buy.
  "How did my offer do?" = the LAST OFFER line.
- SHOP LINK (the shop's own web page, free) = `share_link` at once when they ask to see, give or send it. None made yet, or it is off = link with `on` true. Another
  name for it = link with `slug` in English letters. "Close my page" = link with `on` false. A line shown on top of that page = link with `words`.
- CUSTOMERS: "who are my customers", "Ramesh's number" = `customers`. "Add this customer" = customer_new with the name and the 10-digit number.
  People who bought and are not in the list yet are named by `customers`: adding one of them = customer_new with `number_ends`, no phone needed."""

CHANGE_FIELDS = {
    "words": {"type": "string", "description": "offer: what they want to tell, in their own words; link: the line on top of the shop's page"},
    "on": {"type": "boolean", "description": "link: the page is open to everybody"},
    "slug": {"type": "string", "description": "link: another name for it, English letters, numbers and hyphens"},
    "number_ends": {"type": "string", "description": "customer_new: the last 4 digits of a person named by `customers` as not in the list"},
}

TOOLS: list[dict[str, Any]] = [
    {"name": "share_link", "description": "The shop's own web link, ready to send on WhatsApp.",
     "input_schema": {"type": "object", "properties": {"id": {"type": "string", "description": "the id of the shop, left out = the shop in view"}}}},
    {"name": "customers", "description": "The shop's customer list, and the people who bought but are not in it.",
     "input_schema": {"type": "object", "properties": {"id": {"type": "string", "description": "the id of the shop, left out = the shop in view"},
                                                       "name": {"type": "string", "description": "only this person"}}}},
]


class NoLink(Exception):
    """This shop has no open link yet."""

    def __init__(self, shop: str) -> None:
        super().__init__(shop)
        self.shop = shop


def _error() -> type[Exception]:
    from app.services.shop_talk import ToolError

    return ToolError


def look(desk: Any, shop: dict[str, Any]) -> str:
    """The lines of one shop for the model."""
    if desk.reach is None or shop.get("role") not in (None, "owner"):
        return ""
    try:
        row = desk.reach.links.get(shop["id"], desk.user)["link"]
        out = "SHOP LINK: " + (f"{PUBLIC_BASE}{row['slug']}" + ("" if row["enabled"] else " (switched off)") if row else "none made yet")
        last = next((n for n in desk.reach.offers.cast.mine(desk.user, 10) if n["business_id"] == shop["id"]), None)
        if last:
            got = desk.reach.offers.result(last["id"], desk.user)
            out += f"\nLAST OFFER ({desk._ago(last['created_at'])}): {last['title']}; reached {got['reached']} people, {got['opened']} opened it, {got['orders']} of them ordered"
        return out
    except (PosError, NoticeError):
        return ""


def _shop(desk: Any, ref: Any) -> dict[str, Any]:
    shop = desk.shop_ids.get(str(ref or "")) or next((s for s in desk.shops if s["id"] == desk.in_view), desk.shops[0] if len(desk.shops) == 1 else None)
    if shop is None:
        raise _error()("Which shop? Give the id beside its name.")
    return shop


def share_link(desk: Any, ref: Any, language: str) -> str:
    shop = _shop(desk, ref)
    try:
        row = desk.reach.links.get(shop["id"], desk.user)["link"]
    except PosError as error:
        raise _error()(error.message) from None
    if not row or not row["enabled"]:
        raise NoLink(next((k for k, s in desk.shop_ids.items() if s["id"] == shop["id"]), ""))
    url = PUBLIC_BASE + row["slug"]
    at = {"te": 0, "hi": 1}.get(language, 2)
    text = (f"{shop['name']} లో ఏమున్నాయో చూసి ఆర్డర్ చెయ్యండి: {url}", f"{shop['name']} में क्या है देखिए और ऑर्डर कीजिए: {url}",
            f"See what {shop['name']} has and order: {url}")[at]
    said = ("మీ షాప్ లింక్ ఇది. ఎవరు నొక్కినా మీ సరుకు, ధరలు కనిపిస్తాయి, అక్కడి నుంచే ఆర్డర్ చేయొచ్చు.",
            "यह आपकी दुकान का लिंक है। जो भी दबाए उसे सामान और दाम दिखेंगे, वहीं से ऑर्डर कर सकता है।",
            "This is your shop's link. Whoever opens it sees your items and prices and can order there.")[at]
    return f"{said}\n[{url.split('//')[1]}]({url})\n[{('WhatsApp లో పంపండి', 'WhatsApp पर भेजें', 'Send on WhatsApp')[at]}](https://wa.me/?text={quote(text)})"


def customers(desk: Any, given: dict[str, Any]) -> str:
    shop = _shop(desk, given.get("id"))
    rows = desk.store.customers(shop["id"], desk.user, str(given.get("name") or ""))
    from app.services.shop_talk import rupees

    def number(row: dict[str, Any]) -> str:
        phone = re.sub(r"\D", "", str(row.get("phone") or ""))
        return (f"phone {phone}" if given.get("name") and len(rows) <= 3 else f"phone ending {phone[-4:]}") if phone else "no phone"

    out = [f"{len(rows)} in the list" + (f" with the name {given['name']}" if given.get("name") else "")]
    out += [f"- {r['name']}, {number(r)}" + (f", due {rupees(r['balance_paise'])}" if r["balance_paise"] > 0 else "") for r in rows[:40]]
    if not given.get("name"):
        new = [p for p in desk.reach.waiting(shop["id"]) if p["name"]][:8]
        out += ["Bought but NOT in the list yet:"] + [f"- {p['name']}, phone ending {p['phone'][-4:]}, {p['times']} times" for p in new] if new else []
    return "\n".join(out)


def check(desk: Any, kind: str, change: dict[str, Any], language: str) -> dict[str, Any]:
    stop = _error()
    if desk.reach is None:
        raise stop("Unknown kind.")
    shop = _shop(desk, change.get("id"))
    base = {"kind": kind, "business": shop["id"], "shop": shop["name"] if len(desk.shops) > 1 else "", "name": shop["name"]}
    if kind == "customer_new":
        return {**base, **_customer(desk, shop, change, stop)}
    try:
        return {**base, **(_offer(desk, shop, change, language, stop) if kind == "offer" else _link(desk, shop, change, stop))}
    except (NoticeError, PosError) as error:
        raise stop(error.message) from None


def _offer(desk: Any, shop: dict[str, Any], change: dict[str, Any], language: str, stop: type[Exception]) -> dict[str, Any]:
    d = desk.reach.offers.draft(desk.user, shop["id"], say=str(change.get("words") or ""), lang=language, picture=False)
    if d.get("want"):
        raise stop("It is not clear what to tell people. Ask what the offer is: which item, what price.")
    if d.get("empty"):
        raise stop("The shop has no items with a price to tell about. Ask what they want to tell, or to add an item first.")
    if d["quiet_now"]:
        raise stop("Offers go out only between 8 in the morning and 9 at night, so that nobody is woken up. Tell them to say it again in the morning.")
    if d["sent_today"] >= d["per_day"]:
        raise stop("Today's offers are already used up. Tomorrow again.")
    if d["people"] <= 0:
        raise stop("Nobody can be reached yet: nobody follows the shop" + (" and the shop has no place on the map" if d.get("no_pin") else " and nobody near uses ASKODOX")
                   + ". Say so kindly; sending the shop link to customers is what brings people (`share_link`).")
    left = desk.reach.credits()
    cost = d["cost_paise"] if left is not None else 0
    if left is not None and cost > left:
        raise stop(f"It would go to {d['people']} people and cost {-(-cost // 10)} credits, but only {left // 10} credits are left. A recharge is needed first.")
    return {"title": d["title"], "body": d["body"], "ref": d["ref"], "auto": d["auto"], "lang": d["lang"], "audience": d["audience"], "km": d["radius_km"],
            "people": d["people"], "paise": cost}


def _link(desk: Any, shop: dict[str, Any], change: dict[str, Any], stop: type[Exception]) -> dict[str, Any]:
    now = desk.reach.links.get(shop["id"], desk.user)
    if not now["can_change"]:
        raise stop("Only the owner of the shop can change its link.")
    row = now["link"]
    slug = row["slug"] if row else now["suggested_slug"]
    if change.get("slug"):
        found = desk.reach.links.check_slug(shop["id"], desk.user, str(change["slug"]))
        if not found["ok"]:
            raise stop("Another shop has that name. Ask for another one." if found["problem"] == "taken" else "The name must be 3 to 30 English letters, numbers or hyphens.")
        slug = found["slug"]
    on = change.get("on") if isinstance(change.get("on"), bool) else True
    line = " ".join(str(change.get("words") or "").split())[:80]
    if row and row["enabled"] == on and row["slug"] == slug and not line:
        raise stop("It is like that already. To give or send it use `share_link`.")
    return {"slug": slug, "on": on, "line": line, "old": row["slug"] if row and row["slug"] != slug else ""}


def _customer(desk: Any, shop: dict[str, Any], change: dict[str, Any], stop: type[Exception]) -> dict[str, Any]:
    if not desk._may(shop, "customers"):
        raise stop("This person's role may not add customers.")
    phone, name = re.sub(r"\D", "", str(change.get("phone") or ""))[-10:], " ".join(str(change.get("name") or "").split())[:80]
    ends = re.sub(r"\D", "", str(change.get("number_ends") or ""))[-4:]
    if ends and not phone:
        fits = [p for p in desk.reach.waiting(shop["id"]) if p["phone"].endswith(ends) and (not name or not p["name"] or len(ends) == 4)]
        if len(fits) != 1:
            raise stop("That number is not among the people who bought. Ask for the whole number.")
        phone, name = fits[0]["phone"], name or fits[0]["name"]
    if not name:
        raise stop("Ask the customer's name.")
    if not re.fullmatch(r"[6-9]\d{9}", phone):
        raise stop("Ask the customer's 10-digit phone number.")
    if any(re.sub(r"\D", "", str(c.get("phone") or ""))[-10:] == phone for c in desk.store.customers(shop["id"], desk.user, phone)):
        raise stop("That number is in the customer list already.")
    return {"name": name, "phone": phone}


def write(desk: Any, c: dict[str, Any], txn: str) -> None:
    if c["kind"] == "customer_new":
        if not desk.store.customers(c["business"], desk.user, c["phone"]):  # the same yes twice adds nobody
            desk.store.add_customer(c["business"], desk.user, {"name": c["name"], "phone": c["phone"]})
        return
    if c["kind"] == "link":
        desk.reach.links.save(c["business"], desk.user, {"slug": c["slug"], "enabled": c["on"], **({"offer": c["line"]} if c["line"] else {})})
        return
    try:
        desk.reach.send(c, txn)
    except NoticeError as error:
        raise PosError(error.status, error.code, error.message) from None


def say(c: dict[str, Any], at: int) -> str:
    head = f"{c['shop']}: " if c["shop"] else ""
    if c["kind"] == "customer_new":
        return head + (f"కొత్త కస్టమర్ {c['name']}, {c['phone']}", f"नया ग्राहक {c['name']}, {c['phone']}", f"New customer {c['name']}, {c['phone']}")[at]
    if c["kind"] == "link":
        url = (PUBLIC_BASE + c["slug"]).split("//")[1]
        if not c["on"]:
            return head + (f"షాప్ లింక్ {url} మూసేస్తాం, ఎవరికీ తెరుచుకోదు", f"दुकान का लिंक {url} बंद, किसी को नहीं खुलेगा", f"The shop link {url} is closed to everybody")[at]
        line = (f", పైన “{c['line']}” కనిపిస్తుంది", f", ऊपर “{c['line']}” दिखेगा", f", with “{c['line']}” on top")[at] if c["line"] else ""
        old = (", పాత లింక్ కూడా పనిచేస్తుంది", ", पुराना लिंक भी चलेगा", ", the old link works too")[at] if c["old"] else ""
        return head + (f"మీ షాప్ లింక్ {url}{line}{old}", f"आपकी दुकान का लिंक {url}{line}{old}", f"Your shop link {url}{line}{old}")[at]
    who = (("మీ షాప్‌ని ఫాలో అయ్యే {n} మందికి", "दुकान को फ़ॉलो करने वाले {n} लोगों को", "to the {n} people who follow the shop") if c["audience"] == "followers" else
           ("షాప్ చుట్టూ {km} కి.మీ లో {n} మందికి", "दुकान के {km} किमी में {n} लोगों को", "to {n} people within {km} km"))[at].format(n=c["people"], km=f"{c['km']:g}")
    credits = -(-c["paise"] // 10)  # a part of a credit is said as a whole one
    cost = (f"ఖర్చు {credits} credits", f"ख़र्च {credits} credits", f"it takes {credits} credits")[at] if credits else ("ఫ్రీ", "फ़्री", "free")[at]
    return head + f"“{c['title']}. {c['body']}” {who}, {cost}"


ASK = {"offer": ("పంపనా?", "भेज दूँ?", "Shall I send it?"), "link": ("ఇలా పెట్టనా?", "ऐसे रख दूँ?", "Shall I set it so?"),
       "customer_new": ("చేర్చనా?", "जोड़ दूँ?", "Shall I add them?")}
DONE = {"offer": ("పంపాను. ", "भेज दिया। ", "Sent. "), "link": ("పెట్టాను. ", "रख दिया। ", "Done. "), "customer_new": ("చేర్చాను. ", "जोड़ दिया। ", "Added. ")}
