"""The 5% GST of restaurant food ordered online: the app pays it (CGST s. 9(5)), behind a switch that is off."""
import json

import pytest

from app.services import food_gst
from app.services import plan_invoice
from app.services import shop_plans as sp
from tests.test_online_plans import OWNER, Env

pytestmark = pytest.mark.usefixtures("plans_shown")  # as from April; hidden till then: test_plans_hidden.py

GSTIN = "37AAAAA0000A1Z"


@pytest.fixture()
def env(tmp_path, monkeypatch):
    out = Env(str(tmp_path / "g.db"))
    monkeypatch.setattr(plan_invoice, "lacks", lambda _db: [])
    return out


def hotel(env, *, registration="regular", includes=False, template="restaurant"):
    from app.services import pos_tax

    data = {"name": "Sri Tiffins", "state_code": "37", "phone": "9400000702", "template": template, "registration_type": registration}
    if registration != "unregistered":
        data["gstin"] = GSTIN + pos_tax.gstin_check_char(GSTIN)
    biz = env.store.create_business(OWNER, data)["id"]
    env.item = env.store.add_product(biz, OWNER, {"name": "Dosa", "unit": "plate", "price_paise": 10000, "rate_bp": 500, "price_includes_tax": includes})["id"]
    env.desk.set_order_rules(biz, OWNER, {"auto_accept": False})
    return biz


def food_on(env, **boxes):
    env.plans.update_settings({"online": {"gst.food_by_app": True, **boxes}}, actor="s")


def bill(env, biz, **more):
    order = env.order(biz=biz, **more)
    env.desk.bill(biz, OWNER, order["id"], pay_full={"method": "cash"})
    with env.store._connect() as conn:
        found = conn.execute("SELECT invoice_id FROM pos_desk_orders WHERE id = ?", (order["id"],)).fetchone()[0]
    return env.store.invoice(biz, OWNER, found)


def owed(env):
    return env.rows("SELECT paise, money FROM gst_owed ORDER BY at, paise DESC")


def test_the_switch_waits_for_our_own_gst_details(tmp_path):
    env = Env(str(tmp_path / "x.db"))
    with pytest.raises(sp.PlanError) as err:
        food_on(env)
    assert err.value.code == "gst_details_missing" and env.plans.settings()["online"]["gst.food_by_app"] is False


def test_off_changes_nothing(env):
    paper = bill(env, hotel(env))
    assert paper["title"] == "Tax Invoice" and paper["totals"]["tax_paise"] == 500 and paper["gst_note"] == ""
    assert "gst_by_app_paise" not in paper["totals"]


@pytest.mark.parametrize("registration,includes,total,gst", [("regular", False, 105_00, 5_00), ("regular", True, 100_00, 4_76), ("unregistered", False, 100_00, 4_76)])
def test_the_customer_pays_the_same_and_the_shop_bills_no_gst(env, registration, includes, total, gst):
    biz = hotel(env, registration=registration, includes=includes)
    before = bill(env, biz)["totals"]["grand_total_paise"]
    food_on(env)
    env.credits.topup(OWNER, paise=100_00, purchase_id="r1", mode="live")
    had = env.credits.balance(OWNER)["live"]
    paper = bill(env, biz)
    assert paper["totals"]["grand_total_paise"] == before == total
    assert paper["totals"]["tax_paise"] == 0 and paper["totals"]["gst_by_app_paise"] == gst and paper["title"] == "Bill"
    assert "section 9(5)" in paper["gst_note"] and f"{gst / 100:.2f}" in paper["gst_note"]
    assert owed(env) == [(gst, "taken")] and env.credits.balance(OWNER)["live"] == had - gst
    summary = env.store.gst_summary(biz, OWNER, paper["local_date"], paper["local_date"])
    assert any(r["category"] == "by_app" and r["cgst_paise"] == 0 for r in summary["by_rate"])


def test_only_a_restaurants_online_food(env):
    food_on(env)
    other = hotel(env, template="kirana")
    assert bill(env, other)["totals"]["tax_paise"] == 500
    biz = hotel(env)
    made = env.desk.place(OWNER, None, {"items": [{"product_id": env.item, "qty": 1}], "kind": "takeaway", "client_txn_id": "txn-counter-9"}, business_id=biz, source="counter")
    if made["stage"] == "placed":
        env.desk.confirm(biz, OWNER, made["id"])
    env.desk.bill(biz, OWNER, made["id"], pay_full={"method": "cash"})
    with env.store._connect() as conn:
        totals = json.loads(conn.execute("SELECT i.totals FROM pos_invoices i JOIN pos_desk_orders d ON d.invoice_id = i.id WHERE d.id = ?", (made["id"],)).fetchone()[0])
    assert totals["tax_paise"] == 500 and "gst_by_app_paise" not in totals


def test_what_a_hotel_only_passes_on_stays_its_own(env):
    lines = [{"rate_bp": 500, "category": "taxable", "unit_price_paise": 100_00, "discount_paise": 0},
             {"rate_bp": 1800, "category": "taxable", "unit_price_paise": 20_00}, {"rate_bp": 0, "category": "exempt", "unit_price_paise": 5_00}]
    out = food_gst.move(lines, "regular")
    assert [x["category"] for x in out] == ["by_app", "taxable", "exempt"] and out[0]["unit_price_paise"] == 105_00 and out[1:] == lines[1:]


def test_no_recharge_is_owed_then_stops_online_orders_and_a_recharge_pays_it(env):
    biz = hotel(env)
    food_on(env, **{"gst.owed_most": 6})
    bill(env, biz)
    assert owed(env) == [(500, "owed")] and env.plans.online_ok(biz)["ok"], "under the owner's limit nothing stops"
    bill(env, biz)
    assert env.plans.online_ok(biz) == {"ok": False, "why": "food_gst"}
    said = env.tick()
    assert any("5% GST" in str(x) for x in said)
    env.credits.topup(OWNER, paise=50_00, purchase_id="r2", mode="live")
    assert {m for _p, m in owed(env)} == {"taken"} and env.plans.online_ok(biz)["ok"]


def test_goods_that_come_back_take_their_gst_back(env):
    biz = hotel(env)
    food_on(env)
    env.credits.topup(OWNER, paise=100_00, purchase_id="r3", mode="live")
    had = env.credits.balance(OWNER)["live"]
    paper = bill(env, biz)
    note = env.store.create_credit_note(biz, OWNER, paper["id"], {"client_txn_id": "note-00001", "reason": "cold", "lines": [{"line_no": 1, "qty_milli": 1000}],
                                                                "refund": {"method": "cash", "full": True}})
    assert note["totals"]["grand_total_paise"] == 105_00 and note["totals"]["gst_by_app_paise"] == 500
    assert sorted(owed(env)) == [(-500, "taken"), (500, "taken")] and env.credits.balance(OWNER)["live"] == had
    second = bill(env, biz)
    env.store.cancel_invoice(biz, OWNER, second["id"], "mistake")
    assert sum(p for p, _m in owed(env)) == 0 and env.credits.balance(OWNER)["live"] == had


def test_the_total_agreed_before_the_order_is_the_total_billed(env):
    biz = hotel(env)
    food_on(env)
    with env.store._tx() as conn:
        said = env.desk._bill_total(conn, biz, [{"product_id": env.item, "qty_milli": 3000}], "takeaway", "shop_link")
        assert not conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'gst_owed'").fetchone() or not conn.execute("SELECT 1 FROM gst_owed").fetchone(), "a question about the price writes nothing"
    assert said == 315_00
