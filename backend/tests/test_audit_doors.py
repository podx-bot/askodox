"""Full audit 2026-12-28, what the last readers still found open at the DOORS: what a stranger may cost, what a file may do to the
server, whose number stands on a staff account, whose word is a price, and a review that staff took away.
Each test failed before its repair and goes through the real address where there is one."""
from __future__ import annotations

import base64
import dataclasses
import io
import json
import os
import sqlite3
import subprocess
import sys
import threading
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from cryptography.fernet import Fernet
from fastapi.testclient import TestClient

from app.repositories.command_center_repository import CommandCenterRepository
from app.repositories.partner_revenue_repository import PartnerRevenueRepository, SecretBox
from app.services import elevenlabs_tts, ops_alerts, paid_guard, photo_safety, rate_limit, shared_memory
from app.services.session_tokens import issue_token

BOSS = {"X-ASKODOX-Admin-Key": "owner-doors"}
OWNER, OTHER, THIRD = "app-phone-919811100031", "app-phone-919811100032", "app-phone-919811100033"


@pytest.fixture(autouse=True)
def _fresh():
    rate_limit.reset_for_tests()
    yield
    rate_limit.reset_for_tests()


@pytest.fixture()
def server(monkeypatch, tmp_path):
    """A server of its own on an empty database: (client, container)."""
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "doors.db"))
    from app.api.app_factory import create_app

    app = create_app()
    container = app.state.container
    container.settings = dataclasses.replace(container.settings, admin_seed_key="owner-doors", secrets_key=Fernet.generate_key().decode())
    container.command_center_repository, container.platform = CommandCenterRepository(str(tmp_path / "cc.db")), None
    return TestClient(app), container


def signed(container, who: str) -> dict:
    return {"Authorization": "Bearer " + issue_token(who, container.settings.session_token_secret)}


# ------------------------------------------------------------------------------- PHONE-01: tasks nobody signed in for --
def _task_table_of_before(path: str) -> None:
    with sqlite3.connect(path) as conn:
        conn.executescript(
            "CREATE TABLE scheduled_tasks (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, title TEXT NOT NULL, prompt TEXT NOT NULL,"
            " kind TEXT NOT NULL, recurrence TEXT NOT NULL, timezone TEXT NOT NULL, next_run_at TEXT, enabled INTEGER NOT NULL DEFAULT 1,"
            " condition_json TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, last_run_at TEXT, last_status TEXT,"
            " claim_token TEXT, claim_until TEXT, claim_scheduled_for TEXT, fails INTEGER NOT NULL DEFAULT 0);"
            "CREATE TABLE scheduled_task_deliveries (id INTEGER PRIMARY KEY AUTOINCREMENT, task_id TEXT NOT NULL, user_id TEXT NOT NULL,"
            " title TEXT NOT NULL, prompt TEXT NOT NULL, scheduled_for TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'DELIVERED', created_at TEXT NOT NULL, read_at TEXT,"
            " UNIQUE(task_id, scheduled_for));")
        for n in range(3):
            conn.execute("INSERT INTO scheduled_tasks (id, user_id, title, prompt, kind, recurrence, timezone, next_run_at, created_at,"
                         " updated_at) VALUES (?, 'stranger', 't', ?, 'reminder', 'hourly', 'UTC', '2026-12-28T00:00:00Z', 'x', 'x')",
                         (f"old{n}", "అ" * 4000))
            conn.execute("INSERT INTO scheduled_task_deliveries (task_id, user_id, title, prompt, scheduled_for, created_at)"
                         " VALUES (?, 'stranger', 't', ?, '2026-12-27T00:00:00Z', ?)",
                         (f"old{n}", "అ" * 4000, datetime.now(timezone.utc).isoformat()))


def test_reminders_strangers_planted_stop_and_what_they_wrote_goes(tmp_path):
    from app.services import tidy_up
    from app.services.scheduled_task_delivery_service import ScheduledTaskDeliveryService
    from app.services.scheduled_task_service import ScheduledTaskService
    from app.services.scheduled_task_worker import ScheduledTaskWorker

    path = str(tmp_path / "tasks.db")
    _task_table_of_before(path)
    tasks = ScheduledTaskService(path)
    ScheduledTaskService(path)  # a second start changes nothing
    now = datetime.now(timezone.utc)
    worker = ScheduledTaskWorker(tasks=tasks, deliveries=ScheduledTaskDeliveryService(path))
    assert worker.run_once(now=now + timedelta(hours=2))["claimed"] == 0
    mine = tasks.create(user_id=OWNER, title="Water", prompt="మొక్కలకి నీళ్ళు " * 200, kind="reminder", recurrence="hourly",
                        run_at=(now + timedelta(hours=1)).isoformat())
    assert worker.run_once(now=now + timedelta(hours=2))["delivered"] == 1
    tidy_up.clean_rows(path, pause=0)
    with sqlite3.connect(path) as conn:
        assert conn.execute("SELECT COUNT(*) FROM scheduled_tasks WHERE enabled = 1").fetchone()[0] == 1
        kept = conn.execute("SELECT task_id, LENGTH(prompt) FROM scheduled_task_deliveries").fetchall()
    assert [row[0] for row in kept] == [mine["id"]] and kept[0][1] <= 200, "one short row, not the whole text every hour"


def test_the_inbox_still_shows_the_whole_reminder(server):
    from app.services.scheduled_task_delivery_service import ScheduledTaskDeliveryService
    from app.services.scheduled_task_worker import ScheduledTaskWorker

    client, container = server
    text = ("రేపు పాల బిల్లు కట్టాలి. " * 40).strip()
    soon = datetime.now(timezone.utc) + timedelta(minutes=5)
    assert client.post("/tasks", json={"title": "Milk", "prompt": text, "run_at": soon.isoformat()}).status_code == 401
    made = client.post("/tasks", headers=signed(container, OWNER),
                       json={"title": "Milk", "prompt": text, "run_at": soon.isoformat(), "recurrence": "daily"})
    assert made.status_code == 200
    db = container.settings.database_path
    ScheduledTaskWorker(tasks=container.scheduled_task_service, deliveries=ScheduledTaskDeliveryService(db)).run_once(now=soon + timedelta(minutes=1))
    with sqlite3.connect(db) as conn:
        assert conn.execute("SELECT LENGTH(prompt) FROM scheduled_task_deliveries").fetchone()[0] <= 200
    inbox = client.get("/tasks/inbox", headers=signed(container, OWNER)).json()["deliveries"]
    assert [d["prompt"] for d in inbox] == [text] and "task_text" not in inbox[0]
    read = client.post(f"/tasks/inbox/{inbox[0]['id']}/read", headers=signed(container, OWNER), json={}).json()["delivery"]
    assert read["prompt"] == text and read["read_at"]


# ------------------------------------------------------------------------------- PHONE-02: the voice strangers may use --
class _Voice(elevenlabs_tts.ElevenLabsTTS):
    def __init__(self, folder: str) -> None:
        super().__init__(key="k", cache_dir=folder)
        self.paid: list[int] = []

    def _http(self):
        voice = self

        class Client:
            def post(self, url, json=None, **kw):
                voice.paid.append(len(json["text"]))
                return type("R", (), {"status_code": 200, "content": b"mp3" * 10, "text": ""})()

        return Client()


PHONE = {"User-Agent": "Dalvik/2.1.0 (Linux; U; Android 15; SM-S711B)"}  # the payment voice (AskodoxPaymentAlerts.kt)


def _pays(client, text: str, ip: str = "49.37.1.1") -> int:
    """What a shop's phone asks: AskodoxPaymentAlerts.kt, CloudVoice.fetch -- no sign-in."""
    return client.post("/api/in-app/voice/speak", headers={**PHONE, "X-Real-IP": ip}, json={
        "text": text, "locale": "te-IN", "voice": "female", "engine": "elevenlabs"}).status_code


def _cap(monkeypatch, job: str, **row: int) -> None:
    monkeypatch.setitem(paid_guard.CAPS, job, {**paid_guard.CAPS[job], **row})


def test_the_payment_voice_is_not_silenced_by_other_voices_of_the_same_address(server, monkeypatch, tmp_path):
    client, container = server
    container.elevenlabs_tts = _Voice(str(tmp_path / "tts"))
    _cap(monkeypatch, "say_short", guest_minute=5, guest_day=5)
    _cap(monkeypatch, "say", guest_minute=5, guest_day=5)
    page = {"text": "ఈ రోజు అమ్మకం బాగుంది", "locale": "te-IN", "engine": "elevenlabs"}
    assert client.post("/api/in-app/voice/speak", json=page, headers={"X-Real-IP": "49.37.1.1"}).status_code == 429
    assert _pays(client, "రమేష్ గారి నుంచి") == 200


def test_all_guests_together_have_a_day_and_a_real_counter_is_not_in_it(server, monkeypatch, tmp_path):
    client, container = server
    container.elevenlabs_tts = _Voice(str(tmp_path / "tts"))
    _cap(monkeypatch, "pay", guests_day=60)
    beat = client.post("/api/pos/me/payment-alerts/heartbeat", headers={**signed(container, OWNER), "X-Real-IP": "49.37.9.9"},
                       json={"device_key": "phone-of-the-counter", "health": "ok"})
    assert beat.status_code == 200
    said = [_pays(client, f"{n} రమేష్ గారి నుంచి వచ్చింది", ip=f"10.1.0.{n}") for n in range(6)]
    assert said[0] == 200 and said[-1] == 429, "strangers together reach the ceiling of the day"
    assert "pay" in paid_guard.reached(), "and the owner hears of it"
    assert _pays(client, "సురేష్ గారి నుంచి వచ్చింది", ip="49.37.9.9") == 200, "the shop's phone reported with its sign-in"


def test_a_new_page_line_in_the_dear_voice_has_its_own_small_count(server, monkeypatch, tmp_path):
    client, container = server
    voice = container.elevenlabs_tts = _Voice(str(tmp_path / "tts"))
    _cap(monkeypatch, "guide", guest_day=60)

    def line(text: str) -> int:
        return client.post("/api/in-app/voice/speak", json={"text": text, "locale": "te-IN", "purpose": "guide"}).status_code

    first = "ఇక్కడ మీ బిల్లులు అన్నీ ఉంటాయి"
    assert [line(first), line("కొత్త బిల్లుకి కింద నొక్కండి"), line("ఇంకో కొత్త మాట ఇక్కడ చెప్తాం")] == [200, 200, 429]
    assert line(first) == 200 and len(voice.paid) == 2, "a line already said is played to everybody for nothing"


def test_the_numbers_a_busy_counter_fits_and_a_stranger_does_not_empty_the_account(monkeypatch):
    clock = [1_800_000_000.0]
    monkeypatch.setattr(shared_memory.time, "time", lambda: clock[0])

    class Asks:
        client = None

        def __init__(self, ip: str) -> None:
            self.headers = {"x-real-ip": ip}

    def a_day(ip: str, payments: int, *, reports: bool = False) -> bool:
        clock[0] = (int(clock[0] // 86_400) + 1) * 86_400.0
        if reports:
            paid_guard.counter_here(Asks(ip))
        for n in range(payments):  # 15 payments a minute at the most, 60 new letters each
            clock[0] += 4
            if not paid_guard.allowed(Asks(ip), "pay", 60):
                return False
        return True

    assert a_day("49.37.1.1", 1000), "the busiest counter, before it ever reported with its sign-in"
    assert not a_day("49.37.1.2", 3000), "an address nobody signed in from has less"
    assert a_day("49.37.1.2", 3000, reports=True), "and three of them behind one address"
    voice = ("say", "say_short", "pay", "guide")
    assert sum(paid_guard.CAPS[job]["guest_day"] for job in voice) <= 150_000, "one stranger's day (it was 350,000)"
    assert sum(paid_guard.CAPS[job]["guests_day"] for job in voice) <= 800_000, "all strangers' day (it was 16.8 million)"


# ------------------------------------------------------------------------------- IN-04: big pictures --
def _big(kind: str = "PNG", side: tuple[int, int] = (8000, 7990)) -> bytes:
    from PIL import Image

    out = io.BytesIO()
    Image.new("RGB", side, (200, 10, 10)).save(out, kind)
    return out.getvalue()


def test_big_pictures_at_the_same_moment_are_opened_two_at_a_time(server, monkeypatch):
    from PIL import Image

    client, container = server
    open_now, most, watch, seen = [0], [0], threading.Lock(), []
    real = photo_safety._unpack

    def counted(picture):
        with watch:
            open_now[0] += 1
            most[0] = max(most[0], open_now[0])
        try:
            return real(picture)
        finally:
            with watch:
                open_now[0] -= 1

    monkeypatch.setattr(photo_safety, "_unpack", counted)

    class Eyes:
        def analyze(self, *, image_bytes, **kw):
            picture = Image.open(io.BytesIO(image_bytes)).convert("RGB")
            seen.append(picture.width * picture.height)
            return {"summary": "a red wall"}

    container.universal_image_service = Eyes()
    body = {"file_base64": base64.b64encode(_big("JPEG", (6000, 5000))).decode(), "filename": "a.jpg", "mime_type": "image/jpeg"}
    codes: list[int] = []
    crowd = [threading.Thread(target=lambda: codes.append(client.post("/api/attachments/analyze", json=body).status_code)) for _ in range(8)]
    [t.start() for t in crowd], [t.join() for t in crowd]
    assert codes == [200] * 8 and most[0] <= photo_safety.AT_ONCE == 2
    assert len(seen) == 8 and max(seen) <= photo_safety.BIG, "everybody gets his picture, smaller"


def test_eight_big_pictures_do_not_fill_the_machine():
    """Measured in a process of its own: before 1.7 GB more than at rest, with a lock alone 3 GB (every thread kept its share)."""
    out = subprocess.run([sys.executable, "-W", "ignore", "-c", """
import io, resource, sys, threading
from PIL import Image
from app.services import photo_safety
data = sys.stdin.buffer.read()
photo_safety.install()
used = lambda: resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 1024
held, before = [], used()
def one():
    picture = Image.open(io.BytesIO(data)); picture.load(); held.append(picture)
crowd = [threading.Thread(target=one) for _ in range(8)]
[t.start() for t in crowd], [t.join() for t in crowd]
print(len(held), used() - before)
"""], input=_big(), capture_output=True, cwd=os.path.dirname(os.path.dirname(os.path.abspath(__file__))), timeout=120)
    opened, more = out.stdout.decode().split()
    assert int(opened) == 8 and int(more) < 1300, f"{more} MB more"


@pytest.mark.parametrize("kind", ["JPEG", "PNG", "WEBP"])
def test_a_big_picture_is_the_same_picture_smaller(kind):
    from PIL import Image

    photo_safety.install()
    picture = Image.new("RGB", (5000, 4000), (0, 0, 255))
    picture.paste((255, 0, 0), (0, 0, 2500, 4000))
    exif = Image.Exif()
    exif[0x0112] = 6  # turned by the phone
    out = io.BytesIO()
    picture.save(out, kind, exif=exif)
    opened = Image.open(io.BytesIO(out.getvalue()))
    assert opened.format == kind and photo_safety.sent_size(opened) == (5000, 4000)
    assert opened.width * opened.height <= photo_safety.BIG and abs(opened.width / opened.height - 1.25) < 0.01
    assert opened.getexif().get(0x0112) == 6, "the turning is not lost"
    left, right = (opened.convert("RGB").getpixel((opened.width * n // 4, 100)) for n in (1, 3))
    assert left[0] > 200 > 60 > left[2] and right[2] > 200 > 60 > right[0]
    small = Image.new("RGB", (4032, 3024))
    out = io.BytesIO()
    small.save(out, kind)
    assert Image.open(io.BytesIO(out.getvalue())).size == (4032, 3024), "a phone's 12 megapixels stay as they are"


# ------------------------------------------------------------------------------- IN-05: files --
@pytest.mark.parametrize("name, mime, data, words", [
    ("rates.csv", "text/csv", b"item,rate\nRice,50\n", "Rice\t50"),
    ("a.json", "application/json", b'{"rice": 50}', '"rice": 50'),
    ("notes.txt", "text/plain", "బియ్యం 50".encode(), "బియ్యం 50"),
])
def test_no_file_is_read_inside_the_server(server, monkeypatch, name, mime, data, words):
    from app.services import universal_document_service as docs

    def never(self, **kw):
        raise AssertionError("read inside the server")

    monkeypatch.setattr(docs.UniversalDocumentService, "read_here", never)
    client, _ = server
    got = client.post("/api/attachments/analyze", json={"file_base64": base64.b64encode(data).decode(), "filename": name, "mime_type": mime})
    assert got.status_code == 200, got.text
    assert words in got.json()["analysis"]["text"] and got.json()["analysis"]["filename"] == name


def test_a_huge_file_is_read_quickly_to_what_is_kept():
    from app.services.universal_document_service import UniversalDocumentService

    read = UniversalDocumentService().analyze
    wide = read(file_bytes=b"a," * 9_000_000, filename="a.csv")
    assert wide["metadata"] == {"rows": 1, "columns": 9_000_001} and wide["truncated"]
    long = read(file_bytes=b"a,1\n" * 3_000_000, filename="a.csv")
    assert long["metadata"] == {"rows": 3_000_000, "columns": 2} and len(long["text"]) == 120_000
    rows = json.dumps([{"a": n} for n in range(400_000)]).encode()
    assert read(file_bytes=rows, filename="a.json")["metadata"] == {"shape": "array", "items": 400_000}
    with pytest.raises(ValueError):
        read(file_bytes=b"[" * 200_000, filename="a.json")
    with pytest.raises(ValueError, match="unsupported"):
        read(file_bytes=b"x", filename="a.exe")
    assert read(file_bytes=b"a,b", filename="ప" * 250 + ".csv")["kind"] == "csv"


def _pdf(*pages: str) -> bytes:
    from pypdf import PdfWriter
    from pypdf.generic import DecodedStreamObject, DictionaryObject, NameObject

    writer = PdfWriter()
    for text in pages:
        page = writer.add_blank_page(400, 400)
        font = DictionaryObject({NameObject("/Type"): NameObject("/Font"), NameObject("/Subtype"): NameObject("/Type1"),
                                 NameObject("/BaseFont"): NameObject("/Helvetica")})
        page[NameObject("/Resources")] = DictionaryObject({NameObject("/Font"): DictionaryObject({NameObject("/F1"): font})})
        stream = DecodedStreamObject()
        stream.set_data(f"BT /F1 12 Tf 20 200 Td ({text}) Tj ET".encode())
        page[NameObject("/Contents")] = writer._add_object(stream)
    out = io.BytesIO()
    writer.write(out)
    return out.getvalue()


def test_a_finance_paper_is_read_in_the_small_process_too(server, monkeypatch):
    import pypdf

    client, _ = server
    paper = _pdf("Waiting period 30 days, room rent up to 5000 rupees a day", "Claims are paid within 15 days of the last paper")
    made = client.post("/admin/cc/workspace/items", headers=BOSS, json={"item_type": "financial_offer", "action": "submit", "fields": {
        "title": "Suraksha Health Plan", "platform": "other", "original_product_url": "https://insurer.example/suraksha", "description": "Cover"}})
    assert made.status_code == 200, made.text

    def never(*a, **kw):
        raise AssertionError("read inside the server")

    monkeypatch.setattr(pypdf, "PdfReader", never)
    base = f"/admin/cc/workspace/finance/{made.json()['item']['id']}/documents"
    got = client.post(base, headers=BOSS, files={"file": ("b.pdf", paper, "application/pdf")})
    assert got.status_code == 200, got.text
    broken = client.post(base, headers=BOSS, files={"file": ("b.pdf", b"%PDF-1.4 nothing", "application/pdf")})
    assert broken.status_code == 422
    from app.services.finance_items import pdf_pages

    pages = pdf_pages(paper)
    assert len(pages) == 2 and "30 days" in pages[0] and "15 days" in pages[1]


# ------------------------------------------------------------------------------- users-07: the number on a staff account --
def _staff(client, name: str, role: str) -> dict:
    return client.post("/admin/cc/staff", headers=BOSS, json={"name": name, "role": role}).json()


def _rights(client, staff_id: int) -> tuple:
    row = next(s for s in client.get("/admin/cc/staff", headers=BOSS).json()["items"] if s["id"] == staff_id)
    return sorted(row["permissions"]), row["role"], row["active"], bool(row.get("app_user_id") or row.get("linked"))


def test_a_refused_number_changes_no_right(server):
    client, _ = server
    money, helper = _staff(client, "Money", "operations_manager"), _staff(client, "Helper", "customer_support")
    assert "id" in money and "id" in helper, money
    before = _rights(client, money["id"])
    taken = client.patch(f"/admin/cc/staff/{helper['id']}", headers=BOSS, json={"phone": "9848012345"})
    assert taken.status_code == 200, taken.text
    for phone, code in (("919848012345", 409), ("+91 98480 12345", 409), ("09848012345", 409), ("12", 422)):
        got = client.patch(f"/admin/cc/staff/{money['id']}", headers=BOSS,
                           json={"phone": phone, "revoke": [before[0][0]], "reason": "test"})
        assert got.status_code == code, (phone, got.text)
        assert _rights(client, money["id"]) == before, phone
    good = client.patch(f"/admin/cc/staff/{money['id']}", headers=BOSS, json={"phone": "919848099999", "revoke": [before[0][0]]})
    assert good.status_code == 200 and before[0][0] not in good.json()["permissions"]
    done = [row["action"] for row in client.get("/admin/cc/audit", headers=BOSS, params={"limit": 50}).json()["items"]]
    assert done.count("staff_phone_linked") == 2 and "staff_updated" in done


# ------------------------------------------------------------------------------- users-02: my data, my orders --
def test_my_data_never_tells_the_note_about_my_complaints(server):
    from app.services import fair_deal

    client, container = server
    with sqlite3.connect(container.settings.database_path) as conn:
        for line in fair_deal.SCHEMA:
            conn.execute(line)
        conn.execute("INSERT INTO pos_fair_clears (user_id, kind, at, by_staff) VALUES (?, 'cold', 'now', 'staff-7')", (OWNER,))
    got = client.get("/api/me/export", headers=signed(container, OWNER))
    assert got.status_code == 200 and "pos_fair_clears" not in got.json()["data"] and "staff-7" not in got.text


def test_the_download_and_orders_have_an_end(server):
    client, container = server
    codes = [client.get("/api/me/export", headers=signed(container, OWNER)).status_code for _ in range(11)]
    assert codes == [200] * 10 + [429]
    assert client.get("/api/me/export", headers=signed(container, OTHER)).status_code == 200, "somebody else is not stopped"
    item = client.post("/api/products/mine", headers=signed(container, THIRD), json={
        "seller_user_id": THIRD, "subject": "AC installation service", "price": 1500, "unit": "per visit"}).json()["id"]

    def order(who: str) -> int:
        return client.post("/api/orders", headers=signed(container, who), json={"buyer_user_id": who, "product_id": item, "quantity": 1}).status_code

    assert [order(OWNER) for _ in range(21)] == [200] * 20 + [429] and order(OTHER) == 200


# ------------------------------------------------------------------------------- barcodes: whose MRP is a price --
def test_one_shop_sets_no_price_for_another(server):
    from app.services.product_master import ProductMaster

    client, container = server
    code = "8901058000290"

    def shop(owner: str, name: str, mrp: str) -> str:
        head = signed(container, owner)
        biz = client.post("/api/pos/businesses", headers=head, json={"name": f"Shop {owner[-2:]}", "state_code": "37", "template": "kirana"}).json()["id"]
        pid = client.post(f"/api/pos/businesses/{biz}/products", headers=head,
                          json={"name": name, "unit": "pcs", "price_paise": 1000, "barcode": code}).json()["id"]
        with sqlite3.connect(container.settings.database_path) as conn:
            conn.execute("UPDATE pos_products SET attributes = ? WHERE id = ?", (json.dumps({"brand": "Parle", "mrp": mrp}), pid))
        return biz

    first = shop(OWNER, "Parle Biscuit 100g", "999")
    shop(OWNER, "Parle Biscuit 100g", "999")  # a second shop of the same owner is not a second word
    head = signed(container, OWNER)
    scan = lambda: client.get(f"/api/pos/businesses/{first}/barcode-lookup", headers=head, params={"barcode": code}).json()["item"]  # noqa: E731
    master = ProductMaster(container.settings.database_path)
    asks = [{"name": "Parle Biscuit", "price_paise": 0, "needs_price": True}, {"name": "x", "barcode": code, "price_paise": 0, "needs_price": True}]
    assert scan()["name"] == "Parle Biscuit 100g" and scan()["mrp_paise"] is None
    for item in master.enrich(asks, business_id="elsewhere"):
        assert item["needs_price"] and not item["price_paise"] and item["barcode"] == code, "the shop is asked for the price"
    shop(OTHER, "Parle Biscuit 100g", "10")
    assert scan()["mrp_paise"] is None, "two owners who say different numbers agree on nothing"
    shop(THIRD, "Parle-G 100g", "10")
    assert scan()["mrp_paise"] == 1000 and scan()["name"] == "Parle Biscuit 100g"
    for item in master.enrich(asks, business_id="elsewhere"):
        assert item["price_paise"] == 1000 and item["price_from"] == "mrp"


def test_by_name_the_packet_more_owners_know_wins(tmp_path):
    from app.services.pos_store import PosStore
    from app.services.product_master import ProductMaster

    store = PosStore(str(tmp_path / "pos.db"))
    rows = [(OWNER, "Maggi 70 g", "8901058000001", ""), (OTHER, "Maggi 70 g", "8901058000001", ""), (THIRD, "Maggi 70 g", "8901058999999", "77")]
    for n, (owner, name, code, mrp) in enumerate(rows):
        biz = store.create_business(owner, {"name": f"S{n}", "state_code": "37"})["id"]
        pid = store.add_product(biz, owner, {"name": name, "unit": "pcs", "price_paise": 1400, "barcode": code})["id"]
        with store._connect() as conn:
            conn.execute("UPDATE pos_products SET attributes = ? WHERE id = ?", (json.dumps({"mrp": mrp} if mrp else {}), pid))
            if mrp:
                conn.execute("INSERT INTO pos_product_photos (business_id, product_id, image, mime, updated_at) VALUES (?, ?, x'00', 'image/jpeg', 'n')", (biz, pid))
    assert ProductMaster(store.db_path).match("maggi")["barcode"] == "8901058000001"


# ------------------------------------------------------------------------------- OR-7: the website without its key --
def test_the_owner_hears_that_the_website_lacks_the_shared_key(server, monkeypatch):
    client, container = server
    monkeypatch.setenv("ASKODOX_PROXY_KEY", "the-shared-key")

    def visit(key) -> None:
        for n in range(rate_limit.NOT_BELIEVED + 1):
            client.post("/api/in-app/voice/speak", json={"text": "x", "engine": "sarvam"},
                        headers=[(b"X-ASKODOX-Client-IP", f"49.37.77.{n}".encode()), (b"X-ASKODOX-Proxy-Key", key if isinstance(key, bytes) else key.encode())])

    visit("the-shared-key")
    assert rate_limit.site_key() is None and ops_alerts.check_site_key(rate_limit.site_key())[0] == []
    visit("")
    assert rate_limit.site_key() is None, "the website is believed: a stranger who writes that line himself makes no alert"
    rate_limit.reset_for_tests()
    visit("")
    seen = []
    container.periodic_jobs = None
    store = type("Store", (), {"clock": staticmethod(lambda: 1_800_000_000.0),
                               "look": staticmethod(lambda name, fn: seen.append((name, fn())))})()
    ops_alerts.look_at_machine(container, store)
    found = dict(seen)["site_key"][0]
    assert [f.key for f in found] == ["site_key"] and "website లో అది లేదు" in found[0].todo
    assert "49.37.77" not in json.dumps(shared_memory.shared().items("site_key")), "no address is kept"
    rate_limit.reset_for_tests()
    visit("కాదు".encode())
    assert "వేరువేరుగా" in ops_alerts.check_site_key(rate_limit.site_key())[0][0].todo
    monkeypatch.delenv("ASKODOX_PROXY_KEY")
    rate_limit.reset_for_tests()
    visit("the-shared-key")
    assert "server లో అది లేదు" in ops_alerts.check_site_key(rate_limit.site_key())[0][0].todo


# ------------------------------------------------------------------------------- reading a photo: by the person --
def test_a_bad_or_old_sign_in_is_a_guest_when_a_photo_is_read(server, monkeypatch):
    client, container = server
    container.universal_image_service = type("Eyes", (), {"analyze": lambda self, **kw: {"summary": "a cup"}})()
    _cap(monkeypatch, "read", guest_minute=2)
    body = {"file_base64": base64.b64encode(_big("JPEG", (40, 40))).decode(), "filename": "a.jpg", "mime_type": "image/jpeg"}

    def read(**head: str) -> int:
        return client.post("/api/attachments/analyze", json=body, headers=head).status_code

    old = issue_token(OWNER, container.settings.session_token_secret, issued_at=1_500_000_000)
    assert [read(Authorization="Bearer broken"), read(Authorization=f"Bearer {old}"), read()] == [200, 200, 429]
    assert [read(**signed(container, OWNER)) for _ in range(4)] == [200] * 4, "a person is not stopped by what the address used"

    def as_file(**head: str) -> int:  # the same photo sent as it is: one count with the other door, not a way round it
        return client.post("/api/attachments/analyze/file", headers=head, files={"file": ("a.jpg", _big("JPEG", (40, 40)), "image/jpeg")},
                           data={"filename": "a.jpg", "mime_type": "image/jpeg"}).status_code

    assert as_file() == 429 and as_file(Authorization="Bearer broken") == 429 and as_file(**signed(container, OWNER)) == 200


# ------------------------------------------------------------------------------- partner reports twice at once --
def test_two_identical_partner_reports_at_the_same_instant_are_one(server, tmp_path):
    client, container = server
    key = SecretBox.generate_key()
    repo = container.partner_revenue_repository = PartnerRevenueRepository(str(tmp_path / "partners.db"), secret_box=SecretBox(key), click_key="k")
    partner = client.post("/admin/cc/partners", headers=BOSS, json={
        "name": "Example Mart", "categories": ["tv"], "countries": ["IN"], "signup_url": "https://mart.example/a", "tracking_id": "a-21",
        "deep_link_template": "https://mart.example/s?k={query}&tag={tracking_id}", "sub_id_param": "subid", "commission": {"percent": 4}, "active": True}).json()
    partner = partner.get("partner", partner)
    made = client.post(f"/admin/cc/partners/{partner['id']}/postback-token", headers=BOSS).json()
    token = made["postback_url"].split("token=")[1].split("&")[0]
    url = made["postback_url"].split("?")[0]
    url = url[url.index("/api/"):]

    class Late:
        """The moment between "is it there?" and "put it there", a little longer, as on a busy server."""
        def __init__(self, conn):
            self.conn = conn

        def execute(self, sql, *a):
            out = self.conn.execute(sql, *a)
            if sql.startswith("SELECT * FROM partner_conversions WHERE partner_id"):
                row = out.fetchone()
                threading.Event().wait(0.05)
                return type("Rows", (), {"fetchone": lambda self: row})()
            return out

        def __enter__(self):
            self.conn.__enter__()
            return self

        def __exit__(self, *a):
            return self.conn.__exit__(*a)

        def __getattr__(self, name):
            return getattr(self.conn, name)

    connect = repo._connect
    repo._connect = lambda: Late(connect())
    codes: list[int] = []
    start = threading.Barrier(4)

    def report() -> None:
        start.wait()
        codes.append(client.get(url, params={"token": token, "order_id": "o-1", "event": "order", "order_value": "1000", "status": "pending"}).status_code)

    crowd = [threading.Thread(target=report) for _ in range(4)]
    [t.start() for t in crowd], [t.join() for t in crowd]
    assert codes == [200] * 4
    with connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM partner_conversions").fetchone()[0] == 1
        assert conn.execute("SELECT COUNT(*) FROM partner_conversion_events").fetchone()[0] == 1, "told once"


# ------------------------------------------------------------------------------- a review staff took away --
@pytest.fixture()
def reviewed(server):
    """A shop, its customer, a helper of ours at his desk."""
    client, container = server
    owner, customer = signed(container, OWNER), signed(container, OTHER)
    biz = client.post("/api/pos/businesses", headers=owner, json={"name": "Review Shop", "state_code": "37", "template": "kirana"}).json()["id"]
    base = f"/api/pos/businesses/{biz}"
    item = client.post(f"{base}/products", headers=owner, json={"name": "Rice", "unit": "pcs", "price_paise": 10000}).json()["id"]
    ravi = client.post(f"{base}/customers", headers=owner, json={"name": "Ravi", "phone": OTHER[-10:]}).json()["id"]
    assert client.post(f"{base}/invoices", headers=owner, json={"client_txn_id": "audit-doors-1", "customer_id": ravi, "payments": [],
                                                               "lines": [{"product_id": item, "qty_milli": 1000}]}).status_code == 200
    helper = client.post("/admin/cc/staff", headers=BOSS, json={"name": "Helper", "role": "customer_support"}).json()
    client.patch(f"/admin/cc/staff/{helper['id']}", headers=BOSS, json={"phone": "919100000099"})
    desk = {"X-ASKODOX-Staff-Session": client.post("/api/staff/session", headers=signed(container, "app-phone-9100000099")).json()["session"]}
    client.get(f"/api/pos/shops/{biz}/page", headers=customer)  # the desk is made on its first use
    ratings = container.pos_frontdesk.ratings
    ratings.clock = lambda now=[datetime.now(timezone.utc)]: now.append(now[-1] + timedelta(seconds=1)) or now[-1]

    class World:
        def write(self, text: str) -> dict:
            got = client.post(f"/api/pos/shops/{biz}/review", headers=customer, json={"stars": 1, "text": text})
            assert got.status_code == 200, got.text
            return got.json()

        def take_back(self) -> dict:
            return client.delete(f"/api/pos/shops/{biz}/review", headers=customer).json()

        def reported(self, rid: str) -> None:
            for n in range(3):
                client.post(f"/api/pos/shops/reviews/{rid}/report", headers=signed(container, f"app-phone-92000000{n:02d}"))

        def page(self, who: str = THIRD) -> list:
            return client.get(f"/api/pos/shops/{biz}/page", headers=signed(container, who)).json()["reviews"]

        def tasks(self) -> list:
            return client.get("/admin/cc/workspace/tasks", headers=desk).json()["items"]

        def says(self, keep: bool, task: dict, at: str | None = None) -> int:
            return client.post(f"/admin/cc/workspace/shop-reviews/{task['id']}", headers=desk, json={
                "keep": keep, "at": task["data"]["evidence"]["at"] if at is None else at}).status_code

        def removed(self) -> str:
            rid = self.write("Rude words")["id"]
            self.reported(rid)
            assert self.says(False, self.tasks()[0]) == 200 and self.page() == [] and self.tasks() == []
            return rid

        def summary(self) -> int:
            return client.get(f"/api/pos/shops/{biz}/page", headers=signed(container, THIRD)).json()["rating"]["count"]

    return World()


def test_a_removed_review_that_is_changed_waits_for_our_person(reviewed):
    rid = reviewed.removed()
    assert reviewed.write("The rice was short by 200 g")["waits"] is True
    assert reviewed.page() == [] and reviewed.summary() == 0, "hidden until our person has answered"
    mine = reviewed.page(OTHER)[0]
    assert mine["mine"] and mine["waits"] and not mine["removed"], "the writer is told that only he sees it"
    waiting = reviewed.tasks()
    assert [t["data"]["evidence"]["review_id"] for t in waiting] == [rid] and "short by 200 g" in waiting[0]["data"]["why"]
    assert OTHER[-10:] not in str(waiting), "never who wrote it"
    reviewed.write("The rice was short by 300 g")  # changed again before anybody looked: one task, with the new words
    now = reviewed.tasks()
    assert len(now) == 1 and "300 g" in now[0]["data"]["why"]
    assert reviewed.says(True, now[0], at=waiting[0]["data"]["evidence"]["at"]) == 409, "words he has not read are not let through"
    assert reviewed.page() == [] and reviewed.says(True, now[0]) == 200
    assert [r["text"] for r in reviewed.page()] == ["The rice was short by 300 g"] and reviewed.summary() == 1
    assert reviewed.write("All fine now")["waits"] is False and len(reviewed.page()) == 1, "let through once: an ordinary review again"
    assert reviewed.tasks() == []


def test_deleting_a_removed_review_and_writing_a_new_one_is_no_way_round(reviewed):
    reviewed.removed()
    assert reviewed.take_back() == {"deleted": True} and reviewed.take_back() == {"deleted": False}
    assert reviewed.page(OTHER) == [], "nothing of it is left for the writer either"
    again = reviewed.write("Rude words, once more")
    assert again["waits"] is True and reviewed.page() == [] and len(reviewed.tasks()) == 1
    assert reviewed.says(False, reviewed.tasks()[0]) == 200 and reviewed.page() == []
    assert reviewed.page(OTHER)[0]["removed"] is True


def test_our_people_hear_of_every_round_of_one_review(reviewed, monkeypatch):
    """One push per key and person is ever sent (push_service.push_sent): the second round had the key of the first."""
    from app.services import call_back
    from app.services.push_service import PushService

    keys: list = []
    monkeypatch.setattr(call_back, "people", lambda container: ["app-phone-9100000099"])
    monkeypatch.setattr(PushService, "notify_async", lambda self, who, **said: keys.append((who, said["event_key"])))
    reviewed.removed()
    reviewed.write("The rice was short")
    ours = [k for k in keys if k[1].startswith("shop_review:")]
    assert len(ours) == 2 and len(set(ours)) == 2


def test_an_ordinary_review_is_deleted_and_written_as_always(reviewed):
    first = reviewed.write("Good")
    assert first["waits"] is False and reviewed.take_back() == {"deleted": True}
    assert reviewed.write("Very good")["waits"] is False
    assert [r["text"] for r in reviewed.page()] == ["Very good"] and reviewed.tasks() == []
