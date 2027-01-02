"""ONE SETUP (owner 2026-12-22, docs/designs/one-setup/): where things are in the app's new layout, for the brain.

Only phones that have the layout send ``one_setup``; older phones keep the old directions, so the facts in ``app_facts`` /
``kit_pages`` are not rewritten -- this block says how to read them. It also asks the chat to TELL people which feature
ASKODOX has, one at a time, only when it helps.
"""
from __future__ import annotations

import functools
import json
import pathlib
import re
from typing import Any, Optional

CAPABILITY = "one_setup"

LAYOUT = (
    "THIS PHONE HAS THE NEW ASKODOX LAYOUT. It wins over every other direction in these instructions:\n"
    "- The three lines (\u2630) at the top left hold ONLY: the Me (నేను) / My Business (నా బిజినెస్) switch, the shop to work on, "
    "old chats, a new chat, and Settings (సెట్టింగ్స్). No feature page is there, nothing can be pinned there, and there is "
    "no page of icons and no Money tab.\n"
    "- Every work page is under the button beside + in the Home chat box. It says Auto (ఆటో) until one is chosen: Shop "
    "(షాప్; on the Me side Me, నేను), Money (డబ్బు), Orders & delivery (ఆర్డర్ & డెలివరీ), Staff & jobs (స్టాఫ్ & జాబ్స్; on the Me side "
    "Work & jobs, పని & జాబ్స్), Camera (కెమెరా), Marketing (మార్కెటింగ్), Manager (మేనేజర్). Tap it, tap the group, tap the page.\n"
    "- Set-once things are in \u2630 > Settings: own details, shop details, printer, payment voice, notifications, language, "
    "light / dark, location, help modes, AI Credits, account and privacy, ideas, tell a problem, logout.\n"
    "- So wherever a fact here says Menu > X, Me side > X, My Business > X, Money > X, press and hold, or pin: work pages "
    "= the button beside +, set-once things = \u2630 > Settings. NEVER tell anyone to open the menu / \u2630 for a work page, and "
    "never name a page that is not in these instructions.\n"
)

# Owner 2026-12-30 (docs/designs/side-chips/): the side is chosen on the same button as the work; the three lines hold no side.
SIDE_ON_BUTTON = "side_on_button"
LAYOUT_AUTO = LAYOUT.replace("hold ONLY: the Me (నేను) / My Business (నా బిజినెస్) switch, the shop to work on, ", "hold ONLY: the shop to work on, ").replace(
    "Tap it, tap the group, tap the page.\n",
    "Tap it, tap the group, tap the page. The same list has Auto, Me (నేను) and My Business (నా బిజినెస్): on Auto the app moves to the "
    "side of the person's words by itself.\n- The gold tab at the right edge of the chat holds the next choices of this talk; it is no list of pages.\n")

# Owner 2027-01-02 (docs/designs/one-name-on-top/): one name on top, Me or one of their businesses. Nothing else chooses where they stand.
PLACE_ON_TOP = "place_on_top"
LAYOUT_TOP = LAYOUT.replace("hold ONLY: the Me (నేను) / My Business (నా బిజినెస్) switch, the shop to work on, ", "hold ONLY: Me (నేను) and each of their businesses (a tap goes there), ").replace(
    "- Set-once things are", "- The name at the top of the chat says where they stand: Me (నేను), or the name of one of their businesses. A tap on it shows all of them and New shop (కొత్త షాప్). The "
    "app also goes to the right one by itself from their words, so never tell them to change it before they ask something.\n- The gold tab at the right edge of the chat holds the next choices of this "
    "talk; it is no list of pages.\n- Set-once things are", 1)

TELL = (
    "TELL WHAT ASKODOX CAN DO: people know a feature only when someone tells them. When this person's own words show a "
    "job that one ASKODOX page does for them, answer first, then add ONE short sentence that ASKODOX can do it and offer "
    "to open it. Only one feature in a reply, only when it truly fits what they are doing now, never in a sad, urgent or "
    "safety talk, never one already offered in this chat, never again after they said no, and never like an advert.\n"
)
KEPT = "A reminder, a warranty, a buying list or a day to pay is never told this way: ASKODOX itself offers that under your answer.\n"


def on(capabilities: Any) -> bool:
    return CAPABILITY in (capabilities or ())


def prompt_block(capabilities: Any, tell: bool = True) -> str:
    """"" for phones with the old layout."""
    if not on(capabilities):
        return ""
    return (LAYOUT_TOP if PLACE_ON_TOP in capabilities else LAYOUT_AUTO if SIDE_ON_BUTTON in capabilities else LAYOUT) + (TELL + (KEPT if "prepared" in capabilities else "") if tell else "")


# ---------------------------------------------------------------------------------------------------- WHERE IS IT
# Owner 2026-12-30: "how do I see the reminder, where did you save it?" got "open the three lines" and a wrong page. The AI only
# says WHICH page they mean (``where``); the way to it is written here, from the app's own list of pages (tool/page_places.py).

# Owner 2026-12-31: "item page ki taruvu" (open the items page) got the taps to it. A phone with this opens every page by its id.
# ("open_pages", patch 37, is not enough: that app drops an address with a dot in it, so it keeps the older addresses.)
OPEN_PAGES = "open_by_id"
ASSET = pathlib.Path(__file__).resolve().parent.parent / "assets" / "page_places.json"
TO_PAY = "s.topay"
# What people call it, where the name alone was missed by the real model.
_ALSO = {"s.salary": "; staff's pay: jeetham, jeethalu, salary, tankhwah", "s.pharmacy": "; a medical shop", "s.brief": "; morning brief"}
_TWIN = {"s.topay": "b.duephoto", "s.qr": "b.qr", "s.reels": "b.reels", "s.meeting": "b.meeting", "s.mentor": "b.mentor", "s.returns": "b.returns",
         "s.bookings": "b.bookings", "s.followups": "b.followups", "s.notice": "b.notice"}

# Set-once things: (te, en, address, the row of Settings it is inside). ``one_settings_screen.dart`` has the same words.
SETTINGS: dict[str, tuple[str, str, str, str]] = {
    "set.me": ("నా వివరాలు", "My details", "/me/setup", ""),
    "set.shop": ("నా షాప్ సెటప్", "My shop setup", "/me/setup/shop", ""),
    "set.printer": ("ప్రింటర్", "Printer", "/my-shop/printer", "set.shop"),
    "set.voice": ("పేమెంట్ వాయిస్", "Payment voice", "/me/payments/phone", ""),
    "set.notifications": ("నోటిఫికేషన్లు", "Notifications", "/settings/notifications", ""),
    "set.language": ("భాష", "Language", "/me/setup", ""),
    "set.location": ("లొకేషన్", "Location", "/me/setup", ""),
    "set.credits": ("AI క్రెడిట్స్", "AI Credits", "/me/ai-credits", ""),
    "set.account": ("ఖాతా & ప్రైవసీ", "Account & privacy", "/me/account", ""),
    "set.help": ("సహాయం", "Help", "/me/setup/help", ""),
    "set.phone": ("ఫోన్ ఆరోగ్యం", "Phone health", "/phone-health", "set.help"),
    "set.learn": ("నేర్చుకోండి", "Learn ASKODOX", "/me/guide-help", "set.help"),
    "set.ideas": ("సలహాలు & సూచనలు", "Ideas & suggestions", "/me/ideas", "set.help"),
}

# The shop's pages have the shop in their address; these have one that finds the shop by itself.
_SHOP_TOOL = {"s.counter": "sale", "s.history": "bills", "s.orders": "orders", "s.send": "send", "s.dues": "dues", "s.day": "day", "s.gst": "gst",
              "s.purchases": "suppliers", "s.tables": "tables", "s.kitchen": "kitchen", "s.menu": "items", "s.attendance": "attendance", "s.salary": "salary",
              "s.people": "staff", "s.customers": "customers", "s.collect": "collect", "s.prices": "prices", "s.expiry": "expiry", "s.split": "split",
              "s.advance": "advance", "s.deskphone": "deskphone", "s.returns": "returns", "s.bargains": "bargains", "s.camera": "camera", "s.jobs": "jobs",
              "s.bookings": "bookings", "s.monthly": "monthly", "s.print": "print", "s.today": "today"}

# {plus} = the button beside +, {a} > {b} = what is tapped after it.
_WAY = {
    "te": ("చాట్ బాక్స్‌లో + పక్కన ఉన్న బటన్ (ఆటో) నొక్కండి, “{a}” నొక్కండి, అందులో “{b}” నొక్కండి.", "చాట్ బాక్స్‌లో + పక్కన ఉన్న బటన్ (ఆటో) నొక్కి, “{a}” నొక్కండి.",
           "పైన మూడు గీతలు (☰) నొక్కండి, సెట్టింగ్స్ నొక్కండి, “{b}” నొక్కండి.", "ముందు పైన మూడు గీతలు (☰) నొక్కి “{side}” ఎంచుకోండి. తర్వాత "),
    "hi": ("चैट बॉक्स में + के पास वाला बटन (ऑटो) दबाइए, “{a}” दबाइए, उसमें “{b}” दबाइए।", "चैट बॉक्स में + के पास वाला बटन (ऑटो) दबाकर “{a}” दबाइए।",
           "ऊपर तीन लाइनें (☰) दबाइए, सेटिंग दबाइए, फिर “{b}” दबाइए।", "पहले ऊपर तीन लाइनें (☰) दबाकर “{side}” चुनिए। फिर "),
    "en": ("In the chat box tap the button beside + (Auto), tap “{a}”, then tap “{b}”.", "In the chat box tap the button beside + (Auto), then tap “{a}”.",
           "Tap the three lines (☰) at the top, tap Settings, then tap “{b}”.", "First tap the three lines (☰) at the top and choose “{side}”. Then: "),
}

# The same button also holds the side (SIDE_ON_BUTTON): one go, {side} > {a} > {b}.
_ACROSS = {
    "te": ("చాట్ బాక్స్‌లో + పక్కన ఉన్న బటన్ (ఆటో) నొక్కండి, “{side}” నొక్కండి, “{a}” నొక్కండి, అందులో “{b}” నొక్కండి.",
           "చాట్ బాక్స్‌లో + పక్కన ఉన్న బటన్ (ఆటో) నొక్కండి, “{side}” నొక్కండి, “{a}” నొక్కండి."),
    "hi": ("चैट बॉक्स में + के पास वाला बटन (ऑटो) दबाइए, “{side}” दबाइए, “{a}” दबाइए, उसमें “{b}” दबाइए।",
           "चैट बॉक्स में + के पास वाला बटन (ऑटो) दबाइए, “{side}” दबाइए, “{a}” दबाइए।"),
    "en": ("In the chat box tap the button beside + (Auto), tap “{side}”, tap “{a}”, then tap “{b}”.",
           "In the chat box tap the button beside + (Auto), tap “{side}”, then tap “{a}”."),
}


# One name on top (PLACE_ON_TOP): first to a business of theirs / to Me, then as on that side.
_TO_PLACE = {
    "te": {"shop": "పైన “నేను” అని ఉన్న పేరు నొక్కి, మీ షాప్ పేరు నొక్కండి. తర్వాత ", "me": "పైన ఉన్న షాప్ పేరు నొక్కి, “నేను” నొక్కండి. తర్వాత "},
    "hi": {"shop": "ऊपर “मैं” वाला नाम दबाइए, फिर अपनी दुकान का नाम दबाइए। फिर ", "me": "ऊपर दुकान का नाम दबाइए, फिर “मैं” दबाइए। फिर "},
    "en": {"shop": "Tap the name at the top (Me), then tap your shop's name. Then: ", "me": "Tap the shop's name at the top, then tap “Me”. Then: "},
}


@functools.lru_cache(maxsize=1)
def places() -> dict[str, dict[str, Any]]:
    """{page id: {"side", "group": [te, en], "name": [te, en], "route"}} of every work page, as the app shows it."""
    out: dict[str, dict[str, Any]] = {}
    for side, groups in json.loads(ASSET.read_text(encoding="utf-8")).items():
        for g in groups:
            for section in g["sections"]:
                for page, row in section["pages"].items():
                    tool = _SHOP_TOOL.get(page)
                    address = f"/my-shop/{tool}" if tool else (row[2] if len(row) > 2 else "")
                    out[page] = {"side": side, "group": g["title"], "name": row[:2], "alone": page == "s.camera",
                                 "route": address}
    return out


def _side(capabilities: Any) -> str:
    return "shop" if "seller_mode" in tuple(capabilities or ()) else "me"


def _here(page: str, capabilities: Any) -> str:
    """The same page on the side they stand on, when both sides have it."""
    if page not in places():
        return page
    other = {**_TWIN, **{v: k for k, v in _TWIN.items()}}.get(page)
    return other if other in places() and places()[page]["side"] != _side(capabilities) else page


def page_name(page: str, language: str) -> str:
    te, en = SETTINGS[page][:2] if page in SETTINGS else places()[page]["name"]
    return _word([te, en], language)


def _word(pair: list[str], language: str) -> str:
    from app.services import app_words

    lang = str(language or "")[:2].lower()
    return pair[0] if lang == "te" else pair[1] if lang == "en" else app_words.checked(lang).get(pair[1], pair[1])


def place(raw: Any, capabilities: Any) -> str:
    """The model's ``where`` -> a page id of this layout, or ""."""
    page = str(raw or "").strip().lower()
    return _here(page, capabilities) if on(capabilities) and (page in SETTINGS or page in places()) else ""


def way(page: str, language: str, capabilities: Any) -> str:
    """What to tap, one after another; "" = an old layout, or a language whose words are not written here (the AI's own words stay)."""
    page, lang = place(page, capabilities), str(language or "")[:2].lower()
    if not page or lang not in _WAY:
        return ""
    inside, alone, setting, first = _WAY[lang]
    if page in SETTINGS:
        parent = SETTINGS[page][3]
        names = "” → “".join(page_name(p, lang) for p in (parent, page) if p)
        return setting.format(b=names)
    row = places()[page]
    out = (alone if row["alone"] else inside).format(a=_word(row["group"], lang), b=page_name(page, lang))
    if row["side"] == _side(capabilities):
        return out
    side = _word(["నా బిజినెస్", "My Business"] if row["side"] == "shop" else ["నేను", "Me"], lang)
    if PLACE_ON_TOP in tuple(capabilities or ()):
        return _TO_PLACE[lang][row["side"]] + out
    if SIDE_ON_BUTTON in tuple(capabilities or ()):
        return _ACROSS[lang][1 if row["alone"] else 0].format(side=side, a=_word(row["group"], lang), b=page_name(page, lang))
    return first.format(side=side) + out


def button(page: str, language: str, capabilities: Any) -> Optional[dict[str, str]]:
    """The page itself, one tap under the answer; ``stay`` = the app does not jump there by itself, the way was asked."""
    page = place(page, capabilities)
    route = "" if not page else SETTINGS[page][2] if page in SETTINGS else places()[page]["route"]
    if page.startswith("s.") and (not route or route.startswith("/my-shop/")) and OPEN_PAGES in tuple(capabilities or ()):
        route = f"/my-shop/{page}"  # the app finds the shop and opens exactly what that page's button opens
    return {"key": "where_" + page.replace(".", "_"), "route": route, "label": page_name(page, language), "stay": "yes"} if route else None


# Two ways of saying it ("this is a job" / "this is a page") pulled the AI to the Items list (real model 2027-01-01): now the fill page is
# one of the pages, and the choice is only which page.
FILL_PAGE = "s.fill"
_FILL_LINE = (f"Filling the shop: {FILL_PAGE} = Fill my shop (షాప్ అంతా నింపు): ASKODOX itself puts in every item, rate and detail. Words about FILLING (నింపు, fill, "
              "put them all yourself) = this page, never the Items list; s.menu only shows the list.\n")


def filled(data: dict[str, Any], capabilities: Any) -> dict[str, Any]:
    """The fill page is opened by its own button (chat action ``shop_ready``), not by the page list of the app."""
    if "shop_ready" not in (capabilities or ()) or FILL_PAGE not in (str(data.get(k) or "").strip().lower() for k in ("go_page", "where")):
        return data
    return {**data, "go_page": "", "where": "", "chat_card": "", "app_action": "shop_ready"}


@functools.lru_cache(maxsize=4)
def page_list(side: str = "shop") -> str:
    """Every page by side and group, for the AI; the side the person stands on comes first."""
    lines, titles = [], {"shop": "My Business side (నా బిజినెస్)", "me": "Me side (నేను)"}
    for one in (side, "me" if side == "shop" else "shop"):
        for g in json.loads(ASSET.read_text(encoding="utf-8"))[one]:
            lines.append(f"{titles[one]}, {g['title'][1]} ({g['title'][0]}): "
                         + "; ".join(f"{p} = {row[1]} ({row[0]}{_ALSO.get(p, '')})" for s in g["sections"] for p, row in s["pages"].items()))
    lines.append("\u2630 > Settings (సెట్టింగ్స్): " + "; ".join(f"{k} = {v[1]} ({v[0]})" for k, v in SETTINGS.items()))
    return "\n".join(lines) + "\n"


def where_block(capabilities: Any) -> str:
    """Routing prompt: which page they are looking for. The same every turn, so it is cached."""
    if not on(capabilities):
        return ""
    may_fill = "shop_ready" in (capabilities or ())
    fills = ("WHOLE SHOP FILLED: when they want ASKODOX to put in all the items / rates / details of their shop by itself (\"నా షాప్ అంతా నింపు\", \"fill my shop\", "
             "\"put every item and rate yourself\"), that is a page of its own: \"go_page\": \"s.fill\", action open_page, chat_card \"\" (never shop_talk, which takes only items and "
             "rates they name themselves), on the Me side too, also when they name the items page as the place to fill. Never ask which items they sell.\n" if may_fill else "")
    return fills + ("OPEN A PAGE: when their words tell ASKODOX to open a page of the app or to take them there (open, go to, take me to, తెరువు, ఓపెన్ చెయ్యి, పేజీకి వెళ్ళు, పేజీకి తీసుకెళ్ళు, खोलो, "
            "पेज पर ले चलो; in any letters and any spelling: \"teruvu\", \"taruvu\", \"terava\", \"open cheyi\", \"page ki vellu\"), return \"go_page\": \"<page id from the list below>\" with action open_page, no "
            "app_action, no \"where\", chat_card \"\", and one short line. ASKODOX opens it at once: never answer such words with taps or with how to get there. "
            "The nearest page by meaning (\"item page\" = Items list, \"bill page\" = Make a bill), first among the pages of the side they stand on (on the Me side \"my bills\" = b.bills, never the "
            "shop's bill history; the other side only when they name the shop or no page of this side fits). A job told without open or page (\"2 tea bill\", \"show my dues\", \"today's sales\") is not this.\n"
            "WHERE IS IT: only when their words ask for the PLACE or the taps (where, which page, how do I get to / see it, ఎక్కడ, ఎలా చూడాలి, ఎక్కడ నొక్కాలి, कहाँ). \"Show / open / tell me "
            "my dues\", \"my dues\", \"today's sales\" and every how much / who / when / which question (\"how much does Krishna owe?\", \"who came today?\", \"what is Ramesh's number?\") ask for the thing itself: no \"where\" then, and the other rules decide exactly as if this block were not here (the shop's own books = its chat_card). When the person does ask where a page or a kept thing of ASKODOX is, how to get to it, or how they can see it themselves, return "
            '"where": "<page id from the list below>", with it action answer_app_question, no app_action, chat_card "", and leave the taps out of reply: ASKODOX adds the '
            "exact way by itself, so an answer that says where to tap without \"where\" is always wrong. A page's name in their words = exactly that page, never a "
            "similar one. The person stands on the %s side now: a page both sides have = the one of this side. Your reply is then only a short direct answer to anything ELSE they asked, or \"\u2026\": never which side or page it is on, never that you open it. Choose "
            "the page of the thing itself (salary = Salary & advance, not the staff list; for a shop owner \"my dues\" = what customers owe). Not this: where goods, a rack or a person of the shop are (\"5 లీటర్ల ఆయిల్ ఎక్కడ పెట్టాం?\"), "
            "sending or making something (\"send my shop link\"), and "
            "a kept bill or reminder of what THEY have to pay (that is to_pay). No page in the list fits = leave where out and say "
            "honestly that you are not sure where it is; never make a page up.\n" % {"shop": "My Business", "me": "Me"}[_side(capabilities)]) + (_FILL_LINE if may_fill else "") + page_list(_side(capabilities))


_OPENS = {"te": "“{b}” తెరుస్తున్నాను.", "hi": "“{b}” खोल रहा हूँ।", "en": "Opening “{b}”."}
# Opening said in so many words, in any language of the app. It only STOPS a page: "show my dues" (real model 2026-12-31) wants the
# books in words, not a jump to their page.
_OPEN = re.compile(r"తెర|తెరు|ఓపెన్|పేజీ|వెళ్|తీసుకె|\bopen|\bpage|\bscreen|\bgo to|take me|\bt[eha]+r[aeu]*[vs]|\bvell|tisuke|खोल|पेज|ले चल|उघड|\bkhol|\bughad|திற|பக்க|ஓபன்|\bthira|ತೆರೆ|ಪುಟ|ಓಪನ್"
                   r"|\btere|തുറ|പേജ്|\bthura|খোল|পেজ|ખોલ|પેજ|ਖੋਲ|ਪੇਜ|ଖୋଲ|ପେଜ|کھول|پیج", re.IGNORECASE)


def said_open(words: Any) -> bool:
    return bool(_OPEN.search(str(words or "")))


def to_open(data: dict[str, Any], words: str, action: str, reply: str, capabilities: Any) -> str:
    """The page the AI chose to open; "" when it chose a job of the shop and nobody said open, or when the taps were asked."""
    if not on(capabilities) or asks_place(words):
        return ""
    page = place(data.get("go_page"), capabilities)
    if page:
        return "" if data.get("chat_card") and not _OPEN.search(str(words or "")) else page
    if action != "open_page" or data.get("app_action") or data.get("chat_card"):
        return ""
    return _only_page(reply, capabilities)  # it says it opens a page and left the id out


def ask_which(write: Any, words: str, capabilities: Any) -> str:
    """The AI said it opens a page and left out which (real model 2026-12-31): ONE tiny question for the id."""
    if not on(capabilities) or asks_place(words):
        return ""
    try:
        said = write(f"Pages of an app (id = name). The person stands on the {'My Business' if _side(capabilities) == 'shop' else 'Me'} side, that side's pages come first:\n"
                     + page_list(_side(capabilities)) + f"\nThey said: {str(words)[:300]}\nWhich page do they want opened? Answer with its id only, or none.", max_tokens=30)
    except Exception as error:  # noqa: BLE001 - the answer stays as it was
        print(f"ASKODOX OPEN PAGE: which {type(error).__name__}", flush=True)
        return ""
    return next((p for p in (place(w, capabilities) for w in re.findall(r"[a-z]+\.[a-z]+", str(said or "").lower())) if p), "")


def opening(page: str, language: str, capabilities: Any) -> tuple[str, Optional[dict[str, str]]]:
    """What is said, and the button the app follows by itself. A phone that cannot open this page yet gets the way."""
    out = button(page, language, capabilities)
    if not out:
        return way(page, language, capabilities), None
    out = {**{k: v for k, v in out.items() if k != "stay"}, "key": out["key"].replace("where_", "open_", 1)}
    return _OPENS.get(str(language or "")[:2].lower(), "").format(b=out["label"]), out


def _only_page(text: str, capabilities: Any) -> str:
    """The one page of this side a text names (the longest name wins); "" for none, or for two different ones."""
    low = str(text or "").casefold()
    found = {n.casefold(): page for page, row in places().items() if row["side"] == _side(capabilities) for n in row["name"] if len(n) > 3 and n.casefold() in low}
    names = [n for n in found if not any(n != m and n in m for m in found)]
    return found[names[0]] if len({found[n] for n in names}) == 1 else ""


def told_unasked(raw: Any, words: str, reply: str, action: str, capabilities: Any) -> str:
    """The AI wrote the taps to one page though nobody asked where it is (owner 2026-12-31): the true way and the page's button go with it."""
    low = str(reply or "").casefold()
    if not on(capabilities) or action != "answer_app_question" or asks_place(words) or len(low) > 300 or not any(t in low for t in ("నొక్క", "తెరవ", "tap ", "दबा")):
        return ""
    return place(raw, capabilities) or _only_page(reply, capabilities)


def answered(reply: str, page: str, language: str, capabilities: Any) -> str:
    """The AI's own short answer, then the way. Taps it wrote itself go: they were the old ones."""
    path = way(page, language, capabilities)
    if not path:
        return reply
    own = " ".join(str(reply or "").split())
    taps = ("\u2630", "menu", "మెను", "మెనూ", "గీత", "నొక్క", "మీద ట్యాప్", "मेनू", "दबा", "tap ", "button", "బటన్", "బోర్డ", "ఓపెన్", "తెరు", "తెరవ", "పేజీ", "సైడ్",
            "open", " page", "खोल", "पेज", "साइड")
    # ... and so does "it is on your shop side, I am opening it" (real model): only an answer to something else is kept.
    said = own.casefold()
    names = [n.casefold() for p in {place(page, capabilities)} for pair in ([SETTINGS[p][:2]] if p in SETTINGS else [places()[p]["name"], places()[p]["group"]]) for n in pair]
    names += [page_name(page, language).casefold()]
    return path if len(own) < 4 or len(own) > 300 or any(t in said for t in (*taps, *names)) else f"{own}\n\n{path}"


def _said_name(words: str, capabilities: Any) -> str:
    """The page whose whole name (two words or more, or the only match) stands in the person's own words; this side first, then the longer name."""
    said = " " + " ".join(str(words or "").casefold().split()) + " "
    hits = [(row["side"] == _side(capabilities), len(name), page) for page, row in places().items() for name in row["name"]
            if len(name) > 3 and f" {name.casefold()} " in said]
    return max(hits)[2] if hits else ""


# Asking for the place or the taps, in the languages of the app. It only STOPS a way nobody asked for ("how much does Krishna owe?" got
# "tap the button beside +", real model 2026-12-30); it starts nothing.
_PLACE = re.compile(r"ఎక్కడ|ఎలా|ఏ పేజీ|ఎటు|ekkada|\bela\b|yela|\bwhere|\bhow (?:do|can|to|will|should|would)\b|which (?:page|screen|menu)|कहाँ|कहां|कैसे|किधर|\bkah(?:a|an|aan)\b|\bkaise|kidhar"
                    r"|எங்க|எப்படி|\benge\b|eppadi|ಎಲ್ಲಿ|ಹೇಗೆ|\belli\b|hege|എവിടെ|എങ്ങനെ|evide|engane|कुठे|कसे|कसं|kuthe|kase|কোথায়|কিভাবে|কীভাবে|ક્યાં|કેવી રીતે|ਕਿੱਥੇ|ਕਿਵੇਂ|କେଉଁଠ|କିପରି|کہاں|کیسے", re.IGNORECASE)


def asks_place(words: Any) -> bool:
    return bool(_PLACE.search(str(words or "")))


def which(raw: Any, words: str, reply: str, action: str, capabilities: Any) -> str:
    """The page they look for. The AI chose to tell a place (``where``, or an answer about the app that is a way in its own words); the page
    they named in full on this side is that page, not one with a name like it (real model 2026-12-30: 17 of 53 wrong before)."""
    if not on(capabilities) or not asks_place(words):
        return ""
    page, name = place(raw, capabilities), _said_name(words, capabilities)
    full = name and places()[name]["side"] == _side(capabilities) and any(" " in n and f" {n.casefold()} " in f" {' '.join(str(words).casefold().split())} " for n in places()[name]["name"])
    if page:
        away = page in places() and places()[page]["side"] != _side(capabilities)  # "where is the camera" on the shop's side = its own Camera
        return name if full or (away and name and places()[name]["side"] == _side(capabilities)) else page
    told = str(reply or "").casefold()
    way_of_its_own = ("\u2630" in told or "+" in told or (name and any(n.casefold() in told for n in places()[name]["name"]))) and any(
        t in told for t in ("నొక్క", "తెరవ", "ఎంచుక", "కనిపిస్త", "చూడ", "tap", "press", "दबा", "వైపు"))
    if name and action in ("answer_app_question", "explain_steps") and re.search(r"ఎక్కడ ఉ|పేజీ ఎక్కడ|వెళ్ళాల|వెళ్లాల|ekkada undi|\bwhere is\b|कहाँ है|कहां है", str(words or ""), re.IGNORECASE):
        return name  # the page's whole name and "where is it": whatever it wrote about it, the way is the answer
    if not name and action in ("answer_app_question", "explain_steps") and ("\u2630" in told or "settings" in told or "సెట్టింగ్" in told):
        said = str(words or "").casefold()  # "how do I change the language?" -> its own row of Settings, named by both
        rows = [p for p, row in SETTINGS.items() if any(len(n) > 2 and n.casefold() in said and n.casefold() in told for n in row[:2])]
        return rows[0] if len(rows) == 1 else ""
    return name if action == "answer_app_question" and name and way_of_its_own else ""
