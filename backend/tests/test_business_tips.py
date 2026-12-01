"""ASKODOX సలహాలు (owner 2026-11-30): a tip a day fitted to how the business works, each with its setup route."""

from datetime import date

from app.services.business_tips import TIPS, tip_for


def test_tip_is_stable_for_the_day_and_fits_the_kind():
    a = tip_for("b1", ["2"], ["biryani"], date(2026, 12, 1))
    assert a == tip_for("b1", ["2"], ["biryani"], date(2026, 12, 1)), "same tip all day"
    assert a["route"].startswith("/") and "{id}" not in a["route"] and "b1" in a["route"]
    for day in range(1, 29):
        t = tip_for("b1", ["5"], ["gym"], date(2026, 12, day))
        assert t["id"] not in ("table_qr", "yield_cost", "job_ready"), "never a tip for another way of working"


def test_meat_shop_can_get_the_cost_per_kg_tip_and_skips_work():
    ids = {tip_for(f"b{i}", ["1"], ["chicken"], date(2026, 12, 1))["id"] for i in range(60)}
    assert "yield_cost" in ids
    assert tip_for("b1", ["1"], ["chicken"], date(2026, 12, 1), skip=[t["id"] for t in TIPS]) is None


def test_every_tip_has_both_languages_and_a_setup_button():
    for t in TIPS:
        assert t["te"] and t["en"] and t["button_te"] and t["button_en"] and t["route"].startswith("/"), t["id"]


def test_tip_follows_how_the_person_talks_and_never_counts_other_shops():
    from app.services import business_tips

    day = date(2026, 12, 1)
    said = ['2026-11-30: asked about "staff jeetham lekka ela" (done)']
    assert tip_for("b1", ["1"], [], day, said=said)["id"] == "attendance"
    said = ['2026-11-30: asked about "baaki vaallu dabbulu ivvatledu" (done)']
    assert tip_for("b1", ["1"], [], day, said=said)["id"] == "dues_date"
    assert tip_for("b1", ["1"], [], day, said=[]) == tip_for("b1", ["1"], [], day), "no talk = the day's rotation"
    assert not hasattr(business_tips, "peer_note"), "owner 2026-12-01: no 'N shops like yours' counts"
    for t in TIPS:
        assert "షాపుల్లో" not in t["te"] and "shops like yours" not in t["en"], t["id"]
