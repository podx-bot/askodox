"""One wait for a busy database, everywhere (demo world load test 2026-12-22), and one pool of connections for the server's own
file (full audit 2026-12-28).

The server is ONE SQLite file. 165 places opened it with Python's default 5 s wait; when 25-400 people placed orders
at once a writer sometimes waited longer and the person got "database is locked" (0.1% of requests). Every
`sqlite3.connect` without its own timeout now waits up to BUSY_WAIT seconds. A call that sets its own timeout keeps it.

The server says once which file is its own (`pool_file`). An ordinary connect to it is then taken from `pool.py` instead of
opening the file again; any other file, a read-only or otherwise special connect is really opened, as before.
Env ``ASKODOX_DB_POOL=off`` = every connect is really opened (the way back without a new build).
"""
from __future__ import annotations

import os
import sqlite3
from typing import Any, List

from app.database.pool import pool_for

BUSY_WAIT = 20.0
_original = sqlite3.connect
_FILES_KEPT = 4  # production has one; tests make a new server for a new file now and then
_own_files: List[str] = []
_ORDINARY = frozenset({"timeout", "isolation_level", "check_same_thread"})


def pool_on() -> bool:
    return os.getenv("ASKODOX_DB_POOL", "").strip().lower() not in ("off", "0", "no", "false")


def pool_file(path: Any) -> None:
    """This is the server's own database file: its connections come from the pool."""
    path = str(path or "")
    if not path or path.startswith((":memory:", "file:")):
        return
    path = os.path.abspath(path)
    if path in _own_files:
        _own_files.remove(path)
    _own_files.append(path)
    del _own_files[:-_FILES_KEPT]


def _connect(*args: Any, **kwargs: Any) -> Any:
    if len(args) < 2 and "timeout" not in kwargs:
        kwargs["timeout"] = BUSY_WAIT
    if _own_files and len(args) == 1 and _ORDINARY.issuperset(kwargs) and pool_on():
        path = str(args[0])
        full = path if path.startswith("/") else os.path.abspath(path)
        if full in _own_files:
            return pool_for(full).get(timeout=float(kwargs["timeout"]), isolation_level=kwargs.get("isolation_level", ""),
                                      row_factory=None)
    return _original(*args, **kwargs)


def is_own(path: Any) -> bool:
    """True = an ordinary connect to this file comes from the pool."""
    return bool(_own_files) and os.path.abspath(str(path)) in _own_files and pool_on()


def install() -> None:
    if sqlite3.connect is not _connect:
        sqlite3.connect = _connect  # type: ignore[assignment]


# ---------------------------------------------------------------- lock watch (test servers only)
def start_lock_watch(path: str, *, hold_seconds: float = 4.0, every: float = 0.5) -> bool:
    """Who holds the write lock too long? (demo world 2026-12-22: 15-20 s waits still ran out.)

    Only when env ``ASKODOX_LOCK_WATCH`` is set (the demo world server). A thread tries to take the write lock with no
    wait every ``every`` seconds; when it stays busy for ``hold_seconds`` it writes every thread's stack (our own
    code lines only) to the log ONCE per busy stretch, marked ``ASKODOX LOCK WATCH``. Never in production.
    """
    import logging
    import sys
    import threading
    import time
    import traceback

    if not os.getenv("ASKODOX_LOCK_WATCH") or not path or path == ":memory:":
        return False
    log = logging.getLogger("askodox.lockwatch")

    def ours(frame) -> list:
        lines = []
        for fs in traceback.extract_stack(frame):
            if "/backend/app/" in fs.filename.replace("\\", "/"):
                lines.append(f"{fs.filename.split('/backend/')[-1]}:{fs.lineno} {fs.name}")
        return lines[-8:]

    def run() -> None:
        busy_since = None
        told = False
        me = threading.get_ident()
        while True:
            time.sleep(every)
            try:
                conn = _original(path, timeout=0, isolation_level=None, check_same_thread=False)
                try:
                    conn.execute("BEGIN IMMEDIATE")
                    conn.execute("ROLLBACK")
                    busy_since, told = None, False
                finally:
                    conn.close()
            except sqlite3.OperationalError:
                now = time.monotonic()
                busy_since = busy_since or now
                if not told and now - busy_since >= hold_seconds:
                    told = True
                    parts = []
                    for tid, frame in sys._current_frames().items():
                        if tid == me:
                            continue
                        lines = ours(frame)
                        if lines:
                            parts.append(" <- ".join(reversed(lines)))
                    print(f"ASKODOX LOCK WATCH held {now - busy_since:.1f}s by one of: " + " || ".join(parts),
                          flush=True)
                    log.warning("lock held %.1fs", now - busy_since)
            except Exception:  # noqa: BLE001 -- a watch never stops the server
                pass

    threading.Thread(target=run, name="askodox-lock-watch", daemon=True).start()
    return True
