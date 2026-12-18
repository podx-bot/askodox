"""Camera team slice 5 (docs/designs/camera-team-more, section 7 binding 11-12): the boss's team report counts expired,
expiring-in-7-days and slow goods; any member asks "where is X?" and gets stock + the camera racks with that word.
Exact counts only with the stock permission; no AI call."""

import json
import sqlite3
from datetime import datetime, timedelta

import pytest

from app.services import camera_jobs as cj
from app.services import shop_cameras as sc
from app.services.camera_jobs import CameraJobs, JobsError
from app.services.pos_store import PosStore
from app.services.shop_cameras import ShopCameras

OWNER, HELPER, WAITER = "owner-1", "9300007004", "9300007005"
DAY = "2026-12-18"


@pytest.fixture()
def shop(tmp_path, monkeypatch):
    db = str(tmp_path / "t.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Big Mart", "state_code": "37", "template": "kirana"})["id"]
    store.set_member(biz, OWNER, HELPER, "attendant")
    store.set_member(biz, OWNER, WAITER, "waiter")
    now = datetime(2026, 12, 18, 11, 0, tzinfo=cj.IST)
    for mod in (cj, sc):
        monkeypatch.setattr(mod, "_now", lambda: now)
    for who in (HELPER, WAITER):
        with store._connect() as conn:
            store.role_of(conn, biz, who)
    ShopCameras(db, store).save(biz, OWNER, brand="cpplus", every_min=15, learn_ok=False,
                                cameras=[{"cam_no": 1, "name": "Aisle 4", "role": "rack", "racks": ["Oil", "Rice"]}])
    return CameraJobs(db, store), biz, db


def _product(db, biz, pid, name, qty, created="2026-10-01", low=0, expiry=None, track=1):
    with sqlite3.connect(db) as conn:
        conn.execute("INSERT INTO pos_products (id, business_id, name, unit, price_paise, track_stock, low_stock_milli,"
                     " created_at, updated_at) VALUES (?, ?, ?, 'pcs', 1000, ?, ?, ?, ?)",
                     (pid, biz, name, track, low, created, created))
        if qty:
            conn.execute("INSERT INTO pos_stock_moves (business_id, product_id, qty_milli, kind, at, created_by, batch_no,"
                         " expiry_date) VALUES (?, ?, ?, 'in', ?, 'o', ?, ?)",
                         (biz, pid, qty, created, "B1" if expiry else None, expiry))


def _bill(db, biz, n, day, pid):
    with sqlite3.connect(db) as conn:
        conn.execute("INSERT INTO pos_invoices (id, business_id, doc_kind, document_type, number, series, fy, issued_at,"
                     " local_date, customer_snapshot, business_snapshot, place_of_supply, mode, totals, rate_summary,"
                     " rules_version, status, client_txn_id, payload_digest, created_by, synced_at) VALUES (?, ?,"
                     " 'invoice', 'tax', ?, 'A', '26', ?, ?, '{}', '{}', '37', 'b2c', '{}', '[]', '1', 'issued', ?, 'd',"
                     " 'o', ?)", (f"inv{n}", biz, str(n), day, day, f"t{n}", day))
        conn.execute("INSERT INTO pos_invoice_lines (invoice_id, line_no, product_id, name, hsn_sac, unit, qty_milli,"
                     " unit_price_paise, price_source, discount_paise, rate_bp, cess_bp, category, price_includes_tax,"
                     " taxable_paise, cgst_paise, sgst_paise, igst_paise, cess_paise, total_paise) VALUES"
                     " (?, 1, ?, 'x', '', 'pcs', 1000, 1000, 'list', 0, 0, 0, 'taxable', 1, 1000, 0, 0, 0, 0, 1000)",
                     (f"inv{n}", pid))


def _row(jobs, biz):
    team = jobs.view(biz, OWNER)["team"]
    return next(r for r in team["rows"] if r["key"] == "goods_age")


def test_expiry_rows_count_expired_soon_and_no_dates(shop):
    jobs, biz, db = shop
    row = _row(jobs, biz)
    assert row["dates"] is False and row["expired"] == 0 and row["slow"] is None, "no batches and no bills yet"
    assert row["route"] == "stock-report"
    _product(db, biz, "p1", "Milk", 5000, expiry="2026-12-17")     # expired yesterday
    _product(db, biz, "p2", "Curd", 3000, expiry="2026-12-24")     # within 7 days
    _product(db, biz, "p3", "Ghee", 2000, expiry="2027-03-01")     # far away
    row = _row(jobs, biz)
    assert (row["dates"], row["expired"], row["soon"]) == (True, 1, 1)


def test_slow_goods_only_after_14_days_of_bills_and_window_by_kit(shop):
    jobs, biz, db = shop
    _product(db, biz, "p1", "Sugar", 5000)
    _product(db, biz, "p2", "Salt", 5000)
    _product(db, biz, "p3", "Dal", 0)          # no stock: never slow
    _bill(db, biz, 1, "2026-12-10", "p1")
    assert _row(jobs, biz)["slow"] is None, "8 days of bills is too early"
    _bill(db, biz, 2, "2026-11-20", "p1")
    row = _row(jobs, biz)
    assert row["slow"] == 1 and row["slow_days"] == 14, "kirana: 14 days, salt never sold"
    assert CameraJobs.slow_window("jewellery") == 60 and CameraJobs.slow_window("pharmacy") == 30


def test_where_gives_counts_to_stock_people_and_words_to_others(shop):
    jobs, biz, db = shop
    _product(db, biz, "p1", "Sunflower Oil 1L", 9000, low=3000)
    with sqlite3.connect(db) as conn:
        conn.execute("INSERT INTO shop_camera_reads (business_id, cam_no, at, day, hour, people, racks) VALUES"
                     " (?, 1, ?, ?, 10, 0, ?)", (biz, "2026-12-18T10:42:00+05:30", DAY, json.dumps({"Oil": "half"})))
    out = jobs.where(biz, OWNER, "sunflower oil")
    assert out["counts"] is True and len(out["found"]) == 1
    line = out["found"][0]
    assert "9 pcs" in line["en"] and "Aisle 4 camera, rack 'Oil': half (10:42)" in line["en"]
    assert "సగం" in line["te"]
    waiter = jobs.where(biz, WAITER, "OIL")
    assert waiter["counts"] is False and "in stock" in waiter["found"][0]["en"] and "9 pcs" not in waiter["found"][0]["en"]


def test_where_with_no_item_falls_back_to_racks_or_says_none(shop):
    jobs, biz, db = shop
    out = jobs.where(biz, HELPER, "rice")
    assert out["found"] and out["found"][0]["name"] == "" and "rack 'Rice'" in out["found"][0]["en"]
    assert jobs.where(biz, HELPER, "soap")["found"] == []
    with pytest.raises(JobsError):
        jobs.where(biz, HELPER, " ! ")
    with pytest.raises(Exception):
        jobs.where(biz, "9999999999", "oil")  # not in the shop


def test_expiry_is_no_longer_in_not_yet(shop):
    jobs, biz, _ = shop
    words = [n["en"] for n in jobs.view(biz, OWNER)["not_yet"]]
    assert "Expiry" not in words and len(words) >= 5
