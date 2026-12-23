"""Offer notifications made by ASKODOX (owner 2026-12-22): from the shop's own records, one card, honest results."""
import json
import sqlite3
from datetime import datetime, timedelta, timezone

import pytest

from app.services import data_notices, notice_offers
from app.services.notice_broadcast import NoticeBroadcast, NoticeError
from app.services.notice_offers import NoticeOffers, art_for

NOON = datetime(2026, 12, 22, 6, 30, tzinfo=timezone.utc)
SETTINGS = {"notices.rate_paise": 10, "notices.max_recipients": 1000, "notices.per_day_sender": 3,
            "notices.per_day_receiver": 3}


class Clock:
    now = NOON

    def __call__(self):
        return self.now


def _setup(tmp_path, writer=None, followers=3):
    path = str(tmp_path / "o.db")
    conn = sqlite3.connect(path)
    conn.executescript(
        "CREATE TABLE pos_businesses (id TEXT, owner_user_id TEXT, name TEXT, phone TEXT, status TEXT, created_at TEXT);"
        "CREATE TABLE pos_products (id TEXT, business_id TEXT, name TEXT, name_te TEXT, unit TEXT, price_paise INTEGER,"
        " price_includes_tax INTEGER, rate_bp INTEGER, cess_bp INTEGER, track_stock INTEGER, active INTEGER, offer TEXT,"
        " created_at TEXT, buy_only INTEGER, ask_price INTEGER, sold_out_on TEXT, only_on TEXT, photo_at TEXT);"
        "CREATE TABLE pos_product_history (id INTEGER PRIMARY KEY, product_id TEXT, business_id TEXT, changes TEXT, at TEXT);"
        "CREATE TABLE pos_desk_orders (id TEXT, business_id TEXT, customer_user TEXT, stage TEXT, placed_at TEXT);"
        "CREATE TABLE shop_follows (business_id TEXT, app_user_id TEXT);"
        "CREATE TABLE shop_profiles (business_id TEXT, data TEXT);"
        "CREATE TABLE user_profiles (user_id TEXT, latitude REAL, longitude REAL);"
        "CREATE TABLE push_tokens (user_id TEXT, token TEXT);"
        "INSERT INTO pos_businesses VALUES ('b1','owner','శ్రీ చికెన్','9000000001','open','2026-01-01T00:00:00+00:00');")
    conn.execute("INSERT INTO shop_profiles VALUES ('b1', ?)", (json.dumps({"lat": "16.36", "lng": "80.84"}),))
    # the owner is far away right now: "near the shop" must still mean the shop
    conn.execute("INSERT INTO user_profiles VALUES ('owner', 28.6, 77.2)")
    for i in range(followers):
        conn.execute("INSERT INTO shop_follows VALUES ('b1', ?)", (f"f{i}",))
        conn.execute("INSERT INTO push_tokens VALUES (?, 't')", (f"f{i}",))
    if followers:
        conn.execute("INSERT INTO user_profiles VALUES ('near', 16.37, 80.85)")
        conn.execute("INSERT INTO push_tokens VALUES ('near', 't')")
    conn.commit()
    conn.close()
    clock = Clock()
    cast = NoticeBroadcast(path, setting=lambda k: SETTINGS[k], clock=clock)
    return path, clock, cast, NoticeOffers(cast, writer=writer)


def _item(path, pid="p1", name="Chicken", te="చికెన్", price=20000, unit="kg", offer=None, created="2026-02-01", **kw):
    row = {"id": pid, "business_id": "b1", "name": name, "name_te": te, "unit": unit, "price_paise": price,
           "price_includes_tax": 1, "rate_bp": 0, "cess_bp": 0, "track_stock": 0, "active": 1,
           "offer": json.dumps(offer) if offer else None, "created_at": created, "buy_only": 0, "ask_price": 0, **kw}
    conn = sqlite3.connect(path)
    conn.execute(f"INSERT INTO pos_products ({','.join(row)}) VALUES ({','.join('?' * len(row))})", tuple(row.values()))
    conn.commit()
    conn.close()


def _send(cast, d, txn="t1"):
    return cast.create("owner", title=d["title"], body=d["body"], audience=d["audience"], business_id="b1",
                       radius_km=d["radius_km"], client_txn_id=txn, charge=lambda r, p: {"charged": True, "paise": p},
                       ref=d["ref"], auto=d["auto"], lang=d["lang"])


class Push:
    configured = True

    def __init__(self):
        self.sent = []

    def notify(self, user, **kw):
        self.sent.append((user, kw))
        return 1


def test_the_owners_own_offer_comes_first_and_the_price_is_worked_out(tmp_path):
    path, _, _, offers = _setup(tmp_path)
    _item(path, "p0", "Eggs", "గుడ్లు", 600, "pcs")
    _item(path, offer={"kind": "percent", "bp": 1000})
    d = offers.draft("owner", "b1", lang="te")
    assert d["title"] == "చికెన్: 10% తగ్గింపు"
    assert d["body"] == "శ్రీ చికెన్: ₹200 → ₹180 / కిలో"
    assert (d["people"], d["cost_paise"], d["audience"]) == (4, 40, "both")  # 3 followers + the one near the SHOP
    assert d["image"][:3] == b"\xff\xd8\xff" and len(d["image"]) < 900_000


def test_a_lowered_price_is_told_only_when_it_is_really_lower(tmp_path):
    path, _, _, offers = _setup(tmp_path)
    _item(path, price=18000)
    conn = sqlite3.connect(path)
    conn.execute("INSERT INTO pos_product_history (product_id, business_id, changes, at) VALUES ('p1','b1',?,?)",
                 (json.dumps({"before": {"price_paise": 20000}, "after": {"price_paise": 18000}}),
                  (NOON - timedelta(hours=5)).isoformat()))
    conn.commit()
    assert offers.draft("owner", "b1", lang="en")["title"] == "Chicken: ₹20 less now"
    conn.execute("UPDATE pos_products SET price_paise = 21000")
    conn.commit()
    d = offers.draft("owner", "b1", lang="en")
    assert d["kind"] == "item" and "less" not in d["title"]


def test_never_an_item_a_customer_cannot_buy(tmp_path):
    path, _, _, offers = _setup(tmp_path)
    _item(path, "a", buy_only=1)
    _item(path, "b", ask_price=1)
    _item(path, "c", sold_out_on="2026-12-22")
    assert offers.draft("owner", "b1")["empty"] is True
    assert offers.home("owner", "b1") == {}


def test_own_words_keep_only_numbers_the_owner_or_the_shop_has(tmp_path):
    answers = iter(['{"title": "చికెన్ ₹150", "body": "ఈ రోజు మాత్రమే 50% తగ్గింపు", "item": "Chicken"}',
                    '{"title": "ఆదివారం చికెన్ ₹170", "body": "శ్రీ చికెన్ లో", "item": "Chicken"}'])
    path, _, _, offers = _setup(tmp_path, writer=lambda p: next(answers))
    _item(path)
    # the made-up 150 / 50% never goes out: asked once more
    assert offers.draft("owner", "b1", say="ఆదివారం చికెన్ 170 రూపాయలు")["title"] == "ఆదివారం చికెన్ ₹170"
    with pytest.raises(NoticeError) as bad:
        offers.draft("owner", "b1", say="call 9000000001")
    assert bad.value.code == "no_links"


def test_another_items_price_is_not_a_discount_and_a_dead_ai_never_sends_the_command(tmp_path):
    path, _, _, offers = _setup(tmp_path, writer=lambda p: '{"title": "Chicken 50% off", "body": "Chicken ₹50", "item": "Chicken"}')
    _item(path)
    _item(path, "p2", "Tea", "టీ", 5000, "")
    assert offers.draft("owner", "b1", say="chicken offer pampu") == {"want": "unclear", "business_id": "b1"}
    offers.writer = None
    assert offers.draft("owner", "b1", say="ఆఫర్ అందరికీ పంపు")["want"] == "unclear"


def test_a_corrected_typing_mistake_is_not_a_price_cut(tmp_path):
    path, _, _, offers = _setup(tmp_path)
    _item(path, created=(NOON - timedelta(hours=6)).isoformat())
    _item(path, "p2", "Mutton", "మటన్", 80000)
    conn = sqlite3.connect(path)
    for pid, was, now in (("p1", 21000, 20000), ("p2", 800000, 80000)):
        conn.execute("INSERT INTO pos_product_history (product_id, business_id, changes, at) VALUES (?,'b1',?,?)",
                     (pid, json.dumps({"before": {"price_paise": was}, "after": {"price_paise": now}}),
                      (NOON - timedelta(hours=5)).isoformat()))
    conn.commit()
    assert offers.draft("owner", "b1", lang="en")["kind"] in ("new", "item")


def test_no_pin_means_followers_and_what_is_shown_is_what_is_sent(tmp_path):
    path, _, cast, offers = _setup(tmp_path)
    _item(path)
    sqlite3.connect(path).executescript("DELETE FROM shop_profiles; UPDATE user_profiles SET latitude = 28.6, longitude = 77.2")
    d = offers.draft("owner", "b1")
    assert (d["audience"], d["people"], d["no_pin"]) == ("followers", 3, True)
    assert _send(cast, d)["people"] and _send(cast, d)["id"] == cast.mine("owner")[0]["id"]


def test_an_ended_offer_never_goes_again_even_the_third_time(tmp_path):
    path, clock, cast, offers = _setup(tmp_path)
    _item(path, offer={"kind": "percent", "bp": 500})
    first = _send(cast, offers.draft("owner", "b1"))
    clock.now += timedelta(days=1)
    second = _send(cast, offers.draft("owner", "b1", again=first["id"]), "t2")
    clock.now += timedelta(days=1)
    assert "5%" in offers.draft("owner", "b1", again=second["id"])["title"]
    sqlite3.connect(path).executescript("UPDATE pos_products SET offer = NULL")
    assert "5%" not in offers.draft("owner", "b1", again=second["id"])["title"]


def test_closed_shop_and_menu_rules_and_link_switches(tmp_path):
    path, _, _, offers = _setup(tmp_path)
    _item(path, "a", "Amount 5%", "", 5500, "")
    assert offers.draft("owner", "b1")["empty"] is True
    _item(path)
    conn = sqlite3.connect(path)
    conn.executescript("CREATE TABLE shop_links (business_id TEXT, settings TEXT);"
                       "INSERT INTO shop_links VALUES ('b1', '{\"show_call\": false, \"show_map\": false}');")
    assert set(offers.ways("b1")) == {"order_code"}
    conn.executescript("UPDATE pos_businesses SET status = 'paused'")
    assert offers.home("owner", "b1") == {}
    with pytest.raises(NoticeError) as closed:
        offers.draft("owner", "b1")
    assert closed.value.code == "shop_closed"


def test_spoken_send_no_or_a_question_is_not_a_new_offer(tmp_path):
    path, _, _, offers = _setup(tmp_path, writer=lambda p: '{"want": "send"}')
    _item(path)
    assert offers.draft("owner", "b1", say="పంపు")["want"] == "send"


def test_one_card_no_means_quiet_and_nothing_twice(tmp_path):
    path, clock, cast, offers = _setup(tmp_path)
    _item(path, offer={"kind": "bxgy", "buy": 1, "free": 1})
    card = offers.home("owner", "b1")
    assert card["card"] == "offer" and card["people"] == 4 and card["title"] == "చికెన్: 1 కొంటే 1 ఉచితం"
    for day in range(3):
        offers.answer("owner", "b1", "offer", "p1", "no")
        assert offers.home("owner", "b1") == {}
        clock.now += timedelta(days=1)
    assert offers.home("owner", "b1") == {}  # three in a row = a week
    clock.now += timedelta(days=6)
    assert offers.home("owner", "b1")["card"] == "offer"
    clock.now = clock.now.replace(hour=17)  # 22:30 IST
    assert offers.home("owner", "b1") == {}
    with pytest.raises(NoticeError):
        offers.home("someone", "b1")


def test_nobody_to_tell_asks_to_send_the_shop_link_once_a_week(tmp_path):
    path, clock, _, offers = _setup(tmp_path, followers=0)
    _item(path)
    assert offers.home("owner", "b1")["card"] == "grow"
    offers.answer("owner", "b1", "grow", "grow", "yes")
    assert offers.home("owner", "b1") == {}
    clock.now += timedelta(days=8)
    assert offers.home("owner", "b1")["card"] == "grow"


def test_result_counts_orders_of_people_who_opened_it(tmp_path):
    path, clock, cast, offers = _setup(tmp_path)
    _item(path, offer={"kind": "percent", "bp": 500})
    sent = _send(cast, offers.draft("owner", "b1"))
    cast.deliver(sent["id"], Push())
    assert offers.home("owner", "b1") == {}  # sent today, too early for a result
    clock.now += timedelta(minutes=20)
    cast.open(sent["id"], "f0")
    cast.open(sent["id"], "f1")
    later = (clock.now + timedelta(minutes=5)).isoformat()
    conn = sqlite3.connect(path)
    conn.executemany("INSERT INTO pos_desk_orders VALUES (?,?,?,?,?)", [
        ("o1", "b1", "f0", "done", later), ("o2", "b1", "f1", "cancelled", later), ("o3", "b1", "f2", "done", later),
        ("o4", "b2", "f0", "done", later), ("o5", "b1", "f1", "placed", (NOON - timedelta(hours=1)).isoformat())])
    conn.commit()
    clock.now = NOON + timedelta(hours=4)
    push = Push()
    assert offers.tell_results(push.notify) == 1 and offers.tell_results(push.notify) == 0
    assert push.sent[0][0] == "owner" and "4 మందికి" in push.sent[0][1]["body"] and "1 ఆర్డర్" in push.sent[0][1]["body"]
    card = offers.home("owner", "b1")
    assert (card["card"], card["reached"], card["opened"], card["orders"], card["can_again"]) == ("result", 4, 2, 1, False)
    clock.now = NOON + timedelta(days=1)
    assert offers.home("owner", "b1")["can_again"] is True
    assert offers.draft("owner", "b1", again=sent["id"])["title"] == sent["title"]
    # the offer ended: its old words never go out again
    conn.execute("UPDATE pos_products SET offer = NULL")
    conn.commit()
    assert "5%" not in offers.draft("owner", "b1", again=sent["id"])["title"]
    offers.answer("owner", "b1", "result", sent["id"], "no")
    assert offers.home("owner", "b1").get("card") != "result"


def test_the_receiver_finds_it_again_with_real_ways_to_buy(tmp_path):
    path, clock, cast, offers = _setup(tmp_path)
    _item(path)
    sent = _send(cast, offers.draft("owner", "b1"))
    cast.deliver(sent["id"], Push())
    row = offers.received("f0")[0]
    assert row["from_shop"] == "శ్రీ చికెన్" and row["seen"] is False and "sender" not in row
    assert offers.received("stranger") == []
    ways = offers.ways("b1")
    assert ways["order_code"] == "ASKODOX-ORDER:b1" and ways["phone"] == "9000000001" and ways["lat"] == 16.36
    sqlite3.connect(path).executescript("UPDATE pos_businesses SET status = 'closed'")
    assert "order_code" not in offers.ways("b1")
    clock.now += timedelta(days=181)
    assert offers.purge() == 1 and offers.received("f0") == []


def test_words_in_three_languages_and_the_kept_days():
    assert {row["id"]: row.get("days") for row in data_notices.RETENTION}["offer_notices"] == notice_offers.KEEP_DAYS
    assert art_for("చికెన్ కర్రీ") in ("chicken", "curry") and art_for("zzqx") == ""
    assert [art_for(w) for w in ("Misc", "Mask", "మాస్క్", "Curd", "Church gate")] == [""] * 5
    assert (art_for("Shirts"), art_for("మటన్")) == ("shirt", "mutton")
    assert [art_for(w) for w in ("మసాలా దోశ", "వడ", "డోలు", "పాన్", "బిర్యానీ")] == ["dosa", "vada", "", "", ""]


def test_routes(tmp_path):
    from app.api.routes import notices

    paths = [r.path for r in notices.router.routes]
    for fixed in ("/api/notices/home", "/api/notices/received", "/api/notices/mine"):
        assert paths.index(fixed) < paths.index("/api/notices/{notice_id}")


def test_a_picture_by_the_other_names_and_never_a_wrong_thing(tmp_path, monkeypatch):
    from app.services import poster_draw
    from app.services.item_names import name_key

    path, _, _, offers = _setup(tmp_path)
    _item(path, name="ఉల్లిగడ్డ", te="")
    drawn = []
    monkeypatch.setattr(poster_draw, "build_png", lambda poster: drawn.append(poster["items"][0]["art"]) or b"")
    offers.draft("owner", "b1")
    conn = sqlite3.connect(path)
    conn.execute("CREATE TABLE item_name_words (name_key TEXT, words_json TEXT)")
    conn.execute("INSERT INTO item_name_words VALUES (?, ?)", (name_key("ఉల్లిగడ్డ", ""), '["pyaz", "onion"]'))
    conn.commit()
    offers.draft("owner", "b1")
    assert drawn == ["", "onion"]
