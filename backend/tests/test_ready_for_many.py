"""Owner 2026-12-28: "do not raise the server now; keep it ready, when the people really come it opens by itself".

serve.py decides when, shared_memory.py keeps what every process must know. Nothing here sleeps for real minutes."""
from __future__ import annotations

import asyncio
import json
import os
import subprocess
import sys

import pytest

import serve
from app.services import shared_memory


def _walk(plan: serve.Plan, minutes: float, strains, running: int, start: float = 1000.0) -> list:
    out, at = [], start
    while at < start + minutes * 60:
        wish = plan.next(at, list(strains), running)
        if wish:
            out.append((at - start, wish))
        at += serve.LOOK_EVERY
    return out


def test_one_process_stays_alone_while_it_is_not_full():
    assert _walk(serve.Plan(3), 60, [0.7], 1) == []


def test_half_a_minute_at_the_limit_opens_one_more_and_never_too_many():
    first = _walk(serve.Plan(3), 1, [1.3], 1)
    assert first and first[0] == (serve.BUSY_FOR, "open")
    assert _walk(serve.Plan(3), 5, [1.2, 1.1, 1.4], 3) == []  # three is the most
    assert _walk(serve.Plan(1), 5, [2.0], 1) == []  # switched off by the setting
    assert _walk(serve.Plan(3), 5, [1.3, 0.2], 2) == []  # one of them still has room


def test_a_short_rush_opens_nothing():
    plan = serve.Plan(3)
    for at in range(0, 25, 5):
        assert plan.next(1000 + at, [2.0], 1) == ""
    assert plan.next(1030, [0.3], 1) == "" and plan.next(1035, [2.0], 1) == ""


def test_a_quarter_of_an_hour_calm_closes_the_extra_one():
    got = _walk(serve.Plan(3), 16, [0.1, 0.1], 2)
    assert got[0] == (serve.CALM_FOR, "close")
    assert _walk(serve.Plan(3), 60, [0.3, 0.3], 2) == []  # one alone would be more than 40% full again
    assert _walk(serve.Plan(3), 60, [0.0], 1) == []  # the first one never closes


def test_no_decision_while_one_is_silent():
    assert _walk(serve.Plan(3), 5, [1.5], 2) == []


def test_strain_is_the_tightest_of_the_three():
    assert serve.strain(cpu=0.75, late_s=0, hands=0) == 1.0
    assert serve.strain(cpu=0.1, late_s=0.5, hands=0) == 2.0
    assert serve.strain(cpu=0.1, late_s=0, hands=1.0) > 1.0


def test_the_most_processes_never_passes_the_machine(monkeypatch):
    monkeypatch.setattr(os, "sched_getaffinity", lambda _: {0, 1}, raising=False)
    assert serve.most_processes() == 2
    monkeypatch.setenv("ASKODOX_PROCESSES_MAX", "1")
    assert serve.most_processes() == 1
    monkeypatch.setenv("ASKODOX_PROCESSES_MAX", "many")
    assert serve.most_processes() == 2


@pytest.fixture(params=["alone", "together"])
def memory(request, tmp_path, monkeypatch):
    if request.param == "together":
        monkeypatch.setenv(shared_memory.ENV_DIR, str(tmp_path))
    else:
        monkeypatch.delenv(shared_memory.ENV_DIR, raising=False)
    shared_memory.shared().clear()
    yield shared_memory.shared()
    monkeypatch.undo()
    shared_memory.shared().clear()


def test_counts_and_kept_words_mean_the_same_alone_and_together(memory, monkeypatch):
    now = [5000.0]
    monkeypatch.setattr(shared_memory.time, "time", lambda: now[0])
    assert [memory.count("b", "a", 60, limit=2) for _ in range(3)] == [(1, False), (2, False), (2, True)]
    assert memory.count("b", "other", 60, limit=2) == (1, False)
    assert memory.count("b", "a", 60, limit=2, add=False) == (2, True)
    assert memory.counts("b", 60) == {"a": 2, "other": 1}
    now[0] += 61
    assert memory.count("b", "a", 60, limit=2) == (1, False)  # the window moved on
    memory.put("k", "x", {"n": 1}, 10)
    assert memory.get("k", "x") == {"n": 1} and memory.items("k") == [("x", {"n": 1})]
    assert memory.change("k", "x", lambda old: {"n": old["n"] + 1}, 10) == {"n": 2}
    now[0] += 11
    assert memory.get("k", "x") is None and memory.pop("k", "x") is None
    memory.put("k", "once", 7, 10)
    assert memory.pop("k", "once") == 7 and memory.pop("k", "once") is None
    now[0] += 3600
    memory.count("b", "new", 60)
    if isinstance(memory, shared_memory._Here):
        assert set(memory._hits) == {("b", "new")} and not memory._kept  # nothing old stays in memory
    else:
        assert memory.conn.execute("SELECT COUNT(*) FROM hits").fetchone()[0] == 1


def test_two_processes_count_together(tmp_path, monkeypatch):
    """The other process is a real one: it uses up the limit, this one is refused."""
    monkeypatch.setenv(shared_memory.ENV_DIR, str(tmp_path))
    code = ("from app.services import rate_limit, staff_sessions, provider_health\n"
            "import json\n"
            "for _ in range(5): rate_limit.check_key('anna', 'talk', limit=5)\n"
            "provider_health.record('serper', status_code=402)\n"
            "print(json.dumps(staff_sessions.handoff_code(7)))\n")
    done = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, timeout=60,
                          cwd=os.path.dirname(os.path.dirname(os.path.abspath(__file__))), env={**os.environ})
    assert done.returncode == 0, done.stderr
    from fastapi import HTTPException

    from app.services import provider_health, rate_limit, staff_sessions

    with pytest.raises(HTTPException) as refused:
        rate_limit.check_key("anna", "talk", limit=5)
    assert refused.value.status_code == 429
    assert staff_sessions.redeem(json.loads(done.stdout)) == 7
    assert staff_sessions.redeem(json.loads(done.stdout)) is None  # once
    assert provider_health.state("serper", configured=True)["state"] == "QUOTA_EXHAUSTED"


def test_a_change_in_one_process_wakes_a_page_waiting_in_another(tmp_path, monkeypatch):
    monkeypatch.setenv(shared_memory.ENV_DIR, str(tmp_path))
    from app.services.shop_changes import ShopChanges

    page, writer = ShopChanges(), ShopChanges()  # each stands for one process
    assert page.boot == writer.boot

    async def go() -> tuple:
        first = await page.wait("biz_1", -1, 0)
        waiting = asyncio.create_task(page.wait("biz_1", first, 5))
        other = asyncio.create_task(page.wait("biz_2", first, 0.6))
        await asyncio.sleep(0.05)
        writer.bump("biz_1")
        got = await asyncio.wait_for(waiting, 2)
        return first, got, await other

    first, got, other = asyncio.run(go())
    assert got > first and other == 0


def test_menu_sorting_answers_from_any_process(tmp_path, monkeypatch):
    monkeypatch.setenv(shared_memory.ENV_DIR, str(tmp_path))
    from app.services.pos_menu_sort import MenuSortJobs

    here, there = MenuSortJobs(), MenuSortJobs()
    here.start("biz", lambda: {"read": 3, "items": ["టీ"]}, wait=True)
    assert there.get("biz")["status"] == "done" and there.get("biz")["items"] == ["టీ"]
    there.clear("biz")
    assert here.get("biz") == {"status": "none"}


def test_only_the_first_process_runs_the_background_jobs(monkeypatch):
    from app.services.periodic_jobs import default_jobs, own_memory_jobs

    monkeypatch.setenv(shared_memory.ENV_ROLE, "more")
    assert shared_memory.first_process() is False
    monkeypatch.setenv(shared_memory.ENV_ROLE, "first")
    assert shared_memory.first_process() is True
    assert [j[0] for j in own_memory_jobs()] == ["usage_flush", "customer_links"] and len(default_jobs()) > 40


def test_one_video_at_a_time_on_the_whole_machine(tmp_path, monkeypatch):
    monkeypatch.setenv(shared_memory.ENV_DIR, str(tmp_path))
    code = ("from app.services.shared_memory import one_at_a_time\n"
            "with one_at_a_time('video', wait=False) as mine: print(mine)\n")
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    with shared_memory.one_at_a_time("video") as mine:
        assert mine is True
        busy = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, cwd=here, timeout=30)
    free = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, cwd=here, timeout=30)
    assert (busy.stdout.strip(), free.stdout.strip()) == ("False", "True"), busy.stderr + free.stderr
