"""Month plans counted in online orders, the free trial, Rs 30 over the plan, GST (owner 2026-12-26, full-setup part B)."""
import json
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone

import pytest

from app.services import online_plans as op
from app.services import shop_plans as sp
from app.services.ai_credits import AiCredits
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

pytestmark = pytest.mark.usefixtures("plans_shown")  # as from April; hidden till then: test_plans_hidden.py

OWNER, BUYER = "app-phone-9400000701", "app-phone-9400000702"
T0 = datetime(2026, 12, 28, 6, 0, tzinfo=timezone.utc)


class Env:
    def __init__(self, path):
        self.now, self.n, self.pushes = T0, 0, []
        clock = lambda: self.now  # noqa: E731
        self.store = PosStore(path, clock=clock)
        self.desk = PosFrontDesk(self.store, PosRestaurant(self.store), notify=lambda *a, **k: None, pay_to=lambda *a: [])
        self.credits, self.plans = AiCredits(path, clock=clock), sp.ShopPlans(path, clock=clock)
        self.biz = self.shop(OWNER)
        self.path = path

    def shop(self, owner, name="Lakshmi Tiffins"):
        biz = self.store.create_business(owner, {"name": name, "state_code": "37", "phone": "9400000701"})["id"]
        self.item = self.store.add_product(biz, owner, {"name": "Idli", "unit": "plate", "price_paise": 4000})["id"]
        self.desk.set_order_rules(biz, owner, {"auto_accept": False})
        return biz

    def on(self, **boxes):
        return self.plans.update_settings({"play_ready": True, "online": {"state": "on", **boxes}}, actor="staff")

    def order(self, accept=True, biz=None, user=None, **more):
        self.n += 1
        biz = biz or self.biz
        made = self.desk.place(user or f"app-phone-95000{self.n:05d}", biz, {"items": [{"product_id": self.item, "qty": 1}], "client_txn_id": f"txn-{self.n:08d}", **more})
        return self.desk.confirm(biz, OWNER, made["id"]) if accept else made

    def buy(self, code, pid="p1", mode="live"):
        price = sp.BY_CODE[code]["price"] * 100
        quote = self.plans.price_for(self.biz, OWNER, code, price, mode=mode)
        self.plans.note_cart(pid, self.biz, quote)
        self.plans.start(purchase_id=pid, user=OWNER, code=code, mode=mode, price_paise=price)
        return quote

    def rows(self, sql="SELECT kind, money, back_at FROM online_orders ORDER BY counted_at"):
        with closing(sqlite3.connect(self.path)) as conn:
            return conn.execute(sql).fetchall()

    def view(self):
        return self.plans.view(self.biz, OWNER)["online"]

    def tick(self):
        told = []
        op.tick(self.path, self.now, lambda user, **k: told.append(k["body"]))
        return told


@pytest.fixture()
def env(tmp_path):
    return Env(str(tmp_path / "o.db"))


def test_off_counts_and_stops_nobody(env):
    for _ in range(3):
        env.order()
    assert env.rows() == [("none", "", None)] * 3 and env.view()["this_month"] == 3
    assert env.plans.online_ok(env.biz) == {"ok": True, "why": "off"}
    assert env.plans.start_trial(env.biz)["state"] == "later"
    assert not env.rows("SELECT 1 FROM shop_plan_terms"), "his free days do not run out while nothing is limited"
    assert env.tick() == []


def test_only_a_customers_own_order_to_take_or_send_is_counted(env):
    env.on()
    table = env.desk.restaurant.add_table(env.biz, OWNER, {"name": "T1"})["id"]
    at_table = env.desk.place(BUYER, f"{env.biz}:{table}", {"items": [{"product_id": env.item, "qty": 1}], "client_txn_id": "txn-table-01"})
    env.desk.confirm(env.biz, OWNER, at_table["id"])
    for source in ("counter", "desk_phone"):
        made = env.desk.place(OWNER, None, {"items": [{"product_id": env.item, "qty": 1}], "kind": "takeaway", "client_txn_id": f"txn-{source}-1"},
                              business_id=env.biz, source=source)
        env.desk.confirm(env.biz, OWNER, made["id"])
    assert env.rows() == []
    with env.store._connect() as conn:
        row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (at_table["id"],)).fetchone())
        mine = {**row, "kind": "delivery", "source": "shop_link", "table_id": None}
        assert op.is_online(conn, mine) and not op.is_online(conn, {**mine, "is_test": 1})
        assert not op.is_online(conn, {**mine, "customer_user": ""})


def test_a_test_order_in_the_desk_is_never_counted(env):
    env.on()
    made = env.order(accept=False)
    with env.store._tx() as conn:
        try:  # part A's column
            conn.execute("ALTER TABLE pos_desk_orders ADD COLUMN is_test INTEGER DEFAULT 0")
        except sqlite3.OperationalError:
            pass
        conn.execute("UPDATE pos_desk_orders SET is_test = 1 WHERE id = ?", (made["id"],))
        row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (made["id"],)).fetchone())
        op.stage_changed(conn, row, "accepted", env.now)
    assert env.rows() == []


def test_the_first_online_order_begins_the_trial_and_it_ends_at_its_orders(env):
    env.on(**{"trial.orders": 3})
    assert env.plans.online_ok(env.biz)["why"] == "first_order"
    env.order()
    assert env.view()["term"]["orders"] == 3 and env.credits.balance(OWNER)["live"] == 0
    env.order()
    waiting = env.order(accept=False)  # it was sent while there was room
    env.order()
    env.desk.confirm(env.biz, OWNER, waiting["id"])
    assert [r[0] for r in env.rows()] == ["trial"] * 4 and all(r[1] == "" for r in env.rows()), "nothing is ever owed for a trial"
    with pytest.raises(PosError) as err:
        env.order()
    assert err.value.code == "online_paused" and err.value.extra["phone"] and "కాల్" in err.value.message
    env.desk.place(OWNER, None, {"items": [{"product_id": env.item, "qty": 1}], "kind": "takeaway", "client_txn_id": "txn-counter-9"}, business_id=env.biz, source="counter")
    env.order(accept=False, user=OWNER)  # the owner himself may always try
    told = env.tick()
    assert any("ట్రయల్ మొదలైంది" in t for t in told) and any("ఆగుతాయి" in t for t in told) and env.tick() == []


def test_the_trial_ends_at_its_days_with_words_on_the_way(env):
    env.on()
    env.plans.start_trial(env.biz, phone="9400000701", upi="lakshmi@okaxis")
    assert len(env.tick()) == 1
    seen = {}
    for day in range(1, 17):
        env.now = T0 + timedelta(days=day, minutes=1)
        for words in env.tick():
            seen[day] = words
    assert sorted(seen) == [7, 13, 15] and "plans" in seen[13]
    assert env.plans.online_ok(env.biz) == {"ok": False, "why": "trial_over"}
    with closing(sqlite3.connect(env.path)) as conn:
        assert sp.running_plan_modes(conn, OWNER, env.now) == [], "the trial's credits end with it"
        assert sp.running_plan_modes(conn, OWNER, T0) != []


def test_one_trial_for_a_shop_a_phone_a_upi_and_a_gstin(env):
    env.on()
    assert env.plans.start_trial(env.biz, phone="9400000701", upi="Lakshmi@okaxis")["state"] == "started"
    assert env.plans.start_trial(env.biz)["state"] == "running"
    second = env.shop(OWNER, "Second shop")
    assert env.plans.start_trial(second)["state"] == "taken"
    other = env.shop("app-phone-9400000777", "Other")
    assert env.plans.start_trial(other, upi="lakshmi@okaxis ")["state"] == "taken"
    assert env.plans.start_trial(other, upi="own@ybl")["state"] == "started"
    kept = json.dumps(env.rows("SELECT * FROM online_trial_ids"))
    assert "9400000701" not in kept and "okaxis" not in kept


def test_the_money_limit_for_all_trials_makes_new_shops_wait_and_begin_by_themselves(env):
    env.on(**{"trial.cap_rupees": 10, "trial.rest_paise": 500})
    env.order()
    with closing(sqlite3.connect(env.path)) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS ai_talk_costs (talk_id TEXT PRIMARY KEY, business_id TEXT, day TEXT, chat_paise REAL, voice_out_paise REAL,"
                     " voice_in_paise REAL, other_paise REAL)")
        conn.execute("INSERT INTO ai_talk_costs VALUES('t', ?, '2026-12-28', 100, 400, 0, 0)", (env.biz,))
        conn.commit()
        assert op.trial_cost(conn) == {"measured_paise": 500, "estimate_paise": 500, "paise": 1000, "orders": 1, "shops": 1}
    other = env.shop("app-phone-9400000777", "Other")
    assert env.plans.start_trial(other)["state"] == "waiting" and env.plans.online_ok(other) == {"ok": False, "why": "trial_wait"}
    assert any("నిండిపోయాయి" in t for t in env.tick())
    env.on(**{"trial.cap_rupees": 100})
    env.tick()
    assert env.plans.online_ok(other)["why"] == "trial"


def test_over_the_plan_comes_from_the_recharge_then_is_owed_then_the_next_recharge_pays_first(env):
    env.on(**{"orders.online_100": 1})
    env.buy("online_100")
    env.credits.update_settings({"plan": {"first_bonus_pct": 0}}, actor="staff")
    env.credits.topup(OWNER, paise=5000, purchase_id="r1", mode="live")
    env.credits.topup(OWNER, paise=90000, purchase_id="t1", mode="test")
    env.order()
    assert env.rows()[0] == ("plan", "", None)
    assert env.plans.online_ok(env.biz) == {"ok": True, "why": "over"}
    first, second = env.order(accept=False), env.order(accept=False)
    env.desk.confirm(env.biz, OWNER, first["id"])
    assert env.credits.balance(OWNER) == {"live": 5000 - 3540, "test": 90000}, "Rs 30 + 18%, also while AI charging is off"
    env.desk.confirm(env.biz, OWNER, second["id"])  # no money: this order still goes
    assert [r[1] for r in env.rows()] == ["", "taken", "owed"] and env.view()["owed_paise"] == 3540
    assert env.plans.online_ok(env.biz) == {"ok": False, "why": "owed"}
    with pytest.raises(PosError):
        env.order()
    assert any("ఆగాయి" in t for t in env.tick())
    env.credits.topup(OWNER, paise=10000, purchase_id="r2", mode="live")
    assert env.credits.balance(OWNER)["live"] == 1460 + 10000 - 3540 and env.plans.online_ok(env.biz)["ok"]
    assert any("మళ్ళీ మొదలయ్యాయి" in t for t in env.tick())
    env.desk.reject(env.biz, OWNER, second["id"], "gas finished")
    assert env.credits.balance(OWNER)["live"] == 1460 + 10000 and env.rows()[2][1] == "back"


def test_a_count_goes_back_only_when_the_goods_never_left_or_the_money_went_back(env):
    env.on()
    a, b = env.order(), env.order()
    env.desk.reject(env.biz, OWNER, a["id"], "no stock")
    env.desk.advance(env.biz, OWNER, b["id"], "handed")
    env.desk.reject(env.biz, OWNER, b["id"], "came back")
    assert [bool(r[2]) for r in env.rows()] == [True, False] and env.view()["term"]["used"] == 1
    with env.store._tx() as conn:
        op.money_returned(conn, b["id"], env.now)
    assert env.view()["term"]["used"] == 0
    with env.store._tx() as conn:  # the owner changes his mind: accepted again is counted again, once
        row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (a["id"],)).fetchone())
        op.stage_changed(conn, row, "accepted", env.now)
        op.stage_changed(conn, row, "accepted", env.now)
    assert env.view()["term"]["used"] == 1


def test_a_bill_that_came_back_whole_is_not_counted(env):
    env.on()
    made = env.order(items=[{"product_id": env.item, "qty": 2}])
    env.desk.advance(env.biz, OWNER, made["id"], "handed")
    bill = env.desk.bill(env.biz, OWNER, made["id"], [{"method": "cash", "amount_paise": 8000}])
    assert bill
    invoice = env.rows("SELECT invoice_id FROM pos_desk_orders WHERE invoice_id IS NOT NULL")[0][0]
    for n, counted in ((1, 1), (2, 0)):  # one plate back, then the other
        env.store.create_credit_note(env.biz, OWNER, invoice, {"client_txn_id": f"credit-{n:05d}", "reason": "cold", "lines": [{"line_no": 1, "qty_milli": 1000}], "refund": {"method": "cash", "full": True}})
        with env.store._tx() as conn:
            op.bill_returned(conn, invoice, env.now)
        assert env.view()["term"]["used"] == counted


def test_counting_never_fails_an_order(env, monkeypatch):
    env.on()
    monkeypatch.setattr(op, "count_order", lambda *a, **k: 1 / 0)
    monkeypatch.setattr(op, "online_ok", lambda *a, **k: 1 / 0)
    assert env.order()["stage"] in ("accepted", "preparing") and env.rows() == []


def test_a_running_month_keeps_what_it_was_sold_with(env):
    env.on()
    env.buy("online_100")
    env.on(**{"orders.online_100": 40, "over.paise": 9900, "credits.online_100": 10})
    term = env.view()["term"]
    assert (term["orders"], term["over_paise"]) == (100, 3000)
    assert next(t for t in env.plans.view(env.biz, OWNER)["terms"])["credits_paise"] == 300_00
    assert next(p for p in env.plans.view(env.biz, OWNER)["plans"] if p["code"] == "online_100")["orders"] == 40, "the next month is the new one"


def test_the_plans_page_gets_the_price_over_the_number_and_the_camera_hours(env):
    """Seen 2026-12-29: the page said "Rs 0 + GST" for an order over the plan, because the number was never sent."""
    plans = {p["code"]: p for p in env.plans.view(env.biz, OWNER)["plans"]}
    assert {c: plans[c]["over_paise"] for c in ("online_100", "online_300", "online_1000")} == dict.fromkeys(("online_100", "online_300", "online_1000"), 30_00)
    assert plans["online_300"]["a_day"] == {"camera": 600} and "a_day" not in plans["online_100"]


def test_families_do_not_replace_each_other_and_the_camera_goes_with_the_small_plan(env, monkeypatch):
    monkeypatch.setattr(sp, "PUT_AWAY", frozenset())  # a shop that took an old plan before they were put away
    env.on()
    with pytest.raises(sp.PlanError) as err:
        env.buy("camera_addon")
    assert err.value.code == "ADDON_NEEDS_PLAN"
    env.buy("shop_gold", "g")
    assert env.buy("online_100", "o")["plan_off_paise"] == 0
    env.buy("camera_addon", "c")
    for _ in range(50):
        env.order()
    up = env.buy("online_300", "o3")
    assert up["plan_off_paise"] == 1499_00, "half of the orders are used: half of the plan comes off"
    assert {t["code"] for t in env.plans.view(env.biz, OWNER)["terms"]} == {"shop_gold", "camera_addon", "online_300"}
    env.plans.refund("o3")
    assert env.view()["term"]["code"] == "online_100"


def test_the_camera_has_a_day_limit(env):
    env.on(**{"camera.online_300": 60})
    env.plans.update_settings({"state": "test"}, actor="s")
    with closing(sqlite3.connect(env.path)) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS billing_testers (user_id TEXT PRIMARY KEY)")
        conn.execute("INSERT INTO billing_testers VALUES(?)", (OWNER,))
        conn.commit()
    env.buy("online_300")
    assert env.plans.allow(env.biz, "camera", "a", n=60)["source"] == "plan"
    with pytest.raises(sp.PlanError):
        env.plans.allow(env.biz, "camera", "b")
    env.now += timedelta(days=1)
    assert env.plans.allow(env.biz, "camera", "c")["source"] == "plan"


def test_settings_keep_what_they_do_not_know_and_refuse_what_is_not_ready(env):
    with closing(sqlite3.connect(env.path)) as conn:
        conn.execute("INSERT INTO shop_plan_settings VALUES(1, ?, 's', '')", (json.dumps({"later_thing": 5, "online": {"new.box": 1}}),))
        conn.commit()
    with pytest.raises(sp.PlanError) as err:
        env.plans.update_settings({"online": {"state": "on"}}, actor="s")
    assert err.value.code == "play_not_ready"
    with pytest.raises(sp.PlanError) as err:
        env.plans.update_settings({"online": {"gst.food_by_app": True}}, actor="s")
    assert err.value.code == "gst_details_missing"
    for bad in ({"over.paise": -1}, {"what": 1}, {"trial.days": "x"}):
        with pytest.raises(sp.PlanError):
            env.plans.update_settings({"online": bad}, actor="s")
    out = env.on(**{"trial.days": 10})
    assert out["online"]["trial.days"] == 10 and out["online"]["trial.orders"] == 50
    kept = json.loads(env.rows("SELECT data FROM shop_plan_settings")[0][0])
    assert kept["later_thing"] == 5 and kept["online"]["new.box"] == 1
    with pytest.raises(sp.PlanError):  # Play billing off again while the online plans are on
        env.plans.update_settings({"play_ready": False}, actor="s")


def test_state_test_is_only_for_billing_testers_and_leaves_the_real_trial(env):
    env.plans.update_settings({"online": {"state": "test"}}, actor="s")
    assert env.plans.online_ok(env.biz)["why"] == "off"
    with closing(sqlite3.connect(env.path)) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS billing_testers (user_id TEXT PRIMARY KEY)")
        conn.execute("INSERT INTO billing_testers VALUES(?)", (OWNER,))
        conn.commit()
    assert env.plans.start_trial(env.biz)["state"] == "started"
    env.now += timedelta(days=20)
    assert env.plans.online_ok(env.biz)["why"] == "trial_over"
    env.on()
    assert env.plans.start_trial(env.biz)["state"] == "started"


def test_gst_sums():
    assert op.gst_of(2999_00, 1800) == 539_82 and op.gst_of(3000, 1800) == 540 and op.gst_of(-5, 1800) == 0
    assert op.food_gst_inside(105_00) == 500 and op.food_gst_inside(0) == 0


def test_a_shoppers_day_of_talk(env):
    env.on(**{"talk.free_a_day": 2, "talk.voice_free_a_day": 1})
    assert op.talk_left(env.path, BUYER, env.now) == {"answers": True, "voice": True}
    op.talked(env.path, BUYER, env.now, spoken=True)
    assert op.talk_left(env.path, BUYER, env.now) == {"answers": True, "voice": False}
    op.talked(env.path, BUYER, env.now, spoken=False)
    assert op.talk_left(env.path, BUYER, env.now)["answers"] is False
    assert op.talk_left(env.path, BUYER, env.now + timedelta(days=1))["answers"]
    with closing(sqlite3.connect(env.path)) as conn:
        op.erase_in(conn, BUYER)
        assert not conn.execute("SELECT 1 FROM talk_days").fetchone()


def test_the_seller_says_it_before_they_choose(env):
    from app.services import counter_talk as ct

    env.on(**{"trial.orders": 1})
    assert not any("NO online" in k for k in ct.shop_now(env.desk, BUYER, door="phone", code=env.biz)["known"])
    env.order()
    assert any("NO online" in k for k in ct.shop_now(env.desk, BUYER, door="phone", code=env.biz)["known"])
    assert not any("NO online" in k for k in ct.shop_now(env.desk, OWNER, door="desk", business_id=env.biz)["known"])
    assert ct.over_for_today({"name": "x", "phone": "94"}, "te")["reply"].endswith("94.")


def test_a_camera_minute_is_one_however_many_pictures_and_the_day_ends(env, monkeypatch):
    from types import SimpleNamespace

    from fastapi import HTTPException

    from app.api.routes import shop_plans as routes
    from app.services import push_service

    told = []
    monkeypatch.setattr(push_service, "push_service", lambda _c: SimpleNamespace(notify_async=lambda user, **k: told.append((user, k["event_key"]))))
    container = SimpleNamespace(settings=SimpleNamespace(database_path=env.path), shop_plans=env.plans)
    routes.camera_minute(container, env.biz)  # the switch is off: nobody is stopped
    env.on(**{"camera.online_300": 2})
    env.buy("online_300")
    for _picture in range(5):
        routes.camera_minute(container, env.biz)
    env.now += timedelta(minutes=1)
    routes.camera_minute(container, env.biz)
    env.now += timedelta(minutes=1)
    with pytest.raises(HTTPException) as over:
        routes.camera_minute(container, env.biz)
    assert over.value.status_code == 402 and told == [(OWNER, f"camera_minutes:{env.biz}:2026-12-28")]
    env.now += timedelta(days=1)
    routes.camera_minute(container, env.biz)
