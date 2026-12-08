"""Reel Machine round 2 (owner 2026-12-08 "do the remaining works"): the Goldfish items left after #810.

- price re-check at the yes: a reel never goes out with a price the shop no longer asks;
- change the reel by words: add / leave out items for THIS reel, capped, the old one set aside;
- a paused / closed shop gets no reel, no credit and no push;
- Hindi lines on frames use a Devanagari font (no empty boxes)."""
from __future__ import annotations

import sqlite3
from datetime import timedelta

import pytest

from app.services import reel_machine as rm
from tests.test_reel_machine import NOW, Clock, _db, _shop_plan


def _ready(machine, plan_id):
    claim = machine.claim_now("u1", plan_id)
    prepared = machine.prepare(claim["draft_id"])
    items = prepared["items"]
    machine.finish(claim["draft_id"], status="ready", token="a" * 32, item_ids=[i["id"] for i in items],
                   prices={i["id"]: [i["price_paise"], i["ask_price"]] for i in items})
    return claim["draft_id"], items


def test_yes_is_refused_when_a_shown_price_changed_and_a_fresh_reel_can_be_made(tmp_path):
    db = _db(tmp_path)
    machine = rm.ReelMachine(db, clock=Clock(NOW))
    plan = _shop_plan(machine, kind="all_items")
    draft, items = _ready(machine, plan["id"])
    assert any(i["id"] == "p1" for i in items)
    with sqlite3.connect(db) as conn:
        conn.execute("UPDATE pos_products SET price_paise = 27000 WHERE id = 'p1'")
    with pytest.raises(rm.ReelError) as error:
        machine.answer("u1", draft, "yes")
    assert error.value.code == "price_changed" and "270" in error.value.message
    fresh = machine.remake("u1", draft, "")
    assert machine.draft("u1", draft)["status"] == "no"  # the old one is set aside
    prepared = machine.prepare(fresh["draft_id"])
    assert any(i["id"] == "p1" and i["price_paise"] == 27000 for i in prepared["items"])


def test_yes_is_refused_when_an_item_sold_out_today(tmp_path):
    db = _db(tmp_path)
    machine = rm.ReelMachine(db, clock=Clock(NOW))
    plan = _shop_plan(machine, kind="all_items")
    draft, _ = _ready(machine, plan["id"])
    with sqlite3.connect(db) as conn:
        conn.execute("UPDATE pos_products SET sold_out_on = '2026-12-07' WHERE id = 'p4'")
    with pytest.raises(rm.ReelError) as error:
        machine.answer("u1", draft, "yes")
    assert "Raita" in error.value.message


def test_unchanged_prices_go_out_on_yes(tmp_path):
    machine = rm.ReelMachine(_db(tmp_path), clock=Clock(NOW))
    plan = _shop_plan(machine, kind="all_items")
    draft, _ = _ready(machine, plan["id"])
    assert machine.answer("u1", draft, "yes")["status"] == "yes"


def test_change_by_words_leaves_an_item_out_and_brings_a_named_one_first(tmp_path):
    machine = rm.ReelMachine(_db(tmp_path), clock=Clock(NOW))
    plan = _shop_plan(machine, kind="all_items")
    draft, _ = _ready(machine, plan["id"])
    claim = machine.remake("u1", draft, "Chicken Biryani వద్దు, Raita ముందు పెట్టు")
    ids = [i["id"] for i in machine.prepare(claim["draft_id"])["items"]]
    assert "p1" not in ids and ids[0] == "p4"
    assert machine.draft("u1", claim["draft_id"])["wish"].startswith("Chicken Biryani")


def test_changes_are_capped_and_never_touch_a_reel_that_went_out(tmp_path):
    machine = rm.ReelMachine(_db(tmp_path), clock=Clock(NOW))
    plan = _shop_plan(machine, kind="all_items")
    draft, _ = _ready(machine, plan["id"])
    for _ in range(rm.MAX_REMAKES):
        claim = machine.remake("u1", draft, "Raita first")
        machine.finish(claim["draft_id"], status="ready", token="b" * 32)
        draft = claim["draft_id"]
    with pytest.raises(rm.ReelError) as error:
        machine.remake("u1", draft, "again")
    assert error.value.code == "remake_cap"
    with pytest.raises(rm.ReelError):
        machine.remake("u2", draft, "not mine")
    machine.answer("u1", draft, "yes")
    with pytest.raises(rm.ReelError) as error:
        rm.ReelMachine(machine.database_path, clock=Clock(NOW + timedelta(days=1))).remake("u1", draft, "x")
    assert error.value.code == "already_out"


def test_a_closed_shop_gets_no_reel_and_no_push(tmp_path):
    db = _db(tmp_path)
    with sqlite3.connect(db) as conn:
        conn.execute("ALTER TABLE pos_businesses ADD COLUMN status TEXT NOT NULL DEFAULT 'open'")
        conn.execute("UPDATE pos_businesses SET status = 'closed'")
    machine = rm.ReelMachine(db, clock=Clock(NOW))
    plan = _shop_plan(machine)
    claim = machine.claim_now("u1", plan["id"])
    assert machine.prepare(claim["draft_id"]) == {"status": "empty", "reason": "shop_closed"}
    machine.finish(claim["draft_id"], status="empty", reason="shop_closed")
    assert machine.due_pushes() == []


def test_removal_words_need_the_items_name_in_the_same_clause():
    assert rm.named_to_remove("remove raita and add biryani", "Raita")
    assert not rm.named_to_remove("remove raita and add biryani", "Biryani")
    assert rm.named_to_remove("चिकन बिरयानी हटाओ", "चिकन बिरयानी")
    assert not rm.named_to_remove("", "Raita")


def test_hindi_text_on_pictures_uses_the_devanagari_font():
    from app.services import diagram_file

    assert diagram_file._font(30, "दुकान").path.endswith("NotoSansDevanagari-Bold.ttf")
    assert diagram_file._font(30, "షాప్").path.endswith("NotoSansTelugu-Bold.ttf")
    assert diagram_file._font(30, "shop").path.endswith("NotoSans-Bold.ttf")
