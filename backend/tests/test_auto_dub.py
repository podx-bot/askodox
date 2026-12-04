"""Auto Dub (owner 2026-12-04): shy creators film, ASKODOX writes + speaks in their consented cloned voice.
Cost is charged per VIDEO MINUTE only when the person taps Dub; a failed make gives it back; consent is required."""
import os
import subprocess

import imageio_ffmpeg
import pytest

from app.services import auto_dub
from app.services.ai_credits import AiCredits
from app.services.auto_dub import AutoDub


class _Haiku:
    def __init__(self, answer=None):
        self.anthropic_api_key = "k"
        self.answer = answer
        self.prompts = []

    def _analyze_claude_many(self, prompt, parts):
        self.prompts.append((prompt, len(parts)))
        return self.answer or {}


class _Resp:
    def __init__(self, status=200, body=None):
        self.status_code, self._body = status, body or {}

    def json(self):
        return self._body


class _Client:
    def __init__(self, status=200):
        self.status, self.posts, self.deleted = status, [], []

    def post(self, url, **kw):
        self.posts.append((url, kw))
        return _Resp(self.status, {"voice_id": "vid1"})

    def delete(self, url, **kw):
        self.deleted.append(url)
        return _Resp()


class _Tts:
    """Makes a real 1 s tone as 'speech' so ffmpeg can mix it."""

    def __init__(self, tmp, fail=False):
        self.tmp, self.fail, self.calls = tmp, fail, []

    def synthesize(self, text, voice="automatic", locale="", timeout_seconds=None, keep=False, voice_id_override=""):
        self.calls.append((text, voice_id_override))
        if self.fail:
            return {"success": False, "status": "ELEVENLABS_QUOTA_EXHAUSTED"}
        path = os.path.join(self.tmp, "t.mp3")
        subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-loglevel", "error", "-y", "-f", "lavfi", "-i",
                        "sine=frequency=440:duration=1", path], check=True)
        return {"success": True, "content": open(path, "rb").read()}


def _clip(tmp, seconds=4):
    path = os.path.join(tmp, "c.mp4")
    subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-loglevel", "error", "-y", "-f", "lavfi", "-i",
                    f"testsrc=duration={seconds}:size=320x240:rate=10", "-pix_fmt", "yuv420p", path], check=True)
    return open(path, "rb").read()


def test_lines_are_cleaned_sorted_and_bounded():
    raw = [{"start": 9, "text": "b"}, {"start": 1, "text": "  a  "}, {"start": 99, "text": "late"},
           {"start": 2, "text": ""}, "x", {"start": "z", "text": "t"}]
    assert auto_dub.clean_lines(raw, 10) == [{"start": 1.0, "text": "a"}, {"start": 9.0, "text": "b"}]
    assert len(auto_dub.clean_lines([{"start": i, "text": "t"} for i in range(60)], 0)) == auto_dub.MAX_LINES


def test_blank_lines_are_not_spoken_and_minutes_round_up():
    assert auto_dub.blanks_in("ధర [ధర] మాత్రమే") and not auto_dub.blanks_in("ఇది బాగుంది")
    assert [auto_dub.minutes_of(s) for s in (0, 10, 60, 61, 179)] == [1, 1, 1, 2, 3]


def test_long_line_is_sped_up_but_never_cut():
    assert auto_dub.speedup_for(2.0, 3.0) == 1.0
    assert auto_dub.speedup_for(3.3, 3.0) == 1.1
    assert auto_dub.speedup_for(9.0, 3.0) == auto_dub.MAX_SPEEDUP
    lines = [{"start": 1.0, "text": "a"}, {"start": 4.0, "text": "b"}]
    assert auto_dub.slot_seconds(lines, 0, 10) == 3.0 and auto_dub.slot_seconds(lines, 1, 10) == 6.0


def test_mix_places_each_clip_at_its_second_and_keeps_original_low():
    cmd = auto_dub.mix_command("v.mp4", [{"path": "a.mp3", "start": 2.5, "tempo": 1.2},
                                         {"path": "b.mp3", "start": 7.0, "tempo": 1.0}], "o.mp4", True)
    graph = cmd[cmd.index("-filter_complex") + 1]
    assert "atempo=1.2,adelay=2500|2500" in graph and "adelay=7000|7000" in graph
    assert "[0:a]volume=0.2" in graph and "amix=inputs=3" in graph
    assert "[0:a]" not in auto_dub.mix_command("v.mp4", [{"path": "a", "start": 0, "tempo": 1.0}], "o", False)[
        cmd.index("-filter_complex") + 1]


def test_draft_reads_the_video_and_says_only_what_is_asked(tmp_path):
    haiku = _Haiku({"lines": [{"start": 1, "text": "ఇది [ప్రోడక్ట్]"}, {"start": 3, "text": "చూడండి"}], "title": "t"})
    out = auto_dub.draft(haiku, _clip(str(tmp_path)), "video/mp4", "Telugu")
    assert out["ok"] and len(out["lines"]) == 2 and 3.5 < out["seconds"] < 4.5
    prompt, frames = haiku.prompts[0]
    assert frames >= 8 and "never invent a price" in prompt and "Telugu" in prompt
    assert auto_dub.draft(_Haiku({}), _clip(str(tmp_path)), "video/mp4")["ok"] is False
    assert auto_dub.draft(haiku, b"junk", "video/mp4")["ok"] is False


def test_voice_needs_consent_and_delete_removes_the_clone_everywhere(tmp_path):
    client = _Client()
    dub = AutoDub(str(tmp_path / "d.db"), work_dir=str(tmp_path / "w"), client=client, key=lambda: "k")
    assert dub.clone("u1", b"x" * 30000, "audio/mp4", False)["code"] == "consent_needed"
    assert dub.clone("u1", b"x" * 100, "audio/mp4", True)["code"] == "too_short"
    assert dub.clone("u1", b"x" * 30000, "audio/mp4", True)["ok"] and dub.voice_of("u1") == "vid1"
    assert not client.posts[0][1]["data"]["name"].startswith("u1")  # no person id sent to the provider
    assert dub.delete_voice("u1") and dub.voice_of("u1") == "" and client.deleted[-1].endswith("/vid1")
    assert AutoDub(str(tmp_path / "e.db"), work_dir=str(tmp_path / "w2"), client=_Client(402),
                   key=lambda: "k").clone("u", b"x" * 30000, "audio/mp4", True)["code"] == "quota"


def test_make_mixes_a_real_video_only_for_its_owner(tmp_path):
    dub = AutoDub(str(tmp_path / "d.db"), work_dir=str(tmp_path / "w"), client=_Client(), key=lambda: "k")
    dub.clone("u1", b"x" * 30000, "audio/mp4", True)
    job = dub.new_job("u1", _clip(str(tmp_path)), 4.0)
    tts = _Tts(str(tmp_path))
    lines = [{"start": 0.5, "text": "హాయ్"}, {"start": 2.0, "text": "ధర [ధర]"}]
    out = dub.make(job, "u1", lines, tts)
    assert out == {"ok": True, "spoken": 1, "skipped": 1}
    assert tts.calls == [("హాయ్", "vid1")]  # the blank line was not spoken, the clone voice was used
    assert dub.result_path(job, "u1").endswith(".mp4") and dub.result_path(job, "u2") == ""
    assert dub.make(job, "u2", lines, tts)["code"] == "no_job"
    assert dub.make(job, "u1", [{"start": 1, "text": "[ధర]"}], tts)["code"] == "no_lines"
    assert dub.make(job, "u1", lines, _Tts(str(tmp_path), fail=True))["code"] == "voice_unavailable"
    dub.delete_user_jobs("u1")
    assert dub.job(job, "u1") is None


def test_charge_is_per_video_minute_only_when_dubbing_and_given_back(tmp_path):
    from datetime import datetime, timezone

    from app.services.ai_credits import CreditsError

    credits = AiCredits(str(tmp_path / "c.db"), clock=lambda: datetime(2026, 12, 4, 6, 0, tzinfo=timezone.utc))
    credits.update_settings({"plan": {"daily_free_paise": 0, "first_bonus_pct": 0, "daily_bonus_pct": 0},
                             "charging": True, "rates_paise": {"auto_dub": 800}}, actor="staff:1")
    credits.topup("u1", paise=3000, purchase_id="p1", mode="live")
    paise = credits.price("auto_dub") * auto_dub.minutes_of(75)  # a 75 s video = 2 started minutes
    assert paise == 1600
    assert credits.spend("u1", paise, "dub:j1", feature="auto_dub", note="x")["charged"]
    assert credits.balance("u1")["live"] == 1400
    assert credits.spend("u1", paise, "dub:j1", feature="auto_dub")["repeat"], "a retry is never charged twice"
    assert credits.release("u1", "dub:j1") and credits.balance("u1")["live"] == 3000
    credits.spend("u1", 1600, "dub:j2", feature="auto_dub")
    with pytest.raises(CreditsError) as err:
        credits.spend("u1", 1600, "dub:j3", feature="auto_dub")
    assert err.value.status == 402
    off = AiCredits(str(tmp_path / "off.db"))
    assert off.price("auto_dub") == 0, "free while charging is OFF"


def test_routes_need_sign_in_consent_and_a_voice_before_dubbing(tmp_path):
    import base64

    from fastapi.testclient import TestClient

    from app.services.session_tokens import issue_token
    from server import app, container

    client = TestClient(app)
    user = "auto-dub-route-user"
    auth = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}
    assert client.get("/api/me/auto-dub/status").status_code == 401
    assert client.post("/api/me/auto-dub/draft", json={"data": "x"}).status_code == 401
    assert client.get("/api/me/auto-dub/status", headers=auth).json() == {"has_voice": False}
    audio = base64.b64encode(b"x" * 30000).decode()
    assert client.post("/api/me/auto-dub/voice", headers=auth,
                       json={"data": audio, "consent": False}).status_code == 400
    assert client.post("/api/me/auto-dub/abcdefghijklmnopqrstuvwx/make", headers=auth,
                       json={"lines": []}).status_code == 404
    assert client.get("/api/me/auto-dub/abcdefghijklmnopqrstuvwx/video", headers=auth).status_code == 404
    assert client.delete("/api/me/auto-dub/voice", headers=auth).json() == {"removed": False}
