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


def test_sum_answers_and_saves_the_bill_only_after_yes():
    c, u = _calc(), _user()
    out = c.solve(u, "310, 410, 513 ఎంత?")
    assert "₹1,233" in out["reply"] and "సేవ్" in out["reply"]
    assert out["card"]["total_paise"] == 123300 and out["card"]["saved"] is False
    assert "ఓపెన్" not in out["reply"], "never asks to open a page"
    assert c.solve(u, "ఈ రోజు బిల్లులు")["card"]["bills"] == [], "nothing saved before the yes"
    done = c.solve(u, "సరే")
    assert done["card"]["saved"] is True and "WhatsApp" in done["reply"]
    assert c.solve(u, "ఈ రోజు బిల్లులు")["card"]["total_paise"] == 123300


def test_only_the_missing_rate_is_asked_then_the_bill_finishes():
    c, u = _calc(), _user()
    out = c.solve(u, "రాము కి: చికెన్ 2 కేజీ, మటన్ 1 కేజీ 800, గుడ్లు 12 కి 72")
    assert out["card"] is None and out["pending"] is True
    assert "చికెన్" in out["reply"] and "రేటు" in out["reply"]
    assert c.solve(u, "what is the weather today") is None, "other talk is answered normally"
    done = c.solve(u, "240")
    assert done["card"]["total_paise"] == 48000 + 80000 + 7200 and done["card"]["saved"] is False
    done = c.solve(u, "save")
    assert done["card"]["customer"] == "రాము"
    assert "రాము" in done["card"]["share_text"]


def test_the_persons_rate_is_remembered_and_said():
    c, u = _calc(), _user()
    c.solve(u, "bill rice 5 kg @ 60")
    c.solve(u, "yes")
    out = c.solve(u, "సోము కి: rice 2 kg")
    assert out["card"]["total_paise"] == 12000
    assert "₹60" in out["reply"], "says which remembered rate was used"
    other = _user()
    assert c.solve(other, "సోము కి: rice 2 kg")["pending"] is True, "one person's rates never reach another"


def test_history_only_when_asked():
    c, u = _calc(), _user()
    c.solve(u, "100 + 50")
    c.solve(u, "ok")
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


# ---------------------------------------------------------------- owner phone test 2026-12-03 21:57
POSTER = "Murali Manohar Mutton Chicken Shop కి ఈ రోజు ధరల పోస్టర్ తయారు చేయి: చికెన్ ₹220 kg, మటన్ ₹800 kg"


def test_fixture_cases_match_the_app_twin():
    import json
    from pathlib import Path

    from app.services.make_intent import asks_visual, wants_creation

    cases = json.loads((Path(__file__).resolve().parents[2] / "test/fixtures/make_intent_cases.json").read_text())["cases"]
    assert len(cases) >= 15
    for case in cases:
        assert asks_visual(case["text"]) is case["visual"], case["text"]
        assert wants_creation(case["text"]) is case["creation"], case["text"]


def test_1_poster_words_never_reach_the_bill(monkeypatch):
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "chat_calc", None, raising=False)
    client = TestClient(app)
    u = _user()
    h = {"Authorization": f"Bearer {issue_token(u, container.settings.session_token_secret)}"}
    for text in [POSTER, "make a poster: chicken Rs 220 kg, mutton Rs 800 kg", "చికెన్ 220 మటన్ 800 ఫోటో చేయి",
                 "चिकन ₹220 किलो, मटन ₹800 किलो का पोस्टर बनाओ", "design a banner: 2 for ₹99"]:
        assert client.post("/api/pos/calc-bill", json={"text": text}, headers=h).json() == {"card": None}, text
    # the same person's remembered rates (the cause of ₹6,88,400) do not turn the poster into a bill
    first = client.post("/api/pos/calc-bill", json={"text": "bill చికెన్ 2 kg @ 220"}, headers=h).json()
    client.post("/api/pos/calc-bill/confirm", json={"id": first["card"]["id"]}, headers=h)
    assert client.post("/api/pos/calc-bill", json={"text": POSTER}, headers=h).json() == {"card": None}
    assert client.post("/api/pos/calc-bill", json={"text": "బిల్లు తయారు చేయి: చికెన్ 2 కేజీ 440"},
                       headers=h).json()["card"]["total_paise"] == 44000, "a bill asked with తయారు is still a bill"


def test_2_rupee_with_a_unit_is_a_rate_never_a_weight():
    from app.services.chat_calc import _line

    for text, rate in [("చికెన్ ₹220 kg", 22000), ("మటన్ Rs 800/kg", 80000), ("chicken 220/kg", 22000),
                       ("చికెన్ 220 రూపాయలు కేజీ", 22000), ("mutton ₹800 per kg", 80000), ("चिकन ₹220 किलो", 22000)]:
        ln = _line(text)
        assert ln["rate_paise"] == rate and ln["qty"] is None and ln["amount_paise"] is None, (text, ln)
    assert _line("chicken 2 kg ₹220/kg")["amount_paise"] == 44000
    assert _line("chicken Rs 220 per kg 3 kg")["amount_paise"] == 66000
    assert _line("చికెన్ 2 కేజీ 440")["amount_paise"] == 44000, "a plain number after the weight is still the amount"
    # rates alone = a price list, never a bill
    assert parse_items("చికెన్ ₹220 kg, మటన్ ₹800 kg") is None
    assert parse_items("chicken 220/kg, mutton 800/kg") is None
    c, u = _calc(), _user()
    c.solve(u, "bill చికెన్ 2 kg @ 220")
    c.solve(u, "సరే")
    assert c.solve(u, "చికెన్ ₹220 kg, మటన్ ₹800 kg") is None, "remembered rates never make a price list a bill"
    # a bill line with only the rate asks HOW MANY, then finishes
    out = c.solve(u, "రాము కి: చికెన్ ₹220 kg, మటన్ 1 కేజీ 800")
    assert out["pending"] is True and out["card"] is None and "ఎన్ని" in out["reply"]
    done = c.solve(u, "2")
    assert done["card"]["total_paise"] == 44000 + 80000


def test_3_never_saved_without_yes():
    c, u = _calc(), _user()
    out = c.solve(u, "రాము కి: చికెన్ 2 కేజీ 440, మటన్ 1 కేజీ 800")
    assert out["card"]["saved"] is False and "సేవ్" in out["reply"]
    assert c.solve(u, "బిల్లులు")["card"]["bills"] == []
    no = c.solve(u, "వద్దు")
    assert no["card"] is None and "చేయలేదు" in no["reply"]
    assert c.solve(u, "బిల్లులు")["card"]["bills"] == []
    assert c.solve(u, "సరే") is None, "a yes with nothing waiting is ordinary talk"
    # a big weight is said back before saving
    big = c.solve(u, "bill chicken 220 kg 48400")
    assert "220" in big["reply"] and big["card"]["saved"] is False
    # the card's buttons
    bill_id = big["card"]["id"]
    assert c.confirm(u, "other", True) is None
    assert c.confirm(_user(), bill_id, True) is None, "another person cannot save it"
    saved = c.confirm(u, bill_id, True)
    assert saved["card"]["saved"] is True and saved["card"]["id"] == bill_id
    assert c.confirm(u, bill_id, True) is None, "saved once only"
    assert len(c.solve(u, "బిల్లులు")["card"]["bills"]) == 1
    # a remembered rate is NOT learned from an unsaved bill
    c2, u2 = _calc(), _user()
    c2.solve(u2, "bill rice 5 kg @ 60")
    c2.solve(u2, "వద్దు")
    assert c2.solve(u2, "సోము కి: rice 2 kg")["card"] is None


def test_3_confirm_route(monkeypatch):
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "chat_calc", None, raising=False)
    client = TestClient(app)
    h = {"Authorization": f"Bearer {issue_token(_user(), container.settings.session_token_secret)}"}
    out = client.post("/api/pos/calc-bill", json={"text": "10 + 20 ఎంత?"}, headers=h).json()
    assert out["card"]["saved"] is False
    assert client.post("/api/pos/calc-bill/confirm", json={"id": out["card"]["id"]}).status_code == 401
    saved = client.post("/api/pos/calc-bill/confirm", json={"id": out["card"]["id"], "save": True}, headers=h)
    assert saved.status_code == 200 and saved.json()["card"]["saved"] is True
    assert isinstance(saved.json()["card"].get("pay"), list)
    again = client.post("/api/pos/calc-bill/confirm", json={"id": out["card"]["id"], "save": True}, headers=h)
    assert again.status_code == 409


def test_a_reminder_with_a_clock_time_is_never_a_bill():
    for text in ("రేపు ఉదయం 7:30 కి కరెంట్ బిల్లు కట్టమని గుర్తు చెయ్యి", "remind me on 20 to pay bill 500 rs, 300 rs",
                 "kal subah 7 baje bijli bill 1200 rupaye yaad dilana", "रोज 2 गोली 8 बजे याद दिलाना",
                 "meeting 10:30 ki, bill 2 items"):
        assert parse_amounts(text) is None, text
        assert parse_items(text) is None, text


# ---------------------------------------------------------------- owner phone test 2026-12-29: a budget became a bill
def test_a_budget_or_a_wish_is_never_a_bill():
    c, u = _calc(), _user()
    for text in ["₹10,000 పైన", "₹10,000", "10,000 రూపాయలు", "₹1,50,000 లోపు", "₹5,000 నుంచి ₹8,000 వరకు", "5000, 10000 పైన", "under ₹10,000",
                 "budget Rs 5,000 - 10,000", "2 కెమెరాలు ₹10,000", "నాకు 2 కేజీ చికెన్ ₹480 కి కావాలి", "₹10,000 से कम", "₹500 పైన బిల్లులు చూపించు"]:
        assert c.solve(u, text) is None, text
    assert c.has_pending(u) is False
    # a pineapple is no "above", and a real sale stays one
    assert c.solve(u, "పైనాపిల్ 2 కేజీ 120")["card"]["total_paise"] == 12000
    assert c.solve(u, "bill మటన్ 800")["card"]["total_paise"] == 80000


def test_lakhs_are_one_number():
    assert parse_amounts("1,50,000 + 500") == [15000000, 50000]
    assert parse_items("bill gold 1,50,000")["lines"][0]["amount_paise"] == 15000000
    assert parse_amounts("310, 410, 513 ఎంత?") == [31000, 41000, 51300]


def test_the_chats_own_question_is_answered_never_billed():
    c, u = _calc(), _user()
    for text in ["2 కేజీ 480", "10000, 15000", "చికెన్ 2 కేజీ 480, మటన్ 1 కేజీ 800"]:
        assert c.solve(u, text, asked=True) is None, text
    assert c.solve(u, "310, 410 మొత్తం ఎంత?", asked=True)["card"]["total_paise"] == 72000
    # a bill left waiting is not saved by a "yes" to another question
    assert c.solve(u, "అవును", asked=True) is None
    assert c.solve(u, "ఈ రోజు బిల్లులు")["card"]["bills"] == []
