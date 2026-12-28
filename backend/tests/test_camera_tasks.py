"""Camera tasks (owner 2026-12-22, docs/designs/kit-camera-tasks): all 213 kits have a row, what the camera phone is told
today does not change, and a data row can never skip the owner's yes, open a private place or promise unbuilt work."""

import hashlib
import json

import pytest

from app.services import business_kit
from app.services import camera_eyes as ce
from app.services import camera_tasks as ct

SUBS = {s["key"]: s for c in business_kit.DEFAULT_CATEGORIES for s in c["subs"]}


@pytest.fixture(autouse=True)
def code_defaults():
    yield
    for name in ("camera_task_library", "camera_kits"):
        ct.set_source(name, None)


def plan(key, *more):
    s = SUBS[key]
    return ce.plan_for(s["kind"], {f for k in (key, *more) for f in SUBS[k]["flows"]}, (key, *more))


def test_every_kit_has_a_row_and_every_row_is_known():
    data = ct.defaults()
    assert len(data["kits"]) == 213 and {k["key"] for k in data["kits"]} == set(SUBS)
    assert sum(k["first"] for k in data["kits"]) == 27
    keys = {t["key"] for t in data["tasks"]}
    assert set(ct.library()) == keys, "every default task has a real way and a place the camera phone knows"
    for k in data["kits"]:
        assert set(k["tasks"]) <= keys and k["plan"] in ct.PLAN_KEYS and k["see_te"] and k["do_te"], k["key"]
        assert k["tasks"] or k["do_te"].startswith("కెమెరా అవసరం"), k["key"]


def test_places_and_flags_of_all_213_kits_are_as_before():
    """The camera phone's places, their order and the privacy flags (taken from main 3c2b388 before this change)."""
    seen = {}
    for key in SUBS:
        out = plan(key)
        seen[key] = [[p["key"] for p in out["places"]], [p["default_on"] for p in out["places"]], out["private_rooms"],
                     out["no_guess"], out["scale_max_kg"]]
    assert hashlib.sha256(json.dumps(seen, sort_keys=True).encode()).hexdigest() == "617ad2096877375ef9250aa10903c7bd379a54841bebf8905c58b3e4c55ef12b"


def test_money_stock_and_attendance_work_always_asks():
    lib = ct.library()
    for t in lib.values():
        if t["way"] in ("scale", "counter", "load", "label", "paper", "condition"):
            assert t["writes"] == "ask", t["key"]
    assert lib["register_count"]["writes"] == "report", "a head count only; the register is never marked by a camera"
    assert lib["unload_goods"]["writes"] == "ask"


def test_staff_rows_add_work_but_never_weaken_it():
    rows = {"camera_task_library": [
        {"data": {"key": "counter_goods", "writes": "report", "label_te": "కౌంటర్"}},
        {"data": {"key": "unload_goods", "writes": "report"}},
        {"data": {"key": "condition_in", "ready": "yes"}},
        {"data": {"key": "fridge_door", "label_en": "Fridge door", "way": "spot", "place": "bay"}},
        {"data": {"key": "mind_reading", "label_en": "x", "way": "telepathy", "place": "bay"}},
        {"data": {"key": "nowhere", "label_en": "x", "way": "line", "place": "moon"}},
        {"data": {"key": "queue_wait"}, "status": "DISABLED"}],
        "camera_kits": [{"data": {"key": "kirana", "tasks": ["fridge_door", "counter_goods", "nope"], "plan": "silver"}}]}
    for name in rows:
        ct.set_source(name, lambda n=name: rows[n], key="t")
    lib = ct.library()
    assert lib["counter_goods"]["writes"] == "ask" and lib["counter_goods"]["te"] == "కౌంటర్"
    assert lib["unload_goods"]["writes"] == "ask" and lib["condition_in"]["ready"] == "no"
    assert "mind_reading" not in lib and "nowhere" not in lib and "queue_wait" not in lib
    got = plan("kirana")["tasks"]
    assert [t["key"] for t in got] == ["fridge_door", "counter_goods"] and got[0]["plan"] == "silver"


def test_children_patients_and_private_rooms():
    school = {t["key"]: t for t in plan("school")["tasks"]}
    assert {t["picture"] for t in school.values()} == {"no"}
    medical = {t["key"]: t for t in plan("medical_shop")["tasks"]}
    assert "counter_goods" not in medical and medical["counter_wait"]["picture"] == "no"
    assert medical["expiry_label"]["picture"] == "yes", "a pack shown on purpose is not a camera on people"
    assert {t["picture"] for t in plan("salon")["tasks"]} == {"picked"}
    assert "counter_goods" not in {t["key"] for t in plan("clothes")["tasks"]}
    assert [t["key"] for t in plan("spa_massage")["tasks"]] == ["hall_queue"]
    # one private kit closes the whole shop
    assert {t["picture"] for t in plan("kirana", "medical_shop")["tasks"] if t["runs"] != "hand"} == {"no"}


def test_mixed_shop_gets_the_union_main_first_and_the_lowest_plan():
    got = plan("grocery_wholesale", "kirana")["tasks"]
    assert [t["key"] for t in got][:2] == ["unload_goods", "count_sacks"]
    assert {t["key"]: t["plan"] for t in got}["unload_goods"] == "gold"
    assert len({t["key"] for t in got}) == len(got)


def test_words_blame_nobody():
    text = json.dumps(ct.defaults()["tasks"], ensure_ascii=False).lower()
    for word in ("thief", "theft", "steal", "దొంగ", "ఆపు"):
        assert word not in text


def test_seed_adds_missing_rows_once_and_keeps_staff_edits():
    class Repo:
        rows = {"camera_kits": [{"data": {"key": "kirana", "tasks": []}, "archived": True}]}

        def list(self, name, include_archived=False):
            return self.rows.setdefault(name, [])

    class Resources:
        repo = Repo()

        def create(self, name, data, actor, status):
            self.repo.rows.setdefault(name, []).append({"data": data, "status": status})

    r = Resources()
    n = len(ct.defaults()["tasks"]) + 212
    assert ct.seed_missing(r) == n and ct.seed_missing(r) == 0
    assert all("ready" not in row["data"] for row in r.repo.rows["camera_task_library"])
