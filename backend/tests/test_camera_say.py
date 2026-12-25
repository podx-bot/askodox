"""One camera page (owner 2026-12-25, docs/designs/one-camera-page): "this camera must do this" in his own words -> ONE job
of this shop's own list, an honest none with near jobs, never an invented one; nothing is switched on, no picture is sent."""
import json

import pytest

from app.services import camera_plan_look as cpl
from app.services.camera_eyes import SAYS_A_SHOP_DAY, EyesError
from app.services.pos_store import PosError
from tests.test_camera_plan_look import CASHIER, MANAGER, OWNER, _shop


class Writer:
    def __init__(self, **out):
        self.out, self.prompts = out, []

    def __call__(self, prompt):
        self.prompts.append(prompt)
        return "Here: " + json.dumps(self.out)


def test_his_words_become_one_job_of_this_shop(tmp_path, monkeypatch):
    eyes, biz, _ = _shop(tmp_path, monkeypatch)
    jobs = {o["key"]: o for o in cpl.sayable(eyes._plan(biz))}
    key = next(k for k, o in jobs.items() if o["place"] == "counter")
    writer = Writer(task=key, near=[key, "place_door", "made_up", "place_door"], question=False)
    out = eyes.say(biz, MANAGER, "  counter daggara janam   unte cheppu ", writer)
    assert out["read"] and out["task"]["key"] == key and out["task"]["runs"] == "eyes"
    assert [n["key"] for n in out["near"]] == [k for k in ["place_door"] if k in jobs]
    assert "counter daggara janam unte cheppu" in writer.prompts[0]
    assert all(f"- {k}:" in writer.prompts[0] for k in jobs)


def test_nothing_fits_is_said_and_never_a_made_up_job(tmp_path, monkeypatch):
    eyes, biz, _ = _shop(tmp_path, monkeypatch)
    out = eyes.say(biz, OWNER, "tell me the name of each person", Writer(task="face_name", near=[]))
    assert out == {"read": True, "task": None, "near": [], "question": False}
    assert eyes.say(biz, OWNER, "what is this page", Writer(task=None, near=[], question=True))["question"]
    for bad in (lambda p: "", lambda p: "no json", lambda p: 1 / 0, None):
        assert eyes.say(biz, OWNER, "count", bad) == {"read": False, "task": None, "near": [], "question": False}


def test_photo_jobs_are_offered_but_not_built_ones_are_not():
    from app.services import business_kit
    from app.services import camera_eyes as ce

    hand = 0
    for cat in business_kit.DEFAULT_CATEGORIES:
        for sub in cat["subs"]:
            plan = ce.plan_for(sub.get("kind") or "general", sub["flows"], [sub["key"]])
            ready = {t["key"]: t["ready"] for t in plan["tasks"]}
            jobs = cpl.sayable(plan)
            assert jobs and len({j["key"] for j in jobs}) == len(jobs), sub["key"]
            assert all(ready.get(j["key"], "yes") != "no" for j in jobs), sub["key"]
            hand += sum(j["runs"] == "hand" for j in jobs)
    assert hand


def test_who_may_ask_and_how_often(tmp_path, monkeypatch):
    eyes, biz, _ = _shop(tmp_path, monkeypatch)
    writer = Writer(task=None, near=[])
    with pytest.raises((EyesError, PosError)):
        eyes.say(biz, CASHIER, "count people", writer)
    with pytest.raises(EyesError) as caught:
        eyes.say(biz, OWNER, "   ", writer)
    assert caught.value.code == "words" and writer.prompts == []
    eyes.say(biz, OWNER, "x" * 1900, writer)
    assert "x" * cpl.SAY_CHARS in writer.prompts[0] and "x" * (cpl.SAY_CHARS + 1) not in writer.prompts[0]
    for _ in range(SAYS_A_SHOP_DAY - 1):
        eyes.say(biz, OWNER, "count people", writer)
    with pytest.raises(EyesError) as caught:
        eyes.say(biz, OWNER, "count people", writer)
    assert caught.value.code == "daily_cap"
