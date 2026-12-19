"""Voice cache ceiling (owner 2026-12-19): the ElevenLabs MP3s on the volume never fill the disk."""

from __future__ import annotations

import os
from types import SimpleNamespace

from app.services import elevenlabs_tts, periodic_jobs


def _mp3(folder, name: str, size: int, mtime: float) -> str:
    sub = folder / name[:2]
    sub.mkdir(exist_ok=True)
    path = sub / f"{name}.mp3"
    path.write_bytes(b"x" * size)
    os.utime(path, (mtime, mtime))
    return str(path)


def test_under_the_limit_nothing_is_removed(tmp_path):
    _mp3(tmp_path, "aa01", 100, 1000)
    result = elevenlabs_tts.trim_disk_cache(str(tmp_path), 1000, now=5000)
    assert result["removed"] == 0 and result["files"] == 1 and result["bytes"] == 100


def test_over_the_limit_oldest_heard_go_first_down_to_80_percent(tmp_path):
    old = _mp3(tmp_path, "aa01", 400, 1000)
    middle = _mp3(tmp_path, "bb02", 400, 2000)
    new = _mp3(tmp_path, "cc03", 400, 3000)
    result = elevenlabs_tts.trim_disk_cache(str(tmp_path), 1000, now=5000)
    assert not os.path.exists(old) and os.path.exists(middle) and os.path.exists(new)
    assert result["removed"] == 1 and result["freed"] == 400 and result["bytes"] == 800


def test_old_half_written_files_go_and_other_files_stay(tmp_path):
    sub = tmp_path / "aa"
    sub.mkdir()
    stale = sub / "aa01.mp3.12.part"
    stale.write_bytes(b"x")
    os.utime(stale, (1000, 1000))
    fresh = sub / "aa02.mp3.13.part"
    fresh.write_bytes(b"x")
    os.utime(fresh, (4900, 4900))
    other = tmp_path / "notes.txt"
    other.write_text("keep")
    elevenlabs_tts.trim_disk_cache(str(tmp_path), 10, now=5000)
    assert not stale.exists() and fresh.exists() and other.exists()


def test_missing_folder_is_fine():
    assert elevenlabs_tts.trim_disk_cache("/no/such/folder", 10)["files"] == 0
    assert elevenlabs_tts.trim_disk_cache(None, 10)["files"] == 0


def test_limit_from_env(monkeypatch):
    monkeypatch.setenv("ASKODOX_TTS_CACHE_MB", "40")
    assert elevenlabs_tts.disk_cache_limit_bytes() == 40 * 1024 * 1024
    monkeypatch.setenv("ASKODOX_TTS_CACHE_MB", "junk")
    assert elevenlabs_tts.disk_cache_limit_bytes() == elevenlabs_tts.DISK_CACHE_MB_DEFAULT * 1024 * 1024
    monkeypatch.setenv("ASKODOX_TTS_CACHE_MB", "1")
    assert elevenlabs_tts.disk_cache_limit_bytes() == 20 * 1024 * 1024


def test_a_cache_hit_marks_the_line_as_heard(tmp_path):
    service = elevenlabs_tts.ElevenLabsTTS(key="k", cache_dir=str(tmp_path))
    key = "voice:model:నమస్కారం"
    service._disk_put(key, b"ID3audio")
    path = service._disk_path(key)
    os.utime(path, (1000, 1000))
    assert service._disk_get(key) == b"ID3audio"
    assert os.stat(path).st_mtime > 1000


def test_trim_runs_every_hour_on_the_volume_cache(tmp_path):
    jobs = {name: (every, job) for name, every, job in periodic_jobs.default_jobs()}
    every, job = jobs["tts_cache_trim"]
    assert every == 3600.0
    folder = tmp_path / "tts_cache"
    folder.mkdir()
    _mp3(folder, "aa01", 10, 1000)
    container = SimpleNamespace(settings=SimpleNamespace(database_path=str(tmp_path / "askodox.db")))
    assert job(container)["files"] == 1
