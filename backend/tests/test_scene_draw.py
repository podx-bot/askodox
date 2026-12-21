"""Owner 2026-12-16 on a rainbow lesson: show the experiment itself, not three cards joined by lines."""
import io
import json

from PIL import Image

from app.services import explainer, scene_draw

STORY = ("@@ 🥣 | నీళ్ళు | గిన్నెలో నీళ్ళు పోయండి.\n"
         "@@ 🌈 | రంగులు | అద్దం మీద పడిన ఎండ గోడ మీద ఏడు రంగులుగా విడిపోతుంది.")
BOWL = {"k": "bowl", "x": 46, "y": 50, "s": 36, "fill": .75, "label": "నీళ్ళు"}
SCENES = {"setting": "room", "scenes": [
    {"items": [{"k": "table", "x": 45, "y": 64, "s": 60, "h": 16}, BOWL]},
    {"items": [BOWL, {"k": "mirror", "x": 52, "y": 44, "s": 6, "h": 20, "tilt": 35}, {"k": "sun", "x": 12, "y": 20, "s": 16},
               {"k": "ray", "points": [[18, 24], [40, 44], [51, 45]]},
               {"k": "split", "from": [51, 45], "to": [86, 24], "spread": 16, "label": "ఏడు రంగులు"}]}]}
CARDS = {"parts": [{"label": "A", "x": 5, "y": 30, "w": 20, "h": 16}], "scenes": [{}, {}]}


def test_every_kind_draws_at_any_size():
    for kind in scene_draw.THINGS:
        for size in (2, 14, 100):
            items = scene_draw.clean_items([{"k": kind, "x": 50, "y": 40, "s": size, "tilt": 20, "label": "పేరు"}])
            assert Image.open(io.BytesIO(scene_draw.draw(items, "lab", "T"))).size == (1080, 810), kind
    lines = scene_draw.clean_items([{"k": k, "x": 50, "y": 40, "s": 30, "from": [10, 20], "to": [80, 60], "dash": True}
                                    for k in scene_draw.LINES])
    assert len(lines) == len(scene_draw.LINES)
    for setting in (*scene_draw.SETTINGS, "unknown"):
        scene_draw.draw(lines, setting, "T")


def test_bad_rows_are_dropped_never_drawn():
    assert scene_draw.clean_items([{"k": "virus.exe", "x": 1, "y": 1}, {"k": "sun"}, {"k": "ray", "from": [1, 1]}, "x", None,
                                   {"k": "sun", "x": "nan", "y": 5}, {"k": "pic", "icon": "abc", "x": 5, "y": 5}]) == []
    assert scene_draw.clean_items("no") == []
    assert not scene_draw.worth_drawing(scene_draw.clean_items([{"k": "sun", "x": 5, "y": 5}]))


def test_the_split_shows_all_seven_colours_red_on_top():
    items = scene_draw.clean_items([{"k": "split", "from": [10, 40], "to": [90, 40], "spread": 40}])
    image = Image.open(io.BytesIO(scene_draw.draw(items, "plain", "T"))).convert("RGB")
    column = [image.getpixel((950, y)) for y in range(120, 800)]
    seen = [c for c in scene_draw.SEVEN if c in column]
    assert seen == scene_draw.SEVEN
    assert column.index(scene_draw.SEVEN[0]) < column.index(scene_draw.SEVEN[-1])


def test_a_story_gets_real_scenes_in_one_call(tmp_path):
    asked = []

    def writer(prompt):
        asked.append(prompt)
        return json.dumps(SCENES)
    made = explainer.pictures_for_story(writer, str(tmp_path / "a.db"), "https://x.test", STORY, "te")
    assert len(made["pictures"]) == 2 and len(asked) == 1
    assert "mirror" in asked[0] and "గిన్నెలో" in asked[0] and "%(" not in asked[0]


def test_no_real_scene_falls_back_to_the_cards(tmp_path):
    def writer(prompt):
        return "sorry" if "illustrator" in prompt else json.dumps(CARDS)
    assert len(explainer.pictures_for_story(writer, str(tmp_path / "a.db"), "https://x.test", STORY, "te")["pictures"]) == 2
    half = {"setting": "room", "scenes": [SCENES["scenes"][0], {"items": []}]}
    assert len(explainer.pictures_for_story(lambda p: json.dumps(half if "illustrator" in p else CARDS), str(tmp_path / "b.db"),
                                            "https://x.test", STORY, "te")["pictures"]) == 2


def test_a_glued_flow_line_gets_its_own_line():
    from app.services.answer_card import tidy_layout
    assert tidy_layout("దూరంగా వెళ్తుంది. >> ఇంజిన్ -> వేగం") == "దూరంగా వెళ్తుంది.\n>> ఇంజిన్ -> వేగం"
    assert tidy_layout("5 >> 3") == "5 >> 3"
