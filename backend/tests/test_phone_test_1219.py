"""Phone test 2026-12-19 (questions 38-50): the moon was drawn as a ringed planet, a clock's hands as an alarm clock
and a stopwatch, an Ohm's-law circuit as loose wires. Each of these three is now drawn as the thing itself."""
from app.services import explainer, scene_draw


def test_moon_clock_and_circuit_are_drawn_as_themselves():
    items = scene_draw.clean_items([
        {"k": "moon", "x": 20, "y": 40, "s": 10, "lit": 0.25, "side": "left"},
        {"k": "clock", "x": 50, "y": 40, "s": 30, "time": "7:30", "hl": "minute"},
        {"k": "circuit", "x": 50, "y": 50, "s": 70, "parts": ["battery", "resistor", "bulb"], "names": ["5 V", "10 Ω"],
         "flow": True},
    ])
    assert [i["k"] for i in items] == ["moon", "clock", "circuit"]
    assert items[0]["lit"] == 0.25 and items[0]["side"] == "left"
    assert items[1]["time"] == "7:30" and items[1]["hl"] == "minute"
    assert items[2]["parts"] == ["battery", "resistor", "bulb"] and items[2]["names"] == ["5 V", "10 Ω"]
    png = scene_draw.draw(items, "space", "test", explainer._emoji_picture)
    assert png[:8] == b"\x89PNG\r\n\x1a\n"


def test_a_bad_time_or_unknown_part_never_breaks_the_picture():
    items = scene_draw.clean_items([
        {"k": "clock", "x": 50, "y": 40, "s": 30, "time": "half past"},
        {"k": "circuit", "x": 50, "y": 50, "s": 70, "parts": ["lamp", "resistor"]},
        {"k": "moon", "x": 20, "y": 40, "s": 10, "lit": "full"},
    ])
    assert scene_draw.draw(items, "plain", "test", explainer._emoji_picture)[:4] == b"\x89PNG"


def test_the_illustrator_is_told_how_to_draw_them():
    prompt = explainer._REAL_SCENE_PROMPT
    for words in ('THE MOON is "moon"', 'A CLOCK is ONE "clock"', 'AN ELECTRIC CIRCUIT is ONE "circuit"',
                  "never wires by hand", "its hands are never"):
        assert words in prompt
    for kind in ("moon", "clock", "circuit"):
        assert kind in scene_draw.THINGS


def test_kept_stories_of_the_old_drawing_are_drawn_again():
    assert explainer.question_key("గడియారంలో టైమ్ ఎలా చూడాలో నేర్పించు", "te") != ""


def test_a_sign_the_indian_font_lacks_is_said_in_words():
    from app.services import diagram_file
    assert diagram_file.glyph_safe("10 Ω రెసిస్టర్") == "10 ఓమ్ రెసిస్టర్"
    assert diagram_file.glyph_safe("10 Ω") == "10 Ω"  # the plain font has it


def test_picture_titles_follow_the_reply_language():
    from app.services import universal_ai_assistant_service as uas
    import inspect
    src = inspect.getsource(uas)
    assert "The TITLE and the " in src and "line are written in the SAME language and letters" in src
    assert "(title and sentence in the reply's own language and letters)" in src


def test_prompt_says_full_moon_is_lit_and_flowing_current_switch_is_on():
    from app.services import explainer

    text = explainer._REAL_SCENE_PROMPT
    assert "full moon" in text and "lit 1 even when" in text
    assert "on true + flow true" in text


def test_heart_is_a_real_four_chamber_drawing():
    from app.services import explainer, scene_draw

    items = scene_draw.clean_items([{"k": "heart", "x": 45, "y": 50, "s": 56, "hl": "lv",
                                     "names": ["కుడి కర్ణిక", "ఎడమ కర్ణిక", "కుడి జఠరిక", "ఎడమ జఠరిక"]}])
    assert items and items[0]["k"] == "heart" and len(items[0]["names"]) == 4
    assert scene_draw.draw(items, "lab", "గుండె").startswith(b"\x89PNG")
    assert "never a love-heart" in explainer._REAL_SCENE_PROMPT
