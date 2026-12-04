"""ASKODOX Desk (owner 2026-12-04): the shop's own phone / tablet at the entrance takes the order by itself -- a token for
the customer, the owner's rules decide like a customer order, and the money goes to the OWNER's UPI QR (never ASKODOX)."""
from datetime import datetime, timezone

import pytest

from app.services import pos_collect_refs
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_payment_alerts import PosPaymentAlerts
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000701"
CASHIER = "app-phone-9400000702"
T0 = datetime(2026, 12, 4, 5, 0, tzinfo=timezone.utc)  # 10:30 India time


@pytest.fixture()
def env(tmp_path):
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    rest = PosRestaurant(store)
    pushes = []
    desk = PosFrontDesk(store, rest, notify=lambda u, t, b, r, k, *rest_: pushes.append((u, t, r, k)),
                        pay_to=lambda owner, amount, note, ref: [])
    biz = store.create_business(OWNER, {"name": "Lakshmi Tiffins", "template": "restaurant", "state_code": "37"})["id"]
    store.set_member(biz, OWNER, "9400000702", "cashier")
    idli = store.add_product(biz, OWNER, {"name": "Idli", "unit": "plate", "price_paise": 4000})["id"]
    dosa = store.add_product(biz, OWNER, {"name": "Masala Dosa", "unit": "plate", "price_paise": 7000})["id"]
    alerts = PosPaymentAlerts(store, notify=lambda u, t, b, r, k, *rest_: pushes.append((u, t, r, k)))
    alerts._collect_method = lambda conn, b: {"upi_id": "lakshmi@okaxis", "payee_name": "Lakshmi Tiffins"}
    return desk, store, alerts, biz, idli, dosa, now, pushes


def _desk_order(desk, biz, items, txn):
    return desk.place(CASHIER, None, {"items": items, "kind": "takeaway", "client_txn_id": txn},
                      business_id=biz, source="desk_phone")


def test_desk_phone_order_gets_a_token_the_kitchen_sees(env):
    desk, _, _, biz, idli, dosa, _, pushes = env
    first = _desk_order(desk, biz, [{"product_id": idli, "qty": 2}], "desk-aaaa1111")
    second = _desk_order(desk, biz, [{"product_id": dosa, "qty": 1}], "desk-bbbb2222")
    assert first["token"] == 1 and second["token"] == 2
    assert first["source"] == "desk_phone" and first["notes"].startswith("Token 1")
    assert any(p[2] == f"/desk/{biz}" for p in pushes), "the shop hears a new order"
    # the same tap again (slow net) is the same order, no new token
    again = _desk_order(desk, biz, [{"product_id": idli, "qty": 2}], "desk-aaaa1111")
    assert again["id"] == first["id"]


def test_token_starts_again_the_next_india_day(env):
    desk, _, _, biz, idli, _, now, _ = env
    _desk_order(desk, biz, [{"product_id": idli}], "desk-cccc3333")
    now[0] = datetime(2026, 12, 4, 19, 0, tzinfo=timezone.utc)  # 00:30 India time on the 5th
    assert _desk_order(desk, biz, [{"product_id": idli}], "desk-dddd4444")["token"] == 1


def test_desk_phone_follows_the_owners_auto_accept_rules(env):
    desk, store, _, biz, idli, _, _, _ = env
    desk.set_order_rules(biz, OWNER, {"auto_accept": True})
    out = _desk_order(desk, biz, [{"product_id": idli}], "desk-eeee5555")
    assert out["stage"] == "accepted" and out["token"] == 1, "in stock + owner's rules kept = accepted by itself"


def test_desk_order_pays_to_the_owners_upi_and_is_marked_online(env):
    desk, store, alerts, biz, idli, dosa, _, _ = env
    order = _desk_order(desk, biz, [{"product_id": idli, "qty": 2}, {"product_id": dosa}], "desk-ffff6666")
    qr = pos_collect_refs.ask(store, alerts, biz, CASHIER, "desk", order["id"])
    assert qr["amount_paise"] == 15000 and qr["label"] == "Token 1" and "lakshmi@okaxis" in qr["upi_link"]
    assert pos_collect_refs.ask(store, alerts, biz, CASHIER, "desk", order["id"])["id"] == qr["id"], "one open QR"
    with store._tx() as conn:
        alerts._match_request(conn, biz, "ppe_desk", 15000)
    alerts.decide_request(biz, OWNER, qr["id"], "confirm")
    assert desk.order(biz, OWNER, order["id"])["pay_choice"] == "online"


def test_strangers_and_closed_orders_get_no_qr(env):
    desk, store, alerts, biz, idli, _, _, _ = env
    order = _desk_order(desk, biz, [{"product_id": idli}], "desk-gggg7777")
    with pytest.raises(PosError):
        pos_collect_refs.ask(store, alerts, biz, "app-phone-9400000999", "desk", order["id"])
    desk.reject(biz, OWNER, order["id"], "closed early")
    with pytest.raises(PosError):
        pos_collect_refs.ask(store, alerts, biz, CASHIER, "desk", order["id"])
