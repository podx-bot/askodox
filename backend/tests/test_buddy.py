"""The talking friend (docs/designs/askodox-buddy)."""
from __future__ import annotations

import base64
import os
import subprocess
import tempfile
from datetime import datetime, timezone

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.api.routes.app_files import APP_FILES_DIR
from app.services import buddy


def _m4a(seconds: float = 2.0, rate: int = 16000, loud: bool = True) -> bytes:
    """A phone-like recording: 16 kHz mono AAC in an m4a box (MainActivity's recorder)."""
    work = tempfile.mkdtemp()
    out = os.path.join(work, "rec.m4a")
    source = "sine=frequency=220:sample_rate=16000" if loud else "anullsrc=r=16000:cl=mono"
    volume = "volume=0.8" if loud else "volume=1"
    subprocess.run([buddy.ffmpeg(), "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", source,
                    "-t", str(seconds), "-af", volume, "-ar", str(rate), "-ac", "1", "-c:a", "aac", "-b:a", "64k",
                    out], check=True, timeout=30)
    with open(out, "rb") as handle:
        return handle.read()


def _len_of(data: bytes, suffix: str) -> float:
    with tempfile.NamedTemporaryFile(suffix=suffix, delete=False) as handle:
        handle.write(data)
    try:
        return buddy.seconds_of(handle.name)
    finally:
        os.unlink(handle.name)


def test_pitch_keeps_the_length_of_a_16khz_recording():
    made = buddy.funny_voice(_m4a(3.0), "chick", "fun")
    assert 2.6 < _len_of(made["audio"], ".mp3") < 3.4
    assert made["levels"] and max(made["levels"]) == 1.0


@pytest.mark.parametrize("character", buddy.CHARACTERS)
def test_every_animal_and_mode_makes_a_voice(character):
    for mode in buddy.MODES:
        assert buddy.funny_voice(_m4a(1.2), character, mode)["audio"][:3] in (b"ID3", b"\xff\xfb", b"\xff\xf3")


def test_silence_is_no_voice():
    with pytest.raises(buddy.BuddyError) as error:
        buddy.funny_voice(_m4a(2.0, loud=False), "calf", "fun")
    assert error.value.code == "NO_VOICE"


def test_only_the_phones_m4a_is_read():
    with pytest.raises(buddy.BuddyError) as error:
        buddy.funny_voice(b"#EXTM3U\nfile:///etc/passwd\n" * 4, "chick", "fun")
    assert error.value.code == "NOT_M4A"
    with pytest.raises(buddy.BuddyError):
        buddy.funny_voice(b"x" * (buddy.MAX_AUDIO_BYTES + 1), "chick", "fun")


def test_the_filter_resamples_before_the_pitch():
    chain = buddy.pitch_filter(1.6)
    assert chain.startswith("aresample=44100,asetrate=70560,aresample=44100")
    low = buddy.pitch_filter(0.85)
    assert "atempo=1.17647" in low


def test_fixed_lines_never_name_the_friend_or_ask_for_money():
    for texts in buddy.LINES.values():
        assert set(texts) == set(buddy.LANGS)
        for text in texts.values():
            for names in buddy.NAMES.values():
                assert all(name not in text for name in names.values())
            assert "₹" not in text and "rupee" not in text.lower()


def test_names_are_original():
    flat = {name for names in buddy.NAMES.values() for name in names.values()}
    # Famous characters the owner's rule keeps out (a film robot, a film car, a cartoon cat).
    assert not flat & {"Chitti", "చిట్టి", "Bujji", "బుజ్జి", "Tom", "Angela"}


def test_fixed_line_is_made_once_and_kept(tmp_path):
    calls = []

    def speak(text, locale):
        calls.append((text, locale))
        return {"success": True, "content": _mp3()}

    first = buddy.fixed_line("yum", "te", "puppy", "fun", str(tmp_path), speak)
    second = buddy.fixed_line("yum", "te", "puppy", "fun", str(tmp_path), speak)
    assert len(calls) == 1 and calls[0] == (buddy.LINES["yum"]["te"], "te")
    assert first["audio"] == second["audio"] and first["text"] == buddy.LINES["yum"]["te"]
    other = buddy.fixed_line("yum", "ta", "puppy", "fun", str(tmp_path), speak)
    assert other["lang"] == "en"


def test_no_voice_engine_rests_and_never_fakes_a_voice(tmp_path):
    buddy._ENGINE_REST["until"] = 0.0
    calls = []

    def dead(text, locale):
        calls.append(text)
        return {"success": False, "status_code": 402}

    for _ in range(3):
        with pytest.raises(buddy.BuddyError) as error:
            buddy.fixed_line("hello", "en", "calf", "kids", str(tmp_path), dead)
        assert error.value.code == "NO_VOICE_ENGINE"
    assert len(calls) == 1
    buddy._ENGINE_REST["until"] = 0.0


def _mp3() -> bytes:
    work = tempfile.mkdtemp()
    out = os.path.join(work, "a.mp3")
    subprocess.run([buddy.ffmpeg(), "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i",
                    "sine=frequency=300:sample_rate=44100", "-t", "1", "-c:a", "libmp3lame", out], check=True)
    with open(out, "rb") as handle:
        return handle.read()


def test_names_on_the_video_are_cleaned():
    assert buddy.clean_name("www.bad.com", "chick", "te") == "టిట్టు"
    assert buddy.clean_name("Golu 9876543210", "calf", "en") == "Golu"
    assert buddy.clean_name("", "elephant", "hi") == "गज्जू"
    assert buddy.clean_name("మా పింకీ", "chick", "te") == "మా పింకీ"


def test_runs_join_neighbours():
    parts = buddy.runs([0.0, 0.1, 0.5, 0.5, 0.9, 0.0], 0.36)
    assert [frame for frame, _ in parts[:4]] == [0, 1, 2, 0]
    assert abs(parts[1][1] - 0.12) < 1e-9


def test_video_is_a_phone_friendly_mp4():
    made = buddy.funny_voice(_m4a(2.0), "elephant", "shop")
    clip = buddy.make_video(made["audio"], made["levels"], made["seconds"], "elephant", "గజ్జు", "శ్రీ షాప్",
                            APP_FILES_DIR)
    assert clip[4:8] == b"ftyp"
    with tempfile.NamedTemporaryFile(suffix=".mp4", delete=False) as handle:
        handle.write(clip)
    try:
        probe = subprocess.run([buddy.ffmpeg(), "-hide_banner", "-i", handle.name], capture_output=True, text=True)
        assert "yuv420p" in probe.stderr and "540x960" in probe.stderr and "aac" in probe.stderr
        assert 1.5 < buddy.seconds_of(handle.name) < 3.5
    finally:
        os.unlink(handle.name)
    assert len(clip) < 1_500_000


def test_daily_cap_counts_india_days(tmp_path):
    db = str(tmp_path / "b.db")
    now = datetime(2026, 12, 12, 10, 0, tzinfo=timezone.utc)
    old = buddy.DAILY["video"]
    buddy.DAILY["video"] = 2
    try:
        assert buddy.take_use(db, "u1", "video", now)
        assert buddy.take_use(db, "u1", "video", now)
        assert not buddy.take_use(db, "u1", "video", now)
        buddy.give_back(db, "u1", "video", now)
        assert buddy.take_use(db, "u1", "video", now)
        assert buddy.take_use(db, "u2", "video", now)
        assert buddy.india_day(datetime(2026, 12, 12, 19, 0, tzinfo=timezone.utc)) == "2026-12-13"
    finally:
        buddy.DAILY["video"] = old


def _client(tmp_path, monkeypatch):
    from app.api.routes import buddy as routes

    app = FastAPI()
    app.include_router(routes.router)

    class _Settings:
        database_path = str(tmp_path / "x.db")

    class _Container:
        settings = _Settings()

    app.state.container = _Container()
    monkeypatch.setattr(routes, "_authenticated_app_user", lambda request: "app-phone-1")
    return TestClient(app)


def test_routes_voice_and_video(tmp_path, monkeypatch):
    client = _client(tmp_path, monkeypatch)
    audio = base64.b64encode(_m4a(1.5)).decode()
    r = client.post("/api/buddy/voice", json={"audio_b64": audio, "character": "puppy", "mode": "kids"})
    assert r.status_code == 200, r.text
    body = r.json()
    assert base64.b64decode(body["audio_b64"])[:3] in (b"ID3", b"\xff\xfb", b"\xff\xf3") and body["level_ms"] == 60
    r = client.post("/api/buddy/video", json={"audio_b64": audio, "character": "puppy", "mode": "fun",
                                              "name": "బంటి", "lang": "te"})
    assert r.status_code == 200, r.text
    assert base64.b64decode(r.json()["video_b64"])[4:8] == b"ftyp"
    r = client.post("/api/buddy/voice", json={"audio_b64": base64.b64encode(b"hello world" * 3).decode(),
                                              "character": "puppy", "mode": "kids"})
    assert r.status_code == 415
    # A refused recording gives the use back.
    from app.services.buddy import _connect

    conn = _connect(str(tmp_path / "x.db"))
    assert conn.execute("SELECT uses FROM buddy_uses WHERE kind='voice'").fetchone()[0] == 1
    conn.close()


def test_route_line_without_engine_sends_the_words(tmp_path, monkeypatch):
    client = _client(tmp_path, monkeypatch)
    buddy._ENGINE_REST["until"] = 0.0
    from app.api.routes import in_app_assistant

    class _Dead:
        def synthesize(self, *args, **kwargs):
            return {"success": False, "status": "ELEVENLABS_NOT_CONFIGURED"}

    monkeypatch.setattr(in_app_assistant, "_elevenlabs", lambda container: _Dead())
    r = client.get("/api/buddy/line/chick/fun/hello?lang=hi")
    assert r.status_code == 503
    assert r.json()["detail"]["text"] == buddy.LINES["hello"]["hi"]
    buddy._ENGINE_REST["until"] = 0.0
    assert client.get("/api/buddy/line/chick/fun/nope?lang=te").status_code in (404, 503)


def test_dart_lines_match_the_server():
    """The phone shows the same words the server says (lib/features/buddy/buddy_logic.dart)."""
    here = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    with open(os.path.join(here, "lib", "features", "buddy", "buddy_logic.dart"), encoding="utf-8") as handle:
        dart = handle.read()
    for texts in buddy.LINES.values():
        for text in texts.values():
            assert f"'{text}'" in dart, text
    for names in buddy.NAMES.values():
        for name in names.values():
            assert f"'{name}'" in dart, name
