import os

from fastapi.testclient import TestClient

import hashlib

from app.api.routes.app_files import ALLOWED, APP_FILES_DIR, CAMERA_AI_MODELS, DOWNLOADED_FONT_FAMILIES


def _client():
    from fastapi import FastAPI
    from app.api.routes.app_files import router

    app = FastAPI()
    app.include_router(router)
    return TestClient(app)


def test_every_listed_file_is_on_disk():
    for name in ALLOWED:
        assert os.path.isfile(os.path.join(APP_FILES_DIR, name)), name


def test_font_is_served_with_long_cache():
    r = _client().get("/api/app-files/NotoSansTamil-Bold.ttf")
    assert r.status_code == 200
    assert r.headers["content-type"] == "font/ttf"
    assert "max-age=2592000" in r.headers["cache-control"]
    assert r.content[:4] in (b"\x00\x01\x00\x00", b"OTTO", b"true")


def test_engine_page_is_served():
    r = _client().get("/api/app-files/companion-engine.html")
    assert r.status_code == 200
    assert "AskodoxEngine" in r.text
    assert r.headers["content-security-policy"] == "sandbox"


def test_names_outside_the_list_are_not_found():
    c = _client()
    for name in ("server.py", "..%2Fserver.py", "NotoSansTelugu-Bold.ttf", "x.ttf", "podx_v2.db"):
        assert c.get(f"/api/app-files/{name}").status_code == 404, name


def test_eight_families_two_weights():
    assert len(DOWNLOADED_FONT_FAMILIES) == 8
    noto = [n for n in ALLOWED if n.startswith("Noto") and n.endswith(".ttf")]
    assert len(noto) == 16
    # The new look's own Telugu letters beside them (owner 2026-12-27).
    assert {n for n in ALLOWED if n.endswith(".ttf")} - set(noto) == {"AnekTelugu-Regular.ttf", "AnekTelugu-Bold.ttf"}


# The app pins these (lib/features/camera_ai/ai_vision.dart askodoxAiModels): a changed file must get a new name.
_MODEL_SHA256 = {
    "askodox-detect-v1.tflite": "0720bf247bd76e6594ea28fa9c6f7c5242be774818997dbbeffc4da460c723bb",
    "askodox-sound-v1.tflite": "4d8b4a53282dc83ef04e3e7dbc4fbc98082e34e44ed798e16c3a0cdd4c584faf",
}


def test_camera_ai_models_are_served_unchanged():
    c = _client()
    assert set(CAMERA_AI_MODELS) == set(_MODEL_SHA256)
    for name, sha in _MODEL_SHA256.items():
        r = c.get(f"/api/app-files/{name}")
        assert r.status_code == 200, name
        assert r.headers["content-type"] == "application/octet-stream"
        assert hashlib.sha256(r.content).hexdigest() == sha, name
    assert c.get("/api/app-files/camera-ai-models-NOTICE.txt").status_code == 200


def test_app_pins_the_same_model_hashes():
    dart = open(os.path.join(os.path.dirname(__file__), "..", "..", "lib", "features", "camera_ai", "ai_vision.dart"),
                encoding="utf-8").read()
    for name, sha in _MODEL_SHA256.items():
        assert name in dart and sha in dart, name


def test_buddy_pictures_are_transparent_webp():
    from app.api.routes.app_files import BROWNIE_STILLS, BUDDY_FILES

    c = _client()
    assert len(BUDDY_FILES) == 24
    for name in BUDDY_FILES + BROWNIE_STILLS:
        r = c.get(f"/api/app-files/{name}")
        assert r.status_code == 200, name
        assert r.headers["content-type"] == "image/webp"
        assert r.content[:4] == b"RIFF" and r.content[8:12] == b"WEBP"
        assert len(r.content) < 60_000, name


def test_brownie_videos_are_small_mp4_and_match_the_app():
    from app.api.routes.app_files import BROWNIE_ACT_FILES, PET_VIDEO_FILES, PET_VIDEOS

    c = _client()
    for name in PET_VIDEO_FILES + BROWNIE_ACT_FILES:
        r = c.get(f"/api/app-files/{name}")
        assert r.status_code == 200, name
        assert r.headers["content-type"] == "video/mp4"
        assert r.content[4:8] == b"ftyp"
        assert len(r.content) < 600_000, name
    from app.services import buddy_acts

    assert set(PET_VIDEOS) <= set(buddy_acts.BROWNIE)  # every clip can be asked for


def test_the_new_look_letters_are_served():
    """Owner 2026-12-27: Anek Telugu reaches phones without a Play upload (docs/designs/new-look)."""
    for weight in ("Regular", "Bold"):
        r = _client().get(f"/api/app-files/AnekTelugu-{weight}.ttf")
        assert r.status_code == 200 and r.content[:4] == b"\x00\x01\x00\x00"
        assert len(r.content) < 400_000


def test_the_opening_pictures_are_served_and_small():
    """Owner 2027-01-02: the first pages' pictures come from here (docs/designs/opening-pages), never inside the app."""
    from app.api.routes.app_files import OPENING_FILES

    c = _client()
    assert len(OPENING_FILES) == 10  # two of them are the older ones, for phones without the newest patch
    total = 0
    for name in OPENING_FILES:
        r = c.get(f"/api/app-files/{name}")
        assert r.status_code == 200, name
        assert r.headers["content-type"] == "image/webp"
        assert r.content[:4] == b"RIFF" and r.content[8:12] == b"WEBP"
        assert int.from_bytes(r.content[4:8], "little") + 8 <= len(r.content), name  # the app refuses half a file by this length
        total += len(r.content)
    assert total < 760_000  # a phone on a slow net brings them while the first page is read
