"""Owner's phone 2026-12-29: after a sum, "save the bill, I pay on Monday, remind me on Sunday evening 9" -> "I can't save bills or set reminders"."""
import json
from datetime import date, datetime, time, timezone

import pytest

from app.api.routes import in_app_assistant as route
from app.services import exact_sums as es, shop_talk as st, to_pay_talk as tp
from app.services.due_reminders import IST, DueReminders, day_words, time_words
from tests.test_exact_sums import Ask, _Service
from tests.test_shop_talk import say, use

ME = "app-phone-9200009911"
NOW = datetime(2026, 12, 29, 19, 10, tzinfo=IST)  # Tuesday
HISTORY = [{"role": "user", "text": "123"}, {"role": "assistant", "text": "The total is 51610.8 rupees, for 419.6 kg at 123 rupees a kilo."}]
WORDS = "save the bill i have to pay on monday remind me on sunday eveing 9 clock"
KEEP = {"rupees": 51610.8, "pay_on": "2027-01-04", "remind_on": "2027-01-03", "remind_at": "21:00"}


@pytest.fixture()
def book(tmp_path):
    clock, sent = [NOW], []
    kept = DueReminders(str(tmp_path / "d.db"), notify=lambda *a: sent.append(a), clock=lambda: clock[0].astimezone(timezone.utc))
    kept.now, kept.pushed = clock, sent
    return kept


def _turn(book, state, words, *replies, language="en", now=NOW, before=None):
    ask = Ask(*replies)
    got = tp.turn(json.loads(json.dumps(state)), words, book, ME, ask=ask, language=language, now=now, before=before)
    return got, ask


def test_his_own_words_are_read_out_saved_after_yes_and_told_at_nine(book):
    first, ask = _turn(book, {}, WORDS, [use("keep", **KEEP)], before=HISTORY)
    assert first["reply"] == "₹51,610.80: to pay on Monday, January 4. Reminder on Sunday, January 3, 9 pm. Shall I save it like this?"
    assert first["chips"] == ["Yes", "Change", "No"] and book.mine(ME) == [], "nothing is kept before the yes"
    assert "51610.8" in json.dumps(ask.seen[0][1]) and "Tuesday 2026-12-29 19:10" in ask.seen[0][0]
    then, _ = _turn(book, first["state"], "yes")
    assert then["wrote"] == 1 and then["reply"].startswith("Saved. ₹51,610.80")
    assert [(r["due_on"], r["amount_paise"], r["marks"]) for r in book.mine(ME)] == [("2027-01-04", 5161080, [])]
    book.now[0] = datetime(2027, 1, 3, 20, 59, tzinfo=IST)
    assert book.send_due() == {"sent": 0}
    book.now[0] = datetime(2027, 1, 3, 21, 0, tzinfo=IST)
    assert book.send_due() == {"sent": 1} and book.send_due() == {"sent": 0}
    assert book.pushed[0][1:4] == ("To pay · ₹51610.80", "To pay on Monday, January 4. Tell ASKODOX when you have paid.", "/me/due-reminders")
    done, _ = _turn(book, {}, "I paid it", [use("paid", id="k1")])
    assert done["wrote"] == 1 and book.mine(ME) == []


def test_no_and_change_and_other_words(book):
    first, _ = _turn(book, {}, WORDS, [use("keep", **KEEP)], language="te", before=HISTORY)
    assert first["reply"] == "₹51,610.80: కట్టాల్సిన రోజు సోమవారం, జనవరి 4. ఆదివారం, జనవరి 3, రాత్రి 9 గంటలకు గుర్తు చేస్తాను. ఇలా సేవ్ చేయనా?"
    assert _turn(book, first["state"], "కాదు", language="te")[0]["state"]["waiting"] == []
    new, _ = _turn(book, first["state"], "15000 cheyi", [use("drop")], [use("keep", **{**KEEP, "rupees": 15000})], language="te")
    assert new["reply"].startswith("₹15,000: ") and new["chips"]  # a number is a change, never a no
    assert _turn(book, first["state"], "no, not on the 4th", [use("drop")], [use("drop")], language="en")[0]["state"]["waiting"] == []
    change, _ = _turn(book, first["state"], "సరిచెయ్యి", language="te")
    again, _ = _turn(book, change["state"], "రాత్రి 8 కి", [use("keep", **{**KEEP, "remind_at": "20:00"})], language="te")
    assert "రాత్రి 8 గంటలకు" in again["reply"] and book.mine(ME) == []
    assert _turn(book, first["state"], "biryani near me", [use("leave")])[0] is None


def test_days_and_times_that_cannot_be(book):
    for wrong in ({"pay_on": "2026-12-20"}, {"pay_on": "soon"}, {**KEEP, "remind_on": "2027-01-05"}, {**KEEP, "remind_at": "9pm"}, {**KEEP, "remind_on": "2026-12-29", "remind_at": "18:00"}):
        with pytest.raises(tp.ToolError):
            tp.check(wrong, NOW)
    assert tp.check({"pay_on": "2027-01-04"}, NOW)["remind_at"] == "2027-01-03T09:00+05:30", "no time said: the morning before"
    assert tp.check({"pay_on": "2026-12-30"}, NOW)["remind_at"] == "2026-12-30T09:00+05:30"
    with pytest.raises(tp.ToolError):
        tp.check({"pay_on": "2026-12-29"}, NOW)
    late, _ = _turn(book, {"waiting": [tp.check(KEEP, NOW)], "asked": True, "last": "x"}, "yes", now=datetime(2027, 1, 3, 22, 0, tzinfo=IST))
    assert "over" in late["reply"] and book.mine(ME) == []
    assert tp.money(100000050) == "₹10,00,000.50" and tp.money(50000) == "₹500" and tp.money(None) == ""
    assert time_words(time(12, 30), 2) == "12:30 pm" and time_words(time(0, 0), 0) == "రాత్రి 12 గంటలకు" and day_words(date(2027, 1, 3), 1) == "रविवार, 3 जनवरी"


def test_the_dates_of_weekdays_are_found_by_code(book):
    c = tp.check({"pay_on": "monday", "remind_on": "sunday", "remind_at": "21:00"}, NOW)
    assert (c["due_on"], c["remind_at"]) == ("2027-01-04", "2027-01-03T21:00+05:30")
    assert tp.check({"pay_on": "tuesday"}, NOW)["due_on"] == "2027-01-05", "said on a Tuesday = the next one"
    assert tp.check({"pay_on": "tomorrow", "remind_on": "tomorrow", "remind_at": "08:30"}, NOW)["remind_at"] == "2026-12-30T08:30+05:30"
    assert tp.check({"pay_on": "2027-01-20", "remind_on": "monday"}, NOW)["remind_at"] == "2027-01-18T09:00+05:30"
    none = {k: v for k, v in KEEP.items() if k != "rupees"}
    got, _ = _turn(book, {}, WORDS, [use("keep", **none)], [use("keep", **KEEP)], before=HISTORY)
    assert got["reply"].startswith("₹51,610.80"), "the total of the sum before is not forgotten"


def test_one_that_comes_every_month_moves_with_its_reminder(book):
    book.save(ME, {**tp.check({**KEEP, "what": "rent", "every": "month"}, NOW), "lang": "en"})
    row = book.paid(ME, book.mine(ME)[0]["id"])
    assert (row["due_on"], row["remind_at"]) == ("2027-02-04", "2027-02-03T21:00+05:30")
    book.now[0] = datetime(2027, 2, 3, 21, 1, tzinfo=IST)
    assert book.send_due() == {"sent": 1}


def test_a_month_nobody_said_paid_goes_on_by_itself(book):
    book.save(ME, {**tp.check({**KEEP, "every": "month"}, NOW), "lang": "en"})
    for month in (1, 2, 3):
        for day in range(1, 28):
            book.now[0] = datetime(2027, month, day, 21, 5, tzinfo=IST)
            book.send_due()
    assert len(book.pushed) == 3
    rid = book.mine(ME)[0]["id"]
    assert book.paid(ME, rid)["due_on"] == "2027-04-04", "said late: April stands"
    assert book.paid(ME, rid)["due_on"] == "2027-05-04", "paid before its day: the one after"


def test_a_kept_one_is_changed_and_two_come_in_one_breath(book):
    first, _ = _turn(book, {}, WORDS, [use("keep", **KEEP)], before=HISTORY)
    saved, _ = _turn(book, first["state"], "yes")
    other, _ = _turn(book, saved["state"], "make it 8", [use("keep", **{**KEEP, "remind_at": "20:00", "instead_of": "k1"})])
    _turn(book, other["state"], "yes")
    assert [r["remind_at"][11:16] for r in book.mine(ME)] == ["20:00"]
    two, _ = _turn(book, {}, "rent 8000 on 4th, EMI 4000 on 10th", [use("keep", what="rent", rupees=8000, pay_on="2027-01-04"), use("keep", what="EMI", rupees=4000, pay_on="2027-01-10")])
    assert "₹8,000" in two["reply"] and "₹4,000" in two["reply"]
    assert _turn(book, two["state"], "yes")[0]["wrote"] == 1 and len(book.mine(ME)) == 3
    both, _ = _turn(book, {}, "all paid", [use("paid", id="k1"), use("paid", id="k9")], [use("paid", id="k1"), use("paid", id="k2"), use("paid", id="k3")])
    assert both["wrote"] == 1 and book.mine(ME) == [], "one wrong id: nothing was done the first time"


def test_a_sum_goes_through_the_calculator_and_a_photo_is_seen(book):
    got, _ = _turn(book, {}, "450+380+220 save, pay monday", [use("keep", rupees=1040, pay_on="monday")], [use("calculate", rows=[{"name": "t", "sum": "450+380+220"}])],
                   [use("keep", rupees=1050, pay_on="monday")])
    assert got["reply"].startswith("₹1,050")
    ask = Ask([use("keep", what="current bill", rupees=1450, pay_on="2027-01-20")])
    got = tp.turn({}, "save this and remind me", book, ME, ask=ask, language="en", now=NOW, facts="Type: DOCUMENT\nVisible text: Amount 1450 Due 20/01/2027")
    assert "₹1,450" in got["reply"] and "Due 20/01/2027" in json.dumps(ask.seen[0][1])


def test_nothing_kept_is_an_answer_not_a_refusal():
    assert not tp._refuses("మీరు సేవ్ చేసినది ఏమీ లేదు.") and not tp._refuses("अभी कुछ सेव नहीं है।")
    assert tp._refuses("బిల్లు సేవ్ చేయలేను.") and tp._refuses("मैं याद नहीं दिला सकती, सेव नहीं कर सकती।") and tp._refuses("I cannot set a reminder")


def test_a_push_google_could_not_take_is_sent_again(tmp_path):
    from types import SimpleNamespace

    from app.services.push_service import PushLater, PushService

    push = PushService(str(tmp_path / "p.db"))
    codes, posted = [503, 200], []
    push._account = {"project_id": "p", "client_email": "x", "private_key": "y"}
    push._access_token = lambda: "t"
    push._person = lambda u: u
    push.tokens = lambda _u: ["a"]
    push.client = SimpleNamespace(post=lambda _url, json, headers: (posted.append(json), SimpleNamespace(status_code=codes.pop(0), text=""))[1])
    words = {"title": "a", "body": "b", "route": "/", "event_key": "due:1", "must": True}
    with pytest.raises(PushLater):
        push.notify(ME, **words)
    assert push.notify(ME, **words) == 1 and push.notify(ME, **words) == 0 and len(posted) == 2
    assert posted[0]["message"]["android"]["priority"] == "high"


def test_it_never_says_it_cannot(book):
    got, ask = _turn(book, {}, WORDS, [say("I can't save bills or set reminders, please set it on your phone.")], [use("keep", **KEEP)], before=HISTORY)
    assert got["chips"] and ask.forced == ["any", "any"]
    asks, _ = _turn(book, {}, "remind me about the rent", [use("say", why="pay_day_missing", words="On which day do you pay it?")])
    assert asks["reply"] == "On which day do you pay it?" and not asks["chips"]


def test_the_calculator_hands_over_what_is_no_sum():
    ask = Ask([say("I can't save bills or set reminders, so please note Sunday 9 pm yourself.")], [use("leave")])
    assert es.turn(WORDS, ask=ask, language="English", before=HISTORY) is None and ask.forced == ["", "any"]
    assert es.turn("add 20 kilos", ask=Ask([say("Twenty kilos at which rate?")]), language="English", before=HISTORY) == "Twenty kilos at which rate?"


def test_after_a_sum_it_goes_straight_to_what_they_have_to_pay(monkeypatch, tmp_path):
    from app.services import shopkeeper_talk

    kept = st.TalkStore(str(tmp_path / "t.db"))
    kept.save(ME + st.SUMS, {"last": HISTORY[-1]["text"]})
    monkeypatch.setattr(route, "shop_talk_store", lambda _r: kept)
    monkeypatch.setattr(route, "_signed_user", lambda _r: ME)
    monkeypatch.setattr(shopkeeper_talk, "asker", lambda _s: Ask([use("leave", to_pay=True)]))
    with pytest.raises(es.ToPay):
        route._sums_go_on(object(), _Service, WORDS, WORDS, "en", HISTORY)
    assert not kept.get(ME + st.SUMS)


def test_the_ai_chooses_it_and_the_next_words_come_back(monkeypatch, tmp_path, book):
    from types import SimpleNamespace

    from app.api.routes import due_reminders
    from app.services import shopkeeper_talk

    assert "to_pay: true" in tp.prompt_block([tp.CAPABILITY]) and not tp.prompt_block([])
    assert tp.chosen({"to_pay": True}, [tp.CAPABILITY]) and not tp.chosen({"to_pay": True}, []) and not tp.chosen({"to_pay": False}, [tp.CAPABILITY])
    assert tp.chosen({"action": "set_bill_reminder"}, [tp.CAPABILITY]) and not tp.chosen({"action": "set_reminder"}, [tp.CAPABILITY])
    assert tp.chosen({"action": "to_pay"}, [tp.CAPABILITY]) and tp.perhaps({"action": "set_reminder"}) and tp.perhaps({"action": "x", "app_action": {"key": "skill_make"}})
    assert not tp.perhaps({"action": "advise", "app_action": None}) and not tp.perhaps(None)
    assert not tp.chosen({"action": "save_bill", "chat_card": "shop_talk"}, [tp.CAPABILITY])
    kept, request = st.TalkStore(str(tmp_path / "t.db")), SimpleNamespace(app=SimpleNamespace(state=SimpleNamespace(container=None)))
    monkeypatch.setattr(route, "shop_talk_store", lambda _r: kept)
    monkeypatch.setattr(route, "_signed_user", lambda _r: ME)
    monkeypatch.setattr(due_reminders, "service", lambda _c: book)
    far = {"rupees": 51610.8, "pay_on": (datetime.now(IST).date().replace(day=1).replace(year=datetime.now(IST).year + 1)).isoformat()}
    ask = Ask([use("keep", **far)])
    monkeypatch.setattr(shopkeeper_talk, "asker", lambda _s: ask)
    assert route._to_pay(request, _Service, WORDS, "en", HISTORY, started=True) is None, "no talk going on"
    asked = route._to_pay(request, _Service, WORDS, "en", HISTORY)
    assert asked.source == "universal_ai" and asked.suggestions == ["Yes", "Change", "No"]
    now = [*HISTORY, {"role": "user", "text": WORDS}, {"role": "assistant", "text": asked.reply}]
    assert route._to_pay(request, _Service, "yes", "en", now, started=True).reply.startswith("Saved.") and len(book.mine(ME)) == 1


def test_where_is_it_kept_gets_the_page_and_never_the_three_lines(book):
    from app.services import one_setup

    way = one_setup.way(one_setup.TO_PAY, "te", ["one_setup", "seller_mode"])
    book.save(ME, {**tp.check(KEEP, NOW), "lang": "te"})
    asked = "రిమాండ్ సేవ్ చేసింది ఎలా చూడాలి నేను ఎక్కడ సేవ్ చేశారు ఏంటి అనేది"
    got = tp.turn({}, asked, book, ME, ask=Ask([use("where")]), language="te", now=NOW, way=way)
    assert got["page"] is True and got["wrote"] == 0 and got["chips"] == []
    assert got["reply"].startswith("₹51,610.80") and got["reply"].endswith(way) and "గుర్తులు" in got["reply"]
    assert tp.turn({}, asked, book, "app-phone-9200009912", ask=Ask([use("where")]), language="te", now=NOW, way=way) is None


def test_a_promise_to_remind_with_nothing_behind_it_comes_here(book):
    assert tp.perhaps({"action": "answer_app_question", "reply": "ఆదివారం రాత్రి 8 గంటలకు గుర్తు చేస్తాను."}) is True
    assert tp.perhaps({"action": "chat", "reply": "I'll remind you on Sunday."}) is True
    assert tp.perhaps({"action": "answer_app_question", "reply": "…", "app_action": {"key": "where_s_topay"}}) is True
    assert tp.perhaps({"action": "chat", "reply": "అద్దె నెలకు ఒకసారి కట్టాలి."}) is False
