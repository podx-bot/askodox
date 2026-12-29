"""The short reel of an item, cut from the shop's video (owner 2026-12-04), is a FILE (full audit 2026-12-28).

It lay in the main database, up to 1.5 MB for each item: about thirty shops filled the 2 GB disk, every backup carried all of it, and
saving forty of them held every other save up. Now it is a file in ``item_reels/`` next to the database; the table keeps its name;
the job ``media_store`` moves it to the bucket like any other video.

* ``keep``     writes a new reel and gives its name (the row is written by the caller, in his own transaction);
* ``shown``    the answer for a player: the file, or the way to the bucket; ``read`` = the bytes, for our own cutting;
* ``let_go``   in the caller's transaction: these files are to go (disk and bucket, ``media_store.forget_marked``);
* ``tidy``     every two hours (tidy_up.py): reels that still lie in the database move out, a few at a time; the reel of an item that was
  taken off a month ago goes; a file that no row names goes (a shop removed with all its rows, a draft nobody said yes to).
"""
from __future__ import annotations

import os
import re
import sqlite3
import time
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Iterable, Optional, Set

from app.database.columns import add_columns
from app.services import media_store, volume

FOLDER = "item_reels"
TABLES = ("pos_product_clips", "pos_video_clip_drafts")
COLUMNS = tuple((table, "file", "TEXT NOT NULL DEFAULT ''") for table in TABLES)
MOVE_AT_ONCE = 12      # old rows in one round: about 18 MB at most
GONE_DAYS = 30         # an item switched off can come back with its reel this long
YOUNG_S = 3600         # a file this new may still wait for its row
_NAME = re.compile(r"[0-9a-f]{32}\.mp4")


def path_of(db_path: str, name: str) -> str:
    return os.path.join(os.path.dirname(os.path.abspath(str(db_path))), FOLDER, os.path.basename(name))


def keep(db_path: str, clip: bytes) -> str:
    name = f"{uuid.uuid4().hex}.mp4"
    volume.save_whole(path_of(db_path, name), clip)
    return name


def drop(db_path: str, names: Iterable[str]) -> None:
    """Files whose rows were never written."""
    for name in names:
        try:
            os.remove(path_of(db_path, name))
        except OSError:
            pass


def _file(row: Any) -> str:
    name = str(row["file"] or "") if "file" in row.keys() else ""
    return name if _NAME.fullmatch(name) else ""


def read(db_path: str, row: Any) -> bytes:
    """The bytes; b'' when the file cannot be fetched now."""
    name = _file(row)
    if not name:
        return bytes(row["clip"] or b"")
    path = path_of(db_path, name)
    if not media_store.ensure_local(db_path, path):
        return b""
    with open(path, "rb") as handle:
        return handle.read()


def shown(db_path: str, row: Any, request: Any, headers: Dict[str, str]) -> Optional[Any]:
    """The answer for a player, one part or all of it; None = it is not there."""
    from app.api.ranged import ranged

    name = _file(row)
    if name:
        return media_store.response(db_path, path_of(db_path, name), media_type="video/mp4", headers=headers)
    return ranged(request, bytes(row["clip"]), "video/mp4", headers) if row["clip"] else None


def let_go(conn: sqlite3.Connection, names: Iterable[str]) -> None:
    for name in {n for n in names if _NAME.fullmatch(str(n or ""))}:
        media_store.mark_forgotten(conn, FOLDER, name)


def _there(conn: sqlite3.Connection) -> Set[str]:
    have = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type = 'table' AND name IN (?, ?)", TABLES)}
    add_columns(conn, [column for column in COLUMNS if column[0] in have])
    return have


def _forget_rows(conn: sqlite3.Connection, table: str, where: str, args: Iterable[Any]) -> int:
    args = tuple(args)
    names = [r[0] for r in conn.execute(f"SELECT file FROM {table} WHERE {where}", args)]
    if not names:
        return 0
    let_go(conn, names)
    return conn.execute(f"DELETE FROM {table} WHERE {where}", args).rowcount


def forget_drafts(conn: sqlite3.Connection, before: str) -> int:
    return _forget_rows(conn, "pos_video_clip_drafts", "made_at < ?", (before,))


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """Account deletion: the reels of the shops this person owns."""
    if not conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'pos_businesses'").fetchone():
        return
    for table in _there(conn):
        _forget_rows(conn, table, "business_id IN (SELECT id FROM pos_businesses WHERE owner_user_id = ?)", (user,))


def tidy(db_path: str, *, now: Optional[datetime] = None, most: int = MOVE_AT_ONCE) -> Dict[str, int]:
    now = now or datetime.now(timezone.utc)
    out = {"moved": 0, "gone": 0, "lost": 0}
    with closing(sqlite3.connect(db_path, timeout=20, isolation_level=None)) as conn:
        have = _there(conn)
        if "pos_product_clips" in have:
            out["moved"] = _move_out(conn, db_path, most)
            old = ("product_id NOT IN (SELECT id FROM pos_products WHERE active = 1 OR updated_at >= ?)", ((now - timedelta(days=GONE_DAYS)).isoformat(),))
            if conn.execute(f"SELECT 1 FROM pos_product_clips WHERE {old[0]} LIMIT 1", old[1]).fetchone():
                conn.execute("BEGIN IMMEDIATE")
                out["gone"] = _forget_rows(conn, "pos_product_clips", *old)
                conn.execute("COMMIT")
        out["lost"] = _lost(conn, db_path, have)
    return out


def _move_out(conn: sqlite3.Connection, db_path: str, most: int) -> int:
    moved = 0
    ids = [r[0] for r in conn.execute("SELECT product_id FROM pos_product_clips WHERE file = '' AND length(clip) > 0 LIMIT ?", (most,))]
    for product_id in ids:
        row = conn.execute("SELECT clip FROM pos_product_clips WHERE product_id = ? AND file = ''", (product_id,)).fetchone()
        if row is None:
            continue
        if not volume.room_for(db_path, len(row[0]), reserve=100 * volume.MB):
            break  # the next round, when the media job has made room
        name = keep(db_path, bytes(row[0]))
        try:
            # Only the reel that was written out: one the shop saved meanwhile has its own file already.
            put = conn.execute("UPDATE pos_product_clips SET file = ?, clip = x'' WHERE product_id = ? AND file = '' AND clip = ?",
                               (name, product_id, row[0])).rowcount
        except sqlite3.Error:
            drop(db_path, [name])
            raise
        if not put:
            drop(db_path, [name])
        moved += put
    return moved


def _lost(conn: sqlite3.Connection, db_path: str, have: Set[str]) -> int:
    """Files (here or in the bucket) that no row names any more."""
    folder = os.path.dirname(path_of(db_path, "x"))
    names = set()
    for entry in os.scandir(folder) if os.path.isdir(folder) else ():
        try:
            if _NAME.fullmatch(entry.name) and time.time() - entry.stat().st_mtime > YOUNG_S:
                names.add(entry.name)
        except OSError:
            pass
    with closing(media_store._connect(db_path)) as media:  # makes the table when it is not there yet
        marked = {r[0]: r[1] for r in media.execute("SELECT name, forget_at FROM media_offload WHERE folder = ?", (FOLDER,))}
    names = {n for n in names | set(marked) if not marked.get(n)}
    if not names:
        return 0
    conn.execute("BEGIN IMMEDIATE")
    for table in have:
        names -= {r[0] for r in conn.execute(f"SELECT file FROM {table} WHERE file != ''")}
    let_go(conn, names)
    conn.execute("COMMIT")
    return len(names)
