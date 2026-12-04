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
                           "offers": ["Bajaj Finserv EMI", "RTC & DTDC courier"]}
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
