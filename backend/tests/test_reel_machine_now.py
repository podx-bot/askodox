"""Auto reels: "now" makes a reel at once, the card shows the concept first (tester 2026-12-11 on /reels/auto:
"ఇప్పుడు చెయ్యమంటే ... concept చెప్పట్లేదు ... నాకు video కావాలన్నప్పుడు చెయ్యాలి కదా")."""
from __future__ import annotations

import json
from datetime import datetime, timezone

from app.services import reel_machine as rm
from tests.test_reel_machine import Clock, _db

# 09:44 India time on a Friday: the tester's moment, after 09:00.
LATE_MORNING = datetime(2026, 12, 11, 4, 14, tzinfo=timezone.utc)


def test_now_words_in_any_language():
    for words in ("ఇప్పుడు చేయలేరా?", "ఇప్పుడే ఒక రీల్ చేయి", "make one now", "right now please", "abhi banao",
                  "अभी बनाओ", "ippude cheyyi"):
        assert rm.wants_now(words), words
    for words in ("every monday at 6", "ప్రతి సోమవారం సాయంత్రం 6 కి", "known items", "snow"):
        assert not rm.wants_now(words), words


def test_the_model_once_today_at_a_gone_time_becomes_now_and_the_wish_is_dropped():
    # What the tester got: the model wrote "once, today 09:00" at 09:44 and kept the question as a wish.
    model = json.dumps({"kind": "all_items", "every": "once", "time": "09:00", "date": "2026-12-11", "lang": "te",
                        "wish": "ఇప్పుడు చేయలేరా?"})
    card = rm.plan_from_words(lambda *_a, **_k: model, "ఇప్పుడు చేయలేరా?", "shop", "te", now=LATE_MORNING)
    assert card["now"] is True and card["wish"] == ""
    assert card["schedule"] == {"every": "once", "date": "2026-12-11", "time": "09:54"}
    assert rm.next_time(card["schedule"], LATE_MORNING) is not None, "the plan can be saved"
    assert "ఇప్పుడే" in card["card"]["when"] and "2-3 నిమిషాల్లో" in card["card"]["when"]
    assert "వంతుల" not in card["card"]["what"] and "ప్రతిసారి వేరే ఐటమ్స్" in card["card"]["what"]


def test_now_with_a_repeating_plan_keeps_the_repeat_and_says_both():
    model = json.dumps({"kind": "new_items", "every": "weekly", "day": 0, "time": "18:00", "lang": "en", "now": True})
    card = rm.plan_from_words(lambda *_a, **_k: model, "one now and every monday at 6 pm", "shop", "en",
                              now=LATE_MORNING)
    assert card["now"] is True and card["schedule"]["every"] == "weekly"
    assert card["card"]["when"].startswith("Right now") and "Every Monday at 18:00" in card["card"]["when"]


def test_no_model_still_understands_now():
    card = rm.plan_from_words(None, "ఇప్పుడే చేసి చూపించు", "shop", "te", now=LATE_MORNING)
    assert card["now"] is True and card["schedule"]["every"] == "once"


def test_a_now_plan_saves_makes_one_reel_at_once_and_never_a_second_that_day(tmp_path):
    machine = rm.ReelMachine(_db(tmp_path), write_text=None, clock=Clock(LATE_MORNING))
    card = rm.plan_from_words(None, "ఇప్పుడే చేయి", "shop", "te", now=LATE_MORNING)
    plan = machine.save_plan("u1", {"side": "shop", "business_id": "b1", "kind": card["kind"],
                                    "schedule": card["schedule"], "lang": "te"})
    first = machine.claim_now("u1", plan["id"])  # what the yes does for a shop plan
    assert first["draft_id"]
    machine.clock.at = datetime(2026, 12, 11, 4, 30, tzinfo=timezone.utc)  # the plan's own time comes round
    assert machine.claim_due() == [], "one reel per plan per day"


def test_the_card_shows_the_first_items_with_photo_and_price_before_the_yes(tmp_path):
    machine = rm.ReelMachine(_db(tmp_path), write_text=None, clock=Clock(LATE_MORNING))
    view = machine.preview("b1", "all_items", "", "te")
    assert len(view["items"]) == 3 and view["reason"] == ""
    first = view["items"][0]
    assert first["line"] == "Chicken Biryani — ₹250"
    assert first["photo"] == "/api/pos/shops/b1/photo/product/p1"
    assert "30 సెకన్లు" in view["flow"] and "ఫోటో" in view["flow"]
    assert machine.preview("b1", "best_sellers", "", "en") == {"items": [], "reason": "no_sales", "flow": ""}
