"""One brain for every page's bar (owner 2026-12-25): the words of a page's bottom bar are answered by the chat's own brain,
which knows the page and the shop in front; what a bar cannot draw goes to the chat room."""
from __future__ import annotations

import pytest
from fastapi.testclient import TestClient

from app.api.app_factory import create_app
from app.services.universal_ai_assistant_service import UniversalAIAssistantService as Brain

PAGE = {"title": "బాకీలు", "steps": ["ఎవరు ఎంత ఇవ్వాలో చూపిస్తుంది."], "business_id": ""}
PLAIN = {"reply": "ఇది బాకీల పేజీ.", "domain": "GENERAL", "transactional": False, "action": "explain_steps", "confidence": 1.0, "entities": {}}


@pytest.fixture()
def bar(tmp_path, monkeypatch):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "app.db"))
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "page-bar-test-secret-000000000001")
    app = create_app()
    client, seen = TestClient(app), []

    def ask(words, decision, page=PAGE, **more):
        def decide(message, **_kw):
            seen.append(message)
            return dict(decision)

        monkeypatch.setattr(app.state.container.universal_ai_assistant_service, "decide", decide)
        body = {"message": words, "locale": "te", "capabilities": ["app_actions", "chat_cards", "talk_brief", "buyer_mode"], **more}
        out = client.post("/api/in-app/assistant", json={**body, **({"page": page} if page else {})})
        assert out.status_code == 200, out.text
        return out.json()

    ask.seen = seen
    return ask


def test_the_brain_knows_the_page_and_the_words_stay_the_persons_own(bar):
    out = bar("ఈ పేజీ దేనికి?", PLAIN)
    assert out["reply"] == PLAIN["reply"] and out["to_chat"] is False
    message = bar.seen[-1]
    assert "బాకీలు" in message and "ఎవరు ఎంత ఇవ్వాలో" in message
    assert Brain.split_app_context(message)[0] == "ఈ పేజీ దేనికి?"
    assert Brain.split_app_context(message)[2] is False, "a page in front is not a list of search results"


@pytest.mark.parametrize("extra", [{"transactional": True}, {"chat_card": "order_rule"}, {"make": "poster"}])
def test_what_a_bar_cannot_draw_goes_to_the_chat_room(bar, extra):
    out = bar("2 కిలోల చికెన్ కావాలి", {**PLAIN, **extra})
    assert out["to_chat"] is True and out["reply"] == ""


def test_a_how_to_answer_stays_on_the_page_without_picture_marks(bar):
    out = bar("ఎలా వాడాలి?", {**PLAIN, "make": "story", "reply": "@@ పేరు రాయండి.\n@@ సేవ్ నొక్కండి."})
    assert out["to_chat"] is False and out["reply"] == "పేరు రాయండి.\nసేవ్ నొక్కండి."


def test_the_same_question_on_two_pages_is_asked_twice(bar):
    bar("What is this page for?", PLAIN)
    bar("What is this page for?", PLAIN, page={"title": "Stock", "steps": [], "business_id": ""})
    assert len(bar.seen) == 2, "an answer kept from one page must never be given on another"


def test_the_chat_room_itself_is_unchanged(bar):
    out = bar("బాకీలు అంటే ఏమిటి?", {**PLAIN, "transactional": True}, page=None)
    assert out["to_chat"] is False and "page in front" not in bar.seen[-1]


def test_it_opens_only_a_page_the_app_offered(bar):
    page = {**PAGE, "pages": [{"key": "s.jobs", "name": "Job cards"}]}
    out = bar("జాబ్ కార్డ్స్ చూపించు", {**PLAIN, "reply": "జాబ్ కార్డ్స్ తెరుస్తున్నాను. [[page:s.jobs]]"}, page=page)
    assert out["open_page"] == "s.jobs" and out["reply"] == "జాబ్ కార్డ్స్ తెరుస్తున్నాను."
    out = bar("వేరేది చూపించు", {**PLAIN, "reply": "తెరుస్తున్నాను. [[page:s.nothere]]"}, page=page)
    assert out["open_page"] == "" and "[[" not in out["reply"]


def test_the_long_writer_knows_the_page_too():
    from app.api.routes.in_app_assistant import PageInFront, _page_words

    told = Brain._page_in_front("ఎలా వాడాలి?" + _page_words(PageInFront(**PAGE)))
    assert "బాకీలు" in told and "ఎవరు ఎంత ఇవ్వాలో" in told
    assert Brain._page_in_front("ఎలా వాడాలి?") == ""


def test_the_note_names_the_language_of_their_words(bar):
    bar("यह पेज किस काम का है?", PLAIN)
    assert bar.seen[-1].rstrip().endswith("`reply` is in Hindi, in its own script.")


def test_a_page_it_says_it_opens_is_opened(monkeypatch):
    from app.api.routes.in_app_assistant import PageInFront, _ask_open_page

    page = PageInFront(pages=[{"key": "s.stock", "name": "Stock"}, {"key": "s.attendance", "name": "Attendance"}])

    class Writer:
        def __init__(self, said):
            self.write_text = lambda prompt, max_tokens=0: said

    assert _ask_open_page(Writer("s.attendance"), "హాజరు పేజీ చూపించు", page) == "s.attendance"
    assert _ask_open_page(Writer("none"), "హాజరు పేజీ చూపించు", page) == ""
