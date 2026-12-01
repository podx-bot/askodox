"""Automatic nightly database backup, kept OFF the server (owner 2026-12-01: "Ok" to step 1 after the database video).

Why: ASKODOX keeps everything in one SQLite file on the Railway disk. If that disk is lost, the data is lost.
This job takes ONE verified, encrypted copy a day and puts it in an S3-compatible bucket (Railway bucket,
Cloudflare R2, AWS S3 ...), so the data lives in two places.

Flow per run (re-uses the checked pieces of ``db_backup``):
snapshot (read-only) -> integrity_check -> encrypt (AES-256-GCM, passphrase) -> decrypt into a separate file
-> must match row counts + SHA-256 -> upload -> delete local copies -> remove copies older than KEEP_DAYS.

Needs (all env, never in the database, never logged):
  ASKODOX_BACKUP_PASSPHRASE      at least 16 characters; WITHOUT IT A BACKUP CANNOT BE OPENED -- keep it safe.
  bucket: ASKODOX_BACKUP_BUCKET / _ENDPOINT / _ACCESS_KEY_ID / _SECRET_ACCESS_KEY / _REGION
          (Railway bucket names BUCKET / ENDPOINT / ACCESS_KEY_ID / SECRET_ACCESS_KEY / REGION are read too).
Missing setup = the job does nothing and says ``not_configured`` (status card + log line), never fails the app.
"""
from __future__ import annotations

import logging
import os
import sqlite3
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional

from app.services import db_backup

log = logging.getLogger("askodox.auto_backup")

IST = timezone(timedelta(hours=5, minutes=30))
RUN_FROM_HOUR = 2          # India time: the first run after 02:00 each day (quiet hours)
KEEP_DAYS = 30             # copies older than this are removed from the bucket
PREFIX = "askodox-db/"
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
    """Tiny S3 client (boto3). Only put / list / delete under PREFIX."""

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


def _table(db_path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db_path, timeout=10)
    conn.row_factory = sqlite3.Row
    conn.execute("""CREATE TABLE IF NOT EXISTS db_auto_backups (
        day TEXT NOT NULL, at TEXT NOT NULL, status TEXT NOT NULL, object_key TEXT, encrypted_bytes INTEGER,
        table_count INTEGER, row_total INTEGER, removed INTEGER, error TEXT)""")
    return conn


def _record(db_path: str, row: Dict[str, Any]) -> None:
    with _table(db_path) as conn:
        conn.execute("INSERT INTO db_auto_backups (day, at, status, object_key, encrypted_bytes, table_count, row_total,"
                     " removed, error) VALUES (?,?,?,?,?,?,?,?,?)",
                     (row["day"], row["at"], row["status"], row.get("object_key"), row.get("encrypted_bytes"),
                      row.get("table_count"), row.get("row_total"), row.get("removed"), row.get("error")))


def status(db_path: str, *, limit: int = 10) -> Dict[str, Any]:
    with _table(db_path) as conn:
        rows = [dict(r) for r in conn.execute("SELECT * FROM db_auto_backups ORDER BY at DESC LIMIT ?", (limit,))]
    last_ok = next((r for r in rows if r["status"] == "ok"), None)
    return {"config": config(), "last_ok": last_ok, "recent": rows, "keep_days": KEEP_DAYS}


def _done_today(db_path: str, day: str) -> bool:
    with _table(db_path) as conn:
        return conn.execute("SELECT 1 FROM db_auto_backups WHERE day = ? AND status = 'ok'", (day,)).fetchone() is not None


def _old_keys(keys: List[str], today: datetime) -> List[str]:
    """Keys whose date (askodox-db/YYYY-MM-DD/...) is older than KEEP_DAYS. Unknown shapes are never touched."""
    cutoff = (today - timedelta(days=KEEP_DAYS)).strftime("%Y-%m-%d")
    out = []
    for key in keys:
        parts = key[len(PREFIX):].split("/", 1)
        if len(parts) == 2 and len(parts[0]) == 10 and parts[0][4] == "-" and parts[0] < cutoff:
            out.append(key)
    return out


def run(db_path: str, *, now: Optional[datetime] = None, bucket_factory: Callable[[], Any] = Bucket,
        force: bool = False) -> Dict[str, Any]:
    """One nightly run. Safe to call every hour: it acts once per India day after RUN_FROM_HOUR."""
    now = (now or datetime.now(timezone.utc)).astimezone(IST)
    day = now.strftime("%Y-%m-%d")
    cfg = config()
    if not cfg["ready"]:
        return {"skipped": "not_configured", "config": cfg}
    if not force and (now.hour < RUN_FROM_HOUR or _done_today(db_path, day)):
        return {"skipped": "not_due"}
    work = db_backup._workdir()
    stamp = now.strftime("%Y%m%dT%H%M%S")
    snap, restored = work / f"auto-{stamp}.snapshot.db", work / f"auto-{stamp}.restore-test.db"
    encrypted = work / f"askodox-db-{stamp}.sqlite.enc"
    row: Dict[str, Any] = {"day": day, "at": now.isoformat(timespec="seconds"), "status": "failed"}
    started = time.monotonic()
    try:
        db_backup.snapshot(db_path, snap)
        source = db_backup.inspect(snap)
        if source["integrity"] != "ok":
            raise db_backup.BackupError("snapshot integrity check failed")
        db_backup.encrypt_file(snap, encrypted, os.environ["ASKODOX_BACKUP_PASSPHRASE"])
        db_backup.decrypt_file(encrypted, restored, os.environ["ASKODOX_BACKUP_PASSPHRASE"])
        back = db_backup.inspect(restored)
        if back["integrity"] != "ok" or back["tables"] != source["tables"] or \
                db_backup.sha256(restored) != db_backup.sha256(snap):
            raise db_backup.BackupError("restore test did not match")
        bucket = bucket_factory()
        key = f"{PREFIX}{day}/{encrypted.name}"
        bucket.put(key, encrypted)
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
    print(f"ASKODOX DB BACKUP status={row['status']} day={day} bytes={row.get('encrypted_bytes')} "
          f"tables={row.get('table_count')} removed={row.get('removed')} error={row.get('error')} "
          f"ms={int((time.monotonic() - started) * 1000)}", flush=True)
    return row
