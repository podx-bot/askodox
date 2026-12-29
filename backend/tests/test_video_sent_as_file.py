"""A phone's video goes up as the file it is (audit 2026-12-28, DT-05): the ``/file`` route beside each JSON route gives the
same answer, with the same limits, sign-in and credits; the video is read from the disk, and nothing of it stays there."""
from __future__ import annotations

import base64
import glob
import os
import subprocess
import tempfile
import uuid

import imageio_ffmpeg
import pytest
from fastapi.testclient import TestClient

from app.api import hands, uploaded
from app.services import rate_limit
from app.services.video_on_disk import OnDisk

NOTES = {"notes": [{"value": 200, "count": 5}], "confidence": "high"}
GOODS = {"items": [{"name": "Vivo X500", "price": 90000, "frame": 1, "box": [100, 100, 900, 900]}], "shop": {}}
LINES = {"title": "Dosa", "lines": [{"start": 0, "text": "This is my dosa"}, {"start": 2, "text": "It is hot"}]}


class _Haiku:
    anthropic_api_key = "k"
    client = None

    def __init__(self, answer):
        self.answer = answer
        self.videos = []

    def _analyze_claude_many(self, prompt, parts):
        return self.answer

    def analyze_video(self, video_bytes, mime_type, caption=None):
        self.videos.append((video_bytes, mime_type, caption))
        return {"visual_summary": "a scooter with a flat tyre", "spoken_transcript": "puncture ayindi"}


@pytest.fixture(scope="module")
def clip(tmp_path_factory):
    path = str(tmp_path_factory.mktemp("clip") / "c.mp4")
    subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-loglevel", "error", "-f", "lavfi", "-i",
                    "testsrc=duration=4:size=320x240:rate=10", "-pix_fmt", "yuv420p", path], check=True)
    with open(path, "rb") as handle:
        return handle.read()


@pytest.fixture()
def web(monkeypatch):
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    user = f"app-phone-97{uuid.uuid4().int % 10**8:08d}"
    auth = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}

    def brain(answer):
        reader = _Haiku(answer)
        monkeypatch.setattr(container, "universal_image_service", reader, raising=False)
        return reader

    return TestClient(app), auth, user, brain, container


def _left_behind():
    return glob.glob(os.path.join(tempfile.gettempdir(), "askodox-up-*"))


def _send(client, path, auth, data, **fields):
    return client.post(path, headers=auth, files={"file": ("video.mp4", data, "video/mp4")}, data=fields)


def _shop(client, auth):
    return client.post("/api/pos/businesses", headers=auth, json={"name": "Phones", "state_code": "37"}).json()["id"]


def test_cash_video_as_a_file_counts_the_same_and_is_read_from_the_disk(web, clip, monkeypatch):
    client, auth, user, brain, container = web
    from app.api.routes.ai_credits import ai_credits
    from app.services import cash_video

    seen, real = [], cash_video.count_video
    monkeypatch.setattr(cash_video, "count_video", lambda s, data, mime: seen.append((type(data), mime)) or real(s, data, mime))
    reserved, released = [], []
    credits = ai_credits(container)
    monkeypatch.setattr(credits, "reserve", lambda u, feature, ref: reserved.append((u, feature)) or {"charged": False})
    monkeypatch.setattr(credits, "release", lambda u, ref: released.append(u) or True)
    brain(NOTES)
    path = "/api/me/cash-count/video/file"
    assert _send(client, path, {}, clip).status_code == 401 and reserved == []
    as_text = client.post("/api/me/cash-count/video", headers=auth,
                          json={"data": base64.b64encode(clip).decode(), "mime": "video/quicktime"}).json()
    as_file = _send(client, path, auth, clip, mime="video/quicktime")
    assert as_file.status_code == 200, as_file.text
    assert as_file.json() == as_text and as_text["total_paise"] == 100000
    assert seen == [(bytes, "video/quicktime"), (OnDisk, "video/quicktime")], "the file is never taken into memory"
    assert reserved == [(user, "photo_read")] * 2 and released == []
    brain({})  # nothing counted: the use is given back, as on the JSON route
    assert _send(client, path, auth, clip).json()["read"] is False and released == [user]
    assert _left_behind() == []


def test_the_same_limits_and_words_as_the_text_way(web, monkeypatch):
    client, auth, _, brain, _ = web
    brain(NOTES)
    shop = _shop(client, auth)
    monkeypatch.setattr(uploaded.on_disk.__wrapped__, "__kwdefaults__",
                        {**uploaded.on_disk.__wrapped__.__kwdefaults__, "most": 1000})
    monkeypatch.setattr(uploaded, "PIECE", 300)
    for path, too_big, nothing in (
            ("/api/me/cash-count/video/file", "VIDEO_TOO_LARGE", "Send a video of the money."),
            ("/api/me/auto-dub/draft/file", "TOO_LARGE", "EMPTY"),
            (f"/api/pos/businesses/{shop}/desk/menu/video/file", "VIDEO_TOO_LARGE", "Send a video of your items.")):
        big = _send(client, path, auth, b"x" * 1001)
        assert big.status_code == 413 and big.json()["detail"] == too_big, path
        empty = _send(client, path, auth, b"")
        assert empty.status_code == 400 and empty.json()["detail"] == nothing, path
        assert _send(client, path, {}, b"x").status_code == 401, path
    assert _left_behind() == [], "a refused file does not stay either"
    assert uploaded.VIDEO_MOST == 61_500_000  # 82 million letters of the JSON routes


def test_a_stranger_cannot_send_a_big_file_to_a_signed_in_door(web):
    client = web[0]
    refused = _send(client, "/api/me/cash-count/video/file", {}, b"x" * (3 << 20))
    assert refused.status_code == 413


def test_shop_video_as_a_file_gives_the_same_items(web, clip):
    client, auth, _, brain, _ = web
    brain(GOODS)
    shop = _shop(client, auth)
    out = _send(client, f"/api/pos/businesses/{shop}/desk/menu/video/file", auth, clip, mime="video/mp4")
    assert out.status_code == 200, out.text
    text = client.post(f"/api/pos/businesses/{shop}/desk/menu/video", headers=auth,
                       json={"data": base64.b64encode(clip).decode()}).json()
    for answer in (out.json(), text):
        assert [(i["name"], i["price_paise"]) for i in answer["items"]] == [("Vivo X500", 9_000_000)]
        assert answer["items"][0]["clip"], "its little reel is cut from the file too"
    assert _left_behind() == []


def test_auto_dub_from_a_file_keeps_its_own_copy_for_the_making(web, clip):
    client, auth, user, brain, container = web
    from app.api.routes.auto_dub import dub_service

    brain(LINES)
    out = _send(client, "/api/me/auto-dub/draft/file", auth, clip, language="en")
    assert out.status_code == 200, out.text
    assert [line["text"] for line in out.json()["lines"]] == ["This is my dosa", "It is hot"]
    service = dub_service(container)
    with open(service._path(out.json()["job"], "src"), "rb") as handle:
        assert handle.read() == clip
    assert service.job(out.json()["job"], user) and _left_behind() == []


def test_a_camera_recording_goes_to_the_file_door_that_was_there(web, clip, monkeypatch):
    client, auth, _, _, container = web

    class Eyes:
        def analyze_with_prompt(self, frames, prompt, **_):
            return {"kind_of_place": "tiffin centre", "items_seen": ["idli"], "counts": {}}, 1

    monkeypatch.setattr(container, "universal_image_service", Eyes(), raising=False)
    shop = _shop(client, auth)
    study = client.post(f"/api/pos/businesses/{shop}/camera-study", headers=auth).json()["id"]
    before = set(glob.glob(os.path.join(tempfile.gettempdir(), "*.mp4")))
    out = _send(client, f"/api/pos/businesses/{shop}/camera-study/{study}/clip", auth, clip, mime="video/mp4")
    assert out.status_code == 200 and out.json()["clips"] == 1, out.text
    assert set(glob.glob(os.path.join(tempfile.gettempdir(), "*.mp4"))) <= before, "the recording is deleted after reading"


def test_chat_video_as_a_file_is_understood_like_the_text_way(web, clip):
    client, _, _, brain, _ = web
    reader = brain({})
    fields = {"filename": "బండి.mp4", "mime_type": "video/mp4", "user_text": "what is wrong", "language": "te", "conversation_id": "c9"}
    out = _send(client, "/api/attachments/analyze/file", {}, clip, **fields)  # guests may, as before
    assert out.status_code == 200, out.text
    text = client.post("/api/attachments/analyze", json={"file_base64": base64.b64encode(clip).decode(), **fields}).json()
    got = out.json()
    assert got["facts"] == text["facts"] and "puncture ayindi" in got["facts"]
    assert {k: v for k, v in got["attachment"].items() if k != "id"} == {k: v for k, v in text["attachment"].items() if k != "id"}
    assert reader.videos == [(clip, "video/mp4", "what is wrong")] * 2
    from app.api.routes import attachments

    refused = client.post("/api/attachments/analyze/file", files={"file": ("a.zip", b"PK\x03\x04")}, data={"filename": "a.zip"})
    assert refused.status_code == 415
    old = attachments.LIMITS["video"]
    attachments.LIMITS["video"] = 1000
    try:
        assert _send(client, "/api/attachments/analyze/file", {}, clip, **fields).status_code == 413
    finally:
        attachments.LIMITS["video"] = old
    nothing = _send(client, "/api/attachments/analyze/file", {}, b"", **fields)
    assert nothing.status_code == 400 and nothing.json()["detail"] == "empty file"


def test_these_doors_wait_in_the_line_of_slow_work():
    for path in ("/api/me/cash-count/video/file", "/api/me/auto-dub/draft/file", "/api/attachments/analyze/file",
                 "/api/pos/businesses/b/desk/menu/video/file", "/api/pos/businesses/b/camera-study/s/clip"):
        assert getattr(hands.lane_of(path), "name", None) == "slow", path
    from app.api.shop_changes_middleware import shop_of
    from app.services.usage_report import classify

    assert shop_of("POST", "/api/pos/businesses/b1/desk/menu/video/file") == "", "only read: the shop's open pages stay as they are"
    assert classify("POST", "/api/pos/businesses/b1/desk/menu/video/file") is None
