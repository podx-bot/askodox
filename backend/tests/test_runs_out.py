"""Their goods run out this week (docs/designs/runs-out/, V2): what the bills show, what the shop says, and never a message too many."""
import sqlite3
from datetime import datetime, timedelta, timezone
from urllib.parse import unquote

import pytest

from app.services import runs_out as ro, shop_talk as st
from app.services.automations import Automations
from app.services.pos_store import PosStore
from test_shop_talk import Brain, OWNER, Shop, say, use

NOW = datetime(2027, 3, 31, 6, tzinfo=timezone.utc)
TODAY = NOW.date()
RAJU, SITA = "9300000061", "9300000062"


class Medical(Shop):
    def __init__(self, path):
        super().__init__(path)
        self.at = NOW
        self.store = PosStore(path, clock=lambda: self.at)
        self.tablets = self.store.add_product(self.id, OWNER, {"name": "Telma 40", "unit": "pcs", "price_paise": 1200, "rate_bp": 0})["id"]
        self.syrup = self.store.add_product(self.id, OWNER, {"name": "Cough syrup", "unit": "pcs", "price_paise": 9000, "rate_bp": 0})["id"]
        self.out = ro.RunsOut(self.store)
        self.who = {}

    def customer(self, name, phone):
        return self.who.setdefault((name, phone), self.store.add_customer(self.id, OWNER, {"name": name, "phone": phone})["id"])

    def sold(self, days_ago, name="రాజు", phone=RAJU, qty=30, item=None):
        self.n += 1
        self.at = NOW - timedelta(days=days_ago)
        try:
            return self.store.create_invoice(self.id, OWNER, {"client_txn_id": f"out-{self.n:04d}", "customer_id": self.customer(name, phone), "payments": [],
                                                              "lines": [{"product_id": item or self.tablets, "qty_milli": qty * 1000}]})
        finally:
            self.at = NOW

    def desk(self, user=OWNER):
        return st.Desk(user, store=self.store, bills=self.bills, attendance=self.att, dues=self.dues, out=self.out, today=lambda: NOW)

    def names(self):
        self.out.forget(self.id)
        return [p["name"] for p in self.out.soon(self.id, TODAY)]


@pytest.fixture()
def shop(tmp_path):
    ro._kept.clear()
    return Medical(str(tmp_path / "pos.db"))


def monthly(shop, **who):
    for ago in (90, 60, 30):
        shop.sold(ago, **who)


def test_a_steady_month_is_seen_from_the_bills(shop):
    monthly(shop)
    row = shop.out.soon(shop.id, TODAY)[0]
    assert (row["name"], row["day"], row["made"]) == ("రాజు", TODAY.isoformat(), "")


def test_twice_is_no_rhythm_and_an_uneven_one_neither(shop):
    shop.sold(60), shop.sold(30)
    assert shop.names() == []
    shop.sold(150)  # 90 days, then 30
    assert shop.names() == []


def test_daily_shopping_is_left_alone(shop):
    for ago in range(0, 12, 2):
        shop.sold(ago, qty=1)
    assert shop.names() == []


def test_half_the_goods_last_half_the_time_and_a_big_buy_says_nothing(shop):
    shop.sold(75), shop.sold(45), shop.sold(15, qty=15)
    assert shop.names() == ["రాజు"]
    for ago, qty in ((92, 30), (61, 30), (31, 90)):
        shop.sold(ago, "సీత", SITA, qty)
    assert shop.names() == ["రాజు"]


def test_returned_and_cancelled_goods_were_not_bought(shop):
    bills = [shop.sold(90), shop.sold(60), shop.sold(30)]
    shop.store.create_credit_note(shop.id, OWNER, bills[1]["id"], {"client_txn_id": "back-0001", "reason": "wrong", "lines": [{"line_no": 1, "qty_milli": 30000}]})
    assert shop.names() == []
    monthly(shop, name="సీత", phone=SITA)
    with sqlite3.connect(shop.store.db_path) as conn:
        conn.execute("UPDATE pos_invoices SET status = 'cancelled' WHERE customer_id = ? AND local_date = ?", (shop.customer("సీత", SITA), (TODAY - timedelta(days=60)).isoformat()))
    assert shop.names() == []


def test_one_number_is_one_person_and_two_bills_of_a_day_are_one(shop):
    monthly(shop)
    monthly(shop, name="రాజు భార్య", phone="+91 " + RAJU)
    assert len(shop.names()) == 1


def test_bought_again_today_leaves_the_list_at_once(shop):
    monthly(shop)
    assert shop.out.soon(shop.id, TODAY)
    shop.sold(0, item=shop.syrup)
    assert shop.out.soon(shop.id, TODAY)  # something else
    shop.sold(0)
    assert shop.out.soon(shop.id, TODAY) == []


def test_told_days_go_round_by_themselves_and_rest_when_he_stops_coming(shop):
    shop.customer("రాజు", RAJU)
    day = (TODAY - timedelta(days=61)).isoformat()
    shop.out.lasts(shop.id, OWNER, RAJU, "రాజు", 30, day, NOW.isoformat())
    assert shop.names() == []  # the first month is long over and he did not come
    shop.sold(30, item=shop.syrup)  # he came about that day: the next month began
    assert shop.names() == ["రాజు"]


def test_a_plan_of_its_own_already_reminds_them(shop):
    monthly(shop)
    with sqlite3.connect(shop.store.db_path) as conn:
        conn.execute("CREATE TABLE fu_plans (business_id TEXT, phone TEXT, status TEXT, template TEXT)")
        conn.execute("INSERT INTO fu_plans VALUES (?, ?, 'active', 'refill')", (shop.id, RAJU))
    assert shop.names() == []


def test_the_model_sees_names_and_days_never_what_they_bought(shop):
    monthly(shop)
    desk = shop.desk()
    line = ro.look(desk, desk.shops[0])
    assert "రాజు" in line and TODAY.isoformat() in line and "telma" not in line.lower() and RAJU not in line
    empty = Medical(shop.store.db_path + "2").desk()
    assert "no bill has a customer's name and number yet" in ro.look(empty, empty.shops[0])


def test_a_role_without_the_customers_sees_nothing(shop):
    monthly(shop)
    desk = shop.desk()
    desk.shops[0]["permissions"] = ["sell"]
    assert ro.look(desk, desk.shops[0]) == "" and ro.also({"reply": "x", "chips": [], "state": {"talk": []}}, desk, "te")["reply"] == "x"


def test_once_a_day_it_offers_and_the_yes_makes_the_messages(shop):
    monthly(shop)
    talk = lambda state, words, *told: st.turn(state, words, shop.desk(), ask=Brain(list(told)))
    first = ro.also(talk({}, "ఈ రోజు ఎంత?", say("ఈ రోజు ఇంకా ఏమీ అమ్మలేదు.")), shop.desk(), "te")
    assert first["reply"].startswith("ఈ రోజు ఇంకా ఏమీ అమ్మలేదు.\n\nఇంకోటి: ఈ వారం రాజు కి") and first["chips"] == ["అవును", "సరిచెయ్యి", "కాదు"]
    yes = talk(first["state"], "అవును")
    assert "[రాజు · ఈ రోజు](https://wa.me/91" + RAJU in yes["reply"] and not yes["wrote"] and not yes["state"]["waiting"]
    text = unquote(yes["reply"].split("text=")[1])
    assert "Sai Kirana" in text and "వద్దంటే" in text and "telma" not in text.lower()
    again = ro.also(talk({}, "బాకీలు?", say("బాకీలు లేవు.")), shop.desk(), "te")
    assert again["reply"] == "బాకీలు లేవు."  # once a day, and the message is made already
    assert shop.out.soon(shop.id, TODAY)[0]["made"] == TODAY.isoformat()
    assert "ఇదివరకే" in talk({}, "మెసేజ్‌లు పంపు", use("running_out"))["reply"]


def test_asked_about_them_only_the_message_is_offered(shop):
    monthly(shop)
    out = ro.also(st.turn({}, "ఎవరికి అయిపోతున్నాయి?", shop.desk(), ask=Brain([say("రాజు దగ్గర ఈ రోజుకి అయిపోవచ్చు.")])), shop.desk(), "te")
    assert out["reply"] == "రాజు దగ్గర ఈ రోజుకి అయిపోవచ్చు.\n\nమెసేజ్‌లు సిద్ధం చేశాను, చూపించనా?" and out["state"]["last"] == out["reply"]


def test_a_no_is_a_quiet_week(shop):
    monthly(shop)
    first = ro.also(st.turn({}, "ఈ రోజు ఎంత?", shop.desk(), ask=Brain([say("ఏమీ లేదు.")])), shop.desk(), "te")
    no = st.turn(first["state"], "కాదు", shop.desk(), ask=Brain([]))
    assert "వారం" in no["reply"] and "wa.me" not in no["reply"]
    assert not shop.out.may_ask(shop.id, TODAY + timedelta(days=6)) and shop.out.may_ask(shop.id, TODAY + timedelta(days=8))


def test_it_never_talks_over_a_question_or_a_bill(shop):
    monthly(shop)
    for out in ({"reply": "x", "chips": ["అవును"], "state": {"talk": []}}, {"reply": "x", "chips": [], "billed": "b", "state": {"talk": []}},
                {"reply": "x", "chips": [], "state": {"talk": [], "waiting": {"changes": []}, "x": 1} | {"waiting": {"id": "1"}}}):
        assert ro.also(out, shop.desk(), "te")["reply"] == "x"


def test_told_by_talk_then_kept_after_the_yes(shop):
    shop.customer("రాజు", RAJU)
    asked = st.turn({}, "రాజుకి 30 రోజుల మాత్రలు ఇచ్చాను", shop.desk(), ask=Brain([use("propose", changes=[{"kind": "lasts", "id": "", "name": "Raju", "days": 30}])]))
    assert asked["reply"] == "రాజు: 30 రోజులకి సరిపోతుంది, 30-04-2027 కి అయిపోతుంది. గుర్తు పెట్టుకోనా?"
    done = st.turn(asked["state"], "అవును", shop.desk(), ask=Brain([]))
    assert done["reply"].startswith("గుర్తు పెట్టుకున్నాను. రాజు") and done["wrote"] == 1
    assert [p["name"] for p in shop.out.soon(shop.id, TODAY + timedelta(days=28))] == ["రాజు"]


def test_a_new_name_needs_a_number_and_two_who_fit_are_asked(shop):
    desk = shop.desk()
    with pytest.raises(st.ToolError, match="phone number"):
        desk.check({"kind": "lasts", "name": "లక్ష్మి", "days": 30})
    fresh = desk.check({"kind": "lasts", "name": "లక్ష్మి", "phone": "9300000070", "days": 30})
    desk.write(fresh, "t-1")
    assert [c["name"] for c in shop.store.customers(shop.id, OWNER, "9300000070")] == ["లక్ష్మి"]
    shop.customer("రాజు", RAJU), shop.customer("రాజు", SITA)
    with pytest.raises(st.ToolError, match="0061.*0062|0062.*0061"):
        desk.check({"kind": "lasts", "name": "రాజు", "days": 30})
    assert desk.check({"kind": "lasts", "name": "రాజు", "number_ends": "0062", "days": 30})["phone"] == SITA
    for days in (0, 2, 400):
        with pytest.raises(st.ToolError, match="how many days"):
            desk.check({"kind": "lasts", "name": "రాజు", "number_ends": "0062", "days": days})


def test_no_messages_holds_and_can_be_taken_back(shop):
    monthly(shop)
    desk = shop.desk()
    desk.write(desk.check({"kind": "no_messages", "name": "రాజు"}), "t-1")
    assert shop.out.soon(shop.id, TODAY) == []
    with sqlite3.connect(shop.store.db_path) as conn:
        assert RAJU not in str(conn.execute("SELECT * FROM pos_no_messages").fetchall())
    desk.write(desk.check({"kind": "no_messages", "name": "రాజు", "on": False}), "t-2")
    assert shop.names() == ["రాజు"]


def test_a_regular_with_goods_at_home_is_not_told_he_has_not_come(shop):
    for ago in (78, 48, 18):
        shop.sold(ago)
        shop.sold(ago, "సీత", SITA, item=shop.syrup) if ago != 48 else shop.sold(ago + 20, "సీత", SITA, item=shop.syrup)
    autos = Automations(shop.store.db_path, clock=lambda: NOW)
    assert [p["name"] for p in autos.winback(shop.store, shop.id, OWNER)["people"]] == ["సీత"]


def test_a_deleted_account_takes_the_days_along_but_not_the_no(shop):
    shop.customer("రాజు", RAJU)
    shop.out.lasts(shop.id, OWNER, RAJU, "రాజు", 30, TODAY.isoformat(), NOW.isoformat())
    shop.out.made(shop.id, [RAJU], TODAY)
    shop.out.no_messages(shop.id, RAJU, True, NOW.isoformat())
    with sqlite3.connect(shop.store.db_path) as conn:
        ro.erase_in(conn, f"app-phone-91{RAJU}")
        left = [conn.execute(f"SELECT COUNT(*) FROM {t}").fetchone()[0] for t in ("pos_runs_out", "pos_runs_out_made", "pos_no_messages")]
    assert left == [0, 0, 1]
