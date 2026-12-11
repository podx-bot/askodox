"""Speed fix 1 (owner 2026-12-10, fast app open): the session revocation lookups that run on every signed request
keep one connection per worker thread, and the outermost middleware no longer touches the database. Signed-out and
deleted sessions must still be refused, and a replaced database file must still work."""
import dataclasses
import os
import threading
import time

from fastapi.testclient import TestClient


def _env(monkeypatch, tmp_path):
    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings,
                                                                   database_path=str(tmp_path / "fast.db")))
    monkeypatch.setattr(container, "platform", None, raising=False)
    # Another test module may have built a second app (its own container) and replaced the global hook; use the
    # same hook app_factory installs, bound to THIS container, for this test only.
    from app.api.routes.account_privacy import deleted_before
    from app.api.routes.auth_session import logged_out
    from app.api.routes.platform import revocation_check
    from app.services import session_tokens

    monkeypatch.setattr(session_tokens, "_revoked", revocation_check(
        container, lambda db, user, issued: deleted_before(db, user, issued) or logged_out(db, user, issued)))
    rate_limit.reset_for_tests()
    secret = container.settings.session_token_secret
    return TestClient(app), container, (lambda user: {"Authorization": f"Bearer {issue_token(user, secret)}"})


def test_signed_out_and_deleted_sessions_are_still_refused(monkeypatch, tmp_path):
    client, _, auth = _env(monkeypatch, tmp_path)
    me, other = "app-phone-9440000811", "app-phone-9440000812"
    mine = auth(me)
    for _ in range(3):  # the thread's connection is reused between requests
        assert client.get("/api/me/session", headers=mine).status_code == 200
    assert client.post("/api/me/logout", headers=mine, json={}).status_code == 200
    assert client.get("/api/me/session", headers=mine).status_code == 401, "a signed-out session stays out"
    theirs = auth(other)
    assert client.get("/api/me/session", headers=theirs).status_code == 200
    assert client.delete("/api/me?confirm=DELETE", headers=theirs).status_code == 200
    assert client.get("/api/me/session", headers=theirs).status_code == 401, "a deleted account's session stays out"


def test_replaced_database_file_gets_a_new_connection(tmp_path):
    from app.api.routes.account_privacy import deleted_before
    from app.api.routes.auth_session import logged_out
    from app.database import reader

    db = str(tmp_path / "swap.db")
    assert deleted_before(db, "u1", int(time.time())) is False
    assert logged_out(db, "u1", 1) is False
    first = reader.read_conn(db)
    assert reader.read_conn(db) is first, "same thread, same file: one connection"
    os.remove(db)
    import sqlite3

    with sqlite3.connect(db) as conn:  # a restored file without the tables
        conn.execute("CREATE TABLE other (x)")
    assert logged_out(db, "u1", 1) is False and deleted_before(db, "u1", 1) is False, "tables made again"
    assert reader.read_conn(db) is not first
    with sqlite3.connect(db) as conn:
        conn.execute("INSERT INTO session_logouts VALUES ('u1', 1, 2)")
    assert logged_out(db, "u1", 1) is True, "a row written by another connection is seen at once"


def test_each_thread_keeps_its_own_connection(tmp_path):
    from app.database import reader

    db = str(tmp_path / "threads.db")
    seen = []
    worker = threading.Thread(target=lambda: seen.append(reader.read_conn(db)))
    worker.start()
    worker.join()
    assert seen[0] is not reader.read_conn(db)
    for i in range(10):  # tests make many files; a thread keeps only a few open
        reader.read_conn(str(tmp_path / f"f{i}.db"))
    assert len(reader._local.conns) <= reader._MAX_FILES


def test_usage_middleware_does_not_look_up_revocation(monkeypatch):
    from app.services import session_tokens

    calls = []
    monkeypatch.setattr(session_tokens, "_revoked", lambda user, issued: calls.append(user) or True)
    token = session_tokens.issue_token("app-phone-9440000813", "s")
    assert session_tokens.verify_token(token, "s", check_revoked=False) == "app-phone-9440000813"
    assert calls == []
    assert session_tokens.verify_token(token, "s") is None, "routes still refuse a revoked session"
    assert calls == ["app-phone-9440000813"]
