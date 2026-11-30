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


def test_peer_count_only_with_enough_shops(tmp_path):
    import sqlite3

    from app.services.business_tips import peer_note

    conn = sqlite3.connect(str(tmp_path / "p.db"))
    conn.execute("CREATE TABLE pos_businesses (id TEXT, template TEXT)")
    conn.execute("CREATE TABLE shop_links (business_id TEXT)")
    for i in range(6):
        conn.execute("INSERT INTO pos_businesses VALUES (?, 'food')", (f"b{i}",))
    assert peer_note(conn, "b0", "shop_link") is None, "fewer than 3 users -> nothing"
    for i in range(1, 4):
        conn.execute("INSERT INTO shop_links VALUES (?)", (f"b{i}",))
    note = peer_note(conn, "b0", "shop_link")
    assert note == {**note, "shops": 5, "using": 3}
    assert peer_note(conn, "b0", "flash_offer") is None
    conn.execute("DELETE FROM pos_businesses WHERE id IN ('b4', 'b5')")
    assert peer_note(conn, "b0", "shop_link") is None, "fewer than 5 peers -> nothing"
