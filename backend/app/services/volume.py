"""One place for "is there room on the server's disk" (full audit 2026-12-28).

The database, videos, story pictures and the voice cache share one small disk (2 GB). When it is full, no shop can save a
bill. So whatever saves a big file asks here first, and is refused while the last part of the disk is kept for bills:

* ``need_room(path, bytes)``  -> 503 in plain words when saving would eat into that last part;
* ``save_whole(path, data)``  -> a file appears under its name only when all of it is written (a cut-off write leaves
  no broken file behind that would count as "saved already");
* ``picture_of(database_path)`` -> what fills the disk now, for the owner's alert and the log (ops_alerts.py).
"""
from __future__ import annotations

import os
import shutil
import uuid
from typing import Any, Dict

from fastapi import HTTPException

MB = 1024 * 1024
RESERVE = 300 * MB  # kept for bills, sign-ins and orders; on a smaller disk 15 % of it
FULL = {"detail": "The server is short of space right now. Please try again in a while.",
        "te": "ఇప్పుడు సర్వర్‌లో జాగా తక్కువగా ఉంది. కాసేపాగి మళ్ళీ ప్రయత్నించండి."}
# Folders next to the database that grow. A new one gets its name here, so the owner sees what fills the disk.
FOLDERS = ("video_uploads", "tts_cache", "answer_pictures", "answer_files", "ppt_files", "sheet_files", "photo_videos",
           "own_pet_videos", "staff_uploads", "print_files", "ptt_clips", "buddy_lines")


def _there(path: str) -> str:
    """The nearest folder that exists (the folder of a first file is not made yet)."""
    folder = os.path.abspath(str(path or "."))
    while not os.path.isdir(folder):
        above = os.path.dirname(folder)
        if above == folder:
            break
        folder = above
    return folder


def room(path: str, *, reserve: int = RESERVE) -> int:
    """Bytes that may still be written at ``path`` without touching what is kept for bills. A disk that cannot be looked
    at counts as having room: a look that fails must never stop anybody."""
    try:
        disk = shutil.disk_usage(_there(path))
    except OSError:
        return 1 << 62
    return int(disk.free - min(reserve, int(disk.total * 0.15)))


def room_for(path: str, size: int = 0, *, reserve: int = RESERVE) -> bool:
    return room(path, reserve=reserve) >= max(0, int(size))


def need_room(path: str, size: int = 0) -> None:
    if not room_for(path, size):
        print(f"ASKODOX DISK refused bytes={int(size)} room={room(path)}", flush=True)
        raise HTTPException(status_code=503, detail={"code": "no_room", "message": FULL["detail"], "message_te": FULL["te"]})


def save_whole(path: str, data: bytes) -> None:
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    part = f"{path}.part-{uuid.uuid4().hex[:8]}"
    try:
        with open(part, "wb") as handle:
            handle.write(data)
        os.replace(part, path)
    except BaseException:
        try:
            os.remove(part)
        except OSError:
            pass
        raise


def size_of(path: str) -> int:
    """Bytes of a file, or of a folder with everything in it."""
    if os.path.isfile(path):
        return os.path.getsize(path)
    total = 0
    for root, _dirs, names in os.walk(path):
        for name in names:
            try:
                total += os.path.getsize(os.path.join(root, name))
            except OSError:
                pass
    return total


def picture_of(database_path: str) -> Dict[str, Any]:
    """{'total', 'free', 'free_pct', 'parts': {'database': bytes, 'wal': bytes, '<folder>': bytes}}, biggest first."""
    db = os.path.abspath(str(database_path))
    base = os.path.dirname(db)
    disk = shutil.disk_usage(base)
    parts = {"database": size_of(db), "wal": size_of(db + "-wal")}
    for name in FOLDERS:
        parts[name] = size_of(os.path.join(base, name))
    parts = dict(sorted(((k, v) for k, v in parts.items() if v), key=lambda kv: -kv[1]))
    return {"total": disk.total, "free": disk.free, "free_pct": round(100 * disk.free / max(1, disk.total), 1), "parts": parts}
