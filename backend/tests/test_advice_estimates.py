"""Owner 2026-12-17 ("Fix" after the advice check): ASKODOX advice never gives away one shop's numbers.

* a rate guess needs 3+ shops, is averaged and rounded, and the screens call it అంచనా (estimate);
* business know-how goes to the brain as ASKODOX's own advice, never as "a corrected mistake" or a shop's experience;
* today's tip takes అవును / సరిచెయ్యి / కాదు and a tip the shop answered is not shown again.
"""
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

import pytest

from app.services import advice_memory, answer_corrections, business_tips, rate_estimate

ROOT = Path(__file__).resolve().parents[2]


def test_rate_estimate_needs_three_shops_and_is_rounded():
    assert rate_estimate.estimate([24000, 26000]) is None, "two shops = one shop's rate is guessable"
    assert rate_estimate.estimate([24000, 26000, 25500]) == 25000
    assert rate_estimate.estimate([150, 200, 200]) == 200
    one_odd = rate_estimate.estimate([24000, 24500, 25000, 25500, 99000])
    assert one_odd == 25000, "from 5 shops the lowest and highest are left out"
    assert rate_estimate.estimate([0, None, 300, 300]) is None


def test_menu_rate_guess_is_an_estimate_from_three_shops(tmp_path):
    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_store import PosStore

    store = PosStore(str(tmp_path / "pos.db"))
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a: None, pay_to=lambda *a: [])
    mine = store.create_business("app-phone-9400000901", {"name": "Mine", "state_code": "37"})["id"]

    def guess() -> object:
        items = [{"name": "Chicken Biryani", "price_paise": 0}]
        desk._suggest_rates(mine, items)
        return items[0].get("suggested_price_paise")

    for i, price in enumerate((24000, 26000, 25500)):
        owner = f"app-phone-94000009{10 + i}"
        other = store.create_business(owner, {"name": f"Shop {i}", "state_code": "37"})["id"]
        store.add_product(other, owner, {"name": "Chicken Biryani", "unit": "plate", "price_paise": price})
        if i < 2:
            assert guess() is None, "under 3 shops: no guess (one shop's rate would show)"
    assert guess() == 25000, "the average Rs 251.67 rounded to Rs 5 -- no shop's own rate"


def test_screens_never_call_a_guess_other_shops_rate():
    bad = ("వేరే షాపుల్లో", "వేరే షాపుల రేట్లు", "దగ్గర్లో షాపుల రేట్లు", "other shops: ", "Rates of other shops",
           "other shops\\' rates")
    found = []
    for path in (ROOT / "lib").rglob("*.dart"):
        text = path.read_text(encoding="utf-8", errors="ignore")
        found += [f"{path.relative_to(ROOT)}: {w}" for w in bad if w in text]
    assert not found, "\n".join(found)


def test_know_how_is_its_own_block_and_corrections_stay_corrections():
    block = answer_corrections.prompt_block([
        "Q: x -> right answer y",
        f"{answer_corrections.KNOW_HOW_PREFIX} Fill racks before the rush | రద్దీకి ముందే ర్యాక్స్ నింపండి",
    ])
    fixes, know = block.split("ASKODOX BUSINESS KNOW-HOW")
    assert "STAFF-CHECKED CORRECTIONS" in fixes and "Fill racks" not in fixes
    assert "Fill racks" in know and "estimate" in know and "a shop's experience" in know
    only = answer_corrections.prompt_block([f"{answer_corrections.KNOW_HOW_PREFIX} tip"])
    assert "STAFF-CHECKED CORRECTIONS" not in only


def test_every_advice_prompt_carries_the_shop_secret_rule():
    block = advice_memory.prompt_block([])
    assert advice_memory.SHOP_SECRET_RULE in block
    for words in ("never name another shop", "a shop told us", "షాప్ అనుభవం", "estimate", "అంచనా"):
        assert words.lower() in block.lower(), words
    from app.services import mentor

    assert "a shop told us" in mentor._PROMPT and "అంచనా" in mentor._PROMPT


def test_tip_answers_yes_no_stop(tmp_path):
    db = str(tmp_path / "t.db")
    now = datetime(2026, 12, 17, 6, tzinfo=timezone.utc)
    day = date(2026, 12, 17)
    first = business_tips.tip_for("b1", ["1"], [], day)
    business_tips.record(db, "b1", "u1", first["id"], "no", now)
    done, stopped = business_tips.choices(db, "b1", now)
    assert done == {first["id"]} and not stopped
    second = business_tips.tip_for("b1", ["1"], [], day, skip=done)
    assert second and second["id"] != first["id"], "no = the next tip comes"
    business_tips.record(db, "b1", "u1", second["id"], "yes", now)
    assert business_tips.choices(db, "b1", now)[0] == {first["id"], second["id"]}
    assert business_tips.choices(db, "b2", now) == (set(), False), "another shop's answers never count"
    business_tips.record(db, "b1", "u1", "", "stop", now)
    assert business_tips.choices(db, "b1", now + timedelta(days=29))[1] is True
    assert business_tips.choices(db, "b1", now + timedelta(days=31))[1] is False, "the long quiet (API stop) lasts 30 days"
    with pytest.raises(ValueError):
        business_tips.record(db, "b1", "u1", "made_up", "yes", now)
    with pytest.raises(ValueError):
        business_tips.record(db, "b1", "u1", first["id"], "maybe", now)
