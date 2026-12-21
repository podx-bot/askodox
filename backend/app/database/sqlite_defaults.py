"""One wait for a busy database, everywhere (demo world load test 2026-12-22).

The server is ONE SQLite file. 165 places opened it with Python's default 5 s wait; when 25-400 people placed orders
at once a writer sometimes waited longer and the person got "database is locked" (0.1% of requests). Every
`sqlite3.connect` without its own timeout now waits up to BUSY_WAIT seconds. A call that sets its own timeout keeps it.
"""
from __future__ import annotations

import sqlite3

BUSY_WAIT = 20.0
_original = sqlite3.connect


def _connect(*args, **kwargs):
    if len(args) < 2 and "timeout" not in kwargs:
        kwargs["timeout"] = BUSY_WAIT
    return _original(*args, **kwargs)


def install() -> None:
    if sqlite3.connect is not _connect:
        sqlite3.connect = _connect  # type: ignore[assignment]
