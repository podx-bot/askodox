import sqlite3

import pytest

from app.database.columns import add_column


def test_the_second_of_two_people_at_once_goes_on():
    conn = sqlite3.connect(":memory:")
    conn.execute("CREATE TABLE t (a TEXT)")
    assert add_column(conn, "ALTER TABLE t ADD COLUMN b TEXT") is True and add_column(conn, "ALTER TABLE t ADD COLUMN b TEXT") is False
    with pytest.raises(sqlite3.OperationalError):
        add_column(conn, "ALTER TABLE gone ADD COLUMN b TEXT")
