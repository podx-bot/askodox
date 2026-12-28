"""The view talk, the notes of a sale and the one hand sign (owner 2026-12-25, docs/designs/camera-teamwork)."""
from datetime import datetime

import pytest

from app.services import camera_plan_look, camera_view, counter_cash, hand_sign
from app.services import camera_eyes as ce
from app.services.camera_eyes import CameraEyes, EyesError
from app.services.pos_store import PosStore

OWNER = "owner-view"
SEES = [{"te": "కాటా", "en": "Scale"}, {"te": "గల్లా", "en": "Cash box"}]


class Images:
    def __init__(self, payload):
        self.payload, self.prompt = payload, ""

    def analyze_with_prompt(self, images, prompt, **_):
        self.prompt = prompt
        return self.payload, 1


def shop(tmp_path, monkeypatch, template="meat_fish"):
    db = str(tmp_path / "v.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Stall", "state_code": "37", "template": template})["id"]
    monkeypatch.setattr(ce, "_now", lambda: datetime(2026, 12, 25, 18, 0, tzinfo=ce.IST))
    return CameraEyes(db, store), biz


def test_first_what_it_sees_then_whether_the_wanted_work_fits(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    images = Images({"sees": SEES, "can": SEES[:1], "cannot": [{"te": "ఏ నోటు", "en": "Which note"}], "where": [0, 0, 1, 1]})
    out = eyes.view_look(biz, OWNER, b"jpeg", "image/jpeg", "", images)
    assert out["read"] and out["sees"] == SEES and out["fits"] is None and "wants this camera" not in images.prompt
    scale = next(o for o in camera_plan_look.options(eyes._plan(biz)) if o["way"] == "scale")
    images = Images({"sees": SEES, "where": [0.1, 0.4, 0.2, 0.5], "clear": True})
    out = eyes.view_look(biz, OWNER, b"jpeg", "image/jpeg", scale["key"], images)
    assert out["fits"] is False and out["found"] and out["moves"] == ["closer", "left"] and out["stand"] == "near"
    assert "wants this camera" in images.prompt
    images.payload = {"sees": SEES, "where": [0.35, 0.4, 0.65, 0.6], "clear": True}
    assert eyes.view_look(biz, OWNER, b"jpeg", "image/jpeg", scale["key"], images)["fits"] is True
    images.payload = {"sees": SEES, "where": [0.35, 0.4, 0.65, 0.6]}
    assert eyes.view_look(biz, OWNER, b"jpeg", "image/jpeg", scale["key"], images)["fits"] is False  # not said clear


def test_junk_a_strange_work_a_stranger_and_the_daily_cap(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    for junk in (None, [], {}, {"sees": "x", "where": "y"}):
        out = eyes.view_look(biz, OWNER, b"j", "image/jpeg", "", Images(junk))
        assert out["read"] is False and out["fits"] is None and out["sees"] == []
    with pytest.raises(EyesError) as e:
        eyes.view_look(biz, OWNER, b"j", "image/jpeg", "find_the_thief", Images({}))
    assert e.value.status == 422
    with pytest.raises(Exception):
        eyes.view_look(biz, "stranger", b"j", "image/jpeg", "", Images({}))
    monkeypatch.setattr(ce, "VIEWS_A_SHOP_DAY", 4)
    with pytest.raises(EyesError) as e:
        eyes.view_look(biz, OWNER, b"j", "image/jpeg", "", Images({}))
    assert e.value.code == "daily_cap"


def test_the_way_to_move_comes_from_the_box():
    assert camera_view.moves([0.3, 0.3, 0.8, 0.7], 0.4) == []
    assert camera_view.moves([0.0, 0.2, 1.0, 0.9], 0.4) == []          # fills the picture: near enough
    assert camera_view.moves([0.8, 0.3, 1.0, 0.7], 0.4) == ["closer", "right"]
    assert camera_view.moves([0.0, 0.0, 0.7, 1.0], 0.0) == []           # a floor may run out of the picture
    assert camera_view.moves([0.4, 0.0, 0.6, 0.1], 0.0) == ["up"]


def test_a_note_counts_only_when_digits_and_colour_fit():
    out = counter_cash.clean({"notes": [
        {"colour": "grey", "value": 500, "number_seen": True}, {"colour": "pink", "value": 20, "number_seen": True},
        {"colour": "orange", "value": 20, "number_seen": True},    # a 200 with a missed zero
        {"colour": "grey", "value": 50, "number_seen": True},      # a 500 with a missed zero
        {"colour": "purple", "value": 100, "number_seen": False}, {"colour": "pink", "value": 2000, "number_seen": True},
        {"colour": "grey", "value": None}, "x"], "money": True})
    assert out["notes"] == {500: 1, 20: 1} and out["doubt"] == 5 and out["rupees"] == 520
    assert counter_cash.clean({"notes": [], "money": False})["read"] and not counter_cash.clean(None)["read"]
    # two values one zero apart never share a colour
    for small, big in ((10, 100), (20, 200), (50, 500)):
        assert not set(counter_cash.COLOURS[small]) & set(counter_cash.COLOURS[big])


def test_the_change_trick_is_420_short():
    moves = [{"way": "in", "paise": 50000}, {"way": "out", "paise": 42000}]
    assert counter_cash.balance(8000, moves)["short_paise"] == 0
    moves += [{"way": "out", "paise": 50000}, {"way": "in", "paise": 8000}]
    assert counter_cash.balance(8000, moves) == {"in_paise": 58000, "out_paise": 92000, "short_paise": 42000}


def test_only_the_one_sign_means_done():
    call = {"hand": True, "thumb": "out", "index": "folded", "middle": "folded", "ring": "folded", "little": "out"}
    assert hand_sign.clean(call)["done"]
    for change in ({"holding": True}, {"hand": False}, {"index": "out"}, {"little": "folded"}, {"thumb": "unsure"},
                   dict.fromkeys(("index", "middle", "ring"), "out")):
        assert not hand_sign.clean({**call, **change})["done"]
    assert not hand_sign.clean(None)["done"]
