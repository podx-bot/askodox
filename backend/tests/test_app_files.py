import os

from fastapi.testclient import TestClient

from app.api.routes.app_files import ALLOWED, APP_FILES_DIR, DOWNLOADED_FONT_FAMILIES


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
    assert len([n for n in ALLOWED if n.endswith(".ttf")]) == 16
