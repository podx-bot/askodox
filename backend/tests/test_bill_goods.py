"""Number pad + "show it, bill it" (owner 2026-12-16). Made-up shop data only."""
from datetime import datetime, timezone

import pytest

from app.services import bill_goods
from app.services.camera_work import CameraWork
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_quick_bill import PosQuickBill
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER, CASHIER, COOK = "app-phone-9300000011", "app-phone-9300000022", "app-phone-9300000033"
NOW = datetime(2026, 12, 16, 6, 0, tzinfo=timezone.utc)
PHOTO = [(b"tray", "image/jpeg")]
MENU = [{"id": "tea", "name": "Tea", "name_te": "టీ", "unit": "pcs"}, {"id": "cof", "name": "Coffee", "unit": "pcs"},
        {"id": "chk", "name": "Chicken", "unit": "kg"}]


class Eyes:
    def __init__(self, answer):
        self.answer, self.prompts = answer, []

    def analyze_with_prompt(self, _photos, prompt, **_kwargs):
        self.prompts.append(prompt)
        return self.answer, 1


def test_clear_things_are_counted_and_lookalikes_are_asked():
    out = bill_goods.clean({"items": [
        {"no": 2, "name": "coffee", "count": 2, "sure": True, "maybe": []},
        {"no": 1, "name": "cup of tea", "count": 3, "sure": False, "maybe": [2]},
        {"no": 3, "name": "chicken", "count": 1, "sure": True},
        {"no": None, "name": "Umbrella", "count": 1, "sure": True}]}, MENU)
    assert out["items"] == [{"product_id": "cof", "count": 2, "weigh": False},
                            {"product_id": "chk", "count": 0, "weigh": True}]
    assert out["asks"] == [{"count": 3, "name": "cup of tea", "product_ids": ["tea", "cof"]}]
    assert out["others"] == ["Umbrella"] and out["read"] is True


@pytest.mark.parametrize("payload", [None, {}, {"items": "x"}, {"items": [None, 5, {"no": 99, "count": 2}]},
                                     {"items": [{"no": True, "count": True, "name": ""}]}])
def test_a_bad_answer_fills_nothing(payload):
    out = bill_goods.clean(payload, MENU)
    assert out["items"] == [] and out["asks"] == [] and out["read"] is False


def test_a_count_not_seen_is_zero_never_one():
    out = bill_goods.clean({"items": [{"no": 1, "name": "tea", "count": None, "sure": True},
                                      {"no": 2, "name": "coffee", "count": 2.5, "sure": True}]}, MENU)
    assert [i["count"] for i in out["items"]] == [0, 0]


def test_the_same_item_twice_adds_up_and_a_big_shop_is_matched_by_name():
    out = bill_goods.clean({"items": [{"no": 1, "count": 2, "sure": True}, {"no": 1, "count": 1, "sure": True}]}, MENU)
    assert out["items"][0]["count"] == 3
    many = MENU + [{"id": f"p{i}", "name": f"Thing {i}", "unit": "pcs"} for i in range(500)]
    assert "too many to list" in bill_goods.prompt_for(many)
    out = bill_goods.clean({"items": [{"no": 1, "name": "Coffee", "count": 2, "sure": True}]}, many)
    assert out["items"] == [{"product_id": "cof", "count": 2, "weigh": False}]


@pytest.fixture()
def shop(tmp_path):
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: NOW)
    biz = store.create_business(OWNER, {"name": "Sai Tiffins", "registration_type": "unregistered", "state_code": "36",
                                        "template": "restaurant", "invoice_prefix": "ST"})["id"]
    tea = store.add_product(biz, OWNER, {"name": "Tea", "unit": "pcs", "price_paise": 1000})["id"]
    store.set_member(biz, OWNER, "9300000022", "cashier", label="Ravi")
    return store, biz, tea


def test_goods_reads_only_for_people_of_the_shop_who_may_bill(shop):
    store, biz, tea = shop
    camera = CameraWork(store, clock=lambda: NOW)
    eyes = Eyes({"items": [{"no": 1, "name": "tea", "count": 2, "sure": True}]})
    assert camera.goods(biz, CASHIER, PHOTO, eyes)["items"] == [{"product_id": tea, "count": 2, "weigh": False}]
    assert "1. Tea" in eyes.prompts[0] and "NEVER guess" in eyes.prompts[0]
    with pytest.raises(PosError) as refused:
        camera.goods(biz, COOK, PHOTO, eyes)
    assert refused.value.status == 404 and len(eyes.prompts) == 1


def test_an_amount_with_no_item_never_fills_the_menu(shop):
    """"55, cash" by the cashier, twice: two real bills, one quiet item, nothing new on the menu."""
    store, biz, _ = shop
    bill = PosQuickBill(store)
    for i, paise in enumerate((5500, 12000)):
        out = bill.make(biz, CASHIER, {"lines": [{"name": "", "amount_paise": paise}], "advance_paise": paise,
                                       "method": "cash", "client_txn_id": f"pad-bill-{i}"})
        assert out["totals"]["grand_total_paise"] == paise and out["pending_paise"] == 0
    with store._connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM pos_products WHERE business_id = ?", (biz,)).fetchone()[0] == 2
        for everything in (True, False):
            names = [m["name"] for m in PosFrontDesk(store, PosRestaurant(store))._menu(conn, biz, everything=everything)]
            assert names == ["Tea"]
