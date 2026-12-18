"""All my shops (camera team slice 6, design section 7.13): an owner of many shops sees all of them; a manager sees
only the shops where they may read reports; staff see none. The shop needing help comes first."""

import sqlite3
from datetime import datetime

import pytest

from app.services import camera_jobs as cj
from app.services.camera_jobs import CameraJobs
from app.services.pos_store import PosStore

CEO, AREA, CASHIER = "owner-1", "9300009001", "9300009002"


@pytest.fixture()
def chain(tmp_path, monkeypatch):
    db = str(tmp_path / "t.db")
    store = PosStore(db)
    a = store.create_business(CEO, {"name": "Mart Vuyyuru", "state_code": "37", "template": "supermarket"})["id"]
    b = store.create_business(CEO, {"name": "Mart Gudivada", "state_code": "37", "template": "supermarket"})["id"]
    c = store.create_business(CEO, {"name": "Mart Machilipatnam", "state_code": "37", "template": "supermarket"})["id"]
    store.set_member(b, CEO, AREA, "manager")
    store.set_member(c, CEO, AREA, "manager")
    store.set_member(a, CEO, CASHIER, "cashier")
    now = datetime(2026, 12, 18, 12, 0, tzinfo=cj.IST)
    monkeypatch.setattr(cj, "_now", lambda: now)
    for biz, who in ((b, AREA), (c, AREA), (a, CASHIER)):
        with store._connect() as conn:
            store.role_of(conn, biz, who)
    jobs = CameraJobs(db, store)
    day = now.date().isoformat()

    def item(biz, kind, status, done_how="", mins=None):
        opened = "2026-12-18T11:00:00+05:30"
        done = f"2026-12-18T11:{mins:02d}:00+05:30" if mins is not None else None
        with sqlite3.connect(db) as conn:
            conn.execute("INSERT INTO camera_job_items (business_id, day, job, kind, place, src, status, opened_at,"
                         " done_at, done_how) VALUES (?, ?, 'bill', ?, 'shop', 'dvr', ?, ?, ?, ?)",
                         (biz, day, kind, status, opened, done, done_how))

    item(a, "queue", "done", "camera", 10)
    item(a, "rack_empty", "done", "hand", 20)
    item(b, "queue", "open")
    item(c, "smoke", "open")
    return jobs, (a, b, c)


def test_owner_sees_every_shop_with_the_one_needing_help_first(chain):
    jobs, (a, b, c) = chain
    out = jobs.chain(CEO)
    names = [r["name"] for r in out["mine"]]
    assert names[0] == "Mart Machilipatnam" and names[1] == "Mart Gudivada" and out["watched"] == []
    assert "Mart Machilipatnam" in out["help_en"] and "ఎర్ర అలారం 1" in out["help_te"]
    first = next(r for r in out["mine"] if r["id"] == a)
    assert (first["made"], first["camera"], first["hand"], first["avg_fix_min"]) == (2, 1, 1, 15)
    assert jobs.view(a, CEO)["chain_ok"] is True


def test_area_manager_sees_only_their_shops_and_staff_see_none(chain):
    jobs, (a, b, c) = chain
    area = jobs.chain(AREA)
    assert area["mine"] == [] and {r["id"] for r in area["watched"]} == {b, c}
    assert jobs.chain(CASHIER)["mine"] == [] and jobs.chain(CASHIER)["watched"] == []
    assert "chain_ok" not in jobs.view(a, CASHIER)
