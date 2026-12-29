"""The second reading of the full audit (2026-12-28), one yes tapped again after a lost answer: "+10%" made +21%, one patient had two
tokens, one enquiry was there twice and two delivery people were called for one parcel."""
import uuid

import pytest
from fastapi.testclient import TestClient

from app.services.session_tokens import issue_token


@pytest.fixture(scope="module")
def shop():
    from server import app, container

    client = TestClient(app)

    class Shop:
        def __init__(self):
            self.user = "app-phone-919" + str(uuid.uuid4().int)[:9]
            self.head = {"Authorization": f"Bearer {issue_token(self.user, container.settings.session_token_secret)}"}
            made = client.post("/api/pos/businesses", headers=self.head, json={
                "name": "Audit shop", "registration_type": "unregistered", "state_code": "37", "template": "kirana"})
            assert made.status_code == 200, made.text
            self.id = made.json()["id"]

        def go(self, method, path, body=None, ok=200, full=False):
            out = client.request(method, path if full else f"/api/pos/businesses/{self.id}{path}", headers=self.head, json=body)
            assert out.status_code == ok, out.text
            return out.json()

    return Shop


def _txn():
    return "pos-" + uuid.uuid4().hex[:16]


def _prices(s):
    return {p["name"]: p["price_paise"] for p in s.go("GET", "/products")["products"]}


def test_ten_percent_up_is_ten_percent_up(shop):
    s = shop()
    for name, price in (("Tea", 10000), ("Coffee", 20000)):
        s.go("POST", "/products", {"name": name, "unit": "pcs", "price_paise": price})
    how = {"scope": "all", "mode": "up_percent", "value": 10, "round_paise": 0}
    seen = s.go("POST", "/prices/bulk", {**how, "apply": False})
    shown = {i["id"]: i["old_paise"] for i in seen["items"]}
    yes = {**how, "apply": True, "shown": shown, "client_txn_id": _txn()}
    first = s.go("POST", "/prices/bulk", yes)
    again = s.go("POST", "/prices/bulk", yes)
    assert _prices(s) == {"Tea": 11000, "Coffee": 22000}
    assert again["changed"] == first["changed"] == 2 and sorted(again["product_ids"]) == sorted(first["product_ids"])
    assert {i["name"]: i["new_paise"] for i in again["items"]} == {"Tea": 11000, "Coffee": 22000}
    # Another id (the page was opened again) over the old list: refused with plain words, nothing changed.
    no = s.go("POST", "/prices/bulk", {**yes, "client_txn_id": _txn()}, ok=409)["detail"]
    assert no["code"] == "prices_changed" and "Nothing was changed" in no["message"] and "మార్చలేదు" in no["message_te"]
    assert _prices(s) == {"Tea": 11000, "Coffee": 22000}
    # An item that was not in the list the person saw is not changed behind their back either.
    s.go("POST", "/products", {"name": "Milk", "unit": "pcs", "price_paise": 3000})
    now = {i["id"]: i["old_paise"] for i in s.go("POST", "/prices/bulk", {**how, "apply": False})["items"] if i["name"] != "Milk"}
    s.go("POST", "/prices/bulk", {**how, "apply": True, "shown": now, "client_txn_id": _txn()}, ok=409)
    # A phone of before sends neither: as before.
    assert s.go("POST", "/prices/bulk", {**how, "apply": True})["changed"] == 3
    assert _prices(s) == {"Tea": 12100, "Coffee": 24200, "Milk": 3300}


def test_one_patient_has_one_token(shop):
    s = shop()
    doctor = s.go("POST", "/op/doctors", {"name": "Dr Rao", "department": "general_medicine", "fee_paise": 30000})
    doctor_id = doctor.get("id") or s.go("GET", "/op/doctors")["doctors"][0]["id"]
    body = {"doctor_id": doctor_id, "name": "Ravi", "complaint": "fever", "client_txn_id": _txn()}
    first = s.go("POST", "/op/tokens", body)
    assert s.go("POST", "/op/tokens", body) == first
    assert s.go("POST", "/op/tokens", {**body, "client_txn_id": _txn()})["number"] == first["number"] + 1, "the next patient"
    assert s.go("POST", "/op/tokens", {k: v for k, v in body.items() if k != "client_txn_id"})["number"] == first["number"] + 2
    # The patient's own phone: the same tap gives the token, not "you already have one".
    patient = shop()
    mine = {"doctor_id": doctor_id, "name": "Sita", "complaint": "cold", "client_txn_id": _txn()}
    one = patient.go("POST", f"/api/hospital/{s.id}/op/token", mine, full=True)
    assert patient.go("POST", f"/api/hospital/{s.id}/op/token", mine, full=True) == one
    patient.go("POST", f"/api/hospital/{s.id}/op/token", {**mine, "client_txn_id": _txn()}, ok=409, full=True)
    # Somebody else with that id never sees her token.
    shop().go("POST", f"/api/hospital/{s.id}/op/token", mine, ok=409, full=True)


def test_one_enquiry_one_reminder_one_complaint(shop):
    s = shop()
    lead = {"kind": "enquiry", "name": "Lakshmi", "need": "5 kg cake", "followup_at": "2030-01-01T10:00", "client_txn_id": _txn()}
    first = s.go("POST", "/crm/leads", lead)
    assert s.go("POST", "/crm/leads", lead)["id"] == first["id"]
    assert len(s.go("GET", "/crm/leads")["leads"]) == 1
    assert len(s.go("GET", "/crm/followups?when=all")["followups"]) == 1
    assert s.go("POST", "/crm/leads", {**lead, "client_txn_id": _txn()})["id"] != first["id"], "really a second one"
    call = {"due_at": "2030-01-02T10:00", "note": "Call her", "lead_id": first["id"], "client_txn_id": _txn()}
    assert s.go("POST", "/crm/followups", call) == s.go("POST", "/crm/followups", call)
    bad = {"subject": "Cake was late", "name": "Lakshmi", "client_txn_id": _txn()}
    assert s.go("POST", "/crm/complaints", bad)["id"] == s.go("POST", "/crm/complaints", bad)["id"]
    assert len(s.go("GET", "/crm/complaints")["complaints"]) == 1


def test_one_parcel_calls_one_set_of_people(shop):
    from server import container

    s = shop()
    near, far = {"label": "Bazar", "latitude": 16.36, "longitude": 80.85}, {"label": "Station", "latitude": 16.37, "longitude": 80.86}
    body = {"kind": "parcel", "pickup": near, "drop": far, "item": "Papers", "client_txn_id": _txn()}
    first = s.go("POST", "/api/dispatch/request", body, full=True)
    again = s.go("POST", "/api/dispatch/request", body, full=True)
    assert again["job_id"] == first["job_id"] and again["status"] == first["status"]

    def jobs():
        return s.go("GET", "/api/delivery/jobs/mine", full=True)["items"]

    assert len(jobs()) == 1
    # Cancelled meanwhile: the same words again are a new wish, never a cancelled trip shown as an answer.
    s.go("POST", f"/api/dispatch/trips/{first['job_id']}/cancel", {}, full=True)
    third = s.go("POST", "/api/dispatch/request", body, full=True)
    assert third["job_id"] != first["job_id"] and len(jobs()) == 2
    # The rides page's own way in.
    ride = {"kind": "parcel", "pickup": near, "drop": far, "client_txn_id": _txn()}
    assert s.go("POST", "/api/delivery/jobs", ride, full=True)["id"] == s.go("POST", "/api/delivery/jobs", ride, full=True)["id"]
    assert s.go("POST", "/api/delivery/jobs", {k: v for k, v in ride.items() if k != "client_txn_id"}, full=True)["id"] not in {
        first["job_id"], third["job_id"]}, "an older phone: as before"
    # Two taps at the very same instant: one job, and only the first asks people.
    from app.services.delivery_jobs import DeliveryJobs

    store = DeliveryJobs(container.settings.database_path)
    same = dict(requester=s.user, kind="parcel", pickup=near, drop=far, partners=[], matching_enabled=True,
                integration_ready=lambda k: False, client_txn_id=_txn())
    one, two = store.create(**same), store.create(**same)
    assert one["id"] == two["id"] and two.get("again") and not one.get("again")


def test_the_second_tap_asks_nobody_again(monkeypatch, tmp_path):
    """With the matching on and two people free nearby: one parcel asks one person, also when it is sent twice."""
    import dataclasses

    from app.repositories.command_center_repository import CommandCenterRepository
    from app.services.dispatch import Dispatcher
    from server import app, container

    key = "owner-twice-" + uuid.uuid4().hex[:6]
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=key))
    monkeypatch.setattr(container, "command_center_repository", CommandCenterRepository(str(tmp_path / "m.db")), raising=False)
    monkeypatch.setattr(container, "dispatcher", Dispatcher(container.settings.database_path), raising=False)
    container.command_center_repository.set_flag("delivery.matching", True, "test")
    client, admin = TestClient(app), {"X-ASKODOX-Admin-Key": key}

    def person():
        uid = "app-phone-91" + str(uuid.uuid4().int)[:10]
        return {"Authorization": f"Bearer {issue_token(uid, container.settings.session_token_secret)}"}

    lat = round(10 + (uuid.uuid4().int % 6000) / 1000, 4)
    near, far = {"label": "Bazar", "latitude": lat, "longitude": 77.0}, {"label": "Station", "latitude": lat + 0.03, "longitude": 77.03}
    drivers = [person(), person()]
    for i, driver in enumerate(drivers):
        made = client.post("/api/delivery/partners/apply", headers=driver, json={
            "name": f"Ravi {i}", "services": ["parcel"], "vehicle": "two_wheeler", "trip_location_consent": True}).json()
        client.post(f"/admin/cc/platform/r/delivery_partners/{made['id']}/actions/approve", headers=admin, json={})
        client.patch(f"/admin/cc/platform/r/delivery_partners/{made['id']}", headers=admin,
                     json={"data": {"docs_checked": ["driving_licence", "vehicle_rc", "insurance"]}})
        assert client.post("/api/delivery/partners/me/availability", headers=driver,
                           json={"available": True, "latitude": lat, "longitude": 77.0 + i / 100}).status_code == 200
    customer = person()
    body = {"kind": "parcel", "vehicle": "", "pickup": near, "drop": far, "client_txn_id": _txn()}
    first = client.post("/api/dispatch/request", headers=customer, json=body).json()
    assert first["status"] == "PARTNER_SEARCH", first
    again = client.post("/api/dispatch/request", headers=customer, json=body).json()
    assert again["job_id"] == first["job_id"]
    offers = [o for d in drivers for o in client.get("/api/dispatch/me", headers=d).json()["offers"]]
    assert len(offers) == 1, "one parcel, one person asked"
