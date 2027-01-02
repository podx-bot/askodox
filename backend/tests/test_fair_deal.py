"""Owner 2026-12-25: late, leaned, broken, bad -> keep it and pay less; looked at once, the second time staff see it."""
import base64
import io
from datetime import timedelta

import pytest

from app.services import change_money, fair_deal as fd, pay_when
from app.services.delivery_track_page import render
from app.services.pos_store import PosError
from tests.test_change_money import BUYER, KIRAN, _buy, _given
from tests.test_counter_delivery import OWNER, RAVI, env  # noqa: F401

RULE = {"late_pct": 10, "small_pct": 15, "big_pct": 30, "max_paise": 10000}


def _photo():
    from PIL import Image

    out = io.BytesIO()
    Image.new("RGB", (40, 40), "red").save(out, "JPEG")
    return base64.b64encode(out.getvalue()).decode()


def _work(env, sent=None, verdict="matches"):
    return fd.FairDeal(env[0], (lambda *a: sent.append(a)) if sent is not None else None,
                       lambda photos, reason, items, packing: {"verdict": verdict, "seen_te": "వంగింది", "seen_en": "It leaned"})


def _out(env, txn, **extra):
    """An accepted, billed delivery on its way."""
    order = _buy(env, txn, **extra)
    job, _ = _given(env, order)
    env[2].step(RAVI, job, "picked")
    env[1].advance(env[3], OWNER, order["id"], "out_for_delivery")
    return order["id"], job


def _due(env, oid):
    with env[0]._connect() as conn:
        inv = conn.execute("SELECT invoice_id FROM pos_desk_orders WHERE id = ?", (oid,)).fetchone()["invoice_id"]
        return pay_when.due_paise(conn, inv)


def _code(call, *args, **kw):
    with pytest.raises(PosError) as got:
        call(*args, **kw)
    return got.value.code


def test_leaned_cake_kept_and_paid_less(env):
    store, desk, jobs, shop, _, _ = env
    sent, work = [], None
    work = _work(env, sent)
    work.set_rule(shop, OWNER, RULE)
    oid, job = _out(env, "fair-00001")
    got = work.report(oid, "leaned", photos=[_photo()], customer=BUYER)
    case = got["cases"][0]
    assert (case["status"], case["offer_paise"]) == ("offered", 6000) and got["kinds"] == []
    assert "mark" not in case and "verdict" not in case
    assert _code(work.answer, oid, case["id"], "yes", 5000, customer=BUYER) == "changed"
    assert _code(work.answer, oid, case["id"], "yes", 6000, customer=KIRAN) == "order"
    done = work.answer(oid, case["id"], "yes", 6000, customer=BUYER)["cases"][0]
    assert (done["status"], done["less_paise"], done["back_paise"]) == ("closed", 6000, 0)
    assert _due(env, oid) == 34000 and any(s[0] == RAVI and "₹340" in s[1] for s in sent)
    assert jobs.mine(RAVI)["running"][0]["collect_paise"] == 34000
    with store._connect() as conn:
        order = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (oid,)).fetchone())
        assert change_money.due(conn, order) == 34000
        assert pay_when.received_paise(conn, order["invoice_id"]) == 0
    mine = desk.mine(BUYER)["orders"][0] if isinstance(desk.mine(BUYER), dict) else desk.mine(BUYER)[0]
    assert mine["invoice"]["less_paise"] == 6000 and mine["invoice"]["paid_paise"] == 0
    desk.bills.settle(shop, OWNER, order["invoice_id"], "cash", client_txn_id="settle-000001")
    assert _due(env, oid) == 0
    note = store.create_credit_note(shop, OWNER, order["invoice_id"], {"client_txn_id": "back-0000001", "reason": "return", "lines": [
        {"line_no": 1, "qty_milli": 10000}], "refund": {"method": "cash", "full": True}})
    with store._connect() as conn:  # never more back than was paid
        assert conn.execute("SELECT amount_paise FROM pos_payments WHERE invoice_id = ?", (note["id"],)).fetchone()[0] == -34000


@pytest.mark.parametrize("verdict,photos", [("not_seen", 1), ("unclear", 1), ("matches", 0)])
def test_a_photo_that_shows_nothing_only_goes_to_the_shop(env, verdict, photos):
    sent = []
    work = _work(env, sent, verdict)
    work.set_rule(env[3], OWNER, RULE)
    oid, _ = _out(env, "fair-00002")
    case = work.report(oid, "broken", photos=[_photo()] * photos, customer=BUYER)["cases"][0]
    assert case["status"] == "asked" and sent[-1][0] == OWNER
    shop = work.shop_view(env[3], OWNER)["cases"][0]
    assert shop["suggest_paise"] == 10000 and len(shop["photos"]) == photos and "mark" not in shop


def test_no_rule_the_owner_names_it_the_customer_counters_once(env):
    work, shop = _work(env), env[3]
    oid, _ = _out(env, "fair-00003")
    case = work.report(oid, "bad", photos=[_photo()], customer=BUYER)["cases"][0]
    assert case["status"] == "asked"
    assert _code(work.decide, shop, KIRAN, case["id"], "yes", 12000) in ("business", "forbidden", "permission", "not_member")
    assert _code(work.decide, shop, OWNER, case["id"], "change", 12000, 50000) == "fair_amount"
    work.decide(shop, OWNER, case["id"], "change", 12000, 4000)
    asked = work.answer(oid, case["id"], "change", 4000, 8000, customer=BUYER)["cases"][0]
    assert asked["status"] == "asked" and not asked["can_change"]
    work.decide(shop, OWNER, case["id"], "yes", 8000)
    assert _due(env, oid) == 32000


def test_the_goods_go_back_with_the_ordinary_return(env):
    work, shop = _work(env), env[3]
    oid, _ = _out(env, "fair-00004")
    case = work.report(oid, "wrong", photos=[_photo()], customer=BUYER)["cases"][0]
    work.decide(shop, OWNER, case["id"], "yes", case["offer_paise"])
    work.answer(oid, case["id"], "no", case["offer_paise"], customer=BUYER)
    work.decide(shop, OWNER, case["id"], "yes", case["offer_paise"])
    got = work.view(oid, BUYER)["cases"][0]
    assert got["status"] == "take_back" and got["less_paise"] == 0 and _due(env, oid) == 40000
    with env[0]._connect() as conn:
        assert fd.goes_back(conn, conn.execute("SELECT invoice_id FROM pos_desk_orders WHERE id = ?", (oid,)).fetchone()[0])


def test_no_has_a_reason_and_shows_the_helpline(env):
    work, shop = _work(env), env[3]
    oid, _ = _out(env, "fair-00005")
    case = work.report(oid, "missing", customer=BUYER)["cases"][0]
    assert _code(work.decide, shop, OWNER, case["id"], "no", case["offer_paise"]) == "reason"
    work.decide(shop, OWNER, case["id"], "no", case["offer_paise"], reason="All ten were packed")
    got = work.view(oid, BUYER)["cases"][0]
    assert got["status"] == "declined" and got["helpline"] and _due(env, oid) == 40000


def test_money_already_taken_is_given_back_by_the_shop_and_the_drawer_knows(env):
    store, desk, jobs, shop, _, _ = env
    work = _work(env)
    work.set_rule(shop, OWNER, RULE)
    oid, job = _out(env, "fair-00006")
    jobs.step(RAVI, job, "done", "cash")
    case = work.report(oid, "leaned", photos=[_photo()], customer=BUYER)["cases"][0]
    owed = work.answer(oid, case["id"], "yes", 6000, customer=BUYER)["cases"][0]
    assert (owed["status"], owed["less_paise"], owed["back_paise"]) == ("agreed", 0, 6000)
    assert _due(env, oid) == 40000  # the person holds the whole amount: the bill's own money is not rewritten

    def cash():
        with store._connect() as conn:
            return conn.execute("SELECT COALESCE(SUM(amount_paise), 0) FROM pos_payments WHERE method = 'cash'").fetchone()[0]

    before = cash()
    work.shop_paid(shop, OWNER, case["id"], "cash", 6000)
    assert cash() == before - 6000
    assert _code(work.shop_paid, shop, OWNER, case["id"], "cash", 6000) == "changed"
    part = work.got(oid, case["id"], "change", 6000, 4000, BUYER)["cases"][0]
    assert (part["status"], part["back_paise"], part["paid_paise"]) == ("agreed", 2000, 4000) and cash() == before - 4000
    work.shop_paid(shop, OWNER, case["id"], "cash", 2000)
    assert work.got(oid, case["id"], "yes", 6000, 0, BUYER)["cases"][0]["status"] == "closed" and cash() == before - 6000


def test_a_cancelled_bill_leaves_no_allowance_behind(env):
    store, desk, _, shop, _, _ = env
    customer = store.add_customer(shop, OWNER, {"name": "Latha", "phone": "9400000811"})["id"]
    work = _work(env)
    work.set_rule(shop, OWNER, RULE)
    oid, _ = _out(env, "fair-00007")
    with store._tx() as conn:
        inv = conn.execute("SELECT invoice_id FROM pos_desk_orders WHERE id = ?", (oid,)).fetchone()[0]
        if conn.execute("SELECT customer_id FROM pos_invoices WHERE id = ?", (inv,)).fetchone()[0] is None:
            conn.execute("UPDATE pos_invoices SET customer_id = ? WHERE id = ?", (customer, inv))
            store._ledger(conn, shop, customer, "invoice", inv, debit=40000, at=store.clock(), user=OWNER)
    case = work.report(oid, "leaned", photos=[_photo()], customer=BUYER)["cases"][0]
    work.answer(oid, case["id"], "yes", 6000, customer=BUYER)
    with store._connect() as conn:
        assert store._balance(conn, shop, customer) == 34000
    store.cancel_invoice(shop, OWNER, inv, "order dropped")
    with store._connect() as conn:
        assert store._balance(conn, shop, customer) == 0 and fd.allowed(conn, inv) == 0


def test_late_is_the_clocks_word_only_for_a_promised_delivery(env):
    store = env[0]
    now = store.clock()
    order = {"promise_by": (now - timedelta(minutes=40)).isoformat(), "promise_how": "delivery", "stage": "out_for_delivery", "delivered_at": None}
    assert fd.late_by_clock(order, now)
    assert not fd.late_by_clock({**order, "promise_how": "pickup"}, now)
    assert not fd.late_by_clock({**order, "stage": "delivered"}, now)  # nobody wrote when it came
    assert not fd.late_by_clock({**order, "promise_by": (now - timedelta(minutes=5)).isoformat()}, now)
    assert not fd.late_by_clock({**order, "promise_by": None}, now)


def _case_ended(env, txn, user=BUYER, kind="leaned"):
    """One earlier case that ended with money, straight in the book."""
    store = env[0]
    with store._tx() as conn:
        at = (store.clock() - timedelta(days=5)).isoformat()
        conn.execute("INSERT INTO pos_fair (id, order_id, business_id, invoice_id, customer_user, kind, base_paise, status, less_paise, lat, lng, created_at,"
                     " updated_at) VALUES (?,?,?,?,?,?,1000,'closed',100,16.37,80.85,?,?)", (f"f-{txn}", f"o-{txn}", env[3], f"i-{txn}", user, kind, at, at))


def test_once_trusted_twice_the_shop_looks_again_no_figure(env):
    work = _work(env)
    work.set_rule(env[3], OWNER, RULE)
    _case_ended(env, "a")
    oid, _ = _out(env, "fair-00010")
    case = work.report(oid, "leaned", photos=[_photo()], customer=BUYER)["cases"][0]
    assert case["status"] == "asked"  # the second time: not by itself
    assert work.shop_view(env[3], OWNER)["cases"][0]["suggest_paise"] == 6000
    people = work.staff_view()["people"]
    assert people[0]["mark"] == 1 and people[0]["who"] == "…0811" and "user" not in people[0]
    _case_ended(env, "b")
    oid2, _ = _out(env, "fair-00011")
    work.report(oid2, "leaned", photos=[_photo()], customer=BUYER)
    third = [c for c in work.shop_view(env[3], OWNER)["cases"] if c["order_id"] == oid2][0]
    assert third["suggest_paise"] == 0 and "mark" not in third
    assert work.clear_mark(people[0]["id"], "staff-1")["people"] == []
    with env[0]._connect() as conn:
        assert fd.mark_for(conn, BUYER, "leaned", env[0].clock()) == 0


def test_the_mark_is_fair(env):
    now = env[0].clock()
    work = _work(env)
    _case_ended(env, "a")
    with env[0]._connect() as conn:
        assert fd.mark_for(conn, BUYER, "leaned", now) == 1
        assert fd.mark_for(conn, BUYER, "bad", now) == 0  # another kind of trouble
        assert fd.mark_for(conn, "", "leaned", now) == 0 and fd.mark_for(conn, "weblink-9400000811", "leaned", now) == 0
        spot = {"lat": 16.3701, "lng": 80.8501, "customer_user": KIRAN}
        assert fd.same_place(conn, spot, "leaned", now) and not fd.same_place(conn, {**spot, "lat": 16.40}, "leaned", now)
        assert fd.mark_for(conn, KIRAN, "leaned", now) == 0  # the place alone marks nobody
    for n, other in enumerate(("app-phone-9400000901", "app-phone-9400000902", "app-phone-9400000903")):
        _case_ended(env, f"s{n}", other)
    with env[0]._connect() as conn:  # many people, one shop: it is the shop's trouble
        assert fd.mark_for(conn, BUYER, "leaned", now) == 0
    assert work.staff_view()["shops"][0]["people"] == 4


def test_link_without_the_app(env):
    store, _, jobs, shop, _, _ = env
    work = _work(env)
    work.set_rule(shop, OWNER, RULE)
    oid, job = _out(env, "fair-00012")
    with store._connect() as conn:
        token = conn.execute("SELECT track_token FROM pos_dlv_jobs WHERE id = ?", (job,)).fetchone()[0]
    assert "ఏదైనా సమస్యా?" in render(jobs.public(token), token) and work.order_by_link(token) == oid
    case = work.report(oid, "leaned", photos=[_photo()])["cases"][0]
    assert case["status"] == "asked"  # no photo is taken from a link: the shop looks
    work.decide(shop, OWNER, case["id"], "yes", 6000)
    page = render(jobs.public(token), token)
    assert "₹60 తగ్గిస్తాం" in page and "<script" not in page
    work.answer(oid, case["id"], "yes", 6000)
    assert "₹60 తగ్గించారు" in render(jobs.public(token), token) and _due(env, oid) == 34000


def test_the_shop_is_reminded_twice_then_the_helpline(env):
    store = env[0]
    sent = []
    work = _work(env, sent)
    oid, _ = _out(env, "fair-00013")
    work.report(oid, "missing", customer=BUYER)
    real = store.clock()
    sent.clear()
    assert work.tick() == {"told": 0}
    store.clock = lambda: real + timedelta(hours=3)
    assert work.tick() == {"told": 1} and work.tick() == {"told": 0}
    store.clock = lambda: real + timedelta(hours=26)
    work.tick()
    assert len(sent) == 2 and work.view(oid, BUYER)["cases"][0]["helpline"]


def test_an_old_or_unbilled_order_says_nothing(env):
    work = _work(env)
    order = _buy(env, "fair-00014")
    if not order.get("invoice"):
        assert work.view(order["id"], BUYER)["kinds"] == []
    assert _code(work.report, order["id"], "leaned", customer=BUYER) == "fair_closed"
    assert _code(work.report, order["id"], "stolen", customer=BUYER) == "fair_kind"


def test_the_account_goes_the_figure_stays(env):
    work = _work(env)
    work.set_rule(env[3], OWNER, RULE)
    oid, _ = _out(env, "fair-00015")
    case = work.report(oid, "leaned", note="the box was open", photos=[_photo()], customer=BUYER)["cases"][0]
    work.answer(oid, case["id"], "yes", 6000, customer=BUYER)
    with env[0]._tx() as conn:
        fd.erase_in(conn, BUYER)
        row = conn.execute("SELECT customer_user, note, less_paise FROM pos_fair").fetchone()
        assert tuple(row) == ("", "", 6000) and not conn.execute("SELECT 1 FROM pos_fair_photos").fetchone()
    assert _due(env, oid) == 34000


def test_deleting_the_account_takes_the_note_of_a_link_page_order_too(env):
    """An order on the shop's page without the app is the same person's: its note stayed 400 days (2027-01-02)."""
    work, link = _work(env), "weblink-9000000001"
    work.set_rule(env[3], OWNER, RULE)
    oid, _ = _out(env, "fair-00016")
    work.report(oid, "leaned", note="the box was open", photos=[_photo()], customer=BUYER)
    with env[0]._tx() as conn:
        conn.execute("UPDATE pos_fair SET customer_user = ?, lat = 16.5, lng = 80.6", (link,))
        fd.erase_in(conn, "app-phone-919111111111")  # somebody else leaves: nothing of this order goes
        assert conn.execute("SELECT note FROM pos_fair").fetchone()[0] == "the box was open"
        fd.erase_in(conn, "app-phone-919000000001")  # Firebase: with the 91
        assert tuple(conn.execute("SELECT customer_user, note, lat, lng FROM pos_fair").fetchone()) == ("", "", None, None)
        assert not conn.execute("SELECT 1 FROM pos_fair_photos").fetchone()
