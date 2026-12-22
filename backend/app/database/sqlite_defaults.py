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


# ---------------------------------------------------------------- lock watch (test servers only)
def start_lock_watch(path: str, *, hold_seconds: float = 4.0, every: float = 0.5) -> bool:
    """Who holds the write lock too long? (demo world 2026-12-22: 15-20 s waits still ran out.)

    Only when env ``ASKODOX_LOCK_WATCH`` is set (the demo world server). A thread tries to take the write lock with no
    wait every ``every`` seconds; when it stays busy for ``hold_seconds`` it writes every thread's stack (our own
    code lines only) to the log ONCE per busy stretch, marked ``ASKODOX LOCK WATCH``. Never in production.
    """
    import logging
    import os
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
