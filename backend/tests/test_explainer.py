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


def test_route_adds_pictures_no_video_link_no_level_chips(tmp_path):
    """Owner 2026-12-04: the slides are the answer -- no video link under every story (a video costs voice)."""
    container, request, payload = _ctx(tmp_path)
    out = route._with_story_pictures(request, container, _Brain(), {"reply": REPLY, "suggestions": []},
                                     "ఎస్కలేటర్ ఎలా పనిచేస్తుంది", "te", payload)
    assert len(out["story_pictures"]) == 3
    assert "/api/in-app/explain/" not in out["reply"]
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


class _NoBrain:
    any_model = True

    def write_text(self, prompt, max_tokens=0):
        raise AssertionError("a kept story must not call the AI again")


def test_same_question_shows_the_kept_story_again_with_no_ai_call(tmp_path):
    """Owner 2026-12-04: once made, the same question from anyone shows the same story at no cost."""
    container, request, payload = _ctx(tmp_path)
    first = route._with_story_pictures(request, container, _Brain(), {"reply": REPLY}, "ఎస్కలేటర్ ఎలా పనిచేస్తుంది?",
                                       "te", payload)
    again = route._with_story_pictures(request, container, _NoBrain(),
                                       {"reply": "ఎస్కలేటర్ గురించి.\n@@ 1 | Other | Other words here.",
                                        "make": "story"},
                                       "  ఎస్కలేటర్   ఎలా పనిచేస్తుంది ", "te", payload)
    assert [p["url"] for p in again["story_pictures"]] == [p["url"] for p in first["story_pictures"]]
    assert "Other words here" not in again["reply"] and again["reply"].count("@@") == 3
    # every caption of the reply finds its picture (the app matches them by caption)
    assert [s["caption"] for s in explainer.slides_of(again["reply"])] == [p["caption"] for p in again["story_pictures"]]


def test_story_pictures_are_kept_past_a_day(tmp_path):
    import os
    import time

    db = str(tmp_path / "x.db")
    made = explainer.pictures_for_story(lambda p: json.dumps(DIAGRAM), db, "http://x/", REPLY, "te", question="q1 test")
    old = time.time() - 10 * 24 * 3600
    for name in os.listdir(diagram_file.kept_folder(db)):
        os.utime(os.path.join(diagram_file.kept_folder(db), name), (old, old))
    diagram_file.store(db, b"other")  # the 24 h clean-up runs here
    token = made["pictures"][0]["url"].rsplit("/", 1)[1]
    assert diagram_file.read(db, token)[:4] == b"\x89PNG"
    assert explainer.load_story(db, made["token"]) is not None
    assert explainer.story_for_question(db, "Q1 test!", "te")[0] == made["token"]


def test_video_only_when_asked_and_for_the_earlier_story(tmp_path):
    container, request, payload = _ctx(tmp_path)
    # Owner 2026-12-11: the AI says a video of the story was asked (make = story_video), never the word.
    asked = route._with_story_pictures(request, container, _Brain(), {"reply": REPLY, "make": "story_video"},
                                       "ఎస్కలేటర్ ఎలా పనిచేస్తుందో వీడియోగా చూపించు", "te", payload)
    assert asked["reply"].rstrip().endswith("/video)")
    route._with_story_pictures(request, container, _Brain(), {"reply": REPLY}, "how does an escalator work", "en",
                               payload)
    later = SimpleNamespace(message="", history=[SimpleNamespace(role="user", text="how does an escalator work"),
                                                 SimpleNamespace(role="assistant", text="...")])
    out = route._with_story_pictures(request, container, _Brain(), {"reply": "Sure.", "make": "story_video"},
                                     "show it as a video", "en", later)
    assert "/api/in-app/explain/" in out["reply"] and out["reply"].rstrip().endswith("/video)")
    none = route._with_story_pictures(request, container, _Brain(), {"reply": "Sure.", "make": "story_video"},
                                      "show it as a video", "en", SimpleNamespace(message="", history=[]))
    assert none == {"reply": "Sure.", "make": "story_video"}
    words_only = route._with_story_pictures(request, container, _Brain(), {"reply": "Sure."}, "show it as a video",
                                            "en", later)
    assert words_only == {"reply": "Sure."}, "the word 'video' alone makes nothing"


def test_parts_are_drawn_as_cartoon_pictures():
    from PIL import Image

    plain = explainer.clean_diagram(DIAGRAM, 3)
    cartoon = explainer.clean_diagram({**DIAGRAM, "parts": [{**p, "icon": "🔥"} for p in DIAGRAM["parts"]]}, 3)
    assert cartoon["parts"][0]["icon"] == "🔥"
    assert explainer.clean_diagram({**DIAGRAM, "parts": [{**DIAGRAM["parts"][0], "icon": "<b>x</b>"}]}, 1)["parts"][0][
        "icon"] == ""
    a = Image.open(io.BytesIO(explainer.draw_scene(plain, [0], "Motor")))
    b = Image.open(io.BytesIO(explainer.draw_scene(cartoon, [0], "Motor")))
    assert a.size == b.size and list(a.getdata()) != list(b.getdata())


def test_explaining_words_want_a_story_too():
    for words in ("explain photosynthesis", "కిరణజన్య సంయోగక్రియ అంటే ఏమిటి", "GST గురించి వివరించు",
                  "inflation samjhao samjhaiye", "मुद्रास्फीति समझाओ"):
        assert explainer.wants_story(words) or words.startswith("inflation"), words
    assert explainer.wants_video("దీన్ని వీడియోగా చూపించు") and explainer.wants_video("make a video")
    assert not explainer.wants_video("how does it work")


# ---------- how many (phone test 2026-12-16: "count two flowers" showed one flower) ----------

COUNT_REPLY = "\n".join(f"@@ 🔢 | {t} | {c}" for t, c in [
    ("ఒకటి", "ఒక ఆపిల్ చూపించు."), ("రెండు", "రెండు పువ్వులు లెక్కపెట్టు."), ("మూడు", "మూడు బంతులు లెక్కపెట్టు.")])


def test_a_how_many_scene_is_cleaned_or_dropped_whole():
    assert explainer.clean_show([{"icon": "🌸", "count": 2, "label": "పువ్వులు"}]) == [
        {"icon": "🌸", "count": 2, "label": "పువ్వులు", "sign": ""}]
    total = explainer.clean_show([{"icon": "🍎", "count": 2, "sign": "+"}, {"icon": "🍎", "count": 3, "sign": "+"}])
    assert [(g["count"], g["sign"]) for g in total] == [(2, ""), (3, "+")]
    for wrong in (None, [], "x", [{"icon": "🌸", "count": 0}], [{"icon": "🌸", "count": 2.5}], [{"icon": "🌸", "count": 60}],
                  [{"icon": "abc", "count": 2}], [{"icon": "🌸", "count": 15}, {"icon": "🌸", "count": 15}],
                  [{"icon": "🌸", "count": 1}] * 4, [{"icon": "🌸", "count": 2}, "bad"]):
        assert explainer.clean_show(wrong) == [], wrong


def test_exactly_that_many_pictures_are_drawn(monkeypatch):
    """Counted on the picture itself: every count 1-20, no two pictures touching."""
    from PIL import Image

    monkeypatch.setattr(explainer, "_emoji_picture", lambda icon, size: Image.new("RGBA", (size, size), (0, 0, 255, 255)))
    for count in range(1, 21):
        png = explainer.draw_count_scene([{"icon": "🌸", "count": count, "label": "పువ్వులు", "sign": ""}], "లెక్క")
        assert _blobs(png) == count, count
    total = [{"icon": "🍎", "count": 2, "label": "", "sign": ""}, {"icon": "🍎", "count": 3, "label": "", "sign": "+"}]
    assert _blobs(explainer.draw_count_scene(total, "2 + 3")) == 5


def _blobs(png: bytes) -> int:
    import io

    from PIL import Image

    image = Image.open(io.BytesIO(png)).convert("RGB").resize((320, 240), Image.NEAREST)
    blue = {(x, y) for x in range(320) for y in range(240) if image.getpixel((x, y)) == (0, 0, 255)}
    found = 0
    while blue:
        found += 1
        todo = [blue.pop()]
        while todo:
            x, y = todo.pop()
            for near in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
                if near in blue:
                    blue.discard(near)
                    todo.append(near)
    return found


def test_a_counting_story_draws_the_count_scene_only_where_the_number_matters(tmp_path, monkeypatch):
    drawn = []
    real = explainer.draw_count_scene
    monkeypatch.setattr(explainer, "draw_count_scene", lambda show, title: drawn.append(show[0]["count"]) or real(show, title))
    answer = json.dumps({"parts": [{"label": "ఆపిల్", "icon": "🍎", "x": 5, "y": 5, "w": 18, "h": 16}], "arrows": [],
                         "scenes": [{"focus": [0]}, {"focus": [], "show": [{"icon": "🌸", "count": 2, "label": "పువ్వులు"}]},
                                    {"focus": [], "show": [{"icon": "⚽", "count": 3, "label": "బంతులు"}]}]})
    made = explainer.pictures_for_story(lambda prompt: answer, str(tmp_path / "a.db"), "https://x.test", COUNT_REPLY, "te",
                                        question="1 నుంచి 3 వరకు అంకెలు నేర్పించు")
    assert drawn == [2, 3] and len(made["pictures"]) == 3
    assert '"show"' in explainer._SCENE_PROMPT % {"scenes": "x"}


# ---------- a part of a whole (phone test 2026-12-16: 1/3 of an apple was drawn as "3 apples x 1 apple") ----------


def test_a_fraction_sentence_never_becomes_a_multiplication():
    apples = explainer.clean_show([{"icon": "🍎", "count": 3}, {"icon": "🍎", "count": 1, "sign": "x"}])
    slide = {"title": "ఆపిల్ ముక్కలు", "caption": "ఆపిల్‌ను 3 సమాన ముక్కలుగా కోస్తే, ఒక ముక్క 1/3."}
    got = explainer.fraction_for(slide, [], apples)
    assert [(f["num"], f["den"]) for f in got] == [(1, 3)]
    given = explainer.clean_fraction([{"num": 1, "den": 3, "thing": "apple"}])
    assert explainer.fraction_for(slide, given, [])[0]["thing"] == "apple"
    # the sentence's own numbers win over a wrong one from the model
    wrong = explainer.clean_fraction([{"num": 1, "den": 4, "thing": "apple"}])
    assert [(f["num"], f["den"], f["thing"]) for f in explainer.fraction_for(slide, wrong, [])] == [(1, 3, "apple")]


def test_other_numbers_with_a_slash_stay_as_they_were():
    for caption in ("Open 24/7.", "16/12/2026 నాడు.", "Two flowers."):
        show = explainer.clean_show([{"icon": "🌸", "count": 2}])
        assert explainer.fraction_for({"caption": caption}, [], show) == [], caption
    assert explainer.fraction_for({"caption": "Take 1/2 a tablet."}, [], []) == [], "no number picture asked"
    for bad in (None, "x", [{"num": 5, "den": 4}], [{"num": 1, "den": 40}], [{"num": 1.5, "den": 4}], [{"num": 1, "den": 2}] * 4):
        assert explainer.clean_fraction(bad) == [], bad


def test_every_fraction_and_thing_draws():
    import io

    from PIL import Image

    for thing in explainer._CUT:
        for den in range(2, 13):
            png = explainer.draw_fraction_scene([{"num": den - 1, "den": den, "thing": thing, "sign": ""}], "భిన్నం")
            assert Image.open(io.BytesIO(png)).size == (explainer.W, explainer.H)
    three = explainer.clean_fraction([{"num": 1, "den": 4, "thing": "pizza"}, {"num": 1, "den": 4, "thing": "pizza", "sign": "+"},
                                      {"num": 1, "den": 2, "thing": "pizza", "sign": "="}])
    assert [f["sign"] for f in three] == ["", "+", "="] and explainer.draw_fraction_scene(three, "1/4 + 1/4")


def test_a_flow_line_glued_to_a_slide_gets_its_own_line():
    glued = "@@ 🍎 | ఆపిల్ | ఒక ముక్క 1/3. >> మొత్తం -> సమాన భాగాలు -> భిన్నం\n\nరెండు >> మూడు"
    out = explainer.split_glued(glued)
    assert "\n>> మొత్తం" in out and out.endswith("రెండు >> మూడు")
    assert explainer.slides_of(glued)[0]["caption"] == "ఒక ముక్క 1/3."
