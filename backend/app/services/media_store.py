"""Videos live in the off-server bucket, not on the server disk (owner 2026-12-19: "అవును" to moving videos).

Why: the Railway volume is 2 GB and holds the database. Videos grew there since October. The bucket has no such
ceiling, and a video kept there survives a lost volume.

How (one place, so every page that saves a video needs no change):
- Saving stays as it was: a video is first written to its folder on the volume (FOLDERS).
- Job ``media_store`` (every 5 min) copies each video file older than MIN_AGE_S to the bucket under
  ``media/<folder>/<name>``, then CHECKS it opens: the bucket's size must match and a signed link must give back
  the same first and last bytes as the file on disk. Only then is the disk copy removed. A failed check keeps the
  disk copy and tries again on the next run.
- Showing: ``response()`` gives the disk file when it is there, else a redirect to a short-lived signed bucket link
  (Range / seeking works there too), else None (the caller answers 404 as before). Old links keep working.
- Code that READS a video (study, auto edit, YouTube upload, watermark) calls ``ensure_local()`` first: the file is
  fetched back to its place; the job removes that copy again after MIN_AGE_S.

- The item photos our staff add (COPY_FOLDERS) stay on the disk and are COPIED to the bucket: they are in no other copy.
  When the disk was lost, ``ensure_local`` fetches one back the first time somebody looks at it (full audit 2026-12-28).
- A video that a person took off (or whose account is deleted) is marked with ``mark_forgotten`` in the same step;
  ``forget_marked`` removes the disk file at once and the bucket copy with the next run, again and again until it is gone
  (full audit 2026-12-28).

A new video folder = one name in FOLDERS + its show / read places use ``response()`` / ``ensure_local()``.
Bucket = the same Railway bucket as the nightly backup (``auto_backup`` variables), its own prefix ``media/``.
Nothing set = the job says ``not_configured`` and every video stays on the disk as before.
"""
from __future__ import annotations

import logging
import os
import re
import sqlite3
import threading
import time
import uuid
from contextlib import closing
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional

from app.database.columns import add_columns
from app.services import auto_backup

log = logging.getLogger("askodox.media_store")

FOLDERS = ("video_uploads", "own_pet_videos", "item_reels", "item_turns")  # folders next to the database whose videos move to the bucket
VIDEO_EXTS = (".mp4", ".webm", ".mov", ".m4v", ".3gp")
PICTURE_FOLDERS = ("item_turns",)      # the pictures of a thing seen from all sides (turn_view.py): they move like a video
COPY_FOLDERS = ("staff_uploads",)      # stay on the disk, a copy lies in the bucket
_PHOTO = re.compile(r"[0-9a-f]{32}\.(jpg|png|webp)")
OTHER_VIDEO_FOLDERS = ("photo_videos", "answer_pictures/kept")  # only counted in the status
PREFIX = "media/"
MIN_AGE_S = 1800                      # younger files may still be written / watermarked / edited
HURRY_AGE_S = 300                     # when the disk gets full: files a few minutes old go too, as many as there are
LINK_SECONDS = 6 * 3600               # signed link life (a long video can still be watched to the end)
RUN_BYTES = 60 * 1024 * 1024          # per run, so one run never holds the job loop for long
PROBE = 1024                          # bytes compared at the start and at the end of each file

SCHEMA = """CREATE TABLE IF NOT EXISTS media_offload (
    folder TEXT NOT NULL, name TEXT NOT NULL, object_key TEXT NOT NULL, bytes INTEGER NOT NULL,
    uploaded_at TEXT NOT NULL, checked_at TEXT, local_removed_at TEXT, PRIMARY KEY (folder, name))"""


COLUMNS = (("media_offload", "forget_at", "TEXT"),)


def configured() -> bool:
    return all(auto_backup._env(name) for name in ("bucket", "endpoint", "access_key", "secret_key"))


class Bucket:
    """S3 client for the media prefix: put / head / signed link / range read / get to file."""

    def __init__(self) -> None:
        import boto3
        from botocore.config import Config

        self.name = auto_backup._env("bucket")
        style = (os.getenv("ASKODOX_MEDIA_URL_STYLE") or "virtual").strip().lower()
        self.client = boto3.client(
            "s3", endpoint_url=auto_backup._env("endpoint") or None, region_name=auto_backup._env("region") or "auto",
            aws_access_key_id=auto_backup._env("access_key"), aws_secret_access_key=auto_backup._env("secret_key"),
            config=Config(signature_version="s3v4", s3={"addressing_style": style if style in ("virtual", "path")
                                                        else "virtual"}))

    def put(self, key: str, path: str, content_type: str) -> None:
        self.client.upload_file(path, self.name, key, ExtraArgs={"ContentType": content_type})

    def size(self, key: str) -> Optional[int]:
        try:
            return int(self.client.head_object(Bucket=self.name, Key=key)["ContentLength"])
        except Exception:
            return None

    def link(self, key: str, content_type: str, filename: str = "", seconds: int = LINK_SECONDS) -> str:
        params: Dict[str, Any] = {"Bucket": self.name, "Key": key, "ResponseContentType": content_type}
        if filename:
            params["ResponseContentDisposition"] = f'attachment; filename="{filename}"'
        return self.client.generate_presigned_url("get_object", Params=params, ExpiresIn=seconds)

    def get_to(self, key: str, path: str) -> None:
        self.client.download_file(self.name, key, path)

    def delete(self, key: str) -> None:
        self.client.delete_object(Bucket=self.name, Key=key)  # a key that is not there is no error


_bucket: Optional[Bucket] = None
_reported = False  # the first run after a start always writes its log line (what is on the disk / in the bucket)


def _default_bucket() -> Bucket:
    global _bucket
    if _bucket is None:
        _bucket = Bucket()
    return _bucket


def _base(database_path: str) -> str:
    return os.path.dirname(os.path.abspath(str(database_path)))


def _connect(database_path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(database_path, timeout=10)
    conn.row_factory = sqlite3.Row
    conn.execute(SCHEMA)
    add_columns(conn, COLUMNS)
    return conn


def content_type(name: str) -> str:
    ext = os.path.splitext(name)[1].lower()
    return {".webm": "video/webm", ".mov": "video/quicktime", ".3gp": "video/3gpp", ".jpg": "image/jpeg", ".png": "image/png",
            ".webp": "image/webp"}.get(ext, "video/mp4")


def _moves(folder: str, name: str) -> bool:
    """Does this file go to the bucket and leave the disk?"""
    low = name.lower()
    return low.endswith(VIDEO_EXTS) or (folder in PICTURE_FOLDERS and low.endswith(".webp"))


def _where(database_path: str, path: str) -> Optional[tuple]:
    """(folder, name) when ``path`` is a video in one of FOLDERS next to the database, else None."""
    full = os.path.abspath(str(path))
    folder, name = os.path.basename(os.path.dirname(full)), os.path.basename(full)
    if folder not in FOLDERS + COPY_FOLDERS or os.path.dirname(os.path.dirname(full)) != _base(database_path):
        return None
    if folder in COPY_FOLDERS:
        return (folder, name) if _PHOTO.fullmatch(name) else None
    if not _moves(folder, name) or ".part" in name or name.startswith("."):
        return None
    return folder, name


def record(database_path: str, path: str) -> Optional[Dict[str, Any]]:
    where = _where(database_path, path)
    if not where:
        return None
    with closing(_connect(database_path)) as conn:
        row = conn.execute("SELECT * FROM media_offload WHERE folder = ? AND name = ? AND checked_at IS NOT NULL AND"
                           " forget_at IS NULL", where).fetchone()
    return dict(row) if row else None


def exists(database_path: str, path: str) -> bool:
    return os.path.exists(path) or record(database_path, path) is not None


def response(database_path: str, path: str, *, media_type: Optional[str] = None,
             headers: Optional[Dict[str, str]] = None, filename: Optional[str] = None,
             bucket_factory: Callable[[], Any] = _default_bucket) -> Any:
    """FileResponse for a file on disk, a redirect to the bucket for a moved video, else None (= 404)."""
    from fastapi.responses import FileResponse, RedirectResponse

    if os.path.exists(path):
        kwargs: Dict[str, Any] = {"headers": headers or {}}
        if media_type:
            kwargs["media_type"] = media_type
        if filename:
            kwargs["filename"] = filename
        return FileResponse(path, **kwargs)
    row = record(database_path, path)
    if not row:
        return None
    try:
        url = bucket_factory().link(row["object_key"], media_type or content_type(row["name"]), filename or "")
    except Exception as error:
        print(f"ASKODOX MEDIA STORE link failed name={row['name']} error={type(error).__name__}", flush=True)
        return None
    return RedirectResponse(url, status_code=302, headers={"Cache-Control": "private, max-age=300",
                                                           "X-Content-Type-Options": "nosniff"})


def ensure_local(database_path: str, path: str, *, bucket_factory: Callable[[], Any] = _default_bucket) -> bool:
    """Make sure a video is on the disk before it is read (fetched back from the bucket when it was moved)."""
    if os.path.exists(path):
        return True
    row = record(database_path, path)
    if not row:
        return False
    tmp = f"{path}.part-{uuid.uuid4().hex[:8]}"
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        bucket_factory().get_to(row["object_key"], tmp)
        if os.path.getsize(tmp) != int(row["bytes"]):
            raise OSError("size")
        os.replace(tmp, path)
        return True
    except Exception as error:
        print(f"ASKODOX MEDIA STORE fetch back failed name={row['name']} error={type(error).__name__}", flush=True)
        _remove(tmp)
        return os.path.exists(path)


def mark_forgotten(conn: sqlite3.Connection, folder: str, name: str) -> None:
    """In the caller's own transaction: this file is to go, here and in the bucket."""
    conn.execute(SCHEMA)
    add_columns(conn, COLUMNS)
    conn.execute("INSERT INTO media_offload (folder, name, object_key, bytes, uploaded_at, forget_at) VALUES (?,?,?,0,'',?)"
                 " ON CONFLICT(folder, name) DO UPDATE SET forget_at = excluded.forget_at",
                 (folder, name, f"{PREFIX}{folder}/{name}", _now()))


def wanted(database_path: str, path: str) -> None:
    """The same file is sent again (somebody uploads the video once more): it stays. Said BEFORE it is written, so a clean-up
    at that very moment cannot take the new file away."""
    folder, name = os.path.basename(os.path.dirname(os.path.abspath(path))), os.path.basename(path)
    with closing(_connect(database_path)) as conn:
        conn.execute("DELETE FROM media_offload WHERE folder = ? AND name = ? AND forget_at IS NOT NULL AND checked_at IS NULL",
                     (folder, name))
        conn.execute("UPDATE media_offload SET forget_at = NULL WHERE folder = ? AND name = ?", (folder, name))
        conn.commit()


def done_once(conn: sqlite3.Connection, name: str) -> bool:
    conn.execute("CREATE TABLE IF NOT EXISTS tidy_marks (name TEXT PRIMARY KEY, value TEXT NOT NULL)")
    return conn.execute("SELECT 1 FROM tidy_marks WHERE name = ?", (name,)).fetchone() is not None


def mark_once(conn: sqlite3.Connection, name: str) -> None:
    conn.execute("INSERT OR REPLACE INTO tidy_marks VALUES (?, ?)", (name, _now()))


def forget_marked(database_path: str, *, bucket: Any = None) -> Dict[str, int]:
    """Removes what is marked: the disk files now; the bucket copies when ``bucket`` is given. A mark goes only when both
    are gone, so a bucket that does not answer is asked again by the next run."""
    disk = away = 0
    with closing(_connect(database_path)) as conn:
        for row in conn.execute("SELECT * FROM media_offload WHERE forget_at IS NOT NULL LIMIT 500").fetchall():
            path = os.path.join(_base(database_path), row["folder"], os.path.basename(row["name"]))
            conn.execute("BEGIN IMMEDIATE")  # the list may be a minute old: somebody may have sent the same file again (``wanted``)
            still = conn.execute("SELECT 1 FROM media_offload WHERE folder = ? AND name = ? AND forget_at IS NOT NULL",
                                 (row["folder"], row["name"])).fetchone()
            if still and os.path.exists(path):
                _remove(path)
                disk += 1
            conn.commit()
            if not still:
                continue
            video = _moves(row["folder"], row["name"])  # other pictures never went to the bucket
            if bucket is not None and video:
                try:
                    bucket.delete(row["object_key"])
                    away += 1
                except Exception as error:  # noqa: BLE001 - next run
                    print(f"ASKODOX MEDIA STORE delete failed name={row['name']} error={type(error).__name__}", flush=True)
                    continue
            if bucket is not None or not video or not (configured() or row["checked_at"]):
                conn.execute("DELETE FROM media_offload WHERE folder = ? AND name = ? AND forget_at = ?",
                             (row["folder"], row["name"], row["forget_at"]))
                conn.commit()
    return {"disk": disk, "bucket": away}


def _remove(path: str) -> None:
    try:
        os.remove(path)
    except OSError:
        pass


def _read(path: str, start: int, length: int) -> bytes:
    with open(path, "rb") as handle:
        handle.seek(start)
        return handle.read(length)


def _fetch_range(url: str, start: int, end: int) -> bytes:
    import httpx

    reply = httpx.get(url, headers={"Range": f"bytes={start}-{end}"}, timeout=30)
    if reply.status_code not in (200, 206):
        raise OSError(f"link answered {reply.status_code}")
    data = reply.content
    return data if reply.status_code == 206 else data[start:end + 1]


def _opens(bucket: Any, key: str, path: str, size: int, fetch: Callable[[str, int, int], bytes]) -> bool:
    """The bucket copy has the same size and the same first / last bytes, read through a signed link."""
    if bucket.size(key) != size:
        return False
    url = bucket.link(key, content_type(path))
    head_n = min(PROBE, size)
    if fetch(url, 0, head_n - 1) != _read(path, 0, head_n):
        return False
    tail_start = max(0, size - PROBE)
    return fetch(url, tail_start, size - 1) == _read(path, tail_start, size - tail_start)


def _now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def _copy_photos(conn: sqlite3.Connection, database_path: str, bucket: Any, budget: int) -> int:
    """New or changed files of COPY_FOLDERS go to the bucket as well; returns the bytes sent."""
    sent = 0
    for folder in COPY_FOLDERS:
        base = os.path.join(_base(database_path), folder)
        have = {r[0]: int(r[1]) for r in conn.execute("SELECT name, bytes FROM media_offload WHERE folder = ?", (folder,))}
        for entry in sorted(os.scandir(base), key=lambda e: e.name) if os.path.isdir(base) else ():
            if not _PHOTO.fullmatch(entry.name):
                continue
            size = entry.stat().st_size
            if have.get(entry.name) == size or not size:
                continue
            if sent and sent + size > budget:
                break  # next run
            key = f"{PREFIX}{folder}/{entry.name}"
            try:
                bucket.put(key, entry.path, content_type(entry.name))
                if bucket.size(key) != size:
                    raise OSError("size")
            except Exception as error:  # noqa: BLE001 - next run
                print(f"ASKODOX MEDIA STORE copy failed name={entry.name[:12]} error={type(error).__name__}", flush=True)
                break
            at = _now()
            conn.execute("INSERT OR REPLACE INTO media_offload (folder, name, object_key, bytes, uploaded_at, checked_at)"
                         " VALUES (?,?,?,?,?,?)", (folder, entry.name, key, size, at, at))
            conn.commit()
            sent += size
    return sent


def run(database_path: str, *, bucket_factory: Callable[[], Any] = _default_bucket,
        fetch: Callable[[str, int, int], bytes] = _fetch_range, clock: Callable[[], float] = time.time,
        budget: int = RUN_BYTES) -> Dict[str, Any]:
    """Move videos older than MIN_AGE_S to the bucket; remove the disk copy only after the bucket copy opens."""
    from app.services import video_files, volume

    min_age = MIN_AGE_S
    if not volume.room_for(database_path):
        min_age, budget = HURRY_AGE_S, 1 << 62
    with closing(_connect(database_path)) as conn:
        video_files.left_behind(conn)
        conn.commit()
    if not configured():
        forget_marked(database_path)
        return {"skipped": "not_configured"}
    bucket = bucket_factory()
    forgotten = forget_marked(database_path, bucket=bucket)
    moved = removed = failed = sent = 0
    errors: List[str] = []
    kinds: List[str] = []
    started = time.monotonic()
    with closing(_connect(database_path)) as conn:
        for folder in FOLDERS:
            base = os.path.join(_base(database_path), folder)
            try:
                names = sorted(os.listdir(base))
            except OSError:
                continue
            for name in names:
                path = os.path.join(base, name)
                if not _where(database_path, path) or not os.path.isfile(path):
                    continue
                try:
                    stat = os.stat(path)
                except OSError:
                    continue
                if clock() - stat.st_mtime < min_age or stat.st_size == 0:
                    continue
                key = f"{PREFIX}{folder}/{name}"
                row = conn.execute("SELECT * FROM media_offload WHERE folder = ? AND name = ?",
                                   (folder, name)).fetchone()
                try:
                    if not (row and int(row["bytes"]) == stat.st_size and bucket.size(key) == stat.st_size):
                        if sent and sent + stat.st_size > budget:
                            continue  # next run
                        bucket.put(key, path, content_type(name))
                        sent += stat.st_size
                        moved += 1
                    if not _opens(bucket, key, path, stat.st_size, fetch):
                        raise OSError("bucket copy did not match")
                    at = _now()
                    conn.execute("INSERT INTO media_offload (folder, name, object_key, bytes, uploaded_at, checked_at,"
                                 " local_removed_at) VALUES (?,?,?,?,?,?,?) ON CONFLICT(folder, name) DO UPDATE SET"
                                 " object_key = excluded.object_key, bytes = excluded.bytes,"
                                 " checked_at = excluded.checked_at, local_removed_at = excluded.local_removed_at",
                                 (folder, name, key, stat.st_size, at, at, at))
                    conn.commit()
                    os.remove(path)
                    removed += 1
                except Exception as error:
                    failed += 1
                    kinds.append(type(error).__name__)
                    errors.append(f"{name[:12]}:{str(error)[:60] if isinstance(error, OSError) else type(error).__name__}")
        sent += _copy_photos(conn, database_path, bucket, budget - sent)
        left = local_bytes(database_path)
        stored = conn.execute("SELECT COUNT(*), COALESCE(SUM(bytes), 0) FROM media_offload"
                              " WHERE checked_at IS NOT NULL").fetchone()
    result = {"moved": moved, "removed": removed, "failed": failed, "sent_bytes": sent, "errors": errors[:5],
              "stopped": kinds[0] if failed and not removed else "",
              "forgotten": forgotten["disk"] + forgotten["bucket"],
              "in_bucket": int(stored[0]), "in_bucket_bytes": int(stored[1]), "left_on_disk": left}
    global _reported
    if moved or removed or failed or not _reported:
        _reported = True
        print(f"ASKODOX MEDIA STORE moved={moved} removed={removed} failed={failed} sent={sent} "
              f"in_bucket={result['in_bucket']} bucket_bytes={result['in_bucket_bytes']} disk={left} "
              f"errors={'|'.join(errors[:5])} ms={int((time.monotonic() - started) * 1000)}", flush=True)
    return result


_running = threading.Lock()
_trouble = ""  # why the last run got no video away, until one goes well: the owner's alerts read it (ops_alerts.check_jobs)


def run_soon(database_path: str) -> Dict[str, Any]:
    """From the periodic runner: uploads take time, so the work has its own thread (never two at once)."""
    said = {"error": _trouble} if _trouble else {}
    if _running.locked():
        return {"skipped": "running", **said}

    def work() -> None:
        global _trouble
        if not _running.acquire(blocking=False):
            return
        try:
            _trouble = str(run(database_path).get("stopped") or "")
        except Exception as error:  # noqa: BLE001
            _trouble = type(error).__name__
            print(f"ASKODOX MEDIA STORE error={type(error).__name__}", flush=True)
        finally:
            _running.release()

    threading.Thread(target=work, name="media-store", daemon=True).start()
    return {"started": True, **said}


def _folder_bytes(path: str, video_only: bool) -> Dict[str, int]:
    files = size = 0
    for root, _dirs, names in os.walk(path):
        for name in names:
            if video_only and not _moves(os.path.basename(path), name):
                continue
            try:
                size += os.path.getsize(os.path.join(root, name))
                files += 1
            except OSError:
                pass
    return {"files": files, "bytes": size}


def local_bytes(database_path: str) -> Dict[str, Dict[str, int]]:
    """Videos still on the disk, per folder (moved folders and the others, for the status)."""
    out = {}
    for folder in FOLDERS + OTHER_VIDEO_FOLDERS:
        path = os.path.join(_base(database_path), folder)
        if os.path.isdir(path):
            out[folder] = _folder_bytes(path, video_only=True)
    return out


def status(database_path: str) -> Dict[str, Any]:
    with closing(_connect(database_path)) as conn:
        stored = conn.execute("SELECT COUNT(*), COALESCE(SUM(bytes), 0), MAX(checked_at) FROM media_offload"
                              " WHERE checked_at IS NOT NULL").fetchone()
    return {"configured": configured(), "folders": list(FOLDERS), "in_bucket": int(stored[0]),
            "in_bucket_bytes": int(stored[1]), "last_moved_at": stored[2], "on_disk": local_bytes(database_path)}
