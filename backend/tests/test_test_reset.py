"""Owner's test reset (owner 2026-12-07): every number that signed in starts again from step 1, the staff side /
Command Center / money records stay, nothing is reset without a verified backup, owner only."""
import dataclasses
import sqlite3
import uuid

import pytest
from fastapi.testclient import TestClient

from app.services import test_reset

OWNER_KEY = "owner-reset-key-" + uuid.uuid4().hex[:6]
OWNER = {"X-ASKODOX-Admin-Key": OWNER_KEY}
A, B = "app-phone-9000000001", "app-phone-9000000002"


def _db(path):
    conn = sqlite3.connect(path)
    for sql in (
        "CREATE TABLE auth_accounts (phone_key TEXT PRIMARY KEY, user_id TEXT NOT NULL, created_at TEXT, "
        "last_sign_in_at TEXT, sign_ins INTEGER)",
        "CREATE TABLE user_profiles (user_id TEXT PRIMARY KEY, name TEXT)",
        "CREATE TABLE signup_interviews (user_id TEXT, turns TEXT)",
        "CREATE TABLE pos_businesses (id TEXT PRIMARY KEY, owner_user_id TEXT NOT NULL, name TEXT)",
        "CREATE TABLE pos_products (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, name TEXT)",
        "CREATE TABLE shop_links (business_id TEXT, slug TEXT)",
        "CREATE TABLE svc_shops (id TEXT, business_id TEXT, owner_user_id TEXT, name TEXT)",
        "CREATE TABLE admin_staff (id TEXT, phone TEXT)",
        "CREATE TABLE ai_credit_ledger (ref TEXT, user_id TEXT, paise INTEGER)",
        "CREATE TABLE affiliate_products (id TEXT, title TEXT)",
        "CREATE TABLE someone_else (user_id TEXT)",
    ):
        conn.execute(sql)
    conn.executemany("INSERT INTO auth_accounts VALUES(?,?,'x','x',1)", [("9000000001", A), ("9000000002", B)])
    conn.executemany("INSERT INTO user_profiles VALUES(?,?)", [(A, "Ravi"), (B, "Sita")])
    conn.execute("INSERT INTO signup_interviews VALUES(?, '[]')", (A,))
    conn.execute("INSERT INTO pos_businesses VALUES('b1', ?, 'Ravi Chicken')", (A,))
    conn.execute("INSERT INTO pos_products VALUES('p1', 'b1', 'Curry cut')")
    conn.execute("INSERT INTO shop_links VALUES('b1', 'ravi-chicken')")
    conn.execute("INSERT INTO svc_shops VALUES('s1', 'b1', ?, 'Vignesh Utility Services')", (A,))
    conn.execute("INSERT INTO admin_staff VALUES('st1', '9000000009')")
    conn.execute("INSERT INTO ai_credit_ledger VALUES('r1', ?, 500)", (A,))
    conn.execute("INSERT INTO affiliate_products VALUES('i1', 'Saree')")
    conn.execute("INSERT INTO someone_else VALUES('anon-123')")
    conn.commit()
    conn.close()
    return str(path)


def _count(path, table):
    with sqlite3.connect(path) as conn:
        return conn.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0]


def test_plan_counts_and_changes_nothing(tmp_path):
    path = _db(tmp_path / "live.db")
    out = test_reset.plan(path)
    assert out["accounts"] == 2 and out["shops"] == 1
    assert out["rows"]["pos_products"] == 1 and out["rows"]["user_profiles"] == 2
    assert "svc_shops" not in out["rows"] and "ai_credit_ledger" not in out["rows"]
    assert _count(path, "user_profiles") == 2 and _count(path, "pos_products") == 1


def test_run_clears_logins_and_their_shops_but_keeps_staff_and_money(tmp_path):
    path = _db(tmp_path / "live.db")
    erased = []
    out = test_reset.run(path, lambda db, uid: erased.append(uid))
    assert sorted(erased) == [A, B], "each account goes through the same steps as Delete account"
    assert out["accounts"] == 2 and out["shops"] == 1
    for gone in ("auth_accounts", "user_profiles", "signup_interviews", "pos_businesses", "pos_products",
                 "shop_links"):
        assert _count(path, gone) == 0, gone
    for kept in ("svc_shops", "admin_staff", "ai_credit_ledger", "affiliate_products", "someone_else"):
        assert _count(path, kept) == 1, kept


@pytest.fixture()
def api(monkeypatch, tmp_path):
    from server import app, container

    live = _db(tmp_path / "prod-like.db")
    monkeypatch.setattr(container, "settings", dataclasses.replace(
        container.settings, admin_seed_key=OWNER_KEY, database_path=live))
    from app.repositories.command_center_repository import CommandCenterRepository

    repo = CommandCenterRepository(str(tmp_path / "cc.db"))
    monkeypatch.setattr(container, "command_center_repository", repo, raising=False)
    yield TestClient(app), repo, live


def test_reset_is_owner_only_needs_reset_and_a_good_backup(api, monkeypatch):
    client, repo, live = api
    from app.repositories.command_center_repository import PERMISSIONS
    from app.services import auto_backup

    assert client.get("/admin/cc/test-reset").status_code == 401
    staff = repo.create_staff("Full staff", "super_admin", list(PERMISSIONS), "owner")
    head = {"X-ASKODOX-Staff-Token": staff["token"]}
    assert client.get("/admin/cc/test-reset", headers=head).status_code == 403
    assert client.post("/admin/cc/test-reset", headers=head, json={"confirm": "RESET"}).status_code == 403

    assert client.get("/admin/cc/test-reset", headers=OWNER).json()["accounts"] == 2
    assert client.post("/admin/cc/test-reset", headers=OWNER, json={"confirm": "yes"}).status_code == 422

    monkeypatch.setattr(auto_backup, "run", lambda db, force=False: {"skipped": "not_configured"})
    resp = client.post("/admin/cc/test-reset", headers=OWNER, json={"confirm": "RESET"})
    assert resp.status_code == 409 and _count(live, "user_profiles") == 2, "no backup = nothing reset"

    monkeypatch.setattr(auto_backup, "run",
                        lambda db, force=False: {"status": "ok", "day": "2026-12-07", "object_key": "k"})
    done = client.post("/admin/cc/test-reset", headers=OWNER, json={"confirm": "RESET"}).json()
    assert done["accounts"] == 2 and done["backup"]["day"] == "2026-12-07"
    assert _count(live, "user_profiles") == 0 and _count(live, "svc_shops") == 1
