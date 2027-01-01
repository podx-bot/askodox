"""Owner 2026-12-26: one case for one trouble with an order, open until it is settled; the truth stays in the rows that exist."""
import json
from contextlib import closing
from datetime import datetime, timedelta, timezone

import pytest

from app.services import fair_deal, order_care, order_care_talk, platform_settings
from app.services.order_care import OrderCare, open_ways, waiting
from app.services.payment_methods import PaymentMethods
from app.services.pos_bills import PosBills
from app.services.pos_frontdesk import PosFrontDesk, QR_PREFIX
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_returns import PosReturns
from app.services.pos_store import PosError, PosStore

OWNER, BUYER, OTHER = "app-phone-9400000501", "app-phone-9400000502", "app-phone-9400000503"
T0 = datetime(2026, 12, 26, 6, 30, tzinfo=timezone.utc)


@pytest.fixture(autouse=True)
def plain_settings():
    saved = (platform_settings._SOURCE, platform_settings._SOURCE_KEY)
    platform_settings.set_source(lambda: [])
    platform_settings.invalidate()
    yield
    platform_settings._SOURCE, platform_settings._SOURCE_KEY = saved
    platform_settings.invalidate()


class Shop:
    def __init__(self, tmp_path, template="restaurant", upi=False, allow=lambda user: True):
        path = str(tmp_path / f"{template}.db")
        self.path, self.now, self.pushes, self.tasks, self.closed = path, [T0], [], [], []
        self.store = PosStore(path, clock=lambda: self.now[0])
        note = lambda u, t, b, r, k, **_: self.pushes.append((u, t, b, r, k))  # noqa: E731
        self.desk = PosFrontDesk(self.store, PosRestaurant(self.store), notify=note)
        self.fair = fair_deal.FairDeal(self.store, note, lambda *a: {"verdict": "unclear"})
        self.returns = PosReturns(self.store, notify=note)
        self.care = OrderCare(self.desk, self.fair, self.returns, push=note, to_person=lambda c: self.tasks.append(c) or True,
                              done_with=self.closed.append, allow=allow, number=platform_settings.get)
        self.biz = self.store.create_business(OWNER, {"name": "Test Shop", "template": template, "state_code": "37"})["id"]
        self.item = self.store.add_product(self.biz, OWNER, {"name": "Test Cake", "unit": "pcs", "price_paise": 20000})["id"]
        if upi:
            PaymentMethods(path).add(OWNER, {"kind": "upi", "upi_id": "test@ybl", "label": "shop", "is_default": True})

    def place(self, txn="care-txn-0001", user=BUYER, **extra):
        return self.desk.place(user, f"{QR_PREFIX}{self.biz}", {"items": [{"product_id": self.item}], "kind": "takeaway", "client_txn_id": txn, **extra})["id"]

    def came(self, txn="care-txn-0001", paid=False):
        """Handed over, with its bill at the customer."""
        oid = self.place(txn)
        self.go(oid, "handed")
        if paid:
            self.desk.bills.settle(self.biz, OWNER, self.row(oid)["invoice_id"], "cash", client_txn_id=f"pay-{txn}")
        PosBills(self.store).send(self.biz, OWNER, self.row(oid)["invoice_id"], BUYER[-10:])
        return oid

    def go(self, oid, *stages):
        if self.row(oid)["stage"] == "placed":
            self.desk.confirm(self.biz, OWNER, oid)
        for stage in stages:
            self.desk.advance(self.biz, OWNER, oid, stage)

    def row(self, oid):
        with self.store._connect() as conn:
            return dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (oid,)).fetchone())

    def set(self, oid, **fields):
        with self.store._tx() as conn:
            conn.execute(f"UPDATE pos_desk_orders SET {', '.join(k + ' = ?' for k in fields)} WHERE id = ?", (*fields.values(), oid))

    def cases(self, oid, user=BUYER):
        return self.care.view(oid, user)["cases"]

    def stored(self, oid):
        with self.store._connect() as conn:
            return [dict(r) for r in conn.execute("SELECT * FROM care_cases WHERE order_id = ? ORDER BY created_at", (oid,))]

    def later(self, **delta):
        self.now[0] += timedelta(**delta)
        self.care.tick()

    def to(self, user):
        return [p for p in self.pushes if p[0] == user]


@pytest.fixture()
def food(tmp_path):
    return Shop(tmp_path)


@pytest.fixture()
def cloth(tmp_path):
    return Shop(tmp_path, "clothing")


def _code(call, *args, **kw):
    with pytest.raises(PosError) as got:
        call(*args, **kw)
    return got.value.code


# ------------------------------------------------------------------ what may be done is code
@pytest.mark.parametrize("kind", [k for k in order_care.SAID])
@pytest.mark.parametrize("stage", ["placed", "accepted", "out_for_delivery", "delivered", "done", "rejected", "cancelled"])
@pytest.mark.parametrize("billed", [True, False])
def test_every_trouble_has_a_way_and_a_person_at_the_end(kind, stage, billed):
    ways = open_ways(kind, stage, billed, less=True, can_return=True)
    assert ways and ways[-1] == "person"
    if not billed:
        assert "less" not in ways and "take_back" not in ways
    assert open_ways("unsafe", stage, billed) == ["person"]


def test_every_state_has_words_in_three_languages():
    for state in order_care._LINES:
        lines = order_care.lines_of({"state": state, "paise": 12000, "reason": "పంపాం"}, {"kind": "late"})
        assert state == "gone" or all(lines[k] and "{" not in lines[k] for k in ("te", "en", "hi"))


# ------------------------------------------------------------------ one trouble, one case
def test_broken_goods_offer_yes_money_back_and_closed(food):
    oid = food.came(paid=True)
    got = food.care.report(oid, "broken", BUYER, words="టాప్ పగిలింది", products=[food.item])
    assert got["case"]["state"] == "wait" and got["case"]["can"] == [] and got["ways"][0] == "less"
    assert food.care.report(oid, "broken", BUYER)["case"]["id"] == got["case"]["id"] and len(food.stored(oid)) == 1
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "change", seen_paise=ask["paise"], amount_paise=5000)
    offer = food.cases(oid)[0]
    assert (offer["state"], offer["paise"], offer["can"]) == ("offer", 5000, ["yes", "change", "no"]) and "₹50" in offer["te"]
    owed = food.care.answer(offer["id"], BUYER, "yes")["cases"][0]
    assert (owed["state"], owed["who"], owed["paise"]) == ("owed", "shop", 5000)
    food.later(hours=1)
    assert food.stored(oid)[0]["closed_at"] == ""
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    assert ask["asks"] == "how" and "₹50" in ask["te"]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "yes", seen_paise=5000, how="cash")
    gave = food.cases(oid)[0]
    assert gave["state"] == "gave"
    ok = food.care.answer(gave["id"], BUYER, "yes")["cases"]
    assert not ok or ok[0]["state"] == "ok"
    if ok:
        food.care.answer(ok[0]["id"], BUYER, "yes")
    assert food.cases(oid) == [] and food.stored(oid)[0]["closed_at"]


def test_a_shop_that_gave_only_a_part_is_sorted_out_by_a_person(food):
    oid = food.place()
    food.go(oid)
    food.set(oid, pay_said_at=food.now[0].isoformat())
    food.desk.reject(food.biz, OWNER, oid, "closed")
    food.later(minutes=1)
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "change", seen_paise=20000, amount_paise=15000)  # so much came
    assert (food.cases(oid)[0]["state"], food.cases(oid)[0]["paise"]) == ("owed", 15000)
    food.care.shop_answer(food.biz, OWNER, ask["id"], "change", seen_paise=15000, words="100 ఇచ్చాం")
    assert food.cases(oid)[0]["state"] == "person" and food.row(oid)["refund_state"] == "owed"
    assert "100 ఇచ్చాం" in food.care.staff_case(ask["id"])["why"]


def test_an_answer_on_the_old_screen_moves_the_case_by_itself(food):
    oid = food.came()
    food.care.report(oid, "bad", BUYER)
    case = food.fair.shop_view(food.biz, OWNER)["cases"][0]
    food.fair.decide(food.biz, OWNER, case["id"], "yes", case["offer_paise"] or case["claim_paise"])
    assert food.cases(oid)[0]["state"] == "offer"


def test_a_silent_shop_is_reminded_once_then_a_person(food):
    oid = food.came()
    food.care.report(oid, "bad", BUYER)
    food.pushes.clear()
    food.later(minutes=14)
    assert food.pushes == []
    food.later(minutes=2)
    assert len(food.to(OWNER)) == 1 and not food.tasks
    food.later(minutes=5)
    assert len(food.to(OWNER)) == 1
    food.later(minutes=10)
    assert len(food.to(OWNER)) == 2 and "ASKODOX" in food.to(OWNER)[-1][1] and len(food.tasks) == 1
    assert food.cases(oid)[0]["state"] == "person" and len(food.to(BUYER)) == 1
    food.later(hours=5)
    assert len(food.tasks) == 1 and len(food.to(OWNER)) == 2 and len(food.to(BUYER)) == 1  # each side once
    # The shop answers after all: the case goes on by itself.
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    assert ask["with_person"]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "change", seen_paise=ask["paise"], amount_paise=3000)
    assert food.cases(oid)[0]["state"] == "offer"


def test_other_shops_have_a_day(cloth):
    oid = cloth.came()
    cloth.care.report(oid, "bad", BUYER)
    cloth.later(hours=2)
    assert not cloth.tasks
    cloth.later(hours=11)
    cloth.later(hours=12)
    assert len(cloth.tasks) == 1


def test_one_clock_fair_leaves_a_held_order_alone(food):
    oid = food.came()
    food.care.report(oid, "bad", BUYER)
    food.now[0] += timedelta(hours=3)
    assert food.fair.tick()["told"] == 0
    with food.store._tx() as conn:
        conn.execute("DELETE FROM care_cases")
    assert food.fair.tick()["told"] == 1


# ------------------------------------------------------------------ money that was said is never lost
def test_reject_with_said_money_asks_first_and_holds_the_bill(food):
    oid = food.place()
    food.go(oid, "preparing")
    food.care.report(oid, "paid", BUYER)
    assert food.row(oid)["pay_said_at"]
    food.pushes.clear()
    food.desk.reject(food.biz, OWNER, oid, "stock over")
    row = food.row(oid)
    assert (row["refund_state"], row["refund_paise"]) == ("claimed", 20000)
    assert any("వచ్చిందా" in p[1] for p in food.to(OWNER)) and "షాపుని అడిగాం" in food.to(BUYER)[-1][2]
    with food.store._connect() as conn:
        assert conn.execute("SELECT status FROM pos_invoices WHERE id = ?", (row["invoice_id"],)).fetchone()["status"] != "cancelled"
    assert food.cases(oid)[0]["state"] == "claimed" and len(food.cases(oid)) == 1
    food.later(days=9)
    assert food.stored(oid)[0]["closed_at"] == ""  # silence never ends a case while money may be owed
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    assert _code(food.care.shop_answer, food.biz, OWNER, ask["id"], "yes", seen_paise=1) == "changed"
    food.care.shop_answer(food.biz, OWNER, ask["id"], "yes", seen_paise=20000)
    assert food.row(oid)["refund_state"] == "owed" and food.cases(oid)[0]["state"] == "owed"
    with food.store._connect() as conn:  # in the books as received, so that giving it back is in the books too
        assert conn.execute("SELECT SUM(amount_paise) FROM pos_payments WHERE invoice_id = ?", (row["invoice_id"],)).fetchone()[0] == 20000
    food.care.shop_answer(food.biz, OWNER, ask["id"], "yes", seen_paise=20000)
    gave = food.cases(oid)[0]
    assert gave["state"] == "gave" and food.row(oid)["refund_state"] == "returned"
    food.care.answer(gave["id"], BUYER, "yes")
    assert food.cases(oid) == []


def test_the_old_pay_buttons_answer_the_claim_too(food):
    oid = food.place()
    food.go(oid)
    food.set(oid, pay_said_at=food.now[0].isoformat())
    food.desk.reject(food.biz, OWNER, oid, "closed")
    food.desk.pay_answer(food.biz, OWNER, oid, "no")
    assert food.row(oid)["refund_state"] == "denied"
    food.care.report(oid, "paid", BUYER)
    said_no = food.cases(oid)[0]
    assert said_no["state"] == "no" and "రాలేదట" in said_no["te"]
    food.care.answer(said_no["id"], BUYER, "yes")
    assert food.tasks and food.cases(oid)[0]["state"] == "person"
    # An ASKODOX person finds that it did come.
    food.care.staff_outcome(said_no["id"], "staff-1", "shop_gives", amount_paise=20000)
    assert food.row(oid)["refund_state"] == "owed" and food.cases(oid)[0]["state"] == "owed" and food.closed == [said_no["id"]]


def test_reject_with_no_money_said_is_as_before(food):
    oid = food.place()
    food.go(oid)
    food.desk.reject(food.biz, OWNER, oid, "stock over")
    assert not food.row(oid)["refund_state"]
    with food.store._connect() as conn:
        assert conn.execute("SELECT status FROM pos_invoices WHERE id = ?", (food.row(oid)["invoice_id"],)).fetchone()["status"] == "cancelled"
    food.later(minutes=5)
    assert food.stored(oid) == []


def test_claimed_money_is_watched_for_everybody(tmp_path):
    shop = Shop(tmp_path, allow=lambda user: False)
    oid = shop.place()
    shop.go(oid)
    assert _code(shop.care.report, oid, "paid", BUYER) == "care_off"
    shop.set(oid, pay_said_at=shop.now[0].isoformat())
    shop.later(minutes=20)
    assert shop.stored(oid) == []  # "paid and nobody looked" waits until the care is open for all
    shop.desk.reject(shop.biz, OWNER, oid, "closed")
    shop.later(minutes=1)
    assert [c["kind"] for c in shop.stored(oid)] == ["refund"] and shop.cases(oid)[0]["state"] == "claimed"


# ------------------------------------------------------------------ the clock finds what nobody told
def test_the_shop_does_not_answer_the_order(food):
    oid = food.place()
    food.later(minutes=9)
    assert food.stored(oid) == []
    food.later(minutes=2)
    assert food.stored(oid)[0]["kind"] == "silent" and food.cases(oid)[0]["state"] == "wait"
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "yes")
    assert food.row(oid)["stage"] == "accepted" and food.cases(oid) == [] and food.stored(oid)[0]["close_why"] == "settled by itself"
    food.later(minutes=30)
    assert len(food.stored(oid)) == 1


def test_late_is_seen_by_the_clock_and_ends_when_it_comes(food):
    oid = food.place(kind="delivery", address="Main road, temple side", phone=BUYER[-10:])
    food.go(oid, "preparing")
    food.set(oid, promise_by=(food.now[0] + timedelta(minutes=5)).isoformat(), promise_how="delivery")
    food.later(minutes=14)
    assert not [c for c in food.stored(oid) if c["kind"] == "late"]
    food.later(minutes=2)
    assert [c["kind"] for c in food.stored(oid)] == ["late"]
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    assert _code(food.care.shop_answer, food.biz, OWNER, ask["id"], "change") == "reason"
    food.care.shop_answer(food.biz, OWNER, ask["id"], "yes", words="10 నిమిషాల్లో వస్తుంది")
    assert "10 నిమిషాల్లో" in food.cases(oid)[0]["te"]
    food.set(oid, stage="delivered")
    food.later(minutes=1)
    food.care.came(oid, BUYER)
    assert food.cases(oid) == []


def test_paid_and_nobody_looked(food):
    oid = food.place()
    food.go(oid)
    food.set(oid, pay_said_at=food.now[0].isoformat())
    food.later(minutes=16)
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    assert ask["kind"] == "paid" and "₹200" in ask["te"]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "yes", seen_paise=20000)
    assert food.cases(oid) == [] and food.desk.view_mine(BUYER, oid)["invoice"]["balance_paise"] == 0


def test_silence_closes_only_when_nothing_is_owed_and_old_cases_go(food):
    oid = food.came()
    case = food.care.report(oid, "other", BUYER, words="ప్లేటు లేదు")["case"]
    food.care.shop_answer(food.biz, OWNER, case["id"], "yes", words="రేపు ఇస్తాం")
    food.later(days=2)
    assert food.cases(oid)
    food.later(days=2)
    assert food.cases(oid) == []
    food.later(days=181)
    assert food.stored(oid) == []


def test_a_test_order_is_never_a_case(food):
    oid = food.place()
    with food.store._tx() as conn:
        if "is_test" not in {r["name"] for r in conn.execute("PRAGMA table_info(pos_desk_orders)")}:
            conn.execute("ALTER TABLE pos_desk_orders ADD COLUMN is_test INTEGER NOT NULL DEFAULT 0")
        conn.execute("UPDATE pos_desk_orders SET is_test = 1 WHERE id = ?", (oid,))
    food.later(minutes=40)
    assert food.stored(oid) == [] and _code(food.care.report, oid, "other", BUYER) == "care_test"


# ------------------------------------------------------------------ goods back, cancel, a person
def test_take_it_back_makes_the_return_itself(cloth):
    oid = cloth.came(paid=True)
    got = cloth.care.take_back(oid, BUYER, "wrong", "వేరే కలర్", [cloth.item])
    assert got["case"]["state"] in ("back_ask", "back"), got
    ask = cloth.care.shop_view(cloth.biz, OWNER)["cases"][0]
    if ask["state"] == "back_ask":
        cloth.care.shop_answer(cloth.biz, OWNER, ask["id"], "yes", seen_paise=ask["paise"])
    assert cloth.cases(oid)[0]["state"] == "back"
    cloth.later(days=5)
    assert cloth.stored(oid)[0]["closed_at"] == ""
    cloth.care.shop_answer(cloth.biz, OWNER, ask["id"], "yes", how="cash")
    assert cloth.cases(oid)[0]["state"] == "gave"


def test_refusing_the_offer_and_the_shop_takes_it_back(cloth):
    oid = cloth.came(paid=True)
    cloth.care.report(oid, "broken", BUYER, products=[cloth.item])
    ask = cloth.care.shop_view(cloth.biz, OWNER)["cases"][0]
    cloth.care.shop_answer(cloth.biz, OWNER, ask["id"], "change", seen_paise=ask["paise"], amount_paise=5000)
    cloth.care.answer(ask["id"], BUYER, "no")
    ask = cloth.care.shop_view(cloth.biz, OWNER)["cases"][0]
    assert ask["state"] == "wait"
    cloth.care.shop_answer(cloth.biz, OWNER, ask["id"], "yes", seen_paise=ask["paise"])
    assert cloth.cases(oid)[0]["state"] == "back"  # nobody had to fill the return form
    with cloth.store._connect() as conn:
        assert conn.execute("SELECT status FROM pos_returns").fetchone()["status"] == "accepted"


def test_cancel_goes_to_the_shop_and_the_shop_cancels(food):
    oid = food.place()
    assert food.care.report(oid, "cancel", BUYER)["cancelled"] and food.row(oid)["stage"] == "cancelled" and food.stored(oid) == []
    oid = food.place("care-txn-0002")
    food.go(oid, "preparing")
    case = food.care.report(oid, "cancel", BUYER)["case"]
    food.care.shop_answer(food.biz, OWNER, case["id"], "yes")
    assert food.row(oid)["stage"] == "rejected"


@pytest.mark.parametrize("kind,words", [("unsafe", ""), ("bad", "I took poison and want to die")])
def test_danger_goes_to_a_person_at_once(food, kind, words):
    oid = food.came()
    case = food.care.report(oid, kind, BUYER, words=words)["case"]
    assert case["state"] == "person" and food.tasks == [case["id"]]
    if kind == "unsafe":
        assert "108" in case["te"] and "112" in case["en"]


def test_a_wrong_medicine_goes_to_a_person(tmp_path):
    shop = Shop(tmp_path, "pharmacy")
    case = shop.care.report(shop.came(), "wrong", BUYER, words="వేరే మందు")["case"]
    assert case["state"] == "person" and "108" in case["te"] and shop.tasks


def test_only_their_own_order_and_only_the_shops_people(food):
    oid = food.came()
    case = food.care.report(oid, "bad", BUYER)["case"]
    assert _code(food.care.view, oid, OTHER) == "order" and _code(food.care.report, oid, "bad", OTHER) == "order"
    assert _code(food.care.answer, case["id"], OTHER, "yes") == "order"
    with pytest.raises(PosError):
        food.care.shop_view(food.biz, OTHER)
    with pytest.raises(PosError):
        food.care.shop_answer(food.biz, OTHER, case["id"], "yes")
    assert "words" not in food.cases(oid)[0] and not {"mark", "why", "staff_why"} & set(food.cases(oid)[0])


def test_what_a_person_decides_is_told_and_the_shop_can_be_hidden(food):
    oid = food.came(paid=True)
    case = food.care.report(oid, "other", BUYER, words="నా నంబర్ 9400000502 కి కాల్ చేయండి", person=True)["case"]
    seen = food.care.staff_case(case["id"])
    assert "9400000502" not in json.dumps(seen, ensure_ascii=False) and seen["order"]["customer"] == "…0502"
    assert food.care.staff_list()["waiting"][0]["id"] == case["id"]
    assert _code(food.care.staff_outcome, case["id"], "staff-1", "shop_gives", amount_paise=99999999) == "fair_amount"
    food.care.staff_outcome(case["id"], "staff-1", "shop_gives", amount_paise=4000)
    assert (food.cases(oid)[0]["state"], food.cases(oid)[0]["paise"]) == ("owed", 4000)
    food.care.shop_answer(food.biz, OWNER, case["id"], "yes", seen_paise=4000)
    assert food.cases(oid)[0]["state"] == "gave"
    food.care.answer(case["id"], BUYER, "no")
    assert food.cases(oid)[0]["state"] == "person"
    assert food.desk.search_shops("Test Shop")
    food.care.staff_outcome(case["id"], "staff-1", "hide_shop")
    assert not food.desk.search_shops("Test Shop") and food.care.staff_case(case["id"])["shop"]["hidden"]
    food.care.staff_outcome(case["id"], "staff-1", "show_shop")
    assert food.desk.search_shops("Test Shop")
    food.pushes.clear()
    food.care.staff_outcome(case["id"], "staff-1", "explained", words="షాపు కొత్తది పంపింది")
    assert food.to(BUYER)[-1][2] == "షాపు కొత్తది పంపింది"
    found = food.cases(oid)[0]  # also for who has no app: it stands on the order page for three days
    assert (found["state"], found["te"], found["can"]) == ("closed", "షాపు కొత్తది పంపింది", [])
    food.later(days=4)
    assert food.cases(oid) == []


def test_waiting_has_no_person_in_it_and_needs_no_tables(food, tmp_path):
    assert waiting(str(tmp_path / "empty.db")) == []
    oid = food.came()
    food.care.report(oid, "bad", BUYER, words="చల్లగా ఉంది")
    got = waiting(food.path)
    assert got[0]["who"] == "shop" and got[0]["shop"] == "Test Shop"
    assert "చల్లగా" not in json.dumps(got, ensure_ascii=False) and BUYER[-10:] not in json.dumps(got)


def test_deleting_the_account_takes_the_words(food):
    oid = food.came()
    food.care.report(oid, "bad", BUYER, words="చల్లగా ఉంది")
    with closing(food.store._raw_connect() if hasattr(food.store, "_raw_connect") else __import__("sqlite3").connect(food.path)) as conn:
        order_care.erase_in(conn, BUYER)
        conn.commit()
    row = food.stored(oid)[0]
    assert row["words"] == "" and row["closed_at"]


# ------------------------------------------------------------------ the talk
class Brain:
    def __init__(self, *rounds):
        self.rounds, self.systems = list(rounds), []

    def __call__(self, *, system, tools, messages, force="", **_):
        self.systems.append(system + (f" FORCE {force}" if force else ""))
        return {"content": self.rounds.pop(0), "usage": {"input_tokens": 1}}


def use(name, given):
    return {"type": "tool_use", "id": "t1", "name": name, "input": given}


def say(text):
    return {"type": "text", "text": text}


def _talk(shop, oid, words, *rounds, state=None, **more):
    brain = Brain(*rounds)
    out = order_care_talk.turn(state or {}, words, ask=brain, care=shop.care, desk=shop.desk, user=BUYER, order_id=oid, **more)
    json.dumps(out["state"], ensure_ascii=False)
    return out, brain


def test_the_talk_writes_the_trouble_and_never_promises_money(food):
    oid = food.came()
    hello, _ = _talk(food, oid, "", enter=True)
    assert "Test Shop" in hello["reply"]
    out, brain = _talk(food, oid, "కేక్ పగిలింది", [use("tell_trouble", {"kind": "broken", "words": "పగిలింది", "items": [1]})],
                       [say("అయ్యో. మీ డబ్బు తప్పకుండా తిరిగి వస్తుంది.")], [say("అయ్యో, బాధగా ఉంది. షాపుని అడిగాం.")], state=hello["state"])
    assert out["reply"] == "అయ్యో, బాధగా ఉంది. షాపుని అడిగాం." and out["cases"][0]["kind"] == "broken"
    assert "never promise" in brain.systems[-1] and "OPEN TROUBLES" in brain.systems[0]
    assert BUYER[-10:] not in brain.systems[0]
    out, _ = _talk(food, oid, "ఎంత ఇస్తారు?", [say("షాపు ₹90 ఇస్తుంది.")], [say("షాపు ₹90 ఇస్తుంది.")], state=out["state"])
    assert "90" not in out["reply"] and out["reply"]


def test_the_talk_answers_an_offer_and_calls_108_first(food):
    oid = food.came()
    food.care.report(oid, "bad", BUYER)
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "change", seen_paise=ask["paise"], amount_paise=3000)
    out, _ = _talk(food, oid, "సరే", [use("answer", {"trouble": 1, "answer": "yes"})], [say("సరే అండి, రాశాను.")])
    assert not out["cases"] or out["cases"][0]["state"] == "ok"
    out, _ = _talk(food, oid, "తిన్నాక పాపకి వాంతులు", [use("tell_trouble", {"kind": "unsafe", "words": "వాంతులు"})], [say("మనిషి చూస్తారు.")])
    assert "108" in out["reply"] and food.tasks


def test_a_yes_that_was_only_spoken_of_is_written_and_a_question_stays_a_question(food):
    """Real model 2026-12-26: "I am writing it" to a yes, and nothing was written."""
    oid = food.came()
    out, brain = _talk(food, oid, "ఒక ప్లేట్ రాలేదు", [say("ఏ ప్లేట్ రాలేదండి?")], [use("tell_trouble", {"kind": "missing", "words": "ఒక ప్లేట్ రాలేదు"})], [say("రాశాను, షాపుని అడిగాం.")])
    assert "FORCE any" in brain.systems[1] and out["cases"][0]["kind"] == "missing"
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "change", seen_paise=ask["paise"], amount_paise=3000)
    out, _ = _talk(food, oid, "ఎందుకు అంతే?", [say("షాపు అంతే అంది.")], [use("nothing_to_write", {})], [say("షాపు ₹30 అంది. సరేనా?")], state=out["state"])
    assert out["cases"][0]["state"] == "offer" and out["reply"] == "షాపు ₹30 అంది. సరేనా?"
    out, _ = _talk(food, oid, "అది చాలదు, 45 తగ్గించండి", [say("షాపు ₹30 అంది, సరేనా?")], [use("nothing_to_write", {})], [use("answer", {"trouble": 1, "answer": "change", "rupees": 45})], [say("₹45 అడిగాను.")], state=out["state"])
    assert out["cases"][0]["state"] == "wait"
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "change", seen_paise=ask["paise"], amount_paise=3500)
    out, brain = _talk(food, oid, "సరే, అంత తగ్గిస్తే చాలు", [say("సరే అండి, నమోదు చేస్తున్నాను.")], [use("answer", {"trouble": 1, "answer": "yes"})], [say("సరే అండి, షాపుకి చెప్పాను.")], state=out["state"])
    assert "FORCE any" in brain.systems[1] and (not out["cases"] or out["cases"][0]["state"] == "ok")


def test_a_wrong_tool_call_changes_nothing(food):
    oid = food.came()
    out, _ = _talk(food, oid, "సరే", [use("answer", {"trouble": 4, "answer": "yes"})], [use("tell_trouble", {"kind": "refund_me"})], [say("ఏమైంది చెప్తారా?")])
    assert out["reply"] == "ఏమైంది చెప్తారా?" and food.stored(oid) == []


# ------------------------------------------------------------------ inside the shop's own talk
def test_the_sellers_talk_opens_the_case_and_tells_its_news_once(food):
    from app.services import counter_talk as ct
    from app.services.change_money import ChangeMoney
    from app.services.counter_after import After

    oid = food.came()
    after = After(food.desk, ChangeMoney(food.store), food.fair, BUYER, food.care)
    shop = {"goods": [{"id": "i1", "product_id": food.item}], "door": "phone", "id": food.biz, "name": "Test Shop"}
    told, view = ct.tell_shop(after, shop, {"id": oid}, {"what": "trouble", "kind": "bad", "ids": ["i1"], "words": "చల్లగా"})
    assert "Promise no money" in told and view["care"][0]["state"] == "wait"
    assert any("not good" in line for line in ct.order_facts(view))
    state = {}
    ct._care_news(state, view, "te")
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "change", seen_paise=ask["paise"], amount_paise=3000)
    now = after.view(oid)
    assert "₹30" in ct._care_news(state, now, "te") and ct._care_news(state, now, "te") == ""
    ct.tell_shop(after, shop, {"id": oid}, {"what": "give_back"})
    assert after.view(oid)["care"][0]["state"] == "wait"
    ct.tell_shop(after, shop, {"id": oid}, {"what": "trouble", "kind": "unsafe", "words": "కడుపు నొప్పి"})
    assert "person" in [c["state"] for c in after.view(oid)["care"]]


def test_after_a_turned_down_order_the_talk_still_knows_the_money(food):
    from app.services import counter_talk as ct
    from app.services.change_money import ChangeMoney
    from app.services.counter_after import After

    oid = food.place()
    food.go(oid)
    after = After(food.desk, ChangeMoney(food.store), food.fair, BUYER, food.care)
    after.paid(oid)
    food.desk.reject(food.biz, OWNER, oid, "closed")
    view = after.view(oid)
    assert view["stage"] == "rejected" and any("₹200" in line for line in ct.order_facts(view))
    assert ct.public_order(view, "te")["news_in"] > 0


# ------------------------------------------------------------------ the page of the shop's link
def test_the_link_page_shows_the_state_and_a_plain_form(food):
    from app.services.shop_link_pages import status_html

    page = {"slug": "test-shop", "name": "Test Shop", "color": "teal", "phone": "", "whatsapp": ""}
    oid = food.came()
    view = {**food.desk.view_mine(BUYER, oid), "care_kinds": food.care.kinds({"stage": "handed"})}
    closed, form = status_html(page, view, "tok"), status_html(page, view, "tok", care=True)
    assert "?care=1" in closed and "<select" not in closed and 'value="broken"' in form and "108" in form and "<script" not in form
    food.care.report(oid, "bad", BUYER)
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "change", seen_paise=ask["paise"], amount_paise=3000)
    html = status_html(page, food.desk.view_mine(BUYER, oid), "tok")
    assert "₹30" in html and 'name="rupees"' in html and "/s/test-shop/o/tok/care" in html


# ------------------------------------------------------------------ over HTTP: the link, the shop, an ASKODOX person
def test_the_link_the_shop_and_a_person_over_http(monkeypatch):
    import dataclasses
    import re
    import uuid

    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    for name in ("pos_store", "pos_frontdesk", "pos_bills", "shop_links"):
        monkeypatch.setattr(container, name, None, raising=False)
    key = "care-owner-key"
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=key))
    monkeypatch.setattr(OrderCare, "_food", lambda self, conn, biz: True)
    opened = {"care.everybody": 0}
    real = platform_settings.get
    monkeypatch.setattr(platform_settings, "get", lambda k, d=None: opened.get(k, real(k, d)))
    client, admin, tail = TestClient(app), {"X-ASKODOX-Admin-Key": key}, str(uuid.uuid4().int)[:5]
    h = {"Authorization": f"Bearer {issue_token(f'app-phone-94112{tail}', container.settings.session_token_secret)}"}
    bid = client.post("/api/pos/businesses", headers=h, json={"name": "Care Tiffins", "template": "restaurant", "state_code": "37"}).json()["id"]
    pid = client.post(f"/api/pos/businesses/{bid}/products", headers=h, json={"name": "Idli", "unit": "plate", "price_paise": 4000}).json()["id"]
    slug = f"care-{tail}"
    assert client.put(f"/api/pos/businesses/{bid}/link", headers=h, json={"slug": slug}).status_code == 200
    sent = client.post(f"/s/{slug}/order", follow_redirects=False, data={f"q_{pid}": "2", "name": "Ravi", "phone": f"94113{tail}", "kind": "takeaway", "via": "shop"})
    page = sent.headers["location"]
    assert "?care=1" not in client.get(page).text  # staff and testers first
    opened["care.everybody"] = 1
    assert "?care=1" in client.get(page).text
    form = client.get(page + "?care=1").text
    assert "<select" in form and 'http-equiv="refresh"' not in form  # what they type is not lost
    done = client.post(page + "/care", follow_redirects=False, data={"act": "report", "kind": "other", "words": "ప్లేటు ఎక్కడ"})
    assert done.status_code == 303 and done.headers["location"] == page + "?told=1"  # the number of their complaint comes first there
    assert "వేరే సమస్య" in client.get(page).text
    assert client.post(page[:-3] + "abc/care", follow_redirects=False, data={"act": "person"}).status_code == 303  # a wrong token changes nothing
    assert client.get(f"/api/pos/businesses/{bid}/care").status_code == 401
    ask = client.get(f"/api/pos/businesses/{bid}/care", headers=h).json()["cases"][0]
    assert ask["words"] == "ప్లేటు ఎక్కడ"
    said = client.post(f"/api/pos/businesses/{bid}/care/{ask['id']}", headers=h, json={"answer": "yes", "words": "ఇప్పుడే పంపుతున్నాం"})
    assert said.status_code == 200, said.text
    html = client.get(page).text
    assert "ఇప్పుడే పంపుతున్నాం" in html
    client.post(page + "/care", data={"act": "no", "id": re.search(r'name="id" value="(care_[^"]+)"', html).group(1)})
    assert "ASKODOX మనిషి" in client.get(page).text
    # The staff task holds the number of the case, never what was said or by whom.
    from app.api.routes.platform import platform

    tasks = [r for r in platform(container).repo.list("staff_tasks") if (r["data"] or {}).get("dedupe_key") == f"order_care:{ask['id']}"]
    assert len(tasks) == 1 and tasks[0]["data"]["assignee_role"] == "customer_support"
    assert "ప్లేటు" not in json.dumps(tasks[0], ensure_ascii=False) and f"94113{tail}" not in json.dumps(tasks[0])
    assert client.get("/admin/cc/care").status_code in (401, 403)
    assert ask["id"] in [w["id"] for w in client.get("/admin/cc/care", headers=admin).json()["waiting"]]
    one = client.get(f"/admin/cc/care/{ask['id']}", headers=admin)
    assert one.status_code == 200 and f"94113{tail}" not in one.text
    out = client.post(f"/admin/cc/care/{ask['id']}", headers=admin, json={"outcome": "explained", "words": "షాపు కొత్త ప్లేటు పంపింది"})
    assert out.status_code == 200 and out.json()["closed"]
    assert next(r for r in platform(container).repo.list("staff_tasks") if r["id"] == tasks[0]["id"])["status"] == "DONE"
    audit = client.get("/admin/cc/audit?entity_type=order_care", headers=admin).text
    assert "order_care.open" in audit and ask["id"] in audit
    from app.services.periodic_jobs import default_jobs

    assert "moved" in next(fn for name, _every, fn in default_jobs() if name == "care_tick")(container)


def test_the_care_routes_are_for_staff_and_testers():
    from fastapi.testclient import TestClient

    from app.services.session_tokens import issue_token
    from server import app, container

    client = TestClient(app)
    h = {"Authorization": f"Bearer {issue_token('app-phone-9411455555', container.settings.session_token_secret)}"}
    assert client.get("/api/me/order-care").status_code == 401
    assert client.get("/api/me/order-care", headers=h).json() == {"cases": []}
    assert client.post("/api/me/order-care/talk", headers=h, json={"order_id": "x", "text": "hello"}).status_code == 403
    assert client.post("/api/me/order-care/orders/nope", headers=h, json={"kind": "bad"}).status_code == 403


def test_a_question_before_anything_is_written_goes_back_once(food):
    from app.services import order_care_talk as talk

    oid = food.came()
    answers = [[{"type": "text", "text": "ఏ ప్లేట్ రాలేదు?"}], [{"type": "tool_use", "id": "t1", "name": "tell_trouble", "input": {"kind": "missing", "words": "ఒక ప్లేట్ రాలేదు"}}],
               [{"type": "text", "text": "షాపుని అడిగాను అండి."}]]
    out = talk.turn({}, "ఒక ప్లేట్ రాలేదు", ask=lambda **k: {"content": answers.pop(0), "usage": {}}, care=food.care, desk=food.desk, user=BUYER, order_id=oid)
    assert out["reply"] == "షాపుని అడిగాను అండి." and [c["kind"] for c in out["cases"]] == ["missing"]
