"""Owner 2026-12-11 (marketplace gap 1): a few photos of one item -> its whole listing for an అవును / సరిచెయ్యి / కాదు card."""
from datetime import datetime, timezone

import pytest

from app.services import listing_fill
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000301"
T0 = datetime(2026, 12, 11, 6, 0, tzinfo=timezone.utc)


class _Eyes:
    anthropic_api_key = "k"

    def __init__(self, answer):
        self.answer, self.calls = answer, []

    def _analyze_claude_many(self, prompt, photos):
        self.calls.append((prompt, len(photos)))
        return self.answer


@pytest.fixture()
def env(tmp_path):
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: T0)
    desk = PosFrontDesk(store, PosRestaurant(store))
    biz = store.create_business(OWNER, {"name": "Trendz", "template": "clothing", "invoice_prefix": "TZ",
                                        "state_code": "37"})["id"]
    return store, desk, biz


def test_photos_fill_the_template_and_nothing_invented(env):
    store, desk, biz = env
    eyes = _Eyes({"name": "Cotton Kurta", "name_te": "కాటన్ కుర్తా", "unit": "pcs", "brand": "Biba",
                  "mrp_rupees": 1299, "details": {"color": "Blue", "fabric": "Cotton", "fit": "call 9876543210",
                                                  "made_up_key": "x"}})
    photos = [(b"\xff\xd8\xff" + bytes(10), "image/jpeg")] * 5
    out = listing_fill.ListingFill(desk).preview(biz, OWNER, photos, eyes, said="size M")
    assert out["read"] and out["name"] == "Cotton Kurta" and out["mrp_paise"] == 129900
    assert len(eyes.calls) == 2 and eyes.calls[0][1] == 4  # 4 photos a look
    assert "made_up_key" not in out["details"] and "fit" not in out["details"]  # no unknown keys, no phone numbers
    assert "అవును / సరిచెయ్యి / కాదు" in out["reply"]
    with pytest.raises(PosError):
        listing_fill.ListingFill(desk).preview(biz, OWNER, photos * 2, eyes)
    nothing = listing_fill.ListingFill(desk).preview(biz, OWNER, photos[:1], _Eyes({}))
    assert nothing["read"] is False


def test_save_merges_and_buyer_qa_comes_from_facts(env):
    store, desk, biz = env
    fill = listing_fill.ListingFill(desk)
    first = fill.save(biz, OWNER, {"name": "Cotton Kurta", "price_paise": 99900, "details": {"color": "Blue"}})
    pid = first["product_id"]
    with store._tx() as conn:  # the owner typed a value of their own later
        conn.execute("UPDATE pos_products SET attributes = ? WHERE id = ?", ('{"color": "Navy", "own_note": "x"}', pid))
    again = fill.save(biz, OWNER, {"name": "Cotton Kurta", "price_paise": 99900, "details": {"color": "Red", "fabric": "Cotton"}})
    assert again["product_id"] == pid and again["details"]["color"] == "Navy" and again["details"]["own_note"] == "x"
    with store._connect() as conn:
        qa = listing_fill.item_qa(conn, biz, pid)
    answers = {q["a"] for q in qa}
    assert "Navy" in answers and "₹999" in answers
    assert all(q["a"] for q in qa)  # never a question without its answer
    assert listing_fill.merge_details({"a": "1", "b": ""}, {"b": "2", "c": "3"}) == {"a": "1", "b": "2", "c": "3"}
