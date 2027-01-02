"""Owner 2027-01-02: when a talk is finished, "I have prepared this for you, will you look?" -- and then kept, step by step, only after the yes."""
import json
from datetime import date, datetime, timedelta, timezone

import pytest

from app.api.routes import in_app_assistant as route
from app.services import keep_talk as kt, prepared as pr, shop_talk as st
from app.services.due_reminders import IST, DueError, DueReminders, next_moment
from app.services.family_lists import FamilyLists
from tests.test_exact_sums import Ask as _Ask
from tests.test_shop_talk import use



class Ask(_Ask):
    def __call__(self, *, keep=True, **given):
        return super().__call__(**given)


ME = "app-phone-9200009922"
NOW = datetime(2027, 1, 2, 15, 0, tzinfo=IST)  # Saturday
CAPS = ("prepared", "keep_on_phone", "home_list", "suggestions")
TALK = [{"role": "user", "text": "నాన్నగారు ఉదయం 8, రాత్రి 8 కి మాత్రలు వేసుకోవాలి, మర్చిపోతున్నారు"}, {"role": "assistant", "text": "డబ్బాలో రోజువారీగా సర్దిపెట్టండి.\n\nఒకసారి చూస్తారా?"}]
TABLETS = {"what": "నాన్నగారి మాత్రలు", "times": ["08:00", "20:00"], "every": "day"}


@pytest.fixture()
def book(tmp_path):
    clock, sent = [NOW], []
    kept = DueReminders(str(tmp_path / "d.db"), notify=lambda *a: sent.append(a), clock=lambda: clock[0].astimezone(timezone.utc))
    kept.now, kept.pushed, kept.home = clock, sent, FamilyLists(str(tmp_path / "d.db"))
    return kept


def _turn(book, state, words, *replies, language="te", now=NOW, **more):
    ask = Ask(*replies)
    got = kt.turn(json.loads(json.dumps(state)), words, book, book.home, ME, ask=ask, language=language, now=now, on_phone=more.pop("on_phone", True), **more)
    return got, ask


def test_the_next_moment():
    day = date(2027, 1, 2)
    assert next_moment(["08:00", "20:00"], "day", day, NOW).isoformat() == "2027-01-02T20:00:00+05:30"
    assert next_moment(["08:00"], "day", day, NOW).date() == date(2027, 1, 3)
    assert next_moment(["08:00"], "day", date(2027, 1, 10), NOW).date() == date(2027, 1, 10), "not before its first day"
    assert next_moment(["07:00"], "week", day, NOW, [0, 2]).date() == date(2027, 1, 4)
    assert next_moment(["07:00"], "week", date(2027, 1, 5), datetime(2027, 1, 12, 7, 0, tzinfo=IST)).date() == date(2027, 1, 19)
    assert next_moment(["09:00"], "", day, NOW) is None
    ends = [next_moment(["09:00"], "month", date(2027, 1, 31), datetime(2027, m, 15, 0, 0, tzinfo=IST)).date().isoformat() for m in (1, 2, 3, 4)]
    assert ends == ["2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30"], "the 31st comes back after a short month"
    assert next_moment(["09:00"], "year", date(2024, 2, 29), NOW).date() == date(2027, 2, 28)
    assert next_moment(["09:00"], "quarter", date(2026, 1, 15), NOW).date() == date(2027, 1, 15)


def test_his_fathers_tablets_from_the_offer_to_the_phone(book):
    first, ask = _turn(book, {}, "చూపించు", [use("remind", **TABLETS)], before=TALK, begin={"kind": "reminder", "about": "నాన్నగారి మాత్రలు"})
    assert first["reply"] == ("**నాన్నగారి మాత్రలు**: ప్రతి రోజూ, ఉదయం 8 గంటలకు, రాత్రి 8 గంటలకు. ఆ సమయానికి మీ ఫోన్‌కి నోటిఫికేషన్ వస్తుంది. ఇలా ఉంచనా?")
    assert first["chips"] == ["అవును", "సరిచెయ్యి", "కాదు"] and book.mine(ME) == []
    assert "just offered: reminder" in ask.seen[0][0] and "ఉదయం 8" in json.dumps(ask.seen[0][1], ensure_ascii=False)
    again, _ = _turn(book, first["state"], "రాత్రి 9 కి", [use("remind", **{**TABLETS, "times": ["08:00", "21:00"]})])
    assert "రాత్రి 9 గంటలకు" in again["reply"] and book.mine(ME) == []
    kept, _ = _turn(book, again["state"], "అవును")
    assert kept["wrote"] == 1 and kept["page"] == "reminder" and "మొదటిది శనివారం, జనవరి 2, రాత్రి 9" in kept["reply"]
    for at, count in ((datetime(2027, 1, 2, 20, 59, tzinfo=IST), 0), (datetime(2027, 1, 2, 21, 0, tzinfo=IST), 1), (datetime(2027, 1, 2, 21, 1, tzinfo=IST), 0), (datetime(2027, 1, 3, 8, 0, tzinfo=IST), 1)):
        book.now[0] = at
        assert book.send_due() == {"sent": count}, at
    assert book.pushed[1][1:4] == ("నాన్నగారి మాత్రలు", "ఉదయం 8 గంటలకు గుర్తు చేయమన్నారు.", "/me/due-reminders")
    assert book.pushed[0][4] != book.pushed[1][4], "each time is a push of its own"
    book.now[0] = datetime(2027, 1, 4, 12, 0, tzinfo=IST)  # the server was off from Sunday night: the morning's is not told at noon
    row = book.mine(ME)[0]
    assert book.send_due() == {"sent": 0} and book.mine(ME)[0]["remind_at"].startswith("2027-01-04T21:00")
    assert (row["when_te"], row["when_en"]) == ("ప్రతి రోజూ, ఉదయం 8 గంటలకు, రాత్రి 9 గంటలకు", "every day, 8 am, 9 pm")
    gone, _ = _turn(book, {}, "మాత్రలు గుర్తు ఇక వద్దు", [use("stop", id="k1")])
    assert gone["wrote"] == 1 and book.mine(ME) == []


def test_once_is_over_after_it_and_a_push_that_failed_comes_again(book):
    book.remember(ME, "రేపు 10కి డాక్టర్", ["19:00"], date(2027, 1, 2), lang="te")
    book.now[0] = datetime(2027, 1, 2, 19, 0, tzinfo=IST)
    good, book.notify = book.notify, lambda *a: (_ for _ in ()).throw(RuntimeError("no net"))
    assert book.send_due() == {"sent": 0} and len(book.mine(ME)) == 1
    book.notify = good
    assert book.send_due() == {"sent": 1} and book.mine(ME) == []
    with pytest.raises(DueError):
        book.remember(ME, "x", ["08:00"], date(2027, 1, 2))


def test_a_time_nobody_told_is_asked_and_days_are_found_by_code(book):
    asks, _ = _turn(book, {}, "నాన్న మాత్రలకి గుర్తు చెయ్యి", [use("remind", what="నాన్న మాత్రలు", times=[], every="day")], [use("say", why="time_or_day_missing", words="ఏ టైమ్‌కి వేసుకోవాలి?")])
    assert asks["reply"] == "ఏ టైమ్‌కి వేసుకోవాలి?" and asks["state"]["waiting"] == [] and asks["chips"] == []
    for wrong in ({"what": "x", "times": ["9pm"], "every": "day"}, {"what": "x", "times": ["09:00"]}, {"what": "x", "times": ["09:00"], "on": "today"}, {"what": "x", "times": ["09:00"], "every": "week"},
                  {"what": "x", "times": ["09:00"], "on": "2026-12-01"}):
        with pytest.raises(kt.ToolError):
            kt.reminder(wrong, NOW)
    weekly = kt.reminder({"what": "gym", "times": ["6:00"], "days": ["monday", "friday"]}, NOW)
    assert (weekly["every"], weekly["days"], weekly["next"]) == ("week", [0, 4], "2027-01-04T06:00+05:30")
    assert kt.told(weekly, 2) == "**gym**: every Monday, Friday, 6 am"
    assert kt.told(kt.reminder({"what": "సర్వీస్", "times": ["09:00"], "every": "half_year", "on": "2027-01-10"}, NOW), 0) == "**సర్వీస్**: ఆరు నెలలకోసారి, ఆదివారం, జనవరి 10, ఉదయం 9 గంటలకు"


def test_a_warranty_goes_to_the_phone_and_only_there(book):
    given = {"item": "Samsung ఫ్రిజ్", "shop": "రిలయన్స్ డిజిటల్", "bought_on": "today", "months": 24}
    first, _ = _turn(book, {}, "చూపించు", [use("warranty", **given)], begin={"kind": "warranty", "about": "ఫ్రిజ్"})
    assert first["reply"].startswith("**Samsung ఫ్రిజ్**: రిలయన్స్ డిజిటల్, కొన్న రోజు శనివారం, జనవరి 2, 2027, వారంటీ మంగళవారం, జనవరి 2, 2029 వరకు.") and "ఫోన్‌లోనే" in first["reply"]
    kept, _ = _turn(book, first["state"], "అవును")
    assert kept["page"] == "warranty" and "బిల్లు ఫోటో" in kept["reply"] and book.mine(ME) == []
    assert {k: kept["keep"][0][k] for k in ("item", "shop", "bought_on", "until")} == {"item": "Samsung ఫ్రిజ్", "shop": "రిలయన్స్ డిజిటల్", "bought_on": "2027-01-02", "until": "2029-01-02"}
    older, _ = _turn(book, {}, "fridge warranty", [use("warranty", **given)], [use("leave")], on_phone=False)
    assert older is None, "an app that cannot keep it never says it is kept"
    assert kt.warranty({"item": "TV", "bought_on": "monday"}, NOW)["bought_on"] == "2026-12-28" and kt.told(kt.warranty({"item": "TV"}, NOW), 2) == "**TV**"


def test_the_home_list_says_who_else_sees_it(book):
    lid = book.home.mine(ME)["lists"][0]["id"]
    with book._connect() as conn:
        conn.execute("INSERT INTO family_list_members (list_id, phone_key, user_id, added_by, added_at) VALUES (?, '9200009933', 'app-phone-9200009933', ?, '')", (lid, ME))
    first, _ = _turn(book, {}, "ఇంటికి కావాల్సినవి రాయి", [use("list", items=["పాలు 2 లీటర్లు", "టమాటాలు 1 కిలో"])])
    assert first["reply"] == "**కొనాల్సినవి**: పాలు 2 లీటర్లు, టమాటాలు 1 కిలో. ఇంటి లిస్ట్‌లో ఉన్న ఇంకో 1 మందికి కూడా కనిపిస్తుంది. ఇలా ఉంచనా?"
    assert book.home.mine(ME)["lists"][0]["items"] == []
    kept, _ = _turn(book, first["state"], "అవును")
    assert kept["page"] == "list" and [i["text"] for i in book.home.mine(ME)["lists"][0]["items"]] == ["పాలు 2 లీటర్లు", "టమాటాలు 1 కిలో"]
    assert book.home.others("app-phone-9200009944") == 0


def test_no_change_and_other_words(book):
    first, _ = _turn(book, {}, "remind", [use("remind", **TABLETS)], language="en")
    assert first["reply"].endswith("Shall I keep it like this?") and first["chips"] == ["Yes", "Change", "No"]
    no, _ = _turn(book, first["state"], "no", language="en")
    assert no["refused"] and no["state"]["waiting"] == [] and book.mine(ME) == []
    assert _turn(book, first["state"], "change", language="en")[0]["reply"] == "What shall I change?"
    assert _turn(book, first["state"], "biryani near me", [use("leave")])[0] is None
    with pytest.raises(kt.ToPay):
        _turn(book, {}, "rent 5th", [use("pay")])
    with pytest.raises(kt.ToPay):  # the amount is never lost in an ordinary reminder
        _turn(book, {}, "supplier ki 12000 somavaram ivvali, gurthu cheyi", [use("remind", what="supplier ki 12000", times=["21:00"], on="sunday")], [use("pay")])
    same = [use("remind", what="walk 5000 steps", times=["06:00"], every="day")]
    assert _turn(book, {}, "remind me to walk 5000 steps at 6 every day", same, same, language="en")[0]["chips"][0] == "Yes"
    tamil, _ = _turn(book, {}, "நினைவூட்டு", [use("remind", **TABLETS)], language="ta", own=lambda line: "தமிழ்: " + line)
    assert tamil["reply"].startswith("தமிழ்: **") and tamil["chips"] == ["ஆம்", "மாற்று", "இல்லை"]
    assert _turn(book, tamil["state"], "ஆம்", language="ta", own=lambda line: line)[0]["wrote"] == 1


def test_a_shop_keepers_customer_is_not_his_own_reminder(book):
    for side, told in ((True, 1), (False, 0)):
        got, ask = _turn(book, {}, "lakshmi ki 2 nelala tablets icha, gurthu cheyyi", [use("leave")], shop_side=side)
        assert got is None and str(ask.seen).count("the keeper of their shop now") == told


def test_what_is_kept_is_known_and_never_mixed_with_what_is_paid(book):
    from app.services import to_pay_talk as tp

    book.remember(ME, "నాన్నగారి మాత్రలు", ["08:00"], date(2027, 1, 3), "day")
    book.save(ME, {"kind": "rent", "title": "rent", "due_on": "2027-01-05", "every": "month", "remind_at": "2027-01-04T09:00+05:30"})
    kept, offered = pr.known(book.mine(ME), [{"about": "fridge", "day": "2027-01-01", "answer": "no"}], NOW.date())
    assert "నాన్నగారి మాత్రలు: every day, 8 am" in kept and "rent: to pay on Tuesday, January 5" in kept and offered == "fridge (they said no)"
    ask = Ask([use("say", why="answer_from_kept", words="rent")])
    tp.turn({}, "what do i have to pay", book, ME, ask=ask, language="en", now=NOW)
    assert "rent" in ask.seen[0][0] and "మాత్రలు" not in ask.seen[0][0]


def test_the_stops(tmp_path):
    assert pr.may("warranty", CAPS) and not pr.may("warranty", ("prepared",)) and not pr.may("list", (*CAPS, "seller_mode")) and not pr.may("list", CAPS[:2]) and pr.may("reminder", ())
    assert pr.asks("Shall I?") and pr.asks("ఏది కావాలి?** ") and not pr.asks("Take rest. [[more]] Why?")
    assert pr.joined("Answer.\n[[more]]\nlong", "Look?") == "Answer.\n\nLook?\n[[more]]\nlong"
    assert pr.chips("te") == ("చూపించు", "వద్దు") and pr.chips("ta")[1] == "இப்போது வேண்டாம்" and pr.chips("bn") == ("Show me", "Not now")
    offers, day = pr.Offers(str(tmp_path / "o.db")), NOW.date()
    row = offers.offered(ME, "reminder", "నాన్నగారి మాత్రలు", day)
    assert offers.why_not(ME, "reminder", "నాన్నగారి మాత్రలకు గుర్తు", day) == "same" and offers.why_not(ME, "warranty", "ఫ్రిజ్", day) == ""
    assert offers.why_not(ME, "reminder", "నాన్నగారి బీపీ మాత్రలు", day, ["బీపీ మాత్రలు"]) == "kept"
    offers.answer(ME, row, "no")
    assert offers.why_not(ME, "reminder", "పరీక్ష", day + timedelta(days=5)) == "refused" and offers.why_not(ME, "reminder", "పరీక్ష", day + timedelta(days=31)) == ""
    offers.offered(ME, "warranty", "ఫ్రిజ్", day)
    assert offers.why_not(ME, "list", "సరుకులు", day) == "today" == offers.resting(ME, day) and offers.resting(ME, day + timedelta(days=1)) == ""
    offers.offered(ME, "list", "సరుకులు", day + timedelta(days=1))
    assert offers.resting(ME, day + timedelta(days=10)) == "quiet" and offers.why_not(ME, "to_pay", "EMI", day + timedelta(days=40)) == ""
    assert offers.why_not("somebody-else", "reminder", "x", day) == ""


LINE = "నాన్నగారి మాత్రలకి ఉదయం 8, రాత్రి 8 గుర్తు సిద్ధం చేశాను, ఒకసారి చూస్తారా?"


def test_it_is_made_ready_beside_the_answer():
    def made(*replies, may=lambda _k: True):
        ask = Ask(*replies)
        return kt.prepare("words", TALK, ask=ask, language="te", now=NOW, may=may, kept="rent", offered="fridge"), ask

    got, ask = made([use("remind", **TABLETS, line=LINE)])
    assert (got["kind"], got["about"], got["line"]) == ("reminder", "నాన్నగారి మాత్రలు", LINE) and got["waiting"][0]["times"] == ["08:00", "20:00"]
    assert "KEPT: rent" in ask.seen[0][0] and "OFFERED: fridge" in ask.seen[0][0] and "ఉదయం 8" in json.dumps(ask.seen[0][1], ensure_ascii=False)
    assert made([use("nothing")])[0] is None and made([use("remind", **TABLETS, line="")])[0] is None
    assert made([use("remind", what="మాత్రలు", times=[], every="day", line=LINE)], [use("nothing")])[0] is None, "no time told: nothing is offered"
    said, _ = made([use("remind", **TABLETS, line="I have saved a reminder for the tablets, please look at it once.")])
    assert said["line"] == "మీ కోసం ఇది రాసి సిద్ధం చేశాను, ఒకసారి చూస్తారా?", "nothing is kept before the yes, and nothing says so"
    pay, _ = made([use("pay", what="బైక్ EMI", rupees=3200, pay_on="2027-01-05", every="month", line=LINE)])
    assert pay["kind"] == "to_pay" and pay["waiting"][0]["amount_paise"] == 320000
    assert made([use("list", about="బిర్యానీ సరుకులు", line=LINE)])[0]["waiting"] == [] and made([use("warranty", item="TV", line=LINE)])[0] is None
    names = {t["name"] for t in kt._offer_tools(lambda k: pr.may(k, ("prepared",)))}
    assert names == {"remind", "pay", "nothing"}


def _chat(monkeypatch, tmp_path, decision, tools=(), plan="later", side="buyer_mode"):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    app = create_app()
    service = app.state.container.universal_ai_assistant_service
    service.anthropic_api_key = "test"
    seen = []

    def decide(message, history=None, locale="te", location="", capabilities=(), user_memory=None, keep=None, **_more):
        seen.append({"keep": keep is not None})
        if keep is not None and plan == "asked":
            return {"reply": "…", "domain": "GENERAL", "transactional": False, "action": "keep", "confidence": 1.0, "entities": {}}
        if keep is not None and plan == "later":
            keep()
        return json.loads(json.dumps(decision))

    monkeypatch.setattr(service, "decide", decide)
    ask = Ask(*tools)
    from app.services import shopkeeper_talk

    monkeypatch.setattr(shopkeeper_talk, "asker", lambda *_a, **_k: ask)
    who = f"app-phone-92{abs(hash(str(tmp_path))) % 10**8:08d}"
    head = {"Authorization": "Bearer " + issue_token(who, app.state.container.settings.session_token_secret)}
    client, history = TestClient(app), []

    def say(words, signed=True):
        got = client.post("/api/in-app/assistant", json={"message": words, "locale": "te", "history": list(history),
                                                         "capabilities": ["suggestions", "app_actions", "one_setup", "keep_on_phone", "home_list", side]}, headers=head if signed else {})
        assert got.status_code == 200, got.text
        history.extend([{"role": "user", "text": words}, {"role": "assistant", "text": got.json()["reply"]}])
        return got.json()

    return say, app, who, seen


ANSWER = {"reply": "రోజువారీ డబ్బాలో సర్దిపెట్టండి.", "domain": "GENERAL", "transactional": False, "action": "answer", "confidence": 0.9, "entities": {}, "suggestions": ["ఇంకా చెప్పు"]}
READY = [use("remind", **TABLETS, line=LINE)]


def _rows(app, who):
    return route._offers(type("R", (), {"app": app})()).rows(who)


def test_in_the_chat_offer_show_yes(monkeypatch, tmp_path):
    say, app, who, seen = _chat(monkeypatch, tmp_path, ANSWER, [READY, READY])
    first = say("నాన్నగారు మాత్రలు మర్చిపోతున్నారు, ఉదయం 8 రాత్రి 8")
    assert first["reply"] == ANSWER["reply"] + "\n\n" + LINE and first["suggestions"] == ["చూపించు", "వద్దు", "ఇంకా చెప్పు"]
    shown = say("చూపించు")
    assert shown["action"] == "keep" and shown["reply"].endswith("ఇలా ఉంచనా?") and shown["suggestions"] == ["అవును", "సరిచెయ్యి", "కాదు"] and len(seen) == 1, "shown at once, no AI"
    kept = say("అవును")
    assert kept["app_action"]["route"] == "/me/due-reminders" and "ఉంచాను" in kept["reply"]
    from app.api.routes import due_reminders

    assert [r["title"] for r in due_reminders.service(app.state.container).mine(who)] == ["నాన్నగారి మాత్రలు"] and _rows(app, who)[0]["answer"] == "yes"
    assert "చూస్తారా" not in say("సరే, థాంక్స్")["reply"], "the same thing is not offered twice"


def test_a_change_right_after_it_was_shown(monkeypatch, tmp_path):
    say, app, who, _ = _chat(monkeypatch, tmp_path, ANSWER, [READY, [use("remind", **{**TABLETS, "times": ["08:00", "21:00"]})]])
    say("నాన్నగారు మాత్రలు మర్చిపోతున్నారు"), say("చూపించు")
    assert "రాత్రి 9 గంటలకు" in say("రాత్రి 9 కి")["reply"]


def test_what_they_have_to_pay_goes_on_in_its_own_talk(monkeypatch, tmp_path):
    day = (datetime.now(timezone.utc).astimezone(IST).date() + timedelta(days=9)).isoformat()
    say, app, who, _ = _chat(monkeypatch, tmp_path, ANSWER, [[use("pay", what="బైక్ EMI", rupees=3200, pay_on=day, every="month", line="బైక్ EMI కి గుర్తు సిద్ధం చేశాను, ఒకసారి చూస్తారా?")]])
    say("బైక్ EMI 3200 కట్ అవుతుంది")
    shown = say("చూపించు")
    assert shown["action"] == "to_pay" and shown["reply"].startswith("బైక్ EMI, ₹3,200") and say("అవును")["reply"].startswith("సేవ్ చేశాను")


def test_in_the_chat_no_and_passed_over(monkeypatch, tmp_path):
    say, app, who, _ = _chat(monkeypatch, tmp_path, ANSWER, [READY])
    say("నాన్నగారు మాత్రలు మర్చిపోతున్నారు")
    assert say("వద్దు")["reply"] == "సరే." and _rows(app, who)[0]["answer"] == "no"
    assert "చూస్తారా" not in say("ఇంకో ప్రశ్న")["reply"]


@pytest.mark.parametrize("change", [{"reply": "ఏ మాత్రలు?"}, {"search_ready": True}, {"chat_card": "skill"}, {"unsafe": True}, {"action": "clarify_need"}])
def test_nothing_is_offered_on_top_of_something_else(monkeypatch, tmp_path, change):
    say, app, who, _ = _chat(monkeypatch, tmp_path, {**ANSWER, **change}, [READY])
    assert "చూస్తారా" not in say("మాత్రలు")["reply"] and _rows(app, who) == []


def test_a_button_to_the_same_thing_gives_way_to_what_is_ready(monkeypatch, tmp_path):
    action = {"key": "skill_make", "route": "/skills", "label": "x"}
    say, app, who, _ = _chat(monkeypatch, tmp_path, {**ANSWER, "app_action": action}, [READY])
    got = say("నాన్నగారు మాత్రలు మర్చిపోతున్నారు")
    assert got["reply"].endswith(LINE) and got["app_action"] is None
    other = {"key": "pos_bill", "route": "/pos", "label": "x"}
    say, app, who, _ = _chat(monkeypatch, tmp_path / "b", {**ANSWER, "app_action": other}, [READY])
    assert say("నాన్నగారు మాత్రలు మర్చిపోతున్నారు")["reply"] == ANSWER["reply"] and _rows(app, who) == []


def test_somebody_who_is_not_signed_in_gets_the_answer_alone(monkeypatch, tmp_path):
    say, _, _, seen = _chat(monkeypatch, tmp_path, ANSWER, [READY])
    assert say("మా నాన్న మాత్రలు మర్చిపోతారు", signed=False)["reply"] == ANSWER["reply"] and seen == [{"keep": False}]


def test_asked_for_goes_straight_to_the_talk(monkeypatch, tmp_path):
    say, _, _, seen = _chat(monkeypatch, tmp_path, ANSWER, [[use("remind", what="నీళ్లు తాగాలి", times=["06:00"], every="day")], [use("leave")], [use("leave")]], plan="asked")
    assert say("రోజూ 6 కి నీళ్లు తాగమని గుర్తు చెయ్యి")["reply"].startswith("**నీళ్లు తాగాలి**: ప్రతి రోజూ, ఉదయం 6 గంటలకు.")
    assert say("గోల్డ్ ధర పెరిగితే చెప్పు")["reply"] == ANSWER["reply"] and seen[-1] == {"keep": False}, "not for this talk: the chat answers itself"


def test_a_name_from_the_shops_list_is_heard_by_the_shop_first(monkeypatch, tmp_path):
    from types import SimpleNamespace

    from app.api.routes import pos_frontdesk

    shops = SimpleNamespace(products=lambda _b, _u: [{"name": "Rice", "name_te": "బియ్యం"}], my_businesses=lambda _u: [{"id": "b", "permissions": ["customers"]}], customers=lambda _b, _u: [{"name": "లక్ష్మి"}, {"name": "రాజు"}])
    monkeypatch.setattr(pos_frontdesk, "_store", lambda _r: shops)
    assert route._names_theirs(None, ME, "lakshmi ki 2 nelala tablets icha") and not route._names_theirs(None, ME, "రేపు బ్యాంక్‌కి వెళ్ళాలి")
    assert route._names_theirs(None, ME, "biyyam ekkada pettam", items=True) and not route._names_theirs(None, ME, "biyyam ekkada pettam")
    shops.my_businesses = lambda _u: [{"id": "b", "permissions": ["sell"]}]
    assert not route._names_theirs(None, ME, "lakshmi ki 2 nelala tablets icha")
    # In the chat: the shop answers; what it hands back goes on as their own reminder.
    monkeypatch.setattr(route, "_chat_cards", lambda *_a: ("shop_talk",))
    monkeypatch.setattr(route, "_names_theirs", lambda *_a: True)
    for told, want in (("లక్ష్మి: 60 రోజులకి సరిపోతుంది", "60"), ("", "ఇలా ఉంచనా?")):
        monkeypatch.setattr(route, "_shop_talk", lambda *_a, **k: None if k.get("started") or not told else route.AssistantDecision(
            reply=told, domain="GENERAL", transactional=False, action="shop_talk", confidence=1.0, source="universal_ai"))
        say, *_ = _chat(monkeypatch, tmp_path, ANSWER, [[use("remind", **TABLETS)]], plan="asked", side="seller_mode")
        assert want in say("lakshmi ki tablets icha, gurthu cheyyi")["reply"]


def test_the_planner_notices_it(monkeypatch):
    from app.services import universal_ai_assistant_service as svc

    assert '"keep"' in svc.PLANNER_PROMPT and "2 years warranty" in svc.PLANNER_PROMPT


def test_erased_with_the_account():
    import inspect

    from app.api.routes import account_privacy

    assert "prepared_offers" in inspect.getsource(account_privacy) and "KEEP" in inspect.getsource(st.erase_in)
