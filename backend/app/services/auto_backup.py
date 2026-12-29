"""Automatic database backup, kept OFF the server (owner 2026-12-01: "Ok" to step 1 after the database video).

Why: ASKODOX keeps everything in one SQLite file on the Railway disk. If that disk is lost, the data is lost.
This job puts verified, encrypted copies in an S3-compatible bucket (Railway bucket, Cloudflare R2, AWS S3 ...), so the
data lives in two places. Three kinds (full audit 2026-12-28: a bill made in the evening lay in one place until the night):
* ``night``   one a day, after 02:00, kept KEEP_DAYS;
* ``extra``   when the newest good copy is EXTRA_HOURS old, kept EXTRA_KEEP_DAYS;
* ``before``  at the first start of a new version, taken before it can change a table (``before_start``, serve.py), kept
  as long as an extra one.

Flow per run (re-uses the checked pieces of ``db_backup``):
snapshot (read-only) -> integrity_check -> pack + encrypt (AES-256-GCM, passphrase) -> decrypt into a separate file
-> must match row counts + SHA-256 -> upload -> the bucket must hold every byte -> delete local copies -> remove old copies.
Once a week the copy in the bucket itself is fetched back and opened. How to restore: docs/DATABASE_BACKUP.md.

Needs (all env, never in the database, never logged):
  ASKODOX_BACKUP_PASSPHRASE      at least 16 characters; WITHOUT IT A BACKUP CANNOT BE OPENED -- keep it safe.
  bucket: ASKODOX_BACKUP_BUCKET / _ENDPOINT / _ACCESS_KEY_ID / _SECRET_ACCESS_KEY / _REGION
          (Railway bucket names BUCKET / ENDPOINT / ACCESS_KEY_ID / SECRET_ACCESS_KEY / REGION are read too).
Missing setup = the job does nothing and says ``not_configured`` (status card + log line), never fails the app.
"""
from __future__ import annotations

import logging
import os
import shutil
import sqlite3
import sys
import threading
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional

from app.database.columns import add_columns
from app.services import db_backup

log = logging.getLogger("askodox.auto_backup")

IST = timezone(timedelta(hours=5, minutes=30))
RUN_FROM_HOUR = 2          # India time: the first run after 02:00 each day (quiet hours)
KEEP_DAYS = 30             # copies older than this are removed from the bucket
EXTRA_HOURS = 6            # the newest good copy is never older than this (plus the half hour between two looks)
EXTRA_KEEP_DAYS = 2        # the copies between two nights, and before a new version
OPEN_AGAIN_DAYS = 7        # how often the copy in the bucket is fetched back and opened
LINK_SECONDS = 300
PREFIX = "askodox-db/"
COLUMNS = (("db_auto_backups", "kind", "TEXT NOT NULL DEFAULT 'night'"), ("db_auto_backups", "opened_at", "TEXT"))
_ALIASES = {
    "bucket": ("ASKODOX_BACKUP_BUCKET", "BUCKET"),
    "endpoint": ("ASKODOX_BACKUP_ENDPOINT", "ENDPOINT"),
    "access_key": ("ASKODOX_BACKUP_ACCESS_KEY_ID", "ACCESS_KEY_ID"),
    "secret_key": ("ASKODOX_BACKUP_SECRET_ACCESS_KEY", "SECRET_ACCESS_KEY"),
    "region": ("ASKODOX_BACKUP_REGION", "REGION"),
}


def _env(name: str) -> str:
    for key in _ALIASES[name]:
        value = (os.getenv(key) or "").strip()
        if value:
            return value
    return ""


def config() -> Dict[str, Any]:
    """What is set (True / False only -- never the values)."""
    passphrase = os.getenv("ASKODOX_BACKUP_PASSPHRASE") or ""
    have = {name: bool(_env(name)) for name in ("bucket", "endpoint", "access_key", "secret_key")}
    return {"passphrase": len(passphrase) >= db_backup.MIN_PASSPHRASE, **have,
            "ready": len(passphrase) >= db_backup.MIN_PASSPHRASE and all(have.values())}


class Bucket:
    """Tiny S3 client (boto3). Put / list / delete under PREFIX; size, fetching back and links are the media store's."""

    def __init__(self) -> None:
        import boto3  # imported here: the app starts even if the package is missing

        self.name = _env("bucket")
        self.client = boto3.client("s3", endpoint_url=_env("endpoint") or None, region_name=_env("region") or "auto",
                                   aws_access_key_id=_env("access_key"), aws_secret_access_key=_env("secret_key"))

    def put(self, key: str, path: Path) -> None:
        self.client.upload_file(str(path), self.name, key)

    def keys(self) -> List[str]:
        out: List[str] = []
        for page in self.client.get_paginator("list_objects_v2").paginate(Bucket=self.name, Prefix=PREFIX):
            out.extend(item["Key"] for item in page.get("Contents", []) or [])
        return out

    def delete(self, key: str) -> None:
        self.client.delete_object(Bucket=self.name, Key=key)

    @staticmethod
    def _files() -> Any:
        from app.services.media_store import Bucket as Files  # imported here: media_store reads this module's settings

        return Files()

    def size(self, key: str) -> Optional[int]:
        return self._files().size(key)

    def get_to(self, key: str, path: Path) -> None:
        self._files().get_to(key, str(path))

    def link(self, key: str) -> str:
        return self._files().link(key, "application/octet-stream", key.rsplit("/", 1)[-1], LINK_SECONDS)


def _table(db_path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db_path, timeout=10)
    conn.row_factory = sqlite3.Row
    conn.execute("""CREATE TABLE IF NOT EXISTS db_auto_backups (
        day TEXT NOT NULL, at TEXT NOT NULL, status TEXT NOT NULL, object_key TEXT, encrypted_bytes INTEGER,
        table_count INTEGER, row_total INTEGER, removed INTEGER, error TEXT)""")
    add_columns(conn, COLUMNS)
    return conn


def _record(db_path: str, row: Dict[str, Any]) -> None:
    with _table(db_path) as conn:
        conn.execute("INSERT INTO db_auto_backups (day, at, status, object_key, encrypted_bytes, table_count, row_total,"
                     " removed, error, kind, opened_at) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                     (row["day"], row["at"], row["status"], row.get("object_key"), row.get("encrypted_bytes"),
                      row.get("table_count"), row.get("row_total"), row.get("removed"), row.get("error"),
                      row.get("kind") or "night", row.get("opened_at")))


def status(db_path: str, *, limit: int = 10) -> Dict[str, Any]:
    with _table(db_path) as conn:
        rows = [dict(r) for r in conn.execute("SELECT * FROM db_auto_backups ORDER BY at DESC LIMIT ?", (limit,))]
        # Asked for itself: after ten failures (five hours) it was not among the newest rows, and the owner read "not one copy".
        good = conn.execute("SELECT * FROM db_auto_backups WHERE status = 'ok' ORDER BY at DESC LIMIT 1").fetchone()
    return {"config": config(), "last_ok": dict(good) if good else None, "recent": rows, "keep_days": KEEP_DAYS,
            "opened_again_at": _opened_again(db_path)}


def _opened_again(db_path: str) -> str:
    with _table(db_path) as conn:
        return str(conn.execute("SELECT MAX(opened_at) FROM db_auto_backups").fetchone()[0] or "")


def _due(db_path: str, now: datetime) -> str:
    """'night', 'extra' or '' (nothing to do)."""
    with _table(db_path) as conn:
        night = conn.execute("SELECT 1 FROM db_auto_backups WHERE day = ? AND status = 'ok' AND kind = 'night'",
                             (now.strftime("%Y-%m-%d"),)).fetchone()
        last = conn.execute("SELECT MAX(at) FROM db_auto_backups WHERE status = 'ok'").fetchone()[0]
    if now.hour >= RUN_FROM_HOUR and not night:
        return "night"
    if last and now - datetime.fromisoformat(last) >= timedelta(hours=EXTRA_HOURS):
        return "extra"
    return ""


def _old_keys(keys: List[str], today: datetime) -> List[str]:
    """Keys whose date (askodox-db/YYYY-MM-DD/...) is over: nightly copies after KEEP_DAYS, the ones in between
    (``extra-`` / ``before-``) after EXTRA_KEEP_DAYS. Unknown shapes are never touched."""
    night, between = ((today - timedelta(days=d)).strftime("%Y-%m-%d") for d in (KEEP_DAYS, EXTRA_KEEP_DAYS))
    out = []
    for key in keys:
        parts = key[len(PREFIX):].split("/", 1)
        if len(parts) == 2 and len(parts[0]) == 10 and parts[0][4] == "-" and \
                parts[0] < (between if parts[1].startswith(("extra-", "before-")) else night):
            out.append(key)
    return out


def _sweep(work: Path) -> None:
    """Copies a stopped run left behind (an open copy of the database must not lie around)."""
    for path in work.glob("*"):
        try:
            if path.name.startswith(("auto-", "extra-", "before-", "askodox-db-", "again-")) and time.time() - path.stat().st_mtime > 7200:
                db_backup._unlink(path)
        except OSError:
            pass


def _open_again(bucket: Any, key: str, work: Path, want: Dict[str, Any]) -> bool:
    """The copy as it lies in the bucket: fetched back, opened, counted."""
    fetched, opened = work / f"again-{Path(key).name}", work / f"again-{Path(key).name}.db"
    try:
        bucket.get_to(key, fetched)
        db_backup.decrypt_file(fetched, opened, os.environ["ASKODOX_BACKUP_PASSPHRASE"])
        found = db_backup.inspect(opened)
        return found["integrity"] == "ok" and found["tables"] == want
    finally:
        db_backup._unlink(fetched)
        db_backup._unlink(opened)


def run(db_path: str, *, now: Optional[datetime] = None, bucket_factory: Callable[[], Any] = Bucket,
        force: bool = False, taken: Optional[Path] = None) -> Dict[str, Any]:
    """One copy, when one is due (see the three kinds above). Safe to call every half hour. ``taken`` = the database as it
    was set aside before a new version started (``before_start``)."""
    now = (now or datetime.now(timezone.utc)).astimezone(IST)
    day = now.strftime("%Y-%m-%d")
    cfg = config()
    if not cfg["ready"]:
        return {"skipped": "not_configured", "config": cfg}
    kind = "before" if taken is not None else _due(db_path, now)
    if not kind and not force:
        return {"skipped": "not_due"}
    kind = kind or "extra"
    work = db_backup._workdir()
    _sweep(work)
    stamp = now.strftime("%Y%m%dT%H%M%S")
    snap, restored = taken or work / f"auto-{stamp}.snapshot.db", work / f"auto-{stamp}.restore-test.db"
    encrypted = work / f"{'' if kind == 'night' else kind + '-'}askodox-db-{stamp}.sqlite.enc"
    row: Dict[str, Any] = {"day": day, "at": now.isoformat(timespec="seconds"), "status": "failed", "kind": kind}
    started = time.monotonic()
    try:
        if shutil.disk_usage(work).free < os.path.getsize(db_path) * db_backup.DISK_FACTOR:
            raise db_backup.BackupError("not enough free temporary disk space")
        if taken is None:
            db_backup.snapshot(db_path, snap)
        source = db_backup.inspect(snap)
        if source["integrity"] != "ok":
            raise db_backup.BackupError("snapshot integrity check failed")
        fingerprint = db_backup.sha256(snap)
        db_backup.encrypt_file(snap, encrypted, os.environ["ASKODOX_BACKUP_PASSPHRASE"])
        db_backup._unlink(snap)  # its fingerprint is enough from here on; the disk needs the room
        db_backup.decrypt_file(encrypted, restored, os.environ["ASKODOX_BACKUP_PASSPHRASE"])
        back = db_backup.inspect(restored)
        if back["integrity"] != "ok" or back["tables"] != source["tables"] or db_backup.sha256(restored) != fingerprint:
            raise db_backup.BackupError("restore test did not match")
        db_backup._unlink(restored)
        bucket = bucket_factory()
        key = f"{PREFIX}{day}/{encrypted.name}"
        bucket.put(key, encrypted)
        if hasattr(bucket, "size") and bucket.size(key) != encrypted.stat().st_size:
            raise db_backup.BackupError("the bucket does not hold the whole copy")
        if kind == "night" and hasattr(bucket, "get_to") and _opened_again(db_path) < (now - timedelta(days=OPEN_AGAIN_DAYS)).isoformat():
            if not _open_again(bucket, key, work, source["tables"]):
                raise db_backup.BackupError("the copy in the bucket does not open")
            row["opened_at"] = now.isoformat(timespec="seconds")
        removed = 0
        for old in _old_keys(bucket.keys(), now):
            bucket.delete(old)
            removed += 1
        row.update(status="ok", object_key=key, encrypted_bytes=encrypted.stat().st_size,
                   table_count=len(source["tables"]), row_total=sum(source["tables"].values()), removed=removed)
    except Exception as error:  # never echo paths, keys or the passphrase
        row["error"] = str(error)[:200] if isinstance(error, db_backup.BackupError) else type(error).__name__
    finally:
        for path in (snap, restored, encrypted):
            db_backup._unlink(path)
    _record(db_path, row)
    print(f"ASKODOX DB BACKUP status={row['status']} kind={kind} day={day} bytes={row.get('encrypted_bytes')} "
          f"tables={row.get('table_count')} removed={row.get('removed')} error={row.get('error')} "
          f"ms={int((time.monotonic() - started) * 1000)}", flush=True)
    return row


_running = threading.Lock()


def run_soon(db_path: str) -> Dict[str, Any]:
    """From the periodic jobs: packing and sending take seconds, so they never hold up the orders and reminders."""
    if not _running.acquire(blocking=False):
        return {"skipped": "running"}

    def work() -> None:
        try:
            run(db_path)
        except Exception as error:  # noqa: BLE001 - said in the log; the next look tries again, the alert tells the owner
            print(f"ASKODOX DB BACKUP stopped error={type(error).__name__}", flush=True)
        finally:
            _running.release()

    threading.Thread(target=work, name="db-backup", daemon=True).start()
    return {"started": True}


def copies(bucket_factory: Callable[[], Any] = Bucket) -> List[str]:
    """The copies in the bucket, newest first."""
    return sorted((k for k in bucket_factory().keys() if k.endswith(".enc")), key=lambda k: k.rsplit("-", 1)[-1], reverse=True)


# ------------------------------------------------------------------------------------ before the server itself starts --
# before_start.py (from serve.py) runs this file once, before any table is touched:
#   python -m app.services.auto_backup before-start
# It answers "ready" as soon as the server may start and goes on with sending in its own process.

VERSION_MARK, YOUNG_S = "backup_before_version", 3600
RESTORE_ENV = "ASKODOX_RESTORE_COPY"


def _version_seen(db_path: str) -> tuple:
    """(the version that started last, seconds since the newest good copy)."""
    with _table(db_path) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS tidy_marks (name TEXT PRIMARY KEY, value TEXT NOT NULL)")
        mark = conn.execute("SELECT value FROM tidy_marks WHERE name = ?", (VERSION_MARK,)).fetchone()
        last = conn.execute("SELECT MAX(at) FROM db_auto_backups WHERE status = 'ok'").fetchone()[0]
    age = (datetime.now(timezone.utc) - datetime.fromisoformat(last)).total_seconds() if last else 1e12
    return (mark[0] if mark else ""), age


def set_aside(db_path: str, version: str) -> Optional[Path]:
    """A new version starts: the database as it is now, before that version changes a table. None = nothing to do (the same
    version again, no backup set up, or a copy younger than an hour)."""
    if not version or not config()["ready"] or not os.path.isfile(db_path):
        return None
    seen, age = _version_seen(db_path)
    if seen == version:
        return None
    work = db_backup._workdir()
    _sweep(work)
    taken = None
    if age > YOUNG_S and shutil.disk_usage(work).free > os.path.getsize(db_path) * db_backup.DISK_FACTOR:
        taken = work / f"before-{time.strftime('%Y%m%dT%H%M%S')}.snapshot.db"
        db_backup.snapshot(db_path, taken)
    with sqlite3.connect(db_path, timeout=10) as conn:
        conn.execute("INSERT OR REPLACE INTO tidy_marks VALUES (?, ?)", (VERSION_MARK, version))
    return taken


def restore_wished(db_path: str, *, bucket_factory: Callable[[], Any] = Bucket) -> str:
    """The way back without a terminal: the owner sets ASKODOX_RESTORE_COPY to the name of a copy (or ``newest``) and
    restarts. The copy is fetched, opened and checked first; only then it takes the place of the database, and what was
    there stays beside it as ``<database>.before-restore-<time>``. One name is restored once, however often it restarts."""
    wish = (os.getenv(RESTORE_ENV) or "").strip()
    note = Path(f"{db_path}.restored")
    if not wish:
        note.unlink(missing_ok=True)  # the variable was removed: the same word may be used again another time
    if not wish or not config()["ready"] or (note.exists() and note.read_text().strip() == wish):
        return ""
    bucket = bucket_factory()
    names = copies(lambda: bucket)
    key = names[0] if wish == "newest" and names else next((k for k in names if k == wish or k.endswith("/" + wish)), "")
    if not key:
        return "no such copy"
    fetched, incoming = db_backup._workdir() / "again-restore.enc", Path(f"{db_path}.incoming")
    try:
        bucket.get_to(key, fetched)
        db_backup.decrypt_file(fetched, incoming, os.environ["ASKODOX_BACKUP_PASSPHRASE"])
        if db_backup.inspect(incoming)["integrity"] != "ok":
            return "the copy is damaged"
        _swap(db_path, incoming)
        note.write_text(wish)
        return f"restored {key.rsplit('/', 1)[-1]}"
    finally:
        db_backup._unlink(fetched)
        db_backup._unlink(incoming)


def _swap(db_path: str, incoming: Path) -> None:
    """The old file gets a second name first, then the new one takes its place in one step: cut off at any moment, there is a
    whole database under the usual name."""
    aside = f"{db_path}.before-restore-{time.strftime('%Y%m%dT%H%M%S')}"
    if os.path.exists(db_path):
        try:  # what is still in the write-ahead file goes into the old database itself
            with sqlite3.connect(f"file:{db_path}?mode=rw", uri=True, timeout=5) as old:
                old.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        except sqlite3.Error:
            pass  # damaged: its parts are kept side by side
        try:
            os.link(db_path, aside)
        except OSError:
            shutil.copyfile(db_path, aside)
    for end in ("-wal", "-shm"):
        if os.path.exists(db_path + end):
            os.replace(db_path + end, aside + end)
    os.replace(incoming, db_path)


def before_start(db_path: str) -> None:
    taken = None
    for step in ("restore", "copy"):
        try:
            if step == "restore":
                said = restore_wished(db_path)
                if said:
                    print(f"ASKODOX DB RESTORE {said}", flush=True)
            else:
                taken = set_aside(db_path, (os.getenv("RAILWAY_GIT_COMMIT_SHA") or "").strip())
        except Exception as error:  # noqa: BLE001 - whatever happens here, the server starts
            print(f"ASKODOX DB {step.upper()} before start failed error={type(error).__name__}", flush=True)
    print("ready", flush=True)
    if taken is not None:
        run(db_path, taken=taken)


if __name__ == "__main__" and sys.argv[1:] == ["before-start"]:
    from app.core.settings import _database_path

    before_start(_database_path())
