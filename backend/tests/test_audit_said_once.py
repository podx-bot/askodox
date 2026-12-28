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


def test_item_supplier_and_delivery(shop):
    item = {"name": "Butter", "unit": "pcs", "price_paise": 5000, "track_stock": True, "opening_stock_milli": 10000, "client_txn_id": _txn()}
    one = shop.go("POST", "/products", item)
    assert shop.go("POST", "/products", item)["id"] == one["id"]
    stock = [p["stock_milli"] for p in shop.go("GET", "/products")["products"] if p["name"] == "Butter"]
    assert stock == [10000], "one item, one opening stock"
    assert shop.go("POST", "/products", {**item, "client_txn_id": _txn()})["id"] != one["id"], "really a second one"
    seller = {"name": "Dairy", "client_txn_id": _txn()}
    assert shop.go("POST", "/suppliers", seller)["id"] == shop.go("POST", "/suppliers", seller)["id"]
    job = {"from": "Shop", "to": "Market", "item": "Cake", "ask": "none", "client_txn_id": _txn()}
    first = shop.go("POST", "/delivery-jobs", job)
    assert shop.go("POST", "/delivery-jobs", job)["id"] == first["id"]
    assert shop.go("POST", "/delivery-jobs", {**job, "client_txn_id": ""})["id"] != first["id"], "an older phone: as before"
    shop.go("POST", "/suppliers", {"name": "Dairy", "client_txn_id": job["client_txn_id"]}, ok=409)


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


def test_older_bills_come_after_the_ones_the_phone_has(shop):
    for n in range(5):
        shop.go("POST", "/quick-bill", {"lines": [{"name": "", "amount_paise": 1000 + n}], "advance_paise": 1000 + n,
                                        "method": "cash", "name": "", "phone": "", "rate_bp": 0, "client_txn_id": _txn()})
    every = shop.go("GET", "/bills?limit=300")
    assert every["more"] is False and every["skipped"] == 0
    numbers, cash, skip = [], 0, 0
    while True:
        page = shop.go("GET", f"/bills?limit=2&skip={skip}")
        assert page["skipped"] == skip
        numbers += [b["number"] for b in page["bills"]]
        cash += page["totals"].get("cash", 0)
        skip += len(page["bills"])
        if not page["more"]:
            break
    assert numbers == [b["number"] for b in every["bills"]] and len(numbers) >= 5
    assert cash == every["totals"]["cash"]


def test_an_older_phone_can_save_the_studio_photo(shop):
    """The studio's photo went out as a big PNG and was refused after the free picture was used."""
    import base64
    import io
    import os

    from PIL import Image

    item = shop.go("POST", "/products", {"name": "Rice", "unit": "kg", "price_paise": 5000, "client_txn_id": _txn()})
    out, grain = io.BytesIO(), os.urandom(900 * 900 * 3)
    Image.frombytes("RGB", (900, 900), bytes(120 + (b & 15) for b in grain)).save(out, "PNG")  # a photo's grain
    assert 1_000_000 < len(out.getvalue()) < 2_000_000
    shop.go("PUT", f"/products/{item['id']}/photo", {"image_base64": base64.b64encode(out.getvalue()).decode()})
    kept = base64.b64decode(shop.go("GET", f"/products/{item['id']}/photo")["image_base64"])
    assert kept[:3] == b"\xff\xd8\xff" and len(kept) < 300_000
