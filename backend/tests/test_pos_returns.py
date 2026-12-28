"""Returns at ANY hour (owner 2026-12-05): the customer asks from a bill the shop sent; the shop's own rules (said in
words) accept / decline by themselves, otherwise the owner says yes / no; pickup by the shop's own people; the refund is
the shop's own credit note (stock back) with the owner's yes on how the money went back."""
import sqlite3
from datetime import datetime, timedelta, timezone

import pytest

from app.services.pos_bills import PosBills
from app.services.pos_quick_bill import PosQuickBill
from app.services.pos_returns import PosReturns, decide, parse_said, pickup_time, reason_text
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000401"
CUSTOMER = "app-phone-9400000499"
OTHER = "app-phone-9400000477"


class _Jobs:
    def __init__(self):
        self.made = []

    def create(self, business_id, user, data):
        self.made.append((business_id, user, data))
        return {"id": "dlv_test"}


@pytest.fixture()
def env(tmp_path):
    now = [datetime(2026, 12, 4, 17, 0, tzinfo=timezone.utc)]  # 22:30 in India: after closing time
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    biz = store.create_business(OWNER, {"name": "Lakshmi Stores", "template": "general", "invoice_prefix": "LS",
                                        "state_code": "37", "registration_type": "unregistered"})["id"]
    store.add_product(biz, OWNER, {"name": "Steel Bottle", "unit": "pcs", "price_paise": 25000, "track_stock": True})
    store.add_product(biz, OWNER, {"name": "Tomato vegetables", "unit": "pcs", "price_paise": 4000})
    pushes = []
    notify = lambda u, t, b, r, k: pushes.append((u, t, r, k))
    bills = PosBills(store, notify=notify, pay_to=lambda *a: [], clock=lambda: now[0])
    with sqlite3.connect(store.db_path) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS auth_accounts (phone_key TEXT PRIMARY KEY, user_id TEXT NOT NULL,"
                     " created_at TEXT, last_sign_in_at TEXT, sign_ins INTEGER)")
        conn.execute("INSERT INTO auth_accounts VALUES ('9400000499', ?, '', '', 1)", (CUSTOMER,))
    inv = PosQuickBill(store).make(biz, OWNER, {"lines": [{"item_no": 1, "count": 2}, {"item_no": 2, "count": 1}],
                                                "advance_paise": 0, "phone": "9400000499",
                                                "client_txn_id": "qb-ret-0001"})
    bills.send(biz, OWNER, inv["id"], "9400000499", base_url="https://x.test")
    jobs = _Jobs()
    returns = PosReturns(store, notify=notify, deliveries=jobs, clock=lambda: now[0])
    return store, returns, biz, inv, pushes, jobs, now


def test_owner_rules_heard_from_words_in_any_language():
    assert parse_said("7 రోజుల్లో రిటర్న్")["days"] == 7
    assert parse_said("returns within 3 days")["days"] == 3
    assert parse_said("కూరగాయలు, పాలు రిటర్న్ లేదు")["never"] == "కూరగాయలు, పాలు"
    assert parse_said("no returns on vegetables, milk")["never"] == "vegetables, milk"
    assert parse_said("returns off")["enabled"] is False
    assert parse_said("hello there")["found"] == []


def test_decide_is_pure_and_names_the_reason():
    t0 = datetime(2026, 12, 1, tzinfo=timezone.utc)
    rules = {"enabled": True, "days": 3, "never": "vegetables"}
    assert decide(None, t0, ["Bottle"], t0)["status"] == "asked"
    assert decide(rules, t0, ["Bottle"], t0 + timedelta(days=2))["status"] == "accepted"
    assert decide(rules, t0, ["Bottle"], t0 + timedelta(days=5)) == {"status": "declined", "reason": "days:3"}
    assert decide(rules, t0, ["Tomato vegetables"], t0)["reason"] == "never:Tomato vegetables"
    assert decide({"enabled": False}, t0, ["x"], t0)["reason"] == "no_returns"
    assert "3" in reason_text("days:3", True) and "3 days" in reason_text("days:3", False)


def test_pickup_time_is_never_in_the_past():
    now = datetime(2026, 12, 4, 17, 0, tzinfo=timezone.utc)  # 22:30 IST
    assert pickup_time("evening", now).startswith("2026-12-05T18:00")  # today's evening is gone
    assert pickup_time("morning", now).startswith("2026-12-05T08:00")
    assert pickup_time("night", now).startswith("2026-12-05T21:00")


def test_late_night_return_owner_decides_then_pickup_then_refund_credit_note(env):
    store, returns, biz, inv, pushes, jobs, now = env
    opts = returns.options(CUSTOMER, inv["id"])
    assert opts["likely"] == "asked" and [l["name"] for l in opts["lines"]] == ["Steel Bottle", "Tomato vegetables"]
    with pytest.raises(PosError):
        returns.options(OTHER, inv["id"])  # not their bill
    with pytest.raises(PosError):
        returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "damaged", "address": ""})
    got = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1, "qty_milli": 1000}],
                                 "reason": "damaged", "when": "morning", "address": "Door 4-12, Gandhi Nagar"})
    assert got["status"] == "asked" and got["pickup_at"].startswith("2026-12-05T08:00")
    assert pushes[-1][0] == OWNER and pushes[-1][2] == f"/pos/{biz}/returns"
    with pytest.raises(PosError):  # one open return per bill
        returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "damaged",
                               "bring_self": True})
    with pytest.raises(PosError):
        returns.pickup(biz, OWNER, got["id"])  # accept first
    ok = returns.decide_owner(biz, OWNER, got["id"], True)
    assert ok["status"] == "accepted" and pushes[-1][0] == CUSTOMER
    sent = returns.pickup(biz, OWNER, got["id"])
    assert sent["status"] == "pickup" and jobs.made[-1][2]["from"].startswith("Door 4-12")
    assert jobs.made[-1][2]["to"] == "Lakshmi Stores" and jobs.made[-1][2]["ask"] == "auto"
    with pytest.raises(PosError):
        returns.received(biz, OWNER, got["id"], "gold")
    done = returns.received(biz, OWNER, got["id"], "upi")
    assert done["status"] == "refunded" and done["refund_paise"] == 25000 and done["refund_method"] == "upi"
    with sqlite3.connect(store.db_path) as conn:
        kinds = [r[0] for r in conn.execute("SELECT doc_kind FROM pos_invoices WHERE original_invoice_id = ?",
                                            (inv["id"],))]
    assert kinds == ["credit_note"]
    assert returns.mine(CUSTOMER)["returns"][0]["status"] == "refunded"
    assert pushes[-1][0] == CUSTOMER and "₹250" in pushes[-1][1]


def test_rules_said_by_owner_decide_without_him(env):
    store, returns, biz, inv, pushes, jobs, now = env
    with pytest.raises(PosError):
        returns.say_rules(biz, OTHER, "7 రోజుల్లో రిటర్న్")  # not his shop
    assert returns.say_rules(biz, OWNER, "hello")["found"] == []
    returns.say_rules(biz, OWNER, "7 రోజుల్లో రిటర్న్")
    returns.say_rules(biz, OWNER, "no returns on vegetables")
    assert returns.get_rules(biz, OWNER)["rules"] == {"enabled": True, "days": 7, "never": "vegetables",
                                                      "said": "no returns on vegetables"}
    veg = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 2}], "reason": "quality",
                                 "bring_self": True})
    assert veg["status"] == "declined" and "Tomato vegetables" in veg["why_en"]
    bottle = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "size",
                                    "bring_self": True})
    assert bottle["status"] == "accepted" and bottle["decided_by"] == "rules" and bottle["bring_self"]
    with pytest.raises(PosError):
        returns.pickup(biz, OWNER, bottle["id"])  # the customer brings it
    assert returns.cancel(CUSTOMER, bottle["id"])["status"] == "cancelled"
    now[0] += timedelta(days=9)
    late = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "size",
                                  "bring_self": True})
    assert late["status"] == "declined" and "7" in late["why_te"]
    assert [r["status"] for r in returns.shop_list(biz, OWNER)["returns"]] == ["declined", "declined"]


def test_routes_need_sign_in():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    assert client.get("/api/me/returns").status_code == 401
    assert client.post("/api/me/returns", json={"invoice_id": "x", "reason": "damaged"}).status_code == 401
    assert client.get("/api/pos/businesses/b1/returns").status_code == 401
    assert client.get("/api/pos/businesses/b1/returns/r1/photo/p1").status_code == 401
    page = client.get("/b/nottherealtoken1/return")  # bill-link page: public, but the token must be real
    assert page.status_code == 404 and "<script" not in page.text
    assert "default-src 'none'" in page.headers["content-security-policy"]


def _jpeg(color=(200, 40, 40)) -> bytes:
    import io

    from PIL import Image

    out = io.BytesIO()
    Image.new("RGB", (1800, 900), color).save(out, "JPEG")
    return out.getvalue()


def test_photo_ai_never_declines_but_a_doubt_goes_to_the_owner(env):
    import base64

    store, returns, biz, inv, pushes, jobs, now = env
    returns.say_rules(biz, OWNER, "7 రోజుల్లో రిటర్న్")
    seen = []

    def reader(photos, reason, items):
        seen.append((len(photos), reason, items))
        return {"verdict": "not_seen", "seen_en": "A clean, unbroken bottle.", "seen_te": "బాటిల్ బాగానే ఉంది.",
                "extra": "https://x.test 9876543210"}

    returns.photo_reader = reader
    photo = base64.b64encode(_jpeg()).decode()
    doubt = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "damaged",
                                   "bring_self": True, "photos": [photo, "data:image/jpeg;base64," + photo]})
    # the rules would accept; the photo did not show the damage -> the OWNER says yes / no (never an AI "no")
    assert doubt["status"] == "asked" and doubt["photo_verdict"] == "not_seen"
    assert doubt["photo_note"] == "బాటిల్ బాగానే ఉంది." and len(doubt["photos"]) == 2
    assert seen == [(2, "damaged", ["Steel Bottle"])]
    assert [u for u, t, r, k in pushes if k == f"ret:{doubt['id']}:asked"] == [OWNER]
    data, mime = returns.photo(biz, OWNER, doubt["id"], doubt["photos"][0])
    assert mime == "image/jpeg" and data[:3] == b"\xff\xd8\xff" and len(data) < 300_000  # shrunk
    with pytest.raises(PosError):
        returns.photo(biz, OTHER, doubt["id"], doubt["photos"][0])  # only the shop
    returns.cancel(CUSTOMER, doubt["id"])
    returns.photo_reader = lambda *a: {"verdict": "matches", "seen_te": "బాటిల్ పగిలింది."}
    ok = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "damaged",
                                "bring_self": True, "photos": [photo]})
    assert ok["status"] == "accepted" and ok["photo_verdict"] == "matches"
    with pytest.raises(PosError):
        returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "damaged",
                               "bring_self": True, "photos": ["bm90IGEgcGhvdG8="]})  # not a picture


def test_photo_check_cleaning_and_read_photos_without_a_model():
    from app.services.pos_returns import clean_photo_check, read_photos

    assert clean_photo_check({"verdict": "MATCHES", "seen_en": "cracked lid"})["verdict"] == "matches"
    assert clean_photo_check({"verdict": "maybe"})["verdict"] == "unclear"
    assert clean_photo_check({"verdict": "not_seen", "seen_en": "looks fake to me"})["seen_en"] == ""
    assert clean_photo_check({"seen_te": "call 9876543210"})["seen_te"] == ""
    assert read_photos(None, [(b"x", "image/jpeg")], "damaged", ["Bottle"])["verdict"] == "unclear"


def test_whatsapp_bill_customer_without_the_app_asks_from_the_bill_link(env, tmp_path):
    store, returns, biz, inv2, pushes, jobs, now = env
    inv = PosQuickBill(store).make(biz, OWNER, {"lines": [{"item_no": 1, "count": 1}], "advance_paise": 0,
                                                "phone": "9400000555", "client_txn_id": "qb-ret-0002"})
    PosBills(store, notify=lambda *a: None, pay_to=lambda *a: [], clock=lambda: now[0]).send(
        biz, OWNER, inv["id"], "9400000555", base_url="https://x.test")
    with sqlite3.connect(store.db_path) as conn:
        token = conn.execute("SELECT token FROM pos_bill_shares WHERE invoice_id = ?", (inv["id"],)).fetchone()[0]
    assert returns.web_status(token) is None
    assert returns.web_options(token)["lines"][0]["name"] == "Steel Bottle"
    with pytest.raises(PosError):
        returns.web_options("nottherealtoken1")
    pushes.clear()
    status = returns.web_ask(token, {"lines": [{"line_no": 1}], "reason": "wrong_item", "when": "morning",
                                     "address": "Door 4-12, Gandhi Road", "photos": [_jpeg()]})
    assert status["status"] == "asked" and status["from_bill_link"] and len(status["photos"]) == 1
    assert [k for u, t, r, k in pushes] == [f"ret:{status['id']}:asked"]  # the owner only (customer has no app)
    with pytest.raises(PosError):  # one open return per bill
        returns.web_ask(token, {"lines": [{"line_no": 1}], "reason": "wrong_item", "bring_self": True})
    returns.decide_owner(biz, OWNER, status["id"], True)
    assert returns.web_status(token)["status"] == "accepted"
    # the other customer's bill token never shows this return
    with sqlite3.connect(store.db_path) as conn:
        other = conn.execute("SELECT token FROM pos_bill_shares WHERE invoice_id = ?", (inv2["id"],)).fetchone()[0]
    assert returns.web_status(other) is None


def test_bill_link_pages_work_without_script(tmp_path, monkeypatch):
    from app.services import pos_return_pages as pages

    options = {"shop": "Lakshmi <Stores>", "number": "LS/1", "rules": {"enabled": True, "days": 7},
               "lines": [{"line_no": 1, "name": "Steel Bottle", "qty_milli": 1000, "unit": "pcs"},
                         {"line_no": 2, "name": "Tomato", "qty_milli": 1000, "unit": "pcs", "never": True}]}
    html = pages.form("tok12345678", options, error="ఎందుకో ఎంచుకోండి.")
    assert "<script" not in html and 'enctype="multipart/form-data"' in html and "Lakshmi &lt;Stores&gt;" in html
    assert 'value="2" disabled' in html and "7 రోజుల్లోనే" in html
    assert "/b/tok12345678/return" in pages.bill_block("tok12345678", None)
    block = pages.bill_block("tok12345678", {"status": "refunded", "why_te": "", "refund_paise": 25000,
                                             "refund_method": "upi", "pickup_at": ""})
    assert "₹250" in block and "UPI" in block


def test_bill_link_return_through_the_real_pages():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    container = app.state.container
    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    container.pos_store = store
    biz = store.create_business(OWNER, {"name": "Page Stores", "template": "general", "invoice_prefix": "PG",
                                        "state_code": "37", "registration_type": "unregistered"})["id"]
    store.add_product(biz, OWNER, {"name": "Steel Bottle", "unit": "pcs", "price_paise": 25000})
    bills = PosBills(store, notify=lambda *a: None, pay_to=lambda *a: [])
    inv = PosQuickBill(store).make(biz, OWNER, {"lines": [{"item_no": 1, "count": 1}], "advance_paise": 0,
                                                "phone": "9400000566", "client_txn_id": "qb-ret-page-01"})
    bills.send(biz, OWNER, inv["id"], "9400000566",
                                                                     base_url="https://x.test")
    with sqlite3.connect(store.db_path) as conn:
        token = conn.execute("SELECT token FROM pos_bill_shares WHERE invoice_id = ?", (inv["id"],)).fetchone()[0]
    bill = client.get(f"/b/{token}")
    assert bill.status_code == 200 and f"/b/{token}/return" in bill.text
    form = client.get(f"/b/{token}/return")
    assert form.status_code == 200 and "Steel Bottle" in form.text
    bad = client.post(f"/b/{token}/return", data={"line": "1"}, follow_redirects=False)
    assert bad.status_code == 400 and "ఎందుకో" in bad.text
    sent = client.post(f"/b/{token}/return", data={"line": "1", "reason": "damaged", "bring_self": "1"},
                       files={"photo": ("p.jpg", _jpeg(), "image/jpeg")}, follow_redirects=False)
    assert sent.status_code == 303 and sent.headers["location"].startswith(f"/b/{token}")
    after = client.get(f"/b/{token}")
    assert "షాపు యజమాని చూస్తున్నారు" in after.text  # no rules said -> the owner decides


def test_not_like_the_photo_is_compared_with_the_shops_own_listing_photo(env):
    """Problem 6 (owner 2026-12-05): "it looked different in the photo" -- the AI gets the shop's own photo first."""
    import base64

    store, returns, biz, inv, pushes, jobs, now = env
    listing = _jpeg((20, 60, 200))
    with sqlite3.connect(store.db_path) as conn:
        pid = conn.execute("SELECT product_id FROM pos_invoice_lines WHERE invoice_id = ? AND line_no = 1",
                           (inv["id"],)).fetchone()[0]
        conn.execute("INSERT INTO pos_product_photos (business_id, product_id, image, mime, updated_at) VALUES"
                     " (?,?,?,?,?)", (biz, pid, listing, "image/jpeg", "2026-12-01"))
    got = []

    def reader(photos, reason, items, reference=None):
        got.append((reason, reference))
        return {"verdict": "matches", "seen_te": "రంగు ఫోటోలో కంటే వేరుగా ఉంది."}

    returns.photo_reader = reader
    out = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "looks_different",
                                 "bring_self": True, "photos": [base64.b64encode(_jpeg()).decode()]})
    assert got and got[0][0] == "looks_different" and got[0][1] == (listing, "image/jpeg")
    assert out["photo_verdict"] == "matches"


def test_read_photos_puts_the_listing_photo_first():
    from app.services.pos_returns import read_photos

    class _Svc:
        anthropic_api_key = "k"

        def __init__(self):
            self.seen = None

        def _analyze_claude_many(self, prompt, parts):
            self.seen = (prompt, parts)
            return {"verdict": "matches"}

    svc = _Svc()
    read_photos(svc, [(b"customer", "image/jpeg")], "looks_different", ["Saree"], (b"shop", "image/jpeg"))
    assert svc.seen[1][0] == (b"shop", "image/jpeg") and "listing photo" in svc.seen[0]


def test_packing_photo_is_the_reference_when_the_parcel_was_photographed(env):
    """Owner 2026-12-11: what LEFT the shop (its packing photo) beats the listing photo; the reader is told which."""
    import base64

    from app.services.pos_returns import read_photos

    store, returns, biz, inv, pushes, jobs, now = env
    packed = _jpeg((200, 10, 10))
    with sqlite3.connect(store.db_path) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS pos_desk_orders (id TEXT PRIMARY KEY, invoice_id TEXT, delivered_at TEXT)")
        conn.execute("INSERT INTO pos_desk_orders (id, invoice_id, delivered_at) VALUES ('dsk_1', ?, ?)",
                     (inv["id"], now[0].isoformat()))
        conn.execute("CREATE TABLE IF NOT EXISTS pos_pack_checks (id TEXT PRIMARY KEY, order_id TEXT NOT NULL,"
                     " business_id TEXT NOT NULL, by_user TEXT NOT NULL, created_at TEXT NOT NULL)")
        conn.execute("CREATE TABLE IF NOT EXISTS pos_pack_photos (id TEXT PRIMARY KEY, check_id TEXT NOT NULL,"
                     " data BLOB NOT NULL, mime TEXT NOT NULL, created_at TEXT NOT NULL)")
        conn.execute("INSERT INTO pos_pack_checks VALUES ('pk_1', 'dsk_1', ?, ?, ?)", (biz, OWNER, now[0].isoformat()))
        conn.execute("INSERT INTO pos_pack_photos VALUES ('pp_1', 'pk_1', ?, 'image/jpeg', ?)", (packed, now[0].isoformat()))
    got = []
    returns.photo_reader = lambda photos, reason, items, reference=None: got.append(reference) or {"verdict": "matches"}
    returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "damaged",
                           "bring_self": True, "photos": [base64.b64encode(_jpeg()).decode()]})
    assert got and got[0] == (packed, "image/jpeg", "packing")

    class _Svc:
        anthropic_api_key = "k"
        seen = None

        def _analyze_claude_many(self, prompt, parts):
            _Svc.seen = (prompt, parts)
            return {"verdict": "matches"}

    read_photos(_Svc(), [(b"c", "image/jpeg")], "damaged", ["Bottle"], (b"pack", "image/jpeg", "packing"))
    assert _Svc.seen[1][0] == (b"pack", "image/jpeg") and "while packing" in _Svc.seen[0]


HOME = (16.36012, 80.84034)
SHOP = (16.43111, 80.99222)


def _desk_order(store, biz, inv, user, lat, lng, address="Door 4-12, Gandhi Nagar"):
    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant

    PosFrontDesk(store, PosRestaurant(store), notify=lambda *a, **k: None)  # makes the table
    with sqlite3.connect(store.db_path) as conn:
        conn.execute("INSERT INTO pos_desk_orders (id, business_id, source, kind, customer_user, address, lat, lng,"
                     " items_json, stage, invoice_id, client_txn_id, placed_at, updated_at)"
                     " VALUES ('do1', ?, 'app', 'delivery', ?, ?, ?, ?, '[]', 'delivered', ?, 't1', '2026-12-04', '')",
                     (biz, user, address, lat, lng, inv["id"]))


def test_the_pickup_form_starts_from_where_the_bill_was_delivered_only_for_who_ordered_it(env):
    store, returns, biz, inv, pushes, jobs, now = env
    assert returns.options(CUSTOMER, inv["id"])["place"] is None  # a counter bill: nothing is guessed
    _desk_order(store, biz, inv, CUSTOMER, *HOME)
    assert returns.options(CUSTOMER, inv["id"])["place"] == {"address": "Door 4-12, Gandhi Nagar", "lat": HOME[0],
                                                             "lng": HOME[1]}
    with sqlite3.connect(store.db_path) as conn:
        token = conn.execute("SELECT token FROM pos_bill_shares WHERE invoice_id = ?", (inv["id"],)).fetchone()[0]
    assert "place" not in returns.web_options(token)  # anyone may hold the bill link
    with sqlite3.connect(store.db_path) as conn:  # 0,0 is no pin: the words stay
        conn.execute("UPDATE pos_desk_orders SET lat = 0, lng = 0")
    assert returns.options(CUSTOMER, inv["id"])["place"]["lat"] is None
    with sqlite3.connect(store.db_path) as conn:  # somebody else ordered, the bill was only sent on to this person
        conn.execute("UPDATE pos_desk_orders SET customer_user = ?", (OTHER,))
    assert returns.options(CUSTOMER, inv["id"])["place"] is None


def test_a_pickup_job_starts_at_the_customers_door_and_the_place_goes_with_the_account(env):
    import json

    from app.services.pos_returns import erase_in
    from app.services.shop_follows import ShopFollows

    store, returns, biz, inv, pushes, jobs, now = env
    ShopFollows(store.db_path)
    with sqlite3.connect(store.db_path) as conn:
        conn.execute("INSERT INTO shop_profiles (business_id, data, updated_at) VALUES (?, ?, '')",
                     (biz, json.dumps({"lat": str(SHOP[0]), "lng": str(SHOP[1])})))
    got = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "damaged",
                                 "address": "Door 4-12, Gandhi Nagar", "lat": HOME[0], "lng": HOME[1]})
    assert "lat" not in got
    seen = returns.shop_list(biz, OWNER)["returns"][0]
    assert (seen["lat"], seen["lng"]) == HOME  # the shop must come here
    returns.decide_owner(biz, OWNER, got["id"], True)
    returns.pickup(biz, OWNER, got["id"])
    made = jobs.made[-1][2]
    assert (made["from_lat"], made["from_lng"]) == HOME and (made["to_lat"], made["to_lng"]) == SHOP
    assert "lat" not in returns.received(biz, OWNER, got["id"], "cash")  # done: nobody has to come there any more
    with sqlite3.connect(store.db_path) as conn:
        erase_in(conn, CUSTOMER)
        assert conn.execute("SELECT address, lat, lng FROM pos_returns").fetchone() == ("", None, None)


def test_the_real_delivery_engine_sends_the_person_to_the_customer_first(env):
    from app.services.pos_delivery_jobs import PosDeliveryJobs

    store, returns, biz, inv, pushes, jobs, now = env
    store.set_member(biz, OWNER, "9500000009", "delivery")
    returns.deliveries = PosDeliveryJobs(store)
    returns.deliveries.set_status("app-phone-9500000009", "free")
    got = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "damaged",
                                 "address": "Door 4-12, Gandhi Nagar", "lat": HOME[0], "lng": HOME[1]})
    returns.decide_owner(biz, OWNER, got["id"], True)
    returns.pickup(biz, OWNER, got["id"])
    with sqlite3.connect(store.db_path) as conn:
        assert conn.execute("SELECT from_lat, from_lng, to_lat FROM pos_dlv_jobs").fetchone() == (*HOME, None)


@pytest.mark.parametrize("bad", [{}, {"lat": 0, "lng": 0}, {"lat": 16.3}, {"lat": 95.0, "lng": 80.8}])
def test_a_return_without_a_real_pin_has_none(env, bad):
    store, returns, biz, inv, pushes, jobs, now = env
    got = returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "damaged",
                                 "address": "Door 4-12, Gandhi Nagar", **bad})
    returns.decide_owner(biz, OWNER, got["id"], True)
    assert "lat" not in returns.pickup(biz, OWNER, got["id"])
    assert not {"from_lat", "from_lng", "to_lat", "to_lng"} & set(jobs.made[-1][2])


def test_who_brings_it_shows_no_home(env):
    store, returns, biz, inv, pushes, jobs, now = env
    returns.ask(CUSTOMER, {"invoice_id": inv["id"], "lines": [{"line_no": 1}], "reason": "size", "bring_self": True,
                           "lat": HOME[0], "lng": HOME[1]})
    assert "lat" not in returns.shop_list(biz, OWNER)["returns"][0]
    with sqlite3.connect(store.db_path) as conn:
        assert conn.execute("SELECT lat, lng FROM pos_returns").fetchone() == (None, None)


def test_the_route_takes_the_pin_and_an_older_app_sends_none():
    from app.api.routes.pos_returns import ReturnIn

    old = ReturnIn(invoice_id="i", reason="size").model_dump()
    assert old["lat"] is None and old["lng"] is None
    assert ReturnIn(invoice_id="i", reason="size", lat=16.3, lng=80.8).model_dump()["lng"] == 80.8
