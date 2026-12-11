"""Speed fix 6 (owner 2026-12-10): chat's live search starts beside the planner when the user's words already name
what to search, and the same public search within 15 minutes is answered from memory (search_cache)."""
import json
import threading
import time

import pytest

from app.services import universal_ai_assistant_service as svc
from app.services.search_cache import SearchCache, is_shareable


class _Clock:
    def __init__(self):
        self.now = 1000.0

    def __call__(self):
        return self.now


class _Provider:
    def __init__(self, rows=None, delay=0.0):
        self.calls = []
        self.rows = rows if rows is not None else [{"title": "t", "url": "https://x.example/a", "snippet": "s"}]
        self.delay = delay

    def __call__(self, query, limit):
        self.calls.append((query, limit))
        if self.delay:
            time.sleep(self.delay)
        return list(self.rows)


def test_same_search_is_answered_from_memory_until_it_expires():
    clock, provider = _Clock(), _Provider()
    cache = SearchCache(provider, ttl_s=60, clock=clock)
    first = cache("Gold  rate today", 5)
    again = cache("gold rate today", 5)
    assert first == again and len(provider.calls) == 1 and cache.hits == 1
    again[0]["title"] = "changed"  # a caller changing its copy never changes the kept one
    assert cache("gold rate today", 5)[0]["title"] == "t"
    clock.now += 61
    cache("gold rate today", 5)
    assert len(provider.calls) == 2
    cache("gold rate today", 3)  # a different limit is a different search
    assert len(provider.calls) == 3


@pytest.mark.parametrize("query", ["order 123456789 status", "mail ravi@example.com", "call 98480 22338"])
def test_private_looking_searches_are_never_kept(query):
    provider = _Provider()
    cache = SearchCache(provider)
    assert not is_shareable(query)
    cache(query, 5)
    cache(query, 5)
    assert len(provider.calls) == 2


def test_empty_and_old_copy_answers_are_not_kept():
    empty = _Provider(rows=[])
    cache = SearchCache(empty)
    cache("iphone 18 price", 5)
    cache("iphone 18 price", 5)
    assert len(empty.calls) == 2
    stale_provider = _Provider()
    stale = SearchCache(stale_provider, fresh=lambda: False)
    assert stale("iphone 18 price", 5)  # still answered
    stale("iphone 18 price", 5)
    assert len(stale_provider.calls) == 2


def test_the_same_search_at_the_same_moment_runs_once():
    provider = _Provider(delay=0.3)
    cache = SearchCache(provider)
    out = []
    threads = [threading.Thread(target=lambda: out.append(cache("oppo find x10", 5))) for _ in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert len(provider.calls) == 1 and len(out) == 4 and all(o == out[0] for o in out)


def test_minute_by_minute_searches_are_kept_only_briefly_and_keys_hold_no_words():
    clock, provider = _Clock(), _Provider()
    cache = SearchCache(provider, clock=clock)
    cache("IPL 2026 live score", 5)
    cache("gold rate today", 5)
    clock.now += 120
    cache("IPL 2026 live score", 5)  # older than 90 s: searched again
    cache("gold rate today", 5)  # still within 15 minutes
    assert [q for q, _ in provider.calls] == ["IPL 2026 live score", "gold rate today", "IPL 2026 live score"]
    assert all("gold" not in key[0] for key in cache._items)


def test_waiters_search_at_once_when_the_first_answer_was_not_kept():
    provider = _Provider(delay=0.3)
    cache = SearchCache(provider, fresh=lambda: False)  # every answer is an old stored copy
    started = time.monotonic()
    threads = [threading.Thread(target=lambda: cache("oppo find x10", 5)) for _ in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert len(provider.calls) == 4
    assert time.monotonic() - started < 0.9  # at most two rounds, never one after another


class _Resp:
    def __init__(self, body):
        self._body = body
        self.status_code = 200

    def json(self):
        return self._body

    def raise_for_status(self):
        return None


class _Http:
    """The planner takes `delay` seconds; everything else answers at once."""

    def __init__(self, plan, delay, log):
        self.plan, self.delay, self.log = plan, delay, log

    def post(self, url, *, headers=None, json=None, timeout=None):
        prompt = svc.UniversalAIAssistantService.content_text((json or {}).get("messages", [{}])[0].get("content", ""))
        if "You plan ONE turn of ASKODOX" in prompt:
            self.log.append(("plan-start", time.monotonic()))
            time.sleep(self.delay)
            self.log.append(("plan-end", time.monotonic()))
            text = __import__("json").dumps(self.plan)
        elif "Return ONLY the JSON object" in prompt:
            text = __import__("json").dumps({"reply": "ok", "domain": "GENERAL", "transactional": False,
                                             "action": "chat", "confidence": 0.9, "entities": {}})
        else:
            text = "answer"
        return _Resp({"content": [{"type": "text", "text": text}]})


class _Research:
    def __init__(self, delay, log):
        self.queries, self.delay, self.log = [], delay, log

    def research(self, query, limit=5):
        self.queries.append(query)
        self.log.append(("search-start", time.monotonic()))
        time.sleep(self.delay)
        return {"sources": [{"title": "Oppo Find X10 launch", "url": "https://www.oppo.com/in/x10",
                             "snippet": "price"}]}


def _brain(plan, plan_delay=0.4, search_delay=0.4):
    log = []
    research = _Research(search_delay, log)
    brain = svc.UniversalAIAssistantService(
        delegate=None, api_key="", model="", http_client=_Http(plan, plan_delay, log), research_service=research,
        anthropic_api_key="sk-ant", anthropic_model="claude-haiku-5-5", anthropic_reasoning_model="claude-sonnet-5-5")
    return brain, research, log


def _at(log, name):
    return next(t for n, t in log if n == name)


def test_a_named_product_search_starts_beside_the_planner_and_runs_once():
    brain, research, log = _brain({"search": True, "query": "something else the planner wanted", "level": "simple"})
    brain.decide("Oppo Find X10 price", locale="en")
    assert research.queries == ["Oppo Find X10"]  # the user's named model wins, exactly as before; searched once
    assert _at(log, "search-start") < _at(log, "plan-end")  # the search overlapped the planner


def test_without_a_named_thing_the_planner_still_picks_what_to_search():
    brain, research, log = _brain({"search": True, "query": "gold rate Hyderabad today", "level": "simple"},
                                  search_delay=0)
    brain.decide("what is the gold rate today", locale="en")
    assert research.queries == ["gold rate Hyderabad today"]
    assert _at(log, "search-start") > _at(log, "plan-end")


def test_a_failed_early_search_still_answers(monkeypatch):
    brain, research, _ = _brain({"search": True, "query": "", "level": "simple"}, plan_delay=0, search_delay=0)

    def boom(query, limit=5):
        raise RuntimeError("search down")

    monkeypatch.setattr(research, "research", boom)
    out = brain.decide("Oppo Find X10 price", locale="en")
    assert out is not None
