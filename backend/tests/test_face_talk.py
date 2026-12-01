"""Face-to-face talk: one line into the other person's language; sign-in; nothing invented."""
from fastapi.testclient import TestClient

from app.api.routes.face_talk import translate_prompt


def test_prompt_keeps_numbers_and_never_answers():
    prompt = translate_prompt("5 kg chicken, ₹1,100", "hi")
    assert "Hindi" in prompt and "numbers" in prompt and "Do not answer it" in prompt


def test_route(tmp_path, monkeypatch):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "f.db"))
    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    app = create_app()
    client = TestClient(app)
    assert client.post("/api/in-app/face-talk/translate", json={"text": "hi", "to": "te"}).status_code == 401

    class Fake:
        def write_text(self, prompt, max_tokens=0):
            return "నమస్తే" if "Telugu" in prompt else ""

    app.state.container.universal_ai_assistant_service = Fake()
    head = {"Authorization": f"Bearer {issue_token('app-phone-9876543210', app.state.container.settings.session_token_secret)}"}
    ok = client.post("/api/in-app/face-talk/translate", headers=head, json={"text": "hello", "to": "te-IN"})
    assert ok.status_code == 200 and ok.json() == {"text": "నమస్తే", "to": "te"}
    assert client.post("/api/in-app/face-talk/translate", headers=head, json={"text": "hello", "to": "xx"}).status_code == 400
    assert client.post("/api/in-app/face-talk/translate", headers=head, json={"text": "hello", "to": "en"}).status_code == 503
