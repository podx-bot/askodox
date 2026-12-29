"""Adding tables, indexes and columns when two requests come at the same instant right after a new version starts: the second
finds the column there already, and that is fine (real-model check 2026-12-27, four people at once). Every ALTER TABLE ... ADD
COLUMN of the server goes through here (full audit 2026-12-28; tests/test_audit_shop_money.py refuses a bare one)."""
from __future__ import annotations

import re
import sqlite3
from typing import Any, Callable, Dict, Iterable, List, Sequence, Tuple

Column = Tuple[str, str, str]  # table, column, its SQL type and default
_MADE = re.compile(r"CREATE (?:UNIQUE )?(?:TABLE|INDEX) IF NOT EXISTS (\w+)")


def add_column(conn: sqlite3.Connection, sql: str) -> bool:
    """Runs one ALTER TABLE ... ADD COLUMN; False = somebody else added it a moment ago."""
    try:
        conn.execute(sql)
        return True
    except sqlite3.OperationalError as error:
        if "duplicate column name" not in str(error):
            raise
        return False


def missing_columns(conn: sqlite3.Connection, columns: Iterable[Column]) -> List[Column]:
    """Which of these the database does not have yet. A table that is not there at all is left out: whoever makes it adds them."""
    have: Dict[str, set] = {}
    out: List[Column] = []
    for table, column, decl in columns:
        if table not in have:
            have[table] = {r[1] for r in conn.execute(f"PRAGMA table_info({table})")}
        if have[table] and column not in have[table]:
            out.append((table, column, decl))
    return out


def add_columns(conn: sqlite3.Connection, columns: Iterable[Column]) -> List[Column]:
    """Adds what is missing; returns what THIS caller added."""
    return [(table, column, decl) for table, column, decl in missing_columns(conn, columns)
            if add_column(conn, f"ALTER TABLE {table} ADD COLUMN {column} {decl}")]


def build(connect: Callable[[], Any], tables: Sequence[str], columns: Sequence[Column] = (), indexes: Sequence[str] = (),
          when_added: Callable[[Any, List[Column]], None] = lambda conn, added: None) -> None:
    """Tables, then new columns, then the indexes that need them. Normally two short reads and nothing is written; only when
    something is missing is the database taken for writing, looked at AGAIN, and everything done in ONE transaction. So of
    many people at once one builds and the rest find it ready, and a repair that belongs to a new column (``when_added``) is
    never lost between the two (full audit 2026-12-28)."""
    names = {m.group(1) for sql in (*tables, *indexes) for m in [_MADE.search(sql)] if m}

    def ready(conn: Any) -> bool:
        have = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type IN ('table', 'index')")}
        return names <= have and not missing_columns(conn, columns)

    conn = connect()
    try:
        if ready(conn):
            return
        if conn.in_transaction:
            conn.commit()
        conn.execute("BEGIN IMMEDIATE")
        try:
            for sql in tables:
                conn.execute(sql)
            when_added(conn, add_columns(conn, columns))
            for sql in indexes:
                conn.execute(sql)
            conn.execute("COMMIT")
        except BaseException:
            conn.execute("ROLLBACK")
            raise
    finally:
        conn.close()
