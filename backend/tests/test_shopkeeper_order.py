"""After the yes (owner 2026-12-25): "your bill is ready, I will tell you when it is sent and where it is now"."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

import pytest

from app.services import shopkeeper_order as so
from app.services import shopkeeper_talk as st
from tests.test_shopkeeper_talk import Brain, opened, say, use

START = datetime(2026, 12, 25, 5, 0, tzinfo=timezone.utc)
HOME = {"lines": [{"id": "g2", "qty": 1}], "delivery": True, "address": "గాంధీ నగర్, ఉయ్యూరు", "pin": "521165",
        "buyer_name": "రమ్య", "buyer_phone": "9000000001"}


@pytest.fixture
def clock(monkeypatch):
    at = {"now": START}
    monkeypatch.setattr(st, "_now", lambda: at["now"])

    def go(seconds):
        at["now"] = START + timedelta(seconds=seconds)
    return go


def ordered(given=HOME, words="థాంక్యూ అండీ! బిల్లు రెడీ, పంపగానే నేనే చెప్తాను."):
    state = opened()
    state["checkout"] = st.work_out(state["shelf"], given)
    return st.turn(state, "అవును", ask=Brain([say(words)]))


def tick(state, *rounds):
    return st.turn(state, "", ask=Brain(*rounds), tick=True)


def test_the_seller_speaks_after_the_yes_and_brings_every_step(clock):
    done = ordered()
    assert done["reply"] == "థాంక్యూ అండీ! బిల్లు రెడీ, పంపగానే నేనే చెప్తాను."
    assert done["checkout"]["order"] == "o1"
    order = done["orders"][0]
    assert [s["done"] for s in order["steps"]] == [True, False, False, False, False] and order["news_in"] == 31
    clock(10)
    early = tick(done["state"])
    assert early["quiet"] and early["reply"] == "" and early["state"] is done["state"]
    state = done["state"]
    for seconds, upto in ((31, 2), (61, 3), (91, 4), (121, 5)):
        clock(seconds)
        news = tick(state, [say("కొత్త సంగతి చెప్తున్నాను అండీ.")])
        assert news["reply"] and sum(s["done"] for s in news["orders"][0]["steps"]) == upto
        assert not tick(news["state"])["reply"]  # each step is told once
        state = news["state"]
    assert news["orders"][0] == {**news["orders"][0], "state": "done", "news_in": 0, "where": ""}


def test_late_news_tells_only_what_is_true_now(clock):
    done = ordered()
    clock(500)
    news = tick(done["state"], [say("మీకు చేరింది కదా! ఎలా ఉంది?")])
    assert news["orders"][0]["state"] == "done" and tick(news["state"])["quiet"]


def test_where_is_it_comes_from_the_clock(clock):
    done = ordered()
    clock(62)
    order = done["state"]["orders"][0]
    km, minutes = so.position(order, st._now())
    brain = Brain([say("ఇప్పుడే 40 కి.మీ దూరంలో ఉంది.")], [say(f"దారిలో ఉంది అండీ, {km} కి.మీ దూరంలో.")])
    asked = st.turn(done["state"], "ఎక్కడి దాకా వచ్చింది?", ask=brain)
    assert asked["reply"] == f"దారిలో ఉంది అండీ, {km} కి.మీ దూరంలో." and f"about {minutes} minutes" in brain.seen[0][0]
    assert "NEWS" in brain.seen[0][0] and "km and the minutes of an order" in brain.seen[1][0]
    assert not tick(asked["state"])["reply"]  # they were just told
    clock(70)
    assert so.position(order, st._now())[0] < km


def test_a_down_model_never_stops_the_news(clock):
    done = ordered()
    clock(65)
    assert "దారిలో ఉంది" in tick(done["state"])["reply"]  # Brain has no answer left


def test_no_rupees_and_no_made_up_distance_in_the_news(clock):
    done = ordered()
    clock(31)
    news = tick(done["state"], [say("బయలుదేరింది, ₹440 ఇవ్వండి.")], [say("రాజు 99 కి.మీ లో ఉన్నాడు.")])
    assert "బయలుదేరింది" in news["reply"] and "99" not in news["reply"] and "₹" not in news["reply"]


def test_cancel_and_address_only_while_it_is_in_the_shop(clock):
    done = ordered()
    moved = st.turn(done["state"], "అడ్రస్ మార్చండి", ask=Brain(
        [use("change_order", {"id": "o1", "address": "బస్టాండ్ దగ్గర", "pin": "521165"})], [say("మార్చాను.")]))
    assert moved["orders"][0]["place"] == "బస్టాండ్ దగ్గర - 521165"
    clock(40)
    brain = Brain([use("change_order", {"id": "o1", "cancel": True})], [say("ఇప్పటికే బయలుదేరింది అండీ.")])
    late = st.turn(moved["state"], "వద్దు, క్యాన్సిల్", ask=brain)
    assert late["orders"][0]["state"] == "going" and brain.seen[1][1][-1]["content"][0]["is_error"]
    gone = st.turn(done["state"], "వద్దు", ask=Brain([use("change_order", {"id": "o1", "cancel": True})], [say("సరే అండీ.")]))
    assert gone["orders"][0]["state"] == "going"  # it had left by then
    clock(5)
    gone = st.turn(done["state"], "వద్దు", ask=Brain([use("change_order", {"id": "o1", "cancel": True})], [say("సరే అండీ.")]))
    assert gone["orders"][0]["state"] == "cancelled" and gone["orders"][0]["news_in"] == 0
    clock(200)
    assert tick(gone["state"])["quiet"]


def test_that_it_came_is_told_by_itself_even_after_other_talk(clock):
    done = ordered()
    clock(130)
    other = st.turn(done["state"], "ఇంకో పంచె ఉందా?", ask=Brain([say("ఒకటే ఉందండి, చూపిస్తాను.")]))
    assert other["orders"][0]["state"] == "going" and other["orders"][0]["news_in"] == 1
    assert tick(other["state"], [say("మీకు చేరింది కదా, ఎలా ఉంది?")])["orders"][0]["state"] == "done"


def test_stars_go_to_the_order_and_a_second_order_keeps_the_first(clock):
    done = ordered()
    rated = st.turn(done["state"], "★★★★★", ask=Brain(), stars=5)
    assert rated["checkout"] is None and rated["orders"][0]["rating"]["stars"] == 5
    state = {**rated["state"], "checkout": st.work_out(opened()["shelf"], {**HOME, "delivery": False})}
    two = st.turn(state, "అవును", ask=Brain([say("ఇది కూడా తీసుకున్నాను.")]))
    assert [o["id"] for o in two["orders"]] == ["o1", "o2"] and two["orders"][1]["rating"] is None


@pytest.mark.parametrize("given, fee, way", [
    ({"delivery": True}, 40, "home"), ({"delivery": True, "by_courier": True}, 0, "parcel"), ({"visit": True}, -1, "visit"),
    ({}, 40, "pickup"), ({}, -1, "booked")])
def test_every_kind_of_shop_has_its_own_journey(given, fee, way):
    assert so.way_of({"delivery": bool(given.get("delivery"))}, given, fee) == way
    rows = so.WAYS[way]
    assert rows[0][0] == 0 and rows[-1][1] == "done" and [r[0] for r in rows] == sorted({r[0] for r in rows})
    assert all({"te", "hi", "en"} <= set(r[3]) for r in rows)
    order = {"way": way, "state": "going", "at": START.isoformat(), "km": 3.0, "told": 0}
    for first in (True, False):
        for language in ("te", "hi", "en", "ta"):
            assert so.plain_line(order, START + timedelta(seconds=45), language, first)


def test_the_seller_knows_when_nothing_can_be_changed_any_more(clock):
    order = ordered()["state"]["orders"][0]
    assert "can still be cancelled" in so.words([order], START)
    assert "can NOT be changed" in so.words([order], START + timedelta(seconds=40))


def test_an_english_answer_gets_a_third_try_and_the_rules_are_kept_apart_for_the_cache():
    brain = Brain([say("The bill is on your screen now.")], [say("The bill is on your screen now.")], [say("The bill is ready for you.")],
                  [say("బిల్లు రెడీ అండీ.")])
    assert st.turn(opened(), "సరే", ask=brain)["reply"] == "బిల్లు రెడీ అండీ." and "Telugu letters" in brain.seen[3][0]

    class Http:
        def post(self, _url, *, headers, json, timeout):
            self.sent = json
            return type("R", (), {"status_code": 200, "raise_for_status": lambda self: None, "json": lambda self: {"content": []}})()

    service = type("S", (), {"http": Http(), "anthropic_api_key": "k", "anthropic_model": "m", "BUSY_STATUS": (), "_quick_thinking": lambda self, m: {}})()
    st.asker(service)(system=st.SYSTEM % {"language": "x", "shelf": "THE SHELF"}, tools=[], messages=[{"role": "user", "content": "q"}], quiet=True)
    rules, moving = service.http.sent["system"]
    assert rules["cache_control"] and "THE SHELF" == moving["text"].rsplit("\n", 1)[1] and "HOW YOU TALK" in rules["text"]
    assert service.http.sent["tool_choice"] == {"type": "none"}


def test_a_pin_code_said_in_the_address_is_not_asked_again():
    assert st.place_of({"address": "గాంధీ నగర్ 3వ వీధి, ఉయ్యూరు, పిన్ 521165"}) == {"address": "గాంధీ నగర్ 3వ వీధి, ఉయ్యూరు", "pin": "521165"}
    assert st.place_of({"address": "గాంధీ నగర్, ఇంటి నంబర్ 12"})["pin"] == ""
    assert st.place_of({"address": "ఉయ్యూరు 521165", "pin": "521 165"}) == {"address": "ఉయ్యూరు", "pin": "521165"}
