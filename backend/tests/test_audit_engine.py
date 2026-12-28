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


def test_one_address_without_a_sign_in_never_takes_the_whole_line(monkeypatch):
    lane = hands.Lane("slow", 4, 5.0, True, re.compile("^/slow$"))
    monkeypatch.setattr(hands, "LANES", (lane,))

    def ask(address: str, signed: bool = False) -> dict:
        scope = _http("/slow")
        scope["headers"] += [(b"x-real-ip", address.encode())] + ([(b"authorization", b"ok")] if signed else [])
        return {**scope, "client": ("10.0.0.1", 1)}

    async def go():
        app = hands.HandsMiddleware(_page(0.3, thread=False), signed_in=lambda headers: b"authorization" in headers)
        flood = [asyncio.create_task(_call(app, ask("9.9.9.9"))) for _ in range(12)]
        await asyncio.sleep(0.05)
        others = [asyncio.create_task(_call(app, ask("9.9.9.9", signed=True))), asyncio.create_task(_call(app, ask("8.8.8.8")))]
        said = [r[0]["status"] for r in await asyncio.gather(*flood)]
        fine = [r[0]["status"] for r in await asyncio.gather(*others)]
        again = (await _call(app, ask("9.9.9.9")))[0]["status"]
        return said, fine, again, dict(hands._here().guests)

    said, fine, again, left = asyncio.run(go())
    assert said.count(200) == 2 and said.count(503) == 10, "half of the line"
    assert fine == [200, 200] and again == 200 and not left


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
          "services/shop_changes.py", "services/start_check.py", "api/staff_codes.py"}
# The live refresh waits on the loop by design; the chat stream only starts its writing thread; the end of the background jobs
# only looks whether their threads are still there.
EXTRA = {"shop_changes", "asyncio.get_running_loop", "asyncio.Queue", "threading.Thread", "ai_usage_meter.carry", "lines",
         "self._stop.set", "any", "thread.is_alive"}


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


# --------------------------------------------------------------- a new version: the old server ends quickly (missed: clean stop)
def test_an_open_shop_page_does_not_hold_the_old_server(monkeypatch):
    import socket

    import httpx
    from fastapi import FastAPI

    import serve
    from app.services import shop_changes

    feed = shop_changes.ShopChanges()
    monkeypatch.setattr(shop_changes, "_SHARED", feed)
    small = FastAPI()

    @small.get("/changes")
    async def changes() -> dict:
        return {"version": await feed.wait("b1", 0, 25.0)}

    with socket.socket() as door:
        door.bind(("127.0.0.1", 0))
        door.listen(20)
        url = f"http://127.0.0.1:{door.getsockname()[1]}/changes"
        server = serve.make_server(small)
        running = threading.Thread(target=lambda: asyncio.run(server.serve(sockets=[door.dup()])), daemon=True)
        running.start()
        got: list = []
        page = threading.Thread(target=lambda: got.append(httpx.get(url, timeout=30, trust_env=False)), daemon=True)
        page.start()
        until = time.monotonic() + 10
        while not feed.waiting() and time.monotonic() < until:
            time.sleep(0.02)
        assert feed.waiting() == 1
        at = time.monotonic()
        server.should_exit = True  # what the signal of a new version does
        running.join(20)
        page.join(5)
    assert not running.is_alive() and time.monotonic() - at < 4, "one open page held the old server for 24 seconds"
    assert got and got[0].status_code == 200, "the page got its ordinary answer and asks the new server next"
    assert asyncio.run(feed.wait("b1", 0, 25.0)) == 0, "no new wait begins while it ends"


# ------------------------------------------------ a page that only shows never takes the database for writing (missed: 37 pages)
def test_no_page_that_only_shows_waits_for_somebody_elses_save(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services import rate_limit
    from app.services.session_tokens import issue_token

    path = str(tmp_path / "shop.db")
    monkeypatch.setenv("PODX_DATABASE_PATH", path)
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "engine-test")
    monkeypatch.delenv("ASKODOX_DB_POOL", raising=False)
    monkeypatch.setattr(rate_limit, "check", lambda *a, **k: None)
    monkeypatch.setattr(rate_limit, "check_key", lambda *a, **k: None)
    app = create_app()
    me = TestClient(app, raise_server_exceptions=False, follow_redirects=False,
                    headers={"Authorization": "Bearer " + issue_token("app-phone-9000000001", app.state.container.settings.session_token_secret)})
    shop = me.post("/api/pos/businesses", json={"name": "Page Test", "state_code": "36", "template": "restaurant"}).json()["id"]
    pages = sorted({r.path for r in app.routes if "GET" in (getattr(r, "methods", None) or ())})
    pages = [p.replace("{business_id}", shop) for p in pages]
    # /changes waits by design; the rest needs an id this small shop does not have, or asks outside
    pages = [p for p in pages if "{" not in p and p.startswith(("/api/", "/admin/cc")) and not p.endswith("/changes")]
    assert len(pages) > 250
    for page in pages:  # the first look builds its tables
        me.get(page)

    locked: list = []
    real = pool._Cursor.execute

    def execute(self, sql, *args):
        try:
            return real(self, sql, *args)
        except sqlite3.OperationalError as error:
            if "locked" in str(error):
                locked.append((now[0], " ".join(sql.split())[:80]))
            raise

    real_get = pool._ConnectionPool.get
    monkeypatch.setattr(pool._Cursor, "execute", execute)
    monkeypatch.setattr(pool._ConnectionPool, "get", lambda self, **k: real_get(self, **{**k, "timeout": 0.02}))
    now = [""]
    saving = sqlite_defaults._original(path, isolation_level=None)
    saving.execute("BEGIN IMMEDIATE")
    try:
        for now[0] in pages:
            me.get(now[0])
    finally:
        saving.execute("ROLLBACK")
        saving.close()
    assert not locked, "look first, write only when something is due (app/database/look_first.py):\n" + "\n".join(map(str, locked))


# ------------------------------------------------------------ what the server does by itself: three lanes (speed-9, STAY-10, STAY-14)
def _until(what, seconds: float = 5.0) -> bool:
    end = time.monotonic() + seconds
    while not what() and time.monotonic() < end:
        time.sleep(0.01)
    return bool(what())


def test_a_slow_website_never_holds_up_the_order_alarm(monkeypatch):
    from app.services import periodic_jobs as jobs

    monkeypatch.setattr(jobs, "WAKE", {lane: 0.02 for lane in jobs.WAKE})
    monkeypatch.setattr(jobs, "SPREAD", 0.0)
    let_go, alarms, asked = threading.Event(), [], []
    runner = jobs.PeriodicJobs(None, jobs=[
        ("site_sync", 9e9, lambda c: asked.append(1) or let_go.wait(10)), ("desk_escalate", 0.05, lambda c: alarms.append(1))])
    runner._last["site_sync"] = -1e10  # due at once, not after the first minutes
    try:
        runner.start()
        assert _until(lambda: asked) and _until(lambda: len(alarms) >= 5), "the order alarm waited for a website"
    finally:
        let_go.set()
        asyncio.run(runner.stop())
    assert not runner._threads
    many = len(alarms)
    time.sleep(0.15)
    assert len(alarms) == many, "after the end nothing begins"


def test_not_everything_at_once_after_a_start():
    from app.services import periodic_jobs as jobs

    ran: list = []
    every = [(name, seconds, lambda c, name=name: ran.append(name)) for name, seconds, _ in jobs.default_jobs()]
    runner = jobs.PeriodicJobs(None, jobs=every)
    runner._spread()
    runner.run_once()
    first = set(ran)
    quick = {name for name, _, _ in every if jobs.LANE_OF.get(name) == jobs.QUICK}
    assert quick <= first and "desk_escalate" in first and "dispatch_tick" in first, "what a person waits for runs at once"
    assert first <= quick | set(jobs.FIRST), "sixty jobs in the first second made every new version start slowly"
    assert set(jobs.LANE_OF) <= {name for name, _, _ in every}, "a lane names a job that is not there any more"


def test_a_job_that_keeps_failing_is_written_down_told_and_tried_again_soon(monkeypatch, capsys):
    from app.services import ops_alerts
    from app.services import periodic_jobs as jobs

    clock, works = [1000.0], [False]
    monkeypatch.setattr(jobs.time, "monotonic", lambda: clock[0])
    monkeypatch.setattr(jobs.time, "time", lambda: 1_900_000_000.0 + clock[0])

    def job(container):
        if not works[0]:
            raise ValueError("Ravi 9000000001 owes 500")
        return {"done": 1}

    runner = jobs.PeriodicJobs(None, jobs=[("db_backup", 86400.0, job), ("feeds", 60.0, lambda c: {"ok": 1})])
    runner.run_once()
    said = capsys.readouterr().out
    assert "ASKODOX JOB FAILED: db_backup why=ValueError times=1" in said and "Ravi" not in said and "900000" not in said
    bad = runner.last_results["db_backup"]
    assert bad["error"] == "ValueError" and bad["fails"] == 1 and bad["since"] and bad["last_ok"] is None
    assert runner.last_results["feeds"] == {"ok": 1}, "the next job still runs"
    for wait in (601, 1201, 2401):  # not only tomorrow night
        clock[0] += wait
        runner.run_once()
    bad = runner.last_results["db_backup"]
    assert bad["fails"] == 4 and capsys.readouterr().out.count("JOB FAILED") == 1, "said at once, then once an hour"
    found, _ = ops_alerts.check_jobs(runner.last_results)
    assert [f.key for f in found] == ["job:db_backup"], "the owner is told"
    works[0] = True
    clock[0] += 4801
    runner.run_once()
    assert runner.last_results["db_backup"] == {"done": 1} and "WORKS AGAIN: db_backup after=4" in capsys.readouterr().out
    assert not ops_alerts.check_jobs(runner.last_results)[0]


def test_a_job_that_hangs_is_told_by_a_lane_that_still_moves(monkeypatch):
    from app.services import ops_alerts
    from app.services import periodic_jobs as jobs

    clock, let_go, told = [1000.0], threading.Event(), []
    monkeypatch.setattr(jobs.time, "monotonic", lambda: clock[0])
    runner = jobs.PeriodicJobs(None, jobs=[("dues_followup", 3600.0, lambda c: let_go.wait(10)), ("ops_alerts", 900.0, lambda c: told.append(1))])
    stuck = threading.Thread(target=runner.run_once, args=(jobs.SLOW,), daemon=True)
    stuck.start()
    assert _until(lambda: runner._now)
    clock[0] += 1000
    runner.run_once(jobs.QUICK)
    assert told, "the alerts job runs in whichever lane still moves"
    bad = runner.last_results["dues_followup"]
    assert bad["error"] == "STUCK" and bad["running_s"] >= 900
    assert [f.key for f in ops_alerts.check_jobs(runner.last_results)[0]] == ["job:dues_followup"]
    let_go.set()
    stuck.join(5)


def test_every_job_runs_on_a_new_database(tmp_path, monkeypatch):
    from app.api.app_factory import create_app
    from app.services import periodic_jobs as jobs

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "new.db"))
    app = create_app()
    runner = jobs.PeriodicJobs(app.state.container)
    failed = {name: r for name, r in runner.run_once().items() if isinstance(r, dict) and r.get("error")}
    assert not failed, "table_watch said 'no such table' at every look and nobody heard it"


def test_a_silent_push_company_does_not_hold_up_the_quick_lane(monkeypatch):
    from app.services import periodic_jobs as jobs

    monkeypatch.setattr(jobs, "PUSH_WAIT", 0.3)
    let_go, asked = threading.Event(), []

    class Push:
        def notify(self, user, **words):
            asked.append((user, words["title"]))
            if user != "a":
                let_go.wait(5)
            return 1

    at = time.monotonic()
    sent = jobs._push_all(Push(), [(user, {"title": "x"}) for user in "abcd"])
    assert sent == 1 and time.monotonic() - at < 2 and len(asked) == 4
    let_go.set()
    assert jobs._push_all(Push(), [(str(n), {"title": "y"}) for n in range(30)]) == 30
    assert jobs._push_all(Push(), []) == 0


def test_a_busy_database_before_the_checks_does_not_stop_the_alerts(tmp_path, monkeypatch):
    from types import SimpleNamespace

    from app.services import ops_alerts, own_bills

    looked = []
    store = SimpleNamespace(_running=threading.Lock(), due=lambda name, every: False, look=lambda name, check: looked.append(name),
                            clock=time.time, push=lambda *a: 0)
    monkeypatch.setattr(ops_alerts, "ops_alerts", lambda container: store)
    monkeypatch.setattr(ops_alerts, "look_at_machine", lambda container, store: looked.append("machine"))

    def busy(container):
        raise sqlite3.OperationalError("database is locked")

    monkeypatch.setattr(own_bills, "own_bills", busy)
    monkeypatch.setattr("app.api.routes.affiliate_catalog.catalog", busy)
    monkeypatch.setattr("app.api.routes.command_center.command_center", lambda c: SimpleNamespace(list_staff=lambda: []))
    monkeypatch.setattr("app.services.push_service.push_service", lambda c: SimpleNamespace(notify=lambda *a, **k: 0))
    ops_alerts.run(SimpleNamespace(settings=SimpleNamespace(database_path=str(tmp_path / "x.db"))))
    assert "backup" in looked and "machine" in looked


# --------------------------------------------------------------------------------------------- videos take turns (speed-10)
def test_two_videos_at_once_and_a_reel_for_later_leaves_one_place_free(tmp_path, monkeypatch):
    from app.services import shared_memory, video_turns

    monkeypatch.setenv(shared_memory.ENV_DIR, str(tmp_path))  # as with several processes: the places are files
    now, most, lock = [0], [0], threading.Lock()

    def video(**kwargs) -> None:
        with video_turns.turn(**kwargs):
            with video_turns.turn():  # a step of the same video never asks for a second place
                with lock:
                    now[0] += 1
                    most[0] = max(most[0], now[0])
                time.sleep(0.05)
                with lock:
                    now[0] -= 1

    def together(n: int, **kwargs) -> int:
        most[0] = 0
        threads = [threading.Thread(target=video, kwargs=kwargs) for _ in range(n)]
        [t.start() for t in threads]
        [t.join(20) for t in threads]
        return most[0]

    assert together(6) == 2
    assert together(3, behind=True) == 1
    go = threading.Event()

    def reel() -> None:
        with video_turns.nobody_waits(), video_turns.turn():
            go.wait(10)

    later = threading.Thread(target=reel)
    later.start()
    time.sleep(0.1)
    at = time.monotonic()
    with video_turns.turn(wait=5):  # a person's own video beside the reel
        assert time.monotonic() - at < 1
        refused: list = []

        def third() -> None:
            try:
                video(wait=0.3)
            except video_turns.subprocess.TimeoutExpired as error:  # what every caller already answers with "try again"
                refused.append(error)

        one_more = threading.Thread(target=third)
        one_more.start()
        one_more.join(5)
        assert refused
    go.set()
    later.join(5)


def test_ffmpeg_never_takes_every_core_and_is_started_in_one_place():
    from app.services import video_turns

    made = video_turns.limited(["ffmpeg", "-y", "-i", "a.mp4", "-i", "b.mp3", "-c:v", "libx264", "out.mp4"])
    assert made == ["ffmpeg", "-filter_threads", "2", "-filter_complex_threads", "2", "-y", "-threads", "2", "-i", "a.mp4",
                    "-threads", "2", "-i", "b.mp3", "-c:v", "libx264", "-threads", "2", "out.mp4"]
    # Started without a turn on purpose: a look at how long a file is, a few seconds of sound, a picture-by-picture maker that took
    # its turn with `for_later`, and the readers of papers (another program).
    known = {"cash_video.py": 1, "camera_work.py": 1, "video_watermark.py": 1, "auto_dub.py": 1, "studio_video.py": 1, "buddy.py": 2,
             "product_video.py": 2, "collection_video.py": 1, "before_start.py": 1, "skill_sandbox.py": 1, "own_bills.py": 1,
             "universal_document_service.py": 1, "video_turns.py": 99}
    for path in sorted(APP.rglob("*.py")):
        started = len(re.findall(r"subprocess\.(?:run|Popen|call|check_\w+)\(", path.read_text(encoding="utf-8")))
        assert started <= known.get(path.name, 0), f"{path.name}: a video goes through app/services/video_turns.py"


def test_many_chats_at_once_find_a_free_connection_to_claude():
    from app.services.universal_ai_assistant_service import UniversalAIAssistantService

    brain = UniversalAIAssistantService(None, api_key="", model="", anthropic_api_key="k")
    room = brain.http._transport._pool
    assert room._max_connections >= 200, "a chat uses two at once, and a hundred chats may be open"
    assert room._keepalive_expiry >= 20 and room._max_keepalive_connections >= 40, "a quiet minute must not cost a new sign-in there"


def test_what_is_due_is_still_changed_and_nothing_due_takes_nothing(own):
    from app.database import look_first

    saving = sqlite_defaults._original(own, isolation_level=None)
    saving.execute("BEGIN IMMEDIATE")
    page = sqlite3.connect(own, timeout=0.05, isolation_level=None)
    assert look_first.update(page, "t", "v = ?", ("old",), "v = ?", ("nobody",)) == 0, "no waiting for the other one's save"
    assert look_first.delete(page, "t", "v = ?", ("nobody",)) == 0
    saving.execute("ROLLBACK")
    saving.close()
    assert look_first.update(page, "t", "v = ?", ("old",), "v IN (?, ?)", ("a", "b")) == 2
    assert look_first.delete(page, "t", "v = ?", ("c",)) == 1
    page.close()
    assert [r[0] for r in sqlite3.connect(own).execute("SELECT v FROM t ORDER BY id")] == ["old", "old"]


def test_a_mark_ready_later_never_undoes_what_the_person_wrote_meanwhile(tmp_path):
    from app.repositories.platform_repository import PlatformRepository
    from app.services import video_watermark

    repo = PlatformRepository(str(tmp_path / "pf.db"))
    video = repo.create("videos", "vid", name="v", status="DRAFT", actor="t", data={"platform": "askodox", "url": "https://x/media/videos/a.mp4"})
    before = repo.get(video["id"])

    class Meanwhile:
        """The person presses Save between the look and the write of the background maker."""

        def get(self, record_id):
            repo.update(record_id, actor="user:1", action="edit", changes={"preorder_enabled": True, "keywords": ["tyre"]})
            return before

        update = repo.update

    video_watermark.apply_to_record(Meanwhile(), video["id"], str(tmp_path), "a.mp4", "https://x", marker=lambda src, dst: {"ok": True})
    data = repo.get(video["id"])["data"]
    assert data["preorder_enabled"] is True and data["keywords"] == ["tyre"], "the pre-order was silently switched off again"
    assert data["watermark"] == "applied" and data["original_url"] == "https://x/media/videos/a.mp4"


# ----------------------------------------------- what waited in one line before now comes side by side (second reader, REVIEW-1)
def _side_by_side(*work) -> list:
    """Every one in its own thread, begun together; what each gave back (or raised)."""
    said, ready = [None] * len(work), threading.Barrier(len(work))

    def one(n: int) -> None:
        ready.wait(5)
        try:
            said[n] = work[n]()
        except Exception as error:  # noqa: BLE001 - looked at by the test
            said[n] = error

    threads = [threading.Thread(target=one, args=(n,)) for n in range(len(work))]
    [t.start() for t in threads]
    [t.join(20) for t in threads]
    return said


def test_two_messages_about_one_payment_at_the_same_moment(tmp_path, monkeypatch):
    from app.repositories import platform_repository as file

    class Slow(sqlite3.Connection):
        def execute(self, sql, *args):  # the other message comes between the look and the change
            done = super().execute(sql, *args)
            if sql.startswith("SELECT * FROM pf_payments WHERE id"):
                time.sleep(0.15)
            return done

    repo = file.PlatformRepository(str(tmp_path / "pay.db"))
    payment, _ = repo.create_payment(idempotency_key="k", provider="razorpay", method="upi", amount=100.0)

    def connect():
        conn = sqlite_defaults._original(repo.db_path, timeout=20, factory=Slow)
        conn.row_factory = sqlite3.Row
        return conn

    monkeypatch.setattr(repo, "_connect", connect)
    paid = _side_by_side(*[lambda ref=ref: repo.transition_payment(payment["id"], "PAID", actor="webhook", provider_ref=ref)
                           for ref in ("pay_1", "pay_1")])
    assert [p["status"] for p in paid] == ["PAID", "PAID"], "the second one is told: paid, and is not refused"
    back = _side_by_side(*[lambda n=n: repo.transition_payment(payment["id"], "PARTIALLY_REFUNDED", actor="webhook", refund_amount=n)
                           for n in (30.0, 20.0)])
    assert not [b for b in back if isinstance(b, Exception)], back
    assert repo.payment(payment["id"])["refunded_amount"] == 50.0, "one of two refunds was forgotten"


def test_a_paid_plan_begins_once(monkeypatch):
    from types import SimpleNamespace

    from app.services import billing

    purchase = {"id": "bp_1", "user_id": "u", "plan_code": "plus", "status": "PENDING", "kind": "base", "mode": "live", "target_id": None}
    begun: list = []

    class Store:
        def get(self, purchase_id):
            return dict(purchase)

        def update(self, purchase_id, **fields):
            purchase.update(fields)
            return dict(purchase)

        def log(self, *args):
            pass

    def activate(user, plan, payment_id):
        time.sleep(0.1)
        begun.append(payment_id)
        return {"id": len(begun)}

    monkeypatch.setattr(billing, "store", lambda container: Store())
    monkeypatch.setattr(billing, "gst_paper", lambda *a: None)
    monkeypatch.setattr(billing, "_notify", lambda *a: None)
    monkeypatch.setattr("app.api.routes.growth.growth", lambda c: SimpleNamespace(plan=lambda code: {"code": code}, activate_paid=activate))
    payment = {"id": "p1", "order_ref": "billing:bp_1", "status": "PAID"}
    _side_by_side(*[lambda: billing.on_payment(None, payment) for _ in range(4)])
    assert begun == ["p1"] and purchase["status"] == "ACTIVE"


# ----------------------------------------------------- the short memory of several processes under a crowd (REVIEW-2)
def test_the_threads_of_one_process_never_fight_for_the_shared_file(tmp_path, monkeypatch):
    """Every page counts there. The file itself gives the turn to whoever looks at the right moment: with 70 people and two
    processes somebody waited five seconds and got an error page."""
    from app.services import shared_memory

    really = shared_memory._Together._open

    def no_patience(self):
        conn = really(self)
        conn.execute("PRAGMA busy_timeout=0")  # meeting another thread at the file is an error at once
        return conn

    monkeypatch.setattr(shared_memory._Together, "_open", no_patience)
    memory = shared_memory._Together(str(tmp_path))

    def person() -> None:
        for _ in range(60):
            memory.change("k", "sum", lambda old: (old or 0) + 1, 60)
            memory.count("pages", "p", 60)

    said = _side_by_side(*[person] * 16)
    assert said == [None] * 16, said
    assert memory.get("k", "sum") == 16 * 60 and memory.count("pages", "p", 60, add=False)[0] == 16 * 60


def test_a_saved_bill_tells_the_other_processes_without_stopping_this_one(tmp_path, monkeypatch):
    """"Something changed in this shop" is written into the shared file; while another process holds it only that note may wait
    (REVIEW-3: it waited on the event loop, and with it every person of this process)."""
    from app.api.shop_changes_middleware import ShopChangesMiddleware
    from app.services import shared_memory, shop_changes

    monkeypatch.setenv(shared_memory.ENV_DIR, str(tmp_path))
    feed = shop_changes.ShopChanges()
    monkeypatch.setattr(shop_changes, "_SHARED", feed)
    assert feed.together
    other = sqlite_defaults._original(feed._shared.path, isolation_level=None)  # another process, in the middle of a step
    other.execute("BEGIN IMMEDIATE")

    async def go():
        bill = asyncio.create_task(_call(ShopChangesMiddleware(_page(0.0, thread=False)), _http("/api/pos/businesses/b1/invoices")))
        late = 0.0
        for _ in range(10):
            at = time.monotonic()
            await asyncio.sleep(0.02)
            late = max(late, time.monotonic() - at)
        other.execute("ROLLBACK")
        await bill
        return late

    late = asyncio.run(go())
    other.close()
    assert late < 0.15, f"everybody else stood still for {late:.1f} s"
    assert feed.version("b1") > 0


def test_bills_saved_at_the_same_moment_wait_in_memory_not_at_the_file(own, monkeypatch):
    """REVIEW-4: with 45 people saving at once the slowest bill waited 1.5 s for a step of 1 ms, only because the file gives the
    turn to whoever looks at the right moment."""
    from app.services.pos_store import PosStore

    store = PosStore.__new__(PosStore)
    store.db_path = own
    real_get = pool._ConnectionPool.get
    monkeypatch.setattr(pool._ConnectionPool, "get", lambda self, **k: real_get(self, **{**k, "timeout": 0.0}))

    def save() -> None:
        for _ in range(30):
            with store._tx() as conn:
                conn.execute("INSERT INTO t(v) VALUES ('bill')")

    said = _side_by_side(*[save] * 12)
    assert said == [None] * 12, said
    with pytest.raises(ValueError):
        with store._tx() as conn:
            conn.execute("INSERT INTO t(v) VALUES ('never')")
            raise ValueError
    assert sqlite3.connect(own).execute("SELECT v, COUNT(*) FROM t WHERE v IN ('bill', 'never') GROUP BY v").fetchall() == [("bill", 360)]

    saving = sqlite_defaults._original(own, isolation_level=None)  # another process saves: one is told at once, nobody is stuck after
    saving.execute("BEGIN IMMEDIATE")
    with pytest.raises(sqlite3.OperationalError):
        with store._tx():
            pass
    saving.execute("ROLLBACK")
    saving.close()
    assert _side_by_side(lambda: save()) == [None], "the turn was given back"


def test_a_video_that_found_no_turn_is_told_try_again_not_unreadable(tmp_path, monkeypatch):
    """REVIEW-5: with two long videos running, the third person was told that HIS video cannot be read, and filmed it again."""
    import base64
    import contextlib
    from types import SimpleNamespace

    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.hands import BUSY
    from app.api.routes.ai_credits import ai_credits
    from app.services import cash_video, pos_menu_video, video_turns
    from app.services.session_tokens import issue_token

    @contextlib.contextmanager
    def no_place(names, wait):
        raise video_turns.Busy(wait)
        yield

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "busy.db"))
    monkeypatch.setattr(video_turns, "places", no_place)
    monkeypatch.setattr(cash_video, "seconds_of", lambda path: 5.0)
    for read in (cash_video.video_frames, pos_menu_video.video_frames):
        with pytest.raises(video_turns.Busy):
            read(b"video", "video/mp4")

    app = create_app()
    box = app.state.container
    monkeypatch.setattr(box, "universal_image_service", SimpleNamespace(anthropic_api_key="k"), raising=False)
    given_back = []
    credits = ai_credits(box)
    monkeypatch.setattr(credits, "release", lambda user, ref: given_back.append(ref))
    me = TestClient(app, raise_server_exceptions=False, headers={
        "Authorization": "Bearer " + issue_token("app-phone-9000000001", box.settings.session_token_secret)})
    video = {"data": base64.b64encode(b"video").decode(), "mime": "video/mp4"}
    for page in ("/api/me/cash-count/video", "/api/me/auto-dub/draft"):
        said = me.post(page, json=video)
        assert (said.status_code, said.json()) == (503, BUSY), page
        assert int(said.headers["retry-after"]) > 0
    assert len(given_back) == 1  # counting has a price once charging is on: nothing was read, nothing is paid
