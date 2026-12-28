"""Full audit 2026-12-28, the server's small disk: what grows is counted, kept small, cleaned after the days that were
promised, and copied away; the owner hears it long before a shop cannot save a bill."""
import ast
import dataclasses
import io
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import threading
import time
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace

import pytest
from fastapi import FastAPI, HTTPException, Request
from fastapi.testclient import TestClient
from PIL import Image

from app.api.ranged import ranged
from app.services import (auto_backup, before_start, brave_web_search_provider, conversation_backup, data_notices, db_backup, explainer,
                          field_crypt, media_store, ops_alerts, paid_guard, pos_print, shared_memory, small_picture, tidy_up,
                          video_files, volume)
from app.services.session_tokens import issue_token

APP = Path(__file__).resolve().parents[1] / "app"
NOW = datetime(2026, 12, 28, 6, 0, tzinfo=timezone.utc)
MP4 = b"\x00\x00\x00\x18ftypmp42"
PASS = "a-long-test-passphrase-123"


def picture(size=(1600, 1200), kind="PNG", noise=True) -> bytes:
    image = Image.effect_noise(size, 60).convert("RGB") if noise else Image.new("RGB", size, (200, 120, 40))
    out = io.BytesIO()
    image.save(out, kind)
    return out.getvalue()


def full_disk(monkeypatch, free=100 * volume.MB, total=2048 * volume.MB):
    monkeypatch.setattr(volume.shutil, "disk_usage", lambda path: SimpleNamespace(total=total, used=total - free, free=free))


@pytest.fixture()
def server_env(monkeypatch, tmp_path):
    from server import app, container

    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, database_path=str(tmp_path / "space.db")))
    return TestClient(app), container, str(tmp_path / "space.db")


def person(container):
    who = "app-phone-91" + str(uuid.uuid4().int)[:10]
    return who, {"Authorization": f"Bearer {issue_token(who, container.settings.session_token_secret)}"}


# ------------------------------------------------------------------------------------------------- is there room --

def test_the_last_part_of_the_disk_is_kept_for_bills(tmp_path, monkeypatch):
    path = str(tmp_path / "video_uploads" / "a.mp4")
    assert volume.room_for(path, 10 * volume.MB)
    full_disk(monkeypatch, free=310 * volume.MB)
    assert volume.room_for(path, 5 * volume.MB) and not volume.room_for(path, 20 * volume.MB)
    with pytest.raises(HTTPException) as refused:
        volume.need_room(path, 20 * volume.MB)
    assert refused.value.status_code == 503 and refused.value.detail["code"] == "no_room" and refused.value.detail["message_te"]


def test_a_cut_off_write_leaves_no_file_that_counts_as_saved(tmp_path, monkeypatch):
    path = tmp_path / "x" / "story.mp4"
    volume.save_whole(str(path), b"one")

    def broken(*_):
        raise OSError("disk full")

    monkeypatch.setattr(volume.os, "replace", broken)
    with pytest.raises(OSError):
        volume.save_whole(str(path), b"two")
    assert path.read_bytes() == b"one" and [p.name for p in path.parent.iterdir()] == ["story.mp4"]


def test_every_folder_beside_the_database_is_in_the_picture_of_the_disk():
    found = set()
    for file in APP.rglob("*.py"):
        text = file.read_text(encoding="utf-8")
        for match in re.finditer(r"dirname\((?:os\.path\.abspath\()?[^\n]*(?:db|database)[^\n]*\n?[^\n]*?[\"']([a-z]+_[a-z_]+)[\"']\)", text):
            found.add(match.group(1))
    assert {"video_uploads", "tts_cache", "staff_uploads"} <= found
    assert found - set(volume.FOLDERS) == set(), "a new folder that grows: add it to volume.FOLDERS"


# ------------------------------------------------------------------------------------------------- small pictures --

def test_pictures_are_kept_small_and_what_is_no_picture_stays(tmp_path):
    big = picture()
    made, mime = small_picture.small(big)
    assert mime == "image/jpeg" and len(made) < len(big) / 3
    with Image.open(io.BytesIO(made)) as opened:
        assert max(opened.size) == 1280
    assert small_picture.small(b"not a picture") == (b"not a picture", "application/octet-stream")
    tiny, _ = small_picture.tile(big, 240)
    with Image.open(io.BytesIO(tiny)) as opened:
        assert max(opened.size) == 240
    assert small_picture.tile(big, 999)[0] == big  # nobody can make the server keep a hundred sizes


def test_pictures_kept_before_become_small_once(tmp_path):
    db = str(tmp_path / "old.db")
    big = picture()
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE pos_product_photos (product_id TEXT PRIMARY KEY, image BLOB, mime TEXT)")
        conn.executemany("INSERT INTO pos_product_photos VALUES (?,?,'image/png')", [(f"p{i}", big) for i in range(3)])
    assert small_picture.shrink_kept(db, limit=2)["pos_product_photos"] == 2
    assert small_picture.shrink_kept(db, limit=2)["pos_product_photos"] == 1
    assert small_picture.shrink_kept(db) == {}
    with sqlite3.connect(db) as conn:
        assert {r[0] for r in conn.execute("SELECT mime FROM pos_product_photos")} == {"image/jpeg"}
        assert conn.execute("SELECT MAX(length(image)) FROM pos_product_photos").fetchone()[0] < len(big) / 3


def test_a_shop_keeps_its_ten_newest_posts_and_a_list_can_come_without_pictures(tmp_path):
    from app.services.pos_store import PosStore
    from app.services.shop_follows import POSTS_KEPT, ShopFollows

    store = PosStore(str(tmp_path / "pos.db"))
    owner, fan = "app-phone-9400000311", "app-phone-9400000312"
    shop = store.create_business(owner, {"name": "Any Shop", "state_code": "37"})["id"]
    follows = ShopFollows(store.db_path)
    follows.follow(shop, fan)
    photo = picture((900, 700))
    for i in range(POSTS_KEPT + 1):
        follows.post(shop, owner, f"post {i}", photo)
        with sqlite3.connect(store.db_path) as conn:  # another day
            day = f"2026-11-{i + 1:02d}"
            conn.execute("UPDATE shop_posts SET created_at = ?, day = ? WHERE caption = ?", (f"{day}T05:00:00+00:00", day, f"post {i}"))
    with sqlite3.connect(store.db_path) as conn:
        assert conn.execute("SELECT COUNT(*) FROM shop_posts").fetchone()[0] == POSTS_KEPT
        kept = bytes(conn.execute("SELECT image FROM shop_posts LIMIT 1").fetchone()[0])
    assert small_picture.mime_of(kept) == "image/jpeg" and len(kept) < len(photo)
    whole, light = follows.feed(fan), follows.feed(fan, pictures=False)
    assert len(whole) == len(light) and len(json.dumps(light)) < len(json.dumps(whole)) / 10


# ------------------------------------------------------------------------------------------- videos, parts of them --

def test_a_video_from_the_database_is_given_in_parts():
    app = FastAPI()

    @app.get("/v")
    def video(request: Request):
        return ranged(request, bytes(range(100)), "video/mp4")

    client = TestClient(app)
    assert client.get("/v").status_code == 200 and client.get("/v").headers["accept-ranges"] == "bytes"
    part = client.get("/v", headers={"Range": "bytes=0-1"})
    assert part.status_code == 206 and part.content == b"\x00\x01" and part.headers["content-range"] == "bytes 0-1/100"
    assert client.get("/v", headers={"Range": "bytes=-3"}).content == bytes([97, 98, 99])
    assert client.get("/v", headers={"Range": "bytes=90-"}).content == bytes(range(90, 100))
    assert client.get("/v", headers={"Range": "bytes=200-"}).status_code == 416


def test_no_video_route_hands_out_database_bytes_without_parts():
    bare = [f"{p.name}:{n.lineno}" for p in (APP / "api").rglob("*.py") for n in ast.walk(ast.parse(p.read_text(encoding="utf-8")))
            if isinstance(n, ast.Call) and getattr(n.func, "id", "") == "Response" and p.name != "ranged.py"
            and any(k.arg == "media_type" and isinstance(k.value, ast.Constant) and str(k.value.value).startswith("video/") for k in n.keywords)]
    assert bare == []


def test_video_uploads_have_a_daily_number_and_need_room(server_env, monkeypatch):
    from app.api.routes import native_video

    client, container, _db = server_env
    who, head = person(container)

    def send(tail=b""):
        return client.post("/api/videos/upload", headers=head, data={"title": "Rice cooker", "submit": "false"},
                           files={"file": ("v.mp4", MP4 + b"\x00" * 64 + uuid.uuid4().bytes + tail, "video/mp4")})

    monkeypatch.setattr(native_video, "UPLOADS_A_DAY", 2)
    assert send().status_code == 200 and send().status_code == 200
    third = send()
    assert third.status_code == 429 and third.json()["detail"]["code"] == "day_full"
    monkeypatch.setattr(native_video, "UPLOADS_A_DAY", 20)
    full_disk(monkeypatch)
    refused = send()
    assert refused.status_code == 503 and refused.json()["detail"]["code"] == "no_room"


def test_a_video_taken_off_and_a_deleted_account_leave_no_file(server_env):
    client, container, db = server_env
    folder = os.path.join(os.path.dirname(db), "video_uploads")

    def send(head, data):
        up = client.post("/api/videos/upload", headers=head, data={"title": "Rice cooker", "submit": "false"},
                         files={"file": ("v.mp4", data, "video/mp4")})
        assert up.status_code == 200, up.text
        return up.json()["id"]

    one, other, shared = (MP4 + b"\x00" * 64 + uuid.uuid4().bytes for _ in range(3))
    _, first = person(container)
    _, second = person(container)
    gone = send(first, one)
    send(first, shared)
    send(second, shared)  # the same clip of somebody else: one file, two videos
    send(first, other)
    before = len(os.listdir(folder))
    assert client.post(f"/api/videos/mine/{gone}/remove", headers=first).status_code == 200
    assert len(os.listdir(folder)) < before
    assert client.delete("/api/me?confirm=DELETE", headers=first).status_code == 200
    left = [open(os.path.join(folder, n), "rb").read() for n in os.listdir(folder)]
    assert not any(one in d or other in d for d in left) and any(shared in d for d in left)


def test_a_forgotten_video_goes_from_the_bucket_too(tmp_path, monkeypatch):
    db = str(tmp_path / "live.db")
    name = "a" * 32 + ".mp4"
    deleted = []
    with sqlite3.connect(db) as conn:
        media_store.mark_forgotten(conn, "video_uploads", name)

    class Down:
        def delete(self, key):
            raise ConnectionError

    class Up:
        def delete(self, key):
            deleted.append(key)

    assert media_store.forget_marked(db, bucket=Down())["bucket"] == 0  # asked again by the next run
    assert media_store.forget_marked(db, bucket=Up())["bucket"] == 1 and deleted == [f"media/video_uploads/{name}"]
    assert media_store.forget_marked(db, bucket=Up())["bucket"] == 0


def test_item_photos_of_our_staff_are_copied_away_and_come_back(tmp_path, monkeypatch):
    for name in ("ASKODOX_BACKUP_BUCKET", "ASKODOX_BACKUP_ENDPOINT", "ASKODOX_BACKUP_ACCESS_KEY_ID", "ASKODOX_BACKUP_SECRET_ACCESS_KEY"):
        monkeypatch.setenv(name, "x")
    db, store = str(tmp_path / "live.db"), {}

    class Bucket:
        def put(self, key, path, kind):
            store[key] = Path(path).read_bytes()

        def size(self, key):
            return len(store[key]) if key in store else None

        def get_to(self, key, path):
            Path(path).write_bytes(store[key])

    folder = tmp_path / "staff_uploads"
    folder.mkdir()
    photo = folder / ("b" * 32 + ".jpg")
    photo.write_bytes(b"photo")
    (folder / (photo.name + ".w240.jpg")).write_bytes(b"tile")  # made again when asked: not copied
    media_store.run(db, bucket_factory=Bucket)
    assert list(store) == [f"media/staff_uploads/{photo.name}"] and photo.exists()
    photo.unlink()
    folder.joinpath(photo.name + ".w240.jpg").unlink()
    folder.rmdir()  # a new, empty disk
    assert media_store.ensure_local(db, str(photo), bucket_factory=Bucket) and photo.read_bytes() == b"photo"


# ---------------------------------------------------------------------------------------------------- the clean-up --

SQL = re.compile(r"CREATE TABLE IF NOT EXISTS\s+(\w+)\s*\(", re.I)


def every_table() -> dict:
    """table -> its CREATE statement, read from the code (most tables are made when first used)."""
    out: dict = {}
    for file in APP.rglob("*.py"):
        text = file.read_text(encoding="utf-8")
        if "CREATE TABLE" not in text:
            continue
        for node in ast.walk(ast.parse(text)):
            if isinstance(node, ast.JoinedStr):
                value = "".join(str(v.value) if isinstance(v, ast.Constant) else "made_here TEXT" for v in node.values)
            elif isinstance(node, ast.Constant) and isinstance(node.value, str):
                value = node.value
            else:
                continue
            for match in SQL.finditer(value):
                at, depth = match.end(), 1
                while at < len(value) and depth:
                    depth += {"(": 1, ")": -1}.get(value[at], 0)
                    at += 1
                if not depth:
                    out.setdefault(match.group(1), value[match.start():at])
    return out


@pytest.fixture(scope="module")
def schema():
    return every_table()


@pytest.fixture(scope="module")
def empty_tables(tmp_path_factory, schema):
    db = str(tmp_path_factory.mktemp("tables") / "all.db")
    with sqlite3.connect(db) as conn:
        for sql in schema.values():
            conn.execute(sql)
    conn.close()
    return db


@pytest.fixture()
def all_tables(tmp_path, empty_tables):
    return shutil.copy(empty_tables, tmp_path / "all.db")


LOG_LIKE = re.compile(
    r"(^|_)(log|logs|event|events|history|sent|sends|audit|deliver\w*|usage|uses|daily|days?|counts?|cache|seen|asks?|asked|alerts?|"
    r"notif\w*|messages|reports?|runs?|traces?|diagnostics|photos?|drafts?|reels?|clips?|updates|metrics|ledger|codes?|looks|reads|"
    r"results|clicks|talks|turns|sits|calls|jobs|kept\w*|names?|errors?)($|_)")


def test_a_table_that_looks_like_a_log_is_in_one_of_the_lists(schema):
    listed = {rule.table for rule in tidy_up.CLEAN} | set(tidy_up.KEPT) | set(tidy_up.OWN)
    new = sorted(t for t in schema if LOG_LIKE.search(t) and t not in listed)
    assert new == [], "say in services/tidy_up.py when its rows go (CLEAN), why they stay (KEPT), or who removes them (OWN)"
    assert sorted(listed - set(schema)) == [], "a list names a table that no longer exists"
    assert not {rule.table for rule in tidy_up.CLEAN} & set(tidy_up.KEPT)


def test_money_bills_stock_and_who_changed_what_are_never_cleaned(schema):
    for rule in tidy_up.CLEAN:
        if rule.table == "user_correction_audit":  # "I meant Vijayawada": what somebody corrected in a chat, no money
            continue
        assert not re.search(r"ledger|invoice|_bills?$|payment|billing|escrow|payout|refund|credit|purchase|stock|audit|commission|"
                             r"revenue|settle|dues?$|orders?$|day_close", rule.table), rule.table
    for table in ("pos_ledger", "pos_audit", "admin_audit_log", "pos_day_close", "ai_credit_ledger", "billing_events", "pos_desk_events"):
        assert table in tidy_up.KEPT and table in schema


def test_every_clean_rule_works_on_the_real_tables(all_tables, capsys):
    with sqlite3.connect(all_tables) as conn:
        for rule in tidy_up.CLEAN:
            have = {r[1] for r in conn.execute(f'PRAGMA table_info("{rule.table}")')}
            assert not rule.column or rule.column in have, rule
    assert tidy_up.clean_rows(all_tables, now=NOW, pause=0) == {}
    assert "error=" not in capsys.readouterr().out


def fill(conn, table, **values):
    """One row; every other column gets something."""
    for _cid, name, kind, *_rest in conn.execute(f'PRAGMA table_info("{table}")').fetchall():
        if name not in values and not (name == "id" and "INT" in kind.upper()):  # different every time: many are UNIQUE
            values[name] = uuid.uuid4().int % 10 ** 9 if any(k in kind.upper() for k in ("INT", "REAL", "NUM")) else uuid.uuid4().hex
    conn.execute(f'INSERT INTO "{table}" ({",".join(values)}) VALUES ({",".join("?" * len(values))})', list(values.values()))


@pytest.mark.parametrize("rule", [r for r in tidy_up.CLEAN if r.column and not r.where], ids=lambda r: r.table)
def test_a_row_goes_after_its_days_and_not_before(all_tables, rule):
    with sqlite3.connect(all_tables) as conn:
        kind = {r[1]: r[2].upper() for r in conn.execute(f'PRAGMA table_info("{rule.table}")')}[rule.column]

        def when(days):
            moment = NOW - timedelta(days=days)
            return moment.timestamp() if kind in ("INTEGER", "REAL", "NUMERIC") else \
                moment.date().isoformat() if "day" in rule.column or "date" in rule.column else moment.isoformat()

        fill(conn, rule.table, **{rule.column: when(rule.days + 2)})
        fill(conn, rule.table, **{rule.column: when(max(0, rule.days - 1) if rule.days >= 1 else 0)})
    assert tidy_up.clean_rows(all_tables, now=NOW, rules=(rule,), pause=0).get(rule.table) == 1
    with sqlite3.connect(all_tables) as conn:
        assert conn.execute(f'SELECT COUNT(*) FROM "{rule.table}"').fetchone()[0] == 1


def test_a_reported_message_and_the_newest_of_a_room_stay(all_tables):
    old = (NOW - timedelta(days=200)).isoformat()
    with sqlite3.connect(all_tables) as conn:
        for seq in (1, 2, 3):
            fill(conn, "talk_messages", id=f"m{seq}", room_id="r", seq=seq, created_at=old)
        fill(conn, "talk_reports", message_id="m1", status="OPEN")
    tidy_up.clean_rows(all_tables, now=NOW, pause=0)
    with sqlite3.connect(all_tables) as conn:
        assert [r[0] for r in conn.execute("SELECT id FROM talk_messages ORDER BY seq")] == ["m1", "m3"]


def test_searches_of_long_ago_become_one_number_a_day(all_tables):
    with sqlite3.connect(all_tables) as conn:
        for days, times in ((100, 3), (5, 2)):
            for _ in range(times):
                fill(conn, "discovery_events", source="local", status="ok", created_at=(NOW - timedelta(days=days)).isoformat())
    assert tidy_up.clean_rows(all_tables, now=NOW, pause=0)["discovery_events"] == 3
    with sqlite3.connect(all_tables) as conn:
        assert conn.execute("SELECT COUNT(*) FROM discovery_events").fetchone()[0] == 2
        assert conn.execute("SELECT source, status, n FROM discovery_daily").fetchall() == [("local", "ok", 3)]


def test_the_days_are_the_days_the_privacy_page_tells():
    lines = {row["id"]: row for row in data_notices.RETENTION}
    for rule in tidy_up.CLEAN:
        if not rule.notice:
            continue
        row = lines[rule.notice]
        number = str(round(rule.days)) if rule.days >= 1 else str(round(rule.days * 24)) if rule.days * 24 >= 1 else str(round(rule.days * 1440))
        if rule.days == 1:
            number = "24"  # hours, as those lines say it
        for lang in ("en", "te"):
            assert re.search(rf"(?<!\d){number}(?!\d)", row[lang]), (rule.table, rule.notice, number, lang)
    from app.services.notice_offers import PICTURE_DAYS

    assert all(str(PICTURE_DAYS) in lines["offer_notices"][lang] for lang in ("en", "te"))
    assert all(str(auto_backup.EXTRA_KEEP_DAYS) in lines["backups"][lang] for lang in ("en", "te"))
    assert lines["server_errors"]["days"] == ops_alerts.ERROR_KEEP_DAYS


def test_every_purge_in_the_code_is_really_called_by_a_job():
    """A module that cleans up only when somebody uses it keeps things of whoever stopped using it."""
    jobs = "".join((APP / f).read_text(encoding="utf-8") for f in ("services/periodic_jobs.py", "services/tidy_up.py"))
    callers = {p.name: p.read_text(encoding="utf-8") for p in APP.rglob("*.py")}
    by_table = {"camera_work", "pos_attendance", "photo_video"}   # their tables / files are in the clean-up's own lists
    by_job = {"forget_places": "periodic_jobs.py", "trip_live": "dispatch.py", "demand_real": "dispatch.py", "change_money": "dispatch.py", "company_agents": "company_agents.py"}
    lost = []
    for file in (APP / "services").glob("*.py"):
        if not re.search(r"^\s*def _?purge\w*\(", callers[file.name], re.M) or file.stem in by_table:
            continue
        if file.stem == "screen_guide":  # in memory only
            continue
        text = callers.get(by_job.get(file.stem, ""), jobs)
        if file.stem not in text and "".join(w.title() for w in file.stem.split("_")) not in text:
            lost.append(file.stem)
    assert lost == []


def test_made_files_go_after_a_day_and_half_written_ones_after_an_hour(tmp_path):
    from app.services import sheet_file

    db = str(tmp_path / "x.db")
    folder = Path(sheet_file.folder(db))
    old, new = folder / ("a" * 32 + ".xlsx"), folder / ("b" * 32 + ".xlsx")
    videos = tmp_path / "video_uploads"
    videos.mkdir()
    cut, whole = videos / "c.mp4.part-12345678", videos / "d.mp4"
    aside = tmp_path / "x.db.before-restore-20261101T000000"
    for path in (old, new, cut, whole, aside):
        path.write_bytes(b"1")
    for path, hours in ((old, 48), (cut, 2), (whole, 500), (aside, 24 * 15)):
        os.utime(path, (time.time() - hours * 3600,) * 2)
    assert tidy_up.clean_files(db)["files"] == 3
    assert not old.exists() and not cut.exists() and not aside.exists() and new.exists() and whole.exists()


def test_removed_rows_give_the_disk_its_room_back_at_night_only(tmp_path):
    db = str(tmp_path / "x.db")
    with sqlite3.connect(db) as conn:
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute("CREATE TABLE t (b BLOB)")
        conn.executemany("INSERT INTO t VALUES (?)", [(os.urandom(volume.MB),) for _ in range(70)])
        conn.commit()
        conn.execute("DELETE FROM t WHERE rowid > 5")
    day, night = datetime(2026, 12, 28, 6, 0, tzinfo=timezone.utc), datetime(2026, 12, 28, 21, 30, tzinfo=timezone.utc)
    assert not tidy_up.give_back(db, now=day).get("packed") and os.path.getsize(db) > 60 * volume.MB
    assert os.path.getsize(db + "-wal") == 0
    assert tidy_up.give_back(db, now=night)["packed"] and os.path.getsize(db) < 10 * volume.MB
    assert sqlite3.connect(db).execute("SELECT COUNT(*) FROM t").fetchone()[0] == 5


def test_a_round_that_fails_stays_visible_until_one_goes_well(monkeypatch):
    done = threading.Event()

    def run(_container):
        done.set()
        return {"rows": {}, "old_pictures": {"error": "OSError"}}

    monkeypatch.setattr(tidy_up, "run", run)
    monkeypatch.setattr(tidy_up, "_started", -1e6)
    monkeypatch.setattr(tidy_up, "_last_round", 0.0)
    monkeypatch.setattr(tidy_up, "_trouble", "")
    assert tidy_up.run_soon(None) == {"started": True}
    done.wait(5)
    for _ in range(100):
        if tidy_up._trouble and not tidy_up._running.locked():
            break
        time.sleep(0.02)
    assert tidy_up.run_soon(None) == {"waits": True, "error": "old_pictures OSError"}


def test_the_job_is_in_the_list_of_jobs():
    from app.services.periodic_jobs import default_jobs

    assert "tidy_up" in {name for name, _every, _job in default_jobs()}


# ------------------------------------------------------------------------------------ chats, stories, search copies --

def test_a_chat_takes_less_room_and_old_ones_still_open(tmp_path, monkeypatch):
    monkeypatch.setenv("ASKODOX_FIELD_KEY", "test-passphrase-for-files-0123456789-abcdef")
    field_crypt.reset_for_tests()
    try:
        chat = json.dumps({"messages": [{"role": "user", "text": f"నాకు {i} కేజీల బియ్యం కావాలి"} for i in range(400)]}, ensure_ascii=False)
        sealed = field_crypt.seal(chat)
        assert field_crypt.open_(sealed) == chat and len(sealed) < len(chat.encode()) / 3
        before = field_crypt.PREFIX + field_crypt._box.encrypt(chat.encode()).decode()
        assert field_crypt.open_(before) == chat
    finally:
        field_crypt.reset_for_tests()


def test_an_account_keeps_sixty_chats(tmp_path):
    db = str(tmp_path / "chats.db")
    for i in range(70):
        conversation_backup.save(db, "u", f"c{i}", {"title": "t", "updatedAt": f"2026-12-01T00:{i // 60:02d}:{i % 60:02d}", "messages": []})
    kept = conversation_backup.known(db, "u")
    assert len(kept) == conversation_backup.MAX_CONVERSATIONS == 60 and kept[0]["id"] == "c69"


def test_kept_stories_have_an_end_and_the_unopened_ones_go_first(tmp_path):
    db = str(tmp_path / "s.db")
    kept = Path(explainer._kept(db))
    tokens = []
    for i in range(6):
        pictures = [f"/api/in-app/files/png/{uuid.uuid4().hex}"]
        token = explainer.save_story(db, [{"text": "x"}], pictures, "te", f"how does thing number {i} work in a house")
        tokens.append(token)
        (kept / (pictures[0].rsplit("/", 1)[-1] + ".png")).write_bytes(b"p" * 100_000)
        for path in (kept / f"story_{token}.json", kept / (pictures[0].rsplit("/", 1)[-1] + ".png")):
            os.utime(path, (time.time() - (6 - i) * 86400,) * 2)
    assert explainer.trim_kept(db, 700_000)["removed"] == 0
    explainer.trim_kept(db, 400_000)
    left = [t for t in tokens if (kept / f"story_{t}.json").exists()]
    assert left == tokens[-len(left):] and 2 <= len(left) <= 3
    assert len(list(kept.glob("*.png"))) == len(left)


def test_a_search_copy_is_whole_or_not_kept(tmp_path):
    store = brave_web_search_provider.LastGoodStore(str(tmp_path / "b.db"))
    store.save("k", {"rows": ["x" * 500_000]})
    assert store.load("k") is None
    store.save("k", {"rows": [1]})
    assert store.load("k")[0] == {"rows": [1]}
    with sqlite3.connect(tmp_path / "b.db") as conn:
        conn.execute("UPDATE search_last_good SET payload_json = '{\"rows\": [1, 2'" if "payload_json" in
                     {r[1] for r in conn.execute("PRAGMA table_info(search_last_good)")} else
                     "UPDATE search_last_good SET payload = '{\"rows\": [1, 2'")
    assert store.load("k") is None


def test_print_files_follow_the_one_rule_for_room(tmp_path, monkeypatch):
    monkeypatch.delenv("ASKODOX_PRINT_MIN_FREE_GB", raising=False)
    assert pos_print.ALL_LIVE_BYTES <= 400 * volume.MB  # it was 20 GB on a 2 GB disk, and asked for 3 GB of free room
    assert "volume.room_for" in (APP / "services/pos_print.py").read_text(encoding="utf-8")


def test_a_hundred_people_who_miss_one_thing_are_one_line_for_the_staff(tmp_path):
    from app.repositories.command_center_repository import CommandCenterRepository

    repo = CommandCenterRepository(str(tmp_path / "cc.db"))
    assert repo.notify_once("a", "no_match", "Nobody sells: drone", once_a_day=True)
    assert not repo.notify_once("b", "no_match", "Nobody sells: drone", once_a_day=True)
    assert repo.notify_once("c", "no_match", "Nobody sells: kite", once_a_day=True)


# --------------------------------------------------------------------------------------------------------- backups --

class Bucket:
    store: dict = {}
    cut = 0

    def put(self, key, path):
        data = Path(path).read_bytes()
        Bucket.store[key] = data[:len(data) - Bucket.cut]

    def keys(self):
        return list(Bucket.store)

    def delete(self, key):
        Bucket.store.pop(key, None)

    def size(self, key):
        return len(Bucket.store[key])

    def get_to(self, key, path):
        Path(path).write_bytes(Bucket.store[key])


@pytest.fixture()
def backup_db(tmp_path, monkeypatch):
    db = str(tmp_path / "live.db")
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE bills (id INTEGER PRIMARY KEY, note TEXT)")
        conn.executemany("INSERT INTO bills (note) VALUES (?)", [("tea and biscuits " * 20,)] * 500)
    monkeypatch.setenv("ASKODOX_BACKUP_WORKDIR", str(tmp_path / "work"))
    monkeypatch.setenv("ASKODOX_BACKUP_PASSPHRASE", PASS)
    for name in ("BUCKET", "ENDPOINT", "ACCESS_KEY_ID", "SECRET_ACCESS_KEY"):
        monkeypatch.setenv(f"ASKODOX_BACKUP_{name}", "x")
    monkeypatch.delenv(auto_backup.RESTORE_ENV, raising=False)
    Bucket.store, Bucket.cut = {}, 0
    return db


def at(day, hour, minute=0):
    return datetime(2026, 12, day, hour, minute, tzinfo=auto_backup.IST)


def test_a_bill_is_in_a_second_place_within_six_hours(backup_db):
    took = lambda when: auto_backup.run(backup_db, now=when, bucket_factory=Bucket)  # noqa: E731
    assert took(at(10, 3))["kind"] == "night"
    assert took(at(10, 8)) == {"skipped": "not_due"}
    assert took(at(10, 9, 5))["kind"] == "extra" and took(at(10, 15, 10))["kind"] == "extra"
    assert took(at(11, 2, 5))["kind"] == "night"
    assert sum("/extra-" in k for k in Bucket.store) == 2 and len(Bucket.store) == 4
    took(at(13, 2, 30))
    assert not [k for k in Bucket.store if "/extra-" in k and "2026-12-10" in k]  # two days, then gone
    assert [k for k in Bucket.store if "2026-12-10" in k]  # the night's copy stays its thirty days


def test_a_copy_is_small_and_old_copies_still_open(backup_db, tmp_path):
    with sqlite3.connect(backup_db) as conn:  # rows that were removed must not travel along
        conn.execute("CREATE TABLE gone (b BLOB)")
        conn.executemany("INSERT INTO gone VALUES (?)", [(os.urandom(100_000),) for _ in range(40)])
        conn.commit()
        conn.execute("DELETE FROM gone")
    row = auto_backup.run(backup_db, now=at(10, 3), bucket_factory=Bucket)
    assert row["status"] == "ok" and row["encrypted_bytes"] < 100_000 < os.path.getsize(backup_db) / 30
    # The form before packing: MAGIC_PLAIN, the same sealing.
    plain, back = tmp_path / "plain.enc", tmp_path / "back.db"
    real_magic, real_packed = db_backup.MAGIC, db_backup._packed

    def as_it_is(handle, *_):
        while True:
            chunk = handle.read(db_backup.CHUNK)
            if not chunk:
                return
            yield chunk

    try:
        db_backup.MAGIC, db_backup._packed = db_backup.MAGIC_PLAIN, as_it_is
        db_backup.encrypt_file(Path(backup_db), plain, PASS)
    finally:
        db_backup.MAGIC, db_backup._packed = real_magic, real_packed
    db_backup.decrypt_file(plain, back, PASS)
    assert back.read_bytes() == Path(backup_db).read_bytes()


def test_a_copy_that_did_not_arrive_whole_is_no_copy(backup_db):
    Bucket.cut = 10
    row = auto_backup.run(backup_db, now=at(10, 3), bucket_factory=Bucket)
    assert row["status"] == "failed"
    Bucket.cut = 0
    assert auto_backup.run(backup_db, now=at(10, 3, 30), bucket_factory=Bucket)["status"] == "ok"
    assert auto_backup.status(backup_db)["opened_again_at"]  # fetched back from the bucket and opened


def test_a_full_disk_stops_the_copy_not_the_server(backup_db, monkeypatch):
    monkeypatch.setattr(auto_backup.shutil, "disk_usage", lambda p: SimpleNamespace(total=10, used=9, free=1))
    assert auto_backup.run(backup_db, now=at(10, 3), bucket_factory=Bucket)["status"] == "failed" and Bucket.store == {}


def test_a_new_version_finds_the_database_set_aside_first(backup_db, tmp_path):
    taken = auto_backup.set_aside(backup_db, "version-2")
    with sqlite3.connect(backup_db) as conn:
        conn.execute("DROP TABLE bills")  # what a bad new version might do
    row = auto_backup.run(backup_db, bucket_factory=Bucket, taken=taken)
    assert row["kind"] == "before" and row["status"] == "ok" and not taken.exists()
    (key, blob), = Bucket.store.items()
    copy, back = tmp_path / "c.enc", tmp_path / "c.db"
    copy.write_bytes(blob)
    db_backup.decrypt_file(copy, back, PASS)
    assert "/before-" in key and sqlite3.connect(back).execute("SELECT COUNT(*) FROM bills").fetchone()[0] == 500
    assert auto_backup.set_aside(backup_db, "version-2") is None  # the same version starts again
    assert auto_backup.set_aside(backup_db, "version-3") is None  # another, but a copy from this hour exists


def test_the_owner_brings_a_copy_back_without_a_terminal(backup_db, monkeypatch):
    auto_backup.run(backup_db, now=at(10, 3), bucket_factory=Bucket)
    with sqlite3.connect(backup_db) as conn:
        conn.execute("DELETE FROM bills")
    monkeypatch.setenv(auto_backup.RESTORE_ENV, "newest")
    assert auto_backup.restore_wished(backup_db, bucket_factory=Bucket).startswith("restored ")
    count = lambda path: sqlite3.connect(path).execute("SELECT COUNT(*) FROM bills").fetchone()[0]  # noqa: E731
    assert count(backup_db) == 500
    aside = [p for p in Path(backup_db).parent.iterdir() if ".before-restore-" in p.name]
    assert len(aside) == 1 and count(aside[0]) == 0  # nothing is thrown away
    with sqlite3.connect(backup_db) as conn:
        conn.execute("DELETE FROM bills WHERE id > 100")
    assert auto_backup.restore_wished(backup_db, bucket_factory=Bucket) == "" and count(backup_db) == 100  # once, not at every start
    monkeypatch.delenv(auto_backup.RESTORE_ENV)
    auto_backup.restore_wished(backup_db, bucket_factory=Bucket)
    monkeypatch.setenv(auto_backup.RESTORE_ENV, "newest")
    assert auto_backup.restore_wished(backup_db, bucket_factory=Bucket)  # asked for again another day


def test_a_damaged_copy_changes_nothing(backup_db, monkeypatch):
    auto_backup.run(backup_db, now=at(10, 3), bucket_factory=Bucket)
    key = next(iter(Bucket.store))
    Bucket.store[key] = Bucket.store[key][:-40]
    monkeypatch.setenv(auto_backup.RESTORE_ENV, "newest")
    before = Path(backup_db).read_bytes()
    with pytest.raises(db_backup.BackupError):
        auto_backup.restore_wished(backup_db, bucket_factory=Bucket)
    assert Path(backup_db).read_bytes() == before and not Path(backup_db + ".incoming").exists()


def test_the_helper_before_the_start_runs_and_lets_the_server_go(backup_db):
    done = subprocess.run([sys.executable, "-m", "app.services.auto_backup", "before-start"], cwd=APP.parent, capture_output=True,
                          text=True, timeout=60, env={**os.environ, "PODX_DATABASE_PATH": backup_db, "RAILWAY_GIT_COMMIT_SHA": "",
                                                      "RAILWAY_VOLUME_MOUNT_PATH": ""})
    assert done.returncode == 0 and done.stdout.strip().splitlines()[-1] == "ready", done.stderr
    assert "start_after(" in (APP.parent / "serve.py").read_text(encoding="utf-8")
    assert before_start.COPY_S < before_start.RESTORE_S < json.loads((APP.parent / "railway.json").read_text())["deploy"]["healthcheckTimeout"]


def test_only_the_owner_gets_the_list_and_a_link_to_a_copy(backup_db, server_env, monkeypatch):
    client, container, _db = server_env
    key = "owner-space-" + uuid.uuid4().hex[:6]
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=key))

    class Linked(Bucket):
        def link(self, name):
            return f"https://bucket.example/{name}?short"

    monkeypatch.setattr(auto_backup, "Bucket", Linked)
    Bucket.store = {"askodox-db/2026-12-10/askodox-db-20261210T030000.sqlite.enc": b"1"}
    assert client.get("/admin/cc/backup/auto/copies").status_code == 401
    head = {"X-ASKODOX-Admin-Key": key}
    names = client.get("/admin/cc/backup/auto/copies", headers=head).json()["copies"]
    assert names == list(Bucket.store)
    assert client.post("/admin/cc/backup/auto/link", headers=head, json={"copy_name": "media/x.mp4"}).status_code == 404
    link = client.post("/admin/cc/backup/auto/link", headers=head, json={"copy_name": names[0]}).json()
    assert link["url"].startswith("https://bucket.example/") and link["expires_in_seconds"] == 300


# -------------------------------------------------------------------------------------------- what the owner hears --

def keys_of(result):
    return {f.key: f for f in result[0]}


def test_the_owner_hears_a_filling_disk_long_before_it_is_full(tmp_path, monkeypatch):
    (tmp_path / "video_uploads").mkdir()
    (tmp_path / "video_uploads" / "a.mp4").write_bytes(b"1" * 3_000_000)
    db = str(tmp_path / "x.db")
    sqlite3.connect(db).execute("CREATE TABLE t (x)")
    full_disk(monkeypatch, free=1500 * volume.MB)
    assert keys_of(ops_alerts.check_disk(volume.picture_of(db))) == {}
    full_disk(monkeypatch, free=400 * volume.MB)
    found = keys_of(ops_alerts.check_disk(volume.picture_of(db)))["disk:low"]
    assert found.level == "orange" and "400 MB" in found.title and "వీడియోలు 3 MB" in found.todo
    full_disk(monkeypatch, free=100 * volume.MB)
    assert keys_of(ops_alerts.check_disk(volume.picture_of(db)))["disk:low"].level == "red"
    assert "memory:low" in keys_of(ops_alerts.check_disk(volume.picture_of(db), 50 * volume.MB))


def test_a_job_that_stopped_is_told_and_closes_when_it_works_again(tmp_path):
    store = ops_alerts.OpsAlerts(str(tmp_path / "a.db"))
    results = {"db_backup": {"error": "ConnectionError"}, "care_tick": {"sent": 1}, "tidy_up": None}
    can = lambda _perm: True  # noqa: E731
    store.look("jobs", lambda: ops_alerts.check_jobs(results))
    assert store.list(can)["open"] == []  # one bad moment is no alert
    store.look("jobs", lambda: ops_alerts.check_jobs(results))
    opened = store.list(can)["open"]
    assert [a["key"] if "key" in a else a["title"] for a in opened] and "backup" in opened[0]["title"]
    results["db_backup"] = {"started": True}
    store.look("jobs", lambda: ops_alerts.check_jobs(results))
    assert store.list(can)["open"] == []


def test_a_flood_of_guests_and_a_second_server_are_told(monkeypatch):
    shared_memory.shared().put("paid_ceiling", "listen", {"job": "listen"}, 60)
    assert "paid:listen" in keys_of(ops_alerts.check_paid(paid_guard.reached()))
    assert set(ops_alerts.PAID) == set(paid_guard.CAPS)
    day = "2026-12-28"
    assert keys_of(ops_alerts.check_crowd(None, day)) == {} == keys_of(ops_alerts.check_crowd({"running": 1, "most": 4}, day))
    found, sure = ops_alerts.check_crowd({"running": 2, "most": 4}, day)
    assert [f.key for f in found] == [f"crowd:more:{day}"]
    assert not sure(f"crowd:more:{day}") and not sure("crowd:more:2026-12-27") and sure("crowd:more:2026-12-26")  # told once a day
    assert set(keys_of(ops_alerts.check_crowd({"running": 4, "most": 4}, day))) == {f"crowd:more:{day}", f"crowd:most:{day}"}


def test_a_slow_page_is_told_and_ai_pages_are_not(monkeypatch):
    ops_alerts._times.clear()
    now = time.time()
    for i in range(25):
        ops_alerts.note_time("/api/pos/businesses/b1234567/hub", 11.0 if i % 5 == 0 else 0.1, at=now)
        ops_alerts.note_time("/api/in-app/assistant", 20.0, at=now)
        ops_alerts.note_time("/api/me/start", 0.2, at=now)
    slow = ops_alerts.slow_now(now)
    assert max(slow.values()) == 11.0 and not any("assistant" in page for page in slow)
    assert len(ops_alerts.check_slow(slow)[0]) == 1
    assert ops_alerts.slow_now(now + 2 * ops_alerts.ERROR_WINDOW) == {}


def test_a_fault_is_written_down_without_a_word_of_the_person(tmp_path):
    from app.api.ai_usage_user_middleware import AiUsageUserMiddleware

    db = str(tmp_path / "e.db")
    sqlite3.connect(db).execute("CREATE TABLE t (x)")
    app = FastAPI()

    @app.get("/api/things/{thing}")
    def thing(thing: str):
        small_picture.tile_file(None, 240)  # breaks inside our own code
        return {}

    app.add_middleware(AiUsageUserMiddleware, container=SimpleNamespace(settings=SimpleNamespace(database_path=db, session_token_secret="x")))
    client = TestClient(app, raise_server_exceptions=False)
    ops_alerts._written.clear()
    assert client.get("/api/things/9876543210?name=Lakshmi").status_code == 500
    ops_alerts._written.clear()
    assert client.get("/api/things/9876543210?name=Lakshmi").status_code == 500
    rows = ops_alerts.kept_errors(db)
    text = json.dumps(rows, ensure_ascii=False)
    assert len(rows) == 1 and rows[0]["n"] == 2 and "9876543210" not in text and "Lakshmi" not in text
    assert rows[0]["line"].startswith("services/small_picture.py:") or rows[0]["line"], rows


def test_a_backup_that_did_not_come_for_fourteen_hours_is_told():
    now = NOW.timestamp()
    ago = lambda hours: {"config": {"ready": True}, "recent": [1],
                          "last_ok": {"at": (NOW - timedelta(hours=hours)).isoformat()}}  # noqa: E731
    assert keys_of(ops_alerts.check_backup(ago(7), now)) == {}
    assert "backup:late" in keys_of(ops_alerts.check_backup(ago(15), now))


def test_every_look_has_its_name_on_the_alerts_page():
    looks = set(re.findall(r'store\.look\("(\w+)"', (APP / "services/ops_alerts.py").read_text(encoding="utf-8")))
    names = re.search(r"const N=\{(providers:.*?)\}", (APP / "api/routes/admin_console.py").read_text(encoding="utf-8")).group(1)
    assert {"disk", "slow", "jobs", "paid", "crowd"} <= looks and looks - set(re.findall(r"(\w+):\"", names)) == set()


# --------------------------------------------------------------------------- folders of files that live a day --

def test_photos_and_papers_of_a_day_never_fill_the_disk(tmp_path, monkeypatch):
    """A stranger sent 20 photos "for a video" in a minute, 31 MB: in an hour the disk was full."""
    from app.services import diagram_file, document_file, photo_video, presentation_file, sheet_file

    db = str(tmp_path / "x.db")
    monkeypatch.setattr(volume, "room_for", lambda path, size=0, **_: True)
    monkeypatch.setattr(volume, "DAY_FOLDERS", dict.fromkeys(volume.DAY_FOLDERS, 10_000))
    photo = picture((120, 90), "JPEG")
    saves = {photo_video: lambda: photo_video.save_photo(db, photo), diagram_file: lambda: diagram_file.store(db, b"x" * 3000),
             document_file: lambda: document_file.store(db, b"x" * 3000, "pdf"), sheet_file: lambda: sheet_file.store(db, b"x" * 3000),
             presentation_file: lambda: presentation_file.store(db, b"x" * 3000)}
    for module, save in saves.items():
        folder = module.folder(db)
        first = save()
        assert first and len(os.listdir(folder)) == 1
        for name in os.listdir(folder):
            os.utime(os.path.join(folder, name), (time.time() - 600,) * 2)
        for _ in range(12):
            last = save()
        names = os.listdir(folder)
        assert sum(os.path.getsize(os.path.join(folder, n)) for n in names) <= 10_000, module.__name__
        assert not any(first in n for n in names) and any(last in n for n in names), "the oldest went, not the newest"


def test_files_of_a_day_give_way_when_the_disk_runs_low(tmp_path, monkeypatch):
    from app.services import explainer, photo_video

    db = str(tmp_path / "x.db")
    folder = photo_video.folder(db)
    for i in range(20):
        path = os.path.join(folder, f"photo_{i:032x}.jpg")
        with open(path, "wb") as handle:
            handle.write(b"x" * 1000)
        os.utime(path, (time.time() - 100 + i,) * 2)
    monkeypatch.setattr(volume, "DAY_FOLDERS", {**volume.DAY_FOLDERS, "photo_videos": 50_000})
    assert volume.make_way(folder, photo_video.KEEP_SECONDS)["files"] == 0
    monkeypatch.setattr(volume, "room_for", lambda path, size=0, **_: False)
    assert volume.make_way(folder, photo_video.KEEP_SECONDS)["files"] == 15, "a tenth of the usual stays"
    assert photo_video.save_photo(db, picture((60, 40), "JPEG", noise=False)), "the person's own photo is still taken"
    # and a picture story made now lives a day instead of for ever
    made = explainer.pictures_for_story(None, db, "http://x", "@@ 1 | One | 2 + 3 = 5\n@@ 2 | Two | 3 x 2 = 6", "en",
                                        question="how do sums work")
    if made:
        assert not [n for n in os.listdir(explainer.diagram_file.kept_folder(db)) if n.startswith("ask_")]


def test_a_guest_keeps_a_few_photos_a_day_and_the_answer_still_comes(tmp_path, monkeypatch):
    from app.api.routes import attachments
    from app.services import paid_guard

    monkeypatch.setattr(paid_guard, "person", lambda request: f"guest-{tmp_path.name}")
    box = SimpleNamespace(settings=SimpleNamespace(database_path=str(tmp_path / "x.db")))
    kept = [attachments._video_photo(box, "image", picture((30, 20), "JPEG", noise=False), "a video from this", wanted=True, request=object())
            for _ in range(attachments.KEPT_PHOTOS_A_DAY + 3)]
    assert all(kept[:attachments.KEPT_PHOTOS_A_DAY]) and kept[-3:] == [None] * 3


def test_a_made_up_message_of_megabytes_is_kept_short(tmp_path):
    from app.database.database import Database
    from app.repositories.inbound_message_repository import InboundMessageRepository

    db = Database(str(tmp_path / "x.db"))
    db.create_tables()
    keep = InboundMessageRepository(db)
    keep.save("m1", "910000000000", "x" * 3_000_000)
    assert keep.claim("m2", "910000000000", "y" * 3_000_000) and not keep.claim("m2", "910000000000", "again")
    with sqlite3.connect(str(tmp_path / "x.db")) as conn:
        assert [r[0] for r in conn.execute("SELECT length(message_text) FROM inbound_messages")] == [4096, 4096]


def test_notes_for_ourselves_stop_before_a_bill_does(server_env, monkeypatch):
    client, container, db = server_env
    from app.repositories.command_center_repository import CommandCenterRepository

    note = {"event": "click", "detail": {}}
    assert client.post("/api/track", json=note).json()["recorded"] is True
    repo = CommandCenterRepository(db)
    repo.trace_upsert("one", stage="start")
    full_disk(monkeypatch, free=150 * volume.MB)
    assert client.post("/api/track", json=note).json() == {"recorded": False}
    repo.trace_upsert("two", stage="start")
    repo.trace_upsert("one", stage="end")  # what is there already goes on
    with sqlite3.connect(db) as conn:
        assert conn.execute("SELECT trace_key, stage FROM flow_traces").fetchall() == [("one", "end")]


def test_one_address_does_not_fill_the_disk_with_taps(server_env, monkeypatch):
    client, _container, _db = server_env
    from app.api.routes import platform as routes
    from app.services import rate_limit

    rate_limit.reset_for_tests()
    monkeypatch.setattr(routes, "TRACK_A_DAY", 3)
    said = [client.post("/api/track", json={"event": "click"}) for _ in range(5)]
    assert [r.status_code for r in said] == [200] * 5, "an app that reports a tap has nothing to do with an error"
    assert [r.json()["recorded"] for r in said] == [True, True, True, False, False]
    rate_limit.reset_for_tests()


def test_every_way_to_forget_a_person_is_part_of_deleting_the_account():
    """Auto reels had a ``forget`` that nobody called: a deleted person's plan went on making videos from their photos."""
    called = (APP / "api/routes/account_privacy.py").read_text(encoding="utf-8")
    left = {}
    for file in (APP / "services").glob("*.py"):
        text = file.read_text(encoding="utf-8")
        found = re.search(r"\n    def (?:forget|delete_user\w*|erase\w*)\(self, (?:user|user_id|owner|app_user)\b.*?(?=\n    def |\n\S|\Z)", text, re.S)
        if not found or f"services.{file.stem} import" in called:
            continue
        tables = set(re.findall(r"(?:FROM|UPDATE)\s+([a-z_]{4,})", found.group(0)))
        quoted = set(re.findall(r'"([a-z]+_[a-z_]+)"', found.group(0)))
        missing = {t for t in tables or quoted if not re.search(rf"\b{t}\b", called)}
        if missing:
            left[file.stem] = missing
    assert left == {}


def test_a_deleted_person_gets_no_more_auto_reels_and_no_more_watches(all_tables):
    from app.api.routes.account_privacy import erase_account

    me, other = "app-phone-910000000001", "app-phone-910000000002"
    with sqlite3.connect(all_tables) as conn:
        for who in (me, other):
            for table in ("reel_plans", "reel_plan_photos", "reel_drafts", "reel_switch"):
                fill(conn, table, user_id=who)
            fill(conn, "availability_watches", app_user_id=who)
    erase_account(all_tables, me)
    with sqlite3.connect(all_tables) as conn:
        for table in ("reel_plans", "reel_plan_photos", "reel_drafts", "reel_switch"):
            assert conn.execute(f"SELECT user_id FROM {table}").fetchall() == [(other,)], table
        assert conn.execute("SELECT app_user_id FROM availability_watches").fetchall() == [(other,)]


def test_what_can_be_made_again_gives_way_first(tmp_path, monkeypatch):
    from app.services import elevenlabs_tts

    db, voices = str(tmp_path / "x.db"), tmp_path / "tts_cache"
    voices.mkdir()
    usual = elevenlabs_tts.trim_disk_cache(str(voices))["limit"]
    stories = explainer.trim_kept(db)["limit"]
    full_disk(monkeypatch)
    assert elevenlabs_tts.trim_disk_cache(str(voices))["limit"] < usual
    assert explainer.trim_kept(db)["limit"] < stories


def test_looking_for_old_rows_never_holds_up_a_bill(tmp_path, capsys):
    """The look through a big table held the database for all writers; a bill had to wait for it."""
    db = str(tmp_path / "x.db")
    with sqlite3.connect(db) as conn:
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute("CREATE TABLE pf_events (id INTEGER PRIMARY KEY, at TEXT)")
        conn.executemany("INSERT INTO pf_events (at) VALUES (?)", [(NOW.isoformat(),)] * 50)
    bill = sqlite3.connect(db, isolation_level=None)
    bill.execute("BEGIN IMMEDIATE")  # somebody is saving a bill right now
    started = time.monotonic()
    assert tidy_up.clean_rows(db, now=NOW, pause=0) == {}
    assert time.monotonic() - started < 5 and "error=" not in capsys.readouterr().out
    bill.execute("COMMIT")
    bill.close()


def test_a_busy_day_of_searches_is_counted_once(all_tables, monkeypatch):
    monkeypatch.setattr(tidy_up, "GROUP", 7)
    with sqlite3.connect(all_tables) as conn:
        for i in range(30):
            fill(conn, "discovery_events", source="maps" if i % 3 else "web", status="ok", created_at="2026-06-01T05:00:00+00:00")
    assert tidy_up.clean_rows(all_tables, now=NOW, pause=0)["discovery_events"] == 30
    with sqlite3.connect(all_tables) as conn:
        assert sorted(conn.execute("SELECT source, n FROM discovery_daily")) == [("maps", 20), ("web", 10)]


# ------------------------------------------------------------- what a second reader found in the repairs themselves --

def test_removing_old_rows_never_holds_up_a_bill_either(all_tables, monkeypatch):
    """The conditions that look into other tables were asked again for each of 5,000 rows while the database was held: with
    60,000 old talk messages a bill waited 17 seconds."""
    said = []

    class Listening(sqlite3.Connection):
        def executemany(self, sql, rows):
            said.append(sql)
            return super().executemany(sql, rows)

    with sqlite3.connect(all_tables) as conn:
        for seq in range(4):
            fill(conn, "talk_messages", id=f"m{seq}", room_id="r", seq=seq, created_at="2026-01-01T00:00:00+00:00")
        fill(conn, "ask_link_turns", token="gone")
        for day in range(12):
            fill(conn, "shop_posts", id=f"p{day}", business_id="b", day=str(day), created_at=f"2026-12-{day + 10}T00:00:00+00:00")
    monkeypatch.setattr(tidy_up.sqlite3, "connect", lambda path, **kw: Listening(path, **kw))
    gone = tidy_up.clean_rows(all_tables, now=NOW, pause=0)
    assert gone["talk_messages"] == 3 and gone["ask_link_turns"] == 1 and gone["shop_posts"] == 2
    deletes = [sql for sql in said if sql.startswith("DELETE")]
    assert len(deletes) >= 3 and not any("SELECT" in sql for sql in deletes)


def test_one_part_of_the_clean_up_that_fails_does_not_stop_the_others(all_tables, monkeypatch):
    def broken(*_a, **_k):
        raise sqlite3.OperationalError("database is locked")

    monkeypatch.setattr(tidy_up, "clean_rows", broken)
    monkeypatch.setattr(tidy_up, "_own_purges", lambda container: [])
    out = tidy_up.run(SimpleNamespace(settings=SimpleNamespace(database_path=all_tables)))
    assert out["rows"] == {"error": "OperationalError"} and out["files"]["files"] == 0 and out["file"]["db"] > 0


def test_a_video_sent_again_while_the_old_one_is_being_removed_stays(tmp_path):
    """Taken off by mistake and sent once more: the clean-up, still busy with its older list, took the new file away."""
    db, folder = str(tmp_path / "live.db"), tmp_path / "video_uploads"
    folder.mkdir()
    first, again = ("a" * 32 + ".mp4", "b" * 32 + ".mp4")
    with sqlite3.connect(db) as conn:
        for name in (first, again):
            media_store.mark_forgotten(conn, "video_uploads", name)

    class Slow:
        def delete(self, key):
            if first in key:  # at this moment the person sends the second one again
                media_store.wanted(db, str(folder / again))
                (folder / again).write_bytes(b"new")

    media_store.forget_marked(db, bucket=Slow())
    assert (folder / again).read_bytes() == b"new"


def test_the_same_clip_of_two_people_shares_its_marked_copy(tmp_path):
    """One of them takes it off while the ASKODOX mark is being made: the other one's video lost its file."""
    from app.repositories.platform_repository import PlatformRepository
    from app.services import video_watermark

    repo, name = PlatformRepository(str(tmp_path / "live.db")), "c" * 32 + ".mp4"
    marked = tmp_path / video_watermark.marked_name(name)

    def mark(_src, out):
        Path(out).write_bytes(b"marked")
        return {"ok": True}

    ids = [repo.create("videos", "v", name="Clip", status="DRAFT", owner_ref=who, actor="t",
                       data={"platform": "askodox", "url": f"https://x/media/videos/{name}"})["id"] for who in ("one", "two")]
    assert video_watermark.apply_to_record(repo, ids[1], str(tmp_path), name, "https://x", marker=mark)["ok"]
    repo.update(ids[0], actor="t", action="archive", archived=True)
    assert video_watermark.apply_to_record(repo, ids[0], str(tmp_path), name, "https://x", marker=mark)["ok"] is False
    assert marked.exists()
    repo.update(ids[1], actor="t", action="archive", archived=True)
    video_watermark.apply_to_record(repo, ids[1], str(tmp_path), name, "https://x", marker=mark)
    assert not marked.exists()


def test_an_item_photo_is_made_small_once_not_every_two_hours(tmp_path, monkeypatch):
    db, folder = str(tmp_path / "x.db"), tmp_path / "staff_uploads"
    folder.mkdir()
    photo = folder / ("d" * 32 + ".jpg")
    photo.write_bytes(picture((900, 700), "PNG"))  # the reader looks at what is inside, not at the name
    monkeypatch.setattr(tidy_up, "BIG_STAFF_PHOTO", 1000)  # still "big" after it was made small
    assert tidy_up.shrink_staff_photos(db)["saved"] > 0
    kept = photo.read_bytes()
    assert tidy_up.shrink_staff_photos(db)["photos"] == 0 and photo.read_bytes() == kept


def test_old_chats_not_packed_yet_do_not_push_others_out(tmp_path, monkeypatch):
    from cryptography.fernet import Fernet

    monkeypatch.setenv("ASKODOX_FIELD_KEY", Fernet.generate_key().decode())
    db = str(tmp_path / "x.db")
    monkeypatch.setattr(conversation_backup, "ACCOUNT_BYTES", 3000)
    conversation_backup.save(db, "p", "old", {"title": "t", "updatedAt": "2026-01-01"})
    with sqlite3.connect(db) as conn:  # as the version before wrote it: sealed, not packed
        conn.execute("UPDATE conversation_backups SET snapshot = ?", (field_crypt.PREFIX + "g" * 10000,))
    conversation_backup.save(db, "p", "new", {"title": "t", "updatedAt": "2026-01-02"})
    with sqlite3.connect(db) as conn:
        assert conn.execute("SELECT COUNT(*) FROM conversation_backups").fetchone()[0] == 2


def test_the_owner_hears_when_no_video_reaches_the_bucket(tmp_path, monkeypatch):
    for name in ("ASKODOX_BACKUP_BUCKET", "ASKODOX_BACKUP_ENDPOINT", "ASKODOX_BACKUP_ACCESS_KEY_ID", "ASKODOX_BACKUP_SECRET_ACCESS_KEY"):
        monkeypatch.setenv(name, "x")
    db, folder = str(tmp_path / "live.db"), tmp_path / "video_uploads"
    folder.mkdir()
    (folder / ("e" * 32 + ".mp4")).write_bytes(MP4)

    class Refuses:
        def put(self, *_a):
            raise PermissionError

        def size(self, _key):
            return None

    out = media_store.run(db, bucket_factory=Refuses, clock=lambda: time.time() + 7200)
    assert out["stopped"] == "PermissionError"
    monkeypatch.setattr(media_store, "_trouble", out["stopped"])
    monkeypatch.setattr(media_store, "run", lambda _db: {"stopped": ""})
    said = media_store.run_soon(db)
    found, _closes = ops_alerts.check_jobs({"media_store": said})
    assert [f.key for f in found] == ["job:media_store"]
    for thread in [t for t in threading.enumerate() if t.name == "media-store"]:
        thread.join(5)
    assert media_store._trouble == ""


def test_a_small_clip_still_fits_when_a_big_one_does_not(server_env, monkeypatch):
    client, container, _db = server_env
    _, head = person(container)
    full_disk(monkeypatch, free=volume.RESERVE + 10 * volume.MB)
    sent = client.post("/api/videos/upload", headers=head, data={"title": "Rice cooker", "submit": "false"},
                       files={"file": ("v.mp4", MP4 + b"\x00" * 64 + uuid.uuid4().bytes, "video/mp4")})
    assert sent.status_code == 200, sent.text


def test_a_made_up_range_is_answered_whole():
    app = FastAPI()

    @app.get("/v")
    def video(request: Request):
        return ranged(request, b"12345", "video/mp4")

    assert TestClient(app).get("/v", headers={"Range": "bytes=" + "9" * 5000 + "-"}).content == b"12345"


def test_a_video_that_moved_away_before_its_turn_still_gets_the_mark(tmp_path, monkeypatch):
    """On a disk that runs low a video goes to the bucket after five minutes; its turn for the mark may come later."""
    from app.repositories.platform_repository import PlatformRepository
    from app.services import video_watermark

    repo, name, seen = PlatformRepository(str(tmp_path / "live.db")), "f" * 32 + ".mp4", []
    monkeypatch.setattr(media_store, "ensure_local", lambda _db, path: Path(path).write_bytes(b"back") > 0)
    made = repo.create("videos", "v", name="Clip", status="DRAFT", owner_ref="one", actor="t",
                       data={"platform": "askodox", "url": f"https://x/media/videos/{name}"})["id"]

    def mark(src, _out):
        seen.append(Path(src).read_bytes())
        return {"ok": True}

    assert video_watermark.apply_to_record(repo, made, str(tmp_path), name, "https://x", marker=mark)["ok"] and seen == [b"back"]


def test_ten_copies_that_failed_do_not_hide_the_good_one(tmp_path):
    db = str(tmp_path / "x.db")
    auto_backup._record(db, {"day": "2026-12-28", "at": "2026-12-28T02:00:00+05:30", "status": "ok"})
    for minute in range(12):
        auto_backup._record(db, {"day": "2026-12-28", "at": f"2026-12-28T09:{minute:02d}:00+05:30", "status": "failed"})
    said = auto_backup.status(db)
    assert said["last_ok"]["at"].startswith("2026-12-28T02")
    assert ops_alerts.check_backup(said, datetime.fromisoformat("2026-12-28T09:30:00+05:30").timestamp())[0] == []


def test_photos_looked_through_once_are_not_read_again_every_round(tmp_path):
    db = str(tmp_path / "x.db")
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE shop_posts (id TEXT PRIMARY KEY, image BLOB)")
        conn.executemany("INSERT INTO shop_posts VALUES (?, ?)", [(str(i), b"\xff\xd8\xffjpeg") for i in range(5)])
    small_picture.shrink_kept(db)
    with sqlite3.connect(db) as conn:
        assert conn.execute("SELECT value FROM tidy_marks WHERE name = 'small:shop_posts'").fetchone()[0] == "5"
        conn.execute("INSERT INTO shop_posts VALUES ('new', ?)", (picture((300, 200)),))
    assert small_picture.shrink_kept(db)["shop_posts"] == 1
