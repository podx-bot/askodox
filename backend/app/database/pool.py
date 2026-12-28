"""One small pool of open connections for each database file, for the whole server (full audit 2026-12-28, speed-3).

A new SQLite connection reads the whole schema (about 530 tables, 780 indexes) before its first answer: 3-5 ms of pure
processor time and 1.3 MB of memory. Nearly every service opens one per question, so opening Home cost about 14 ms per
request and most of it was this. A connection is now taken from the pool and given back:

* one person at a time holds it; ``close()`` gives it back, and so does simply letting go of it (most code writes
  ``with connect(...) as conn:`` and never closes);
* what a real close would do is done first: a result still being read is ended (else the next one would see an OLD picture of
  the data), an open transaction is rolled back, every setting goes back to the usual;
* a connection somebody changed in a way that cannot be taken back safely (``PRAGMA secure_delete``, a temp table, an attached
  file, an own function) or that met a broken disk is really closed;
* a file that was replaced (a restore) never gets a connection of the old file.

`PosStore` always takes its connections here. Every other ``sqlite3.connect`` of the server's OWN database file comes here through
`sqlite_defaults.py`; env ``ASKODOX_DB_POOL=off`` switches that part off. Each process of the server has its own pool.
"""
from __future__ import annotations

import os
import re
import sqlite3
import threading
import time
import weakref
from typing import Any, Dict, List, Optional, Tuple

IDLE_MOST = 32  # connections waiting for work; more are closed when they come back
IDLE_FOR = 300.0  # seconds: one that nobody needed this long is closed
FILES_MOST = 64  # production has one file; a test run makes hundreds
WRITE_TURN = 10.0  # seconds one waits in memory for his turn to save, before he waits at the file itself

# Asking (table_info ...) or changing the FILE (journal_mode ...) leaves nothing behind in the connection.
_HARMLESS = re.compile(r"\s*PRAGMA\s+(?:\w+\.)?(table_info|table_xinfo|table_list|index_list|index_info|index_xinfo|"
                       r"foreign_key_list|foreign_key_check|integrity_check|quick_check|database_list|journal_mode|"
                       r"wal_checkpoint|incremental_vacuum|auto_vacuum|optimize|user_version|application_id|busy_timeout)\b", re.I)
_BROKEN = {7, 10, 11, 13, 14, 26}  # no memory, disk error, damaged, disk full, cannot open, not a database
_PLAIN = frozenset({"commit", "rollback", "in_transaction", "row_factory", "text_factory", "isolation_level",
                    "interrupt", "iterdump"})


class _Cursor(sqlite3.Cursor):
    """Keeps its connection taken for as long as somebody still reads from it: ``connect(p).execute(...)`` lets go of the
    connection at once and reads the rows afterwards."""

    lease: Optional["_Lease"] = None

    def execute(self, sql: str, *args: Any) -> "_Cursor":
        head = sql.lstrip()[:11].upper()
        if head.startswith(("PRAGMA", "ATTACH", "DETACH", "CREATE TEMP")):
            self.lease._changed(sql)  # type: ignore[union-attr]
        try:
            if head.startswith("CREATE") and "IF NOT EXISTS" in sql.upper():
                self._know_the_tables()
                super().execute(sql, *args)  # this one may really make it; the one below keeps the plan "it is there"
            return super().execute(sql, *args)
        except sqlite3.DatabaseError as error:
            if (getattr(error, "sqlite_errorcode", 0) & 0xFF) in _BROKEN:
                self.lease._keep(False)  # type: ignore[union-attr]
            raise

    def executescript(self, script: str) -> "_Cursor":
        words = script.upper()
        if "PRAGMA" in words or "ATTACH" in words or "CREATE TEMP" in words:
            self.lease._keep(False)  # type: ignore[union-attr]
        if "CREATE" in words:
            self._know_the_tables()
        return super().executescript(script)

    def _know_the_tables(self) -> None:
        """A connection that waited in the pool still has the list of tables from before. ``CREATE TABLE IF NOT EXISTS`` then
        takes the table for new and waits for somebody else's save, on a page that only shows something. Any reading (2
        millionths of a second) brings the list up to date. The same with the plan Python keeps for a statement that once
        made a table: older SQLite (the live image has one) takes the write lock before it sees that the plan is old."""
        super().execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone()


class _Lease:
    """A pooled connection while somebody uses it. ``close()`` gives it back; so does simply letting go of it (load test
    2026-12-26: 818 of 1,472 connections in ten seconds were new ones, 3.5 ms each)."""

    __slots__ = ("_conn", "_pool", "_good", "_cursors", "_before", "__weakref__")

    def __init__(self, conn: sqlite3.Connection, pool: "_ConnectionPool") -> None:
        put = object.__setattr__
        put(self, "_conn", conn)
        put(self, "_pool", pool)
        put(self, "_good", True)
        put(self, "_cursors", weakref.WeakSet())
        put(self, "_before", conn.total_changes)

    def _real(self) -> sqlite3.Connection:
        if self._conn is None:
            raise sqlite3.ProgrammingError("Cannot operate on a closed database.")
        return self._conn

    def _keep(self, good: bool) -> None:
        object.__setattr__(self, "_good", good)

    def _changed(self, sql: str) -> None:
        if not _HARMLESS.match(sql):
            self._keep(False)
        elif "BUSY_TIMEOUT" in sql.upper():
            self._pool.waits.pop(id(self._conn), None)  # not known any more: set again for the next one

    # -- the same words as a real connection --
    def cursor(self, *_: Any) -> _Cursor:
        made = self._real().cursor(_Cursor)
        made.lease = self
        self._cursors.add(made)
        return made

    def execute(self, *args: Any) -> _Cursor:
        return self.cursor().execute(*args)

    def executemany(self, *args: Any) -> sqlite3.Cursor:
        return self.cursor().executemany(*args)

    def executescript(self, script: str) -> _Cursor:
        return self.cursor().executescript(script)

    @property
    def total_changes(self) -> int:
        return self._real().total_changes - self._before

    def __getattr__(self, name: str) -> Any:
        found = getattr(self._real(), name)
        if name not in _PLAIN:  # create_function, set_authorizer ...: not taken back, so not used again
            self._keep(False)
        return found

    def __setattr__(self, name: str, value: Any) -> None:
        setattr(self._real(), name, value)

    def __enter__(self) -> "_Lease":
        self._real()
        return self

    def __exit__(self, exc_type: Any, exc: Any, tb: Any) -> Any:
        return self._real().__exit__(exc_type, exc, tb)

    def close(self) -> None:
        conn = self._conn
        if conn is None:
            return
        object.__setattr__(self, "_conn", None)
        try:
            for cursor in list(self._cursors):  # a half-read answer holds the data as it was: the next one must not see that
                cursor.close()
            if conn.in_transaction:
                conn.execute("ROLLBACK")
            conn.row_factory, conn.text_factory = sqlite3.Row, str
            if self._good and self._pool.put(conn):
                return
        except sqlite3.Error:
            pass
        self._pool.forget(conn)
        conn.close()

    def __del__(self) -> None:
        try:
            self.close()
        except Exception:  # noqa: BLE001 - while Python itself is closing down
            pass


class _ConnectionPool:
    """Idle connections of ONE database file. A connection is used by one thread at a time (taken out, given back on
    close). The file's identity is checked so a removed / replaced file never gets old connections."""

    def __init__(self, path: str) -> None:
        self.path = path
        self.idle: List[Tuple[Any, sqlite3.Connection, float]] = []
        # Every connection somebody holds. Without this a refused request (its traceback keeps the lease in a circle) let
        # the garbage collector finish the lease AND the connection together: from Python 3.12 on a closed connection went
        # back into the pool (review 2026-12-26).
        self.out: Dict[int, sqlite3.Connection] = {}
        self.waits: Dict[int, float] = {}  # how long each connection waits for a busy database now
        self.lock = threading.RLock()  # a lease let go by the garbage collector may come back while this thread is in here
        # Whose turn it is to save, among the threads of this process (`PosStore._tx`). The file gives the turn to whoever looks at
        # the right moment and lets the others sleep longer and longer: with 45 people saving at once one bill in a hundred waited
        # 0.23 s and the slowest 1.5 s for a step of 1 ms; waiting in memory 0.05 s and 0.12 s (measured 2026-12-28).
        self.writing = threading.RLock()
        self.made = self.reused = 0  # for the measurements and the tests
        self.over = False  # nobody asks for this file any more: what comes back is closed

    def _ident(self) -> Any:
        try:
            st = os.stat(self.path)
            return (st.st_dev, st.st_ino)
        except OSError:
            return None

    def get(self, *, timeout: float = 15.0, isolation_level: Optional[str] = None, row_factory: Any = sqlite3.Row) -> _Lease:
        ident = self._ident()
        conn = None
        stale: List[sqlite3.Connection] = []
        with self.lock:
            while self.idle:
                have, c, _ = self.idle.pop()  # the one used last: its pages are still warm, the others can grow old and go
                if ident is not None and have == ident:
                    conn = c
                    break
                stale.append(c)
            if conn is not None:
                self.out[id(conn)] = conn
                self.reused += 1
        if conn is None:
            from app.database import sqlite_defaults

            conn = sqlite_defaults._original(self.path, timeout=timeout, isolation_level=isolation_level,
                                             check_same_thread=False)
            with self.lock:
                self.out[id(conn)] = conn
                self.waits[id(conn)] = timeout
                self.made += 1
        elif self.waits.get(id(conn)) != timeout:
            conn.execute(f"PRAGMA busy_timeout={int(timeout * 1000)}")
            self.waits[id(conn)] = timeout
        for c in stale:  # after the new file is there: else it could get the old file's number and pass for it
            self._end(c)
        if conn.isolation_level != isolation_level:
            conn.isolation_level = isolation_level
        conn.row_factory = row_factory
        return _Lease(conn, self)

    def put(self, conn: sqlite3.Connection) -> bool:
        ident = self._ident()
        if ident is None:
            return False
        now = time.monotonic()
        old: List[sqlite3.Connection] = []
        with self.lock:
            if self.over or len(self.idle) >= IDLE_MOST:
                return False
            self.idle.append((ident, conn, now))
            self.out.pop(id(conn), None)
            while self.idle[0][2] < now - IDLE_FOR:
                old.append(self.idle.pop(0)[1])
        for c in old:
            self._end(c)
        return True

    def forget(self, conn: sqlite3.Connection) -> None:
        self.out.pop(id(conn), None)
        self.waits.pop(id(conn), None)

    def _end(self, conn: sqlite3.Connection) -> None:
        self.forget(conn)
        try:
            conn.close()
        except sqlite3.Error:
            pass

    def empty(self) -> None:
        """Close everything that waits (a file nobody asks for any more)."""
        with self.lock:
            self.over = True
            idle, self.idle = self.idle, []
        for _, conn, _ in idle:
            self._end(conn)


_POOLS: Dict[str, _ConnectionPool] = {}
_POOLS_LOCK = threading.Lock()


def pool_for(path: str) -> _ConnectionPool:
    path = str(path)
    if not path.startswith(("/", ":")):
        path = os.path.abspath(path)
    pool = _POOLS.get(path)
    if pool is not None:
        return pool
    old: List[_ConnectionPool] = []
    with _POOLS_LOCK:
        pool = _POOLS.get(path)
        if pool is None:
            pool = _POOLS[path] = _ConnectionPool(path)
            while len(_POOLS) > FILES_MOST:
                old.append(_POOLS.pop(next(iter(_POOLS))))
    for one in old:
        one.empty()
    return pool
