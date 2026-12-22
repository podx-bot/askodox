import sqlite3

from app.database import sqlite_defaults


def test_every_connect_waits_for_a_busy_database(tmp_path):
    sqlite_defaults.install()
    path = str(tmp_path / "x.db")
    holder = sqlite3.connect(path, timeout=1)
    holder.execute("CREATE TABLE t (a)")
    holder.execute("BEGIN IMMEDIATE")
    seen = {}
    original = sqlite_defaults._original

    def spy(*args, **kwargs):
        seen.update(kwargs)
        return original(*args, **kwargs)

    sqlite_defaults._original = spy
    try:
        sqlite3.connect(path).close()
        assert seen["timeout"] == sqlite_defaults.BUSY_WAIT
        seen.clear()
        sqlite3.connect(path, timeout=2).close()
        assert seen["timeout"] == 2
    finally:
        sqlite_defaults._original = original
        holder.execute("ROLLBACK")
        holder.close()
