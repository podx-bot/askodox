"""Photo edit / create for every signed-in customer (/api/images/edit).
No network: the provider is a fake; no real key or number is used."""
import base64
import dataclasses

import pytest
from fastapi.testclient import TestClient

from app.services import platform_settings, rate_limit
from app.services.ai_credits import CreditsError
from app.services.openai_image_service import ImageResult
from app.services.session_tokens import issue_token

JPEG = base64.b64encode(b"\xff\xd8\xff" + b"j" * 40).decode()
PNG = base64.b64encode(b"\x89PNG" + b"p" * 40).decode()


class FakeProvider:
    configured = True

    def __init__(self, fail=False):
        self.fail = fail
        self.calls = []

    def edit(self, images, prompt):
        self.calls.append(("edit", [m for _, m in images], prompt))
        if self.fail:
            return None, "HTTPStatusError"
        return ImageResult(data=b"\x89PNG-edited", mime_type="image/png", model="fake-image"), ""

    def generate(self, prompt):
        self.calls.append(("create", [], prompt))
        return ImageResult(data=b"\x89PNG-new", mime_type="image/png", model="fake-image"), ""


class FakeCredits:
    def __init__(self, insufficient=False):
        self.insufficient = insufficient
        self.charging, self.rate = False, 0
        self.reserved, self.released = [], []

    def settings(self):
        return {"charging": self.charging, "rates_paise": {"image": self.rate}, "free_per_day": {"image": 0}}

    def reserve(self, user, feature, ref):
        if self.insufficient:
            raise CreditsError("insufficient", 402)
        self.reserved.append((user, feature, ref))
        if self.charging and self.rate:
            return {"charged": True, "paise": self.rate, "mode": "live"}
        return {"charged": False, "reason": "charging_off", "paise": 0}

    def release(self, user, ref):
        self.released.append(ref)
        return True


@pytest.fixture()
def studio(monkeypatch, tmp_path):
    from server import app, container

    rate_limit.reset_for_tests()
    settings = dataclasses.replace(container.settings, database_path=str(tmp_path / "studio.db"))
    monkeypatch.setattr(container, "settings", settings)
    credits = FakeCredits()
    monkeypatch.setattr(container, "ai_credits", credits, raising=False)
    provider = FakeProvider()
    monkeypatch.setattr(container, "openai_image_service", provider, raising=False)
    monkeypatch.setattr(platform_settings, "get", lambda key, default=None: 2 if key == "image_edit.daily_per_user"
                        else default)
    yield TestClient(app), container, provider, credits


def _bearer(container, phone="919800000123"):
    return {"Authorization": "Bearer " + issue_token(f"app-phone-{phone}", container.settings.session_token_secret)}


def _body(prompt="put the wig from the second photo on the man in the first photo", images=(JPEG, PNG)):
    return {"prompt": prompt, "images": [{"data_base64": i} for i in images], "language": "te"}


def test_sign_in_is_required(studio):
    client, _, provider, _ = studio
    assert client.post("/api/images/edit", json=_body()).status_code == 401
    assert provider.calls == []


def test_edit_returns_the_providers_picture_and_counts_one_credit_use(studio):
    client, container, provider, credits = studio
    body = client.post("/api/images/edit", json=_body(), headers=_bearer(container)).json()
    assert body["ok"] is True and body["kind"] == "edit"
    assert base64.b64decode(body["image_base64"]) == b"\x89PNG-edited"
    assert body["used_today"] == 1 and body["daily_limit"] == 2
    assert provider.calls == [("edit", ["image/jpeg", "image/png"], _body()["prompt"])]
    assert [f for _, f, _ in credits.reserved] == ["image"]


def test_words_without_photos_make_a_new_picture(studio):
    client, container, provider, _ = studio
    body = client.post("/api/images/edit", json=_body("a poster for my saree shop", images=()),
                       headers=_bearer(container)).json()
    assert body["ok"] is True and body["kind"] == "create" and provider.calls[0][0] == "create"


def test_daily_cap_is_per_user_and_failures_do_not_use_it_up(studio):
    client, container, provider, credits = studio
    me = _bearer(container)
    provider.fail = True
    failed = client.post("/api/images/edit", json=_body(), headers=me).json()
    assert failed["ok"] is False and failed["code"] == "provider_failed" and "image_base64" not in failed
    assert len(credits.released) == 1, "a failed picture gives the credit back"
    provider.fail = False
    assert client.post("/api/images/edit", json=_body(), headers=me).json()["ok"] is True
    assert client.post("/api/images/edit", json=_body(), headers=me).json()["ok"] is True
    capped = client.post("/api/images/edit", json=_body(), headers=me).json()
    assert capped == {"ok": False, "code": "daily_limit", "reason": capped["reason"], "daily_limit": 2,
                      "used_today": 2}
    other = client.post("/api/images/edit", json=_body(), headers=_bearer(container, "919800000999")).json()
    assert other["ok"] is True, "another person's limit is separate"


def test_no_key_and_switched_off_say_so_honestly(studio, monkeypatch):
    client, container, provider, _ = studio
    provider.configured = False
    body = client.post("/api/images/edit", json=_body(), headers=_bearer(container)).json()
    assert body["ok"] is False and body["code"] == "not_configured" and provider.calls == []
    provider.configured = True
    monkeypatch.setattr(platform_settings, "get", lambda key, default=None: 0)
    assert client.post("/api/images/edit", json=_body(), headers=_bearer(container)).json()["code"] == "off"


def test_bad_photo_and_low_credits_are_refused_before_the_provider(studio):
    client, container, provider, credits = studio
    bad = _body(images=(base64.b64encode(b"hello world, not a photo").decode(),))
    assert client.post("/api/images/edit", json=bad, headers=_bearer(container)).status_code == 415
    credits.insufficient = True
    low = client.post("/api/images/edit", json=_body(), headers=_bearer(container))
    assert low.status_code == 402 and low.json()["detail"] == "AI_CREDITS_LOW"
    assert provider.calls == []


def test_photo_analysis_asks_the_model_for_the_edit_request_from_the_words():
    from app.services.universal_image_service import UniversalImageService

    prompt = UniversalImageService._prompt("ఈ విగ్గు నాకు పెట్టండి")
    assert '"image_request":"EDIT|CREATE|VIDEO|STEPS|NONE"' in prompt and "in any language" in prompt


def test_pay_as_you_go_has_no_daily_cap_and_reports_the_charge(studio):
    client, container, _, credits = studio
    credits.charging, credits.rate = True, 1500  # Rs 15 per picture, set by staff
    me = _bearer(container)
    bodies = [client.post("/api/images/edit", json=_body(), headers=me).json() for _ in range(3)]
    assert all(b["ok"] for b in bodies), "credits decide, not the free-mode cap of 2"
    assert bodies[-1]["daily_limit"] is None and bodies[-1]["charged_paise"] == 1500
    credits.insufficient = True
    assert client.post("/api/images/edit", json=_body(), headers=me).status_code == 402


def test_zero_setting_still_switches_it_off_when_paid(studio, monkeypatch):
    client, container, provider, credits = studio
    credits.charging, credits.rate = True, 1500
    monkeypatch.setattr(platform_settings, "get", lambda key, default=None: 0)
    assert client.post("/api/images/edit", json=_body(), headers=_bearer(container)).json()["code"] == "off"
    assert provider.calls == []


# ---- photo try-on (owner 2026-11-24)
def _try(mode="on_me", name="Blue cotton kurti", consent=True, **extra):
    return {"mode": mode, "person_or_place": {"data_base64": JPEG}, "item": {"data_base64": PNG},
            "item_name": name, "consent": consent, "language": "te", **extra}


def test_try_on_keeps_the_person_and_labels_the_picture(studio):
    client, container, provider, credits = studio
    body = client.post("/api/images/try-on", json=_try(), headers=_bearer(container)).json()
    assert body["ok"] is True and body["kind"] == "try_on" and "AI చిత్రం" in body["label"]
    kind, mimes, prompt = provider.calls[-1]
    assert kind == "edit" and mimes == ["image/jpeg", "image/png"]
    assert "SAME person" in prompt and "same face" in prompt and "(Blue cotton kurti)" in prompt
    assert "more revealing" in prompt and [f for _, f, _ in credits.reserved] == ["image"]
    room = client.post("/api/images/try-on", json=_try("in_home", "Samsung TV", item_size="55 inch"),
                       headers=_bearer(container)).json()
    assert room["ok"] and "SAME place" in provider.calls[-1][2] and "55 inch" in provider.calls[-1][2]


def test_try_on_needs_consent_and_never_dresses_down(studio):
    client, container, provider, _ = studio
    no_consent = client.post("/api/images/try-on", json=_try(consent=False), headers=_bearer(container)).json()
    assert no_consent["ok"] is False and no_consent["code"] == "consent"
    blocked = client.post("/api/images/try-on", json=_try(name="Red bikini set"), headers=_bearer(container)).json()
    assert blocked["ok"] is False and blocked["code"] == "blocked_item"
    assert provider.calls == [], "refused before any picture is made"
    assert client.post("/api/images/try-on", json=_try(), headers={}).status_code == 401
    room = client.post("/api/images/try-on", json=_try("in_home", "Gas stove", consent=False), headers=_bearer(container))
    assert room.json()["ok"] is True, "a room photo needs no person's consent"


def test_try_on_shares_the_daily_cap_and_failures_give_it_back(studio):
    client, container, provider, credits = studio
    provider.fail = True
    failed = client.post("/api/images/try-on", json=_try(), headers=_bearer(container)).json()
    assert failed["ok"] is False and failed["code"] == "provider_failed" and credits.released
    provider.fail = False
    for _ in range(2):
        assert client.post("/api/images/try-on", json=_try(), headers=_bearer(container)).json()["ok"]
    over = client.post("/api/images/try-on", json=_try(), headers=_bearer(container)).json()
    assert over["code"] == "daily_limit"


def test_try_on_picture_carries_the_askodox_strip_and_never_fails_because_of_it():
    # Owner 2026-11-26: the saved / shared try-on picture carries ASKODOX at the bottom; nothing of the picture is covered.
    import io

    from PIL import Image

    from app.api.routes.image_studio import brand_strip

    buffer = io.BytesIO()
    Image.new("RGB", (400, 600), (200, 120, 90)).save(buffer, format="PNG")
    out = Image.open(io.BytesIO(brand_strip(buffer.getvalue(), "image/png")))
    assert out.size[0] == 400 and out.size[1] > 600
    def near(at, colour):  # a JPEG since 2026-12-25 (a light answer), so a shade off is fine
        return all(abs(a - b) <= 6 for a, b in zip(out.getpixel(at), colour))

    assert near((10, 10), (200, 120, 90)) and near((5, out.size[1] - 3), (20, 28, 60))
    assert brand_strip(b"not a picture", "image/png") == b"not a picture"


def test_try_on_answer_is_a_light_jpeg_and_uses_the_quick_way(studio):
    # Owner 2026-12-25: "2 minutes for one picture". The same picture as PNG was a 3 MB answer.
    import io

    from PIL import Image

    client, container, provider, _ = studio
    noisy = io.BytesIO()
    Image.effect_noise((600, 900), 60).convert("RGB").save(noisy, "PNG")

    def quick(images, prompt):
        provider.calls.append(("quick", len(images), prompt))
        return ImageResult(data=noisy.getvalue(), mime_type="image/png", model="fast"), ""

    provider.edit_fast = quick
    body = client.post("/api/images/try-on", json=_try(), headers=_bearer(container)).json()
    data = base64.b64decode(body["image_base64"])
    assert provider.calls[-1][0] == "quick" and body["mime_type"] == "image/jpeg" and data[:3] == b"\xff\xd8\xff"
    assert len(data) < len(noisy.getvalue()) / 1.5
