"""Other names of an item (owner 2026-12-20, test tea shop: "2 ఛాయ్" said "ఛాయ్ అర్థం కాలేదు").

Design `docs/designs/item-other-names/` section 7: `maybe` (AI / other shops) is only OFFERED, `aliases` (this shop
taught) match like the item's own name, `meaning` reads a new word against the shop's own menu.
"""
import json
import re
from datetime import datetime, timezone
from pathlib import Path

import pytest

from app.services import item_names, pos_menu_voice
from app.services.item_names import ItemNames
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

T0 = datetime(2026, 12, 20, 6, 0, tzinfo=timezone.utc)
OWNERS = ["app-phone-94000002%02d" % i for i in range(1, 6)]

WORDS = {"Tea": ["ఛాయ్", "చాయ్", "chai", "चाय", "ಚಹಾ", "2 chai", "cash", "Tea"],
         "Onion": ["ఉల్లిపాయలు", "ఉల్లిగడ్డలు", "పెద్ద ఉల్లిపాయలు", "pyaz", "प्याज", "kanda"],
         "Potato": ["ఆలు", "ఆలుగడ్డలు", "బంగాళదుంపలు", "aloo", "आलू", "batata"]}


def _writer(calls):
    def write(prompt):
        calls.append(prompt)
        if "SAID:" in prompt:  # meaning: map each said line to the menu id whose name it means
            ids = dict(re.findall(r"^(\S+) \| (\w+)", prompt, re.M))
            by_name = {v: k for k, v in ids.items()}
            said = re.findall(r"^(\d+)\. (.+)$", prompt.split("SAID:")[1], re.M)
            out = {}
            for n, word in said:
                name = next((k for k, v in WORDS.items() if word in v), None)
                out[n] = [by_name[name]] if name in by_name else []
            out["1"] = out.get("1", []) + (["not-a-menu-id"] if out.get("1") else [])
            return json.dumps(out)
        items = re.findall(r"^(\d+)\. (\w+)", prompt.split("ITEMS:")[1], re.M)
        return json.dumps({n: WORDS.get(name, []) for n, name in items})

    return write


@pytest.fixture()
def env(tmp_path):
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: T0)
    shops = []
    for i, owner in enumerate(OWNERS):
        biz = store.create_business(owner, {"name": f"Shop {i}", "template": "kirana", "invoice_prefix": f"S{i}",
                                            "state_code": "37"})["id"]
        ids = {n: store.add_product(biz, owner, {"name": n, "unit": "kg" if n != "Tea" else "pcs",
                                                 "price_paise": 1000})["id"] for n in ("Tea", "Onion", "Potato")}
        shops.append((biz, owner, ids))
    calls = []
    names = ItemNames(store, _writer(calls), background=False, clock=lambda: T0)
    return store, names, shops, calls


def test_ai_names_are_made_once_for_every_shop_and_cleaned(env):
    store, names, shops, calls = env
    biz, owner, ids = shops[0]
    rows = store.products(biz, owner)
    names.attach(biz, rows)
    tea = next(r for r in rows if r["name"] == "Tea")
    assert len(calls) == 1  # one batch for the three names
    rows = names.attach(biz, store.products(biz, owner))
    tea = next(r for r in rows if r["name"] == "Tea")
    assert tea["maybe"][:4] == ["ఛాయ్", "చాయ్", "chai", "चाय"]
    assert "cash" not in tea["maybe"] and "2 chai" not in tea["maybe"] and "tea" not in tea["maybe"]
    assert tea["aliases"] == []
    other = names.attach(shops[1][0], store.products(shops[1][0], shops[1][1]))
    assert next(r for r in other if r["name"] == "Onion")["maybe"][:2] == ["ఉల్లిపాయలు", "ఉల్లిగడ్డలు"]
    assert len(calls) == 1  # "Onion" was made once for India


def test_no_ai_names_for_a_pharmacy_or_a_name_with_digits(env):
    store, names, shops, calls = env
    owner = OWNERS[0]
    biz = store.create_business(owner, {"name": "Med", "template": "pharmacy", "invoice_prefix": "MD",
                                        "state_code": "37"})["id"]
    store.add_product(biz, owner, {"name": "Tea", "unit": "pcs", "price_paise": 1000})
    rows = names.attach(biz, store.products(biz, owner))
    assert rows[0]["maybe"] == [] and calls == []
    biz2 = shops[0][0]
    store.add_product(biz2, owner, {"name": "Dolo 650", "unit": "pcs", "price_paise": 3000})
    names.attach(biz2, store.products(biz2, owner))
    assert "Dolo" not in "".join(calls)


def test_the_shop_teaches_and_three_owners_teach_india(env):
    store, names, shops, calls = env
    for biz, owner, ids in shops[:2]:
        assert names.learn(biz, "ఛాయ్", ids["Tea"])["learned"] is True
    biz, owner, ids = shops[0]
    tea = next(r for r in names.attach(biz, store.products(biz, owner)) if r["name"] == "Tea")
    assert tea["aliases"] == ["ఛాయ్"] and "ఛాయ్" not in tea["maybe"]
    # another shop that never taught it does not get it as sure
    biz3, owner3, ids3 = shops[3]
    assert next(r for r in names.attach(biz3, store.products(biz3, owner3)) if r["name"] == "Tea")["aliases"] == []
    # a new word, taught by three different owners, joins India's names for "Tea" (still only offered elsewhere)
    for biz, owner, ids in shops[:3]:
        out = names.learn(biz, "suleimani", ids["Tea"])
    assert out["promoted"] is True
    tea3 = next(r for r in names.attach(biz3, store.products(biz3, owner3)) if r["name"] == "Tea")
    assert "suleimani" in tea3["maybe"] and tea3["aliases"] == []


def test_learn_keeps_only_item_words_and_another_shops_item_is_refused(env):
    store, names, shops, _ = env
    biz, owner, ids = shops[0]
    assert names.learn(biz, "2 kg", ids["Onion"])["learned"] is False
    with pytest.raises(PosError):
        names.learn(biz, "ఛాయ్", shops[1][2]["Tea"])


def test_meaning_answers_from_the_shops_own_menu_and_caches(env):
    store, names, shops, calls = env
    biz, owner, ids = shops[0]
    menu = [{"id": v, "name": k} for k, v in ids.items()]
    out = names.meaning(biz, ["ఛాయ్", "ఉల్లిగడ్డలు", "zzz"], menu)
    assert out == [{"said": "ఛాయ్", "ids": [ids["Tea"]]}, {"said": "ఉల్లిగడ్డలు", "ids": [ids["Onion"]]},
                   {"said": "zzz", "ids": []}]  # the made-up id the model added is dropped
    n = len(calls)
    names.meaning(biz, ["ఛాయ్"], menu)
    assert len(calls) == n  # cached for this shop
    names.learn(biz, "aloo", ids["Potato"])
    assert names.meaning(biz, ["aloo"], menu) == [{"said": "aloo", "ids": [ids["Potato"]]}]
    assert len(calls) == n  # a taught word needs no AI


def test_meaning_stops_at_the_shops_daily_cap(env, monkeypatch):
    store, names, shops, calls = env
    biz, owner, ids = shops[0]
    monkeypatch.setattr(item_names, "MEANING_PER_SHOP", 1)
    menu = [{"id": v, "name": k} for k, v in ids.items()]
    names.meaning(biz, ["ఛాయ్"], menu)
    n = len(calls)
    assert names.meaning(biz, ["aloo"], menu) == [{"said": "aloo", "ids": []}]
    assert len(calls) == n


MENU = [{"id": "t", "name": "Tea", "price_paise": 1000, "maybe": ["ఛాయ్", "chai", "चाय"]},
        {"id": "o", "name": "Onion", "price_paise": 4000, "maybe": ["ఉల్లిగడ్డలు", "pyaz"]},
        {"id": "c", "name": "Coffee", "price_paise": 1500}]


def test_server_word_matcher_asks_for_an_ai_name_and_adds_a_taught_one():
    out = pos_menu_voice.assist("2 ఛాయ్", MENU)
    assert out["intent"] == "clarify" and out["add"] == []
    assert [o["product_id"] for o in out["options"]] == ["t"] and "Tea నా?" in out["reply"]
    taught = [dict(MENU[0], aliases=["ఛాయ్"]), *MENU[1:]]
    out = pos_menu_voice.assist("2 ఛాయ్", taught)
    assert out["intent"] == "order" and out["add"][0]["product_id"] == "t" and out["add"][0]["qty"] == 2
    assert pos_menu_voice.assist("1 pyaz", MENU)["options"][0]["product_id"] == "o"
    assert pos_menu_voice.assist("2 tea", MENU)["add"][0]["product_id"] == "t"  # own name: unchanged


def test_a_taught_name_shared_by_two_items_is_asked():
    menu = [{"id": "cb", "name": "Chicken Biryani", "price_paise": 16000, "aliases": ["దమ్"]},
            {"id": "mb", "name": "Mutton Biryani", "price_paise": 26000, "aliases": ["దమ్"]}]
    assert pos_menu_voice.assist("ఒక దమ్", menu)["intent"] == "clarify"


def test_desk_menu_carries_other_names_but_the_buyer_card_does_not(tmp_path):
    store = PosStore(str(tmp_path / "d.db"), clock=lambda: T0)
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a: None, pay_to=lambda *a: [])
    calls = []
    desk.names_writer = _writer(calls)
    owner = OWNERS[0]
    biz = store.create_business(owner, {"name": "Tea Point", "template": "restaurant", "invoice_prefix": "TP",
                                        "state_code": "37"})["id"]
    store.add_product(biz, owner, {"name": "Tea", "unit": "pcs", "price_paise": 1000})
    item_names.service(store).background = False
    desk.menu_admin(biz, owner)
    items = desk.menu_admin(biz, owner)["items"]
    assert "ఛాయ్" in items[0]["maybe"]
    card = desk.chat_card(biz, "app-phone-9876543299", "2 ఛాయ్")
    assert all("maybe" not in i and "aliases" not in i for i in card["items"])


def test_no_hand_word_table_in_code():
    """Rule pos-spoken-orders.md: no "chai" = "tea" tables; the names come from the AI and the shops."""
    import ast

    for path in (Path(item_names.__file__), Path(pos_menu_voice.__file__)):
        for node in ast.walk(ast.parse(path.read_text(encoding="utf-8"))):
            if isinstance(node, (ast.Dict, ast.Set, ast.List, ast.Tuple)):
                words = [c.value for c in ast.walk(node) if isinstance(c, ast.Constant) and isinstance(c.value, str)]
                assert not any(w in ("chai", "ఛాయ్", "ఉల్లిగడ్డలు", "pyaz", "aloo") for w in words), path
