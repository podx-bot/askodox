"""Sign-up interview: talk -> draft (Me + My Business) -> review -> one yes -> shops, facts, closing time, features."""
import json

import pytest

from app.services import memory_facts
from app.services.pos_closing_time import PosClosingTime
from app.services.pos_store import PosStore
from app.services.shop_follows import ShopFollows
from app.services.signup_interview import FEATURES, SignupInterview, features, merge, empty_draft

OWNER = "app-phone-9400000977"


def _model(replies):
    """A fake small model: returns the given JSON answers in order and records the prompts."""
    seen = []

    def write_text(prompt):
        seen.append(prompt)
        return json.dumps(replies[min(len(seen), len(replies)) - 1], ensure_ascii=False)

    return write_text, seen


TURN1 = {"understood": {"businesses": [
    {"name": "Lakshmi Chicken Centre", "subcategory": "chicken", "town": "Vuyyuru", "state_code": "37"},
    {"name": "Sai Mobile Recharge", "subcategory": "not_a_key", "words": "mobile recharge"}]},
    "reply": "రెండు వ్యాపారాలు రాసుకున్నాను. పనివాళ్ళు ఉన్నారా?", "chips": ["ఉన్నారు", "లేరు"], "done": False}
TURN2 = {"understood": {"businesses": [
    {"name": "Lakshmi Chicken Centre", "staff": 2, "delivery": True, "dues": True, "pay": "both", "close": "21:00"}],
    "routine": {"wake": "05:00", "open": "06:00", "close": "21:00"},
    "facts": [{"kind": "other", "label": "Vehicle", "value": "బైక్"},
              {"kind": "family", "label": "Family", "value": "భార్య, ఇద్దరు పిల్లలు"},
              {"kind": "other", "label": "Health", "value": "sugar patient"}],
    "vehicle": True, "family": True}, "reply": "ధన్యవాదాలు", "done": True}


def test_start_greets_by_name_with_no_model_call(tmp_path):
    write_text, seen = _model([TURN1])
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=write_text)
    out = svc.start(OWNER, name="మనోహర్", language="te")
    assert out["status"] == "open" and "మనోహర్" in out["turns"][0]["text"]
    assert out["turns"][1]["chips"], "the first question has tap answers"
    assert seen == []


def test_talk_fills_both_sides_and_a_bad_kit_key_is_guessed(tmp_path):
    write_text, seen = _model([TURN1, TURN2])
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=write_text)
    svc.start(OWNER, name="Ravi", language="te")
    one = svc.answer(OWNER, "నాకు చికెన్ షాప్ ఉంది, పక్కన మొబైల్ రీఛార్జ్ షాప్")
    assert one["status"] == "open" and one["turns"][-1]["chips"] == ["ఉన్నారు", "లేరు"]
    keys = [b["subcategory"] for b in one["draft"]["businesses"]]
    assert keys[0] == "chicken" and keys[1] and keys[1] != "not_a_key", "unknown keys are guessed from the words"
    assert "Lakshmi Chicken Centre · Vuyyuru" in one["filled"]["business"]
    two = svc.answer(OWNER, "ఇద్దరు పనివాళ్ళు, డెలివరీ ఉంది, 5 కి లేస్తా, రాత్రి 9 కి మూసేస్తా, బైక్ ఉంది")
    assert two["status"] == "review" and two["preview"]
    chicken = two["draft"]["businesses"][0]
    assert chicken["staff"] == 2 and chicken["delivery"] is True and chicken["close"] == "21:00"
    labels = [f["label"] for f in two["draft"]["facts"]]
    assert "Vehicle" in labels and "Health" not in labels, "health is never kept"
    assert "Kit" not in seen[0][:0] and "chicken:" in seen[0], "the model sees the real kit keys"
    shops = two["preview"]["shops"]
    assert shops[0]["missing"] == [] and any("21:00" in p for p in shops[0]["pages"])
    assert shops[1]["missing"] == ["state"], "a shop without its State is flagged, never guessed"


def test_no_model_still_asks_plain_questions_and_guesses_the_shop(tmp_path):
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=None)
    svc.start(OWNER, language="en")
    out = svc.answer(OWNER, "I run a tiffin hotel")
    assert out["draft"]["businesses"][0]["subcategory"] == "tiffin"
    assert out["turns"][-1]["text"], "the next plain question comes"
    for _ in range(6):
        if out["status"] == "review":
            break
        out = svc.answer(OWNER, "skip")
    assert out["status"] == "review"


def test_remove_and_change_before_the_yes(tmp_path):
    write_text, _ = _model([TURN1, TURN2, TURN2])
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=write_text)
    svc.start(OWNER, language="te")
    svc.answer(OWNER, "two shops")
    svc.answer(OWNER, "details")
    after = svc.remove(OWNER, "biz:b2")
    assert [b["ref"] for b in after["draft"]["businesses"]] == ["b1"]
    after = svc.remove(OWNER, "fact:Vehicle")
    assert "Vehicle" not in [f["label"] for f in after["draft"]["facts"]]
    fixed = svc.set_state(OWNER, "biz:b1", "36")
    assert fixed["draft"]["businesses"][0]["state_code"] == "36"
    with pytest.raises(Exception):
        svc.set_state(OWNER, "biz:b1", "99")
    back = svc.back_to_talk(OWNER)
    assert back["status"] == "open"


def test_one_yes_makes_shops_closing_time_and_facts_and_never_twice(tmp_path):
    db = str(tmp_path / "a.db")
    store = PosStore(db)
    write_text, _ = _model([TURN1, TURN2])
    svc = SignupInterview(db, write_text=write_text)
    svc.start(OWNER, language="te")
    svc.answer(OWNER, "two shops")
    svc.answer(OWNER, "details")
    done = svc.confirm(OWNER, store, ShopFollows(db), PosClosingTime(store))
    result = done["result"]
    assert done["status"] == "done"
    assert [s["name"] for s in result["shops"]] == ["Lakshmi Chicken Centre"]
    assert result["skipped"][0]["reason"] == "state", "the shop with no State waits, nothing is invented"
    shop_id = result["shops"][0]["id"]
    assert store.business(shop_id, OWNER)["template"] == "meat_fish"
    assert PosClosingTime(store).get(shop_id, OWNER)["closing_time"] == "21:00"
    saved = {f["label"] for f in memory_facts.facts(db, OWNER)}
    assert {"Vehicle", "Family", "Wakes up"} <= saved and "Health" not in saved
    ids = [f["id"] for f in result["features"]]
    assert {"payment_voice", "shop_cameras", "dues", "deliveries", "staff_today", "yield", "vault", "family_list"} <= set(ids)
    assert all(shop_id in f["route"] for f in result["features"] if f["id"] == "shop_cameras")
    # A second interview that names the same shop does not make it again.
    svc2 = SignupInterview(db, write_text=_model([TURN1, TURN2])[0])
    svc2.start(OWNER, language="te", restart=True)
    svc2.answer(OWNER, "two shops")
    svc2.answer(OWNER, "details")
    again = svc2.confirm(OWNER, store, ShopFollows(db), PosClosingTime(store))
    assert again["result"]["shops"][0]["existing"] is True
    assert len(store.my_businesses(OWNER)) == 1


def test_features_are_data_with_real_when_keys():
    whens = {"always", "shop", "staff", "delivery", "dues", "upi", "cash", "food", "meat", "vehicle", "family", "kids"}
    assert all(row["when"] in whens for row in FEATURES)
    assert len({row["id"] for row in FEATURES}) == len(FEATURES)
    plain = features(empty_draft(), "te", need_route=False)
    assert [f["id"] for f in plain] == ["rights"], "a person who said nothing only gets the always-on one"
    draft = merge(empty_draft(), {"businesses": [{"name": "X Tiffins", "subcategory": "tiffin", "state_code": "36"}]})
    preview_ids = [f["id"] for f in features(draft, "en", need_route=False)]
    assert "desk_phone" in preview_ids and all(f["route"] == "" for f in features(draft, "en", need_route=False)
                                                 if f["id"] == "desk_phone")


def test_http_flow(monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "signup_interview", None, raising=False)
    monkeypatch.setattr(container, "pos_store", None, raising=False)
    write_text, _ = _model([TURN1, TURN2])
    monkeypatch.setattr(container, "signup_interview",
                        SignupInterview(container.settings.database_path, write_text=write_text), raising=False)
    head = {"Authorization": f"Bearer {issue_token('app-phone-9400000978', container.settings.session_token_secret)}"}
    client = TestClient(app)
    assert client.get("/api/me/interview").status_code == 401
    assert client.post("/api/me/interview/start", headers=head,
                       json={"name": "Ravi", "language": "te", "restart": True}).json()["status"] == "open"
    client.post("/api/me/interview/answer", headers=head, json={"text": "two shops"})
    got = client.post("/api/me/interview/answer", headers=head, json={"text": "details"}).json()
    assert got["status"] == "review"
    done = client.post("/api/me/interview/confirm", headers=head)
    assert done.status_code == 200, done.text
    assert done.json()["result"]["shops"][0]["name"] == "Lakshmi Chicken Centre"
    assert client.delete("/api/me/interview", headers=head).json()["deleted"] == 1
