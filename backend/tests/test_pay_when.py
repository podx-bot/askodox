"""Owner 2026-12-22: the SELLER decides when the money is paid; the buyer hears it before the order and says yes or no.
Default = on arrival. Pay first: only after the shop accepts, straight to the shop, goods never leave before it."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services import pay_when
from app.services.payment_methods import PaymentMethods
from app.services.pos_delivery_jobs import PosDeliveryJobs
from app.services.pos_frontdesk import QR_PREFIX, PosFrontDesk
from app.services.pos_payment_alerts import PosPaymentAlerts
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore
from app.services.shop_order_rules import describe, parse_said

OWNER, BUYER = "app-phone-9400000301", "app-phone-9876500031"
T0 = datetime(2026, 12, 22, 6, 30, tzinfo=timezone.utc)


class Env:
    def __init__(self, tmp_path, upi=True):
        path = str(tmp_path / "first.db")
        self.now = [T0]
        self.store = PosStore(path, clock=lambda: self.now[0])
        self.pushes = []
        note = lambda u, t, b, r, k, **_: self.pushes.append((u, t, b, k))  # noqa: E731
        self.methods = PaymentMethods(path)
        self.desk = PosFrontDesk(self.store, PosRestaurant(self.store), notify=note)
        self.alerts = PosPaymentAlerts(self.store, notify=note, methods=self.methods)
        self.desk.collect = self.alerts
        pay_when.register(self.desk)
        self.biz = self.store.create_business(OWNER, {"name": "Test Hotel", "template": "restaurant", "state_code": "37"})["id"]
        self.item = self.store.add_product(self.biz, OWNER, {"name": "Test Tea", "unit": "pcs", "price_paise": 2000})["id"]
        if upi:
            self.methods.add(OWNER, {"kind": "upi", "upi_id": "test@ybl", "label": "shop", "is_default": True})

    def rule(self, *kinds):
        return self.desk.set_order_rules(self.biz, OWNER, {"pay_first": list(kinds)})

    def place(self, txn="txn-first-0001", kind="takeaway", **extra):
        body = {"items": [{"product_id": self.item}], "kind": kind, "client_txn_id": txn, **extra}
        if kind == "delivery":
            body.update(address="12 Main Road, Test Town", phone="9876500031")
        return self.desk.place(BUYER, f"{QR_PREFIX}{self.biz}", body)

    def order(self, oid):
        return self.desk.order(self.biz, OWNER, oid)

    def kitchen(self):
        return self.desk.restaurant.kitchen(self.biz, OWNER)

    def later(self, **delta):
        self.now[0] += timedelta(**delta)
        self.desk.escalate_due()


@pytest.fixture
def env(tmp_path):
    return Env(tmp_path)


def test_default_is_on_arrival_and_nothing_is_asked(env):
    order = env.place(pay_first_ask=True)
    assert order["pay_when"] == "arrival" and "pay_first" not in order


def test_no_upi_cannot_ask_for_money_first(tmp_path):
    with pytest.raises(PosError) as e:
        Env(tmp_path, upi=False).rule("delivery")
    assert e.value.code == "no_upi"


def test_buyer_is_asked_before_the_order_goes(env):
    env.rule("takeaway")
    with pytest.raises(PosError) as e:
        env.place(pay_first_ask=True)
    assert e.value.code == "pay_first" and "ASKODOX దగ్గర ఉండదు" in e.value.extra["te"] and e.value.extra["amount_paise"] == 2000
    assert env.desk.mine(BUYER) == []  # a no leaves nothing behind
    assert env.place(pay_first_ask=True, pay_first_ok=True)["pay_when"] == "first"
    old = env.place("txn-oldapp-001")  # an older app cannot ask: the order goes and its page says it
    assert old["pay_when"] == "first"


def test_other_kind_is_not_touched(env):
    env.rule("delivery")
    assert env.place()["pay_when"] == "arrival"


def test_whole_life_money_then_work_then_goods(env):
    env.rule("takeaway")
    order = env.place()
    assert order["stage"] == "accepted"  # the shop risks nothing, so a new buyer's order needs no extra yes
    pay = order["pay_first"]
    assert pay["state"] == "pay" and order["pay"][0]["upi_link"].startswith("upi://pay")
    assert env.kitchen() == []
    env.later(minutes=5)
    assert env.order(order["id"])["stage"] == "accepted"  # nothing is made before the money
    for stage in ("handed",):
        with pytest.raises(PosError) as e:
            env.desk.advance(env.biz, OWNER, order["id"], stage)
        assert e.value.code == "not_paid"
    # the bank message of exactly this amount only MATCHES
    with env.store._tx() as conn:
        env.alerts._match_request(conn, env.biz, "evt-1", pay["amount_paise"])
    assert env.order(order["id"])["pay_first"]["state"] == "seen"
    done = env.desk.pay_answer(env.biz, OWNER, order["id"], "yes")
    assert done["pay_first"]["state"] == "paid" and done["invoice"]["balance_paise"] == 0
    assert done["stage"] == "accepted"  # paid from home: NOT "handed over"
    assert len(env.kitchen()) == 1
    env.later(seconds=30)
    assert env.order(order["id"])["stage"] == "preparing"
    env.desk.advance(env.biz, OWNER, order["id"], "ready")
    assert env.desk.received_mine(BUYER, order["id"])["stage"] == "done"


def test_confirming_the_request_itself_pays_the_bill(env):
    env.rule("takeaway")
    order = env.place()
    with env.store._connect() as conn:
        request = pay_when.request_of(conn, order["id"])
    env.alerts.decide_request(env.biz, OWNER, request["id"], "confirm", checked_bank=True)
    assert env.order(order["id"])["pay_first"]["state"] == "paid"


def test_same_amount_orders_get_different_paise(env):
    env.rule("takeaway")
    a, b = env.place("txn-aaaa-0001"), env.place("txn-bbbb-0001")
    assert a["pay_first"]["amount_paise"] != b["pay_first"]["amount_paise"]
    paid = env.desk.pay_answer(env.biz, OWNER, b["id"], "yes")
    assert paid["invoice"]["balance_paise"] == 0 and paid["invoice"]["paid_paise"] == 2000  # never more than the bill


def test_unpaid_is_reminded_then_lapses_with_no_due(env):
    env.rule("takeaway")
    order = env.place()
    env.later(minutes=16)
    assert any("ఇంకా కట్టలేదు" in p[1] for p in env.pushes if p[0] == BUYER)
    env.later(minutes=45)
    got = env.order(order["id"])
    assert got["stage"] == "cancelled"
    with env.store._connect() as conn:
        assert conn.execute("SELECT status FROM pos_invoices").fetchone()["status"] == "cancelled"
        assert conn.execute("SELECT COALESCE(SUM(debit_paise - credit_paise), 0) AS b FROM pos_ledger").fetchone()["b"] == 0


def test_said_paid_never_lapses_and_no_asks_again(env):
    env.rule("takeaway")
    order = env.place()
    assert env.desk.said_paid(BUYER, order["id"])["pay_first"]["state"] == "said"
    assert any("వచ్చిందా" in p[1] for p in env.pushes if p[0] == OWNER)
    with pytest.raises(PosError):
        env.desk.cancel_mine(BUYER, order["id"])
    env.later(hours=3)
    assert env.order(order["id"])["stage"] == "accepted"
    assert env.desk.pay_answer(env.biz, OWNER, order["id"], "no")["pay_first"]["state"] == "pay"
    env.later(minutes=61)
    assert env.order(order["id"])["stage"] == "cancelled"


def test_buyer_cancels_free_before_paying(env):
    env.rule("takeaway")
    order = env.place()
    assert order["can_cancel"] or env.desk.view_mine(BUYER, order["id"])["can_cancel"]
    assert env.desk.cancel_mine(BUYER, order["id"])["stage"] == "cancelled"
    with env.store._connect() as conn:
        assert conn.execute("SELECT status FROM pos_invoices").fetchone()["status"] == "cancelled"


def test_send_it_money_later(env):
    env.rule("takeaway")
    order = env.place()
    got = env.desk.pay_answer(env.biz, OWNER, order["id"], "later")
    assert got["pay_when"] == "arrival" and len(env.kitchen()) == 1
    env.desk.advance(env.biz, OWNER, order["id"], "handed")


def test_turned_down_after_paying_the_shop_owes_it_back(env):
    env.rule("takeaway")
    order = env.place()
    env.desk.pay_answer(env.biz, OWNER, order["id"], "yes")
    got = env.desk.reject(env.biz, OWNER, order["id"], "stock over")
    assert got["refund"]["state"] == "owed" and got["refund"]["amount_paise"] == 2000
    assert any("తిరిగి ఇవ్వాలి" in p[2] for p in env.pushes if p[0] == BUYER)
    assert env.desk.pay_answer(env.biz, OWNER, order["id"], "returned")["refund"]["state"] == "returned"
    with env.store._connect() as conn:
        assert conn.execute("SELECT SUM(amount_paise) AS s FROM pos_payments").fetchone()["s"] == 0
        assert conn.execute("SELECT COALESCE(SUM(debit_paise - credit_paise), 0) AS b FROM pos_ledger").fetchone()["b"] == 0


def test_rule_change_never_touches_a_running_order(env):
    order = env.place()
    env.rule("takeaway")
    assert env.order(order["id"])["pay_when"] == "arrival"


def test_upi_removed_later_means_arrival(env):
    env.rule("takeaway")
    for m in env.methods.list(OWNER):
        env.methods.remove(OWNER, m["id"])
    assert env.place()["pay_when"] == "arrival"


def test_rider_cannot_take_an_unpaid_pay_first_parcel(env):
    env.rule("delivery")
    order = env.place(kind="delivery")
    jobs = PosDeliveryJobs(env.store, collect=env.alerts)
    job = jobs.create(env.biz, OWNER, {"to": "12 Main Road", "item": "Tea", "collect_paise": 2000, "ask": [OWNER], "auto_first": True,
                                       "desk_order_id": order["id"], "once": True})
    if job["status"] == "asking":
        job = jobs.answer(OWNER, job["id"], "now")
    with pytest.raises(PosError) as e:
        jobs.step(OWNER, job["id"], "picked")
    assert e.value.code == "not_paid"
    env.desk.pay_answer(env.biz, OWNER, order["id"], "yes")
    assert jobs.step(OWNER, job["id"], "picked")["collect_paise"] == 0  # paid online: nothing is asked at the door


def test_door_money_is_live_and_paid_before_is_refused(env):
    order = env.place(kind="delivery")
    if order["stage"] == "placed":
        env.desk.confirm(env.biz, OWNER, order["id"])
    jobs = PosDeliveryJobs(env.store, collect=env.alerts)
    job = jobs.create(env.biz, OWNER, {"to": "12 Main Road", "item": "Tea", "collect_paise": 2000, "ask": [OWNER], "auto_first": True,
                                       "desk_order_id": order["id"], "once": True})
    if job["status"] == "asking":
        jobs.answer(OWNER, job["id"], "now")
    jobs.step(OWNER, job["id"], "picked")
    with pytest.raises(PosError) as e:
        jobs.step(OWNER, job["id"], "done", "prepaid")
    assert e.value.code == "not_prepaid"
    qr = jobs.collect_upi(OWNER, job["id"])
    env.alerts.decide_request(env.biz, OWNER, qr["id"], "confirm", checked_bank=True)
    assert env.order(order["id"])["invoice"]["balance_paise"] == 0


@pytest.mark.parametrize("text,want", [
    ("డెలివరీకి ముందే డబ్బు కట్టాలి", ["delivery"]),
    ("5 km దాటితే ముందే కట్టాలి", ["delivery", "takeaway"]),
    ("500 కంటే తక్కువ అయితే ముందే కట్టాలి", ["delivery", "takeaway"]),
    ("క్యాష్ ఆన్ డెలివరీ పెట్టండి", []),
    ("COD వద్దు", ["delivery", "takeaway"]),
    ("munde dabbu kattali", ["delivery", "takeaway"]),
])
def test_spoken_rule_is_only_about_the_money(text, want):
    got = parse_said(text)
    assert got["pay_first"] == want and got["found"] == ["pay_first"]


def test_no_advance_for_one_kind_leaves_the_other(env):
    got = parse_said("delivery no advance payment")
    assert got["found"] == ["pay_first_off"]  # and never "delivery off"
    env.rule("delivery", "takeaway")
    assert env.desk.say_order_rules(env.biz, OWNER, "delivery no advance payment")["pay_first"] == ["takeaway"]


def test_spoken_rule_keeps_the_other_clause():
    got = parse_said("కనీసం 200, డెలివరీకి ముందే డబ్బు")
    assert got["min_order_paise"] == 20000 and got["pay_first"] == ["delivery"]
    assert "ముందే డబ్బు" in describe({"auto_accept": True, "pay_first": ["delivery"]})


def test_web_link_paid_button_has_its_own_path():
    """The print order page already owns /paid; the pay-first button must never shadow it."""
    from app.api.routes import pos_print_web, shop_links
    from app.services import shop_link_pages as pages

    paths = [r.path for r in shop_links.page_router.routes] + [r.path for r in pos_print_web.router.routes]
    assert paths.count("/s/{slug}/o/{token}/paid") == 1 and paths.count("/s/{slug}/o/{token}/paid-first") == 1
    html = pages.status_html({"slug": "demo", "name": "Test Shop", "color": "#0a0"}, {
        "stage": "accepted", "flow": ["placed", "accepted"], "items": [], "kind": "takeaway",
        "invoice": {"number": "1", "total_paise": 2000, "balance_paise": 2000},
        "pay": [{"upi_link": "upi://pay?pa=a@b", "amount_paise": 2003}], "pay_first": {"state": "pay", "te": "₹20.03 కట్టండి"}}, "tok")
    assert "/s/demo/o/tok/paid-first" in html and "₹20.03 UPI" in html


def test_said_in_chat_without_upi_says_what_to_do(tmp_path):
    """Phone test 2026-12-23: the refusal was silent, so the owner saw no answer at all."""
    e = Env(tmp_path, upi=False)
    out = e.desk.say_order_rules(e.biz, OWNER, "డెలివరీకి కస్టమర్లు ముందే డబ్బు కట్టాలి", True, dry_run=True)
    assert out["would_change"] is False and "UPI" in out["reply"]


def test_said_in_chat_shows_the_change_and_saves_nothing(env):
    out = env.desk.say_order_rules(env.biz, OWNER, '"డెలివరీకి కస్టమర్లు ముందే డబ్బు కట్టాలి"', True, dry_run=True)
    assert out["would_change"] is True and out["changed"] == ["pay_first"] and out["pay_first"] == ["delivery"]
    assert env.desk.order_rules(env.biz, OWNER)["pay_first"] == []


@pytest.mark.parametrize("text", ["ముందే డబ్బు కట్టడం ఎలా పని చేస్తుంది?", "how does pay first work", "डिलीवरी से पहले पैसे कैसे दें"])
def test_a_question_about_the_rule_offers_no_change(env, text):
    out = env.desk.say_order_rules(env.biz, OWNER, text, True, dry_run=True)
    assert out["reply"] == "" and out["would_change"] is False


@pytest.mark.parametrize("text,key", [
    ("delivery ki munde dabbulu kattali", "pay_first"), ("Customers must pay first for delivery", "pay_first"),
    ("ग्राहक डिलीवरी से पहले पैसे दें", "pay_first"), ("కస్టమర్లు డెలివరీ అందాక డబ్బు కడితే చాలు", "pay_first"),
    ("రాత్రి 10 తర్వాత ఆర్డర్లు వద్దు", "close_after"), ("కనీసం 200 ఆర్డర్ ఉండాలి", "min_order_paise")])
def test_a_rule_said_plainly_is_offered(env, text, key):
    out = env.desk.say_order_rules(env.biz, OWNER, text, True, dry_run=True)
    assert out["would_change"] is True, out["reply"]
    assert key in out["changed"] or key.split("_")[0] in " ".join(out["changed"]), out["changed"]
