"""Share a learned bank-SMS wording with every phone (owner 2026-12-14): shapes only, agreed, staff can stop."""
from __future__ import annotations

import dataclasses
import re
import uuid
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.services import payment_shapes as ps
from app.services import rate_limit
from app.services.session_tokens import issue_token

ROOT = Path(__file__).resolve().parents[2]
SHAPE = "your a/c is credited ₹# by from"
KEY = "shape-key-" + uuid.uuid4().hex[:8]


def test_words_match_the_phone_parser():
    src = (ROOT / "android/app/src/main/kotlin/com/askodox/askodox/PaymentAlertParser.kt").read_text(encoding="utf-8")
    block = src[src.index("SKELETON_WORDS = setOf("):]
    block = block[:block.index(")")]
    assert set(re.findall(r'"([^"]+)"', block)) == set(ps.SHAPE_WORDS)


def test_only_fixed_words_can_be_shared():
    assert ps.shareable(SHAPE)
    assert not ps.shareable("received from ramesh ₹#")
    assert not ps.shareable("credited ₹# 1234")
    assert not ps.shareable("credited to")


def test_two_people_must_agree_and_own_answers_change(tmp_path):
    s = ps.PaymentShapes(str(tmp_path / "s.db"), salt="t")
    s.take("u1", [{"s": "HDFCBK", "k": SHAPE, "c": "in"}])
    assert s.published() == []  # one person is not enough
    s.take("u1", [{"s": "HDFCBK", "k": SHAPE, "c": "in"}])  # the same person twice still counts once
    assert s.published() == []
    s.take("u2", [{"s": "hdfcbk", "k": SHAPE, "c": "in"}])
    assert s.published() == [{"s": "HDFCBK", "k": SHAPE, "c": "in"}]
    s.take("u3", [{"s": "HDFCBK", "k": SHAPE, "c": "out"}])  # 2 of 3 agree: below 80 %, not sent
    assert s.published() == []


def test_refuses_names_numbers_and_bad_senders(tmp_path):
    s = ps.PaymentShapes(str(tmp_path / "s.db"), salt="t")
    out = s.take("u1", [{"s": "HDFCBK", "k": "received from ramesh ₹#", "c": "in"},
                        {"s": "AD-HDFCBK-S", "k": SHAPE, "c": "in"},
                        {"s": "HDFCBK", "k": SHAPE, "c": "maybe"},
                        {"s": "HDFCBK", "k": SHAPE, "c": "in"}])
    assert out == {"taken": [f"HDFCBK|{SHAPE}"], "refused": 3}


def test_staff_approve_block_and_account_deletion(tmp_path):
    s = ps.PaymentShapes(str(tmp_path / "s.db"), salt=None)
    s.take("u1", [{"s": "SBIINB", "k": SHAPE, "c": "out"}])
    s.decide("SBIINB", SHAPE, "approve", "out", by="staff1")
    assert s.published() == [{"s": "SBIINB", "k": SHAPE, "c": "out"}]
    s.decide("SBIINB", SHAPE, "block")
    assert s.published() == []
    s.decide("SBIINB", SHAPE, "clear")
    assert s.forget_person("u1") == 1
    assert s.review() == []


def test_a_balance_sms_is_never_asked_about_on_older_apps(tmp_path):
    """Owner 2026-12-17: "Balance in your Axis Bank A/c ... is Rs 19706.00" got "did it come or go?"."""
    s = ps.PaymentShapes(str(tmp_path / "s.db"), salt="t")
    axis = {"s": "AXISBK", "k": "balance in your axis bank a/c on is ₹#", "c": "none"}
    assert axis in s.for_phones()
    for b in ps.BALANCE_SHAPES:
        assert ps.shareable(b["k"]) and b["c"] == "none"
        assert "credited" not in b["k"] and "debited" not in b["k"]
    s.decide(axis["s"], axis["k"], "block")
    assert axis not in s.for_phones()


@pytest.fixture()
def api(monkeypatch, tmp_path):
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "payment_shapes", ps.PaymentShapes(str(tmp_path / "h.db"), salt="t"), raising=False)
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=KEY))
    secret = container.settings.session_token_secret
    return TestClient(app), lambda u: {"Authorization": f"Bearer {issue_token(u, secret)}"}


def test_http_routes(api):
    client, auth = api
    assert client.post("/api/me/payment-shapes", json={"shapes": []}).status_code == 401
    for user in ("app-phone-9000000001", "app-phone-9000000002"):
        out = client.post("/api/me/payment-shapes", headers=auth(user),
                          json={"shapes": [{"s": "ICICIB", "k": SHAPE, "c": "in"}]}).json()
        assert out["taken"] == [f"ICICIB|{SHAPE}"]
    got = client.get("/api/me/payment-shapes", headers=auth("app-phone-9000000003")).json()
    assert got["shapes"][0] == {"s": "ICICIB", "k": SHAPE, "c": "in"}
    assert got["shapes"][1:] == [dict(b) for b in ps.BALANCE_SHAPES]
    assert client.get("/admin/cc/payment-shapes").status_code in (401, 403)
    owner = {"X-ASKODOX-Admin-Key": KEY}
    rows = client.get("/admin/cc/payment-shapes", headers=owner).json()["shapes"]
    assert rows[0]["people"] == 2 and rows[0]["shared"] is True
    assert client.post("/admin/cc/payment-shapes", headers=owner,
                       json={"s": "ICICIB", "k": SHAPE, "state": "block"}).json() == {"ok": True}
    assert client.get("/api/me/payment-shapes", headers=auth("app-phone-9000000003")).json()["shapes"] == [
        dict(b) for b in ps.BALANCE_SHAPES]  # the blocked one is gone; only the known balance messages stay
