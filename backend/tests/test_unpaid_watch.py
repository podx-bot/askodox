"""Owner 2026-12-24: "maybe they forgot to pay" -- the owner and the cashier are asked once, gently; only a person's yes writes
money, and nothing already decided is asked about."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services import unpaid_watch
from app.services.pos_store import PosError
from tests.test_counter_delivery import OWNER, env  # noqa: F401  (the same small shop)

CASHIER, WAITER, BUYER = "app-phone-9400000803", "app-phone-9400000804", "app-phone-9400000805"


class Shop:
    def __init__(self, env):
        self.store, self.desk, _, self.shop, self.item, _ = env
        for phone, role in ((CASHIER, "cashier"), (WAITER, "waiter")):
            self.store.set_member(self.shop, OWNER, phone[-10:], role, label=role)
            with self.store._tx() as conn:
                conn.execute("UPDATE pos_members SET app_user_id = ? WHERE phone_key = ?", (phone, phone[-10:]))
        self.sent, self.n = [], 0
        self.desk.notify = lambda user, title, body, route, key, **kw: self.sent.append((user, title, body, route, key, kw))
        self.at = datetime.now(timezone.utc)
        self.desk._now = lambda: self.at
        self.watch = unpaid_watch.UnpaidWatch(self.desk)

    def order(self, stage="handed", source="counter", kind="takeaway", user=OWNER, qty=2, **extra):
        self.n += 1
        body = {"items": [{"product_id": self.item, "qty": qty}], "client_txn_id": f"unpaid-{self.n:06d}", "kind": kind, **extra}
        made = self.desk.place(user, f"ASKODOX-ORDER:{self.shop}", body) if source == "shop_qr" \
            else self.desk.place(user, None, body, business_id=self.shop, source=source)
        if made["stage"] == "placed":
            self.desk.confirm(self.shop, OWNER, made["id"], counter=source == "counter")
        if stage:
            self.desk.advance(self.shop, OWNER, made["id"], stage)
        self.sent.clear()
        return made["id"]

    def later(self, **delta):
        self.at += timedelta(**delta)
        return self.watch.tick()

    def asks(self, user=OWNER):
        return self.watch.mine(user)["asks"]

    def unpaid_pushes(self):
        return [s for s in self.sent if s[4].startswith("unpaid:")]

    def bills(self):
        with self.store._connect() as conn:
            return [dict(r) for r in conn.execute("SELECT * FROM pos_invoices WHERE business_id = ? AND status = 'issued'", (self.shop,))]

    def money(self):
        with self.store._connect() as conn:
            return sorted((r["method"], r["amount_paise"]) for r in conn.execute(
                "SELECT method, amount_paise FROM pos_payments WHERE business_id = ?", (self.shop,)))

    def upi(self, amount, event="ev1"):
        from app.services.pos_payment_alerts import SCHEMA

        with self.store._tx() as conn:
            for sql in SCHEMA:
                if "pos_payment_events" in sql or "pos_payment_requests" in sql:
                    conn.execute(sql)
            if "ref_key" not in {r[1] for r in conn.execute("PRAGMA table_info(pos_payment_requests)")}:
                conn.execute("ALTER TABLE pos_payment_requests ADD COLUMN ref_key TEXT")
            conn.execute("INSERT INTO pos_payment_events (id, business_id, fingerprint, amount_paise, source_app, source_label, status,"
                         " verification, detected_at, received_at, reported_by, expires_at) VALUES (?,?,?,?,'x','PhonePe','s','v',?,?,?,'9')",
                         (event, self.shop, event, amount, self.at.isoformat(), self.at.isoformat(), OWNER))


@pytest.fixture()
def shop(env):  # noqa: F811
    return Shop(env)


def test_asked_after_two_minutes_only_owner_and_cashier_never_spoken(shop):
    shop.order()
    assert shop.later(minutes=1)["asked"] == 0
    assert shop.later(minutes=1, seconds=5)["asked"] == 1
    pushes = shop.unpaid_pushes()
    assert {p[0] for p in pushes} == {OWNER, CASHIER} and all(p[3] == "/?unpaid=1" and not p[5] for p in pushes)
    assert "₹80 ఇంకా రాలేదు" in pushes[0][1] and "టోకెన్ 1" in pushes[0][2]
    ask = shop.asks()[0]
    assert (ask["amount_paise"], ask["token"], ask["why"], ask["minutes"], ask["can_cancel"]) == (8000, 1, "given", 2, True)
    assert shop.asks(CASHIER)[0]["can_cancel"] is False and shop.asks(WAITER) == [] and shop.asks(BUYER) == []


def test_one_more_message_then_quiet_and_in_the_day_close(shop):
    shop.order()
    shop.later(minutes=3)
    assert shop.later(minutes=4)["again"] == 0 and shop.later(minutes=2)["again"] == 1
    assert shop.later(minutes=20) == {"asked": 0, "again": 0}
    with shop.store._connect() as conn:
        day = shop.store._day(conn, shop.shop, shop.at.astimezone(unpaid_watch.IST).date().isoformat())
    assert day["unpaid"]["count"] in (0, 1)  # 0 only when the test runs over midnight in India
    with shop.store._connect() as conn:
        date = conn.execute("SELECT local_date FROM pos_unpaid_asks").fetchone()[0]
        assert unpaid_watch.day_unpaid(conn, shop.shop, date) == {"count": 1, "paise": 8000}


def test_yes_writes_the_whole_amount_once(shop):
    shop.order()
    shop.later(minutes=3)
    ask = shop.asks(CASHIER)[0]
    with pytest.raises(PosError) as e:
        shop.watch.answer(shop.shop, CASHIER, ask["id"], "yes", total_paise=7000)
    assert e.value.code == "price_changed" and shop.money() == []
    out = shop.watch.answer(shop.shop, CASHIER, ask["id"], "yes", total_paise=8000)
    assert (out["state"], out["due_paise"]) == ("paid", 0) and shop.money() == [("cash", 8000)] and len(shop.bills()) == 1
    with pytest.raises(PosError) as e:
        shop.watch.answer(shop.shop, OWNER, ask["id"], "yes", total_paise=8000)
    assert e.value.code == "already_answered" and shop.money() == [("cash", 8000)] and shop.asks() == []
    assert shop.desk.order(shop.shop, OWNER, ask["order_id"])["stage"] == "done"


def test_no_asks_once_more_and_a_late_yes_still_works(shop):
    shop.order()
    shop.later(minutes=3)
    ask = shop.asks()[0]
    assert shop.watch.answer(shop.shop, OWNER, ask["id"], "no")["again"] is True
    assert shop.asks() == [] and shop.later(minutes=6)["again"] == 1 and len(shop.asks()) == 1
    assert shop.watch.answer(shop.shop, OWNER, ask["id"], "no")["again"] is False
    assert shop.later(minutes=30) == {"asked": 0, "again": 0} and shop.asks() == []
    assert shop.watch.answer(shop.shop, OWNER, ask["id"], "yes", total_paise=8000)["state"] == "paid"


def test_part_and_due_go_on_the_customers_account(shop):
    shop.order()
    shop.later(minutes=3)
    ask = shop.asks()[0]
    with pytest.raises(PosError) as e:
        shop.watch.answer(shop.shop, OWNER, ask["id"], "edit", how="part", amount_paise=5000, total_paise=8000)
    assert e.value.code == "customer" and shop.money() == [] and len(shop.asks()) == 1  # still open, nothing written
    out = shop.watch.answer(shop.shop, OWNER, ask["id"], "edit", how="part", amount_paise=5000, total_paise=8000, name="Ramana")
    assert (out["state"], out["due_paise"]) == ("credit", 3000) and out["pay_date"] and shop.money() == [("cash", 5000)]
    assert shop.later(minutes=30) == {"asked": 0, "again": 0} and shop.asks() == []
    shop.order()
    shop.later(minutes=3)
    out = shop.watch.answer(shop.shop, OWNER, shop.asks()[0]["id"], "edit", how="due", total_paise=8000, phone="9400000899")
    assert (out["state"], out["due_paise"]) == ("credit", 8000) and shop.money() == [("cash", 5000)]


def test_goods_not_taken_needs_the_right_and_writes_no_money(shop):
    oid = shop.order()
    shop.later(minutes=3)
    ask = shop.asks()[0]
    with pytest.raises(PosError) as e:
        shop.watch.answer(shop.shop, CASHIER, ask["id"], "edit", how="cancel")
    assert e.value.status == 403
    assert shop.watch.answer(shop.shop, OWNER, ask["id"], "edit", how="cancel")["state"] == "cancelled"
    assert shop.desk.order(shop.shop, OWNER, oid)["stage"] == "rejected" and shop.money() == [] and shop.bills() == []
    with pytest.raises(PosError):
        shop.watch.answer(shop.shop, WAITER, ask["id"], "no")


def test_upi_notice_is_named_never_believed_and_used_once(shop):
    shop.order()
    shop.upi(8000)
    shop.later(minutes=3)
    ask = shop.asks()[0]
    assert ask["upi"] == {"event_id": "ev1", "own": False, "app": "PhonePe"} and shop.money() == []
    out = shop.watch.answer(shop.shop, OWNER, ask["id"], "yes", method="upi", total_paise=8000, upi_event_id="ev1")
    assert out["state"] == "paid" and shop.money() == [("upi", 8000)]
    shop.order()
    shop.later(minutes=3)
    assert shop.asks()[0]["upi"] is None  # that notice already paid the first one


def test_two_customers_with_one_amount_are_never_guessed(shop):
    shop.order()
    shop.order()
    shop.upi(8000)
    shop.later(minutes=3)
    assert [a["upi"] for a in shop.asks()] == [None, None]
    assert len({p[4].split(":")[1] for p in shop.unpaid_pushes()}) == 1 and "2 బిల్లుల" in shop.unpaid_pushes()[0][1]  # one message


def test_paid_another_way_takes_the_question_away(shop):
    oid = shop.order()
    shop.later(minutes=3)
    shop.desk.bill(shop.shop, OWNER, oid, pay_full={"method": "cash"})
    assert shop.asks() == [] and shop.later(minutes=10)["again"] == 0


def test_a_bill_made_on_the_table_page_is_not_asked(shop):
    oid = shop.order()
    with shop.store._connect() as conn:
        pos_order = conn.execute("SELECT pos_order_id FROM pos_desk_orders WHERE id = ?", (oid,)).fetchone()[0]
    shop.desk.restaurant.bill(shop.shop, OWNER, pos_order, {"client_txn_id": "table-page-1", "include_unsent": True,
                                                            "payments": [{"method": "cash", "amount_paise": 8000}]})
    assert shop.later(minutes=3)["asked"] == 0


def test_app_order_asked_once_handed_but_not_after_a_deliberate_credit(shop):
    oid = shop.order(source="shop_qr", user=BUYER, name="Sita", phone="9400000805")
    with shop.store._connect() as conn:
        invoice = conn.execute("SELECT invoice_id FROM pos_desk_orders WHERE id = ?", (oid,)).fetchone()[0]
        customer = conn.execute("SELECT customer_id FROM pos_invoices WHERE id = ?", (invoice,)).fetchone()[0]
    assert invoice and customer
    shop.later(minutes=3)
    assert shop.asks()[0]["customer_known"] is True
    shop.store.collect(shop.shop, OWNER, customer, {"client_txn_id": "account-pay-1", "method": "cash", "amount_paise": 8000})
    assert shop.asks() == []  # taken on the account: a yes here would count it twice
    own = shop.order()
    shop.desk.bill(shop.shop, OWNER, own, payments=[], customer_id=customer, client_txn_id="credit-on-purpose")
    assert shop.later(minutes=3)["asked"] == 0


def test_ready_parcel_of_the_counter_waits_twenty_minutes_an_app_buyer_not_come_yet_is_never_asked(shop):
    shop.order(stage="ready")
    shop.order(stage="ready", source="shop_qr", user=BUYER, name="Sita", phone="9400000805")
    assert shop.later(minutes=10)["asked"] == 0
    assert shop.later(minutes=11)["asked"] == 1
    assert shop.asks()[0]["why"] == "ready"


def test_off_wait_old_and_closed_days_stay_quiet(shop):
    with pytest.raises(PosError):
        shop.watch.set_settings(shop.shop, CASHIER, on=False)
    assert shop.watch.set_settings(shop.shop, OWNER, wait_min=5) == {"on": True, "wait_min": 5}
    shop.order()
    assert shop.later(minutes=3)["asked"] == 0 and shop.later(minutes=3)["asked"] == 1
    shop.watch.set_settings(shop.shop, OWNER, on=False)
    shop.order()
    assert shop.later(minutes=10)["asked"] == 0
    shop.watch.set_settings(shop.shop, OWNER, on=True)
    assert shop.later(hours=3)["asked"] == 0


def test_a_failed_step_leaves_the_question_open_and_writes_nothing(shop, monkeypatch):
    shop.order()
    shop.later(minutes=3)
    ask = shop.asks()[0]
    real = shop.desk.bill
    monkeypatch.setattr(shop.desk, "bill", lambda *a, **k: (_ for _ in ()).throw(RuntimeError("net")))
    with pytest.raises(RuntimeError):
        shop.watch.answer(shop.shop, OWNER, ask["id"], "yes", total_paise=8000)
    monkeypatch.setattr(shop.desk, "bill", real)
    assert len(shop.asks()) == 1
    assert shop.watch.answer(shop.shop, OWNER, ask["id"], "yes", total_paise=8000)["state"] == "paid" and shop.money() == [("cash", 8000)]
