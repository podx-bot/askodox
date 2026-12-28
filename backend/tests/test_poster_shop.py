"""Marketing by talk (owner phone test 2026-12-28): the poster carries the open shop's own name, phone and prices, nothing
is made up, "make it better / change this" redoes the same poster, and the chosen work travels to the AI as context."""

import base64
import io
import json
from datetime import date

import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app.services import poster_file, poster_looks, poster_shop, work_now
from app.services.pos_store import PosStore

OWNER, HELPER = "app-phone-9422200001", "app-phone-9422200002"


@pytest.fixture()
def shop(tmp_path):
    store = PosStore(str(tmp_path / "pos.db"))
    biz = store.create_business(OWNER, {"name": "Sri Lakshmi Chicken Centre", "state_code": "37", "phone": "9848012345",
                                        "address": "Vuyyuru"})["id"]
    for name, te, paise in (("Chicken", "చికెన్", 22000), ("Mutton", "మటన్", 80000)):
        store.add_product(biz, OWNER, {"name": name, "name_te": te, "price_paise": paise, "unit": "kg"})
    return store.db_path, biz


def _writer(answer, seen=None):
    def write(prompt):
        if seen is not None:
            seen.append(prompt)
        return json.dumps(answer, ensure_ascii=False)
    return write


def _poster(answer, said, shop_row=None, last=None, seen=None):
    return poster_file.poster_from_model(_writer({"make": True, **answer}, seen), said, "", "", shop=shop_row, last=last, said=said)


def test_the_shop_puts_its_own_name_phone_address_and_prices_on_the_poster(shop):
    db, biz = shop
    row = poster_shop.shop_of(db, OWNER, biz, "te")
    assert row["phone"] == "9848012345" and [i["name"] for i in row["items"]] == ["చికెన్", "మటన్"]
    seen = []
    made = _poster({"headline": "ఈ రోజు ధరలు", "items": [{"name": "చికెన్", "price": ""}, {"name": "మటన్", "price": "₹999"}],
                    "footer": "ఫోన్: 9999999999"}, "ఈ రోజు ధరల బోర్డు, షాప్ పేరు అన్నీ పెట్టి", row, seen=seen)
    assert "Sri Lakshmi Chicken Centre" in seen[0] and "₹220" in seen[0] and "9848012345" not in seen[0]
    assert made["shop"] == "Sri Lakshmi Chicken Centre" and made["phone"] == "98480 12345" and made["address"] == "Vuyyuru"
    assert [i["price"][:4] for i in made["items"]] == ["₹220", "₹800"], "the record's price, never a made-up one"
    assert "9999999999" not in json.dumps(made)


def test_a_price_they_say_now_wins_and_an_unknown_one_is_left_empty(shop):
    row = poster_shop.shop_of(shop[0], OWNER, shop[1], "te")
    made = _poster({"headline": "Offer", "items": [{"name": "చికెన్", "price": "₹199"}, {"name": "గుడ్లు", "price": "₹70"}],
                    "badge": "50% OFF", "lines": ["ఆదివారం వరకు"]}, "చికెన్ 199 కి ఆఫర్, గుడ్లు కూడా", row)
    assert [i["price"] for i in made["items"]] == ["₹199", ""] and made["badge"] == "" and made["lines"] == ["ఆదివారం వరకు"]


def test_a_family_poster_keeps_the_shop_off_and_leave_out_is_obeyed(shop):
    row = poster_shop.shop_of(shop[0], OWNER, shop[1], "te")
    family = _poster({"headline": "పుట్టినరోజు శుభాకాంక్షలు", "shop": "రవి", "for_shop": False}, "మా అబ్బాయి రవి పుట్టినరోజు పోస్టర్", row)
    assert family["shop"] == "రవి" and not family["phone"] and not family["address"]
    bare = _poster({"headline": "Happy New Year", "leave_out": ["phone", "address", "link"]}, "ఫోన్ నంబర్ వద్దు", row)
    assert bare["shop"] and not bare["phone"] and not bare["address"] and not bare["link"]


def test_only_a_member_gets_the_records_and_two_shops_are_never_guessed(shop):
    db, biz = shop
    assert poster_shop.shop_of(db, HELPER, biz) is None
    assert poster_shop.shop_of(db, OWNER)["id"] == biz, "the only shop needs no choice"
    PosStore(db).create_business(OWNER, {"name": "Second Xerox", "state_code": "37"})
    assert poster_shop.shop_of(db, OWNER) is None


def test_make_it_better_redoes_the_same_poster_without_the_ai(shop, tmp_path):
    db, biz = shop
    row = poster_shop.shop_of(db, OWNER, biz, "te")
    first = poster_file.make_poster(_writer({"make": True, "headline": "Happy New Year", "occasion": "new_year"}), db, "http://x/", "new year",
                                    "", user=OWNER, shop=row, said="new year")
    looks = {first["poster"]["look"] or poster_looks.look_of(first["poster"])}
    kept = poster_shop.last(db, OWNER)
    assert kept["headline"] == "Happy New Year" and poster_shop.last(db, HELPER) is None
    again = poster_file.make_poster(None, db, "http://x/", "", "", user=OWNER, shop=row, better=True)
    assert again["poster"]["headline"] == "Happy New Year" and again["poster"]["look"] not in looks and again["value"] != first["value"]


def test_talk_changes_the_last_poster(shop):
    row = poster_shop.shop_of(shop[0], OWNER, shop[1], "te")
    first = _poster({"headline": "Happy New Year", "occasion": "new_year"}, "new year wishes", row)
    seen = []
    second = _poster({"headline": "Happy New Year", "occasion": "new_year", "same": True, "look": "next"}, "ఇంకా బాగా చేయండి", row, first, seen)
    assert "THE POSTER YOU MADE JUST NOW" in seen[0] and second["look"] and second["look"] != poster_looks.look_of(first)
    fresh = _poster({"headline": "Sunday Offer", "same": False}, "sunday offer", row, second)
    assert fresh["look"] == "", "a new subject is a new poster"


@pytest.mark.parametrize("day, occasion", [((2026, 12, 31), "new_year"), ((2027, 1, 2), "new_year"), ((2027, 1, 14), "sankranti"),
                                           ((2027, 8, 15), "independence"), ((2027, 6, 10), "")])
def test_nothing_said_still_gives_a_ready_poster(shop, day, occasion):
    row = poster_shop.shop_of(shop[0], OWNER, shop[1], "te")
    made = poster_shop.ready_made(row, "te", date(*day))
    assert made["occasion"] == occasion and made["headline"] and made["shop"] == row["name"]
    assert bool(made["items"]) is (not occasion), "an ordinary day shows today's prices"
    assert poster_shop.caption(made)
    empty = poster_shop.ready_made({**row, "items": []}, "en", date(2027, 6, 10))
    assert empty["headline"] == "Visit our shop"


@pytest.mark.parametrize("look", poster_looks.LOOKS)
@pytest.mark.parametrize("size", ["square", "story", "a4"])
def test_every_design_draws_every_size(look, size):
    base = {"make": True, "format": size, "headline": "నూతన సంవత్సర శుభాకాంక్షలు", "tagline": "To all our customers", "shop": "Sri Lakshmi Chicken Centre"}
    for extra in ({"occasion": "new_year"}, {"items": [{"name": f"Item {n}", "price": f"₹{n}0 / kg"} for n in range(1, 13)]}):
        poster = {**poster_file.clean({**base, **extra}), "look": look, "phone": "98480 12345", "address": "Vuyyuru"}
        picture = Image.open(io.BytesIO(poster_file.build_png(poster)))
        assert picture.width >= 1000 and picture.height >= picture.width


def test_erase_takes_the_last_poster(shop):
    import sqlite3

    poster_shop.keep(shop[0], OWNER, {"headline": "x"})
    with sqlite3.connect(shop[0]) as conn:
        conn.row_factory = sqlite3.Row
        poster_shop.erase_in(conn, OWNER)
    assert poster_shop.last(shop[0], OWNER) is None


def test_the_chosen_work_is_told_as_context_never_as_a_limit():
    said = work_now.prompt_block("marketing", seller=True, asked="shop_prices", poster={"headline": "Happy New Year"})
    assert "never a limit" in said and 'make "poster"' in said and "shop_prices" in said and "Happy New Year" in said
    assert work_now.prompt_block("", seller=True) == "" and work_now.prompt_block("no-such-work", seller=False, asked="zzz") == ""
    assert "their own posts" in work_now.prompt_block("marketing", seller=False)


class _Brain:
    """The chat's AI, played by the test (never the shared one: other tests swap it)."""
    any_model = configured = True

    def __init__(self, decide):
        self.decide = decide

    def write_text(self, *_args, **_kwargs):
        return ""


@pytest.fixture()
def live(monkeypatch):
    from app.services.session_tokens import issue_token
    from server import app, container

    client = TestClient(app)
    head = lambda user: {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}  # noqa: E731
    return client, head, container


def test_the_post_draft_is_ready_with_nothing_said_and_only_for_the_owner(live):
    client, head, container = live
    owner = "app-phone-9422200011"
    biz = client.post("/api/pos/businesses", headers=head(owner), json={"name": "Draft Kirana", "state_code": "37"}).json()["id"]
    url = f"/api/shops/{biz}/post-draft"
    assert client.post(url, json={}).status_code == 401
    assert client.post(url, headers=head("app-phone-9422200012"), json={}).status_code == 403
    first = client.post(url, headers=head(owner), json={"lang": "te"})
    assert first.status_code == 200, first.text
    picture = base64.b64decode(first.json()["image_base64"])
    assert picture.startswith(b"\x89PNG") and len(picture) < 2_000_000 and first.json()["caption"] and first.json()["shop"] == "Draft Kirana"
    other = client.post(url, headers=head(owner), json={"lang": "te", "again": True}).json()
    assert other["caption"] == first.json()["caption"] and other["image_base64"] != first.json()["image_base64"]
    posted = client.post(f"/api/shops/{biz}/posts", headers=head(owner), json={"caption": first.json()["caption"], "image_base64": other["image_base64"]})
    assert posted.status_code == 200, "the picture on the card is the picture that is posted: " + posted.text


def test_the_two_chips_are_answered_by_code_without_the_ai(live, monkeypatch):
    client, head, container = live
    owner = "app-phone-9422200021"
    client.post("/api/pos/businesses", headers=head(owner), json={"name": "Chip Kirana", "state_code": "37"})
    monkeypatch.setattr(container, "universal_ai_assistant_service", _Brain(lambda *a, **k: pytest.fail("no AI for a chip")), raising=False)
    say = lambda words: client.post("/api/in-app/assistant", headers=head(owner), json={  # noqa: E731
        "message": words, "locale": "te", "capabilities": ["seller_mode", "marketing_cards"], "work": {"agent": "marketing"}})
    post = say(poster_shop.chip("post", "te"))
    assert post.status_code == 200 and post.json()["chat_card"] == "skill" and post.json()["entities"]["skill"] == "shop_post"
    poster_shop.keep(container.settings.database_path, owner, poster_file.clean({"make": True, "headline": "Happy New Year", "occasion": "new_year"}))
    better = say(poster_shop.chip("better", "te")).json()
    assert better["action"] == "create_poster" and better["card"]["primary"]["value"].startswith("http")
    assert poster_shop.chip("better", "te") in better["suggestions"]


def test_the_work_reaches_the_ai_and_an_old_app_changes_nothing(live, monkeypatch):
    client, head, container = live
    got = []

    def decide(*args, work_now="", **kwargs):
        got.append(work_now)
        return {"reply": "సరే", "domain": "GENERAL", "transactional": False, "confidence": 0.9}

    monkeypatch.setattr(container, "universal_ai_assistant_service", _Brain(decide), raising=False)
    body = {"message": "కస్టల్ creates చేయండి", "locale": "te", "capabilities": ["seller_mode"]}
    client.post("/api/in-app/assistant", headers=head("app-phone-9422200031"), json={**body, "work": {"agent": "marketing", "asked": "shop_post"}})
    client.post("/api/in-app/assistant", headers=head("app-phone-9422200032"), json=body)
    assert "marketing of their own shop" in got[0] and "today's post" in got[0] and got[1] == ""
