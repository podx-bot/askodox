"""Shop plans (owner 2026-12-16): what a plan / trial / taste gives, upgrades, refunds, and what is never touched."""
import sqlite3
from datetime import datetime, timedelta, timezone

import pytest

from app.services import shop_plans as sp
from app.services.ai_credits import AiCredits, CreditsError

pytestmark = pytest.mark.usefixtures("plans_shown")  # as from April; hidden till then: test_plans_hidden.py

OWNER, STAFF, SHOP = "app-phone-9400000901", "app-phone-9400000902", "biz_1"


class Clock:
    def __init__(self):
        self.at = datetime(2026, 12, 16, 9, 0, tzinfo=timezone.utc)

    def __call__(self):
        return self.at


@pytest.fixture()
def old_ones_on_sale(monkeypatch):
    """The four plans of 16 December as they were sold: a shop that has one keeps every rule below to its last day."""
    monkeypatch.setattr(sp, "PUT_AWAY", frozenset())


@pytest.fixture()
def shop(tmp_path, old_ones_on_sale):
    db, clock = str(tmp_path / "s.db"), Clock()
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE pos_businesses (id TEXT PRIMARY KEY, owner_user_id TEXT, created_at TEXT)")
        conn.execute("CREATE TABLE billing_testers (user_id TEXT PRIMARY KEY)")
        for i in range(1, 6):
            conn.execute("INSERT INTO pos_businesses VALUES(?, ?, ?)", (f"biz_{i}", OWNER, f"2026-01-0{i}"))
    credits = AiCredits(db, clock=clock)
    credits.update_settings({"charging": True}, actor="staff")
    plans = sp.ShopPlans(db, clock=clock)
    plans.update_settings({"state": "on", "play_ready": True, "soon": []}, actor="staff", charging=True)
    return plans, credits, clock


def _buy(plans, code, pid, mode="live", biz=SHOP):
    price = sp.BY_CODE[code]["price"] * 100
    quote = plans.price_for(biz, OWNER, code, price, mode=mode)
    plans.note_cart(pid, biz, quote)
    plans.start(purchase_id=pid, user=OWNER, code=code, mode=mode, price_paise=price)
    return quote["price_paise"]


def _use(plans, credits, kind, times, start=0):
    return [plans.allow(SHOP, kind, f"r{i}", credits=credits)["source"] for i in range(start, start + times)]


def test_off_changes_nothing_and_on_needs_a_way_to_buy(tmp_path):
    plans = sp.ShopPlans(str(tmp_path / "x.db"))
    assert plans.settings()["state"] == "off"
    for _ in range(50):
        assert plans.allow(SHOP, "photo", "same")["source"] == "off"
    for data, charging, code in (({"state": "on"}, False, "charging_off"), ({"state": "on"}, True, "play_not_ready")):
        with pytest.raises(sp.PlanError) as err:
            plans.update_settings(data, actor="s", charging=charging)
        assert err.value.code == code


def test_state_test_checks_only_billing_testers(shop):
    plans, credits, _ = shop
    plans.update_settings({"state": "test"}, actor="s")
    assert _use(plans, credits, "photo", 1) == ["off"]
    with sqlite3.connect(plans.db_path) as conn:
        conn.execute("INSERT INTO billing_testers VALUES(?)", (OWNER,))
    assert _use(plans, credits, "photo", 1) == ["taste"]


def test_taste_then_trial_then_plan_then_stop(shop):
    plans, credits, _ = shop
    assert _use(plans, credits, "photo", 10) == ["taste"] * 10
    with pytest.raises(sp.PlanError) as err:
        _use(plans, credits, "photo", 1, 10)
    assert err.value.status == 402 and "టైప్" in err.value.message_te
    assert _buy(plans, "trial_gold", "p1") == 9900
    with pytest.raises(sp.PlanError) as err:
        plans.price_for(SHOP, OWNER, "trial_gold", 9900, mode="live")
    assert err.value.code == "TRIAL_TAKEN"
    assert _use(plans, credits, "photo", 5, 20) == ["trial"] * 5
    assert _use(plans, credits, "video_catalogue", 1) == ["trial"]
    assert _buy(plans, "shop_gold", "p2") == 50000, "the trial's 99 comes off the first month"
    assert plans.price_for(SHOP, OWNER, "shop_gold", 59900, mode="live")["price_paise"] == 59900, "once"
    assert _use(plans, credits, "photo", 3, 40) == ["plan"] * 3
    assert _use(plans, credits, "auto_reel", 2) == ["plan"] * 2
    with pytest.raises(sp.PlanError):
        _use(plans, credits, "camera", 1)


def test_same_ref_is_one_use_and_an_empty_job_goes_back(shop):
    plans, credits, _ = shop
    plans.allow(SHOP, "photo", "a", credits=credits)
    assert plans.allow(SHOP, "photo", "a", credits=credits)["repeat"]
    plans.give_back(SHOP, "photo", "a", credits=credits)
    left = {t["kind"]: t["left"] for t in plans.view(SHOP, OWNER)["taste"]}
    assert left == {"voice": 20, "photo": 10}


def test_a_voice_bill_already_made_is_never_refused_and_credits_only_on_the_owners_word(shop):
    plans, credits, _ = shop
    for i in range(20):
        plans.allow(SHOP, "voice", f"b{i}", credits=credits, done=True)
    credits.topup(OWNER, paise=10000, purchase_id="c1", mode="live")
    before = credits.balance(OWNER)["live"]
    assert plans.allow(SHOP, "voice", "x1", credits=credits, done=True)["over"]
    assert credits.balance(OWNER)["live"] == before, "his recharge is not touched without his yes"
    with pytest.raises(sp.PlanError):
        plans.set_go_on(SHOP, STAFF, True)
    plans.set_go_on(SHOP, OWNER, True)
    assert plans.allow(SHOP, "voice", "x2", credits=credits)["source"] == "credits"
    assert credits.balance(OWNER)["live"] == before - 50
    plans.give_back(SHOP, "voice", "x2", credits=credits)
    assert credits.balance(OWNER)["live"] == before


def test_plan_credits_go_first_pay_staff_work_and_end_with_the_month(shop):
    plans, credits, clock = shop
    _buy(plans, "shop_silver", "p1")
    credits.topup(OWNER, paise=10000, purchase_id="c1", mode="live")
    mine = credits.balance(OWNER)["live"]
    out = credits.reserve(STAFF, "image", "s1", business_id=SHOP)
    assert out["charged"] and out["mode"].startswith("plan:"), "a staff member never pays for the shop's work"
    for i in range(8):
        credits.reserve(OWNER, "image", f"o{i}")
    credits.reserve(OWNER, "reasoning", "last")  # 2.50 of the plan is left: the picture takes it and 7.50 of the recharge
    assert credits.balance(OWNER)["live"] == mine
    credits.reserve(OWNER, "image", "split")
    assert credits.balance(OWNER)["live"] == mine - 750
    assert credits.release(OWNER, "split")
    assert credits.balance(OWNER)["live"] == mine
    clock.at += timedelta(days=31)
    assert credits.reserve(OWNER, "image", "later")["mode"] == "live"
    with pytest.raises(sp.PlanError):
        for i in range(20):
            plans.allow(SHOP, "photo", f"after{i}", credits=credits)


def test_trial_tries_pay_for_a_poster_before_credits(shop):
    plans, credits, _ = shop
    _buy(plans, "trial_gold", "p1")
    assert credits.reserve(OWNER, "image", "i1")["trial"]
    with pytest.raises(CreditsError):
        credits.reserve(OWNER, "image", "i2")
    assert credits.release(OWNER, "i1"), "nothing came: the try is back"
    assert credits.reserve(OWNER, "image", "i3")["trial"]
    assert credits.spend(OWNER, 100, "n1", feature="notice", people=10)["trial"]


def test_upgrade_takes_off_the_unused_part_and_a_refund_brings_the_old_plan_back(shop):
    plans, credits, clock = shop
    _buy(plans, "shop_silver", "p1")
    clock.at += timedelta(days=15)
    assert _buy(plans, "shop_gold", "p2") == 59900 - 14900, "half of 299, whole rupees"
    assert [t["code"] for t in plans.view(SHOP, OWNER)["terms"]] == ["shop_gold"]
    plans.refund("p2")
    assert [t["code"] for t in plans.view(SHOP, OWNER)["terms"]] == ["shop_silver"]


def test_a_used_up_plan_is_worth_nothing_at_an_upgrade(shop):
    plans, credits, _ = shop
    _buy(plans, "shop_silver", "p1")
    _use(plans, credits, "photo", 100)
    assert plans.price_for(SHOP, OWNER, "shop_gold", 59900, mode="live")["price_paise"] == 59900


def test_renewal_waits_and_begins_at_once_when_the_first_month_is_refunded(shop):
    plans, _credits, clock = shop
    _buy(plans, "shop_silver", "p1")
    _buy(plans, "shop_silver", "p2")
    first, second = plans.view(SHOP, OWNER)["terms"]
    assert second["starts_at"] == first["ends_at"] and not second["running"]
    plans.start(purchase_id="p2", user=OWNER, code="shop_silver", mode="live", price_paise=29900)
    assert len(plans.view(SHOP, OWNER)["terms"]) == 2, "a repeated webhook starts nothing"
    plans.refund("p1")
    (only,) = plans.view(SHOP, OWNER)["terms"]
    assert only["running"] and only["starts_at"] == clock.at.isoformat()


def test_test_money_never_uses_up_the_real_trial(shop):
    plans, _credits, _ = shop
    _buy(plans, "trial_gold", "t1", mode="test")
    assert plans.price_for(SHOP, OWNER, "trial_gold", 9900, mode="live")["price_paise"] == 9900
    assert plans.price_for(SHOP, OWNER, "shop_gold", 59900, mode="live")["trial_off_paise"] == 0


def test_adding_shops_does_not_farm_tastes_and_diamond_covers_three(shop):
    plans, credits, _ = shop
    with pytest.raises(sp.PlanError):
        plans.allow("biz_4", "photo", "a", credits=credits)
    with pytest.raises(sp.PlanError):
        plans.price_for("biz_4", OWNER, "trial_gold", 9900, mode="live")
    _buy(plans, "shop_diamond", "d1")
    plans.add_shop(SHOP, OWNER, "biz_2")
    plans.add_shop(SHOP, OWNER, "biz_4")
    with pytest.raises(sp.PlanError):
        plans.add_shop(SHOP, OWNER, "biz_5")
    assert plans.allow("biz_4", "photo", "a", credits=credits)["source"] == "plan"


def test_the_free_core_never_meets_a_plan():
    from app.services import shop_free_core

    assert shop_free_core.charge_marks("with plan_use(request, business_id, user, 'photo') as use:")


AWAY = sp.PUT_AWAY  # as the app has it
OLD = {"shop_silver", "shop_gold", "shop_platinum", "shop_diamond", "trial_gold", "trial_platinum", "trial_diamond"}


def test_the_old_plans_are_shown_nowhere_and_sold_to_nobody(shop, monkeypatch):
    """Owner 2026-12-29: "hide the old ones"."""
    plans, credits, clock = shop
    quote = plans.price_for(SHOP, OWNER, "shop_silver", 29900, mode="live")
    _buy(plans, "shop_gold", "p1")
    monkeypatch.setattr(sp, "PUT_AWAY", AWAY)
    assert sp.PUT_AWAY == OLD
    view = plans.view(SHOP, OWNER)
    assert [p["code"] for p in view["plans"]] == ["online_100", "online_300", "online_1000", "camera_addon"] and view["trials"] == []
    for code in OLD:
        with pytest.raises(sp.PlanError) as err:
            plans.price_for(SHOP, OWNER, code, 29900, mode="live")
        assert err.value.code == "PLAN_PUT_AWAY"
    # who has one keeps it to its last day, and a payment already begun still counts
    assert [t["code"] for t in view["terms"]] == ["shop_gold"]
    assert _use(plans, credits, "photo", 1) == ["plan"] and _use(plans, credits, "video_catalogue", 1) == ["plan"]
    plans.note_cart("late", SHOP, quote)
    assert plans.start(purchase_id="late", user=OWNER, code="shop_silver", mode="live", price_paise=29900)["code"] == "shop_silver"
    clock.at += timedelta(days=61)
    assert plans.view(SHOP, OWNER)["terms"] == []


def test_what_no_plan_on_sale_holds_is_paid_with_credits_and_never_a_dead_end(shop, monkeypatch):
    plans, credits, _ = shop
    monkeypatch.setattr(sp, "PUT_AWAY", AWAY)
    assert [k for k in sp.KINDS if not sp.needs_a_plan(k)] == [
        "video_catalogue", "auto_reel", "poster", "advice", "voice_reply", "notice", "desk", "selfshop"]
    for kind in ("video_catalogue", "auto_reel"):
        assert _use(plans, credits, kind, 2) == ["off", "off"], "the route takes the credits, as with the plans off"
    can = plans.view(SHOP, OWNER)["can"]
    assert can["video_catalogue"] and can["auto_reel"] and not can["camera"], "the camera is in a plan on sale"
    assert _use(plans, credits, "photo", 10) == ["taste"] * 10
    with pytest.raises(sp.PlanError):
        _use(plans, credits, "photo", 1, 10)
    credits.topup(OWNER, paise=10000, purchase_id="c1", mode="live")
    plans.set_go_on(SHOP, OWNER, True)
    assert _use(plans, credits, "photo", 1, 10) == ["credits"]


def test_the_old_plan_names_lock_no_camera_task(shop, monkeypatch):
    from app.services.camera_plan_look import plan_name

    plans, _, _ = shop
    _buy(plans, "shop_silver", "p1")
    assert plan_name(plans.db_path, SHOP) == {"on": True, "has": "silver"}
    monkeypatch.setattr(sp, "PUT_AWAY", AWAY)
    assert plan_name(plans.db_path, SHOP) == {"on": False, "has": ""}
