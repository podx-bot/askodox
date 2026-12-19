"""Videos move from the server disk to the bucket (owner 2026-12-19); old links keep working."""
import os
import time

import pytest

from app.services import media_store


class FakeBucket:
    store: dict = {}
    broken = False

    def put(self, key, path, content_type):
        data = open(path, "rb").read()
        FakeBucket.store[key] = data[:-1] + b"X" if FakeBucket.broken else data

    def size(self, key):
        return len(FakeBucket.store[key]) if key in FakeBucket.store else None

    def link(self, key, content_type, filename=""):
        return f"mem://{key}"

    def get_to(self, key, path):
        with open(path, "wb") as handle:
            handle.write(FakeBucket.store[key])


def fetch(url, start, end):
    return FakeBucket.store[url[len("mem://"):]][start:end + 1]


OLD = time.time() - media_store.MIN_AGE_S - 60


@pytest.fixture()
def db(tmp_path, monkeypatch):
    for name in ("ASKODOX_BACKUP_BUCKET", "ASKODOX_BACKUP_ENDPOINT", "ASKODOX_BACKUP_ACCESS_KEY_ID",
                 "ASKODOX_BACKUP_SECRET_ACCESS_KEY"):
        monkeypatch.setenv(name, "x")
    FakeBucket.store, FakeBucket.broken = {}, False
    os.makedirs(tmp_path / "video_uploads")
    return str(tmp_path / "live.db")


def _file(db, name, data=b"video-bytes" * 300, age=OLD):
    path = os.path.join(os.path.dirname(db), "video_uploads", name)
    with open(path, "wb") as handle:
        handle.write(data)
    os.utime(path, (age, age))
    return path


def _run(db, **kw):
    return media_store.run(db, bucket_factory=FakeBucket, fetch=fetch, **kw)


def test_without_a_bucket_nothing_moves(db, monkeypatch):
    path = _file(db, "a" * 32 + ".mp4")
    monkeypatch.delenv("ASKODOX_BACKUP_BUCKET")
    assert _run(db)["skipped"] == "not_configured"
    assert os.path.exists(path)


def test_old_video_moves_and_disk_copy_goes_only_after_it_opens(db):
    old = _file(db, "a" * 32 + ".mp4")
    young = _file(db, "b" * 32 + ".mp4", age=time.time())
    half = _file(db, "c" * 32 + ".mp4.part.mp4")
    thumb = _file(db, "d" * 32 + ".jpg")
    result = _run(db)
    assert result["removed"] == 1 and result["failed"] == 0
    assert not os.path.exists(old) and os.path.exists(young) and os.path.exists(half) and os.path.exists(thumb)
    assert FakeBucket.store["media/video_uploads/" + "a" * 32 + ".mp4"] == b"video-bytes" * 300
    assert media_store.exists(db, old)


def test_a_copy_that_does_not_match_keeps_the_disk_file(db):
    FakeBucket.broken = True
    path = _file(db, "a" * 32 + ".mp4")
    result = _run(db)
    assert result["failed"] == 1 and os.path.exists(path)
    assert media_store.record(db, path) is None


def test_old_links_answer_with_the_bucket_and_unknown_files_stay_404(db):
    path = _file(db, "a" * 32 + ".mp4")
    local = media_store.response(db, path, media_type="video/mp4", bucket_factory=FakeBucket)
    assert local.__class__.__name__ == "FileResponse"
    _run(db)
    moved = media_store.response(db, path, media_type="video/mp4", bucket_factory=FakeBucket)
    assert moved.status_code == 302 and moved.headers["location"] == "mem://media/video_uploads/" + "a" * 32 + ".mp4"
    missing = os.path.join(os.path.dirname(path), "e" * 32 + ".mp4")
    assert media_store.response(db, missing, bucket_factory=FakeBucket) is None


def test_a_reader_gets_the_file_back_and_the_next_run_clears_it_again(db):
    path = _file(db, "a" * 32 + ".mp4")
    _run(db)
    assert media_store.ensure_local(db, path, bucket_factory=FakeBucket)
    assert open(path, "rb").read() == b"video-bytes" * 300
    os.utime(path, (OLD, OLD))
    assert _run(db)["removed"] == 1 and not os.path.exists(path)


def test_one_run_sends_a_limited_amount(db):
    _file(db, "a" * 32 + ".mp4", data=b"x" * 5000)
    _file(db, "b" * 32 + ".mp4", data=b"y" * 5000)
    first = _run(db, budget=6000)
    assert first["moved"] == 1
    assert _run(db, budget=6000)["moved"] == 1


def test_only_listed_folders_move(db, tmp_path):
    os.makedirs(tmp_path / "photo_videos")
    other = tmp_path / "photo_videos" / ("a" * 32 + ".mp4")
    other.write_bytes(b"z" * 100)
    os.utime(other, (OLD, OLD))
    _run(db)
    assert other.exists() and FakeBucket.store == {}
    assert media_store.status(db)["on_disk"]["photo_videos"]["files"] == 1
