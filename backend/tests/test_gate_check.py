"""Gate check (camera team slice 5, design section 7.10): one photo of the cart and the bill; an ASKODOX bill of the last
two hours is counted from its own lines; a difference of 2+ asks to look once (never "thief"); only bosses and the
security job; only day counts are kept."""

import sqlite3
from datetime import datetime, timedelta

import pytest

from app.services import camera_jobs as cj
from app.services.camera_jobs import CameraJobs
from app.services.gate_check import GateCheck, GateError, clean
from app.services.pos_store import PosStore

OWNER, GUARD, CASHIER = "owner-1", "9300008001", "9300008002"


class FakeVision:
    def __init__(self, answer):
        self.answer, self.prompts = answer, []

    def analyze_with_prompt(self, images, prompt, **kw):
        self.prompts.append(prompt)
        return self.answer, 1


@pytest.fixture()
def gate(tmp_path, monkeypatch):
    db = str(tmp_path / "t.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Big Mart", "state_code": "37", "template": "supermarket"})["id"]
    store.set_member(biz, OWNER, GUARD, "attendant")
    store.set_member(biz, OWNER, CASHIER, "cashier")
    now = datetime(2026, 12, 18, 18, 0, tzinfo=cj.IST)
    monkeypatch.setattr(cj, "_now", lambda: now)
    for who in (GUARD, CASHIER):
        with store._connect() as conn:
            store.role_of(conn, biz, who)
    jobs = CameraJobs(db, store)
    with jobs._connect() as conn:
        conn.execute("INSERT INTO camera_job_staff (business_id, phone_key, job) VALUES (?, ?, 'security')",
                     (biz, jobs._my_key(biz, GUARD)))
    return GateCheck(jobs), jobs, biz, db, now


def _bill(db, biz, number, at, lines):
    with sqlite3.connect(db) as conn:
        conn.execute("INSERT INTO pos_invoices (id, business_id, doc_kind, document_type, number, series, fy, issued_at,"
                     " local_date, customer_snapshot, business_snapshot, place_of_supply, mode, totals, rate_summary,"
                     " rules_version, status, client_txn_id, payload_digest, created_by, synced_at) VALUES (?, ?,"
                     " 'invoice', 'tax', ?, 'A', '26', ?, ?, '{}', '{}', '37', 'b2c', '{}', '[]', '1', 'issued', ?, 'd',"
                     " 'o', ?)", (f"inv{number}", biz, number, at.isoformat(), at.date().isoformat(), number, at.isoformat()))
        for n, (unit, qty) in enumerate(lines, 1):
            conn.execute("INSERT INTO pos_invoice_lines (invoice_id, line_no, product_id, name, hsn_sac, unit, qty_milli,"
                         " unit_price_paise, price_source, discount_paise, rate_bp, cess_bp, category, price_includes_tax,"
                         " taxable_paise, cgst_paise, sgst_paise, igst_paise, cess_paise, total_paise) VALUES"
                         " (?, ?, NULL, 'x', '', ?, ?, 1000, 'list', 0, 0, 0, 'taxable', 1, 1, 0, 0, 0, 0, 1)",
                         (f"inv{number}", n, unit, qty))


def test_only_bosses_and_the_security_job_check(gate):
    g, _, biz, _, _ = gate
    assert g.allowed(biz, OWNER) and g.allowed(biz, GUARD) and not g.allowed(biz, CASHIER)
    with pytest.raises(GateError):
        g.check(biz, CASHIER, b"x", "image/jpeg", FakeVision({"cart_items": 3}))


def test_askodox_bill_lines_win_over_the_printed_count_and_two_off_asks_to_look(gate):
    g, _, biz, db, now = gate
    _bill(db, biz, "INV-0042", now - timedelta(minutes=20), [("pcs", 5000), ("kg", 1500), ("dozen", 1000), ("pack", 2000)])
    vision = FakeVision({"cart_items": 22, "bill_no": "INV-42", "bill_items": 4})
    out = g.check(biz, GUARD, b"x", "image/jpeg", vision)
    assert out["askodox_bill"] is True and out["bill"] == 5 + 1 + 12 + 2 == 20 and out["result"] == "different"
    assert "ఒకసారి చూడండి" in out["te"] and "free goods" in out["en"] and "thief" not in out["en"].lower()
    assert "person" in vision.prompts[0].lower() and out["charge"] is True
    same = g.check(biz, GUARD, b"x", "image/jpeg", FakeVision({"cart_items": 21, "bill_no": "42"}))
    assert same["result"] == "same" and same["te"] == "సరిపోయింది ✓"


def test_an_old_or_unknown_bill_uses_the_printed_count_and_unclear_is_free(gate):
    g, _, biz, db, now = gate
    _bill(db, biz, "77", now - timedelta(hours=3), [("pcs", 9000)])
    out = g.check(biz, GUARD, b"x", "image/jpeg", FakeVision({"cart_items": 6, "bill_no": "77", "bill_items": 6}))
    assert out["askodox_bill"] is False and out["result"] == "same"
    blind = g.check(biz, GUARD, b"x", "image/jpeg", FakeVision({"cart_items": None, "bill_no": ""}))
    assert blind["result"] == "unclear" and blind["charge"] is False
    assert g.check(biz, GUARD, b"x", "image/jpeg", None)["result"] == "unclear"


def test_only_day_counts_are_kept_and_the_guard_answer_counts_once(gate):
    g, jobs, biz, db, now = gate
    out = g.check(biz, GUARD, b"x", "image/jpeg", FakeVision({"cart_items": 9, "bill_items": 4}))
    g.answer(biz, GUARD, out["token"], "fine")
    g.answer(biz, GUARD, out["token"], "different")  # second tap ignored
    day = g.day(biz, now.date().isoformat())
    assert day == {"checked": 1, "same": 0, "different": 1, "unclear": 0, "guard_fine": 1, "guard_diff": 0}
    with sqlite3.connect(db) as conn:
        cols = [r[1] for r in conn.execute("PRAGMA table_info(camera_gate_checks)")]
    assert not any("photo" in c or "image" in c or "picture" in c for c in cols)
    row = next(r for r in jobs.view(biz, OWNER)["team"]["rows"] if r["key"] == "gate")
    assert row["checked"] == 1 and row["guard_fine"] == 1
    assert jobs.view(biz, GUARD)["gate_ok"] is True and jobs.view(biz, CASHIER)["gate_ok"] is False
    with pytest.raises(GateError):
        g.answer(biz, GUARD, "nope", "fine")


def test_clean_drops_odd_answers():
    assert clean("not json") == {"cart": None, "bill_no": "", "printed": None}
    assert clean({"cart_items": -3, "bill_no": "<b>12</b>", "bill_items": True}) == {"cart": None, "bill_no": "b12/b",
                                                                                    "printed": None}
