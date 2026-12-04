"""Recharge & bill requests done by nearby shops (owner 2026-12-04): one generic engine, ASKODOX never holds money."""

import uuid
from datetime import datetime, timedelta, timezone

import pytest

from app.services import assisted_services as A
from app.services.assisted_services import AssistedServices, ServiceError


class Clock:
    def __init__(self):
        self.t = datetime(2026, 12, 4, 6, 0, tzinfo=timezone.utc)

    def __call__(self):
        return self.t

    def go(self, **kw):
        self.t += timedelta(**kw)


class Plans:
    name = "test"

    def __init__(self):
        self.rows = {
            "jio": [{"id": "jio-299", "price_paise": 29900, "days": 28, "data_gb_day": 2},
                    {"id": "jio-239", "price_paise": 23900, "days": 22, "data_gb_day": 1.5},
                    {"id": "jio-666", "price_paise": 66600, "days": 84, "data_gb_day": 1.5}],
            "airtel": [{"id": "airtel-299", "price_paise": 29900, "days": 28, "data_gb_day": 1.5}],
        }

    def plans(self, service, operator, circle, today):
        return [dict(p, operator=operator, circle="All", extras="", calls="", sms="", data_gb_total=0)
                for p in self.rows.get(operator, [])]


class Lookup:
    name = "test"

    def lookup(self, number):
        return {"operator": "jio", "circle": "AP", "kind": "prepaid", "sure": False}


def _user():
    return f"app-phone-919{uuid.uuid4().int % 10**9:09d}"


@pytest.fixture()
def world(tmp_path, monkeypatch):
    monkeypatch.setitem(A.PROVIDERS, "plan_list", Plans())
    monkeypatch.setitem(A.PROVIDERS, "operator_lookup", Lookup())
    # these older cases test the outside-shop rules (distributor mode), which staff must switch on
    monkeypatch.setitem(A.SETTINGS, "svc.outside_shops", (0, 1, 1))
    clock = Clock()
    sent = []
    svc = AssistedServices(str(tmp_path / "svc.db"), now=clock,
                           notify=lambda u, t, b, r, k: sent.append((u, t, k)))
    return svc, clock, sent


def _shop(svc, name="Shop", lat=16.5, lon=80.6, services=("mobile_prepaid", "dth")):
    owner = _user()
    shop = svc.join_as_shop(owner, {"name": name, "upi_vpa": "shop@okhdfc", "recharge_app": "biznext",
                                    "services": list(services), "lat": lat, "lon": lon})
    return owner, shop


def _ready(svc, user, number="9876543210"):
    card = svc.start(user, f"{number} కి 299 రీఛార్జ్ చేయి")
    assert card["step"] == "confirm", "a prefix guess is never trusted: the user confirms"
    card = svc.set_operator(user, card["id"], "jio", "AP")
    card = svc.set_plan(user, card["id"], "jio-299")
    assert card["step"] == "verify" and card["verify"]["ok"] and card["can_send"]
    return card


# ---------------------------------------------------------------------------------------------- pure helpers ---

def test_intent_any_language():
    assert A.detect("recharge cheyi") == "mobile_prepaid"
    assert A.detect("రీఛార్జ్ చేయి") == "mobile_prepaid"
    assert A.detect("मेरा रिचार्ज कर दो") == "mobile_prepaid"
    assert A.detect("dth recharge 300") == "dth"
    assert A.detect("కరెంట్ బిల్ కట్టాలి") == "electricity"
    assert A.detect("fastag recharge") == "fastag"
    assert A.detect("ఈ రోజు వాతావరణం ఎలా ఉంది") is None
    assert A.amount_in("9876543210 కి 299") == 29900
    assert A.number_in("+91 98765 43210") == "9876543210"
    assert A.read_back("9876543210") == "98765 43210"


def test_commission_calc_from_the_table():
    assert A.commission("jio", 29900) == {"retailer_paise": 194, "distributor_paise": 0}
    assert A.commission("vi", 29900)["retailer_paise"] == 897
    table = {"jio": {"retailer_pct": 0.65, "distributor_pct": 0.1}}
    assert A.commission("jio", 100000, table) == {"retailer_paise": 650, "distributor_paise": 100}
    assert A.commission("unknown", 100000)["retailer_paise"] == 0
    assert set(A.DEFAULT_COMMISSIONS) == {"jio", "airtel", "vi", "bsnl", "dish_tv", "sun_direct", "airtel_dth",
                                          "tata_play", "videocon_dth"}


def test_state_machine_refuses_illegal_moves():
    assert A.transition("created", "send") == "offered"
    assert A.transition("offered", "accept") == "accepted"
    assert A.transition("accepted", "pay") == "paid"
    assert A.transition("paid", "done") == "done"
    assert A.transition("done", "not_received") == "disputed"
    assert A.transition("disputed", "refund") == "refunded"
    for state, action in (("created", "done"), ("done", "refund"), ("refunded", "done"),
                          ("expired", "accept"), ("paid", "cancel")):
        with pytest.raises(ServiceError):
            A.transition(state, action)


def test_payment_match_amount_window_and_note():
    req = {"amount_paise": 29900, "code": "RAB12CD", "accepted_at": "2026-12-04T06:00:00+00:00"}
    ok = {"amount_paise": 29900, "at": "2026-12-04T06:05:00+00:00"}
    assert A.match_payment(req, ok, 30)
    assert not A.match_payment(req, {**ok, "amount_paise": 29800}, 30)
    assert not A.match_payment(req, {**ok, "at": "2026-12-04T07:00:00+00:00"}, 30), "outside the window"
    assert A.match_payment(req, {**ok, "note": "ASKODOX RAB12CD"}, 30)
    assert not A.match_payment(req, {**ok, "note": "ASKODOX RZZZZZZ"}, 30), "another request's money"


def test_rank_three_picks_with_reasons():
    picks = A.rank_plans(Plans().plans("mobile_prepaid", "jio", "AP", ""), current_price_paise=29900)
    assert [p["pick"] for p in picks][:2] == ["best_fit", "cheapest_per_day"]
    assert len(picks) == 3 and all(p["reason"] for p in picks)
    assert len({p["id"] for p in picks}) == 3


def test_verify_card_fails_without_todays_plan():
    svc_type = A.service_type("mobile_prepaid")
    plans = Plans().plans("mobile_prepaid", "jio", "AP", "")
    good = A.verify(svc_type, "9876543210", "jio", "AP", plans[0], 29900, plans, confirmed=True)
    assert good["ok"]
    stale = A.verify(svc_type, "9876543210", "jio", "AP", {"id": "jio-old"}, 19900, plans, confirmed=True)
    assert not stale["ok"] and any(c["key"] == "plan" and not c["ok"] for c in stale["checks"])
    unconfirmed = A.verify(svc_type, "9876543210", "jio", "AP", plans[0], 29900, plans, confirmed=False)
    assert not unconfirmed["ok"]


# ------------------------------------------------------------------------------------------------ whole flow ---

def test_happy_path_money_goes_to_the_shop(world):
    svc, clock, sent = world
    shop_owner, shop = _shop(svc)
    user = _user()
    card = _ready(svc, user)
    card = svc.send(user, card["id"], 16.5, 80.6)
    assert card["state"] == "offered" and card["shop"]["name"] == "Shop"
    assert "pay" not in card, "no pay before the shop accepts"
    inbox = svc.inbox(shop_owner)["requests"][0]
    assert inbox["number"].startswith("••••••") and "9876543210" not in str(inbox), "masked until accept"
    assert any(k.startswith(f"svc:{card['id']}:offer") for _, _, k in sent)
    accepted = svc.accept(shop_owner, card["id"])
    assert accepted["number"] == "9876543210" and accepted["recharge_app"]["key"] == "biznext"
    card = svc.card(user, card["id"])
    assert card["pay"]["upi"].startswith("upi://pay?pa=shop%40okhdfc") and "am=299.00" in card["pay"]["upi"]
    assert card["code"] in card["pay"]["upi"].replace("%20", " ") and "ASKODOX కి కాదు" in card["pay"]["line"]
    with pytest.raises(ServiceError) as early:
        svc.done(shop_owner, card["id"])
    assert early.value.code == "not_paid"
    svc.mark_paid(user, card["id"])
    done = svc.done(shop_owner, card["id"], txn_id="BZ123")
    assert done["state"] == "done" and done["commission_paise"] == 194
    summary = svc.summary(shop_owner, shop["id"], clock.t.astimezone(A.IST).strftime("%Y-%m-%d"))
    assert summary["count"] == 1 and summary["commission_paise"] == 194 and summary["estimate"]
    csv_text = svc.ledger_csv(shop_owner, shop["id"])
    assert "BZ123" in csv_text and "3210" in csv_text and "9876543210" not in csv_text


def test_no_shop_is_honest_and_counts_demand(world):
    svc, _, _ = world
    user = _user()
    card = _ready(svc, user)
    out = svc.send(user, card["id"], 16.5, 80.6)
    assert out["state"] == "expired" and out["no_shop"]["link"].startswith("https://www.jio.com")
    assert svc.admin_overview()["demand"][0]["count"] == 1


def test_seeded_first_shop_is_a_normal_seller_and_waits_for_its_upi(world):
    svc, _, _ = world
    first = next(s for s in svc.admin_overview()["shops"] if s["seed_key"] == "vignesh_utility_services")
    assert first["name"] == "Vignesh Utility Services" and not first["owner_set"] and not first["has_upi"]
    assert svc.nearest_shop("mobile_prepaid") is None, "never offered before its owner + UPI are set"


def test_reassign_after_two_minutes_then_expire(world):
    svc, clock, _ = world
    near_owner, near = _shop(svc, "Near", 16.50, 80.60)
    far_owner, far = _shop(svc, "Far", 16.55, 80.65)
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    assert card["shop"]["id"] == near["id"], "nearest first"
    clock.go(seconds=119)
    assert svc.card(user, card["id"])["shop"]["id"] == near["id"]
    clock.go(seconds=5)
    card = svc.card(user, card["id"])
    assert card["state"] == "offered" and card["shop"]["id"] == far["id"]
    with pytest.raises(ServiceError):
        svc.accept(near_owner, card["id"])
    clock.go(seconds=125)
    assert svc.card(user, card["id"])["state"] == "expired"


def test_paid_money_never_moves_shop_and_cannot_needs_refund(world):
    svc, clock, _ = world
    owner, _ = _shop(svc, "A")
    _shop(svc, "B", 16.51, 80.61)
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    svc.accept(owner, card["id"])
    svc.mark_paid(user, card["id"])
    clock.go(minutes=30)
    assert svc.card(user, card["id"])["shop"]["name"] == "A"
    with pytest.raises(ServiceError) as e:
        svc.cannot_do(owner, card["id"])
    assert e.value.code == "refund_first"
    assert svc.cannot_do(owner, card["id"], refunded=True)["state"] == "refunded"


def test_shop_giving_up_before_money_goes_to_next(world):
    svc, _, _ = world
    a_owner, _ = _shop(svc, "A")
    b_owner, b = _shop(svc, "B", 16.51, 80.61)
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    svc.accept(a_owner, card["id"])
    svc.cannot_do(a_owner, card["id"])
    card = svc.card(user, card["id"])
    assert card["state"] == "offered" and card["shop"]["id"] == b["id"]


def test_complete_timer_reminds_twice(world):
    svc, clock, sent = world
    owner, _ = _shop(svc)
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    svc.accept(owner, card["id"])
    clock.go(minutes=5)
    svc.tick()
    clock.go(minutes=5)
    svc.tick()
    svc.tick()
    assert len([k for _, _, k in sent if ":remind:" in k]) == 2


def test_not_received_refund_deadline_strikes_pause_and_hide(world):
    svc, clock, sent = world
    owner, shop = _shop(svc)
    for i in range(2):
        user = _user()
        card = svc.send(user, _ready(svc, user, f"98765432{i}0")["id"], 16.5, 80.6)
        svc.accept(owner, card["id"])
        svc.mark_paid(user, card["id"])
        svc.done(owner, card["id"])
        disputed = svc.not_received(user, card["id"])
        assert disputed["state"] == "disputed" and disputed["refund_due_at"]
        assert svc.admin_overview()["tickets"], "admin ticket opened"
        assert any(":dispute" in k for _, _, k in sent), "strong alert to the shop"
        clock.go(hours=25)
        svc.tick()
        status = next(s for s in svc.my_shops(owner) if s["id"] == shop["id"])
        assert status["strikes"] == i + 1
        assert status["effect"] == ("active" if i == 0 else "paused")
    assert svc.nearest_shop("mobile_prepaid") is None, "2 strikes = recharge service paused"
    svc.admin_strike("staff", shop["id"])
    assert next(s for s in svc.admin_overview()["shops"] if s["id"] == shop["id"])["effect"] == "hidden"
    svc.admin_shop("staff", shop["id"], {"clear_strikes": True})
    assert svc.nearest_shop("mobile_prepaid")["id"] == shop["id"], "admin can clear"


def test_refund_on_dispute_closes_ticket(world):
    svc, _, _ = world
    owner, _ = _shop(svc)
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    svc.accept(owner, card["id"])
    svc.mark_paid(user, card["id"])
    svc.not_received(user, card["id"])
    assert svc.cannot_do(owner, card["id"], refunded=True)["state"] == "refunded"
    assert not svc.admin_overview()["tickets"]


def test_payment_alert_hook_marks_money_seen(world):
    svc, _, _ = world
    owner, _ = _shop(svc)
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    svc.accept(owner, card["id"])
    svc.payment_seen(card["id"])
    seen = svc.inbox(owner)["requests"][0]
    assert seen["state"] == "paid" and seen["money_seen"]


def test_saved_numbers_by_name_and_privacy_delete(world):
    svc, _, _ = world
    user = _user()
    card = svc.start(user, "recharge")
    assert card["step"] == "number"
    svc.set_number(user, card["id"], "9123456780", label="అమ్మ", save=True)
    card2 = svc.start(user, "అమ్మ నంబర్ కి రీఛార్జ్")
    assert card2["number"] == "9123456780" and card2["label"] == "అమ్మ"
    svc.delete_user(user)
    assert svc.saved(user) == []


def test_distributor_permissions(world):
    svc, _, _ = world
    dist_phone = "9000000001"
    dist = svc.make_distributor("staff", dist_phone, "Manohar Distributor")
    dist_user = f"app-phone-91{dist_phone}"
    stranger = _user()
    with pytest.raises(ServiceError) as e:
        svc.add_retailer(stranger, {"phone": "9000000002", "shop_name": "X"})
    assert e.value.code == "not_distributor"
    added = svc.add_retailer(dist_user, {"name": "Ravi", "phone": "9000000002", "shop_name": "Ravi Mobiles",
                                         "upi_vpa": "ravi@ybl", "recharge_app": "jiopos_lite"})
    assert added["name"] == "Ravi Mobiles" and not added["joined"] and added["phone_masked"].endswith("0002")
    retailer_user = "app-phone-919000000002"
    assert svc.can_use(retailer_user, flag_on=False), "the retailer claims the shop on first visit"
    mine = svc.my_shops(retailer_user)
    assert mine and mine[0]["recharge_app"] == "jiopos_lite"
    svc.shop_settings(retailer_user, mine[0]["id"], {"lat": 16.5, "lon": 80.6})
    paused = svc.pause_retailer(dist_user, added["id"], True)
    assert paused["status"] == "paused"
    with pytest.raises(ServiceError) as e2:
        svc.shop_settings(retailer_user, added["id"], {"open": True})
    assert e2.value.code == "paused_by_distributor"
    other = svc.make_distributor("staff", "9000000003", "Other")
    assert other["id"] != dist["id"]
    with pytest.raises(ServiceError):
        svc.pause_retailer("app-phone-919000000003", added["id"], False)
    svc.pause_retailer(dist_user, added["id"], False)
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    reqs = svc.distributor_requests(dist_user)
    assert reqs and reqs[0]["id"] == card["id"] and "9876543210" not in str(reqs), "distributor sees masked numbers"
    with pytest.raises(ServiceError):
        svc.distributor_requests(stranger)
    assert svc.ledger_csv(dist_user, distributor=True).startswith("date,request,shop")


def test_flag_off_only_owner_shops_distributors(world):
    svc, _, _ = world
    assert not svc.can_use(_user(), flag_on=False)
    assert svc.can_use(_user(), flag_on=True)
    assert svc.can_use("app-phone-919555555555", flag_on=False, owner_phone="9555555555")
    owner, _ = _shop(svc)
    assert svc.can_use(owner, flag_on=False)


def test_bill_types_are_data_rows(world):
    svc, _, _ = world
    keys = {t["key"] for t in A.service_types()}
    assert {"mobile_prepaid", "dth", "electricity", "gas", "water", "fastag", "broadband", "mobile_postpaid"} <= keys
    user = _user()
    card = svc.start(user, "current bill", service="")
    assert card["service"] == "electricity" and card["step"] == "number"
    card = svc.set_number(user, card["id"], "1234567890123")
    card = svc.set_amount(user, card["id"], 54000)
    assert card["step"] == "verify" and card["verify"]["ok"]


# ------------------------------------------------------------------------------------------------- routes ---

def test_routes_are_behind_the_flag():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    assert client.get("/api/services/status").status_code == 401
    assert client.get("/admin/cc/services").status_code in (401, 403)


def test_route_flow_with_the_flag(monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.routes.command_center import command_center
    from app.services.session_tokens import issue_token
    from server import app, container

    monkeypatch.setitem(A.PROVIDERS, "plan_list", Plans())
    monkeypatch.setitem(A.PROVIDERS, "operator_lookup", Lookup())
    client = TestClient(app)
    user = _user()
    h = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}
    cc = command_center(container)
    cc.set_flag("services.assisted", False, "test")
    assert client.get("/api/services/status", headers=h).json()["enabled"] is False
    assert client.post("/api/services/flow", json={"action": "start", "text": "recharge"}, headers=h).status_code == 403
    cc.set_flag("services.assisted", True, "test")
    try:
        assert client.get("/api/services/status", headers=h).json()["enabled"] is True
        r = client.post("/api/services/flow", json={"action": "start", "text": "9876543210 కి 299 రీఛార్జ్"}, headers=h)
        assert r.status_code == 200, r.text
        body = r.json()
        assert body["card"]["step"] == "confirm" and "సరేనా" in body["reply"]
        rid = body["card"]["id"]
        r = client.post("/api/services/flow", json={"action": "operator", "request_id": rid, "operator": "jio",
                                                    "circle": "AP"}, headers=h)
        r = client.post("/api/services/flow", json={"action": "plan", "request_id": rid, "plan_id": "jio-299"}, headers=h)
        assert r.json()["card"]["can_send"] is True
        other = {"Authorization": f"Bearer {issue_token(_user(), container.settings.session_token_secret)}"}
        assert client.get(f"/api/services/requests/{rid}", headers=other).status_code == 404, "only the owner"
        r = client.post("/api/services/flow", json={"action": "proof", "request_id": rid, "image": _JPEG}, headers=h)
        assert r.status_code == 409, r.text
        assert client.get(f"/api/services/requests/{rid}/proof/svp_x", headers=h).status_code == 404
        assert client.get("/admin/cc/services/proofs/svp_x").status_code in (401, 403)
    finally:
        cc.set_flag("services.assisted", False, "test")


def test_expiry_reminder_once_the_day_before(world):
    svc, clock, sent = world
    owner, _ = _shop(svc)
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    svc.accept(owner, card["id"])
    svc.mark_paid(user, card["id"])
    svc.done(owner, card["id"])
    svc.reminder(user, card["id"], True)
    clock.go(days=25)
    svc.tick()
    assert not [k for _, _, k in sent if k.endswith(":expiry")]
    clock.go(days=1)  # day 27 of a 28-day plan
    svc.tick()
    svc.tick()
    assert len([k for u, _, k in sent if k.endswith(":expiry") and u == user]) == 1


def test_expiry_helper():
    t0 = "2026-12-04T06:00:00+00:00"
    assert not A.expiry_reminder_due(t0, 28, datetime(2026, 12, 29, 6, tzinfo=timezone.utc))
    assert A.expiry_reminder_due(t0, 28, datetime(2026, 12, 30, 6, tzinfo=timezone.utc))
    assert not A.expiry_reminder_due(t0, 0, datetime(2027, 1, 30, tzinfo=timezone.utc))


def test_current_plan_from_operator_sms_only_for_own_line(world):
    svc, _, _ = world
    user = _user()
    own = A.phone_of_user(user)
    card = svc.start(user, "recharge")
    card = svc.set_number(user, card["id"], "", own=True)
    card = svc.set_operator(user, card["id"], "jio", "AP")
    assert card["own_line"] is True
    out = svc.card(user, card["id"], current_paise=23900, current_till="2026-12-31")
    assert out["current_from"] == "operator_sms" and "2026-12-31" in out["current_line"]
    assert any(p["pick"] == "same_as_now" and p["price_paise"] == 23900 for p in out["plans"]) or \
        any(p["price_paise"] == 23900 for p in out["plans"])
    other = svc.start(user, "9876543210 recharge")
    other = svc.set_operator(user, other["id"], "jio", "AP")
    assert other["own_line"] is False
    assert svc.card(user, other["id"], current_paise=23900)["current_from"] == ""



# ------------------------------------------------------------------------------- team mode (owner 2026-12-04) ---

@pytest.fixture()
def team(tmp_path, monkeypatch):
    """The owner's own shop (Vignesh Utility Services) with his own staff; outside shops stay OFF (the default)."""
    monkeypatch.setitem(A.PROVIDERS, "plan_list", Plans())
    monkeypatch.setitem(A.PROVIDERS, "operator_lookup", Lookup())
    clock = Clock()
    sent = []
    svc = AssistedServices(str(tmp_path / "team.db"), now=clock, notify=lambda u, t, b, r, k: sent.append((u, t, k)))
    shop = next(s for s in svc.admin_overview()["shops"] if s["seed_key"] == "vignesh_utility_services")
    owner = "app-phone-919000000100"
    svc.admin_shop("staff", shop["id"], {"owner_phone": "9000000100", "upi_vpa": "vignesh@okhdfc"})
    assert svc.can_use(owner, flag_on=False)  # the owner claims the shop by his number
    svc.shop_settings(owner, shop["id"], {"lat": 16.5, "lon": 80.6})
    workers = []
    for i, name in enumerate(("Ravi", "Sita", "Anil")):
        svc.add_worker(owner, shop["id"], name, f"90000002{i}0")
        workers.append(f"app-phone-9190000002{i}0")
        assert svc.can_use(workers[-1], flag_on=False)  # a worker claims his place by signing in
    return svc, clock, sent, shop, owner, workers


def test_outside_shops_get_nothing_by_default(team):
    svc, _, _, shop, _, _ = team
    outsider, _ = _shop(svc, "Outside retailer", 16.5, 80.6)
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    assert card["shop"]["id"] == shop["id"], "only our own shop, never an outside retailer"


def test_team_user_pays_at_once_money_to_our_shop(team):
    svc, _, sent, shop, owner, workers = team
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    assert card["state"] == "offered" and card["team"] is True
    assert card["pay"]["upi"].startswith("upi://pay?pa=vignesh%40okhdfc"), "pay at once: the money goes to OUR shop"
    offered_to = [u for u, _, k in sent if ":worker:" in k]
    assert offered_to == [workers[0]], "one free worker first"
    assert svc.mark_paid(user, card["id"])["state"] == "paid"
    with pytest.raises(ServiceError):
        svc.accept(workers[1], card["id"])  # not offered to Sita
    taken = svc.accept(workers[0], card["id"])
    assert taken["number"] == "9876543210" and taken["worker"]["me"] is True
    done = svc.done(workers[0], card["id"], txn_id="BZ9")
    assert done["state"] == "done"
    assert svc.summary(owner, shop["id"], "2026-12-04")["count"] == 1


def test_team_work_moves_worker_to_worker_money_never_moves(team):
    svc, clock, sent, shop, owner, workers = team
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    svc.mark_paid(user, card["id"])
    clock.go(seconds=125)
    svc.tick()
    assert [u for u, _, k in sent if ":worker:" in k] == workers[:2], "2 min -> the next free worker"
    svc.cannot_do(workers[1], card["id"])  # Sita gives it back
    assert [u for u, _, k in sent if ":worker:" in k][-1] == workers[2]
    clock.go(seconds=125)
    svc.tick()
    assert any(u == owner and k.endswith(":owner") for u, _, k in sent), "nobody took it -> the owner is told"
    now = svc.card(user, card["id"])
    assert now["shop"]["id"] == shop["id"] and now["state"] == "paid", "never another shop, money stays"
    taken = svc.accept(owner, card["id"])  # the owner does it himself
    assert taken["accepted"] is True


def test_busy_or_off_duty_workers_are_skipped_and_duty_picks_up_waiting(team):
    svc, clock, sent, shop, owner, workers = team
    svc.set_duty(workers[1], False)
    svc.set_duty(workers[2], False)
    first = _user()
    c1 = svc.send(first, _ready(svc, first)["id"], 16.5, 80.6)
    svc.accept(workers[0], c1["id"])  # Ravi is now busy
    second = _user()
    c2 = svc.send(second, _ready(svc, second, "9876500010")["id"], 16.5, 80.6)
    assert any(u == owner and c2["id"] in k and k.endswith(":owner") for u, _, k in sent), "nobody free -> owner"
    out = svc.set_duty(workers[2], True)
    assert out["picked_up"] == 1
    assert any(u == workers[2] and c2["id"] in k for u, _, k in sent), "Anil starts work -> the waiting one is his"


def test_owner_manages_his_staff_only(team):
    svc, _, _, shop, owner, workers = team
    stranger = _user()
    with pytest.raises(ServiceError):
        svc.add_worker(stranger, shop["id"], "X", "9000000999")
    listed = svc.workers(owner, shop["id"])
    assert [w["name"] for w in listed] == ["Anil", "Ravi", "Sita"] and all(w["joined"] for w in listed)
    after = svc.remove_worker(owner, shop["id"], listed[0]["id"])
    assert [w["name"] for w in after] == ["Ravi", "Sita"]
    with pytest.raises(ServiceError):
        svc.set_duty(stranger, True)


def test_team_payment_alert_before_anyone_takes_it(team):
    svc, _, _, _, _, workers = team
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    svc.payment_seen(card["id"])
    assert svc.card(user, card["id"])["state"] == "paid"
    assert svc.accept(workers[0], card["id"])["money_seen"] is True


def test_operator_own_app_and_its_commission(monkeypatch):
    from app.services import assisted_services as a

    assert a.app_for("biznext", '{"jio": "jiopos_lite"}', "jio") == "jiopos_lite"
    assert a.app_for("biznext", '{"jio": "jiopos_lite"}', "dish_tv") == "biznext"
    assert a.app_for("biznext", "not json", "jio") == "biznext"
    assert a.app_for("biznext", '{"jio": "nope"}', "jio") == "biznext"
    table = {"jio": {"retailer_pct": 0.65, "distributor_pct": 0}, "jio:jiopos_lite": {"retailer_pct": 1.0, "distributor_pct": 0}}
    assert a.commission("jio", 29900, table, app="jiopos_lite")["retailer_paise"] == 299
    assert a.commission("jio", 29900, table, app="biznext")["retailer_paise"] == 194
    assert a.commission("jio", 29900, table)["retailer_paise"] == 194
    assert a.RECHARGE_APPS["vi_smart_connect"]["package"] == "com.ideacellular.smartret"


def test_shop_opens_the_operators_own_app(world):
    svc, clock, sent = world
    shop_owner, shop = _shop(svc)
    with pytest.raises(A.ServiceError):
        svc.shop_settings(shop_owner, shop["id"], {"apps": {"jio": "nope"}})
    svc.shop_settings(shop_owner, shop["id"], {"apps": {"jio": "jiopos_lite", "airtel": ""}})
    assert svc.my_shops(shop_owner)[0]["apps"] == {"jio": "jiopos_lite"}
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    accepted = svc.accept(shop_owner, card["id"])
    assert accepted["recharge_app"]["key"] == "jiopos_lite"
    assert accepted["recharge_app"]["package"] == "com.jio.jioposlite"


_JPEG = "/9j/" + "A" * 40  # base64 of bytes starting ff d8 ff


def test_proof_pictures_shop_after_money_user_only_in_dispute(world):
    import base64

    svc, clock, sent = world
    owner, _ = _shop(svc)
    user, other = _user(), _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)
    svc.accept(owner, card["id"])
    with pytest.raises(ServiceError):  # no proof before the money
        svc.add_proof(owner, card["id"], "shop", _JPEG)
    svc.mark_paid(user, card["id"])
    with pytest.raises(ServiceError):  # not an image
        svc.add_proof(owner, card["id"], "shop", base64.b64encode(b"hello world").decode())
    with pytest.raises(ServiceError):  # the user is never asked for a screenshot without a dispute
        svc.add_proof(user, card["id"], "user", _JPEG)
    view = svc.add_proof(owner, card["id"], "shop", "data:image/jpeg;base64," + _JPEG)
    assert [p["side"] for p in view["proofs"]] == ["shop"]
    svc.done(owner, card["id"])
    svc.not_received(user, card["id"])
    mine = svc.add_proof(user, card["id"], "user", _JPEG)
    assert sorted(p["side"] for p in mine["proofs"]) == ["shop", "user"]
    assert any(k.startswith("svc:svp_") for _, _, k in sent), "the shop hears about the screenshot"
    pid = mine["proofs"][0]["id"]
    data, mime = svc.proof(owner, card["id"], pid)
    assert mime == "image/jpeg" and data[:3] == b"\xff\xd8\xff"
    assert svc.proof(user, card["id"], pid)[1] == "image/jpeg"
    with pytest.raises(ServiceError):
        svc.proof(other, card["id"], pid)
    ticket = svc.admin_overview()["tickets"][0]
    assert len(ticket["proofs"]) == 2 and svc.admin_proof(pid)[1] == "image/jpeg"
    for _ in range(2):
        svc.add_proof(user, card["id"], "user", _JPEG)
    with pytest.raises(ServiceError):
        svc.add_proof(user, card["id"], "user", _JPEG)
    svc.delete_user(user)
    assert [p["side"] for p in svc.inbox(owner)["requests"][0]["proofs"]] == ["shop"]
    clock.go(days=91)
    svc.tick()
    assert svc.inbox(owner)["requests"] == [] or not svc.inbox(owner)["requests"][0]["proofs"]


def test_each_recharge_app_keeps_its_own_wallet(world):
    svc, _, sent = world
    owner, shop = _shop(svc)
    assert A.wallets_of("biznext", 500, '{"jiopos_lite": 2000, "biznext": 9, "x": 1}') == \
        {"biznext": 500, "jiopos_lite": 2000}
    with pytest.raises(ServiceError):
        svc.shop_settings(owner, shop["id"], {"wallets": {"nope": 1}})
    svc.shop_settings(owner, shop["id"], {"apps": {"jio": "jiopos_lite"}, "low_alert_paise": 50000,
                                          "wallets": {"biznext": 100000, "jiopos_lite": 60000}})
    assert svc.my_shops(owner)[0]["wallets"] == {"biznext": 100000, "jiopos_lite": 60000}
    user = _user()
    card = svc.send(user, _ready(svc, user)["id"], 16.5, 80.6)  # jio 299
    svc.accept(owner, card["id"])
    svc.mark_paid(user, card["id"])
    svc.done(owner, card["id"])
    wallets = {w["app"]: w for w in svc.summary(owner, shop["id"])["wallets"]}
    assert wallets["jiopos_lite"]["paise"] == 30100 and wallets["jiopos_lite"]["low"], "JioPOS Lite paid it"
    assert wallets["biznext"]["paise"] == 100000, "Biznext untouched"
    assert any(":low:jiopos_lite:" in k for _, _, k in sent)
