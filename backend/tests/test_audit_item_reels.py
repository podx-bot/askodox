"""The short reels of a shop's items are files, not rows of the main database (full audit 2026-12-28, NEW-2): the owner saves a video's
items, the reel plays from the app and from the shop's link, moves to the bucket, and goes with the item, the shop or the account."""
import os
import sqlite3
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.services import media_store, rate_limit
from app.services.session_tokens import issue_token

OWNER = "app-phone-9600000021"
REEL, NEWER = b"\x00\x00\x00\x18ftypmp42" + b"first reel " * 400, b"\x00\x00\x00\x18ftypmp42" + b"newer reel " * 500


class Bucket:
    store: dict = {}

    def put(self, key, path, content_type):
        Bucket.store[key] = Path(path).read_bytes()

    def size(self, key):
        return len(Bucket.store[key]) if key in Bucket.store else None

    def link(self, key, content_type, filename="", seconds=0):
        return f"https://bucket.test/{key}"

    def get_to(self, key, path):
        Path(path).write_bytes(Bucket.store[key])

    def delete(self, key):
        Bucket.store.pop(key, None)


class Shop:
    def __init__(self, folder, monkeypatch):
        from app.api.app_factory import create_app

        self.path = str(folder / "shop.db")
        monkeypatch.setenv("PODX_DATABASE_PATH", self.path)
        monkeypatch.setenv("SESSION_TOKEN_SECRET", "item-reels")
        monkeypatch.setattr(rate_limit, "check", lambda *a, **k: None)
        monkeypatch.setattr(rate_limit, "check_key", lambda *a, **k: None)
        self.app, self.folder = create_app(), folder / "item_reels"
        self.http = TestClient(self.app, raise_server_exceptions=False, follow_redirects=False)
        self.head = {"Authorization": f"Bearer {issue_token(OWNER, self.app.state.container.settings.session_token_secret)}"}
        self.id = self.go("POST", "/api/pos/businesses", name="Reel Mobiles", state_code="37", template="kirana")["id"]
        self.go("PUT", f"/api/pos/businesses/{self.id}/link", slug="reel-mobiles", enabled=True, whatsapp="9600000021")
        self.patch = monkeypatch
        self.go("GET", f"/api/pos/businesses/{self.id}/desk/menu")  # the desk is made at the first look

    def go(self, method, path, **body):
        out = self.http.request(method, path, headers=self.head, json=body or None)
        assert out.status_code < 300, (path, out.status_code, out.text[:300])
        return out.json()

    def add(self, name, clip, price=50000):
        """What the video reader does with the scenes it cut, then the owner's own yes through the real route."""
        from app.services import pos_menu_video

        self.patch.setattr(pos_menu_video, "cut_clips", lambda data, mime, seconds: [clip])
        items = [{"name": name, "price_paise": price, "at_second": 1.0}]
        self.app.state.container.pos_frontdesk._clip_drafts(self.id, b"video", "video/mp4", items)
        self.draft = items[0]["clip"]
        assert self.http.get(f"/api/pos/businesses/{self.id}/desk/menu/clip/{self.draft}").content == clip  # seen before the yes
        self.go("POST", f"/api/pos/businesses/{self.id}/desk/menu/import", items=[{"name": name, "price_paise": price, "unit": "pcs",
                                                                                   "clip": self.draft}])
        return next(m for m in self.go("GET", f"/api/pos/businesses/{self.id}/desk/menu")["items"] if m["name"] == name)

    def plays(self, item):
        return [self.http.get(page, headers={"Range": "bytes=4-7"}) for page in (f"/api/pos/shops/{self.id}/clip/{item['id']}", f"/s/reel-mobiles/v/{item['id']}")]

    def rows(self, sql, *args):
        with sqlite3.connect(self.path) as conn:
            out = conn.execute(sql, args).fetchall()
        return out

    def files(self):
        return sorted(p.name for p in self.folder.iterdir()) if self.folder.is_dir() else []

    def age(self, seconds=7200):
        for name in self.files():
            os.utime(self.folder / name, (time.time() - seconds,) * 2)


@pytest.fixture()
def shop(tmp_path, monkeypatch):
    return Shop(tmp_path, monkeypatch)


@pytest.fixture()
def bucket(monkeypatch):
    for name in ("BUCKET", "ENDPOINT", "ACCESS_KEY_ID", "SECRET_ACCESS_KEY"):
        monkeypatch.setenv(f"ASKODOX_BACKUP_{name}", "x")
    Bucket.store = {}
    monkeypatch.setattr(media_store, "_bucket", Bucket())  # what the pages ask when a file is not on the disk
    return lambda db: media_store.run(db, bucket_factory=Bucket, fetch=lambda url, a, b: Bucket.store[url.split("bucket.test/")[1]][a:b + 1])


def test_a_new_reel_is_a_file_and_the_database_keeps_only_its_name(shop):
    item = shop.add("Phone A", REEL)
    assert item["has_clip"] is True
    for page in shop.plays(item):
        assert (page.status_code, page.content, page.headers["content-type"]) == (206, b"ftyp", "video/mp4")
    assert shop.http.get(f"/s/reel-mobiles/v/{item['id']}").content == REEL
    for table in ("pos_product_clips", "pos_video_clip_drafts"):
        assert not [r for r in shop.rows(f"SELECT length(clip) FROM {table}") if r[0]], f"{table} still holds the video itself"
    assert len(shop.files()) == 1
    # A better video of the same item takes the first one's place, and the first file goes.
    shop.add("Phone A", NEWER)
    media_store.forget_marked(shop.path)
    assert len(shop.files()) == 1 and shop.http.get(f"/api/pos/shops/{shop.id}/clip/{item['id']}").content == NEWER
    assert shop.http.get(f"/api/pos/shops/{shop.id}/clip/nothing").status_code == 404
    assert shop.http.get("/s/reel-mobiles/v/nothing").status_code == 404


def test_it_moves_to_the_bucket_and_still_plays_and_still_joins_a_video(shop, bucket):
    item = shop.add("Phone A", REEL)
    shop.age()
    assert bucket(shop.path)["removed"] == 1 and shop.files() == [] and list(Bucket.store.values()) == [REEL]
    for page in shop.plays(item):
        assert page.status_code == 302 and page.headers["location"] == f"https://bucket.test/{next(iter(Bucket.store))}"
    # One video out of the items' reels (camera work) reads the bytes: they are fetched back.
    camera = _camera(shop)
    assert camera.reel_clips(shop.id, OWNER, [], [item["id"]]) == [REEL]


def _camera(shop):
    from app.services.camera_work import CameraWork
    from app.services.pos_store import PosStore

    return CameraWork(PosStore(shop.path))


def _old_row(shop, item, clip):
    """A reel as it was saved before: the whole video in the row."""
    with sqlite3.connect(shop.path) as conn:
        conn.execute("INSERT OR REPLACE INTO pos_product_clips (product_id, business_id, clip, at) VALUES (?, ?, ?, '2026-12-05')",
                     (item, shop.id, clip))


def test_reels_that_lie_in_the_database_move_out_a_few_at_a_time_and_play_all_the_time(shop):
    from app.services import item_reels, tidy_up

    ids = [shop.go("POST", f"/api/pos/businesses/{shop.id}/products", name=f"Item {n}", unit="pcs", price_paise=1000)["id"] for n in range(5)]
    for n, product in enumerate(ids):
        _old_row(shop, product, REEL + bytes([n]))
    assert shop.http.get(f"/api/pos/shops/{shop.id}/clip/{ids[4]}").content == REEL + b"\x04"  # before it moved
    assert item_reels.tidy(shop.path, most=2)["moved"] == 2
    assert shop.rows("SELECT COUNT(*) FROM pos_product_clips WHERE length(clip) > 0")[0][0] == 3
    dict(tidy_up._own_purges(shop.app.state.container))["item_reels"]()  # the round every two hours does the rest
    assert shop.rows("SELECT COUNT(*) FROM pos_product_clips WHERE length(clip) > 0")[0][0] == 0
    for n, product in enumerate(ids):
        assert shop.http.get(f"/s/reel-mobiles/v/{product}").content == REEL + bytes([n])
    assert len(shop.files()) == 5 and item_reels.tidy(shop.path) == {"moved": 0, "gone": 0, "lost": 0}
    with sqlite3.connect(shop.path) as conn:  # a copy of the database carries no video any more
        assert not any(b"first reel" in bytes(r[0]) for r in conn.execute("SELECT clip FROM pos_product_clips"))


def test_the_file_goes_with_the_item(shop, bucket):
    from app.services import item_reels

    item, other = shop.add("Phone A", REEL), shop.add("Phone B", NEWER)
    shop.age()
    bucket(shop.path)
    shop.go("PATCH", f"/api/pos/businesses/{shop.id}/products/{item['id']}", active=False)
    assert [p.status_code for p in shop.plays(item)] == [404, 404], "an item taken off shows no video"
    assert item_reels.tidy(shop.path)["gone"] == 0  # taken off today: it may come back with its reel
    later = datetime.now(timezone.utc) + timedelta(days=item_reels.GONE_DAYS + 1)
    assert item_reels.tidy(shop.path, now=later)["gone"] == 1
    bucket(shop.path)
    assert list(Bucket.store.values()) == [NEWER] and shop.plays(other)[0].status_code == 302


def test_a_video_nobody_said_yes_to_leaves_no_file(shop):
    from app.services import item_reels, pos_menu_video

    shop.patch.setattr(pos_menu_video, "cut_clips", lambda data, mime, seconds: [REEL])
    items = [{"name": "Phone A", "at_second": 1.0}]
    shop.app.state.container.pos_frontdesk._clip_drafts(shop.id, b"video", "video/mp4", items)
    shop.age()
    assert item_reels.tidy(shop.path)["lost"] == 0, "its draft still waits for the owner's yes"
    from app.services import tidy_up

    tidy_up.clean_rows(shop.path, now=datetime.now(timezone.utc) + timedelta(hours=4))
    assert item_reels.tidy(shop.path)["lost"] == 1
    media_store.forget_marked(shop.path)
    assert shop.files() == []


def test_the_files_go_with_the_account_and_with_the_shop(shop, bucket):
    from app.services import item_reels

    shop.add("Phone A", REEL)
    shop.age()
    bucket(shop.path)
    shop.add("Phone B", NEWER)
    assert len(Bucket.store) == 1 and len(shop.files()) == 1
    # The shop's rows are taken away as a whole (the owner's test reset): nothing names the files any more.
    kept = shop.rows("SELECT product_id, business_id, clip, file, at FROM pos_product_clips")
    with sqlite3.connect(shop.path) as conn:
        conn.execute("DELETE FROM pos_product_clips WHERE business_id = ?", (shop.id,))
    shop.age()
    assert item_reels.tidy(shop.path)["lost"] == 2
    with sqlite3.connect(shop.path) as conn:  # ... and here everything is as before again
        conn.executemany("INSERT INTO pos_product_clips (product_id, business_id, clip, file, at) VALUES (?,?,?,?,?)", kept)
        conn.execute("UPDATE media_offload SET forget_at = NULL WHERE checked_at IS NOT NULL")
        conn.execute("DELETE FROM media_offload WHERE checked_at IS NULL")
    out = shop.http.delete("/api/me?confirm=DELETE", headers=shop.head)
    assert out.status_code == 200, out.text
    assert shop.files() == [] and shop.rows("SELECT COUNT(*) FROM pos_product_clips")[0][0] == 0
    bucket(shop.path)
    assert Bucket.store == {}


def test_what_we_say_about_keeping_them_is_what_the_code_does():
    from app.services import data_notices, item_reels, volume

    assert {r["id"]: r.get("days") for r in data_notices.RETENTION}["item_reels"] == item_reels.GONE_DAYS
    assert item_reels.FOLDER in media_store.FOLDERS and item_reels.FOLDER in volume.FOLDERS
