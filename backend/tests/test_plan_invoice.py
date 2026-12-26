"""The GST invoice of a plan (owner 2026-12-27). The numbers are made up, never the owner's own."""
import sqlite3
from datetime import datetime, timezone

import pytest

from app.services import pos_tax
from app.services import plan_invoice as pi
from app.services.own_bills import OwnBills

NOW = datetime(2026, 12, 29, 20, 0, tzinfo=timezone.utc)  # already the 30th in India
OURS = "37ABCDE1234F1Z" + pos_tax.gstin_check_char("37ABCDE1234F1Z")
THEIRS = "36ABCDE1234F1Z" + pos_tax.gstin_check_char("36ABCDE1234F1Z")


@pytest.fixture()
def db(tmp_path):
    path = str(tmp_path / "i.db")
    with sqlite3.connect(path) as conn:
        conn.execute("CREATE TABLE shop_plan_carts (purchase_id TEXT, business_id TEXT)")
        conn.execute("CREATE TABLE pos_businesses (id TEXT, name TEXT, legal_name TEXT, address TEXT, gstin TEXT, state_code TEXT)")
        conn.executemany("INSERT INTO pos_businesses VALUES(?,?,?,?,?,?)", [("near", "Lakshmi <Tiffins>", "", "Main road", "", "37"), ("far", "Far", "", "", THEIRS, "37")])
        conn.executemany("INSERT INTO shop_plan_carts VALUES(?,?)", [("p1", "near"), ("p2", "far"), ("p3", "near")])
    return path


def bought(pid, mode="live", net=299900, gst=53982):
    return {"id": pid, "mode": mode, "net_paise": net, "gst_paise": gst}


def ready(db):
    OwnBills(db).set_gstin(OURS)
    pi.save_seller(db, {"name": "Test Seller", "address": "1 Test street, Vijayawada", "sac": "998314"})


def test_nothing_is_invoiced_until_our_own_details_are_there(db):
    assert set(pi.lacks(db)) == {"gstin", "name", "address", "sac"} and pi.ensure(db, bought("p1"), "Online 100", now=NOW) is None
    for bad in ({"sac": "1234"}, {"name": "x"}, {"address": "short"}):
        with pytest.raises(pi.InvoiceError):
            pi.save_seller(db, {"name": "Test Seller", "address": "1 Test street, Vijayawada", "sac": "998314", **bad})
    ready(db)
    assert pi.lacks(db) == []


def test_one_number_for_one_payment_without_gaps_and_it_never_changes(db):
    ready(db)
    one = pi.ensure(db, bought("p1"), "Online 100", now=NOW)
    assert one["number"] == "ASK/2627/000001" and one["date"] == "2026-12-30" and one["place"] == "37"
    assert (one["cgst_paise"], one["sgst_paise"], one["igst_paise"], one["total_paise"]) == (26991, 26991, 0, 353882)
    pi.save_seller(db, {"name": "New Name Later", "address": "2 Other street, Guntur", "sac": "998314"})
    assert pi.ensure(db, bought("p1"), "Online 100", now=NOW) == one, "the old paper stays as it was given"
    far = pi.ensure(db, bought("p2"), "Online 100", now=NOW)
    assert far["number"].endswith("000002") and (far["igst_paise"], far["cgst_paise"]) == (53982, 0) and far["buyer"]["gstin"] == THEIRS
    assert pi.ensure(db, bought("p3", mode="test"), "Online 100", now=NOW) is None and pi.ensure(db, bought("p3", gst=0), "x", now=NOW) is None
    back = pi.ensure(db, bought("p1"), "Online 100", "credit", now=NOW)
    assert back["number"] == "ASC/2627/000001" and back["for"] == one["number"]
    assert pi.month(db, "2026-12") == {"invoices": 2, "credits": 1, "net_paise": 299900, "gst_paise": 53982}
    april = pi.ensure(db, bought("p3"), "Online 100", now=datetime(2027, 4, 1, 6, tzinfo=timezone.utc))
    assert april["number"] == "ASK/2728/000001", "a new year starts again"


def test_the_page_is_safe_and_whole(db):
    ready(db)
    page = pi.page(pi.ensure(db, bought("p1"), "Online 100", now=NOW))
    assert "Tax invoice" in page and "Lakshmi &lt;Tiffins&gt;" in page and "CGST 9%" in page and "₹3,538.82" in page and "<script" not in page
    assert "Three thousand five hundred thirty eight rupees and eighty two paise only" in page
    assert "Credit note" in pi.page(pi.ensure(db, bought("p1"), "Online 100", "credit", now=NOW))
    test = pi.page(pi.sample(db, bought("p3", mode="test"), "Online 100"))
    assert "not a tax invoice" in test and pi.month(db, "2026-12")["invoices"] == 1
