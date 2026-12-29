"""Full audit 2026-12-28: the shop's money numbers say what is true NOW, no list stops silently, reminders really go out without
holding everybody's saves, and a new version can start for many people at once. Each test failed before its repair."""
from __future__ import annotations

import json
import re
import sqlite3
import threading
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

from app.services.fair_deal import FairDeal
from app.services.pos_bills import PosBills
from app.services.pos_dues_followup import PosDuesFollowup
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9100000001"
CUSTOMER = "app-phone-9100000002"
APP = Path(__file__).resolve().parents[1] / "app"
NOW = datetime(2026, 12, 1, 6, 0, tzinfo=timezone.utc)


class Shop:
    def __init__(self, path: str) -> None:
        self.now = NOW
        self.store = PosStore(path, clock=lambda: self.now)
        self.biz = self.store.create_business(OWNER, {"name": "Test Shop", "template": "kirana", "invoice_prefix": "TS", "state_code": "37",
                                                      "registration_type": "unregistered"})["id"]
        self.item = self.store.add_product(self.biz, OWNER, {"name": "Rice", "unit": "pcs", "price_paise": 10000, "track_stock": True})["id"]
        self.store.stock_move(self.biz, OWNER, {"client_txn_id": "audit-first-stock", "product_id": self.item, "kind": "purchase", "qty_milli": 90000})
        self.bills = PosBills(self.store, clock=lambda: self.now)
        FairDeal(self.store)  # its table, as on the server
        self.made = 0

    def person(self, name: str, phone: str) -> str:
        return self.store.add_customer(self.biz, OWNER, {"name": name, "phone": phone})["id"]

    def credit(self, customer: str = "", count: int = 1, paid: int = 0) -> dict:
        self.made += 1
        self.now += timedelta(minutes=1)
        return self.store.create_invoice(self.biz, OWNER, {
            "client_txn_id": f"audit-bill-{self.made:05d}", "lines": [{"product_id": self.item, "qty_milli": count * 1000}],
            "payments": [{"method": "cash", "amount_paise": paid}] if paid else [], "customer_id": customer})

    def settle(self, invoice: str, amount: int = 0) -> dict:
        self.made += 1
        return self.bills.settle(self.biz, OWNER, invoice, "cash", amount, f"audit-pay-{self.made:05d}")

    def dues(self) -> dict:
        with self.store._connect() as conn:
            return self.bills.dues_total(conn, self.biz)

    def everywhere(self, customer: str) -> dict:
        """What each page of the shop, and ASKODOX on the phone, says is still owed."""
        from app.services import pos_hub
        from app.services.call_context import _dues_lines
        from app.services.pos_crm import PosCrm
        from app.services.pos_reports import PosReports
        from app.services.pos_sales import PosSales

        with self.store._connect() as conn:
            hub, call = pos_hub.summary(conn, self.biz)["dues"], " ".join(_dues_lines(conn, self.biz, CUSTOMER))
        sales = PosSales(self.store).summary(self.biz, OWNER, "month", "2026-12-01")
        numbers = {"hub": hub["paise"], "sales": sales["dues_paise"],
                   "sales rows": sum(b["balance_paise"] for b in sales["recent"]) if "recent" in sales else sales["dues_paise"],
                   "bills": sum(b["balance_paise"] for b in self.store.invoices(self.biz, OWNER)),
                   "dues page": sum(b["due_paise"] for b in self.bills.due_bills(self.biz, OWNER)),
                   "history": self.bills.history(self.biz, OWNER, only_due=True)["totals"]["due"],
                   "crm": sum(i["balance_paise"] for i in PosCrm(self.store).customer_history(self.biz, OWNER, customer)["invoices"]),
                   "night report": PosReports(self.store).day(self.biz, OWNER, "2026-12-01")["money"]["new_dues_paise"],
                   "phone call": 0 if "no unpaid balance" in call else int(re.search(r"Rs\.? ?([\d,]+)|₹([\d,]+)", call).group(0).strip("Rs.₹ ").replace(",", "")) * 100}
        return numbers


@pytest.fixture()
def shop(tmp_path):
    return Shop(str(tmp_path / "pos.db"))


def _all_say(shop: Shop, customer: str, paise: int) -> None:
    said = shop.everywhere(customer)
    assert set(said.values()) == {paise}, said


# ------------------------------------------------------------------------------------------ what is still owed (SA3, DT-01)
def test_money_paid_later_is_off_the_dues_on_every_page(shop):
    ravi = shop.person("Ravi", "9100000002")
    one, two = shop.credit(ravi), shop.credit(ravi, 2)
    _all_say(shop, ravi, 30000)
    shop.settle(one["id"])
    _all_say(shop, ravi, 20000)
    shop.settle(two["id"], 5000)
    _all_say(shop, ravi, 15000)
    shop.settle(two["id"])
    _all_say(shop, ravi, 0)
    assert shop.dues() == {"paise": 0, "people": 0}


def test_money_on_the_customers_account_goes_on_his_oldest_bill(shop):
    """The customer's own page takes the money on his ACCOUNT, not on a bill: he was still asked for it, and it could be taken twice."""
    ravi = shop.person("Ravi", "9100000002")
    old, new = shop.credit(ravi), shop.credit(ravi, 2)
    shop.store.collect(shop.biz, OWNER, ravi, {"client_txn_id": "audit-account-1", "method": "cash", "amount_paise": 12000})
    _all_say(shop, ravi, 18000)
    with shop.store._connect() as conn:
        assert PosBills.still_due(conn, old["id"]) == 0 and PosBills.still_due(conn, new["id"]) == 18000
        assert PosBills.open_dues(conn, shop.biz) == {new["id"]: 18000}
    with pytest.raises(PosError):
        shop.settle(old["id"])  # paid already: the money cannot be taken a second time
    shop.settle(new["id"])
    _all_say(shop, ravi, 0)


def test_goods_brought_back_off_the_dues_lower_that_bill(shop):
    ravi = shop.person("Ravi", "9100000002")
    old, new = shop.credit(ravi), shop.credit(ravi, 3)
    shop.store.create_credit_note(shop.biz, OWNER, new["id"], {"client_txn_id": "audit-return-1", "reason": "not wanted",
                                                               "lines": [{"line_no": 1, "qty_milli": 1000}]})
    with shop.store._connect() as conn:
        assert PosBills.open_dues(conn, shop.biz) == {old["id"]: 10000, new["id"]: 20000}
        assert PosBills.paid_now(conn, new["id"]) == 0  # goods that came back are not money
    assert shop.dues() == {"paise": 30000, "people": 1}


def test_a_cancelled_bill_leaves_no_credit_that_wipes_another_due(shop):
    """Paid the same day after it was made, then cancelled: only money taken WITH the bill was given back, so the account kept a credit."""
    ravi = shop.person("Ravi", "9100000002")
    owes, wrong = shop.credit(ravi), shop.credit(ravi, 3, paid=5000)
    shop.settle(wrong["id"], 20000)
    shop.settle(wrong["id"])
    shop.store.cancel_invoice(shop.biz, OWNER, wrong["id"], "made by mistake")
    assert shop.store.customer(shop.biz, OWNER, ravi)["balance_paise"] == 10000
    _all_say(shop, ravi, 10000)
    with shop.store._connect() as conn:
        assert PosBills.open_dues(conn, shop.biz) == {owes["id"]: 10000}
    assert shop.store.day_summary(shop.biz, OWNER, "2026-12-01")["payments"]["cash"]["net_paise"] == 0


def test_an_order_paid_first_and_turned_down_gives_the_money_back_once(shop):
    """Its bill is cancelled by the code: the money goes back with the bill, in one step, and not a second time beside it."""
    from types import SimpleNamespace

    from app.services import pay_when

    ravi = shop.person("Ravi", "9100000002")
    owes, order = shop.credit(ravi), shop.credit(ravi, 3)
    shop.settle(order["id"])
    row = {"id": "do_1", "business_id": shop.biz, "invoice_id": order["id"]}
    for _ in range(2):  # said twice: the second time changes nothing
        assert pay_when.void_bill(SimpleNamespace(store=shop.store), row, "order turned down")
        assert shop.store.customer(shop.biz, OWNER, ravi)["balance_paise"] == owes["balance_paise"] == 10000
        assert shop.store.day_summary(shop.biz, OWNER, "2026-12-01")["payments"]["cash"]["net_paise"] == 0


def test_one_customers_account_never_touches_another_or_a_walk_in(shop):
    ravi, sita = shop.person("Ravi", "9100000002"), shop.person("Sita", "9100000003")
    shop.credit(ravi)
    hers = shop.credit(sita)
    shop.store.collect(shop.biz, OWNER, ravi, {"client_txn_id": "audit-account-2", "method": "cash", "amount_paise": 25000})  # more than he owes
    with shop.store._connect() as conn:
        assert PosBills.open_dues(conn, shop.biz) == {hers["id"]: 10000}
    assert shop.dues() == {"paise": 10000, "people": 1}


def test_a_bill_page_of_an_installed_phone_comes_to_the_same_due(shop):
    """Phones 1990 to 2018 take the later payments off `balance_paise` themselves (invoice_steps_screens.dart `_dueOf`)."""
    ravi = shop.person("Ravi", "9100000002")
    old, new = shop.credit(ravi), shop.credit(ravi, 2)

    def on_the_phone(invoice_id: str) -> tuple:
        inv = shop.store.invoice(shop.biz, OWNER, invoice_id)
        return max(0, inv["balance_paise"] - sum(p["amount_paise"] for p in inv["payments"] if p["kind"] == "bill_settle")), inv["due_paise"]

    shop.settle(new["id"], 5000)
    assert on_the_phone(new["id"]) == (15000, 15000)
    shop.store.collect(shop.biz, OWNER, ravi, {"client_txn_id": "audit-account-3", "method": "cash", "amount_paise": 14000})
    assert on_the_phone(old["id"]) == (0, 0) and on_the_phone(new["id"]) == (11000, 11000)


def test_a_return_card_gives_cash_back_for_a_bill_that_was_paid_later(shop):
    ravi = shop.person("Ravi", "9100000002")
    bill = shop.credit(ravi)
    shop.settle(bill["id"])
    inv = shop.store.invoice(shop.biz, OWNER, bill["id"])
    assert inv["due_paise"] == 0 and inv["paid_now_paise"] == 10000


def test_an_old_night_report_keeps_what_was_true_that_night(shop):
    from app.services.pos_reports import PosReports

    ravi = shop.person("Ravi", "9100000002")
    one, two = shop.credit(ravi), shop.credit(ravi, 2)
    shop.settle(one["id"])  # the same evening
    shop.now = NOW + timedelta(days=7)
    shop.settle(two["id"], 15000)  # a week later
    report = lambda: PosReports(shop.store).day(shop.biz, OWNER, "2026-12-01")["money"]["new_dues_paise"]  # noqa: E731
    assert report() == 20000 and shop.dues()["paise"] == 5000


# ------------------------------------------------------------------------------------------ no list stops silently, and quickly
def _many_bills(shop: Shop, count: int, start: datetime, *, balance: int = 0, customer: str = "") -> None:
    """Bills written as the shop's own bill is, many at once."""
    with shop.store._tx() as conn:
        first = dict(conn.execute("SELECT * FROM pos_invoices LIMIT 1").fetchone())
        rows = []
        for i in range(count):
            at = start + timedelta(seconds=i)
            rows.append({**first, "id": f"inv_many_{start.timestamp():.0f}_{i}", "number": f"M/{start.timestamp():.0f}/{i}", "client_txn_id": f"many-{start.timestamp():.0f}-{i}",
                         "issued_at": at.isoformat(), "local_date": at.date().isoformat(), "customer_id": customer or None,
                         "customer_snapshot": json.dumps({"name": f"Person {i}", "phone": f"91{i:08d}"}) if balance else "{}",
                         "paid_paise": 10000 - balance, "balance_paise": balance})
        conn.executemany(f"INSERT INTO pos_invoices ({','.join(first)}) VALUES ({','.join('?' * len(first))})",
                         [tuple(r[k] for k in first) for r in rows])


def _statements(shop: Shop, work) -> int:
    asked: list = []
    real = shop.store._connect

    def counted():
        conn = real()
        conn.set_trace_callback(asked.append)
        return conn

    shop.store._connect = counted
    try:
        work()
    finally:
        shop.store._connect = real
        with real() as conn:
            conn.set_trace_callback(None)
    return len(asked)


def test_old_dues_stay_in_the_list_behind_thousands_of_newer_bills(shop):
    shop.credit(shop.person("Ravi", "9100000002"))
    _many_bills(shop, 3, NOW - timedelta(days=200), balance=9000)
    _many_bills(shop, 5100, NOW + timedelta(days=1))
    found = shop.bills.due_bills(shop.biz, OWNER)
    assert len(found) == 4 and [b["due_paise"] for b in found] == [9000, 9000, 9000, 10000], "oldest first, all of them"
    listed = shop.bills.history(shop.biz, OWNER, only_due=True, limit=2)
    assert len(listed["bills"]) == 2 and listed["more"] is True and listed["bills"][0]["due_paise"] == 10000
    old = shop.bills.history(shop.biz, OWNER, query=found[0]["number"])
    assert [b["id"] for b in old["bills"]] == [found[0]["id"]], "a number is found however old it is"


def test_the_dues_page_asks_the_database_a_few_questions_not_one_per_bill(shop):
    shop.credit(shop.person("Ravi", "9100000002"))
    _many_bills(shop, 1000, NOW - timedelta(days=30), balance=5000)
    assert len(shop.bills.due_bills(shop.biz, OWNER)) == 1001
    assert _statements(shop, lambda: shop.bills.due_bills(shop.biz, OWNER)) < 60  # it was 14,005
    assert _statements(shop, lambda: shop.bills.history(shop.biz, OWNER, only_due=True, limit=1000)) < 60


def test_customers_and_items_after_the_first_five_hundred(shop):
    shop.person("Ravi", "9100000002")
    shop.store.products(shop.biz, OWNER)
    with shop.store._tx() as conn:
        for table, new in (("pos_customers", "cus"), ("pos_products", "prd")):
            row = dict(conn.execute(f"SELECT * FROM {table} LIMIT 1").fetchone())
            for i in range(600):
                row.update(id=f"{new}_{i}", name=f"Name {i:04d}")
                for key, value in (("phone", f"92{i:08d}"), ("sku", ""), ("barcode", ""), ("item_no", i + 10)):
                    if key in row:
                        row[key] = value
                conn.execute(f"INSERT INTO {table} ({','.join(row)}) VALUES ({','.join('?' * len(row))})", tuple(row.values()))
    assert "Name 0599" in {c["name"] for c in shop.store.customers(shop.biz, OWNER)}
    assert "Name 0599" in {p["name"] for p in shop.store.products(shop.biz, OWNER)}


def test_a_waiting_order_is_never_hidden_behind_finished_ones(shop):
    from app.services.pos_restaurant import PosRestaurant

    desk = PosFrontDesk(shop.store, PosRestaurant(shop.store))
    waiting = desk.place(CUSTOMER, f"ASKODOX-ORDER:{shop.biz}", {"items": [{"product_id": shop.item, "qty": 1}], "kind": "takeaway",
                                                                 "client_txn_id": "audit-order-1"})
    with shop.store._tx() as conn:
        conn.execute("UPDATE pos_desk_orders SET stage = 'placed' WHERE id = ?", (waiting["id"],))
        row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (waiting["id"],)).fetchone())
        for i in range(320):
            row.update(id=f"dsk_done_{i}", stage="done", placed_at=(NOW + timedelta(minutes=i + 1)).isoformat())
            if "client_txn_id" in row:
                row["client_txn_id"] = f"done-{i}"
            conn.execute(f"INSERT INTO pos_desk_orders ({','.join(row)}) VALUES ({','.join('?' * len(row))})", tuple(row.values()))
    got = desk.orders(shop.biz, OWNER)
    assert [o["id"] for o in got["orders"]] == [waiting["id"]] and got["counts"]["active"] == 1 and got["more"] is False
    done = desk.orders(shop.biz, OWNER, "done")
    assert len(done["orders"]) == 300 and done["more"] is True


def test_reminders_reach_the_oldest_unpaid_bill(shop):
    follow = PosDuesFollowup(shop.store, shop.bills, clock=lambda: shop.now)
    old = shop.credit(shop.person("Ravi", "9100000002"))
    _many_bills(shop, 700, NOW + timedelta(days=1), balance=5000)
    with shop.store._tx() as conn:  # 700 newer ones, all paid later
        conn.execute("INSERT INTO pos_payments (id, business_id, invoice_id, customer_id, method, amount_paise, verification, kind, received_by, at,"
                     " local_date, client_txn_id) SELECT 'pay_' || id, business_id, id, NULL, 'cash', 5000, 'cash', 'bill_settle', ?, issued_at,"
                     " local_date, 'pay-' || id FROM pos_invoices WHERE id LIKE 'inv_many_%'", (OWNER,))
    shop.now = NOW + timedelta(days=6)  # in the reminder days of the old one
    listed = follow.reminders(shop.biz, OWNER)
    assert [i["invoice_id"] for i in listed["items"]] == [old["id"]] and listed["to_send"] == 1 and listed["more"] is False
    assert follow.to_remind(shop.biz, OWNER) == 1
    assert follow.run()["bills"] == 1


def test_every_stage_of_an_order_has_its_place_on_the_live_orders_page():
    from app.services import pos_frontdesk as desk

    # "accepting" = the yes is being written; "awaiting_pay" is not the shop's yet. A new stage in FLOWS needs its row in LANES too.
    known = {"accepting", *(stage for flow in desk.FLOWS.values() for stage in flow)}
    assert set(desk.LANES["active"][0]) == known - set(desk.CLOSED)
    assert set(desk.LANES["done"][0]) == {*desk.CLOSED, "delivered"}


def test_open_enquiries_and_new_calls_are_not_hidden_behind_old_ones(shop):
    from app.services.pos_crm import PosCrm

    crm = PosCrm(shop.store)
    lead = crm.add_lead(shop.biz, OWNER, {"name": "Wedding order", "phone": "9100000009", "need": "100 plates"})["id"]
    bad = crm.add_complaint(shop.biz, OWNER, {"name": "Ravi", "subject": "Came cold", "priority": "low"})["id"]
    call = crm.add_followup(shop.biz, OWNER, {"lead_id": lead, "due_at": (NOW + timedelta(days=9)).isoformat(), "note": "Ask the date"})["id"]
    crm.close_followup(shop.biz, OWNER, call, {"status": "done", "outcome": "said yes"})
    with shop.store._tx() as conn:  # 320 older things that are over
        for table, key, over in (("pos_crm_leads", lead, {"stage": "won", "updated_at": "2027-01-01T00:00:00+00:00"}),
                                 ("pos_crm_complaints", bad, {"status": "closed", "priority": "urgent"}),
                                 ("pos_crm_followups", call, {"status": "done", "due_utc": "2026-01-01T00:00:00+00:00"})):
            row = {**dict(conn.execute(f"SELECT * FROM {table} WHERE id = ?", (key,)).fetchone()), **over}
            for i in range(320):
                row["id"] = f"old_{table}_{i}"
                conn.execute(f"INSERT INTO {table} ({','.join(row)}) VALUES ({','.join('?' * len(row))})", tuple(row.values()))
    leads = crm.leads(shop.biz, OWNER)
    assert lead in [r["id"] for r in leads] and len(leads) == 300 and leads[-1]["id"] == lead, "newest change first, as before"
    assert bad in [r["id"] for r in crm.complaints(shop.biz, OWNER)]
    assert crm.followups(shop.biz, OWNER, when="done")[-1]["id"] == call


def test_a_customer_is_found_by_his_number_however_many_came_after_him(shop):
    from app.services.pos_restaurant import PosRestaurant

    shop.person("Ravi", "9100000002")
    with shop.store._tx() as conn:
        conn.executemany("INSERT INTO pos_customers (id, business_id, name, phone, created_at, updated_at) VALUES (?, ?, 'Someone', ?, ?, ?)",
                         [(f"cus_{i}", shop.biz, f"92000{i:05d}", "2027-01-01", "2027-01-01") for i in range(1200)])
    desk = PosFrontDesk(shop.store, PosRestaurant(shop.store))
    assert [r["name"] for r in desk.receivers(shop.biz, OWNER, "910000")["receivers"]] == ["Ravi"]


# ------------------------------------------------------------------------------------------ reminders really go out (speed-1)
class _Fcm:
    def __init__(self) -> None:
        self.sent: list = []

    def post(self, url, json=None, headers=None, **_):  # noqa: A002 - the name httpx uses
        self.sent.append(json["message"]["notification"]["title"])
        return type("Answer", (), {"status_code": 200, "text": "{}", "json": staticmethod(lambda: {})})()


@pytest.fixture()
def push(shop, monkeypatch):
    from app.services.push_service import PushService

    fcm = _Fcm()
    service = PushService(shop.store.db_path, client=fcm, service_account_json=json.dumps(
        {"project_id": "p", "client_email": "c", "private_key": "k"}))
    monkeypatch.setattr(service, "_access_token", lambda: "token")
    for user in (OWNER, CUSTOMER):
        service.register(user, f"phone-of-{user}")
    return (lambda user, title, body, route, key: service.notify(user, title=title, body=body, route=route, event_key=key)), fcm


def test_a_baaki_reminder_goes_out_and_holds_nobody(shop, push):
    notify, fcm = push
    follow = PosDuesFollowup(shop.store, shop.bills, notify=notify, clock=lambda: shop.now)
    with shop.store._tx() as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS auth_accounts (phone_key TEXT PRIMARY KEY, user_id TEXT NOT NULL, created_at TEXT,"
                     " last_sign_in_at TEXT, sign_ins INTEGER)")
        conn.execute("INSERT INTO auth_accounts VALUES ('9100000002', ?, '', '', 1)", (CUSTOMER,))
    shop.credit(shop.person("Ravi", "9100000002"))
    shop.now = NOW + timedelta(days=6)
    began = time.monotonic()
    out = follow.run()
    assert time.monotonic() - began < 5, "it waited 20 seconds for its own lock"
    assert out["reminded"] == 1 and out["owners"] == 1 and len(fcm.sent) == 2, fcm.sent
    assert follow.run()["reminded"] == 0, "once a day"


def test_one_phone_that_fails_does_not_stop_the_other_shops_reminders(shop):
    told: list = []

    def notify(user, *words):
        if user == CUSTOMER and not told:
            told.append("failed")
            raise sqlite3.OperationalError("database is locked")
        told.append(user)

    follow = PosDuesFollowup(shop.store, shop.bills, notify=notify, clock=lambda: shop.now)
    with shop.store._tx() as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS auth_accounts (phone_key TEXT PRIMARY KEY, user_id TEXT NOT NULL, created_at TEXT,"
                     " last_sign_in_at TEXT, sign_ins INTEGER)")
        conn.execute("INSERT INTO auth_accounts VALUES ('9100000002', ?, '', '', 1)", (CUSTOMER,))
    ravi = shop.person("Ravi", "9100000002")
    shop.credit(ravi), shop.credit(ravi)
    shop.now = NOW + timedelta(days=6)
    assert follow.run()["reminded"] == 1
    assert follow.run()["reminded"] == 1, "the one that failed is tried again the same day"
    assert follow.run()["reminded"] == 0


def test_a_paper_reminder_goes_out_also_the_one_the_old_version_only_marked(shop, push):
    from app.services.due_reminders import DueReminders

    notify, fcm = push
    now = [datetime(2026, 12, 1, 5, 0, tzinfo=timezone.utc)]
    papers = DueReminders(shop.store.db_path, notify=notify, clock=lambda: now[0])
    for title in ("One", "Two"):
        papers.save(CUSTOMER, {"kind": "electricity", "title": title, "due_on": "2026-12-04"})
    with sqlite3.connect(shop.store.db_path) as conn:  # the old version: marked as sent, never sent
        conn.execute("UPDATE me_due_reminders SET sent = '3', told_at = '' WHERE title = 'One'")
    began = time.monotonic()
    assert papers.send_due() == {"sent": 2} and len(fcm.sent) == 2
    assert time.monotonic() - began < 5, "it waited 20 seconds for its own lock, once per person"
    assert papers.send_due() == {"sent": 0}


# ------------------------------------------------------------------------------------------ quick pages (speed-4, speed-6)
def _plan(shop: Shop, sql: str, *args) -> str:
    with shop.store._connect() as conn:
        return " | ".join(r["detail"] for r in conn.execute("EXPLAIN QUERY PLAN " + sql, args))


@pytest.mark.parametrize("sql", [
    "SELECT method FROM pos_payments WHERE invoice_id = ?",
    "SELECT totals FROM pos_invoices WHERE original_invoice_id = ? AND status = 'issued'",
    "SELECT role FROM pos_members WHERE active = 1 AND app_user_id = ?",
    "SELECT role FROM pos_members WHERE active = 1 AND phone_key = ?",
    "SELECT id FROM pos_businesses WHERE owner_user_id = ?",
])
def test_a_question_about_one_bill_or_person_never_reads_all_shops(shop, sql):
    plan = _plan(shop, sql, "x")
    assert "SEARCH" in plan and "SCAN" not in plan, plan


def test_the_order_behind_a_bill_and_the_open_bills_are_found_by_an_index(shop):
    from app.services.pos_restaurant import PosRestaurant

    PosFrontDesk(shop.store, PosRestaurant(shop.store))
    assert "SCAN" not in _plan(shop, "SELECT 1 FROM pos_desk_orders WHERE invoice_id = ?", "x")
    assert "idx_pos_invoices_unpaid" in _plan(shop, "SELECT * FROM pos_invoices WHERE business_id = ? AND status = 'issued' AND balance_paise > 0"
                                                    " ORDER BY issued_at", "x")
    assert "SCAN" not in _plan(shop, "SELECT MAX(local_date) FROM pos_invoices WHERE business_id = ? AND customer_id = ?", "x", "y")


def test_the_newest_bills_are_read_from_the_end_not_sorted_out_of_all(shop, monkeypatch):
    """Every open of the bill list read and sorted all bills ever made for its first 300: 217 ms with 100,000 bills, 17 with the index."""
    ravi = shop.person("Ravi", "9100000002")
    made = [shop.credit(ravi, paid=10000)["number"] for _ in range(5)]
    asked = []
    connect = shop.store._connect

    def listening():
        conn = connect()
        conn.set_trace_callback(asked.append)
        return conn

    monkeypatch.setattr(shop.store, "_connect", listening)
    assert [b["number"] for b in shop.bills.history(shop.biz, OWNER, limit=2, skip=1)["bills"]] == made[::-1][1:3]
    shop.store.invoices(shop.biz, OWNER)
    monkeypatch.undo()
    lists = [sql for sql in list(asked) if "FROM pos_invoices WHERE business_id" in sql and "ORDER BY issued_at DESC" in sql]
    assert len(lists) == 2
    for sql in lists:
        plan = _plan(shop, sql)
        assert "idx_pos_invoices_newest" in plan and "TEMP B-TREE" not in plan, plan


def test_stock_and_balances_are_added_up_from_the_index_alone(shop):
    stock = _plan(shop, "SELECT product_id, SUM(qty_milli) FROM pos_stock_moves WHERE business_id = ? GROUP BY product_id", "x")
    assert "COVERING INDEX idx_pos_stock_item" in stock, stock
    owed = _plan(shop, "SELECT SUM(debit_paise - credit_paise) FROM pos_ledger WHERE business_id = ? AND customer_id = ?", "x", "y")
    assert "COVERING INDEX" in owed, owed
    with shop.store._connect() as conn:
        assert not conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'idx_pos_stock_prod'").fetchone(), "two indexes for one job"
        shop.store.stock_move(shop.biz, OWNER, {"client_txn_id": "audit-stock-1", "product_id": shop.item, "kind": "purchase", "qty_milli": 7000})
        assert shop.store._stock_of(conn, shop.biz, shop.item) == shop.store._stock_map(conn, shop.biz)[shop.item] == 97000


def test_what_runs_out_soon_is_worked_out_without_reading_every_movement_ever_made(shop):
    """The morning brief asks it at every Home open of an owner."""
    from app.services.automations import Automations

    sold = Automations(shop.store.db_path, clock=lambda: NOW + timedelta(days=10))
    with shop.store._tx() as conn:
        for day, kind, qty in ((-90, "sale", -50000), (1, "sale", -12000), (2, "cancel", 2000), (3, "adjust", -9000)):
            conn.execute("INSERT INTO pos_stock_moves (business_id, product_id, qty_milli, kind, at, created_by) VALUES (?, ?, ?, ?, ?, ?)",
                         (shop.biz, shop.item, qty, kind, (NOW + timedelta(days=day)).isoformat(), OWNER))
    asked = []
    with shop.store._connect() as conn:
        conn.set_trace_callback(asked.append)
        try:
            row = sold._speed(conn, shop.biz)[shop.item]
        finally:
            conn.set_trace_callback(None)
        plans = {sql: " | ".join(r["detail"] for r in conn.execute("EXPLAIN QUERY PLAN " + sql)) for sql in asked if "pos_stock_moves" in sql}
    assert row["stock_milli"] == 90000 - 50000 - 12000 + 2000 - 9000 and row["known_days"] == row["window"]
    assert row["used_milli"] == 10000, "sold less what was cancelled, in the days looked at; a correction of the count is no sale"
    assert plans and all("idx_pos_stock_item" in p and "SCAN m" not in p for p in plans.values()), plans


def test_pages_that_only_read_do_not_wait_for_somebody_elses_save(shop):
    from app.services.pos_bargain import PosBargain
    from app.services.pos_delivery_jobs import PosDeliveryJobs
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_returns import PosReturns
    from app.services.pos_seats import PosSeats
    from app.services.pos_work import PosBookings

    desk = PosFrontDesk(shop.store, PosRestaurant(shop.store))
    follow = PosDuesFollowup(shop.store, shop.bills, clock=lambda: shop.now)
    made = (PosBargain, PosReturns, PosSeats, PosBookings, PosDeliveryJobs, FairDeal)
    for service in made:
        service(shop.store)
    shop.credit(shop.person("Ravi", "9100000002"))
    shop.store.products(shop.biz, OWNER)  # the new item gets its number
    busy = sqlite3.connect(shop.store.db_path, isolation_level=None)
    busy.execute("BEGIN IMMEDIATE")
    try:
        began = time.monotonic()
        assert shop.store.products(shop.biz, OWNER) and desk.orders(shop.biz, OWNER)["orders"] == []
        assert len(follow.reminders(shop.biz, OWNER)["items"]) == 1 and len(shop.bills.due_bills(shop.biz, OWNER)) == 1
        assert shop.bills.my_bills(CUSTOMER) == []
        for service in made:
            service(shop.store)
        assert time.monotonic() - began < 2
    finally:
        busy.execute("ROLLBACK")
        busy.close()


# ------------------------------------------------------------------------------------------ a new version starts for many at once
def test_many_people_at_once_right_after_a_new_version(shop):
    for round_ in range(6):
        with sqlite3.connect(shop.store.db_path) as conn:
            conn.execute("ALTER TABLE pos_members DROP COLUMN tools")
            conn.execute("DROP INDEX idx_pos_stock_item")
        wrong: list = []
        gate = threading.Barrier(8)

        def start() -> None:
            gate.wait()
            try:
                PosStore(shop.store.db_path).my_businesses(OWNER)
            except Exception as error:  # noqa: BLE001 - what a person would have seen as "server error"
                wrong.append(repr(error))

        people = [threading.Thread(target=start) for _ in range(8)]
        [t.start() for t in people], [t.join() for t in people]
        assert wrong == [], (round_, wrong)


def test_the_repair_that_belongs_to_a_new_column_is_never_lost(shop, monkeypatch):
    shop.store.set_member(shop.biz, OWNER, "9100000004", "cashier")
    with sqlite3.connect(shop.store.db_path) as conn:
        conn.execute("ALTER TABLE pos_members DROP COLUMN tools")
    real = PosStore._first_ticks

    def stopped(conn, added):
        raise RuntimeError("the server was stopped here")

    monkeypatch.setattr(PosStore, "_first_ticks", staticmethod(stopped))
    with pytest.raises(RuntimeError):
        PosStore(shop.store.db_path)
    with sqlite3.connect(shop.store.db_path) as conn:
        assert "tools" not in {r[1] for r in conn.execute("PRAGMA table_info(pos_members)")}, "half done: the ticks would never be set"
    monkeypatch.setattr(PosStore, "_first_ticks", staticmethod(real))
    PosStore(shop.store.db_path)
    with sqlite3.connect(shop.store.db_path) as conn:
        assert conn.execute("SELECT tools FROM pos_members WHERE phone_key = '9100000004'").fetchone()[0], "the cashier's first ticks"


def test_every_new_column_goes_through_the_one_helper():
    bare = []
    for path in sorted(APP.rglob("*.py")):
        text = path.read_text(encoding="utf-8")
        for found in re.finditer(r"\.execute(?:script)?\(\s*f?[\"']+\s*ALTER TABLE[^\"']*ADD(?: COLUMN)?", text):
            bare.append(f"{path.relative_to(APP)}:{text[:found.start()].count(chr(10)) + 1}")
    bare = [b for b in bare if not b.startswith("database/columns.py")]
    assert bare == [], "use app.database.columns.add_column: two people at once right after a new version = 'duplicate column name'"


# ------------------------------------------------------------------------------------------ what one shop must not do to another
def test_a_shop_cannot_change_another_shops_seats(shop):
    from app.services.pos_seats import PosSeats

    seats = PosSeats(shop.store, clock=lambda: shop.now)
    hall = seats.save_unit(shop.biz, OWNER, {"name": "Hall A", "rows": 5, "per_row": 10})
    other = "app-phone-9100000009"
    theirs = shop.store.create_business(other, {"name": "Other", "template": "kirana", "invoice_prefix": "OT", "state_code": "37",
                                                "registration_type": "unregistered"})["id"]
    with pytest.raises(PosError) as refused:
        seats.save_unit(theirs, other, {"id": hall["id"], "name": "TAKEN", "rows": 1, "per_row": 1})
    assert refused.value.status == 404
    assert [(u["name"], u["rows"]) for u in seats.units(shop.biz, OWNER)] == [("Hall A", 5)]
    assert seats.save_unit(shop.biz, OWNER, {"id": hall["id"], "name": "Hall B", "rows": 5, "per_row": 10})["name"] == "Hall B"


def test_a_shop_gives_itself_no_stars_and_hides_no_review(shop):
    from app.services.pos_ratings import PosRatings
    from app.services.pos_restaurant import PosRestaurant

    desk = PosFrontDesk(shop.store, PosRestaurant(shop.store))
    ratings = PosRatings(shop.store)
    shop.store.set_member(shop.biz, OWNER, "9100000004", "cashier")
    cashier = "app-phone-9100000004"
    stars = {}
    for n, who in enumerate((CUSTOMER, OWNER, cashier)):
        order = desk.place(who, f"ASKODOX-ORDER:{shop.biz}", {"items": [{"product_id": shop.item, "qty": 1}], "kind": "takeaway",
                                                             "client_txn_id": f"audit-star-{n}"})
        with shop.store._tx() as conn:
            conn.execute("UPDATE pos_desk_orders SET stage = 'done' WHERE id = ?", (order["id"],))
        stars[who] = ratings.rate(who, order["id"], 2 if who == CUSTOMER else 5, {})["saved"]
        assert ratings.ask(who, order["id"]) is None
    assert stars == {CUSTOMER: 1, OWNER: 0, cashier: 0}
    review = ratings.write_review(CUSTOMER, shop.biz, 1, "Not good", [])
    with pytest.raises(PosError):
        ratings.write_review(cashier, shop.biz, 5, "Very good", [])
    for who in (OWNER, cashier, "app-phone-9100000007", "app-phone-9100000008"):
        assert ratings.report(who, review["id"])["hidden"] is False
    with shop.store._connect() as conn:
        assert ratings.summary(conn, shop.biz)["average"] == 1.5 and ratings.summary(conn, shop.biz)["count"] == 2


def test_only_who_sends_it_to_the_customer_sees_the_delivery_code(shop):
    from app.services.pos_delivery_jobs import PosDeliveryJobs

    jobs = PosDeliveryJobs(shop.store, clock=lambda: shop.now)
    for phone, role in (("9100000004", "cashier"), ("9100000005", "delivery"), ("9100000006", "waiter")):
        shop.store.set_member(shop.biz, OWNER, phone, role)
    job = jobs.create(shop.biz, OWNER, {"to": "Near the temple", "item": "Rice", "ask": "none"})
    seen = {who: jobs.job(shop.biz, f"app-phone-{who}", job["id"]) for who in ("9100000004", "9100000005", "9100000006")}
    assert len(seen["9100000004"]["drop_code"]) == 4 and "/t/" in seen["9100000004"]["share_text"]
    for who in ("9100000005", "9100000006"):
        assert "drop_code" not in seen[who] and not seen[who]["track_path"] and not seen[who].get("share_text")


# ------------------------------------------------------------------------------------------ the same over HTTP, as the phones ask
def test_the_shop_pages_over_http(monkeypatch):
    import uuid

    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    for name in ("pos_store", "pos_bills", "pos_frontdesk"):
        monkeypatch.setattr(container, name, None, raising=False)
    client, owner = TestClient(app), f"app-phone-91{uuid.uuid4().int % 10**8:08d}"

    def ask(way: str, path: str, status: int = 200, who: str = owner, **body):
        answer = client.request(way, f"/api/pos/businesses{path}", json=body or None,
                                headers={"Authorization": f"Bearer {issue_token(who, container.settings.session_token_secret)}"})
        assert answer.status_code == status, (path, answer.text)
        return answer.json()

    biz = ask("POST", "", name="Audit Kirana", state_code="37", template="kirana")["id"]
    item = ask("POST", f"/{biz}/products", name="Rice", unit="pcs", price_paise=10000)["id"]
    ravi = ask("POST", f"/{biz}/customers", name="Ravi", phone="9100000002")["id"]
    bills = [ask("POST", f"/{biz}/invoices", client_txn_id=uuid.uuid4().hex[:16], customer_id=ravi, payments=[],
                 lines=[{"product_id": item, "qty_milli": 1000 * n}])["id"] for n in (1, 2, 3)]

    def owed() -> set:
        dues = ask("GET", f"/{biz}/dues")
        return {ask("GET", f"/{biz}/hub")["dues"]["paise"], ask("GET", f"/{biz}/sales?period=month")["dues_paise"], dues["total_paise"],
                sum(b["due_paise"] for p in dues["people"] for b in p["bills"]), ask("GET", f"/{biz}/bills?due=true")["totals"]["due"],
                sum(b["balance_paise"] for b in ask("GET", f"/{biz}/invoices")["invoices"]),
                sum(r["due_paise"] for r in ask("GET", f"/{biz}/dues/reminders")["items"])}

    assert owed() == {60000}
    ask("POST", f"/{biz}/bills/{bills[1]}/settle", method="cash", pay="cash", amount_paise=20000, client_txn_id=uuid.uuid4().hex[:16])
    assert owed() == {40000}
    ask("POST", f"/{biz}/customers/{ravi}/payments", client_txn_id=uuid.uuid4().hex[:16], method="cash", amount_paise=15000)
    assert owed() == {25000}
    assert [b["due_paise"] for b in ask("GET", f"/{biz}/dues")["people"][0]["bills"]] == [25000], "the oldest bill first"
    assert ask("GET", f"/{biz}/customers")["more"] is False and ask("GET", f"/{biz}/products")["more"] is False
    ask("POST", f"/{biz}/members", phone="9100000005", role="delivery")
    ask("POST", f"/{biz}/dues/{bills[2]}/call", 403, who="app-phone-9100000005")  # "not allowed", not a server error


def test_a_review_hidden_by_reports_waits_for_our_person_and_can_come_back(monkeypatch, tmp_path):
    """Three friends of a shop hid a true review for ever: nobody was ever asked."""
    import dataclasses

    from fastapi.testclient import TestClient

    from app.repositories.command_center_repository import CommandCenterRepository
    from app.services import rate_limit
    from app.services.session_tokens import issue_token

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "review.db"))
    from app.api.app_factory import create_app

    rate_limit.reset_for_tests()
    app = create_app()
    client, container = TestClient(app), app.state.container
    container.settings = dataclasses.replace(container.settings, admin_seed_key="owner-audit-review")
    container.command_center_repository, container.platform = CommandCenterRepository(str(tmp_path / "cc.db")), None
    boss = {"X-ASKODOX-Admin-Key": "owner-audit-review"}

    def signed(who: str) -> dict:
        return {"Authorization": "Bearer " + issue_token(who, container.settings.session_token_secret)}

    biz = client.post("/api/pos/businesses", headers=signed(OWNER), json={"name": "Review Shop", "state_code": "37", "template": "kirana"}).json()["id"]
    base = f"/api/pos/businesses/{biz}"
    item = client.post(f"{base}/products", headers=signed(OWNER), json={"name": "Rice", "unit": "pcs", "price_paise": 10000}).json()["id"]
    ravi = client.post(f"{base}/customers", headers=signed(OWNER), json={"name": "Ravi", "phone": CUSTOMER[-10:]}).json()["id"]
    assert client.post(f"{base}/invoices", headers=signed(OWNER), json={
        "client_txn_id": "audit-review-1", "customer_id": ravi, "payments": [], "lines": [{"product_id": item, "qty_milli": 1000}]}).status_code == 200
    rid = client.post(f"/api/pos/shops/{biz}/review", headers=signed(CUSTOMER), json={"stars": 1, "text": "Short weight"}).json()["id"]

    def report(*tails: int) -> list:
        return [client.post(f"/api/pos/shops/reviews/{rid}/report", headers=signed(f"app-phone-92000000{t:02d}")).json()["hidden"] for t in tails]

    def seen() -> list:
        ratings = container.pos_frontdesk.ratings
        with ratings.store._connect() as conn:
            return [r["text"] for r in ratings._reviews(conn, biz, "app-phone-9300000001")]

    assert report(1, 2, 3, 4) == [False, False, True, True] and seen() == []
    staff = client.post("/admin/cc/staff", headers=boss, json={"name": "Helper", "role": "customer_support"}).json()
    client.patch(f"/admin/cc/staff/{staff['id']}", headers=boss, json={"phone": "919100000099"})
    desk = {"X-ASKODOX-Staff-Session": client.post("/api/staff/session", headers=signed("app-phone-9100000099")).json()["session"]}
    tasks = [t for t in client.get("/admin/cc/workspace/tasks", headers=desk).json()["items"] if t["data"].get("evidence", {}).get("review_id") == rid]
    assert len(tasks) == 1 and "Short weight" in tasks[0]["data"]["why"], "one task, however many reports"
    assert CUSTOMER[-10:] not in str(tasks[0]) and "9200000001" not in str(tasks[0]), "never who wrote it or who reported it"
    url = f"/admin/cc/workspace/shop-reviews/{tasks[0]['id']}"
    assert client.post(url, headers=signed(OWNER), json={"keep": False}).status_code in (401, 403), "not the shop's to decide"
    assert client.post(url, headers=desk, json={"keep": True}).json() == {"ok": True, "review": "shown again"}
    assert seen() == ["Short weight"] and report(5, 6) == [False, False], "decided once: the same words are not hidden again"
    assert client.post(url, headers=desk, json={"keep": False}).status_code == 404, "the task is done"

    container.pos_frontdesk.ratings.clock = lambda: datetime.now(timezone.utc) + timedelta(minutes=1)
    client.post(f"/api/pos/shops/{biz}/review", headers=signed(CUSTOMER), json={"stars": 1, "text": "Bad words now"})
    assert report(7) == [True], "changed words are looked at again"
    again = next(t for t in client.get("/admin/cc/workspace/tasks", headers=desk).json()["items"] if t["data"].get("evidence", {}).get("review_id") == rid)
    client.post(f"/admin/cc/workspace/shop-reviews/{again['id']}", headers=desk, json={"keep": False})
    assert seen() == [] and report(8) == [True]
    assert not client.get("/admin/cc/workspace/tasks", headers=desk).json()["items"], "a review that was taken away makes no new task"
