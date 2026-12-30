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


def _spread() -> tuple[Image.Image, dict]:
    p = Image.new("RGB", (1000, 800), (205, 198, 186))
    d = ImageDraw.Draw(p)
    d.rectangle((50, 100, 950, 700), fill=(18, 104, 74))
    d.rectangle((50, 100, 950, 160), fill=(150, 22, 44))
    d.rectangle((50, 100, 950, 108), fill=(214, 172, 74))
    d.rectangle((650, 160, 950, 700), fill=(40, 40, 160))
    mil = lambda *q: [[round(x), round(y / .8)] for x, y in q]  # noqa: E731
    return p, {"border": {"corners": mil((60, 114), (640, 114), (640, 174), (60, 174)), "outer": "top", "wide_cm": 10},
               "pallu": {"corners": mil((650, 160), (950, 160), (950, 700), (650, 700)), "end": "right", "long_cm": 60, "full": False}}


def test_the_border_is_found_where_it_really_is_and_the_pallu_lies_once_on_the_end():
    photo_, read = _spread()
    band = cv.border_from(photo_, read["border"])  # pointed at 14 px too low
    strip = Image.open(io.BytesIO(band["border"])).convert("RGB")
    column = [strip.getpixel((strip.width // 2, round((strip.height - 1) * k))) for k in (.06, .5, .92)]
    assert column[0][0] > 180 and column[0][1] > 130  # its gold line is on the outside
    assert all(c[0] > 110 and c[1] < 70 for c in column[1:])  # red to its inner side: no green body in it
    assert band["edge"][0] == pytest.approx(10 / 115, abs=.001)
    end = cv.pallu_from(photo_, read["pallu"])
    assert end["end"] == [1.0, 0]
    assert Image.open(io.BytesIO(end["pallu"])).convert("RGB").resize((1, 1)).getpixel((0, 0))[2] > 110
    for wrong in (None, "x", {}, {"corners": [[0, 0]] * 4}, {"corners": [[1, 1], [2, 1], [2, 2], [1, 2]], "outer": "top", "end": "top"}, {**read["border"], "outer": "", "end": 5}):
        assert cv.border_from(photo_, wrong) is None and cv.pallu_from(photo_, wrong) is None
    view = "a" * 32
    page = cv.page(view, {"scale": [1, 1], **band, **end})
    assert f"/api/cloth-view/{view}/border.webp" in page and f"/api/cloth-view/{view}/pallu.webp" in page
    assert "pallu.webp" not in cv.page(view, {"scale": [1, 1], **band})


def test_an_older_book_gets_its_new_columns_and_the_pallu_comes_later(tmp_path):
    path = str(tmp_path / "old.db")
    with sqlite3.connect(path) as conn:
        conn.execute("CREATE TABLE cloth_views (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, facts TEXT NOT NULL, cloth BLOB NOT NULL, front BLOB, kept INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL)")
    book = cv.ClothViews(path)
    cv.ClothViews(path)
    view = book.add("me", cv.cloth_from(photo(), READ))
    assert book.get(view)["pallu"] is None
    end = cv.pallu_from(*(lambda p, r: (p, r["pallu"]))(*_spread()))
    assert not book.add_pallu("other", view, end) and book.add_pallu("me", view, end)
    assert book.keep("me", view, price=900, voice=True)
    got = book.get(view)
    assert got["pallu"] == end["pallu"] and got["end"] == [1.0, 0] and got["price"] == 900 and got["cloth"]


def test_the_pallu_route_as_the_phone_calls_it(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import test_runs
    from app.services.session_tokens import issue_token

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "app.db"))
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "cloth-view-test-secret-0000000000001")
    app = create_app()
    client = TestClient(app)
    secret = app.state.container.settings.session_token_secret
    head = {"Authorization": "Bearer " + issue_token("app-phone-9000000001", secret)}
    other = {"Authorization": "Bearer " + issue_token("app-phone-9000000002", secret)}
    monkeypatch.setattr(test_runs, "who_tests", lambda *_: (True, False))
    service = app.state.container.universal_image_service
    monkeypatch.setattr(service, "anthropic_api_key", "k")
    spread, read = _spread()
    box = io.BytesIO()
    spread.save(box, "JPEG", quality=92)
    body = {"photo": base64.b64encode(box.getvalue()).decode()}
    answer = dict(READ)
    monkeypatch.setattr(service, "_analyze_claude_many", lambda *_: answer)
    made = client.post("/api/me/cloth-views", json={"photo": base64.b64encode(photo()).decode(), "language": "te"}, headers=head).json()
    assert made["pallu"] is False and made["border"] is False
    path = f"/api/me/cloth-views/{made['id']}/pallu"
    answer.clear()
    answer.update(pallu=None)
    assert client.post(path, json=body).status_code == 401
    assert client.post(path, json=body, headers=other).status_code == 404
    assert client.post(path, json=body, headers=head).json() == {"ok": False, "problem": "no_pallu"}
    answer.update(pallu=read["pallu"])
    assert client.post(path, json=body, headers=head).json() == {"ok": True, "problem": ""}
    assert client.get(f"/api/cloth-view/{made['id']}/pallu.webp").headers["content-type"] == "image/webp"
    assert "pallu.webp" in client.get(f"/api/cloth-view/{made['id']}").text


def test_a_piece_is_turned_by_the_side_it_ends_at():
    p = Image.new("RGB", (400, 400), (90, 90, 90))
    d = ImageDraw.Draw(p)
    for box, colour in (((100, 100, 300, 130), (250, 0, 0)), ((270, 100, 300, 300), (0, 250, 0)), ((100, 270, 300, 300), (0, 0, 250)), ((100, 100, 130, 300), (250, 250, 0))):
        d.rectangle(box, fill=colour)
    corners = [[250, 250], [750, 250], [750, 750], [250, 750]]
    for side, colour in (("top", (250, 0, 0)), ("right", (0, 250, 0)), ("bottom", (0, 0, 250)), ("left", (250, 250, 0))):
        end = cv.flat_piece(p, cv.corners_of(cv._turned({"corners": corners, "end": side}, "end", False)))
        assert max(abs(a - b) for a, b in zip(end.getpixel((end.width // 2, end.height - 6)), colour)) < 40, side
        top = cv.flat_piece(p, cv.corners_of(cv._turned({"corners": corners, "outer": side}, "outer", True)))
        assert max(abs(a - b) for a, b in zip(top.getpixel((top.width // 2, 6)), colour)) < 40, side


def test_the_body_holds_no_border_and_a_saree_lying_sideways_is_stood_up():
    p, _ = _spread()
    box = io.BytesIO()
    p.save(box, "JPEG", quality=95)
    whole = {**READ, "corners": [[50, 125], [950, 125], [950, 875], [50, 875]]}  # the first look took everything
    body = {"corners": [[60, 260], [600, 260], [600, 850], [60, 850]], "across_cm": 85}
    made = cv.cloth_from(box.getvalue(), whole, {"body": body, "border": None, "pallu": None})
    cloth = Image.open(io.BytesIO(made["cloth"])).convert("RGB")
    assert all(g > r and g > b for r, g, b in cloth.resize((12, 12), Image.Resampling.BOX).getdata())
    side = cv.cloth_from(box.getvalue(), whole, {"body": body, "border": {"outer": "left"}})
    turned = Image.open(io.BytesIO(side["cloth"]))
    assert turned.size[0] < turned.size[1] or cloth.size[0] > cloth.size[1] and turned.size[0] == pytest.approx(cloth.size[1], abs=2)
    assert "border" not in side
    odd = cv.cloth_from(box.getvalue(), {**whole, "corners": body["corners"]}, {"body": {"corners": "x"}})
    assert odd["cloth"]
