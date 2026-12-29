"""Stock check (owner 2026-12-24): "ఈ వస్తువు పెట్టనా?" -- is this item worth keeping in the shop?

ASKODOX has few users of its own, so the facts come from OUTSIDE: shopping prices and review counts of online shops,
shops of that kind nearby. The model only reads words (what the person said, which rows are the same item); every sum
and the verdict are worked out here. No number is guessed: too few same-item prices = said so.
Design (section 8 is binding): docs/designs/stock-check/design_draft.md."""
from __future__ import annotations

import json
import re
import statistics
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from typing import Any, Callable, Iterable
from app.services.ai_usage_meter import carry

MIN_SHOPS = 3
MAX_ITEMS = 4
CHIP_MAX = 40  # the app drops a longer chip (reply_suggestions.dart) and shows none when fewer than 2 are left
MANY, SOME = 500, 50
# How a kind of goods behaves: (under this % left = no, under this % = only a few pieces, the % to aim for when no cost was
# said). ``daily`` sells every day on a thin margin; ``spoils`` / ``sizes`` lose some pieces, so they are never a plain yes.
KINDS = {"daily": (0, 5, 8), "normal": (10, 20, 25), "spoils": (20, 101, 35), "sizes": (20, 101, 35)}
_UNITS = {"g": ("g", 1), "gm": ("g", 1), "gram": ("g", 1), "kg": ("g", 1000), "ml": ("ml", 1), "l": ("ml", 1000),
          "litre": ("ml", 1000), "liter": ("ml", 1000), "pc": ("pc", 1), "pcs": ("pc", 1), "piece": ("pc", 1),
          "dozen": ("pc", 12)}

_READ = """Read what a shopkeeper (or someone who will sell) asks. Return ONLY one JSON object:
{"item": "the item, short, in the person's own language and letters (any thing they name counts, also a general one like
 phone covers; '' only when they name none and ask what to sell)",
 "query": "English shopping search words for that item with its size", "shop_kind": "2-4 English words for their kind of
 shop, e.g. grocery store ('' if unknown)", "place": "their town / area if said, else ''",
 "sell": {"qty": number, "unit": "g|kg|ml|l|pc"},
 "cost": {"amount": number, "qty": number, "unit": "g|kg|ml|l|pc|dozen", "quote": "their exact words holding the cost"},
 "own_price": {"amount": number, "qty": number, "unit": "...", "quote": "their exact words holding the price"},
 "type": "daily (fast staple on a thin margin: rice, oil, sugar, milk, biscuits, recharge) | normal | spoils (fresh or
 cooked food, flowers) | sizes (clothes, shoes: sizes and fashion stay unsold)",
 "online": true if the SAME ready product is sold on Indian shopping sites, false for fresh / cooked / loose local food
 and for services, "packed": true if it comes in a packet with a printed MRP,
 "licence": "none | needed (medicines, liquor, tobacco, firecrackers, pesticides, seeds, gas ...) | banned (illegal to sell
 in India)", "licence_name": "the licence in the person's language, else ''"}
sell = the pack they would sell to a customer (one bottle = 1 pc, rice = 1 kg). cost = what THEY pay to buy it,
own_price = what a CUSTOMER would pay them.
A price at which the item COMES or is GIVEN to them is always the cost: "320 ki vastundi", "320 ki istunnaru", "290 ki isthe?",
"at 290?" = cost, own_price null. own_price only for words like "I will sell at 500", "500 ki ammutha". Use null for a number they did not say -- never work one out or guess. A newer number
replaces an older one. A short follow-up ("290 ki isthe?") is about the item talked about before.

THEIR SHOP (from their account): %(shop)s
PERSON: %(user)s
PHOTO FACTS: %(photo)s
CONVERSATION (latest last):
%(context)s
"""

_NAMES = """A shopkeeper in India asks what NEW items to keep. Shop: %(kind)s. Their words: %(user)s
From the web results below (and only sensible for that shop), name %(n)d different legal, ready-made items people buy now.
No medicines, liquor or tobacco. Return ONLY JSON: {"items": [{"item": "short name in %(language)s", "query": "English shopping
search words with the usual size", "type": "daily|normal|spoils|sizes", "sell": {"qty": 1, "unit": "pc"}}]}

WEB:
%(web)s
"""

_PICK = """For each item below pick the rows that sell the SAME kind of item (not a spare part, cover, used, or a different
thing). Read each picked row's price for the whole pack and what the pack holds. Skip a row whose price is an EMI, a "from"
price, a discount amount, a crossed-out MRP, or whose pack size is not clear.
Return ONLY JSON: {"rows": [{"id": "row id", "price": number copied from the row, "qty": number in the pack, "unit": "g|kg|ml|l|pc"}]}
For a thing sold by piece, qty = how many pieces are in the pack (a 1 litre bottle to drink from = 1 pc). Use the unit
the item is sold in.

%(rows)s
"""

WORDS: dict[str, dict[str, str]] = {
    "te": {
        "title": "పెట్టనా?", "outside": "బయట ఏం జరుగుతోంది", "usual": "ఆన్‌లైన్‌లో మామూలు ధర", "range": "తక్కువ – ఎక్కువ",
        "shops": "{n} వేర్వేరు షాపుల ధరలు చూశాను", "many": "ఆన్‌లైన్‌లో (దేశం మొత్తం) చాలా మంది కొంటున్నారు: {n}+ రివ్యూలు",
        "some": "ఆన్‌లైన్‌లో (దేశం మొత్తం) కొంతమంది కొంటున్నారు: {n} రివ్యూలు",
        "few": "ఆన్‌లైన్‌లో (దేశం మొత్తం) కొద్దిమందే కొన్నారు: {n} రివ్యూలు", "unseen": "ఎంతమంది కొంటున్నారో బయట కనిపించలేదు",
        "near": "మీ దగ్గర్లో ఇలాంటి షాపులు", "sum": "మీ లెక్క", "cost": "మీరు కొనే ధర", "price": "పెట్టగల ధర",
        "own": "మీరు చెప్పిన ధర", "left": "ఒక్కదానిపై మిగిలేది", "high": "మీరు చెప్పిన ధర బయటి ధర కంటే ఎక్కువ, కస్టమర్ బయట కొనొచ్చు.",
        "go": "పెట్టొచ్చు", "small": "ముందు కొద్దిగా తెచ్చి చూడండి", "no": "ఈ ధరకి వద్దు", "need_cost": "కొనే ధర మీద ఉంది",
        "unknown": "బయటి ధరలు సరిపడా దొరకలేదు", "local": "ఈరోజు లోకల్ రేటు చూసి నిర్ణయించండి",
        "why_go": "ధర, మిగిలేది రెండూ బాగున్నాయి. అయినా మొదట 5-10 మాత్రమే తెండి, అమ్ముడుపోతే పెంచండి.",
        "why_small": "2-3 మాత్రమే తెచ్చి, మీ కస్టమర్లు అడుగుతున్నారా చూడండి.",
        "why_spoils": "పాడైపోయేవి కూడా లెక్కలోకి వస్తాయి. రోజుకి అమ్ముడుపోయేంతే తెండి.",
        "why_sizes": "కొన్ని సైజులు మిగిలిపోతాయి. ముందు ఎక్కువ అడిగే సైజులే తెండి.",
        "why_no": "₹{max} లోపు ఇస్తే అడగండి, అప్పుడు మీకు మిగులుతుంది.",
        "why_need": "₹{max} లోపు దొరికితేనే బాగుంటుంది. మీకు ఎంతకి ఇస్తున్నారో చెప్పండి, మిగిలేది లెక్క చెప్తాను.",
        "why_unknown": "ఊహించి అంకె చెప్పను. బ్రాండ్, సైజు కూడా చెప్తే మళ్ళీ చూస్తాను.",
        "why_local": "ఇలాంటివి ఆన్‌లైన్‌లో సరిగ్గా పోల్చలేం. దగ్గర్లో రెండు షాపుల ఈరోజు రేటు అడగండి.",
        "unit": "మీరు చెప్పిన ధర ఎంత పరిమాణానికో అర్థం కాలేదు, అందుకే లెక్కలో కలపలేదు.",
        "licence": "ఇది అమ్మాలంటే ముందు లైసెన్స్ కావాలి", "banned": "ఇది అమ్మడం చట్టం ప్రకారం కుదరదు, కాబట్టి ధరలు చూడలేదు.",
        "mrp": "ప్యాకెట్ మీద ఉన్న MRP కంటే ఎక్కువకి అమ్మకూడదు.",
        "honest": "ఇవి ఈరోజు బయటి సైట్లలో కనిపించిన ధరలు. GST, రవాణా, అద్దె ఇందులో కలపలేదు.",
        "seen": "చూసిన చోట్లు", "browse": "మీ షాప్‌కి చూడదగ్గవి", "under": "₹{max} లోపు దొరికితే",
        "failed": "బయటి ధరలు ఇప్పుడు చూడలేకపోయాను. కాసేపటి తర్వాత మళ్ళీ అడగండి.",
        "c_add": "{item} ₹{price} నా షాప్‌లో పెట్టు", "c_less": "₹{cost} కి ఇస్తే పెట్టనా?", "c_ask": "{item} పెట్టనా?",
        "c_other": "ఇంకేం పెట్టొచ్చు?", "c_small": "తక్కువ ఖర్చుతో ఏం పెట్టొచ్చు?", "pc": "ఒక్కటి"},
    "en": {
        "title": "Worth keeping?", "outside": "What is happening outside", "usual": "Usual price online", "range": "Low – high",
        "shops": "Looked at prices in {n} different shops", "many": "Many people buy it online (whole country): {n}+ reviews",
        "some": "Some people buy it online (whole country): {n} reviews",
        "few": "Only a few bought it online (whole country): {n} reviews", "unseen": "Could not see how many people buy it",
        "near": "Shops like this near you", "sum": "Your sum", "cost": "You buy at", "price": "You can sell at",
        "own": "The price you said", "left": "Left on each", "high": "Your price is above the outside price, so a customer may buy elsewhere.",
        "go": "Worth keeping", "small": "Bring a few first", "no": "Not at this price", "need_cost": "Depends on your buying price",
        "unknown": "Not enough outside prices found", "local": "Check today's local rate first",
        "why_go": "The price and what is left both look good. Still, bring only 5-10 first and add more when they sell.",
        "why_small": "Bring only 2-3 and see whether your customers ask for it.",
        "why_spoils": "Some of it spoils. Bring only what sells in a day.",
        "why_sizes": "Some sizes stay unsold. Bring the most asked sizes first.",
        "why_no": "Ask for it under ₹{max}; then something is left for you.",
        "why_need": "Good only if you get it under ₹{max}. Tell me the price you are offered and I will work out what is left.",
        "why_unknown": "I will not guess a number. Tell me the brand and size and I will look again.",
        "why_local": "These cannot be compared fairly online. Ask two nearby shops for today's rate.",
        "unit": "I could not tell what quantity your price is for, so I left it out of the sum.",
        "licence": "You need a licence before selling this", "banned": "Selling this is against the law, so I did not look up prices.",
        "mrp": "Never sell above the MRP printed on the pack.",
        "honest": "These are prices seen on outside sites today. GST, transport and rent are not included.",
        "seen": "Seen at", "browse": "Worth a look for your shop", "under": "if you get it under ₹{max}",
        "failed": "I could not look at outside prices just now. Please ask again in a while.",
        "c_add": "{item} ₹{price} add to my shop", "c_less": "Worth keeping at ₹{cost}?", "c_ask": "Should I keep {item}?",
        "c_other": "What else can I keep?", "c_small": "What can I keep at low cost?", "pc": "1 piece"},
}


def words(language: str) -> dict[str, str]:
    return WORDS["te" if str(language or "").startswith("te") else "en"]


# ---------------------------------------------------------------- reading --
def _json(raw: Any) -> dict[str, Any]:
    text = str(raw or "")
    start, end = text.find("{"), text.rfind("}")
    try:
        data = json.loads(text[start:end + 1], strict=False) if 0 <= start < end else {}
    except ValueError:
        data = {}
    return data if isinstance(data, dict) else {}


def _s(value: Any, limit: int = 80) -> str:
    return " ".join(str(value or "").split())[:limit]


def _num(value: Any) -> float:
    try:
        number = float(str(value).replace(",", ""))
    except (TypeError, ValueError):
        return 0.0
    return number if 0 < number < 1e8 else 0.0


def _base(qty: Any, unit: Any) -> tuple[str, float] | None:
    """2 kg -> ("g", 2000); 1 dozen -> ("pc", 12); an unknown unit -> None."""
    known = _UNITS.get(str(unit or "").strip().lower().rstrip("."))
    amount = _num(qty)
    return (known[0], known[1] * amount) if known and amount else None


def _said(raw: Any, said: Iterable[str]) -> dict[str, Any] | None:
    """A number the person really said: the words it was read from must stand in their own messages."""
    if not isinstance(raw, dict) or not _num(raw.get("amount")):
        return None
    quote = _s(raw.get("quote"), 200).casefold()
    if not quote or not any(quote in " ".join(str(t or "").split()).casefold() for t in said):
        return None
    return {"amount": _num(raw["amount"]), "base": _base(raw.get("qty") or 1, raw.get("unit"))}


def _for_pack(money: dict[str, Any] | None, sell: tuple[str, float]) -> float | None:
    if not money or not money["base"] or money["base"][0] != sell[0]:
        return None
    return money["amount"] / money["base"][1] * sell[1]


# ----------------------------------------------------------- outside facts --
def _shopping(chain: Any, query: str) -> list[dict[str, Any]]:
    """Shopping rows; when there are none, web results (their text holds the prices, no review counts)."""
    if chain is None or not query:
        return []
    for provider in getattr(chain, "providers", []) or []:
        look = getattr(provider, "shopping", None)
        if callable(look):
            try:
                rows = look(query, 20) or []
            except Exception:  # noqa: BLE001
                rows = []
            if rows:
                return rows
    try:
        found = chain(f"{query} price India", 10) or []
    except Exception:  # noqa: BLE001
        return []
    return [{"title": _s(f"{r.get('title')} {r.get('snippet')}", 300), "price": "", "shop": r.get("host") or "",
             "reviews": None, "url": r.get("url") or ""} for r in found if re.search(r"₹|\brs\b|inr", _s(
                 f"{r.get('title')} {r.get('snippet')}", 300), re.IGNORECASE)]


def _numbers(text: str) -> set[float]:
    return {float(n.replace(",", "")) for n in re.findall(r"\d[\d,]*(?:\.\d+)?", text) if n.replace(",", "")}


def _pick(writer: Callable[..., Any], wanted: list[dict[str, Any]], found: list[list[dict[str, Any]]]) -> list[list[dict]]:
    """The rows that are the same item, each with its price for ONE unit (g / ml / pc)."""
    lines, by_id = [], {}
    for i, (item, rows) in enumerate(zip(wanted, found)):
        lines.append(f"ITEM {i}: {item['query']} (sold by {item['sell'][0]})")
        for j, row in enumerate(rows[:20]):
            by_id[f"{i}-{j}"] = (i, row)
            lines.append(f"{i}-{j}: {_s(row['title'], 220)} | {row['price']} | {_s(row['shop'], 40)}")
    out: list[list[dict]] = [[] for _ in wanted]
    if not by_id:
        return out
    answer = _json(writer(_PICK % {"rows": "\n".join(lines)}, 3000))
    for picked in answer.get("rows") or []:
        if not isinstance(picked, dict) or str(picked.get("id")) not in by_id:
            continue
        i, row = by_id.pop(str(picked["id"]))
        price, pack = _num(picked.get("price")), _base(picked.get("qty") or 1, picked.get("unit"))
        if not price or not pack or pack[0] != wanted[i]["sell"][0]:
            continue
        if price not in _numbers(f"{row['title']} {row['price']}"):
            continue  # a price that is not written in its own row is never used
        out[i].append({"each": price / pack[1], "shop": _s(row["shop"], 40), "reviews": int(_num(row.get("reviews"))),
                       "url": row.get("url") or ""})
    return out


def market(rows: list[dict[str, Any]], pack: float) -> dict[str, Any] | None:
    """Usual price, range and buyers from the picked rows; None with fewer than MIN_SHOPS shops left."""
    if not rows:
        return None
    middle = statistics.median(r["each"] for r in rows)
    kept = [r for r in rows if 0.4 * middle <= r["each"] <= 2.5 * middle]
    shops = {r["shop"].casefold() for r in kept if r["shop"]}
    if len(shops) < MIN_SHOPS:
        return None
    each = [r["each"] * pack for r in kept]
    links, seen = [], set()
    for r in kept:
        if r["url"].startswith("https://") and r["shop"].casefold() not in seen:
            seen.add(r["shop"].casefold())
            links.append((r["shop"], r["url"]))
    return {"usual": statistics.median(each), "low": min(each), "high": max(each), "shops": len(shops),
            "reviews": max(r["reviews"] for r in kept), "links": links[:3]}


def _floor(price: float) -> int:
    """Rounded DOWN to a usual price step, never under 1."""
    step = 1 if price < 100 else 5 if price < 1000 else 10
    return max(1, int(price // step) * step)


def buyers(reviews: int) -> str:
    return "many" if reviews >= MANY else "some" if reviews >= SOME else "few" if reviews > 0 else "unseen"


def judge(kind: str, price: float, cost: float | None, seen: str, licence: bool = False) -> tuple[str, float | None]:
    """(verdict, percent left). The model never decides this."""
    low, thin, _aim = KINDS[kind]
    if cost is None:
        return "need_cost", None
    left = (price - cost) / price * 100
    if left <= 0 or left < low:
        return "no", left
    if licence or left < thin or seen not in ("many", "some"):
        return "small", left
    return "go", left


# ------------------------------------------------------------------- run --
def _item(raw: dict[str, Any]) -> dict[str, Any]:
    sell = raw.get("sell") if isinstance(raw.get("sell"), dict) else {}
    kind = _s(raw.get("type")).lower().split(" ")[0]
    return {"item": _s(raw.get("item"), 60), "query": _s(raw.get("query"), 100), "kind": kind if kind in KINDS else "normal",
            "sell": _base(sell.get("qty") or 1, sell.get("unit")) or ("pc", 1.0)}


def _banned(texts: Iterable[str], prohibited: Iterable[str]) -> bool:
    from app.services import listing_quality

    return any(r.startswith("prohibited") for text in texts for r in listing_quality.content_reasons(text, prohibited))


def _near(maps: Any, kind: str, place: str) -> int:
    from app.services import idea_check

    return len(idea_check.nearby(maps, kind, place))


def run(writer: Callable[..., Any], user_text: str, *, language: str = "te", context: str = "", said: Iterable[str] = (),
        photo: str = "", location: str = "", own_shop: str = "", chain: Any = None, maps: Any = None, prohibited: Iterable[str] = (),
        stage: Callable[[], Any] = lambda: None) -> dict[str, Any] | None:
    """The whole check, or None when nothing could be read or looked up."""
    said, prohibited = [user_text, *said], list(prohibited)
    facts = _json(writer(_READ % {"user": str(user_text or "")[:1500], "photo": str(photo or "-")[:1500], "shop": own_shop or "-",
                                  "context": str(context or "")[-2500:]}, 900))
    if not facts:
        return None
    item = _item(facts)
    if not item["item"]:
        return _browse(writer, str(user_text or ""), _s(facts.get("shop_kind"), 60) or own_shop, language, chain, prohibited, stage)
    out: dict[str, Any] = {**item, "packed": facts.get("packed") is True, "licence": "", "near": 0, "market": None,
                           "cost": None, "own": None, "price": None, "left": None, "max_cost": None, "unit_doubt": False}
    licence = _s(facts.get("licence")).lower()
    if licence.startswith("banned") or _banned([item["item"], item["query"]], prohibited):
        return {**out, "verdict": "banned"}
    if licence.startswith("needed"):
        out["licence"] = _s(facts.get("licence_name"), 60) or "-"
    cost, own = _said(facts.get("cost"), said), _said(facts.get("own_price"), said)
    out["cost"], out["own"] = _for_pack(cost, item["sell"]), _for_pack(own, item["sell"])
    out["unit_doubt"] = bool((cost and out["cost"] is None) or (own and out["own"] is None))
    place = _s(facts.get("place"), 60) or _s(location, 60)
    if place and _s(facts.get("shop_kind")):
        out["near"] = _near(maps, _s(facts.get("shop_kind"), 60), place)
    aim = KINDS[item["kind"]][2]
    if facts.get("online") is False:
        price = out["own"]
        if price and out["cost"] is not None:
            out["left"], out["price"] = price - out["cost"], price
            if out["left"] <= 0:
                return {**out, "verdict": "no", "max_cost": _floor(price * (100 - aim) / 100)}
        return {**out, "verdict": "local"}
    stage()
    rows = _shopping(chain, item["query"])
    if not rows and (chain is None or getattr(chain, "last_error", False)):
        return None  # the look itself failed: never shown as "no such prices"
    stage()
    out["market"] = seen = market(_pick(writer, [item], [rows])[0], item["sell"][1])
    if seen is None:
        return {**out, "verdict": "unknown"}
    price = _floor(seen["usual"])
    if out["own"]:
        price = min(price, out["own"])  # nobody pays more here than the usual price outside
    verdict, _percent = judge(item["kind"], price, out["cost"], buyers(seen["reviews"]), bool(out["licence"]))
    return {**out, "price": price, "verdict": verdict, "max_cost": _floor(price * (100 - aim) / 100),
            "left": None if out["cost"] is None else price - out["cost"]}


def _browse(writer: Callable[..., Any], user_text: str, kind: str, language: str, chain: Any, prohibited: list[str],
            stage: Callable[[], Any]) -> dict[str, Any] | None:
    """No item named: what sells outside for this kind of shop, each with its real prices."""
    if chain is None:
        return None
    stage()
    year = datetime.now(timezone.utc).year
    try:
        web = chain(f"best selling {kind or 'small shop'} products India {year}", 8) or []
    except Exception:  # noqa: BLE001
        web = []
    named = _json(writer(_NAMES % {
        "kind": kind or "not said", "user": user_text[:500], "n": MAX_ITEMS,
        "language": "Telugu" if language.startswith("te") else "the person's language",
        "web": "\n".join(f"- {_s(r.get('title'), 120)}: {_s(r.get('snippet'), 200)}" for r in web) or "-"}, 900))
    items = [_item(r) for r in named.get("items") or [] if isinstance(r, dict)]
    items = [i for i in items if i["item"] and i["query"] and not _banned([i["item"], i["query"]], prohibited)][:MAX_ITEMS]
    if not items:
        return None
    stage()
    with ThreadPoolExecutor(max_workers=MAX_ITEMS) as pool:
        found = list(pool.map(carry(lambda i: _shopping(chain, i["query"])), items))
    stage()
    rows = []
    for item, picked in zip(items, _pick(writer, items, found)):
        seen = market(picked, item["sell"][1])
        if seen:
            price = _floor(seen["usual"])
            rows.append({**item, "market": seen, "price": price,
                         "max_cost": _floor(price * (100 - KINDS[item["kind"]][2]) / 100)})
    if not rows:
        return None
    rows.sort(key=lambda r: -r["market"]["reviews"])
    return {"verdict": "browse", "items": rows}


# ------------------------------------------------------------------ words --
def _rs(value: float) -> str:
    text = f"{abs(value):,.2f}".removesuffix(".00")
    return ("-" if value < 0 else "") + "₹" + text


def _pack(sell: tuple[str, float], t: dict[str, str]) -> str:
    unit, qty = sell
    if unit == "pc":
        return t["pc"] if qty == 1 else f"{qty:g} pcs"
    return f"{qty / 1000:g} {'kg' if unit == 'g' else 'L'}" if qty >= 1000 else f"{qty:g} {unit}"


def _buyers_line(seen: dict[str, Any], t: dict[str, str]) -> str:
    return t[buyers(seen["reviews"])].format(n=f"{seen['reviews']:,}")


def render(check: dict[str, Any], language: str) -> str:
    """Chat text the app already draws: headings, points, a meaning tag. Every figure is from outside or their own."""
    t = words(language)
    verdict = check["verdict"]
    if verdict == "banned":
        return f"[risk] **{check['item']}:** {t['banned']}"
    if verdict == "browse":
        lines = [f"## {t['browse']}"]
        for row in check["items"]:
            lines += [f"**{row['item']}** ({_pack(row['sell'], t)}): {_rs(row['price'])}, "
                      + t["under"].format(max=f"{row['max_cost']:,}"), f"- {_buyers_line(row['market'], t)}"]
        return "\n".join([*lines, "", t["why_small"], t["honest"]])
    seen = check["market"]
    tag = {"go": "[ok]", "no": "[risk]"}.get(verdict, "[caution]")
    limit = f"{check['max_cost']:,}" if check["max_cost"] else ""
    why = {"go": t["why_go"], "no": t["why_no"].format(max=limit), "need_cost": t["why_need"].format(max=limit),
           "unknown": t["why_unknown"], "local": t["why_local"]}.get(verdict) or t.get(
               f"why_{check['kind']}", t["why_small"])
    lines = [f"## {check['item']} ({_pack(check['sell'], t)}) {t['title']}"]
    if check["licence"]:
        lines.append(f"[caution] **{t['licence']}**" + (f": {check['licence']}" if check["licence"] != "-" else ""))
    lines.append(f"{tag} **{t[verdict]}** — {why}")
    if check["price"] and check["cost"] is not None:
        lines += ["", f"## {t['sum']}", f"- {t['cost']}: {_rs(check['cost'])}", f"- {t['price']}: {_rs(check['price'])}",
                  f"- **{t['left']}: {_rs(check['left'])}**"]
    elif check["price"]:
        lines.append(f"- {t['price']}: {_rs(check['price'])}")
    if check["unit_doubt"]:
        lines.append(t["unit"])
    if seen:
        lines += ["", f"## {t['outside']}", f"- {t['usual']}: {_rs(seen['usual'])}",
                  f"- {t['range']}: {_rs(seen['low'])} – {_rs(seen['high'])}", f"- {_buyers_line(seen, t)}",
                  f"- {t['shops'].format(n=seen['shops'])}"]
        if check["own"] and check["own"] > seen["usual"]:
            lines.append(f"{t['own']}: {_rs(check['own'])}. {t['high']}")
    if check["near"]:
        lines.append(f"- {t['near']}: {check['near']}{'+' if check['near'] >= 10 else ''}")
    if seen and seen["links"]:
        lines.append(f"{t['seen']}: " + ", ".join(f"[{name}]({url})" for name, url in seen["links"]))
    if check["packed"]:
        lines.append(t["mrp"])
    if seen:
        lines += ["", t["honest"]]
    return "\n".join(lines)


def _chip(template: str, item: str = "", **values: Any) -> str:
    """A chip the app will really show: the item name is cut at a word when the whole text is too long."""
    room = CHIP_MAX - len(template.format(item="", **values))
    while len(item) > room and " " in item:
        item = item.rsplit(" ", 1)[0]
    return template.format(item=item[:max(room, 0)].strip(), **values)


def chips(check: dict[str, Any], language: str, *, seller: bool = False) -> list[str]:
    t = words(language)
    verdict = check["verdict"]
    if verdict == "browse":
        out = [_chip(t["c_ask"], row["item"]) for row in check["items"]]
        return [*out, t["c_small"]][:5]
    out = []
    if seller and verdict in ("go", "small") and not check["licence"]:
        out.append(_chip(t["c_add"], check["item"], price=f"{check['price']:.2f}".removesuffix(".00")))
    if verdict in ("go", "small", "no") and check["cost"]:
        ask = min(check["cost"] * 0.9, check["max_cost"] or check["cost"]) if verdict == "no" else check["cost"] * 0.9
        out.append(_chip(t["c_less"], cost=_floor(ask)))
    return [*out, t["c_other"], t["c_small"]]
