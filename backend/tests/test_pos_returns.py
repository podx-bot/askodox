"""Returns at ANY hour (owner 2026-12-05): the customer asks from a bill the shop sent; the shop's own rules (said in
words) accept / decline by themselves, otherwise the owner says yes / no; pickup by the shop's own people; the refund is
the shop's own credit note (stock back) with the owner's yes on how the money went back."""
import sqlite3
from datetime import datetime, timedelta, timezone

import pytest

from app.services.pos_bills import PosBills
from app.services.pos_quick_bill import PosQuickBill
from app.services.pos_returns import PosReturns, decide, parse_said, pickup_time, reason_text
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000401"
CUSTOMER = "app-phone-9400000499"
OTHER = "app-phone-9400000477"


class _Jobs:
    def __init__(self):
        self.made = []

    def create(self, business_id, user, data):
        self.made.append((business_id, user, data))
        return {"id": "dlv_test"}


@pytest.fixture()
def env(tmp_path):
    now = [datetime(2026, 12, 4, 17, 0, tzinfo=timezone.utc)]  # 22:30 in India: after closing time
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    biz = store.create_business(OWNER, {"name": "Lakshmi Stores", "template": "general", "invoice_prefix": "LS",
                                        "state_code": "37", "registration_type": "unregistered"})["id"]
    store.add_product(biz, OWNER, {"name": "Steel Bottle", "unit": "pcs", "price_paise": 25000, "track_stock": True})
    store.add_product(biz, OWNER, {"name": "Tomato vegetables", "unit": "pcs", "price_paise": 4000})
    pushes = []
    notify = lambda u, t, b, r, k: pushes.append((u, t, r, k))
    bills = PosBills(store, notify=notify, pay_to=lambda *a: [], clock=lambda: now[0])
    with sqlite3.connect(store.db_path) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS auth_accounts (phone_key TEXT PRIMARY KEY, user_id TEXT NOT NULL,"
                     " created_at TEXT, last_sign_in_at TEXT, sign_ins INTEGER)")
        conn.execute("INSERT INTO auth_accounts VALUES ('9400000499', ?, '', '', 1)", (CUSTOMER,))
    inv = PosQuickBill(store).make(biz, OWNER, {"lines": [{"item_no": 1, "count": 2}, {"item_no": 2, "count": 1}],
                                                "advance_paise": 0, "phone": "9400000499",
                                                "client_txn_id": "qb-ret-0001"})
    bills.send(biz, OWNER, inv["id"], "9400000499", base_url="https://x.test")
    jobs = _Jobs()
    returns = PosReturns(store, notify=notify, deliveries=jobs, clock=lambda: now[0])
    return store, returns, biz, inv, pushes, jobs, now


def test_owner_rules_heard_from_words_in_any_language():
    assert parse_said("7 రోజుల్లో రిటర్న్")["days"] == 7
    assert parse_said("returns within 3 days")["days"] == 3
    assert parse_said("కూరగాయలు, పాలు రిటర్న్ లేదు")["never"] == "కూరగాయలు, పాలు"
    assert parse_said("no returns on vegetables, milk")["never"] == "vegetables, milk"
    assert parse_said("returns off")["enabled"] is False
    assert parse_said("hello there")["found"] == []


def test_decide_is_pure_and_names_the_reason():
    t0 = datetime(2026, 12, 1, tzinfo=timezone.utc)
    rules = {"enabled": True, "days": 3, "never": "vegetables"}
    assert decide(None, t0, ["Bottle"], t0)["status"] == "asked"
    assert decide(rules, t0, ["Bottle"], t0 + timedelta(days=2))["status"] == "accepted"
    assert decide(rules, t0, ["Bottle"], t0 + timedelta(days=5)) == {"status": "declined", "reason": "days:3"}
    assert decide(rules, t0, ["Tomato vegetables"], t0)["reason"] == "never:Tomato vegetables"
    assert decide({"enabled": False}, t0, ["x"], t0)["reason"] == "no_returns"
    assert "3" in reason_text("days:3", True) and "3 days" in reason_text("days:3", False)


def test_pickup_time_is_never_in_the_past():
    now = datetime(2026, 12, 4, 17, 0, tzinfo=timezone.utc)  # 22:30 IST
    assert pickup_time("evening", now).startswith("2026-12-05T18:00")  # today's evening is gone
    assert pickup_time("morning", now).startswith("2026-12-05T08:00")
    assert pickup_time("night", now).startswith("2026-12-05T21:00")


def test_late_night_return_owner_decides_then_pickup_then_refund_credit_note(env):
    store, returns, biz, inv, pushes, jobs, now = env
    opts = returns.options(CUSTOMER, inv["id"])
    assert opts["likely"] == "asked" and [l["name"] for l in opts["lines"]] == ["Steel Bottle", "Tomato vegetables"]
    with pytest.raises(PosError):
        returns.options(OTHER, inv["id"])  # not their bill
    with pytest.raises(PosError):
        returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "damaged", "address": ""})
    got = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1, "qty_milli": 1000}],
                                 "reason": "damaged", "when": "morning", "address": "Door 4-12, Gandhi Nagar"})
    assert got["status"] == "asked" and got["pickup_at"].startswith("2026-12-05T08:00")
    assert pushes[-1][0] == OWNER and pushes[-1][2] == f"/pos/{biz}/returns"
    with pytest.raises(PosError):  # one open return per bill
        returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "damaged",
                               "bring_self": True})
    with pytest.raises(PosError):
        returns.pickup(biz, OWNER, got["id"])  # accept first
    ok = returns.decide_owner(biz, OWNER, got["id"], True)
    assert ok["status"] == "accepted" and pushes[-1][0] == CUSTOMER
    sent = returns.pickup(biz, OWNER, got["id"])
    assert sent["status"] == "pickup" and jobs.made[-1][2]["from"].startswith("Door 4-12")
    assert jobs.made[-1][2]["to"] == "Lakshmi Stores" and jobs.made[-1][2]["ask"] == "auto"
    with pytest.raises(PosError):
        returns.received(biz, OWNER, got["id"], "gold")
    done = returns.received(biz, OWNER, got["id"], "upi")
    assert done["status"] == "refunded" and done["refund_paise"] == 25000 and done["refund_method"] == "upi"
    with sqlite3.connect(store.db_path) as conn:
        kinds = [r[0] for r in conn.execute("SELECT doc_kind FROM pos_invoices WHERE original_invoice_id = ?",
                                            (inv["id"],))]
    assert kinds == ["credit_note"]
    assert returns.mine(CUSTOMER)["returns"][0]["status"] == "refunded"
    assert pushes[-1][0] == CUSTOMER and "₹250" in pushes[-1][1]


def test_rules_said_by_owner_decide_without_him(env):
    store, returns, biz, inv, pushes, jobs, now = env
    with pytest.raises(PosError):
        returns.say_rules(biz, OTHER, "7 రోజుల్లో రిటర్న్")  # not his shop
    assert returns.say_rules(biz, OWNER, "hello")["found"] == []
    returns.say_rules(biz, OWNER, "7 రోజుల్లో రిటర్న్")
    returns.say_rules(biz, OWNER, "no returns on vegetables")
    assert returns.get_rules(biz, OWNER)["rules"] == {"enabled": True, "days": 7, "never": "vegetables",
                                                      "said": "no returns on vegetables"}
    veg = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 2}], "reason": "quality",
                                 "bring_self": True})
    assert veg["status"] == "declined" and "Tomato vegetables" in veg["why_en"]
    bottle = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "size",
                                    "bring_self": True})
    assert bottle["status"] == "accepted" and bottle["decided_by"] == "rules" and bottle["bring_self"]
    with pytest.raises(PosError):
        returns.pickup(biz, OWNER, bottle["id"])  # the customer brings it
    assert returns.cancel(CUSTOMER, bottle["id"])["status"] == "cancelled"
    now[0] += timedelta(days=9)
    late = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "size",
                                  "bring_self": True})
    assert late["status"] == "declined" and "7" in late["why_te"]
    assert [r["status"] for r in returns.shop_list(biz, OWNER)["returns"]] == ["declined", "declined"]


def test_routes_need_sign_in():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    assert client.get("/api/me/returns").status_code == 401
    assert client.post("/api/me/returns", json={"invoice_id": "x", "reason": "damaged"}).status_code == 401
    assert client.get("/api/pos/businesses/b1/returns").status_code == 401
