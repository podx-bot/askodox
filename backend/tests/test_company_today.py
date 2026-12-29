"""ASKODOX today: the owner's one page (owner 2026-12-26, full-setup part C)."""
import dataclasses
import sqlite3
import sys
import types
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.api.app_factory import create_app
from app.api.routes import admin_console, admin_console_nav as nav
from app.services import ai_usage_meter as meter
from app.services import company_today as ct
from app.services import online_plans, platform_settings
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosStore

pytestmark = pytest.mark.usefixtures("plans_shown")  # as from April; hidden till then: test_plans_hidden.py

NOW = datetime(2026, 12, 28, 20, 0, tzinfo=timezone.utc)  # 29 December 01:30 in India
OWNER, KEY = "app-phone-9400000801", "owner-today-" + uuid.uuid4().hex[:6]
ADMIN = {"X-ASKODOX-Admin-Key": KEY}


def _run(path, *statements):
    with closing(sqlite3.connect(path)) as conn:
        online_plans.ensure_schema(conn)
        meter._schema(conn)
        for sql, args in statements:
            conn.execute(sql, args)
        conn.commit()


def _row(rows, word):
    return next(r for r in rows if word in r["label"])


@pytest.fixture()
def db(tmp_path):
    path = str(tmp_path / "t.db")
    PosFrontDesk(PosStore(path), PosRestaurant(PosStore(path)), notify=lambda *a: None, pay_to=lambda *a: [])
    return path


def test_an_empty_day_says_no_data_and_never_zero(db):
    out = ct.today(db, now=NOW)
    assert out["day"] == "2026-12-29" and out["month"] == "2026-12"
    assert all(r["day"] is None and r["month"] is None for r in out["money_in"] + out["costs"])
    assert _row(out["order"], "మొత్తం")["day"] is None and out["ways"] == {"shops": [], "buyers": []}
    assert out["trials"]["running"] == [] and out["trials"]["began"] == 0
    assert {r["basis"] for r in out["money_in"] + out["costs"] + out["order"]} <= {"measured", "estimate", "typed"}


def test_money_is_of_the_india_day_with_gst_apart_and_test_money_left_out(db):
    led = "INSERT INTO ai_credit_ledger(user_id, mode, delta_paise, kind, feature, ref, note, created_at) VALUES('u', ?, ?, ?, ?, ?, '', ?)"
    term = ("INSERT INTO shop_plan_terms(id, owner_user_id, code, kind, mode, starts_at, ends_at, purchase_id, price_paise, status, created_at) VALUES(?, 'u',"
            " 'online_100', 'plan', 'live', ?, ?, ?, 299900, 'ACTIVE', ?)")
    at = (NOW - timedelta(minutes=30)).isoformat()  # already the 29th in India
    before = (NOW - timedelta(hours=3)).isoformat()  # still the 28th
    _run(db, (led, ("live", 10000, "topup", "", "topup:1", at)), (led, ("live", 5000, "topup", "", "topup:2", before)), (led, ("test", 9900, "topup", "", "topup:3", at)),
         (led, ("live", 5000, "bonus", "", "bonus:1", at)), (led, ("live", -3540, "usage", "online_order", "take:1", at)), (term, ("t1", at, at, "p1", at)),
         ("CREATE TABLE billing_purchases (id TEXT, amount REAL, status TEXT, mode TEXT, gst_paise INTEGER, updated_at TEXT)", ()),
         ("INSERT INTO billing_purchases VALUES('p1', 3538.82, 'PAID', 'live', 53982, ?)", (at,)))
    rows = ct.today(db, now=NOW)["money_in"]
    assert (_row(rows, "రీఛార్జ్‌లు")["day"], _row(rows, "రీఛార్జ్‌లు")["month"]) == (10000, 15000)
    assert _row(rows, "షాపు ప్లాన్")["day"] == 299900 and _row(rows, "మీద GST")["day"] == 53982 and _row(rows, "దాటిన")["day"] == 3540
    assert _row(rows, "తిరిగి")["month"] is None
    rows = ct.today(db, day="2026-12-28", now=NOW)["money_in"]
    assert (_row(rows, "రీఛార్జ్‌లు")["day"], _row(rows, "రీఛార్జ్‌లు")["month"]) == (5000, 5000), "a past day = its month up to that day"


def test_costs_by_service_and_the_cost_of_one_order(db):
    use = "INSERT INTO ai_usage_daily(day, feature, provider, model, calls, input_tokens, output_tokens, chars) VALUES(?, ?, ?, ?, 1, ?, ?, ?)"
    talk = "INSERT INTO ai_talk_costs(talk_id, kind, business_id, day, turns, chat_paise, voice_out_paise, voice_in_paise, other_paise) VALUES(?, ?, 'b', ?, 2, 100, 300, 0, 0)"
    order = "INSERT INTO online_orders(order_id, business_id, kind, counted_at, day, back_at) VALUES(?, 'b', 'none', 'x', ?, ?)"
    _run(db, (use, ("2026-12-29", "chat", "anthropic", "claude-haiku-5-5", 100000, 1000, 0)), (use, ("2026-12-01", "voice_out", "elevenlabs", "m", 0, 0, 1000)),
         (talk, ("a", "counter", "2026-12-29")), (talk, ("b", "counter", "2026-12-29")), (talk, ("c", "demo", "2026-12-29")),
         (order, ("o1", "2026-12-29", None)), (order, ("o2", "2026-12-29", None)), (order, ("o3", "2026-12-29", "gone")))
    ct.save_bills(db, "2026-12", {"server": 3100, "claude": 12000}, "s", NOW)
    out = ct.today(db, now=NOW)
    haiku, voice, server, total = (_row(out["costs"], w) for w in ("మాటలు", "గొంతు", "Railway", "మొత్తం"))
    assert haiku["day"] > 0 and haiku["basis"] == "measured" and "12,000" in haiku["note"]
    assert voice["day"] is None and voice["month"] > 0
    assert (server["day"], server["month"], server["basis"]) == (10000, 290000, "typed")
    assert total["day"] == haiku["day"] + 10000 and "SMS" in total["note"], "a typed bill of a metered service is only to compare"
    assert _row(out["order"], "ఆన్‌లైన్ ఆర్డర్లు")["day"] == 2 and _row(out["order"], "మాటల")["day"] == 400
    assert _row(out["order"], "మొత్తం")["day"] == 400 + 650
    ct.save_bills(db, "2026-12", {"server": None}, "s", NOW)
    assert "server" not in ct.today(db, now=NOW)["month_bills"]
    for bad in ({"nothing": 1}, {"server": -1}, {"server": "x"}):
        with pytest.raises(ValueError):
            ct.save_bills(db, "2026-12", bad, "s", NOW)
    assert meter.talk_report(db, kind="counter", day="2026-12-29")["rows"][0]["talks"] == 2
    assert meter.talk_report(db, day="2026-12-28")["rows"] == []


def test_where_new_shops_and_buyers_stop(db):
    store = PosStore(db, clock=lambda: NOW)
    ids = [store.create_business(f"app-phone-94000008{n:02d}", {"name": f"S{n}", "state_code": "37"})["id"] for n in range(4)]
    for biz, n in ((ids[0], 0), (ids[1], 1)):
        store.add_product(biz, f"app-phone-94000008{n:02d}", {"name": "Idli", "unit": "plate", "price_paise": 4000})
    _run(db, ("INSERT INTO online_orders(order_id, business_id, kind, counted_at, day) VALUES('x', ?, 'none', 'x', '2026-12-29')", (ids[2],)))
    steps = ct.today(db, now=NOW, team={"9400000803"})["ways"]["shops"]
    assert [s["month"] for s in steps] == [3, 2, 0, 0, 0] and [s["stopped_month"] for s in steps] == [1, 2, 0, 0, None]
    _run(db, ("CREATE TABLE IF NOT EXISTS auth_accounts (phone_key TEXT PRIMARY KEY, user_id TEXT, created_at TEXT, last_sign_in_at TEXT, sign_ins INTEGER)", ()),
         ("INSERT INTO auth_accounts VALUES('9500000001', 'app-phone-9500000001', '2026-12-10T05:00:00+00:00', '', 1)", ()),
         ("INSERT INTO auth_accounts VALUES('9400000800', 'app-phone-9400000800', '2026-12-10T05:00:00+00:00', '', 1)", ()))
    buyers = ct.today(db, now=NOW)["ways"]["buyers"]
    assert buyers[0]["month"] == 1 and buyers[0]["day"] == 0 and buyers[0]["stopped_month"] == 1, "a shop's owner is not a buyer"


def test_other_parts_are_read_when_they_are_there(db, monkeypatch):
    # a None entry = "no such module", whichever parts this copy of the code already has
    monkeypatch.setitem(sys.modules, "app.services.order_care", None)
    monkeypatch.setitem(sys.modules, "app.services.company_agents", None)
    out = ct.today(db, now=NOW)
    assert out["care"]["built"] is False and out["agents"] is None
    monkeypatch.setitem(sys.modules, "app.services.order_care", types.SimpleNamespace(waiting=lambda _db: [{"kind_te": "రాలేదు", "minutes": 90, "who": "shop"}]))
    monkeypatch.setitem(sys.modules, "app.services.company_agents", types.SimpleNamespace(latest=lambda _db: {"reports": [], "on": True}))
    out = ct.today(db, now=NOW)
    assert out["care"]["count"] == 1 and out["care"]["longest_minutes"] == 90 and out["agents"]["on"] is True


@pytest.fixture()
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "app.db"))
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "today-test-secret-0000000000000001")
    app = create_app()
    container = app.state.container
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=KEY))
    yield TestClient(app)
    platform_settings.invalidate()


def test_the_page_is_for_who_may_see_money_and_its_boxes_save(client):
    assert client.get("/admin/cc/today").status_code in (401, 403)
    got = client.get("/admin/cc/today", headers=ADMIN)
    assert got.status_code == 200, got.text
    page = got.json()
    assert page["can"] == {"bills": True, "prices": True, "settings": True, "agents": True} and page["own_bills"]["inr_paise"] is None
    assert {p["code"] for p in page["boxes"]["prices"]} == {"online_100", "online_300", "online_1000", "camera_addon"}, "the old plans are put away"
    assert client.get("/admin/cc/today?day=nonsense", headers=ADMIN).status_code == 422
    saved = client.put("/admin/cc/today", headers=ADMIN, json={"bills": {"month": page["month"], "rupees": {"server": 1300}}, "prices": {"online_100": 3499},
                                                              "online": {"trial.orders": 60, "state": "test"}}).json()
    assert saved["month_bills"]["server"] == 130000 and saved["boxes"]["state"] == "test"
    assert next(p["price"] for p in saved["boxes"]["prices"] if p["code"] == "online_100") == 3499
    assert next(b["value"] for b in saved["boxes"]["online"] if b["key"] == "trial.orders") == 60
    for bad, status in (({"prices": {"online_100": 0}}, 422), ({"prices": {"online_trial": 5}}, 422), ({"online": {"state": "on"}}, 409), ({"online": {"trial.orders": 0}}, 400),
                        ({"settings": {"market.food_percent": 1}}, 422), ({"bills": {"month": "2026-13", "rupees": {}}}, 422), ({"online": {"gst.food_by_app": True}}, 409)):
        assert client.put("/admin/cc/today", headers=ADMIN, json=bad).status_code == status, bad


def test_other_parts_settings_save_in_their_one_place(client, monkeypatch):
    monkeypatch.setitem(ct.OTHER_SETTINGS, "price.gateway_percent", "any setting that is there already")
    for value in (3, 4):  # made once, then changed
        out = client.put("/admin/cc/today", headers=ADMIN, json={"settings": {"price.gateway_percent": value}})
        assert out.status_code == 200, out.text
        assert next(x["value"] for x in out.json()["boxes"]["settings"] if x["key"] == "price.gateway_percent") == value


def test_it_is_the_first_page_of_the_console():
    assert nav.NAV[0]["cats"][0]["items"][0]["id"] == "today" and nav.NAV[0]["cats"][0]["items"][0]["label"] == "ఆస్కోడాక్స్ ఈ రోజు"
    assert "async function today()" in admin_console.PAGE and "డేటా లేదు" in admin_console.PAGE
