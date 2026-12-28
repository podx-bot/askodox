"""Reel Machine (owner 2026-12-07): schedule -> ready by itself -> yes / no / stop -> out.

Covers the Goldfish review findings: one claim per plan (never made / charged twice), late reels skipped, quiet plans
pause and ask once, prices only from the shop's records (never from the model), rotation, out-of-stock / buy-only items
left out, Me photos kept with the plan, owner only, expiry, and the pushes' way out."""
from __future__ import annotations

import json
import sqlite3
from datetime import datetime, timedelta, timezone

import pytest

from app.services import reel_machine as rm

NOW = datetime(2026, 12, 7, 3, 30, tzinfo=timezone.utc)  # 09:00 India, Monday


class Clock:
    def __init__(self, at: datetime) -> None:
        self.at = at

    def __call__(self) -> datetime:
        return self.at


def _db(tmp_path) -> str:
    path = str(tmp_path / "reels.db")
    conn = sqlite3.connect(path)
    conn.executescript(
        "CREATE TABLE pos_businesses (id TEXT PRIMARY KEY, owner_user_id TEXT, name TEXT, address TEXT, created_at TEXT);"
        "CREATE TABLE pos_products (id TEXT PRIMARY KEY, business_id TEXT, name TEXT, price_paise INTEGER, offer TEXT,"
        " ask_price INTEGER DEFAULT 0, updated_at TEXT, created_at TEXT, active INTEGER DEFAULT 1, buy_only INTEGER"
        " DEFAULT 0, channel TEXT, price_includes_tax INTEGER DEFAULT 1, sold_out_on TEXT);"
        "CREATE TABLE pos_product_photos (business_id TEXT, product_id TEXT PRIMARY KEY, image BLOB, mime TEXT,"
        " updated_at TEXT);"
        "CREATE TABLE pos_invoices (id TEXT PRIMARY KEY, business_id TEXT, status TEXT, local_date TEXT);"
        "CREATE TABLE pos_invoice_lines (invoice_id TEXT, product_id TEXT, qty_milli INTEGER);")
    conn.execute("INSERT INTO pos_businesses VALUES ('b1', 'u1', 'Sri Biryani', '12 Main Rd, Vuyyuru', '2026-01-01')")
    items = [("p1", "Chicken Biryani", 25000, None, 0, "2026-12-01"), ("p2", "Mutton Biryani", 32000,
             json.dumps({"kind": "percent", "bp": 1000}), 0, "2026-12-02"),
             ("p3", "Family Pack", 0, None, 1, "2026-12-03"), ("p4", "Raita", 3000, None, 0, "2026-12-04")]
    for pid, name, price, offer, ask, created in items:
        conn.execute("INSERT INTO pos_products (id, business_id, name, price_paise, offer, ask_price, updated_at,"
                     " created_at) VALUES (?, 'b1', ?, ?, ?, ?, ?, ?)", (pid, name, price, offer, ask, created, created))
        conn.execute("INSERT INTO pos_product_photos VALUES ('b1', ?, ?, 'image/jpeg', ?)", (pid, b"jpg", created))
    conn.commit()
    conn.close()
    return path


def _machine(tmp_path, writer=None, at=NOW):
    return rm.ReelMachine(_db(tmp_path), write_text=writer, clock=Clock(at))


def _shop_plan(machine, **over):
    data = {"side": "shop", "business_id": "b1", "kind": "new_items",
            "schedule": {"every": "daily", "time": "09:10"}, "lang": "te"}
    data.update(over)
    return machine.save_plan("u1", data)


# ---------- when ----------

def test_next_time_daily_weekly_once_in_india_time():
    daily = rm.clean_schedule({"every": "daily", "time": "08:00"})
    assert rm.next_time(daily, NOW).isoformat() == "2026-12-08T08:00:00+05:30"  # 08:00 today has passed
    weekly = rm.clean_schedule({"every": "weekly", "time": "18:00", "day": 0})
    assert rm.next_time(weekly, NOW).isoformat() == "2026-12-07T18:00:00+05:30"  # Monday, later today
    once = rm.clean_schedule({"every": "once", "time": "07:00", "date": "2026-12-07"})
    assert rm.next_time(once, NOW) is None  # a one-time reel in the past never runs


def test_bad_schedule_parts_fall_back_to_safe_defaults():
    sched = rm.clean_schedule({"every": "hourly", "time": "99:99", "day": 12})
    assert sched == {"every": "weekly", "time": "09:00", "day": 0}


def test_word_guess_fills_kind_time_day_without_a_model():
    card = rm.plan_from_words(None, "ప్రతి సోమవారం సాయంత్రం 6 కి ఆఫర్ రీల్", "shop", now=NOW)
    assert card["kind"] == "offers" and card["schedule"] == {"every": "weekly", "time": "18:00", "day": 0}
    assert card["source"] == "words" and "ఆఫర్" in card["card"]["what"]
    me = rm.plan_from_words(None, "every day 9 am my photos", "me", now=NOW)
    assert me["kind"] == "my_photos" and me["schedule"]["every"] == "daily"


def test_model_card_is_cleaned_a_wrong_side_kind_falls_back():
    def writer(_prompt):
        return json.dumps({"kind": "my_photos", "every": "daily", "time": "20:00", "lang": "en",
                           "wish": "call 9876543210 http://x.y only biryani"})
    card = rm.plan_from_words(writer, "daily reel at night", "shop", now=NOW)
    assert card["kind"] == "new_items"  # a shop cannot get a Me kind
    assert card["schedule"] == {"every": "daily", "time": "20:00"}
    assert "9876543210" not in card["wish"] and "http" not in card["wish"]


# ---------- plans ----------

def test_only_the_owner_makes_a_shops_reels_and_plans_are_capped(tmp_path):
    machine = _machine(tmp_path)
    with pytest.raises(rm.ReelError) as error:
        machine.save_plan("stranger", {"side": "shop", "business_id": "b1", "kind": "new_items"})
    assert error.value.status == 403
    for _ in range(rm.MAX_PLANS):
        _shop_plan(machine)
    with pytest.raises(rm.ReelError) as error:
        _shop_plan(machine)
    assert error.value.code == "too_many_plans"


def test_claim_is_once_per_plan_and_moves_next_time_on(tmp_path):
    machine = _machine(tmp_path)
    _shop_plan(machine)  # 09:10 India; LEAD 20 min -> due now
    first = machine.claim_due()
    again = machine.claim_due()
    assert len(first) == 1 and again == []  # never made / charged twice
    plan = machine.overview("u1")["plans"][0]
    assert plan["next_at"].startswith("2026-12-08T03:40")  # tomorrow 09:10 India in UTC


def test_a_reel_far_too_late_is_skipped_not_made(tmp_path):
    machine = _machine(tmp_path)
    plan = _shop_plan(machine)
    with sqlite3.connect(machine.database_path) as conn:
        conn.execute("UPDATE reel_plans SET next_at = ? WHERE id = ?",
                     (rm._iso(NOW - timedelta(hours=5)), plan["id"]))
    assert machine.claim_due() == []


def test_two_unanswered_reels_pause_the_plan_and_ask_once(tmp_path):
    clock = Clock(NOW)
    machine = rm.ReelMachine(_db(tmp_path), clock=clock)
    plan = _shop_plan(machine)
    for day in range(2):
        clock.at = NOW + timedelta(days=day)
        with sqlite3.connect(machine.database_path) as conn:
            conn.execute("UPDATE reel_plans SET next_at = ?, making_at = NULL WHERE id = ?",
                         (rm._iso(clock.at), plan["id"]))
        claim = machine.claim_due()[0]
        machine.finish(claim["draft_id"], status="ready", token="a" * 32)
    clock.at = NOW + timedelta(days=2)
    with sqlite3.connect(machine.database_path) as conn:
        conn.execute("UPDATE reel_plans SET next_at = ?, making_at = NULL WHERE id = ?", (rm._iso(clock.at), plan["id"]))
    assert machine.claim_due() == []
    view = machine.overview("u1")
    assert view["plans"][0]["status"] == "paused"
    assert any(d["reason"] == "paused_quiet" for d in view["drafts"])


# ---------- what goes in (truth) ----------

def test_items_prices_come_from_records_with_rotation_and_one_ask_price(tmp_path):
    machine = _machine(tmp_path)
    plan = _shop_plan(machine, kind="all_items")
    claim = machine.claim_now("u1", plan["id"])
    prepared = machine.prepare(claim["draft_id"])
    names = [i["name"] for i in prepared["items"]]
    assert names.count("Family Pack") <= 1 and prepared["shop"] == "Sri Biryani"
    scenes, caption, mark = machine.scenes_for(prepared)
    joined = " ".join(s["line"] for s in scenes)
    assert "₹250" in joined and "₹320" in joined and "10% తగ్గింపు" in joined and "ధర అడగండి" in joined
    assert "రిప్లై" in scenes[-1]["line"] and "Sri Biryani" in mark and "AI" in mark
    assert "నాటికి" in caption  # prices are dated
    machine.finish(claim["draft_id"], status="ready", token="b" * 32, item_ids=[i["id"] for i in prepared["items"]])


def test_model_hook_never_carries_numbers_links_or_pressure():
    assert rm.clean_hook("Only 2 left, hurry!") == ""
    assert rm.clean_hook("₹99 deal today") == ""
    assert rm.clean_hook("తొందరపడండి, ఈ రోజు మాత్రమే") == ""
    assert rm.clean_hook("Fresh biryani made every morning") == "Fresh biryani made every morning"


def test_out_of_stock_buy_only_and_online_only_items_are_left_out(tmp_path):
    machine = _machine(tmp_path)
    with sqlite3.connect(machine.database_path) as conn:
        conn.execute("UPDATE pos_products SET sold_out_on = '2026-12-07' WHERE id = 'p1'")
        conn.execute("UPDATE pos_products SET buy_only = 1 WHERE id = 'p2'")
        conn.execute("UPDATE pos_products SET channel = 'online' WHERE id = 'p4'")
    plan = _shop_plan(machine, kind="all_items")
    prepared = machine.prepare(machine.claim_now("u1", plan["id"])["draft_id"])
    assert [i["id"] for i in prepared["items"]] == ["p3"]


def test_nothing_to_show_gives_a_way_out_not_a_reel(tmp_path):
    machine = _machine(tmp_path)
    plan = _shop_plan(machine, kind="best_sellers")  # no bills in 7 days
    draft = machine.claim_now("u1", plan["id"])["draft_id"]
    assert machine.prepare(draft) == {"status": "empty", "reason": "no_sales"}
    machine.finish(draft, status="empty", reason="no_sales")
    row = machine.due_pushes()[0]
    text = rm.push_text(row)
    assert "7" in text["body"] and text["key"] == f"reel:{draft}"


def test_best_sellers_follow_the_last_seven_days_bills(tmp_path):
    machine = _machine(tmp_path)
    with sqlite3.connect(machine.database_path) as conn:
        conn.execute("INSERT INTO pos_invoices VALUES ('i1', 'b1', 'issued', '2026-12-06')")
        conn.execute("INSERT INTO pos_invoice_lines VALUES ('i1', 'p4', 9000)")
        conn.execute("INSERT INTO pos_invoice_lines VALUES ('i1', 'p1', 2000)")
    plan = _shop_plan(machine, kind="best_sellers")
    prepared = machine.prepare(machine.claim_now("u1", plan["id"])["draft_id"])
    assert [i["id"] for i in prepared["items"]] == ["p4", "p1"]


# ---------- answers ----------

def test_yes_no_stop_and_expiry(tmp_path):
    clock = Clock(NOW)
    machine = rm.ReelMachine(_db(tmp_path), clock=clock)
    plan = _shop_plan(machine)
    draft = machine.claim_now("u1", plan["id"])["draft_id"]
    with pytest.raises(rm.ReelError):
        machine.answer("u1", draft, "yes")  # still making
    machine.finish(draft, status="ready", token="c" * 32)
    assert machine.answer("u1", draft, "yes")["status"] == "yes"
    second = machine.claim_now("u1", plan["id"])["draft_id"]
    machine.finish(second, status="ready", token="d" * 32)
    clock.at = NOW + timedelta(hours=rm.DRAFT_HOURS + 1)
    with pytest.raises(rm.ReelError) as error:
        machine.answer("u1", second, "yes")
    assert error.value.status == 410
    assert machine.answer("u1", second, "stop")["status"] == "no"
    assert machine.overview("u1")["plans"] == []  # stopped plans leave the list


def test_me_photos_live_with_the_plan_and_go_when_it_stops(tmp_path):
    machine = _machine(tmp_path)
    plan = machine.save_plan("u1", {"side": "me", "kind": "my_photos", "schedule": {"every": "daily", "time": "09:10"}})
    from PIL import Image
    import io

    buf = io.BytesIO()
    Image.new("RGB", (40, 40), "red").save(buf, format="PNG")
    machine.add_photo("u1", plan["id"], buf.getvalue())
    prepared = machine.prepare(machine.claim_now("u1", plan["id"])["draft_id"])
    assert prepared["status"] == "ok" and len(prepared["photos"]) == 1
    machine.set_status("u1", plan["id"], "stopped")
    with sqlite3.connect(machine.database_path) as conn:
        assert conn.execute("SELECT COUNT(*) FROM reel_plan_photos").fetchone()[0] == 0


def test_stale_making_drafts_fail_and_hand_back_their_credit_ref(tmp_path):
    clock = Clock(NOW)
    machine = rm.ReelMachine(_db(tmp_path), clock=clock)
    plan = _shop_plan(machine)
    draft = machine.claim_now("u1", plan["id"])["draft_id"]
    with sqlite3.connect(machine.database_path) as conn:
        conn.execute("UPDATE reel_drafts SET credit_ref = 'reel:x' WHERE id = ?", (draft,))
    clock.at = NOW + timedelta(minutes=rm.MAKING_STALE_MINUTES + 1)
    stuck = machine.fail_stale()
    assert stuck and stuck[0]["credit_ref"] == "reel:x"
    assert machine.draft("u1", draft)["status"] == "failed"


def test_reel_machine_is_a_chat_action_and_a_periodic_job():
    from app.services import chat_actions, periodic_jobs

    assert "reel_machine" in chat_actions.PHASE1_KEYS
    assert any(name == "reel_machine" for name, _every, _fn in periodic_jobs.default_jobs())
