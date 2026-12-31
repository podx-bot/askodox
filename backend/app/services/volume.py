"""One place for "is there room on the server's disk" (full audit 2026-12-28).

The database, videos, story pictures and the voice cache share one small disk (2 GB). When it is full, no shop can save a
bill. So whatever saves a big file asks here first, and is refused while the last part of the disk is kept for bills:

* ``need_room(path, bytes)``  -> 503 in plain words when saving would eat into that last part;
* ``save_whole(path, data)``  -> a file appears under its name only when all of it is written (a cut-off write leaves
  no broken file behind that would count as "saved already");
* ``save_for_a_day(...)``     -> a picture, paper or video the chat makes: gone after a day, and all of its folder together
  never more than ``DAY_FOLDERS`` says (guests can make them too);
* ``picture_of(database_path)`` -> what fills the disk now, for the owner's alert and the log (ops_alerts.py).
"""
from __future__ import annotations

import os
import shutil
import time
import uuid
from typing import Any, Dict, Optional

from fastapi import HTTPException

MB = 1024 * 1024
RESERVE = 300 * MB  # kept for bills, sign-ins and orders; on a smaller disk 15 % of it
FULL = {"detail": "The server is short of space right now. Please try again in a while.",
        "te": "ఇప్పుడు సర్వర్‌లో జాగా తక్కువగా ఉంది. కాసేపాగి మళ్ళీ ప్రయత్నించండి."}
# Folders next to the database that grow. A new one gets its name here, so the owner sees what fills the disk.
FOLDERS = ("video_uploads", "tts_cache", "answer_pictures", "answer_files", "ppt_files", "sheet_files", "photo_videos",
           "own_pet_videos", "item_reels", "item_turns", "staff_uploads", "print_files", "ptt_clips", "buddy_lines")


# Files whose links end after a day: the most each folder may hold, the oldest go first. Without an end one address without
# a sign-in could fill the disk in an hour with photos "for a video". The kept stories have their own end (explainer.py).
DAY_FOLDERS = {"photo_videos": 150 * MB, "answer_pictures": 100 * MB, "answer_files": 60 * MB, "ppt_files": 40 * MB,
               "sheet_files": 20 * MB}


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


def room_for_notes(database_path: str) -> bool:
    """Notes for our own pages (what was searched, tapped, tried): the first thing that is left out when the disk runs low,
    never a bill. A little later than big files, so our pages do not go blind at the first warning."""
    return room(database_path, reserve=200 * MB) > 0


def cache_end(folder: str, usual: int) -> int:
    """How much a folder of things that can be made again (voices, picture stories) may hold: less when the disk runs low."""
    return usual if room_for(folder) else usual * 2 // 5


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


def make_way(folder: str, keep_seconds: int, *, adding: int = 0, now: Optional[float] = None) -> Dict[str, int]:
    """Files of ``folder`` older than ``keep_seconds`` go; then the oldest, until ``adding`` more bytes fit under the
    folder's end. When the disk itself runs low that end is a tenth: these files give way before a shop's bills do."""
    now = time.time() if now is None else now
    most = DAY_FOLDERS.get(os.path.basename(os.path.normpath(folder)), 50 * MB)
    if not room_for(folder, adding):
        most //= 10
    out, there = {"files": 0, "bytes": 0}, []
    for entry in list(os.scandir(folder)) if os.path.isdir(folder) else ():  # only the folder itself, not kept/ inside it
        try:
            if entry.is_file(follow_symlinks=False):
                info = entry.stat(follow_symlinks=False)
                there.append((info.st_mtime, info.st_size, entry.path))
        except OSError:
            pass
    total = sum(size for _at, size, _path in there)
    for at, size, path in sorted(there):
        if now - at <= keep_seconds and total + adding <= most:
            break
        try:
            os.remove(path)
        except OSError:
            continue
        total -= size
        out["files"] += 1
        out["bytes"] += size
    return out


def save_for_a_day(folder: str, name: str, data: bytes, keep_seconds: int) -> None:
    make_way(folder, keep_seconds, adding=len(data))
    save_whole(os.path.join(folder, name), data)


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
