"""Short memory that every process of THIS server sees (owner 2026-12-28: "keep it ready, when the crowd comes it opens by
itself").

The server starts as one process. When it is busy, `serve.py` starts another one beside it (same machine, same database).
What used to live in one process's memory -- how many calls this address made, a one-time code, "something changed in
this shop" -- must then be the same for all of them. It is kept in a small SQLite file in the machine's memory
(/dev/shm), made fresh at every start and never on the volume; nothing here is a business record.

Without `serve.py` (tests, a plain `uvicorn server:app`) the same functions keep everything in this process as before.
"""
from __future__ import annotations

import contextlib
import hashlib
import json
import os
import sqlite3
import threading
import time
from collections import deque
from typing import Any, Callable, Deque, Dict, Iterator, List, Optional, Tuple

ENV_DIR = "ASKODOX_SHARED_DIR"
ENV_ROLE = "ASKODOX_PROCESS_ROLE"  # "first" = the one that also runs the background jobs; "more" = opened for the crowd

_SCHEMA = """
CREATE TABLE IF NOT EXISTS hits (bucket TEXT NOT NULL, who TEXT NOT NULL, at REAL NOT NULL, until REAL NOT NULL);
CREATE INDEX IF NOT EXISTS hits_who ON hits(bucket, who, at);
CREATE INDEX IF NOT EXISTS hits_until ON hits(until);
CREATE TABLE IF NOT EXISTS kept (kind TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL, until REAL NOT NULL,
    PRIMARY KEY(kind, key)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS bumps (seq INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, key TEXT NOT NULL,
    UNIQUE(kind, key));
"""
SWEEP_EVERY = 60.0


def first_process() -> bool:
    """True in the process that runs the background jobs (always true when there is only one)."""
    return os.getenv(ENV_ROLE, "first") != "more"


def _add_up(store: Any, bucket: str, who: str, amount: int, window: float, limit: int) -> bool:
    over = [False]

    def more(sofar: Any) -> int:
        sofar = int(sofar or 0)
        over[0] = sofar + amount > limit
        return sofar if over[0] else sofar + amount

    turn = int(time.time() // window)  # one number for each window: a big day limit never keeps a row for every call
    store.change(f"sum:{bucket}", f"{who}|{turn}", more, window)
    return over[0]


class _Here:
    """One process: plain memory."""

    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._hits: Dict[Tuple[str, str], Deque[float]] = {}
        self._until: Dict[Tuple[str, str], float] = {}  # when nothing of this count matters any more
        self._kept: Dict[Tuple[str, str], Tuple[str, float]] = {}
        self._swept = 0.0

    def _sweep(self, now: float) -> None:
        if now - self._swept < SWEEP_EVERY:
            return
        self._swept = now
        for key in [k for k in self._hits if self._until.get(k, 0.0) <= now]:
            del self._hits[key]
            self._until.pop(key, None)
        for key in [k for k, v in self._kept.items() if v[1] <= now]:
            del self._kept[key]

    def count(self, bucket: str, who: str, window: float, *, limit: int = 0, add: bool = True) -> Tuple[int, bool]:
        now = time.time()
        with self._lock:
            self._sweep(now)
            hits = self._hits.setdefault((bucket, who), deque())
            while hits and now - hits[0] > window:
                hits.popleft()
            over = bool(limit) and len(hits) >= limit
            if add and not over:
                hits.append(now)
                self._until[(bucket, who)] = max(self._until.get((bucket, who), 0.0), now + window)
            return len(hits), over

    def add_up(self, bucket: str, who: str, amount: int, window: float, *, limit: int) -> bool:
        """Adds an amount (letters, rupees) to this window's sum. True = it would pass `limit`: nothing is added."""
        return _add_up(self, bucket, who, amount, window, limit)

    def counts(self, bucket: str, window: float) -> Dict[str, int]:
        now = time.time()
        with self._lock:
            found = {k[1]: sum(1 for at in v if now - at <= window) for k, v in self._hits.items() if k[0] == bucket}
        return {k: n for k, n in found.items() if n}

    def put(self, kind: str, key: str, value: Any, ttl: float) -> None:
        with self._lock:
            now = time.time()
            self._sweep(now)
            self._kept[(kind, key)] = (json.dumps(value), now + ttl)

    def get(self, kind: str, key: str) -> Any:
        with self._lock:
            found = self._kept.get((kind, key))
            return json.loads(found[0]) if found and found[1] > time.time() else None

    def pop(self, kind: str, key: str) -> Any:
        with self._lock:
            found = self._kept.pop((kind, key), None)
            return json.loads(found[0]) if found and found[1] > time.time() else None

    def items(self, kind: str) -> List[Tuple[str, Any]]:
        with self._lock:
            now = time.time()
            return [(k[1], json.loads(v[0])) for k, v in self._kept.items() if k[0] == kind and v[1] > now]

    def change(self, kind: str, key: str, fn: Callable[[Any], Any], ttl: float) -> Any:
        with self._lock:
            value = fn(self.get(kind, key))
            if value is None:
                self._kept.pop((kind, key), None)
            else:
                self.put(kind, key, value, ttl)
            return value

    def clear(self) -> None:
        with self._lock:
            self._hits.clear()
            self._until.clear()
            self._kept.clear()
            self._swept = 0.0


class _Together:
    """Several processes: one SQLite file in the machine's memory. Every step is well under a millisecond."""

    def __init__(self, folder: str) -> None:
        self.path = os.path.join(folder, "shared.db")
        self._local = threading.local()
        self._turn = threading.RLock()  # this process's threads wait for each other here, see `_writing`
        self._swept = 0.0
        with contextlib.closing(self._open()) as conn:
            conn.executescript(_SCHEMA)

    def _open(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.path, timeout=15, isolation_level=None, check_same_thread=False)
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute("PRAGMA synchronous=OFF")
        return conn

    @property
    def conn(self) -> sqlite3.Connection:
        conn = getattr(self._local, "conn", None)
        if conn is None:
            conn = self._local.conn = self._open()
        return conn

    @contextlib.contextmanager
    def _writing(self) -> Iterator[sqlite3.Connection]:
        """SQLite lets whoever happens to look at the right moment go first, and the others sleep longer and longer: with 40
        busy threads in two processes one in a hundred waited 0.7 s for a step of 0.05 ms, and one in ten thousand gave up after
        5 s: a person's page failed (load test 2026-12-28). In one process they now wait in memory, so only the few processes meet
        at the file."""
        conn = self.conn
        with self._turn:
            conn.execute("BEGIN IMMEDIATE")
            try:
                yield conn
            except BaseException:
                conn.execute("ROLLBACK")
                raise
            conn.execute("COMMIT")

    def _sweep(self, conn: sqlite3.Connection, now: float) -> None:
        if now - self._swept < SWEEP_EVERY:
            return
        self._swept = now
        conn.execute("DELETE FROM hits WHERE until <= ?", (now,))
        conn.execute("DELETE FROM kept WHERE until <= ?", (now,))

    def count(self, bucket: str, who: str, window: float, *, limit: int = 0, add: bool = True) -> Tuple[int, bool]:
        now = time.time()
        sql = "SELECT COUNT(*) FROM hits WHERE bucket = ? AND who = ? AND at > ?"
        if not add:
            n = self.conn.execute(sql, (bucket, who, now - window)).fetchone()[0]
            return n, bool(limit) and n >= limit
        with self._writing() as conn:
            self._sweep(conn, now)
            n = conn.execute(sql, (bucket, who, now - window)).fetchone()[0]
            over = bool(limit) and n >= limit
            if not over:
                conn.execute("INSERT INTO hits VALUES (?, ?, ?, ?)", (bucket, who, now, now + window))
                n += 1
            return n, over

    def add_up(self, bucket: str, who: str, amount: int, window: float, *, limit: int) -> bool:
        return _add_up(self, bucket, who, amount, window, limit)

    def counts(self, bucket: str, window: float) -> Dict[str, int]:
        return dict(self.conn.execute("SELECT who, COUNT(*) FROM hits WHERE bucket = ? AND at > ? GROUP BY who",
                                      (bucket, time.time() - window)).fetchall())

    def put(self, kind: str, key: str, value: Any, ttl: float) -> None:
        now = time.time()
        with self._writing() as conn:
            self._sweep(conn, now)
            conn.execute("INSERT OR REPLACE INTO kept VALUES (?, ?, ?, ?)", (kind, key, json.dumps(value), now + ttl))

    def get(self, kind: str, key: str) -> Any:
        row = self.conn.execute("SELECT value FROM kept WHERE kind = ? AND key = ? AND until > ?",
                                (kind, key, time.time())).fetchone()
        return json.loads(row[0]) if row else None

    def pop(self, kind: str, key: str) -> Any:
        with self._writing() as conn:
            row = conn.execute("SELECT value, until FROM kept WHERE kind = ? AND key = ?", (kind, key)).fetchone()
            conn.execute("DELETE FROM kept WHERE kind = ? AND key = ?", (kind, key))
        return json.loads(row[0]) if row and row[1] > time.time() else None

    def items(self, kind: str) -> List[Tuple[str, Any]]:
        return [(k, json.loads(v)) for k, v in self.conn.execute(
            "SELECT key, value FROM kept WHERE kind = ? AND until > ?", (kind, time.time()))]

    def change(self, kind: str, key: str, fn: Callable[[Any], Any], ttl: float) -> Any:
        now = time.time()
        with self._writing() as conn:
            row = conn.execute("SELECT value FROM kept WHERE kind = ? AND key = ? AND until > ?", (kind, key, now)).fetchone()
            value = fn(json.loads(row[0]) if row else None)
            if value is None:
                conn.execute("DELETE FROM kept WHERE kind = ? AND key = ?", (kind, key))
            else:
                conn.execute("INSERT OR REPLACE INTO kept VALUES (?, ?, ?, ?)", (kind, key, json.dumps(value), now + ttl))
            return value

    def clear(self) -> None:
        with self._writing() as conn:
            conn.execute("DELETE FROM hits")
            conn.execute("DELETE FROM kept")
        self._swept = 0.0

    # -- "something changed": one number for all processes that only goes up --
    def bump(self, kind: str, key: str) -> int:
        with self._writing() as conn:
            conn.execute("DELETE FROM bumps WHERE kind = ? AND key = ?", (kind, key))
            return int(conn.execute("INSERT INTO bumps(kind, key) VALUES (?, ?)", (kind, key)).lastrowid or 0)

    def bump_of(self, kind: str, key: str) -> int:
        row = self.conn.execute("SELECT seq FROM bumps WHERE kind = ? AND key = ?", (kind, key)).fetchone()
        return int(row[0]) if row else 0

    def last_bump(self) -> int:
        return int(self.conn.execute("SELECT COALESCE(MAX(seq), 0) FROM bumps").fetchone()[0])

    def bumped_since(self, kind: str, seq: int) -> List[Tuple[int, str]]:
        return [(int(s), k) for s, k in self.conn.execute(
            "SELECT seq, key FROM bumps WHERE kind = ? AND seq > ? ORDER BY seq LIMIT 5000", (kind, seq))]


_made: Any = None
_made_for = ""
_make_lock = threading.Lock()


def shared() -> Any:
    """The one short memory: together with the other processes under `serve.py`, else this process's own."""
    global _made, _made_for
    folder = os.getenv(ENV_DIR, "")
    if _made is None or _made_for != folder:
        with _make_lock:
            if _made is None or _made_for != folder:
                _made = _Together(folder) if folder else _Here()
                _made_for = folder
    return _made


def start_word() -> str:
    """One word per start of the server, the same in all its processes."""
    return hashlib.sha256(os.getenv(ENV_DIR, "").encode()).hexdigest()[:12]


def many() -> bool:
    """True when other processes may be running beside this one."""
    return bool(os.getenv(ENV_DIR, ""))


class SharedDict:
    """A small dict of JSON values that all processes see. A value read is a copy: store it again after a change."""

    def __init__(self, kind: str, ttl: float) -> None:
        self.kind, self.ttl = kind, ttl

    def get(self, key: str, default: Any = None) -> Any:
        found = shared().get(self.kind, str(key))
        return default if found is None else found

    def __setitem__(self, key: str, value: Any) -> None:
        shared().put(self.kind, str(key), value, self.ttl)

    def pop(self, key: str, default: Any = None) -> Any:
        found = shared().pop(self.kind, str(key))
        return default if found is None else found

    def items(self) -> List[Tuple[str, Any]]:
        return shared().items(self.kind)

    def values(self) -> List[Any]:
        return [v for _, v in self.items()]

    def clear(self) -> None:
        for key, _ in self.items():
            self.pop(key)

    def __len__(self) -> int:
        return len(self.items())


_file_locks: Dict[str, threading.Lock] = {}


@contextlib.contextmanager
def one_at_a_time(name: str, *, wait: bool = True) -> Iterator[bool]:
    """One of these on the whole machine (a video being made takes all the power). Yields False when `wait` is off and
    somebody else has it."""
    with _make_lock:
        lock = _file_locks.setdefault(name, threading.Lock())
    if not lock.acquire(blocking=wait):
        yield False
        return
    handle: Optional[Any] = None
    try:
        folder = os.getenv(ENV_DIR, "")
        if folder:
            import fcntl

            handle = open(os.path.join(folder, "lock-" + "".join(c for c in name if c.isalnum() or c in "-_")), "w")
            try:
                fcntl.flock(handle, fcntl.LOCK_EX | (0 if wait else fcntl.LOCK_NB))
            except BlockingIOError:
                yield False
                return
        yield True
    finally:
        if handle is not None:
            handle.close()  # closing gives the lock back
        lock.release()
