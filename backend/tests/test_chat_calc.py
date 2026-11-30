"""Talk a sum, get a bill (owner 2026-11-30): answer + ready bill at once, only the missing thing asked."""

import os
import tempfile
import uuid

import pytest
from fastapi.testclient import TestClient

from app.services import rate_limit
from app.services.chat_calc import ChatCalc, parse_amounts, parse_items
from app.services.session_tokens import issue_token


def _user():
    return f"app-phone-97{uuid.uuid4().int % 10**8:08d}"


def _calc():
    return ChatCalc(os.path.join(tempfile.mkdtemp(), "calc.db"))


def test_plain_sum_in_any_writing():
    assert parse_amounts("310, 410, 513 ఎంత?") == [31000, 41000, 51300]
    assert parse_amounts("310+410+513") == [31000, 41000, 51300]
    assert parse_amounts("kitna hua 120, 80") == [12000, 8000]
    assert parse_amounts("1,216 + 34") == [121600, 3400]


def test_ordinary_talk_is_never_a_bill():
    for text in ["I have 2 kids, 3 dogs", "2 కేజీ చికెన్ ఎంత ఉంది?", "my bus is at 7, train at 9", "5"]:
        assert parse_amounts(text) is None, text
        assert parse_items(text) is None, text


def test_sum_answers_and_saves_the_bill():
    c, u = _calc(), _user()
    out = c.solve(u, "310, 410, 513 ఎంత?")
    assert "₹1,233" in out["reply"] and "WhatsApp" in out["reply"]
    assert out["card"]["total_paise"] == 123300
    assert "ఓపెన్" not in out["reply"], "never asks to open a page"


def test_only_the_missing_rate_is_asked_then_the_bill_finishes():
    c, u = _calc(), _user()
    out = c.solve(u, "రాము కి: చికెన్ 2 కేజీ, మటన్ 1 కేజీ 800, గుడ్లు 12 కి 72")
    assert out["card"] is None and out["pending"] is True
    assert "చికెన్" in out["reply"] and "రేటు" in out["reply"]
    assert c.solve(u, "what is the weather today") is None, "other talk is answered normally"
    done = c.solve(u, "240")
    assert done["card"]["total_paise"] == 48000 + 80000 + 7200
    assert done["card"]["customer"] == "రాము"
    assert "రాము" in done["card"]["share_text"]


def test_the_persons_rate_is_remembered_and_said():
    c, u = _calc(), _user()
    c.solve(u, "bill rice 5 kg @ 60")
    out = c.solve(u, "సోము కి: rice 2 kg")
    assert out["card"]["total_paise"] == 12000
    assert "₹60" in out["reply"], "says which remembered rate was used"
    other = _user()
    assert c.solve(other, "సోము కి: rice 2 kg")["pending"] is True, "one person's rates never reach another"


def test_history_only_when_asked():
    c, u = _calc(), _user()
    c.solve(u, "100 + 50")
    out = c.solve(u, "ఈ రోజు బిల్లులు")
    assert out["card"]["kind"] == "calc_history" and out["card"]["total_paise"] == 15000


def test_route_signed_in_only_and_card_null_for_talk(monkeypatch):
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "chat_calc", None, raising=False)
    client = TestClient(app)
    assert client.post("/api/pos/calc-bill", json={"text": "10 + 20"}).status_code == 401
    h = {"Authorization": f"Bearer {issue_token(_user(), container.settings.session_token_secret)}"}
    out = client.post("/api/pos/calc-bill", json={"text": "10 + 20 ఎంత?"}, headers=h).json()
    assert out["card"]["total_paise"] == 3000 and isinstance(out["card"].get("pay"), list)
    assert client.post("/api/pos/calc-bill", json={"text": "hello"}, headers=h).json() == {"card": None}
