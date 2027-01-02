"""Owner 2027-01-01 (docs/designs/complaint-copy): every complaint about an order has a number, a copy as recorded, and two clocks."""
import re
from datetime import datetime, timedelta, timezone

import pytest

from app.services import care_ticket, care_ticket_page, data_notices, order_care, order_care_talk
from app.services.care_ticket import IST, level, moment, one_month
from app.services.pos_store import PosError

from tests.test_order_care import BUYER, OTHER, OWNER, T0, Shop, plain_settings  # noqa: F401

WORDS = "1 కేజీ స్కిన్‌లెస్ చికెన్ రాలేదు,\nడబ్బు కట్టాను."


@pytest.fixture()
def food(tmp_path):
    return Shop(tmp_path)


def copies(shop, oid):
    return shop.care.tickets(oid)


def copy(shop, oid, at=-1):
    return shop.care.copy(copies(shop, oid)[at]["path"].rsplit("/", 1)[1])


# ------------------------------------------------------------------ the two clocks
def test_one_month_is_the_same_day_of_the_next_month_in_india():
    at = lambda *a: datetime(*a, tzinfo=IST)  # noqa: E731
    assert one_month(at(2027, 1, 2, 10, 15)) == at(2027, 2, 2, 10, 15)
    assert one_month(at(2027, 1, 31, 9)) == at(2027, 2, 28, 9) and one_month(at(2027, 12, 31, 9)) == at(2028, 1, 31, 9)
    assert one_month("2027-01-31T20:00:00+00:00") == at(2027, 3, 1, 1, 30)  # already February in India


def test_how_near_the_end_is():
    came = datetime(2027, 1, 2, 10, 15, tzinfo=IST)
    days = {9: 0, 10: 1, 14: 1, 15: 2, 25: 2, 26: 3, 30: 3, 31: 4, 90: 4}
    assert {d: level(came, came + timedelta(days=d)) for d in days} == days
    february = datetime(2027, 2, 1, 8, tzinfo=IST)
    assert [level(february, february + timedelta(days=d)) for d in (10, 15, 23, 28)] == [1, 2, 3, 4]


def test_our_own_word_is_the_one_the_policies_give():
    assert f"{care_ticket.PROMISE_DAYS} days" in data_notices.GRIEVANCE["en"] and f"{care_ticket.PROMISE_DAYS} రోజుల్లో" in data_notices.GRIEVANCE["te"]


# ------------------------------------------------------------------ who gets a number, and whose words
def test_a_complaint_gets_its_number_and_copy_at_once(food):
    oid = food.came()
    food.care.report(oid, "missing", BUYER, words=WORDS)
    ticket, = copies(food, oid)
    assert ticket["no"] == "AD-2612-0001" and ticket["open"]
    got = copy(food, oid)
    assert got["said"] == [{"at": T0.isoformat(), "words": WORDS, "photos": 0}]  # letter for letter, the new line too
    assert got["received_at"] == got["told_at"] == T0.isoformat() and got["shop"]["name"] == "Test Shop" and got["order"]["items"] == ["Test Cake ×1"]
    told = [p for p in food.to(BUYER) if "AD-2612-0001" in p[1]]
    assert len(told) == 1 and "కేజీ" not in " ".join(told[0][1:3])
    assert got["steps"], "the first step is the shop's turn"
    food.now[0] += timedelta(minutes=5)
    food.care.report(oid, "missing", BUYER, words="ఇంకా రాలేదు")  # told again while it is open: the same complaint, one more word
    food.care.report(oid, "missing", BUYER, words="ఇంకా రాలేదు")
    assert len(copies(food, oid)) == 1 and [s["words"] for s in copy(food, oid)["said"]] == [WORDS, "ఇంకా రాలేదు"]
    assert len([p for p in food.to(BUYER) if "AD-2612" in p[1]]) == 1
    food.care.report(oid, "broken", BUYER)
    assert [t["no"] for t in copies(food, oid)] == ["AD-2612-0001", "AD-2612-0002"]


def test_in_a_talk_the_copy_holds_what_they_said_not_what_the_model_wrote(food):
    oid = food.came()
    answers = [[{"type": "tool_use", "id": "t1", "name": "tell_trouble", "input": {"kind": "missing", "words": "ఒక వస్తువు రాలేదు"}}], [{"type": "text", "text": "షాపుని అడిగాను అండి."}]]
    order_care_talk.turn({}, "అయ్యో, ఒక ప్లేట్ రానే లేదు కదా", ask=lambda **k: {"content": answers.pop(0), "usage": {}}, care=food.care, desk=food.desk, user=BUYER, order_id=oid)
    assert [s["words"] for s in copy(food, oid)["said"]] == ["అయ్యో, ఒక ప్లేట్ రానే లేదు కదా"]
    assert food.stored(oid)[0]["words"] == "ఒక వస్తువు రాలేదు"  # the shop goes on reading the short one


def test_what_the_clock_found_is_a_complaint_only_when_they_are_not_content(food):
    oid = food.place()
    food.later(minutes=11)
    assert [c["kind"] for c in food.cases(oid)] == ["silent"] and copies(food, oid) == []
    food.care.person(oid, BUYER, "ఎవరూ మాట్లాడట్లేదు")
    assert len(copies(food, oid)) == 1 and copy(food, oid)["said"][0]["words"] == "ఎవరూ మాట్లాడట్లేదు"


def test_telling_a_payment_or_asking_to_cancel_is_no_complaint(food):
    oid = food.place()
    food.go(oid, "preparing")
    food.care.report(oid, "cancel", BUYER, words="వద్దు")
    food.later(minutes=1)
    assert food.cases(oid) and copies(food, oid) == []
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "no", words="తయారైపోయింది")
    food.care.answer(ask["id"], BUYER, "yes", words="కాదు, మనిషి చూడాలి")
    assert len(copies(food, oid)) == 1
    paid = food.came("care-txn-0002")
    food.care.report(paid, "paid", BUYER, complaint=False)
    food.later(minutes=1)
    assert copies(food, paid) == []


def test_told_on_the_old_screen_has_its_own_time_and_words(food):
    oid = food.came()
    food.fair.report(oid, "broken", note="పగిలిపోయింది", customer=BUYER)
    food.now[0] += timedelta(minutes=3)
    food.care.tick()
    got = copy(food, oid)
    assert got["received_at"] == T0.isoformat() and got["told_at"] == (T0 + timedelta(minutes=3)).isoformat() and got["said"][0]["words"] == "పగిలిపోయింది"


def test_an_open_complaint_from_before_gets_its_number_from_the_clock(food):
    oid = food.came()
    food.care.report(oid, "bad", BUYER, words="చల్లగా ఉంది")
    with food.store._tx() as conn:
        for table in ("care_tickets", "care_said"):
            conn.execute(f"DELETE FROM {table}")
    food.later(hours=1)
    got = copy(food, oid)
    assert got["received_at"] == T0.isoformat() and got["said"][0]["words"] == "చల్లగా ఉంది"


def test_for_staff_and_testers_only_until_it_is_opened(tmp_path):
    shop = Shop(tmp_path, allow=lambda user: False)
    oid = shop.place()
    shop.go(oid, "preparing")
    with pytest.raises(PosError):
        shop.care.report(oid, "late", BUYER)
    shop.set(oid, stage="rejected", refund_state="claimed", refund_paise=20000)
    shop.care.tick()
    assert shop.cases(oid)
    shop.care.person(oid, BUYER)
    assert copies(shop, oid) == []


# ------------------------------------------------------------------ near its end
def test_before_the_last_day_our_people_know_and_a_person_looks(food):
    oid, told = food.came(paid=True), []
    food.care.warn = lambda title, body, key: told.append((title, body, key))
    food.care.report(oid, "not_came", BUYER, words="అందలేదు")
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.staff_outcome(ask["id"], "staff-1", "shop_gives", amount_paise=5000)
    for day in range(1, 40):
        food.now[0] = T0 + timedelta(days=day)
        food.care.tick()
        food.care.tick()
    assert [k.rsplit(":", 1)[1] for _t, _b, k in told] == ["1", "2", "3", "4"]  # each once
    assert all("AD-2612-0001" in k and "అందలేదు" not in t + b and "9400" not in t + b for t, b, k in told)
    assert food.stored(oid)[0]["staff_at"]
    row = next(r for r in order_care.waiting(food.path) if r["id"] == ask["id"])
    assert row["ticket"] == "AD-2612-0001" and isinstance(row["left"], int)


# ------------------------------------------------------------------ how it ended, and what is forgotten
def test_the_copy_stays_after_the_end_and_goes_with_the_case(food):
    oid = food.came()
    food.care.report(oid, "other", BUYER, words="ప్లేటు పగిలింది")
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "yes", words="కొత్తది పంపుతున్నాం")
    food.now[0] += timedelta(hours=1)
    food.care.answer(ask["id"], BUYER, "yes")
    got, token = copy(food, oid), copies(food, oid)[0]["path"].rsplit("/", 1)[1]
    assert got["closed_at"] and not copies(food, oid)[0]["open"] and any("కొత్తది పంపుతున్నాం" in s["te"] for s in got["steps"])
    assert [s["words"] for s in got["said"]] == ["ప్లేటు పగిలింది"]  # a yes is no complaint
    for lang in ("te", "hi", "en"):
        html = care_ticket_page.render(got, token, lang)
        assert got["no"] in html and "1915" in html and "<script" not in html and "<form" not in html and got["now"][lang] in html
    food.care.report(oid, "other", BUYER, words="మళ్ళీ అదే")
    assert len(copies(food, oid)) == 2  # a closed one is not opened again
    food.later(days=order_care.KEEP_DAYS + 5)
    food.later(days=order_care.KEEP_DAYS + 5)
    assert food.care.copy(token) == {}
    with food.store._connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM care_said WHERE words = 'ప్లేటు పగిలింది'").fetchone()[0] == 0


def test_with_the_account_the_words_and_the_page_go(food):
    oid = food.came()
    food.care.report(oid, "bad", BUYER, words="చల్లగా ఉంది")
    token = copies(food, oid)[0]["path"].rsplit("/", 1)[1]
    with food.store._tx() as conn:
        order_care.erase_in(conn, BUYER)
    assert food.care.copy(token) == {} == food.care.copy("gone-AD-2612-0001") and copies(food, oid) == []
    with food.store._connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM care_said").fetchone()[0] == conn.execute("SELECT COUNT(*) FROM care_steps").fetchone()[0] == 0
        assert conn.execute("SELECT no FROM care_tickets").fetchone()["no"] == "AD-2612-0001"
    food.later(days=40)  # no clock rings for somebody who left
    assert not [p for p in food.pushes if "గడువు" in p[1]]


def test_the_same_number_on_a_shops_link_is_forgotten_too(food):
    oid = food.came()
    food.care.report(oid, "bad", BUYER, words="చల్లగా ఉంది")
    with food.store._tx() as conn:
        conn.execute("UPDATE pos_desk_orders SET customer_user = 'weblink-9000000001' WHERE id = ?", (oid,))
        order_care.erase_in(conn, "app-phone-919000000001")  # a Firebase sign-in has the 91, the link page has not
        assert conn.execute("SELECT COUNT(*) FROM care_said").fetchone()[0] == 0


# ------------------------------------------------------------------ one trouble, one number (fresh review of the design)
def test_an_offer_nobody_answers_is_closed_once_and_never_numbered_again(food):
    oid = food.came()
    food.care.report(oid, "broken", BUYER, words="పగిలింది")
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "change", seen_paise=ask["paise"], amount_paise=3000)
    got = copy(food, oid)
    assert got["asks"] and got["silence_ends_it"] and "3 రోజుల్లో" in care_ticket_page.render(got, "t", "te")
    for _ in range(14):
        food.later(days=1)
    assert len(copies(food, oid)) == 1 and len(food.stored(oid)) == 1 and not copies(food, oid)[0]["open"]
    assert "జవాబు రాలేదు" in copy(food, oid)["now"]["te"]


def test_a_shops_no_to_a_complaint_is_not_settled_by_silence(food):
    oid = food.came()
    food.care.report(oid, "other", BUYER, words="ప్లేటు మురికిగా ఉంది")
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "no", words="మేం శుభ్రంగానే ఇచ్చాం")
    assert not copy(food, oid)["silence_ends_it"]
    food.later(days=3, minutes=1)
    assert food.cases(oid)[0]["state"] == "person" and food.tasks


def test_late_told_on_the_old_screen_is_a_complaint_too(food):
    oid = food.came()
    with food.store._tx() as conn:
        at = T0.isoformat()
        conn.execute("INSERT INTO pos_fair (id, order_id, business_id, invoice_id, kind, base_paise, note, status, created_at, updated_at) VALUES"
                     " ('f1', ?, ?, '', 'late', 20000, 'గంట ఆలస్యం', 'asked', ?, ?)", (oid, food.biz, at, at))
    food.later(minutes=2)
    got = copy(food, oid)
    assert got["received_at"] == T0.isoformat() and got["said"][0]["words"] == "గంట ఆలస్యం"


def test_take_it_back_and_call_me_stay_one_complaint(tmp_path):
    shop = Shop(tmp_path, "clothing")
    oid = shop.came()
    shop.care.report(oid, "other", BUYER, words="చెయ్యి చిరిగింది")
    shop.care.take_back(oid, BUYER, words="give it back", said="వెనక్కి తీసుకోండి")
    shop.care.person(oid, BUYER, said="నాకు కాల్ చేయండి")
    assert len(copies(shop, oid)) == 1
    assert [s["words"] for s in copy(shop, oid)["said"]] == ["చెయ్యి చిరిగింది", "వెనక్కి తీసుకోండి", "నాకు కాల్ చేయండి"]


def test_words_we_made_up_are_never_theirs(food):
    oid = food.place()
    food.go(oid, "preparing")
    food.care.take_back(oid, BUYER)
    assert copy(food, oid)["said"] == [] and "రాయలేదు" in care_ticket_page.render(copy(food, oid), "t", "te")


def test_what_was_only_asked_about_belongs_to_the_complaint(food):
    log = [{"who": "buyer", "text": "కూర చల్లగా ఉంది"}, {"who": "care", "text": "అయ్యో. ఏ కూర అండి?"}]
    assert care_ticket.own_words(log, "రెండోది") == "కూర చల్లగా ఉంది\nరెండోది"
    assert care_ticket.own_words([*log[:1], {"who": "care", "text": "సరే అండి."}], "ధర ఎంత?") == "ధర ఎంత?"
    oid = food.came()
    food.care.report(oid, "bad", BUYER, said="కూర చల్లగా ఉంది")
    food.care.report(oid, "bad", BUYER, said="కూర చల్లగా ఉంది\nరెండోది")
    assert [s["words"] for s in copy(food, oid)["said"]] == ["కూర చల్లగా ఉంది", "రెండోది"]


def test_an_old_no_is_no_answer_to_a_new_complaint(food):
    oid = food.came()
    food.care.report(oid, "bad", BUYER, words="చల్లగా ఉంది")
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "no", seen_paise=ask["paise"], words="వేడిగానే ఇచ్చాం")
    food.care.answer(ask["id"], BUYER, "no")  # leaves it
    food.now[0] += timedelta(hours=2)
    food.care.report(oid, "bad", BUYER, words="తిన్నాక వాసన వచ్చింది")
    assert len(copies(food, oid)) == 2 and "వేడిగానే" not in copy(food, oid)["now"]["te"]


def test_a_number_somebody_wrote_does_not_reach_the_copy(food):
    oid = food.came()
    food.care.report(oid, "other", BUYER, words="ప్లేటు పగిలింది")
    ask = food.care.shop_view(food.biz, OWNER)["cases"][0]
    food.care.shop_answer(food.biz, OWNER, ask["id"], "yes", words="రవికి 9440000999 కాల్ చేయండి")
    food.care.staff_outcome(ask["id"], "staff-1", "explained", words="రవితో 9440000999 లో మాట్లాడాం, కొత్తది ఇచ్చారు")
    got = copy(food, oid)
    assert "9440000999" not in str(got) and "ASKODOX చెప్పింది" in got["now"]["te"]


def test_our_people_see_the_record_with_numbers_hidden_and_nobody_else_gets_the_link(food):
    oid = food.came()
    food.care.report(oid, "other", BUYER, words="నా నంబర్ 9876543210, కాల్ చేయండి")
    ask, = food.care.shop_view(food.biz, OWNER)["cases"]
    token = copies(food, oid)[0]["path"].rsplit("/", 1)[1]
    staff = food.care.staff_case(ask["id"])
    assert ask["ticket"] == staff["ticket"]["no"] == "AD-2612-0001" and staff["ticket"]["left"] == 31 and "9876543210" not in str(staff)
    assert token not in str(ask) and token not in str(staff)
    assert "9876543210" in copy(food, oid)["said"][0]["words"]  # their own copy is as they told it
    with pytest.raises(PosError):
        food.care.view(oid, OTHER)


# ------------------------------------------------------------------ the page and the paper
def test_the_page_says_it_plainly_and_runs_nothing(food):
    oid = food.came()
    food.care.report(oid, "missing", BUYER, words="<script>alert(1)</script> రాలేదు")
    html = care_ticket_page.render(copy(food, oid), "tok", "te")
    assert "&lt;script&gt;" in html and "<script" not in html and "26 డిసెంబర్ 2026, మ. 12:00" in html
    assert "10 జనవరి 2027" in html and "26 జనవరి 2027" in html  # our 15 days, the law's month
    assert "ఆపు" not in html and BUYER[-10:] not in html


def test_the_officers_phone_is_shown_only_when_the_owner_gave_one(monkeypatch):
    monkeypatch.delenv("ASKODOX_GRIEVANCE_PHONE", raising=False)
    assert care_ticket_page.officer_phone() == "" and "admin@askodox.com" in care_ticket_page.officer("te")[0][1]
    monkeypatch.setenv("ASKODOX_GRIEVANCE_PHONE", "+91 94400 00000")
    assert "9440000000" in care_ticket_page.officer("te")[0][1]


@pytest.mark.parametrize("lang", ["te", "hi", "en"])
def test_the_paper_is_made_for_any_script_and_any_length(food, lang):
    oid = food.came()
    for n in range(8):
        food.now[0] += timedelta(minutes=1)
        food.care.report(oid, "missing", BUYER, words=f"{n} தட்டு வரவில்லை ಒಂದು ತಟ್ಟೆ ਪਲੇਟ " + "చాలా పెద్ద మాట " * 50 + "x" * 200)
    paper = care_ticket_page.pdf(copy(food, oid), lang, food.now[0])
    assert paper.startswith(b"%PDF") and len(re.findall(rb"/Type\s*/Page\b", paper)) >= 2


def test_every_trouble_has_its_hindi_word():
    assert set(order_care.KIND_HI) == set(order_care.WORDS)
    assert moment("2027-01-02T04:45:00+00:00", "te") == "2 జనవరి 2027, ఉ. 10:15"


def test_the_copy_over_http(monkeypatch):
    import uuid

    from fastapi.testclient import TestClient

    from app.services import platform_settings, rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    for name in ("pos_store", "pos_frontdesk", "pos_bills", "shop_links"):
        monkeypatch.setattr(container, name, None, raising=False)
    real = platform_settings.get
    monkeypatch.setattr(platform_settings, "get", lambda k, d=None: 1 if k == "care.everybody" else real(k, d))
    client, tail = TestClient(app), str(uuid.uuid4().int)[:5]
    h = {"Authorization": f"Bearer {issue_token(f'app-phone-94116{tail}', container.settings.session_token_secret)}"}
    bid = client.post("/api/pos/businesses", headers=h, json={"name": "Copy Tiffins", "template": "restaurant", "state_code": "37"}).json()["id"]
    pid = client.post(f"/api/pos/businesses/{bid}/products", headers=h, json={"name": "Idli", "unit": "plate", "price_paise": 4000}).json()["id"]
    assert client.put(f"/api/pos/businesses/{bid}/link", headers=h, json={"slug": f"copy-{tail}"}).status_code == 200
    page = client.post(f"/s/copy-{tail}/order", follow_redirects=False, data={f"q_{pid}": "2", "name": "Ravi", "phone": f"94117{tail}", "kind": "takeaway", "via": "shop"}).headers["location"]
    done = client.post(page + "/care", data={"act": "report", "kind": "other", "words": "ప్లేటు ఎక్కడ"})
    assert done.status_code == 200 and "రాసుకున్నాం" in done.text
    link = re.search(r'href="(/t/care/[^"]+)"', done.text).group(1)
    got = client.get(link)
    assert got.status_code == 200 and "ప్లేటు ఎక్కడ" in got.text and re.search(r"AD-\d{4}-\d{4}", got.text)
    assert got.headers["cache-control"] == "no-store" and "script-src" not in got.headers["content-security-policy"] and "default-src 'none'" in got.headers["content-security-policy"]
    assert page.rsplit("/", 1)[1] not in got.text and f"94117{tail}" not in got.text  # a shared copy never opens the order, nor shows their number
    paper = client.get(link + "/copy.pdf?lang=hi")
    assert paper.headers["content-type"] == "application/pdf" and "AD-" in paper.headers["content-disposition"]
    assert client.get("/t/care/nope").status_code == client.get("/t/care/nope/copy.pdf").status_code == 404
    assert client.post(link).status_code == 405
