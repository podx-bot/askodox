"""A thing turned by the finger (owner 2026-12-31): the video's pictures, the seller's yes, both public doors, the bucket, and going away."""
import io
import os
import sys
import time
from contextlib import closing
from datetime import datetime, timedelta, timezone

import pytest
import sqlite3
from fastapi.testclient import TestClient
from PIL import Image

from app.services import media_store, rate_limit, turn_view
from app.services.session_tokens import issue_token
from app.services.video_on_disk import OnDisk

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "tool", "turn_view"))
import drawn  # noqa: E402

OWNER, OTHER = "app-phone-9600000031", "app-phone-9600000032"


@pytest.fixture(scope="module")
def films(tmp_path_factory):
    folder = str(tmp_path_factory.mktemp("films"))
    drawn.make(folder)
    return folder


@pytest.fixture()
def shop(tmp_path, monkeypatch):
    from app.api.app_factory import create_app

    path = str(tmp_path / "shop.db")
    monkeypatch.setenv("PODX_DATABASE_PATH", path)
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "turn-view")
    monkeypatch.setattr(rate_limit, "check", lambda *a, **k: None)
    monkeypatch.setattr(rate_limit, "check_key", lambda *a, **k: None)
    app = create_app()
    http = TestClient(app, raise_server_exceptions=False, follow_redirects=False)

    class Shop:
        db = path

        def go(self, method, where, user=OWNER, **more):
            head = {"Authorization": f"Bearer {issue_token(user, app.state.container.settings.session_token_secret)}"} if user else {}
            return http.request(method, where, headers=head, **more)

    s = Shop()
    s.id = s.go("POST", "/api/pos/businesses", json={"name": "Turn Tables", "state_code": "37", "template": "kirana"}).json()["id"]
    assert s.go("PUT", f"/api/pos/businesses/{s.id}/link", json={"slug": "turn-tables", "enabled": True, "whatsapp": "9600000031"}).status_code == 200
    s.item = s.go("POST", f"/api/pos/businesses/{s.id}/products", json={"name": "Laptop table", "unit": "pcs", "price_paise": 90000}).json()["id"]
    s.door = f"/api/pos/businesses/{s.id}/products/{s.item}/turn"
    return s


def _send(shop, films, name="round", user=OWNER):
    with open(f"{films}/{name}.mp4", "rb") as film:
        return shop.go("POST", shop.door, user=user, files={"file": ("v.mp4", film, "video/mp4")}, data={"mime": "video/mp4"})


def test_the_pictures_of_every_kind_of_video(films):
    for name, closed in (("round", True), ("more", True), ("pot", True), ("half", False)):
        made = turn_view.pictures_from(OnDisk(f"{films}/{name}.mp4"))
        assert made["closed"] is closed, name
        assert len(made["each"]) == 6 and Image.open(io.BytesIO(made["all"])).size == (made["w"] * 6, made["h"] * 4)
        assert max(Image.open(io.BytesIO(made["each"][0])).size) == turn_view.SHARP * 2
    for name, why in (("still", "still"), ("short", "short")):
        with pytest.raises(turn_view.Refused, match=why):
            turn_view.pictures_from(OnDisk(f"{films}/{name}.mp4"))


def test_from_the_video_to_the_buyer_and_away_again(shop, films):
    assert shop.go("GET", shop.door).json() == {"turn": ""}
    assert _send(shop, films, user=OTHER).status_code in (403, 404)
    first = _send(shop, films).json()
    assert first["problem"] == "" and first["closed"] is True
    # Only a draft: nobody sees it in the shop, the seller can open it.
    link = f"/s/turn-tables/360/{shop.item}"
    assert shop.go("GET", link, user="").status_code == 404 and "/360/" not in shop.go("GET", "/s/turn-tables", user="").text
    page = shop.go("GET", f"/api/turn-view/{first['turn']}", user="")
    assert page.status_code == 200 and "https:" in page.headers["content-security-policy"] and "/*CONFIG*/" not in page.text
    assert shop.go("GET", f"/api/turn-view/{first['turn']}/all.webp", user="").headers["cache-control"] == "no-store"
    assert shop.go("POST", f"{shop.door}/{first['turn']}/keep", user=OTHER).status_code in (403, 404)
    for _ in range(2):  # his yes, also when it is sent twice
        assert shop.go("POST", f"{shop.door}/{first['turn']}/keep").json() == {"turn": first["turn"]}
    assert shop.go("GET", shop.door).json() == {"turn": first["turn"]}
    assert f'href="{link}"' in shop.go("GET", "/s/turn-tables", user="").text
    opened = shop.go("GET", link, user="")
    assert opened.status_code == 200 and f'"{link}"' in opened.text and "script-src 'unsafe-inline'" in opened.headers["content-security-policy"]
    for name in ("all", "0", "5"):
        assert shop.go("GET", f"{link}/{name}.webp", user="").headers["content-type"] == "image/webp"
    for name in ("6", "x", "-1", "00"):
        assert shop.go("GET", f"{link}/{name}.webp", user="").status_code == 404
    menu = shop.go("GET", f"/api/pos/businesses/{shop.id}/desk/menu").json()
    rows = menu["menu"] if "menu" in menu else menu["items"]
    assert [r["turn"] for r in rows if r["id"] == shop.item] == [first["turn"]]
    # A new one takes its place; the old files go.
    second = _send(shop, films, "pot").json()["turn"]
    shop.go("POST", f"{shop.door}/{second}/keep")
    media_store.forget_marked(shop.db)
    assert {n[:32] for n in os.listdir(os.path.join(os.path.dirname(shop.db), "item_turns"))} == {second}
    assert shop.go("GET", f"/api/turn-view/{first['turn']}", user="").status_code == 404
    assert shop.go("DELETE", f"{shop.door}/{second}").json() == {"turn": ""}
    assert shop.go("GET", link, user="").status_code == 404


def test_a_bad_video_says_why(shop, films, tmp_path):
    assert _send(shop, films, "still").json() == {"turn": "", "problem": "still"}
    assert _send(shop, films, "short").json()["problem"] == "short"
    (tmp_path / "no.mp4").write_bytes(b"not a video" * 50)
    assert _send(shop, str(tmp_path), "no").json()["problem"] == "unreadable"


class Bucket:
    store: dict = {}

    def put(self, key, path, content_type):
        assert content_type == "image/webp"
        with open(path, "rb") as handle:
            Bucket.store[key] = handle.read()

    def size(self, key):
        return len(Bucket.store[key]) if key in Bucket.store else None

    def link(self, key, content_type, filename="", seconds=0):
        return f"https://bucket.test/{key}"

    def delete(self, key):
        Bucket.store.pop(key, None)


def test_it_moves_to_the_bucket_and_leaves_it_with_the_item(shop, films, monkeypatch):
    view = _send(shop, films).json()["turn"]
    shop.go("POST", f"{shop.door}/{view}/keep")
    monkeypatch.setattr(media_store, "configured", lambda: True)
    monkeypatch.setattr(media_store, "_default_bucket", Bucket)
    monkeypatch.setattr(media_store.response, "__kwdefaults__", {**media_store.response.__kwdefaults__, "bucket_factory": Bucket})
    fetch = lambda url, a, b: Bucket.store[url.split("bucket.test/")[1]][a:b + 1]  # noqa: E731
    media_store.run(shop.db, bucket_factory=Bucket, fetch=fetch, clock=lambda: time.time() + 7200)
    folder = os.path.join(os.path.dirname(shop.db), "item_turns")
    assert len(Bucket.store) == 7 and os.listdir(folder) == []
    moved = shop.go("GET", f"/s/turn-tables/360/{shop.item}/2.webp", user="")
    assert moved.status_code == 302 and moved.headers["location"].endswith(f"{view}-2.webp")
    assert turn_view.tidy(shop.db) == {"gone": 0, "lost": 0}
    with closing(sqlite3.connect(shop.db)) as conn:
        conn.execute("UPDATE pos_products SET active = 0, updated_at = ? WHERE id = ?", ((datetime.now(timezone.utc) - timedelta(days=40)).isoformat(), shop.item))
        conn.commit()
    assert turn_view.tidy(shop.db)["gone"] == 1
    media_store.forget_marked(shop.db, bucket=Bucket())
    assert Bucket.store == {}


def test_drafts_and_accounts_go(shop, films):
    view = _send(shop, films).json()["turn"]
    assert turn_view.tidy(shop.db, now=datetime.now(timezone.utc) + timedelta(hours=4))["gone"] == 1
    assert shop.go("GET", f"/api/turn-view/{view}", user="").status_code == 404
    view = _send(shop, films).json()["turn"]
    shop.go("POST", f"{shop.door}/{view}/keep")
    with closing(sqlite3.connect(shop.db)) as conn:
        turn_view.erase_in(conn, OWNER)
        conn.commit()
        assert conn.execute("SELECT COUNT(*) FROM pos_product_turns").fetchone()[0] == 0
        assert conn.execute("SELECT COUNT(*) FROM media_offload WHERE folder = 'item_turns' AND forget_at IS NOT NULL AND name LIKE ?", (view + '%',)).fetchone()[0] == 7


def test_the_website_lets_its_script_run():
    with open(os.path.join(os.path.dirname(__file__), "..", "..", "website", "server", "Caddyfile"), encoding="utf-8") as handle:
        text = handle.read()
    assert text.index("handle @askodox_turn") < text.index("handle @askodox_shop_links")
    assert turn_view.CSP in text
