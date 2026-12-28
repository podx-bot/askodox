"""The server's engine (full audit, owner 2026-12-28: "security, data transfer, speed, space: audit it and FIX everything").

Connections come from one small pool, slow AI work never takes the hands quick work needs, no route does slow work on the event
loop, a silent company is not waited for, background jobs do not hold each other up, videos take turns."""
from __future__ import annotations

import ast
import asyncio
import gc
import json
import os
import re
import sqlite3
import threading
import time
from pathlib import Path

import anyio.to_thread
import pytest

from app.api import hands
from app.database import pool, reader, sqlite_defaults

APP = Path(__file__).resolve().parents[1] / "app"


# ------------------------------------------------------------------------------------------ one pool of connections (speed-3)
@pytest.fixture()
def own(tmp_path, monkeypatch):
    """A database file the server calls its own."""
    monkeypatch.delenv("ASKODOX_DB_POOL", raising=False)
    monkeypatch.setattr(sqlite_defaults, "_own_files", [])
    sqlite_defaults.install()
    path = str(tmp_path / "own.db")
    conn = sqlite_defaults._original(path)
    conn.executescript("PRAGMA journal_mode=WAL; CREATE TABLE t(id INTEGER PRIMARY KEY, v TEXT); INSERT INTO t(v) VALUES ('a'), ('b'), ('c');")
    conn.close()
    sqlite_defaults.pool_file(path)
    return path


def test_an_ordinary_connect_opens_the_file_once(own):
    for _ in range(50):
        with sqlite3.connect(own) as conn:  # as most of the server writes it: never closed
            assert conn.execute("SELECT COUNT(*) FROM t").fetchone()[0] == 3
    book = pool.pool_for(own)
    assert book.made <= 2 and book.made + book.reused == 50, "the next one is asked for while the last still has its name"


def test_the_next_one_finds_a_clean_connection(own):
    first = sqlite3.connect(own, timeout=3)
    first.row_factory = sqlite3.Row
    first.execute("INSERT INTO t(v) VALUES ('never saved')")
    real = first._conn
    first.close()
    second = sqlite3.connect(own)
    assert second._conn is real, "the same connection is used again"
    assert second.execute("SELECT * FROM t").fetchone() == (1, "a"), "no row factory left behind"
    assert second.execute("SELECT COUNT(*) FROM t").fetchone()[0] == 3, "what was not saved is gone, as after a real close"
    assert second.execute("PRAGMA busy_timeout").fetchone()[0] == int(sqlite_defaults.BUSY_WAIT * 1000)
    assert not second.in_transaction and second.isolation_level == ""
    second.close()
    with pytest.raises(sqlite3.ProgrammingError):
        second.execute("SELECT 1")


def test_rows_are_still_read_after_the_connection_was_let_go(own):
    rows = sqlite3.connect(own).execute("SELECT v FROM t ORDER BY id")
    gc.collect()
    other = sqlite3.connect(own)
    assert [r[0] for r in rows] == ["a", "b", "c"]
    other.close()


def test_a_half_read_answer_never_shows_the_next_one_an_old_picture(own):
    first = sqlite3.connect(own)
    half = first.execute("SELECT v FROM t")
    half.fetchone()
    first.close()
    writer = sqlite_defaults._original(own)
    writer.execute("INSERT INTO t(v) VALUES ('new')")
    writer.commit()
    writer.close()
    assert sqlite3.connect(own).execute("SELECT COUNT(*) FROM t").fetchone()[0] == 4


@pytest.mark.parametrize("change", ["PRAGMA secure_delete=ON", "PRAGMA foreign_keys=ON", "CREATE TEMP TABLE x(a)", "ATTACH ':memory:' AS y"])
def test_a_changed_connection_is_not_given_to_anybody_else(own, change):
    first = sqlite3.connect(own)
    real = first._conn
    first.execute(change)
    first.close()
    assert sqlite3.connect(own)._conn is not real


def test_a_restored_file_never_gets_a_connection_of_the_old_one(own):
    sqlite3.connect(own).close()
    new = own + ".new"
    conn = sqlite_defaults._original(new)
    conn.executescript("CREATE TABLE t(id INTEGER PRIMARY KEY, v TEXT); INSERT INTO t(v) VALUES ('restored');")
    conn.close()
    for end in ("-wal", "-shm"):
        if os.path.exists(own + end):
            os.remove(own + end)
    os.replace(new, own)
    assert sqlite3.connect(own).execute("SELECT v FROM t").fetchall() == [("restored",)]


def test_the_way_back_and_other_files(own, tmp_path, monkeypatch):
    other = sqlite3.connect(str(tmp_path / "other.db"))
    assert isinstance(other, sqlite3.Connection), "only the server's own file comes from the pool"
    other.close()
    assert isinstance(sqlite3.connect(own, uri=False), sqlite3.Connection), "a special connect is really opened"
    monkeypatch.setenv("ASKODOX_DB_POOL", "off")
    conn = sqlite3.connect(own)
    assert isinstance(conn, sqlite3.Connection)
    conn.close()
    assert isinstance(reader.read_conn(own), sqlite3.Connection)


def test_many_people_at_once_never_share_a_connection(own):
    wrong, made_before = [], pool.pool_for(own).made

    def person(n: int) -> None:
        for i in range(40):
            try:
                with sqlite3.connect(own) as conn:
                    conn.execute("INSERT INTO t(v) VALUES (?)", (f"{n}-{i}",))
                conn.close()
                if sqlite3.connect(own).execute("SELECT v FROM t WHERE v = ?", (f"{n}-{i}",)).fetchone() is None:
                    wrong.append("lost")
            except Exception as error:  # noqa: BLE001
                wrong.append(repr(error))

    threads = [threading.Thread(target=person, args=(n,)) for n in range(12)]
    [t.start() for t in threads]
    [t.join() for t in threads]
    assert not wrong, wrong[:3]
    book = pool.pool_for(own)
    assert book.made - made_before <= 40 and len(book.idle) <= pool.IDLE_MOST
    assert sqlite3.connect(own).execute("SELECT COUNT(*) FROM t").fetchone()[0] == 3 + 12 * 40


def test_a_connection_in_a_circle_is_given_back_whole(own):
    class Box:
        pass

    for _ in range(3):
        box = Box()
        box.conn, box.me = sqlite3.connect(own), box
        box.conn.execute("SELECT 1").fetchone()
        del box
        gc.collect()
    assert sqlite3.connect(own).execute("SELECT COUNT(*) FROM t").fetchone()[0] == 3
    assert pool.pool_for(own).made <= 2


# ------------------------------------------------------------------------------- quick work always finds a free hand (speed-2)
def _http(path: str, method: str = "POST", length: int = 0) -> dict:
    return {"type": "http", "method": method, "path": path, "headers": [(b"content-length", str(length).encode())]}


async def _call(app, scope, parts=(b"",)):
    sent, queue = [], list(parts)

    async def receive():
        body = queue.pop(0) if queue else b""
        return {"type": "http.request", "body": body, "more_body": bool(queue)}

    async def send(message):
        sent.append(message)

    await app(scope, receive, send)
    return sent


def _page(wait: float, thread: bool = True):
    async def page(scope, receive, send):
        while (await receive()).get("more_body"):
            pass
        await (anyio.to_thread.run_sync(time.sleep, wait) if thread else asyncio.sleep(wait))
        await send({"type": "http.response.start", "status": 200, "headers": []})
        await send({"type": "http.response.body", "body": b"ok"})
    return page


def test_eighty_slow_ai_answers_never_hold_up_a_bill():
    async def go():
        slow = hands.HandsMiddleware(_page(0.6))
        quick = hands.HandsMiddleware(_page(0.0))
        waiting = [asyncio.create_task(_call(slow, _http("/api/in-app/assistant"))) for _ in range(80)]
        await asyncio.sleep(0.15)
        at = time.monotonic()
        await _call(quick, _http("/api/pos/businesses/b1/bills"))
        took = time.monotonic() - at
        await asyncio.gather(*waiting)
        return took, anyio.to_thread.current_default_thread_limiter().total_tokens

    took, after = asyncio.run(go())
    assert took < 0.3, "a cashier's bill must not wait for other people's AI"
    assert after == hands.HANDS, "every borrowed hand was given back"


def test_a_full_line_says_try_again_in_plain_words(monkeypatch):
    lane = hands.Lane("slow", 1, 0.05, True, re.compile("^/slow$"))
    monkeypatch.setattr(hands, "LANES", (lane,))

    async def go():
        app = hands.HandsMiddleware(_page(0.4, thread=False))
        first = asyncio.create_task(_call(app, _http("/slow")))
        await asyncio.sleep(0.05)
        second = await _call(app, _http("/slow", length=3), parts=(b"a", b"bc"))
        full = hands.share()
        return await first, second, full

    first, second, full = asyncio.run(go())
    assert first[0]["status"] == 200 and full >= 1.0
    assert second[0]["status"] == 503 and len(second) == 2
    words = json.loads(second[1]["body"])
    assert words["detail"] and "ప్రయత్నించండి" in words["message_te"]


def test_a_slow_page_nobody_listed_brings_its_own_hand(monkeypatch):
    monkeypatch.setattr(hands, "LONG", 0.1)

    async def go():
        limiter = anyio.to_thread.current_default_thread_limiter()
        app = hands.HandsMiddleware(_page(0.5))
        many = [asyncio.create_task(_call(app, _http("/api/a-new-slow-page"))) for _ in range(60)]
        await asyncio.sleep(0.35)
        during = limiter.total_tokens
        await asyncio.gather(*many)
        return during, limiter.total_tokens

    during, after = asyncio.run(go())
    assert during >= hands.HANDS + 40 and after == hands.HANDS


def test_which_pages_wait_in_a_line_and_which_never_do():
    names = {p: getattr(hands.lane_of(p), "name", None) for p in (
        "/api/in-app/assistant/stream", "/api/in-app/voice/speak", "/api/in-app/voice/transcribe", "/api/images/try-on",
        "/api/me/cash-count/video", "/api/pos/businesses/b/desk/menu/video", "/api/me/shop-talk")}
    assert names == {"/api/in-app/assistant/stream": "chat", "/api/in-app/voice/speak": "voice", "/api/in-app/voice/transcribe": "voice",
                     "/api/images/try-on": "slow", "/api/me/cash-count/video": "slow",
                     "/api/pos/businesses/b/desk/menu/video": "slow", "/api/me/shop-talk": "slow"}
    for quick in ("/api/pos/businesses/b/invoices", "/api/pos/businesses/b/camera-work/sale", "/api/pos/calc-bill", "/api/dispatch/me",
                  "/api/pos/businesses/b/desk/fast-order", "/health", "/api/pos/payment-webhooks/razorpay/b"):
        assert hands.lane_of(quick) is None, quick


def test_an_open_chat_holds_no_hand(monkeypatch):
    from fastapi import FastAPI
    from httpx import ASGITransport, AsyncClient

    from app.api.routes import in_app_assistant as chat

    go_on = threading.Event()

    def slow_answer(payload, request, on_text=None):
        on_text("one ")
        go_on.wait(10)
        return chat.AssistantDecision(reply="one two", domain="GENERAL", transactional=False, action="", confidence=1.0, source="x")

    monkeypatch.setattr(chat, "_assistant_answer", slow_answer)
    monkeypatch.setattr(chat, "_chat_guard", lambda request: None)
    app = FastAPI()
    app.include_router(chat.router)

    async def go():
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://t") as client:
            asks = [asyncio.create_task(client.post("/api/in-app/assistant/stream", json={"message": "hi"})) for _ in range(60)]
            await asyncio.sleep(0.6)
            busy = anyio.to_thread.current_default_thread_limiter().borrowed_tokens
            go_on.set()
            return busy, [a.text for a in await asyncio.gather(*asks)]

    busy, texts = asyncio.run(go())
    assert busy == 0, "before, each open chat held one of the 40 hands"
    for text in texts:
        lines = [json.loads(line) for line in text.splitlines()]
        assert lines[0] == {"type": "delta", "text": "one "} and lines[-1]["decision"]["reply"] == "one two"


# ------------------------------------------------------- nothing slow on the event loop: everybody would wait (speed-5, STAY-03)
# What an ``async def`` may call without a thread: reads what is already there, builds an answer. Anything else (a store, a
# service, a limit counter, the AI, a file) goes through ``run_in_threadpool``, or the route is a plain ``def``.
HARMLESS = {
    "getattr", "isinstance", "len", "str", "int", "float", "bool", "bytes", "bytearray", "dict", "list", "set", "tuple", "min", "max", "type",
    "ValueError", "HTTPException", "PosError", "JSONResponse", "StreamingResponse", "json.loads", "json.dumps", "print", "os.getenv",
    "time.monotonic", "time.perf_counter", "uuid.uuid4", "secrets.token_urlsafe", "hmac.compare_digest", "logger.info", "logger.exception",
    "visible_log", "request.stream", "request.headers.get", "headers.get", "params.get", "scope.get", "message.get", "form.get", "form.items",
    "fields.get", "info.get", "legacy_followup.get", "body.decode", "size.isdigit", "body_parts.append",
    # reading what a request carries
    "parse_options_header", "MultipartParser", "parser.finalize", "extract_audio_messages", "extract_image_messages",
    "extract_document_messages", "extract_text_messages", "extract_location_messages", "extract_delivery_statuses", "_too_big",
    # switches read from the environment, a page's own words
    "auto_reply_on", "bank_mail_on", "_log", "pages.lang_of", "pages.start_html", "pages.message_html", "_html", "_see", "_DRAFT.match", "_owner_ref",
    "writer.abort",  # one unfinished file away
}
# Files that ARE the engine: they live on the loop, and every line of them was read for this rule.
ENGINE = {"api/ai_usage_user_middleware.py", "api/body_limit.py", "api/hands.py", "api/safe_headers.py", "api/shop_changes_middleware.py",
          "api/request_observability_middleware.py", "api/routes/health.py", "services/error_words.py", "services/scheduled_task_worker.py",
          "services/shop_changes.py", "services/start_check.py"}
# The live refresh waits on the loop by design; the chat stream only starts its writing thread.
EXTRA = {"shop_changes", "asyncio.get_running_loop", "asyncio.Queue", "threading.Thread", "ai_usage_meter.carry", "lines"}


def _on_the_loop(node: ast.AsyncFunctionDef) -> list:
    found = []

    def look(part: ast.AST) -> None:
        if isinstance(part, (ast.Lambda, ast.FunctionDef, ast.AsyncFunctionDef)):
            return  # called later: from a thread, or found here by its own name
        if isinstance(part, ast.Await) and isinstance(part.value, ast.Call):
            for child in ast.iter_child_nodes(part.value):
                look(child)
            return
        if isinstance(part, ast.Call):
            found.append((part.lineno, ast.unparse(part.func)))
        for child in ast.iter_child_nodes(part):
            look(child)

    for line in node.body:
        look(line)
    return found


def _bad_calls(source: str) -> list:
    return [(node.name, line, name) for node in ast.walk(ast.parse(source)) if isinstance(node, ast.AsyncFunctionDef)
            for line, name in _on_the_loop(node) if name not in HARMLESS and name not in EXTRA
            and not name.endswith((").strip", ").start", ".strip().lower", ").encode", "'.join"))]


def test_no_route_does_slow_work_on_the_event_loop():
    wrong = []
    for path in sorted(APP.rglob("*.py")):
        name = path.relative_to(APP).as_posix()
        if name not in ENGINE:
            wrong += [f"{name}:{line} {fn} calls {call}" for fn, line, call in _bad_calls(path.read_text(encoding="utf-8"))]
    assert not wrong, ("one slow save here makes every other person wait: make the route a plain def (app/api/read_first.py reads the "
                       "body for it) or use run_in_threadpool:\n" + "\n".join(wrong))


def test_the_guard_sees_the_old_fault():
    old = """
async def shop_order_send(slug, request):
    form = await request.form()
    rate_limit.check(request, "x", limit=6)
    return await run_in_threadpool(links(request).place, form)
"""
    assert [c for _, _, c in _bad_calls(old)] == ["rate_limit.check", "links"]
    assert not _bad_calls("async def a(request):\n    return await run_in_threadpool(lambda: links(request).place(1))\n")


def test_a_whole_order_form_and_a_signed_body_reach_a_plain_route():
    from fastapi import Depends, FastAPI
    from fastapi.testclient import TestClient

    from app.api.read_first import json_or_form, raw_body, whole_form

    app, threads = FastAPI(), []

    @app.post("/form")
    def form_route(form=Depends(whole_form)):
        threads.append(threading.current_thread())
        return {"names": form.getlist("line"), "photo": form["photo"].file.read(3).decode()}

    @app.post("/raw")
    def raw_route(body: bytes = Depends(raw_body)):
        threads.append(threading.current_thread())
        return {"n": len(body)}

    @app.api_route("/any", methods=["GET", "POST"])
    def any_route(sent: dict = Depends(json_or_form)):
        return sent

    with TestClient(app) as client:
        assert client.post("/form", data={"line": ["1", "2"]}, files={"photo": ("a.jpg", b"abcdef")}).json() == {"names": ["1", "2"], "photo": "abc"}
        assert client.post("/raw", content=b"{ \"a\": 1}").json() == {"n": 9}
        assert client.post("/any", json={"a": 1}).json() == {"a": 1} and client.post("/any", data={"b": "2"}).json() == {"b": "2"}
        assert client.get("/any?x=1").json() == {} and client.post("/any", content=b"[1]").json() == {}
    assert all(t.name.startswith("AnyIO worker") for t in threads)


# ----------------------------------------------------------------------- a silent company is not waited for (speed-7, speed-8)
def test_gemini_is_never_waited_for_without_a_limit():
    from google.genai import types

    from app.services.gemini_client import ANSWER, LONG, gemini_client, wait

    client = gemini_client("k")
    assert client._api_client._http_options.timeout == int(ANSWER * 1000)
    assert types.GenerateContentConfig(http_options=wait(LONG)).http_options.timeout == 120_000
    makers = [p.relative_to(APP).as_posix() for p in APP.rglob("*.py") if re.search(r"\bgenai\.Client\(", p.read_text(encoding="utf-8"))]
    assert makers == ["services/gemini_client.py"], "every Gemini client gets its time limit in one place"


def test_a_silent_gemini_gives_up(monkeypatch):
    import socket

    from google import genai
    from google.genai import types

    for name in ("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy"):
        monkeypatch.delenv(name, raising=False)
    with socket.socket() as silent:
        silent.bind(("127.0.0.1", 0))
        silent.listen(5)
        client = genai.Client(api_key="k", http_options=types.HttpOptions(
            timeout=300, base_url=f"http://127.0.0.1:{silent.getsockname()[1]}"))
        at = time.monotonic()
        with pytest.raises(Exception):
            client.models.generate_content(model="m", contents="x")
        assert time.monotonic() - at < 5


@pytest.fixture()
def company(monkeypatch):
    """An outside company that answers what the test says; counts how often it was really asked."""
    import httpx

    from app.services import company_rest

    company_rest.install()

    class Company:
        asked, says = 0, 200
        body: dict = {}

        def handler(self, request):
            self.asked += 1
            if isinstance(self.says, Exception):
                raise self.says
            return httpx.Response(self.says, json=self.body)

    one = Company()
    one.http = httpx.Client(transport=httpx.MockTransport(one.handler))
    one.clock = [1_900_000_000.0]
    monkeypatch.setattr(company_rest.time, "time", lambda: one.clock[0])
    return one


def test_a_company_that_does_not_answer_rests_and_one_call_tries_again(company, capsys):
    import httpx

    from app.services import company_rest

    url = "https://api.openai.com/v1/responses"
    company.says = httpx.ReadTimeout("slow")
    for _ in range(3):
        with pytest.raises(httpx.ReadTimeout):
            company.http.post(url, json={"text": "private words"})
    assert company.asked == 3
    for _ in range(20):
        with pytest.raises(httpx.ConnectError):  # every caller already knows what to do with this one
            company.http.post(url)
    assert company.asked == 3, "nobody waits for it again"
    assert company_rest.resting() == [{"company": "openai", "part": "responses", "seconds": 30, "why": "ReadTimeout"}]
    said = capsys.readouterr().out
    assert "ASKODOX COMPANY RESTS: openai for=30s" in said and "private" not in said

    company.clock[0] += 31
    with pytest.raises(httpx.ReadTimeout):
        company.http.post(url)  # the one try
    with pytest.raises(company_rest.Resting):
        company.http.post(url)
    company.clock[0] += 31
    company.says = 200
    assert company.http.post(url).status_code == 200 and company.http.post(url).status_code == 200
    assert not company_rest.resting()


def test_what_is_not_a_silent_company(company):
    import httpx

    from app.services import company_rest

    claude, eleven = "https://api.anthropic.com/v1/messages", "https://api.elevenlabs.io/v1/text-to-speech/x"
    for status in (429, 503, 529):  # Claude's "busy" is waited for by the chat itself
        company.says = status
        assert [company.http.post(claude).status_code for _ in range(5)] == [status] * 5
    company.says = 429
    assert [company.http.post(eleven).status_code for _ in range(5)] == [429] * 5
    company.says = httpx.PoolTimeout("our own line is full")
    for _ in range(5):
        with pytest.raises(httpx.PoolTimeout):
            company.http.post(eleven)
    company.says = 500
    for _ in range(2):
        company.http.post(eleven)
    company.says = 200
    company.http.post(eleven)  # an answer in between: not three in a row
    company.says = 500
    for _ in range(2):
        company.http.post(eleven)
    assert not company_rest.resting()
    company.says = httpx.ConnectError("no")
    for _ in range(9):
        with pytest.raises(httpx.ConnectError):
            company.http.post("https://api.razorpay.com/v1/orders")
    assert company.asked == 15 + 5 + 5 + 5 + 9, "money is always asked"


def test_no_money_left_rests_ten_minutes_for_everything_there_and_check_now_really_asks(company):
    from app.services import company_rest, provider_health

    provider_health.reset()
    company.says, company.body = 429, {"error": {"code": "insufficient_quota"}}
    company.http.post("https://api.openai.com/v1/responses")
    provider_health.record("openai", status_code=429, reason="insufficient_quota")
    with pytest.raises(company_rest.Resting):
        company.http.post("https://api.openai.com/v1/images/edits")
    provider_health.record("openai", reason="Resting")
    assert provider_health.snapshot()["openai"]["last"]["outcome"] == provider_health.QUOTA_EXHAUSTED, "the owner still reads why"
    assert company_rest.resting()[0]["seconds"] == 600
    company.says, company.body = 200, {}
    with company_rest.ask_anyway():
        company.http.post("https://api.openai.com/v1/responses")
    assert company.http.post("https://api.openai.com/v1/images/edits").status_code == 200
    provider_health.reset()


def test_claude_rests_only_ten_seconds_and_a_stream_that_stalls_counts(company):
    import httpx

    from app.services import company_rest
    from app.services.universal_ai_assistant_service import UniversalAIAssistantService

    class Stall(httpx.SyncByteStream):
        def __iter__(self):
            yield b'data: {"type":"message_start"}\n\n'
            raise httpx.ReadTimeout("silent")

    http = httpx.Client(transport=httpx.MockTransport(lambda request: httpx.Response(200, stream=Stall())))
    brain = UniversalAIAssistantService.__new__(UniversalAIAssistantService)
    brain.anthropic_api_key, brain.http = "k", http
    for _ in range(3):
        assert brain._stream_claude("hi", "claude-haiku-5-5", 10, 5.0, lambda piece: None) == ""
    assert [(r["company"], r["seconds"]) for r in company_rest.resting()] == [("anthropic", 10)]


def test_when_many_wait_for_a_busy_claude_the_next_one_asks_once_more_only(monkeypatch):
    from app.services import universal_ai_assistant_service as brain_file

    brain = brain_file.UniversalAIAssistantService
    assert brain._busy_retries() == 3
    seen = []
    monkeypatch.setattr(brain_file.time, "sleep", lambda s: seen.append(brain._waiting_now))
    monkeypatch.setattr(brain, "_waiting_now", 3)
    assert brain._busy_retries() == 1
    brain._wait_busy(1)
    assert seen == [4] and brain._waiting_now == 3
