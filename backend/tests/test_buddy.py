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


# --- the answer (docs/designs/brownie-talks) -------------------------------------------------------------------

def _answer(said, written="చికెన్ పెడితే ఇప్పుడే తినేస్తా!", voice=True, character="puppy"):
    from app.services import buddy_answer

    asked = []

    def write(prompt):
        asked.append(prompt)
        return written

    out = buddy_answer.answer(
        _m4a(1.0), character, "kids", "te", "", hear=lambda audio, lang: {"success": True, "transcript": said},
        write=write, speak=lambda text, lang: {"success": True, "content": _mp3()} if voice else {"success": False})
    return out, asked


def test_the_friend_answers_in_its_own_voice():
    out, asked = _answer("బ్రౌనీ అన్నం తిన్నావా")
    assert out["text"] == "చికెన్ పెడితే ఇప్పుడే తినేస్తా!" and out["audio"] and out["levels"] and not out["serious"]
    assert "బ్రౌనీ అన్నం తిన్నావా" in asked[0] and "small child" in asked[0] and "You are బ్రౌనీ" in asked[0]


def test_no_voice_engine_still_gives_the_words():
    out, _ = _answer("hello", voice=False)
    assert out["text"] and out["audio"] == b""


def test_a_cry_for_help_gets_the_help_line_not_a_joke():
    out, asked = _answer("నాకు బతకాలని లేదు")
    assert out["serious"] and "14416" in out["text"] and not asked


def test_the_answer_is_one_clean_line():
    from app.services import buddy_answer

    assert buddy_answer.clean('[laughs] **Woof!** 😀 see www.bad.com "now"') == "Woof! see now"
    assert buddy_answer.clean("call me at 9876543210 ok") == ""
    assert len(buddy_answer.clean("I love walks. " * 40)) <= buddy_answer.MAX_LETTERS
    with pytest.raises(buddy.BuddyError) as error:
        _answer("hi", written="")
    assert error.value.code == "NO_ANSWER"


def test_route_answer_is_capped_and_gives_back(tmp_path, monkeypatch):
    client = _client(tmp_path, monkeypatch)
    from app.services import buddy_answer

    made = {"text": "Woof!", "audio": b"abc", "levels": [0.5], "serious": False}
    monkeypatch.setattr(buddy_answer, "answer", lambda *a, **k: made)
    monkeypatch.setitem(buddy.DAILY, "answer", 2)
    body = {"audio_b64": base64.b64encode(_m4a(0.5)).decode(), "character": "puppy", "mode": "fun", "lang": "te"}
    r = client.post("/api/buddy/answer", json=body)
    assert r.status_code == 200 and r.json()["text"] == "Woof!" and r.json()["level_ms"] == 60

    def nothing(*a, **k):
        raise buddy.BuddyError(503, "NO_ANSWER", "x")

    monkeypatch.setattr(buddy_answer, "answer", nothing)
    assert client.post("/api/buddy/answer", json=body).status_code == 503  # given back
    monkeypatch.setattr(buddy_answer, "answer", lambda *a, **k: made)
    assert client.post("/api/buddy/answer", json=body).status_code == 200
    assert client.post("/api/buddy/answer", json=body).status_code == 429  # no voice engine for her own line here
    line = {"text": "tired", "audio": b"kept", "levels": [0.2], "lang": "te"}
    monkeypatch.setattr(buddy, "fixed_line", lambda name, *a, **k: dict(line, text=name))
    r = client.post("/api/buddy/answer", json=body)
    assert r.status_code == 200 and r.json()["text"] == "tired" and r.json()["act"] == ""
    monkeypatch.undo()
    client = _client(tmp_path, monkeypatch)
    monkeypatch.setattr(buddy_answer, "answer", lambda *a, **k: made)
    from app.api.routes import buddy as route

    monkeypatch.setitem(buddy.DAILY, "answer", 2)
    monkeypatch.setattr(route, "_team", lambda request, user: True)  # staff and testers have their own cap
    assert client.post("/api/buddy/answer", json=body).json()["text"] == "Woof!"
    monkeypatch.setattr(route, "_team", lambda request, user: False)
    monkeypatch.setitem(buddy.DAILY, "answer", 99)
    monkeypatch.setitem(buddy.DAILY, "answer_all", 1)
    assert client.post("/api/buddy/answer", json=body).status_code == 429


def test_long_or_silent_recordings_are_not_paid_for():
    from app.services import buddy_answer

    assert _len_of(buddy_answer.short(_m4a(20.0)), ".m4a") < 8.6
    with pytest.raises(buddy.BuddyError) as error:
        buddy_answer.short(_m4a(1.0, loud=False))
    assert error.value.code == "NO_VOICE"


def test_junk_never_uses_up_the_answers(tmp_path, monkeypatch):
    client = _client(tmp_path, monkeypatch)
    body = {"audio_b64": base64.b64encode(b"hello world" * 3).decode(), "character": "puppy", "lang": "te"}
    assert client.post("/api/buddy/answer", json=body).status_code == 415
    conn = buddy._connect(str(tmp_path / "x.db"))
    assert conn.execute("SELECT COUNT(*) FROM buddy_uses").fetchone()[0] == 0
    conn.close()


def test_a_private_answer_is_never_kept(tmp_path):
    from app.services.elevenlabs_tts import ElevenLabsTTS

    class _Http:
        def post(self, *args, **kwargs):
            return type("R", (), {"status_code": 200, "content": b"ID3abc"})()

    tts = ElevenLabsTTS(cache_dir=str(tmp_path / "c"))
    tts._key = "k"
    tts._http = lambda: _Http()
    assert tts.synthesize("హాయ్ అన్నా", locale="te", store=False)["success"]
    assert not tts._cache and not list((tmp_path / "c").rglob("*.mp3"))
    assert tts.synthesize("హాయ్ అన్నా", locale="te")["success"] and tts._cache


def test_brownies_video_is_the_real_dog():
    assert buddy.brownie_loop(APP_FILES_DIR)
    made = buddy.funny_voice(_m4a(2.0), "puppy", "fun")
    clip = buddy.make_video(made["audio"], made["levels"], made["seconds"], "puppy", "బ్రౌనీ", "", APP_FILES_DIR)
    assert clip[4:8] == b"ftyp" and len(clip) < 2_000_000
    assert 1.5 < _len_of(clip, ".mp4") < 3.5


def test_the_friend_does_what_is_asked(tmp_path):
    from app.services import buddy_acts, buddy_answer

    for name in ("shake", "walk"):
        (tmp_path / f"pet-brownie-{name}-v1.mp4").write_bytes(b"x")
    acts = buddy_acts.ready("puppy", "fun", str(tmp_path))
    assert set(acts) == {"shake", "walk", "sing", "speech", "own_pet"}  # a clip that is not there is never offered
    assert set(buddy_acts.ready("puppy", "kids", str(tmp_path))) == {"shake", "walk", "sing", "speech"}
    assert set(buddy_acts.ready("calf", "fun", str(tmp_path))) == {"sing", "speech", "own_pet"}
    assert buddy_acts.split("[do: shake] ఇదిగో నా చెయ్యి!", acts) == ("shake", "ఇదిగో నా చెయ్యి!")
    assert buddy_acts.split("[do:fly] hm", acts) == ("", "hm")
    asked = []

    def write(prompt):
        asked.append(prompt)
        return "[do:shake] ఇదిగో నా చెయ్యి!"

    out = buddy_answer.answer(_m4a(1.0), "puppy", "fun", "te", "", hear=lambda a, l: {"transcript": "షేక్ హ్యాండ్ ఇవ్వు"},
                              write=write, speak=lambda t, l: {"success": False}, acts=acts)
    assert (out["act"], out["text"]) == ("shake", "ఇదిగో నా చెయ్యి!")
    assert "[do:id]" in asked[0] and "feminine" in asked[0]
    sad = buddy_answer.answer(_m4a(1.0), "puppy", "fun", "te", "", hear=lambda a, l: {"transcript": "నాకు బతకాలని లేదు"},
                              write=write, speak=lambda t, l: {"success": False}, acts=acts)
    assert sad["serious"] and sad["act"] == "" and len(asked) == 1


def test_every_act_has_a_served_name():
    from app.api.routes.app_files import ALLOWED
    from app.services import buddy_acts

    assert all(f"pet-brownie-{name}-v1.mp4" in ALLOWED for name in buddy_acts.BROWNIE)


# --- songs, speeches, dancing (owner 2026-12-18) ---------------------------------------------------------------

def _show(folder, said, written, lang="te", character="puppy", sing_ok=True):
    from app.services import buddy_acts, buddy_answer

    seen = {"prompts": [], "sung": [], "spoken": []}

    def write(prompt):
        seen["prompts"].append(prompt)
        return written

    def sing(text, locale):
        seen["sung"].append(text)
        return {"success": sing_ok, "content": _mp3()}

    def speak(text, locale):
        seen["spoken"].append(text)
        return {"success": True, "content": _mp3()}

    out = buddy_answer.answer(_m4a(1.0), character, "fun", lang, "", hear=lambda a, l: {"transcript": said}, write=write,
                              speak=speak, sing=sing, folder=str(folder),
                              acts=buddy_acts.ready(character, "fun", str(folder), ("my_music",)))
    return out, seen


def test_a_song_on_any_topic_is_sung_line_by_line_over_soft_drums(tmp_path):
    from app.services import buddy_acts

    song = "[do:sing] వాన వాన వచ్చింది\nచెట్టు చేమ మెచ్చింది\nగొడుగు పట్టి నడుద్దాం\nబురదలోన ఆడుద్దాం"
    plain, seen = _show(tmp_path, "వాన మీద పాట పాడు", song)
    assert plain["act"] == "sing" and plain["text"].count("\n") == 3 and plain["audio"] and plain["levels"]
    assert seen["sung"][0].count("[singing]") == 4 and not seen["spoken"]
    assert "film" in seen["prompts"][0] and "Some songs are ready" not in seen["prompts"][0]
    (tmp_path / buddy_acts.BED).write_bytes(_mp3())
    mixed, _ = _show(tmp_path, "వాన మీద పాట పాడు", song)
    assert mixed["audio"] and mixed["audio"] != plain["audio"]
    _, seen = _show(tmp_path, "పాట పాడు", song, sing_ok=False)
    assert len(seen["spoken"]) == 1 and "[singing]" not in seen["spoken"][0]  # the plain voice says it


def test_a_ready_song_costs_no_voice_and_only_fits_telugu_brownie(tmp_path):
    from app.services import buddy_acts

    (tmp_path / buddy_acts.song_file("birthday")).write_bytes(_mp3())
    out, seen = _show(tmp_path, "పుట్టినరోజు పాట పాడు", "[do:sing][song:birthday]")
    assert out["text"] == buddy_acts.SONGS["birthday"][1] and out["audio"] == _mp3() and out["act"] == "sing"
    assert not seen["sung"] and not seen["spoken"] and "birthday = " in seen["prompts"][0]
    assert buddy_acts.songs(str(tmp_path), "en", "puppy") == {} == buddy_acts.songs(str(tmp_path), "te", "calf")
    with pytest.raises(buddy.BuddyError):  # a song that is not there is never sung as a tag
        _show(tmp_path, "జోల పాట", "[do:sing][song:lullaby]")


def test_a_speech_may_be_longer_than_an_answer(tmp_path):
    from app.services import buddy_answer

    talk = "మిత్రులారా, ఈ రోజు బిస్కెట్ల గురించి మాట్లాడతాను. " * 6
    out, seen = _show(tmp_path, "స్పీచ్ ఇవ్వు", "[do:speech] " + talk)
    assert out["act"] == "speech" and buddy_answer.MAX_LETTERS < len(out["text"]) <= 340
    out, _ = _show(tmp_path, "ఎలా ఉన్నావు", talk)
    assert out["act"] == "" and len(out["text"]) <= buddy_answer.MAX_LETTERS


def test_dance_has_its_beat_and_the_persons_own_music(tmp_path):
    from app.services import buddy_acts

    clip = tmp_path / "pet-brownie-dance-v1.mp4"
    assert "dance" not in buddy_acts.ready("puppy", "fun", str(tmp_path), ("my_music",))
    clip.write_bytes(b"x")
    assert "dance" not in buddy_acts.ready("puppy", "fun", str(tmp_path))  # no beat yet
    (tmp_path / buddy_acts.BEAT).write_bytes(_mp3())
    assert "my_music" not in buddy_acts.ready("puppy", "fun", str(tmp_path))  # an older app cannot do it
    assert {"dance", "my_music"} <= set(buddy_acts.ready("puppy", "fun", str(tmp_path), ("my_music",)))
    out, _ = _show(tmp_path, "డ్యాన్స్ చెయ్", "[do:dance] చూడు నా స్టెప్పులు!")
    assert out["act"] == "dance" and 13.5 < _len_of(out["audio"], ".mp3") < 16


def test_a_better_clip_is_enough_to_offer_an_act(tmp_path):
    from app.services import buddy_acts

    (tmp_path / "pet-brownie-chicken-v2.mp4").write_bytes(b"x")
    assert "chicken" in buddy_acts.ready("puppy", "fun", str(tmp_path))
