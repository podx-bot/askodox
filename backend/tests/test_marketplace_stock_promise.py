"""Owner 2026-12-11 (marketplace gaps): an open order holds its items, a buyer never orders more than is left, every
order carries an honest "reaches you by" time, the order page has the return button, safe-pay orders wait hidden."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services import delivery_promise
from app.services.pos_frontdesk import QR_PREFIX, PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000201"
BUYER = "app-phone-9876500001"
BUYER2 = "app-phone-9876500002"
T0 = datetime(2026, 12, 11, 6, 0, tzinfo=timezone.utc)  # 11:30 AM India


@pytest.fixture()
def env(tmp_path):
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    pushes = []
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda u, t, b, r, k: pushes.append((u, t, r, k)))
    biz = store.create_business(OWNER, {"name": "Sri Kirana", "template": "kirana", "invoice_prefix": "SK",
                                         "state_code": "37"})["id"]
    oil = store.add_product(biz, OWNER, {"name": "Sunflower Oil 1L", "unit": "pcs", "price_paise": 15000,
                                         "track_stock": True, "opening_stock_milli": 3000})["id"]
    rice = store.add_product(biz, OWNER, {"name": "Rice 5kg", "unit": "pcs", "price_paise": 40000})["id"]
    return desk, store, biz, oil, rice, now, pushes


def _place(desk, user, biz, items, txn, **extra):
    return desk.place(user, f"{QR_PREFIX}{biz}", {"items": items, "client_txn_id": txn, "kind": "takeaway", **extra})


def _stock(desk, biz, pid):
    with desk.store._connect() as conn:
        return desk.store._stock_map(conn, biz).get(pid, 0)


def test_open_order_holds_and_short_is_asked(env):
    desk, store, biz, oil, rice, now, pushes = env
    if _stock(desk, biz, oil) != 3000:  # opening stock key differs on older stores
        store.stock_move(biz, OWNER, {"kind": "count", "product_id": oil, "qty_milli": 3000})
    with store._tx() as conn:  # the owner looks at every order himself (no automatic yes)
        conn.execute("INSERT OR REPLACE INTO pos_order_rules (business_id, auto_accept, updated_at) VALUES (?, 0, ?)",
                     (biz, T0.isoformat()))
    first = _place(desk, BUYER, biz, [{"product_id": oil, "qty": 2}], "txn-hold-0001")
    assert first["stage"] == "placed"
    menu = {m["id"]: m for m in desk.resolve(f"{QR_PREFIX}{biz}", BUYER2)["menu"]}
    assert menu[oil]["available"] and menu[oil]["only_left"] == 1  # 3 - 2 held
    assert "only_left" not in menu[rice]  # untracked: never a count
    with pytest.raises(PosError) as e:
        _place(desk, BUYER2, biz, [{"product_id": oil, "qty": 2}], "txn-hold-0002")
    assert e.value.status == 409 and e.value.code == "short" and e.value.extra["left_milli"] == 1000
    assert _place(desk, BUYER2, biz, [{"product_id": oil, "qty": 1}], "txn-hold-0003")["stage"] == "placed"
    menu = {m["id"]: m for m in desk.resolve(f"{QR_PREFIX}{biz}", BUYER2)["menu"]}
    assert menu[oil]["available"] is False
    # the hold lapses after 30 minutes: the shop never looked, the item is free again
    now[0] = T0 + timedelta(minutes=31)
    menu = {m["id"]: m for m in desk.resolve(f"{QR_PREFIX}{biz}", BUYER2)["menu"]}
    assert menu[oil]["available"] and menu[oil]["only_left"] == 3
    # the counter (staff) is never stopped by holds
    staff = desk.place(OWNER, None, {"items": [{"product_id": oil, "qty": 5}], "client_txn_id": "txn-counter-01"},
                       business_id=biz, source="counter")
    assert staff["stage"] == "placed"


def test_auto_accept_counts_other_holds(env):
    desk, store, biz, oil, rice, now, pushes = env
    if _stock(desk, biz, oil) != 3000:
        store.stock_move(biz, OWNER, {"kind": "count", "product_id": oil, "qty_milli": 3000})
    # owner 2026-12-12: only a returning buyer's cash order is accepted by itself -- this buyer collected one before
    first = _place(desk, BUYER, biz, [{"product_id": rice, "qty": 1}], "txn-auto-0000")
    assert first["stage"] == "placed"  # a new buyer's cash order: the shop says yes / no
    with store._tx() as conn:
        conn.execute("UPDATE pos_desk_orders SET stage = 'done', delivered_at = ? WHERE id = ?", (T0.isoformat(), first["id"]))
    one = _place(desk, BUYER, biz, [{"product_id": oil, "qty": 3}], "txn-auto-0001")
    assert one["stage"] == "accepted"  # in stock, its own hold not counted against itself
    assert one["promise"]["how"] == "pickup" and "సిద్ధం" in one["promise"]["te"]


def test_promise_hours_kinds_and_courier(env):
    desk, store, biz, oil, rice, now, pushes = env
    with store._connect() as conn:
        p = delivery_promise.promise(conn, biz, "takeaway", T0)
        assert p["how"] == "pickup" and datetime.fromisoformat(p["by"]) == T0 + timedelta(minutes=20)
        late = datetime(2026, 12, 11, 17, 0, tzinfo=timezone.utc)  # 10:30 PM India: next morning 9 + 20 min
        p = delivery_promise.promise(conn, biz, "delivery", late, km=2.2)
        at = datetime.fromisoformat(p["by"]).astimezone(delivery_promise.IST)
        assert p["how"] == "delivery" and at.hour == 9 and at.minute in (35, 40)
        assert delivery_promise.describe(p["by"], p["how"], late)["te"].startswith("రేపు")
        assert delivery_promise.promise(conn, biz, "delivery", T0, km=60)["how"] == "courier"
    desk.set_order_rules(biz, OWNER, {"max_km": 5})
    with store._connect() as conn:
        assert delivery_promise.promise(conn, biz, "delivery", T0, km=7)["how"] == "no_delivery"
    assert delivery_promise._profile_hours("9:00 AM - 9:30 PM") == ("09:00", "21:30")


def test_awaiting_pay_is_hidden_then_released_or_lapses(env):
    desk, store, biz, oil, rice, now, pushes = env
    pushes.clear()
    waiting = desk.place(BUYER, f"{QR_PREFIX}{biz}", {"items": [{"product_id": rice, "qty": 1}],
                                                      "client_txn_id": "txn-escrow-001", "kind": "takeaway"},
                         source="cart", awaiting_pay=True, basket_id="bsk_test")
    assert waiting["stage"] == "awaiting_pay" and waiting["pay_choice"] == "escrow" and waiting["basket_id"] == "bsk_test"
    assert not pushes  # the shop hears nothing yet
    assert desk.orders(biz, OWNER)["orders"] == []
    with pytest.raises(PosError):
        desk.order(biz, OWNER, waiting["id"])
    out = desk.release_awaiting(waiting["id"])
    assert out["stage"] in ("placed", "accepted") and any(p[0] == OWNER for p in pushes)
    assert desk.release_awaiting(waiting["id"]) is None  # once only
    lapse = desk.place(BUYER, f"{QR_PREFIX}{biz}", {"items": [{"product_id": rice, "qty": 1}],
                                                    "client_txn_id": "txn-escrow-002", "kind": "takeaway"},
                       source="cart", awaiting_pay=True)
    now[0] = T0 + timedelta(minutes=16)
    assert desk.escalate_due() >= 0
    assert desk.view_mine(BUYER, lapse["id"])["stage"] == "cancelled"


def test_delivered_at_and_return_button(env):
    desk, store, biz, oil, rice, now, pushes = env
    order = desk.place(BUYER, f"{QR_PREFIX}{biz}", {"items": [{"product_id": rice, "qty": 1}], "client_txn_id": "txn-ret-0001",
                                                    "kind": "takeaway"})
    if order["stage"] == "placed":
        desk.confirm(biz, OWNER, order["id"])
    fresh = desk.view_mine(BUYER, order["id"])
    if not fresh["invoice"]:
        desk.bill(biz, OWNER, order["id"], [{"method": "cash", "amount_paise": 40000}])
    for stage in ("ready", "packed", "handed"):
        try:
            desk.advance(biz, OWNER, order["id"], stage)
        except PosError:
            pass
    mine = desk.view_mine(BUYER, order["id"])
    assert mine["stage"] == "handed" and mine["delivered_at"]
    assert mine["can_return"] is True and mine["return_invoice_id"] == mine["invoice"]["id"]


def test_camera_count_becomes_online_stock(env):
    desk, store, biz, oil, rice, now, pushes = env
    card = desk.count_to_stock(biz, OWNER, rice, 12)
    assert card["saved"] is False and card["stock_new"] == 12 and "అవును / సరిచెయ్యి / కాదు" in card["reply"]
    saved = desk.count_to_stock(biz, OWNER, rice, 12, save=True)
    assert saved["saved"] is True
    menu = {m["id"]: m for m in desk.resolve(f"{QR_PREFIX}{biz}", BUYER)["menu"]}
    assert menu[rice]["available"] is True and "only_left" not in menu[rice]
    with store._connect() as conn:
        assert store._stock_map(conn, biz)[rice] == 12000
