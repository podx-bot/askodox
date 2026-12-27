"""Sign-up interview: somebody at home shows the shop on the map; the talk never says that was the phone's own place."""
from types import SimpleNamespace

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.api.routes import signup_interview as route
from app.services.signup_interview import SignupInterview

OWNER = "app-phone-9400000976"


@pytest.mark.parametrize("lang, phone, shown", [
    ("te", "ఫోన్ లొకేషన్", "మ్యాప్"), ("en", "phone location", "map"), ("hi", "फ़ोन लोकेशन", "मैप")])
def test_the_talk_says_how_the_place_was_told(tmp_path, monkeypatch, lang, phone, shown):
    monkeypatch.setattr(route, "_user", lambda request, bucket, limit=120: OWNER)
    app = FastAPI()
    app.include_router(route.router)

    def said(body, db):
        svc = SignupInterview(str(tmp_path / db), write_text=lambda prompt: "")
        app.state.container = SimpleNamespace(signup_interview=svc)
        svc.start(OWNER, language=lang)
        svc.answer(OWNER, "చికెన్ షాప్")
        out = TestClient(app).post("/api/me/interview/pin", json={"lat": 16.3611, "lng": 80.853, **body})
        assert out.status_code == 200 and out.json()["draft"]["businesses"][0]["lat"] == "16.361100"
        return [t["text"] for t in out.json()["turns"] if t["text"].startswith("📍")][-1]

    on_map = said({"by": "map", "label": ""}, "map.db")
    assert shown in on_map and phone not in on_map
    assert phone in said({}, "phone.db")  # the button "I am at the shop", and every older app
