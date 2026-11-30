"""Answers library (owner 2026-11-30): one answer for everyone is kept and given again with no AI cost."""

import os
import tempfile

from app.services import answer_library as al


def test_only_general_fresh_questions_are_kept():
    assert al.eligible("photosynthesis అంటే ఏంటి", [], [], False)
    assert not al.eligible("నా షాప్ లో ఈ రోజు అమ్మకాలు ఎంత", [], [], False), "personal"
    assert not al.eligible("what is my balance", [], [], False), "personal"
    assert not al.eligible("gold rate today", [], [], True), "live"
    assert not al.eligible("photosynthesis అంటే ఏంటి", [{"role": "user", "text": "x"}], [], False), "ongoing chat"
    assert not al.eligible("photosynthesis అంటే ఏంటి", [], ["seller_mode"], False), "shop side"


def test_results_actions_and_flags_are_never_kept():
    base = {"reply": "answer", "domain": "GENERAL", "transactional": False, "mode": "chat"}
    assert al.keepable(base)
    for extra in ({"transactional": True}, {"search_ready": True}, {"app_action": {"key": "x"}},
                  {"grounding": {"sources": []}}, {"honesty": ["x"]}, {"mode": "commerce"}, {"reply": " "}):
        assert not al.keepable({**base, **extra}), extra


def test_same_words_same_language_reused_and_reported_ones_forgotten():
    lib = al.AnswerLibrary(os.path.join(tempfile.mkdtemp(), "lib.db"))
    k = al.key("Photosynthesis అంటే ఏంటి?", "te", ["answer_card"])
    assert k == al.key("photosynthesis   అంటే ఏంటి", "te", ["answer_card"])
    assert k != al.key("photosynthesis అంటే ఏంటి", "en", ["answer_card"])
    lib.save(k, "photosynthesis అంటే ఏంటి", "te", {"reply": "మొక్కలు...", "domain": "GENERAL", "transactional": False,
                                                    "app_action": {"x": 1}})
    got = lib.get(k)
    assert got["reply"] == "మొక్కలు..." and "app_action" not in got
    assert lib.forget("Photosynthesis అంటే ఏంటి?") == 1
    assert lib.get(k) is None
