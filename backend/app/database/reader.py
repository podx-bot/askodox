"""One read connection per worker thread per database file, for lookups that run on EVERY signed request.

Owner 2026-12-10 (speed fix 1, fast app open): the session revocation lookups (deleted account / signed-out session)
opened a NEW SQLite connection twice per request. A new connection parses the whole schema (~700 tables and
indexes, ~3 ms of CPU), so the ~16 requests of one app open spent most of their time there, all at once. A worker
thread now keeps its connection. A database file that was replaced (restore, test reset) gets a new connection.
Autocommit, so every SELECT sees the newest data (WAL).

The server's own file comes from the one pool now (`pool.py`, full audit 2026-12-28): a hundred worker threads then share
a few connections instead of keeping one each (1.3 MB apiece).
"""
from __future__ import annotations

import os
import sqlite3
import threading

from app.database import sqlite_defaults

_local = threading.local()
_MAX_FILES = 4


def _file_id(path: str):
    try:
        info = os.stat(path)
    except OSError:
        return None
    return (info.st_dev, info.st_ino)


def read_conn(path: str) -> sqlite3.Connection:
    if sqlite_defaults.is_own(path):
        return sqlite3.connect(path, timeout=20.0, isolation_level=None)
    cache = getattr(_local, "conns", None)
    if cache is None:
        cache = _local.conns = {}
    file_id = _file_id(path)
    hit = cache.get(path)
    if hit is not None and file_id is not None and hit[0] == file_id:
        return hit[1]
    if hit is not None:
        try:
            hit[1].close()
        except Exception:
            pass
    conn = sqlite3.connect(path, timeout=20.0, isolation_level=None)
    cache[path] = (_file_id(path), conn)
    while len(cache) > _MAX_FILES:  # tests make a new file each; production has one
        _, (_, old) = next(iter(cache.items()))
        cache.pop(next(iter(cache)))
        try:
            old.close()
        except Exception:
            pass
    return conn


def forget_for_tests() -> None:
    for _, conn in (getattr(_local, "conns", None) or {}).values():
        try:
            conn.close()
        except Exception:
            pass
    _local.conns = {}
