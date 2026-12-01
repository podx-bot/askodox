"""AI dispatcher (owner 2026-12-01): ONE loop for both engines -- nearest free, best rated first; 20 s each; after
two misses three at once (first accept wins); a quote opens a 20 s window and the lowest wins unless the customer
picks; nobody left = nobody."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services.dispatch import DispatchError, Dispatcher, pick_quote, rank

T0 = datetime(2026, 12, 1, 9, 0, tzinfo=timezone.utc)


@pytest.fixture()
def d(tmp_path):
    now = [T0]
    disp = Dispatcher(str(tmp_path / "d.db"), clock=lambda: now[0])
    disp.now = now
    return disp


def people(n=6):
    return [{"id": f"p{i}", "label": f"P{i}", "km": 0.4 * i, "rating": 4.0} for i in range(n)]


def test_rank_is_nearest_step_then_rating_and_people_without_a_distance_last():
    got = rank([{"id": "far", "km": 3.2, "rating": 5}, {"id": "near_low", "km": 0.5, "rating": 3.0},
                {"id": "near_high", "km": 0.9, "rating": 4.8}, {"id": "nokm", "km": None, "rating": 5},
                {"id": "new", "km": 0.2}])
    assert [c["id"] for c in got] == ["near_high", "new", "near_low", "far", "nokm"]


def test_one_at_a_time_then_three_at_once_and_first_accept_wins(d):
    got = d.start("network", "j1", people())
    assert [e["id"] for e in got["new"]] == ["p0"]
    d.now[0] += timedelta(seconds=21)  # no answer = a miss
    assert [e["id"] for e in d.tick("network", "j1")["new"]] == ["p1"]
    nxt = d.answer("network", "j1", "p1", "decline", reason="too_far")  # second miss -> a wave of three
    assert [e["id"] for e in nxt["new"]] == ["p2", "p3", "p4"]
    won = d.answer("network", "j1", "p3", "accept", amount=120)
    assert won["won"] == {"id": "p3", "amount": 120, "by": "first"}
    with pytest.raises(DispatchError) as late:
        d.answer("network", "j1", "p2", "accept")
    assert late.value.code == "taken"
    assert d.view("network", "j1")["declines"] == [{"reason": "too_far"}]


def test_a_late_answer_is_a_miss_never_a_win_and_a_decline_needs_a_reason(d):
    d.start("shop", "j2", people(2))
    with pytest.raises(DispatchError):
        d.answer("shop", "j2", "p0", "decline")
    d.now[0] += timedelta(seconds=25)
    with pytest.raises(DispatchError) as late:
        d.answer("shop", "j2", "p0", "accept")
    assert late.value.code == "not_asked"


def test_quotes_lowest_wins_when_the_window_ends_unless_the_customer_picks(d):
    d.start("network", "j3", people(3))
    d.answer("network", "j3", "p0", "quote", amount=150)
    view = d.view("network", "j3")
    assert view["state"] == "quoting" and view["quotes"][0]["default"] is True
    got = d.tick("network", "j3")  # the loop goes on during the window: more quotes for the customer
    assert [e["id"] for e in got["new"]] == ["p1"]
    d.answer("network", "j3", "p1", "quote", amount=110)
    assert [q["id"] for q in d.view("network", "j3")["quotes"] if q["default"]] == ["p1"]
    d.now[0] += timedelta(seconds=21)
    assert d.tick("network", "j3")["won"] == {"id": "p1", "amount": 110, "by": "lowest"}


def test_customer_may_pick_a_higher_rated_quote(d):
    d.start("network", "j4", people(3))
    d.answer("network", "j4", "p0", "quote", amount=200)
    d.tick("network", "j4")
    d.answer("network", "j4", "p1", "quote", amount=120)
    got = d.choose("network", "j4", "p0")
    assert got["won"] == {"id": "p0", "amount": 200, "by": "customer"}


def test_nobody_left_is_said_and_ratings_feed_the_order(d):
    d.start("network", "j5", people(1))
    d.now[0] += timedelta(seconds=21)
    assert d.tick("network", "j5")["nobody"] is True
    assert d.rate("network", "j5", "p0", 5, "cust")["rating"] == 5.0
    assert pick_quote([{"id": "a", "amount": 100, "rating": 3}, {"id": "b", "amount": 100, "rating": 4.9}])["id"] == "b"


def test_offers_for_shows_the_seconds_left_only_to_the_people_asked(d):
    d.start("shop", "j6", people(3), {"business_id": "b1"})
    offers = d.offers_for("shop", ["p0", "p1"])
    assert [(o["person"], o["seconds_left"] > 15) for o in offers] == [("p0", True)]
    assert offers[0]["meta"] == {"business_id": "b1"}
