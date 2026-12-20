"""Demo test of the marketplace gaps through the real HTTP routes, both sides (owner 2026-12-11): two test shops, one
test buyer, one cart with one yes, then safe pay in the TEST sandbox. Test accounts only: no real money, no real people."""
import uuid

from fastapi.testclient import TestClient

from app.services.session_tokens import issue_token


def _auth(container, user):
    return {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}


def _phone():
    return "app-phone-91" + str(uuid.uuid4().int)[:10]


def _shop(client, headers, name, template):
    biz = client.post("/api/pos/businesses", headers=headers,
                      json={"name": name, "template": template, "state_code": "37"})
    assert biz.status_code == 200, biz.text
    return biz.json()["id"]


def _item(client, headers, biz, name, paise):
    out = client.post(f"/api/pos/businesses/{biz}/products", headers=headers,
                      json={"name": name, "unit": "pcs", "price_paise": paise})
    assert out.status_code == 200, out.text
    return out.json()["id"]


def test_two_sides_cart_and_safe_pay_sandbox(monkeypatch):
    from server import app, container
    from app.api.routes import command_center as cc, test_runs

    client = TestClient(app)
    owner_a, owner_b, buyer = _phone(), _phone(), _phone()
    ha, hb, hbuy = _auth(container, owner_a), _auth(container, owner_b), _auth(container, buyer)
    a = _shop(client, ha, "Demo Kirana", "kirana")
    b = _shop(client, hb, "Demo Bakery", "bakery")
    oil = _item(client, ha, a, "Demo Oil 1L", 15000)
    cake = _item(client, hb, b, "Demo Cake", 30000)

    # buyer side: one cart, two shops, one yes
    assert client.post("/api/me/cart/items", headers=hbuy, json={"business_id": a, "product_id": oil, "qty": 2}).status_code == 200
    cart = client.post("/api/me/cart/items", headers=hbuy, json={"business_id": b, "product_id": cake, "qty": 1}).json()
    assert len(cart["shops"]) == 2 and cart["total_paise"] == 60000
    pre = client.post("/api/me/cart/checkout/preview", headers=hbuy, json={"kind": "takeaway"}).json()
    assert pre["orders"] == 2 and pre["reply"].endswith("అవును / సరిచెయ్యి / కాదు")
    stale = client.post("/api/me/cart/checkout", headers=hbuy,
                        json={"kind": "takeaway", "client_txn_id": "demo-txn-0001", "totals_hash": "stale"})
    assert stale.status_code == 409 and stale.json()["detail"]["code"] == "changed"
    basket = client.post("/api/me/cart/checkout", headers=hbuy, json={
        "kind": "takeaway", "client_txn_id": "demo-txn-0001", "totals_hash": pre["totals_hash"]}).json()
    assert len(basket["orders"]) == 2 and basket["pay_way"] == "direct"

    # seller side: each shop sees only its own order
    seen_a = client.get(f"/api/pos/businesses/{a}/desk/orders", headers=ha).json()["orders"]
    seen_b = client.get(f"/api/pos/businesses/{b}/desk/orders?lane=all", headers=hb).json()["orders"]
    assert [i["name"] for o in seen_a for i in o["items"]] == ["Demo Oil 1L"]
    assert all(i["name"] != "Demo Oil 1L" for o in seen_b for i in o["items"])
    assert client.get(f"/api/pos/businesses/{a}/desk/orders", headers=hb).status_code in (403, 404)

    # safe pay is OFF by default: asking for it changes nothing
    client.post("/api/me/cart/items", headers=hbuy, json={"business_id": a, "product_id": oil, "qty": 1})
    off = client.post("/api/me/cart/checkout/preview", headers=hbuy, json={"kind": "takeaway", "pay_way": "escrow"}).json()
    assert off["escrow_paise"] == 0

    # tester + flag + sandbox -> TEST safe pay
    monkeypatch.setenv("ASKODOX_ESCROW_PROVIDER", "sandbox")
    monkeypatch.setattr(test_runs, "who_tests", lambda request, user: (None, True))
    flags = cc.command_center(container)
    flags.set_flag("payments.escrow", True, "test:demo")
    try:
        pre = client.post("/api/me/cart/checkout/preview", headers=hbuy,
                          json={"kind": "takeaway", "pay_way": "escrow"}).json()
        assert pre["escrow_paise"] == 15000
        out = client.post("/api/me/cart/checkout", headers=hbuy, json={
            "kind": "takeaway", "pay_way": "escrow", "client_txn_id": "demo-txn-0002",
            "totals_hash": pre["totals_hash"]}).json()
        assert out["escrow"]["test"] is True and out["escrow"]["reply"].startswith("TEST")
        before = len(client.get(f"/api/pos/businesses/{a}/desk/orders", headers=ha).json()["orders"])
        paid = client.post(f"/api/me/escrow/{out['id']}/pay", headers=hbuy, json={"answer": "yes"}).json()
        assert paid["status"] == "HELD"
        after = client.get(f"/api/pos/businesses/{a}/desk/orders", headers=ha).json()["orders"]
        assert len(after) == before + 1  # the shop sees it only after the money is held
        lines = client.get(f"/api/me/escrow-shop/{a}", headers=ha).json()["holds"]
        assert lines and lines[0]["text"].startswith("TEST")
        assert client.get(f"/api/me/escrow-shop/{a}", headers=hbuy).status_code in (403, 404)
    finally:
        flags.set_flag("payments.escrow", False, "test:demo")
