"""Owner 2026-11-14: the chat decides itself whether to search, WHAT to search (the real subject from the whole
conversation / screenshot, in English) and how hard the question is (simple -> Haiku, medium -> Sonnet,
hard -> Opus). The old word lists stay only as a backup."""
import pytest

import json

from app.services import universal_ai_assistant_service as svc


@pytest.fixture(autouse=True)
def _old_auto_strong_model(monkeypatch):
    """These tests cover the old automatic Sonnet choice (ASKODOX_AUTO_STRONG_MODEL=yes); the Haiku-only default
    (owner 2026-12-02) is covered in test_haiku_first.py."""
    monkeypatch.setenv("ASKODOX_AUTO_STRONG_MODEL", "yes")



class _Resp:
    def __init__(self, body, status=200):
        self._body, self.status_code = body, status

    def json(self):
        return self._body

    def raise_for_status(self):
        if self.status_code >= 400:
            raise RuntimeError(self.status_code)


class _Http:
    def __init__(self, plan):
        self.plan = plan
        self.models = []

    def post(self, url, *, headers=None, json=None, timeout=None):
        prompt = svc.UniversalAIAssistantService.content_text((json or {}).get("messages", [{}])[0].get("content", ""))
        self.models.append(((json or {}).get("model"), "plan" if "You plan ONE turn of ASKODOX" in prompt else "answer"))
        if "You plan ONE turn of ASKODOX" in prompt:
            text = __import__("json").dumps(self.plan)
        elif "Return ONLY the JSON object" in prompt:
            text = __import__("json").dumps({"reply": "ok", "domain": "GENERAL", "transactional": False,
                                             "action": "chat", "confidence": 0.9, "entities": {}})
        else:
            text = "answer"
        return _Resp({"content": [{"type": "text", "text": text}]})


class _Research:
    def __init__(self):
        self.queries = []

    def research(self, query, limit=5):
        self.queries.append(query)
        return {"sources": [{"title": "PIB: cab aggregator guidelines", "url": "https://pib.gov.in/x",
                             "snippet": "minimum fleet reduced to 5"}]}


def _brain(plan):
    research = _Research()
    brain = svc.UniversalAIAssistantService(
        delegate=None, api_key="", model="", http_client=_Http(plan), research_service=research,
        anthropic_api_key="sk-ant", anthropic_model="claude-haiku-5-5", anthropic_reasoning_model="claude-sonnet-5-5")
    return brain, research


def test_the_planner_searches_the_real_subject_not_the_users_words():
    brain, research = _brain({"search": True, "query": "India cab aggregator minimum 5 cars licence rule official",
                              "level": "medium"})
    # Telugu "is it official? check and tell me" -- no search word the old list knew, no product name.
    brain.decide("ఇది అధికారికంగా వచ్చిందా రాలేదా ఏంటో అనేది ఒకసారి మీరు చెక్ చేసుకుని చెప్పవచ్చు కదా.",
                 history=[{"role": "user", "text": "5 కార్లుంటే చాలు క్యాబ్ వ్యాపారానికి"}], locale="te")
    assert research.queries == ["India cab aggregator minimum 5 cars licence rule official"]


def test_level_picks_who_writes():
    """The small model reads; a real question is written by the reasoning model (owner 2027-01-02)."""
    for level, models in (("simple", ["claude-haiku-5-5"]), ("medium", ["claude-haiku-5-5", "claude-sonnet-5-5"]),
                          ("hard", ["claude-haiku-5-5", "claude-sonnet-5-5"])):
        brain, _ = _brain({"search": False, "query": "", "level": level})
        brain.decide("razorpay ఎందుకు ఓపెన్ అవ్వట్లేదు", locale="te")
        assert [m for m, kind in brain.http.models if kind == "answer"] == models, (level, brain.http.models)


def test_a_searched_question_is_read_once_and_the_writer_gets_the_evidence():
    brain, research = _brain({"search": True, "query": "GST on health insurance premium India", "level": "medium"})
    asked = []
    post = brain.http.post
    brain.http.post = lambda url, **kw: (asked.append(svc.UniversalAIAssistantService.content_text(kw["json"]["messages"][0]["content"])), post(url, **kw))[1]
    brain.decide("ఆరోగ్య బీమా మీద పన్ను ఎంత", locale="te")
    assert research.queries == ["GST on health insurance premium India"]
    assert sum("Return ONLY the JSON object" in p for p in asked) == 1
    assert ["minimum fleet reduced to 5" in p for p in asked if "BEFORE YOU WRITE, check" in p] == [True]


def test_no_search_when_the_planner_says_so_and_no_old_word_matches():
    brain, research = _brain({"search": False, "query": "", "level": "simple"})
    brain.decide("hi", locale="en")
    assert research.queries == []


def test_planner_failure_falls_back_to_the_old_lists(monkeypatch):
    brain, research = _brain({})
    monkeypatch.setattr(brain, "_plan", lambda message, history: {})
    brain.decide("search Oppo Find X10 price", locale="en")
    assert research.queries, "the old search words still trigger a lookup"


def test_small_talk_skips_the_planner_call():
    """Owner 2026-11-19: no planning step for a plain greeting / thanks / ok -- one model call fewer."""
    for text in ("hi", "Hello!", "థాంక్స్ 🙏", "సరే", "ok.", "नमस्ते", "Good morning"):
        assert svc.is_small_talk(text), text
    for text in ("hi need a plumber", "ok book it for tomorrow", "రేపు 5 కేజీ బియ్యం", "price of iphone", ""):
        assert not svc.is_small_talk(text), text
    brain, research = _brain({"search": True, "query": "should not be used", "level": "hard"})
    assert brain._plan("thank you", []) == {"search": False, "query": "", "level": "simple"}
    assert brain.http.models == [] and research.queries == []
