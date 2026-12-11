"""Photo video (owner 2026-12-05): photos + "make a video of this" in the chat -> a short video from the person's OWN
photos, never a video search or a shopping deal; photos kept only for that, 24 h."""
from __future__ import annotations

import io
import json
import os
from types import SimpleNamespace

import pytest
from PIL import Image

from app.api.routes import in_app_assistant as route
from app.services import photo_video as pv
from app.services.session_tokens import issue_token

SECRET = "s" * 32
ASK = ("ఫస్ట్ ఫోటో బ్రహ్మ బొట్టు స్టైల్ లో, సెకండ్ నేను. ఇప్పుడు బొట్టు నన్ను ఇలా తిడుతున్నట్టుగా "
       "ఈ వీడియో క్రియేట్ చేయగలుగుతారా?")
SCRIPT = json.dumps({"scenes": [
    {"photo": 1, "speaker": "male", "line": "ఏరా! ఇంత లేటా? 9876543210 కి call చెయ్", "move": "shake"},
    {"photo": 2, "speaker": "male", "line": "సారీ సార్, ట్రాఫిక్!", "move": "in"},
    {"photo": 7, "speaker": "male", "line": "no such photo", "move": "in"},
]})


def _jpeg(colour):
    out = io.BytesIO()
    Image.new("RGB", (600, 800), colour).save(out, format="JPEG")
    return out.getvalue()


class _Service:
    def __init__(self, answer=SCRIPT):
        self.answer = answer
        self.prompts = []

    def write_text(self, prompt, max_tokens=0):
        self.prompts.append(prompt)
        return self.answer

    def attachment_facts_of(self, message):
        return "photo 1: a man in a red shirt. photo 2: a young man smiling."


@pytest.fixture()
def setup(tmp_path, monkeypatch):
    calls = []

    class _Credits:
        def reserve(self, user, feature, ref):
            calls.append(("reserve", user, feature))

        def release(self, user, ref):
            calls.append(("release", user))

    monkeypatch.setattr("app.api.routes.ai_credits.ai_credits", lambda container: _Credits())
    monkeypatch.setattr("app.services.rate_limit.check", lambda *a, **k: None)
    made = []
    monkeypatch.setattr(pv, "make_soon", lambda container, db, token, on_done=None: made.append((token, on_done)))
    db = str(tmp_path / "x.db")
    container = SimpleNamespace(settings=SimpleNamespace(database_path=db, session_token_secret=SECRET))
    request = SimpleNamespace(headers={"authorization": "Bearer " + issue_token("app-user-1", SECRET)},
                              base_url="http://api.example.com/")
    return SimpleNamespace(db=db, container=container, request=request, calls=calls, made=made)


def test_making_words_in_every_language_and_not_video_calls():
    for text in (ASK, "ఈ ఫోటోలతో ఒక రీల్ తయారు చేయండి", "make a video from these photos", "create a reel of my shop",
                 "is photo se video banao", "इन फोटो से वीडियो बना दो"):
        assert pv.asks_to_make(text), text
    for text in ("Samsung S23 review videos", "How do I make a video call?", "వాట్సాప్ వీడియో కాల్ ఎలా చేయాలి?",
                 "సామ్‌సంగ్ S23 రివ్యూ వీడియోలు చూపించండి"):
        assert not pv.asks_to_make(text), text


def test_photos_are_kept_only_24_hours(setup):
    token = pv.save_photo(setup.db, _jpeg((200, 0, 0)))
    assert token and pv.load_photo(setup.db, token)
    path = os.path.join(pv.folder(setup.db), f"photo_{token}.jpg")
    old = os.path.getmtime(path) - pv.KEEP_SECONDS - 5
    os.utime(path, (old, old))
    assert pv.load_photo(setup.db, token) is None
    assert pv.save_photo(setup.db, b"not a picture") is None
    assert pv.load_photo(setup.db, "../../etc/passwd") is None


def test_scenes_are_checked():
    scenes = pv.clean_scenes(json.loads(SCRIPT), 2)
    assert [s["photo"] for s in scenes] == [1, 2]
    assert "9876543210" not in scenes[0]["line"] and scenes[0]["move"] == "shake"
    assert pv.clean_scenes({"scenes": [{"photo": 1, "line": "hi", "speaker": "robot", "move": "spin"}]}, 1) == [
        {"photo": 1, "line": "hi", "speaker": "female", "move": "in"}]


def test_photos_and_words_make_a_video_not_a_search(setup):
    tokens = [pv.save_photo(setup.db, _jpeg(c)) for c in ((200, 0, 0), (0, 0, 200))]
    message = ASK + "\nAttachment facts: a.jpg: man\n[[photo:%s]]\nb.jpg: man\n[[photo:%s]]" % tuple(tokens)
    payload = SimpleNamespace(message=message, history=[])
    service = _Service()
    decision = route._with_photo_video(setup.request, setup.container, service,
                                       {"reply": "searching shops", "transactional": True, "action": "search_videos",
                                        "entities": {"subject": "voice recorder"}, "story_pictures": [1],
                                        "make": "video"},
                                       ASK, "te", payload)
    assert decision["transactional"] is False and decision["action"] == "make_video" and decision["entities"] == {}
    assert "story_pictures" not in decision and decision["search_ready"] is False
    assert "/api/in-app/photo-video/" in decision["reply"] and "https://api.example.com" in decision["reply"]
    assert pv.LINES["te"]["making"] in decision["reply"]
    assert decision["video_url"].startswith("https://api.example.com/api/in-app/photo-video/")
    assert route._video_button_label(decision) == pv.LINES["te"]["watch"]
    assert setup.calls == [("reserve", "app-user-1", "image")]
    job = pv.load_job(setup.db, setup.made[0][0])
    assert job["photos"] == tokens and len(job["scenes"]) == 2 and job["lang"] == "te"
    assert "Telugu" in service.prompts[0] and "[[photo:" not in service.prompts[0]
    setup.made[0][1](False)  # nothing came out -> the credits use is given back
    assert setup.calls[-1] == ("release", "app-user-1")


def test_photos_from_the_last_turn_are_used(setup):
    token = pv.save_photo(setup.db, _jpeg((0, 200, 0)))
    payload = SimpleNamespace(message="video create cheyyi", history=[
        SimpleNamespace(role="user", text=f"photo pampanu\nAttachment facts: man [[photo:{token}]]"),
        SimpleNamespace(role="assistant", text="ok")])
    decision = route._with_photo_video(setup.request, setup.container, _Service(), {"reply": "x", "make": "video"},
                                       "video create cheyyi", "te", payload)
    assert decision["action"] == "make_video" and setup.made


def test_no_photos_asks_for_them_and_signed_out_asks_to_sign_in(setup):
    payload = SimpleNamespace(message="make a video from my photos", history=[])
    decision = route._with_photo_video(setup.request, setup.container, _Service(), {"reply": "x",
                                       "transactional": True, "make": "video"}, "make a video from my photos", "en", payload)
    assert decision["reply"] == pv.LINES["en"]["need_photos"] and decision["transactional"] is False
    token = pv.save_photo(setup.db, _jpeg((1, 2, 3)))
    signed_out = SimpleNamespace(headers={}, base_url="http://api.example.com/")
    payload = SimpleNamespace(message=f"make a video [[photo:{token}]]", history=[])
    decision = route._with_photo_video(signed_out, setup.container, _Service(), {"reply": "x", "make": "video"},
                                       "make a video", "en", payload)
    assert decision["reply"] == pv.LINES["en"]["sign_in"] and not setup.calls


def test_words_alone_never_make_a_video(setup):
    """Owner 2026-12-11: 'make a video' in the words with photos kept -- still nothing unless the AI chose it."""
    token = pv.save_photo(setup.db, _jpeg((0, 9, 0)))
    payload = SimpleNamespace(message=f"make a video [[photo:{token}]]", history=[])
    decision = {"reply": "Here is how to make a reel on your phone."}
    assert route._with_photo_video(setup.request, setup.container, _Service(), decision,
                                   "make a video", "en", payload) is decision and not setup.made


def test_other_questions_are_untouched(setup):
    decision = {"reply": "S23 videos", "action": "search_videos", "transactional": True}
    payload = SimpleNamespace(message="Samsung S23 review videos", history=[])
    assert route._with_photo_video(setup.request, setup.container, _Service(), decision,
                                   "Samsung S23 review videos", "en", payload) is decision


def test_the_video_is_rendered(setup, monkeypatch):
    tokens = [pv.save_photo(setup.db, _jpeg(c)) for c in ((200, 0, 0), (0, 0, 200))]
    monkeypatch.setattr(pv, "_voice", lambda container, line, speaker: None)
    job = pv.save_job(setup.db, {"photos": tokens, "scenes": pv.clean_scenes(json.loads(SCRIPT), 2), "lang": "te"})
    data = pv.make_video(setup.container, setup.db, job)
    assert data and data[4:8] == b"ftyp"
    assert pv.make_video(setup.container, setup.db, job) == data  # cached
    assert pv.make_video(setup.container, setup.db, "0" * 32) is None


def test_attachment_route_keeps_a_photo_only_for_a_video_ask(setup):
    from app.api.routes import attachments

    # Keeping is storage only (design 2026-12-11 §9): the photo AI's VIDEO or the words keep it; the video itself
    # is made only on the routing AI's make = video.
    assert attachments._video_photo(setup.container, "image", _jpeg((9, 9, 9)), "what is this?", wanted=True)
    assert attachments._video_photo(setup.container, "image", _jpeg((9, 9, 9)), ASK)
    assert attachments._video_photo(setup.container, "image", _jpeg((9, 9, 9)), "what is this?") is None
    assert attachments._video_photo(setup.container, "image", _jpeg((9, 9, 9)), None, wanted=True) is None
    assert attachments._video_photo(setup.container, "video", b"x", ASK, wanted=True) is None


def test_the_video_gets_its_own_open_button_card():
    """Owner phone test 2026-12-05: the video was made but the answer card dropped the link."""
    decision = {"reply": pv.LINES["en"]["making"]}
    card = route._add_action(None, decision, {"kind": "open_url", "label": route._video_button_label(decision),
                                              "value": "https://x/api/in-app/photo-video/abc/video"})
    assert card["primary"]["kind"] == "open_url" and card["primary"]["label"] == pv.LINES["en"]["watch"]
    assert "/photo-video/" in card["primary"]["value"]
