"""ASKODOX internet calls: set-up only between the two people, ring time, busy, AI answering, ICE servers."""
from contextlib import closing

from fastapi.testclient import TestClient

from app.services import app_calls as ac
from app.services.app_calls import AppCalls, CallError


def _calls(tmp_path, ai=None):
    told = []
    calls = AppCalls(str(tmp_path / "c.db"), notify=lambda u, t, b, r, k: told.append((u, r)), open_ai_link=ai)
    return calls, told


def test_call_setup_flows_only_to_the_two_people(tmp_path):
    calls, told = _calls(tmp_path)
    call = calls.start("app-phone-9000000001", "app-phone-9000000002", "OFFER")
    assert call["state"] == "ringing" and "offer" not in call
    assert told == [("app-phone-9000000002", f"/call/{call['id']}")]
    ring = calls.incoming("app-phone-9000000002")[0]
    assert ring["offer"] == "OFFER" and ring["peer_last4"] == "0001"
    try:
        calls.view(call["id"], "app-phone-9000000003")
        raise AssertionError("stranger")
    except CallError as error:
        assert error.status == 404
    calls.answer(call["id"], "app-phone-9000000002", "ANSWER")
    calls.add_ice(call["id"], "app-phone-9000000002", [{"candidate": "x", "sdpMid": "0", "sdpMLineIndex": 0}])
    seen = calls.view(call["id"], "app-phone-9000000001")
    assert seen["state"] == "accepted" and seen["answer"] == "ANSWER" and seen["ice"][0]["candidate"] == "x"
    assert calls.view(call["id"], "app-phone-9000000001", seen["ice_after"])["ice"] == []
    assert calls.end(call["id"], "app-phone-9000000001")["state"] == "ended"


def test_no_answer_in_i_pick_up_mode_is_a_missed_call_never_a_late_ai(tmp_path, monkeypatch):
    # Owner 2026-12-02 ("30 sec kuda vadhu"): no ASKODOX Answer after waiting; only its own mode answers (at once).
    made = []
    calls, told = _calls(tmp_path, ai=lambda callee, me, them, note: made.append(note) or "a" * 32)
    calls.save_settings("app-phone-9000000002", ai_answer=True, ai_note="Busy till 6 pm. Orders on WhatsApp.",
                        label="Ram Stores", mode="me")
    assert calls.settings("app-phone-9000000002")["ai_answer"] is False
    call = calls.start("app-phone-9000000001", "app-phone-9000000002", "OFFER")
    monkeypatch.setattr(ac, "RING_SECONDS", -1)
    view = calls.view(call["id"], "app-phone-9000000001")
    assert view["state"] == "missed" and view["peer"] == "Ram Stores" and made == []
    assert ("app-phone-9000000002", "/calls") in told
    calls.save_settings("app-phone-9000000002", ai_answer=False, ai_note="Busy till 6 pm.", label="Ram Stores",
                        mode="answer")
    now = calls.start("app-phone-9000000001", "app-phone-9000000002", "OFFER")
    assert now["state"] == "ai" and now["ai_path"] == "/c/" + "a" * 32 and made == ["Busy till 6 pm."]


def test_decline_with_ai_button_and_busy_line(tmp_path):
    calls, _ = _calls(tmp_path, ai=lambda *a: "b" * 32)
    first = calls.start("app-phone-9000000001", "app-phone-9000000002", "O1")
    out = calls.end(first["id"], "app-phone-9000000002", "ai")
    assert out["state"] == "ai" and out["end_reason"] == "ai"
    assert calls.view(first["id"], "app-phone-9000000001")["state"] == "ai"
    again = calls.start("app-phone-9000000003", "app-phone-9000000002", "O2")
    calls.answer(again["id"], "app-phone-9000000002", "A")
    busy = calls.start("app-phone-9000000004", "app-phone-9000000002", "O3")
    assert busy["state"] == "missed" and busy["end_reason"] == "busy"
    try:
        calls.start("app-phone-9000000001", "", "O")
        raise AssertionError("not on askodox")
    except CallError as error:
        assert error.code == "not_on_askodox"


def test_ice_servers_stun_always_turn_when_configured():
    assert not ac.has_relay(ac.ice_servers(lambda k: ""))
    fixed = ac.ice_servers(lambda k: {"urls": "turn:t.example:3478", "username": "u", "credential": "p"}.get(k, ""))
    assert ac.has_relay(fixed)

    class R:
        status_code = 201

        def json(self):
            return {"iceServers": {"urls": ["turn:turn.cloudflare.com:3478"], "username": "x", "credential": "y"}}

    cf = ac.ice_servers(lambda k: {"cf_key_id": "k", "cf_api_token": "t"}.get(k, ""), lambda *a, **kw: R())
    assert ac.has_relay(cf) and cf[-1]["username"] == "x"


def test_routes(tmp_path, monkeypatch):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "r.db"))
    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    app = create_app()
    client = TestClient(app)
    secret = app.state.container.settings.session_token_secret
    a = {"Authorization": f"Bearer {issue_token('app-phone-9000000001', secret)}"}
    b = {"Authorization": f"Bearer {issue_token('app-phone-9000000002', secret)}"}
    assert client.get("/api/calls/ice").status_code == 401
    assert client.get("/api/calls/ice", headers=a).json()["ice_servers"]
    missing = client.post("/api/calls", headers=a, json={"to": "9000000002", "offer": "O"})
    assert missing.status_code == 404
    calls = app.state.container.app_calls if hasattr(app.state.container, "app_calls") else None
    from app.api.routes.app_calls import _calls

    class Req:
        pass

    req = Req()
    req.app = app
    store = calls or _calls(req)
    with closing(store._connect()) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS auth_accounts (phone_key TEXT PRIMARY KEY, user_id TEXT NOT NULL, "
                     "created_at TEXT NOT NULL, last_sign_in_at TEXT NOT NULL, sign_ins INTEGER NOT NULL DEFAULT 0)")
        conn.execute("INSERT INTO auth_accounts VALUES ('9000000002', 'app-phone-9000000002', 'x', 'x', 1)")
        conn.commit()
    made = client.post("/api/calls", headers=a, json={"to": "+91 90000 00002", "offer": "O"})
    assert made.status_code == 200, made.text
    call_id = made.json()["call"]["id"]
    assert client.get("/api/calls/incoming", headers=b).json()["calls"][0]["offer"] == "O"
    assert client.post(f"/api/calls/{call_id}/answer", headers=b, json={"sdp": "A"}).json()["call"]["state"] == "accepted"
    assert client.get(f"/api/calls/{call_id}", headers=a).json()["call"]["answer"] == "A"
    assert client.post(f"/api/calls/{call_id}/end", headers=b, json={}).json()["call"]["state"] == "ended"
    saved = client.put("/api/me/call-settings", headers=b, json={"ai_answer": True, "ai_note": "Back at 6", "label": "Ravi"})
    assert saved.json()["settings"] == {"ai_answer": False, "ai_note": "Back at 6", "label": "Ravi", "mode": "me"}
