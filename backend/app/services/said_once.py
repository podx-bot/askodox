"""ONE yes is saved ONCE, also when the phone never got the answer (full audit 2026-12-28).

On weak net the server has saved the fee but the answer is lost on the way; the app says "please tap again", and the second
tap wrote a second fee, a second advance, a second renewal. The phone now makes ONE id for one intention (`client_txn_id`)
and keeps it until an answer comes. Here the id is remembered with the save itself, in the same transaction, so the second
tap gives back the first answer and changes nothing.

    with store._tx() as conn:
        store._require(...)                                       # the permission first, also for a repeat
        was = said_once.seen(conn, business_id, "renew", member_id, txn)
        if was is None:
            ... save ...
            said_once.keep(conn, business_id, "renew", member_id, txn, {...}, now)

No id (an older phone) = saved as before. What is kept holds no name and no number, and goes after a month."""
from __future__ import annotations

import json
import re
import sqlite3
from datetime import datetime, timedelta
from typing import Any, Dict, Optional

from app.services.pos_store import PosError

SCHEMA = ("CREATE TABLE IF NOT EXISTS pos_said_once (business_id TEXT NOT NULL, txn TEXT NOT NULL, kind TEXT NOT NULL,"
          " about TEXT NOT NULL, facts TEXT NOT NULL DEFAULT '{}', at TEXT NOT NULL, PRIMARY KEY (business_id, txn))")
INDEX = "CREATE INDEX IF NOT EXISTS idx_pos_said_once_at ON pos_said_once(at)"
KEEP_DAYS = 30


def clean(txn: Any) -> str:
    return re.sub(r"\s+", "", str(txn or ""))[:64]


def seen(conn: sqlite3.Connection, business_id: str, kind: str, about: str, txn: Any) -> Optional[Dict[str, Any]]:
    """What the first try saved, or None = not saved yet. The same id for ANOTHER thing is refused, never mixed up."""
    txn = clean(txn)
    if not txn:
        return None
    conn.execute(SCHEMA)
    row = conn.execute("SELECT kind, about, facts FROM pos_said_once WHERE business_id = ? AND txn = ?",
                       (business_id, txn)).fetchone()
    if row is None:
        return None
    if (row["kind"], row["about"]) != (kind, str(about)):
        raise PosError(409, "client_txn_id", "This transaction id was already used.")
    return json.loads(row["facts"] or "{}")


def keep(conn: sqlite3.Connection, business_id: str, kind: str, about: str, txn: Any, facts: Dict[str, Any], now: str) -> None:
    txn = clean(txn)
    if not txn:
        return
    conn.execute(SCHEMA)
    conn.execute(INDEX)
    conn.execute("DELETE FROM pos_said_once WHERE at < ?",
                 ((datetime.fromisoformat(now) - timedelta(days=KEEP_DAYS)).isoformat(),))
    conn.execute("INSERT INTO pos_said_once (business_id, txn, kind, about, facts, at) VALUES (?, ?, ?, ?, ?, ?)",
                 (business_id, txn, kind, str(about), json.dumps(facts), now))
