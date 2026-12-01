"""The shop's own delivery people on the SAME dispatcher loop (owner 2026-12-01): one free person at a time, 20 s,
decline with a reason, then the next; "now" = given at once (first wins); nobody gets it without agreeing to
"location shared during trips"; location only while on that trip."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services.dispatch import Dispatcher
from app.services.pos_delivery_jobs import PosDeliveryJobs
from app.services.pos_store import PosError, PosStore
from app.services.trip_live import TripError, TripLive

OWNER = "app-phone-9400000801"
RAVI = "app-phone-9400000802"
SURESH = "app-phone-9400000803"
T0 = datetime(2026, 12, 1, 6, 30, tzinfo=timezone.utc)


@pytest.fixture()
def env(tmp_path):
    now = [T0]
    db = str(tmp_path / "pos.db")
    store = PosStore(db, clock=lambda: now[0])
    pushes = []
    shop = store.create_business(OWNER, {"name": "Sai Bakery", "state_code": "37"})["id"]
    store.set_member(shop, OWNER, "9400000802", "delivery", label="Ravi")
    store.set_member(shop, OWNER, "9400000803", "delivery", label="Suresh")
    d = Dispatcher(db, clock=lambda: now[0])
    t = TripLive(db, clock=lambda: now[0])
    jobs = PosDeliveryJobs(store, notify=lambda u, ti, b, r, k, *x: pushes.append((u, ti, k)), clock=lambda: now[0],
                           dispatcher=d, trips=t)
    for p in (RAVI, SURESH):
        jobs.set_status(p, "free")
    return jobs, d, t, shop, pushes, now


def test_one_at_a_time_decline_reason_next_then_now_wins_with_consent(env):
    jobs, d, t, shop, pushes, now = env
    job = jobs.create(shop, OWNER, {"from": "Uyyuru", "to": "Param", "ask": "auto"})
    asked = [a["user"] for a in job["asks"]]
    assert len(asked) == 1, "one person first, not everyone"
    first = asked[0]
    second = SURESH if first == RAVI else RAVI
    assert any(p[0] == first and ":ask:" in p[2] for p in pushes)
    jobs.answer(first, job["id"], "no", "too_far")
    assert {a["user"] for a in jobs.job(shop, OWNER, job["id"])["asks"]} == {first, second}
    with pytest.raises(PosError) as no_ok:
        jobs.answer(second, job["id"], "now")
    assert no_ok.value.code == "location_consent"
    t.agree(second)
    given = jobs.answer(second, job["id"], "now")
    assert given["status"] == "given" and given["assignee_user"] == second
    assert d.view("shop", job["id"])["state"] == "won"
    state = jobs.on_trip(second, job["id"])
    assert state == {"on_trip": True, "heading_to": "pickup", "business_id": shop, "status": "given"}
    with pytest.raises(TripError):
        t.record(jobs.trip_key(job["id"]), first, 16.3, 80.8, on_trip=jobs.on_trip(first, job["id"])["on_trip"],
                 heading_to="pickup")


def test_no_answer_moves_on_by_itself_and_nobody_tells_the_owner(env):
    jobs, d, t, shop, pushes, now = env
    job = jobs.create(shop, OWNER, {"from": "Uyyuru", "to": "Param", "ask": "auto"})
    now[0] += timedelta(seconds=21)
    assert len(jobs.job(shop, OWNER, job["id"])["asks"]) == 2
    now[0] += timedelta(seconds=21)
    jobs.tick(job["id"])
    assert any(p[0] == OWNER and ":nobody:" in p[2] for p in pushes)
    assert jobs.job(shop, OWNER, job["id"])["status"] == "asking", "the owner can still give it by hand"
