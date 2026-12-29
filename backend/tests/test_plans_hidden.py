"""Owner 2026-12-29: "keep the paid plans, hide the word plans for now, free until March, we begin in April". ONE switch, `shown`:
not shown = no plan in the app, nothing sold, and no limit runs for anybody, whatever was saved before."""
import json
import sqlite3
from datetime import datetime, timezone

import pytest

from app.services import app_facts, join_talk
from app.services import online_plans as op
from app.services import shop_plans as sp
from app.services.ai_credits import AiCredits

OWNER, SHOP, NOW = "app-phone-9400000901", "biz_1", datetime(2027, 1, 5, 9, 0, tzinfo=timezone.utc)


@pytest.fixture()
def plans(tmp_path, monkeypatch):
    monkeypatch.setattr(sp, "_SEEN", {})
    db = str(tmp_path / "s.db")
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE pos_businesses (id TEXT PRIMARY KEY, owner_user_id TEXT, created_at TEXT)")
        conn.execute("CREATE TABLE billing_testers (user_id TEXT PRIMARY KEY)")
        conn.execute("INSERT INTO billing_testers VALUES(?)", (OWNER,))
        conn.execute("INSERT INTO pos_businesses VALUES(?, ?, '2026-01-01')", (SHOP, OWNER))
    AiCredits(db, clock=lambda: NOW).update_settings({"charging": True}, actor="staff")
    service = sp.ShopPlans(db, clock=lambda: NOW)
    # every other switch stands on, as somebody may have left it
    service.update_settings({"state": "on", "play_ready": True, "soon": [], "online": {"state": "on"}}, actor="staff", charging=True)
    return service


def test_hidden_is_the_start_and_nothing_stops_or_is_sold(plans):
    assert plans.settings()["shown"] is False
    for i in range(60):
        for kind in ("voice", "photo", "camera", "auto_reel"):
            assert plans.allow(SHOP, kind, f"r{i}")["source"] == "off"
        assert plans.online_ok(SHOP) == {"ok": True, "why": "off"}
    assert plans.start_trial(SHOP)["state"] == "later", "nobody's free days run out before the plans begin"
    view = plans.view(SHOP, OWNER)
    assert view["on"] is False and view["plans"] == [] and view["trials"] == [] and view["terms"] == [] and view["online"]["on"] is False
    for code in sp.BY_CODE:
        with pytest.raises(sp.PlanError):
            plans.price_for(SHOP, OWNER, code, 299900, mode="live")
    told = []
    op.tick(plans.db_path, NOW, lambda *a, **k: told.append(k))
    assert told == []


def test_one_tick_brings_everything_back_as_it_was(plans):
    with sqlite3.connect(plans.db_path) as conn:
        kept = json.loads(conn.execute("SELECT data FROM shop_plan_settings").fetchone()[0])
    assert kept["online"]["state"] == "on" and kept["state"] == "on", "hiding changes no other switch"
    plans.update_settings({"shown": True}, actor="staff", charging=True)
    view = plans.view(SHOP, OWNER)
    assert {p["code"] for p in view["plans"]} == {"online_100", "online_300", "online_1000", "camera_addon"} and view["on"]
    assert plans.price_for(SHOP, OWNER, "online_100", 299900, mode="live")["price_paise"] == 299900
    assert plans.online_ok(SHOP)["why"] == "first_order"
    plans.update_settings({"shown": False}, actor="staff", charging=True)
    assert plans.view(SHOP, OWNER)["plans"] == [] and plans.online_ok(SHOP)["why"] == "off"


def test_what_the_chat_says_about_the_price(plans, monkeypatch):
    plans.settings()
    block = app_facts.prompt_block()
    assert "ASKODOX is free now" in block and "never say until when" in block and "shop plans page" not in block
    assert app_facts.matches("askodox ఫ్రీనా?") and app_facts.matches("షాప్ ప్లాన్‌లు ఎంత?") and not app_facts.matches("jio 299 plan kavali")
    assert join_talk._COST in join_talk.SYSTEM
    plans.update_settings({"shown": True}, actor="staff", charging=True)
    assert "shop plans page" in app_facts.prompt_block()
