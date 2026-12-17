"""Owner phone test 2026-12-17 night, questions 3-6: numbers drawn exactly, a lone step drawn or left as words, a poster
in the person's own letters."""
import json

from app.services import explainer, poster_file, scene_draw

TWO = "@@ 👀 | Two | Show two eyes.\n@@ 🌸 | Three | Count three flowers."
PAIRS = [{"k": "pic", "icon": "👀", "x": 35, "y": 40, "s": 15}, {"k": "pic", "icon": "👀", "x": 55, "y": 40, "s": 15}]


def test_a_pair_picture_is_one_thing_where_the_number_matters():
    assert explainer.clean_show([{"icon": "👀", "count": 2, "label": "eyes"}])[0]["icon"] == "👁️"
    assert explainer.clean_show([{"icon": "🤲", "count": 2}])[0]["icon"] == "✋"
    assert explainer.clean_show([{"icon": "🧦", "count": 2}]) == []
    assert explainer.clean_show([{"icon": "🌸", "count": 3}])[0]["count"] == 3


def test_a_counting_story_uses_the_exact_numbers_not_the_scene(monkeypatch, tmp_path):
    drawn = []
    monkeypatch.setattr(explainer, "draw_count_scene", lambda show, title: drawn.append((show[0]["icon"], show[0]["count"])) or b"x")
    monkeypatch.setattr(explainer.diagram_file, "store", lambda *a, **k: "0" * 32)
    cards = {"parts": [{"label": "a", "icon": "👁️", "x": 5, "y": 20, "w": 18, "h": 16},
                       {"label": "b", "icon": "🌸", "x": 40, "y": 20, "w": 18, "h": 16}],
             "scenes": [{"focus": [0], "show": [{"icon": "👀", "count": 2}]},
                        {"focus": [1], "show": [{"icon": "🌸", "count": 3}]}]}
    scenes = {"setting": "room", "scenes": [{"items": PAIRS}, {"items": PAIRS}]}
    made = explainer.pictures_for_story(lambda p: json.dumps(cards), str(tmp_path / "a.db"), "http://x/", TWO, "en",
                                        scene_writer=lambda p: json.dumps(scenes))
    assert len(made["pictures"]) == 2 and drawn == [("👁️", 2), ("🌸", 3)]


def test_a_scene_without_numbers_stays_a_real_scene(monkeypatch, tmp_path):
    monkeypatch.setattr(explainer.diagram_file, "store", lambda *a, **k: "0" * 32)
    item = {"items": [{"k": "block", "x": 40, "y": 50, "s": 24}, {"k": "arrow", "from": [52, 50], "to": [80, 50], "label": "10 N"}]}
    made = explainer.pictures_for_story(None or (lambda p: 1 / 0), str(tmp_path / "a.db"), "http://x/",
                                        "@@ ⚖️ | Mass x acceleration | 5 kg x 2 = 10 N pushes the box.", "en",
                                        scene_writer=lambda p: json.dumps({"setting": "lab", "scenes": [item]}))
    assert len(made["pictures"]) == 1  # one line is drawn too
    assert not scene_draw.repeats(scene_draw.clean_items(item["items"])) and scene_draw.repeats(scene_draw.clean_items(PAIRS))


def test_poster_follows_the_letters_of_most_words():
    seen = []

    def writer(prompt):
        seen.append(prompt)
        return "{}"

    said = "సంక్రాంతికి మా tiffin center కి పోస్టర్ చెయ్యి. పేరు Sai tiffin center. ఇడ్లీ ముప్పై, దోశ నలభై"
    poster_file.poster_from_model(writer, said, "")
    poster_file.poster_from_model(writer, "Make a Sankranti poster for Sai tiffin center, idli 30", "")
    poster_file.poster_from_model(writer, "पोस्टर बनाओ, दुकान का नाम शर्मा", "")
    assert "LANGUAGE: Telugu" in seen[0] and "LANGUAGE:" not in seen[1] and "LANGUAGE: Hindi" in seen[2]


def test_numbers_show_one_kind_of_thing(monkeypatch, tmp_path):
    """Real-model run: "five" = a hand + a flower, "three leaves" = 3 pictures of two leaves."""
    drawn = []
    monkeypatch.setattr(explainer, "draw_count_scene", lambda show, title: drawn.append([(g["icon"], g["count"]) for g in show]) or b"x")
    monkeypatch.setattr(explainer.diagram_file, "store", lambda *a, **k: "0" * 32)
    part = {"label": "a", "icon": "🌸", "x": 5, "y": 20, "w": 18, "h": 16}
    cards = {"parts": [part, {**part, "label": "b", "x": 40}], "scenes": [
        {"focus": [0], "show": [{"icon": "🍃", "count": 3}]}, {"focus": [0], "show": [{"icon": "🌸", "count": 4}]},
        {"focus": [0], "show": [{"icon": "✋", "count": 1}, {"icon": "🌸", "count": 1, "sign": "+"}]}]}
    story = "@@ 🍃 | Three | Three leaves.\n@@ 🌸 | Four | Four flowers.\n@@ ✋ | Five | Five fingers."
    explainer.pictures_for_story(lambda p: json.dumps(cards), str(tmp_path / "a.db"), "http://x/", story, "en",
                                 scene_writer=lambda p: "{}")
    assert drawn == [[("🍁", 3)], [("🌸", 4)], [("✋", 1)]]


def test_a_hand_is_only_five_and_a_book_stack_is_one_book():
    """Real-model run 2026-12-17: "seven fingers" was drawn as one ✋, "four books" as four 📚 stacks."""
    assert "✋ is only for five" in explainer._SCENE_PROMPT and "☝️" in explainer._SCENE_PROMPT
    assert explainer.clean_show([{"icon": "📚", "count": 4, "label": "books"}])[0]["icon"] == "📕"


def test_one_group_shows_the_number_the_sentence_says():
    """Real-model run 2026-12-17: "two hands" came as ONE 🙌 (drawn as one ✋)."""
    show = explainer.clean_show
    assert show([{"icon": "🙌", "count": 1, "label": "hands"}], 2)[0] == {"icon": "✋", "count": 2, "label": "hands", "sign": ""}
    assert show([{"icon": "✋", "count": 1, "label": "fingers"}], 5)[0]["count"] == 1  # one hand = five fingers
    assert show([{"icon": "✋", "count": 2}], 10)[0] == {"icon": "✋", "count": 2, "label": "", "sign": "", "shown": 10}
    assert show([{"icon": "✋", "count": 1, "label": "fingers"}], 7) == []  # never one hand for seven
    assert show([{"icon": "🌸", "count": 2}], 3)[0]["count"] == 3
    assert show([{"icon": "👀", "count": 2}], 2)[0] == {"icon": "👁️", "count": 2, "label": "", "sign": ""}
    assert show([{"icon": "🍎", "count": 5}, {"icon": "🍎", "count": 2, "sign": "-"}], 3)[1]["count"] == 2  # sums untouched
    assert show([{"icon": "🌸", "count": 2}])[0]["count"] == 2  # no number: as drawn


def test_teach_with_pictures_is_a_picture_story_choice():
    from app.services import ai_choice

    assert "TEACH or explain WITH pictures" in ai_choice.prompt_block()


def test_a_sum_of_one_kind_stays_whole(monkeypatch, tmp_path):
    """Real-model run 2026-12-17: "2 + 3 = all together 5" drew only the first 2 apples."""
    drawn = []
    monkeypatch.setattr(explainer, "draw_count_scene", lambda show, title: drawn.append([(g["icon"], g["count"]) for g in show]) or b"x")
    monkeypatch.setattr(explainer.diagram_file, "store", lambda *a, **k: "0" * 32)
    part = {"label": "a", "icon": "🍎", "x": 5, "y": 20, "w": 18, "h": 16}
    cards = {"parts": [part, {**part, "label": "b", "x": 40}], "scenes": [
        {"focus": [0], "show": [{"icon": "🍎", "count": 2}]}, {"focus": [0], "show": [{"icon": "🍎", "count": 3}]},
        {"focus": [0], "show": [{"icon": "🍎", "count": 2}, {"icon": "🍎", "count": 3, "sign": "+"}]}]}
    story = "@@ 🍎 | Two | Two apples.\n@@ 🍎 | Three | Three more.\n@@ 🧮 | Together | All together five."
    explainer.pictures_for_story(lambda p: json.dumps(cards), str(tmp_path / "a.db"), "http://x/", story, "en",
                                 scene_writer=lambda p: "{}")
    assert drawn == [[("🍎", 2)], [("🍎", 3)], [("🍎", 2), ("🍎", 3)]]
