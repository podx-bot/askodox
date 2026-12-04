"""A shop's delivery order sent by courier (owner 2026-12-04: "కొరియర్ అనేది ట్రాన్సిట్ నెంబరు, AWB నెంబరు ఇచ్చేది"):
the shop types the courier + AWB from its receipt, the customer sees both with a tracking link that works for every
courier, and a wrong / missing number is refused. ASKODOX books nothing."""
import pytest

from app.services import courier_track as ct
from app.services.pos_frontdesk import QR_PREFIX
from app.services.pos_store import PosError

from tests.test_pos_frontdesk import CASHIER, COOK, CUSTOMER, _order, env  # noqa: F401  (fixture)


def test_courier_names_awb_and_a_link_that_works_for_any_courier():
    assert ct.courier_name("dtdc") == "DTDC"
    assert ct.courier_name("Speed Post") == "India Post"
    assert ct.courier_name("ఆర్టీసీ") == "APSRTC Parcel"
    assert ct.courier_name("Sri Balaji Transports") == "Sri Balaji Transports"  # any other courier, as typed
    assert ct.clean_awb(" D1234 5678 ") == "D1234 5678" and ct.clean_awb("LR-55/21") == "LR-55/21"
    assert ct.clean_awb("12") == "" and ct.clean_awb("<script>") == ""
    url = ct.track_url("dtdc", "D12345678")
    assert url == "https://www.google.com/search?q=DTDC+tracking+D12345678"
    assert ct.track_url("DTDC", "") == "" and ct.track_url("", "D12345678") == ""
    assert {"name": "APSRTC Parcel"} in ct.picks()


def _packed(desk, biz, biryani):
    order = _order(desk, f"{QR_PREFIX}{biz}", [{"product_id": biryani}], kind="delivery",
                   address="Arundelpet, Vijayawada", lat=16.5, lng=80.6)
    if order["stage"] == "placed":
        desk.confirm(biz, COOK, order["id"])
    desk.advance(biz, COOK, order["id"], "ready")
    desk.advance(biz, COOK, order["id"], "packed")
    return order


def test_sent_by_courier_instead_of_a_delivery_person_and_the_customer_sees_it(env):
    desk, store, rest, biz, table, biryani, fry, now, pushes = env
    order = _packed(desk, biz, biryani)
    with pytest.raises(PosError) as e:
        desk.advance(biz, COOK, order["id"], "out_for_delivery", courier="DTDC")
    assert e.value.code == "awb"
    with pytest.raises(PosError) as e:
        desk.advance(biz, COOK, order["id"], "out_for_delivery", awb="D12345678")
    assert e.value.code == "courier"
    out = desk.advance(biz, COOK, order["id"], "out_for_delivery", courier="dtdc", awb="D12345678")
    assert out["stage"] == "out_for_delivery" and out["assignee"] == "DTDC"
    assert (out["courier"], out["awb"]) == ("DTDC", "D12345678") and "DTDC+tracking+D12345678" in out["track_url"]
    told = [p for p in pushes if p[0] == CUSTOMER and p[3].endswith(":out_for_delivery:" + CUSTOMER)]
    assert told and told[-1][2] == f"/order-desk/track/{order['id']}", "the customer is told and lands on the order"
    mine = desk.view_mine(CUSTOMER, order["id"])
    assert mine["awb"] == "D12345678" and mine["track_url"]


def test_awb_typed_later_sends_a_packed_order_and_fixes_one_on_the_way(env):
    desk, store, rest, biz, table, biryani, fry, now, pushes = env
    order = _packed(desk, biz, biryani)
    out = desk.set_courier(biz, COOK, order["id"], "Speed Post", "EE123456789IN")
    assert out["stage"] == "out_for_delivery" and out["courier"] == "India Post"
    fixed = desk.set_courier(biz, COOK, order["id"], "India Post", "EE123456780IN")
    assert fixed["awb"] == "EE123456780IN" and fixed["stage"] == "out_for_delivery"
    with pytest.raises(PosError):
        desk.set_courier(biz, COOK, order["id"], "DTDC", "x")
    takeaway = _order(desk, f"{QR_PREFIX}{biz}", [{"product_id": biryani}], kind="takeaway", txn="t9t9t9t9")
    with pytest.raises(PosError) as e:
        desk.set_courier(biz, COOK, takeaway["id"], "DTDC", "D12345678")
    assert e.value.code == "kind"
    desk.advance(biz, COOK, order["id"], "delivered")
    desk.bill(biz, CASHIER, order["id"], [{"method": "cash", "amount_paise": 16000}])
    assert desk.advance(biz, CASHIER, order["id"], "done")["awb"] == "EE123456780IN"
