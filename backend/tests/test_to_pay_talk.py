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
    assert "51610.8" in json.dumps(ask.seen[0][1]) and "Monday 2027-01-04" in ask.seen[0][0]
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
    first, _ = _turn(book, {}, WORDS, [use("keep", **KEEP)], language="te")
    assert first["reply"] == "₹51,610.80: కట్టాల్సిన రోజు సోమవారం, జనవరి 4. ఆదివారం, జనవరి 3, రాత్రి 9 గంటలకు గుర్తు చేస్తాను. ఇలా సేవ్ చేయనా?"
    assert _turn(book, first["state"], "కాదు", language="te")[0]["state"]["waiting"] is None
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
    late, _ = _turn(book, {"waiting": tp.check(KEEP, NOW), "asked": True, "last": "x"}, "yes", now=datetime(2027, 1, 3, 22, 0, tzinfo=IST))
    assert "over" in late["reply"] and book.mine(ME) == []
    assert tp.money(100000050) == "₹10,00,000.50" and tp.money(50000) == "₹500" and tp.money(None) == ""
    assert time_words(time(12, 30), 2) == "12:30 pm" and time_words(time(0, 0), 0) == "రాత్రి 12 గంటలకు" and day_words(date(2027, 1, 3), 1) == "रविवार, 3 जनवरी"


def test_one_that_comes_every_month_moves_with_its_reminder(book):
    book.save(ME, {**tp.check({**KEEP, "what": "rent", "every": "month"}, NOW), "lang": "en"})
    row = book.paid(ME, book.mine(ME)[0]["id"])
    assert (row["due_on"], row["remind_at"]) == ("2027-02-04", "2027-02-03T21:00+05:30")
    book.now[0] = datetime(2027, 2, 3, 21, 1, tzinfo=IST)
    assert book.send_due() == {"sent": 1}


def test_it_never_says_it_cannot(book):
    got, ask = _turn(book, {}, WORDS, [say("I can't save bills or set reminders, please set it on your phone.")], [use("keep", **KEEP)])
    assert got["chips"] and ask.forced == ["", "any"]


def test_the_calculator_hands_over_what_is_no_sum():
    ask = Ask([say("I can't save bills or set reminders, so please note Sunday 9 pm yourself.")], [use("leave")])
    assert es.turn(WORDS, ask=ask, language="English", before=HISTORY) is None and ask.forced == ["", "any"]
    assert es.turn("add 20 kilos", ask=Ask([say("Twenty kilos at which rate?")]), language="English", before=HISTORY) == "Twenty kilos at which rate?"


def test_the_ai_chooses_it_and_the_next_words_come_back(monkeypatch, tmp_path, book):
    from types import SimpleNamespace

    from app.api.routes import due_reminders
    from app.services import shopkeeper_talk

    assert "to_pay: true" in tp.prompt_block([tp.CAPABILITY]) and not tp.prompt_block([])
    assert tp.chosen({"to_pay": True}, [tp.CAPABILITY]) and not tp.chosen({"to_pay": True}, []) and not tp.chosen({"to_pay": False}, [tp.CAPABILITY])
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
