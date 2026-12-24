"""Should I keep this item? (owner 2026-12-24): facts from outside, sums in code, never a guessed number."""
from __future__ import annotations

import json
from types import SimpleNamespace

import pytest

from app.api.routes import in_app_assistant as route
from app.services import pos_menu_voice, stock_check as sc
from app.services.serper_web_search_provider import SerperWebSearchProvider
from app.services.web_search_chain import WebSearchChain

ASK = "స్టీల్ బాటిల్ పెట్టనా? మూడు వందల ఇరవై కి వస్తుంది"
READ = {"item": "స్టీల్ బాటిల్", "query": "steel water bottle 1 litre", "shop_kind": "grocery store", "place": "",
        "sell": {"qty": 1, "unit": "pc"},
        "cost": {"amount": 320, "qty": 1, "unit": "pc", "quote": "మూడు వందల ఇరవై కి"}, "own_price": None,
        "type": "normal", "online": True, "packed": False, "licence": "none", "licence_name": ""}
ROWS = [("A", 499, 1200), ("B", 549, 80), ("C", 489, 30), ("D", 529, 1200), ("Odd", 5000, 9000)]


class _Chain:
    last_error = False

    def __init__(self, rows=ROWS, web=()):
        self.asked, self.rows, self.web = [], rows, list(web)
        self.providers = [SimpleNamespace(shopping=self._shop)]

    def _shop(self, query, limit):
        self.asked.append(query)
        return [{"title": f"Steel bottle {s}", "price": f"₹{p:,}.00", "shop": s, "reviews": r,
                 "url": f"https://{s.lower()}.example/x"} for s, p, r in self.rows]

    def __call__(self, query, limit):
        self.asked.append(query)
        return self.web


def _writer(read=None, rows=ROWS, unit="pc", qty=1, names=None):
    def write(prompt, size=0):
        if prompt.startswith("Read what"):
            return json.dumps({**READ, **(read or {})}, ensure_ascii=False)
        if prompt.startswith("A shopkeeper"):
            return json.dumps({"items": names or []}, ensure_ascii=False)
        n = prompt.count("\nITEM ") + 1 if names else 1
        return json.dumps({"rows": [{"id": f"{i}-{j}", "price": p, "qty": qty, "unit": unit}
                                    for i in range(n) for j, (_s, p, _r) in enumerate(rows)]})
    return write


def _run(read=None, text=ASK, **kw):
    chain = kw.pop("chain", None) or _Chain(kw.get("rows", ROWS))
    return sc.run(_writer(read, **kw), text, chain=chain)


def test_good_item_outside_prices_and_the_sum():
    check = _run()
    assert check["market"]["shops"] == 4 and check["market"]["high"] == 549  # the odd ₹5,000 row is out
    assert check["market"]["reviews"] == 1200  # the highest one, never a sum
    assert (check["price"], check["left"], check["verdict"]) == (510, 190, "go")
    text = sc.render(check, "te")
    assert "[ok] **పెట్టొచ్చు**" in text and "₹190" in text and "5-10 మాత్రమే" in text and "GST" in text


@pytest.mark.parametrize("read, verdict", [
    ({"cost": {"amount": 480, "qty": 1, "unit": "pc", "quote": "మూడు వందల ఇరవై కి"}}, "no"),
    ({"own_price": {"amount": 900, "qty": 1, "unit": "pc", "quote": "పెట్టనా"}, "cost": {
        "amount": 505, "qty": 1, "unit": "pc", "quote": "మూడు వందల ఇరవై కి"}}, "no"),  # own high price never saves it
    ({"cost": {"amount": 320, "qty": 1, "unit": "dozen", "quote": "మూడు వందల ఇరవై కి"}}, "go"),
    ({"type": "sizes"}, "small"),
    ({"type": "spoils"}, "small"),
    ({"licence": "needed", "licence_name": "FSSAI"}, "small"),
    ({"cost": None}, "need_cost"),
    ({"cost": {"amount": 100, "qty": 1, "unit": "pc", "quote": "never said"}}, "need_cost"),
])
def test_verdicts(read, verdict):
    assert _run(read)["verdict"] == verdict


def test_staple_on_a_thin_margin_is_not_refused():
    cost = {"amount": 480, "qty": 1, "unit": "pc", "quote": "మూడు వందల ఇరవై కి"}
    assert _run({"type": "daily", "cost": cost})["verdict"] == "go"


def test_half_kilo_cost_against_one_kilo_packs():
    rows = [("A", 700, 900), ("B", 720, 10), ("C", 690, 10)]
    check = _run({"sell": {"qty": 1, "unit": "kg"}, "cost": {"amount": 320, "qty": 500, "unit": "g",
                  "quote": "మూడు వందల ఇరవై కి"}}, rows=rows, unit="kg")
    assert check["cost"] == 640 and check["left"] == 60 and check["verdict"] == "no"


def test_a_unit_that_does_not_match_is_said_not_used():
    check = _run({"cost": {"amount": 320, "qty": 1, "unit": "kg", "quote": "మూడు వందల ఇరవై కి"}})
    assert check["verdict"] == "need_cost" and check["unit_doubt"]
    assert sc.WORDS["te"]["unit"] in sc.render(check, "te")


def test_too_few_shops_or_a_made_up_price_gives_no_number():
    two = _run(rows=[("A", 499, 5), ("B", 510, 5), ("A", 505, 5)])
    assert two["verdict"] == "unknown" and "₹" not in sc.render(two, "te")
    made_up = sc.run(_writer(rows=[("A", 111, 1), ("B", 112, 1), ("C", 113, 1)]), ASK, chain=_Chain())
    assert made_up["verdict"] == "unknown"  # these prices stand in no row


def test_banned_goods_get_no_prices_and_no_add_chip():
    chain = _Chain()
    check = _run({"licence": "banned"}, chain=chain)
    assert check["verdict"] == "banned" and chain.asked == []
    assert not any("నా షాప్‌లో పెట్టు" in c for c in sc.chips(check, "te", seller=True))
    term = sc.run(_writer({"item": "x", "query": "Ganja leaves"}), ASK, chain=chain, prohibited=["ganja"])
    assert term["verdict"] == "banned" and chain.asked == []


def test_fresh_food_and_services_are_not_compared_online():
    chain = _Chain()
    check = _run({"online": False}, chain=chain)
    assert check["verdict"] == "local" and chain.asked == [] and "లోకల్ రేటు" in sc.render(check, "te")


def test_web_text_is_used_when_shopping_has_nothing():
    web = [{"title": f"Bottle at {s}", "snippet": f"Price ₹{p}", "host": s, "url": f"https://{s}/x"}
           for s, p in (("a.in", 500), ("b.in", 520), ("c.in", 510))]
    check = sc.run(_writer(rows=[("a", 500, 0), ("b", 520, 0), ("c", 510, 0)]), ASK, chain=_Chain([], web))
    assert check["market"]["usual"] == 510 and check["verdict"] == "small"  # buyers not seen = never a plain yes
    assert sc.WORDS["te"]["unseen"] in sc.render(check, "te")


def test_no_item_named_gives_items_with_their_own_prices():
    names = [{"item": f"వస్తువు {i}", "query": f"thing {i}", "type": "normal", "sell": {"qty": 1, "unit": "pc"}}
             for i in range(3)]
    check = sc.run(_writer({"item": ""}, names=names), "కొత్తగా ఏం పెట్టాలి?", chain=_Chain())
    assert check["verdict"] == "browse" and len(check["items"]) == 3
    assert sc.chips(check, "te")[0] == "వస్తువు 0 పెట్టనా?" and "₹510" in sc.render(check, "te")


@pytest.mark.parametrize("lang", ["te", "en"])
def test_chips_fit_the_app_and_the_add_chip_reads_as_an_item(lang):
    check = {**_run(), "item": "స్టీల్ వాటర్ బాటిల్ పెద్దది ఒక లీటర్ బ్లూ కలర్"}
    chips = sc.chips(check, lang, seller=True)
    assert 2 <= len(chips) <= 5 and all(len(c) <= 40 for c in chips) and len(set(chips)) == len(chips)
    item = pos_menu_voice.parse_menu(chips[0])[0]
    assert item["price_paise"] == 51000 and item["name"].startswith("స్టీల్")
    assert not any("నా షాప్‌లో" in c or "add to" in c for c in sc.chips(check, lang, seller=False))


def test_our_own_what_else_chips_always_run_the_check():
    from app.services import ai_choice

    for lang in ("te", "en"):
        for key in ("c_other", "c_small"):
            assert ai_choice.chosen_make({"action": "advise"}, sc.WORDS[lang][key]) == "stock_check"


def test_words_match_in_both_languages():
    assert sc.WORDS["te"].keys() == sc.WORDS["en"].keys()


def test_shopping_failure_never_pauses_search():
    def post(url, **kw):
        bad = url.endswith("/shopping")
        return SimpleNamespace(status_code=403 if bad else 200, text="no", json=lambda: {
            "organic": [{"title": "t", "link": "https://x.in/1", "snippet": "s"}]})
    p = SerperWebSearchProvider("k", http_post=post)
    assert p.shopping("steel bottle zz") == [] and len(p("steel bottle zz", 5)) == 1


def test_shopping_rows():
    seen = []

    def post(url, json=None, **kw):
        seen.append((url, json))
        return SimpleNamespace(status_code=200, json=lambda: {"shopping": [
            {"title": "Bottle", "source": "Shop", "price": "₹499.00", "rating": 4.1, "ratingCount": 12, "link": "https://s/1"},
            {"title": "No price"}]})
    rows = SerperWebSearchProvider("k", http_post=post).shopping("bottle rows test")
    assert rows == [{"title": "Bottle", "price": "₹499.00", "shop": "Shop", "rating": 4.1, "reviews": 12, "url": "https://s/1", "image": ""}]
    assert seen[0][0].endswith("/shopping") and seen[0][1]["gl"] == "in"


def _route(decision, chain, writer=None):
    service = SimpleNamespace(any_model=True, write_text=lambda p, max_tokens=0: (writer or _writer())(p))
    container = SimpleNamespace(web_search_chain=chain, google_maps_service=None)
    request = SimpleNamespace(headers={}, client=SimpleNamespace(host="stock-test"), url=SimpleNamespace(path="/"))
    payload = SimpleNamespace(history=[], message=ASK, location="", capabilities=["seller_mode"])
    return route._with_stock_check(request, container, service, decision, ASK, "te", payload)


def test_route_only_when_the_ai_chose_it_and_never_over_a_refusal():
    assert _route({"reply": "x"}, _Chain()) == {"reply": "x"}
    for extra in ({"action": "refuse"}, {"unsafe": "fraud"}):
        said = {"reply": "no", "make": "stock_check", **extra}
        assert _route(said, _Chain()) is said


def test_route_clears_the_deal_and_a_failed_look_says_so():
    said = {"reply": "చూస్తున్నాను", "make": "stock_check", "transactional": True, "chat_card": "skill",
            "entities": {"subject": "bottle"}, "search_subject": "bottle", "next_question": "?"}
    out = _route(said, WebSearchChain([_Chain().providers[0]]))
    assert "₹190" in out["reply"] and out["suggestions"][0].endswith("నా షాప్‌లో పెట్టు")
    assert (out["transactional"], out["chat_card"], out["entities"], out["search_subject"]) == (False, "", {}, None)
    assert _route(said, None)["reply"] == sc.WORDS["te"]["failed"]
