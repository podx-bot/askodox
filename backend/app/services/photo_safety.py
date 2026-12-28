"""Pictures that people send are opened carefully (full audit, owner 2026-12-28).

A tiny file can unpack to gigabytes, and rare picture formats have known holes in the reader. Phones send JPEG, PNG,
WebP (and GIF); nothing else is opened, and nothing above 64 million points (a 50-megapixel phone photo still goes
through; the app sends far smaller ones). Set once for the whole server, so every place that opens a picture is covered,
also one written tomorrow.

One big picture takes about 260 MB while it is unpacked (a WebP four times that), and a dozen may arrive in the same second
(a 200 KB file is enough). So a picture above ``BIG`` points is unpacked right at ``Image.open``, at most ``AT_ONCE`` of them
in the same moment, and handed on made smaller: no page, paper or AI looks at more than that, and the big one is gone before
the next begins. What a caller gets is an ordinary picture; the size it came with stands in ``sent_size``.
"""
from __future__ import annotations

import ctypes
import threading
from contextlib import contextmanager
from functools import wraps
from typing import Any, Iterator, Tuple

OPENED = ("JPEG", "PNG", "WEBP", "GIF", "MPO")
POINTS = 64_000_000
BIG = 12_500_000      # a 12-megapixel phone photo (4032 x 3024) stays as it is; enough for a printed A4 page too
ENOUGH = 8_000_000    # a camera JPEG is unpacked at half or a quarter from the start when this many points are left
AT_ONCE = 2
WAIT_SECONDS = 60
_free = AT_ONCE
_turn = threading.Condition()


def _give_back() -> None:
    """Freed memory stays with the thread that used it (glibc), and the next picture is opened by another one: eight big
    pictures one after the other took 3.2 GB although only two were open. Told so, it goes back to the machine at once."""
    try:
        ctypes.CDLL(None).malloc_trim(0)
    except (AttributeError, OSError, TypeError):  # not glibc (a Mac, Alpine): nothing to do
        pass


@contextmanager
def _my_turn(places: int) -> Iterator[None]:
    global _free
    with _turn:
        if not _turn.wait_for(lambda: _free >= places, timeout=WAIT_SECONDS):
            raise OSError("too many big pictures are being opened now")
        _free -= places
    try:
        yield
    finally:
        _give_back()
        with _turn:
            _free += places
            _turn.notify_all()


def _points(size: Tuple[int, int]) -> int:
    return size[0] * size[1]


def _smaller(size: Tuple[int, int], points: int) -> Tuple[int, int]:
    scale = (points / _points(size)) ** 0.5
    return max(1, int(size[0] * scale)), max(1, int(size[1] * scale))


def _unpack(picture: Any) -> Any:
    """One big picture, unpacked and made smaller; the caller holds a turn."""
    small = picture.resize(_smaller(picture.size, BIG)) if _points(picture.size) > BIG else picture.copy()
    small.format, small.info = picture.format, dict(picture.info)
    return small


def _careful(open_picture: Any) -> Any:
    @wraps(open_picture)
    def open_carefully(*args: Any, **kwargs: Any) -> Any:
        picture = open_picture(*args, **kwargs)
        sent = picture.size
        if _points(sent) <= BIG:
            return picture
        picture.draft(None, _smaller(sent, ENOUGH))  # JPEG only: the reader itself leaves the points out
        try:
            with _my_turn(AT_ONCE if picture.format == "WEBP" else 1), picture:
                small = _unpack(picture)
                picture.close()  # its memory goes now, before the next one begins
        except BaseException:
            picture.close()
            raise
        small.sent_size = sent
        return small

    open_carefully.careful = True  # type: ignore[attr-defined]
    return open_carefully


def sent_size(picture: Any) -> Tuple[int, int]:
    """The size a picture came with (a big one was made smaller while it was opened)."""
    return getattr(picture, "sent_size", None) or picture.size


def install() -> None:
    from PIL import Image

    Image.init()
    Image.ID[:] = [name for name in Image.ID if name in OPENED]
    # Pillow only WARNS above this number and refuses above twice it: a 284 KB picture just under "twice" took 786 MB.
    Image.MAX_IMAGE_PIXELS = POINTS // 2
    if not getattr(Image.open, "careful", False):
        Image.open = _careful(Image.open)
