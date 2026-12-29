"""Changing something only when there is something to change (full audit 2026-12-28).

An ``UPDATE`` or ``DELETE`` that finds no row still takes the whole database for writing. Pages that only show something closed
old bookings, asks or offers on the way like this, at every look: while one save was slow the counter's payments, the tables and
the bookings of every shop stood still too. Here the row is looked for first; reading never waits for anybody.

The change itself stays one statement that names what it wants, so two people at once do no harm.
"""
from __future__ import annotations

from typing import Any, Sequence


def update(conn: Any, table: str, change: str, change_args: Sequence[Any], where: str, where_args: Sequence[Any] = ()) -> int:
    """``UPDATE table SET change WHERE where``; how many rows were changed."""
    if conn.execute(f"SELECT 1 FROM {table} WHERE {where} LIMIT 1", tuple(where_args)).fetchone() is None:
        return 0
    return conn.execute(f"UPDATE {table} SET {change} WHERE {where}", (*change_args, *where_args)).rowcount


def delete(conn: Any, table: str, where: str, where_args: Sequence[Any] = ()) -> int:
    if conn.execute(f"SELECT 1 FROM {table} WHERE {where} LIMIT 1", tuple(where_args)).fetchone() is None:
        return 0
    return conn.execute(f"DELETE FROM {table} WHERE {where}", tuple(where_args)).rowcount
