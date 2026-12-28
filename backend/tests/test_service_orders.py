"""Marketplace wave 2 A1 (owner 2026-12-11): service orders from the app on the job card -- ask with a photo, the shop
quotes, the customer says yes / no / stop, pickup -> work -> before / after photos -> drop -> delivered, warranty
reminder; laundry count from a photo is only a guess the shop confirms; measurements are the customer's own."""

import base64
import io
from datetime import datetime, timezone

import pytest
from PIL import Image

from app.services.due_reminders import DueReminders
from app.services.pos_store import PosError, PosStore
from app.services.service_orders import KINDS, ServiceOrders
from app.services.pos_work import PosJobs

OWNER = "app-phone-9400000701"
CUSTOMER = "app-phone-9400000702"
STRANGER = "app-phone-9400000703"
T0 = datetime(2026, 12, 11, 4, 30, tzinfo=timezone.utc)


def _photo(color=(200, 30, 30)) -> str:
    out = io.BytesIO()
    Image.new("RGB", (64, 48), color).save(out, "PNG")
    return base64.b64encode(out.getvalue()).decode()


class FakeEyes:
    anthropic_api_key = "x"

    def __init__(self, answer):
        self.answer = answer
        self.calls = 0

    def _analyze_claude_many(self, prompt, photos):
        self.calls += 1
        return self.answer


@pytest.fixture()
def env(tmp_path):
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    pushes = []
    notify = lambda u, t, b, r, k: pushes.append((u, t, b, r, k))  # noqa: E731
    shop = store.create_business(OWNER, {"name": "Lakshmi Laundry & Repairs", "state_code": "37"})["id"]
    eyes = FakeEyes({"count": 7, "seen_te": "7 బట్టలు", "seen_en": "7 clothes"})
    orders = ServiceOrders(store, notify=notify, clock=lambda: now[0], image_service=eyes)
    jobs = PosJobs(store, notify=notify, clock=lambda: now[0])
    return store, orders, jobs, shop, pushes, now, eyes


def test_every_kind_of_work_shop_is_covered():
    for key in ("laundry", "ironing", "tailoring", "printing", "repair_phone", "repair_tv", "repair_ac",
                "repair_appliance", "vehicle_service", "other_service"):
        assert key in KINDS and KINDS[key][1]


def test_repair_ask_quote_yes_pickup_photos_drop_delivered_warranty(env):
    store, orders, jobs, shop, pushes, now, _ = env
    asked = orders.ask(CUSTOMER, shop, {"kind": "repair_phone", "item": "Redmi Note 9", "details": "screen cracked",
                                        "photos": [_photo()], "pickup": True, "pickup_addr": "4-12 Gandhi Road",
                                        "pickup_when": "evening", "client_txn_id": "t1"})
    assert asked["status"] == "asked" and asked["kind"] == "repair_phone" and asked["photos"][0]["stage"] == "ask"
    assert "pickup_addr" not in asked  # the customer's own view does not echo the address back
    assert pushes[-1][0] == OWNER and pushes[-1][3] == f"/biz/{shop}/jobs"
    again = orders.ask(CUSTOMER, shop, {"kind": "repair_phone", "item": "Redmi Note 9", "client_txn_id": "t1"})
    assert again["id"] == asked["id"]  # a double tap makes one ask
    with pytest.raises(PosError):
        orders.quote(shop, STRANGER, asked["id"], {"estimate_paise": 150000})  # only the shop quotes
    quoted = orders.quote(shop, OWNER, asked["id"], {"estimate_paise": 150000, "note": "original screen",
                                                     "warranty_days": 90, "ready_by": "2026-12-13"})
    assert quoted["status"] == "quoted" and quoted["pickup_addr"] == "4-12 Gandhi Road"
    told = pushes[-1]
    assert told[0] == CUSTOMER and "₹1500" in told[2] and "అవును / సరిచెయ్యి / కాదు" in told[2]
    stopped = orders.answer(CUSTOMER, asked["id"], "stop")
    assert stopped["status"] == "quoted"  # stop changes nothing
    with pytest.raises(PosError):
        orders.answer(STRANGER, asked["id"], "yes")
    yes = orders.answer(CUSTOMER, asked["id"], "yes")
    assert yes["status"] == "pickup" and pushes[-1][0] == OWNER
    with pytest.raises(PosError):
        orders.cancel_mine(CUSTOMER, "job_nope")
    for step in ("received", "working"):
        jobs.update(shop, OWNER, asked["id"], {"status": step})
    orders.add_photo(shop, OWNER, asked["id"], "before", _photo((10, 10, 10)))
    orders.add_photo(shop, OWNER, asked["id"], "after", _photo((10, 200, 10)))
    jobs.update(shop, OWNER, asked["id"], {"status": "ready"})
    jobs.update(shop, OWNER, asked["id"], {"status": "drop"})
    assert pushes[-1][0] == CUSTOMER and pushes[-1][4] == f"job-drop:{asked['id']}"
    jobs.update(shop, OWNER, asked["id"], {"status": "delivered"})
    mine = orders.mine(CUSTOMER)[0]
    assert mine["status"] == "delivered" and mine["proof"] == {"before": True, "after": True}
    reminders = DueReminders(store.db_path).mine(CUSTOMER)
    assert len(reminders) == 1 and reminders[0]["due_on"] == "2027-03-11" and "వారంటీ" in reminders[0]["title"]
    # photos: the customer sees their own job's photos; nobody else does
    pid = mine["photos"][0]["id"]
    assert orders.photo(pid, user=CUSTOMER)[1] == "image/jpeg"
    with pytest.raises(PosError):
        orders.photo(pid, user=STRANGER)


def test_no_declines_and_cancel_before_the_shop_has_it(env):
    _, orders, jobs, shop, _, _, _ = env
    first = orders.ask(CUSTOMER, shop, {"kind": "ironing", "item": "10 shirts"})
    orders.quote(shop, OWNER, first["id"], {"estimate_paise": 10000})
    assert orders.answer(CUSTOMER, first["id"], "no")["status"] == "declined"
    with pytest.raises(PosError):
        orders.answer(CUSTOMER, first["id"], "yes")  # nothing waiting any more
    second = orders.ask(CUSTOMER, shop, {"kind": "ironing", "item": "5 sarees"})
    assert orders.cancel_mine(CUSTOMER, second["id"])["status"] == "cancelled"
    third = orders.ask(CUSTOMER, shop, {"kind": "ironing", "item": "3 pants"})
    orders.quote(shop, OWNER, third["id"], {"estimate_paise": 3000})
    orders.answer(CUSTOMER, third["id"], "yes")
    jobs.update(shop, OWNER, third["id"], {"status": "received"})
    with pytest.raises(PosError):
        orders.cancel_mine(CUSTOMER, third["id"])  # the shop has it now


def test_laundry_count_is_a_guess_the_shop_confirms(env):
    _, orders, jobs, shop, _, _, eyes = env
    job = orders.ask(CUSTOMER, shop, {"kind": "laundry", "item": "wash and fold"})
    orders.quote(shop, OWNER, job["id"], {"estimate_paise": 20000})
    orders.answer(CUSTOMER, job["id"], "yes")
    jobs.update(shop, OWNER, job["id"], {"status": "received"})
    seen = orders.add_photo(shop, OWNER, job["id"], "before", _photo())
    assert seen["count_guess"] == 7 and "సరేనా? అవును / కాదు" in seen["reply"] and eyes.calls == 1
    assert orders.shop_job(shop, OWNER, job["id"])["item_count"] == 0  # nothing saved until the shop says so
    assert orders.set_count(shop, OWNER, job["id"], 8)["item_count"] == 8
    eyes.answer = {"count": None}
    unsure = orders.add_photo(shop, OWNER, job["id"], "before", _photo())
    assert unsure["count_guess"] is None and "టైప్" in unsure["reply"]


def test_printing_needs_the_file_and_keeps_it(env):
    _, orders, _, shop, _, _, _ = env
    with pytest.raises(PosError):
        orders.ask(CUSTOMER, shop, {"kind": "printing", "item": "20 pages"})
    pdf = base64.b64encode(b"%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF").decode()
    job = orders.ask(CUSTOMER, shop, {"kind": "printing", "item": "20 pages b/w", "file": pdf, "file_name": "notes.pdf"})
    assert job["photos"][0]["stage"] == "file" and job["photos"][0]["mime"] == "application/pdf"
    with pytest.raises(PosError):
        orders.ask(CUSTOMER, shop, {"kind": "printing", "item": "x", "file": base64.b64encode(b"hello").decode()})


def test_tailoring_measurements_are_the_customers_own_and_erasable(env):
    store, orders, _, shop, _, _, _ = env
    saved = orders.save_measurement(CUSTOMER, {"label": "My blouse", "unit": "in",
                                               "values": {"chest": 34, "waist": 28, "bad": "x", "huge": 900}})
    assert saved["values"] == {"chest": 34.0, "waist": 28.0}
    assert orders.measurements(STRANGER) == []
    with pytest.raises(PosError):
        orders.ask(STRANGER, shop, {"kind": "tailoring", "item": "blouse", "measurement_id": saved["id"]})
    job = orders.ask(CUSTOMER, shop, {"kind": "tailoring", "item": "blouse stitching", "measurement_id": saved["id"],
                                      "pickup": True, "pickup_addr": "Flat 2"})
    shop_view = orders.shop_job(shop, OWNER, job["id"])
    assert shop_view["measurements"]["values"]["chest"] == 34.0
    orders.delete_user(CUSTOMER)
    assert orders.measurements(CUSTOMER) == []
    after = orders.shop_job(shop, OWNER, job["id"])
    assert after["measurements"] is None and after["pickup_addr"] == ""


def test_old_photos_are_pruned_after_close(env):
    _, orders, jobs, shop, _, now, _ = env
    job = orders.ask(CUSTOMER, shop, {"kind": "repair_tv", "item": "LG 32", "photos": [_photo()]})
    orders.cancel_mine(CUSTOMER, job["id"])
    assert orders.prune() == 0
    now[0] = datetime(2027, 4, 1, tzinfo=timezone.utc)
    assert orders.prune() == 1


def test_routes_ask_quote_answer_photos_and_measurements():
    """Through the real HTTP routes, both sides; a stranger cannot quote or see the photo."""
    import uuid

    from fastapi.testclient import TestClient

    from app.services.session_tokens import issue_token
    from server import app, container

    client = TestClient(app)
    owner, buyer, other = (f"app-phone-96{uuid.uuid4().int % 10**8:08d}" for _ in range(3))
    head = {u: {"Authorization": f"Bearer {issue_token(u, container.settings.session_token_secret)}"}
            for u in (owner, buyer, other)}
    biz = client.post("/api/pos/businesses", headers=head[owner],
                      json={"name": "TEST Tailor", "state_code": "37"}).json()["id"]
    kinds = client.get("/api/pos/service-kinds", headers=head[buyer]).json()["kinds"]
    assert {k["key"] for k in kinds} >= {"laundry", "tailoring", "printing", "vehicle_service"}
    ms = client.post("/api/pos/me/measurements", headers=head[buyer],
                     json={"label": "Kurta", "values": {"chest": 38}}).json()
    asked = client.post(f"/api/pos/shops/{biz}/service-requests", headers=head[buyer],
                        json={"kind": "tailoring", "item": "kurta stitching", "measurement_id": ms["id"],
                              "photos": [_photo()]})
    assert asked.status_code == 200, asked.text
    job = asked.json()
    assert client.post(f"/api/pos/businesses/{biz}/jobs/{job['id']}/quote", headers=head[other],
                       json={"estimate_paise": 60000}).status_code in (403, 404)
    quoted = client.post(f"/api/pos/businesses/{biz}/jobs/{job['id']}/quote", headers=head[owner],
                         json={"estimate_paise": 60000, "ready_by": "2026-12-20"}).json()
    assert quoted["status"] == "quoted" and quoted["measurements"]["values"]["chest"] == 38.0
    mine = client.get("/api/pos/me/service-orders", headers=head[buyer]).json()["orders"]
    assert mine[0]["reply"].endswith("అవును / సరిచెయ్యి / కాదు")
    yes = client.post(f"/api/pos/me/service-orders/{job['id']}/answer", headers=head[buyer], json={"answer": "yes"})
    assert yes.json()["status"] == "pickup"
    pid = job["photos"][0]["id"]
    assert client.get(f"/api/pos/me/service-photos/{pid}", headers=head[buyer]).json()["mime"] == "image/jpeg"
    assert client.get(f"/api/pos/me/service-photos/{pid}", headers=head[other]).status_code == 404
    assert client.get(f"/api/pos/businesses/{biz}/service-photos/{pid}", headers=head[owner]).status_code == 200
    seen = client.get(f"/api/pos/businesses/{biz}/jobs/{job['id']}", headers=head[owner]).json()
    assert seen["status"] == "pickup"
    assert client.delete(f"/api/pos/me/measurements/{ms['id']}", headers=head[buyer]).json()["deleted"]


def test_the_pickup_place_is_seen_only_on_the_opened_job_and_only_while_somebody_must_come(env):
    store, orders, jobs, shop, pushes, now, eyes = env
    ask = {"kind": "laundry", "item": "6 shirts", "pickup": True, "pickup_addr": "Flat 2, Temple Street"}
    job = orders.ask(CUSTOMER, shop, {**ask, "pickup_lat": 16.36012, "pickup_lng": 80.84034})
    assert "pickup_lat" not in job
    seen = orders.shop_job(shop, OWNER, job["id"])
    assert (seen["pickup_lat"], seen["pickup_lng"]) == (16.36012, 80.84034)
    with pytest.raises(PosError):
        orders.shop_job(shop, STRANGER, job["id"])
    with store._connect() as conn:  # a list every staff member can open never holds the exact homes
        row = conn.execute("SELECT * FROM pos_jobs WHERE id = ?", (job["id"],)).fetchone()
    assert "pickup_lat" not in jobs._view(row) and jobs._view(row)["pickup_addr"].startswith("Flat 2")
    orders.cancel_mine(CUSTOMER, job["id"])
    assert "pickup_lat" not in orders.shop_job(shop, OWNER, job["id"])
    orders.delete_user(CUSTOMER)
    with store._connect() as conn:
        row = conn.execute("SELECT pickup_addr, pickup_lat, pickup_lng FROM pos_jobs").fetchone()
    assert tuple(row) == ("", None, None)


@pytest.mark.parametrize("bad", [{}, {"pickup_lat": 0, "pickup_lng": 0}, {"pickup_lat": 16.3},
                                 {"pickup_lat": 16.3, "pickup_lng": 200}])
def test_a_pickup_without_a_real_pin_has_none(env, bad):
    store, orders, jobs, shop, pushes, now, eyes = env
    job = orders.ask(CUSTOMER, shop, {"kind": "laundry", "item": "6 shirts", "pickup": True, "pickup_addr": "Flat 2", **bad})
    assert "pickup_lat" not in orders.shop_job(shop, OWNER, job["id"])


def test_bringing_it_keeps_no_home(env):
    store, orders, jobs, shop, pushes, now, eyes = env
    orders.ask(CUSTOMER, shop, {"kind": "laundry", "item": "6 shirts", "pickup_lat": 16.3, "pickup_lng": 80.8})
    with store._connect() as conn:
        assert tuple(conn.execute("SELECT pickup_lat, pickup_lng FROM pos_jobs").fetchone()) == (None, None)
