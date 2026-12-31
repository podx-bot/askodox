"""Camera work (owner 2026-12-11): show it to the camera -> the right page's work, saved only on the person's yes."""
import os
import subprocess
import tempfile
from datetime import datetime, timezone

import pytest

from app.services import camera_work as cw
from app.services.camera_work import CameraWork
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9300000011"
CASHIER = "app-phone-9300000022"
NOW = datetime(2026, 10, 24, 6, 0, tzinfo=timezone.utc)


class FakeVision:
    """Answers by prompt: the what-is-it read, or the sale-slip read."""

    def __init__(self, seen=None, slip=None):
        self.seen, self.slip, self.calls = seen or {}, slip or {}, []

    def analyze_with_prompt(self, photos, prompt, **_kwargs):
        assert "NEVER guess" in prompt
        if "SALE bill" in prompt:
            self.calls.append("sale")
            return self.slip, 1
        self.calls.append("classify")
        return self.seen, 1


@pytest.fixture()
def env(tmp_path):
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: NOW)
    biz = store.create_business(OWNER, {"name": "Sai Kirana", "phone": "9300000011", "registration_type": "unregistered", "state_code": "36",
                                        "template": "kirana", "invoice_prefix": "SK"})["id"]
    rice = store.add_product(biz, OWNER, {"name": "Sona Rice 1kg", "unit": "pcs", "price_paise": 6000})
    store.set_member(biz, OWNER, "9300000022", "cashier", label="Ravi")
    pushes = []
    camera = CameraWork(store, notify=lambda *a: pushes.append(a), clock=lambda: NOW)
    return store, camera, biz, rice["id"], pushes


PHOTO = [(b"slip-photo", "image/jpeg")]
OUR_SLIP = {"kind": "bill", "top_name": "SAI KIRANA", "top_phone": "93000 00011", "to_name": None, "bill_no": "77",
            "bill_date": "2026-10-24", "total": 170}
SLIP = {"customer": {"name": None, "phone": None}, "bill_no": "77", "bill_date": "2026-10-24", "total": 170,
        "lines": [{"name": "Sona rice 1kg", "qty": 2, "price": 60, "amount": 120},
                  {"name": "Kaju 100g", "qty": 1, "price": 50, "amount": 50}]}


# ------------------------------------------------------------------------------------------- pure rules
def test_bill_numbers_compare_without_prefix_year_or_zeros():
    assert cw.bill_number_key("SK/25-26/0012") == "12" == cw.bill_number_key("No. 12") == cw.bill_number_key("0012")
    assert cw.bill_number_key("") == "" and cw.bill_number_key("Cash memo") == ""


def test_whose_bill_is_decided_in_code_and_asks_when_unclear():
    shop = {"name": "Sai Kirana", "gstin": "", "phone": "9300000011"}
    assert cw.whose_bill(shop, {"top_name": "Sai Kirana Stores"}) == "ours"
    assert cw.whose_bill(shop, {"top_name": "Lakshmi Traders", "to_name": "M/s Sai Kirana"}) == "supplier"
    assert cw.whose_bill(shop, {"top_phone": "+91 93000 00011"}) == "ours"
    assert cw.whose_bill(shop, {}) == "ask"  # a hand slip with no names
    assert cw.whose_bill(shop, {"top_name": "Sai Kirana", "to_name": "Sai Kirana"}) == "ask"


def test_item_matching_is_sure_only_for_the_same_name():
    products = [{"id": "p1", "name": "Sona Rice 1kg", "name_te": "సోనా బియ్యం"}]
    assert cw.match_item(products, "sona rice 1 kg") == (products[0], True)
    assert cw.match_item(products, "సోనా బియ్యం") == (products[0], True)
    hit, sure = cw.match_item(products, "Sona Rce 1kg")
    assert hit is products[0] and not sure
    assert cw.match_item(products, "Toor dal") == (None, False)


def test_tax_comes_out_only_for_items_kept_without_tax():
    assert cw.pre_tax_price(11800, 1800, False, True) == 10000
    assert cw.pre_tax_price(11800, 1800, True, True) == 11800
    assert cw.pre_tax_price(11800, 1800, False, False) == 11800


def test_kinds_follow_the_kind_of_business():
    assert "shelf" in cw.kinds_for("kirana") and "shelf" not in cw.kinds_for("restaurant")
    assert cw.kinds_for("salon") == ["supplier_bill", "sale_slip", "issued_bill", "video"]


# ------------------------------------------------------------------------------------------- read
def test_our_slip_becomes_a_sale_preview_and_nothing_is_saved(env):
    store, camera, biz, rice, _ = env
    vision = FakeVision(OUR_SLIP, SLIP)
    out = camera.read(biz, OWNER, PHOTO, vision)
    assert out["kind"] == "sale_slip" and vision.calls == ["classify", "sale"]
    read = out["read"]
    rice_line, kaju = read["lines"]
    assert rice_line["product_id"] == rice and rice_line["sure"] and rice_line["unit_price_paise"] == 6000
    assert kaju["new"] and kaju["unit_price_paise"] == 5000 and read["missing_permissions"] == []
    assert read["slip_sum_paise"] == 17000 and not read["total_differs"] and not read["old_date"]
    assert read["pay_proposal"] == "cash" and read["card_nonce"].startswith("cam-")
    assert store.invoices(biz, OWNER) == []


def test_supplier_bill_goes_to_the_purchase_reader(env):
    _store, camera, biz, _rice, _ = env
    seen = {"kind": "bill", "top_name": "Lakshmi Traders", "to_name": "Sai Kirana", "bill_no": "SL/9"}
    out = camera.read(biz, OWNER, PHOTO, FakeVision(seen), readers={"supplier_bill": lambda imgs: {"read": True,
                                                                                                  "lines": []}})
    assert out["kind"] == "supplier_bill" and out["read"] == {"read": True, "lines": []}


def test_a_bill_with_no_names_asks_whose_it_is(env):
    _store, camera, biz, _rice, _ = env
    out = camera.read(biz, OWNER, PHOTO, FakeVision({"kind": "bill", "bill_no": "4", "total": 90}))
    assert out["kind"] == "ask_whose" and out["seen"]["bill_no"] == "4" and "sale_slip" in out["alternatives"]
    assert out["bill_kinds"] == ["sale_slip", "supplier_bill", "issued_bill"]


def test_a_doubtful_read_asks_what_it_is_before_anything(env):
    """Owner 2026-12-11: when in doubt, confirm what kind of bill / photo it is first, then put it in its place."""
    _store, camera, biz, _rice, _ = env
    # a bill whose names match only by spelling, and the reader is not sure -> confirm
    seen = {"kind": "bill", "top_name": "Lakshmi Traders", "to_name": "Sai Kirana", "bill_no": "SL/9", "sure": False}
    out = camera.read(biz, OWNER, PHOTO, FakeVision(seen), readers={"supplier_bill": lambda imgs: {"read": True}})
    assert out["kind"] == "supplier_bill" and out["confirm"] is True and out["sure"] is False
    # the same bill, read plainly -> no extra question
    out = camera.read(biz, OWNER, PHOTO, FakeVision(dict(seen, sure=True)),
                      readers={"supplier_bill": lambda imgs: {"read": True}})
    assert out["sure"] is True and "confirm" not in out
    # our phone number printed on it -> whose bill it is, is not a guess
    out = camera.read(biz, OWNER, PHOTO, FakeVision(dict(OUR_SLIP, sure=False), SLIP))
    assert out["kind"] == "sale_slip" and out["sure"] is True
    # a packet that might be a shelf -> confirm, with the next guess first in the list
    seen = {"kind": "product", "sure": False, "maybe": "shelf"}
    out = camera.read(biz, OWNER, PHOTO, FakeVision(seen), readers={"product": lambda imgs: {"read": True, "items": []}})
    assert out["confirm"] is True and out["maybe"] == "shelf" and out["alternatives"][0] == "shelf"
    # a chip the person tapped is their answer -> no second question
    out = camera.read(biz, OWNER, PHOTO, FakeVision({}, SLIP), hint="sale_slip")
    assert out["sure"] is True and "confirm" not in out


def test_a_return_without_the_bill_date_is_confirmed_first(env):
    store, camera, biz, rice, _ = env
    bill = _bill(store, biz, rice)
    out = camera.read(biz, OWNER, PHOTO, FakeVision(dict(OUR_SLIP, bill_no=bill["number"], bill_date=None, sure=True)))
    assert out["kind"] == "issued_bill" and out["confirm"] is True
    out = camera.read(biz, OWNER, PHOTO, FakeVision(dict(OUR_SLIP, bill_no=bill["number"],
                                                          bill_date=bill["local_date"], sure=True)))
    assert out["kind"] == "issued_bill" and "confirm" not in out


def test_a_chip_skips_the_what_is_it_read(env):
    _store, camera, biz, _rice, _ = env
    vision = FakeVision({}, SLIP)
    assert camera.read(biz, OWNER, PHOTO, vision, hint="sale_slip")["kind"] == "sale_slip"
    assert vision.calls == ["sale"]


def test_an_unclear_photo_is_said_not_guessed(env):
    _store, camera, biz, _rice, _ = env
    assert camera.read(biz, OWNER, PHOTO, FakeVision({}))["kind"] == "unclear"


def test_strangers_are_turned_away_before_any_ai_call(env):
    _store, camera, biz, _rice, _ = env
    vision = FakeVision(OUR_SLIP, SLIP)
    with pytest.raises(PosError) as err:
        camera.read(biz, "app-phone-9399999999", PHOTO, vision)
    assert err.value.status == 404 and vision.calls == []


def test_daily_reads_are_capped(env, monkeypatch):
    _store, camera, biz, _rice, _ = env
    monkeypatch.setattr(cw, "DAILY_READS", 2)
    for _ in range(2):
        camera.read(biz, OWNER, PHOTO, FakeVision({}))
    with pytest.raises(PosError) as err:
        camera.read(biz, OWNER, PHOTO, FakeVision({}))
    assert err.value.status == 429


def test_a_cashier_sees_what_needs_the_owner(env):
    _store, camera, biz, _rice, _ = env
    slip = dict(SLIP, lines=[{"name": "Sona Rice 1kg", "qty": 1, "price": 55}, {"name": "Kaju", "qty": 1, "price": 5}])
    read = camera.read(biz, CASHIER, PHOTO, FakeVision(OUR_SLIP, slip))["read"]
    assert read["missing_permissions"] == ["price_override", "products"]


# ------------------------------------------------------------------------------------------- save a sale
def _sale(read, **extra):
    lines = [{"name": l["name"], "product_id": l["product_id"], "qty_milli": l["qty_milli"],
              "unit_price_paise": l["unit_price_paise"], "unit": l["unit"], "rate_bp": l["rate_bp"] or 0}
             for l in read["lines"]]
    return {"card_nonce": read["card_nonce"], "lines": lines, "pay": read["pay_proposal"], "bill_no": read["bill_no"],
            "bill_date": read["bill_date"], "photo_sha256": "abc", **extra}


def test_the_yes_saves_todays_sale_once_with_the_new_item(env):
    store, camera, biz, _rice, pushes = env
    read = camera.read(biz, OWNER, PHOTO, FakeVision(OUR_SLIP, SLIP))["read"]
    out = camera.save_sale(biz, OWNER, _sale(read))
    assert out["created_items"] == 1 and out["totals"]["grand_total_paise"] == 17000
    assert out["local_date"] == "2026-10-24" and out["paid_paise"] == 17000 and "[77]" in out["notes"]
    again = camera.save_sale(biz, OWNER, _sale(read))  # a second tap on the same card
    assert again["replayed"] and len(store.invoices(biz, OWNER)) == 1
    assert len(camera.log(biz, OWNER)) == 1 and pushes == []  # the owner saved it: no push to themselves
    # the next look at the same paper warns before saving it twice
    seen = camera.read(biz, OWNER, PHOTO, FakeVision(OUR_SLIP, SLIP))["read"]
    assert seen["duplicate"]["number"] == out["number"]


def test_credit_needs_the_customer(env):
    _store, camera, biz, _rice, _ = env
    read = camera.read(biz, OWNER, PHOTO, FakeVision(OUR_SLIP, SLIP))["read"]
    with pytest.raises(PosError) as err:
        camera.save_sale(biz, OWNER, _sale(read, pay="credit"))
    assert err.value.code == "customer"


def test_a_staff_sale_tells_the_owner_and_only_the_owner_sees_the_proof(env):
    _store, camera, biz, rice, pushes = env
    data = {"card_nonce": "cam-staff-0001", "lines": [{"name": "Sona Rice 1kg", "product_id": rice, "qty_milli": 1000,
                                                      "unit_price_paise": 6000}], "pay": "upi"}
    camera.save_sale(biz, CASHIER, data)
    assert len(pushes) == 1 and pushes[0][0] == OWNER and "Ravi" in pushes[0][1]
    with pytest.raises(PosError):
        camera.log(biz, CASHIER)


def test_serial_items_go_to_the_counter_bill(env):
    store, camera, biz, _rice, _ = env
    phone = store.add_product(biz, OWNER, {"name": "Redmi 13", "unit": "pcs", "price_paise": 1_200_000,
                                           "track_serials": True})
    data = {"card_nonce": "cam-serial-001", "lines": [{"name": "Redmi 13", "product_id": phone["id"],
                                                      "qty_milli": 1000, "unit_price_paise": 1_200_000}]}
    with pytest.raises(PosError) as err:
        camera.save_sale(biz, OWNER, data)
    assert err.value.code == "serials"


# ------------------------------------------------------------------------------------------- returns
def _bill(store, biz, rice, **extra):
    return store.create_invoice(biz, OWNER, {"client_txn_id": "counter-bill-1", "lines": [
        {"product_id": rice, "qty_milli": 3000}], "pay_full_method": "upi", **extra})


def test_our_printed_bill_opens_the_return_and_refunds_a_walk_in_in_full(env):
    store, camera, biz, rice, _ = env
    bill = _bill(store, biz, rice)
    seen = dict(OUR_SLIP, bill_no=bill["number"], bill_date=bill["local_date"], damage_seen=True)
    out = camera.read(biz, OWNER, PHOTO, FakeVision(seen))
    assert out["kind"] == "issued_bill"
    read = out["read"]
    assert read["invoice_id"] == bill["id"] and read["walk_in"] and read["refund_proposal"] == {"how": "refund",
                                                                                                 "method": "upi"}
    assert read["reason_proposal"] == "damaged" and read["lines"][0]["restock"] is False
    note = camera.save_return(biz, OWNER, {"card_nonce": read["card_nonce"], "invoice_id": bill["id"],
                                           "lines": [{"line_no": 1, "qty_milli": 1000, "restock": False}],
                                           "reason": "damaged", "refund_method": "upi"})
    assert note["refunded"] and note["totals"]["grand_total_paise"] == 6000
    # a second return of the same bill is a NEW card -> a new nonce, so it is not blocked
    again = camera.return_preview(biz, OWNER, bill["id"])
    assert again["lines"][0]["left_milli"] == 2000 and again["card_nonce"] != read["card_nonce"]


def test_a_customer_with_dues_gets_the_return_off_the_dues(env):
    store, camera, biz, rice, _ = env
    customer = store.add_customer(biz, OWNER, {"name": "Ramesh", "phone": "9811111111"})
    bill = store.create_invoice(biz, OWNER, {"client_txn_id": "counter-bill-2", "customer_id": customer["id"],
                                             "lines": [{"product_id": rice, "qty_milli": 2000}]})
    read = camera.return_preview(biz, OWNER, bill["id"])
    assert read["refund_proposal"] == {"how": "dues"} and not read["walk_in"]
    note = camera.save_return(biz, OWNER, {"card_nonce": read["card_nonce"], "invoice_id": bill["id"],
                                           "lines": [{"line_no": 1, "qty_milli": 1000}], "refund_how": "dues"})
    assert not note["refunded"]


def test_a_bill_number_that_matches_nothing_says_so(env):
    _store, camera, biz, _rice, _ = env
    out = camera.read(biz, OWNER, PHOTO, FakeVision(dict(OUR_SLIP, bill_no="SK/9999")), hint="issued_bill")
    assert out["kind"] == "no_bill"


# ------------------------------------------------------------------------------------------- the reel
def test_the_voice_reads_only_names_and_prices():
    script = cw.reel_script("Sai Kirana", [{"name": "Sona Rice", "price_paise": 6000}, {"name": "Kaju"}])
    assert script == "Sai Kirana లో ఇవి ఉన్నాయి. Sona Rice, 60 రూపాయలు. Kaju. ఈరోజే రండి!"
    assert cw.reel_script("X", [{"name": ""}]) == ""


def _ffmpeg():
    try:
        from app.services.cash_video import _ffmpeg as exe

        return exe()
    except Exception:
        return ""


@pytest.mark.skipif(not _ffmpeg(), reason="ffmpeg not installed")
def test_clips_and_voice_join_into_one_vertical_video():
    from app.services.cash_video import seconds_of

    exe = _ffmpeg()
    with tempfile.TemporaryDirectory() as tmp:
        def make(name, args):
            path = os.path.join(tmp, name)
            subprocess.run([exe, "-loglevel", "error", "-y", *args, path], check=True, timeout=60)
            with open(path, "rb") as fh:
                return fh.read()

        silent = make("a.mp4", ["-f", "lavfi", "-i", "testsrc=size=480x270:rate=25:duration=2", "-pix_fmt", "yuv420p"])
        sound = make("b.mp4", ["-f", "lavfi", "-i", "testsrc=size=270x480:rate=30:duration=2", "-f", "lavfi", "-i",
                               "sine=frequency=500:duration=2", "-shortest", "-pix_fmt", "yuv420p"])
        voice = make("v.mp3", ["-f", "lavfi", "-i", "sine=frequency=300:duration=6"])
        video = cw.build_reel([silent, sound], voice)
        assert video
        out = os.path.join(tmp, "reel.mp4")
        with open(out, "wb") as fh:
            fh.write(video)
        info = subprocess.run([exe, "-hide_banner", "-i", out], capture_output=True, text=True).stderr
        assert "720x1280" in info and "Audio:" in info
        assert seconds_of(out) >= 5.5  # as long as the voice, not cut at the clips' 4 s
        assert cw.build_reel([silent, sound])  # no voice: still one video
    assert cw.build_reel([]) == b""


def test_added_items_find_their_own_scenes_by_name(env):
    """The video's items were just added (the catalogue moved each scene to its item): the video is made by name."""
    store, camera, biz, rice, _ = env
    with store._tx() as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS pos_product_clips (product_id TEXT PRIMARY KEY, business_id TEXT NOT"
                     " NULL, clip BLOB NOT NULL, at TEXT NOT NULL)")
        conn.execute("INSERT INTO pos_product_clips VALUES (?, ?, ?, ?)", (rice, biz, b"rice-scene", "2026-12-11"))
    assert camera.reel_clips(biz, OWNER, [], [], names=["sona rice 1KG", "Nothing like this"]) == [b"rice-scene"]
    with pytest.raises(PosError):
        camera.reel_clips(biz, "stranger", [], [], names=["Sona Rice 1kg"])


def test_routes_need_sign_in():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    assert client.get("/api/pos/businesses/b1/camera-work/kinds").status_code == 401
    assert client.post("/api/pos/businesses/b1/camera-work/read", json={"images": []}).status_code == 401
    assert client.post("/api/pos/businesses/b1/camera-work/sale", json={}).status_code in (401, 422)
    assert client.get("/api/pos/businesses/b1/camera-work/log").status_code == 401
    assert client.get("/api/pos/businesses/b1/camera-work/reel/nottherealtoken").status_code == 404


def test_the_proof_picture_is_small(env):
    import io

    from PIL import Image

    store, camera, biz, rice, _ = env
    big = io.BytesIO()
    Image.new("RGB", (2400, 1600), (10, 200, 10)).save(big, "JPEG")
    camera.save_sale(biz, CASHIER, {"card_nonce": "cam-proof-0001", "photo_sha256": "f" * 64,
                                    "_photo_bytes": big.getvalue(), "lines": [
                                        {"name": "Sona Rice 1kg", "product_id": rice, "qty_milli": 1000,
                                         "unit_price_paise": 6000}]})
    entry = camera.log(biz, OWNER)[0]
    assert entry["has_thumb"] and entry["kind"] == "sale_slip"
    small = Image.open(io.BytesIO(camera.log_thumb(biz, OWNER, entry["id"])))
    assert max(small.size) <= 320
    assert camera.read(biz, OWNER, PHOTO, FakeVision({}))["kind"] == "unclear"


def test_the_privacy_line_matches_the_code():
    from app.services import data_notices

    row = next(r for r in data_notices.RETENTION if r["id"] == "camera_work")
    assert row["days"] == cw.LOG_DAYS and f"{cw.REEL_HOURS} hours" in row["en"]


# ------------------------------------------------------------------------------ 2026-12-31: "I could not tell what this is"
GOODS = {"read": True, "items": [{"name": "చికెన్", "price_paise": 0, "needs_price": True, "unit": "kg"}]}


def _goods(answer, calls):
    return {"goods": lambda imgs: calls.append(len(imgs)) or answer, "shelf": lambda imgs: {"read": True, "items": []}}


def test_a_banner_or_loose_goods_become_a_list_before_unclear_is_said(env):
    _store, camera, biz, _rice, _ = env
    calls = []
    for seen in ({"kind": "other"}, {"kind": "shelf", "sure": True}):
        out = camera.read(biz, OWNER, PHOTO, FakeVision(seen), readers=_goods(GOODS, calls))
        assert out["kind"] == "menu_board" and out["read"]["items"][0]["needs_price"] and "confirm" not in out
    assert calls == [1, 1]


def test_nothing_seen_in_the_second_look_is_still_said_plainly(env):
    _store, camera, biz, _rice, _ = env
    out = camera.read(biz, OWNER, PHOTO, FakeVision({"kind": "other"}), readers=_goods({"read": True, "items": []}, []))
    assert out["kind"] == "unclear"


def test_who_may_not_add_items_gets_no_list(env):
    _store, camera, biz, _rice, _ = env

    def refused(_imgs):
        raise PosError(403, "permission", "no")

    assert camera.read(biz, CASHIER, PHOTO, FakeVision({"kind": "other"}), readers={"goods": refused})["kind"] == "unclear"


def test_the_goods_look_through_the_menu_reader_never_carries_a_guessed_price():
    from app.services import pos_menu_photo

    asked = []

    class Vision:
        def analyze_with_prompt(self, photos, prompt, **_kw):
            asked.append(prompt)
            return {"items": [{"name": "Chicken", "price": None}]}, 1

    out = pos_menu_photo.read_menu(Vision(), PHOTO, "kg", goods=True)
    assert asked == [pos_menu_photo.GOODS_PROMPT] and out["items"][0]["needs_price"] and out["items"][0]["unit"] == "kg"
