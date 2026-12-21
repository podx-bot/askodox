"""Cash count: Haiku reads the photo first, the answer is cleaned and bounded (only real rupee values), honest hints
(stacked / unclear / looks odd -- never "fake"), nothing stored, and a photo that gave nothing costs nothing."""
import base64

from app.services import cash_count
from app.services import chat_actions as ca


class _Reader:
    def __init__(self, claude=None, other=None, claude_fails=False, key="k"):
        self.anthropic_api_key = key
        self.claude, self.other, self.claude_fails = claude, other, claude_fails
        self.calls = []

    def _analyze_claude(self, prompt, data, mime):
        self.calls.append("claude")
        assert "NEVER guess" in prompt and data
        if self.claude_fails:
            raise RuntimeError("busy")
        return self.claude

    def analyze_with_prompt(self, photos, prompt, **kwargs):
        self.calls.append("other")
        return self.other or {}, 1


PHOTO = (b"\xff\xd8sample", "image/jpeg")


def test_counts_are_cleaned_sorted_and_totalled():
    out = cash_count.clean({
        "notes": [{"value": 100, "count": 1}, {"value": 500, "count": "3"}, {"value": 500, "count": 1},
                  {"value": 300, "count": 4}, {"value": 50, "count": 0}],
        "coins": [{"value": 10, "count": 2}, {"value": 7, "count": 1}],
        "unclear": 1, "looks_odd": 0, "stacked": False})
    assert out["lines"] == [
        {"kind": "note", "value": 500, "count": 4, "amount_paise": 200000},
        {"kind": "note", "value": 100, "count": 1, "amount_paise": 10000},
        {"kind": "coin", "value": 10, "count": 2, "amount_paise": 2000}]
    assert out["pieces"] == 7 and out["total_paise"] == 212000 and out["read"] is True
    assert out["hints"] == ["unclear"]


def test_honest_hints_and_nothing_read():
    out = cash_count.clean({"notes": [], "not_money": True})
    assert out["read"] is False and out["hints"] == ["not_money"]
    stacked = cash_count.clean({"notes": [{"value": 200, "count": 9}], "stacked": True, "looks_odd": 1})
    assert stacked["hints"] == ["stacked", "odd"] and stacked["looks_odd"] == 1
    assert "fake" not in " ".join(stacked["hints"])
    assert cash_count.clean("garbage")["read"] is False
    big = cash_count.clean({"notes": [{"value": 10, "count": 99999}]})
    assert big["lines"][0]["count"] == cash_count.MAX_PIECES_PER_VALUE


def test_haiku_first_others_only_when_haiku_gave_nothing():
    reader = _Reader(claude={"notes": [{"value": 200, "count": 2}]})
    assert cash_count.count(reader, PHOTO)["total_paise"] == 40000 and reader.calls == ["claude"]
    reader = _Reader(claude={"notes": []}, other={"notes": [{"value": 50, "count": 1}]})
    assert cash_count.count(reader, PHOTO)["total_paise"] == 5000 and reader.calls == ["claude", "other"]
    reader = _Reader(claude_fails=True, other={"coins": [{"value": 5, "count": 3}]})
    assert cash_count.count(reader, PHOTO)["total_paise"] == 1500
    reader = _Reader(claude={"not_money": True})
    assert cash_count.count(reader, PHOTO)["hints"] == ["not_money"] and reader.calls == ["claude"]
    assert cash_count.count(None, PHOTO)["read"] is False


def test_chat_no_longer_opens_camera_cash_counting():
    """Owner 2026-12-07: camera counting was slower than counting by hand -- removed from the app."""
    assert ca.resolve({"key": "cash_count"}, telugu=True, phase1_only=True) is None
    assert ca.resolve({"key": "cash_count"}, telugu=True) is None


def test_route_needs_sign_in_and_gives_the_use_back_when_nothing_was_counted(monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.routes.ai_credits import ai_credits
    from app.services.session_tokens import issue_token
    from server import app, container

    client = TestClient(app)
    user = "cash-count-test-user"
    auth = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}
    body = {"data": base64.b64encode(PHOTO[0]).decode(), "mime": "image/jpeg"}
    assert client.post("/api/me/cash-count/read", json=body).status_code == 401
    assert client.post("/api/me/cash-count/read", headers=auth, json={"data": ""}).status_code == 400
    assert client.post("/api/me/cash-count/read", headers=auth, json={**body, "mime": "image/gif"}).status_code == 400
    reserved, released = [], []
    credits = ai_credits(container)
    monkeypatch.setattr(credits, "reserve", lambda u, feature, ref: reserved.append((u, feature)) or {"charged": False})
    monkeypatch.setattr(credits, "release", lambda u, ref: released.append(u) or True)
    monkeypatch.setattr(container, "universal_image_service",
                        _Reader(claude={"notes": [{"value": 500, "count": 2}]}), raising=False)
    out = client.post("/api/me/cash-count/read", headers=auth, json=body).json()
    assert out["total_paise"] == 100000 and reserved == [(user, "photo_read")] and released == []
    monkeypatch.setattr(container, "universal_image_service", _Reader(claude={}, other={}), raising=False)
    assert client.post("/api/me/cash-count/read", headers=auth, json=body).json()["read"] is False
    assert released == [user]
