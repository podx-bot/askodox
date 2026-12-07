"""Money study library: every topic readable in te + en, pictures worked out in code, loan compare, the chat gets
facts WITHOUT a lock (owner 2026-12-07: "don't lock the chat to fixed questions")."""
from fastapi.testclient import TestClient

from app.services import money_library as ml
from app.services.money_library_data import GROUPS, SECTION_TITLES, TOPICS


def test_every_topic_has_both_languages_and_known_sections():
    ids = [t["id"] for t in TOPICS]
    assert len(ids) == len(set(ids))
    groups = {g["id"] for g in GROUPS}
    for t in TOPICS:
        assert t["te"] and t["en"] and t["words"] and t["group"] in groups, t["id"]
        assert t["sections"], t["id"]
        for sid, points in t["sections"].items():
            assert sid in SECTION_TITLES, (t["id"], sid)
            for p in points:
                assert p["te"].strip() and p["en"].strip(), (t["id"], sid)
        for r in t.get("related", []):
            assert r in ids, (t["id"], r)
    # Agents side (owner: real estate / policy / loan agents) and the customer side both exist.
    agent = {t["id"] for t in TOPICS if t.get("side") == "agent"}
    assert {"agent_insurance", "agent_loan", "agent_real_estate"} <= agent
    assert {"term_insurance", "health_insurance", "personal_loan", "home_loan", "gold_loan", "card_use",
            "credit_score", "money_frauds"} <= set(ids)


def test_no_company_is_named_best_or_worst():
    import re

    text = " ".join(p["en"].lower() for t in TOPICS for pts in t["sections"].values() for p in pts)
    for name in ("lic", "hdfc", "icici", "sbi", "axis", "bajaj", "tata aia", "star health", "niva"):
        assert not re.search(rf"\b{name}\b", text), name


def test_words_pick_the_topic_any_script():
    assert ml.match("what is claim settlement ratio") == "ins_company_check"
    assert ml.match("హెల్త్ ఇన్సూరెన్స్ లో waiting period ఎంత") == "health_insurance"
    assert ml.match("credit card minimum due kadithe enti") == "card_use"
    assert ml.match("గోల్డ్ లోన్ ఎంత వస్తుంది") == "gold_loan"
    assert ml.match("loan processing steps for a dsa") == "agent_loan"
    assert ml.match("రియల్ ఎస్టేట్ ఏజెంట్ కి ఏ documents కావాలి") == "agent_real_estate"
    assert ml.match("tell me a joke") is None


def test_pictures_are_worked_out():
    emi = ml.emi(100000, 12, 12)
    assert 8884 < emi < 8886
    flat = ml.picture({"kind": "flat", "amount": 100000, "months": 12, "rate": 12, "en": "x"})
    assert flat["emi"] == 9333 and 20 < flat["real_rate"] < 23
    ratio = ml.picture({"kind": "ratio", "num": 99, "den": 100, "en": "x"})
    assert ratio["pct"] == 99.0
    gold = ml.picture({"kind": "ltv", "value": 100000, "pct": 85, "en": "x"})
    assert gold["part"] == 85000
    trap = ml.picture({"kind": "min_due", "balance": 50000, "monthly_rate": 3.5, "min_pct": 5, "min_floor": 200,
                       "en": "x"})
    assert trap["months"] > 60 and trap["interest"] > 20000
    for t in TOPICS:
        for spec in t.get("pictures", []):
            pic = ml.picture(spec, "te")
            assert pic["caption"], t["id"]


def test_compare_loans_marks_cheapest_and_skips_bad_rows():
    out = ml.compare_loans([
        {"label": "A", "amount": 200000, "rate": 11, "months": 36, "fee": 2000},
        {"label": "B", "amount": 200000, "rate": 10, "months": 36, "fee": 8000, "rate_type": "flat"},
        {"label": "bad", "amount": -5, "rate": 11, "months": 36},
    ], "en")
    labels = [r["label"] for r in out["rows"]]
    assert labels == ["A", "B"]
    a, b = out["rows"]
    assert a["cheapest"] and not b["cheapest"]
    assert b["real_rate"] > 17  # flat 10% is far more than 10%
    assert "A costs least" in out["line"]


def test_prompt_block_adds_facts_but_never_locks_the_answer():
    assert ml.prompt_block("what is the capital of france") == ""
    block = ml.prompt_block("health insurance waiting period for old diseases")
    assert "MONEY STUDY LIBRARY" in block and "36 months" in block
    assert "NOT a limit" in block and "never say 'not in the library'" in block
    assert "/learn/money?topic=health_insurance" in block


def test_routes(tmp_path, monkeypatch):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "m.db"))
    from app.api.app_factory import create_app

    client = TestClient(create_app())
    topics = client.get("/api/money-study/topics?language=te").json()["groups"]
    assert [g["id"] for g in topics] == [g["id"] for g in GROUPS]
    agents = client.get("/api/money-study/topics?side=agent").json()["groups"]
    assert [g["id"] for g in agents] == ["agents"]
    card = client.get("/api/money-study/topic/loan_basics?language=te").json()
    assert card["title"] and card["sections"][0]["title"] and card["pictures"] and card["loan_compare"] is True
    assert any(h["number"] == "14448" for h in card["help"])
    assert client.get("/api/money-study/topic/nope").status_code == 404
    found = client.post("/api/money-study/find", json={"text": "credit card close cheyali", "language": "en"}).json()
    assert found["matched"] and found["topic"] == "card_fees_close"
    none = client.post("/api/money-study/find", json={"text": "hello"}).json()
    assert none["matched"] is False and none["groups"]
    cmp = client.post("/api/money-study/compare-loans",
                      json={"offers": [{"amount": 100000, "rate": 12, "months": 12}], "language": "te"}).json()
    assert cmp["rows"][0]["emi"] == 8885
