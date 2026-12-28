"""Chat history backup per account, so History survives uninstall / reinstall /
a new phone. The app keeps its own copy (fast, offline) and mirrors every saved
conversation here; after a fresh install it restores from here.

Stored as the app's own opaque snapshot (the user's own conversations), at most
MAX_CONVERSATIONS per account (oldest dropped) and MAX_BYTES each. Exported with
the account (table has user_id) and deleted with it (account_privacy).

Room (full audit 2026-12-28): a phone keeps and asks for 50 chats, so 60 are kept here, and never more than ACCOUNT_BYTES
for one account. Each is packed small before it is sealed (field_crypt.seal), about 5 times less than before.
"""
from __future__ import annotations

import json
import sqlite3
import time
from contextlib import closing
from typing import Any, Dict, List

from app.services.field_crypt import PREFIX, SMALL, open_, seal

MAX_CONVERSATIONS = 60
MAX_BYTES = 400_000
ACCOUNT_BYTES = 8_000_000  # as stored; the newest chat always stays

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS conversation_backups (user_id TEXT NOT NULL, conversation_id TEXT NOT NULL,"
    " title TEXT NOT NULL DEFAULT '', status TEXT NOT NULL DEFAULT 'active', updated_at TEXT NOT NULL,"
    " snapshot TEXT NOT NULL, saved_at REAL NOT NULL, PRIMARY KEY (user_id, conversation_id))"
)


class BackupError(ValueError):
    pass


def _connect(db_path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db_path)
    conn.row_factory = sqlite3.Row
    conn.execute(SCHEMA)
    return conn


def save(db_path: str, user_id: str, conversation_id: str, snapshot: Dict[str, Any]) -> Dict[str, Any]:
    cid = str(conversation_id or "").strip()[:80]
    if not cid:
        raise BackupError("conversation id missing")
    raw = json.dumps(snapshot, ensure_ascii=False, separators=(",", ":"))
    if len(raw.encode("utf-8")) > MAX_BYTES:
        raise BackupError("conversation too large to back up")
    title = str(snapshot.get("title") or "")[:200]
    status = str(snapshot.get("status") or "active")[:20]
    updated = str(snapshot.get("updatedAt") or "")[:40]
    with closing(_connect(db_path)) as conn:
        existing = conn.execute("SELECT updated_at FROM conversation_backups WHERE user_id=? AND conversation_id=?",
                                (user_id, cid)).fetchone()
        if existing is not None and existing["updated_at"] > updated:
            return {"saved": False, "reason": "newer_copy_kept", "id": cid}  # an older phone copy never wins
        # saved_at moves only when the chat really changed (a re-sync of the same copy keeps it), so a cleared
        # personalization is not brought back by a phone re-sending old chats.
        conn.execute("INSERT INTO conversation_backups (user_id, conversation_id, title, status, updated_at, snapshot,"
                     " saved_at) VALUES (?,?,?,?,?,?,?) ON CONFLICT(user_id, conversation_id) DO UPDATE SET title ="
                     " excluded.title, status = excluded.status, snapshot = excluded.snapshot, saved_at = CASE WHEN"
                     " excluded.updated_at > conversation_backups.updated_at THEN excluded.saved_at ELSE"
                     " conversation_backups.saved_at END, updated_at = excluded.updated_at",
                     (user_id, cid, seal(title), status, updated, seal(raw), time.time()))
        conn.execute("DELETE FROM conversation_backups WHERE user_id=? AND conversation_id NOT IN (SELECT conversation_id"
                     " FROM conversation_backups WHERE user_id=? ORDER BY updated_at DESC LIMIT ?)",
                     (user_id, user_id, MAX_CONVERSATIONS))
        room, gone = ACCOUNT_BYTES, []
        # A chat sealed before packing existed counts as small as it is going to be (field_crypt.pack_existing): on the day
        # this came, a person with many long chats must not lose the older ones.
        size = f"length(snapshot) / CASE WHEN snapshot LIKE '{PREFIX}%' AND snapshot NOT LIKE '{SMALL}%' THEN 5 ELSE 1 END"
        for place, row in enumerate(conn.execute(f"SELECT conversation_id, {size} size FROM conversation_backups"
                                                 " WHERE user_id=? ORDER BY updated_at DESC", (user_id,)).fetchall()):
            room -= int(row["size"] or 0)
            if room < 0 and place:
                gone.append(row["conversation_id"])
        conn.executemany("DELETE FROM conversation_backups WHERE user_id=? AND conversation_id=?", [(user_id, c) for c in gone])
        conn.commit()
    return {"saved": True, "id": cid}


def known(db_path: str, user_id: str) -> List[Dict[str, str]]:
    """Id and time of every kept chat, newest first: the phone then asks only for what it does not have."""
    with closing(_connect(db_path)) as conn:
        return [{"id": r["conversation_id"], "updated_at": r["updated_at"]} for r in conn.execute(
            "SELECT conversation_id, updated_at FROM conversation_backups WHERE user_id=? ORDER BY updated_at DESC LIMIT ?",
            (user_id, MAX_CONVERSATIONS))]


def some(db_path: str, user_id: str, ids: List[str]) -> List[Dict[str, Any]]:
    """These chats of this account, whole."""
    if not ids:
        return []
    with closing(_connect(db_path)) as conn:
        rows = conn.execute("SELECT snapshot FROM conversation_backups WHERE user_id=? AND conversation_id IN"
                            f" ({','.join('?' * len(ids))}) ORDER BY updated_at DESC", (user_id, *ids)).fetchall()
    return _opened(rows)


def list_all(db_path: str, user_id: str, limit: int = 50) -> List[Dict[str, Any]]:
    with closing(_connect(db_path)) as conn:
        rows = conn.execute("SELECT snapshot FROM conversation_backups WHERE user_id=? ORDER BY updated_at DESC LIMIT ?",
                            (user_id, max(1, min(limit, MAX_CONVERSATIONS)))).fetchall()
    return _opened(rows)


def _opened(rows: List[sqlite3.Row]) -> List[Dict[str, Any]]:
    out = []
    for r in rows:
        try:
            out.append(json.loads(open_(r["snapshot"])))
        except ValueError:
            continue
    return out


def delete(db_path: str, user_id: str, conversation_id: str | None = None) -> int:
    with closing(_connect(db_path)) as conn:
        if conversation_id is None:
            n = conn.execute("DELETE FROM conversation_backups WHERE user_id=?", (user_id,)).rowcount
        else:
            n = conn.execute("DELETE FROM conversation_backups WHERE user_id=? AND conversation_id=?",
                             (user_id, conversation_id)).rowcount
        conn.commit()
    return n


def recent_requests(db_path: str, user_id: str, limit: int = 8, *, since: float | None = None) -> List[str]:
    """Short lines of what this user asked before (their own words, newest first) for the brain.
    ``since`` (server epoch): only chats saved after it -- the person cleared their personalization then."""
    lines: List[str] = []
    with closing(_connect(db_path)) as conn:
        rows = conn.execute("SELECT title, status, updated_at FROM conversation_backups WHERE user_id=? AND title != ''"
                            " AND (? IS NULL OR saved_at > ?) ORDER BY updated_at DESC LIMIT ?",
                            (user_id, since, since, limit)).fetchall()
    for r in rows:
        title = open_(r["title"])
        if title:
            lines.append(f"{r['updated_at'][:10]}: asked about \"{title[:120]}\" ({r['status']})")
    return lines
