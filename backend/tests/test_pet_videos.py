"""Own pet videos (docs/designs/own-pet-videos)."""
from __future__ import annotations

import base64
import io
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.api.routes import pet_videos as routes
from app.services import pet_videos as pv
from app.services.ai_credits import AiCredits


def _photo(color=(200, 180, 150), size=(400, 300)) -> bytes:
    from PIL import Image

    out = io.BytesIO()
    Image.new("RGB", size, color).save(out, format="JPEG")
    return out.getvalue()


def _seen(**more):
    return {"best": 0, "group": "dog", "animal": "Labrador dog", "look": "pale yellow fur", "person": False, "box": [0, 0, 1000, 1000], **more}


def test_lost_pet_never_gets_hospital_or_vaccine_and_every_group_has_food():
    for group in pv.GROUPS:
        here = [a["id"] for a in pv.actions_for(group, False)]
        gone = [a["id"] for a in pv.actions_for(group, True)]
        assert {"hospital", "vaccine", "party"} <= set(here)
        assert not {"hospital", "vaccine"} & set(gone)
        assert len(gone) >= 3


def test_best_photo_is_picked_and_a_person_is_cut_out():
    calls = []

    def look(prompt, parts):
        calls.append(len(parts))
        return _seen(best=1, person=True, box=[0, 0, 500, 1000]) if len(calls) == 1 else _seen()

    pet = pv.pick_photo([_photo(), _photo()], look)
    from PIL import Image

    assert Image.open(io.BytesIO(pet["photo"])).size == (200, 300) and calls == [2, 1]
    with pytest.raises(pv.PetError) as still:
        pv.pick_photo([_photo()], lambda p, parts: _seen(person=True))
    assert still.value.code == "HAS_PERSON"
    with pytest.raises(pv.PetError) as none:
        pv.pick_photo([_photo()], lambda p, parts: {"best": -1})
    assert none.value.code == "NO_PET"


def test_who_may_make(monkeypatch):
    monkeypatch.setenv("GEMINI_API_KEY", "k")
    monkeypatch.delenv("ASKODOX_PET_VIDEOS", raising=False)
    assert pv.may_make(staff=True, charging=False) and not pv.may_make(staff=False, charging=True)
    monkeypatch.setenv("ASKODOX_PET_VIDEOS", "on")
    assert pv.may_make(staff=False, charging=True) and not pv.may_make(staff=False, charging=False)
    monkeypatch.setenv("ASKODOX_PET_VIDEOS", "off")
    assert not pv.may_make(staff=True, charging=True)
    monkeypatch.setenv("ASKODOX_PET_VIDEOS", "on")
    monkeypatch.delenv("GEMINI_API_KEY")
    assert not pv.may_make(staff=True, charging=True)


def test_engine_answer_and_errors(monkeypatch):
    monkeypatch.setenv("GEMINI_API_KEY", "k")

    def client(status, data):
        return SimpleNamespace(post=lambda *a, **k: SimpleNamespace(status_code=status, json=lambda: data))

    ok = {"steps": [{"type": "model_output", "content": [{"type": "video", "data": base64.b64encode(b"mp4").decode()}]}]}
    assert pv.gemini_video(b"x", "p", client=client(200, ok)) == b"mp4"
    for status, data, code in ((429, {}, "ENGINE_NO_MONEY"), (500, {}, "ENGINE_DOWN"), (200, {"steps": []}, "ENGINE_REFUSED")):
        with pytest.raises(pv.PetError) as error:
            pv.gemini_video(b"x", "p", client=client(status, data))
        assert error.value.code == code


@pytest.fixture
def world(tmp_path, monkeypatch):
    db = str(tmp_path / "t.db")
    credits = AiCredits(db)
    reader = SimpleNamespace(anthropic_api_key="k", _analyze_claude_many=lambda prompt, parts: _seen())
    app = FastAPI()
    app.state.container = SimpleNamespace(settings=SimpleNamespace(database_path=db), ai_credits=credits, universal_image_service=reader)
    app.include_router(routes.router)
    jobs = []
    monkeypatch.setenv("GEMINI_API_KEY", "k")
    monkeypatch.setenv("ASKODOX_PET_VIDEOS", "on")
    monkeypatch.setattr(routes, "_authenticated_app_user", lambda request: request.headers.get("x-user", "u1"))
    monkeypatch.setattr(routes.rate_limit, "check_key", lambda *a, **k: None)
    monkeypatch.setattr(pv, "make_soon", jobs.append)
    monkeypatch.setattr(pv, "gemini_video", lambda photo, prompt: b"raw")
    monkeypatch.setattr(pv, "for_phone", lambda clip: b"phone-mp4")
    credits.update_settings({"charging": True}, actor="t")
    credits.topup("u1", paise=10_000, purchase_id="p1", mode="live")
    return SimpleNamespace(client=TestClient(app), credits=credits, jobs=jobs, app=app)


def test_make_once_play_again_and_delete(world):
    c = world.client
    body = {"photos": [base64.b64encode(_photo()).decode()]}
    new = c.post("/api/buddy/pet", json=body).json()
    assert new["pet"]["group"] == "dog" and new["pet"]["memory"] is None and new["credits"] == 450
    assert "vaccine" not in [a["id"] for a in new["actions"]]
    assert "vaccine" in [a["id"] for a in c.put("/api/buddy/pet/memory", json={"memory": False}).json()["actions"]]
    before = world.credits.balance("u1")["live"]
    assert c.post("/api/buddy/pet/videos", json={"action": "walk"}).status_code == 200
    assert world.credits.balance("u1")["live"] == before - 4500  # never under the floor, even with rate 0
    assert c.post("/api/buddy/pet/videos", json={"action": "milk"}).status_code == 409  # one at a time
    assert c.delete("/api/buddy/pet").status_code == 409  # its credits are taken
    world.jobs.pop()()
    walk = [a for a in c.get("/api/buddy/pet").json()["actions"] if a["id"] == "walk"][0]
    assert walk["state"] == "ready"
    assert base64.b64decode(c.get(f"/api/buddy/pet/videos/{walk['video']}").json()["video_b64"]) == b"phone-mp4"
    assert c.get(f"/api/buddy/pet/videos/{walk['video']}", headers={"x-user": "u2"}).status_code == 404
    assert c.put("/api/buddy/pet/memory", json={"memory": True}).json()["pet"]["memory"] is True
    assert c.post("/api/buddy/pet/videos", json={"action": "vaccine"}).status_code == 400
    assert c.delete("/api/buddy/pet").json()["pet"] is None
    assert c.get(f"/api/buddy/pet/videos/{walk['video']}").status_code == 404


def test_failed_and_stale_give_the_credits_back(world, monkeypatch):
    c = world.client
    c.post("/api/buddy/pet", json={"photos": [base64.b64encode(_photo()).decode()]})
    before = world.credits.balance("u1")["live"]

    def refuse(photo, prompt):
        raise pv.PetError(503, "ENGINE_NO_MONEY")

    monkeypatch.setattr(pv, "gemini_video", refuse)
    c.post("/api/buddy/pet/videos", json={"action": "walk"})
    world.jobs.pop()()
    assert world.credits.balance("u1")["live"] == before
    c.post("/api/buddy/pet/videos", json={"action": "walk"})
    world.app.state.container.pet_videos.clock = lambda: datetime.now(timezone.utc) + timedelta(minutes=11)
    assert [a for a in c.get("/api/buddy/pet").json()["actions"] if a["id"] == "walk"][0]["state"] == "failed"
    assert world.credits.balance("u1")["live"] == before


def test_no_credits_and_not_open(world, monkeypatch):
    c = world.client
    photos = {"photos": [base64.b64encode(_photo()).decode()]}
    c.post("/api/buddy/pet", json=photos, headers={"x-user": "poor"})
    r = c.post("/api/buddy/pet/videos", json={"action": "walk"}, headers={"x-user": "poor"})
    assert r.status_code == 402 and r.json()["detail"]["code"] == "AI_CREDITS_LOW" and not world.jobs
    monkeypatch.setenv("ASKODOX_PET_VIDEOS", "off")
    assert c.get("/api/buddy/pet").json()["can_make"] is False
    assert c.post("/api/buddy/pet", json=photos).status_code == 403


def test_day_limit_survives_delete(world):
    store = pv.PetVideos(world.app.state.container.settings.database_path)
    pet = {"photo": b"x", "group": "dog", "animal": "dog", "look": ""}
    for _ in range(pv.PER_PERSON_DAY):
        store.save_pet("u9", pet)
        store.finish(store.start("u9", "walk"), clip=b"v")
    store.save_pet("u9", pet)
    with pytest.raises(pv.PetError) as error:
        store.start("u9", "walk")
    assert error.value.code == "DAY_DONE"


def test_failed_makes_count_but_an_empty_engine_wallet_does_not(world):
    store = pv.PetVideos(world.app.state.container.settings.database_path)
    store.save_pet("u8", {"photo": b"x", "group": "dog", "animal": "dog", "look": ""})
    for _ in range(pv.PER_PERSON_DAY + 2):
        store.finish(store.start("u8", "walk"), code="ENGINE_NO_MONEY")
    for _ in range(pv.PER_PERSON_DAY):
        store.finish(store.start("u8", "walk"), code="ENGINE_DOWN")
    with pytest.raises(pv.PetError):
        store.start("u8", "walk")


def test_never_sold_under_the_floor(world):
    world.credits.update_settings({"plan": {"daily_free_paise": 1000}, "free_per_day": {"pet_video": 3}}, actor="t")
    with pytest.raises(Exception) as error:
        world.credits.reserve("nobody", "pet_video", "r1")
    assert error.value.code == "insufficient"


def test_the_photo_never_breaks_the_data_export():
    from app.api.routes.account_privacy import _SECRET_COLUMNS

    assert "photo_jpeg" in _SECRET_COLUMNS and "photo_jpeg BLOB" in pv.SCHEMA
