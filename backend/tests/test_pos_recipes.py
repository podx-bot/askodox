"""Recipe stock (owner 2026-12-01): billing a recipe item takes its ingredients out of stock; cancel puts them back;
the chat SOP becomes the shop's recipe by matching names (never guessing)."""

import pytest

from app.services.chat_sop import ChatSop
from app.services.pos_recipes import PosRecipes
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9000000001"


def _shop(tmp_path):
    store = PosStore(str(tmp_path / "r.db"))
    biz = store.create_business(OWNER, {"name": "Biryani Point", "state_code": "37"})["id"]
    dish = store.add_product(biz, OWNER, {"name": "Biryani", "unit": "plate", "price_paise": 20000})["id"]
    chicken = store.add_product(biz, OWNER, {"name": "Chicken", "unit": "kg", "price_paise": 25000,
                                                "track_stock": True, "opening_stock_milli": 10000})["id"]
    rice = store.add_product(biz, OWNER, {"name": "Rice", "unit": "kg", "price_paise": 6000, "track_stock": True,
                                             "opening_stock_milli": 20000})["id"]
    return store, biz, dish, chicken, rice


def _stock(store, biz, pid):
    with store._connect() as conn:
        return store._stock_map(conn, biz).get(pid, 0)


def test_bill_takes_ingredients_and_cancel_returns_them(tmp_path):
    store, biz, dish, chicken, rice = _shop(tmp_path)
    PosRecipes(store).save(biz, OWNER, dish, 10000, [{"product_id": chicken, "qty_milli": 1500},
                                                     {"product_id": rice, "qty_milli": 1000}])
    inv = store.create_invoice(biz, OWNER, {"client_txn_id": "recipe-bill-0001", "lines": [{"product_id": dish, "qty_milli": 2000}],
                                            "payments": [{"method": "cash", "amount_paise": 40000}]})
    assert _stock(store, biz, chicken) == 10000 - 300
    assert _stock(store, biz, rice) == 20000 - 200
    store.cancel_invoice(biz, OWNER, inv["id"], "mistake")
    assert _stock(store, biz, chicken) == 10000 and _stock(store, biz, rice) == 20000


def test_recipe_rules(tmp_path):
    store, biz, dish, chicken, rice = _shop(tmp_path)
    with pytest.raises(PosError):
        PosRecipes(store).save(biz, OWNER, dish, 1000, [{"product_id": dish, "qty_milli": 1}])
    with pytest.raises(PosError):
        PosRecipes(store).save(biz, "app-phone-9111111111", dish, 1000, [{"product_id": rice, "qty_milli": 1}])


def test_chat_sop_becomes_the_shop_recipe(tmp_path):
    store, biz, dish, chicken, rice = _shop(tmp_path)
    sop = ChatSop(str(tmp_path / "r.db"))
    sop.solve(OWNER, "Biryani recipe for 10 plates: chicken 1.5 kg, rice 1000 g, saffron 2 g", te=False)
    out = PosRecipes(store).from_sop(biz, OWNER, sop.find(OWNER, "biryani"))
    assert out["saved"] and out["unmatched"] == ["saffron"]
    lines = {line["product_id"]: line["qty_milli"] for line in out["recipe"]["lines"]}
    assert lines == {chicken: 1500, rice: 1000} and out["recipe"]["batch_milli"] == 10000
