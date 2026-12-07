"""ASKODOX Mentor: real facts first, one short answer, ONE ready setup from the topic's own list, yes / no / stop kept,
a week-later follow-up, weekly push once a week, and the HTTP routes the app uses."""
import json
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.services import rate_limit
from app.services.mentor import TOPICS, Mentor, MentorError, guess_topic, setups_for, topic
from app.services.session_tokens import issue_token

USER = "app-phone-9400000123"


def _model(reply):
    seen = []

    def write_text(prompt):
        seen.append(prompt)
        return reply if isinstance(reply, str) else json.dumps(reply, ensure_ascii=False)

    return write_text, seen


def test_topics_are_data_with_safe_setups():
    ids = [t["id"] for t in TOPICS]
    assert len(ids) == len(set(ids))
    for t in TOPICS:
        assert t["side"] in ("start", "business", "job", "me")
        assert t["te"] and t["en"] and t["q_te"] and t["q_en"] and t["lines_te"] and t["lines_en"]
        assert t["setups"], t["id"]
        for s in t["setups"]:
            assert ("route" in s) != ("ask" in s) or "route" in s, t["id"]
            assert s.get("route", "/").startswith("/")
            if t["side"] == "business":
                assert "{id}" in s.get("route", "{id}"), "business setups belong to the chosen shop"


def test_answer_uses_facts_and_picks_only_an_offered_setup(tmp_path):
    write_text, seen = _model({"lines": ["ఈ వారం ₹12,000 అమ్మకాలు, గత వారం కంటే తక్కువ.", "బాకీ గుర్తులు పంపండి."],
                               "steps": ["5 మందికి గుర్తు పంపు"], "setup": "weekly_review.0", "ask_back": ""})
    m = Mentor(str(tmp_path / "a.db"), write_text=write_text)
    facts = m.facts_lines(shop={"name": "Lakshmi Chicken", "kit": {"subs": ["chicken"]}},
                          week={"this_paise": 1200000, "this_bills": 40, "last_paise": 1500000, "last_bills": 52})
    out = m.ask(USER, topic_id="weekly_review", shop="biz1", language="te", page="/pos/biz1/dues", facts=facts)
    assert out["source"] == "model" and len(out["lines"]) == 2
    assert out["setup"]["route"] == "/pos/biz1/dues" and out["setup"]["id"] == "weekly_review.0"
    assert all(o["id"] != out["setup"]["id"] for o in out["others"])
    assert "₹12,000 in 40 bills" in seen[0] and "/pos/biz1/dues" in seen[0], "the model sees the real numbers + page"
    assert "never name or count other shops" in seen[0].lower()


def test_invented_setup_falls_back_and_links_phones_are_removed(tmp_path):
    write_text, _ = _model({"lines": ["call 9876543210 now https://x.example", "ok"], "setup": "/admin/delete"})
    m = Mentor(str(tmp_path / "a.db"), write_text=write_text)
    out = m.ask(USER, topic_id="dues", shop="b2", language="en")
    assert out["setup"]["route"] == "/pos/b2/dues", "a route the model made up is never used"
    assert "9876543210" not in out["lines"][0] and "http" not in out["lines"][0]


def test_no_model_gives_the_topics_fixed_lines(tmp_path):
    m = Mentor(str(tmp_path / "a.db"), write_text=lambda p: "")
    out = m.ask(USER, topic_id="resume", language="te")
    assert out["source"] == "fixed" and out["lines"] == topic("resume")["lines_te"][:4]
    assert out["setup"]["ask"], "the resume setup hands words to the chat"


def test_business_topic_needs_a_shop_and_shop_pages_hide_without_one(tmp_path):
    m = Mentor(str(tmp_path / "a.db"), write_text=None)
    with pytest.raises(MentorError):
        m.ask(USER, topic_id="pricing")
    routes = [s.get("route") for s in setups_for(topic("first_customers"), "")]
    assert routes == ["/me/auto-setup"], "pages of a shop are offered only with a shop"


def test_words_find_a_topic():
    assert guess_topic("బాకీలు ఎలా వసూలు చేయాలి", "b1") == "dues"
    assert guess_topic("need a job", "") == "job_find"
    assert guess_topic("ధర పెంచాలా", "") != "pricing", "a shop topic is not chosen without a shop"
    assert guess_topic("hello", "b1") == "weekly_review"


def test_choices_are_kept_and_follow_up_comes_a_week_later(tmp_path):
    now = [datetime(2026, 12, 7, 10, 0, tzinfo=timezone.utc)]
    m = Mentor(str(tmp_path / "a.db"), write_text=None, clock=lambda: now[0])
    out = m.ask(USER, topic_id="more_sales", shop="b9", language="te")
    no = m.choose(USER, out["id"], "no")
    assert no["others"] and all(o["id"] != out["setup"]["id"] for o in no["others"])
    yes = m.choose(USER, out["id"], "yes")
    assert yes["setup"]["route"].startswith("/")
    assert m.follow_up(USER) is None, "not before a week"
    now[0] += timedelta(days=8)
    follow = m.follow_up(USER)
    assert follow and follow["id"] == out["id"] and follow["q_te"]
    assert m.followed(USER, out["id"]) and m.follow_up(USER) is None, "asked once"
    with pytest.raises(MentorError):
        m.choose(USER, out["id"], "maybe")
    with pytest.raises(MentorError):
        m.choose("someone-else", out["id"], "yes")
    assert m.history(USER)[0]["choice"] == "yes"
    assert m.forget(USER) == 1 and m.history(USER) == []


def test_overview_hides_business_side_without_a_shop(tmp_path):
    m = Mentor(str(tmp_path / "a.db"))
    plain = m.overview(USER, [])
    assert "business" not in plain["sides"] and all(t["side"] != "business" for t in plain["topics"])
    owner = m.overview(USER, [{"id": "b1", "name": "Shop"}])
    assert "business" in owner["sides"] and owner["shops"] == [{"id": "b1", "name": "Shop"}]


# --------------------------------------------------------------------------------------------------- HTTP --
@pytest.fixture()
def api(monkeypatch):
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "pos_store", None, raising=False)
    monkeypatch.setattr(container, "mentor", None, raising=False)
    secret = container.settings.session_token_secret
    return TestClient(app), container, lambda u: {"Authorization": f"Bearer {issue_token(u, secret)}"}


def test_routes_shop_week_facts_choice_and_strangers(api, monkeypatch):
    c, container, auth = api
    owner = f"app-phone-95{uuid.uuid4().int % 10**8:08d}"
    h = auth(owner)
    biz = c.post("/api/pos/businesses", headers=h, json={"name": "Mentor Kirana", "state_code": "36"}).json()["id"]
    base = f"/api/pos/businesses/{biz}"
    item = c.post(f"{base}/products", headers=h, json={"name": "Rice", "unit": "kg", "price_paise": 5000}).json()
    bill = c.post(f"{base}/invoices", headers=h, json={"client_txn_id": uuid.uuid4().hex[:16],
                  "lines": [{"product_id": item["id"], "qty_milli": 2000}],
                  "payments": [{"method": "cash", "amount_paise": 10000}]})
    assert bill.status_code == 200, bill.text

    write_text, seen = _model({"lines": ["అమ్మకాలు బాగున్నాయి."], "steps": [], "setup": "more_sales.1", "ask_back": ""})
    from app.api.routes.mentor import mentor

    mentor(container).write_text = write_text
    first = c.get("/api/me/mentor", headers=h)
    assert first.status_code == 200 and "business" in first.json()["sides"]
    assert any(s["id"] == biz for s in first.json()["shops"])

    asked = c.post("/api/me/mentor/ask", headers=h, json={"topic": "more_sales", "shop": biz, "language": "te"})
    assert asked.status_code == 200, asked.text
    body = asked.json()
    assert body["setup"]["route"] == f"/pos/{biz}/link"
    assert "₹100 in 1 bills" in seen[-1], "the shop's own week reached the mentor"

    chose = c.post(f"/api/me/mentor/{body['id']}/choice", headers=h, json={"choice": "yes"})
    assert chose.status_code == 200 and chose.json()["setup"]["route"] == f"/pos/{biz}/link"

    stranger = auth(f"app-phone-94{uuid.uuid4().int % 10**8:08d}")
    other = c.post("/api/me/mentor/ask", headers=stranger, json={"topic": "more_sales", "shop": biz})
    assert other.status_code == 404, "another person's shop facts are never read"
    assert c.post(f"/api/me/mentor/{body['id']}/choice", headers=stranger, json={"choice": "yes"}).status_code == 404

    me = c.post("/api/me/mentor/ask", headers=stranger, json={"text": "నాకు ఉద్యోగం కావాలి", "language": "te"})
    assert me.status_code == 200 and me.json()["topic"] == "job_find"
    assert c.get("/api/me/mentor").status_code == 401
    assert c.delete("/api/me/mentor", headers=h).json()["removed"] >= 1


def test_weekly_push_once_a_week_for_active_owners(tmp_path):
    from app.services.mentor import weekly_text
    from app.services.pos_store import PosStore

    store = PosStore(str(tmp_path / "a.db"))
    owner = "app-phone-9400000777"
    biz = store.create_business(owner, {"name": "Week Shop", "state_code": "37"})["id"]
    monday = datetime(2026, 12, 7, 5, 0, tzinfo=timezone.utc)  # 10:30 IST, Monday
    with store._connect() as conn:
        conn.execute(
            "INSERT INTO pos_invoices (id, business_id, doc_kind, document_type, number, series, fy, issued_at,"
            " local_date, customer_snapshot, business_snapshot, place_of_supply, mode, totals, rate_summary,"
            " rules_version, status, client_txn_id, payload_digest, created_by, synced_at) VALUES"
            " ('i1', ?, 'invoice', 'bill', '1', 'A', '2026', ?, '2026-12-05', '{}', '{}', '37', 'b2c',"
            " '{\"grand_total_paise\": 5000}', '{}', 'v', 'issued', 't1', 'd', ?, ?)",
            (biz, monday.isoformat(), owner, monday.isoformat()))
    m = Mentor(str(tmp_path / "a.db"))
    assert m.weekly_due(store, monday - timedelta(days=1)) == [], "only on Monday"
    due = m.weekly_due(store, monday)
    assert [d["business_id"] for d in due] == [biz]
    assert m.weekly_due(store, monday + timedelta(hours=3)) == [], "once a week"
    text = weekly_text(due[0])
    assert text["route"] == f"/pos/{biz}/mentor?topic=weekly_review" and owner in text["key"]
