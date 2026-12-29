"""A video that lies on the disk already is read from there and never taken into memory (audit 2026-12-28, DT-05).

The makers of pictures and sounds (cash_video, pos_menu_video, auto_dub) take a video's bytes, as the old JSON routes give
them, or an ``OnDisk``: the path of the file somebody just sent (api/uploaded.py).
"""
from __future__ import annotations

import shutil
from typing import Union


class OnDisk(str):
    """The path of a video file. Whoever made the file also removes it."""


Video = Union[bytes, OnDisk]


def lying_at(video: Video, path: str) -> str:
    """Where ffmpeg finds it: its own place, else written to ``path``."""
    if isinstance(video, OnDisk):
        return str(video)
    with open(path, "wb") as handle:
        handle.write(video)
    return path


def copy_to(video: Video, path: str) -> None:
    """A copy of its own, kept after the sent file is gone."""
    if isinstance(video, OnDisk):
        shutil.copyfile(video, path)
    else:
        lying_at(video, path)
