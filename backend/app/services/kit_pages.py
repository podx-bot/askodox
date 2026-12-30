"""What ASKODOX does for THIS kind of business, with the real steps (owner phone tests 2026-12-16).

"I have a chicken shop, what does ASKODOX do for me?" got the list every shop gets (bills, stock, dues) and not one
word about birds -> dressed kilos; "I have a beauty parlour, how do I write appointments?" got invented taps ("Menu >
Bookings > New booking", a reminder that does not exist). The brain knew the pages' names only.

So: the person's own words -> the Business Kit kinds they name (the same matcher as the shop auto-setup, every kind in
the kit, staff rows too) -> the pages that kind's ways of working open (``FLOW_PAGES`` / ``TOOL_PAGES``) with the taps
the page really has (checked against the app's own page help). Facts only: the AI still decides whether the person
RUNS such a business and what to answer. A new way of working or tool = one row here (a test fails without it).
"""
from __future__ import annotations

from typing import Any, Iterable

from app.services import business_kit

# way of working -> (page name en, te, what it does + the real taps)
FLOW_PAGES: dict[str, tuple[tuple[str, str, str], ...]] = {
    "1": (("Counter bill", "కౌంటర్ బిల్లు",
           "type the amount or tap items, then one tap on Cash / UPI / Due; speak the items to fill it"),),
    "2": (("Tables", "టేబుల్స్", "tap a free table, add items, To kitchen; the kitchen page shows the order; bill the table"),
          ("Table QR", "టేబుల్ QR", "customers scan and order from the table by themselves")),
    "3": (("Bookings", "బుకింగ్స్",
           "FIRST TIME: add what can be booked ('What can be booked' in the top three dots: a chair, a room, a doctor, a "
           "hall ...), by time (minutes each time) or by day, how many people, the price. THEN big button 'Add a booking' "
           "('బుకింగ్ చేయి'): 1 what and when, 2 name, phone, people, 3 Book. Two people never get the same time. When the "
           "customer comes tap the booking: arrived, done, no show, cancelled, or UPI QR for the money. It sends no "
           "reminder message by itself"),),
    "4": (("Job cards", "జాబ్ కార్డ్స్",
           "'New job': 1 what came in and ready by when, 2 the estimate and any advance, 3 done with a token number. Tap "
           "the job: working, ready (the customer gets a push or a WhatsApp text), delivered, UPI QR for the balance"),),
    "5": (("Monthly members", "నెలవారీ సభ్యులు",
           "'Add a member': the plan with its monthly price, who, the pay day. The page shows what is still to come this "
           "month; tap who paid"),
          ("Members & attendance", "సభ్యులు & హాజరు",
           "for members who pay for a term (gym, library, pool): 'New member' name, phone, term, fee; ASKODOX works out "
           "the end day; tap who came today; the reminder is a WhatsApp draft the owner sends")),
    "6": (("Enquiries", "ఎంక్వైరీలు", "each enquiry with its next follow-up day, quotation, won / lost; today's follow-ups on top"),),
    "7": (("Classes & attendance", "క్లాసులు & హాజరు",
           "open a class, 'Mark today', tap only the children who did not come; messages to parents are WhatsApp drafts"),),
    "8": (("Seats & tickets", "సీట్లు & టికెట్లు",
           "add the screen, bus or hall once (rows, seats), then a show or trip with time and price; customers book in the "
           "app, you sell at the counter"),),
    "9": (("OP & doctors", "OP & డాక్టర్లు",
           "add the doctors once; tokens and each doctor's queue, urgent cases first; 'Call in', write the prescription"),),
}
# optional tool of the kit (business_kit.OPTIONAL_TOOLS) -> its page
TOOL_PAGES: dict[str, tuple[str, str, str]] = {
    "yield": ("Yield & rates", "యీల్డ్ & రేట్లు",
              "for what is bought in one form and sold in another (live birds -> dressed chicken, goat -> mutton, fish, "
              "paddy, big lots): 'New lot came in' = weight bought, rate, transport, unloading; weigh what is left to sell; "
              "it shows how much came out of 100 kg, the REAL cost of each kilo and the profit a kilo at your selling rate; "
              "'Day end' compares the stock that should be there with the scale"),
    "selfshop": ("Self-shopping", "సెల్ఫ్ షాపింగ్", "customers scan today's code, scan items themselves, pay at the counter"),
    "rx": ("Prescription photos", "ప్రిస్క్రిప్షన్ ఫోటోలు", "people nearby send a prescription photo, the shop answers"),
    "agentstudy": ("Agents study", "ఏజెంట్ల చదువు", "what to ask, documents, loan steps, comparisons, in easy words"),
    "print": ("Print orders", "ప్రింట్ ఆర్డర్లు", "say your page rates once; customers send files by QR and pay your UPI"),
}
MAX_KINDS = 2


def kinds_named(texts: Iterable[Any]) -> list[dict[str, Any]]:
    """The Business Kit kinds the person's own words name, best first (latest message first)."""
    from app.services import shop_autosetup

    out: list[dict[str, Any]] = []
    for text in texts:
        ranked = shop_autosetup._score_subs(str(text or "")[:600])
        for score, key in ranked:
            kind = business_kit.sub(key)
            if kind and score >= 2.0 and score >= ranked[0][0] - 0.5 and kind["key"] not in {k["key"] for k in out}:
                out.append(kind)
            if len(out) >= MAX_KINDS:
                return out
        if out:
            return out
    return out


def pages_for(kind: dict[str, Any]) -> list[tuple[str, str, str]]:
    """This kind's OWN pages first (its tools, its special ways of working), the counter bill last."""
    flows = [str(f) for f in kind.get("flows") or ["1"]]
    rows = [TOOL_PAGES[t] for t in business_kit.optional_tools([kind]) if t in TOOL_PAGES]
    for flow in sorted(flows, key=lambda f: f == "1"):
        rows += FLOW_PAGES.get(flow, ())
    return rows


def _group(en: str) -> str:
    """The group of the chat box's button this page is under (the app's own list, one_setup.places)."""
    from app.services import one_setup

    for row in one_setup.places().values():
        if row["side"] == "shop" and row["name"][1].casefold() == en.casefold():
            return f" [{row['group'][1]} / {row['group'][0]}]"
    return ""


def prompt_block(text: Any, history: Any = None) -> str:
    """Facts for the brain when the person's words name a kind of business; "" otherwise."""
    earlier = [str(t.get("text") or t.get("content") or "") for t in reversed(list(history or []))
               if isinstance(t, dict) and str(t.get("role") or "") in ("user", "customer")][:3]
    try:
        kinds = kinds_named([text, *earlier])
    except Exception:  # noqa: BLE001 - a fact block never breaks an answer
        return ""
    if not kinds:
        return ""
    lines = []
    for kind in kinds:
        pages = "".join(f"  * {en} ({te}){_group(en)}: {what}.\n" for en, te, what in pages_for(kind))
        lines.append(f"- {kind.get('en', '')} ({kind.get('te', '')}):\n{pages}")
    return (
        "THIS KIND OF BUSINESS IN ASKODOX (only when the person RUNS or starts such a business and asks what ASKODOX does "
        "for it, or how to do its work; ignore it when they only want to buy or eat). Name what is SPECIAL to this kind "
        "first, in its own everyday words, then in one line what every shop gets (bills, baaki, payment voice, posters). "
        "How-to = exactly these taps, nothing added: no other menu path, button or automatic message. The way there: the "
        "button beside + in the chat box (Auto, ఆటో) > the group in [ ] > the page's name, on the My Business side; or they just say the page's name in the "
        "chat and it opens. No shop added yet = add the shop first (\u2630 > the shop on top):\n" + "".join(lines)
    )
