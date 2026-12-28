"""What happened in the video he recorded (owner 2026-12-25: a chicken stall was called "some work, farm...")."""
from datetime import datetime

import pytest

from app.services import camera_clip_look, camera_plan_look
from app.services import camera_eyes as ce
from app.services.camera_eyes import CameraEyes, EyesError
from app.services.pos_store import PosStore

OWNER = "owner-clip"


class Images:
    def __init__(self, payload):
        self.payload, self.seen, self.prompt = payload, 0, ""

    def analyze_with_prompt(self, images, prompt, **_):
        self.seen, self.prompt = len(images), prompt
        return self.payload, 1


def shop(tmp_path, monkeypatch, template="meat_fish"):
    db = str(tmp_path / "c.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Stall", "state_code": "37", "template": template})["id"]
    monkeypatch.setattr(ce, "_now", lambda: datetime(2026, 12, 25, 12, 20, tzinfo=ce.IST))
    return CameraEyes(db, store), biz


def look(eyes, biz, payload, n=3, user=OWNER):
    images = Images(payload)
    return eyes.clip_look(biz, user, [(b"j", "image/jpeg")] * n, [i * 5 for i in range(n)], 60, images), images


def test_the_place_the_moments_with_times_and_works_of_this_shop(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    job = camera_plan_look.options(eyes._plan(biz))[0]
    out, images = look(eyes, biz, {
        "place": {"te": "చికెన్, మటన్ షాప్", "en": "Chicken and mutton stall"},
        "story": {"te": "మాంసం కోశారు.", "en": "Meat was cut."},
        "moments": [{"n": 3, "te": "డబ్బు పెట్టె దగ్గర చేతులు కలిశాయి", "en": "Hands met at the money box"},
                    {"n": 1, "te": "కోస్తున్నారు", "en": "Cutting"}, {"n": 9, "te": "x", "en": "x"}, {"n": True, "te": "y"}],
        "kind": "counter", "jobs": [job["key"], "open_the_safe", job["key"]]})
    assert out["read"] and [m["at"] for m in out["moments"]] == [0, 10]
    assert [j["key"] for j in out["jobs"]] == [job["key"]] and set(out["jobs"][0]) == {"key", "te", "en", "runs", "rings"}
    assert images.seen == 3 and "1=0, 2=5, 3=10" in images.prompt and job["en"] in images.prompt
    assert "never decide what the place is" in images.prompt and "Never guess an amount" in images.prompt


def test_nothing_said_is_never_a_general_word(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    for payload in ({}, None, [], {"story": "text", "moments": "x", "jobs": {}}):
        out, _ = look(eyes, biz, payload)
        assert out["read"] is False and out["moments"] == [] and out["kind"] == "" and out["jobs"] == []


def test_a_phone_number_on_a_board_is_never_shown():
    out = camera_clip_look.clean({"story": {"te": "బోర్డు 93461 00000", "en": "Meat was cut"}}, [0], [])
    assert out["story"] == {"te": "", "en": "Meat was cut"}


def test_only_the_owner_side_a_daily_cap_and_no_private_businesses(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    with pytest.raises(Exception):
        look(eyes, biz, {}, user="somebody-else")
    for bad in (0, camera_clip_look.PICTURES + 1):
        with pytest.raises(EyesError) as e:
            look(eyes, biz, {}, n=bad)
        assert e.value.status == 422
    monkeypatch.setattr(ce, "CLIPS_A_SHOP_DAY", 1)
    look(eyes, biz, {})
    with pytest.raises(EyesError) as e:
        look(eyes, biz, {})
    assert e.value.code == "daily_cap"
    plan = eyes._plan(biz)
    monkeypatch.setattr(eyes, "_plan", lambda _b: {**plan, "private_rooms": True})
    with pytest.raises(EyesError) as e:
        look(eyes, biz, {})
    assert e.value.code == "no_guess"
