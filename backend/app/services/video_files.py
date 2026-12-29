"""Which stored files belong to a video, and when they may go (full audit 2026-12-28).

A person who takes a video off, or deletes the account, is told it is gone. So its files go too: the upload, the copy with the
ASKODOX mark and the picture, from the disk at once and from the bucket with the next run of the media job. File names are
made from what is inside, so two records can share one file: it stays while any other video or Studio product uses it.
"""
from __future__ import annotations

import json
import re
import sqlite3
from typing import Any, Dict, Iterable, List, Set

FOLDER = "video_uploads"
_NAME = re.compile(r"/media/videos/([0-9a-f]{32}\.(?:mp4|webm|jpg|png))(?:$|[?#])")


def names_of(data: Dict[str, Any]) -> Set[str]:
    found: Set[str] = set()
    for key in ("url", "original_url", "thumbnail_url"):
        match = _NAME.search(str((data or {}).get(key) or ""))
        if match:
            found.add(match.group(1))
    return found


def _tables(conn: sqlite3.Connection) -> Set[str]:
    return {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}


def _data(text: Any) -> Dict[str, Any]:
    try:
        found = json.loads(text or "{}")
    except ValueError:
        return {}
    return found if isinstance(found, dict) else {}


def in_use(conn: sqlite3.Connection, names: Iterable[str]) -> Set[str]:
    """Those of ``names`` that a video still there (any state but taken off) or a Studio product points to."""
    names, used, tables = set(names), set(), _tables(conn)
    if names and "pf_records" in tables:
        for (text,) in conn.execute("SELECT data_json FROM pf_records WHERE resource='videos' AND archived=0"):
            used |= names & names_of(_data(text))
    if names and "studio_purchases" in tables:
        have = {r[1] for r in conn.execute("PRAGMA table_info(studio_purchases)")}
        for column in {"video_file", "edited_file"} & have:
            used |= names & {str(r[0]) for r in conn.execute(f"SELECT {column} FROM studio_purchases WHERE {column} != ''")}
    return used


def let_go(conn: sqlite3.Connection, names: Iterable[str]) -> List[str]:
    """Marks the files that nobody else uses; ``media_store.forget_marked`` removes them after the commit."""
    from app.services import media_store

    names = set(names)
    gone = sorted(names - in_use(conn, names))
    for name in gone:
        media_store.mark_forgotten(conn, FOLDER, name)
    return gone


def erase_in(conn: sqlite3.Connection, user: str) -> int:
    """Account deletion: the person's videos leave the app, their files are marked, their questions about videos go."""
    tables, names, taken = _tables(conn), set(), 0
    if "pf_records" in tables:
        rows = conn.execute("SELECT id, data_json FROM pf_records WHERE resource='videos' AND owner_ref=?", (user,)).fetchall()
        for _id, text in rows:
            names |= names_of(_data(text))
        taken = conn.execute("UPDATE pf_records SET archived=1, version=version+1 WHERE resource='videos' AND owner_ref=?"
                             " AND archived=0", (user,)).rowcount
        let_go(conn, names)
    if "video_messages" in tables:
        conn.execute("DELETE FROM video_messages WHERE sender=? OR owner=?", (user, user))
    if "video_reports" in tables:
        conn.execute("DELETE FROM video_reports WHERE reporter=?", (user,))
    return taken


def left_behind(conn: sqlite3.Connection) -> int:
    """Once: files of videos that people took off, or whose account was deleted, before this existed."""
    from app.services import media_store

    if media_store.done_once(conn, "videos_taken_off_before"):
        return 0
    tables, names = _tables(conn), set()
    if "pf_records" in tables and "pf_record_history" in tables:
        for record_id, owner, text, archived, made in conn.execute(
                "SELECT id, owner_ref, data_json, archived, created_at FROM pf_records WHERE resource='videos' AND"
                " owner_ref LIKE 'app-%'").fetchall():
            last = conn.execute("SELECT action, actor FROM pf_record_history WHERE record_id=? ORDER BY id DESC LIMIT 1",
                                (record_id,)).fetchone()
            own = bool(archived and last and last[0] == "archive" and last[1] == f"user:{owner}")
            left = conn.execute("SELECT 1 FROM account_deletions WHERE user_id=? AND datetime(deleted_at, 'unixepoch') >"
                                " datetime(?)", (owner, made)).fetchone() if "account_deletions" in tables else None
            if left:
                conn.execute("UPDATE pf_records SET archived=1, version=version+1 WHERE id=? AND archived=0", (record_id,))
            if own or left:
                names |= names_of(_data(text))
    media_store.mark_once(conn, "videos_taken_off_before")
    return len(let_go(conn, names))
