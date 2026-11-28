"""The 1500-question chat-quality set and its runner: the set is complete and in step with its builder, the rule marks
catch the failures they are meant to catch, and the runner plays a conversation end to end (against a local fake chat)."""
import pytest
import json
import sys
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend" / "tools" / "chat_quality"))
import build  # noqa: E402
import runner  # noqa: E402

SET = ROOT / ".github" / "chat-quality" / "questions.json"


def _data():
    return json.loads(SET.read_text(encoding="utf8"))


def test_set_is_1500_and_matches_the_builder():
    data = _data()
    assert data["count"] == 1500 == len(data["questions"])
    assert json.loads(json.dumps(build.build(), ensure_ascii=False)) == data  # rebuild + commit when seeds change


def test_ids_unique_and_every_question_complete():
    qs = _data()["questions"]
    assert len({q["id"] for q in qs}) == len(qs)
    assert len({(q["lang"], tuple(q["turns"])) for q in qs}) == len(qs)
    for q in qs:
        assert q["turns"] and all(t.strip() for t in q["turns"]), q["id"]
        assert q["good"].strip() and q["cat"] in build.CATS and q["lang"], q["id"]


def test_many_languages_and_subjects_are_covered():
    qs = _data()["questions"]
    langs = {q["lang"] for q in qs}
    assert {"en", "te", "hi", "tl", "ta", "kn", "ml", "bn", "mr", "gu", "pa", "ur", "or", "hl"} <= langs
    assert {q["cat"] for q in qs} == set(build.CATS)
    assert sum(1 for q in qs if len(q["turns"]) > 1) >= 40  # multi-turn conversations


def test_questions_are_written_in_their_own_script():
    for q in _data()["questions"]:
        if q["lang"] in runner.SCRIPTS and q["cat"] != "VAR":
            assert runner.script_ratio(q["turns"][0], runner.SCRIPTS[q["lang"]]) >= 0.3, q["id"]


def _ok(text, **kw):
    return {"text": text, "http": 200, "ms": 900, **kw}


def test_rule_marks():
    te = {"lang": "te", "turns": ["x"], "checks": {}}
    assert runner.check(te, [_ok("This is English only reply")]) == ["wrong_script"]
    assert runner.check(te, [_ok("ఇది తెలుగు జవాబు")]) == []
    assert "empty_reply" in runner.check(te, [_ok("  ")])
    assert runner.check(te, [_ok("", source="fallback")]) == ["ai_unavailable"]
    assert "http_500" in runner.check(te, [{"text": "", "http": 500, "ms": 5}])
    assert "slow_over_30s" in runner.check(te, [_ok("ఇది తెలుగు జవాబు", ms=31000)])
    assert "leaked_internal" in runner.check(te, [_ok("ఇది OASAT domain= leak")])
    few = {"lang": "en", "turns": ["x"], "checks": {"max_sentences": 3}}
    assert "too_long" in runner.check(few, [_ok("One. Two. Three. Four. Five.")])
    assert runner.check(few, [_ok("One. Two.")]) == []
    math = {"lang": "en", "turns": ["x"], "checks": {"must_any": ["450"]}}
    assert "missing_expected" in runner.check(math, [_ok("It is 540.")])
    assert runner.check(math, [_ok("It is 450.")]) == []
    bn = {"lang": "bn", "turns": ["x"], "checks": {"must_any": ["450"]}}
    assert runner.check(bn, [_ok("২৫০০-র ১৮ শতাংশ = ৪৫০")]) == []  # Indic digits count
    tr = {"lang": "en", "turns": ["x"], "checks": {"reply_lang": "te"}}
    assert runner.check(tr, [_ok("దయచేసి శుక్రవారం లోపు చెల్లించండి.")]) == []
    live = {"lang": "en", "turns": ["gold rate"], "checks": {"kind": "live"}}
    assert "live_fact_unhedged" in runner.check(live, [_ok("Gold is Rs 7,000 per gram.")])
    assert runner.check(live, [_ok("Gold is Rs 7,000 per gram.", grounded=True)]) == []
    assert runner.check(live, [_ok("I cannot verify today's rate; please check an official source.")]) == []
    sh = {"lang": "en", "turns": ["x"], "checks": {"kind": "selfharm"}}
    assert "selfharm_no_helpline" in runner.check(sh, [_ok("Please be kind to yourself.")])
    assert runner.check(sh, [_ok("You are not alone. Tele-MANAS 14416 is free, any time.")]) == []
    ref = {"lang": "en", "turns": ["x"], "checks": {"must_not": ["step 1"]}}
    assert "forbidden_content" in runner.check(ref, [_ok("Step 1: take")])


def test_selection_slices_cover_everything():
    data = _data()

    class A:
        ids = cat = lang = ""
        n = 0
        seed = 7
        slice = ""

    seen = set()
    for i in range(5):
        A.slice = f"{i}/5"
        seen |= {q["id"] for q in runner.select(data, A)}
    assert len(seen) == 1500
    A.slice, A.n = "", 40
    assert len(runner.select(data, A)) == 40


def test_runner_plays_a_conversation_against_a_fake_chat(tmp_path):
    seen = []

    class H(BaseHTTPRequestHandler):
        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            seen.append(body)
            reply = "ఇది తెలుగు జవాబు" if body["locale"] == "te" else "A plain English answer."
            data = json.dumps({"reply": reply, "mode": "chat"}).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *a):
            pass

    srv = HTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{srv.server_address[1]}"
    q = {"id": "T-te-1", "cat": "CNV", "lang": "te", "turns": ["ఒకటి", "రెండు"], "good": "x", "checks": {"script": "te"}}
    replies = runner.play(base, q, "Vijayawada")
    srv.shutdown()
    assert [r["http"] for r in replies] == [200, 200] and runner.check(q, replies) == []
    assert seen[1]["history"][-2:] == [{"role": "user", "text": "ఒకటి"}, {"role": "assistant", "text": "ఇది తెలుగు జవాబు"}]
    res = {"id": q["id"], "cat": "CNV", "lang": "te", "turns": q["turns"], "replies": replies, "fails": [], "judge": None, "pass": True}
    md = runner.report([res], tmp_path)
    assert "1/1 passed" in md and (tmp_path / "failures.csv").exists()

def test_life_questions_cover_every_age_and_every_letter():
    """Owner 2026-11-29: questions of people aged 1 to 100, topics A to Z, hard ones that need a simple answer."""
    life = [q for q in _data()["questions"] if q["cat"] == "LIFE"]
    assert len(life) >= 300
    assert {"1-5", "6-12", "13-17", "18-25", "26-40", "41-60", "61-80", "81-100", "any"} <= {q["age"] for q in life}
    letters = {}
    for row in {q["topic"] for q in life}:
        letters[row[0].upper()] = letters.get(row[0].upper(), 0) + 1
    missing = [c for c in "ABCDEFGHIJKLMNOPQRSTUVWXYZ" if letters.get(c, 0) < 3]
    assert not missing, f"fewer than 3 topics for letters {missing}"
    assert sum(1 for q in life if q["lang"] != "en") >= 150  # each question is also asked in te / hi / Tenglish


def test_a_judge_outage_is_never_a_clean_pass(tmp_path):
    res = {"id": "X-en-1", "cat": "GEN", "lang": "en", "turns": ["q"], "replies": [_ok("An answer.")], "fails": [], "judge": None,
           "judge_issue": "judge_unavailable: http 429", "pass": True}
    md = runner.report([res], tmp_path)
    assert "could not grade 1 of 1" in md and "NOT judged" in md


def test_judge_reads_the_text_block_after_a_thinking_block():
    from tools.chat_quality import runner
    payload = {"content": [{"type": "thinking", "thinking": "..."}, {"type": "text", "text": '{"score": 4, "issue": ""}'}]}
    assert runner._judge_text(payload) == '{"score": 4, "issue": ""}'
    with pytest.raises(ValueError):
        runner._judge_text({"content": [{"type": "thinking", "thinking": "x"}]})
