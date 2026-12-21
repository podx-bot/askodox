"""Photo count (owner 2026-12-01): count = the dots, Haiku first, never a number without a dot, photo never kept."""

import base64

from app.services import chat_actions as ca
from app.services import photo_count


class _Reader:
    def __init__(self, claude=None, other=None, claude_fails=False):
        self.anthropic_api_key = "k"
        self.claude, self.other, self.claude_fails = claude, other, claude_fails
        self.calls, self.prompts = [], []

    def _analyze_claude(self, prompt, data, mime):
        self.calls.append("claude")
        self.prompts.append(prompt)
        if self.claude_fails:
            raise RuntimeError("busy")
        return self.claude

    def analyze_with_prompt(self, photos, prompt, **kwargs):
        self.calls.append("other")
        return self.other or {}, 1


PHOTO = (b"\xff\xd8sample", "image/jpeg")


def test_count_is_the_dots_never_a_bare_number():
    out = photo_count.clean({"what": "bricks", "count": 50, "points": [[10, 20], [999, 1], [2000, 5], "x", [3.6, 4.4]]})
    assert out == {"read": True, "what": "bricks", "count": 3, "points": [[10, 20], [999, 1], [4, 4]], "hints": []}
    empty = photo_count.clean({"count": 12, "points": []})
    assert empty["count"] == 0 and "nothing_found" in empty["hints"]


def test_what_the_person_said_wins_and_goes_in_the_prompt():
    reader = _Reader(claude={"what": "stones", "points": [[1, 1]], "hints": ["stacked", "fake"]})
    out = photo_count.count(reader, PHOTO, "bottles")
    assert out["what"] == "bottles" and out["hints"] == ["stacked"]
    assert "bottles" in reader.prompts[0] and reader.calls == ["claude"]


def test_haiku_first_others_only_when_haiku_gave_nothing():
    reader = _Reader(claude={"points": []}, other={"what": "eggs", "points": [[5, 5], [6, 6]]})
    out = photo_count.count(reader, PHOTO)
    assert reader.calls == ["claude", "other"] and out["count"] == 2 and out["what"] == "eggs"
    assert photo_count.count(None, PHOTO)["read"] is False


def test_too_many_points_are_capped():
    out = photo_count.clean({"points": [[1, 1]] * (photo_count.MAX_POINTS + 5)})
    assert out["count"] == photo_count.MAX_POINTS and "too_many" in out["hints"]


def test_chat_can_open_photo_count():
    assert ca.resolve({"key": "photo_count"}, telugu=False, phase1_only=True)["route"] == "/tools/count"


def test_route_needs_sign_in_and_gives_the_use_back_when_nothing_was_counted(monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.routes.ai_credits import ai_credits
    from app.services.session_tokens import issue_token
    from server import app, container

    client = TestClient(app)
    user = "photo-count-test-user"
    auth = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}
    body = {"data": base64.b64encode(PHOTO[0]).decode(), "mime": "image/jpeg", "what": "bags"}
    assert client.post("/api/me/photo-count/read", json=body).status_code == 401
    reserved, released = [], []
    credits = ai_credits(container)
    monkeypatch.setattr(credits, "reserve", lambda u, feature, ref: reserved.append((u, feature)) or {"charged": False})
    monkeypatch.setattr(credits, "release", lambda u, ref: released.append(u) or True)
    monkeypatch.setattr(container, "universal_image_service", _Reader(claude={"points": [[1, 2], [3, 4]]}),
                        raising=False)
    out = client.post("/api/me/photo-count/read", headers=auth, json=body).json()
    assert out["count"] == 2 and out["what"] == "bags" and reserved == [(user, "photo_read")] and released == []
    monkeypatch.setattr(container, "universal_image_service", _Reader(claude={}, other={}), raising=False)
    assert client.post("/api/me/photo-count/read", headers=auth, json=body).json()["read"] is False
    assert released == [user]


def test_grades_count_each_dot_once_by_its_grade():
    # Camera AI (owner 2026-12-11): ripe / half / raw tomatoes -- groups come from the dots, never a bare number.
    reader = _Reader(claude={"what": "tomato", "points": [[10, 10, "ripe"], [20, 20, "Ripe"], [30, 30, "raw"],
                                                          [40, 40, "rotten"], [50, 50]]})
    out = photo_count.count(reader, PHOTO, "tomato", photo_count.grades_of(["ripe", "half", "raw", "ripe", "<x>"]))
    assert out["count"] == 5
    assert out["point_grades"] == ["ripe", "ripe", "raw", "", ""]
    assert out["groups"] == {"ripe": 2, "half": 0, "raw": 1, "x": 0, "other": 2}
    assert "ripe, half, raw" in reader.prompts[0]
    plain = photo_count.count(_Reader(claude={"points": [[1, 1]]}), PHOTO, "eggs")
    assert "groups" not in plain and "point_grades" not in plain
    assert photo_count.grades_of("ripe") == [] and len(photo_count.grades_of([c * 2 for c in "abcdefghi"])) == 6
