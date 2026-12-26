"""A shop joins by a talk for real (owner 2026-12-26): made at the yes, closed to customers, tried by its owner, then open."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

import pytest

from app.services import counter_talk as ct
from app.services import join_open as jo
from app.services import join_talk as jt
from app.services.hospital_kit import HospitalKit
from app.services.payment_methods import PaymentMethods
from app.services.pos_frontdesk import FEE_SKU, PosFrontDesk
from app.services.pos_payment_alerts import PosPaymentAlerts
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore
from app.services.shop_follows import ShopFollows
from tests.test_join_talk import Brain, say, use

OWNER, BUYER = "app-phone-9400000701", "app-phone-9400000702"
TOLD = "మాది లక్ష్మి చికెన్ షాప్, ఉయ్యూరు. చికెన్ కిలో 240, మటన్ కిలో 900. GST లేదు. వచ్చి తీసుకుంటారు, 5 కిలోమీటర్ల వరకు ఇంటికి 30 రూపాయలు. UPI lakshmi@ybl"
SHOP = {"kind": "chicken", "name": "లక్ష్మి చికెన్ షాప్", "town": "ఉయ్యూరు", "state": "Andhra Pradesh", "gst": "none", "comes": True, "home": True, "km": 5, "delivery_fee": 30,
        "upi": "lakshmi@ybl", "troubles": [{"trouble": "రద్దీ", "help": "ఆర్డర్ ముందే వస్తుంది"}],
        "things": [{"name": "చికెన్", "price": 240, "unit_key": "kg"}, {"name": "మటన్", "price": 900, "unit_key": "kg"}]}


@pytest.fixture()
def env(tmp_path):
    db = str(tmp_path / "join.db")
    store = PosStore(db)
    pushes, methods = [], PaymentMethods(db)
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda user, *a, **k: pushes.append((user, a[0])),
                        pay_to=lambda owner, paise, note, ref: methods.pay_to(owner, amount=paise / 100, note=note, reference=ref))
    desk.collect = PosPaymentAlerts(store, methods=methods)
    trials = []
    opener = jo.Opener(OWNER, store=store, desk=desk, follows=ShopFollows(db), methods=methods, alerts=desk.collect, hospital=HospitalKit(store),
                       trial=lambda shop, **k: trials.append((shop, k)))
    return {"store": store, "desk": desk, "opener": opener, "pushes": pushes, "trials": trials, "methods": methods}


def _made(env, shop=SHOP, told=TOLD):
    done = jt.turn({}, told, opener=env["opener"], ask=Brain([use("write", shop)], [use("show_paper", {"they_want_to_finish": True})], [say("ఒకసారి చూసి అవును అనండి.")]))
    assert done["paper"]["state"] == "open", done["reply"]
    out = jt.turn(done["state"], "అవును", yes=True, opener=env["opener"], ask=Brain([say("మీ షాపు సిద్ధం. ఒకసారి కస్టమర్‌లా చూస్తారా?")]))
    return out, out["state"]["shop"]


def test_the_yes_makes_the_shop_and_nobody_else_can_order_there(env):
    out, shop = _made(env)
    assert out["paper"]["state"] == "done" and not out["paper"]["opened"]
    assert {"label": "డబ్బు వచ్చే UPI", "value": "lakshmi@ybl"} in out["paper"]["facts"]
    items = {p["name"]: p for p in env["store"].products(shop, OWNER)}
    assert items["చికెన్"]["price_paise"] == 24000 and items["చికెన్"]["unit"] == "kg"
    rules = env["desk"].order_rules(shop, OWNER)
    assert (rules["max_km"], rules["delivery_fee_paise"], rules["no_delivery"]) == (5.0, 3000, False)
    assert not env["desk"].resolve(shop, BUYER)["open"] and env["desk"].resolve(shop, OWNER)["open"]
    with pytest.raises(PosError):
        env["desk"].place(BUYER, shop, {"client_txn_id": "buyer-000001", "items": [{"product_id": items["చికెన్"]["id"], "qty": 1}]})
    with pytest.raises(PosError) as error:
        env["store"].set_status(shop, OWNER, "open")
    assert error.value.code == "setup" and not env["trials"]


def test_the_test_order_rings_makes_no_bill_and_then_it_opens(env):
    out, shop = _made(env)
    chicken = next(p for p in env["store"].products(shop, OWNER) if p["name"] == "చికెన్")
    early = jt.turn(out["state"], "బాగుంది తెరువు", opener=env["opener"], ask=Brain([use("open_shop")], [say("ముందు ఒక ఆర్డర్ చేసి చూడండి.")]))
    assert not early["paper"] or not early["paper"]["opened"]
    env["pushes"].clear()
    placed = env["desk"].place(OWNER, shop, {"client_txn_id": "test-0000001", "kind": "delivery", "address": "గాంధీ నగర్ 3", "items": [{"product_id": chicken["id"], "qty": 1}]})
    assert placed["is_test"] and placed["stage"] == "placed" and env["pushes"][0][0] == OWNER
    assert placed["bill_paise"] == 27000  # the shop's own charge is on the bill
    env["desk"].confirm(shop, OWNER, placed["id"])
    view = env["desk"].view_mine(OWNER, placed["id"])
    assert view["stage"] in ("accepted", "preparing") and view["invoice"] is None and ct.pay_part(view)["due"] == 1 and "lakshmi@ybl" in ct.pay_part(view)["pay_link"]
    with pytest.raises(PosError):
        env["desk"].bill(shop, OWNER, placed["id"], [{"method": "cash", "amount_paise": 27000}])
    done = jt.turn(early["state"], "అంతా బాగుంది", opener=env["opener"], ask=Brain([use("open_shop")], [say("మీ షాపు ఓపెన్ అయ్యింది!")]))
    assert done["state"]["opened"] and env["desk"].resolve(shop, BUYER)["open"]
    assert env["trials"] == [(shop, {"phone": OWNER, "upi": "lakshmi@ybl", "gstin": ""})]
    with env["store"]._connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM pos_invoices").fetchone()[0] == 0
        assert conn.execute("SELECT stage FROM pos_desk_orders").fetchone()[0] == "cancelled"


def test_a_change_after_the_yes_needs_a_new_yes_and_doubles_nothing(env):
    out, shop = _made(env)
    changed = jt.turn(out["state"], "చికెన్ 260 చేయండి", opener=env["opener"], ask=Brain([use("write", {"things": [{"name": "చికెన్", "price": 260}]})], [say("మార్చాను, చూసి అవును అనండి.")]))
    assert changed["paper"]["state"] == "open"
    assert next(p for p in env["store"].products(shop, OWNER) if p["name"] == "చికెన్")["price_paise"] == 24000
    again = jt.turn(changed["state"], "అవును", yes=True, opener=env["opener"], ask=Brain([say("సరే.")]))
    items = [p for p in env["store"].products(shop, OWNER) if p["name"] == "చికెన్"]
    assert len(items) == 1 and items[0]["price_paise"] == 26000 and again["state"]["shop"] == shop
    assert len(env["store"].my_businesses(OWNER)) == 1
    _made(env)  # another talk for the same shop: the same shop
    assert len(env["store"].my_businesses(OWNER)) == 1 and len(env["methods"].list(OWNER)) == 1


def test_no_paper_while_something_the_shop_needs_is_not_told(env):
    half = {k: v for k, v in SHOP.items() if k not in ("upi", "gst")}
    done = jt.turn({}, TOLD, opener=env["opener"], ask=Brain([use("write", half)], [use("show_paper", {"they_want_to_finish": True})], [say("GST నంబర్ ఉందా?")]))
    assert not done["paper"] and env["store"].my_businesses(OWNER) == []


def test_only_a_told_upi_and_a_right_gst_number_are_written():
    file, refused = jo.write_more(jt.new_file(), {"upi": "someone@ybl", "gstin": "37ABCDE1234F1Z0", "state": "Andhra Pradesh"}, "UPI ఉంది", False)
    assert not file.get("upi") and not file.get("gstin") and len(refused) == 2 and file["region"] == "Andhra Pradesh"
    assert jo.with_qr(file, "upi://pay?pa=lakshmi@ybl&pn=Lakshmi")["upi"] == "lakshmi@ybl"
    assert jo.with_qr(file, "https://example.com") == file


def test_a_regular_gst_shop_tells_its_rates():
    file = {**jt.new_file(), "kind": "mobile_shop", "name": "x", "town": "y", "region": "Telangana", "gst": "regular", "gstin": "1", "cash_only": True, "reach": {"comes": True},
            "things": [{"name": "ఫోన్", "price": 9000}]}
    assert any("GST rate" in m for m in jo.missing(file))
    assert not jo.missing({**file, "things": [{"name": "ఫోన్", "price": 9000, "rate_bp": 1800}]})


def test_a_hospital_gets_its_doctors_and_opens_without_an_order(env):
    told = "శ్రీ సాయి హాస్పిటల్, ఉయ్యూరు. డాక్టర్ రమేష్ ఎముకల డాక్టర్ ఫీజు 300, 10 నిమిషాలు. క్యాష్ మాత్రమే, GST లేదు"
    out, shop = _made(env, {"kind": "hospital", "name": "శ్రీ సాయి హాస్పిటల్", "town": "ఉయ్యూరు", "state": "Andhra Pradesh", "gst": "none", "cash_only": True,
                            "people": [{"name": "డాక్టర్ రమేష్", "what": "ఎముకల డాక్టర్", "fee": 300, "minutes": 10, "dept": "orthopaedics", "day_keys": ["mon", "tue"], "start": "09:00", "until": "13:00"}]}, told)
    with env["store"]._connect() as conn:
        doctor = conn.execute("SELECT * FROM hk_doctors WHERE business_id = ?", (shop,)).fetchone()
    assert (doctor["department"], doctor["fee_paise"], doctor["days"], doctor["until"]) == ("orthopaedics", 30000, "mon,tue", "13:00")
    done = jt.turn(out["state"], "బాగుంది", opener=env["opener"], ask=Brain([use("open_shop")], [say("మీ హాస్పిటల్ ఓపెన్ అయ్యింది.")]))
    assert done["state"]["opened"]


def test_open_is_never_said_before_it_is(env):
    out, _ = _made(env)
    done = jt.turn(out["state"], "సరే", opener=env["opener"], ask=Brain([say("మీ షాపు ఓపెన్ అయ్యింది!")], [say("ముందు ఒకసారి కస్టమర్‌లా చూడండి.")]))
    assert "ఓపెన్" not in done["reply"]


def test_the_delivery_charge_is_on_the_real_bill_but_not_on_the_menu_or_the_kitchen_ticket(env):
    _, shop = _made(env)
    env["store"].setup(shop, OWNER, open_now=True)
    desk = env["desk"]
    chicken = next(p for p in env["store"].products(shop, OWNER) if p["name"] == "చికెన్")
    order = desk.place(BUYER, shop, {"client_txn_id": "buyer-000001", "kind": "delivery", "address": "గాంధీ నగర్ 3", "items": [{"product_id": chicken["id"], "qty": 1}]})
    if order["stage"] == "placed":
        desk.confirm(shop, OWNER, order["id"])
    view = desk.view_mine(BUYER, order["id"])
    assert view["invoice"]["total_paise"] == 27000
    assert all(m["name"] != "Delivery charge" for m in desk.resolve(shop, BUYER)["menu"])
    with env["store"]._connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM pos_order_items i JOIN pos_products p ON p.id = i.product_id WHERE p.sku LIKE ? AND i.kot_id IS NOT NULL", (FEE_SKU + "%",)).fetchone()[0] == 0
    pickup = desk.place(BUYER, shop, {"client_txn_id": "buyer-000002", "kind": "takeaway", "items": [{"product_id": chicken["id"], "qty": 1}]})
    assert pickup["bill_paise"] == 24000


def test_an_untried_shop_is_told_twice_and_then_left_alone(env):
    _, shop = _made(env)
    now = datetime.now(timezone.utc)
    assert [len(jo.waiting(env["store"], now + timedelta(days=d))) for d in (0, 1, 3, 8)] == [0, 1, 1, 0]
    assert [jo.waiting(env["store"], now + timedelta(days=d, minutes=1))[0]["nth"] for d in (1, 3)] == [1, 2]


def test_the_same_question_is_not_asked_twice_running():
    log = [{"who": "seller", "text": "బాగుంది. షాప్ ఏ గంటల నుంచి ఏ గంటల వరకు తెరిచి ఉంటుంది?"}, {"who": "buyer", "text": "పని వాళ్ళు రారు"}]
    assert jo.asked_again("షాప్ ఏ గంటల నుంచి ఏ గంటల వరకు తెరిచి ఉంటుంది?", log)
    assert not jo.asked_again("అయ్యో, ఎంత మంది ఉంటారు?", log)


def test_after_the_test_order_the_talk_knows_it(env):
    out, shop = _made(env)
    chicken = env["store"].products(shop, OWNER)[0]
    placed = env["desk"].place(OWNER, shop, {"client_txn_id": "test-0000001", "kind": "takeaway", "items": [{"product_id": chicken["id"], "qty": 1}]})
    env["desk"].confirm(shop, OWNER, placed["id"])
    brain = Brain([use("open_shop")], [say("సంతోషం!")])
    jt.turn(out["state"], "బాగుంది", opener=env["opener"], ask=brain)
    assert "test order came and was accepted" in str(brain.seen[0][1][-1])
