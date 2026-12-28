"""One yes is saved ONCE (full audit 2026-12-28): the server saved it, the answer was lost, the app says "please tap again". The
second tap carries the same id and must change nothing; a new id is a new entry; no id (an older phone) works as before."""
import uuid

import pytest
from fastapi.testclient import TestClient

from app.services.session_tokens import issue_token


@pytest.fixture(scope="module")
def shop():
    from server import app, container

    client = TestClient(app)
    user = "app-phone-919" + str(uuid.uuid4().int)[:9]
    head = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}
    made = client.post("/api/pos/businesses", headers=head, json={"name": "Audit kirana", "registration_type": "unregistered",
                                                                 "state_code": "37", "template": "kirana"})
    assert made.status_code == 200, made.text

    class Shop:
        id = made.json()["id"]

        def go(self, method, path, body=None, ok=200):
            out = client.request(method, f"/api/pos/businesses/{self.id}{path}", headers=head, json=body)
            assert out.status_code == ok, out.text
            return out.json()

    return Shop()


def _txn():
    return "pos-" + uuid.uuid4().hex[:16]


def test_salary_advance_and_bonus(shop):
    shop.go("POST", "/members", {"phone": "9848011111", "role": "cashier", "label": "Raju"})
    ref = next(p["ref"] for p in shop.go("GET", "/attendance/today")["people"] if p.get("name") == "Raju")
    one = _txn()
    first = shop.go("POST", f"/staff/{ref}/advance", {"amount_paise": 50000, "client_txn_id": one})
    assert shop.go("POST", f"/staff/{ref}/advance", {"amount_paise": 50000, "client_txn_id": one}) == first
    assert shop.go("GET", f"/attendance/month?ref={ref}")["advance_paise"] == 50000
    assert shop.go("GET", "/cashbook")["expense_paise"] == 50000
    shop.go("POST", f"/staff/{ref}/advance", {"amount_paise": 50000, "client_txn_id": _txn()})  # really a second one
    shop.go("POST", f"/staff/{ref}/advance", {"amount_paise": 50000})  # an older phone
    assert shop.go("GET", f"/attendance/month?ref={ref}")["advance_paise"] == 150000
    two = _txn()
    for _ in range(2):
        shop.go("POST", f"/staff/{ref}/bonus", {"amount_paise": 20000, "client_txn_id": two})
    assert shop.go("GET", f"/attendance/month?ref={ref}")["salary"]["bonus_paise"] == 20000


def test_monthly_fee_and_member(shop):
    plan = shop.go("POST", "/monthly/plans", {"name": "Milk", "amount_paise": 100000})
    one = _txn()
    for _ in range(2):
        month = shop.go("POST", "/monthly/members", {"plan_id": plan["id"], "name": "Sita", "client_txn_id": one})
    assert [m["name"] for m in month["members"]] == ["Sita"]
    member, pay = month["members"][0]["id"], _txn()
    for _ in range(2):
        month = shop.go("POST", f"/monthly/members/{member}/pay", {"amount_paise": 40000, "client_txn_id": pay})
        assert month["members"][0]["paid_paise"] == 40000
    # Another person's fee under the same id is refused, never mixed up.
    shop.go("POST", "/monthly/members", {"plan_id": plan["id"], "name": "Gita", "client_txn_id": pay}, ok=409)
    month = shop.go("POST", f"/monthly/members/{member}/pay", {"amount_paise": 40000, "client_txn_id": _txn()})
    assert month["members"][0]["paid_paise"] == 80000


def test_membership_and_renewal(shop):
    body = {"name": "Ravi", "phone": "9848022222", "months": 1, "fee_paise": 50000, "paid": True, "client_txn_id": _txn()}
    member = shop.go("POST", "/memberships", body)
    assert shop.go("POST", "/memberships", body)["id"] == member["id"], "the same tap, not 'already here'"
    shop.go("POST", "/memberships", {**body, "client_txn_id": _txn()}, ok=409)
    one = _txn()
    first = shop.go("POST", f"/memberships/{member['id']}/renew", {"client_txn_id": one})
    again = shop.go("POST", f"/memberships/{member['id']}/renew", {"client_txn_id": one})
    assert again["end_date"] == first["end_date"] and again["renewed"] == first["renewed"]
    assert shop.go("GET", "/memberships/report")["collected_paise"] == 100000


def test_customer(shop):
    one = shop.go("POST", "/customers", {"name": "Lakshmi", "phone": "98480 33333"})
    again = shop.go("POST", "/customers", {"name": "lakshmi", "phone": "+91 9848033333", "address": "Main road"})
    assert again["id"] == one["id"] and again["address"] == "Main road" and again["name"] == "Lakshmi"
    assert shop.go("POST", "/customers", {"name": "Ramu", "phone": "9848033333"})["id"] != one["id"], "a family shares a phone"
    txn = _txn()
    no_phone = {shop.go("POST", "/customers", {"name": "Raju", "client_txn_id": txn})["id"] for _ in range(2)}
    assert len(no_phone) == 1
    assert shop.go("POST", "/customers", {"name": "Raju"})["id"] not in no_phone, "two people may have one name"


def test_quick_bill_with_a_new_name_and_a_changed_bill(shop):
    body = {"lines": [{"name": "Rice", "amount_paise": 30000}], "advance_paise": 10000, "name": "Kiran", "client_txn_id": _txn()}
    bill = shop.go("POST", "/quick-bill", body)
    assert shop.go("POST", "/quick-bill", body)["id"] == bill["id"]
    changed = {**body, "lines": [{"name": "Rice", "amount_paise": 30000}, {"name": "Oil", "amount_paise": 5000}],
               "customer_id": bill["customer_id"], "revise_of": bill["id"], "client_txn_id": _txn()}
    new = shop.go("POST", "/quick-bill", changed)
    again = shop.go("POST", "/quick-bill", changed)
    assert again["id"] == new["id"] and again["revised_from"] == new["revised_from"] == bill["number"]


def test_part_payment_while_billing_an_order(shop):
    item = shop.go("POST", "/products", {"name": "Tea", "unit": "pcs", "price_paise": 50000})
    who = shop.go("POST", "/customers", {"name": "Bala", "phone": "9848044444"})["id"]
    order = shop.go("POST", "/desk/orders", {"kind": "takeaway", "source": "counter", "client_txn_id": _txn(), "name": "Bala",
                                             "phone": "9848044444", "items": [{"product_id": item["id"], "qty": 1}]})
    if order["stage"] == "placed":
        shop.go("POST", f"/desk/orders/{order['id']}/confirm", {"decisions": {}})
    for body in ({"payments": [{"method": "cash", "amount_paise": 20000}], "customer_id": who, "client_txn_id": _txn()},) * 2:
        bill = shop.go("POST", f"/desk/orders/{order['id']}/bill", body)
    assert bill["invoice_number"]
    owes = {p["name"]: p["due_paise"] for p in shop.go("GET", "/dues")["people"]}
    assert owes["Bala"] == 30000, "20,000 was taken once"
