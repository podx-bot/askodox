"""Note check: only checks whose photo was taken and that the note carries; verdict looks_ok / doubt / unclear (never
genuine / fake); Haiku first; a check that read nothing costs nothing."""
import base64

from app.services import note_check


class _Resp:
    def __init__(self, text):
        self.text = text

    def raise_for_status(self):
        return None

    def json(self):
        return {"content": [{"type": "text", "text": self.text}]}


class _Http:
    def __init__(self, text, fail=False):
        self.text, self.fail, self.bodies = text, fail, []

    def post(self, url, headers=None, json=None, timeout=None):
        self.bodies.append(json)
        if self.fail:
            raise RuntimeError("busy")
        return _Resp(self.text)


class _Reader:
    def __init__(self, text="{}", other=None, fail=False):
        import json as _j
        self.anthropic_api_key, self.anthropic_model = "k", "claude-haiku-5-5"
        self.http = _Http(text, fail)
        self.other, self.calls = other, []
        self._j = _j

    def _parse_json(self, raw):
        try:
            return self._j.loads(raw)
        except Exception:
            return {}

    def analyze_with_prompt(self, photos, prompt, **kwargs):
        self.calls.append("other")
        return self.other or {}, 1


ALL_PASS = '{"value": 500, "checks": {"thread_window": "pass", "numeral_shift": "pass", "thread_shift": "pass", ' \
           '"watermark": "pass", "thread_line": "pass", "see_through": "pass", "uv_glow": "pass"}}'
P = b"\xff\xd8x"


def test_all_pass_with_three_photos_looks_ok_and_uv_left_out_when_not_taken():
    reader = _Reader(ALL_PASS)
    out = note_check.check(reader, [("flat", P, "image/jpeg"), ("tilt", P, "image/jpeg"), ("light", P, "image/jpeg")])
    assert out["verdict"] == "looks_ok" and out["value"] == 500
    assert [c["id"] for c in out["checks"]] == ["thread_window", "numeral_shift", "thread_shift", "watermark",
                                                "thread_line", "see_through"]
    texts = [p.get("text") for p in reader.http.bodies[0]["messages"][0]["content"] if p["type"] == "text"]
    assert texts[:3] == ["FLAT", "TILT", "LIGHT"] and reader.calls == []


def test_a_failed_check_is_doubt_never_fake_and_features_follow_the_note_value():
    out = note_check.clean({"value": 50, "checks": {"thread_window": "pass", "numeral_shift": "fail",
                                                    "thread_shift": "fail", "watermark": "fail"}},
                           ["flat", "tilt", "light"])
    ids = [c["id"] for c in out["checks"]]
    assert "numeral_shift" not in ids and "thread_shift" not in ids, "a ₹50 note has no colour shift"
    assert out["verdict"] == "doubt"
    assert "fake" not in str(out) and "genuine" not in str(out)
    assert note_check.applies("numeral_shift", 200) and not note_check.applies("numeral_shift", 100)
    assert note_check.applies("thread_shift", 100) and not note_check.applies("thread_shift", 50)


def test_unclear_when_too_few_or_unreadable_and_odd_states_become_unclear():
    out = note_check.clean({"value": 100, "checks": {"thread_window": "pass", "watermark": "maybe"}}, ["flat", "light"])
    assert out["verdict"] == "unclear"
    assert {c["id"]: c["state"] for c in out["checks"]}["watermark"] == "unclear"
    assert note_check.clean("junk", ["flat"])["read"] is False


def test_haiku_failure_falls_back_to_the_other_reader():
    reader = _Reader(fail=True, other={"value": 200, "checks": {"thread_window": "pass"}})
    out = note_check.check(reader, [("flat", P, "image/jpeg"), ("light", P, "image/jpeg")])
    assert out["value"] == 200 and reader.calls == ["other"]


def test_route_rules(monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.routes.ai_credits import ai_credits
    from app.services.session_tokens import issue_token
    from server import app, container

    client = TestClient(app)
    user = "note-check-test-user"
    auth = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}
    photo = lambda kind: {"kind": kind, "data": base64.b64encode(P).decode(), "mime": "image/jpeg"}
    url = "/api/me/cash-count/note-check"
    assert client.post(url, json={"photos": [photo("flat"), photo("tilt")]}).status_code == 401
    assert client.post(url, headers=auth, json={"photos": [photo("flat")]}).status_code == 400
    assert client.post(url, headers=auth, json={"photos": [photo("tilt"), photo("light")]}).status_code == 400
    assert client.post(url, headers=auth, json={"photos": [photo("flat"), photo("flat")]}).status_code == 400
    assert client.post(url, headers=auth, json={"photos": [photo("flat"), photo("side")]}).status_code == 400
    reserved, released = [], []
    credits = ai_credits(container)
    monkeypatch.setattr(credits, "reserve", lambda u, f, ref: reserved.append(f) or {"charged": False})
    monkeypatch.setattr(credits, "release", lambda u, ref: released.append(u) or True)
    monkeypatch.setattr(container, "universal_image_service", _Reader(ALL_PASS), raising=False)
    out = client.post(url, headers=auth, json={"photos": [photo("flat"), photo("tilt"), photo("light")]}).json()
    assert out["verdict"] == "looks_ok" and reserved == ["photo_read"] and released == []
    monkeypatch.setattr(container, "universal_image_service", _Reader("{}"), raising=False)
    assert client.post(url, headers=auth, json={"photos": [photo("flat"), photo("light")]}).json()["read"] is False
    assert released == [user]
