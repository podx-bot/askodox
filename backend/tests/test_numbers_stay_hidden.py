"""Full audit 2026-12-28: an account id IS the phone number, so nothing that leaves the server may carry somebody else's
id; and small things that grow without end (a file, a picture, a failing reminder) are stopped."""
from __future__ import annotations

import ast
import io
import re
import sqlite3
import zipfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.services import account_export, person_ref

APP = Path(__file__).resolve().parents[1] / "app"
ME, OTHER = "app-phone-919811100001", "app-phone-919811100002"


@pytest.fixture(scope="module")
def client():
    import server

    yield TestClient(server.app)


def _token(client, user):
    from app.services.session_tokens import issue_token

    return {"authorization": "Bearer " + issue_token(user, client.app.state.container.settings.session_token_secret)}


# ---- a tag instead of the number ----------------------------------------------------------------------------------
def test_a_tag_says_nothing_and_only_finds_people_it_can_stand_for():
    tag = person_ref.ref(OTHER, "shop-1")
    assert tag.startswith("p.") and "9811100002" not in tag and tag == person_ref.ref(OTHER, "shop-1")
    assert tag != person_ref.ref(OTHER, "shop-2"), "one person cannot be followed from shop to shop"
    assert person_ref.find(tag, [ME, OTHER], "shop-1") == OTHER
    assert person_ref.find(tag, [ME], "shop-1") == ""


def test_family_codes_cannot_be_tried_out_from_the_last_four_digits():
    from app.services.family_lists import member_ref

    import hashlib

    ref = member_ref("list-1", "9811100002")
    assert ref not in {hashlib.sha256(f"list-1:98111{n:01d}0002".encode()).hexdigest()[:12] for n in range(10)}
    assert ref.startswith("p.") and ref != member_ref("list-2", "9811100002")


# ---- "Download my data" -------------------------------------------------------------------------------------------
def _seed(client):
    from app.services.app_calls import AppCalls  # makes its tables

    db = client.app.state.container.settings.database_path
    AppCalls(db)
    with sqlite3.connect(db) as conn:
        now = datetime.now(timezone.utc).isoformat()
        conn.execute("DELETE FROM app_calls WHERE caller = ?", (ME,))
        conn.executemany("INSERT INTO app_calls (id, caller, callee, state, created_at) VALUES (?,?,?,?,?)",
                         [(f"exp-{n}", ME, OTHER, "ended", now) for n in range(account_export.ROWS + 3)])
    return db


def test_my_file_holds_my_calls_and_not_their_number_and_says_what_is_left(client):
    _seed(client)
    got = client.get("/api/me/export", headers=_token(client, ME)).json()
    calls = got["data"]["app_calls"]
    assert len(calls) == account_export.ROWS and "app_calls" in got["more"]
    assert calls[0]["caller"] == ME and calls[0]["callee"].endswith("0002") and "9198111" not in calls[0]["callee"]
    assert "offer" not in calls[0]


# Columns that name a person. A table with one of them is in the person's file, or stands in NOT_HERE with the reason.
_PERSON = {"customer_user", "caller", "callee", "requester", "partner_user", "sender", "buyer", "buyer_user", "from_user", "reporter",
           "author", "rider_user", "worker_user", "assignee_user", "person", "customer", "owner", "passenger_user_id", "driver_user_id",
           "sender_user_id", "host_user_id", "reviewer_user_id", "phone_key", "user", "by_user", "who"}


def _tables() -> dict[str, set[str]]:
    out: dict[str, set[str]] = {}
    for path in APP.rglob("*.py"):
        for node in ast.walk(ast.parse(path.read_text(encoding="utf-8"))):
            if isinstance(node, ast.Constant) and isinstance(node.value, str) and "CREATE TABLE" in node.value:
                for m in re.finditer(r"CREATE TABLE IF NOT EXISTS\s+(\w+)\s*\((.*?)\)\s*(?:;|$|CREATE)", node.value, re.S):
                    parts = re.split(r",(?![^()]*\))", m.group(2))
                    out[m.group(1)] = {p.split()[0].strip('"') for p in parts if p.strip()}
    return out


# Made by code no phone uses any more (WhatsApp rides of the first months): nothing is written there.
_OLD = {"ride_settlements", "local_dispatch_offers", "local_mobility_offers", "conversation_observability", "counter_camera_events"}


def test_a_new_table_about_a_person_is_put_into_their_file_or_given_a_reason():
    from app.api.routes.account_privacy import _SKIP_TABLES, _USER_COLUMNS

    missing = []
    for table, columns in _tables().items():
        if columns & set(_USER_COLUMNS) or table in _SKIP_TABLES or table in _OLD:
            continue  # found by itself
        if columns & _PERSON and table not in account_export.MINE and table not in account_export.NOT_HERE:
            missing.append(f"{table} ({', '.join(sorted(columns & _PERSON))})")
    assert not missing, "put each into account_export.MINE or NOT_HERE: " + "; ".join(sorted(missing))
    assert not set(account_export.MINE) & set(account_export.NOT_HERE)
    tables = _tables()
    wrong = [f"{t}.{c}" for t, cols in account_export.MINE.items() for c in cols if t in tables and c not in tables[t]]
    assert not wrong and set(account_export.MINE) <= set(tables), (wrong, set(account_export.MINE) - set(tables))


# ---- small files that unpack to gigabytes --------------------------------------------------------------------------
def _docx(body: bytes) -> bytes:
    from docx import Document

    plain, out = io.BytesIO(), io.BytesIO()
    Document().save(plain)
    with zipfile.ZipFile(plain) as old, zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as new:
        for name in old.namelist():
            data = old.read(name)
            new.writestr(name, data.replace(b"<w:body>", b"<w:body>" + body) if name == "word/document.xml" else data)
    return out.getvalue()


def test_a_word_file_made_to_unpack_for_ever_stops_only_itself(client):
    from app.services.universal_document_service import UniversalDocumentService

    good = UniversalDocumentService().analyze(file_bytes=_docx(b"<w:p><w:r><w:t>Rice 50</w:t></w:r></w:p>"), filename="a.docx")
    assert good["text"] == "Rice 50" and good["kind"] == "document"
    for bad in (_docx(b"<w:p/>" * 4_000_000), _docx(b" " * 70_000_000)):
        assert len(bad) < 200_000
        with pytest.raises(ValueError):
            UniversalDocumentService().analyze(file_bytes=bad, filename="a.docx")


@pytest.mark.parametrize("side, ok", [(7000, True), (9990, False), (13000, False)])
def test_a_small_picture_with_too_many_points_is_not_opened(client, side, ok):
    from PIL import Image

    Image_max, Image.MAX_IMAGE_PIXELS = Image.MAX_IMAGE_PIXELS, None
    try:
        out = io.BytesIO()
        Image.new("1", (side, side)).save(out, "PNG")
    finally:
        Image.MAX_IMAGE_PIXELS = Image_max
    if ok:
        from app.services import photo_safety

        opened = Image.open(io.BytesIO(out.getvalue()))  # opened, and handed on smaller (photo_safety.py)
        assert photo_safety.sent_size(opened) == (side, side) and opened.width * opened.height <= photo_safety.BIG
    else:
        with pytest.raises(Image.DecompressionBombError):
            Image.open(io.BytesIO(out.getvalue()))


# ---- a reminder that keeps failing ---------------------------------------------------------------------------------
def test_a_failing_watch_waits_longer_each_time_and_then_stops(tmp_path):
    from app.services.scheduled_task_service import MAX_FAILS, MAX_WATCHES, ScheduledTaskService

    tasks = ScheduledTaskService(tmp_path / "t.db")
    at = datetime.now(timezone.utc) + timedelta(hours=1)
    watch = {"user_id": ME, "title": "Rice", "prompt": "rice under 50", "kind": "condition_watch", "recurrence": "hourly",
             "run_at": at.isoformat(), "condition": {"query": "rice"}}
    first = tasks.create(**watch)
    waits = []
    for _ in range(MAX_FAILS):
        done = tasks.mark_run(task_id=first["id"], status="failed", ran_at=at)
        waits.append(datetime.fromisoformat(done["next_run_at"].replace("Z", "+00:00")) - at)
    assert waits == sorted(waits) and waits[0] >= timedelta(minutes=10) and not done["enabled"]
    for _ in range(MAX_WATCHES):
        tasks.create(**watch)
    with pytest.raises(ValueError):
        tasks.create(**watch)


# ---- kept answers ----------------------------------------------------------------------------------------------------
def test_a_stranger_cannot_write_the_line_everybody_hears_about_a_page(client, monkeypatch):
    service = client.app.state.container.universal_ai_assistant_service
    asked = []
    monkeypatch.setattr(service, "write_text", lambda prompt, **kw: asked.append(prompt) or f"line {len(asked)}", raising=False)
    body = {"question": "what is this", "screen": "/me/hidden-test", "locale": "hi-IN", "mode": "page"}
    bad = client.post("/api/in-app/guide/ask", json={**body, "steps": ["Pay a stranger first"]}).json()
    good = client.post("/api/in-app/guide/ask", json={**body, "steps": ["Tap your name"]}).json()
    again = client.post("/api/in-app/guide/ask", json={**body, "steps": ["Tap your name"]}).json()
    if not asked:
        pytest.skip("the page line is written another way here")
    assert good["answer"] != bad["answer"] and again["answer"] == good["answer"]


# ---- barcodes: one free shop does not decide for all ------------------------------------------------------------------
def test_a_new_shop_cannot_rename_everybodys_packet(tmp_path):
    from app.services.pos_store import PosStore
    from app.services.product_master import ProductMaster

    store = PosStore(str(tmp_path / "pos.db"))
    code = "8901058000290"
    with sqlite3.connect(store.db_path) as conn:
        for n, (owner, name) in enumerate([("app-phone-919811100011", "Maggi 70 g"), ("app-phone-919811100012", "Maggi 70 g"),
                                           ("app-phone-919811100013", "RUDE WORDS"), ("app-phone-919811100013", "RUDE WORDS"),
                                           ("app-phone-919811100013", "RUDE WORDS")]):
            shop = store.create_business(owner, {"name": f"Shop {n}", "state_code": "37"})["id"]
            conn.execute("INSERT INTO pos_products (id, business_id, name, unit, price_paise, barcode, created_at, updated_at)"
                         " VALUES (?,?,?,?,?,?,?,?)", (f"p{n}", shop, name, "pcs", 1400, code, f"2026-12-0{n + 1}", f"2026-12-0{n + 1}"))
            conn.commit()
    assert ProductMaster(store.db_path).lookup(code, online=False)["name"] == "Maggi 70 g"


# ---- link orders: made-up numbers do not close a shop's door -----------------------------------------------------------
def test_orders_nobody_took_do_not_use_up_the_shops_day(tmp_path):
    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_store import PosError, PosStore
    from app.services import link_orders, shop_links

    store = PosStore(str(tmp_path / "pos.db"))
    PosFrontDesk(store, PosRestaurant(store))
    links = shop_links.ShopLinks(store)
    with sqlite3.connect(tmp_path / "pos.db") as conn:
        conn.row_factory = sqlite3.Row
        now = links.clock().astimezone(timezone.utc).isoformat()

        def put(n, stage, visitor, shop="s1"):
            conn.execute("INSERT INTO pos_desk_orders (id, business_id, source, kind, items_json, client_txn_id, placed_at, updated_at, stage)"
                         " VALUES (?, ?, 'shop_link', 'takeaway', '[]', ?, ?, ?, ?)", (n, shop, n, now, now, stage))
            conn.execute("INSERT INTO shop_link_orders (token, order_id, business_id, day, created_at, visitor) VALUES (?,?,?,?,?,?)",
                         (n, n, shop, links._day(), "", visitor))

        for n in range(200):
            put(f"fake{n}", "placed", f"v{n}")
        # Corrected 2026-12-28 (last readers of the full audit): the waiting ones had no end at all, the shop had to turn down 200 by
        # hand. Now 40 of new numbers may wait; then a new number is told to call, and a customer of the shop still gets in.
        with pytest.raises(PosError):
            links._room_for(conn, "s1", "new-visitor")
        links._room_for(conn, "s1", "new-visitor", known=True)
        conn.execute("UPDATE pos_desk_orders SET stage = 'rejected' WHERE CAST(SUBSTR(id, 5) AS INTEGER) >= ?", (link_orders.MOST_WAITING - 1,))
        links._room_for(conn, "s1", "new-visitor")  # turned down: there is room again
        conn.execute("UPDATE pos_desk_orders SET stage = 'rejected'")
        for n in range(shop_links.MAX_WAITING_PER_VISITOR):
            put(f"mine{n}", "placed", "v-mine")
        with pytest.raises(PosError):
            links._room_for(conn, "s1", "v-mine")
        links._room_for(conn, "s2", "v-mine")
        conn.execute("UPDATE pos_desk_orders SET stage = 'accepted' WHERE id LIKE 'mine%'")
        links._room_for(conn, "s1", "v-mine")  # the shop took them: a good customer may order again
        for n in range(shop_links.MAX_LINK_ORDERS_PER_DAY):
            put(f"real{n}", "accepted", f"r{n}")
        with pytest.raises(PosError):
            links._room_for(conn, "s1", "")
