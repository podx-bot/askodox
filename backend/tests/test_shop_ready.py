"""The shop-ready agent (owner 2027-01-01): a kind of shop -> its items, rates, details and questions, all in with one yes."""
import json
import re
from datetime import datetime, timezone

import pytest

from app.services import business_kit, catalogue_templates, item_page, kit_items, shop_autosetup, shop_ready
from app.services.pos_store import PosError, PosStore
from app.services.shop_follows import ShopFollows

OWNER, OTHER = "app-phone-9400000311", "app-phone-9400000312"


def _model(asked=None, rupees=250, details=None):
    """Answers every item it is asked about, as the real model would: some answers wrong on purpose."""
    def write(prompt, size):
        if asked is not None:
            asked.append(prompt)
        rows = re.findall(r"^(\d+) \| (.+?) \| (.+)$", prompt, re.M)
        return "Here: " + json.dumps({"items": [{"n": int(n), "price": rupees, "details": details or {
            "cut": "curry cut", "skin": "Skinless", "brand": "Made up", "freshness": "Magic"}} for n, _, _ in rows]})
    return write


@pytest.fixture()
def store(tmp_path):
    return PosStore(str(tmp_path / "pos.db"), clock=lambda: datetime(2027, 1, 1, 6, 0, tzinfo=timezone.utc))


def _shop(store, sub, user=OWNER, **more):
    return shop_autosetup.create(store, ShopFollows(store.db_path), user, {"name": "Test shop", "subcategory": sub, "state_code": "37", **more})["id"]


def _ready(store, shop, monkeypatch, writer, user=OWNER, search=None):
    """The thread's work done at once."""
    monkeypatch.setattr(shop_ready.ShopReady, "_start", staticmethod(lambda work: work()))
    agent = shop_ready.ShopReady(store, writer, search)
    agent.look(shop, user)
    return agent, agent.look(shop, user)


def test_a_chicken_shop_is_ready_with_one_yes(store, monkeypatch):
    shop = _shop(store, "chicken")
    agent, seen = _ready(store, shop, monkeypatch, _model(), search=lambda q, n: [{"title": "Chicken", "snippet": "curry cut Rs 240 a kilo"}])
    assert seen["state"] == "ready" and seen["new"] >= 5
    first = seen["items"][0]
    assert first["price_paise"] == 25_000 and first["from"] == "web" and first["unit"] == "kg"
    assert "brand" not in first["details"] and "freshness" not in first["details"] and first["details"]["skin"] == "Skinless"
    assert [q["id"] for q in first["questions"]] == ["cut"] and "cut" not in first["details"]  # the buyer chooses it: no fixed fact beside it
    with store._connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM pos_products WHERE business_id = ?", (shop,)).fetchone()[0] == 0  # nothing before the yes
    body = {"items": [{"key": i["key"], "price_paise": i["price_paise"]} for i in seen["items"]]}
    body["items"][0]["price_paise"] = 26_000  # he changed one
    out = agent.put(shop, OWNER, body)
    assert len(out["added"]) == seen["new"] and not out["left"]
    items = {p["name"]: p for p in store.products(shop, OWNER)}
    assert items[first["name"]]["price_paise"] == 26_000
    page = item_page.setup(store, shop, OWNER, items[first["name"]]["id"])
    assert [g["id"] for g in page["choices"]] == ["cut"] and not any(o["add_paise"] for g in page["choices"] for o in g["options"])
    again = agent.put(shop, OWNER, body)  # the same yes twice
    assert not again["added"] and len(store.products(shop, OWNER)) == len(items)


def test_every_kind_of_shop_gets_its_list(store, monkeypatch):
    kinds = [k for k in kit_items._table() if business_kit.sub(k)]
    assert len(kinds) > 200
    agent = shop_ready.ShopReady(store, _model())
    empty = []
    for sub in kinds:
        shop = _shop(store, sub)
        _, seen = _ready(store, shop, monkeypatch, _model())
        if not seen["items"]:
            empty.append(sub)
            continue
        asks = agent._way(sub) in shop_ready.ASK_WAYS
        for i in seen["items"]:
            assert i["ask_price"] == asks and (i["price_paise"] == 0) == asks, (sub, i)
            assert not {q["id"] for q in i["questions"]} - shop_ready.FREE_QUESTIONS and set(i["details"]) <= shop_ready.FACTS
        out = agent.put(shop, OWNER, {"items": [{"key": i["key"], "price_paise": i["price_paise"]} for i in seen["items"][:2]]})
        assert len(out["added"]) == len(seen["items"][:2]) and not out["left"], (sub, out["left"][:3])
    assert not empty


def test_what_the_owner_wrote_stays_and_only_what_is_empty_is_filled(store, monkeypatch):
    shop = _shop(store, "chicken")
    mine = store.add_product(shop, OWNER, {"name": "Dressed chicken", "unit": "kg", "price_paise": 24_000})["id"]
    zero = store.add_product(shop, OWNER, {"name": "Broiler chicken", "unit": "kg", "price_paise": 0})["id"]
    agent, seen = _ready(store, shop, monkeypatch, _model())
    by = {i["product_id"]: i for i in seen["items"] if i["product_id"]}
    assert by[mine]["price_paise"] == 0 and by[mine]["price_now"] == 24_000 and by[mine]["details"]
    assert by[zero]["price_paise"] == 25_000
    agent.put(shop, OWNER, {"items": [{"key": by[mine]["key"], "price_paise": 99_000}, {"key": by[zero]["key"], "price_paise": 25_000}]})
    rows = {p["id"]: p for p in store.products(shop, OWNER)}
    assert rows[mine]["price_paise"] == 24_000 and rows[zero]["price_paise"] == 25_000
    assert not [i for i in agent.look(shop, OWNER)["items"] if i["product_id"]]


def test_the_next_shop_of_that_kind_costs_nothing_and_another_state_is_asked_again(store, monkeypatch):
    asked = []
    _ready(store, _shop(store, "tiffin"), monkeypatch, _model(asked))
    first = len(asked)
    _, seen = _ready(store, _shop(store, "tiffin", OTHER), monkeypatch, _model(asked), user=OTHER)
    assert first >= 1 and len(asked) == first and seen["state"] == "ready" and "Andhra Pradesh" in asked[0]
    _ready(store, _shop(store, "tiffin", OTHER, state_code="29"), monkeypatch, _model(asked), user=OTHER)
    assert len(asked) > first


def test_no_model_or_a_broken_answer_still_leaves_the_list(store, monkeypatch):
    shop = _shop(store, "vegetables")
    _, seen = _ready(store, shop, monkeypatch, lambda p, n: "sorry")
    assert seen["state"] == "part" and seen["items"] and all(i["price_paise"] == 0 for i in seen["items"])
    agent = shop_ready.ShopReady(store)
    assert agent.look(_shop(store, "fish"), OWNER)["state"] == "part"
    out = agent.put(shop, OWNER, {"items": [{"key": seen["items"][0]["key"], "price_paise": 0}]})
    row = next(p for p in store.products(shop, OWNER) if p["id"] == out["added"][0]["id"])
    assert row["ask_price"]  # no rate told: buyers see "ask the price", never 0


def test_a_registered_shop_says_its_gst_and_a_stranger_sees_nothing(store, monkeypatch):
    from tests.test_pos_catalogue import _gstin

    shop = _shop(store, "sarees", registration_type="regular", gstin=_gstin("37"))
    agent, seen = _ready(store, shop, monkeypatch, _model(rupees=1500))
    row = {"key": seen["items"][0]["key"], "price_paise": 150_000}
    with pytest.raises(PosError) as error:
        agent.put(shop, OWNER, {"items": [row]})
    assert error.value.code == "gst_rate"
    assert agent.put(shop, OWNER, {"items": [row], "rate_bp": 500})["added"]
    with pytest.raises(PosError) as error:
        agent.look(shop, OTHER)
    assert error.value.status == 404


def test_three_other_shops_are_better_than_a_guess(store, monkeypatch):
    name = kit_items.starters({"key": "chicken"})[0]["name"]["en"]
    for n, rupees in enumerate((280, 290, 300)):
        user = f"app-phone-94000004{n:02d}"
        store.add_product(_shop(store, "chicken", user), user, {"name": name, "unit": "kg", "price_paise": rupees * 100})
    _, seen = _ready(store, _shop(store, "chicken"), monkeypatch, _model())
    assert seen["items"][0]["price_paise"] == 29_000 and seen["items"][0]["from"] == "shops"


def test_what_a_list_keeps_by_the_gram_is_a_packet_and_comes_once(store, monkeypatch):
    shop = _shop(store, "kirana")
    agent, seen = _ready(store, shop, monkeypatch, _model(rupees=40))
    by = {i["name"]: i for i in seen["items"]}
    assert by["Turmeric powder 100 g"]["unit"] == "pack" and by["Turmeric powder 100 g"]["name_te"].endswith("100 గ్రా")
    assert by["Shampoo 180 ml"]["unit"] == "pack" and by["Sugar"]["unit"] == "kg"
    assert not [i for i in seen["items"] if i["unit"] in ("g", "ml")]
    agent.put(shop, OWNER, {"items": [{"key": i["key"], "price_paise": i["price_paise"]} for i in seen["items"]]})
    assert agent.look(shop, OWNER)["new"] == 0  # the 100 g packet is that item: it is not offered again


def test_an_item_left_without_a_price_is_asked_once_more(store, monkeypatch):
    asked = []

    def write(prompt, size):
        asked.append(prompt)
        rows = re.findall(r"^(\d+) \| (.+?) \| (.+)$", prompt, re.M)
        return json.dumps({"items": [{"n": int(n), "price": 90 if "gave no price" in prompt or n != "1" else 0, "details": {}} for n, _, _ in rows]})
    shop = _shop(store, "vegetables")
    _, seen = _ready(store, shop, monkeypatch, write)
    assert sum("gave no price" in p for p in asked) == 2 == len(asked) / 2 and all(i["price_paise"] == 9_000 for i in seen["items"])


def test_only_facts_of_the_name_never_the_shops_own_word(store, monkeypatch):
    shop = _shop(store, "medical_shop")
    _, seen = _ready(store, shop, monkeypatch, _model(details={"prescription": "Not needed", "med_form": "Tablet"}))
    assert not any("prescription" in i["details"] or i["price_paise"] for i in seen["items"])


def test_the_two_lines_go_in_only_as_he_saw_them(store, monkeypatch):
    def write(prompt, size):
        assert "Telugu" in prompt
        rows = re.findall(r"^(\d+) \| (.+?) \| (.+)$", prompt, re.M)
        return json.dumps({"items": [{"n": int(n), "price": 90, "details": {}, "about": "ఇది నంబర్ 1 క్వాలిటీ కూరగాయ" if n == "1" else "కూరకి, పప్పులోకి వాడతారు."}
                                     for n, _, _ in rows]})
    shop = _shop(store, "vegetables")
    agent, seen = _ready(store, shop, monkeypatch, write)
    first, second, third = seen["items"][:3]
    assert first["about"] == "" and second["about"] == third["about"] == "కూరకి, పప్పులోకి వాడతారు."  # praise is never offered
    agent.put(shop, OWNER, {"items": [{"key": second["key"], "price_paise": 1000, "about": "సాంబార్‌కి బాగుంటుంది"}, {"key": third["key"], "price_paise": 1000}]})
    ids = {p["name"]: p["id"] for p in store.products(shop, OWNER)}
    assert item_page.setup(store, shop, OWNER, ids[second["name"]])["about"] == "సాంబార్‌కి బాగుంటుంది"
    assert item_page.setup(store, shop, OWNER, ids[third["name"]])["about"] == ""  # an older app showed no lines: none put in
    offered = {i["name"]: i for i in agent.look(shop, OWNER)["items"]}
    assert second["name"] not in offered or offered[second["name"]]["about"] == ""  # his own words stand
    assert offered[third["name"]]["about"]


def test_a_description_of_the_picture_is_no_word_for_a_buyer(store, monkeypatch):
    for bad in ("Meat carcass cuts hanging on the right side", "Whole yellow-skinned chickens hung on hooks", "Chicken pieces displayed in a metal basin"):
        assert item_page.for_buyers(bad) == ""
    for good in ("కూరకి, వేపుడికి వాడతారు.", "Soft cotton, good for daily wear", "For curry and fry, cut in small pieces"):
        assert item_page.for_buyers(good) == good
    shop = _shop(store, "vegetables")
    mine = store.add_product(shop, OWNER, {"name": "Tomato", "unit": "kg", "price_paise": 4000})["id"]
    shop_ready.ShopReady(store)  # its tables
    item_page.save(store, shop, OWNER, mine, None, "Tomatoes stacked in a tray on the left")
    agent, seen = _ready(store, shop, monkeypatch, lambda prompt, size: json.dumps({"items": [
        {"n": n, "price": 30, "details": {}, "about": "కూరకి, పచ్చడికి వాడతారు."} for n in range(1, 13)]}))
    row = next(i for i in seen["items"] if i["product_id"] == mine)
    assert row["about"] == "కూరకి, పచ్చడికి వాడతారు."
    agent.put(shop, OWNER, {"items": [{"key": row["key"], "about": row["about"]}]})
    assert item_page.setup(store, shop, OWNER, mine)["about"] == row["about"]


def test_the_fill_page_is_one_of_the_pages_the_ai_can_name():
    """Real model 2027-01-01: "fill everything on the item page" opened the Items list, on the owner's own phone too."""
    from app.services import one_setup

    new = [one_setup.CAPABILITY if hasattr(one_setup, "CAPABILITY") else "one_setup", "shop_ready", "buyer_mode"]
    assert "s.fill = Fill my shop" in one_setup.where_block(new) and "s.fill" not in one_setup.where_block([c for c in new if c != "shop_ready"])
    out = one_setup.filled({"go_page": "s.fill", "chat_card": "shop_talk", "action": "open_page"}, new)
    assert out["app_action"] == "shop_ready" and not out["go_page"] and not out["chat_card"]
    same = {"go_page": "s.menu"}
    assert one_setup.filled(same, new) is same and one_setup.filled({"go_page": "s.fill"}, ["one_setup"])["go_page"] == "s.fill"
