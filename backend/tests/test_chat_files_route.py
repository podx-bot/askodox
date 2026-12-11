"""The chat hands over files / pictures (owner 2026-12-03): cheap first, a real photo only when asked, and the
person never sees which AI made it or what it cost."""
from __future__ import annotations

import json
from types import SimpleNamespace

import pytest

from app.api.routes import in_app_assistant as route
from app.services.session_tokens import issue_token

SECRET = "s" * 32
PLAN = {"draw": True, "kind": "plan", "unit": "ft", "width": 30, "height": 40,
        "boxes": [{"label": "Hall", "x": 0, "y": 0, "w": 15, "h": 12}]}


class _Service:
    any_model = True

    def __init__(self, answer):
        self.answer = answer

    def write_text(self, prompt, max_tokens=0):
        return self.answer


class _Images:
    configured = True

    def __init__(self, ok=True):
        self.ok = ok

    def generate(self, prompt, size="1024x1024"):
        if not self.ok:
            return None, "provider: 429 billing hard limit"
        return SimpleNamespace(data=b"\x89PNG\r\n\x1a\nfake", mime_type="image/png", model="m"), ""


def _setup(tmp_path, images=None, signed_in=True):
    container = SimpleNamespace(settings=SimpleNamespace(database_path=str(tmp_path / "x.db"),
                                                         session_token_secret=SECRET),
                                openai_image_service=images)
    headers = {"authorization": "Bearer " + issue_token("app-user-1", SECRET)} if signed_in else {}
    request = SimpleNamespace(headers=headers, base_url="http://api.example.com/")
    payload = SimpleNamespace(history=[SimpleNamespace(text="30x40 house plan")])
    return container, request, payload


@pytest.fixture()
def credits(monkeypatch):
    calls = []

    class _Credits:
        def settings(self):
            return {"charging": False, "rates_paise": {}}

        def reserve(self, user, feature, ref):
            calls.append(("reserve", user, feature))
            return {"charged": False}

        def release(self, user, ref):
            calls.append(("release", user))

    monkeypatch.setattr("app.api.routes.ai_credits.ai_credits", lambda container: _Credits())
    monkeypatch.setattr("app.services.platform_settings.get", lambda key: 5)
    return calls


def test_a_drawing_gets_a_button_and_the_real_photo_chip(tmp_path):
    container, request, payload = _setup(tmp_path)
    card, decision = route._with_files(request, container, _Service(json.dumps(PLAN)), None,
                                       {"reply": "Plan below", "suggestions": ["Vastu?"], "make": "picture"},
                                       "ఇంటి ప్లాన్ బొమ్మ ఇవ్వు", "te", payload)
    assert card["primary"]["label"] == "బొమ్మ చూడు" and "drawn" not in card["primary"]
    assert decision["suggestions"][0] == "నిజమైన ఫోటోలా చూపించు"


def test_a_text_plan_gets_the_picture_chip(tmp_path):
    container, request, payload = _setup(tmp_path)
    card, decision = route._with_files(request, container, _Service("{}"), None,
                                       {"reply": "Hall 16x14, kitchen 10x12, bedroom 12x12. " * 4},
                                       "30x40 house plan cheppu", "te", payload)
    assert card is None and decision["suggestions"] == ["Bomma ga chupinchu"]


def test_real_photo_takes_one_image_use_and_never_names_the_provider(tmp_path, credits):
    container, request, payload = _setup(tmp_path, images=_Images())
    card, decision = route._with_files(request, container, _Service("A photorealistic 30x40 house"), None,
                                       {"reply": "Sure."}, "Show it as a real photo", "en", payload)
    assert card["primary"]["label"] == "Open photo" and "/files/png/" in card["primary"]["value"]
    assert ("reserve", "app-user-1", "image") in credits
    text = decision["reply"].lower()
    assert "openai" not in text and "gemini" not in text and "credit" not in text


def test_real_photo_failure_gives_back_the_use_and_a_plain_line(tmp_path, credits):
    container, request, payload = _setup(tmp_path, images=_Images(ok=False))
    card, decision = route._with_files(request, container, _Service("prompt text long enough"), None,
                                       {"reply": "Sure."}, "నిజమైన ఫోటోలా చూపించు", "te", payload)
    assert card is None and ("release", "app-user-1") in credits
    assert "కుదరలేదు" in decision["reply"] and "429" not in decision["reply"]


def test_real_photo_needs_sign_in(tmp_path, credits):
    container, request, payload = _setup(tmp_path, images=_Images(), signed_in=False)
    _card, decision = route._with_files(request, container, _Service("x"), None, {"reply": "", "make": "real_photo"},
                                        "3d lo chupinchu", "en", payload)
    assert "sign in" in decision["reply"] and not credits


def test_a_quotation_becomes_a_pdf(tmp_path):
    container, request, payload = _setup(tmp_path)
    doc = {"title": "Quotation", "blocks": [{"table": {"head": ["Item", "Amount"], "rows": [["Rice", "2400"]]}}]}
    card, _ = route._with_files(request, container, _Service(json.dumps(doc)), None, {"reply": "Here", "make": "pdf"},
                                "quotation ivvu", "en", payload)
    assert card["primary"]["label"] == "Download PDF"


def test_real_photo_after_a_story_makes_a_picture_per_scene(tmp_path, credits):
    container, request, _ = _setup(tmp_path, images=_Images())
    story = "@@ 1 | Motor | Motor తిరుగుతుంది.\n@@ 2 | Gearbox | Gearbox బలం పెంచుతుంది.\n@@ 3 | Steps | Steps పైకి."
    payload = SimpleNamespace(history=[SimpleNamespace(role="user", text="escalator"),
                                       SimpleNamespace(role="assistant", text=story)])
    card, decision = route._with_files(request, container, _Service("photorealistic escalator motor"), None,
                                       {"reply": "Sure.", "make": "real_photo"}, "3D బొమ్మలతో చూపించు", "te", payload)
    assert card is None and len(decision["story_pictures"]) == 3
    assert decision["reply"].count("@@") == 3 and "/video)" in decision["reply"]
    assert [c for c in credits if c[0] == "reserve"] == [("reserve", "app-user-1", "image")] * 3


def test_words_alone_never_make_a_file(tmp_path):
    """Owner 2026-12-11: 'quotation' / 'plan' / 'pdf' in the words never make a file by themselves; the AI's
    ``make`` (or a chip ASKODOX showed) does."""
    container, request, payload = _setup(tmp_path)
    doc = {"title": "Quotation", "blocks": [{"table": {"head": ["Item", "Amount"], "rows": [["Rice", "2400"]]}}]}
    card, decision = route._with_files(request, container, _Service(json.dumps(doc)), None, {"reply": "Here"},
                                       "passport ki e documents kavali? pdf lo pampala?", "en", payload)
    assert card is None and decision["reply"] == "Here"
