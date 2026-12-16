"""One-word cash bill (owner 2026-12-16): the server works out "fully paid in cash"; a re-send never makes a second bill."""
import uuid

import pytest
from fastapi.testclient import TestClient

from app.services import rate_limit
from app.services.session_tokens import issue_token


@pytest.fixture()
def api(monkeypatch):
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "pos_store", None, raising=False)
    secret = container.settings.session_token_secret
    return TestClient(app), lambda u: {"Authorization": f"Bearer {issue_token(u, secret)}"}


def _shop(c, h):
    biz = c.post("/api/pos/businesses", headers=h, json={"name": "Demo Tea", "state_code": "37", "template": "general"})
    assert biz.status_code == 200, biz.text
    base = f"/api/pos/businesses/{biz.json()['id']}"
    tea = c.post(f"{base}/products", headers=h, json={"name": "Tea", "unit": "pcs", "price_paise": 1000}).json()["id"]
    return base, tea


def test_full_cash_bill_replays_and_offline_resend(api):
    c, auth = api
    h = auth(f"app-phone-96{uuid.uuid4().int % 10**8:08d}")
    base, tea = _shop(c, h)
    txn = uuid.uuid4().hex
    body = {"client_txn_id": txn, "lines": [{"product_id": tea, "qty_milli": 2000}], "pay_full_method": "cash"}
    first = c.post(f"{base}/invoices", headers=h, json=body)
    assert first.status_code == 200, first.text
    assert first.json()["totals"]["grand_total_paise"] == 2000 and first.json()["balance_paise"] == 0
    again = c.post(f"{base}/invoices", headers=h, json=body).json()
    assert again["id"] == first.json()["id"] and again["replayed"] is True

    # The answer was lost on the way: the phone kept the sale with its own offline number and sends it later.
    series = c.post(f"{base}/device-series", headers=h, json={"device_id": "dev-demo-1234"}).json()
    number = f"{series['prefix']}/{series['fy']}/{series['next_number']:06d}"
    late = c.post(f"{base}/invoices", headers=h, json={**body, "offline": True, "issued_at": first.json()["issued_at"],
                                                       "device_id": "dev-demo-1234", "invoice_number": number})
    assert late.status_code == 200, late.text
    assert late.json()["id"] == first.json()["id"]
    assert len(c.get(f"{base}/invoices", headers=h).json()["invoices"]) == 1

    other = c.post(f"{base}/invoices", headers=h, json={**body, "lines": [{"product_id": tea, "qty_milli": 3000}]})
    assert other.status_code == 409, "the same id for another sale is refused"
    assert c.post(f"{base}/invoices", headers=h, json={**body, "pay_full_method": "free"}).status_code == 422


def test_offline_first_then_full_cash(api):
    c, auth = api
    h = auth(f"app-phone-95{uuid.uuid4().int % 10**8:08d}")
    base, tea = _shop(c, h)
    from datetime import datetime, timezone

    series = c.post(f"{base}/device-series", headers=h, json={"device_id": "dev-demo-9999"}).json()
    number = f"{series['prefix']}/{series['fy']}/{series['next_number']:06d}"
    out = c.post(f"{base}/invoices", headers=h, json={
        "client_txn_id": uuid.uuid4().hex, "lines": [{"product_id": tea, "qty_milli": 1000}], "pay_full_method": "cash",
        "offline": True, "issued_at": datetime.now(timezone.utc).isoformat(), "device_id": "dev-demo-9999", "invoice_number": number})
    assert out.status_code == 200, out.text
    assert out.json()["number"] == number and out.json()["balance_paise"] == 0
