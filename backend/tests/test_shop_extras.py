"""Marketplace wave 2 A2 (owner 2026-12-11): size chart + size from the buyer's own measurements, compare 2-3 items,
old-item exchange (rough range from the shop's own table, shop price, buyer yes / no / stop; the AI look only adds a
note for the shop), warranty reminder after a done app order, 'fit' return reason."""

import base64
import io
import json
from datetime import datetime, timezone

import pytest
from PIL import Image

from app.services.due_reminders import DueReminders
from app.services.pos_returns import REASONS
from app.services.pos_store import PosError, PosStore
from app.services.shop_extras import ShopExtras, warranty_days

OWNER = "app-phone-9400000801"
BUYER = "app-phone-9400000802"
STRANGER = "app-phone-9400000803"
T0 = datetime(2026, 12, 11, 4, 30, tzinfo=timezone.utc)


def _photo() -> str:
    out = io.BytesIO()
    Image.new("RGB", (40, 40), (90, 90, 90)).save(out, "PNG")
    return base64.b64encode(out.getvalue()).decode()


class Eyes:
    anthropic_api_key = "x"

    def __init__(self, answer):
        self.answer = answer

    def _analyze_claude_many(self, prompt, photos):
        return self.answer


@pytest.fixture()
def env(tmp_path):
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    pushes = []
    notify = lambda u, t, b, r, k: pushes.append((u, t, b, r, k))  # noqa: E731
    shop = store.create_business(OWNER, {"name": "Sri Mobiles & Fashion", "state_code": "37"})["id"]
    extras = ShopExtras(store, notify=notify, clock=lambda: now[0],
                        image_service=Eyes({"screen": "cracked", "body": "good"}))
    return store, extras, shop, pushes, now


def _product(store, shop, name, price, attrs=None):
    pid = store.add_product(shop, OWNER, {"name": name, "unit": "pcs", "price_paise": price})["id"]
    if attrs is not None:
        with store._tx() as conn:
            conn.execute("UPDATE pos_products SET attributes = ? WHERE id = ?", (json.dumps(attrs), pid))
    return pid


def test_fit_is_a_return_reason():
    assert "fit" in REASONS and "size" in REASONS


def test_warranty_words():
    assert warranty_days("1 year") == 365 and warranty_days("6 months") == 180 and warranty_days("2 yr") == 730
    assert warranty_days("no warranty") == 0 and warranty_days("") == 0


def test_size_chart_picks_the_buyers_size(env):
    store, extras, shop, _, _ = env
    shirt = _product(store, shop, "Cotton shirt", 79900)
    with pytest.raises(PosError):
        extras.save_chart(shop, STRANGER, {"name": "x", "measures": ["chest"], "rows": [{"size": "M", "values": {"chest": 40}}]})
    chart = extras.save_chart(shop, OWNER, {"name": "Men's shirts", "unit": "in", "measures": ["chest", "length"],
                                            "rows": [{"size": "S", "values": {"chest": 38, "length": 27}},
                                                     {"size": "M", "values": {"chest": 40, "length": 28}},
                                                     {"size": "L", "values": {"chest": 42, "length": 29}}],
                                            "product_ids": [shirt, "not-mine"]})
    assert chart["product_ids"] == [shirt]
    assert extras.chart_for_buyer(shop, shirt)["chart"]["name"] == "Men's shirts"  # no measurements: chart only
    extras.service.save_measurement(BUYER, {"label": "Me", "unit": "cm", "values": {"Chest": 99}})
    out = extras.chart_for_buyer(shop, shirt, BUYER)
    assert out["size"] == "M" and "అవును / కాదు" in out["reply"]  # 99 cm = 39 in -> M
    big_set = extras.service.save_measurement(BUYER, {"label": "Big", "unit": "in", "values": {"chest": 50}})
    big = extras.chart_for_buyer(shop, shirt, BUYER, big_set["id"])
    assert big["size"] is None


def test_compare_two_or_three(env):
    store, extras, shop, _, _ = env
    a = _product(store, shop, "Redmi 13", 1199900, {"brand": "Xiaomi", "storage": "128 GB", "warranty": "1 year"})
    b = _product(store, shop, "Galaxy M15", 1299900, {"brand": "Samsung", "storage": "128 GB"})
    out = extras.compare(shop, [a, b])
    lines = {line["key"]: line for line in out["lines"]}
    assert lines["storage"]["same"] and not lines["brand"]["same"] and lines["warranty"]["values"] == ["1 year", None]
    assert "Redmi 13" in out["reply"]
    with pytest.raises(PosError):
        extras.compare(shop, [a])


def test_old_phone_exchange_range_offer_and_yes(env):
    store, extras, shop, pushes, now = env
    extras.save_exchange_price(shop, OWNER, {"model": "Redmi Note 9", "base_paise": 600000})
    extras.save_cuts(shop, OWNER, {"screen": {"cracked": 40}, "nonsense": {"x": 5}})
    with pytest.raises(PosError):
        extras.exchange_ask(BUYER, shop, {"model": "Redmi Note 9", "answers": {"screen": "good"}, "photos": [_photo()]})
    ask = extras.exchange_ask(BUYER, shop, {"model": "redmi note 9 pro", "photos": [_photo()],
                                            "answers": {"switches_on": "yes", "screen": "good", "body": "dents",
                                                        "battery": "good"}})
    assert (ask["low_paise"], ask["high_paise"]) == (459000, 540000)  # 6000 - 10% dents, low end 85%
    assert "look_note" not in ask  # the AI note is for the shop only
    shop_view = extras.exchange_for_shop(shop, OWNER)[0]
    assert "స్క్రీన్" in shop_view["look_note"]
    with pytest.raises(PosError):
        extras.exchange_answer(BUYER, ask["id"], "yes")  # no price yet
    extras.exchange_offer(shop, OWNER, ask["id"], {"offer_paise": 500000})
    assert pushes[-1][0] == BUYER and "అవును / సరిచెయ్యి / కాదు" in pushes[-1][2]
    assert extras.exchange_answer(BUYER, ask["id"], "stop")["status"] == "offered"
    with pytest.raises(PosError):
        extras.exchange_answer(STRANGER, ask["id"], "yes")
    assert extras.exchange_answer(BUYER, ask["id"], "yes")["status"] == "accepted"


def test_exchange_offer_ends(env):
    store, extras, shop, _, now = env
    ask = extras.exchange_ask(BUYER, shop, {"model": "Unknown phone", "photos": [_photo()],
                                            "answers": {"switches_on": "no", "screen": "cracked", "body": "broken",
                                                        "battery": "dead"}})
    assert ask["high_paise"] == 0  # not in the shop's table: the shop tells
    extras.exchange_offer(shop, OWNER, ask["id"], {"offer_paise": 50000})
    now[0] = datetime(2026, 12, 20, tzinfo=timezone.utc)
    with pytest.raises(PosError):
        extras.exchange_answer(BUYER, ask["id"], "yes")
    assert extras.exchange_answer(BUYER, ask["id"], "no")["status"] == "declined"
    extras.delete_user(BUYER)
    assert extras.exchange_mine(BUYER) == []


def test_warranty_reminder_after_a_done_order(env):
    store, extras, shop, _, _ = env
    phone = _product(store, shop, "Redmi 13", 1199900, {"brand": "Xiaomi", "warranty": "1 year"})
    cover = _product(store, shop, "Back cover", 19900, {"brand": "Generic"})
    from app.services.pos_frontdesk import SCHEMA as DESK_SCHEMA

    with store._tx() as conn:
        for statement in DESK_SCHEMA:  # the desk order table, as the front desk makes it
            conn.execute(statement)
        conn.execute("INSERT INTO pos_desk_orders (id, business_id, source, kind, customer_user, items_json, stage,"
                     " client_txn_id, placed_at, updated_at) VALUES ('o1', ?, 'app', 'pickup', ?, ?, 'done', 't', ?, ?)",
                     (shop, BUYER, json.dumps([{"product_id": phone, "qty_milli": 1000},
                                               {"product_id": cover, "qty_milli": 1000}]), T0.isoformat(), T0.isoformat()))
    assert extras.warranty_scan() == 1
    assert extras.warranty_scan() == 0  # once per order line
    mine = DueReminders(store.db_path).mine(BUYER)
    assert len(mine) == 1 and mine[0]["due_on"] == "2027-12-11"


def test_routes_size_compare_exchange():
    import uuid

    from fastapi.testclient import TestClient

    from app.services.session_tokens import issue_token
    from server import app, container

    client = TestClient(app)
    owner, buyer = (f"app-phone-97{uuid.uuid4().int % 10**8:08d}" for _ in range(2))
    head = {u: {"Authorization": f"Bearer {issue_token(u, container.settings.session_token_secret)}"} for u in (owner, buyer)}
    biz = client.post("/api/pos/businesses", headers=head[owner],
                      json={"name": "TEST Mobiles", "state_code": "37"}).json()["id"]
    ids = [client.post(f"/api/pos/businesses/{biz}/products", headers=head[owner],
                       json={"name": n, "unit": "pcs", "price_paise": p}).json()["id"]
           for n, p in (("TEST Phone A", 1000000), ("TEST Phone B", 1100000))]
    chart = client.post(f"/api/pos/businesses/{biz}/size-charts", headers=head[owner],
                        json={"name": "Shoes", "unit": "cm", "measures": ["foot"],
                              "rows": [{"size": "7", "values": {"foot": 25}}, {"size": "8", "values": {"foot": 26}}]})
    assert chart.status_code == 200, chart.text
    assert client.post(f"/api/pos/businesses/{biz}/size-charts", headers=head[buyer],
                       json={"name": "x", "measures": ["foot"], "rows": []}).status_code in (400, 403, 404)
    client.post("/api/pos/me/measurements", headers=head[buyer], json={"label": "Feet", "unit": "cm",
                                                                       "values": {"foot": 25.5}})
    size = client.get(f"/api/pos/shops/{biz}/products/{ids[0]}/size", headers=head[buyer]).json()
    assert size["size"] == "8"
    cmp_ = client.post(f"/api/pos/shops/{biz}/compare", headers=head[buyer], json={"product_ids": ids}).json()
    assert len(cmp_["items"]) == 2
    assert client.post(f"/api/pos/businesses/{biz}/exchange/prices", headers=head[owner],
                       json={"model": "TEST Old", "base_paise": 300000}).status_code == 200
    q = client.get("/api/pos/exchange-questions", headers=head[buyer]).json()["questions"]
    answers = {k: v[0]["key"] for k, v in q.items()}
    ask = client.post(f"/api/pos/shops/{biz}/exchange", headers=head[buyer],
                      json={"model": "TEST Old", "answers": answers, "photos": [_photo()]}).json()
    assert ask["high_paise"] == 300000
    shop = client.get(f"/api/pos/businesses/{biz}/exchange", headers=head[owner]).json()
    assert shop["asks"][0]["id"] == ask["id"] and shop["prices"][0]["model"] == "TEST Old"
    client.post(f"/api/pos/businesses/{biz}/exchange/{ask['id']}/offer", headers=head[owner], json={"offer_paise": 280000})
    done = client.post(f"/api/pos/me/exchange/{ask['id']}/answer", headers=head[buyer], json={"answer": "yes"}).json()
    assert done["status"] == "accepted"
