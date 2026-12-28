"""The second reading of the full audit (2026-12-28): lists of bills. A bill made while the page is open counted another one twice in
the sums; a day with more than 1,000 bills ended without a word; the sum was that of the bills shown, not of the day."""
import uuid

import pytest
from fastapi.testclient import TestClient

from app.services.session_tokens import issue_token


@pytest.fixture()
def shop():
    from server import app, container

    client = TestClient(app)
    user = "app-phone-919" + str(uuid.uuid4().int)[:9]
    head = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}
    made = client.post("/api/pos/businesses", headers=head, json={"name": "Audit kirana", "registration_type": "unregistered",
                                                                 "state_code": "37", "template": "kirana"})

    class Shop:
        id = made.json()["id"]
        db = container.settings.database_path

        def go(self, method, path, body=None, ok=200, **params):
            out = client.request(method, f"/api/pos/businesses/{self.id}{path}", headers=head, json=body, params=params)
            assert out.status_code == ok, out.text
            return out.json()

        def bill(self, paise=1000, paid=None, how="cash", **more):
            return self.go("POST", "/quick-bill", {"lines": [{"name": "Rice", "amount_paise": paise}], "method": how,
                                                   "advance_paise": paise if paid is None else paid, "client_txn_id": uuid.uuid4().hex, **more})

    return Shop()


def _add(shop, count, paise=1000, day=None):
    """Many bills at once, copied from a real one: a busy day without making each over HTTP."""
    import sqlite3

    with sqlite3.connect(shop.db) as conn:
        conn.row_factory = sqlite3.Row
        row = dict(conn.execute("SELECT * FROM pos_invoices WHERE business_id = ? AND doc_kind = 'invoice' ORDER BY rowid LIMIT 1", (shop.id,)).fetchone())
        pay = dict(conn.execute("SELECT * FROM pos_payments WHERE invoice_id = ?", (row["id"],)).fetchone())
        from datetime import datetime, timedelta

        start = datetime.fromisoformat(row["issued_at"])
        for i in range(count):
            new = {**row, "id": f"inv_{uuid.uuid4().hex[:16]}", "number": f"C{uuid.uuid4().hex[:10]}", "client_txn_id": uuid.uuid4().hex,
                   "issued_at": (start - timedelta(milliseconds=i + 1)).isoformat()}
            for key in ("seq", "number_seq", "sequence"):
                if key in new:
                    new[key] = 10_000 + i
            conn.execute(f"INSERT INTO pos_invoices ({', '.join(new)}) VALUES ({', '.join('?' * len(new))})", tuple(new.values()))
            got = {**pay, "id": f"pay_{uuid.uuid4().hex[:16]}", "invoice_id": new["id"], "client_txn_id": uuid.uuid4().hex}
            conn.execute(f"INSERT INTO pos_payments ({', '.join(got)}) VALUES ({', '.join('?' * len(got))})", tuple(got.values()))


def test_older_bills_start_after_the_last_one_shown(shop):
    shop.bill()
    _add(shop, 449)
    first = shop.go("GET", "/bills", sums=True)
    assert len(first["bills"]) == 300 and first["more"]
    assert first["sums"]["kinds"]["all"] == {"count": 450, "total_paise": 450_000}, "of the whole list, not of the 300 shown"
    assert first["sums"]["totals"]["cash"] == 450_000 and first["totals"]["cash"] == 300_000
    shop.bill(7000)
    last = first["bills"][-1]["id"]
    older = shop.go("GET", "/bills", before=last, sums=True)
    here = [b["id"] for b in first["bills"]] + [b["id"] for b in older["bills"]]
    assert len(older["bills"]) == 150 and len(set(here)) == len(here) == 450, "no bill twice, none missing"
    assert first["totals"]["cash"] + older["totals"]["cash"] == 450_000, "the old bill in the middle is counted once"
    assert not older["more"] and older["before"] == last
    assert older["sums"]["kinds"]["all"] == {"count": 451, "total_paise": 457_000}, "with the bill made meanwhile"
    # An app of before counts with skip: as before.
    skipped = shop.go("GET", "/bills", skip=300)
    assert skipped["skipped"] == 300 and len(skipped["bills"]) == 151 and "sums" not in skipped and "before" not in skipped
    shop.go("GET", "/bills", before="inv_of_nobody", ok=404)


def test_a_day_with_more_than_a_thousand_bills_never_just_ends(shop):
    shop.bill()
    _add(shop, 1249)
    seen, before, turns = [], "", 0
    while True:
        page = shop.go("GET", "/invoices", limit=500, **({"before": before} if before else {}))
        assert page["count"] == 1250, "the page says how many there are"
        seen += [i["id"] for i in page["invoices"]]
        turns += 1
        if not page["more"]:
            break
        before = page["invoices"][-1]["id"]
    assert len(seen) == len(set(seen)) == 1250 and turns == 3
    old = shop.go("GET", "/invoices")
    assert len(old["invoices"]) == 200, "an app of before gets the newest 200 as before"
    day = old["invoices"][0]["local_date"]
    report = shop.go("GET", "/reports/day", date=day)
    assert report["sales"]["bills"] == 1250 and report["sales"]["paise"] == 1_250_000


def test_each_kind_is_added_up_over_all(shop):
    shop.bill(10000)
    shop.bill(10000, how="phonepe")
    shop.bill(10000, paid=4000, name="Kiran", phone="9848055555")
    gone = shop.bill(10000)
    shop.go("POST", f"/invoices/{gone['id']}/cancel", {"reason": "mistake"})
    got = shop.go("GET", "/bills", sums=True)
    kinds = got["sums"]["kinds"]
    assert kinds["all"] == {"count": 4, "total_paise": 30000}
    assert kinds["cancelled"] == {"count": 1, "total_paise": 10000}
    assert kinds["due"] == {"count": 1, "total_paise": 6000} and kinds["online"] == {"count": 1, "total_paise": 10000}
    assert kinds["cash"]["count"] == 2 and got["sums"]["totals"] == got["totals"]
    assert shop.go("GET", "/bills", due=True, sums=True)["sums"]["kinds"]["due"] == {"count": 1, "total_paise": 6000}


def test_a_bill_made_without_net_stands_at_its_own_time(shop):
    """The phone says the time as it reads it ("10:00+05:30"); kept like that, the bill stood 5 1/2 hours too new in every list, and
    the page of older bills, which starts at the last bill shown, could leave one out."""
    from datetime import datetime, timedelta, timezone

    first, ist = shop.bill(), timezone(timedelta(hours=5, minutes=30))
    before = datetime.now(timezone.utc) - timedelta(hours=2)
    item = shop.go("POST", "/products", {"name": "Dal", "unit": "pcs", "price_paise": 5000})["id"]
    late = shop.go("POST", "/invoices", {"client_txn_id": uuid.uuid4().hex, "lines": [{"product_id": item, "qty_milli": 1000}],
                                         "pay_full_method": "cash", "offline": True, "device_id": "dev-old-1",
                                         "issued_at": before.astimezone(ist).isoformat(timespec="seconds")})
    assert late["issued_at"].endswith("+00:00") and datetime.fromisoformat(late["issued_at"]) == before.replace(microsecond=0)
    page = [i["id"] for i in shop.go("GET", "/invoices", limit=1)["invoices"]]
    assert page == [first.get("invoice_id") or first["id"]], "the bill of now is the newest"
    assert [i["id"] for i in shop.go("GET", "/invoices", before=page[0])["invoices"]] == [late["id"]]


def test_the_customers_bill_page_says_the_day_in_india():
    from app.api.routes.pos_frontdesk import _day_here

    assert _day_here("2026-12-27T19:45:00+00:00") == "2026-12-28", "made at 1:15 at night"
    assert _day_here("2026-12-28T10:00:00+05:30") == _day_here("2026-12-28T04:30:00.123456+00:00") == "2026-12-28"


def test_the_bill_page_a_customer_opens_after_midnight(shop):
    """The same through the page itself."""
    import re
    import sqlite3

    from server import app

    bill = shop.bill()
    link = shop.go("POST", f"/bills/{bill.get('invoice_id') or bill['id']}/send", {"phone": "9700000005"})
    token = re.search(r"/b/([A-Za-z0-9_-]+)", str(link)).group(1)
    with sqlite3.connect(shop.db) as conn:
        conn.execute("UPDATE pos_invoices SET issued_at = '2026-12-27T19:45:00+00:00' WHERE id = ?", (bill.get("invoice_id") or bill["id"],))
    page = TestClient(app).get(f"/b/{token}")
    assert page.status_code == 200 and "2026-12-28" in page.text and "2026-12-27" not in page.text
