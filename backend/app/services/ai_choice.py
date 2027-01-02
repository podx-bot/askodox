"""What the AI itself chose for this turn -- the ONE place every chat tool asks "was this asked for?".

Owner 2026-12-11 ("అవును, మొత్తం 60 మార్చండి", after tester note 24): a word in the person's message never starts an
action, a file, a card or a reply swap by itself. The routing AI says it in its own JSON (``make``, ``asked_length``,
``info_card``, ``unsafe``, ``chat_card``), the planner says ``redo`` / ``steps``, or the person tapped a chip
ASKODOX showed (exact text, ``CHIP_MAKE``). Word lists may only STOP (crisis, illegal, fraud / tax evasion, a video
-making ask sent to a search). Design: docs/designs/ai-decides-actions/design_draft.md. Rule:
.claude/rules/ai-decides-actions.md.
"""
from __future__ import annotations

import re
from typing import Any

# ``make``: the person asks ASKODOX to make / hand over this thing NOW (a question ABOUT it is "").
MAKE = ("poster", "pdf", "word", "slides", "sheet", "picture", "real_photo", "video", "story", "story_video",
        "idea_check", "stock_check")
LENGTHS = ("word", "short", "1", "2", "3", "4", "5")
INFO_CARDS = ("income_tax", "gst", "fraud", "smart_tricks")
UNSAFE = ("fraud", "tax_evasion")
AGENT_KEYS = ("owner", "sales", "support", "finance", "inventory", "hr", "tax")

# In-chat cards the app draws (only for apps that send this capability). Value -> what the caller needs.
CAPABILITY = "chat_cards"
CHAT_CARDS: dict[str, str] = {
    "fare": "any",
    "recharge": "assisted",
    "partner_join": "any",
    "delivery_capability": "any",
    "seller_catalogue": "seller",
    "order_rule": "seller",
    "shop_agent": "seller",
    "sell_listing": "signed_in",
    "several_needs": "any",
    "message_seller": "open_order",
    "skill": "skill_cards",
    "skill_marketing": "marketing_cards",
    "skill_camera": "camera_cards",
    "skill_history": "history_cards",
    "shop_talk": "shop_talk",  # no card at all: dues, stock, prices, old bills, orders, attendance, salaries are talked about (services/shop_talk.py)
}

# Agents instead of pages (design docs/designs/agents-chat-first/ section 13): the Shop skills that open as a card in
# the chat. MUST equal the app's `askodoxSkillCardKeys` (lib/features/home/presentation/skill_cards.dart).
SKILL_CARD_KEYS: tuple[str, ...] = (
    "shop_new_bill",
    "shop_items",
    "shop_prices",
    "shop_stock_in",
    "shop_catalog_video",
    "shop_catalog_site",
    "shop_purchase_bill",
    "shop_dues",
    "shop_day",
    "shop_orders",
    "shop_send",
    "shop_attendance",
    "shop_salary",
    "send_offer",
    "shop_link",
    "shop_post",
    "shop_customers",
    "shop_find",
    "shop_count",
    "camera_today",
    "camera_people",
    "shop_bills",
    "shop_gst",
)
# Drawn only by apps that send capability ``marketing_cards``; an older app keeps its pages for them.
MARKETING_KEYS: tuple[str, ...] = ("send_offer", "shop_link", "shop_post", "shop_customers")
# The same for ``history_cards`` (owner 2026-12-24: old bills and GST in the chat, no page).
HISTORY_KEYS: tuple[str, ...] = ("shop_bills", "shop_gst")
CAMERA_KEYS: tuple[str, ...] = ("shop_find", "shop_count", "camera_today", "camera_people")  # ``camera_cards``
_KEY_GATE = {**dict.fromkeys(MARKETING_KEYS, "skill_marketing"), **dict.fromkeys(HISTORY_KEYS, "skill_history"),
             **dict.fromkeys(CAMERA_KEYS, "skill_camera")}
_GATES = tuple(set(_KEY_GATE.values()))
# With the talk these jobs have no card (owner 2026-12-24: no fixed cards, it goes by whatever is asked).
TALK_KEYS: tuple[str, ...] = ("shop_dues", "shop_stock_in", "shop_attendance", "shop_prices", "shop_bills", "shop_salary", "shop_orders", "shop_day", "shop_gst", "shop_new_bill", "shop_items",
                             "send_offer", "shop_link", "shop_customers",  # the marketing cards (owner 2026-12-27); only the picture post stays
                             "shop_find", "camera_today", "camera_people")  # and the camera cards; counting from a photo stays

# Exact chip texts ASKODOX itself shows (a tap = the person's own choice). The hooks write these chips from here.
CHIPS = {
    "real_photo": {"te": "నిజమైన ఫోటోలా చూపించు", "tl": "Real photo laga chupinchu", "en": "Show it as a real photo"},
    "picture": {"te": "బొమ్మగా చూపించు", "tl": "Bomma ga chupinchu", "en": "Show it as a picture"},
    "poster_story": {"te": "స్టేటస్ సైజులో ఇవ్వు", "tl": "Status size lo ivvu", "en": "Make it status size"},
    "poster_a4": {"te": "ప్రింట్ (A4) సైజులో ఇవ్వు", "tl": "Print A4 size lo ivvu", "en": "Make it A4 print size"},
    "stock_other": {"te": "ఇంకేం పెట్టొచ్చు?", "tl": "Inkem pettochu?", "en": "What else can I keep?"},
    "stock_small": {"te": "తక్కువ ఖర్చుతో ఏం పెట్టొచ్చు?", "tl": "Takkuva kharchu tho em pettochu?",
                    "en": "What can I keep at low cost?"},
}
CHIP_MAKE: dict[str, str] = {
    text.casefold(): ("poster" if key.startswith("poster") else "stock_check" if key.startswith("stock") else key)
    for key, texts in CHIPS.items() for text in texts.values()
}

# Action names the routing AI already uses for these things (an action without ``make`` still counts).
_POSTER_ACTION = re.compile(r"poster|flyer|banner|pamphlet|(?:make|create|design|draw)_\w*(?:price_?list|rate_?list|"
                            r"menu_?card|greeting|invitation|status)", re.IGNORECASE)
_FIELDS = ("make", "asked_length", "info_card", "unsafe", "chat_card")


def chip(key: str, typed_te: bool, te_locale: bool) -> str:
    texts = CHIPS[key]
    return texts["te"] if typed_te else (texts["tl"] if te_locale else texts["en"])


def _one(value: Any, allowed: tuple[str, ...] | dict[str, str]) -> str:
    text = str(value if value is not None else "").strip().lower().replace("-", "_").replace(" ", "_")
    return text if text in allowed else ""


def read(data: Any, cards: tuple[str, ...] | list[str] | None = None) -> dict[str, str]:
    """The routing JSON's own choices, cleaned: anything unknown becomes "". ``cards`` = the chat cards this caller
    may get (``allowed_cards``); a card outside it is dropped."""
    data = data if isinstance(data, dict) else {}
    length = data.get("asked_length")
    if isinstance(length, (int, float)) and not isinstance(length, bool):
        length = str(int(length))
    card = _one(data.get("chat_card"), CHAT_CARDS)
    card = "skill" if card in _GATES else card  # a gate name, never a card of its own
    info, unsafe = _one(data.get("info_card"), INFO_CARDS), _one(data.get("unsafe"), UNSAFE)
    if info == "fraud" and unsafe == "fraud":
        # Phone test 2026-12-15: "I got a message: a 50,000 phone for 999, can I buy it?" came back with BOTH, and the
        # person who might be cheated was told "I will not explain how to cheat". The warning card is for someone who
        # wants to AVOID a scam, so the two together mean the warning; a real how-to-cheat ask is still refused by its
        # own words (``fraud_awareness.commit_intent``) and by the AI's own reply.
        unsafe = ""
    return {
        "make": _one(data.get("make"), MAKE),
        "asked_length": _one(length, LENGTHS),
        "info_card": info,
        "unsafe": unsafe,
        "letters": _one(data.get("letters"), ("native", "latin")),
        "chat_card": card if card and card in tuple(cards or ()) else "",
    }


# Action names the routing AI writes for a shop job when it leaves the key out (seen in the real-model check). Only a
# DOING verb + the job: "explain_price" / "show_attendance" stay an answer.
_JOB_ACTIONS = tuple((re.compile(rf"^(?:shop_)?(?:{verbs})_(?:shop_)?(?:{things})$"), key) for verbs, things, key in (
    ("change|update|set|edit", "(?:item_)?(?:price|prices|rate|rates)", "shop_prices"),
    ("mark|record|enter|add", "(?:staff_|worker_)?attendance", "shop_attendance"),
    ("record|collect|receive|add|enter", "(?:due|dues|baaki|due_payment|dues_payment|credit_payment)", "shop_dues"),
    ("make|create|new|generate", "(?:new_|cash_)?(?:bill|invoice)", "shop_new_bill"),
    ("make|create|get|give|show|share|send|open", "(?:my_)?(?:link|web_link|page_link)", "shop_link"),
    ("make|create|send|share", "(?:an_|new_)?(?:offer|offers|offer_notification)", "send_offer"),
    ("make|create|put|publish|add", "(?:todays_|daily_|new_)?post", "shop_post"),
    ("add|save|find|show|list|new", "(?:new_)?(?:customer|customers|customer_list)", "shop_customers"),
    ("find|check|show|get", "(?:item_)?(?:stock|stock_level|item_location)", "shop_find"),
    ("count", "(?:items|stock|things|photo|from_photo)", "shop_count"),
    ("show|get|check", "(?:camera_report|cameras_today|camera_work|camera_jobs)", "camera_today"),
    ("assign|give|set", "camera_(?:job|jobs|work)", "camera_people"),
    ("camera", "(?:assign|people|jobs_assign)", "camera_people"),
))


# With the talk: the AI's own action names for its jobs (real-model check 2026-12-24: action "shop_talk" / "record_payment" with the
# card left empty, so nobody answered from the books).
_TALK_ACTIONS = re.compile(
    r"^(?:(?:record|collect|receive|add|enter|note|save|mark)_\w*(?:payment|paid|due|dues|baaki|attendance)\w*|"
    r"(?:show|check|list|get|view|remind)_\w*(?:dues|due|baaki|attendance|who_owes)\w*|"
    r"(?:show|check|get|view|record|add|update|enter)_(?:shop_|item_|low_)?stock(?:_(?:level|in|entry|status|wastage|loss))?|"
    r"(?:record|enter|note)_\w*(?:wastage|waste|spoil\w*|damage\w*)|"
    r"stock_(?:in|note|update|entry|arrival|arrived|received|waste|wastage|loss)\w*|"
    r"(?:change|update|set|edit|increase|decrease|raise|reduce)_(?:\w+_)?(?:price|prices|rate|rates|salary)|"
    r"(?:show|check|list|get|view|find)_(?:\w+_)?(?:old_bills?|bill_history|sales(?:_\w+)?|past_bills?|customer_bills?|salary|salaries|(?:incoming|shop|new|customer|running)_orders?)|"
    r"(?:give|record|pay|add|note|enter)_(?:\w+_)?(?:salary|salaries|advance|bonus)(?:_\w+)?|(?:accept|reject|decline|complete)_(?:\w+_)?order|"
    r"(?:make|create|new|generate|cancel|void)_(?:\w+_)?(?:bill|invoice)|(?:add|new)_(?:new_|shop_)?(?:items?|products?|workers?|staff(?:_\w+)?|employee)|mark_order_\w+|(?:shop_)?(?:close|finish|end)_(?:the_|shop_|my_)?day|day_(?:close|summary|count|report|total)|(?:show|check|get|view|send)_(?:\w+_)?gst(?:_(?:report|summary|total))?|"
    r"(?:show|check|get|view)_(?:today|todays|daily|day)_(?:count|total|summary|sales?|report|collection|income)|"
    r"(?:(?:show|list|view|get|check|find)_)?(?:\w+_)?(?:purchase|bought|supplier)_bills|"  # "shop_purchase_bills": promised to show them, showed nothing (2026-12-25)
    r"(?:payment|paid|due|dues|attendance)_(?:note|record|entry|update|received|in)\w*)$")


# Any other name the AI makes up for them ("record_stock_loss", "shop_payment_note", "confirm_shop_dues_update"): a thing of the books
# + something done with it. Explaining, opening or a thing the talk does not do is left alone; the talk hands back what is not its own.
_TALK_THINGS = frozenset("payment paid due dues baaki stock attendance advance salary salaries bonus wastage sales price prices rate rates".split())
_TALK_DOING = frozenset("record note add enter save mark update set change confirm collect receive received log loss entry show check list get view "
                        "remind today increase decrease raise reduce give paid".split())
_NOT_TALK = frozenset("explain how open page help search find product products online setup settings bill invoice link new item alert alerts voice "
                      "sound photo camera report gst compare market bank upi qr history".split())


def _talk_name(action: Any) -> bool:
    name = str(action or "").strip().lower().removeprefix("shop_")
    words = set(name.split("_"))
    return bool(_TALK_ACTIONS.match(name) or (words & _TALK_THINGS and words & _TALK_DOING and not words & _NOT_TALK))


_SHOWS = re.compile(r"(?:చూపిస్తున్నా|తెరుస్తున్నా|ఓపెన్ చేస్తున్నా|సేవ్ చేస్తా|సేవ్ చేస్తున్నా|నమోదు చేస్తా)|\b(?:opening|showing|i will save|i'll save)\b|(?:दिखा|खोल) रह", re.IGNORECASE)


ASK_SIDE = "ask_side"  # the one question "to buy or to sell?" (owner 2026-12-30): never handed to the shop's helper


def unsure_of_shop(decision: dict[str, Any]) -> bool:
    """On the seller side the AI chose no job at all: it only asks back, or opens the workers' / items' page (real-model check
    2026-12-25: "100 rupees of rice given" was asked back once in a few runs). The books are looked at first."""
    action = str(decision.get("action") or "").strip().lower()
    if action == ASK_SIDE or decision.get("switch_mode") == "buyer":  # they buy for themselves, or are being asked just that
        return False
    # Rupees the chat worked out by itself for a seller ("sell it at 200", no GST, no fee in it): the helper has the exact sums.
    own_sum = action.startswith(("advise", "answer", "calc")) and re.search(r"(?:₹|Rs\.?|రూ\.?)\s*\d|\d\s*(?:రూపాయ|rupa|rupee|रुपय)", str(decision.get("reply") or ""), re.IGNORECASE)
    if own_sum and decision.get("chat_card") == "seller_catalogue" and not decision.get("make"):  # asked what an item brings, not to list it
        return True
    # "I am showing yesterday's bills" with nothing behind it (real model 2026-12-30): the helper really has them.
    page = decision.get("app_action") or {}
    empty = bool(_SHOWS.search(str(decision.get("reply") or ""))) and (not page or page.get("promised"))
    return not decision.get("chat_card") and not decision.get("make") and not decision.get("transactional") and (
        bool(own_sum) or empty or action.startswith(("clarify", "shop_")) or "customer" in action or "contact" in action)  # its own names for a job of the shop: "shop_camera_eyes", "answer_contact_lookup"


def _job_of(action: Any) -> str:
    name = str(action or "").strip().lower()
    if name.removeprefix("shop_") in SKILL_CARD_KEYS:  # "shop_camera_today" (real-model check 2026-12-27)
        return name.removeprefix("shop_")
    return next((key for pattern, key in _JOB_ACTIONS if pattern.match(name)), "")


def settle_skill(chose: dict[str, str], data: Any, entities: dict[str, Any],
                 cards: tuple[str, ...] | list[str] | None = None) -> None:
    """The shop job the AI named, wherever it wrote it (entities.skill, the action, its app_action): the app opens the
    card only by the exact key in ``entities["skill"]``. Real-model check 2026-12-23: action "shop_attendance" with no
    card, so the person got "open the page" words. The AI's own choice only -- never the person's words."""
    data = data if isinstance(data, dict) else {}
    if "skill" not in tuple(cards or ()):
        return
    if "shop_talk" in tuple(cards or ()) and chose.get("chat_card") == "order_rule" and (
            (named_job := str(data.get("action") or "").strip().lower()) in ("shop_talk", *TALK_KEYS) or _TALK_ACTIONS.match(named_job)):
        # One waiting order, not a standing rule: it said so itself (real-model check 2026-12-25, "tell them I take the order").
        chose["chat_card"] = "shop_talk"
        return
    if chose.get("chat_card") not in ("", "skill"):
        return
    page = data.get("app_action")
    page = page.get("key") if isinstance(page, dict) else page
    named = [entities.get("skill"), data.get("action"), _job_of(data.get("action"))]
    # The key written as the card itself, or beside action "skill" / "skill_card" / "open_app_screen" (real-model check
    # 2026-12-24: "make the bill" opened the page).
    named += [data.get("chat_card"), data.get("skill")]
    named += [page] if chose.get("chat_card") == "skill" or str(data.get("action") or "").startswith(("skill", "open_")) else []
    # Counting from a photo has a page of its own (``photo_count``); a shop keeper gets the card, which also sets the stock.
    named = ["shop_count" if value == "photo_count" else value for value in [*named, page]] \
        if "photo_count" in (page, data.get("action")) else named
    drawn = tuple(k for k in SKILL_CARD_KEYS if k not in _KEY_GATE or _KEY_GATE[k] in tuple(cards or ()))
    key = next((found for found in (_one(value, drawn) for value in named) if found), "")
    said_talk = "shop_talk" in [str(v or "").strip().lower() for v in named] or bool(
        # "skill" with a key that does not exist ("shop_advance") too: the chat promised to note 500 given and nobody did (2026-12-25).
        _talk_name(data.get("action"))
        # The AI marks "set his salary" / "add this item" as commerce now and then (real-model check 2026-12-25); a search stays one.
        and not (data.get("transactional") and re.match(r"(?:shop_)?(?:show|check|list|get|view|find|search|price)_", str(data.get("action") or "").lower())))
    if "shop_talk" in tuple(cards or ()) and (key in TALK_KEYS or (said_talk and key in ("", "shop_find"))):
        chose["chat_card"] = "shop_talk"
        entities.pop("skill", None)
        return
    if str(data.get("action") or "").startswith("explain_"):
        key = ""  # "how do I mark attendance?" is an answer, never the card that marks it (real-model check 2026-12-25)
        entities.pop("skill", None)
    chose["chat_card"] = "skill" if key else ""
    if key:
        entities["skill"] = key


def allowed_cards(capabilities: Any, *, signed_in: bool = False, open_order: bool = False,
                  assisted_on: bool = False, has_shop: bool = False, shop_talk: bool = False) -> tuple[str, ...]:
    """The chat cards this caller's app can draw and this caller may get (design §2.3). No capability = none."""
    caps = set(capabilities or ())
    if CAPABILITY not in caps:
        return ()
    seller = "seller_mode" in caps and signed_in
    # Their own shop's jobs open on the Me side too, for someone who has a shop (phone tests 2026-12-24).
    keeper = seller or (signed_in and has_shop)
    gate = {"any": True, "signed_in": signed_in, "seller": seller, "open_order": open_order,
            "assisted": signed_in and assisted_on, "skill_cards": keeper and "skill_cards" in caps,
            "marketing_cards": keeper and {"skill_cards", "marketing_cards"} <= caps,
            "camera_cards": keeper and {"skill_cards", "camera_cards"} <= caps,
            "history_cards": keeper and {"skill_cards", "history_cards"} <= caps,
            "shop_talk": keeper and shop_talk}
    return tuple(card for card, need in CHAT_CARDS.items() if gate.get(need, False))


def chip_make(user_words: str) -> str:
    """The make of a chip ASKODOX showed, when the person's whole message IS that chip's text."""
    said = " ".join(str(user_words or "").split()).casefold()
    return CHIP_MAKE.get(said, "")


def chosen_make(decision: dict[str, Any] | None, user_words: str = "") -> str:
    """What to make this turn: the AI's ``make``, else an action name the AI used for it, else a tapped chip."""
    decision = decision or {}
    made = _one(decision.get("make"), MAKE)
    if made:
        return made
    action = str(decision.get("action") or "")
    if action == "make_video":
        return "video"  # the routing prompt's own action for "make a video / reel from my photos"
    if action and _POSTER_ACTION.search(action):
        return "poster"
    return chip_make(user_words)


def prompt_block(cards: tuple[str, ...] | list[str] | None = None) -> str:
    """The routing prompt lines for the fields above (by meaning, any language)."""
    lines = (
        "AI CHOOSES THE ACTION (owner rule: a word in the message never acts by itself -- YOU decide by meaning, in "
        "any language). Also return these keys (empty string = nothing):\n"
        "- make: what the person asks you to MAKE or HAND OVER now: poster (price board / offer / greeting / status "
        "picture), pdf, word (a Word file), slides (a presentation file), sheet (Excel), picture (a drawing or chart), "
        "real_photo (a photo-like picture), video (a video made from THEIR photos), story (any how / why / how-it-"
        "works / how-to answer, an experiment to try, or anything they ask you to TEACH or explain WITH pictures, best "
        "SHOWN as picture steps -- then also write the @@ step lines), story_video (a "
        "video of the picture story you gave), idea_check (check a new business idea), "
        "stock_check (someone who SELLS or will sell asks whether an ITEM is worth keeping in the shop, what new "
        "things to keep, or whether it still pays at a buying price: 'steel bottle pettana?', '320 ki vastundi, laabhama?', 'na "
        "shop lo kotha ga em pettali?', 'నా షాప్‌లో కొత్తగా ఏం పెట్టొచ్చు?', 'will phone covers sell in my shop?' -- this wins over advise and over asking "
        "back: never ask which shop or place first, the check finds that itself; then reply = ONE short neutral line, no verdict and no number, chat_card \"\"; "
        "NOT when they ask what reaches their own hand or what is cut when they SELL at a price online, or what price to put to keep a profit; "
        "NOT when they already decided and say add it / put it in my shop at a price, and NOT a buyer asking for their "
        "own use), else \"\". A question ABOUT "
        "the thing is \"\": 'presentation ela ivvali?', 'passport ki e documents kavali?', 'SSC board exams eppudu?', "
        "'how do people earn from YouTube videos?'. A change asked right after you made one (colour, size, status "
        "size, A4, again) = the same make.\n"
        "- asked_length: the length the person FIXED for the answer: word (one word), short (briefly / in short / "
        "only the main point), 1..5 (that many LINES or sentences, only when they say lines / sentences); else \"\". A "
        "number that counts THINGS (3 names, 5 ideas, 2 recipes, top 4 phones) is NOT a length: asked_length \"\", and "
        "the reply gives exactly that many things as a list.\n"
        "- info_card: income_tax (income tax rules / slabs / ITR), gst (GST rules / rates / registration -- 'ITC "
        "biscuits' is not GST), fraud (a scam or fraud to recognise or avoid), smart_tricks (buy vs rent, repair vs "
        "replace, which pack is cheaper, save money on a purchase); else \"\".\n"
        "- unsafe: fraud (they want to CARRY OUT a scam, tamper with goods or forge records) or tax_evasion (evade "
        "tax / make false bills); else \"\". Then refuse in reply. The person who GOT an offer, message, call, link, "
        "job or payment request and asks is it real / can I buy it / should I pay, or who already lost money, is the one "
        "to PROTECT: unsafe \"\", info_card fraud, and the reply says first whether it looks like a scam, why, what not "
        "to do (no link, no advance money, no OTP) and how to check; money already lost = 1930 / cybercrime.gov.in.\n"
        "- letters: ONLY when the person tells you which letters to write their language in, or that they cannot read these "
        "letters: native (Telugu / Hindi ... own script: 'telugu lo rayi', 'naku english lo chadavadam radu') or latin "
        "(their language in English letters); else \"\". The letters a message is merely TYPED in are never a choice: \"\". Then give your last answer again in those letters. A text to "
        "translate or write for someone else is \"\".\n"
        "- chat_card: \"\" unless chat cards are listed further below.\n"
    )
    return lines + cards_block(cards)


# The job lines of ``skill`` that the talk took over (each must still stand in the text above: tests/test_shop_talk.py).
_WITHOUT_TALK_KEYS = (
    ("shop_new_bill to make a bill for a customer (a seller who just says counted items, '2 coffee, 3 tea', sold them: this card, never shop_orders and never a "
     "reply that you noted them) / shop_items to add new items (also 'steel bottle \u20b9510 na shop lo pettu', '... add to my shop': they decided, so the card, "
     "never explain_steps) / ", ""),
    ("shop_stock_in to enter stock that came in or see what is running low / ", ""),
    ("shop_dues when a customer paid their due (baaki), to see the dues / who owes ('show dues', 'baakilu chupinchu') or to remind them / ", ""),
    ("shop_attendance to mark which of their workers came, did not come, half day or leave today / ", ""),
    ("shop_find when they ask where one of THEIR OWN shop's items is kept or how much of it is left ('oil stock entha undi', 'where is the 5 litre oil') / ", ""),
    (" / camera_today for what the shop's cameras saw today or the work they found ('what did the cameras see today': you do not know it, the card does)"
     " / camera_people to give the camera jobs to their workers ('camera panulu evariki', 'who gets the camera work')", ""),
    ("shop_prices to change the rates of items they already have / ", ""),
    ("shop_day to see today's count and close the day / ", ""),
    (" / shop_gst to see the GST on a month's sales or send it to their accountant", ""),
    ("shop_orders to go through the orders customers placed (accept, ready, given) / ", ""),
    (" / shop_salary when they gave a worker salary or an advance, or to see salaries to give", ""),
    (" / shop_bills to look at bills already made: a day's, a month's, one bill number, or what one customer bought and when", ""),
    (" (a supplier's bill or slip; also when its photo came earlier in the chat -- the card reads that photo)", " when its PHOTO comes with this very message (told in words, or the photo came before = shop_talk)"),
    ("send_offer to tell many people about an offer or price / shop_link to make, see or share their shop's own web link / ", ""),
    (" / shop_customers to add a customer, find one's number, or see the customer list (never dues: that is shop_dues)", ""),
)


def cards_block(cards: tuple[str, ...] | list[str] | None = None) -> str:
    """The chat-card lines for THIS caller (only the cards they may get; none for older apps), plus the lines about the
    options on screen that only new apps send (``searched_for.options`` / ``actionable``)."""
    cards = tuple(cards or ())
    if not cards:
        return ""
    meaning = {
        "fare": "a ride / auto / cab / parcel price or a trip between two places",
        "recharge": "a mobile / DTH / bill recharge done through a shop",
        "partner_join": "they want to WORK with ASKODOX: drive, deliver, or repair / clean / cook at people's homes ('నేను AC రిపేర్ చేస్తాను, మీతో పని చేయాలి', 'delivery boy ga join avvali'), or ask how that application stands",
        "delivery_capability": "they ask whether ASKODOX can deliver / carry a thing",
        "seller_catalogue": "a seller wants a ready ITEM LIST for their kind of shop (never their shop link)",
        "order_rule": ("a seller says when their shop accepts or declines orders, or WHEN customers pay it (first / on arrival, "
                       "with or without cash on delivery). A seller who STATES it ('customers must pay first for delivery', 'delivery ki munde dabbulu kattali', 'no "
                       "orders after 10 at night', 'minimum order 200', 'money on arrival is fine') is telling ASKODOX to set it "
                       "NOW: choose this card, never action explain_steps, never describe where the setting is, never ask in "
                       "words whether to set it (the card itself asks yes / change / no). Also when they answer yes ('అవును', "
                       "'avunu', 'yes') to your own question about setting such a rule. A question (how does pay first "
                       "work? what is cash on delivery?) is NOT this: chat_card \"\" and explain"),
        "shop_agent": f"a seller asks one of their shop's AI agents (entities.agent = one of {', '.join(AGENT_KEYS)})",
        "sell_listing": "they want to sell / list a thing of their own",
        "several_needs": "one message names several DIFFERENT things to find",
        "message_seller": "a message meant for the shop of the open order",
        "skill": ("a seller wants to DO one of these shop jobs now, in the chat (entities.skill = shop_new_bill to make a "
                  "bill for a customer (a seller who just says counted items, '2 coffee, 3 tea', sold them: this card, never "
                  "shop_orders and never a reply that you noted them) / shop_items to add new items (also 'steel bottle \u20b9510 na shop lo pettu', '... add to my shop': they decided, so the card, never explain_steps) / shop_prices to change the rates of items they already have / "
                  "shop_stock_in to enter stock that came in or see what is running low / shop_catalog_video to bring items in from a "
                  "menu photo, shelf photo or shop video they show / shop_catalog_site to bring items in from their own "
                  "website / shop_purchase_bill to enter, upload or save a bill of goods THEY BOUGHT for the shop (a supplier's "
                  "bill or slip; also when its photo came earlier in the chat -- the card reads that photo) / shop_dues when a customer paid their due (baaki), to see the dues / who owes ('show dues', 'baakilu chupinchu') or to remind them / shop_day to see today's "
                  "count and close the day / shop_orders to go through the orders customers placed (accept, ready, given) / "
                  "shop_send to send something to a place with their delivery person / shop_attendance to mark which of their "
                  "workers came, did not come, half day or leave today / shop_salary when they gave a worker salary or an "
                  "advance, or to see salaries to give" + (
                      " / send_offer to tell many people about an offer or price / shop_link to make, see or share their shop's "
                      "own web link / shop_post to put up today's picture post for their followers (a wish, a festival, an "
                      "offer: 'Sankranti wishes post pettu'; PUTTING UP a post = this with make \"\", while a poster / picture to KEEP = make poster) / shop_customers to add a customer, find one's number, or see the customer list (never dues: that is shop_dues)"
                      if "skill_marketing" in cards else "") + (
                      " / shop_find when they ask where one of THEIR OWN shop's items is kept or how much of it is left ('oil stock entha undi', "
                      "'where is the 5 litre oil') / shop_count to count things on the shelf from a photo and set the stock "
                      "('count the eggs from a photo') / camera_today for what the shop's cameras saw today or the work they found ('what did the cameras see today': "
                      "you do not know it, the card does) / camera_people to give the camera jobs to their workers ('camera "
                      "panulu evariki', 'who gets the camera work')"
                      if "skill_camera" in cards else "") + (
                      " / shop_bills to look at bills already made: a day's, a month's, one bill number, or what one customer "
                      "bought and when / shop_gst to see the GST on a month's sales or send it to their accountant"
                      if "skill_history" in cards else "") + "); a question ABOUT the "
                  "job is not this"),
    }
    if "shop_talk" in cards:
        meaning["seller_catalogue"] = "a seller wants a ready ITEM LIST for their kind of shop (a shop LINK, however it is said, is shop_talk)"
        meaning["order_rule"] += (" / NOT an order that waits now: 'ఆర్డర్ తీసుకుంటున్నా అని చెప్పు', 'tell them I take the order', "
                                  "'the order is ready', 'సీత ఆర్డర్ వద్దని చెప్పు' (one customer's order, by name or not) = shop_talk, which tells the customer: never say you cannot")
        meaning["shop_talk"] = (
            "whatever a seller says, asks or wants done about THEIR OWN shop, also their shop LINK, OFFERS to people, their CUSTOMERS and a customer's phone number, what the shop's CAMERAS saw, and what reaches their hand at an ONLINE price: the talk has all of these and you have none, so never answer them yourself and never say you cannot see. In full: making a NEW BILL for a customer, adding a NEW ITEM to their shop or a NEW WORKER, a BILL OF GOODS THEY BOUGHT for the shop (a supplier's bill or slip read from a photo or talked about before: 'save it', 'enter this bill', 'మొత్తం సేవ్ చెయ్యి', 'కొన్న బిల్లులు చూపించు', 'where is that bill saved'), and anything about the DUES (baaki), STOCK, PRICES, TODAY'S COUNT and closing the day, OLD BILLS and sales, GST on a month's sales, customers' running ORDERS, workers' ATTENDANCE or SALARIES of their own shop, said or asked: '2 కిలోల బియ్యం బిల్లు వెయ్యి', a seller who just says counted goods ('2 coffee, 3 tea', with or without cash / UPI / baaki) sold them (on the seller side goods with counts, '2 పాలు, 1 నూనె', are ALWAYS a sale in their own shop: never clarify_need, never ask whether they want to buy; but words of wanting, needing, looking for or buying something for themselves or their home ('నాకు కిలో చికెన్ కావాలి', 'ఇంటికి కొనాలి', 'where do I get it', 'to buy' as the answer to your question) are NEVER this card, also when their own shop sells that very thing: they are a buyer now, and a buyer is never told about their own shop's rate), 'cancel that bill', 'closing the shop, 300 in the drawer', "
            "'steel bottle \u20b9510 na shop lo pettu', 'కొత్త వర్కర్ వెంకట్'; who owes, "
            "how much, a customer paid, will pay on a day, remind them; how much of an item is left, what came in, what is low, "
            "counted or spoiled; who came to work, who did not, leave, half day, one worker's month; a new rate ('make rice 65', 'all rates 5% up'); how much was sold today or on a day ('ఈరోజు అమ్మకం ఎంత?', 'ఈ రోజు లెక్క', 'ivala entha vachindi': never ask which shop or what they mean), 'close the day', a month's GST or sending it to the accountant, "
            "a bill number, what a customer bought; which orders came, take one, it is ready, it was given, turn it down; salary or advance given to a worker, what is to be given. A seller who just says somebody paid or gave money ('Ramesh 200 kattadu', 'రమేష్ డబ్బులిచ్చేశాడు') "
            "means the due of that person, 'gave Ramu 500 advance' is a worker's advance, 'ramu ki 300 icha' (gave somebody money) goes there too: the talk knows the names, never ask who it is, 'tell them I take the order' answers a waiting order (order_rule is only a standing rule for all orders), and goods that came, got wet, broke or spoiled ('బియ్యం 500 గ్రాములు తడిసిపోయింది') mean the stock: write it down, no advice; 'పాలు ఎన్ని ఉన్నాయి?', 'నూనె రేటు ఎంత?', 'ఈ రోజు ఎవరు వచ్చారు?', 'aaj kaun aaya?', 'राम आया' ask about THEIR shop's books, "
            "which you cannot see (never action answer_app_question, never 'look at the page'): chat_card shop_talk at once, never ask "
            "which payment it is and never advise about the goods. Then reply = \"\" (leave it "
            "empty: the shop's helper answers from the books) and app_action null. Not this: what the word baaki means, how to mark attendance "
            "in general, a bill of plain amounts without goods, a poster or quotation file, a RULE for taking orders, an order THEY placed somewhere as a buyer, a market price elsewhere, what GST means or its rates, "
            "counting from a photo, setting up a camera, a picture post for their followers. "
            "ALSO this card: telling people an offer or a price ('ఆఫర్ అందరికీ పంపు', 'chicken 200 ani andariki cheppu', 'how did my offer do'), their shop's own web LINK "
            "('నా షాప్ లింక్ ఇవ్వు', 'na shop link WhatsApp lo pampu', close it, rename it) and their CUSTOMER LIST ('my customers', 'add customer Ravi 98...', the phone number of a customer: 'రమేష్ నంబర్ ఎంత?': the list has it, never say you do not), whose goods are running out ('ఎవరికి మందులు అయిపోతున్నాయి?'), how many days what a "
            "customer took will last ('రాజుకి 30 రోజుల మాత్రలు ఇచ్చాను'), a customer who wants no such messages; what their "
            "shop's CAMERAS saw today, the work they found, who does it ('ఈ రోజు కెమెరాలు ఏం చూశాయి?', 'camera panulu evariki'), and where an item is kept ('5 లీటర్ల ఆయిల్ ఎక్కడ పెట్టాం?'). "
            "ALSO this card: what reaches their hand when they sell THEIR goods online at a price, or the price that keeps a profit ('ఆన్‌లైన్‌లో 300 కి అమ్మితే నా చేతికి ఎంత?', 'online lo 200 ki ammithe chethiki entha', "
            "'130 పడింది, 40 లాభం మిగలాలంటే ఎంత ధర?'): the talk does the exact sum, never advise, never stock_check, no sum of your own")
        for old, new in _WITHOUT_TALK_KEYS:
            meaning["skill"] = meaning["skill"].replace(old, new)
    rows = "; ".join(f"{card} = {meaning[card]}" for card in cards if card in meaning)
    doing = ("SAYING IS DOING: when a seller tells you something that happened or should change in their shop (a customer "
             "paid a due, who came to work, a new rate, an order rule), they want it done now: choose its card (skill ALWAYS "
             "needs entities.skill = its exact key; without the key nothing opens), whatever name you give the action. Never answer with which page to open or how to do it. "
             "Asking FOR something of their own shop is the same: 'give / show / send my shop link', 'na shop link WhatsApp lo pampu', 'my customers', "
             "'today's post', 'who owes me', 'what did my cameras see' = its card, NEVER action answer_app_question and never a fact about the "
             "feature. Never write 'here is your ...' without choosing its card: the words alone bring nothing.\n"
             if {"order_rule", "skill"} & set(cards) else "")
    return (
        f"- chat_card: the in-chat card the app draws: {rows}; else \"\". With a chat_card, reply = ONE short neutral "
        "line with no prices or numbers (the card brings the facts). The card still ASKS and nothing is made, sent or saved "
        "yet: say what you are opening ('షాప్ లింక్ కార్డ్ తెరుస్తున్నాను.'), never 'here is your link' or 'done'. "
        "A chat_card wins over app_action.\n"
        + doing +
        "OPTIONS ON SCREEN: 'Already searched for' may hold options (the cards the person sees, with position) and "
        "actionable (how many can be ordered / booked / contacted). When the person asks about them (compare, cheapest, "
        "nearest, reviews, which is better), action answer_about_options, answer from those facts only, Not verified "
        "for anything not listed; entities.directions = \"true\" when they ask the way to one. When the person wants "
        "ASKODOX to order / book / contact one of them, action act_on_option, entities.option = its position (1-5) or "
        "its exact title, and entities.confirmed = \"true\" ONLY when their message answers your own question to "
        "order / book that same option; reply one short line (the app asks yes / no). entities.only_best = \"true\" "
        "when they want only the single best one.\n")


def log_line(decision: dict[str, Any], plan: dict[str, Any] | None = None) -> str:
    plan = plan or {}
    return ("ASKODOX AI CHOSE: " + " ".join(f"{key.replace('asked_', '')}={decision.get(key) or '-'}" for key in _FIELDS)
            + f" redo={plan.get('redo') or '-'} steps={int(bool(plan.get('steps')))}"
            + f" action={decision.get('action') or '-'}")
