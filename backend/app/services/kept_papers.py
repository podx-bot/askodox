"""Papers a person keeps (owner 2026-12-25: "does a patient have a printer? WhatsApp, or our own history, the patient's in there"): an OP slip,
a ticket, a bill with a guarantee stays with the one it belongs to, to be shown on the phone, also months later in another talk. Sealed; only
its own person can open it. Today the demo shop fills it; a real shop's papers go in by the same door."""
from __future__ import annotations

import json
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from app.services import field_crypt

KEEP_DAYS = 180
MOST = 60  # of one person


class KeptPapers:
    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        with closing(self._connect()) as conn:
            conn.execute("""CREATE TABLE IF NOT EXISTS kept_papers (
                user_id TEXT NOT NULL, no TEXT NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (user_id, no))""")
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=15)
        conn.row_factory = sqlite3.Row
        return conn

    def keep(self, user: str, bill: dict[str, Any], demo: bool = True) -> None:
        if not bill.get("no"):
            return
        now = datetime.now(timezone.utc)
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM kept_papers WHERE at < ?", ((now - timedelta(days=KEEP_DAYS)).isoformat(),))
            conn.execute("INSERT INTO kept_papers(user_id, no, body, at) VALUES(?,?,?,?) ON CONFLICT(user_id, no) DO UPDATE SET body=excluded.body",
                         (user, str(bill["no"]), field_crypt.seal(json.dumps({**bill, "demo": demo}, ensure_ascii=False)), now.isoformat()))
            conn.execute("DELETE FROM kept_papers WHERE user_id=? AND no NOT IN (SELECT no FROM kept_papers WHERE user_id=? ORDER BY at DESC LIMIT ?)", (user, user, MOST))
            conn.commit()

    def mine(self, user: str, limit: int = MOST) -> list[dict[str, Any]]:
        since = (datetime.now(timezone.utc) - timedelta(days=KEEP_DAYS)).isoformat()
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT body FROM kept_papers WHERE user_id=? AND at >= ? ORDER BY at DESC LIMIT ?", (user, since, limit)).fetchall()
        return [json.loads(field_crypt.open_(r["body"])) for r in rows]


def line(bill: dict[str, Any]) -> str:
    """One paper in a line, for the brain that has to find the right one."""
    person = (bill.get("buyer") or {}).get("name") or ""
    turn = bill.get("turn") or {}
    return "; ".join(p for p in (
        str(bill.get("no") or ""), str(bill.get("paper_called") or "bill"), str(bill.get("shop") or ""), f"for {person}" if person else "",
        ", ".join(str(row.get("name") or "") for row in (bill.get("lines") or [])[:3]), str(turn.get("at") or ""), f"given on {bill.get('date')}" if bill.get("date") else "") if p)


def find(papers: list[dict[str, Any]], no: str) -> Optional[dict[str, Any]]:
    return next((p for p in papers if p.get("no") == no), None)


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """Account deletion (inside the caller's transaction)."""
    if conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='kept_papers'").fetchone():
        conn.execute("DELETE FROM kept_papers WHERE user_id=?", (user,))
