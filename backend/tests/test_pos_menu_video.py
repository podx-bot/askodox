"""Shop video -> catalogue preview (owner 2026-12-04: "ఇవన్నీ అమ్మాలి, మొత్తం పెట్టేయ్" with one video in the chat).

Frames + the sound are read; every product comes back once with its variant, condition, own photo and the price SHOWN or
SAID for it -- a masked or missing price stays empty; the shop's own details come back as hints; nothing is saved."""
import os
import subprocess

import imageio_ffmpeg

from app.services import pos_menu_video as mv


class _Haiku:
    def __init__(self, answers=None, fails=False):
        self.anthropic_api_key = "k"
        self.answers = list(answers or [])
        self.fails = fails
        self.prompts = []

    def _analyze_claude_many(self, prompt, parts):
        self.prompts.append((prompt, len(parts)))
        if self.fails:
            raise RuntimeError("busy")
        return self.answers.pop(0) if self.answers else {}


def _clip(tmp_path, seconds=4, sound=True):
    path = os.path.join(tmp_path, "shop.mp4")
    cmd = [imageio_ffmpeg.get_ffmpeg_exe(), "-y", "-loglevel", "error", "-f", "lavfi", "-i",
           f"testsrc=duration={seconds}:size=320x568:rate=10"]
    if sound:
        cmd += ["-f", "lavfi", "-i", f"sine=frequency=440:duration={seconds}", "-shortest"]
    subprocess.run(cmd + ["-pix_fmt", "yuv420p", path], check=True)
    return open(path, "rb").read()


PHONES = {
    "items": [
        {"name": "Vivo X500", "brand": "Vivo", "variant": None, "condition": "open box", "price": None, "frame": 2,
         "box": [200, 100, 800, 900]},
        {"name": "X300 Ultra", "brand": "Vivo", "variant": "16/512 GB", "condition": "used 60 days",
         "price": 115000, "frame": 3, "box": [100, 100, 900, 900]},
        {"name": "X200 Pro", "brand": "Vivo", "variant": "16/512 GB", "price": "₹8*000", "frame": 1, "box": None},
    ],
    "shop": {"name": "Sree Sambhavi Mobiles", "phone": "+91 7290 872918", "area": "Arundelpet, Vijayawada",
             "offers": ["Bajaj Finserv EMI"]},
}
LATER = {
    "items": [
        # the same phone seen again: its price is filled in, nothing is doubled
        {"name": "Vivo X500", "brand": "Vivo", "condition": "open box", "price": "85,000", "frame": 1},
        {"name": "V70", "brand": "Vivo", "condition": "used 60 days", "price": "40000", "frame": 2},
        {"name": "Sofa", "price": "1.2 lakh", "frame": 1},
    ],
    "shop": {"offers": ["RTC & DTDC courier", "bajaj finserv emi"], "phone": "123"},
}


def test_real_clip_gives_frames_and_its_sound(tmp_path):
    frames, seconds, wav = mv.video_frames(_clip(str(tmp_path)), "video/mp4")
    assert 3.5 < seconds < 4.5 and 3 <= len(frames) <= 5 and frames[0][:2] == b"\xff\xd8"
    assert wav[:4] == b"RIFF"
    silent = mv.video_frames(_clip(str(tmp_path), sound=False), "video/mp4")
    assert silent[0] and silent[2] == b""
    assert mv.video_frames(b"not a video", "video/mp4")[0] == []


def test_parts_are_bounded_and_keep_their_first_frame_index():
    parts = mv.parts_of(list(range(60)))
    assert [(start, len(p)) for start, p in parts] == [(0, 24), (24, 24), (48, 12)]
    assert mv.parts_of([]) == []


def test_every_product_once_with_variant_condition_photo_and_only_real_prices(tmp_path):
    frames, seconds, _ = mv.video_frames(_clip(str(tmp_path), seconds=8), "video/mp4")
    out = mv.combine([(0, PHONES), (4, LATER)], frames, seconds)
    by = {i["name"]: i for i in out["items"]}
    assert list(by) == ["Vivo X500", "Vivo X300 Ultra 16/512 GB", "Vivo X200 Pro 16/512 GB", "Vivo V70", "Sofa"]
    assert by["Vivo X500"]["price_paise"] == 85_000_00 and not by["Vivo X500"]["needs_price"]
    assert by["Vivo X500"]["pack"] == "open box" and by["Vivo X500"]["photo_b64"]
    ultra = by["Vivo X300 Ultra 16/512 GB"]
    assert ultra["price_paise"] == 1_15_000_00  # above the 1 lakh menu-photo cap: a phone, a sofa, a bike
    assert ultra["pack"] == "16/512 GB · used 60 days" and ultra["menu_group"] == "Vivo" and ultra["unit"] == "pcs"
    masked = by["Vivo X200 Pro 16/512 GB"]
    assert masked["price_paise"] == 0 and masked["needs_price"] and masked["photo_b64"] == ""
    assert by["Sofa"]["price_paise"] == 1_20_000_00
    assert by["Vivo V70"]["at_second"] >= 4
    assert out["shop"] == {"name": "Sree Sambhavi Mobiles", "phone": "7290872918", "area": "Arundelpet, Vijayawada",
                           "offers": ["Bajaj Finserv EMI", "RTC & DTDC courier"], "qa": []}
    assert out["read"] is True


def test_prices_are_never_guessed():
    for value, paise in [(None, None), ("", None), ("₹8*000", None), ("8xxx", None), (0, None), (-5, None),
                         (True, None), ("65,000", 6_500_000), ("₹1,15,000", 11_500_000), ("1.15 lakh", 11_500_000),
                         (2_00_00_000, None)]:
        assert mv._price_paise(value) == paise, value


def test_read_video_sends_the_sound_with_every_part_and_never_raises(tmp_path):
    clip = _clip(str(tmp_path), seconds=30)
    said = []

    def hear(wav):
        said.append(len(wav))
        return 'ఈ "V80" 65 వేలు'

    brain = _Haiku([PHONES, LATER])
    out = mv.read_video(brain, clip, "video/mp4", hear)
    assert said and len(brain.prompts) == 2 and all(n <= mv.PART_FRAMES for _, n in brain.prompts)
    assert all("65 వేలు" in p and "NEVER guess" in p for p, _ in brain.prompts)
    assert out["read"] and out["hints"] == [] and out["frames"] == 30
    # no key / no video / a broken brain / a broken transcriber: an honest empty answer, never an exception
    assert mv.read_video(None, clip, "video/mp4")["items"] == []
    assert mv.read_video(_Haiku(), b"", "video/mp4")["items"] == []
    assert mv.read_video(_Haiku(), b"junk", "video/mp4")["hints"] == ["unreadable"]
    broken = mv.read_video(_Haiku(fails=True), clip, "video/mp4", lambda wav: 1 / 0)
    assert broken["items"] == [] and broken["hints"] == ["no_items"]


def test_transcriber_uses_the_shops_voice_service():
    class Voice:
        def transcribe(self, audio_bytes, mime_type):
            assert mime_type == "audio/wav"
            return {"transcript": "V80 65000"}

    class Box:
        voice_assistant_service = Voice()

    assert mv.voice_transcriber(Box())(b"RIFF") == "V80 65000"
    assert mv.voice_transcriber(object()) is None


def test_shop_sees_a_preview_then_saves_with_photo_variant_and_condition(tmp_path):
    import json

    import pytest

    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_store import PosStore

    owner, other = "app-phone-9400000601", "app-phone-9400000602"
    store = PosStore(str(tmp_path / "pos.db"))
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a: None, pay_to=lambda *a: [])
    shop = store.create_business(owner, {"name": "Sree Sambhavi Mobiles", "state_code": "37", "template": "kirana"})["id"]
    store.add_product(shop, owner, {"name": "Vivo X500", "unit": "pcs", "price_paise": 90_000_00})
    clip = _clip(str(tmp_path), seconds=6)

    out = desk.parse_menu_video(shop, owner, clip, "video/mp4", _Haiku([PHONES]), lambda wav: "")
    by = {i["name"]: i for i in out["items"]}
    assert by["Vivo X500"]["exists"] and by["Vivo X500"]["old_price_paise"] == 90_000_00
    assert out["shop"]["phone"] == "7290872918" and out["seconds"] > 5
    with store._connect() as conn:  # a preview only: nothing new is saved
        assert conn.execute("SELECT COUNT(*) FROM pos_products WHERE business_id = ?", (shop,)).fetchone()[0] == 1

    ready = [i for i in out["items"] if i["price_paise"]]
    result = desk.import_menu(shop, owner, ready)
    assert result["created"] == 1
    with store._connect() as conn:
        row = conn.execute("SELECT id, price_paise, attributes FROM pos_products WHERE business_id = ? AND name = ?",
                           (shop, "Vivo X300 Ultra 16/512 GB")).fetchone()
        assert row["price_paise"] == 1_15_000_00
        assert json.loads(row["attributes"] or "{}").get("pack") == "16/512 GB · used 60 days"
        assert conn.execute("SELECT COUNT(*) FROM pos_product_photos WHERE product_id = ?", (row["id"],)).fetchone()[0] == 1

    with pytest.raises(Exception):  # another shop's owner cannot read into this shop
        desk.parse_menu_video(shop, other, clip, "video/mp4", _Haiku([PHONES]))


SAREES = {
    "items": [  # one design (code DB1) in three colours at one price -> ONE item with three choices
        {"name": "Party Wear Saree", "code": "DB1", "variant": "Red", "price": 1400, "frame": 1,
         "box": [100, 100, 900, 900], "about": "Soft silk, zari border"},
        {"name": "Party Wear Saree", "code": "DB1", "variant": "Green", "price": "1400", "frame": 2},
        {"name": "Party Wear Saree", "code": "DB1", "variant": "red", "price": None, "frame": 3},
        {"name": "Party Wear Saree", "code": "DB1", "variant": "Blue", "price": None, "frame": 3},
        # two sizes at two prices stay two items
        {"name": "Note 30", "brand": "Redmi", "variant": "8/128", "price": 14000, "frame": 1},
        {"name": "Note 30", "brand": "Redmi", "variant": "12/256", "price": 17000, "frame": 2},
        # a stove the video shows with "CALL NOW" and no price
        {"name": "Commercial Induction Stove", "brand": "Jackson", "price": None, "frame": 4,
         "about": "3500 W, for hotels"},
    ],
    "shop": {"qa": [{"question": "Do you deliver outside Vijayawada?", "answer": "Yes, courier all over AP"},
                    {"question": "Do you deliver outside Vijayawada", "answer": "duplicate"},
                    {"question": "?", "answer": "too short"}]},
}


def test_one_design_in_many_colours_is_one_item_and_no_price_is_ask_price(tmp_path):
    frames, seconds, _ = mv.video_frames(_clip(str(tmp_path), seconds=6), "video/mp4")
    out = mv.combine([(0, SAREES)], frames, seconds)
    by = {i["name"]: i for i in out["items"]}
    assert list(by) == ["Party Wear Saree DB1", "Redmi Note 30 8/128", "Redmi Note 30 12/256",
                        "Jackson Commercial Induction Stove"]
    saree = by["Party Wear Saree DB1"]
    assert saree["options"] == ["Red", "Green", "Blue"] and saree["price_paise"] == 1400_00
    assert not saree["ask_price"] and saree["photo_b64"] and saree["about"] == "Soft silk, zari border"
    assert by["Redmi Note 30 12/256"]["price_paise"] == 17000_00 and by["Redmi Note 30 12/256"]["options"] == []
    stove = by["Jackson Commercial Induction Stove"]
    assert stove["ask_price"] and stove["price_paise"] == 0 and stove["about"] == "3500 W, for hotels"
    assert out["shop"]["qa"] == [{"question": "Do you deliver outside Vijayawada?",
                                  "answer": "Yes, courier all over AP"}]


def test_code_already_in_the_name_is_not_repeated():
    out = mv.combine([(0, {"items": [{"name": "Art 204 Kurti", "code": "Art 204", "price": 600, "frame": 1}]})], [])
    assert out["items"][0]["name"] == "Art 204 Kurti"


def test_ask_price_items_are_saved_shown_and_never_billed_at_zero(tmp_path):
    import json

    import pytest

    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_store import PosError, PosStore
    from app.services.shop_follows import ShopFollows

    owner = "app-phone-9400000611"
    store = PosStore(str(tmp_path / "pos.db"))
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a: None, pay_to=lambda *a: [])
    shop = store.create_business(owner, {"name": "Jackson Kitchens", "state_code": "37", "template": "kirana"})["id"]
    store.add_product(shop, owner, {"name": "Gas Stove", "unit": "pcs", "price_paise": 3000_00})
    out = desk.import_menu(shop, owner, [
        {"name": "Commercial Induction Stove", "price_paise": 0, "ask_price": True, "unit": "pcs",
         "about": "3500 W, for hotels", "brand": "Jackson"},
        {"name": "Party Wear Saree DB1", "price_paise": 1400_00, "unit": "pcs", "code": "DB1",
         "options": ["Red", "Green", "Blue"]},
        {"name": "Gas Stove", "price_paise": 0, "ask_price": True, "unit": "pcs"},  # had a price: keeps it
    ])
    assert out == {"created": 2, "updated": 1}
    with store._connect() as conn:
        rows = {r["name"]: r for r in conn.execute("SELECT * FROM pos_products WHERE business_id = ?", (shop,))}
    stove = rows["Commercial Induction Stove"]
    assert stove["ask_price"] == 1 and stove["price_paise"] == 0
    assert json.loads(stove["attributes"])["about"] == "3500 W, for hotels"
    attrs = json.loads(rows["Party Wear Saree DB1"]["attributes"])
    assert attrs["options"] == "Red, Green, Blue" and attrs["code"] == "DB1"
    assert rows["Gas Stove"]["price_paise"] == 3000_00 and rows["Gas Stove"]["ask_price"] == 0

    with store._connect() as conn:
        menu = {m["name"]: m for m in desk._menu(conn, shop)}
    assert menu["Commercial Induction Stove"]["ask_price"] is True  # buyers see it, with "ask the price"
    with store._connect() as conn:
        with pytest.raises(PosError) as caught:
            desk._items_from(conn, shop, [{"product_id": stove["id"], "qty": 1}])
    assert caught.value.status == 409 and caught.value.code == "ask_price"
    with pytest.raises(PosError) as caught:  # the counter bills it only with a typed price
        store.create_invoice(shop, owner, {"client_txn_id": "ask-price-1", "lines": [
            {"product_id": stove["id"], "qty_milli": 1000}], "payments": []})
    assert caught.value.code == "ask_price"
    typed = store.create_invoice(shop, owner, {"client_txn_id": "ask-price-2", "lines": [
        {"product_id": stove["id"], "qty_milli": 1000, "unit_price_paise": 42000_00}],
        "payments": [{"method": "cash", "amount_paise": 42000_00}]})
    assert typed["totals"]["grand_total_paise"] == 42000_00

    from app.services import pos_menu_voice

    said = pos_menu_voice.assist("induction stove price", list(menu.values()), te=False)
    assert "ask the shop" in said["reply"] and not said["add"]
    said = pos_menu_voice.assist("one induction stove", list(menu.values()), te=False)
    assert not said["add"] and "ask the shop" in said["reply"]

    store.update_product(shop, owner, stove["id"], {"price_paise": 45000_00})  # a price later: a normal item again
    with store._connect() as conn:
        assert conn.execute("SELECT ask_price FROM pos_products WHERE id = ?", (stove["id"],)).fetchone()[0] == 0

    qa = ShopFollows(store.db_path)
    assert qa.add_said(shop, owner, [{"question": "Do you deliver outside Vijayawada?",
                                      "answer": "Yes, courier all over AP"}, {"question": "x", "answer": "y"}]) == {"saved": 1}
    known = [k for k in qa.known_answers(shop) if k["source"] == "video"]
    assert known[0]["answer"] == "Yes, courier all over AP"
    with pytest.raises(PosError):
        qa.add_said(shop, "app-phone-9400000612", [{"question": "Open on Sunday?", "answer": "yes"}])


def test_the_save_route_takes_a_zero_price_only_as_ask_price():
    import pytest
    from pydantic import ValidationError

    from app.api.routes.pos_frontdesk import MenuItemIn

    item = MenuItemIn(name="Stove", price_paise=0, ask_price=True, options=["Red"], about="3500 W", code="J1")
    assert item.ask_price and item.options == ["Red"]
    with pytest.raises(ValidationError):
        MenuItemIn(name="Stove", price_paise=0)


def test_each_item_gets_its_own_short_reel_saved_only_on_the_owners_yes(tmp_path):
    """Owner 2026-12-04 ("అన్నీ"): every item from the shop video gets its own ~6 s reel; drafts until the yes,
    then shown on the menu, in the app and on the shop link page."""
    import pytest

    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_store import PosError, PosStore

    owner = "app-phone-9400000621"
    store = PosStore(str(tmp_path / "pos.db"))
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a: None, pay_to=lambda *a: [])
    shop = store.create_business(owner, {"name": "Reel Mobiles", "state_code": "37", "template": "kirana"})["id"]
    clip = _clip(str(tmp_path), seconds=10)
    clips = mv.cut_clips(clip, "video/mp4", [2.0, None, 30.0])
    assert clips[0][4:8] == b"ftyp" and len(clips[0]) <= mv.CLIP_MAX_BYTES
    assert clips[1] == b""  # no time for that item
    assert clips[2] == b""  # past the end of the video

    out = desk.parse_menu_video(shop, owner, clip, "video/mp4", _Haiku([PHONES]), lambda wav: "")
    with_clip = [i for i in out["items"] if i.get("clip")]
    assert with_clip, "each read item gets a reel draft"
    token = with_clip[0]["clip"]
    assert desk.clip_draft(shop, owner, token)[4:8] == b"ftyp"
    with pytest.raises(PosError):
        desk.clip_draft(shop, "app-phone-9400000622", token)  # not a member of this shop

    item = dict(with_clip[0], price_paise=with_clip[0]["price_paise"] or 50000_00)
    desk.import_menu(shop, owner, [item])
    with store._connect() as conn:
        menu = {m["name"]: m for m in desk._menu(conn, shop)}
        assert conn.execute("SELECT COUNT(*) FROM pos_video_clip_drafts WHERE token = ?", (token,)).fetchone()[0] == 0
    saved = menu[item["name"]]
    assert saved["has_clip"] is True
    assert desk.product_clip(shop, saved["id"])[4:8] == b"ftyp"
    with pytest.raises(PosError):
        desk.product_clip(shop, "prd_nothere")


def test_shop_link_page_shows_the_reel_link_and_ask_price():
    from app.services.shop_link_pages import _menu_rows

    page = {"settings": {"show_prices": True}, "can_order": True, "slug": "reel-mobiles",
            "items": [{"id": "prd_a", "name": "Vivo X500", "price_paise": 85000_00, "unit": "pcs", "clip": True},
                      {"id": "prd_b", "name": "Induction Stove", "price_paise": 0, "unit": "pcs", "ask_price": True}]}
    html = _menu_rows(page)
    assert 'href="/s/reel-mobiles/v/prd_a"' in html
    assert "ధర అడగండి" in html and 'name="q_prd_b"' not in html
