"""An AI photo behind the poster (owner 2026-12-29, "పెట్టండి"): the price is told first, one yes makes one photo, the letters
stay ours, and changing the poster later never pays again."""

import io
import json

import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app.services import business_kit, poster_file, poster_photo, poster_shop, work_now

SHOP = "Sri Lakshmi Chicken Centre"


def _photo(colour=(180, 90, 30)):
    out = io.BytesIO()
    Image.new("RGB", (1024, 1024), colour).save(out, "JPEG")
    return out.getvalue()


def _clean(**raw):
    return poster_file.clean({"make": True, **raw})


# ---------------------------------------------------------------- what is asked of the image AI


def test_every_kind_of_business_gets_its_own_goods_in_the_photo():
    """All kinds of the Business Kit, not only the shop he named: the prompt says what THAT shop sells."""
    seen = {}
    for kind in [s for c in business_kit.categories() for s in c["subs"]]:
        found = poster_photo.kind_of({"subcategory": kind["key"]}, "general")
        shop = {"name": SHOP, "items": [], **{"kind": found["name"], "goods": found["goods"]}}
        prompt = poster_photo.prompt_for(None, {**_clean(headline="Happy New Year", occasion="new_year"), "shop": SHOP}, shop)
        assert found["name"] in prompt and "new year" in prompt and "no text" in prompt.lower(), kind["key"]
        assert found["goods"], f"{kind['key']} has no ready items to show"
        seen[kind["key"]] = prompt
    assert len(seen) > 200 and len(set(seen.values())) > 200
    assert poster_photo.kind_of({}, "bakery")["name"] == "Bakery" and poster_photo.kind_of({}, "zzz")["name"]


def test_no_name_phone_address_or_price_goes_to_the_image_ai():
    shop = {"name": SHOP, "phone": "9848012345", "address": "Vuyyuru", "kind": "Chicken shop", "goods": ["Eggs"],
            "items": [{"name": "చికెన్", "also": "Chicken", "price": "₹220 / kg"}]}
    poster = {**_clean(headline=f"{SHOP} offer 199", items=[{"name": "చికెన్", "price": "₹220 / kg"}]), "shop": SHOP, "phone": "98480 12345", "address": "Vuyyuru"}
    asked = []
    slipped = poster_photo.prompt_for(lambda p: asked.append(p) or f"A plate of fresh chicken from {SHOP} on a dark table, warm light", poster, shop)
    for text in (asked[0].replace("₹", ""), slipped, poster_photo.prompt_for(None, poster, shop)):
        for private in (SHOP, "98480", "Vuyyuru", "220", "199"):
            assert private not in text
    assert "Chicken" in asked[0], "the English name of the item, so the photo shows the right thing"


# ---------------------------------------------------------------- the picture


@pytest.mark.parametrize("look", ["royal", "bright", "gold", "classic"])
@pytest.mark.parametrize("size", ["square", "story", "a4"])
def test_any_words_in_any_size_stand_over_the_photo(look, size):
    many = [{"name": f"చాలా పొడవైన పేరున్న వస్తువు {n}", "price": f"₹{n}50 / కిలో"} for n in range(1, 15)]
    for extra in ({"occasion": "new_year", "tagline": "మా కస్టమర్లందరికీ"}, {"items": many[:2]}, {"items": many, "lines": ["ఒకటి", "రెండు"], "badge": "NEW"}):
        poster = {**_clean(headline="నూతన సంవత్సర శుభాకాంక్షలు", format=size, **extra), "shop": SHOP, "phone": "98480 12345", "look": look}
        made = Image.open(io.BytesIO(poster_photo.build(poster, _photo())))
        assert made.size == poster_file.FORMATS[size] and made.format == "JPEG"
    assert poster_photo.build({**_clean(headline="Hi"), "look": look}, _photo())


def test_a_photo_poster_fits_the_followers_feed():
    import os

    noisy = io.BytesIO()
    Image.frombytes("RGB", (1024, 1024), os.urandom(1024 * 1024 * 3)).save(noisy, "JPEG", quality=95)
    small = poster_file.as_post(poster_photo.build({**_clean(headline="Sunday offer"), "shop": SHOP}, noisy.getvalue()))
    assert small.startswith(b"\x89PNG") and len(small) <= 2_000_000


# ---------------------------------------------------------------- the talk


class _Images:
    configured = True
    model = "x"

    def __init__(self, ok=True):
        self.ok, self.prompts = ok, []

    def generate_fast(self, prompt):
        from app.services.openai_image_service import ImageResult

        self.prompts.append(prompt)
        return (ImageResult(_photo(), "image/jpeg", "x"), "") if self.ok else (None, "HTTP 429")

    generate = generate_fast


class _Brain:
    any_model = configured = True

    def __init__(self, decide=None, words=""):
        self.decide = decide or (lambda *a, **k: pytest.fail("no AI for a chip"))
        self.words = words

    def write_text(self, *_a, **_k):
        return self.words


class _Credits:
    def __init__(self, paise, left=10_000):
        self.paise, self.left, self.calls = paise, left, []

    def price(self, _feature):
        return self.paise

    def reserve(self, user, feature, ref, *, business_id=""):
        from app.services.ai_credits import CreditsError

        self.calls.append(("reserve", feature, business_id))
        if self.paise > self.left:
            raise CreditsError("insufficient", 402)
        return {"charged": self.paise > 0, "paise": self.paise}

    def release(self, user, ref):
        self.calls.append(("release",))


_NEXT = iter(range(9422300001, 9422300999))


@pytest.fixture()
def talk(monkeypatch):
    from app.services.session_tokens import issue_token
    from server import app, container

    client, user = TestClient(app), f"app-phone-{next(_NEXT)}"
    head = {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}

    class Talk:
        images, credits, db = _Images(), _Credits(0), container.settings.database_path

        def brain(self, brain):
            monkeypatch.setattr(container, "universal_ai_assistant_service", brain, raising=False)

        def say(self, words, agent="marketing", locale="te"):
            got = client.post("/api/in-app/assistant", headers=head, json={
                "message": words, "locale": locale, "capabilities": ["seller_mode", "marketing_cards", "answer_card"], "work": {"agent": agent}})
            assert got.status_code == 200, got.text
            return got.json()

        def tap(self, key):
            return self.say(poster_shop.chip(key, "te"))

        def last(self):
            return poster_shop.last(self.db, user)

    it = Talk()
    it.user, it.head, it.client = user, head, client
    it.biz = client.post("/api/pos/businesses", headers=head, json={"name": SHOP, "state_code": "37"}).json()["id"]
    it.brain(_Brain())
    monkeypatch.setattr(container, "openai_image_service", it.images, raising=False)
    monkeypatch.setattr("app.api.routes.ai_credits.ai_credits", lambda _c: it.credits)
    poster = {**_clean(headline="నూతన సంవత్సర శుభాకాంక్షలు", occasion="new_year"), "shop": SHOP}
    poster_shop.keep(it.db, user, poster, it.biz)
    return it


def test_the_price_comes_first_and_one_yes_makes_one_photo(talk):
    talk.credits = _Credits(1000)
    offered = talk.tap("better")
    assert poster_shop.chip("photo", "te") in offered["suggestions"]
    asked = talk.tap("photo")
    assert "₹10 " in asked["reply"] and asked["suggestions"] == [poster_shop.chip("photo_yes", "te"), poster_shop.chip("photo_no", "te")]
    assert not talk.images.prompts and not talk.credits.calls, "a price is no photo"
    made = talk.tap("photo_yes")
    assert made["card"]["primary"]["value"].startswith("http") and "AI" in made["card"]["headline"]
    assert talk.credits.calls == [("reserve", "image", talk.biz)] and len(talk.images.prompts) == 1 and SHOP not in talk.images.prompts[0]
    assert talk.last()["photo"] and poster_shop.chip("photo_again", "te") in made["suggestions"]
    picture = talk.client.get(made["card"]["primary"]["value"].split("testserver", 1)[-1])
    assert picture.headers["content-type"] == "image/jpeg"
    twice = talk.tap("photo_yes")
    assert "₹10 " in twice["reply"] and len(talk.images.prompts) == 1, "a second tap asks again, it never pays by itself"


@pytest.mark.parametrize("words, made", [("అవును", 1), ("yes", 1), ("కాదు", 0)])
def test_a_bare_yes_or_no_answers_the_open_price(talk, words, made):
    talk.tap("photo")
    said = talk.say(words)
    assert len(talk.images.prompts) == made
    if not made:
        assert said["reply"] == poster_photo.line("kept", "te") and poster_shop.photo_asked(talk.last()) is None


def test_a_bare_yes_with_no_price_asked_is_nothing_for_us(talk):
    talk.brain(_Brain(lambda *a, **k: {"reply": "సరే", "domain": "GENERAL", "transactional": False, "confidence": .9}))
    talk.say("అవును")
    assert not talk.images.prompts and not talk.credits.calls


def test_words_and_design_change_over_the_same_photo_for_nothing(talk):
    talk.tap("photo")
    talk.tap("photo_yes")
    photo = talk.last()["photo"]
    talk.tap("better")
    assert talk.last()["photo"] == photo and len(talk.images.prompts) == 1
    before = talk.last()
    row = poster_shop.shop_of(talk.db, talk.user, talk.biz, "te")
    write = lambda **more: (lambda _p: json.dumps({"make": True, "headline": "Happy New Year", "occasion": "new_year", **more}))  # noqa: E731
    make = lambda **more: poster_file.poster_from_model(write(**more), "change it", "", shop=row, last=before, said="change it")  # noqa: E731
    assert make(same=True).get("photo") == photo
    assert not make(same=True, photo="off").get("photo") and not make(same=False).get("photo")
    assert make(same=True, photo="new")["photo_wanted"]


def test_no_photo_no_charge_and_the_poster_stays(talk):
    talk.images.ok, talk.credits = False, _Credits(1000)
    talk.tap("photo")
    said = talk.tap("photo_yes")
    assert talk.credits.calls[-1] == ("release",) and said["reply"] == poster_photo.line("failed", "te")
    assert talk.last()["headline"] and not talk.last().get("photo")


def test_a_dearer_price_than_told_asks_again(talk):
    talk.credits = _Credits(1000)
    talk.tap("photo")
    talk.credits.paise = 1500
    assert "₹15 " in talk.tap("photo_yes")["reply"] and not talk.images.prompts


def test_too_few_credits_makes_nothing(talk):
    talk.credits = _Credits(1000, left=0)
    talk.tap("photo")
    assert talk.tap("photo_yes")["reply"] == poster_photo.line("credits", "te") and not talk.images.prompts


def test_free_for_now_says_how_many_are_left_and_stops_there(talk):
    from app.services import platform_settings

    cap = int(platform_settings.get("image_edit.daily_per_user"))
    for left in range(cap, 0, -1):
        assert f"ఇంకా {left} " in talk.tap("photo")["reply"]
        talk.tap("photo_yes")
    assert len(talk.images.prompts) == cap and talk.tap("photo")["reply"] == poster_photo.line("limit", "te")


def test_a_helper_cannot_spend_the_owners_money(talk):
    import sqlite3

    with sqlite3.connect(talk.db) as conn:
        conn.execute("UPDATE pos_members SET role = 'attendant' WHERE business_id = ?", (talk.biz,))
    assert talk.tap("photo")["reply"] == poster_photo.line("owner", "te") and not talk.images.prompts


def test_the_ai_chooses_by_meaning_and_the_price_still_comes_first(talk):
    talk.brain(_Brain(lambda *a, **k: {"reply": "సరే", "domain": "GENERAL", "transactional": False, "confidence": .9, "make": "real_photo"}))
    asked = talk.say("దీనికి నిజమైన ఫోటో ఉంటే బాగుండు")
    assert "చెయ్యనా" in json.dumps(asked, ensure_ascii=False) and not talk.images.prompts
    talk.say("ఆ అలాగే కానివ్వండి")
    assert len(talk.images.prompts) == 1
    said = work_now.prompt_block("marketing", seller=True, poster={"headline": "x", "photo_asked": [1000, 4_000_000_000]})
    assert "TOLD THEM THE PRICE" in said and "TOLD THEM THE PRICE" not in work_now.prompt_block("marketing", seller=True, poster={"headline": "x"})


def test_an_ai_photo_asked_together_with_a_new_poster_shows_the_poster_and_the_price(talk):
    words = json.dumps({"make": True, "headline": "Sunday Offer", "photo": "new", "for_shop": True})
    talk.brain(_Brain(lambda *a, **k: {"reply": "ఇదిగో", "domain": "GENERAL", "transactional": False, "confidence": .9, "make": "poster"}, words))
    got = talk.say("AI ఫోటోతో ఆదివారం ఆఫర్ పోస్టర్ చెయ్యి")
    assert got["card"]["primary"]["value"].startswith("http") and "చెయ్యనా" in got["card"]["headline"]
    assert got["suggestions"][0] == poster_shop.chip("photo_yes", "te") and not talk.images.prompts


def test_the_post_for_followers_carries_the_photo(talk):
    import base64

    talk.tap("photo")
    talk.tap("photo_yes")
    draft = talk.client.post(f"/api/shops/{talk.biz}/post-draft", headers=talk.head, json={"lang": "te"}).json()
    picture = base64.b64decode(draft["image_base64"])
    red, _, blue = Image.open(io.BytesIO(picture)).convert("RGB").resize((1, 1)).getpixel((0, 0))
    assert picture.startswith(b"\x89PNG") and red > blue, "the brown photo, not the blue drawn sky"
    assert len(talk.images.prompts) == 1


def test_every_language_has_every_line_and_the_chips_fit():
    for lang, lines in poster_photo.LINES.items():
        assert set(lines) == set(poster_photo.LINES["en"]), lang
        assert "₹10" in poster_photo.price_line(1000, 0, lang) and "₹7.50" in poster_photo.price_line(750, 0, lang)
    for texts in poster_shop.CHIPS.values():
        assert all(len(t) <= 40 for t in texts.values()), "the app hides a longer chip"
