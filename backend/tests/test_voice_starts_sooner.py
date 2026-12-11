"""Speed fix 3 (owner 2026-12-10): ElevenLabs calls share one keep-alive connection pool."""

from __future__ import annotations

import threading

import httpx

from app.services import elevenlabs_tts
from app.services.elevenlabs_tts import ElevenLabsTTS


def _transport(log: list[str], *, drop_first: bool = False):
    state = {"dropped": not drop_first}

    def handler(request: httpx.Request) -> httpx.Response:
        log.append(str(request.url))
        if not state["dropped"]:
            state["dropped"] = True
            raise httpx.RemoteProtocolError("Server disconnected without sending a response.", request=request)
        return httpx.Response(200, content=b"ID3fake-mp3")

    return httpx.MockTransport(handler)


def _patch_client(monkeypatch, transport) -> list[httpx.Client]:
    made: list[httpx.Client] = []
    real = httpx.Client

    def factory(*args, **kwargs):
        kwargs.pop("transport", None)
        client = real(*args, transport=transport, **kwargs)
        made.append(client)
        return client

    monkeypatch.setattr(elevenlabs_tts.httpx, "Client", factory)
    return made


def test_cold_lines_reuse_one_open_client(monkeypatch):
    log: list[str] = []
    made = _patch_client(monkeypatch, _transport(log))
    tts = ElevenLabsTTS("k")
    assert tts.synthesize("first line")["success"]
    assert tts.synthesize("second line")["success"]
    assert len(log) == 2, "both lines went to ElevenLabs"
    assert len(made) == 1, "one client for both, not one per line"
    assert not made[0].is_closed, "the pool stays open for the next line"


def test_a_cached_line_makes_no_client(monkeypatch):
    log: list[str] = []
    made = _patch_client(monkeypatch, _transport(log))
    tts = ElevenLabsTTS("k")
    assert tts.synthesize("same line")["success"]
    assert tts.synthesize("same line")["cache_hit"] is True
    assert len(log) == 1 and len(made) == 1


def test_a_client_passed_in_is_used_as_is(monkeypatch):
    made = _patch_client(monkeypatch, _transport([]))

    class Fake:
        def __init__(self):
            self.calls = 0

        def post(self, url, **kwargs):
            self.calls += 1
            return httpx.Response(200, content=b"ID3")

    fake = Fake()
    assert ElevenLabsTTS("k", client=fake).synthesize("hello")["success"]
    assert fake.calls == 1 and made == []


def test_a_connection_ElevenLabs_already_closed_is_asked_once_more(monkeypatch):
    log: list[str] = []
    _patch_client(monkeypatch, _transport(log, drop_first=True))
    result = ElevenLabsTTS("k").synthesize("line after a quiet minute")
    assert result["success"] and len(log) == 2


def test_parallel_lines_share_the_pool(monkeypatch):
    log: list[str] = []
    made = _patch_client(monkeypatch, _transport(log))
    tts = ElevenLabsTTS("k")
    results = []
    threads = [threading.Thread(target=lambda i=i: results.append(tts.synthesize(f"part {i}"))) for i in range(6)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert len(results) == 6 and all(r["success"] for r in results)
    assert len(made) == 1


def test_a_voice_cut_off_part_way_is_not_asked_again(monkeypatch):
    log: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        log.append(str(request.url))
        raise httpx.RemoteProtocolError("peer closed connection without sending complete message body", request=request)

    _patch_client(monkeypatch, httpx.MockTransport(handler))
    result = ElevenLabsTTS("k").synthesize("a line that was already made")
    assert not result["success"] and result["status"] == "ELEVENLABS_ERROR"
    assert len(log) == 1, "already made and paid for: never asked twice"


def test_a_one_off_client_closes_its_pool(monkeypatch):
    made = _patch_client(monkeypatch, _transport([]))
    tts = ElevenLabsTTS("k")
    assert tts.synthesize("product video line")["success"]
    tts.close()
    assert made[0].is_closed
    assert tts.synthesize("another line")["success"], "a closed pool is made again when needed"
    assert len(made) == 2
