"""Explainer engine (owner 2026-12-03): picture stories get a picture per scene with the part lit, a photo + "how do
I use this?" gets its steps drawn on the photo, and the video is made only when opened."""
from __future__ import annotations

import io
import json
import shutil
from types import SimpleNamespace

import pytest

from app.api.routes import in_app_assistant as route
from app.services import diagram_file, explainer

REPLY = ("ఎస్కలేటర్ ఇలా పనిచేస్తుంది.\n"
         "@@ ⚙️ | Motor | Motor కింద వేగంగా తిరుగుతుంది.\n"
         "@@ 🔩 | Gearbox | Gearbox వేగం తగ్గించి బలం పెంచుతుంది.\n"
         "@@ 🪜 | Steps | Chain steps ని పైకి లాగుతుంది.")
DIAGRAM = {"parts": [{"label": "Motor", "x": 70, "y": 50, "w": 20, "h": 12, "color": "teal"},
                     {"label": "Gearbox", "x": 70, "y": 30, "w": 20, "h": 12},
                     {"label": "Steps", "x": 5, "y": 10, "w": 50, "h": 12, "color": "nope"}],
           "arrows": [{"from": 0, "to": 1}, {"from": 1, "to": 2}, {"from": 1, "to": 9}],
           "scenes": [{"focus": [0]}, {"focus": [1, 7]}]}


def _png(w=640, h=480) -> bytes:
    from PIL import Image

    out = io.BytesIO()
    Image.new("RGB", (w, h), (90, 90, 95)).save(out, format="JPEG")
    return out.getvalue()


def test_story_lines_are_read_like_the_app():
    slides = explainer.slides_of(REPLY)
    assert [s["title"] for s in slides] == ["Motor", "Gearbox", "Steps"]
    assert slides[1]["caption"].startswith("Gearbox")
    assert explainer.slides_of("just text") == []


def test_diagram_is_cleaned_and_every_scene_gets_a_focus():
    d = explainer.clean_diagram(DIAGRAM, 3)
    assert d["parts"][2]["color"] == "teal" and d["arrows"] == [(0, 1), (1, 2)]
    assert d["focus"] == [[0], [1], []]
    assert explainer.draw_scene(d, [1], "Gearbox")[:4] == b"\x89PNG"


def test_how_to_use_words():
    for words in ("ఇది ఎలా వాడాలి?", "how do I use this", "idi ela vadali", "यह कैसे इस्तेमाल करें", "how does it work"):
        assert explainer.how_to_use(words), words
    assert not explainer.how_to_use("price entha")


def test_story_pictures_are_stored_one_per_scene(tmp_path):
    db = str(tmp_path / "x.db")
    made = explainer.pictures_for_story(lambda p: json.dumps(DIAGRAM), db, "http://api.x.com/", REPLY, "te")
    assert len(made["pictures"]) == 3 and made["pictures"][0]["caption"].startswith("Motor")
    token = made["pictures"][0]["url"].rsplit("/", 1)[1]
    assert diagram_file.read(db, token)[:4] == b"\x89PNG"
    assert explainer.load_story(db, made["token"])["slides"][2]["title"] == "Steps"
    assert explainer.pictures_for_story(lambda p: "no", db, "http://x/", REPLY, "te") is None
    assert explainer.pictures_for_story(lambda p: json.dumps(DIAGRAM), db, "http://x/", "no story", "te") is None


class _Reader:
    def analyze_with_prompt(self, images, prompt, **kw):
        return {"product": "Teleprompter", "parts": [{"label": "Hood", "box": [50, 100, 400, 900]},
                                                     {"label": "Remote", "box": [700, 50, 900, 300]}],
                "steps": [{"title": "Hood తెరవండి", "say": "Hood పైకి ఎత్తండి.", "part": 0},
                          {"title": "Remote", "say": "Remote తో scroll చేయండి.", "part": 1},
                          {"title": "", "say": ""}]}, 1


def test_photo_guide_draws_on_the_persons_photo(tmp_path):
    db = str(tmp_path / "x.db")
    guide = explainer.guide_from_photo(_Reader(), db, "http://x/", _png(), "image/jpeg", "ఎలా వాడాలి", "te")
    assert guide["lines"].startswith("@@ 1 | Hood తెరవండి |") and len(guide["pictures"]) == 2
    assert explainer.guide_from_photo(None, db, "http://x/", _png(), "image/jpeg", "q", "te") is None


@pytest.mark.skipif(shutil.which("ffmpeg") is None, reason="needs ffmpeg")
def test_video_is_made_once_and_kept(tmp_path, monkeypatch):
    db = str(tmp_path / "x.db")
    monkeypatch.setattr("app.services.product_video.synthesize", lambda c, t, g: (None, "none"))
    made = explainer.pictures_for_story(lambda p: json.dumps(DIAGRAM), db, "http://x/", REPLY, "te")
    data = explainer.make_video(None, db, made["token"])
    assert data and data[4:8] == b"ftyp"
    assert explainer.make_video(None, db, made["token"]) == data
    assert explainer.make_video(None, db, "0" * 32) is None


class _Brain:
    any_model = True

    def write_text(self, prompt, max_tokens=0):
        return json.dumps(DIAGRAM)


def _ctx(tmp_path, message=""):
    container = SimpleNamespace(settings=SimpleNamespace(database_path=str(tmp_path / "x.db")))
    request = SimpleNamespace(base_url="http://api.example.com/", headers={})
    return container, request, SimpleNamespace(message=message, history=[])


def test_route_adds_pictures_and_video_link_no_level_chips(tmp_path):
    container, request, payload = _ctx(tmp_path)
    out = route._with_story_pictures(request, container, _Brain(), {"reply": REPLY, "suggestions": []},
                                     "ఎస్కలేటర్ ఎలా పనిచేస్తుంది", "te", payload)
    assert len(out["story_pictures"]) == 3
    assert "/api/in-app/explain/" in out["reply"] and out["reply"].rstrip().endswith("/video)")
    # owner 2026-12-04: no level / 3D chips under a story -- the brain's own chips stay as they were
    assert out["suggestions"] == []
    text = out["reply"].lower()
    assert "openai" not in text and "haiku" not in text and "credit" not in text


def test_route_uses_the_photo_guide_and_puts_missing_steps_back(tmp_path):
    db = str(tmp_path / "x.db")
    guide = explainer.guide_from_photo(_Reader(), db, "http://x/", _png(), "image/jpeg", "ఎలా వాడాలి", "te")
    container, request, payload = _ctx(tmp_path, message=f"photo facts ... [[story:{guide['token']}]]")
    out = route._with_story_pictures(request, container, _Brain(),
                                     {"reply": "ఇది teleprompter. [[story:" + guide["token"] + "]]"},
                                     "ఎలా వాడాలి", "te", payload)
    assert "[[story:" not in out["reply"] and out["reply"].count("@@") == 2
    assert [p["url"] for p in out["story_pictures"]] == [p["url"] for p in guide["pictures"]]


def test_plain_answers_are_left_alone(tmp_path):
    container, request, payload = _ctx(tmp_path)
    out = route._with_story_pictures(request, container, _Brain(), {"reply": "ok"}, "hi", "en", payload)
    assert out == {"reply": "ok"}


def test_how_it_works_and_how_to_words_want_a_picture_story():
    for words in ("కుక్కర్ విజిల్ ఎలా వేస్తుంది", "cooker ela pani chestundi", "how does a pressure cooker work",
                  "how to drive a car", "ఇంట్లో తక్కువ ఖర్చులో cooler ఎలా తయారు చేయాలి", "DIY phone stand",
                  "fridge kaise kaam karta hai", "how escalator works",
                  # any topic, decided by the way it is asked -- never a topic list (owner: 'apply to everything')
                  "ఆకాశం నీలంగా ఎందుకు ఉంటుంది", "varsham ela padutundi", "why do plants need sunlight",
                  "what happens when we sleep", "మొక్కలు ఎలా పెరుగుతాయి", "aeroplane kaise udta hai",
                  "बारिश क्यों होती है", "how is paper made", "inti lo soap ela tayaru cheyali",
                  "how can i grow tomatoes on my terrace", "bank loan process step by step"):
        assert explainer.wants_story(words), words
    for words in ("how are you", "ఎలా ఉన్నావు", "nuvvu ela unnav", "price of rice today", "hi", "how much is it",
                  "how many shops", "kaise ho", "how is it going", "aap kaise hain"):
        assert not explainer.wants_story(words), words


def test_a_story_is_made_from_the_answer_when_the_brain_left_it_out():
    lines = "@@ 🔥 | Heat | Water boils inside.\n@@ 💨 | Steam builds | Pressure grows under the lid.\nnoise"
    out = explainer.story_from_reply(lambda prompt: lines, "how does a cooker whistle", "Steam pushes the weight.")
    assert out.count("@@") == 2 and "noise" not in out
    assert explainer.story_from_reply(lambda prompt: "no story here", "q", "a") == ""
    assert explainer.story_from_reply(None, "q", "a") == ""


def test_glued_slides_are_split_like_the_app_does():
    """Owner phone 2026-12-04: '... పట్టుకుంటారు. @@ 💨 | వాక్యూమ్ | ...' showed '@@ 💨' inside a slide."""
    glued = "@@ 🐄 | కప్పులు | టీట్ కప్పులను అమర్చి పట్టుకుంటారు. @@ 💨 | వాక్యూమ్ | పంపు గాలిని బయటకు తీస్తుంది."
    assert explainer.split_glued(glued).count("\n@@ ") == 1
    slides = explainer.slides_of(glued)
    assert [s["title"] for s in slides] == ["కప్పులు", "వాక్యూమ్"]
    assert "@@" not in slides[0]["caption"]


def test_story_video_uses_the_bundled_ffmpeg():
    """Production has no system ffmpeg: the video 404'd as 'expired' (owner 2026-12-04)."""
    import os

    assert os.path.exists(explainer._ffmpeg())
