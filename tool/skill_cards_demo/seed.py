"""One demo shop for the chat-card test (tool/skill_cards_demo/run.py): items, staff with salary, people who owe, orders.
TEST server only (world.py refuses the live one)."""
from __future__ import annotations

import os
import sys
from datetime import date, timedelta

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "demo_world"))
from world import World, _id, first_id, ok  # noqa: E402

OWNER, BUYER, RIDER = "7000000001", "7000000004", "7000000003"
STAFF = [("7000001111", "Ravi", "waiter", 1000000), ("7000002222", "సుజాత", "cashier", 1200000),
         ("7000003333", "Kiran", "kitchen", 900000)]


def seed(base: str, secret: str) -> dict:
    w = World(base, secret)
    c = lambda m, p, who=OWNER, **k: ok(w.call(m, p, who, **k))  # noqa: E731
    biz = first_id(c("POST", "/api/pos/businesses", json={"name": "Sai Tiffins", "state_code": "37", "template": "restaurant"}))
    b = f"/api/pos/businesses/{biz}"
    c("PUT", f"/api/shops/{biz}/profile", json={"category": "food", "subcategory": "tiffin", "description": "Demo",
                                                "address": "Main road, Vuyyuru"})
    items = {}
    for name, rupees in (("టీ", 10), ("ఇడ్లీ", 30), ("మసాలా దోశ", 60), ("Vada", 35)):
        items[name] = first_id(c("POST", f"{b}/products", json={"name": name, "unit": "pcs", "price_paise": rupees * 100,
                                                                "track_stock": True}))
        c("POST", f"{b}/stock", json={"product_id": items[name], "kind": "purchase", "qty_milli": 100000, "reason": "demo"})
    for phone, name, role, salary in STAFF:
        c("POST", f"{b}/members", json={"phone": phone, "role": role, "label": name, **({"tools": ["payalerts", "sale"]} if role == "cashier" else {})})
        c("PUT", f"{b}/staff/{phone[-4:]}/pay", json={"salary_kind": "month", "salary_paise": salary})
        for n in range(1, 11):
            c("POST", f"{b}/attendance/mark", json={"ref": phone[-4:], "date": str(date.today() - timedelta(days=n)), "status": "P"})
    c("POST", f"{b}/members", json={"phone": RIDER, "role": "delivery", "label": "రమేష్"})
    c("PUT", "/api/me/work-status", RIDER, json={"colour": "free"})
    c("POST", "/api/dispatch/consent", RIDER, json={})
    for name, phone, n in (("Raju", "7000005551", 5), ("Lakshmi", "7000005552", 3)):
        cust = first_id(c("POST", f"{b}/customers", json={"name": name, "phone": phone}))
        c("POST", f"{b}/invoices", json={"client_txn_id": _id(), "customer_id": cust, "payments": [],
                                         "lines": [{"product_id": items["మసాలా దోశ"], "qty_milli": n * 1000}]})
    c("POST", f"{b}/invoices", json={"client_txn_id": _id(), "payments": [{"method": "cash", "amount_paise": 6000}],
                                     "lines": [{"product_id": items["ఇడ్లీ"], "qty_milli": 2000}]})
    # Two followers with a phone: an offer has someone to reach.
    for who in (BUYER, "7000000005"):
        c("POST", f"/api/shops/{biz}/follow", who)
        c("POST", "/api/me/push-token", who, json={"token": f"demo-token-of-{who}-only-for-the-test"})
    # A camera phone is paired and it saw goods arrive (the same calls the camera phone makes).
    c("POST", f"{b}/camera-jobs/assign", json={"answer": "yes", "members": {}})
    eyes = c("POST", f"{b}/camera-eyes/device", json={})["secret"]
    c("POST", f"{b}/camera-eyes/relay", json={"box": "demo-box", "hint": "arrival"}, headers={"X-Eyes-Device": eyes})
    # The owner takes orders by hand here, so the card has something to ask.
    c("PUT", f"{b}/order-rules", json={"auto_accept": False})
    for who, kind, item, qty, name in ((BUYER, "takeaway", "ఇడ్లీ", 2, "Anil"), ("7000000005", "delivery", "మసాలా దోశ", 1, "పద్మ")):
        body = {"code": f"ASKODOX-ORDER:{biz}", "items": [{"product_id": items[item], "qty": qty}], "client_txn_id": _id(),
                "kind": kind, "name": name, "phone": who}
        if kind == "delivery":
            body["address"] = "House 4, Gandhi road, Vuyyuru"
        c("POST", "/api/pos/order-desk/orders", who, json=body)
    return {"biz": biz, "b": b, "items": items, "call": c}
