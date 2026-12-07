"""Eye reports (owner 2026-12-07): page + kind + the app's own message, counted together; no person stored."""
import uuid

from fastapi.testclient import TestClient

from app.services import rate_limit
from app.services.eye_reports import EyeReports, clean_message, clean_page


def test_page_patterns_and_messages_carry_no_person(tmp_path):
    assert clean_page("/pos/biz7f3a9c1/dues?x=1") == "/pos/:id/dues"
    assert clean_page("/pos/:id/dues") == "/pos/:id/dues"
    assert clean_page("dues") == ""
    msg = clean_message("Customer 9876543210 owes Rs 12345")
    assert "9876543210" not in msg and "12345" not in msg
    store = EyeReports(str(tmp_path / "e.db"))
    assert store.record("/pos/:id/dues", "refused", "Pay date is in the past")["count"] == 1
    assert store.record("/pos/:id/dues", "refused", "Pay date is in the past")["count"] == 2
    assert store.record("/pos/:id/dues", "made_up", "x") is None
    top = store.top()
    assert top[0]["count"] == 2 and set(top[0]) >= {"page", "kind", "message", "count", "last_at"}
    assert "user" not in " ".join(top[0].keys())


def test_report_route_and_unsure_guide_answers_are_counted(monkeypatch):
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "eye_reports", None, raising=False)
    client = TestClient(app)
    page = f"/me/tickets-{uuid.uuid4().hex[:4]}"
    ok = client.post("/api/eye/report", json={"page": page, "kind": "wrong_fill", "message": "Search", "lang": "te"})
    assert ok.status_code == 200 and ok.json()["count"] == 1
    assert client.post("/api/eye/report", json={"page": "x", "kind": "refused"}).status_code == 400

    class Unsure:
        def write_text(self, prompt, max_tokens=1024):
            return "[unsure] నేను ఖచ్చితంగా చెప్పలేను. ASKODOX చాట్‌లో అడగండి."

    monkeypatch.setattr(container, "universal_ai_assistant_service", Unsure(), raising=False)
    got = client.post("/api/in-app/guide/ask", json={"question": "ఇది దేనికి?", "screen": "My tickets",
                                                     "steps": ["Every ticket you booked."], "locale": "te"}).json()
    assert got["answer"].startswith("నేను") and "[unsure]" not in got["answer"]
    rows = container.eye_reports.top()
    assert any(r["page"] == "/screen:My tickets" and r["kind"] == "unsure_answer" for r in rows)
