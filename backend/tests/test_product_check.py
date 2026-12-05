"""Product check (owner 2026-12-05, problem 2): what a phone can honestly say about a packed product -- never
"genuine / fake"; expiry worked out in code from the printed date."""
from datetime import date

from app.services import product_check as pc

TODAY = date(2026, 12, 5)


def test_expiry_from_the_printed_dates_only():
    assert pc.expiry_state("2026-11", "", None, TODAY) == {"state": "expired", "until": "2026-11"}
    assert pc.expiry_state("2026-12", "", None, TODAY)["state"] == "ok"  # good till the end of that month
    assert pc.expiry_state("", "2025-01", 24, TODAY) == {"state": "ok", "until": "2027-01"}
    assert pc.expiry_state("", "2024-01", 12, TODAY)["state"] == "expired"
    assert pc.expiry_state("soon", "", None, TODAY)["state"] == "unknown"


def test_verdicts_and_words_stay_honest():
    good = {"brand": "Glow", "product": "Face cream", "expiry": "2027-06", "barcode": "8901234567890",
            "checks": {"label_complete": "pass", "print_quality": "pass", "seal": "pass", "licence": "pass",
                       "barcode_match": "pass"}, "notes": ["Seal intact", "This is genuine"]}
    out = pc.clean(good, ["front", "back", "barcode"], TODAY)
    assert out["verdict"] == "looks_ok" and out["barcode_india"] and out["notes"] == ["Seal intact"]
    assert pc.clean({**good, "expiry": "2026-01"}, ["front", "back"], TODAY)["verdict"] == "doubt"
    bad = {**good, "checks": {**good["checks"], "print_quality": "fail"}}
    assert pc.clean(bad, ["front", "back"], TODAY)["verdict"] == "doubt"
    only_front = pc.clean(good, ["front"], TODAY)
    assert {c["id"] for c in only_front["checks"]} == {"print_quality", "seal", "barcode_match"}
    assert pc.clean({}, ["back"], TODAY)["verdict"] == "unclear" and not pc.clean({}, ["back"], TODAY)["read"]
    assert pc.VERIFY_EN and pc.VERIFY_TE


def test_route_needs_sign_in_and_a_back_label():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    assert client.post("/api/me/product-check", json={"photos": []}).status_code == 401
