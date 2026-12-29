"""Every video and sound conversion of the server goes through here (full audit, owner 2026-12-28, speed-10).

ffmpeg takes every core it finds. Six shop videos at once made every bill and page of everybody else seven times slower. Now:

* two at once on the whole machine (all processes of the server together), and of these only one for work nobody waits for
  (a reel for tomorrow morning, a staff video): a person's own video always finds the other place;
* two cores each, reading and writing, and behind the web server in the line for them (`nice`);
* whoever waits longer than `WAIT` seconds is told "try again" by the caller, as with a video that took too long. `Busy` IS a
  `subprocess.TimeoutExpired`, so every caller already knows it;
* a short sound (a spoken line, the talking friend) never waits behind a video: ``quick=True``.
"""
from __future__ import annotations

import contextlib
import contextvars
import functools
import shutil
import subprocess
import time
from typing import Any, Callable, Iterator, List, Sequence, Tuple

from app.services.shared_memory import one_at_a_time

PLACES: Tuple[str, ...] = ("video-0", "video-1")
BEHIND: Tuple[str, ...] = ("video-1",)
WAIT = 60.0  # seconds a person's video waits for its turn; the app waits 240 s for the whole job (pos_repository.dart)
WAIT_BEHIND = 1800.0
CORES = 2
_NICE = ["nice", "-n", "10"] if shutil.which("nice") else []
_behind: "contextvars.ContextVar[bool]" = contextvars.ContextVar("askodox_video_behind", default=False)
_mine: "contextvars.ContextVar[bool]" = contextvars.ContextVar("askodox_video_turn", default=False)


class Busy(subprocess.TimeoutExpired):
    """No turn came in time."""

    def __init__(self, waited: float) -> None:
        super().__init__("ffmpeg", waited)


@contextlib.contextmanager
def places(names: Sequence[str], wait: float) -> Iterator[None]:
    """One of these places on the machine; `Busy` when none came free in time."""
    until = time.monotonic() + wait
    while True:
        for name in names:
            with one_at_a_time(name, wait=False) as got:
                if got:
                    yield
                    return
        if time.monotonic() >= until:
            raise Busy(wait)
        time.sleep(0.2)


@contextlib.contextmanager
def turn(*, wait: float = 0.0, behind: bool = False) -> Iterator[None]:
    """Holds a place for several steps of one video; the steps inside do not ask again."""
    if _mine.get():
        yield
        return
    behind = behind or _behind.get()
    with places(BEHIND if behind else PLACES, wait or (WAIT_BEHIND if behind else WAIT)):
        token = _mine.set(True)
        try:
            yield
        finally:
            _mine.reset(token)


@contextlib.contextmanager
def nobody_waits() -> Iterator[None]:
    """Everything made inside is for later: it leaves one place free for people."""
    token = _behind.set(True)
    try:
        yield
    finally:
        _behind.reset(token)


def limited(args: Sequence[str], *, cores: int = CORES) -> List[str]:
    """The same command with ``cores`` threads for reading each file, for the filters and for writing the result."""
    n = str(cores)
    out = [args[0], "-filter_threads", n, "-filter_complex_threads", n]
    for word in args[1:-1]:
        if word == "-i":
            out += ["-threads", n]
        out.append(word)
    return [*out, "-threads", n, args[-1]]


def run(args: Sequence[str], *, timeout: float, quick: bool = False, inside: bool = False, cores: int = CORES, **kwargs: Any) -> Any:
    """``subprocess.run`` for one ffmpeg command. ``quick`` = a short sound, no turn; ``inside`` = a helper thread of somebody
    who has the turn already."""
    if quick:
        return subprocess.run(limited(args, cores=cores), timeout=timeout, **kwargs)
    if inside:
        return subprocess.run(_NICE + limited(args, cores=cores), timeout=timeout, **kwargs)
    with turn():
        return subprocess.run(_NICE + limited(args, cores=cores), timeout=timeout, **kwargs)


def polite(args: Sequence[str]) -> List[str]:
    """For a program that is fed picture by picture (``subprocess.Popen``)."""
    return _NICE + limited(args)


def for_later(make: Callable[..., Any]) -> Callable[..., Any]:
    """A whole maker of a staff video ({"ok": ...}): one at a time, and never in both places."""

    @functools.wraps(make)
    def wait_for_turn(*args: Any, **kwargs: Any) -> Any:
        try:
            with turn(behind=True):
                return make(*args, **kwargs)
        except Busy:
            return {"ok": False, "reason": "timeout"}

    return wait_for_turn


def run_behind(args: Sequence[str], *, timeout: float, **kwargs: Any) -> Any:
    with nobody_waits():
        return run(args, timeout=timeout, **kwargs)
