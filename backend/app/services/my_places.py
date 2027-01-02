"""One name on top: Me, or one of my businesses (owner 2027-01-02, docs/designs/one-name-on-top/).

He chose Amaravathi Grand on the three lines and the app still said "Me": the shop was chosen in one place, the side in two others. Now there is ONE
thing, a PLACE. And it moves by itself with whatever is said about a business, never with one sentence: the AI gets the person's own businesses as
facts and says with every answer whose matter it is (``side`` me / shop / same / ask, ``shop`` = which one). When the same words fit a business and
the home alike it asks ONCE, with the names. No word list decides anything here; code only keeps the asking short and the ids right.
"""
from __future__ import annotations

import logging
import re
from typing import Any, Iterable, Mapping

logger = logging.getLogger(__name__)
CAPABILITY = "place_on_top"  # the app that has one name on top
ASK = "ask_side"
MOST = 8

# What "for me" is called on the chip, in the languages of the app.
FOR_ME = {"te": "నా కోసం", "hi": "मेरे लिए", "en": "For me", "ta": "எனக்காக", "kn": "ನನಗಾಗಿ", "ml": "എനിക്കായി", "mr": "माझ्यासाठी", "bn": "আমার জন্য",
          "gu": "મારા માટે", "pa": "ਮੇਰੇ ਲਈ", "or": "ମୋ ପାଇଁ"}
_ASKED = {"te": "ఇది {names} కోసమా, మీ కోసమా?", "hi": "यह {names} के लिए है या आपके लिए?", "en": "Is this for {names}, or for you?"}
_OR = {"te": " లేదా ", "hi": " या ", "en": " or "}

RULES = (
    "WHOSE MATTER IT IS: this person is one human with one app: their own life (\"Me\") and each of the businesses named under WHERE THEY STAND. The app stands in one of these places and goes by itself to "
    "the place their words belong to; nobody chooses it. This wins over every other line, above or below, about the sides and about what a bare item means: never write that something opens or is easier "
    "somewhere else, never ask them to switch. Do the work in this same answer. ALWAYS return three more keys in the JSON: \"side\", \"shop\" and \"said_for\".\n"
    "side = whose matter THIS message is, by meaning, in any language, letters or spelling:\n"
    "- \"shop\" = ANYTHING about one of their businesses, whatever it is: what was sold, a bill, dues, stock, rates, staff, orders, tables, bookings, machines, rent, licences, tax, its customers, competition, "
    "advertising, its plans, doubts and troubles (\"how do I get more customers\", \"should I raise the rate\", \"the cook has left\"); goods, a machine or workers wanted FOR it; offering their own skill or service to customers; "
    "putting a shop on ASKODOX.\n"
    "- \"me\" = their own life: home, family, food at home, health, study, travel, their own money and bills, a JOB for themselves, a helper or a repair person for the house, something to buy for themselves.\n"
    "- \"same\" = a greeting, a question about the world or the app, a short answer to your own question, words that go on with the matter of the talk.\n"
    "- \"ask\" = they have a business, the words fit that business AND their home alike, and neither the words, nor the talk, nor the kind of business says which (standing IN a business: \"I want a fridge\", "
    "\"a boy is needed for work\", \"25 kg rice\"). Then do nothing else: no search, no chat_card, action \"ask_side\", and the reply is ONE short question in their language with the business's own name: is this for that business or for "
    "themselves? It is a question for real doubt only: what such a business never uses (a saree, school fees) is \"me\", what only such a business uses is \"shop\". NEVER \"ask\" when they stand in Me: wanting something there is for themselves "
    "unless they say otherwise. Never ask it twice about one matter, never in the middle of a job, never about a question that is answered the same way for both.\n"
    "shop = the NUMBER of the business the words are about: the one they name (also half a name, a nickname, its kind: \"hotel\", \"the chicken shop\"), or the only one whose kind of work it is (tables and rooms are not a "
    "butcher's); else the one they stand in, or stood in last. 0 for \"me\" and \"same\". Say its name in the answer when they have more than one.\n"
    "said_for = \"shop\" or \"home\" only when their own words in this talk SAY who the wanted thing or person is for; else \"\".\n"
    "Asking them one more thing (which size, which budget) changes nothing: the side is still what they want. "
    "Wanting, needing, looking for something = BUYING, whatever their own business sells (then no shop card); sold, make the bill, came to the shop, my rate = their business's own work. "
    "ONE item with a quantity or a price and nothing in the words or in the talk so far that says whether they buy or sell it, from a person who has a business that could sell it: never guess and never search; ask only \"to buy or to "
    "sell?\" in their language, action \"ask_side\", no chat_card, with exactly two suggestions (to buy, to sell); the reply is that question and nothing else, never a word about rules. Their answer (\"to buy\") is "
    "about the item they named BEFORE it: go on with that item and its quantity, never ask which item it is. Two or more goods with counts said in a business are a sale. Someone with no business is buying.\n"
)


def of(store: Any, user: str) -> list[dict[str, Any]]:
    """Their businesses, own and where they work, as the app's list shows them: [{id, name, kinds, owner}]. Never raises."""
    if not user:
        return []
    try:
        from app.services.home_for_you import _living

        out = []
        for b in _living(store.my_businesses(user)):
            kinds = [str(n.get("en") or "") for n in ((b.get("kit") or {}).get("names") or [])[:3]] or [str(b.get("template") or "")]
            out.append({"id": str(b["id"]), "name": " ".join(str(b.get("name") or "").split())[:60], "kinds": [k for k in kinds if k], "owner": b.get("role") == "owner"})
        return out[:MOST]
    except Exception:  # noqa: BLE001 - the chat answers without it
        logger.exception("my_places: not read")
        return []


def _plain(text: Any) -> str:
    return " ".join(re.sub(r"[^\w\s\u0900-\u0dff\u200c\u200d]", " ", str(text or "")).casefold().split())


def asked_lately(places: Iterable[Mapping[str, Any]], history: Iterable[Mapping[str, Any]]) -> int:
    """How many of ASKODOX's answers ago it asked "for X, or for you?" (1 = the last one); 0 = not among the last three."""
    names = [n for p in places if (n := _plain(p["name"]))]
    said = [str(t.get("text") or "") for t in history or [] if str(t.get("role") or "") == "assistant"][-3:]
    return next((i for i, text in enumerate(reversed(said), 1) if "?" in text and len(text) <= 200 and any(n in _plain(text) for n in names)), 0)


def told(words: str, places: list[dict[str, Any]], history: Iterable[Mapping[str, Any]]) -> tuple[str, str] | None:
    """The whole message is a chip of that question: ('me', '') or ('shop', id)."""
    said = _plain(words)
    if not said or asked_lately(places, history) != 1:
        return None
    if said in {_plain(w) for w in FOR_ME.values()}:
        return "me", ""
    return next((("shop", p["id"]) for p in places if _plain(p["name"]) == said), None)


def facts(places: list[dict[str, Any]], in_view: str, *, standing: bool, answered: tuple[str, str] | None = None, may_ask: bool = True) -> str:
    """WHERE THEY STAND for this turn. ``standing`` = the app is in a business now (else on Me)."""
    if not places:
        return "WHERE THEY STAND: in Me. They have no business on ASKODOX (then side \"shop\" only for starting or registering one or offering their own work; never \"ask\").\n"
    number = next((i for i, p in enumerate(places, 1) if p["id"] == in_view), 0)
    lines = [f"{i} = {p['name']} [{', '.join(p['kinds']) or 'business'}]" + ("" if p["owner"] else ", they work there") for i, p in enumerate(places, 1)]
    now = f"in business {number or 1}" if standing else "in Me" + (f" (last business: {number})" if number else "")
    out = f"WHERE THEY STAND: {now}. THEIR BUSINESSES:\n" + "\n".join(lines) + "\n"
    if answered:
        whose = "for THEMSELVES (side \"me\")" if answered[0] == "me" else f"for {next(p['name'] for p in places if p['id'] == answered[1])} (side \"shop\")"
        return out + f"THEY HAVE JUST ANSWERED YOUR QUESTION: what they wanted before it is {whose}. Go on with that matter now, never ask this again.\n"
    return out if may_ask else out + "You have asked \"for which of them?\" a moment ago, or a job is going on: side \"ask\" is not allowed now.\n"


def of_answer(data: Mapping[str, Any], places: list[dict[str, Any]], in_view: str) -> str:
    """The business the answer is about ('' = none of theirs)."""
    if not places:
        return ""
    try:
        number = int(str(data.get("shop") or 0).strip() or 0)
    except (TypeError, ValueError):
        number = 0
    if 1 <= number <= len(places):
        return places[number - 1]["id"]
    return in_view if any(p["id"] == in_view for p in places) else places[0]["id"]


def moves(data: Mapping[str, Any], places: list[dict[str, Any]], in_view: str, *, standing: bool, answered: tuple[str, str] | None = None) -> tuple[str | None, str]:
    """(switch_mode, the business to stand in) with this answer; (None, '') = it stays."""
    side, action = str(data.get("side") or "").strip().lower(), str(data.get("action") or "").strip().lower()
    shop = of_answer(data, places, in_view)
    if answered:
        side, shop = answered[0], answered[1] or shop
    elif action == ASK or side in ("same", "ask"):
        return None, ""
    buys = action.startswith("search_") and not data.get("chat_card")
    if not side:
        side = "me" if buys else ""
    if side == "shop" and buys and not standing and not answered and str(data.get("said_for") or "").strip().lower() != "shop":
        return None, ""  # on Me and wanting to buy, nobody said for the shop ("washing machine 7kg under 20000", real model)
    if side == "me":
        return ("buyer", "") if standing else (None, "")
    if side != "shop":
        return None, ""
    return (None if standing else "seller"), (shop if shop and (not standing or shop != in_view) else "")


def question(data: Mapping[str, Any], places: list[dict[str, Any]], in_view: str, language: str) -> tuple[str, list[str]] | None:
    """The one question and its chips, when the AI is in real doubt (side "ask"); None = it did not ask that."""
    if str(data.get("side") or "").strip().lower() != "ask" or not places:
        return None
    lang, mine = str(language or "")[:2].lower(), of_answer(data, places, in_view)
    first = [p for p in places if p["id"] == mine]
    # Another business of theirs the question itself names stands there too.
    said = _plain(data.get("reply"))
    named = first + [p for p in places if p["id"] != mine and _plain(p["name"]) and _plain(p["name"]) in said]
    reply = " ".join(str(data.get("reply") or "").split())
    if not reply.endswith("?") or len(reply) > 200 or not any(_plain(p["name"]) in said for p in named):
        words = _ASKED.get(lang)
        if not words:
            return None if not reply.endswith("?") else (reply, [*[p["name"] for p in named], FOR_ME.get(lang, FOR_ME["en"])])
        reply = words.format(names=_OR[lang].join(p["name"] for p in named))
    return reply, [*[p["name"] for p in named][:3], FOR_ME.get(lang, FOR_ME["en"])]
