"""The page of one item: choices, priced extras, photos, the neat photo (owner 2026-12-31, docs/designs/item-page)."""
import base64
import io
import json
from types import SimpleNamespace

import pytest

from app.services import item_page, kit_items, photo_neat
from app.services.pos_frontdesk import QR_PREFIX
from app.services.pos_store import PosError

from tests.test_pos_frontdesk import CASHIER, COOK, CUSTOMER, OWNER, _order, env  # noqa: F401

SIZE = {"id": "size", "name": "How much?", "name_te": "ఎంత కావాలి?", "options": [
    {"name": "Single", "name_te": "సింగిల్"}, {"name": "Full", "name_te": "ఫుల్", "add_paise": 14000}]}
MORE = {"id": "more", "name": "Anything more?", "name_te": "ఇంకా ఏమైనా?", "many": True, "options": [
    {"name": "Egg", "name_te": "గుడ్డు", "add_paise": 1500}, {"name": "Lemon", "name_te": "నిమ్మ"}]}


def _picture(colour=(150, 120, 40), size=(640, 480), kind="JPEG"):
    from PIL import Image

    out = io.BytesIO()
    Image.new("RGB", size, colour).save(out, kind)
    return out.getvalue()


@pytest.fixture()
def shop(env):  # noqa: F811
    desk, store, rest, biz, table, biryani, fry, now, pushes = env
    item_page.save(store, biz, OWNER, biryani, [SIZE, MORE], "దమ్ మీద వండిన బాస్మతి.")
    return SimpleNamespace(desk=desk, store=store, rest=rest, biz=biz, table=table, biryani=biryani, fry=fry, code=f"{QR_PREFIX}{biz}")


def test_the_buyer_sees_choices_about_and_true_boxes(shop):
    seen = shop.desk.resolve(shop.code, CUSTOMER)
    row = next(m for m in seen["menu"] if m["id"] == shop.biryani)
    assert [g["id"] for g in row["choices"]] == ["size", "more"] and row["about"].startswith("దమ్")
    assert row["choices"][0]["many"] is False and row["choices"][1]["options"][0] == {
        "id": "egg", "name": "Egg", "name_te": "గుడ్డు", "name_hi": "", "add_paise": 1500}
    assert "choices" not in next(m for m in seen["menu"] if m["id"] == shop.fry)
    assert seen["brings"]["fee_paise"] == 0 and seen["brings"]["delivery"]["how"] == "delivery"


def test_a_full_with_egg_and_a_single_are_two_lines_billed_as_agreed(shop):
    order = _order(shop.desk, shop.code, [
        {"product_id": shop.biryani, "qty": 2, "choices": ["size.full", "more.egg", "more.lemon"], "note": "కారం తక్కువ"},
        {"product_id": shop.biryani, "qty": 1}])
    # 2 x (160 + 140 + 15) + 160
    assert order["bill_paise"] == 2 * 31500 + 16000
    names = [(i["name"], i["qty"], i["note"]) for i in order["items"]]
    assert names == [("Chicken Biryani", 2, "ఫుల్, గుడ్డు, నిమ్మ; కారం తక్కువ"), ("+ ఫుల్", 2, ""), ("+ గుడ్డు", 2, ""), ("Chicken Biryani", 1, "")]
    done = shop.desk.confirm(shop.biz, COOK, order["id"])
    assert done["stage"] == "accepted"
    kot = shop.rest.kitchen(shop.biz, OWNER)[0]
    assert [i["qty_milli"] for i in kot["items"] if i["name"] == "Chicken Biryani"] == [2000, 1000]  # neither is lost
    if not done.get("invoice"):
        done = shop.desk.bill(shop.biz, CASHIER, order["id"], [{"method": "cash", "amount_paise": 79000}])
    assert done["invoice"]["total_paise"] == 79000
    # nothing of it stands on a menu, in the item list, in a bulk price change or in "the same as last time"
    assert {m["name"] for m in shop.desk.resolve(shop.code, CUSTOMER)["menu"]} == {"Chicken Biryani", "Chicken Fry"}
    assert not [p for p in shop.store.products(shop.biz, OWNER) if p["name"].startswith("+")]
    assert all(i["product_id"] == shop.biryani for i in shop.desk.resolve(shop.code, CUSTOMER)["last_items"])


def test_an_answer_the_shop_took_away_stops_the_order(shop):
    item_page.save(shop.store, shop.biz, OWNER, shop.biryani, [SIZE], None)
    for wrong in (["more.egg"], ["size.single", "size.full"], ["size.huge"]):
        with pytest.raises(PosError) as e:
            _order(shop.desk, shop.code, [{"product_id": shop.biryani, "qty": 1, "choices": wrong}])
        assert e.value.code == "choice" and e.value.status == 409
    with pytest.raises(PosError):
        _order(shop.desk, shop.code, [{"product_id": shop.fry, "qty": 1, "choices": ["size.full"]}])


def test_a_finished_item_takes_its_extras_with_it(shop):
    order = _order(shop.desk, shop.code, [{"product_id": shop.biryani, "qty": 1, "choices": ["more.egg"]}, {"product_id": shop.fry, "qty": 1}])
    done = shop.desk.confirm(shop.biz, COOK, order["id"], {shop.biryani: False})
    assert done["estimate_paise"] == 30000
    alone = _order(shop.desk, shop.code, [{"product_id": shop.fry, "qty": 1}], txn="only-fry-01")
    assert alone["bill_paise"] == 30000


def test_a_price_raised_later_does_not_touch_an_order_that_waits(shop):
    order = _order(shop.desk, shop.code, [{"product_id": shop.biryani, "qty": 1, "choices": ["more.egg"]}])
    dearer = json.loads(json.dumps(MORE))
    dearer["options"][0]["add_paise"] = 2500
    item_page.save(shop.store, shop.biz, OWNER, shop.biryani, [SIZE, dearer])
    shop.desk.confirm(shop.biz, COOK, order["id"])
    done = shop.desk.order(shop.biz, OWNER, order["id"])
    if not done.get("invoice"):
        done = shop.desk.bill(shop.biz, CASHIER, order["id"], [{"method": "cash", "amount_paise": 17500}])
    assert done["invoice"]["total_paise"] == 17500


def test_goods_by_weight_half_a_kilo_and_an_extra_once(env):  # noqa: F811
    desk, store, _, biz, *_ = env
    chicken = store.add_product(biz, OWNER, {"name": "Chicken", "unit": "kg", "price_paise": 24000})["id"]
    item_page.save(store, biz, OWNER, chicken, [
        {"id": "cut", "name": "Cut", "options": [{"name": "Curry cut"}, {"name": "Boneless", "add_paise": 6000}]},
        {"id": "extra", "name": "More", "many": True, "options": [{"name": "Masala", "add_paise": 2000}]}])
    row = next(m for m in desk.resolve(f"{QR_PREFIX}{biz}", CUSTOMER)["menu"] if m["id"] == chicken)
    assert row["amounts"] == [0.5, 1, 2]
    order = _order(desk, f"{QR_PREFIX}{biz}", [{"product_id": chicken, "qty": 0.5, "choices": ["cut.boneless", "extra.masala"]}])
    assert order["bill_paise"] == 12000 + 3000 + 2000  # boneless by the kilo, the masala packet once


def test_gst_shop_the_extra_carries_the_items_rate(tmp_path):
    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_store import PosStore

    store = PosStore(str(tmp_path / "g.db"))
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a: None, pay_to=lambda *a: [])
    biz = store.create_business(OWNER, {"name": "Cake Shop", "template": "bakery", "invoice_prefix": "CS", "state_code": "37",
                                         "registration_type": "regular", "gstin": "37ABCDE1234F1ZZ"})["id"]
    cake = store.add_product(biz, OWNER, {"name": "Cake", "unit": "pcs", "price_paise": 50000, "rate_bp": 500, "hsn_sac": "1905"})["id"]
    item_page.save(store, biz, OWNER, cake, [MORE])
    _order(desk, f"{QR_PREFIX}{biz}", [{"product_id": cake, "qty": 1, "choices": ["more.egg"]}])
    with store._connect() as conn:
        row = conn.execute("SELECT rate_bp, hsn_sac, price_paise, track_stock FROM pos_products WHERE sku LIKE 'ASKODOX-ADD-%'").fetchone()
    assert tuple(row) == (500, "1905", 1500, 0)


def test_what_the_owner_saves_is_checked(shop):
    s = shop
    bad = [
        [{"name": "x", "options": [{"name": "a", "add_paise": -5}]}],
        [{"name": "x", "options": [{"name": "a", "add_paise": "ten"}]}],
        [{"name": "x", "options": [{"name": "Red"}, {"name": "red"}]}],
        [{"name": "x", "options": [{"name": f"n{i}"} for i in range(9)]}],
        [SIZE] * 5,
    ]
    for groups in bad:
        with pytest.raises(PosError):
            item_page.save(s.store, s.biz, OWNER, s.biryani, groups)
    with pytest.raises(PosError) as e:  # a customer, a cook
        item_page.save(s.store, s.biz, CUSTOMER, s.biryani, [])
    assert e.value.status in (403, 404)
    one = item_page.save(s.store, s.biz, OWNER, s.biryani, [{"name": "Fall", "options": [{"name": "Fall"}]}])["choices"]
    assert one[0]["many"] is True  # one answer is wanted or not
    assert item_page.save(s.store, s.biz, OWNER, s.biryani, [], "")["choices"] == []
    assert item_page.setup(s.store, s.biz, OWNER, s.biryani)["about"] == ""


def test_every_kind_of_shop_has_its_answer_or_a_said_no():
    groups, ways, subs = item_page._ready()
    assert set(ways) == set(kit_items.WAYS)
    assert not set(subs) - set(kit_items._table())
    used = {g for v in [*ways.values(), *subs.values()] for g in v}
    assert used <= set(groups), used - set(groups)
    assert set(groups) - {"eggless", "sugar"} <= used | {"eggless", "sugar"}
    for key in kit_items._table():
        for g in item_page.ready([{"key": key}]):
            assert item_page.clean_groups([g]), key
            assert all(o["name_te"] and o["name_hi"] and o["add_paise"] == 0 for o in g["options"])
            assert g["many"] or len(g["options"]) > 1
    assert [g["id"] for g in item_page.ready([{"key": "chicken"}], "kg")] == ["cut", "meatextra"]
    assert item_page.ready([{"key": "chicken"}], "pcs") == []  # its eggs are not cut


def test_photos_up_to_five_and_only_the_shops_own(shop):
    s = shop
    ids = [item_page.add_photo(s.store, s.biz, OWNER, s.biryani, _picture((40 * n, 90, 30)))["id"] for n in range(4)]
    with pytest.raises(PosError) as e:
        item_page.add_photo(s.store, s.biz, OWNER, s.biryani, _picture())
    assert e.value.code == "photos_full"
    row = next(m for m in s.desk.resolve(s.code, CUSTOMER)["menu"] if m["id"] == s.biryani)
    assert row["photos"] == ids and item_page.photo(s.store, s.biz, ids[0])[1] == "image/jpeg"
    with pytest.raises(PosError):
        item_page.photo(s.store, "biz_other", ids[0])
    with pytest.raises(PosError):
        item_page.add_photo(s.store, s.biz, OWNER, s.biryani, b"not a picture at all")
    item_page.drop_photo(s.store, s.biz, OWNER, s.biryani, ids[0])
    assert len(item_page.setup(s.store, s.biz, OWNER, s.biryani)["photos"]) == 3


def test_the_neat_photo_never_asks_for_another_thing():
    said = photo_neat.prompt('Chicken "Biryani"', "restaurant", "తెల్ల టేబుల్ మీద")
    for must in ("EXACTLY AS IT IS", "nothing added", "nothing taken away", "same count and amount", "No text", "తెల్ల టేబుల్ మీద", "still stays exactly"):
        assert must in said
    assert '"Chicken Biryani"' in said


def test_light_by_code_makes_a_dark_yellow_photo_lighter_and_keeps_a_red_red():
    from PIL import Image, ImageStat

    from random import Random

    rnd = Random(3)
    dark = Image.new("RGB", (320, 240))
    dark.putdata([(int(90 * f), int(70 * f), int(25 * f)) for f in (rnd.random() for _ in range(320 * 240))])
    raw = io.BytesIO()
    dark.save(raw, "JPEG")
    out, mime = photo_neat.light_only(raw.getvalue())
    seen = Image.open(io.BytesIO(out))
    assert mime == "image/jpeg" and ImageStat.Stat(seen.convert("L")).mean[0] > ImageStat.Stat(dark.convert("L")).mean[0] * 1.5
    red = Image.open(io.BytesIO(photo_neat.light_only(_picture((170, 20, 30)))[0])).getpixel((100, 100))
    assert red[0] > red[1] * 2 and red[0] > red[2] * 2
    assert photo_neat.light_only(b"no picture") is None


class _Studio:
    configured = True

    def __init__(self, fails=False):
        self.fails, self.asked = fails, []

    def edit(self, images, prompt, size="auto"):
        self.asked.append(prompt)
        return (None, "busy") if self.fails else (SimpleNamespace(data=_picture((220, 210, 200)), mime_type="image/jpeg", model="m"), "")


def test_neat_make_uses_the_picture_ai_or_says_why_not():
    ok = _Studio()
    made, why = photo_neat.make(ok, _picture(), "image/jpeg", "Biryani", "restaurant")
    assert made and why == "" and "dark wooden table" in ok.asked[0]
    assert photo_neat.make(_Studio(fails=True), _picture(), "image/jpeg", "x") == (None, "busy")
    assert photo_neat.make(None, _picture(), "image/jpeg", "x") == (None, "not_configured")


def test_over_the_web_choices_photos_and_an_agreed_price_reach_the_order(monkeypatch):
    """The app's own way in. ``deal_id`` was left out of the order's lines: the buyer said yes to 140 and was billed 160."""
    from app.api.routes.pos_frontdesk import LineIn

    line = LineIn(product_id="p", qty=0.5, choices=["cut.boneless"], deal_id="brg_1").model_dump()
    assert line["choices"] == ["cut.boneless"] and line["deal_id"] == "brg_1"


def test_the_owners_page_the_neat_photo_and_the_order_over_http(monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "pos_store", None, raising=False)
    monkeypatch.setattr(container, "pos_frontdesk", None, raising=False)
    studio = _Studio()
    monkeypatch.setattr(container, "openai_image_service", studio, raising=False)
    auth = lambda user: {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}  # noqa: E731
    web = TestClient(app)
    owner, buyer = "app-phone-9411100021", "app-phone-9811100022"
    biz = web.post("/api/pos/businesses", headers=auth(owner), json={"name": "Biryani Y", "state_code": "36", "template": "restaurant"}).json()["id"]
    item = web.post(f"/api/pos/businesses/{biz}/products", headers=auth(owner), json={"name": "Biryani", "unit": "plate", "price_paise": 18000}).json()["id"]
    base = f"/api/pos/businesses/{biz}/products/{item}"
    assert web.get(f"{base}/page", headers=auth(buyer)).status_code in (403, 404)
    kept = web.put(f"{base}/page", headers=auth(owner), json={"choices": [SIZE, MORE], "about": "Dum cooked."})
    assert kept.status_code == 200 and kept.json()["about"] == "Dum cooked.", kept.text
    raw = base64.b64encode(_picture()).decode()
    neat = web.post(f"{base}/photo/neat", headers=auth(owner), json={"image_base64": raw})
    assert neat.status_code == 200 and neat.json()["how"] == "ai" and isinstance(neat.json()["left"], int), neat.text
    assert web.post(f"{base}/photo/neat", headers=auth(buyer), json={"image_base64": raw}).status_code in (403, 404)
    studio.fails = True
    light = web.post(f"{base}/photo/neat", headers=auth(owner), json={"image_base64": raw}).json()
    assert light["how"] == "light" and light["why"] == "busy" and light["image_base64"]
    assert web.put(f"{base}/photo", headers=auth(owner), json={"image_base64": neat.json()["image_base64"]}).status_code == 200
    more = web.post(f"{base}/photos", headers=auth(owner), json={"image_base64": raw}).json()["id"]
    assert web.get(f"/api/pos/shops/{biz}/photo/more/{more}", params={"w": 240}).headers["content-type"] == "image/jpeg"
    placed = web.post("/api/pos/order-desk/orders", headers=auth(buyer), json={
        "code": f"{QR_PREFIX}{biz}", "items": [{"product_id": item, "qty": 1, "choices": ["size.full", "more.egg"]}], "client_txn_id": "item-page-http-1"})
    assert placed.status_code == 200 and placed.json()["bill_paise"] == 18000 + 14000 + 1500, placed.text
    gone = web.post("/api/pos/order-desk/orders", headers=auth(buyer), json={
        "code": f"{QR_PREFIX}{biz}", "items": [{"product_id": item, "qty": 1, "choices": ["size.huge"]}], "client_txn_id": "item-page-http-2"})
    assert gone.status_code == 409 and gone.json()["detail"]["code"] == "choice" and gone.json()["detail"].get("message_te")
    assert web.delete(f"{base}/photos/{more}", headers=auth(owner)).status_code == 200
