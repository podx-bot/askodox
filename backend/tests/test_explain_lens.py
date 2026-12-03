"""Explain-lens chips (owner 2026-12-03): engineer / science + maths / history / PhD / society / simple / real life."""
from __future__ import annotations

from app.services import deep_think, explain_lens as el

STORY = "@@ ⚙️ | Motor | Motor తిరుగుతుంది.\n@@ 🔩 | Gearbox | బలం పెంచుతుంది."
HISTORY = [{"role": "user", "text": "ఎస్కలేటర్ ఎలా పనిచేస్తుంది?"}, {"role": "assistant", "text": STORY}]


def test_every_chip_is_read_back_as_its_own_lens():
    for lens in el.LENSES:
        for text in lens.chips.values():
            assert el.lens_of(text).key == lens.key, text


def test_a_lens_reanswers_the_previous_story_question():
    text, deep = el.again("ఇంజనీర్ లెవెల్లో చెప్పు", HISTORY)
    assert text.startswith("ఎస్కలేటర్ ఎలా పనిచేస్తుంది?") and "ENGINEER" in text and "'@@'" in text and not deep
    text, deep = el.again("PhD level lo cheppu", HISTORY)
    assert "PhD" in text and deep


def test_no_lens_without_a_story_just_before():
    plain = [{"role": "user", "text": "hi"}, {"role": "assistant", "text": "Hello!"}]
    assert el.again("maths lo help kavali", plain) is None
    assert el.again("ఈ రోజు weather ఎలా ఉంది", HISTORY) is None


def test_chips_skip_the_lens_just_used_and_follow_the_letters():
    assert el.chips("ఎస్కలేటర్ ఎలా పనిచేస్తుంది", "te")[0] == "ఇంజనీర్ లెవెల్లో చెప్పు"
    assert "ఇంజనీర్ లెవెల్లో చెప్పు" not in el.chips("ఇంజనీర్ లెవెల్లో చెప్పు", "te")
    assert el.chips("how does it work", "en")[0] == "Explain at engineer level"
    assert el.chips("ela panichestundi", "te")[1] == "Science + lekkalatho cheppu"


def test_previous_question_skips_earlier_lens_asks():
    history = [*HISTORY, {"role": "user", "text": "చరిత్ర చెప్పు"}, {"role": "assistant", "text": STORY}]
    assert deep_think.previous_question(history) == "ఎస్కలేటర్ ఎలా పనిచేస్తుంది?"
