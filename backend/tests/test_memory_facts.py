"""About-you memory (owner 2026-12-01): facts the person told about themselves, always used, delete one / all,
blocked topics and long numbers never kept, per user, gone with "delete everything" and with the account."""
import json
import uuid

from fastapi.testclient import TestClient

from app.services import memory_facts as mf
from app.services import profile_memory as memory
from app.services.session_tokens import issue_token


def _user():
    return "app-phone-91" + str(uuid.uuid4().int)[:10]


def _model(facts):
    return lambda _prompt: json.dumps({"facts": facts})


def test_only_messages_about_the_person_are_read():
    for said in ("my budget is 15000 for a phone", "naa size L shirt", "నేను విజయవాడలో ఉంటాను", "मेरा बजट 500 है",
                 "I am vegetarian"):
        assert mf.about_me(said), said
    for said in ("ok", "find tiffin centre near bus stand", "price of iphone 17", "ధర ఎంత"):
        assert not mf.about_me(said), said


def test_parse_keeps_plain_facts_and_drops_blocked_topics_and_numbers():
    text = json.dumps({"facts": [
        {"kind": "budget", "label": "Phone budget", "value": "₹15,000"},
        {"kind": "size", "label": "Shirt size", "value": "L"},
        {"kind": "other", "label": "Health", "value": "has diabetes"},
        {"kind": "other", "label": "Caste", "value": "x"},
        {"kind": "other", "label": "Phone number", "value": "98765 43210"},
        {"kind": "made_up", "label": "X", "value": "y"},
        {"kind": "place", "label": "", "value": "Vuyyuru"},
    ]})
    got = mf.parse(text)
    assert [f["label"] for f in got] == ["Phone budget", "Shirt size"]
    assert mf.parse("not json") == [] and mf.parse('{"facts": "x"}') == []


def test_learn_upserts_by_label_newest_wins_and_is_per_user(tmp_path):
    db, a, b = str(tmp_path / "m.db"), _user(), _user()
    assert mf.learn(db, a, "my phone budget is 15000", _model([{"kind": "budget", "label": "Phone budget",
                                                               "value": "₹15,000"}])) == 1
    assert mf.learn(db, a, "my phone budget is now 20000", _model([{"kind": "budget", "label": "phone  Budget",
                                                                   "value": "₹20,000"}])) == 1
    rows = mf.facts(db, a)
    assert len(rows) == 1 and rows[0]["value"] == "₹20,000"
    assert mf.facts(db, b) == []
    assert mf.prompt_lines(db, a) == ["About this person (they said earlier) -- phone Budget: ₹20,000"]


def test_no_model_call_when_the_message_is_not_about_the_person(tmp_path):
    calls = []
    assert mf.learn(str(tmp_path / "m.db"), _user(), "price of rice today", lambda p: calls.append(p) or "{}") == 0
    assert calls == []


def test_a_broken_model_never_raises_and_saves_nothing(tmp_path):
    def boom(_prompt):
        raise RuntimeError("down")
    db, user = str(tmp_path / "m.db"), _user()
    assert mf.learn(db, user, "my town is Vuyyuru", boom) == 0
    assert mf.facts(db, user) == []


def test_at_most_max_facts_oldest_go(tmp_path):
    db, user = str(tmp_path / "m.db"), _user()
    for i in range(mf.MAX_FACTS + 5):
        mf.save(db, user, [{"kind": "likes", "label": f"Like {i}", "value": "x"}], now=1000.0 + i)
    rows = mf.facts(db, user)
    assert len(rows) == mf.MAX_FACTS and rows[0]["label"] == f"Like {mf.MAX_FACTS + 4}"


def test_daily_read_cap(tmp_path, monkeypatch):
    monkeypatch.setattr(mf, "MAX_READS_PER_DAY", 2)
    db, user = str(tmp_path / "m.db"), _user()
    calls = []
    model = lambda p: calls.append(p) or "{}"  # noqa: E731
    for _ in range(4):
        mf.learn(db, user, "my town is Vuyyuru", model)
    assert len(calls) == 2


def test_api_lists_facts_deletes_one_and_everything_and_the_account(tmp_path):
    from server import app, container  # the app production runs (a second create_app() would swap shared hooks)

    db = container.settings.database_path
    user = _user()
    headers = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}
    mf.save(db, user, [{"kind": "place", "label": "Town", "value": "Vuyyuru"},
                       {"kind": "size", "label": "Shoe size", "value": "8"}])
    client = TestClient(app)
    body = client.get("/api/me/memory", headers=headers).json()
    assert {f["label"] for f in body["facts"]} == {"Town", "Shoe size"}
    one = body["facts"][0]["id"]
    assert client.delete(f"/api/me/memory/facts/{one}", headers=headers).json() == {"deleted": 1}
    assert client.delete(f"/api/me/memory/facts/{one}", headers=headers).status_code == 404
    other = _user()
    other_headers = {"Authorization": f"Bearer {issue_token(other, container.settings.session_token_secret)}"}
    left = client.get("/api/me/memory", headers=headers).json()["facts"][0]["id"]
    assert client.delete(f"/api/me/memory/facts/{left}", headers=other_headers).status_code == 404
    memory.delete(db, user)
    assert mf.facts(db, user) == []
