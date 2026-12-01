"""Nightly off-server backup + WAL (owner 2026-12-01)."""
import sqlite3
from datetime import datetime, timedelta, timezone

import pytest

from app.database.database import Database
from app.services import auto_backup, db_backup

PASS = "a-long-test-passphrase-123"
IST = auto_backup.IST


class FakeBucket:
    store: dict = {}

    def __init__(self) -> None:
        pass

    def put(self, key, path):
        FakeBucket.store[key] = path.read_bytes()

    def keys(self):
        return list(FakeBucket.store)

    def delete(self, key):
        FakeBucket.store.pop(key, None)


@pytest.fixture()
def db(tmp_path, monkeypatch):
    path = tmp_path / "live.db"
    conn = sqlite3.connect(path)
    conn.execute("CREATE TABLE things (id INTEGER PRIMARY KEY, name TEXT)")
    conn.executemany("INSERT INTO things (name) VALUES (?)", [("a",), ("b",), ("c",)])
    conn.commit()
    conn.close()
    monkeypatch.setenv("ASKODOX_BACKUP_WORKDIR", str(tmp_path / "work"))
    for name in ("ASKODOX_BACKUP_PASSPHRASE", "ASKODOX_BACKUP_BUCKET", "ASKODOX_BACKUP_ENDPOINT",
                 "ASKODOX_BACKUP_ACCESS_KEY_ID", "ASKODOX_BACKUP_SECRET_ACCESS_KEY", "BUCKET", "ENDPOINT",
                 "ACCESS_KEY_ID", "SECRET_ACCESS_KEY"):
        monkeypatch.delenv(name, raising=False)
    FakeBucket.store = {}
    return str(path)


def _configure(monkeypatch, railway_names=False):
    monkeypatch.setenv("ASKODOX_BACKUP_PASSPHRASE", PASS)
    names = ("BUCKET", "ENDPOINT", "ACCESS_KEY_ID", "SECRET_ACCESS_KEY") if railway_names else (
        "ASKODOX_BACKUP_BUCKET", "ASKODOX_BACKUP_ENDPOINT", "ASKODOX_BACKUP_ACCESS_KEY_ID",
        "ASKODOX_BACKUP_SECRET_ACCESS_KEY")
    for name in names:
        monkeypatch.setenv(name, "x")


def _at(hour, day=10):
    return datetime(2026, 12, day, hour, 30, tzinfo=IST)


def test_without_setup_nothing_happens_and_nothing_breaks(db):
    result = auto_backup.run(db, now=_at(3), bucket_factory=FakeBucket)
    assert result["skipped"] == "not_configured"
    assert result["config"]["ready"] is False and FakeBucket.store == {}


def test_short_passphrase_is_not_ready(db, monkeypatch):
    _configure(monkeypatch)
    monkeypatch.setenv("ASKODOX_BACKUP_PASSPHRASE", "short")
    assert auto_backup.config()["ready"] is False


def test_railway_bucket_variable_names_are_read(db, monkeypatch):
    _configure(monkeypatch, railway_names=True)
    assert auto_backup.config()["ready"] is True


def test_runs_once_a_day_after_2am_and_the_copy_opens_with_the_passphrase(db, monkeypatch, tmp_path):
    _configure(monkeypatch)
    assert auto_backup.run(db, now=_at(1), bucket_factory=FakeBucket)["skipped"] == "not_due"
    row = auto_backup.run(db, now=_at(3), bucket_factory=FakeBucket)
    assert row["status"] == "ok" and row["table_count"] >= 1 and row["row_total"] >= 3
    assert auto_backup.run(db, now=_at(5), bucket_factory=FakeBucket)["skipped"] == "not_due"
    (key, blob), = FakeBucket.store.items()
    assert key.startswith("askodox-db/2026-12-10/")
    enc, out = tmp_path / "copy.enc", tmp_path / "restored.db"
    enc.write_bytes(blob)
    db_backup.decrypt_file(enc, out, PASS)
    assert sqlite3.connect(out).execute("SELECT COUNT(*) FROM things").fetchone()[0] == 3
    # No plain copy is left behind on the server.
    assert not [p for p in (tmp_path / "work").iterdir() if p.name.startswith("auto-") or p.suffix == ".enc"]


def test_copies_older_than_keep_days_are_removed_others_kept(db, monkeypatch):
    _configure(monkeypatch)
    old = (_at(3) - timedelta(days=auto_backup.KEEP_DAYS + 1)).strftime("%Y-%m-%d")
    recent = (_at(3) - timedelta(days=2)).strftime("%Y-%m-%d")
    FakeBucket.store = {f"askodox-db/{old}/x.enc": b"1", f"askodox-db/{recent}/y.enc": b"2",
                        "askodox-db/notes.txt": b"3"}
    row = auto_backup.run(db, now=_at(3), bucket_factory=FakeBucket)
    assert row["removed"] == 1
    assert f"askodox-db/{old}/x.enc" not in FakeBucket.store
    assert f"askodox-db/{recent}/y.enc" in FakeBucket.store and "askodox-db/notes.txt" in FakeBucket.store


def test_upload_failure_is_recorded_and_retried_next_run(db, monkeypatch):
    _configure(monkeypatch)

    class Broken(FakeBucket):
        def put(self, key, path):
            raise ConnectionError("no network")

    row = auto_backup.run(db, now=_at(3), bucket_factory=Broken)
    assert row["status"] == "failed" and row["error"] == "ConnectionError"
    assert auto_backup.run(db, now=_at(4), bucket_factory=FakeBucket)["status"] == "ok"
    status = auto_backup.status(db)
    assert status["last_ok"]["status"] == "ok" and len(status["recent"]) == 2


def test_status_never_shows_secret_values(db, monkeypatch):
    _configure(monkeypatch)
    text = str(auto_backup.status(db))
    assert PASS not in text


def test_database_runs_in_wal_mode(tmp_path):
    database = Database(str(tmp_path / "wal.db"))
    assert database.connection.execute("PRAGMA journal_mode").fetchone()[0].lower() == "wal"
    other = sqlite3.connect(tmp_path / "wal.db")
    assert other.execute("PRAGMA journal_mode").fetchone()[0].lower() == "wal"


def test_nightly_job_is_registered():
    from app.services.periodic_jobs import default_jobs

    assert "db_backup" in [name for name, _, _ in default_jobs()]
