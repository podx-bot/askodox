"""Camera eyes phase 2 (owner 2026-12-11, docs/designs/camera-eyes-2/): places for EVERY business from its kind AND
its ways of working (no AI guess where children / patients are), the selling scale's weighings turned into bills only
row by row on the owner's yes (item price + tax from the store, the weighing's own time, marked camera estimate,
never on a closed day), table sittings from the camera only after the owner's yes and only ever undoing its own,
a check-in reminder that never marks attendance, fixed tray words per hint, and the after-midnight night window."""

from datetime import datetime, timedelta

import pytest

from app.services import business_kit
from app.services import camera_eyes as ce
from app.services.camera_eyes import CameraEyes, EyesError
from app.services.pos_attendance import PosAttendance
from app.services.pos_closing_time import PosClosingTime
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore, TEMPLATES
from app.services.pos_table_watch import PosTableWatch

OWNER, MANAGER, CASHIER, COOK = "owner-1", "9300004001", "9300004003", "9300004005"
NOON = datetime(2026, 12, 11, 12, 0, tzinfo=ce.IST)


class FakePush:
    def __init__(self):
        self.notes = []

    def notify_async(self, user, **kw):
        self.notes.append((user, kw))


def _shop(tmp_path, monkeypatch, template="meat_fish", at=NOON):
    clock = {"now": at}
    store = PosStore(str(tmp_path / "t.db"), clock=lambda: clock["now"])
    biz = store.create_business(OWNER, {"name": "Shop", "state_code": "37", "template": template,
                                        "invoice_prefix": "SH"})["id"]
    store.set_member(biz, OWNER, MANAGER, "manager")
    store.set_member(biz, OWNER, CASHIER, "cashier")
    monkeypatch.setattr(ce, "_now", lambda: clock["now"])
    return CameraEyes(str(tmp_path / "t.db"), store), store, biz, clock


# ------------------------------------------------------------------------------------------------ plans
def _keys(plan):
    return [p["key"] for p in plan["places"]]


def test_every_kit_sub_category_gets_places_and_the_right_privacy():
    seen = 0
    for cat in business_kit.DEFAULT_CATEGORIES:
        for sub in cat["subs"]:
            seen += 1
            plan = ce.plan_for(sub.get("kind") or "general", sub["flows"], [sub["key"]])
            keys = _keys(plan)
            assert keys and keys[-1] == "night", sub["key"]
            assert "staff" in keys and "drawer" in keys, sub["key"]
            staff = next(p for p in plan["places"] if p["key"] == "staff")
            assert staff["opt_in"] and not staff["default_on"], "watching a staff spot is the owner's own yes"
            if cat["key"] in ("health", "education") or {"7", "9"} & set(sub["flows"]):
                assert plan["no_guess"], f"{sub['key']}: children / patients never go to an AI guess"
            if "2" in sub["flows"]:
                assert "table" in keys, sub["key"]
            if "6" in sub["flows"]:
                assert "door" in keys and "counter" in keys, sub["key"]
            if "9" in sub["flows"]:
                assert "queue" in keys and plan["private_rooms"], sub["key"]
            if sub["key"] in ce.PRIVATE_SUBS:
                assert "chair" not in keys, f"{sub['key']}: rooms are never watched as chairs"
    assert seen > 200
    gym = ce.plan_for("general", business_kit.sub("gym")["flows"], ["gym"])
    assert "floor" in _keys(gym)
    tuition = business_kit.sub("tuition")
    assert "floor" in _keys(ce.plan_for("general", tuition["flows"], ["tuition"]))
    salon = ce.plan_for("salon", ["3"], ["salon"])
    assert "chair" in _keys(salon) and salon["private_rooms"]
    garage = ce.plan_for("repair", ["4"], ["car_repair"])
    assert "bay" in _keys(garage)


def test_selling_scale_is_on_only_where_loose_goods_are_the_rule():
    for kind in TEMPLATES:
        assert kind in ce.PLANS
    scale = lambda plan: next((p for p in plan["places"] if p["key"] == "counter_scale"), None)  # noqa: E731
    assert scale(ce.plan_for("meat_fish"))["default_on"]
    assert scale(ce.plan_for("vegetables"))["default_on"]
    assert scale(ce.plan_for("kirana")) and not scale(ce.plan_for("kirana"))["default_on"], "packed goods: offered"
    assert scale(ce.plan_for("general")) is None
    assert scale(ce.plan_for("general", has_weighed=True)) is not None, "any shop that sells by kg gets it offered"
    assert ce.plan_for("wholesale")["scale_max_kg"] == 500 and ce.plan_for("kirana")["scale_max_kg"] == 50


def test_plan_lists_tables_and_kg_items_and_guess_is_refused_where_no_guess(tmp_path, monkeypatch):
    eyes, store, biz, _ = _shop(tmp_path, monkeypatch)
    kg = store.add_product(biz, OWNER, {"name": "Chicken", "unit": "kg", "price_paise": 24000})["id"]
    store.add_product(biz, OWNER, {"name": "Eggs", "unit": "pcs", "price_paise": 700})
    out = eyes.plan(biz, OWNER)
    assert out["products_kg"] == [{"id": kg, "name": "Chicken", "unit": "kg", "price_paise": 24000}]
    assert out["business_day"]["day"] == "2026-12-11"
    monkeypatch.setattr(CameraEyes, "_plan", lambda self, b: {**ce.plan_for("general", ["9"], ["clinic"])})
    with pytest.raises(EyesError) as caught:
        eyes.guess(biz, OWNER, b"jpeg", "image/jpeg", object())
    assert caught.value.code == "no_guess"
    monkeypatch.setattr(CameraEyes, "_plan", lambda self, b: {**ce.plan_for("salon", ["3"], ["salon"])})
    with pytest.raises(EyesError) as caught:  # trial / treatment rooms (owner 2026-12-22)
        eyes.guess(biz, OWNER, b"jpeg", "image/jpeg", object())
    assert caught.value.code == "no_guess"


# ------------------------------------------------------------------------------------------------ night window
def test_night_window_after_midnight_closing_and_business_day():
    at = datetime(2026, 12, 11, 23, 0, tzinfo=ce.IST)
    start, end = ce.guard_window("01:30", "07:00", at)
    assert start.isoformat().startswith("2026-12-12T01:30") and end.isoformat().startswith("2026-12-12T07:00")
    late = datetime(2026, 12, 12, 1, 0, tzinfo=ce.IST)  # a sale at 01:00 is still the 11th's business day
    assert ce.business_day("01:30", "07:00", late)["day"] == "2026-12-11"
    start, end = ce.guard_window("22:00", "06:00", datetime(2026, 12, 11, 2, 0, tzinfo=ce.IST))
    assert start.isoformat().startswith("2026-12-10T22:00") and end.isoformat().startswith("2026-12-11T06:00")
    # the morning belongs to the new day, the night to the day that just ended
    morning = ce.business_day("22:00", "06:00", datetime(2026, 12, 11, 9, 30, tzinfo=ce.IST))
    assert morning["day"] == "2026-12-11" and morning["to"].startswith("2026-12-11T22:00")
    assert ce.business_day("22:00", "06:00", datetime(2026, 12, 12, 3, 0, tzinfo=ce.IST))["day"] == "2026-12-11"
    assert ce.business_day("01:30", "07:00", datetime(2026, 12, 12, 10, 0, tzinfo=ce.IST))["day"] == "2026-12-12"


# ------------------------------------------------------------------------------------------------ sales (F1)
def _sales_shop(tmp_path, monkeypatch):
    eyes, store, biz, clock = _shop(tmp_path, monkeypatch)
    kg = store.add_product(biz, OWNER, {"name": "Chicken", "unit": "kg", "price_paise": 24000})["id"]
    g = store.add_product(biz, OWNER, {"name": "Masala", "unit": "g", "price_paise": 100})["id"]
    pcs = store.add_product(biz, OWNER, {"name": "Eggs", "unit": "pcs", "price_paise": 700})["id"]
    return eyes, store, biz, clock, kg, g, pcs


def test_weighing_becomes_a_paid_bill_at_its_own_time_marked_camera(tmp_path, monkeypatch):
    eyes, store, biz, clock, kg, g, pcs = _sales_shop(tmp_path, monkeypatch)
    rows = [{"key": "w001", "at": "2026-12-11T09:15:00+05:30", "kg": 1.25, "product_id": kg, "method": "cash"},
            {"key": "w002", "at": "2026-12-11T10:00:00+05:30", "kg": 0.2, "product_id": g, "method": "upi"},
            {"key": "w003", "at": "2026-12-11T10:05:00+05:30", "kg": 1, "product_id": pcs, "method": "cash"}]
    out = eyes.sales_bills(biz, MANAGER, "2026-12-11", rows)
    assert [m["key"] for m in out["made"]] == ["w001", "w002"]
    assert out["failed"] == [{"key": "w003", "reason": "product"}], "only kg / g items become camera bills"
    bill = store.invoice(biz, OWNER, out["made"][0]["invoice_id"])
    # The same moment; kept in world time like every bill (2026-12-28).
    assert datetime.fromisoformat(bill["issued_at"]) == datetime(2026, 12, 11, 9, 15, tzinfo=ce.IST) and bill["offline"]
    line = bill["lines"][0]
    assert line["qty_milli"] == 1250 and line["weight"]["source"] == "camera_estimate"
    grand = bill["totals"]["grand_total_paise"]
    assert grand == 30000 and bill["paid_paise"] == grand and bill["balance_paise"] == 0
    masala = store.invoice(biz, OWNER, out["made"][1]["invoice_id"])["lines"][0]
    assert masala["qty_milli"] == 200_000, "200 g of a gram-priced item"
    again = eyes.sales_bills(biz, MANAGER, "2026-12-11", rows[:1])
    assert again["already"] == ["w001"] and not again["made"], "the same weighing never bills twice"
    other = eyes.sales_bills(biz, MANAGER, "2026-12-11", [{**rows[0], "method": "upi"}])
    assert other["already"] == ["w001"], "a different method for the same weighing is not a second bill"


def test_weighed_lines_include_cancelled_and_own_camera_bills(tmp_path, monkeypatch):
    eyes, store, biz, clock, kg, g, pcs = _sales_shop(tmp_path, monkeypatch)
    store.create_invoice(biz, CASHIER, {"client_txn_id": "counter-0001", "lines": [
        {"product_id": kg, "qty_milli": 0, "weight": {"gross_milli": 2100, "tare_milli": 100, "source": "scale"}},
        {"product_id": pcs, "qty_milli": 6000}],
        "payments": [{"method": "cash", "amount_paise": 48000 + 4200}]})
    eyes.sales_bills(biz, OWNER, "2026-12-11", [{"key": "abcd", "at": "2026-12-11T11:00:00+05:30", "kg": 0.5,
                                                 "product_id": kg, "method": "cash"}])
    out = eyes.weighed(biz, MANAGER, "2026-12-11")
    assert sorted((l["kg"], l["txn"].startswith("eyes-")) for l in out["lines"]) == [(0.5, True), (2.0, False)]
    assert not out["closed"]
    with pytest.raises(EyesError):
        eyes.weighed(biz, CASHIER, "2026-12-11")


def test_closed_day_wrong_day_and_cashier_cannot_make_camera_bills(tmp_path, monkeypatch):
    eyes, store, biz, clock, kg, g, pcs = _sales_shop(tmp_path, monkeypatch)
    row = {"key": "late1", "at": "2026-12-10T19:00:00+05:30", "kg": 1, "product_id": kg, "method": "cash"}
    assert eyes.sales_bills(biz, OWNER, "2026-12-11", [row])["failed"] == [{"key": "late1", "reason": "at"}]
    with pytest.raises(EyesError) as caught:
        eyes.sales_bills(biz, CASHIER, "2026-12-11", [row])
    assert caught.value.code == "permission"
    store.close_day(biz, OWNER, {"local_date": "2026-12-10", "counted_cash_paise": 0})
    with pytest.raises(EyesError) as caught:
        eyes.sales_bills(biz, OWNER, "2026-12-10", [row])
    assert caught.value.code == "day_closed"
    assert eyes.weighed(biz, OWNER, "2026-12-10")["closed"]


def test_user_bills_cannot_claim_a_camera_weight():
    from app.api.routes.pos import WeightIn

    with pytest.raises(Exception):
        WeightIn(gross_milli=1000, source="camera")


# ------------------------------------------------------------------------------------------------ tables (F5)
def _table_shop(tmp_path, monkeypatch):
    eyes, store, biz, clock = _shop(tmp_path, monkeypatch, template="restaurant")
    rest = PosRestaurant(store)
    t1 = rest.add_table(biz, OWNER, {"name": "T1"})["id"]
    secret = eyes.register_device(biz, OWNER)["secret"]
    return eyes, store, rest, biz, clock, t1, secret


def test_camera_sits_a_table_only_in_a_shop_with_table_orders_and_ends_only_its_own(tmp_path, monkeypatch):
    eyes, store, rest, biz, clock, t1, secret = _table_shop(tmp_path, monkeypatch)
    with pytest.raises(EyesError) as caught:
        eyes.table_sat(biz, OWNER, secret, t1)
    assert caught.value.code == "no_table_orders"
    item = store.add_product(biz, OWNER, {"name": "Idli", "unit": "plate", "price_paise": 4000})["id"]
    order = rest.open_order(biz, OWNER, {"table_id": t1})
    rest.add_items(biz, OWNER, order["id"], [{"product_id": item, "qty_milli": 1000}])
    assert not eyes.table_sat(biz, OWNER, secret, t1)["changed"], "a table with an open order is already taken"
    rest.bill(biz, OWNER, order["id"], {"client_txn_id": "bill-t1-0001", "include_unsent": True,
                                        "payments": [{"method": "cash", "amount_paise": 4000}]})
    watch = PosTableWatch(store, clock=lambda: clock["now"])
    watch.sync(biz)
    assert not eyes.table_sat(biz, OWNER, secret, t1)["changed"], "15 minutes after a turn people are still leaving"
    clock["now"] += timedelta(minutes=20)
    assert eyes.table_sat(biz, OWNER, secret, t1)["changed"]
    assert eyes.table_left(biz, OWNER, secret, t1)["changed"]
    assert watch.report(biz, OWNER)["camera_left"] == 1 and watch.report(biz, OWNER)["left_without_order"] == 0
    watch.sat(biz, t1)  # a customer's QR sitting
    assert not eyes.table_left(biz, OWNER, secret, t1)["changed"], "the camera never ends a QR sitting"
    with pytest.raises(EyesError):
        eyes.table_sat(biz, OWNER, "wrong-secret", t1)


def test_table_calls_are_capped_and_refused_at_night(tmp_path, monkeypatch):
    eyes, store, rest, biz, clock, t1, secret = _table_shop(tmp_path, monkeypatch)
    rest.open_order(biz, OWNER, {"table_id": t1})  # the shop takes table orders
    monkeypatch.setattr(ce, "TABLE_CALLS_A_DAY", 3)
    for _ in range(3):
        eyes.table_sat(biz, OWNER, secret, t1)
    with pytest.raises(EyesError) as caught:
        eyes.table_sat(biz, OWNER, secret, t1)
    assert caught.value.code == "daily_cap"
    clock["now"] = datetime(2026, 12, 11, 23, 30, tzinfo=ce.IST)
    with pytest.raises(EyesError) as caught:
        eyes.table_left(biz, OWNER, secret, t1)
    assert caught.value.code == "night"


# ------------------------------------------------------------------------------------------------ attendance (F3)
def test_remind_after_start_time_once_a_day_never_marks(tmp_path, monkeypatch):
    eyes, store, biz, clock = _shop(tmp_path, monkeypatch, template="kirana")
    store.set_member(biz, OWNER, COOK, "cashier", label="Ravi")
    pushes = []
    att = PosAttendance(store, notify=lambda *a: pushes.append(a), clock=lambda: clock["now"])
    att.today(biz, CASHIER)  # the cashier opened ASKODOX once: their staff row has their account
    clock["now"] = datetime(2026, 12, 11, 9, 5, tzinfo=ce.IST)
    with pytest.raises(PosError) as caught:
        att.remind(biz, OWNER)
    assert caught.value.code == "too_early"
    clock["now"] = datetime(2026, 12, 11, 9, 40, tzinfo=ce.IST)
    with pytest.raises(PosError):
        att.remind(biz, CASHIER)
    out = att.remind(biz, MANAGER)
    assert out["sent"] >= 1 and out["no_app"] == ["Ravi"], "people with no app are named for the boss to tell"
    assert pushes and pushes[0][4].startswith("att_remind:") and "/staff/checkin" in pushes[0][3]
    again = att.remind(biz, OWNER)
    assert again["sent"] == 0 and len(again["already"]) == out["sent"], "once a person a day"
    assert all(p["today"] is None for p in att.today(biz, OWNER)["people"]), "a reminder never marks attendance"
    att.set_holiday(biz, OWNER, "2026-12-12", "Festival")
    clock["now"] = datetime(2026, 12, 12, 10, 0, tzinfo=ce.IST)
    with pytest.raises(PosError) as caught:
        att.remind(biz, OWNER)
    assert caught.value.code == "holiday"


# ------------------------------------------------------------------------------------------------ hints
def test_hint_picks_fixed_words_and_its_own_key(tmp_path, monkeypatch):
    eyes, store, biz, clock = _shop(tmp_path, monkeypatch)
    secret = eyes.register_device(biz, OWNER)["secret"]
    push = FakePush()
    eyes.relay_put(biz, OWNER, secret, "abc", push, hint="day_report")
    eyes.relay_put(biz, OWNER, secret, "abd", push, hint="day_report")
    keys = {kw["event_key"] for _, kw in push.notes}
    assert keys == {f"camera_eyes:day_report:{biz}:20261211"}, "a day report key is once a day"
    assert "report" in push.notes[0][1]["body"]
    push.notes.clear()
    eyes.relay_put(biz, OWNER, secret, "abe", push, hint="something-else")
    assert push.notes == [], "an unknown hint is no news"


def test_a_camera_that_sees_nothing_is_told_at_once_and_a_second_one_ten_minutes_later_too(tmp_path, monkeypatch):
    """Owner 2026-12-28 (docs/designs/four-videos/camera_stays.md)."""
    from app.api.routes.camera_eyes import BoxIn

    assert BoxIn(box="abc", hint="blind").hint == "blind"
    eyes, _store, biz, clock = _shop(tmp_path, monkeypatch)
    secret = eyes.register_device(biz, OWNER)["secret"]
    push = FakePush()
    eyes.relay_put(biz, OWNER, secret, "a", push, news=True, hint="blind")
    clock["now"] += timedelta(minutes=11)
    eyes.relay_put(biz, OWNER, secret, "b", push, news=True, hint="blind")
    assert {u for u, _ in push.notes} == {OWNER, MANAGER} and len({kw["event_key"] for _, kw in push.notes}) == 2
    assert all("కనిపించడం లేదు" in kw["body"] and kw["route"].endswith("/camera-eyes") for _, kw in push.notes)
