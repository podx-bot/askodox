"""The commission way (owner 2026-12-26): every rupee of one payment has one owner, and nothing unsure is called ready."""
import pytest

from app.services import market_money as mm


def total(p):
    return p["seller"] + p["rider"] + p["government"] + p["gateway"] + p["askodox"]


def test_food_the_app_pays_the_food_gst_registered_or_not():
    for registered in (True, False):
        p = mm.split(service="food", sale=52500, delivery=4200, registered=registered)
        assert p["app_gst"] == 2500 and p["delivery_gst"] == 200 and p["tcs"] == 0 and p["rider"] == 4000
        assert p["commission"] == 9000 and p["commission_gst"] == 1620 and p["seller"] == 52500 - 2500 - 9000 - 1620
        assert total(p) == p["paid"] == 56700 and p["ready"]


def test_goods_cheap_things_have_no_commission_and_a_registered_seller_pays_his_own_gst():
    small = mm.split(service="goods", sale=50000)
    assert small["commission"] == 0 and small["seller"] == 50000 and small["askodox"] < 0  # the payment company still costs ASKODOX
    big = mm.split(service="goods", sale=118000, registered=True, seller_gst=18, person=False)
    assert big["own_gst"] == 18000 and big["tcs"] == 500 and big["tds"] == 100 and big["commission"] == 4000 and total(big) == 118000


def test_tds_small_person_none_and_no_pan_five_percent():
    assert mm.split(service="goods", sale=100000, year_sales=0)["tds"] == 0
    assert mm.split(service="goods", sale=100000, year_sales=5_00_000_00)["tds"] == 100
    assert mm.split(service="goods", sale=100000, pan=False)["tds"] == 5000


def test_a_ride_keeps_the_fare_and_pays_a_day_fee():
    p = mm.split(service="ride", sale=10500)
    assert p["commission"] == 0 and p["app_gst"] == 500 and p["seller"] == 10000 and p["day_fee"] == 1900


def test_what_is_not_confirmed_is_never_ready():
    assert mm.split(service="home_service", sale=100000)["open"] == ["service_gst_rate"]
    assert mm.split(service="goods", sale=200000, registered=True)["open"] == ["seller_gst_rate"]


def test_cash_the_seller_owes_the_commission_and_the_tax():
    p = mm.split(service="food", sale=52500, cash=True)
    assert p["gateway"] == 0 and p["owes"] == 9000 + 1620 + 2500 and total(p) == 52500


def test_own_delivery_is_part_of_the_sale():
    p = mm.split(service="food", sale=52500, delivery=4200, own_delivery=True)
    assert p["rider"] == 0 and p["delivery_gst"] == 0 and p["app_gst"] == 2700


def test_money_back_is_borne_by_the_one_at_fault():
    p = mm.split(service="food", sale=52500, delivery=4200)
    assert mm.give_back(p, 10000, fault="seller")["from_seller"] == 10000
    late = mm.give_back(p, 5000, fault="rider")
    assert late["from_rider"] == 4000 and late["from_askodox"] == 1000
    with pytest.raises(ValueError):
        mm.give_back(p, 999999, fault="seller")


@pytest.mark.parametrize("service", list(mm.SERVICES))
def test_every_paisa_has_one_owner(service):
    for sale in (1, 99, 12345, 99999, 100000, 7654321):
        for reg in (True, False):
            for cash in (True, False):
                p = mm.split(service=service, sale=sale, delivery=sale // 7, registered=reg, seller_gst=12, pan=reg, cash=cash)
                assert total(p) == p["paid"]


def test_wrong_input_is_refused():
    for bad in ({"service": "x", "sale": 1}, {"service": "food", "sale": 0}, {"service": "food", "sale": 1.5}):
        with pytest.raises(ValueError):
            mm.split(**bad)


def test_the_lines_for_the_seller():
    lines = mm.words(mm.split(service="food", sale=52500))
    assert lines[0] == "కస్టమర్ ఇచ్చింది: ₹525" and lines[-1].startswith("మీ చేతికి")
