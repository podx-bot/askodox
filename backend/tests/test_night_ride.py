"""A ride at night (owner 2026-12-28, docs/designs/four-videos/night_ride.md V2): why it was cancelled (the driver never learns it),
"send this ride home?" at night, "did you get down?" when nothing shows the end was at the drop, the family page tells how it ended."""
import os
import sys
import uuid
from datetime import datetime, timedelta, timezone

import pytest

sys.path.insert(0, os.path.dirname(__file__))
from test_dispatch_http import _user, env  # noqa: E402,F401
from test_rides_safety_2 import _ride  # noqa: E402

from app.api.routes import delivery  # noqa: E402
from app.api.routes import dispatch as routes  # noqa: E402
from app.services import delivery_jobs as dj  # noqa: E402
from app.services import trip_safety as ts  # noqa: E402
from app.services.trip_share_page import render  # noqa: E402


def _set(container, job_id, status, minutes_ago=0):
    js = delivery.jobs(container)
    with js._connect() as conn:
        conn.execute("UPDATE delivery_jobs SET status = ?, updated_at = ? WHERE id = ?",
                     (status, (datetime.now(timezone.utc) - timedelta(minutes=minutes_ago)).isoformat(), job_id))


def _point(container, job_id, who, place, minutes_ago=0):
    t = routes.trips(container)
    with t._connect() as conn:
        conn.execute("INSERT INTO trip_points (trip_key, person, lat, lng, at) VALUES (?,?,?,?,?)", (
            f"network:{job_id}", who, place["latitude"], place["longitude"], (datetime.now(timezone.utc) - timedelta(minutes=minutes_ago)).isoformat()))


@pytest.fixture()
def pushed(monkeypatch):
    out = []
    monkeypatch.setattr(routes, "_push", lambda c, user, title, body, key, route="/": out.append((user, title, body, key)))
    monkeypatch.setattr("app.services.ops_alerts.run_soon", lambda c: out.append(("staff", "", "", "")))
    return out


def test_night_is_nine_to_five_in_india():
    at = lambda h, m=0: datetime(2026, 11, 15, h, m, tzinfo=ts.IST).astimezone(timezone.utc)  # noqa: E731
    assert [ts.is_night(at(*x)) for x in ((20, 59), (21, 0), (0, 0), (4, 59), (5, 0), (13, 0))] == [False, True, True, True, False, False]


def test_end_is_proven_only_by_a_fresh_point_at_the_drop():
    now = datetime.now(timezone.utc)
    drop = {"latitude": 16.5, "longitude": 80.6}
    p = lambda lat, minutes=1: {"lat": lat, "lng": 80.6, "at": (now - timedelta(minutes=minutes)).isoformat()}  # noqa: E731
    assert ts.end_is_proven(p(16.505), drop, now) is True
    assert ts.end_is_proven(p(16.51), drop, now) is False, "1.1 km away"
    assert ts.end_is_proven(p(16.5, 9), drop, now) is False, "an old point proves nothing"
    assert ts.end_is_proven(None, drop, now) is False and ts.end_is_proven(p(16.5), {}, now) is False


@pytest.mark.parametrize("door", ["/api/dispatch/trips/network/{}/step", "/api/delivery/jobs/{}/status"])
def test_an_end_far_from_the_drop_is_asked_and_still_in_keeps_help_on(env, pushed, door):
    client, container, _ = env
    job, (cid, customer), (did, driver), pickup, drop = _ride(client, container)
    link = client.post(f"/api/dispatch/trips/network/{job}/share", headers=customer).json()["link"].rsplit("/", 1)[1]
    _set(container, job, dj.IN_TRANSIT)
    _point(container, job, did, pickup)
    pushed.clear()
    body = {"to": "DELIVERED"} if "dispatch" in door else {"status": "DELIVERED"}
    done = client.post(door.format(job), headers=driver, json=body)
    assert done.status_code == 200, done.text
    assert "ended_ask" not in done.text, "the driver is told nothing of the question"
    assert [(u, t.split(" · ")[1]) for u, t, *_ in pushed] == [(cid, "Did you get down?")]
    card = client.get(f"/api/dispatch/trips/{job}", headers=customer).json()
    assert card["ended_ask"] == "open" and card["sos"] is True and card["status"] == "DELIVERED"
    me = client.get("/api/dispatch/me", headers=customer).json()
    assert me["trip"]["job_id"] == job and me["again_s"] == 15, "it stands on Home, and the phone asks often"
    page = client.get(f"/r/{link}").text
    assert "డ్రైవర్ చెప్పారు" in page and "maps" in page and "See where it was at" in page
    assert client.post(f"/api/dispatch/trips/network/{job}/ended", headers=driver, json={"answer": "out"}).status_code == 404
    pushed.clear()
    card = client.post(f"/api/dispatch/trips/network/{job}/ended", headers=customer, json={"answer": "in"}).json()
    assert card["ended_ask"] == "in" and card["status"] == "DELIVERED", "the ride is not given back to the driver"
    assert ("staff", "", "", "") in pushed and did not in [p[0] for p in pushed]
    assert any(f.key == f"ride_in:{job}" and f.level == "red" for f in ts.check_trips(container.settings.database_path)[0])
    assert client.post(f"/api/dispatch/trips/network/{job}/sos", headers=customer).status_code == 200
    assert client.post(f"/api/dispatch/trips/network/{job}/sos", headers=driver).status_code == 409
    assert "ఇంకా బండిలోనే" in client.get(f"/r/{link}").text
    # a star from an older app confirms the ride; the way to help stays open
    assert client.post(f"/api/dispatch/trips/{job}/rate", headers=customer, json={"stars": 1, "reason": "unsafe"}).status_code == 200
    assert client.get(f"/api/dispatch/trips/{job}", headers=customer).json()["ended_ask"] == "in"
    card = client.post(f"/api/dispatch/trips/network/{job}/ended", headers=customer, json={"answer": "out"}).json()
    assert "ended_ask" not in card and card["sos"] is False
    page = client.get(f"/r/{link}").text
    assert "దిగానని" in page and "maps" not in page
    assert client.post(f"/api/dispatch/trips/network/{job}/ended", headers=customer, json={"answer": "in"}).status_code == 409


def test_a_star_says_nothing_about_getting_down_and_nothing_hides_the_question(env, pushed):
    """Fresh review 2026-12-29: a star made the family page say "they told us they got down"."""
    client, container, _ = env
    job, (cid, customer), (did, driver), pickup, drop = _ride(client, container)
    link = client.post(f"/api/dispatch/trips/network/{job}/share", headers=customer).json()["link"].rsplit("/", 1)[1]
    _set(container, job, dj.IN_TRANSIT)
    _point(container, job, did, pickup)
    client.post(f"/api/dispatch/trips/network/{job}/step", headers=driver, json={"to": "DELIVERED"})
    client.post(f"/api/dispatch/trips/{job}/rate", headers=customer, json={"stars": 1, "reason": "unsafe"})
    page = client.get(f"/r/{link}").text
    assert "దిగానని" not in page and "డ్రైవర్ చెప్పారు" in page and "maps" in page
    card = client.get(f"/api/dispatch/trips/{job}", headers=customer).json()
    assert card["ended_ask"] == "open" and card["sos"] is True
    client.post("/api/dispatch/request", headers=customer, json={"kind": "parcel", "pickup": pickup, "drop": drop})
    assert client.get("/api/dispatch/me", headers=customer).json()["trip"]["job_id"] == job, "a newer request does not hide it"
    client.post(f"/api/dispatch/trips/network/{job}/ended", headers=customer, json={"answer": "in"})
    client.delete("/api/dispatch/consent", headers=driver)
    assert routes.trips(container).latest(f"network:{job}") is not None, "the driver cannot wipe the last place"
    with routes.safety(container)._connect() as conn:  # hours later they are still in it
        conn.execute("UPDATE trip_ends SET asked_at = ? WHERE job_id = ?", ((datetime.now(timezone.utc) - timedelta(hours=5)).isoformat(), job))
    _set(container, job, dj.CONFIRMED, minutes_ago=300)
    assert client.get(f"/r/{link}").status_code == 200
    assert any(f.key == f"ride_in:{job}" for f in ts.check_trips(container.settings.database_path)[0])
    from app.api.routes.account_privacy import erase_account

    erase_account(container.settings.database_path, cid)
    with routes.safety(container)._connect() as conn:
        for table in ("trip_ends", "trip_share_no", "trip_cancel_whys"):
            assert conn.execute(f"SELECT COUNT(*) FROM {table} WHERE customer = ?", (cid,)).fetchone()[0] == 0


def test_an_end_at_the_drop_asks_nothing(env, pushed):
    client, container, _ = env
    job, (cid, customer), (did, driver), pickup, drop = _ride(client, container)
    _set(container, job, dj.IN_TRANSIT)
    _point(container, job, did, drop)
    pushed.clear()
    assert client.post(f"/api/dispatch/trips/network/{job}/step", headers=driver, json={"to": "DELIVERED"}).status_code == 200
    assert "ended_ask" not in client.get(f"/api/dispatch/trips/{job}", headers=customer).json()
    assert [t for u, t, *_ in pushed] == ["అయింది · Done -- please rate"]


def test_the_question_is_over_after_two_hours(tmp_path):
    s = ts.TripSafety(str(tmp_path / "e.db"))
    assert s.ask_end("j", "c") is True and s.ask_end("j", "c") is False and s.end_state("j") == "open"
    with s._connect() as conn:
        conn.execute("UPDATE trip_ends SET asked_at = ?", ((datetime.now(timezone.utc) - timedelta(hours=2, minutes=1)).isoformat(),))
    assert s.end_state("j") == "" and s.still_in() == []


def test_boarding_needs_the_otp_through_the_older_door_too(env):
    client, container, _ = env
    job, _c, (_d, driver), *_ = _ride(client, container)
    _set(container, job, dj.ARRIVED_PICKUP)
    got = client.post(f"/api/delivery/jobs/{job}/status", headers=driver, json={"status": "PICKED_UP"})
    assert got.status_code == 409 and got.json()["detail"]["code"] == "needs_proof"


def test_offered_at_night_once_and_never_when_sent(env, monkeypatch):
    client, container, _ = env
    monkeypatch.setattr(routes, "is_night", lambda: True)
    job, (_c, customer), (_d, driver), *_ = _ride(client, container)
    card = lambda who=customer: client.get(f"/api/dispatch/trips/{job}", headers=who).json()  # noqa: E731
    assert card()["share_offer"] == "night" and "share_offer" not in card(driver)
    monkeypatch.setattr(routes, "is_night", lambda: False)
    assert card()["share_offer"] == "battery", "by day only the phone knows whether to ask"
    # the driver's own SOS is not the passenger's sharing
    client.post(f"/api/dispatch/trips/network/{job}/sos", headers=driver)
    assert card()["share_offer"] == "battery" and card()["sharing"] is False
    assert client.post(f"/api/dispatch/trips/network/{job}/share/no", headers=driver).status_code == 404
    assert "share_offer" not in client.post(f"/api/dispatch/trips/network/{job}/share/no", headers=customer).json()
    job2, (_c2, customer), *_ = _ride(client, container)
    client.post(f"/api/dispatch/trips/network/{job2}/share", headers=customer)
    assert "share_offer" not in client.get(f"/api/dispatch/trips/{job2}", headers=customer).json()


def test_the_driver_never_learns_why_and_his_own_wish_costs_nothing(env, pushed):
    client, container, _ = env
    job, (cid, customer), (did, driver), *_ = _ride(client, container)
    _set(container, job, dj.ARRIVED_PICKUP)
    with delivery.jobs(container)._connect() as conn:
        conn.execute("UPDATE delivery_jobs SET accepted_at = ? WHERE id = ?", ((datetime.now(timezone.utc) - timedelta(minutes=6)).isoformat(), job))
    assert client.get(f"/api/dispatch/trips/{job}", headers=customer).json()["ask_why"] is True
    url = f"/api/dispatch/trips/{job}/cancel"
    late = client.post(url, headers=customer, json={"accept_fee": False, "why": "late"})
    assert late.status_code == 409 and late.json()["detail"]["code"] == "fee"
    pushed.clear()
    assert client.post(url, headers=customer, json={"accept_fee": False, "why": "driver_asked"}).status_code == 200
    assert [p for p in pushed if p[0] == did] and all("driver_asked" not in " ".join(p) and "ఫీజు" not in p[1] for p in pushed)
    seen = client.get("/api/delivery/jobs/assigned", headers=driver).text + client.get("/api/dispatch/me", headers=driver).text
    assert "driver_asked" not in seen
    assert ts.TripSafety(container.settings.database_path).fees_of(customer=cid) == []


def test_said_too_often_by_one_person_the_rule_holds_and_three_people_wake_staff(tmp_path):
    s = ts.TripSafety(str(tmp_path / "w.db"))
    for i in range(2):
        assert s.driver_asked_free("c1") is True
        s.cancelled_why({"id": f"j{i}", "requester": "c1", "partner_user": "d"}, "driver_asked", 25)
    assert s.driver_asked_free("c1") is False and s.driver_asked_free("c2") is True
    assert s.drivers_who_ask() == [], "one person's word, however often, is one person"
    s.cancelled_why({"id": "k", "requester": "c2", "partner_user": "d"}, "driver_asked", 0)
    s.cancelled_why({"id": "l", "requester": "c3", "partner_user": "d"}, "driver_asked", 0)
    assert [(n, job) for _k, n, job in s.drivers_who_ask()] == [(3, "l")] and "d" != s.drivers_who_ask()[0][0]
    s.forget_all("d")
    assert s.drivers_who_ask() == []


def test_leaving_the_agreement_does_not_wipe_a_running_ride(env):
    client, container, _ = env
    job, _c, (did, driver), pickup, _drop = _ride(client, container)
    _point(container, job, did, pickup)
    _point(container, "old" + uuid.uuid4().hex, did, pickup)
    assert client.delete("/api/dispatch/consent", headers=driver).json()["agreed"] is False
    t = routes.trips(container)
    assert t.latest(f"network:{job}") is not None
    with t._connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM trip_points WHERE person = ?", (did,)).fetchone()[0] == 1


def test_the_page_says_the_time_and_never_that_112_was_called():
    old = {"from": "A", "to": "B", "step": 2, "point": {"lat": 16.5, "lng": 80.6, "at": (datetime.now(timezone.utc) - timedelta(minutes=9)).isoformat()}}
    assert "No newer place yet" in render(old) and "No newer" not in render({**old, "point": {**old["point"], "at": datetime.now(timezone.utc).isoformat()}})
    for how in ("", "in", "open", "out", "there", "cancelled"):
        html = render({**old, "how": how, "sos": True})
        assert "112 was called" not in html and "+91" not in html and "₹" not in html
