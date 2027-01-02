"""One name on top: Me, or one of my businesses (owner 2027-01-02, docs/designs/one-name-on-top/).

He chose Amaravathi Grand on the three lines and the app still said "Me": the shop was chosen in one place, the side in two others. Now there is ONE
thing, a PLACE. And it moves by itself with whatever is said about a business, never with one sentence: the AI gets the person's own businesses as
facts and says with every answer whose matter it is (``side``, ``shop``), who they said it is for (``said_for``) and who could use such a thing (``shop_use``,
``home_use``). No word list decides anything here. Code only draws the line: a business or a "for whom" counts only with the person's own words behind it, and
standing in a business, something that serves it and the home alike, nobody said for which = ONE question with the name (real runs: the AI itself asked it for
a fridge and forgot it for a TV, an AC and a plumber).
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
          "gu": "મારા માટે", "pa": "ਮੇਰੇ ਲਈ", "or": "ମୋ ପାଇଁ", "ur": "میرے لیے"}
_ASKED = {
    "te": "ఇది {name} కోసమా, మీ కోసమా?", "hi": "यह {name} के लिए है या आपके लिए?", "en": "Is this for {name}, or for you?",
    "ta": "இது {name} கடைக்கா, உங்களுக்கா?", "kn": "ಇದು {name} ಅಂಗಡಿಗಾ, ನಿಮಗಾ?", "ml": "ഇത് {name} കടയ്ക്കാണോ, നിങ്ങൾക്കാണോ?", "mr": "हे {name} साठी आहे की तुमच्यासाठी?",
    "bn": "এটা {name} দোকানের জন্য, না আপনার জন্য?", "gu": "આ {name} માટે છે કે તમારા માટે?", "pa": "ਇਹ {name} ਲਈ ਹੈ ਜਾਂ ਤੁਹਾਡੇ ਲਈ?", "or": "ଏହା {name} ପାଇଁ ନା ଆପଣଙ୍କ ପାଇଁ?",
    "ur": "یہ {name} کے لیے ہے یا آپ کے لیے؟",
}
_Q = ("?", "؟", "|")

RULES = (
    "WHOSE MATTER IT IS: this person is one human with one app: their own life (\"Me\") and each of the businesses named under WHERE THEY STAND. The app stands in one of these places and goes by itself to "
    "the place their words belong to; nobody chooses it. This wins over every other line, above or below, about the sides and about what a bare item means: never write that something opens or is easier "
    "somewhere else, never ask them to switch. Do the work in this same answer. ALWAYS return seven more keys in the JSON: \"points\", \"shop\", \"shop_use\", \"home_use\", \"for_words\", \"said_for\" and \"side\".\n"
    "side = whose matter THIS message is, by meaning, in any language, letters or spelling:\n"
    "- \"shop\" = ANYTHING about one of their businesses, whatever it is: what was sold, a bill, dues, stock, rates, staff, orders, tables, bookings, machines, rent, licences, tax, its customers, competition, "
    "advertising, its plans, doubts and troubles (\"how do I get more customers\", \"should I raise the rate\", \"the cook has left\"); goods, a machine or workers wanted FOR it; offering their own skill or service to customers; "
    "putting a shop on ASKODOX.\n"
    "- \"me\" = their own life: home, family, food at home, health, study, travel, their own money and bills, a JOB for themselves, a helper or a repair person for the house, something to buy for themselves.\n"
    "- \"same\" = a greeting, a question about the world or the app, a short answer to your own question, words that go on with the matter of the talk.\n"
    "points = the one or two words of THIS message, copied exactly as they wrote them, that point to ONE of their businesses and not to the others: its name (also half of it, misspelt, in other letters), its kind (\"hotel\", \"chicken shop\"), "
    "or a thing only that kind of business has (tables, rooms, kitchen, cook, biryani = the eating place; live birds, skinless, cutting = the butcher). \"\" when there are none: most messages have none, the app knows where they stand.\n"
    "shop = the NUMBER of the business those words point to; 0 when points is \"\". When they have more than one, say its name in the answer.\n"
    "When they want to buy, find, order or hire something, look at the THING alone and forget who asks: shop_use = true when any shop or hotel in the country also buys or calls for such a thing (an AC, a TV, a fridge, a fan, a light, a chair, a "
    "vehicle, rice, a plumber, an electrician, a cleaner, a helper, a commercial stove), false only when none ever would (a saree, a bus ticket, school fees, a phone for themselves, a job for themselves). home_use = true when a home or a family also "
    "buys or calls for it, false only when none ever would (a commercial stove, 50 kg of live birds). Both true is normal. Both false when they want nothing.\n"
    "for_words = the exact words of theirs in this talk that NAME who the wanted thing is for (\"for my hotel\", \"intlo ki\", \"మా అమ్మాయికి\"); \"I want\", \"kavali\" name nobody. \"\" when they have not said it: most do not. said_for = \"shop\" or \"home\", "
    "what those words say; \"\" when for_words is \"\". When nobody said it and it serves both, the app asks them once itself: never ask that yourself.\n"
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
    """How many of ASKODOX's answers ago it asked "for X, or for you?" (1 = the last one); 0 = not in the talk the app sends (about six answers)."""
    names = [n for p in places if (n := _plain(p["name"]))]
    said = [str(t.get("text") or "") for t in history or [] if str(t.get("role") or "") == "assistant"][-6:]
    return next((i for i, text in enumerate(reversed(said), 1) if any(q in text for q in _Q) and len(text) <= 200 and any(n in _plain(text) for n in names)), 0)


def told(words: str, places: list[dict[str, Any]], history: Iterable[Mapping[str, Any]]) -> tuple[str, str] | None:
    """The whole message is a chip of that question: ('me', '') or ('shop', id)."""
    said = _plain(words)
    if not said or asked_lately(places, history) != 1:
        return None
    if said in {_plain(w) for w in FOR_ME.values()}:
        return "me", ""
    return next((("shop", p["id"]) for p in places if _plain(p["name"]) == said), None)


def facts(places: list[dict[str, Any]], in_view: str, *, standing: bool, answered: tuple[str, str] | None = None) -> str:
    """WHERE THEY STAND for this turn. ``standing`` = the app is in a business now (else on Me)."""
    if not places:
        return "WHERE THEY STAND: in Me. They have no business on ASKODOX (then side \"shop\" only for starting or registering one, or offering their own work).\n"
    number = next((i for i, p in enumerate(places, 1) if p["id"] == in_view), 0)
    lines = [f"{i} = {p['name']} [{', '.join(p['kinds']) or 'business'}]" + ("" if p["owner"] else ", they work there") for i, p in enumerate(places, 1)]
    now = f"in business {number or 1}" if standing else "in Me" + (f" (last business: {number})" if number else "")
    out = f"WHERE THEY STAND: {now}. THEIR BUSINESSES:\n" + "\n".join(lines) + "\n"
    if answered:
        whose = "for THEMSELVES (side \"me\")" if answered[0] == "me" else f"for {next(p['name'] for p in places if p['id'] == answered[1])} (side \"shop\")"
        return out + f"THEY HAVE JUST ANSWERED YOUR QUESTION: what they wanted before it is {whose}. Go on with that matter now, never ask this again.\n"
    return out


def _stands(quote: Any, words: str) -> bool:
    """The quote is in their words; its ending may differ ("మటన్ షాప్" for "మటన్ షాపులో")."""
    said = [w.replace("\u200c", "") for w in _plain(words).split()]
    for part in (p.replace("\u200c", "") for p in _plain(quote).split()):
        need = max(3, round(len(part) * 0.7))
        if any(part == w or (len(part) >= 3 and w[:need] == part[:need]) for w in said):
            return True
    return False


def proven(data: Mapping[str, Any], words: str, talk: str = "") -> dict[str, Any]:
    """A business and a "for whom" count only with the person's own words behind them (real model: inside the hotel "a stove for the kitchen" and "make a
    Sunday offer" came back as the chicken shop, a bare "I want to buy a TV" as for the home)."""
    out = dict(data)
    if not _stands(data.get("points"), words):
        out["shop"] = 0
    if not _stands(data.get("for_words"), f"{talk} {words}"):
        out["said_for"] = ""
    return out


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


def _word(data: Mapping[str, Any], key: str) -> str:
    return str(data.get(key) or "").strip().lower()


def wants(data: Mapping[str, Any]) -> bool:
    """They want to buy, find or hire something, and no card of a business does it."""
    action = _word(data, "action")
    return not data.get("chat_card") and (action.startswith(("search_", "find_", "clarify", "order", "book", "hire", "buy", "ask_")) or bool(data.get("transactional")))


def whose(data: Mapping[str, Any], *, standing: bool) -> str:
    """me / shop / '' (stays), from what the AI heard. What they SAY it is for wins over what it took the matter for."""
    side, said_for = _word(data, "side"), _word(data, "said_for")
    if side in ("me", "shop") and wants(data) and said_for in ("shop", "home"):
        return "shop" if said_for == "shop" else "me"
    if side == "shop" and not standing and _word(data, "action").startswith("search_"):
        return ""  # on Me and looking for something to buy, nobody said for the shop ("washing machine 7kg under 20000", "1 kg chicken kavali", real model)
    if not side and wants(data) and _word(data, "action").startswith("search_"):
        return "me"
    return side if side in ("me", "shop") else ""


def moves(data: Mapping[str, Any], places: list[dict[str, Any]], in_view: str, *, standing: bool, answered: tuple[str, str] | None = None) -> tuple[str | None, str]:
    """(switch_mode, the business to stand in) with this answer; (None, '') = it stays."""
    shop, side = of_answer(data, places, in_view), whose(data, standing=standing)
    if answered:
        side, shop = answered[0], answered[1] or shop
    elif _word(data, "action") == ASK:
        return None, ""
    if side == "me":
        return ("buyer", "") if standing else (None, "")
    if side != "shop":
        return None, ""
    return (None if standing else "seller"), (shop if shop and (not standing or shop != in_view) else "")


def in_doubt(data: Mapping[str, Any], places: list[dict[str, Any]], *, standing: bool, first: bool = False) -> bool:
    """Standing in a business they want something that serves it and their home alike, and nobody said for which. ``first`` = nothing was said before it."""
    both = all(_word(data, key) == "true" for key in ("shop_use", "home_use"))
    return (bool(places) and standing and both and wants(data) and _word(data, "action") != ASK and not _word(data, "said_for")
            and _word(data, "side") in ("me", "shop", "ask", *(("same",) if first else ())))


def question(data: Mapping[str, Any], places: list[dict[str, Any]], in_view: str, language: str) -> tuple[str, list[str]]:
    """The one question and its chips: the business they stand in (or the one the words point to), and for me."""
    lang = str(language or "")[:2].lower()
    lang = lang if lang in _ASKED else "en"
    name = next(p["name"] for p in places if p["id"] == of_answer(data, places, in_view))
    return _ASKED[lang].format(name=name), [name, FOR_ME[lang]]
