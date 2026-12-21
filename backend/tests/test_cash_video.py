"""Cash count from a video / live camera (owner 2026-12-02): frames cut on the server, Haiku reads them in parts with
the overlap frame explained, the answer is an APPROXIMATE total with an honest range, live frames read one note."""
import os
import subprocess

import imageio_ffmpeg

from app.services import cash_video


class _Haiku:
    def __init__(self, answers=None, one=None, fails=False):
        self.anthropic_api_key = "k"
        self.answers = list(answers or [])
        self.one = one
        self.fails = fails
        self.prompts = []

    def _analyze_claude_many(self, prompt, parts):
        self.prompts.append((prompt, len(parts)))
        if self.fails:
            raise RuntimeError("busy")
        return self.answers.pop(0) if self.answers else {}

    def _analyze_claude(self, prompt, data, mime):
        assert "Never guess" in prompt
        return self.one


def _clip(tmp_path, seconds=3):
    path = os.path.join(tmp_path, "c.mp4")
    subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-loglevel", "error", "-f", "lavfi", "-i",
                    f"testsrc=duration={seconds}:size=320x240:rate=10", "-pix_fmt", "yuv420p", path], check=True)
    return open(path, "rb").read()


def test_parts_overlap_by_one_frame_and_are_bounded():
    frames = list(range(65))
    parts = cash_video.parts_of(frames)
    assert [len(p) for p in parts] == [30, 30, 7]
    assert parts[1][0] == parts[0][-1] and parts[2][0] == parts[1][-1]
    assert len(cash_video.parts_of(list(range(5000)))) == cash_video.MAX_PARTS
    assert cash_video.parts_of([]) == []


def test_frame_rate_dense_for_short_clips_sparse_for_long():
    assert cash_video.frames_per_second(10) == 6.0
    assert cash_video.frames_per_second(180) == 2.0
    assert cash_video.frames_per_second(0) == 4.0


def test_real_clip_is_cut_into_frames(tmp_path):
    frames, seconds = cash_video.video_frames(_clip(str(tmp_path)), "video/mp4")
    assert 2.5 < seconds < 3.5 and 12 <= len(frames) <= 20 and frames[0][:2] == b"\xff\xd8"
    assert cash_video.video_frames(b"not a video", "video/mp4")[0] == []


def test_parts_are_added_and_the_range_is_honest():
    out = cash_video.combine([
        {"notes": [{"value": 500, "count": 14}, {"value": 200, "count": 3}], "unclear": 2, "likely_value": 500,
         "confidence": "medium"},
        {"notes": [{"value": 500, "count": 5}], "confidence": "high"},
    ], seconds=10.7, frames=65)
    assert out["read"] and out["approx"] and out["pieces"] == 22
    assert out["total_paise"] == (19 * 500 + 3 * 200) * 100
    assert out["low_paise"] < out["total_paise"] < out["high_paise"]
    assert out["high_paise"] >= out["total_paise"] + 2 * 500 * 100
    assert out["low_paise"] % 50000 == 0 and out["high_paise"] % 50000 == 0
    assert out["likely_value"] == 500 and out["confidence"] == "medium" and out["hints"] == ["unclear"]
    assert cash_video.combine([{"not_money": True}])["hints"] == ["not_money"]
    assert cash_video.combine([])["read"] is False


def test_video_read_by_haiku_in_parts_with_overlap_note(tmp_path):
    reader = _Haiku(answers=[{"notes": [{"value": 100, "count": 4}], "confidence": "high"}])
    out = cash_video.count_video(reader, _clip(str(tmp_path)), "video/mp4")
    assert out["total_paise"] == 40000 and out["frames"] > 0
    prompt, n = reader.prompts[0]
    assert "exactly once" in prompt and "part 1" not in prompt and n == out["frames"]


def test_no_key_or_failed_reader_costs_nothing(tmp_path):
    clip = _clip(str(tmp_path))
    assert cash_video.count_video(None, clip, "video/mp4")["read"] is False
    assert cash_video.count_video(_Haiku(fails=True), clip, "video/mp4")["read"] is False
    assert cash_video.count_video(_Haiku(), b"junk", "video/mp4")["hints"] == ["unreadable"]


def test_live_frame_reads_one_real_value_only():
    assert cash_video.read_one(_Haiku(one={"value": 500, "kind": "note", "clear": True}), b"x", "image/jpeg") == {
        "value": 500, "kind": "note", "clear": True}
    assert cash_video.read_one(_Haiku(one={"value": 300, "kind": "note"}), b"x", "image/jpeg")["value"] == 0
    assert cash_video.read_one(_Haiku(one={"value": 0, "kind": ""}), b"x", "image/jpeg")["value"] == 0
    assert cash_video.read_one(None, b"x", "image/jpeg")["value"] == 0


def test_routes_need_sign_in_and_give_the_use_back_when_nothing_was_counted(monkeypatch, tmp_path):
    import base64

    from fastapi.testclient import TestClient

    from app.api.routes.ai_credits import ai_credits
    from app.services.session_tokens import issue_token
    from server import app, container

    client = TestClient(app)
    user = "cash-video-test-user"
    auth = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}
    body = {"data": base64.b64encode(_clip(str(tmp_path))).decode(), "mime": "video/mp4"}
    assert client.post("/api/me/cash-count/video", json=body).status_code == 401
    assert client.post("/api/me/cash-count/one", json={"data": "eA=="}).status_code == 401
    assert client.post("/api/me/cash-count/video", headers=auth, json={"data": ""}).status_code == 400
    reserved, released = [], []
    credits = ai_credits(container)
    monkeypatch.setattr(credits, "reserve", lambda u, feature, ref: reserved.append((u, feature)) or {"charged": False})
    monkeypatch.setattr(credits, "release", lambda u, ref: released.append(u) or True)
    monkeypatch.setattr(container, "universal_image_service",
                        _Haiku(answers=[{"notes": [{"value": 200, "count": 5}]}],
                               one={"value": 200, "kind": "note", "clear": True}), raising=False)
    out = client.post("/api/me/cash-count/video", headers=auth, json=body).json()
    assert out["total_paise"] == 100000 and out["approx"] and reserved == [(user, "photo_read")] and released == []
    assert client.post("/api/me/cash-count/one", headers=auth, json={"data": "eA=="}).json()["value"] == 200
    monkeypatch.setattr(container, "universal_image_service", _Haiku(answers=[{}]), raising=False)
    assert client.post("/api/me/cash-count/video", headers=auth, json=body).json()["read"] is False
    assert released == [user]
