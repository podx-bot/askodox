"""Write for another app (owner 2026-12-08): the bubble's spoken words become ONE message to paste / hand over."""
from __future__ import annotations

import json

from app.services.write_for_app import plain, write


def test_plain_cuts_the_command_words_and_finds_who_it_is_for():
    out = plain("రాజుకి రేపు 10 గంటలకు వస్తాను అని రాయి")
    assert out["text"] == "రేపు 10 గంటలకు వస్తాను"
    assert out["to"] == "రాజు"
    assert plain("to Ravi: I will come at 10, write it")["to"] == "Ravi"
    assert plain("मैं कल आऊँगा लिखो")["text"] == "मैं कल आऊँगा"


def test_plain_never_cuts_a_message_without_a_write_word():
    # "అమ్మకు బాగాలేదు" is the message itself, not "write to అమ్మ".
    out = plain("అమ్మకు బాగాలేదు ఇంటికి వస్తున్నా")
    assert out == {"text": "అమ్మకు బాగాలేదు ఇంటికి వస్తున్నా", "to": ""}


def test_model_answer_is_kept_only_in_the_persons_script():
    words = "రాజుకి రేపు 10 గంటలకు వస్తాను అని రాయి"
    good = write(words, lambda _p: json.dumps({"text": "రేపు 10 గంటలకు వస్తాను.", "to": "రాజు"}))
    assert good == {"text": "రేపు 10 గంటలకు వస్తాను.", "to": "రాజు", "source": "ai"}
    # English letters for a Telugu-script ask = not kept; the spoken words win.
    bad = write(words, lambda _p: json.dumps({"text": "I will come tomorrow at 10", "to": "Raju"}))
    assert bad["source"] == "plain" and bad["text"] == "రేపు 10 గంటలకు వస్తాను"


def test_model_failure_or_a_long_speech_falls_back():
    words = "I will come at 10 write it"

    def boom(_p: str) -> str:
        raise RuntimeError("down")

    assert write(words, boom)["text"] == "I will come at 10"
    long = write(words, lambda _p: json.dumps({"text": "x " * 200, "to": ""}))
    assert long["source"] == "plain"
    assert write("", None) == {"text": "", "to": "", "source": "plain"}
