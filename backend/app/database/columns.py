"""Adding a column when two requests come at the same instant right after a new version starts: the second finds it there already,
and that is fine (real-model check 2026-12-27, four people at once)."""
from __future__ import annotations

import sqlite3


def add_column(conn: sqlite3.Connection, sql: str) -> bool:
    """Runs one ALTER TABLE ... ADD COLUMN; False = somebody else added it a moment ago."""
    try:
        conn.execute(sql)
        return True
    except sqlite3.OperationalError as error:
        if "duplicate column name" not in str(error):
            raise
        return False
