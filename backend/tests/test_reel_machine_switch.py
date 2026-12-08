"""Reel Machine ON / OFF (owner 2026-12-08: "user ki kavali antey on leda off pettali"): ONE switch per person.
OFF = no reel made, no push, no "make one now"; plans are kept and come back from their NEXT time when switched ON
(a missed time is never made late). Saving a plan is the person's yes and switches it ON."""
from __future__ import annotations

from datetime import timedelta

import pytest

from app.services import reel_machine as rm
from tests.test_reel_machine import NOW, Clock, _db, _shop_plan


def test_default_on_and_off_stops_making_pushing_and_make_now(tmp_path):
    clock = Clock(NOW)
    machine = rm.ReelMachine(_db(tmp_path), clock=clock)
    assert machine.overview("u1")["on"] is True  # nobody switched it: ON (plans exist only when made)
    plan = _shop_plan(machine)
    ready = machine.claim_now("u1", plan["id"])["draft_id"]
    machine.finish(ready, status="ready", token="a" * 32)

    assert machine.set_on("u1", False) == {"on": False}
    assert machine.overview("u1")["on"] is False
    assert machine.overview("u1")["plans"], "plans are kept while OFF"
    assert machine.claim_due() == [], "OFF: nothing is made"
    assert machine.due_pushes() == [], "OFF: nothing is pushed, not even a reel that was already ready"
    with pytest.raises(rm.ReelError) as error:
        machine.claim_now("u1", plan["id"])
    assert error.value.code == "machine_off"


def test_on_again_starts_from_the_next_time_never_late(tmp_path):
    clock = Clock(NOW)
    machine = rm.ReelMachine(_db(tmp_path), clock=clock)
    _shop_plan(machine)
    machine.set_on("u1", False)
    clock.at = NOW + timedelta(days=2, hours=3)  # two daily times went by while OFF
    machine.set_on("u1", True)
    plan = machine.overview("u1")["plans"][0]
    assert plan["next_at"] > (NOW + timedelta(days=2, hours=3)).isoformat()[:16], "no catch-up burst"
    clock.at = NOW + timedelta(days=3)  # the next 09:10 is due
    assert len(machine.claim_due()) == 1


def test_saving_a_plan_switches_it_on_and_forget_clears_the_switch(tmp_path):
    machine = rm.ReelMachine(_db(tmp_path), clock=Clock(NOW))
    machine.set_on("u1", False)
    _shop_plan(machine)  # the yes on a plan card
    assert machine.is_on("u1") is True
    machine.set_on("u1", False)
    machine.forget("u1")
    assert machine.is_on("u1") is True  # no row left = the default


def test_one_persons_switch_never_touches_another(tmp_path):
    machine = rm.ReelMachine(_db(tmp_path), clock=Clock(NOW))
    _shop_plan(machine)
    machine.set_on("someone-else", False)
    assert len(machine.claim_due()) == 1
