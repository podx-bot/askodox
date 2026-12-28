"""The server stays alive and heals itself (full audit 2026-12-28): the look at the start, a /health that never waits, a
Range header that cannot stop everybody, work a restart cut in the middle, a payment word that is not lost."""
import asyncio
import hashlib
import hmac
import inspect
import json
import re
import sqlite3
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace

import httpx
import pytest
from fastapi import FastAPI
from fastapi.responses import FileResponse, HTMLResponse, JSONResponse
from fastapi.testclient import TestClient

from app.services import start_check
from app.services.notice_broadcast import NoticeBroadcast, give_back
from app.services.pos_agents import NOT_DONE, PosAgents
from app.services.pos_payment_alerts import PosPaymentAlerts
from app.services.pos_payment_providers import STILL_CHECKING_S, PosPaymentProviders
from app.services.pos_store import PosError, PosStore
from app.services.secret_box import SecretBox
from test_razorpay_test_mode import WH_SECRET, _buy, _captured, _tester, _webhook
from test_razorpay_test_mode import env as gateway  # noqa: F401  (fixture)
from test_sources_workspace_early_access import OWNER, api  # noqa: F401  (fixture)

BACKEND = Path(__file__).resolve().parents[1]
ROOT = BACKEND.parent


# ------------------------------------------------------------------------------------------- /health and the start --

@pytest.fixture()
def fresh(monkeypatch):
    """No look was made in this process; every test leaves it like that."""
    for name in ("ASKODOX_START_CHECK", "ASKODOX_PROCESS_ROLE"):
        monkeypatch.delenv(name, raising=False)
    start_check.forget()
    yield
    start_check.forget()


async def _get(app, path, **kw):
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://t") as client:
        return await client.get(path, **kw)


def test_health_answers_while_every_hand_is_busy(fresh):
    """Forty people waiting for an AI answer hold all forty threads; Railway restarts a server that does not answer."""
    import anyio.to_thread

    from server import app

    async def go():
        limiter = anyio.to_thread.current_default_thread_limiter()
        for _ in range(int(limiter.total_tokens)):
            limiter.acquire_on_behalf_of_nowait(object())
        return [await asyncio.wait_for(_get(app, path), 3) for path in ("/health", "/")]

    health, home = asyncio.run(go())
    assert health.status_code == 200 and set(health.json()) == {"status", "app", "commit"}, "phones read these keys"
    assert health.json()["status"] == "healthy" and home.status_code == 200


def test_the_look_passes_on_this_code_and_every_part_it_names_exists(fresh):
    from server import app

    assert asyncio.run(start_check.look(app)) == []
    assert start_check._make_all(app, start_check.ALSO) == []


def test_health_says_503_until_the_new_version_looked_at_itself(fresh, monkeypatch, capsys):
    from server import app

    answers, wrong = [], [["pos._store:OperationalError"], ["pos._store:OperationalError"], []]

    async def look(_):
        got = await _get(app, "/health")
        answers.append((got.status_code, got.json()["status"], got.headers.get("retry-after")))
        return wrong.pop(0)

    async def no_wait(_):
        answers.append((await _get(app, "/health")).status_code)

    monkeypatch.setattr(start_check, "look", look)
    monkeypatch.setattr(start_check, "ALSO", ())
    assert asyncio.run(start_check.run(app, sleep=no_wait)) is True
    assert answers == [(503, "starting", "3"), 503, (503, "starting", "3"), 503, (503, "starting", "3")]
    done = asyncio.run(_get(app, "/health"))
    assert done.status_code == 200 and done.json()["status"] == "healthy"
    said = capsys.readouterr().out
    assert said.count("ASKODOX START CHECK FAILED what=pos._store:OperationalError") == 1, "told once, not every 2 s"
    assert "ASKODOX START CHECK ok" in said


def test_a_page_that_answers_500_holds_health_back(fresh, monkeypatch):
    from server import app
    from app.api.routes import pos

    def broken(self, user):
        raise sqlite3.OperationalError("no such column: b.kit")

    monkeypatch.setattr(pos.PosStore, "my_businesses", broken)
    assert asyncio.run(start_check.run(app, looks=1)) is False
    got = asyncio.run(_get(app, "/health"))
    assert got.status_code == 503 and got.json()["wrong"] == ["/api/pos/businesses:500"]
    assert "column" not in got.text, "the text of an error is never shown"
    monkeypatch.setenv("ASKODOX_START_CHECK", "tell")
    assert asyncio.run(_get(app, "/health")).status_code == 200, "the owner's way out: only told in the log"


def test_a_broken_corner_is_told_but_never_closes_the_server(fresh, monkeypatch, capsys):
    from server import app

    async def good(_):
        return []

    monkeypatch.setattr(start_check, "look", good)
    monkeypatch.setattr(start_check, "ALSO", (("app.services.pos_returns", "NoSuchName", "store"),))
    assert asyncio.run(start_check.run(app)) is True and start_check.ready()
    assert "also wrong (told only) what=pos_returns.NoSuchName:AttributeError" in capsys.readouterr().out


def test_only_the_first_process_looks(fresh, monkeypatch):
    assert not start_check.wanted(), "tests and `uvicorn server:app` by hand do not look"
    monkeypatch.setenv("ASKODOX_PROCESS_ROLE", "first")
    assert start_check.wanted()
    monkeypatch.setenv("ASKODOX_PROCESS_ROLE", "more")
    assert not start_check.wanted() and start_check.begin(None) is None and start_check.ready()
    monkeypatch.setenv("ASKODOX_PROCESS_ROLE", "first")
    monkeypatch.setenv("ASKODOX_START_CHECK", "no")
    assert not start_check.wanted()


def test_the_look_starts_with_the_server(fresh, monkeypatch):
    from server import start_scheduled_task_runner

    assert "start_check.begin(app)" in inspect.getsource(start_scheduled_task_runner)
    monkeypatch.setenv("ASKODOX_PROCESS_ROLE", "first")
    seen = []

    async def go():
        async def run(app):
            seen.append(app)

        monkeypatch.setattr(start_check, "run", run)
        task = start_check.begin("the app")
        assert start_check.state() == "looking" and not start_check.ready(), "from the first moment, before any request"
        await task

    asyncio.run(go())
    assert seen == ["the app"]


@pytest.mark.parametrize("where", [ROOT / "railway.json", BACKEND / "railway.json"])
def test_railway_gives_time_to_finish_and_does_not_give_up_early(where):
    deploy = json.loads(where.read_text())["deploy"]
    assert deploy["restartPolicyMaxRetries"] >= 10 and deploy["healthcheckPath"] == "/health"
    waits = int(re.search(r"timeout_graceful_shutdown=(\d+)", (BACKEND / "serve.py").read_text()).group(1))
    assert waits < int(deploy["drainingSeconds"]) <= 60, "requests that run get serve.py's time, then the rest is written"


@pytest.mark.parametrize("where", [ROOT / "Dockerfile", BACKEND / "Dockerfile"])
def test_the_image_carries_compiled_code(where):
    lines = where.read_text().splitlines()
    compiled = next(i for i, line in enumerate(lines) if line.startswith("RUN python -m compileall"))
    assert compiled > max(i for i, line in enumerate(lines) if line.startswith("COPY")), "after the code is there"
    # the files are told apart by what is in them: a date changed by the image store must not throw them away
    assert "--invalidation-mode unchecked-hash" in lines[compiled]


# ------------------------------------------------------------------------------------------ what comes from outside --

def _files_app(tmp_path):
    from app.api.body_limit import BodyLimitMiddleware
    from app.api.safe_headers import SafeHeadersMiddleware

    (tmp_path / "f.bin").write_bytes(b"0123456789" * 100)
    app = FastAPI()
    app.add_api_route("/f", lambda: FileResponse(tmp_path / "f.bin"))
    app.add_api_route("/plain", lambda: HTMLResponse("<p>hi"))
    app.add_api_route("/own", lambda: HTMLResponse("<p>hi", headers={"X-Frame-Options": "DENY"}))
    app.add_api_route("/csp", lambda: HTMLResponse("<p>", headers={"Content-Security-Policy": "frame-ancestors 'none'"}))
    app.add_api_route("/half", lambda: HTMLResponse("<p>", headers={"Content-Security-Policy": "script-src 'none'"}))
    app.add_api_route("/json", lambda: JSONResponse({}))
    app.add_middleware(BodyLimitMiddleware, signed_in=lambda headers: False)
    app.add_middleware(SafeHeadersMiddleware)
    return TestClient(app)


def test_a_long_range_header_is_left_out_and_a_normal_one_works(tmp_path):
    web = _files_app(tmp_path)
    one = web.get("/f", headers={"Range": "bytes=5-9"})
    assert one.status_code == 206 and one.content == b"56789"
    assert web.get("/f", headers={"Range": "bytes=0-1,4-5,8-9"}).status_code == 206, "a few pieces are still a normal ask"
    many = "bytes=" + ",".join(f"{i}-{i}" for i in range(0, 32_000, 2))
    began = time.monotonic()
    got = web.get("/f", headers={"Range": many})
    assert got.status_code == 200 and len(got.content) == 1000
    assert time.monotonic() - began < 1.0, "16,000 pieces kept the whole server busy for seconds"
    assert web.get("/f", headers={"Range": "bytes=" + ",".join(["0-0"] * 6)}).status_code == 200


def test_our_pages_are_not_shown_inside_another_site(tmp_path):
    web = _files_app(tmp_path)
    assert web.get("/plain").headers["x-frame-options"] == "SAMEORIGIN"
    assert web.get("/half").headers["x-frame-options"] == "SAMEORIGIN"
    assert web.get("/own").headers.get_list("x-frame-options") == ["DENY"], "a page's own word stays, once"
    assert "x-frame-options" not in web.get("/csp").headers and "x-frame-options" not in web.get("/json").headers


def test_the_payment_and_backup_pages_carry_it():
    from server import app

    web = TestClient(app)
    for path in ("/admin/backup", "/pay/upi/none", "/b/none", "/content"):
        got = web.get(path)
        assert "text/html" in got.headers["content-type"], path
        assert "x-frame-options" in got.headers or "frame-ancestors" in got.headers.get("content-security-policy", ""), path


def test_json_without_its_content_type_is_still_read():
    """A newer FastAPI refuses it (422) unless told otherwise; phones out there and payment companies may send it so."""
    from server import app

    got = TestClient(app).post("/api/out/click", content=b'{"visitor": "test-visitor-1", "url": "https://www.amazon.in/x"}')
    assert "content-type" not in got.request.headers and got.status_code == 200, got.text


def test_every_library_has_one_fixed_version():
    lines = [x.split("#")[0].strip() for x in (BACKEND / "requirements.txt").read_text().splitlines()]
    loose = [x for x in lines if x and not re.fullmatch(r"[A-Za-z0-9_.-]+(\[[a-z,]+\])?==[0-9][0-9A-Za-z.]*", x)]
    assert loose == [], "an open version changes by itself on the day of a deploy"


def test_a_shoot_is_saved_on_a_thread_not_on_the_loop():
    from app.api.routes import studio

    assert not inspect.iscoroutinefunction(studio.upload_shoot), "one staff video stopped every other person's request"


# ------------------------------------------------------------------------------------------ the shop's own Razorpay --

SHOP_OWNER, HOOK = "app-phone-9400000401", "whsec-test-12345"
PAY = {"id": "pay_A1", "amount": 50000, "currency": "INR", "status": "captured"}


class SlowRazorpay:
    """Answers what the list says, then the truth."""

    def __init__(self):
        self.next, self.asked = [], 0

    def __call__(self, method, url, **kw):
        if url.endswith("/payments"):
            return 200, {"items": []}
        self.asked += 1
        said = self.next.pop(0) if self.next else (200, PAY)
        if isinstance(said, BaseException):
            raise said
        return said


@pytest.fixture()
def shop(tmp_path):
    clock = {"now": datetime(2026, 10, 26, 9, 0, tzinfo=timezone.utc)}
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: clock["now"])
    pushes = []
    alerts = PosPaymentAlerts(store, notify=lambda *a: pushes.append(a))
    rzp = SlowRazorpay()
    providers = PosPaymentProviders(store, alerts, SecretBox("k" * 40), http=rzp, env={})
    biz = store.create_business(SHOP_OWNER, {"name": "Test Kirana", "state_code": "37"})["id"]
    alerts.update_settings(biz, SHOP_OWNER, {"enabled": True})
    alerts.register_device(biz, SHOP_OWNER, {"device_key": "owner-phone-1"})
    providers.connect(biz, SHOP_OWNER, {"key_id": "rzp_test_ABCDEF123", "key_secret": "secret-good-123",
                                        "webhook_secret": HOOK}, "https://api.example")

    def hook(event_id="evt_1"):
        body = json.dumps({"event": "qr_code.credited", "payload": {"payment": {"entity": PAY}}}).encode()
        return providers.webhook("razorpay", biz, body, hmac.new(HOOK.encode(), body, hashlib.sha256).hexdigest(), event_id)

    def events():
        return alerts.events(biz, SHOP_OWNER)["events"]

    return SimpleNamespace(rzp=rzp, hook=hook, events=events, pushes=pushes, clock=clock, store=store)


@pytest.mark.parametrize("trouble", [httpx.ReadTimeout("slow"), (502, {}), (429, {}), sqlite3.OperationalError("locked")])
def test_a_payment_word_is_not_lost_when_razorpay_does_not_answer(shop, trouble):
    shop.rzp.next = [trouble]
    with pytest.raises(PosError) as refused:
        shop.hook()
    assert refused.value.status == 503, "anything but 2xx makes Razorpay send it again"
    assert shop.events() == [] and shop.pushes == []
    assert shop.hook()["outcome"] == "recorded"  # the same event, sent again
    assert len(shop.events()) == 1 and len(shop.pushes) == 1
    assert shop.hook()["outcome"] == "replay" and len(shop.pushes) == 1, "spoken once"


def test_an_event_cut_by_a_restart_runs_again_but_never_twice_at_once(shop):
    shop.rzp.next = [KeyboardInterrupt()]  # the process ends in the middle: nothing after it runs
    with pytest.raises(KeyboardInterrupt):
        shop.hook()
    with pytest.raises(PosError) as busy:
        shop.hook()
    assert (busy.value.status, busy.value.code, shop.rzp.asked) == (503, "still_checking", 1)
    shop.clock["now"] += timedelta(seconds=STILL_CHECKING_S + 1)
    assert shop.hook()["outcome"] == "recorded" and len(shop.pushes) == 1


def test_not_known_to_razorpay_stays_a_200_and_may_be_asked_again(shop):
    shop.rzp.next = [(404, {}), (401, {})]
    assert shop.hook()["outcome"] == "verify_failed" and shop.hook()["outcome"] == "verify_failed"
    assert shop.hook()["outcome"] == "recorded"


def test_a_plan_payment_seen_but_not_booked_is_booked_when_it_comes_again(gateway, monkeypatch):  # noqa: F811
    client, container, _ = gateway
    monkeypatch.setenv("RAZORPAY_WEBHOOK_SECRET", WH_SECRET)
    container.platform = None
    _, me = _tester(client, container)
    out, _ = _buy(client, me)
    order_id = out["checkout"]["order_id"]
    from app.api.routes.platform import platform

    repo = platform(container).payments.repo
    with sqlite3.connect(container.settings.database_path) as conn:
        conn.row_factory = sqlite3.Row
        payment_id = conn.execute("SELECT id FROM pf_payments ORDER BY created_at DESC LIMIT 1").fetchone()["id"]
    assert repo.seen_webhook("razorpay", "evt_cut", payment_id=payment_id, event="payment.captured") is False
    event = _captured(order_id, "pay_CUT1", 49900)
    assert _webhook(client, event, "evt_cut").json()["status"] == "PAID", "the server stopped after the mark"
    assert _webhook(client, event, "evt_cut").json()["duplicate"] is True


# --------------------------------------------------------------------------------------- work a restart cut in half --

NOON = datetime(2026, 11, 24, 6, 30, tzinfo=timezone.utc)  # 12:00 IST
SETTINGS = {"notices.rate_paise": 5, "notices.max_recipients": 1000, "notices.per_day_sender": 3,
            "notices.per_day_receiver": 3}


class Push:
    def __init__(self, had=(), dies_after=99):
        self.had, self.asked, self.dies_after = set(had), [], dies_after

    def already_sent(self, user_id, event_key):
        return user_id in self.had

    def notify(self, user_id, **kw):
        if len(self.asked) >= self.dies_after:
            raise KeyboardInterrupt
        self.asked.append(user_id)
        if user_id in self.had or user_id == "nophone":
            return 0  # as push_service: who has it already is not sent again
        self.had.add(user_id)
        return 1


class Credits:
    def __init__(self):
        self.back = {}

    def refund_unused(self, user, ref, paise, *, feature):
        self.back.setdefault(ref, paise)  # once per reference, as the ledger
        return True


@pytest.fixture()
def cast(tmp_path):
    path = str(tmp_path / "n.db")
    with sqlite3.connect(path) as conn:
        conn.executescript("CREATE TABLE pos_businesses (id TEXT, owner_user_id TEXT, name TEXT);"
                           "CREATE TABLE shop_follows (business_id TEXT, app_user_id TEXT);"
                           "CREATE TABLE user_profiles (user_id TEXT, latitude REAL, longitude REAL);"
                           "CREATE TABLE push_tokens (user_id TEXT, token TEXT);"
                           "INSERT INTO pos_businesses VALUES ('b1', 'owner', 'Test Stores');")
        for person in ("f0", "f1", "f2", "f3", "nophone"):
            conn.execute("INSERT INTO shop_follows VALUES ('b1', ?)", (person,))
            conn.execute("INSERT INTO push_tokens VALUES (?, 't')", (person,))
    clock = {"now": NOON}
    svc = NoticeBroadcast(path, setting=lambda k: SETTINGS[k], clock=lambda: clock["now"])
    made = svc.create("owner", title="Offer", body="Tiffin 20% off today", audience="followers", business_id="b1",
                      client_txn_id="t1", charge=lambda ref, paise: {"charged": True, "paise": paise})
    return SimpleNamespace(svc=svc, id=made["id"], clock=clock, path=path)


def _cut(cast, push):
    with pytest.raises(KeyboardInterrupt):
        cast.svc.deliver(cast.id, push)
    assert cast.svc.get_own(cast.id, "owner")["status"] == "sending"


def _people(cast):
    with sqlite3.connect(cast.path) as conn:
        return {r[0] for r in conn.execute("SELECT user_id FROM notice_deliveries")}


def test_a_paid_notification_cut_in_the_middle_goes_on_without_asking_anybody_twice(cast):
    push, credits = Push(dies_after=2), Credits()
    _cut(cast, push)
    first = list(push.asked)
    assert cast.svc.unfinished(push, credits, wait=True) == 0, "it may still be running: not touched for ten minutes"
    cast.clock["now"] += timedelta(minutes=11)
    push.dies_after = 99
    assert cast.svc.unfinished(push, credits, wait=True) == 1
    assert sorted(push.asked) == ["f0", "f1", "f2", "f3", "nophone"] and push.asked[:2] == first
    mine = cast.svc.get_own(cast.id, "owner")
    assert (mine["status"], mine["reached"], mine["cost_paise"]) == ("sent", 4, 20)
    assert credits.back == {f"notice:{cast.id}": 5} and _people(cast) == {"f0", "f1", "f2", "f3"}
    assert cast.svc.unfinished(push, credits, wait=True) == 0, "finished"


def test_who_got_it_just_before_the_cut_is_counted_and_keeps_it(cast):
    """The push went out, the server stopped before it was written down (also every row of the older version)."""
    push, credits = Push(had={"f0", "f1"}), Credits()
    cast.clock["now"] += timedelta(minutes=11)
    cast.svc.unfinished(push, credits, wait=True)
    assert "f0" not in push.asked and "f1" not in push.asked
    assert _people(cast) == {"f0", "f1", "f2", "f3"} and credits.back == {f"notice:{cast.id}": 5}


@pytest.mark.parametrize("later", [timedelta(hours=10), timedelta(days=1)])  # 22:00 the same day / noon the next day
def test_too_late_only_the_money_goes_back(cast, later):
    push, credits = Push(dies_after=2), Credits()
    _cut(cast, push)
    asked, push.dies_after = list(push.asked), 99
    cast.clock["now"] += later
    assert cast.svc.unfinished(push, credits, wait=True) == 1
    assert push.asked == asked, "nobody is woken at night or told of yesterday's offer"
    got = len(set(asked) - {"nophone"})
    assert credits.back == {f"notice:{cast.id}": 25 - 5 * got}
    assert cast.svc.get_own(cast.id, "owner")["status"] == "sent"


def test_two_processes_one_of_them_goes_on(cast):
    cast.clock["now"] += timedelta(minutes=11)
    other = NoticeBroadcast(cast.path, setting=lambda k: SETTINGS[k], clock=lambda: cast.clock["now"])
    seen = []

    class Watching(Push):
        def notify(self, user_id, **kw):
            seen.append(other.unfinished(Push(), Credits(), wait=True))
            return super().notify(user_id, **kw)

    assert cast.svc.unfinished(Watching(), Credits(), wait=True) == 1
    assert set(seen) == {0}


def test_the_price_of_the_day_it_was_paid_counts(cast, monkeypatch):
    monkeypatch.setitem(SETTINGS, "notices.rate_paise", 50)
    back = []
    cast.svc.deliver(cast.id, Push(), on_unused=back.append)
    assert back == [5]


def test_the_real_push_service_remembers_who_has_it(tmp_path):
    from app.services.push_service import PushService

    push = PushService(str(tmp_path / "p.db"))
    assert push.already_sent("app-phone-919000000001", "notice:n1") is False
    with sqlite3.connect(tmp_path / "p.db") as conn:
        cols = [r[1] for r in conn.execute("PRAGMA table_info(push_sent)")]
        row = {"user_id": "app-phone-919000000001", "event_key": "notice:n1"}
        conn.execute(f"INSERT INTO push_sent ({','.join(cols)}) VALUES ({','.join('?' * len(cols))})",
                     [row.get(c, "2026-12-28T00:00:00+00:00") for c in cols])
    assert push.already_sent("app-phone-919000000001", "notice:n1") is True


@pytest.fixture()
def desk(tmp_path):
    clock = {"now": datetime(2026, 10, 27, 6, 0, tzinfo=timezone.utc)}
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: clock["now"])
    biz = store.create_business(SHOP_OWNER, {"name": "Test Kirana", "registration_type": "unregistered",
                                             "state_code": "36", "template": "kirana", "invoice_prefix": "TK"})["id"]
    store.set_member(biz, SHOP_OWNER, "9500000004", "accountant")
    rice = store.add_product(biz, SHOP_OWNER, {"name": "Rice", "unit": "pcs", "price_paise": 100000})
    cust = store.add_customer(biz, SHOP_OWNER, {"name": "Test Customer", "phone": "9000000001"})["id"]
    store.create_invoice(biz, SHOP_OWNER, {"client_txn_id": "test-bill-1", "customer_id": cust, "payments": [],
                                           "lines": [{"product_id": rice["id"], "qty_milli": 1000}]})
    agents = PosAgents(store)

    def propose():
        return agents.propose(biz, "app-phone-9500000004", "finance", "record_payment",
                              {"customer_id": cust, "amount_paise": 40000, "method": "cash"})["id"]

    return SimpleNamespace(store=store, agents=agents, biz=biz, cust=cust, clock=clock, propose=propose)


def test_an_agent_action_cut_in_the_middle_ends(desk):
    before, after = desk.propose(), desk.propose()
    done = desk.agents.decide(desk.biz, SHOP_OWNER, after, True)
    assert done["status"] == "DONE"
    with desk.store._tx() as conn:  # the first never began; the second was booked but its end was not written
        conn.execute("UPDATE pos_agent_actions SET status = 'RUNNING', decided_at = ?, result = NULL WHERE id IN (?, ?)",
                     (desk.clock["now"].isoformat(), before, after))
    assert desk.agents.unfinished() == 0, "it may still be running"
    desk.clock["now"] += timedelta(minutes=11)
    assert desk.agents.unfinished() == 2
    first, second = (desk.agents.action(desk.biz, SHOP_OWNER, i) for i in (before, after))
    assert (first["status"], first["error"]) == ("FAILED", NOT_DONE)
    assert second["status"] == "DONE" and second["result"]["payment_id"]
    assert desk.store.customer(desk.biz, SHOP_OWNER, desk.cust)["balance_paise"] == 60000, "nothing is booked by itself"


def test_a_busy_database_does_not_leave_an_action_running(desk, monkeypatch):
    def busy(*a, **k):
        raise sqlite3.OperationalError("database is locked")

    monkeypatch.setattr(desk.store, "collect", busy)
    out = desk.agents.decide(desk.biz, SHOP_OWNER, desk.propose(), True)
    assert out["status"] == "FAILED" and out["error"] == NOT_DONE


def test_a_video_cut_in_the_middle_can_be_made_again(api, tmp_path, monkeypatch):  # noqa: F811
    from app.api.routes.platform import platform
    from app.services import unfinished_work
    from app.services.studio_store import StudioStore

    _, container, _ = api
    shoot = StudioStore(container.settings.database_path)
    monkeypatch.setattr(container, "studio_store", shoot, raising=False)
    made = shoot.create({"title": "Kurti", "store": "Meesho"}, actor="staff-1")
    with sqlite3.connect(container.settings.database_path) as conn:
        conn.execute("UPDATE studio_purchases SET edit_status = 'MAKING' WHERE id = ?", (made["id"],))
    stem = "ab" * 16
    folder = tmp_path / "video_uploads"
    folder.mkdir(exist_ok=True)
    (folder / f"{stem}.part.mp4").write_bytes(b"half")
    repo = platform(container).resources.repo
    video = repo.create("videos", "vid", name="AI video", actor="staff-1", status="DRAFT",
                        data={"url": f"/media/videos/{stem}.mp4", "reel": {"status": "MAKING"}})
    now = datetime.now(timezone.utc)
    soon = unfinished_work.run(container, now)
    assert soon["studio_edits"] == 0 and soon["staff_videos"] == 0, "it may still be being made"
    late = unfinished_work.run(container, now + timedelta(minutes=31))
    assert late["studio_edits"] == 1 and late["staff_videos"] == 1
    assert all(isinstance(v, int) for v in late.values()), late
    assert shoot.get(made["id"])["edit_status"] == "FAILED"
    reel = repo.get(video["id"])["data"]["reel"]
    assert reel["status"] == "FAILED" and reel["reason"]
    assert not list(folder.glob(stem + "*")), "the half-made file does not fill the disk"


def test_the_job_that_looks_after_it_runs_in_the_first_process():
    from app.services.periodic_jobs import default_jobs, own_memory_jobs

    assert "unfinished" in [job[0] for job in default_jobs()]
    assert "unfinished" not in [job[0] for job in own_memory_jobs()]


def test_one_kind_that_fails_never_hides_the_others(monkeypatch):
    from app.services import unfinished_work

    def broken(container, now):
        raise RuntimeError

    monkeypatch.setattr(unfinished_work, "KINDS", (("a", broken), ("b", lambda c, n: 2)))
    assert unfinished_work.run(None) == {"a": "RuntimeError", "b": 2}


def test_what_is_given_back_goes_once_to_the_sender():
    credits = Credits()
    give_back(credits, "owner", "n1")(10)
    assert credits.back == {"notice:n1": 10}
