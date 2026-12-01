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


# ---- meaning-match (owner 2026-12-01) ----
from app.services import answer_library as _al


def _lib(tmp_path):
    return _al.AnswerLibrary(str(tmp_path / "m.db"))


def test_same_question_other_words_reuses(tmp_path):
    lib = _lib(tmp_path)
    caps = ["answer_card"]
    lib.save(_al.key("what is photosynthesis in plants", "en", caps), "what is photosynthesis in plants", "en",
             {"reply": "Plants make food from light.", "mode": "chat"}, caps)
    got = lib.similar("explain photosynthesis plants please", "en", caps)
    assert got and got["reply"] == "Plants make food from light."
    assert lib.similar("photosynthesis plants", "te", caps) is None  # other language
    assert lib.similar("photosynthesis plants", "en", []) is None  # other shape


def test_telugu_filler_words_ignored(tmp_path):
    lib = _lib(tmp_path)
    lib.save("k1", "వేదాలు ఎన్ని ఉన్నాయి", "te", {"reply": "నాలుగు"})
    assert lib.similar("వేదాలు ఎన్ని ఉన్నాయి చెప్పండి", "te", ())["reply"] == "నాలుగు"


def test_negation_number_and_question_word_block_reuse(tmp_path):
    lib = _lib(tmp_path)
    lib.save("k1", "is paracetamol safe in pregnancy", "en", {"reply": "x"})
    assert lib.similar("is paracetamol not safe in pregnancy", "en", ()) is None
    lib.save("k2", "world war 2 start year", "en", {"reply": "1939"})
    assert lib.similar("world war 1 start year", "en", ()) is None
    lib.save("k3", "who invented the telephone", "en", {"reply": "Bell"})
    assert lib.similar("when invented the telephone", "en", ()) is None


def test_one_word_questions_never_guess(tmp_path):
    lib = _lib(tmp_path)
    lib.save("k1", "what is gravity", "en", {"reply": "x"})
    assert lib.similar("gravity", "en", ()) is None


def test_forget_also_drops_same_meaning_rows(tmp_path):
    lib = _lib(tmp_path)
    lib.save("k1", "what is photosynthesis in plants", "en", {"reply": "x"})
    assert lib.forget("photosynthesis in plants explain") == 1
    assert lib.similar("photosynthesis plants", "en", ()) is None
