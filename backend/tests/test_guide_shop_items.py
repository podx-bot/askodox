"""Owner 2026-12-18: on a shop's page the help answers "what does tea cost" from THAT shop's items, never a market
price, and only for the shop's own people."""

import sqlite3
from types import SimpleNamespace

from app.api.routes.in_app_assistant import _guide_shop_items
from app.services.session_tokens import issue_token

SECRET = "s" * 40


def _request(db, user=""):
    headers = {"authorization": "Bearer " + issue_token(user, SECRET)} if user else {}
    container = SimpleNamespace(settings=SimpleNamespace(database_path=db, session_token_secret=SECRET))
    return SimpleNamespace(headers=headers, app=SimpleNamespace(state=SimpleNamespace(container=container)))


def _db(tmp_path):
    db = str(tmp_path / "g.db")
    with sqlite3.connect(db) as c:
        c.execute("CREATE TABLE pos_businesses (id TEXT, owner_user_id TEXT)")
        c.execute("CREATE TABLE pos_members (business_id TEXT, app_user_id TEXT, active INTEGER)")
        c.execute("CREATE TABLE pos_products (business_id TEXT, name TEXT, name_te TEXT, price_paise INTEGER, active INTEGER)")
        c.execute("INSERT INTO pos_businesses VALUES ('b1', 'owner')")
        c.execute("INSERT INTO pos_members VALUES ('b1', 'staff', 1)")
        c.executemany("INSERT INTO pos_products VALUES ('b1', ?, ?, ?, 1)",
                      [("Tea", "టీ", 1000), ("Biscuit", "", 500), ("Coffee", "", 1500)])
        c.execute("INSERT INTO pos_products VALUES ('b2', 'Tea', '', 2500, 1)")
    return db


def test_owner_and_staff_get_their_own_prices(tmp_path):
    db = _db(tmp_path)
    for user in ("owner", "staff"):
        block = _guide_shop_items(_request(db, user), "b1")
        assert "Tea / టీ = ₹10" in block and "Coffee = ₹15" in block
        assert "₹25" not in block  # another shop's price never comes in
        assert "Never give a usual, market" in block


def test_strangers_and_guests_get_nothing(tmp_path):
    db = _db(tmp_path)
    assert _guide_shop_items(_request(db, "someone"), "b1") == ""
    assert _guide_shop_items(_request(db), "b1") == ""
    assert _guide_shop_items(_request(db, "owner"), "") == ""
