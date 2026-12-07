"""Money study live parts: any language once + kept, a company's own numbers only when they stand in the snippets."""
import json

from fastapi.testclient import TestClient

from app.services import money_library
from app.services import money_study_live as msl


class Writer:
    def __init__(self, reply):
        self.reply, self.prompts = reply, []

    def __call__(self, prompt, max_tokens=1024):
        self.prompts.append(prompt)
        return self.reply(prompt) if callable(self.reply) else self.reply


def _hindi(prompt):
    lines = json.loads(prompt.split("LINES:\n", 1)[1])
    return json.dumps({"lines": [f"हि: {line}" for line in lines]}, ensure_ascii=False)


def test_other_language_translated_once_and_kept(tmp_path):
    writer = Writer(_hindi)
    live = msl.MoneyStudyLive(str(tmp_path / "m.db"), write_text=writer)
    card = live.card("loan_basics", "hi")
    assert card["translated"] and card["language"] == "hi" and card["title"].startswith("हि: ")
    assert card["sections"][0]["points"][0]["text"].startswith("हि: ")
    # Worked numbers and rule sources stay the code's own.
    assert card["pictures"][0]["rows"] == money_library.card("loan_basics", "en")["pictures"][0]["rows"]
    assert "Hindi" in writer.prompts[0] or "hi" in writer.prompts[0]
    again = live.card("loan_basics", "hi")
    assert again == card and len(writer.prompts) == 1, "kept, never asked twice"
    groups = live.groups("hi")
    assert groups[0]["title"].startswith("हि: ") and groups[0]["topics"][0]["title"].startswith("हि: ")
    # Telugu / English never go to the model.
    assert live.card("loan_basics", "te")["title"] == money_library.card("loan_basics", "te")["title"]
    assert len(writer.prompts) == 2


def test_a_translation_that_changes_a_number_or_drops_a_line_is_refused(tmp_path):
    def wrong_number(prompt):
        lines = json.loads(prompt.split("LINES:\n", 1)[1])
        return json.dumps({"lines": [line.replace("36", "63") for line in lines]})

    live = msl.MoneyStudyLive(str(tmp_path / "m.db"), write_text=Writer(wrong_number))
    card = live.card("health_insurance", "ta")
    assert card["translated"] is False and card["language"] == "en"
    live = msl.MoneyStudyLive(str(tmp_path / "n.db"), write_text=Writer('{"lines": ["one"]}'))
    assert live.card("health_insurance", "ta")["translated"] is False
    assert msl.MoneyStudyLive(str(tmp_path / "o.db")).card("health_insurance", "ta")["translated"] is False


ROWS = [
    {"title": "Acme Life claim settlement ratio FY2024-25", "url": "https://news.example/acme",
     "snippet": "Acme Life recorded an individual death claim settlement ratio of 99.2% in FY2024-25, up from 98.9%."},
    {"title": "Acme Life public disclosures", "url": "https://acme.example/disclosures",
     "snippet": "Solvency ratio as on 31 March 2025 stood at 1.92 times against the regulatory minimum of 1.5."},
]


def test_company_numbers_only_when_the_quote_and_number_stand_in_the_snippet(tmp_path):
    answer = {"insurer": "Acme Life", "kind": "life", "figures": [
        {"key": "csr", "value": 99.2, "year": "FY2024-25", "source": 1,
         "quote": "individual death claim settlement ratio of 99.2% in FY2024-25"},
        {"key": "solvency", "value": 1.92, "year": "FY2024-25", "source": 2,
         "quote": "Solvency ratio as on 31 March 2025 stood at 1.92 times"},
        # Made up: the quote is not in the snippet.
        {"key": "amount_ratio", "value": 97.0, "year": "FY2024-25", "source": 1,
         "quote": "amount settlement ratio of 97%"},
        # The number is not in its quote.
        {"key": "repudiation", "value": 0.5, "year": "", "source": 1, "quote": "up from 98.9%"},
    ]}
    searched = []

    def search(query, limit):
        searched.append(query)
        return ROWS

    writer = Writer(json.dumps(answer))
    live = msl.MoneyStudyLive(str(tmp_path / "m.db"), write_text=writer, search=search)
    got = live.insurer("Acme Life Insurance", "te")
    assert got["found"] and got["kind"] == "life" and got["kept"] is False
    assert [f["key"] for f in got["figures"]] == ["csr", "solvency"]
    csr = got["figures"][0]
    assert csr["source_url"] == "https://news.example/acme" and csr["year"] == "FY2024-25" and csr["label"]
    assert got["pictures"] and got["pictures"][0]["num"] == 99
    assert "never from memory" in writer.prompts[0]
    # Kept for everyone: no second search, no second model call.
    again = live.insurer("ACME life", "en")
    assert again["kept"] is True and len(writer.prompts) == 1 and len(searched) == 3
    assert "best" not in json.dumps(again).lower()


def test_nothing_found_is_said_honestly(tmp_path):
    live = msl.MoneyStudyLive(str(tmp_path / "m.db"), write_text=Writer('{"figures": []}'), search=lambda q, n: ROWS)
    got = live.insurer("Nobody Insurance", "en")
    assert got["found"] is False and got["figures"] == [] and "IRDAI" in got["message"]
    # No search / no model = not looked up, not kept.
    bare = msl.MoneyStudyLive(str(tmp_path / "n.db"))
    assert bare.insurer("Acme", "en")["found"] is False
    assert bare.insurer("", "en")["found"] is False


def test_routes_other_language_and_insurer(tmp_path, monkeypatch):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "r.db"))
    from app.api.app_factory import create_app

    app = create_app()
    container = app.state.container
    container.money_study_live = msl.MoneyStudyLive(str(tmp_path / "live.db"), write_text=Writer(_hindi),
                                                    search=lambda q, n: [])
    client = TestClient(app)
    card = client.get("/api/money-study/topic/card_use?language=hi").json()
    assert card["translated"] and card["title"].startswith("हि: ")
    topics = client.get("/api/money-study/topics?language=hi").json()["groups"]
    assert topics[0]["title"].startswith("हि: ")
    te = client.get("/api/money-study/topic/card_use?language=te").json()
    assert "translated" not in te
    none = client.post("/api/money-study/insurer", json={"name": "Acme Life", "language": "te"}).json()
    assert none["found"] is False and none["message"]
