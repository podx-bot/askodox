"""A file sent as a file (audit 2026-12-28, DT-05): a phone's video used to travel as text inside JSON, a third larger than
it is, and was unpacked in memory. The ``.../file`` routes take it as it is; the JSON routes stay for the installed phones.

FastAPI puts a sent file on the disk while it comes (api/body_limit.py has stopped what is too big before that); here it
gets a name of its own, piece by piece, with the same limit as the JSON route beside it, and is gone when the work is done.
"""
from __future__ import annotations

import contextlib
import os
import tempfile
from typing import Any, Iterator

from fastapi import HTTPException, UploadFile

from app.services.video_on_disk import OnDisk

PIECE = 1024 * 1024
# What the JSON routes take: 82 million letters.
VIDEO_MOST = 82_000_000 * 3 // 4


@contextlib.contextmanager
def on_disk(file: UploadFile, *, most: int = VIDEO_MOST, too_big: Any = "VIDEO_TOO_LARGE", empty: Any = "Video could not be read.",
            ) -> Iterator[OnDisk]:
    """The sent file under a path of its own, only while the caller works with it."""
    handle, path = tempfile.mkstemp(prefix="askodox-up-")
    try:
        size = 0
        with os.fdopen(handle, "wb") as out:
            while piece := file.file.read(PIECE):
                size += len(piece)
                if size > most:
                    raise HTTPException(status_code=413, detail=too_big)
                out.write(piece)
        file.file.close()  # its first copy is not needed any more: a video lies on the disk once
        if not size:
            raise HTTPException(status_code=400, detail=empty)
        yield OnDisk(path)
    finally:
        with contextlib.suppress(OSError):
            os.remove(path)


def in_memory(file: UploadFile, most: int, too_big: Any) -> bytes:
    """The whole of it, for a reader that needs the bytes; never more than ``most`` of them are taken in."""
    data = file.file.read(most + 1)
    file.file.close()
    if len(data) > most:
        raise HTTPException(status_code=413, detail=too_big)
    return data


__all__ = ["on_disk", "in_memory", "VIDEO_MOST"]
