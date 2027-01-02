"""The first page follows the person (owner 2027-01-02, docs/designs/home-for-you/)."""
from __future__ import annotations

import json
import time

import pytest
from fastapi.testclient import TestClient

from app.services import auto_language, home_for_you, memory_facts, profile_memory, read_script

U = "app-phone-919000012345"
OWN = [{"id": "b1", "name": "Sai Tailors", "role": "owner", "template": "general", "kit": {"names": [{"en": "Tailor", "te": "టైలర్"}]}}]
GOOD = {"me": ["దగ్గరలో ఫ్రిజ్ షాపులు చూపించు", "ఈ నెల ఖర్చు ఎంత?", "ఫ్రిజ్‌లు పోల్చి చెప్పు", "సాయంత్రం ఏం వండాలి?"],
        "shop": ["ఈ రోజు ఇవ్వాల్సిన బట్టలు", "కొత్త ఆర్డర్ రాయి", "కొలతలు రాసుకో"],
        "offer": {"words": "మీరు ఫ్రిజ్ చూస్తున్నారు. ఇంకొన్ని చూపించనా?", "say": "ఫ్రిజ్‌లు చూపించు"}}


@pytest.fixture()
def db(tmp_path):
    return str(tmp_path / "home.db")


def _wants(db, what="fridge", **more):
    return profile_memory.record_from_demand(db, U, {"subject": what, "side": "NEED", "domain": "product", "constraints": {}, **more})


def _go(db, answer, shops=(), now=None, phone="te"):
    asked = []

    def ask(prompt):
        asked.append(prompt)
        return answer if isinstance(answer, str) else json.dumps(answer, ensure_ascii=False)

    got = home_for_you.lines_for(db, U, phone, list(shops), ask, now=now, run=lambda job: job())
    return got, asked


def test_nobody_known_keeps_the_fixed_lines_and_costs_nothing(db):
    got, asked = _go(db, GOOD)
    assert got == {"me": [], "shop": [], "shops": {}, "offer": None, "own_shop": False, "making": False} and not asked


def test_the_lines_are_made_from_what_this_person_does(db):
    _wants(db)
    got, asked = _go(db, GOOD, OWN)
    assert got["making"] and got["own_shop"] and not got["me"]  # the page never waits: it looks once more
    assert "fridge" in asked[0] and "owns: Sai Tailors [Tailor]" in asked[0] and "in Telugu, in Telugu letters (తెలుగు)" in asked[0]
    got, asked = _go(db, GOOD, OWN)
    assert not asked and not got["making"]
    assert got["me"] == GOOD["me"] and got["shop"] == GOOD["shop"] and got["offer"]["say"] == "ఫ్రిజ్‌లు చూపించు"


def test_a_new_shop_changes_it_at_once_the_talk_a_few_times_a_day(db):
    now = time.time()
    _wants(db)
    _go(db, GOOD, now=now)
    _wants(db, "washing machine")
    assert not _go(db, GOOD, now=now + 60)[1]  # only the talk changed: later
    assert _go(db, GOOD, OWN, now=now + 120)[1]  # they have a shop now
    _wants(db, "saree")
    assert _go(db, GOOD, OWN, now=now + 120 + home_for_you.AGAIN_AFTER)[1]
    for n in range(20):  # other shops, other languages: never more than so many a day for one person
        _go(db, GOOD, [{**OWN[0], "name": f"Shop {n}"}], now=now + 200 + home_for_you.AGAIN_AFTER + n, phone=("te", "hi", "en")[n % 3])
    day = home_for_you._connect(db).execute("SELECT max(s) FROM (SELECT sum(runs) s FROM home_lines GROUP BY day)").fetchone()[0]
    assert day <= home_for_you.ALL_A_DAY


def test_two_phones_in_two_languages_keep_their_own_lines(db):
    _wants(db)
    english = {"me": ["Show me fridges", "Compare fridges"], "shop": [], "shops": {}, "offer": None}
    _go(db, GOOD), _go(db, english, phone="en")
    for _ in range(3):
        te, asked = _go(db, GOOD)
        en, more = _go(db, english, phone="en")
        assert te["me"] == GOOD["me"] and en["me"] == english["me"] and not asked and not more


def test_everybody_together_has_a_brake(db, monkeypatch):
    _wants(db)
    monkeypatch.setattr(home_for_you.platform_settings, "get", lambda key, default=None: 0)
    got, asked = _go(db, GOOD)
    assert not asked and not got["making"]
    monkeypatch.undo()
    monkeypatch.setattr(home_for_you, "_making", {"a", "b", "c", "d"})  # four are being made: the next opening tries again
    got, asked = _go(db, GOOD)
    assert not asked and not got["making"]


def test_deleted_while_it_was_being_made_stays_deleted(db):
    _wants(db, "wedding ring")
    jobs = []
    home_for_you.lines_for(db, U, "te", [], lambda _: json.dumps(GOOD), run=jobs.append)
    profile_memory.delete(db, U)
    home_for_you.forget(db, U)
    jobs[0]()
    assert home_for_you._connect(db).execute("SELECT count(*) FROM home_lines").fetchone()[0] == 0


def test_whose_shop_it_is():
    works = {"id": "b2", "name": "Lakshmi Kirana", "role": "cashier", "status": "open"}
    assert home_for_you.owns_shop([]) is False and home_for_you.owns_shop([works]) is None and home_for_you.owns_shop([works, OWN[0]]) is True


def test_a_shop_closed_for_good_is_not_their_life_any_more(db):
    from app.services.pos_store import SETUP

    _wants(db)
    got, asked = _go(db, GOOD, [{**OWN[0], "status": "closed", "status_note": ""}])
    assert got["own_shop"] is False and "no shop or business" in asked[0]
    got, asked = _go(db, GOOD, [{**OWN[0], "status": "closed", "status_note": SETUP}])
    assert got["own_shop"] is True and "owns: Sai Tailors" in asked[0]


def test_no_answer_keeps_the_old_lines_and_rests_an_hour(db):
    now = time.time()
    _wants(db)
    assert _go(db, "", now=now)[1]
    assert not _go(db, GOOD, now=now + 60)[1]
    assert _go(db, GOOD, now=now + home_for_you.AFTER_A_MISS + 5)[1]
    assert _go(db, GOOD, now=now + home_for_you.AFTER_A_MISS + 9)[0]["me"] == GOOD["me"]


@pytest.mark.parametrize("line", ["షుగర్ మందులు చూపించు", "9848012345 కి కాల్ చెయ్యి", "₹4500 ఫ్రిజ్ చూపించు", "https://x.in చూడు", "Show me fridges now",
                                  "అ", "నాకు వ్యాపారం లేదు", "deep freezer ధరలు చూపించు", "ఇది చాలా చాలా పెద్ద వాక్యం దీన్ని ఎవరూ బటన్ మీద చదవలేరు కదా మరి"])
def test_what_never_stands_on_a_screen(line):
    made = home_for_you.clean(json.dumps({"me": [line, *GOOD["me"][:2]], "shop": [], "offer": {"words": line, "say": line}}), "buyer -- fridge", "te", "native", "n1")
    assert made["me"] == GOOD["me"][:2] and made["offer"] is None


def test_names_that_are_written_so_everywhere_stay():
    made = home_for_you.clean(json.dumps({"me": ["నా షాప్ ASKODOX లో పెట్టు", "EMI ఎంత అవుతుంది?"], "shop": []}), "", "te", "native", "")
    assert len(made["me"]) == 2


def test_one_good_line_is_no_list_and_a_shop_may_pay_its_workers():
    assert home_for_you.clean(json.dumps({"me": ["Show fridges"], "shop": []}), "", "en", "native", "") is None
    made = home_for_you.clean(json.dumps({"me": ["Work out the salary", "Show fridges", "Find a plumber"], "shop": ["Work out the salary", "Make a bill"]}), "", "en", "native", "")
    assert made["me"] == ["Show fridges", "Find a plumber"] and made["shop"] == ["Work out the salary", "Make a bill"]
    clinic = ["Next patient", "Order medicines", "ఎవరు అప్పు ఉన్నారు?"]
    assert home_for_you.clean(json.dumps({"me": clinic, "shop": clinic[:2]}), "", "en", "native", "") == {"me": [], "shop": clinic[:2], "shops": {}, "offer": None}


def test_what_they_say_to_an_offer_stands_by_itself(db):
    def offer(say):
        raw = json.dumps({"me": GOOD["me"], "shop": [], "offer": {"words": GOOD["offer"]["words"], "say": say}}, ensure_ascii=False)
        return home_for_you.clean(raw, "", "te", "native", "n1")["offer"]

    assert offer("అవును, ఫ్రిజ్ మోడల్స్ చూపించు")["say"] == "ఫ్రిజ్ మోడల్స్ చూపించు"
    assert offer("అవును, చూడాలి") is None  # "yes, I want to see": nobody knows what


def test_other_letters_are_asked_for_once_more(db):
    _wants(db)
    answers = [json.dumps({"me": ["Fridge chupinchu", "Fridge shops"], "shop": []}), json.dumps(GOOD)]
    home_for_you.lines_for(db, U, "te", [], lambda _: answers.pop(0), run=lambda job: job())
    assert not answers and _go(db, GOOD)[0]["me"] == GOOD["me"]


def test_a_no_is_for_the_thing_not_for_the_words(db):
    now = time.time()
    _wants(db)
    _go(db, GOOD, now=now)
    first = _go(db, GOOD, now=now)[0]["offer"]["id"]
    _wants(db, "washing machine")
    other = {**GOOD, "offer": {"words": "ఫ్రిజ్ కావాలి అన్నారు కదా, చూపించమంటారా?", "say": "ఫ్రిజ్ మోడల్స్ చూపించు"}}
    _wants(db)  # the fridge again
    _go(db, other, now=now + home_for_you.AGAIN_AFTER + 5)
    again = _go(db, other, now=now + home_for_you.AGAIN_AFTER + 9)[0]["offer"]
    assert again["words"] == other["offer"]["words"] and again["id"] == first


@pytest.mark.parametrize("need", ["piles doctor nearby", "divorce lawyer", "personal loan"])
def test_some_needs_are_never_offered_where_others_look(db, need):
    _wants(db, need)
    _go(db, GOOD)
    assert _go(db, GOOD)[0]["offer"] is None


def test_the_offer_goes_when_it_was_found(db):
    item = _wants(db)
    _go(db, GOOD)
    assert _go(db, GOOD)[0]["offer"]
    profile_memory.correct(db, U, item["id"], status="completed")
    assert _go(db, GOOD)[0]["offer"] is None


def test_the_language_of_the_page_unless_they_read_another(db):
    assert home_for_you.language_of(db, U, "te") == ("te", "native")
    auto_language.learn(db, U, "te", "frize konali")
    assert home_for_you.language_of(db, U, "en") == ("en", "native")  # types Telugu in English letters on an English phone: like the rest of the page
    read_script.save(db, U, "native")
    assert home_for_you.language_of(db, U, "en") == ("te", "native")  # said that they read Telugu letters
    auto_language.learn(db, U, "", "always hindi", wish="hi")
    assert home_for_you.language_of(db, U, "en") == ("hi", "native")
    made = home_for_you.clean(json.dumps({"me": ["Deggara shop chupinchu", "ఫ్రిజ్ చూపించు", "Ee nela kharchu entha?"], "shop": []}), "", "te", "latin", "")
    assert made["me"] == ["Deggara shop chupinchu", "Ee nela kharchu entha?"]


def test_what_the_ai_called_private_is_in_no_line():
    known = 'asked about "maa nannaki sugar undi em tinali" (active)\nbuyer -- walking shoes [active]'
    raw = json.dumps({"leave_out": ['asked about "maa nannaki sugar undi em tinali" (active)'],
                      "me": ["Tinali em nannaki", "Walking shoes chupinchu", "Ee nela kharchu entha"], "shop": [],
                      "offer": {"words": "Nannaki em tinali ani chustunnara?", "say": "chupinchu"}})
    made = home_for_you.clean(raw, known, "te", "latin", "n1")
    assert made["me"] == ["Walking shoes chupinchu", "Ee nela kharchu entha"] and made["offer"] is None


def test_memory_off_or_deleted_takes_the_lines_along(db):
    _wants(db)
    _go(db, GOOD)
    profile_memory.set_enabled(db, U, False)
    assert _go(db, GOOD)[0]["me"] == []
    assert home_for_you.told(db, U) == []
    assert home_for_you._connect(db).execute("SELECT count(*) FROM home_lines").fetchone()[0] == 0


def test_the_address_is_only_for_a_signed_in_person(tmp_path, monkeypatch):
    from app.services.session_tokens import issue_token
    from server import app, container

    client = TestClient(app)
    assert client.get("/api/me/home-asks").status_code == 401
    head = {"Authorization": "Bearer " + issue_token("app-phone-919000055555", container.settings.session_token_secret)}
    assert client.get("/api/me/home-asks?lang=te", headers=head).json() == {"me": [], "shop": [], "shops": {}, "offer": None, "own_shop": False, "making": False}
