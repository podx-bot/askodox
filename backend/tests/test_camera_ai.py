"""Camera AI at home (owner 2026-12-11): a listening phone joins with a 10-minute code / QR and waits for the
watcher's yes; codes are hashed and capped; join tries are capped per person; either side can remove a pairing;
alerts are fixed words per kind (no free text, no picture), one per kind every 3 minutes, 40 a day, never on the
watching phone itself, and are not muted by the notices switch."""
from datetime import datetime, timedelta

import pytest

from app.services import camera_ai as ca
from app.services.camera_ai import CameraAi, CameraAiError

WATCHER, GRANDMA, UNCLE = "9300005001", "9300005002", "9300005003"


class FakePush:
    def __init__(self):
        self.data, self.notes = [], []

    def send_data(self, user, *, data, event_key, ttl_seconds=120, exclude_tokens=()):
        self.data.append((user, data, event_key, list(exclude_tokens)))
        return 1

    def notify_async(self, user, **kw):
        self.notes.append((user, kw))


@pytest.fixture()
def home(tmp_path, monkeypatch):
    clock = {"now": datetime(2026, 12, 11, 21, 0, tzinfo=ca.IST)}
    monkeypatch.setattr(ca, "_now", lambda: clock["now"])
    return CameraAi(str(tmp_path / "ai.db")), clock


def test_pair_with_code_or_qr_and_the_watcher_says_yes(home):
    ai, _ = home
    push = FakePush()
    start = ai.pair_start(WATCHER)
    assert len(start["code"]) == 6 and start["qr"] == f"askodox-ai:1:{start['code']}"
    with ai._connect() as conn:
        stored = [r["code_hash"] for r in conn.execute("SELECT code_hash FROM camera_ai_codes")]
    assert stored and start["code"] not in stored[0], "the code is kept hashed"
    out = ai.pair_join(GRANDMA, start["qr"], push)
    assert out == {"state": "pending", "who": "…5001"}
    assert push.notes and push.notes[0][0] == WATCHER and "…5002" in push.notes[0][1]["body"]
    assert GRANDMA not in push.notes[0][1]["body"], "the whole phone number is never shown"
    assert ai.links(WATCHER)["listeners"][0]["state"] == "pending"
    ai.alert(WATCHER, "baby_cry", push=push)
    assert [u for u, *_ in push.data] == [WATCHER], "a pending listener gets nothing"
    assert ai.approve(WATCHER, GRANDMA, True) == {"state": "on"}
    watching = ai.links(GRANDMA)["watching"]
    assert [(w["who"], w["state"]) for w in watching] == [("…5001", "on")]
    assert WATCHER not in str(watching), "an id is the whole number too (full audit 2026-12-28)"
    ai.pair_join(UNCLE, start["code"], push)
    assert ai.approve(WATCHER, UNCLE, False) == {"state": "removed"}
    with pytest.raises(CameraAiError) as own:
        ai.pair_join(WATCHER, start["code"])
    assert own.value.code == "own_phone"


def test_codes_expire_are_replaced_and_tries_are_capped(home):
    ai, clock = home
    old = ai.pair_start(WATCHER)["code"]
    new = ai.pair_start(WATCHER)["code"]
    if old != new:
        with pytest.raises(CameraAiError) as gone:
            ai.pair_join(GRANDMA, old)
        assert gone.value.code == "bad_code"
    clock["now"] += timedelta(minutes=11)
    with pytest.raises(CameraAiError) as late:
        ai.pair_join(GRANDMA, new)
    assert late.value.code == "bad_code"
    for _ in range(ca.JOINS_AN_HOUR - 2):
        with pytest.raises(CameraAiError):
            ai.pair_join(GRANDMA, "000000x")
    with pytest.raises(CameraAiError) as many:
        ai.pair_join(GRANDMA, ai.pair_start(WATCHER)["code"])
    assert many.value.code == "too_many"
    clock["now"] += timedelta(hours=1, minutes=1)
    assert ai.pair_join(GRANDMA, ai.pair_start(WATCHER)["code"])["state"] == "pending"


def test_one_code_adds_at_most_five_listeners(home):
    ai, _ = home
    code = ai.pair_start(WATCHER)["code"]
    for i in range(ca.JOINS_A_CODE):
        ai.pair_join(f"93000060{i:02d}", code)
    with pytest.raises(CameraAiError) as used:
        ai.pair_join("9300006099", code)
    assert used.value.code == "code_used"


def test_alerts_are_fixed_words_capped_and_skip_the_watching_phone(home):
    ai, clock = home
    push = FakePush()
    ai.pair_join(GRANDMA, ai.pair_start(WATCHER)["code"])
    ai.approve(WATCHER, GRANDMA, True)
    out = ai.alert(WATCHER, "fall", "te", "watch-phone-token", push)
    assert out["reason"] == "sent" and out["listeners"] == 1
    users = {u: (data, key, skip) for u, data, key, skip in push.data}
    assert set(users) == {WATCHER, GRANDMA}
    assert users[WATCHER][2] == ["watch-phone-token"] and users[GRANDMA][2] == []
    assert users[GRANDMA][0]["type"] == "alarm" and "fallen" in users[GRANDMA][0]["text"]
    assert "…5001" in users[GRANDMA][0]["text"] and users[GRANDMA][1].startswith("camera_alarm:")
    assert ai.alert(WATCHER, "fall", push=push)["reason"] == "too_soon"
    assert ai.alert(WATCHER, "glass", push=push)["reason"] == "sent"
    with pytest.raises(CameraAiError):
        ai.alert(WATCHER, "free text please", push=push)
    for _ in range(ca.ALERTS_A_DAY):
        clock["now"] += timedelta(minutes=4)
        if clock["now"].hour == 0:
            break
        ai.alert(WATCHER, "baby_cry", push=push)
    seen = ai.alerts(GRANDMA)["alerts"]
    assert seen and all(not a["mine"] and set(a) == {"kind", "at", "mine", "who"} for a in seen)


def test_day_cap(home, monkeypatch):
    ai, clock = home
    monkeypatch.setattr(ca, "ALERTS_A_DAY", 3)
    clock["now"] = clock["now"].replace(hour=8)
    for i in range(3):
        clock["now"] += timedelta(minutes=4)
        assert ai.alert(WATCHER, "scream")["reason"] == "sent"
    clock["now"] += timedelta(minutes=4)
    assert ai.alert(WATCHER, "scream")["reason"] == "day_cap"


def test_either_side_removes_a_pairing(home):
    ai, _ = home
    ai.pair_join(GRANDMA, ai.pair_start(WATCHER)["code"])
    ai.approve(WATCHER, GRANDMA, True)
    assert ai.remove(GRANDMA, WATCHER) == {"removed": 1}
    assert ai.links(WATCHER)["listeners"] == []


def test_routes_need_sign_in_and_take_only_fixed_kinds():
    from fastapi.testclient import TestClient

    from app.services.session_tokens import issue_token
    from server import app, container

    client = TestClient(app)
    auth = lambda u: {"Authorization": f"Bearer {issue_token(u, container.settings.session_token_secret)}"}  # noqa: E731
    assert client.post("/api/camera-ai/pair/start").status_code == 401
    watcher, listener = "camera-ai-route-watcher", "camera-ai-route-listener"
    code = client.post("/api/camera-ai/pair/start", headers=auth(watcher)).json()["code"]
    assert client.post("/api/camera-ai/pair/join", headers=auth(listener), json={"code": code}).json()["state"] == "pending"
    assert client.post(f"/api/camera-ai/listeners/{listener}/approve", headers=auth(watcher),
                       json={"yes": True}).json() == {"state": "on"}
    assert client.post("/api/camera-ai/alert", headers=auth(watcher), json={"kind": "thief"}).status_code == 422
    assert client.post("/api/camera-ai/alert", headers=auth(watcher), json={"kind": "glass"}).json()["reason"] == "sent"
    assert client.post("/api/camera-ai/alert", headers=auth(watcher), json={"kind": "birth"}).json()["reason"] == "sent"
    assert client.get("/api/camera-ai/listeners", headers=auth(listener)).json()["watching"][0]["state"] == "on"
    assert client.delete(f"/api/camera-ai/listeners/{watcher}", headers=auth(listener)).json() == {"removed": 1}
    assert client.post("/api/camera-ai/pair/join", headers=auth(listener),
                       json={"code": "123"}).json()["detail"]["code"] == "bad_code"
