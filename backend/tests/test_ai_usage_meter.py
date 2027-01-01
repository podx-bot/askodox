"""AI usage metering: provider-reported counts through the one httpx hook, cost estimate, suggested rate."""
import io
import json
import wave

import httpx

import pytest

from app.services import ai_usage_meter as meter


@pytest.fixture(autouse=True)
def _keep_meter_target():
    before = meter._state.get("db")
    yield
    meter._state["db"] = before


def _wav(seconds: float) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(b"\0\0" * int(16000 * seconds))
    return buf.getvalue()


def _handler(request: httpx.Request) -> httpx.Response:
    host, path = request.url.host, request.url.path
    if host == "generativelanguage.googleapis.com":
        return httpx.Response(200, json={"usageMetadata": {"promptTokenCount": 4000, "candidatesTokenCount": 400,
                                                           "thoughtsTokenCount": 100}})
    if host == "api.openai.com":
        return httpx.Response(200, json={"usage": {"input_tokens": 1000, "output_tokens": 200}})
    if host == "api.sarvam.ai":
        return httpx.Response(200, json={"transcript": "x"} if "speech-to-text" in path else {"audios": []})
    if host == "api.search.brave.com":
        return httpx.Response(200, json={"web": {"results": []}})
    return httpx.Response(404)


def test_every_provider_is_counted_without_content(tmp_path, monkeypatch):
    monkeypatch.setattr(meter, "india_day", lambda ago=0: "2026-12-29")  # the prices of that day
    db = str(tmp_path / "m.db")
    meter.install(db)
    client = httpx.Client(transport=httpx.MockTransport(_handler))
    url = "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.6-flash:generateContent"
    client.post(url, json={"contents": [{"parts": [{"text": "chicken 1 kg"}]}]})
    client.post(url, json={"contents": [{"parts": [{"inline_data": {"mime_type": "image/jpeg", "data": "AAA"}}]}]})
    client.post("https://api.openai.com/v1/responses", json={"model": "gpt-5", "input": "hi"})
    client.post("https://api.sarvam.ai/speech-to-text", files={"file": ("a.wav", _wav(15.0), "audio/wav")})
    client.post("https://api.sarvam.ai/text-to-speech/stream", json={"text": "x" * 400, "model": "bulbul:v3"})
    client.get("https://api.search.brave.com/res/v1/web/search", params={"q": "ac shop"})
    client.get("https://example.com/")  # not a provider: ignored
    out = meter.report(db, days=1)
    feats = {f["feature"]: f for f in out["features"]}
    assert set(feats) == {"chat", "image", "voice_in", "voice_out", "web_search"}
    rows = {(r["feature"], r["provider"]): r for r in out["rows"]}
    gem = rows[("chat", "gemini")]
    assert gem["input_tokens"] == 4000 and gem["output_tokens"] == 500 and gem["model"] == "gemini-3.6-flash"
    assert rows[("voice_in", "sarvam")]["seconds"] == 15.0
    assert rows[("voice_out", "sarvam")]["chars"] == 400
    # Gemini chat: (4000*0.75 + 500*3.75)/1e6 USD * 88 * 1.18 GST = ~0.506 INR
    assert abs(gem["cost_inr"] - 0.51) < 0.01
    assert abs(rows[("voice_out", "sarvam")]["cost_inr"] - 1.2) < 0.001
    assert out["markup"] == 2.06
    assert feats["voice_out"]["suggested_rate_paise"] == 248
    with __import__("sqlite3").connect(db) as conn:
        dump = json.dumps(conn.execute("SELECT * FROM ai_usage_daily").fetchall())
    assert "chicken" not in dump and "ac shop" not in dump, "only counts are stored"


def test_prices_are_editable_and_validated(tmp_path):
    db = str(tmp_path / "p.db")
    p = meter.save_prices(db, {"usd_inr": 90, "tokens_usd_per_million": {"claude-haiku-5-5": [0.1, 0.5]}}, actor="s:1")
    assert p["usd_inr"] == 90 and p["tokens_usd_per_million"]["default"] == [1.0, 5.0] and p["updated_by"] == "s:1"
    for bad in ({"nope": 1}, {"usd_inr": -1}, {"tokens_usd_per_million": {"x": [5000, 1]}}):
        try:
            meter.save_prices(db, bad, actor="s:1")
            raise AssertionError(bad)
        except ValueError:
            pass


def test_admin_cost_route_needs_staff():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    assert client.get("/admin/cc/ai-credits/costs").status_code in (401, 403)
    assert client.put("/admin/cc/ai-credits/prices", json={"usd_inr": 1}).status_code in (401, 403)


# ---------------------------------------------------------------- per-user trial meter (owner 2026-11-24) --
def _gem(client: httpx.Client, media: bool = False) -> None:
    part = {"inline_data": {"mime_type": "image/jpeg", "data": "AAA"}} if media else {"text": "hi"}
    client.post("https://generativelanguage.googleapis.com/v1beta/models/gemini-3.6-flash:generateContent",
                json={"contents": [{"parts": [part]}]})


def test_calls_are_attributed_to_the_bound_user_across_threads(tmp_path):
    import concurrent.futures
    import sqlite3
    import threading

    db = str(tmp_path / "u.db")
    meter.install(db)
    client = httpx.Client(transport=httpx.MockTransport(_handler))
    _gem(client)  # no user bound: counted in the app total only
    token = meter.bind_user("app-phone-9000000001")
    try:
        _gem(client)
        _gem(client)  # same request, same group -> still ONE use
        t = threading.Thread(target=meter.carry(_gem), args=(client,))
        t.start()
        t.join()
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            pool.submit(meter.carry(_gem), client, True).result()
            pool.submit(_gem, client).result()  # not carried: app total only
        client.get("https://api.search.brave.com/res/v1/web/search", params={"q": "x"})
    finally:
        meter.reset_user(token)
    other = meter.bind_user("app-phone-9000000002")
    try:
        _gem(client)
    finally:
        meter.reset_user(other)
    assert meter.current_user() == ""
    with sqlite3.connect(db) as conn:
        rows = {(u, f): (uses, calls) for u, f, uses, calls in
                conn.execute("SELECT user_id, feature, uses, calls FROM ai_usage_user_daily")}
    assert rows[("app-phone-9000000001", "chat")] == (1, 3), "carried thread call counted; one use per request"
    assert rows[("app-phone-9000000001", "image")] == (1, 1), "pool task carried"
    assert rows[("app-phone-9000000001", "web_search")] == (1, 1)
    assert rows[("app-phone-9000000002", "chat")] == (1, 1)
    assert len(rows) == 4, "the unbound call belongs to nobody"

    mine = meter.user_usage(db, "app-phone-9000000001")
    chat = mine["today"]["by_feature"]["chat"]
    # 3 gemini chat calls at ~0.506 INR each, shown x markup 2.06; Google asks double from 2027-01-01 (``_FROM``)
    each = 50.6 * (2 if meter.india_day() >= "2027-01-01" else 1)
    assert chat["uses"] == 1 and abs(chat["value_paise"] - 3 * each * 2.06) < 5
    assert mine["today"]["uses"] == 3 and mine["month"]["value_paise"] >= mine["today"]["value_paise"]
    assert meter.user_usage(db, "app-phone-nobody")["today"]["value_paise"] == 0

    rep = meter.users_report(db, days=1)
    assert rep["user_count"] == 2 and rep["users"][0]["user"] == "app-phone-9000000001"
    assert rep["totals"]["unattributed_cost_inr"] > 0, "the signed-out call shows as unattributed"
    assert abs(rep["totals"]["value_inr"] - rep["totals"]["cost_inr"] * rep["markup"]) < 0.05


def test_middleware_binds_only_a_valid_session(tmp_path):
    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from app.api.ai_usage_user_middleware import AiUsageUserMiddleware
    from app.services.session_tokens import issue_token

    class _Settings:
        session_token_secret = "s" * 32

    class _Container:
        settings = _Settings()

    app = FastAPI()

    @app.get("/who")
    def who() -> dict:  # sync route: runs on a worker thread, must still see the user
        return {"user": meter.current_user()}

    app.add_middleware(AiUsageUserMiddleware, container=_Container())
    client = TestClient(app)
    good = issue_token("app-phone-9000000003", _Settings.session_token_secret)
    assert client.get("/who", headers={"Authorization": f"Bearer {good}"}).json() == {"user": "app-phone-9000000003"}
    assert client.get("/who", headers={"Authorization": "Bearer forged.token"}).json() == {"user": ""}
    assert client.get("/who").json() == {"user": ""}


def test_my_credits_shows_usage_and_staff_route_is_protected(monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "ai_credits", None, raising=False)
    user = "app-phone-9411100702"
    auth = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}
    client = TestClient(app)
    mine = client.get("/api/me/ai-credits", headers=auth).json()
    assert mine["charging"] is False
    usage = mine["usage"]
    assert usage["free_now"] is True and usage["estimate"] is True
    assert set(usage["today"]["by_feature"]) >= {"chat", "voice", "web_search", "image"}
    assert client.get("/admin/cc/ai-credits/users").status_code in (401, 403)



def test_cached_and_streamed_tokens_are_paid_too(tmp_path):
    db = str(tmp_path / "c.db")
    meter.install(db)
    p = meter.DEFAULT_PRICES
    plain = {"provider": "anthropic", "model": "claude-haiku-5-5", "feature": "chat", "calls": 1, "input_tokens": 1000, "output_tokens": 0}
    one = meter.cost_inr(p, plain)
    assert meter.cost_inr(p, {**plain, "input_tokens": 0, "cache_read_tokens": 1000}) == pytest.approx(one * 0.1)
    assert meter.cost_inr(p, {**plain, "input_tokens": 0, "cache_write_tokens": 1000}) == pytest.approx(one * 1.25)
    meter.streamed("anthropic", "claude-haiku-5-5", {"input_tokens": 10, "output_tokens": 20, "cache_read_input_tokens": 4000, "cache_creation_input_tokens": 100})
    row = meter.report(db, days=1)["rows"][0]
    assert (row["calls"], row["input_tokens"], row["output_tokens"], row["cache_read_tokens"], row["cache_write_tokens"]) == (0, 10, 20, 4000, 100)


def test_an_older_database_gets_the_new_columns(tmp_path):
    import sqlite3

    db = str(tmp_path / "old.db")
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE ai_usage_daily (day TEXT NOT NULL, feature TEXT NOT NULL, provider TEXT NOT NULL, model TEXT NOT NULL,"
                     " calls INTEGER NOT NULL DEFAULT 0, errors INTEGER NOT NULL DEFAULT 0, input_tokens INTEGER NOT NULL DEFAULT 0,"
                     " output_tokens INTEGER NOT NULL DEFAULT 0, chars INTEGER NOT NULL DEFAULT 0, seconds REAL NOT NULL DEFAULT 0,"
                     " PRIMARY KEY (day, feature, provider, model))")
    meter.install(db)
    meter.record(provider="anthropic", model="claude-haiku-5-5", feature="chat", input_tokens=5, cache_read_tokens=7)
    assert meter.report(db, days=1)["rows"][0]["cache_read_tokens"] == 7


def test_one_talk_carries_its_voice_and_its_order(tmp_path):
    db = str(tmp_path / "t.db")
    meter.install(db)
    token = meter.bind_user("app-phone-9000000001")
    try:
        meter.in_talk("talk1", "counter", "biz")
        meter.record(provider="anthropic", model="claude-haiku-5-5", feature="chat", input_tokens=10_000, output_tokens=100)
        meter.talk_turn("talk1", "order9")
    finally:
        meter.reset_user(token)
    token = meter.bind_user("app-phone-9000000001")  # the answer's voice comes in its own request
    try:
        meter.record(provider="elevenlabs", model="eleven_v4_turbo", feature="voice_out", chars=100)
    finally:
        meter.reset_user(token)
    token = meter.bind_user("app-phone-9000000002")  # somebody else
    try:
        meter.record(provider="elevenlabs", model="eleven_v4_turbo", feature="voice_out", chars=100)
    finally:
        meter.reset_user(token)
    row, = meter.talk_report(db, days=1)["rows"]
    assert row["ordered"] and row["talks"] == 1 and row["letters"] == 100
    assert row["voice_out"] == pytest.approx(100 / 1000 * 0.04 * 88 * 1.18 * 100, abs=0.1)
    assert row["chat"] > 0 and row["total"] == pytest.approx(row["chat"] + row["voice_out"], abs=0.2)


# --------------------------------------------------------------- the cost book (owner 2026-12-29: rupees, whose, for what, when) --

def _book(db, table="ai_cost_days"):
    import sqlite3

    with sqlite3.connect(db) as conn:
        conn.row_factory = sqlite3.Row
        return [dict(r) for r in conn.execute(f"SELECT * FROM {table}")]


@pytest.mark.parametrize("bind,talk,side,place,who", [
    (("u1",), None, "", "own", "u1"),
    (("u1",), None, "business", "shopchat", "u1"),
    (("u1", "shop", "b1"), None, "", "shop", "b1"),
    (("u1", "customer", "b1"), None, "", "customer", "b1"),
    (("u1",), ("t1", "counter", "b2"), "", "customer", "b2"),
    (("u1",), ("t1", "join", ""), "", "join", "u1"),
    (None, None, "", "none", ""),
])
def test_the_cost_book_says_whose_cost_it_was(tmp_path, bind, talk, side, place, who):
    db = str(tmp_path / "b.db")
    meter.install(db)
    meter._TALKS.clear()
    token = meter.bind_user(*(bind or ("",)))
    try:
        if talk:
            meter.in_talk(*talk)
        if side:
            meter.note_side(side)
        meter.record(provider="anthropic", model="claude-haiku-5-5", feature="chat", input_tokens=10_000, output_tokens=100)
        meter.record(provider="anthropic", model="claude-haiku-5-5", feature="chat", input_tokens=10_000, output_tokens=100)
        meter.record(provider="anthropic", model="claude-haiku-5-5", feature="chat", input_tokens=10_000, ok=False)
    finally:
        meter.reset_user(token)
        meter._TALKS.clear()
    row, = _book(db)
    assert (row["place"], row["who"], row["work"], row["calls"]) == (place, who, "chat", 3)
    assert row["uses"] == (2 if bind is None else 1), "one request = one use, however many calls; a failed call is none"
    hour, = _book(db, "ai_cost_hours")
    assert "who" not in hour and hour["cost_paise"] == pytest.approx(row["cost_paise"]) and 0 <= hour["hour"] <= 23


def test_a_bigger_job_and_each_kind_of_picture_are_works_of_their_own(tmp_path):
    db = str(tmp_path / "w.db")
    meter.install(db)
    token = meter.bind_user("u1")
    try:
        meter.record(provider="anthropic", model="claude-haiku-5-5", feature="image", input_tokens=1000)
        meter.record(provider="openai", model="gpt-image-2.5-flare", feature="image", output_tokens=1500)
        meter.note_deep()
        meter.record(provider="anthropic", model="claude-haiku-5-5", feature="chat", input_tokens=1000)
    finally:
        meter.reset_user(token)
    cost = {r["work"]: r["cost_paise"] for r in _book(db)}
    assert set(cost) == {"photo", "picture", "reasoning"}
    assert cost["picture"] == pytest.approx(1500 * 30 / 1e6 * 88 * 1.18 * 100, rel=0.01), "the picture model's own price, not a chat's"


def test_hearing_and_pictures_and_videos_made_are_counted(tmp_path):
    """Until 2026-12-29 ElevenLabs hearing and the pet videos were counted nowhere, and a picture made was priced like words."""
    def handler(request: httpx.Request) -> httpx.Response:
        if "speech-to-text" in request.url.path:
            return httpx.Response(200, json={"text": "రెండు కిలోలు", "words": [{"end": 1.0}, {"end": 36.0}]})
        if "/images/" in request.url.path:
            return httpx.Response(200, json={"usage": {"input_tokens": 500, "output_tokens": 1500}})
        return httpx.Response(200, json={"id": "x"})

    db = str(tmp_path / "h.db")
    meter.install(db)
    client = httpx.Client(transport=httpx.MockTransport(handler))
    client.post("https://api.elevenlabs.io/v1/speech-to-text", files={"file": ("a.m4a", b"x" * 100, "audio/mp4")})
    client.post("https://api.openai.com/v1/images/edits", files={"image": ("a.png", b"x" * 100, "image/png")}, data={"prompt": "poster"})
    client.post("https://generativelanguage.googleapis.com/v1beta/interactions", json={"model": "gemini-omni-1.1", "input": []})
    cost = {r["work"]: r["cost_paise"] for r in _book(db)}
    assert set(cost) == {"voice_in", "picture", "video"}
    assert cost["voice_in"] == pytest.approx(36 / 3600 * 0.20 * 88 * 1.18 * 100, rel=0.01)
    assert cost["picture"] > 400 and cost["video"] > 4000
    assert "కిలోలు" not in json.dumps(_book(db) + _book(db, "ai_cost_hours"), ensure_ascii=False)


def test_a_recording_with_no_words_is_measured_by_its_size():
    from types import SimpleNamespace

    request = SimpleNamespace(headers={"content-length": "80000"})
    assert meter._heard_seconds(request, {"audio_duration_secs": 4.5}) == 4.5
    assert meter._heard_seconds(request, {"text": ""}) == 10.0
    assert meter._heard_seconds(SimpleNamespace(headers={}), {}) == 0.0


def test_a_price_that_changes_on_a_known_day_changes_by_itself(tmp_path, monkeypatch):
    db = str(tmp_path / "f.db")
    price = lambda: meter.prices(db)["tokens_usd_per_million"]["gemini-3.6-flash"]  # noqa: E731
    monkeypatch.setattr(meter, "india_day", lambda *a: "2026-12-31")
    assert price() == [0.75, 3.75]
    monkeypatch.setattr(meter, "india_day", lambda *a: "2027-01-01")
    assert price() == [1.5, 7.5]
    meter.save_prices(db, {"tokens_usd_per_million": {"gemini-3.6-flash": [2.0, 9.0]}}, actor="s:1")
    assert price() == [2.0, 9.0], "a price staff typed stays"


def test_the_cost_of_a_deleted_person_goes_and_the_sums_stay(tmp_path):
    import sqlite3

    db = str(tmp_path / "e.db")
    meter.install(db)
    for args in (("u1",), ("u2",), ("u1", "customer", "b1")):
        token = meter.bind_user(*args)
        meter.record(provider="anthropic", model="claude-haiku-5-5", feature="chat", input_tokens=1000)
        meter.reset_user(token)
    with sqlite3.connect(db) as conn:
        meter.erase_in(conn, "u1")
        conn.commit()
    assert {(r["place"], r["who"]) for r in _book(db)} == {("own", "u2"), ("customer", "b1")}
    assert sum(r["calls"] for r in _book(db, "ai_cost_hours")) == 3


def test_a_talk_ends_when_the_person_does_something_else(tmp_path):
    db = str(tmp_path / "x.db")
    meter.install(db)
    meter._TALKS.clear()

    def request(feature, talk=False, **more):
        token = meter.bind_user("u1")
        try:
            if talk:
                meter.in_talk("t1", "counter", "b1")
            speaks = feature == "voice_out"
            meter.record(provider="elevenlabs" if speaks else "anthropic", model="eleven_v4_turbo" if speaks else "claude-haiku-5-5", feature=feature, **more)
        finally:
            meter.reset_user(token)

    request("chat", talk=True, input_tokens=1000)
    meter.talk_turn("t1")
    request("voice_out", chars=100)       # the answer's voice
    request("chat", input_tokens=1000)    # their own chat: the talk is over
    request("voice_out", chars=100)
    assert {(r["place"], r["work"]) for r in _book(db)} == {("customer", "chat"), ("customer", "voice_out"), ("own", "chat"), ("own", "voice_out")}
    assert meter.talk_report(db, days=1)["rows"][0]["letters"] == 100


def test_a_refused_call_that_is_not_paid_costs_nothing(tmp_path):
    db = str(tmp_path / "r.db")
    meter.install(db)
    client = httpx.Client(transport=httpx.MockTransport(lambda request: httpx.Response(429, json={})))
    client.post("https://api.elevenlabs.io/v1/text-to-speech/v", json={"text": "x" * 500, "model_id": "eleven_v4_turbo"})
    client.get("https://api.search.brave.com/res/v1/web/search", params={"q": "x"})
    assert {(r["work"], r["uses"], r["calls"], r["cost_paise"]) for r in _book(db)} == {("voice_out", 0, 1, 0.0), ("web_search", 0, 1, 0.0)}


def test_a_past_day_keeps_the_price_of_that_day(tmp_path, monkeypatch):
    db = str(tmp_path / "d.db")
    meter.install(db)
    for day in ("2026-12-31", "2027-01-01"):
        meter.record(provider="gemini", model="gemini-3.6-flash", feature="chat", input_tokens=1_000_000, day=day)
    monkeypatch.setattr(meter, "india_day", lambda back=0: "2026-12-31" if back else "2027-01-01")
    row, = meter.report(db, days=2)["rows"]
    assert row["cost_inr"] == pytest.approx((0.75 + 1.5) * 88 * 1.18, abs=0.02)
