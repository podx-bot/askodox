"""Full audit 2026-12-28: what costs money has a limit, what is huge is refused before it is read, and an address nobody
needs is shut."""
from __future__ import annotations

import asyncio
import base64

import pytest
from fastapi.testclient import TestClient

import server
from app.api import body_limit
from app.services import deep_think, elevenlabs_tts, external_call_budget, paid_guard, rate_limit
from app.services.session_tokens import issue_token as create_token
from app.services.shared_memory import shared

container = server.app.state.container


@pytest.fixture(autouse=True)
def _fresh():
    rate_limit.reset_for_tests()
    external_call_budget.reset_for_tests()
    yield
    rate_limit.reset_for_tests()
    external_call_budget.reset_for_tests()


@pytest.fixture()
def api():
    return TestClient(server.app)


def _me(number: str = "9812300001") -> dict[str, str]:
    return {"Authorization": "Bearer " + create_token(f"app-phone-{number}", container.settings.session_token_secret)}


class _Voice(elevenlabs_tts.ElevenLabsTTS):
    def __init__(self, folder: str) -> None:
        super().__init__(key="k", cache_dir=folder)
        self.paid: list[int] = []

    def _http(self):
        voice = self

        class Client:
            def post(self, url, json=None, **kw):
                voice.paid.append(len(json["text"]))
                return type("R", (), {"status_code": 200, "content": b"mp3" * 10, "text": ""})()

        return Client()


@pytest.fixture()
def voice(tmp_path, monkeypatch):
    made = _Voice(str(tmp_path / "tts_cache"))
    monkeypatch.setattr(container, "elevenlabs_tts", made, raising=False)
    return made


def test_a_stranger_cannot_buy_voice_without_end(api, voice, monkeypatch):
    monkeypatch.setitem(paid_guard.CAPS, "say", {**paid_guard.CAPS["say"], "guest_minute": 5000})
    said = [api.post("/api/in-app/voice/speak", json={"text": f"{i} " + "అ" * 1000}).status_code for i in range(8)]
    assert said == [200] * 4 + [429] * 4
    assert sum(voice.paid) <= 5000


def test_a_kept_line_is_free_and_short_payment_lines_have_their_own_count(api, voice, monkeypatch):
    monkeypatch.setitem(paid_guard.CAPS, "say", {**paid_guard.CAPS["say"], "guest_minute": 1})
    monkeypatch.setitem(paid_guard.CAPS, "say_short", {**paid_guard.CAPS["say_short"], "guest_minute": 30})
    for _ in range(40):  # a new phone fetches the same short lines everybody has
        assert api.post("/api/in-app/voice/speak", json={"text": "వంద రూపాయలు వచ్చాయి"}).status_code == 200
    assert len(voice.paid) == 1
    assert api.post("/api/in-app/voice/speak", json={"text": "అ" * 300}).status_code == 429  # long texts: their own count


def test_a_long_text_called_a_guide_is_not_kept_for_ever(voice):
    voice.synthesize("అ" * 2000, keep=True)
    voice.synthesize("ఈ పేజీలో బిల్లు వేయొచ్చు", keep=True)
    import pathlib

    assert len(list(pathlib.Path(voice.cache_dir).rglob("*.mp3"))) == 1


def test_listening_has_a_limit_and_a_size(api, monkeypatch):
    from app.services import elevenlabs_stt

    asked = []
    monkeypatch.setattr(elevenlabs_stt, "transcribe", lambda data, **kw: asked.append(1) or {"success": True, "transcript": "hello"})
    monkeypatch.setitem(paid_guard.CAPS, "listen", {**paid_guard.CAPS["listen"], "guest_minute": 3})
    codes = [api.post("/api/in-app/voice/transcribe", files={"audio": ("a.m4a", b"x" * 50, "audio/mp4")}).status_code
             for _ in range(5)]
    assert codes == [200, 200, 200, 429, 429] and len(asked) == 3
    rate_limit.reset_for_tests()
    big = api.post("/api/in-app/voice/transcribe", files={"audio": ("a.m4a", b"x" * (11 * 1024 * 1024), "audio/mp4")})
    assert big.status_code == 413 and len(asked) == 3


def test_old_and_new_photo_doors_share_one_count(api, monkeypatch):
    read = []

    class Eyes:
        def analyze(self, **kw):
            read.append(1)
            return {"summary": "a cup"}

    monkeypatch.setattr(container, "universal_image_service", Eyes(), raising=False)
    monkeypatch.setitem(paid_guard.CAPS, "read", {**paid_guard.CAPS["read"], "guest_minute": 4})
    body = {"image_base64": base64.b64encode(b"picture").decode()}
    codes = [api.post("/vision/analyze", json=body).status_code for _ in range(6)]
    assert codes == [200] * 4 + [429] * 2 and len(read) == 4
    assert api.post("/api/attachments/analyze", json={
        "file_base64": base64.b64encode(b"a,b\n1,2").decode(), "filename": "a.csv", "mime_type": "text/csv"}).status_code == 429
    # a signed-in person is counted by the person, not by the address the stranger used up
    assert api.post("/vision/analyze", json=body, headers=_me()).status_code == 200


def test_all_guests_together_have_one_ceiling_and_the_owner_hears_of_it(monkeypatch):
    class Asked:
        def __init__(self, ip):
            self.headers = {"x-real-ip": ip}
            self.client = None

    monkeypatch.setitem(paid_guard.CAPS, "search", {**paid_guard.CAPS["search"], "guests_hour": 5})
    got = [paid_guard.allowed(Asked(f"10.0.0.{i}"), "search") for i in range(8)]
    assert got == [True] * 5 + [False] * 3
    assert paid_guard.reached() == ["search"]


def test_one_ipv6_line_is_one_caller():
    class Asked:
        client = None

        def __init__(self, ip):
            self.headers = {"x-real-ip": ip}

    a, b = (rate_limit.client_key(Asked(ip)) for ip in ("2401:4900:1:2::9", "2401:4900:1:2:aaaa:bbbb:cccc:1"))
    assert a == b != rate_limit.client_key(Asked("2401:4900:1:3::9"))
    assert rate_limit.client_key(Asked("49.37.1.2")) == "49.37.1.2"


def test_the_day_limit_stops_paid_searches_guests_first(monkeypatch):
    from app.services import ai_usage_meter

    monkeypatch.setenv("ASKODOX_SEARCH_DAY_MAX_INR", "10")
    bought = []

    def search(word):
        return external_call_budget.cached_call("google_places", (word,), lambda: bought.append(word) or {"places": [1]})

    search("a")  # Rs 2.70, guests may use Rs 4 of the 10
    with pytest.raises(external_call_budget.DayLimitReached):
        search("b")
    assert search("a") == {"places": [1]}  # what is kept is still answered
    token = ai_usage_meter.bind_user("app-phone-9812300001")
    try:
        search("c"), search("d")
        with pytest.raises(ValueError):
            search("e")
    finally:
        ai_usage_meter.reset_user(token)
    assert bought == ["a", "c", "d"]
    assert "search_day" in paid_guard.reached()


def test_a_guest_who_asks_for_the_big_answer_too_often_gets_the_ordinary_one():
    left = [2]

    def may():
        left[0] -= 1
        return left[0] >= 0

    deep_think.ask_first(may)
    assert [deep_think.may_go() for _ in range(3)] == [True, True, False]
    deep_think.ask_first(None)
    assert deep_think.may_go()


def test_the_talk_so_far_is_cut_not_refused(api, monkeypatch):
    seen = {}

    def decide(message, history=None, **kw):
        seen["history"] = history
        return None

    monkeypatch.setattr(container.universal_ai_assistant_service, "decide", decide)
    turns = [{"role": "user", "text": "x" * 60_000}] * 100
    got = api.post("/api/in-app/assistant", json={"message": "hello there friend", "history": turns}, headers=_me())
    assert got.status_code == 200
    assert not seen or all(len(t["text"]) <= 16_000 for t in seen["history"])


def test_support_tickets_from_a_script_stop_and_stay_small(api, monkeypatch):
    from app.services import support_alerts

    told = []
    monkeypatch.setattr(support_alerts, "notify_ticket", lambda *a, **k: told.append(1))
    body = {"issue": "money not back", "category": "P" * 5000, "requirement": {"note": "z" * 900_000},
            "conversation": [{"role": "user", "text": "y" * 3900}] * 60}
    first = api.post("/api/in-app/support/escalate", json=body)
    assert first.status_code == 200
    from app.api.routes.in_app_assistant import _support_repository

    kept = _support_repository(container).get(first.json()["case_id"])
    assert len(str(kept)) < 200_000 and len(kept["category"]) == 80
    codes = [api.post("/api/in-app/support/escalate", json={"issue": "again"}).status_code for _ in range(8)]
    assert codes.count(200) == 5 and codes[-1] == 429 and len(told) == 6


def test_a_huge_request_from_a_stranger_is_refused_before_it_is_read(api):
    got = api.post("/api/rights/help", content=b'{"text":"' + b"a" * (3 * 1024 * 1024) + b'"}',
                   headers={"content-type": "application/json"})
    assert got.status_code == 413 and "పెద్దగా" in got.json()["message_te"]
    assert api.post("/api/rights/help", json={"text": "police stopped my bike"}).status_code == 200


def _through(headers, pieces, *, path="/x", signed=False, app=None):
    async def reads(scope, receive, send):
        total = 0
        while True:
            message = await receive()
            total += len(message.get("body") or b"")
            if not message.get("more_body"):
                break
        await send({"type": "http.response.start", "status": 200, "headers": []})
        await send({"type": "http.response.body", "body": str(total).encode()})

    gate = body_limit.BodyLimitMiddleware(app or reads, signed_in=lambda h: signed)
    sent, left = [], list(pieces)

    async def receive():
        body = left.pop(0)
        return {"type": "http.request", "body": body, "more_body": bool(left)}

    async def send(message):
        sent.append(message)

    asyncio.run(gate({"type": "http", "method": "POST", "path": path, "headers": headers}, receive, send))
    assert gate.coming == 0
    return sent[0]["status"], sent[-1]["body"]


def test_the_size_is_also_counted_when_the_sender_does_not_say_it():
    piece = b"a" * (1024 * 1024)
    assert _through([], [piece] * 3)[0] == 413
    assert _through([(b"content-length", b"10")], [piece] * 3)[0] == 413  # a false small number helps nobody
    assert _through([], [piece] * 3, signed=True) == (200, str(3 * 1024 * 1024).encode())
    assert _through([], [piece] * 3, path="/api/attachments/analyze")[0] == 200


def test_many_huge_requests_at_once_wait_their_turn():
    gate = body_limit.BodyLimitMiddleware(None, signed_in=lambda h: True)
    gate.coming = body_limit.TOGETHER
    sent = []

    async def send(message):
        sent.append(message)

    asyncio.run(gate({"type": "http", "method": "POST", "path": "/api/me/x",
                      "headers": [(b"content-length", b"50000000"), (b"content-type", b"application/json")]}, None, send))
    assert sent[0]["status"] == 503


def test_every_open_door_for_files_is_in_the_table():
    """A page where guests send files must be named in `DOORS`, else a real photo is refused."""
    from fastapi.routing import APIRoute

    doors = [r.path for r in server.app.routes if isinstance(r, APIRoute) and any(
        "UploadFile" in str(getattr(p.field_info, "annotation", "")) for p in r.dependant.body_params)]
    open_ones = [p for p in doors if not p.startswith(("/api/me/", "/admin/", "/api/pos/businesses/"))]
    assert open_ones, "the search itself must find something"
    signed_only = {"/api/videos/upload"}
    missing = [p for p in open_ones if p not in signed_only and body_limit.limit_for(p, False) == body_limit.GUEST]
    assert not missing, missing


def test_every_answer_carries_the_safety_words(api):
    got = api.get("/health")
    assert got.headers["x-content-type-options"] == "nosniff"
    assert "max-age" in got.headers["strict-transport-security"]


def test_the_real_server_does_not_show_its_map(monkeypatch):
    from app.api import app_factory

    monkeypatch.setenv("APP_ENV", "production")
    assert app_factory.on_real_server()
    source = open(app_factory.__file__).read()
    assert '"openapi_url": None' in source and "**shut" in source


def test_inner_pages_for_staff_only(api):
    assert api.get("/debug/whatsapp-diagnostics").status_code == 401
    assert api.get("/debug/voice-readiness").status_code == 401


def test_forged_whatsapp_messages_are_refused_on_the_real_server(api, monkeypatch):
    from app.api.routes import fast_webhook

    monkeypatch.setenv("APP_ENV", "production")
    assert not fast_webhook._signature_ok(container, b"{}", "")


def test_a_big_extra_detail_is_not_stored_whole():
    from app.repositories.command_center_repository import TRACE_ROOM, small_json

    kept = small_json({"slots": {"note": "n" * 5_000_000, **{f"k{i}": "v" * 900 for i in range(400)}}, "query": "tea"})
    assert len(kept) <= TRACE_ROOM and '"tea"' in kept


def test_sums_are_the_same_with_one_process_or_many(tmp_path, monkeypatch):
    for folder in ("", str(tmp_path)):
        monkeypatch.setenv("ASKODOX_SHARED_DIR", folder)
        store = shared()
        assert [store.add_up("t", "me", 4, 60, limit=10) for _ in range(4)] == [False, False, True, True]
        assert not store.add_up("t", "me", 2, 60, limit=10)
