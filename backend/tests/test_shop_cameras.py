"""Shop CCTV + AI phase 1 (owner 2026-12-01): numbers only, picture never kept, cost guard, bills beside visitors,
kind-level lessons drafted only from consenting shops and approved by staff, never naming / counting other shops."""

from datetime import datetime, timedelta

import pytest

from app.services import shop_cameras as sc
from app.services.pos_store import PosError, PosStore
from app.services.shop_cameras import CameraError, ShopCameras, clean_reading


class FakeImages:
    def __init__(self, payload):
        self.payload, self.prompts = payload, []

    def analyze_with_prompt(self, images, prompt, **_):
        self.prompts.append(prompt)
        return self.payload, 1


@pytest.fixture()
def shop(tmp_path):
    db = str(tmp_path / "t.db")
    store = PosStore(db)
    biz = store.create_business("owner-1", {"name": "Kirana", "state_code": "37"})
    cams = ShopCameras(db, store)
    cams.save(biz["id"], "owner-1", brand="cpplus", every_min=15, learn_ok=True, cameras=[
        {"cam_no": 1, "name": "Door", "role": "door"},
        {"cam_no": 2, "name": "Racks", "role": "rack", "racks": ["Rice", "Oil", "Biscuits", "rice"]},
    ])
    return cams, biz["id"], db


def test_setup_is_owner_only_and_cleans_racks(shop):
    cams, biz, _ = shop
    out = cams.setup(biz, "owner-1")
    assert out["brand"] == "cpplus" and out["learn_ok"] is True
    assert [c["racks"] for c in out["cameras"]] == [[], ["Rice", "Oil", "Biscuits"]]
    with pytest.raises(PosError):
        cams.save(biz, "stranger", brand="x", every_min=15, learn_ok=False, cameras=[])


def test_reading_keeps_numbers_only_and_never_identifies(shop):
    cams, biz, db = shop
    images = FakeImages({"people": 4, "counter_staffed": True,
                         "racks": {"rice": "full", "Oil": "half", "Biscuits": "empty"}, "who": "a man in red"})
    out = cams.read(biz, "owner-1", 2, b"jpeg", "image/jpeg", images)
    assert out["people"] == 4 and out["racks"] == {"Rice": "full", "Oil": "half", "Biscuits": "empty"}
    assert "who" not in out
    assert "Never describe, name or identify" in images.prompts[0]
    import sqlite3
    cols = [r[1] for r in sqlite3.connect(db).execute("PRAGMA table_info(shop_camera_reads)")]
    assert not any("picture" in c or "image" in c for c in cols), "the picture is never stored"


def test_cost_guard_refuses_faster_than_the_shop_setting(shop):
    cams, biz, _ = shop
    images = FakeImages({"people": 1, "racks": {}})
    cams.read(biz, "owner-1", 1, b"j", "image/jpeg", images)
    with pytest.raises(CameraError) as e:
        cams.read(biz, "owner-1", 1, b"j", "image/jpeg", images)
    assert e.value.status == 429
    assert len(images.prompts) == 1, "no second paid call"


def test_bad_answer_becomes_unknown():
    out = clean_reading({"people": "lots", "racks": {"Rice": "maybe"}}, ["Rice", "Oil"])
    assert out == {"people": None, "counter_staffed": None, "racks": {"Rice": "unknown", "Oil": "unknown"},
                   "smoke": None, "floor": None, "queue": None}


def test_today_puts_people_beside_bills_and_counts_empty_racks(shop, monkeypatch):
    cams, biz, _ = shop
    base = datetime(2026, 12, 1, 16, 5, tzinfo=sc.IST)
    clock = iter([base, base + timedelta(minutes=20), base + timedelta(minutes=40), base + timedelta(minutes=60)])
    monkeypatch.setattr(sc, "_now", lambda: next(clock))
    cams.read(biz, "owner-1", 1, b"j", "", FakeImages({"people": 9}))
    cams.read(biz, "owner-1", 2, b"j", "", FakeImages({"people": 0, "racks": {"Biscuits": "empty"}}))
    cams.read(biz, "owner-1", 1, b"j", "", FakeImages({"people": 3}))
    monkeypatch.setattr(sc, "_now", lambda: base)
    out = cams.today(biz, "owner-1", "2026-12-01")
    assert out["busy_hour"] == 16 and out["peak_people"] == 9
    assert out["rack_empty_times"] == {"Biscuits": 1}
    assert out["bills"] == 0 and "not everyone who came in" in out["note"]
    line = cams.brief_line(biz, "owner-1", "2026-12-01")
    assert line["busy_hour"] == 16 and line["rack"] == "Biscuits"


def test_lessons_need_five_consenting_shops_staff_approval_and_never_name_shops(tmp_path, monkeypatch):
    db = str(tmp_path / "l.db")
    store = PosStore(db)
    cams = ShopCameras(db, store)
    base = datetime(2026, 12, 1, 17, 0, tzinfo=sc.IST)
    monkeypatch.setattr(sc, "_now", lambda: base)
    ids = []
    for n in range(6):
        biz = store.create_business(f"o{n}", {"name": f"Shop {n}", "state_code": "37"})
        cams.save(biz["id"], f"o{n}", brand="other", every_min=15, learn_ok=n < 5, cameras=[
            {"cam_no": 1, "name": "Door", "role": "door"}])
        cams.read(biz["id"], f"o{n}", 1, b"j", "", FakeImages({"people": 7}))
        ids.append(biz["id"])
    kinds = {i: "kirana" for i in ids}
    assert cams.draft_lessons(lambda b: kinds[b]) == 1
    assert cams.draft_lessons(lambda b: kinds[b]) == 0, "one draft per pattern"
    new = cams.lessons("NEW")
    assert len(new) == 1 and "17" in new[0]["en"]
    for name in ("Shop 0", "Shop 1", "5 shops", "shops like"):
        assert name not in new[0]["en"] and name not in new[0]["te"]
    assert cams.approved_for(["kirana"]) == [], "nothing reaches chat before staff approve"
    cams.decide(new[0]["id"], "staff-1", True)
    assert cams.approved_for(["kirana"])[0]["kit_key"] == "kirana"
    four = {i: ("kirana2" if n < 4 else "") for n, i in enumerate(ids)}
    assert cams.draft_lessons(lambda b: four[b]) == 0, "fewer than five shops -> no lesson"


def test_routes_mount_and_read_takes_a_base64_picture(tmp_path, monkeypatch):
    import base64

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "r.db"))
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app

    app = create_app()
    paths = {r.path for r in app.routes}
    for path in ("/api/pos/businesses/{business_id}/cameras", "/api/pos/businesses/{business_id}/cameras/{cam_no}/read",
                 "/api/pos/businesses/{business_id}/cameras/today", "/admin/cc/workspace/business-lessons"):
        assert path in paths
    client = TestClient(app)
    r = client.post("/api/pos/businesses/x/cameras/1/read", json={"data": base64.b64encode(b"j").decode()})
    assert r.status_code == 401, "sign-in needed"


def test_motion_reading_is_capped_by_gap_and_by_day(shop, monkeypatch):
    from app.services import shop_cameras as sc
    cams, biz, _ = shop
    images = FakeImages({"people": 2, "racks": {}})
    cams.read(biz, "owner-1", 1, b"j", "image/jpeg", images, "motion")
    with pytest.raises(CameraError) as e:  # a second motion picture right away is refused (2 minute gap)
        cams.read(biz, "owner-1", 1, b"j", "image/jpeg", images, "motion")
    assert e.value.code == "too_soon" and len(images.prompts) == 1
    monkeypatch.setattr(sc, "MOTION_MIN_GAP_MIN", 0)
    monkeypatch.setattr(sc, "MOTION_DAILY_MAX", 1)
    with pytest.raises(CameraError) as e:
        cams.read(biz, "owner-1", 1, b"j", "image/jpeg", images, "motion")
    assert e.value.code == "daily_cap" and len(images.prompts) == 1, "no paid call over the daily cap"


# ---- rack areas (owner 2026-12-20: "చెయ్యి" -- the owner draws each rack once on the camera picture) ----

class ManyImages(FakeImages):
    def __init__(self, payload):
        super().__init__(payload)
        self.images = []

    def analyze_with_prompt(self, images, prompt, **kw):
        self.images.append(list(images))
        return super().analyze_with_prompt(images, prompt, **kw)


def _jpeg(w=400, h=300):
    import io

    from PIL import Image

    buf = io.BytesIO()
    Image.new("RGB", (w, h), (120, 120, 120)).save(buf, format="JPEG")
    return buf.getvalue()


def test_areas_are_cleaned_and_kept_only_for_the_cameras_racks(shop):
    cams, biz, _ = shop
    cams.save(biz, "owner-1", brand="cpplus", every_min=15, learn_ok=True, cameras=[
        {"cam_no": 2, "name": "Racks", "role": "rack", "racks": ["Rice", "Oil"],
         "areas": {"rice": [0.6, 0.5, 0.1, 0.1], "Oil": [0.2, 0.2, 0.21, 0.9], "Ghost": [0, 0, 1, 1]}},
        {"cam_no": 3, "name": "Door", "role": "door", "areas": {"Rice": [0, 0, 1, 1]}},
    ])
    out = {c["cam_no"]: c for c in cams.setup(biz, "owner-1")["cameras"]}
    assert out[2]["areas"] == {"Rice": [0.1, 0.1, 0.6, 0.5]}  # sorted; too thin / unknown names dropped
    assert out[3]["areas"] == {}


def test_reading_sends_one_closeup_per_drawn_rack_and_judges_each_from_it(shop):
    cams, biz, _ = shop
    cams.save(biz, "owner-1", brand="cpplus", every_min=15, learn_ok=True, cameras=[
        {"cam_no": 2, "name": "Racks", "role": "rack", "racks": ["Rice", "Biscuits"],
         "areas": {"Rice": [0.0, 0.5, 0.5, 1.0], "Biscuits": [0.5, 0.0, 1.0, 0.5]}},
    ])
    images = ManyImages({"people": 0, "racks": {"Rice": "full", "Biscuits": "empty"}})
    out = cams.read(biz, "owner-1", 2, _jpeg(), "image/jpeg", images)
    assert out["racks"] == {"Rice": "full", "Biscuits": "empty"}
    sent = images.images[0]
    assert len(sent) == 3 and all(m == "image/jpeg" for _d, m in sent)
    assert 'picture 2 = "Rice", picture 3 = "Biscuits"' in images.prompts[0]
    assert "ONLY from its own close-up" in images.prompts[0]


def test_reading_without_areas_stays_one_picture(shop):
    cams, biz, _ = shop
    images = ManyImages({"people": 1, "racks": {}})
    cams.read(biz, "owner-1", 2, _jpeg(), "image/jpeg", images)
    assert len(images.images[0]) == 1 and "close-up" not in images.prompts[0]


def test_find_racks_returns_boxes_for_the_owners_names_and_is_owner_only(shop):
    cams, biz, _ = shop
    images = ManyImages({"racks": [{"name": "rice", "box": [0.1, 0.5, 0.5, 1.0]},
                                   {"name": "Shampoo", "box": [0.5, 0.0, 1.0, 0.5]},
                                   {"name": "Oil", "box": [0.2, 0.2, 0.2, 0.3]}]})
    out = cams.find_racks(biz, "owner-1", _jpeg(), "image/jpeg", ["Rice", "Oil"], images)
    assert out["racks"] == [{"name": "Rice", "box": [0.1, 0.5, 0.5, 1.0]}]
    assert out["missing"] == ["Oil"] and out["read"] is True
    assert '"Rice", "Oil"' in images.prompts[0] and "Never describe or name any person" in images.prompts[0]
    with pytest.raises(PosError):
        cams.find_racks(biz, "stranger", _jpeg(), "image/jpeg", [], images)


def test_find_racks_names_racks_itself_when_the_owner_gave_none(shop):
    cams, biz, _ = shop
    images = ManyImages({"racks": [{"name": "Rice bags", "box": [0, 0.5, 0.5, 1]},
                                   {"name": "Biscuits", "box": [0.5, 0, 1, 0.5]}]})
    out = cams.find_racks(biz, "owner-1", _jpeg(), "image/jpeg", [], images)
    assert [r["name"] for r in out["racks"]] == ["Rice bags", "Biscuits"] and out["missing"] == []


@pytest.mark.parametrize("kit", ["school", "clinic"])
def test_no_picture_goes_to_the_ai_where_children_or_patients_are(tmp_path, kit):
    from app.services import business_kit
    from app.services import camera_eyes as ce
    from app.services.shop_cameras import CameraError

    db = str(tmp_path / "t.db")
    store = PosStore(db)
    biz = store.create_business("owner-1", {"name": "Closed", "state_code": "37"})["id"]
    cams = ShopCameras(db, store)
    cams.save(biz, "owner-1", brand="cpplus", every_min=15, learn_ok=False,
              cameras=[{"cam_no": 1, "name": "Racks", "role": "rack", "racks": ["Books"]}])
    images = FakeImages({"people": 1, "racks": {}})
    cams.read(biz, "owner-1", 1, b"j", "image/jpeg", images)
    assert len(images.prompts) == 1, "an ordinary shop is read as before"
    shape = {"kind": "general", "flows": business_kit.sub(kit)["flows"], "subs": [kit], "weighed": False}
    with pytest.MonkeyPatch.context() as mp:
        mp.setattr(ce.CameraEyes, "_shape", lambda self, b: shape)
        for look in (lambda: cams.read(biz, "owner-1", 1, b"j", "image/jpeg", images),
                     lambda: cams.find_racks(biz, "owner-1", b"j", "image/jpeg", [], images)):
            with pytest.raises(CameraError) as caught:
                look()
            assert caught.value.code == "no_guess"
        mp.setattr(ce.CameraEyes, "_shape", lambda self, b: 1 / 0)
        with pytest.raises(CameraError):
            cams.read(biz, "owner-1", 1, b"j", "image/jpeg", images)
    assert len(images.prompts) == 1, "nothing reached the AI"
