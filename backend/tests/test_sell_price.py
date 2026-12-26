"""Owner 2026-12-26: when an item is priced, the seller hears at once what reaches his hand: one price with everything inside."""
import pytest

from app.services import platform_settings, pos_tax, sell_price as sp, shop_talk as st
from test_shop_talk import OWNER, CASHIER, Brain, Shop, say, use


GSTIN = "37AAACA1234B1Z" + pos_tax.gstin_check_char("37AAACA1234B1Z")


@pytest.fixture(autouse=True)
def rates(monkeypatch):
    kept = {"price.gateway_percent": 2.25, "price.food_gst_percent": 5, "price.food_app_percent": 22}
    monkeypatch.setattr(platform_settings, "get", lambda key: kept[key])
    return kept


@pytest.fixture()
def shop(tmp_path):
    return Shop(str(tmp_path / "pos.db"))


def test_the_sums_the_owner_was_shown():
    parts = {"price": 200_00, "discount": 4_00, "delivery": 30_00, "packing": 8_00, "cost": 110_00, "rate_bp": 500}
    free = sp.in_hand(template="clothing", registration="unregistered", **parts)
    regular = sp.in_hand(template="clothing", registration="regular", **parts)
    food = sp.in_hand(template="restaurant", registration="unregistered", **{**parts, "rate_bp": 0})
    assert (free["paid"], free["gst"], free["gst_by"], free["commission"]) == (196_00, 0, "nobody", 0)
    assert free["fee"] == 5_20 and free["hand"] == 152_80 and free["profit"] == 42_80
    assert regular["gst"] in (9_32, 9_33, 9_34) and regular["gst_by"] == "seller"
    assert food["gst"] == regular["gst"] and food["gst_by"] == "askodox", "food GST is the app's to pay, registered or not"
    for r in (free, regular, food):
        assert r["paid"] == r["gst"] + r["fee"] + r["delivery"] + r["packing"] + r["hand"], "every rupee is somewhere"


def test_composition_seller_is_never_cut_gst_and_goods_without_a_rate_have_none():
    assert sp.in_hand(price=100_00, template="kirana", registration="composition", rate_bp=1800)["gst"] == 0
    assert sp.in_hand(price=100_00, template="kirana", registration="regular", rate_bp=0)["gst"] == 0


def test_what_was_not_told_is_named_and_never_guessed():
    r = sp.in_hand(price=100_00, template="kirana", registration="unregistered")
    assert r["missing"] == ["delivery", "packing", "cost"] and r["profit"] is None and r["hand"] == 100_00 - r["fee"]
    assert sp.in_hand(price=100_00, template="kirana", registration="unregistered", delivery=0)["missing"] == ["packing", "cost"]


@pytest.mark.parametrize("bad", [{"price": 0}, {"price": -5}, {"price": sp.MAX_PAISE + 1}, {"price": 100, "discount": 100}, {"price": 100, "cost": -1}])
def test_amounts_that_cannot_be(bad):
    with pytest.raises(ValueError):
        sp.in_hand(template="kirana", registration="regular", **bad)


@pytest.mark.parametrize("template,registration,rate", [("kirana", "unregistered", 0), ("clothing", "regular", 1800), ("restaurant", "regular", 0)])
@pytest.mark.parametrize("profit", [0, 40_00, 999_00])
def test_price_for_is_the_lowest_that_keeps_the_profit(template, registration, rate, profit):
    parts = {"template": template, "registration": registration, "rate_bp": rate, "delivery": 30_00, "packing": 5_00, "cost": 130_00, "discount": 4_00}
    got = sp.price_for(profit, **parts)
    assert got["profit"] >= profit and sp.in_hand(price=got["price"] - 100, **parts)["profit"] < profit


def test_no_price_when_the_cuts_eat_everything(rates):
    rates["price.gateway_percent"] = 90
    assert sp.price_for(1_00, template="kirana", registration="unregistered", cost=10_00) is None


def test_the_rates_are_settings_staff_can_change(rates):
    rates["price.gateway_percent"] = 0
    assert sp.in_hand(price=100_00, template="kirana", registration="unregistered")["fee"] == 0
    from app.services.platform_schema import SETTING_BOUNDS

    assert set(rates) <= set(SETTING_BOUNDS)


def _desk(shop, user=OWNER):
    desk = shop.desk(user)
    desk.look()
    return desk


def test_the_talk_answers_from_the_sums_and_writes_nothing(shop):
    brain = Brain([use("in_hand", id=shop.ref("i", "బియ్యం"), rupees=200, delivery_rupees=30, packing_rupees=8, cost_rupees=110)], [say("మీ చేతికి ₹156.69 వస్తుంది, లాభం ₹46.69.")])
    before = shop.stock()
    done = st.turn({}, "200 కి అమ్మితే నా చేతికి ఎంత?", shop.desk(), ask=brain)
    assert "₹156.69" in done["reply"] and done["wrote"] == 0 and done["state"]["waiting"] is None and shop.stock() == before


def test_the_items_own_price_times_the_quantity(shop):
    told = _desk(shop).in_hand({"id": shop.ref("i", "బియ్యం"), "qty": 5})
    assert "price ₹300" in told and "NOT TOLD, so not counted: delivery, packing, what it costs them" in told and "Another food app" not in told


def test_a_loss_says_the_price_without_one(shop):
    told = _desk(shop).in_hand({"id": shop.ref("i", "బియ్యం"), "rupees": 100, "cost_rupees": 110, "delivery_rupees": 0, "packing_rupees": 0})
    assert "LOSS" in told and "No loss from a price of ₹113" in told


def test_the_price_that_keeps_a_profit_needs_the_cost(shop):
    ref = shop.ref("i", "బియ్యం")
    with pytest.raises(st.ToolError):
        _desk(shop).in_hand({"id": ref, "keep_rupees": 40})
    told = _desk(shop).in_hand({"id": ref, "keep_rupees": 40, "cost_rupees": 130, "delivery_rupees": 30})
    assert told.startswith("To keep ₹40 the price must be ₹206.")


def test_restaurant_food_and_the_other_app_only_as_an_estimate(shop):
    hotel = shop.store.create_business(OWNER, {"name": "Sai Hotel", "registration_type": "unregistered", "state_code": "37", "template": "restaurant"})["id"]
    desk = _desk(shop)
    ref = next(k for k, s in desk.shop_ids.items() if s["id"] == hotel)
    told = desk.in_hand({"id": ref, "rupees": 200, "packing_rupees": 8})
    assert "GST 5% inside it: ₹9.52 (ASKODOX must pay it" in told and "ONLY AN ESTIMATE, if it takes 22%" in told
    assert "it takes ₹51.92, reaches the hand ₹140.08" in told
    with pytest.raises(st.ToolError):
        desk.in_hand({"rupees": 200})  # two shops, none named


def test_who_may_not_change_prices_does_not_see_margins(shop):
    with pytest.raises(st.ToolError):
        _desk(shop, CASHIER).in_hand({"rupees": 200})


@pytest.mark.parametrize("given", [{"rupees": -5}, {"rupees": 100, "discount_rupees": 100}, {"rupees": 100, "gst": 7}, {"rupees": 10**12}, {}, {"rupees": "abc"}, {"rupees": [1]}, {"rupees": float("nan")}, {"rupees": 100, "gst": "abc"}, {"rupees": 100, "app_percent": 250}, {"rupees": 100, "app_percent": -20}, {"id": "nope", "rupees": 5}])
def test_wrong_figures_are_told_to_the_model_not_summed(shop, given):
    with pytest.raises(st.ToolError):
        _desk(shop).in_hand(given)


def _regular(shop, template="general", **item):
    made = shop.store.create_business(OWNER, {"name": "Vastra", "registration_type": "regular", "state_code": "37", "gstin": GSTIN, "template": template})["id"]
    shop.store.add_product(made, OWNER, {"name": "Shirt", "unit": "pcs", "price_paise": 100_00, "hsn_sac": "6205", **item})
    desk = _desk(shop)
    return desk, next(k for k, v in desk.items.items() if v["name"] == "Shirt")


def test_a_gst_shop_hears_when_the_rate_is_missing(shop):
    desk, ref = _regular(shop)
    told = desk.in_hand({"id": ref, "rupees": 1000, "cost_rupees": 850})
    assert "NOT TOLD, so not counted: its GST rate" in told
    assert "GST rate" not in desk.in_hand({"id": ref, "rupees": 1000, "gst": "18%"}) and "₹152.54" in desk.in_hand({"id": ref, "rupees": "1,000", "gst": 18})


def test_cess_and_a_price_without_tax_are_counted(shop):
    desk, ref = _regular(shop, rate_bp=2800, cess_bp=1200, price_includes_tax=False)
    told = desk.in_hand({"id": ref})
    assert "price ₹140," in told and "inside it: ₹40 " in told
    with pytest.raises(st.ToolError):
        desk.in_hand({"id": ref, "qty": -2})


def test_packed_goods_in_a_restaurant_are_not_restaurant_food(shop):
    desk, ref = _regular(shop, template="restaurant", rate_bp=1800)
    told = desk.in_hand({"id": ref})
    assert "GST 18% inside it: ₹15.26 (the shop keeper pays" in told and "Another food app" not in told


def test_the_other_app_gets_the_same_discount_and_said_figures_are_accepted(shop):
    desk, _ = _regular(shop, template="restaurant")
    ref = next(k for k, s in desk.shop_ids.items() if s["name"] == "Vastra")
    told = desk.in_hand({"id": ref, "rupees": 200, "discount_rupees": 100})
    assert "it takes ₹25.96" in told
    assert st.wrong_words("మీ చేతికి సుమారు ₹93 వస్తుంది, మొత్తం ₹7.42 కట్ అవుతుంది.", told, "") == ""


def test_the_online_price_is_the_one_counted(shop):
    desk, ref = _regular(shop, rate_bp=500)
    desk.items[ref]["shop"]["_rows"][0]["online_price_paise"] = 150_00
    assert "price ₹150," in desk.in_hand({"id": ref})


def test_a_customer_who_comes_and_pays_cash_saves_for_both(shop):
    parts = {"template": "clothing", "registration": "unregistered", "delivery": 30_00, "packing": 8_00}
    got = sp.pickup(price=200_00, **parts)
    assert got["more"] == 30_00 + 5_31 and got["off"] == 35_00
    online = sp.in_hand(price=200_00, **parts)["hand"]
    assert sp.in_hand(price=165_00, pickup_cash=True, **parts)["hand"] >= online > sp.in_hand(price=164_00, pickup_cash=True, **parts)["hand"]
    food = sp.pickup(price=200_00, **{**parts, "template": "restaurant"})
    assert food["off"] >= 35_00, "less price, less GST inside it"
    told = _desk(shop).in_hand({"id": shop.ref("i", "బియ్యం"), "rupees": 200, "delivery_rupees": 30, "packing_rupees": 8})
    assert "COMES TO THE SHOP AND PAYS CASH" in told and "up to ₹35 off" in told
