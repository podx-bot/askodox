"""Owner 2026-12-20 "స్టాఫ్ కాల్ కట్టు": no ASKODOX seller has what a real buyer searched for, Google shows nearby
shops with a phone -> ONE staff task (item + area a day) with up to 3 shops, a Telugu script and one-tap calls; staff
answer "joined?" yes / no; a joined shop gets the buyer's request as a normal lead (design docs/designs/
staff-seller-calls). Never for tests, staff, medicines, rude words; never the buyer's name or number."""
import dataclasses
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.services import staff_calls as sc
from app.services.session_tokens import issue_token

IST = timezone(timedelta(hours=5, minutes=30))
DAY = datetime(2026, 12, 20, 11, 0, tzinfo=IST)
OWNER_KEY = "owner-sc-" + uuid.uuid4().hex[:6]
OWNER = {"X-ASKODOX-Admin-Key": OWNER_KEY}


@pytest.fixture()
def api(monkeypatch, tmp_path):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "sc.db"))
    from app.api.app_factory import create_app
    from app.api.routes.universal_deals import router as deals_router
    from app.repositories.command_center_repository import CommandCenterRepository

    app = create_app()
    app.include_router(deals_router)
    container = app.state.container
    container.settings = dataclasses.replace(container.settings, admin_seed_key=OWNER_KEY)
    container.command_center_repository = CommandCenterRepository(str(tmp_path / "cc.db"))
    container.platform = None
    return TestClient(app), container


def _buyer():
    return "app-phone-93" + str(uuid.uuid4().int)[:8]


def _deal(container, subject="toor dal", user=None, **extra):
    demand = {"user_id": user or _buyer(), "side": "NEED", "status": "ACTIVE", "subject": subject, "domain": "GROCERY",
              "location_text": "Vuyyuru, Andhra Pradesh", "latitude": 16.36, "longitude": 80.84, "source": "app",
              **extra}
    deal_id = container.universal_demand_repository.create(demand)
    return container.universal_demand_repository.get(deal_id) or {**demand, "id": deal_id}


def _shop(n, km, phone="098480 1234{}"):
    return {"id": f"external-ChIJplace{n}", "title": f"Shop {n}", "subtitle": f"Road {n}, Vuyyuru",
            "source": "external", "match_source": "external", "segment": "nearby_external", "distance_km": km,
            "phone": phone.format(n) if phone else None, "destination_url": f"https://maps.google.com/?cid={n}"}


ROWS = [_shop(1, 2.5), _shop(2, 0.8), _shop(3, 1.2), _shop(4, 3.0), _shop(5, 0.5, phone=""),
        {**_shop(6, 0.1), "id": "external-7"}]  # no phone / no Google id: never called


def test_one_task_with_the_three_nearest_shops_and_a_script_without_the_buyer(api):
    _, container = api
    deal = _deal(container)
    task = sc.maybe_queue(container, deal, ROWS, now=DAY, push=False)
    assert task is not None
    data = task["data"]
    assert data["kind"] == "seller_call" and data["assignee_role"]
    shops = data["evidence"]["shops"]
    assert [s["name"] for s in shops] == ["Shop 2", "Shop 3", "Shop 1"]
    script = data["evidence"]["script"]
    assert "toor dal" in script and "Vuyyuru" in script and "Google" in script and "మళ్ళీ కాల్ చేయము" in script
    assert deal["user_id"] not in str(data) and deal["user_id"].removeprefix("app-phone-") not in str(data)
    # The same item + area the same day: no second task; those shops are not put in another task meanwhile.
    assert sc.maybe_queue(container, _deal(container), ROWS, now=DAY, push=False) is None


def test_no_task_when_our_seller_shows_or_for_tests_medicines_rude_words(api):
    _, container = api
    ours = [{"id": "77", "match_source": "registered", "segment": "registered"}]
    assert sc.maybe_queue(container, _deal(container, "rice"), ROWS + ours, now=DAY, push=False) is None
    assert sc.maybe_queue(container, _deal(container, "sugar", source="test:run"), ROWS, now=DAY, push=False) is None
    assert sc.maybe_queue(container, _deal(container, "Dolo 650 tablet"), ROWS, now=DAY, push=False) is None
    assert sc.maybe_queue(container, _deal(container, "ghee", user="guest"), ROWS, now=DAY, push=False) is None
    assert sc.maybe_queue(container, _deal(container, "salt"), [ROWS[4], ROWS[5]], now=DAY, push=False) is None


def test_staff_and_testers_never_send_staff_to_real_shops(api):
    client, container = api
    r = client.post("/admin/cc/staff", headers=OWNER, json={"name": "Tester", "role": "qa_staff"})
    staff = r.json()
    client.patch(f"/admin/cc/staff/{staff['id']}", headers=OWNER, json={"phone": "919800000001"})
    assert sc.maybe_queue(container, _deal(container, "jaggery", user="app-phone-919800000001"), ROWS, now=DAY,
                          push=False) is None


def test_buyer_daily_cap_and_shop_cooldowns(api):
    _, container = api
    buyer = _buyer()
    made = [sc.maybe_queue(container, _deal(container, f"item {i}", user=buyer), [_shop(10 + i, 1.0)], now=DAY,
                           push=False) for i in range(5)]
    assert sum(1 for t in made if t) == sc.BUYER_TASKS_A_DAY
    # A shop that said no is never called again by this path; no answer = again after a day, three tries.
    db = container.database
    sc._ensure(db)
    db.execute("INSERT OR REPLACE INTO staff_call_shops (place_id, tries, outcome, outcome_at) VALUES (?,?,?,?)",
               ("ChIJplace20", 1, "not_interested", DAY.isoformat()))
    db.execute("INSERT OR REPLACE INTO staff_call_shops (place_id, tries, outcome, outcome_at) VALUES (?,?,?,?)",
               ("ChIJplace21", 1, "no_answer", (DAY - timedelta(days=2)).isoformat()))
    db.execute("INSERT OR REPLACE INTO staff_call_shops (place_id, tries, outcome, outcome_at) VALUES (?,?,?,?)",
               ("ChIJplace22", 3, "no_answer", (DAY - timedelta(days=2)).isoformat()))
    task = sc.maybe_queue(container, _deal(container, "palm jaggery"), [_shop(20, 1), _shop(21, 2), _shop(22, 3)],
                          now=DAY, push=False)
    assert [s["place_id"] for s in task["data"]["evidence"]["shops"]] == ["ChIJplace21"]


def _staff_session(client, container, role="seller_support", phone="919811100001"):
    r = client.post("/admin/cc/staff", headers=OWNER, json={"name": "Caller", "role": role})
    assert r.status_code == 200, r.text
    staff = r.json()
    client.patch(f"/admin/cc/staff/{staff['id']}", headers=OWNER, json={"phone": phone})
    bearer = {"Authorization": "Bearer " + issue_token(f"app-phone-{phone}", container.settings.session_token_secret)}
    session = client.post("/api/staff/session", headers=bearer)
    assert session.status_code == 200, session.text
    return {"X-ASKODOX-Staff-Session": session.json()["session"]}


def test_staff_answers_yes_no_and_a_joined_shop_gets_the_request(api, monkeypatch):
    client, container = api
    h = _staff_session(client, container)
    deal = _deal(container, "groundnut oil")
    task = sc.maybe_queue(container, deal, ROWS, now=DAY, push=False)
    listed = client.get("/admin/cc/workspace/tasks", headers=h).json()["items"]
    mine = next(t for t in listed if t["id"] == task["id"])
    assert mine["answers"] == {}
    shops = [s["place_id"] for s in task["data"]["evidence"]["shops"]]
    accounts = {"9848012342": "app-phone-9848012342"}
    monkeypatch.setattr(sc, "account_for_phone", lambda c, raw: accounts.get(sc._digits(raw), ""))
    url = f"/admin/cc/workspace/calls/{task['id']}/result"
    joined = client.post(url, headers=h, json={"place_id": shops[0], "outcome": "joined"})
    assert joined.status_code == 200, joined.text
    assert joined.json()["lead_sent"] is True
    assert container.universal_notification_repository.was_targeted(deal["id"], "app-phone-9848012342")
    # A shop that is not on ASKODOX yet: kept, and sent by the job once that number signs in.
    pending = client.post(url, headers=h, json={"place_id": shops[1], "outcome": "joined", "phone": "9848012343"})
    assert pending.json()["pending"] is True
    accounts["9848012343"] = "app-phone-9848012343"
    assert sc.tick(container) == 1
    assert container.universal_notification_repository.was_targeted(deal["id"], "app-phone-9848012343")
    assert sc.tick(container) == 0, "sent once"
    assert client.post(url, headers=h, json={"place_id": "ChIJother", "outcome": "no_answer"}).status_code == 404
    last = client.post(url, headers=h, json={"place_id": shops[2], "outcome": "no_answer"}).json()
    assert last["task_done"] is True
    from app.api.routes.platform import platform

    assert platform(container).resources.get("staff_tasks", task["id"])["status"] == "DONE"


def test_someone_without_the_task_cannot_answer(api):
    client, container = api
    h = _staff_session(client, container, role="content_staff", phone="919811100002")
    task = sc.maybe_queue(container, _deal(container, "coconut oil"), ROWS, now=DAY, push=False)
    shop = task["data"]["evidence"]["shops"][0]["place_id"]
    answer = client.post(f"/admin/cc/workspace/calls/{task['id']}/result", headers=h,
                         json={"place_id": shop, "outcome": "joined"})
    assert answer.status_code in (403, 404)


def test_search_queues_the_task_after_the_reply(api, monkeypatch):
    client, container = api
    calls = []
    monkeypatch.setattr(sc, "maybe_queue", lambda c, demand, matches, **k: calls.append(demand["id"]))
    buyer = _buyer()
    bearer = {"Authorization": "Bearer " + issue_token(buyer, container.settings.session_token_secret)}
    body = {"user_id": buyer, "raw_text": "zqxw gadget", "intent": "buy", "subject": "zqxw gadget",
            "category": "product", "quantity": None, "unit": None, "price": None,
            "location": {"label": "Vuyyuru", "latitude": 16.36, "longitude": 80.84, "radius_km": 5},
            "dynamic_fields": {}}
    deal_id = client.post("/deals", json=body, headers=bearer).json()["id"]
    assert client.get(f"/deals/{deal_id}/matches", headers=bearer).status_code == 200
    assert calls == [deal_id]


def test_shop_details_are_dropped_after_30_days(api):
    _client, container = api
    task = sc.maybe_queue(container, _deal(container, "rice bran oil"), ROWS, now=DAY, push=False)
    assert sc.scrub_old(container, now=DAY + timedelta(days=29)) == 0
    assert sc.scrub_old(container, now=DAY + timedelta(days=31)) == 1
    from app.api.routes.platform import platform

    shops = platform(container).resources.get("staff_tasks", task["id"])["data"]["evidence"]["shops"]
    assert shops and all(s["place_id"] and not s["phone"] and not s["name"] for s in shops)
    assert sc.scrub_old(container, now=DAY + timedelta(days=40)) == 0, "once"
