"""Owner phone test 2026-12-18 (second batch): reminder date, times table pictures, wordy emoji."""
from datetime import datetime, timezone

from app.services import explainer, skill_engine


def test_the_skill_prompt_carries_today_in_india():
    now = datetime(2026, 12, 18, 8, 0, tzinfo=timezone.utc)  # 13:30 IST
    prompt = skill_engine._draft_prompt("రేపు ఉదయం 7 కి గుర్తు చెయ్యి", "", "te", [], now=now)
    assert "2026-12-18 (Friday) 13:30" in prompt


def test_a_reminder_set_in_the_past_is_refused(tmp_path):
    now = datetime(2026, 12, 18, 8, 0, tzinfo=timezone.utc)
    eng = skill_engine.SkillEngine(str(tmp_path / "db.sqlite"), clock=lambda: now)

    def writer(prompt, day):
        return ('{"type": "recipe", "title_te": "కరెంట్ బిల్ గుర్తు", "title_en": "Current bill reminder", '
                '"trigger": {"kind": "once", "date": "%s", "at": "07:00"}, '
                '"steps": [{"block": "notify", "text_te": "కరెంట్ బిల్ కట్టండి", "text_en": "Pay the current bill"}]}' % day)

    try:
        eng.draft("u1", "రేపు 7 కి గుర్తు చెయ్యి", lambda p: writer(p, "2025-01-01"))
        raise AssertionError("a past reminder was accepted")
    except skill_engine.SkillError as error:
        assert error.code == "past_time"
    made = eng.draft("u1", "రేపు 7 కి గుర్తు చెయ్యి", lambda p: writer(p, "2026-12-19"))
    assert any("2026-12-19 07:00" in line for line in made["lines"])


def test_a_times_sentence_is_found_and_drawn_as_rows():
    assert explainer.product_said("రెండు చేతుల వేళ్లు చూపించి 7 × 3 అంటే 21 అని చూపించండి.") == (7, 3)
    assert explainer.product_said("7 x 6 = 42 అని అడిగితే") == (7, 6)
    assert explainer.product_said("12 × 12 = 144") is None  # too many to draw
    assert explainer.product_said("7, 14, 21, 28") is None
    png = explainer.draw_times_scene(7, 3, "ఏడో ఎక్కం")
    assert png[:8] == b"\x89PNG\r\n\x1a\n"


def test_a_picture_with_english_words_inside_is_swapped():
    assert explainer.WORDY_EMOJI["📅"] == "🗓"
    assert explainer.WORDY_EMOJI["🆓"] == ""


def test_a_step_with_its_values_inside_params_is_read():
    step = skill_engine.clean_step({"block": "notify", "params": {"text_te": "కరెంట్ బిల్లు కట్టండి",
                                                                    "text_en": "Pay the bill"}}, frozenset())
    assert step == {"block": "notify", "text_te": "కరెంట్ బిల్లు కట్టండి", "text_en": "Pay the bill"}
