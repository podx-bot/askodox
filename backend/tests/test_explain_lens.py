"""Explain-lens chips (owner 2026-12-03): engineer / science + maths / history / PhD / society / simple / real life."""
from __future__ import annotations

from app.services import deep_think, explain_lens as el

STORY = "@@ ⚙️ | Motor | Motor తిరుగుతుంది.\n@@ 🔩 | Gearbox | బలం పెంచుతుంది."
HISTORY = [{"role": "user", "text": "ఎస్కలేటర్ ఎలా పనిచేస్తుంది?"}, {"role": "assistant", "text": STORY}]


def test_every_chip_is_read_back_as_its_own_lens():
    for lens in [lens for lens in el.LENSES if lens.story]:
        for text in lens.chips.values():
            assert el.lens_of(text).key == lens.key, text


def test_a_lens_reanswers_the_previous_story_question():
    text, deep = el.again("ఇంజనీర్ లెవెల్లో చెప్పు", HISTORY)
    assert text.startswith("ఎస్కలేటర్ ఎలా పనిచేస్తుంది?") and "ENGINEER" in text and "'@@'" in text and not deep
    text, deep = el.again("PhD level lo cheppu", HISTORY)
    assert "PhD" in text and deep


def test_a_level_is_given_only_when_asked_after_any_answer():
    """Owner 2026-12-04: no level chips; when the person ASKS for a level, the previous question is told that way,
    whether or not it had pictures."""
    plain = [{"role": "user", "text": "milking machine ela pani chestundi"}, {"role": "assistant", "text": "Vacuum ..."}]
    text, _deep = el.again("ఇంజనీర్ లెవెల్లో చెప్పు", plain)
    assert text.startswith("milking machine") and "ENGINEER" in text
    assert el.again("maths lo help kavali", [{"role": "user", "text": "hi"}, {"role": "assistant", "text": "Hello!"}]) is None
    assert el.again("ఈ రోజు weather ఎలా ఉంది", HISTORY) is None
    assert el.again("ఇంజనీర్ లెవెల్లో చెప్పు", []) is None, "nothing asked before"


def test_previous_question_skips_earlier_lens_asks():
    history = [*HISTORY, {"role": "user", "text": "చరిత్ర చెప్పు"}, {"role": "assistant", "text": STORY}]
    assert deep_think.previous_question(history) == "ఎస్కలేటర్ ఎలా పనిచేస్తుంది?"


ANSWER = [{"role": "user", "text": "Exam lo marks takkuva vachayi, em cheyali?"},
          {"role": "assistant", "text": "Ee 3 pani cheyandi: timetable, revision, sleep."}]


def test_a_named_voice_reanswers_the_previous_question_in_that_voice():
    for ask, who in (("akka laga cheppu", "ELDER SISTER"), ("అక్కలాగా చెప్పు", "ELDER SISTER"),
                     ("teacher la cheppu", "TEACHER"), ("explain like a friend", "FRIEND"),
                     ("ప్రిన్సిపల్ లాగా చెప్పు", "PRINCIPAL"), ("తాతయ్య లాగా చెప్పు", "GRANDPARENT"),
                     ("philosopher la alochinchi cheppu", "PHILOSOPHER"), ("chelli laga cheppu", "YOUNGER")):
        text, deep = el.again(ask, ANSWER)
        assert text.startswith("Exam lo marks") and who in text and not deep, ask
        assert "never claim to be a person" in text


def test_role_words_alone_are_not_a_voice_ask():
    for words in ("naa friend ki gift", "akka pelli ki em konali", "teacher salary entha", "amma ki medicine"):
        assert el.again(words, ANSWER) is None, words


def test_voice_rule_is_in_the_brain_prompts():
    from app.services import universal_ai_assistant_service as svc

    rules = svc.VOICE_BY_NEED_RULES
    # Owner 2026-12-03: automatic by the situation, never a character the person has to ask for.
    assert "automatic" in rules and "never play a character" in rules and "Shift as the talk shifts" in rules
    assert "teacher" in rules and "elder" in rules and "friend" in rules and "thinker" in rules
    assert "never the facts, the safety advice or the honesty" in rules and "never claim to be a human" in rules
    mystery = svc.MYSTERY_REVEAL_RULES
    assert "the hook" in mystery and "the turn" in mystery and "WHY it works" in mystery
    assert "do NOT give the answer" in mystery and "జవాబు చెప్పు" in mystery
    assert "never step-by-step how to do it to someone" in mystery and "name the knot" in mystery
    source = open(svc.__file__, encoding="utf-8").read()
    assert source.count("VOICE_BY_NEED_RULES + MYSTERY_REVEAL_RULES + DIY_PICTURE_STEPS_RULES") == 2  # routing + advice prompts


def test_how_to_and_diy_answers_become_picture_steps():
    from app.services import universal_ai_assistant_service as svc
    from app.services import explainer

    rules = svc.DIY_PICTURE_STEPS_RULES
    for word in ("driving", "cooking", "home repair", "low cost", "What you need", "approx", "3-8 lines",
                 "learner's licence", "switch off the main", "never send them to a video site first"):
        assert word in rules, word
    assert explainer.MAX_SCENES >= 8  # every DIY step gets its own picture
    reply = "\n".join(f"@@ 🔧 | Step {n} | Hold the pipe and turn the nut {n} times." for n in range(1, 9))
    assert len(explainer.slides_of(reply)) == 8
