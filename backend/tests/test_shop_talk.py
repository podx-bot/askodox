"""Owner 2026-12-24 ("no fixed cards, it goes by whatever is asked"): dues, stock and attendance are talked about. The books
change only after the person's own yes, with figures worked out in code."""
import json
import re
from datetime import datetime, timedelta, timezone

from pathlib import Path

import pytest

from app.services import ai_choice, shop_talk as st
from app.services.pos_attendance import PosAttendance
from app.services.pos_bills import PosBills
from app.services.pos_dues_followup import PosDuesFollowup
from app.services.pos_store import PosStore
from app.services import shop_order_rules
from app.services.pos_frontdesk import PosFrontDesk, QR_PREFIX
from app.services.pos_restaurant import PosRestaurant

OWNER, CASHIER = "app-phone-9300000031", "app-phone-9300000032"


def say(text):
    return {"type": "text", "text": text}


def use(name, **given):
    return {"type": "tool_use", "id": "t1", "name": name, "input": given}


class Brain:
    """Plays the model: one list of blocks per call; keeps what it was given."""

    def __init__(self, *rounds):
        self.rounds, self.seen = list(rounds), []

    def __call__(self, *, system, tools, messages):
        self.seen.append((system, messages))
        return {"content": self.rounds.pop(0)}


class Shop:
    def __init__(self, path):
        self.store = PosStore(path)
        self.id = self.open(OWNER, "Sai Kirana")
        self.bills = PosBills(self.store)
        self.att = PosAttendance(self.store)
        self.dues = PosDuesFollowup(self.store, self.bills, notify=lambda *a: None)
        self.rice = self.store.add_product(self.id, OWNER, {"name": "Rice", "name_te": "బియ్యం", "unit": "kg", "price_paise": 6000, "rate_bp": 0,
                                                            "track_stock": True, "opening_stock_milli": 100_000, "low_stock_milli": 5000})["id"]
        self.n = 0
        for phone, name, role in (("9300000032", "సీత", "cashier"), ("9300000033", "రాము", "waiter"), ("9300000034", "గోపి", "waiter")):
            self.store.set_member(self.id, OWNER, phone, role, label=name)

    def open(self, user, name):
        return self.store.create_business(user, {"name": name, "registration_type": "unregistered", "state_code": "37"})["id"]

    def owes(self, name, phone, kilos):
        self.n += 1
        key = (name, phone)
        self.cust = getattr(self, "cust", {})
        if key not in self.cust:
            self.cust[key] = self.store.add_customer(self.id, OWNER, {"name": name, "phone": phone})["id"]
        return self.store.create_invoice(self.id, OWNER, {"client_txn_id": f"talk-bill-{self.n:04d}", "payments": [], "customer_id": self.cust[key],
                                                          "lines": [{"product_id": self.rice, "qty_milli": kilos * 1000}]})["id"]

    def desk(self, user=OWNER):
        return st.Desk(user, store=self.store, bills=self.bills, attendance=self.att, dues=self.dues)

    def ref(self, kind, name, user=OWNER):
        desk = self.desk(user)
        desk.look()
        return next(k for k, v in {"d": desk.people, "i": desk.items, "s": desk.staff}[kind].items() if v["name"] == name)

    def stock(self):
        return self.store.products(self.id, OWNER)[0]["stock_milli"]

    def due(self, name):
        return sum(b["due_paise"] for b in self.bills.history(self.id, OWNER, only_due=True)["bills"] if b["customer_name"] == name)


@pytest.fixture()
def shop(tmp_path):
    return Shop(str(tmp_path / "pos.db"))


def test_who_owes_is_answered_in_words_from_the_books(shop):
    shop.owes("రమేష్", "9300000041", 5)
    brain = Brain([say("రమేష్ ₹300 బాకీ ఉన్నారు.")])
    done = st.turn({}, "బాకీలు ఎంత?", shop.desk(), ask=brain)
    assert done["reply"] == "రమేష్ ₹300 బాకీ ఉన్నారు." and done["chips"] == [] and done["wrote"] == 0
    system = brain.seen[0][0]
    assert "రమేష్" in system and "₹300" in system and "95 kg" in system and "phone ending 0041" in system
    assert "9300000041" not in system, "a whole phone number never goes to the model"


def test_a_due_is_written_only_after_the_yes_oldest_bill_first(shop):
    first, second = shop.owes("రమేష్", "9300000041", 5), shop.owes("రమేష్", "9300000041", 2)
    brain = Brain([use("propose", changes=[{"kind": "due_paid", "id": shop.ref("d", "రమేష్"), "rupees": 350, "how": "upi"}])])
    asked = st.turn({}, "రమేష్ 350 ఫోన్‌పే చేశాడు", shop.desk(), ask=brain)
    assert asked["reply"] == "రమేష్: ₹350 కట్టారు (UPI), ఇంకా ₹70 బాకీ. ఇలా రాయనా?"
    assert asked["chips"] == ["అవును", "సరిచెయ్యి", "కాదు"] and shop.due("రమేష్") == 42000, "nothing written yet"
    done = st.turn(asked["state"], "అవును.", shop.desk(), ask=Brain())
    assert done["wrote"] == 1 and done["reply"].startswith("రాశాను.") and shop.due("రమేష్") == 7000
    assert shop.bills.due_of(first) == 0 and shop.bills.due_of(second) == 7000
    # the same yes again (a double tap, a retry) takes nothing twice
    st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    assert shop.due("రమేష్") == 7000
    exact = st.turn({}, "70", shop.desk(), ask=Brain([use("propose", changes=[{"kind": "due_paid", "id": shop.ref("d", "రమేష్"), "rupees": 70}])]))
    shop.owes("రమేష్", "9300000041", 1)
    for _ in range(2):
        st.turn(exact["state"], "అవును", shop.desk(), ask=Brain())
    assert shop.due("రమేష్") == 6000, "a second yes never pays the next bill"


def test_no_and_change_write_nothing(shop):
    shop.owes("రమేష్", "9300000041", 5)
    ref = shop.ref("d", "రమేష్")
    asked = st.turn({}, "రమేష్ కట్టాడు", shop.desk(), ask=Brain([use("propose", changes=[{"kind": "due_paid", "id": ref}])]))
    assert "₹300" in asked["reply"] and "బాకీ పూర్తి" in asked["reply"] and "క్యాష్" in asked["reply"]
    no = st.turn(asked["state"], "కాదు", shop.desk(), ask=Brain())
    assert no["wrote"] == 0 and no["state"]["waiting"] is None
    change = st.turn(asked["state"], "సరిచెయ్యి", shop.desk(), ask=Brain())
    assert change["state"]["waiting"] == asked["state"]["waiting"]
    # other words in between: a yes no longer writes the old thing
    between = st.turn(asked["state"], "ఎప్పటి బాకీ?", shop.desk(), ask=Brain([say("ఈ రోజుదే.")]))
    again = st.turn(between["state"], "అవును", shop.desk(), ask=Brain())
    assert between["chips"] == [] and again["wrote"] == 0 and again["reply"] == asked["reply"] and again["chips"], "the figures once more"
    brain = Brain([use("propose", changes=[{"kind": "due_paid", "id": ref, "rupees": 200}])])
    again = st.turn(change["state"], "200 మాత్రమే", shop.desk(), ask=brain)
    assert "₹200" in again["reply"] and "NOT AGREED YET: రమేష్: paid ₹300" in brain.seen[0][0]
    assert shop.due("రమేష్") == 30000


def test_yes_in_other_words_counts_only_when_something_was_waiting(shop):
    shop.owes("రమేష్", "9300000041", 5)
    change = {"kind": "due_paid", "id": shop.ref("d", "రమేష్")}
    asked = st.turn({}, "రమేష్ కట్టాడు", shop.desk(), ask=Brain([use("propose", changes=[change])]))
    done = st.turn(asked["state"], "అలాగే కానివ్వండి", shop.desk(), ask=Brain([use("confirm")]))
    assert done["wrote"] == 1 and shop.due("రమేష్") == 0
    brain = Brain([use("confirm")], [say("ఏం రాయాలో చెప్పండి.")])
    assert st.turn({}, "సరే", shop.desk(), ask=brain)["wrote"] == 0


def test_more_than_the_due_and_strangers_are_refused(shop):
    shop.owes("రమేష్", "9300000041", 5)
    desk = shop.desk()
    desk.look()
    ref = next(iter(desk.people))
    for bad in ({"kind": "due_paid", "id": ref, "rupees": 500}, {"kind": "due_paid", "id": "dzzzzz"}, {"kind": "attendance", "id": "s0", "status": "P"},
                {"kind": "due_paid", "id": ref, "rupees": 0}, {"kind": "due_date", "id": ref, "date": "2020-01-01"}):
        with pytest.raises(st.ToolError):
            desk.check(bad)


def test_more_money_than_the_due_is_told_before_anything_is_written(shop):
    shop.owes("రమేష్", "9300000041", 5)
    ref = shop.ref("d", "రమేష్")
    for rupees in (500, None):  # what was said, or the model quietly taking the due instead
        change = {"kind": "due_paid", "id": ref, **({"rupees": rupees} if rupees else {})}
        done = st.turn({}, "రమేష్ 500 కట్టాడు", shop.desk(), ask=Brain([use("propose", changes=[change])]))
        assert done["reply"].startswith("రమేష్ బాకీ ₹300 మాత్రమే ఉంది, ₹500 కాదు. రమేష్: ₹300 కట్టారు"), done["reply"]
        assert done["chips"] and shop.due("రమేష్") == 30000


def test_three_workers_in_one_yes(shop):
    ids = {n: shop.ref("s", n) for n in ("సీత", "రాము", "గోపి")}
    brain = Brain([use("propose", changes=[{"kind": "attendance", "id": ids["సీత"], "status": "P"}, {"kind": "attendance", "id": ids["రాము"], "status": "P"},
                                           {"kind": "attendance", "id": ids["గోపి"], "status": "A"}])])
    asked = st.turn({}, "గోపి తప్ప అందరూ వచ్చారు", shop.desk(), ask=brain)
    assert asked["reply"].splitlines() == ["సీత: వచ్చారు", "రాము: వచ్చారు", "గోపి: రాలేదు", "ఇలా రాయనా?"]
    assert st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())["wrote"] == 3
    marks = {p["name"]: p["today"]["status"] for p in shop.att.today(shop.id, OWNER)["people"]}
    assert marks == {"సీత": "P", "రాము": "P", "గోపి": "A"}


def test_stock_in_counted_and_wasted(shop):
    ref = shop.ref("i", "బియ్యం")
    for change, line, left in (({"kind": "stock_in", "qty": 25}, "25 కిలోలు వచ్చాయి, మొత్తం 125 కిలోలు", 125_000),
                               ({"kind": "stock_waste", "qty": 0.5, "reason": "తడిసింది"}, "0.5 కిలోలు పాడైంది, మిగిలింది 124.5 కిలోలు", 124_500),
                               ({"kind": "stock_count", "qty": 40}, "స్టాక్ 40 కిలోలు", 40_000)):
        asked = st.turn({}, "బియ్యం", shop.desk(), ask=Brain([use("propose", changes=[{**change, "id": ref}])]))
        assert line in asked["reply"], asked["reply"]
        before = shop.stock()
        assert before != left
        st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
        st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())  # twice: moved once
        assert shop.stock() == left


def test_money_that_is_in_no_book_and_false_claims_are_asked_again(shop):
    shop.owes("రమేష్", "9300000041", 5)
    brain = Brain([say("రమేష్ ₹900 ఇవ్వాలి.")], [say("సరే, రాశాను.")], [say("రమేష్ ₹300 ఇవ్వాలి.")])
    done = st.turn({}, "రమేష్ ఎంత?", shop.desk(), ask=brain)
    assert done["reply"] == "రమేష్ ₹300 ఇవ్వాలి." and "₹900 is not in the records" in brain.seen[1][0]
    with pytest.raises(RuntimeError):
        st.turn({}, "రమేష్ ఎంత?", shop.desk(), ask=Brain(*[[say("₹900")]] * 4))


def test_the_model_never_asks_the_yes_itself_and_keeps_the_language(shop):
    shop.owes("రమేష్", "9300000041", 5)
    ref = shop.ref("d", "రమేష్")
    brain = Brain([say("Ramesh owes ₹300.")], [say("రమేష్ ₹300 కట్టినట్లు నమోదు చేయాలా?")], [use("propose", changes=[{"kind": "due_paid", "id": ref}])])
    done = st.turn({}, "రమేష్ కట్టేశాడు", shop.desk(), ask=brain)
    assert done["state"]["waiting"] and "another language" in brain.seen[1][0] and "Call `propose` now" in brain.seen[2][0]
    assert not st.wrong_words("ఎవరు వచ్చారో చెప్పండి, నమోదు చేస్తాను.", "", "", "te")


def test_it_never_asks_what_the_books_or_the_yes_already_answer():
    for bad in ("డ్రాయర్‌లో మీరు లెక్కపెట్టిన నగదు ఎంత?", "దాన్ని రద్దు చేయాలా?", "పేరు లేకుండా క్యాష్ బిల్లుగా వేయాలా?"):
        assert st.wrong_words(bad, "", "", "te"), bad
    assert "another language" in st.wrong_words("I have not billed it yet, let me check. బిల్లు లేదు.", "", "", "te")
    for good in ("Sai Kirana లో GST ఈ నెల సున్నా, బిల్లులు మూడు.", "ఈ రోజు క్యాష్ ₹200 వచ్చింది.", "రమేష్ బాకీ ఎంత అని అడుగుతున్నారా?"):
        assert not st.wrong_words(good, "₹200", "", "te"), good


def test_the_models_own_english_thinking_is_not_shown():
    assert st._own_language("I need the phone number for the new worker.\n\nఫోన్ నంబర్ చెప్పండి.", "te") == "ఫోన్ నంబర్ చెప్పండి."
    kept = "Sai Kirana Stores:\nరమేష్ ₹500"
    assert st._own_language(kept, "te") == kept
    assert st._own_language("Only English here for you now.", "te") == "Only English here for you now."


def test_other_work_leaves_the_talk(shop):
    assert st.turn({}, "రెండు కాఫీ బిల్లు వెయ్యి", shop.desk(), ask=Brain([use("leave")])) is None
    assert st.turn({}, "బాకీలు", shop.desk("app-phone-9300000099"), ask=Brain()) is None, "no shop, no talk"


def test_fill_my_shop_opens_the_page_that_does_it(shop):
    """Real-model check 2027-01-01: on the My Business side "fill my shop" was answered with "which items?"."""
    given = []

    def brain(blocks):
        def ask(*, system, tools, messages):
            given.append([t["name"] for t in tools])
            return {"content": blocks}
        return ask

    desk = shop.desk()
    st.turn({}, "నా షాప్ అంతా నింపు", desk, ask=brain([use("leave")]))
    assert "fill_shop" not in given[-1], "a phone without the page is not promised one"
    desk.fills = True
    done = st.turn({}, "నా షాప్ అంతా నింపు", desk, ask=brain([use("fill_shop", say="మీ షాప్ అంతా నేనే నింపుతాను, చూడండి.")]))
    assert "fill_shop" in given[-1] and done["page"] == "shop_ready" and done["reply"] == "మీ షాప్ అంతా నేనే నింపుతాను, చూడండి." and not done["wrote"]
    made_up = st.turn({}, "నా షాప్ అంతా నింపు", desk, ask=brain([use("fill_shop", say="చికెన్ ₹240 పెట్టాను.")]))
    assert "240" not in made_up["reply"] and made_up["page"] == "shop_ready"


def test_staff_see_and_do_only_what_their_role_allows(shop):
    shop.owes("రమేష్", "9300000041", 5)
    with shop.store._tx() as conn:
        conn.execute("UPDATE pos_members SET app_user_id = ? WHERE phone_key = '9300000033'", ("app-phone-9300000033",))
    look = shop.desk("app-phone-9300000033").look()
    assert "DUES: not allowed" in look and "STAFF: not allowed" in look and "రమేష్" not in look and "గోపి" not in look


def test_reminder_is_a_ready_message_the_owner_sends(shop):
    shop.owes("రమేష్", "9300000041", 5)
    done = st.turn({}, "రమేష్‌కి గుర్తు చెయ్యి", shop.desk(), ask=Brain([use("remind", id=shop.ref("d", "రమేష్"))]))
    assert re.search(r"\[WhatsApp తెరువు\]\(https://wa\.me/919300000041\?text=[^)\s]+\)", done["reply"]) and "పంపేది మీరే" in done["reply"]


def test_the_reminders_for_everybody_come_at_one_tap(shop):
    """Owner's phone 2026-12-30: ASKODOX offered "shall I send the reminders?", he tapped it and nothing came."""
    shop.owes("రమేష్", "9300000041", 5)
    shop.owes("సీత", "9300000042", 9)
    done = st.turn({}, "బాకీ గుర్తులు పంపు", shop.desk(), ask=Brain([use("remind", id="all")]))
    links = re.findall(r"\[([^\]]+)\]\((https://wa\.me/\d+\?text=[^)\s]+)\)", done["reply"])
    assert [name for name, _ in links] == ["సీత · ₹540", "రమేష్ · ₹300"], "the largest due first"
    assert "పంపేది మీరే" in done["reply"] and done["wrote"] == 0


def test_two_shops_never_mix(shop):
    other = shop.open(OWNER, "Sai Tiffins")
    shop.owes("రమేష్", "9300000041", 5)
    desk = shop.desk()
    look = desk.look()
    assert "SHOP Sai Kirana" in look and "SHOP Sai Tiffins" in look and "SHOP IN VIEW" not in look
    assert {p["shop"]["id"] for p in desk.people.values()} == {shop.id} and other not in {i["shop"]["id"] for i in desk.items.values()}


def test_a_long_item_list_is_looked_up_by_sound(shop):
    for n in range(st.ALL_ITEMS + 5):
        shop.store.add_product(shop.id, OWNER, {"name": f"Thing {n}", "unit": "pcs", "price_paise": 100, "rate_bp": 0})
    desk = shop.desk()
    assert "use find_items" in desk.look() and "బియ్యం" not in desk.look()
    found = desk.find_items(["biyyam", "helicopter"])
    assert "బియ్యం" in found and "no such item" in found and len(desk.items) >= 1


def ask_and_yes(shop, changes, words="మాట", times=2, language="te"):
    """Propose -> the question; then the yes (twice: the second must change nothing)."""
    asked = st.turn({}, words, shop.desk(), ask=Brain([use("propose", changes=changes)]), language=language)
    assert asked["chips"], asked["reply"]
    done = [st.turn(asked["state"], CHIP[language], shop.desk(), ask=Brain(), language=language) for _ in range(times)]
    return asked["reply"], done[0]


CHIP = {"te": "అవును", "en": "yes", "hi": "हाँ"}


def test_a_new_price_and_all_prices_at_once(shop):
    ref = shop.ref("i", "బియ్యం")
    price = lambda: shop.store.products(shop.id, OWNER)[0]["price_paise"]  # noqa: E731
    asked, done = ask_and_yes(shop, [{"kind": "price", "id": ref, "rupees": 65}])
    assert asked == "బియ్యం: ₹60 → ₹65 (కిలో). ఇలా రాయనా?" and done["wrote"] == 1 and price() == 6500
    ask_and_yes(shop, [{"kind": "price", "id": ref, "add_rupees": -5}])
    assert price() == 6000
    desk = shop.desk()
    desk.look()
    asked, _ = ask_and_yes(shop, [{"kind": "price_all", "id": next(iter(desk.shop_ids)), "percent": 10}])
    assert "1 ఐటమ్ ధరలు మారతాయి. బియ్యం ₹60 → ₹66" in asked, "the item as the shop calls it"
    assert price() == 6600, "the same yes twice never adds 10% on top of 10%"
    desk = shop.desk()
    desk.look()
    for bad in ({"kind": "price", "id": ref}, {"kind": "price", "id": ref, "rupees": 66}, {"kind": "price", "id": ref, "rupees": 0}):
        with pytest.raises(st.ToolError):
            desk.check(bad)


def test_old_bills_are_read_by_day_customer_and_number(shop):
    shop.owes("రమేష్", "9300000041", 5)
    last = shop.owes("లక్ష్మి", "9300000042", 2)
    number = shop.store.invoice(shop.id, OWNER, last)["number"]
    today = shop.bills.history(shop.id, OWNER)["bills"][0]["local_date"]
    brain = Brain([use("bills", date_from=today, date_to=today)], [say("ఈ రోజు 2 బిల్లులు, మొత్తం ₹420.")])
    done = st.turn({}, "ఈ రోజు ఎంత అమ్మాం?", shop.desk(), ask=brain)
    assert done["reply"].endswith("₹420.") and done["wrote"] == 0
    told = brain.seen[1][1][-1]["content"][0]["content"]
    assert "2 bills, in all ₹420" in told and "5 kg Rice" in told
    desk = shop.desk()
    assert "₹300" in desk.bills_of({"customer": "ramesh"}) and "లక్ష్మి" not in desk.bills_of({"customer": "ramesh"})
    assert number in desk.bills_of({"number": number}) and "0 bills" in desk.bills_of({"date_to": "2020-01-01"})
    with pytest.raises(st.ToolError):
        desk.bills_of({"date_from": "yesterday"})


def test_a_cashier_never_hears_the_total_of_the_day(shop):
    shop.owes("రమేష్", "9300000041", 5)
    with shop.store._tx() as conn:
        conn.execute("UPDATE pos_members SET app_user_id = ? WHERE phone_key = '9300000032'", (CASHIER,))
    desk = shop.desk(CASHIER)
    look = desk.look()
    assert "STAFF: not allowed" in look and "changing prices is not allowed" in look
    assert "TODAY: the count of the day is not allowed" in look and "not allowed" in desk.gst("")
    with pytest.raises(st.ToolError):
        desk.check({"kind": "day_close", "id": st._id("h", shop.id)})
    assert "in all" not in desk.bills_of({}) and "not allowed" in desk.salaries("")
    for kind in ("price", "item_new", "worker_new", "bill_cancel"):
        with pytest.raises(st.ToolError):
            desk.check({"kind": kind, "id": next(iter(desk.items)) if kind == "price" else st._id("h", shop.id), "rupees": 5, "name": "x", "phone": "9300000099"})


def test_the_day_is_told_and_closed_by_talk_only_after_the_yes(shop):
    day = shop.store._local(shop.store.clock())
    paid = {"client_txn_id": "talk-cash-0001", "payments": [{"method": "cash", "amount_paise": 12000}], "lines": [{"product_id": shop.rice, "qty_milli": 2000}]}
    desk = shop.desk()
    assert "no bills made yet" in desk.look()
    shop.store.create_invoice(shop.id, OWNER, paid)
    assert "TODAY: 1 bills, sold ₹120; money that came in today: cash ₹120; the day is not closed yet" in shop.desk().look()
    ref = st._id("h", shop.id)
    asked = st.turn({}, "రోజు ముగించు, డ్రాయర్ లో 100 ఉంది", shop.desk(), ask=Brain([use("propose", changes=[{"kind": "day_close", "id": ref, "rupees": 100}])]))
    assert asked["reply"] == ("Sai Kirana: ఈ రోజు 1 బిల్లు, అమ్మకం ₹120, డ్రాయర్‌లో క్యాష్ ₹100 (₹20 తక్కువ). రోజు ముగించనా? ముగిస్తే తర్వాత మార్చలేం.")
    assert shop.store.day_summary(shop.id, OWNER, day)["closed"] is None
    # a bill came in between: never closed with old figures
    shop.store.create_invoice(shop.id, OWNER, {**paid, "client_txn_id": "talk-cash-0002"})
    late = st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    assert late["wrote"] == 0 and "ఇంకోసారి" in late["reply"]
    # no cash said: what the books say should be there is asked
    asked = st.turn({}, "రోజు ముగించు", shop.desk(), ask=Brain([use("propose", changes=[{"kind": "day_close", "id": ref}])]))
    assert "లెక్క ప్రకారం ₹240 ఉండాలి. రోజు" in asked["reply"]
    done = st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    assert done["wrote"] == 1 and done["reply"].startswith("రోజు ముగించాను. Sai Kirana")
    assert shop.store.day_summary(shop.id, OWNER, day)["closed"]["counted_cash_paise"] == 24000
    assert st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())["wrote"] == 1, "the same yes twice is harmless"
    desk = shop.desk()
    assert "the day is CLOSED, cash counted ₹240" in desk.look()
    with pytest.raises(st.ToolError):
        desk.check({"kind": "day_close", "id": ref})


def bill_of(shop, **given):
    return [use("propose", changes=[{"kind": "bill", "id": st._id("h", shop.id), **given}])]


def sold(shop):
    return shop.store.day_summary(shop.id, OWNER, shop.store._local(shop.store.clock()))


def test_a_bill_by_talk_one_yes_never_twice(shop):
    rice = {"id": shop.ref("i", "బియ్యం"), "qty": 2}
    asked = st.turn({}, "2 కిలోల బియ్యం బిల్లు", shop.desk(), ask=Brain(bill_of(shop, goods=[rice])))
    assert asked["reply"] == "2 కిలోలు బియ్యం. మొత్తం ₹120, క్యాష్. బిల్లు వేయనా?" and sold(shop)["invoices"] == 0
    for _ in range(2):
        done = st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
        assert done["reply"].startswith("బిల్లు వేశాను. ") and "బిల్లు నంబర్" in done["reply"]
        assert [b["business"] for b in done["bills"]] == [shop.id]  # the app draws this very bill (owner 2026-12-29)
        assert shop.store.invoice(shop.id, OWNER, done["bills"][0]["invoice"])["number"] in done["reply"]
    assert sold(shop)["invoices"] == 1 and sold(shop)["payments"]["cash"]["net_paise"] == 12000 and shop.stock() == 98_000
    # the price moved before the yes: nothing is billed with the old figure
    asked = st.turn({}, "1 కిలో", shop.desk(), ask=Brain(bill_of(shop, goods=[{**rice, "qty": 1}])))
    shop.store.update_product(shop.id, OWNER, shop.rice, {"price_paise": 7000})
    assert st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())["wrote"] == 0 and sold(shop)["invoices"] == 1
    # for this much money, another price, too much for the stock
    desk = shop.desk()
    desk.look()
    ref = st._id("h", shop.id)
    assert desk.check({"kind": "bill", "id": ref, "goods": [{"id": rice["id"], "worth": 140}]})["lines"][0]["qty_milli"] == 2000
    dear = desk.check({"kind": "bill", "id": ref, "goods": [{**rice, "rupees": 50}]})
    assert dear["total"] == 10000 and "(₹50)" in st.say(dear, "te", desk.now().date())
    assert "మాత్రమే ఉంది" in st.say(desk.check({"kind": "bill", "id": ref, "goods": [{**rice, "qty": 500}]}), "te", desk.now().date())
    for bad in ([], [{"id": "i00000", "qty": 1}], [{"id": rice["id"]}]):
        with pytest.raises(st.ToolError):
            desk.check({"kind": "bill", "id": ref, "goods": bad})


def test_a_bill_on_credit_and_by_upi(shop):
    rice = {"id": shop.ref("i", "బియ్యం"), "qty": 5}
    asked = st.turn({}, "కృష్ణకి 5 కిలోలు బాకీ, 100 ఇచ్చాడు", shop.desk(), ask=Brain(bill_of(shop, goods=[rice], how="due", name="కృష్ణ", rupees=100)))
    assert "కృష్ణ: " in asked["reply"] and "₹100 క్యాష్, ₹200 బాకీ" in asked["reply"] and not shop.store.customers(shop.id, OWNER)
    for _ in range(2):
        st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    assert shop.due("కృష్ణ") == 20000 and len(shop.store.customers(shop.id, OWNER)) == 1
    asked = st.turn({}, "కృష్ణ ఇంకో 5", shop.desk(), ask=Brain(bill_of(shop, goods=[rice], how="due", name="కృష్ణ")))
    st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    assert shop.due("కృష్ణ") == 50000 and len(shop.store.customers(shop.id, OWNER)) == 1, "the customer who is there already"
    desk = shop.desk()
    desk.qr = lambda business, paise: f"https://x/pay?{paise}"
    asked = st.turn({}, "UPI", desk, ask=Brain(bill_of(shop, goods=[rice], how="upi")))
    assert "డబ్బు వచ్చిందా?" in asked["reply"] and asked["reply"].endswith("[QR చూపించు](https://x/pay?30000)")
    st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    assert sold(shop)["payments"]["upi"]["net_paise"] == 30000
    desk.look()
    with pytest.raises(st.ToolError):
        desk.check({"kind": "bill", "id": st._id("h", shop.id), "goods": [rice], "how": "due"})


def test_cancel_a_bill_new_item_new_worker(shop):
    ref, rice = st._id("h", shop.id), {"id": shop.ref("i", "బియ్యం"), "qty": 5}
    made = st.turn(st.turn({}, "x", shop.desk(), ask=Brain(bill_of(shop, goods=[rice])))["state"], "అవును", shop.desk(), ask=Brain())
    number = made["reply"].rsplit(" ", 1)[1]
    seen = Brain([say("ఆ బిల్లు ఉంది.")])
    st.turn(made["state"], "ఆ బిల్లు?", shop.desk(), ask=seen)
    assert "ALREADY WRITTEN" in seen.seen[0][0] and number in seen.seen[0][0].split("ALREADY WRITTEN")[1]
    asked = st.turn({}, "రద్దు", shop.desk(), ask=Brain([use("propose", changes=[{"kind": "bill_cancel", "id": ref, "number": number}])]))
    assert "రద్దు చేయనా?" in asked["reply"]
    for _ in range(2):
        st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    assert sold(shop)["cancelled"] == 1 and shop.stock() == 100_000
    asked = st.turn({}, "x", shop.desk(), ask=Brain([use("propose", changes=[{"kind": "item_new", "id": ref, "name": "గోధుమ పిండి", "name_en": "Wheat flour",
                                                                                "rupees": 55, "unit": "kg", "qty": 20}])]))
    assert asked["reply"] == "కొత్త ఐటమ్ గోధుమ పిండి, కిలో ₹55, స్టాక్ 20 కిలోలు. చేర్చనా?"
    for _ in range(2):
        st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    new = [p for p in shop.store.products(shop.id, OWNER) if p["name"] == "Wheat flour"]
    assert len(new) == 1 and new[0]["stock_milli"] == 20000 and new[0]["name_te"] == "గోధుమ పిండి"
    asked = st.turn({}, "x", shop.desk(), ask=Brain([use("propose", changes=[{"kind": "worker_new", "id": ref, "name": "వెంకట్", "phone": "93000 00039"}])]))
    assert "9300000039" in asked["reply"] and "సహాయకుడు" in asked["reply"]
    st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    desk = shop.desk()
    assert "వెంకట్ (attendant)" in desk.look()
    for bad in ({"kind": "worker_new", "name": "x", "phone": "9300000039"}, {"kind": "worker_new", "name": "x"}, {"kind": "item_new", "name": "Rice", "rupees": 5},
                {"kind": "item_new", "name": "Dal"}, {"kind": "bill_cancel", "number": number}):
        with pytest.raises(st.ToolError):
            desk.check({"id": ref, **bad})


def test_gst_of_a_month_and_the_message_for_the_accountant(shop):
    shop.owes("రమేష్", "9300000041", 5)
    desk = shop.desk()
    desk.look()
    told = desk.gst("")
    assert "1 bills, sales before GST ₹300, GST in all ₹0" in told and "GST on SALES" in told
    ready = desk.gst_message("", "", "te")
    assert "wa.me/?text=" in ready and "9300000041" not in ready
    with pytest.raises(st.ToolError):
        desk.gst("2099-01")
    with pytest.raises(st.ToolError):
        desk.gst_message("", "2020-01", "te")


def test_salary_and_advance(shop):
    ref = shop.ref("s", "రాము")
    desk = shop.desk()
    desk.look()
    with pytest.raises(st.ToolError, match="is not in the books"):
        desk.check({"kind": "salary_given", "id": ref})
    asked, _ = ask_and_yes(shop, [{"kind": "salary_set", "id": ref, "rupees": 900, "per": "day"}])
    assert asked.startswith("రాము: రోజుకు ₹900 జీతం")
    ask_and_yes(shop, [{"kind": "attendance", "id": ref, "status": "P"}])
    asked, _ = ask_and_yes(shop, [{"kind": "advance", "id": ref, "rupees": 200}])
    assert asked.startswith("రాము: ₹200 అడ్వాన్స్ ఇచ్చారు")
    ask_and_yes(shop, [{"kind": "bonus", "id": ref, "rupees": 100}])
    month = shop.att.month(shop.id, OWNER, shop.desk() and "0033")
    assert month["advance_paise"] == 20000 and month["salary"]["bonus_paise"] == 10000, "a second yes gives nothing twice"
    assert "to give ₹800" in shop.desk().salaries("") or "to give ₹800" in (lambda d: (d.look(), d.salaries(""))[1])(shop.desk())
    desk = shop.desk()
    desk.look()
    with pytest.raises(st.ToolError, match="they said ₹500"):
        desk.check({"kind": "salary_given", "id": ref, "rupees": 500})
    asked, _ = ask_and_yes(shop, [{"kind": "salary_given", "id": ref}])
    assert "₹800" in asked and shop.att.month(shop.id, OWNER, "0033")["paid"]["amount_paise"] == 80000
    desk.look()
    with pytest.raises(st.ToolError, match="already given"):
        desk.check({"kind": "salary_given", "id": ref})


def test_an_order_is_taken_made_and_given_by_talk(shop, monkeypatch):
    real = shop.desk
    shop.front = PosFrontDesk(shop.store, PosRestaurant(shop.store))
    monkeypatch.setattr(shop, "desk", lambda user=OWNER: st.Desk(user, store=shop.store, bills=shop.bills, attendance=shop.att, dues=shop.dues, front=shop.front))
    assert "ORDERS: not allowed" in real().look() and "ORDERS: none running" in shop.desk().look()
    monkeypatch.setitem(shop_order_rules.DEFAULTS, "auto_accept", False)
    oil = shop.store.add_product(shop.id, OWNER, {"name": "Oil", "unit": "pcs", "price_paise": 15000, "rate_bp": 0, "track_stock": False})["id"]
    code = f"{QR_PREFIX}{shop.id}"
    placed = shop.front.place("app-phone-9300000077", code, {"kind": "takeaway", "client_txn_id": "order-talk-0001", "name": "Sita", "phone": "9300000077", "items": [
        {"product_id": shop.rice, "qty": 2}, {"product_id": oil, "qty": 1}]})
    oid = placed["id"]
    stage = lambda: shop.front.order(shop.id, OWNER, oid)["stage"]  # noqa: E731
    desk = shop.desk()
    look = desk.look()
    assert "Sita" in look and "NEW, waiting" in look and "2 బియ్యం" in look, look
    ref = next(iter(desk.orders))
    assert desk.check({"kind": "order_given", "id": ref})["kind"] == "order_yes", "ready said for a new order: taking it is asked first"
    asked, done = ask_and_yes(shop, [{"kind": "order_yes", "id": ref, "without": ["oil"]}])
    assert asked == "Sita ఆర్డర్ తీసుకుంటున్నాం: 2 బియ్యం. లేనివి: Oil. కస్టమర్‌కి చెప్పనా?" and done["reply"].startswith("చెప్పాను."), done["reply"]
    assert stage() in ("accepted", "preparing")
    ask_and_yes(shop, [{"kind": "order_ready", "id": ref}])
    assert stage() in ("ready", "packed")
    ask_and_yes(shop, [{"kind": "order_given", "id": ref}])
    assert stage() in ("handed", "done")


def test_a_turned_down_order_tells_why_once(shop, monkeypatch):
    shop.front = PosFrontDesk(shop.store, PosRestaurant(shop.store))
    monkeypatch.setattr(shop, "desk", lambda user=OWNER: st.Desk(user, store=shop.store, bills=shop.bills, attendance=shop.att, dues=shop.dues, front=shop.front))
    monkeypatch.setitem(shop_order_rules.DEFAULTS, "auto_accept", False)
    code = f"{QR_PREFIX}{shop.id}"
    placed = shop.front.place("app-phone-9300000077", code, {"kind": "takeaway", "client_txn_id": "order-talk-0002", "name": "Sita", "phone": "9300000077",
                                                             "items": [{"product_id": shop.rice, "qty": 2}]})
    desk = shop.desk()
    desk.look()
    asked, done = ask_and_yes(shop, [{"kind": "order_no", "id": next(iter(desk.orders)), "reason": "షాప్ మూసేశాం"}])
    assert "వద్దని చెప్తాం (షాప్ మూసేశాం)" in asked and done["wrote"] == 1
    assert shop.front.order(shop.id, OWNER, placed["id"])["stage"] == "rejected"


def test_the_talk_goes_on_only_right_after_its_own_words():
    state = {"last": "రమేష్‌కి మెసేజ్ సిద్ధం.\n[WhatsApp తెరువు](https://wa.me/91?text=x)"}
    assert st.goes_on(state, "అవును", [{"role": "user", "text": "x"}, {"role": "assistant", "text": state["last"]}])
    assert not st.goes_on(state, "అవును", [{"role": "assistant", "text": "బిల్లు వేయనా?"}]) and not st.goes_on({}, "అవును", [])
    assert st.goes_on({"hint": {"words": "బాకీలు"}}, " బాకీలు ", [])


def test_true_words_in_the_wrong_language_are_said_rather_than_lost(shop):
    done = st.turn({}, "బియ్యం ఎంత ఉంది?", shop.desk(), ask=Brain(*[[say("There are one hundred kilos of rice left in the shop now.")]] * 3))
    assert done["reply"].startswith("There are one hundred")


def test_rupees_and_amounts():
    assert [st.rupees(p) for p in (5000, 123456700, 45050, 0, 100000)] == ["₹50", "₹12,34,567", "₹450.50", "₹0", "₹1,000"]
    assert st.amount(1500, "kg", "te") == "1.5 కిలోలు" and st.amount(3000, "pcs", "te") == "3"


CAPS = ["chat_cards", "seller_mode", "skill_cards", "marketing_cards", "camera_cards", "history_cards"]


def test_the_talk_takes_the_three_jobs_from_the_cards():
    without = ai_choice.allowed_cards(CAPS, signed_in=True, has_shop=True)
    cards = ai_choice.allowed_cards(CAPS, signed_in=True, has_shop=True, shop_talk=True)
    old, new = ai_choice.cards_block(without), ai_choice.cards_block(cards)
    assert "shop_talk" not in without and "shop_talk" in cards
    for line, _ in ai_choice._WITHOUT_TALK_KEYS:
        assert line in old and line not in new, line
    assert not [k for k in ai_choice.TALK_KEYS if k in new]
    for data in ({"chat_card": "shop_talk"}, {"chat_card": "skill", "entities": {"skill": "shop_dues"}}, {"action": "shop_attendance"},
                 {"action": "shop_talk"}, {"action": "record_cash_payment"}, {"action": "record_payment_note"}, {"action": "shop_payment_note"}, {"action": "record_stock_loss"}, {"action": "confirm_shop_dues_update"}, {"action": "check_stock"}, {"action": "change_price"}, {"action": "show_sales"},
                 {"action": "shop_day"}, {"action": "close_day"}, {"action": "shop_close_day"}, {"action": "shop_add_item"}, {"action": "show_today_sales"}, {"chat_card": "skill", "entities": {"skill": "shop_day"}},
                 {"action": "show_gst_report"}, {"action": "make_bill"}, {"action": "add_item"}, {"action": "add_worker"}, {"action": "cancel_bill"}, {"chat_card": "skill", "entities": {"skill": "shop_gst"}},
                 {"chat_card": "skill", "entities": {"skill": "shop_orders"}}, {"action": "give_salary_advance"}, {"action": "stock_in_note"}):
        entities = dict(data.get("entities") or {})
        chose = ai_choice.read(data, cards)
        ai_choice.settle_skill(chose, data, entities, cards)
        assert chose["chat_card"] == "shop_talk" and "skill" not in entities, data
    chose, entities = ai_choice.read({"chat_card": "skill"}, without), {"skill": "shop_dues"}
    ai_choice.settle_skill(chose, {"chat_card": "skill"}, entities, without)
    assert chose["chat_card"] == "skill"


def test_in_the_chat_for_testers_and_the_cards_come_back_when_it_fails(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import test_runs
    from app.services import shopkeeper_talk
    from app.services.session_tokens import issue_token

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "app.db"))
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "shop-talk-test-secret-0000000000001")
    app = create_app()
    client, brain = TestClient(app), Brain()
    service = app.state.container.universal_ai_assistant_service
    head = {"Authorization": f"Bearer {issue_token(OWNER, app.state.container.settings.session_token_secret)}"}
    made = client.post("/api/pos/businesses", headers=head, json={"name": "Sai Kirana", "registration_type": "unregistered", "state_code": "37"})
    assert made.status_code == 200, made.text
    asked = []

    def decide(message, history=None, locale=None, location=None, chat_cards=None, capabilities=None, **_kw):
        asked.append(tuple(chat_cards or ()))
        card = "shop_talk" if "shop_talk" in (chat_cards or ()) else "skill"
        return {"reply": "…" if card == "shop_talk" else "బాకీలు చూద్దాం.", "domain": "GENERAL", "transactional": False, "action": "x", "confidence": 1.0,
                "entities": {} if card == "shop_talk" else {"skill": "shop_dues"}, "chat_card": card}

    monkeypatch.setattr(service, "decide", decide)
    monkeypatch.setattr(service, "anthropic_api_key", "k", raising=False)
    monkeypatch.setattr(shopkeeper_talk, "asker", lambda _service: brain)

    def chat(text, history=()):
        out = client.post("/api/in-app/assistant", headers=head, json={"message": text, "locale": "te", "capabilities": CAPS, "history": list(history)})
        assert out.status_code == 200, out.text
        return out.json()

    assert chat("బాకీలు చూపించు")["chat_card"] == "skill", "ordinary people keep the card for now"
    monkeypatch.setattr(test_runs, "who_tests", lambda *_a: (None, True))
    brain.rounds.append([say("ఎవరూ బాకీ లేరు.")])
    got = chat("బాకీలు చూపించు")
    assert got["reply"] == "ఎవరూ బాకీ లేరు." and got["chat_card"] == "shop_talk" and got["app_action"] is None and "shop_talk" in asked[-1]
    # Owner's phone 2026-12-24: the source was a new word, the app threw the answer away and showed the old fixed line.
    dart = (Path(__file__).resolve().parents[2] / "lib/services/in_app_assistant_service.dart").read_text(encoding="utf-8")
    known = re.search(r"bool get aiDecided => \((.*?)\)", dart).group(1)
    assert f"'{got['source']}'" in known, "the app shows only the sources it knows"
    # My Business side: the shop's ask bar hands a question about today's sales over too, never its own fixed line
    for intent in ("answer", "report"):
        monkeypatch.setattr(service, "write_text", lambda *_a, **_k: json.dumps({"action": intent}), raising=False)
        bar = client.post(f"/api/pos/businesses/{made.json()['id']}/ask", headers=head, json={"text": "ఈ రోజు అమ్మకం ఎంత?", "page": "chat", "lang": "te"})
        assert bar.status_code == 200 and bar.json()["intent"] == "unknown", bar.text
    # "fill my shop" too: the items page is not it (real-model check 2027-01-01)
    monkeypatch.setattr(service, "write_text", lambda *_a, **_k: json.dumps({"action": "fill_shop"}), raising=False)
    bar = client.post(f"/api/pos/businesses/{made.json()['id']}/ask", headers=head, json={"text": "నా షాప్ అంతా నింపు", "page": "chat", "lang": "te"}).json()
    assert bar == {"intent": "unknown", "reply": "", "open": None}
    client.app.state.container.shop_talk_store.save(OWNER, {**client.app.state.container.shop_talk_store.get(OWNER), "hint": None})
    assert client.get("/api/pos/businesses", headers=head).json()["businesses"][0]["shop_talk"] is True
    # "fill my shop": the app opens the page, so no card is named beside it
    brain.rounds.append([use("fill_shop", say="మీ షాప్ అంతా నేనే నింపుతాను.")])
    fill = client.post("/api/in-app/assistant", headers=head, json={"message": "నా షాప్ అంతా నింపు", "locale": "te", "history": [],
                                                                    "capabilities": [*CAPS, "app_actions", "auto_open", "phase1_only", "shop_ready"]}).json()
    assert fill["app_action"]["route"] == "/my-shop/ready" and not fill["chat_card"] and fill["reply"] == "మీ షాప్ అంతా నేనే నింపుతాను." and fill["source"] in known
    brain.rounds.append([say("ఎవరూ బాకీ లేరు.")])
    got = chat("బాకీలు చూపించు")
    # the next words follow the talk: no routing
    routed = len(asked)
    brain.rounds.append([say("స్టాక్‌లో ఇంకా ఏ ఐటమ్ లేదు.")])
    talk = [{"role": "user", "text": "బాకీలు చూపించు"}, {"role": "assistant", "text": got["reply"]}]
    assert chat("మరి స్టాక్?", talk)["reply"].startswith("స్టాక్‌లో") and len(asked) == routed
    # the helper fails: the card answers, no work stops
    assert chat("బాకీలు చూపించు")["chat_card"] == "skill" and "shop_talk" not in asked[-1]
    monkeypatch.setenv("ASKODOX_SHOP_TALK", "off")
    assert chat("బాకీలు చూపించు")["chat_card"] == "skill"
    monkeypatch.delenv("ASKODOX_SHOP_TALK")
    # the chat would only ask back: the helper looks first; what is not its own keeps the chat's own question, asked once
    monkeypatch.setattr(service, "decide", lambda *_a, **_k: asked.append(()) or {
        "reply": "ఏది?", "domain": "GENERAL", "transactional": False, "action": "clarify_intent", "confidence": 1.0, "entities": {}, "chat_card": ""})
    brain.rounds.append([say("బియ్యం అమ్మారా?")])
    assert chat("బియ్యం ఇచ్చాను")["chat_card"] == "shop_talk"
    brain.rounds.append([use("leave")])
    routed = len(asked)
    left = chat("వేరేది ఒకటి")
    assert left["reply"] == "ఏది?" and left["chat_card"] != "shop_talk" and len(asked) == routed + 1


def test_a_change_marked_as_commerce_is_still_the_talks():
    for action, want in (("set_salary", "shop_talk"), ("add_staff_worker", "shop_talk"), ("shop_add_item", "shop_talk"), ("check_price", "")):
        chose = {"chat_card": ""}
        ai_choice.settle_skill(chose, {"action": action, "transactional": True}, {}, ("skill", "shop_talk"))
        assert chose["chat_card"] == want, action


def test_names_that_are_not_the_books_stay_with_the_chat() -> None:
    for name in ("explain_stock", "open_dues_page", "search_products", "show_market_price", "payment_voice_setup", "check_bank_payment", "show_payment_history",
                 "compare_prices", "add_new_item_price", "answer_app_question", "advise", ""):
        assert not ai_choice._talk_name(name), name


def test_a_page_of_one_shop_talks_about_that_shop(monkeypatch, tmp_path):
    """Owner 2026-12-25: said on the bar of a page of shop B, "how much was sold today" is about shop B."""
    from app.api.routes import in_app_assistant
    from app.services import shop_talk

    seen = []

    class Seen(shop_talk.Desk):
        def __init__(self, user, **kw):
            super().__init__(user, **kw)
            seen.append(self.in_view)

    client, head, shops = _two_shops(monkeypatch, tmp_path)
    monkeypatch.setattr(shop_talk, "Desk", Seen)
    monkeypatch.setattr(shop_talk, "turn", lambda state, words, desk, **kw: None)
    monkeypatch.setattr(in_app_assistant, "shop_talk_on", lambda request, user: True)
    for shop in (*shops, "someone-elses-shop"):
        client.post("/api/in-app/assistant", headers=head, json={
            "message": "ఈ రోజు ఎంత అమ్మాం?", "locale": "te", "capabilities": CAPS, "page": {"title": "Sales", "business_id": shop}})
    assert seen == [shops[0], shops[1], ""]


def _two_shops(monkeypatch, tmp_path):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "app.db"))
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "shop-talk-test-secret-0000000000001")
    app = create_app()
    client = TestClient(app)
    head = {"Authorization": f"Bearer {issue_token(OWNER, app.state.container.settings.session_token_secret)}"}
    shops = [client.post("/api/pos/businesses", headers=head, json={
        "name": name, "registration_type": "unregistered", "state_code": "37"}).json()["id"] for name in ("Sai Kirana", "Sai Tiffins")]
    monkeypatch.setattr(app.state.container.universal_ai_assistant_service, "decide", lambda message, chat_cards=None, **kw: {
        "reply": "…", "domain": "GENERAL", "transactional": False, "action": "x", "confidence": 1.0, "entities": {},
        "chat_card": "shop_talk" if "shop_talk" in (chat_cards or ()) else ""})
    return client, head, shops


def test_a_new_item_sold_just_now_gets_its_bill_too(shop):
    """Real model 2026-12-30: "sold 1 kg broiler, make the bill" -> "200" -> "added", and the bill was forgotten."""
    ref = st._id("h", shop.id)
    asked = st.turn({}, "కిలో 200", shop.desk(), ask=Brain([use("propose", changes=[{"kind": "item_new", "id": ref, "name": "బ్రాయిలర్", "name_en": "Broiler",
                                                                                      "rupees": 200, "unit": "kg", "then_bill": True}])]))

    def goes_on(*, system, tools, messages):
        assert "Make the bill I asked for before" in messages[-1]["content"]
        made = next(p for p in shop.store.products(shop.id, OWNER) if p["name"] == "Broiler")
        return {"content": [use("propose", changes=[{"kind": "bill", "id": ref, "goods": [{"id": st._id("i", shop.id, made["id"]), "qty": 1}]}])]}

    then = st.turn(asked["state"], "అవును", shop.desk(), ask=goes_on)
    assert then["reply"].startswith("చేర్చాను.") and "₹200" in then["reply"].split("\n")[1] and then["wrote"] == 1 and then["state"]["waiting"]
    assert "Make the bill" not in json.dumps(then["state"]["talk"])
    done = st.turn(then["state"], "అవును", shop.desk(), ask=Brain())
    assert done["reply"].startswith("బిల్లు వేశాను.") and done["bills"]
    # The next call failing or answering in words only: what was written stands, nothing more is asked.
    again = st.turn(st.turn({}, "x", shop.desk(), ask=Brain([use("propose", changes=[{"kind": "item_new", "id": ref, "name": "Quail", "rupees": 90, "unit": "pcs",
                                                                                    "then_bill": True}])]))["state"], "అవును", shop.desk(), ask=Brain())
    assert again["reply"].startswith("చేర్చాను.") and not again["state"]["waiting"]


def test_price_and_bill_of_an_item_without_a_price_go_together(shop):
    made = shop.store.add_product(shop.id, OWNER, {"name": "Broiler", "name_te": "బ్రాయిలర్", "unit": "kg", "price_paise": 0, "ask_price": True, "rate_bp": 0, "track_stock": False})
    item, ref = st._id("i", shop.id, made["id"]), st._id("h", shop.id)
    asked = st.turn({}, "కిలో 200", shop.desk(), ask=Brain([use("propose", changes=[  # the rate is kept without being told apart
        {"kind": "bill", "id": ref, "goods": [{"id": item, "qty": 1, "rupees": 200}]}])]))
    done = st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    assert "₹200" in asked["reply"] and done["wrote"] == 2 and done["bills"]
    assert next(p for p in shop.store.products(shop.id, OWNER) if p["id"] == made["id"])["price_paise"] == 20000
