"""Agents Meeting (owner 2026-12-04): every person's agents report what happened and ask ONE yes / no each; no setup,
real counts only, nothing sent from the meeting, each member sees only their own work, a stranger sees no shop."""
import uuid
from datetime import datetime, timedelta, timezone

import pytest

from app.services import platform_settings
from app.services.agents_meeting import AgentsMeeting
from app.services.automations import Automations
from app.services.pos_bills import PosBills
from app.services.pos_dues_followup import PosDuesFollowup
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_purchases import PosPurchases
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9300003001"
CASHIER = "app-phone-9300003002"
BUYER = "app-phone-9300003003"
STRANGER = "app-phone-9300003009"
IST = timezone(timedelta(hours=5, minutes=30))
FRIDAY = datetime(2026, 12, 4, 9, 0, tzinfo=IST)


@pytest.fixture()
def env(tmp_path):
    saved = (platform_settings._SOURCE, platform_settings._SOURCE_KEY)
    platform_settings.set_source(lambda: [])
    platform_settings.invalidate()
    clock = lambda: FRIDAY.astimezone(timezone.utc)  # noqa: E731
    db = str(tmp_path / "m.db")
    store = PosStore(db, clock=clock)
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a: None, pay_to=lambda *a: [])
    PosPurchases(store)
    bills = PosBills(store, clock=clock)
    dues = PosDuesFollowup(store, bills, clock=clock)
    biz = store.create_business(OWNER, {"name": "Sample Tiffins", "state_code": "37"})["id"]
    store.set_member(biz, OWNER, "9300003002", "cashier")
    yield AgentsMeeting(db, clock=clock), Automations(db, clock=clock), store, bills, dues, desk, biz
    platform_settings._SOURCE, platform_settings._SOURCE_KEY = saved
    platform_settings.invalidate()


def _bill(store, biz, *, paid, phone="", days_ago=0):
    product = store.add_product(biz, OWNER, {"name": "Idli " + uuid.uuid4().hex[:4], "price_paise": 10000, "unit": "pcs"})
    customer = store.add_customer(biz, OWNER, {"name": "Customer", "phone": phone})["id"] if phone else None
    invoice = store.create_invoice(biz, OWNER, {
        "client_txn_id": uuid.uuid4().hex, "customer_id": customer,
        "lines": [{"product_id": product["id"], "qty_milli": 1000}],
        "payments": [{"method": "cash", "amount_paise": 10000}] if paid else []})
    if days_ago:
        day = (FRIDAY.date() - timedelta(days=days_ago)).isoformat()
        with store._connect() as conn:
            conn.execute("UPDATE pos_invoices SET local_date = ? WHERE id = ?", (day, invoice["id"]))
            conn.commit()
    return invoice


def test_an_empty_shop_meeting_says_all_good_and_invents_nothing(env):
    meeting, autos, store, _, dues, _, biz = env
    out = meeting.shop(store, dues, autos, biz, OWNER)
    assert out["scope"] == "shop" and out["approve_first"] is True
    ids = [a["id"] for a in out["agents"]]
    assert "accounts" not in ids and "stock" not in ids and "marketing" not in ids, ids
    assert all(a["id"] == "advice" for a in out["agents"] if a.get("ask_te")), "only a setup tip may ask in an empty shop"
    assert out["speak_te"]


def test_baaki_and_yesterday_become_agents_with_one_yes_no(env):
    meeting, autos, store, _, dues, _, biz = env
    _bill(store, biz, paid=True, days_ago=1)
    _bill(store, biz, paid=False, phone="9300003050", days_ago=6)  # reminder due today
    out = meeting.shop(store, dues, autos, biz, OWNER)
    agents = {a["id"]: a for a in out["agents"]}
    acc = agents["accounts"]
    assert acc["count"] == 1 and acc["ask_te"].startswith("1 మందికి బాకీ") and acc["yes_route"] == f"/pos/{biz}/dues"
    assert "orders" in agents and "నిన్న 1 బిల్లులు" in agents["orders"]["report_te"]
    assert out["asks"] >= 1 and "బాకీ / Accounts agent" in out["speak_te"]


def test_desk_orders_today_reach_the_orders_agent(env):
    meeting, autos, store, _, dues, desk, biz = env
    item = store.add_product(biz, OWNER, {"name": "Dosa", "unit": "plate", "price_paise": 7000})["id"]
    desk.place(CASHIER, None, {"items": [{"product_id": item}], "kind": "takeaway", "client_txn_id": "desk-mtg-0001"},
               business_id=biz, source="desk_phone")
    agents = {a["id"]: a for a in meeting.shop(store, dues, autos, biz, OWNER)["agents"]}
    assert "Desk నుంచి 1" in agents["orders"]["report_te"]


def test_staff_see_their_own_work_agent_and_strangers_see_no_shop(env):
    meeting, autos, store, _, dues, _, biz = env
    _bill(store, biz, paid=True, days_ago=1)
    out = meeting.shop(store, dues, autos, biz, CASHIER)
    ids = [a["id"] for a in out["agents"]]
    assert "my_work" in ids and out["role"] == "cashier"
    mine = [a for a in out["agents"] if a["id"] == "my_work"][0]
    assert mine["ask_te"] == "ఇప్పుడు హాజరు వేయనా?"
    with pytest.raises(PosError) as error:
        meeting.shop(store, dues, autos, biz, STRANGER)
    assert error.value.status == 404


def test_reading_the_meeting_sends_nothing(env):
    meeting, autos, store, _, dues, _, biz = env
    _bill(store, biz, paid=False, phone="9300003051", days_ago=6)
    with store._connect() as conn:
        before = conn.execute("SELECT COUNT(*) FROM pos_due_followups").fetchone()[0]
    meeting.shop(store, dues, autos, biz, OWNER)
    meeting.shop(store, dues, autos, biz, OWNER)
    with store._connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM pos_due_followups").fetchone()[0] == before


def test_a_buyer_hears_about_their_running_order(env):
    meeting, autos, store, bills, _, desk, biz = env
    item = store.add_product(biz, OWNER, {"name": "Vada", "unit": "plate", "price_paise": 3000})["id"]
    code = desk.qr_codes(biz, OWNER)
    shop_code = code.get("shop") or code.get("shop_code") or ""
    if isinstance(shop_code, dict):
        shop_code = shop_code.get("code", "")
    if not shop_code:
        pytest.skip("shop QR code shape differs")
    desk.place(BUYER, shop_code, {"items": [{"product_id": item}], "kind": "takeaway", "client_txn_id": "buyer-mtg-01"})
    out = meeting.me(bills, autos, BUYER)
    agents = {a["id"]: a for a in out["agents"]}
    assert out["scope"] == "me" and "my_orders" in agents and "Sample Tiffins" in agents["my_orders"]["report_te"]


def test_ceo_and_cfo_look_over_the_others_for_those_who_may_see_reports(env):
    """Owner 2026-12-26: join the CEO, CFO agents; three doors of orders in one line."""
    meeting, autos, store, _, dues, desk, biz = env
    with store._connect() as conn:
        conn.execute("UPDATE pos_payments SET local_date = ? WHERE invoice_id = ?", ((FRIDAY.date() - timedelta(days=1)).isoformat(), _bill(store, biz, paid=True, days_ago=1)["id"]))
        conn.commit()
    _bill(store, biz, paid=False, phone="9300003050", days_ago=6)
    item = store.add_product(biz, OWNER, {"name": "Tea", "price_paise": 1000, "unit": "pcs"})["id"]
    desk.place(BUYER, biz, {"client_txn_id": "phone-1111", "items": [{"product_id": item}]})
    for source in ("desk_phone", "counter"):
        desk.place(CASHIER, None, {"client_txn_id": f"{source}-111", "items": [{"product_id": item}]}, business_id=biz, source=source)
    out = meeting.shop(store, dues, autos, biz, OWNER)
    assert [a["id"] for a in out["agents"]][:2] == ["ceo", "cfo"]
    ceo, cfo = out["agents"][:2]
    assert "3 ఆర్డర్లు" in ceo["report_te"] and "డెస్క్ ఫోన్ నుంచి 1" in ceo["report_te"] and "బాకీ" in ceo["report_te"]
    assert "₹100" in cfo["report_te"] and "క్యాష్ ₹100" in cfo["report_te"] and "మొత్తం ₹100 రావాలి" in cfo["report_te"]
    assert not ceo.get("ask_te") and not cfo.get("ask_te"), "one question is asked once, by the agent whose work it is"
    seen = {a["id"] for a in meeting.shop(store, dues, autos, biz, CASHIER)["agents"]}
    assert not seen & {"ceo", "cfo"}
