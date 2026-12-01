"""Chats, home address and extra numbers are unreadable in a stolen copy of the database (field_crypt)."""
import sqlite3

import pytest

from app.services import field_crypt
from app.services import conversation_backup
from app.repositories.user_profile_repository import UserProfileRepository

KEY = "test-field-key-0123456789abcdefghij"


@pytest.fixture
def keyed(monkeypatch):
    monkeypatch.setenv("ASKODOX_FIELD_KEY", KEY)
    field_crypt.reset_for_tests()
    yield
    field_crypt.reset_for_tests()


@pytest.fixture
def no_key(monkeypatch):
    monkeypatch.delenv("ASKODOX_FIELD_KEY", raising=False)
    monkeypatch.delenv("ASKODOX_SECRETS_KEY", raising=False)
    field_crypt.reset_for_tests()
    yield
    field_crypt.reset_for_tests()


def test_seal_round_trip_and_plain_rows_still_read(keyed):
    sealed = field_crypt.seal("10-2 Gandhi road, Vuyyuru")
    assert sealed.startswith(field_crypt.PREFIX) and "Gandhi" not in sealed
    assert field_crypt.open_(sealed) == "10-2 Gandhi road, Vuyyuru"
    assert field_crypt.seal(sealed) == sealed  # never sealed twice
    assert field_crypt.open_("old plain row") == "old plain row"
    assert field_crypt.seal("") == "" and field_crypt.seal(None) is None


def test_no_key_keeps_working_in_plain(no_key):
    assert not field_crypt.active()
    assert field_crypt.seal("hello") == "hello"


def test_wrong_key_gives_empty_not_garbage(keyed, monkeypatch):
    sealed = field_crypt.seal("secret chat")
    monkeypatch.setenv("ASKODOX_FIELD_KEY", "another-key-9876543210zyxwvutsrqpo")
    field_crypt.reset_for_tests()
    assert field_crypt.open_(sealed) == ""


def _raw(db, sql):
    conn = sqlite3.connect(db)
    try:
        return conn.execute(sql).fetchone()
    finally:
        conn.close()


def test_chat_backup_is_sealed_in_the_file(keyed, tmp_path):
    db = str(tmp_path / "a.db")
    snap = {"title": "need a fridge under 20000", "status": "active", "updatedAt": "2026-12-01T05:00:00Z",
            "turns": [{"text": "my phone 9876543210"}]}
    conversation_backup.save(db, "u1", "c1", snap)
    title, raw = _raw(db, "SELECT title, snapshot FROM conversation_backups")
    assert "fridge" not in title and "9876543210" not in raw
    assert conversation_backup.list_all(db, "u1")[0]["title"] == "need a fridge under 20000"
    assert "fridge" in conversation_backup.recent_requests(db, "u1")[0]
    assert field_crypt.seal_existing(db).get("conversation_backups") == 0  # already sealed


def test_profile_address_and_phones_sealed(keyed, tmp_path):
    db = str(tmp_path / "p.db")
    repo = UserProfileRepository(db)
    repo.update("u1", {"name": "Ravi", "address": "Main road, Vuyyuru",
                       "phones": [{"kind": "work", "number": "9000000001"}],
                       "addresses": [{"kind": "home", "text": "Main road, Vuyyuru"}]})
    name, address, phones = _raw(db, "SELECT name, address, phones_json FROM user_profiles")
    assert name == "Ravi"  # names stay searchable
    assert "Vuyyuru" not in address and "9000000001" not in phones
    got = repo.get("u1")
    assert got["address"] == "Main road, Vuyyuru"
    assert got["phones"][0]["number"] == "9000000001"
    assert got["addresses"][0]["text"] == "Main road, Vuyyuru"


def test_old_plain_rows_get_sealed_by_the_job(no_key, tmp_path, monkeypatch):
    db = str(tmp_path / "o.db")
    repo = UserProfileRepository(db)
    repo.update("u1", {"address": "Old plain address"})
    assert _raw(db, "SELECT address FROM user_profiles")[0] == "Old plain address"
    monkeypatch.setenv("ASKODOX_FIELD_KEY", KEY)
    field_crypt.reset_for_tests()
    done = field_crypt.seal_existing(db)
    assert done.get("user_profiles") == 1
    assert _raw(db, "SELECT address FROM user_profiles")[0].startswith(field_crypt.PREFIX)
    assert repo.get("u1")["address"] == "Old plain address"
    assert field_crypt.seal_existing(db).get("user_profiles") == 0
    share = {(r["table"], r["column"]): r for r in field_crypt.sealed_share(db)}
    assert share[("user_profiles", "address")]["sealed"] == 1
