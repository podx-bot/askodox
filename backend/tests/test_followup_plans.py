"""Follow-up plans (owner 2026-12-01): one engine for every business -- the customer's today list, done / can't with a
reason, the reminder ladder (each rung once, nothing at night, off = nothing), the shop's board, blanks never guessed."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services.followup_plans import TEMPLATES, FollowUpPlans, step_slots, templates_for
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9300004001"
CUSTOMER = "app-phone-9300004050"
FAMILY = "app-phone-9300004060"
STRANGER = "app-phone-9300004099"
IST = timezone(timedelta(hours=5, minutes=30))
START = datetime(2026, 12, 1, 8, 0, tzinfo=IST)


@pytest.fixture()
def env(tmp_path):
    now = [START]
    clock = lambda: now[0].astimezone(timezone.utc)  # noqa: E731
    store = PosStore(str(tmp_path / "f.db"), clock=clock)
    biz = store.create_business(OWNER, {"name": "Sample Clinic", "state_code": "37"})["id"]
    sent = []
    plans = FollowUpPlans(store, notify=lambda *a: sent.append(a), clock=clock)
    return plans, biz, now, sent


def _plan(plans, biz, **over):
    body = {"name": "Ravi", "phone": "93000 04050", "title": "Knee physio", "days": 30, "visit_date": "2026-12-15",
            "steps": [{"task": "Knee exercise 15 min", "every": "daily", "times": "09:00"},
                      {"task": "Pain (0-10)", "every": "daily", "times": "20:00", "proof": "value", "value_label": "0-10"}]}
    body.update(over)
    return plans.create(biz, OWNER, body)


def test_templates_are_data_for_every_business_and_blanks_are_never_guessed(env):
    plans, biz, _, _ = env
    keys = {t["key"] for t in TEMPLATES}
    assert {"medicine", "physio", "gym", "vehicle", "appliance", "study", "farm", "refill"} <= keys
    fit = templates_for("bike_repair")
    assert fit[0]["key"] == "vehicle" and fit[0]["fits"] is True and len(fit) == len(TEMPLATES)
    medicine = next(t for t in templates_for("clinic") if t["key"] == "medicine")
    assert medicine["steps"][0]["needs_fill"] is True  # the dose is the doctor's, never ours
    with pytest.raises(PosError) as error:
        _plan(plans, biz, steps=[{"task": "[medicine] -- exactly as the doctor wrote", "times": "09:00"}])
    assert error.value.code == "fill"
    with pytest.raises(PosError) as error:
        _plan(plans, biz, steps=[{"task": "Insurance renewal", "every": "once"}])
    assert error.value.code == "due_date"


def test_slots_follow_the_schedule():
    start = datetime(2026, 12, 1).date()
    assert step_slots({"every": "daily", "times": "21:00, 9:00"}, start, start) == ["09:00", "21:00"]
    every2 = {"every": "every_days", "every_days": 2, "times": "18:00"}
    assert step_slots(every2, start, start + timedelta(days=1)) == [] and step_slots(every2, start, start + timedelta(days=2))
    assert step_slots({"every": "once", "due_date": "2026-12-05"}, start, start + timedelta(days=4)) == [""]
    assert step_slots({"every": "km"}, start, start) == []
    assert step_slots({"every": "daily"}, start, start - timedelta(days=1)) == []


def test_the_customer_sees_today_ticks_and_gets_help_for_the_reason(env):
    plans, biz, _, sent = env
    plan = _plan(plans, biz)
    assert sent[-1][0] == CUSTOMER and sent[-1][3] == "/me/follow-ups"
    today = plans.today(CUSTOMER)
    assert today["total"] == 2 and today["done"] == 0 and today["items"][0]["shop"] == "Sample Clinic"
    assert plans.today(STRANGER)["total"] == 0
    exercise, pain = (i["step_id"] for i in today["items"])
    plans.check(CUSTOMER, plan["id"], exercise, {"state": "done", "slot": "09:00"})
    with pytest.raises(PosError):
        plans.check(CUSTOMER, plan["id"], pain, {"state": "done", "slot": "20:00", "value": "a lot"})
    answer = plans.check(CUSTOMER, plan["id"], pain, {"state": "skipped", "slot": "20:00", "reason": "pain"})
    assert answer["told_shop"] is True and "డాక్టర్" in answer["help_te"]
    assert any(s[0] == OWNER and "/follow-ups" in s[3] for s in sent)
    with pytest.raises(PosError):
        plans.check(STRANGER, plan["id"], exercise, {"state": "done"})
    assert plans.today(CUSTOMER)["done"] == 1


def test_the_ladder_sends_each_rung_once_and_never_at_night_or_when_off(env):
    plans, biz, now, sent = env
    plan = _plan(plans, biz)
    sent.clear()
    now[0] = START.replace(hour=9, minute=5)
    assert plans.nudges()["at_time"] == 1
    assert plans.nudges()["at_time"] == 0  # once
    now[0] = START.replace(hour=9, minute=40)
    assert plans.nudges()["second"] == 1
    now[0] = START.replace(hour=23, minute=0)
    assert plans.nudges() == {"at_time": 0, "second": 0, "shop": 0, "family": 0}
    plans.settings(CUSTOMER, plan["id"], {"remind": "off"})
    now[0] = START + timedelta(days=1, hours=2)
    assert sum(plans.nudges().values()) == 0


def test_three_missed_days_tell_the_shop_and_family_only_with_consent(env):
    plans, biz, now, sent = env
    plan = _plan(plans, biz)
    plans.settings(CUSTOMER, plan["id"], {"family_phone": "9300004060", "family_ok": False})
    now[0] = START + timedelta(days=3, hours=4)
    result = plans.nudges()
    assert result["shop"] == 1 and result["family"] == 0
    board = plans.board(biz, OWNER)
    assert board["counts"]["slipping"] == 1 and board["plans"][0]["missed_in_a_row"] == 3
    plans.settings(CUSTOMER, plan["id"], {"family_ok": True})
    now[0] = START + timedelta(days=8, hours=4)
    assert plans.nudges()["family"] == 1 and any(s[0] == FAMILY for s in sent)
    assert plans.board(biz, OWNER)["counts"]["dropped"] == 1 or plans.board(biz, OWNER)["counts"]["visit_due"] == 1


def test_the_board_remind_and_draft_are_the_shops_and_only_the_shops(env):
    plans, biz, _, sent = env
    plan = _plan(plans, biz)
    with pytest.raises(PosError):
        plans.board(biz, STRANGER)
    assert plans.remind(biz, OWNER, [plan["id"]])["sent"] == 1
    assert plans.remind(biz, OWNER, [plan["id"]])["sent"] == 0  # once a day
    draft = plans.wa_draft(biz, OWNER, plan["id"])
    assert draft["url"].startswith("https://wa.me/919300004050?text=") and "Sample Clinic" in draft["text"]
    stopped = plans.settings(CUSTOMER, plan["id"], {"stop": True})
    assert stopped["status"] == "stopped" and plans.today(CUSTOMER)["total"] == 0


def test_progress_shows_the_customers_own_numbers_and_deletion_forgets_them(env):
    plans, biz, now, _ = env
    plan = _plan(plans, biz)
    pain = next(s["id"] for s in plan["steps"] if s["proof"] == "value")
    for day, value in ((0, "7"), (8, "4")):
        now[0] = START + timedelta(days=day, hours=12)
        plans.check(CUSTOMER, plan["id"], pain, {"state": "done", "slot": "20:00", "value": value})
    series = plans.progress(CUSTOMER)["plans"][0]["series"][0]
    assert [w["avg"] for w in series["weeks"]] == [7.0, 4.0]
    assert plans.delete_user(CUSTOMER) == 1
    assert plans.today(CUSTOMER)["total"] == 0 and plans.board(biz, OWNER)["plans"] == []


def test_routes_over_http_shop_makes_customer_ticks():
    import uuid

    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    c = TestClient(app)
    auth = lambda u: {"Authorization": f"Bearer {issue_token(u, container.settings.session_token_secret)}"}  # noqa: E731
    owner = f"app-phone-95{uuid.uuid4().int % 10**8:08d}"
    customer_phone = f"94{uuid.uuid4().int % 10**8:08d}"
    customer = f"app-phone-{customer_phone}"
    biz = c.post("/api/pos/businesses", headers=auth(owner), json={"name": "HTTP Bikes", "state_code": "36"}).json()["id"]
    base = f"/api/pos/businesses/{biz}/follow-ups"
    assert c.get(f"{base}/templates", headers=auth(owner)).json()["templates"]
    made = c.post(base, headers=auth(owner), json={"name": "Ravi", "phone": customer_phone, "title": "Bike care",
                                                    "steps": [{"task": "Check tyre air", "every": "daily"}]})
    assert made.status_code == 200, made.text
    assert c.get(base, headers=auth(customer)).status_code == 404  # not the customer's shop
    today = c.get("/api/me/follow-ups", headers=auth(customer)).json()
    item = today["items"][0]
    tick = c.post(f"/api/me/follow-ups/{item['plan_id']}/steps/{item['step_id']}/check", headers=auth(customer),
                  json={"state": "done"})
    assert tick.status_code == 200, tick.text
    assert c.get(base, headers=auth(owner)).json()["counts"]["on_track"] == 1
    assert c.get("/api/me/follow-ups", headers=auth(owner)).json()["total"] == 0
