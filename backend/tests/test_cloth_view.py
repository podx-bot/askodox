"""One photo -> a 360 view (owner 2026-12-25). The photo here is drawn, never a real person's."""
from __future__ import annotations

import base64
import io
import json
import sqlite3
from pathlib import Path

import pytest
from PIL import Image, ImageDraw

from app.services import cloth_view as cv
from app.services import shopkeeper_talk as st
from tests.test_shopkeeper_talk import Brain, SHOP, say, use


def photo(cloth=(120, 20, 70)) -> bytes:
    picture = Image.new("RGB", (900, 1600), (210, 200, 180))
    draw = ImageDraw.Draw(picture)
    draw.polygon([(150, 300), (760, 340), (740, 1400), (180, 1380)], fill=cloth)
    for y in range(400, 1350, 150):
        for x in range(230, 720, 130):
            draw.ellipse((x, y, x + 40, y + 40), fill=(220, 190, 120))
    box = io.BytesIO()
    picture.save(box, "JPEG", quality=92)
    return box.getvalue()


READ = {"cloth": True, "corners": [[180, 200], [830, 225], [810, 860], [215, 850]], "height_cm": 100, "clear": True, "name": "వైన్ రంగు చీర", "about": "బంగారు పువ్వులు",
        "highlights": ["బంగారు ప్రింట్", 5], "voice": "చూడండి ఎంత బాగుందో. కేవలం ₹500 మాత్రమే.", "label": {"fabric": "PEDDI SILK", "mrp": 1100}}


def test_only_the_cloth_is_taken_and_it_keeps_its_colour():
    made = cv.cloth_from(photo(), READ)
    cloth = Image.open(io.BytesIO(made["cloth"])).convert("RGB")
    assert cloth.height > cloth.width and max(cloth.size) <= 1536
    r, g, b = cloth.resize((1, 1)).getpixel((0, 0))
    assert r > b > g  # wine stays wine; the cream wall is not in it
    wall = [p for p in cloth.resize((60, 90)).getdata() if min(p) > 170]
    assert len(wall) < 30
    assert made["scale"][1] == pytest.approx(1.13, abs=.02) and made["mrp"] == 1100 and "500" not in made["voice"]


@pytest.mark.parametrize("corners", [None, [[0, 0], [5, 0], [5, 5], [0, 5]], [[0, 0], [900, 900], [900, 0], [0, 900]], [[0, 0]] * 4, [[1, 2], "x", 3, 4]])
def test_a_wrong_piece_is_refused(corners):
    with pytest.raises(cv.Refused):
        cv.cloth_from(photo(), {**READ, "corners": corners})
    with pytest.raises(cv.Refused):
        cv.cloth_from(photo(), {"cloth": False})


def test_real_sarees_stand_first_in_a_saree_shop_and_nowhere_else():
    own = lambda names: cv.own_goods(names, "https://x.example", [])  # noqa: E731
    saree = {**SHOP, "shop_kind": "saree shop", "show": [1]}
    done = st.turn({}, "చీర కావాలి", ask=Brain([use("open_shop", saree)], [say("ఇవి చూడండి.")]), own=own)
    assert [g["view"] for g in done["goods"]] == ["wine", "blue"] and done["goods"][0]["usual"] == 1100
    assert "| 360" in st.shelf_words(done["state"]["shelf"]) and "https://x.example/api/app-files/saree-wine-front-v1.webp" == done["goods"][0]["image"]
    assert "speak of THESE now" in str(done["state"]["messages"]) and done["state"]["shelf"]["goods"][2]["name"] == "క్రీమ్ చొక్కా"
    bill = st.work_out(done["state"]["shelf"], {"lines": [{"id": "g1", "qty": 1}], "delivery": False})
    assert bill["total"] == 550 and bill["saved_all"] == 550
    assert "'view':" not in str(st.turn({}, "చొక్కా", ask=Brain([use("open_shop", {**SHOP, "show": [1]})], [say("ఇది చూడండి.")]), own=own)["goods"])


def test_every_file_of_the_page_is_served():
    from app.api.routes.app_files import ALLOWED, APP_FILES_DIR, SAREE_FILES

    assert all((Path(APP_FILES_DIR) / name).is_file() and name in ALLOWED for name in SAREE_FILES)
    for view in cv.READY:
        page = cv.page(view, None)
        config = json.loads(page.split('type="application/json">')[1].split("</script>")[0])
        assert config["mesh"].rsplit("/", 1)[1] in ALLOWED and config["body"].rsplit("/", 1)[1] in ALLOWED
    assert "http://" not in page and "https://" not in page  # nothing from outside


def test_routes_make_keep_show_and_erase(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import test_runs
    from app.services.session_tokens import issue_token

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "app.db"))
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "cloth-view-test-secret-0000000000001")
    app = create_app()
    client = TestClient(app)
    container = app.state.container
    head = {"Authorization": "Bearer " + issue_token("app-phone-9000000001", container.settings.session_token_secret)}
    body = {"photo": base64.b64encode(photo()).decode()}
    assert client.post("/api/me/cloth-views", json=body).status_code == 401
    monkeypatch.setattr(test_runs, "who_tests", lambda *_: (False, False))
    assert client.post("/api/me/cloth-views", json=body, headers=head).status_code == 403
    monkeypatch.setattr(test_runs, "who_tests", lambda *_: (True, False))
    service = container.universal_image_service
    monkeypatch.setattr(service, "anthropic_api_key", "k")
    answer = dict(READ)
    monkeypatch.setattr(service, "_analyze_claude_many", lambda *_: answer)
    made = client.post("/api/me/cloth-views", json=body, headers=head).json()
    view = made["id"]
    assert made["name"] == "వైన్ రంగు చీర" and made["problem"] == ""
    page = client.get(f"/api/cloth-view/{view}")
    assert page.status_code == 200 and f"/api/cloth-view/{view}/cloth.webp" in page.text and "default-src 'none'" in page.headers["content-security-policy"]
    assert client.get(f"/api/cloth-view/{view}/cloth.webp").headers["content-type"] == "image/webp"
    assert client.get(f"/api/cloth-view/{view}/front.webp").status_code == 404
    front = base64.b64encode(photo()).decode()
    assert client.post(f"/api/me/cloth-views/{view}/keep", json={"price": 700, "voice": False, "front": front}, headers=head).json() == {"ok": True}
    assert client.get(f"/api/cloth-view/{view}/about").json()["voice"] == "" and client.get("/api/cloth-view/wine/about").json()["voice"]
    from app.api.routes.cloth_view import views

    class Req:
        pass
    req = Req()
    req.app = app
    goods = cv.own_goods("చీరలు", "", views(req).kept())
    assert goods[0]["view"] == view and goods[0]["price"] == 700 and goods[0]["usual"] == 1100 and len(goods) == 3
    answer.update(cloth=False)
    assert client.post("/api/me/cloth-views", json=body, headers=head).json()["problem"] == "no_cloth"
    with sqlite3.connect(container.settings.database_path) as conn:
        cv.erase_in(conn, "app-phone-9000000001")
    assert client.get(f"/api/cloth-view/{view}").status_code == 404
