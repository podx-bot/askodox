"""Shop auto-setup (owner 2026-12-04): the name alone fills the whole setup as a preview; nothing is made until yes;
yes makes the shop AND its details in one go; the guess comes from the Business Kit's own data."""
import pytest

from app.services import business_kit, shop_autosetup
from app.services.pos_store import PosError, PosStore
from app.services.shop_follows import ShopFollows

OWNER = "app-phone-9400000901"


def test_every_everyday_word_points_at_a_real_kit_sub_category():
    keys = {s["key"] for c in business_kit.categories() for s in c["subs"]}
    unknown = {k for keys_ in shop_autosetup.NAME_WORDS.values() for k in keys_ if k not in keys}
    assert unknown == set(), "NAME_WORDS must name Business Kit sub-category keys (data, never a new kind)"


@pytest.mark.parametrize("name,sub,kind", [
    ("Lakshmi Chicken Centre", "chicken", "meat_fish"),
    ("Sri Sai Tiffins", "tiffin", "restaurant"),
    ("శ్రీ లక్ష్మి కిరాణా", "kirana", "kirana"),
    ("Venkateswara Medicals", "medical_shop", "pharmacy"),
    ("Ravi Xerox", "printing_xerox", None),
])
def test_the_name_alone_fills_the_setup(name, sub, kind):
    out = shop_autosetup.guess(name, place="Vuyyuru, Krishna, Andhra Pradesh")
    assert out["subcategory"] == sub and out["name"] == name
    if kind:
        assert out["template"] == kind
    assert out["state_code"] == "37" and out["hours"] and out["description_te"].startswith(name)
    assert "Vuyyuru" in out["description_en"] and "category" in out["guessed"]
    assert out["choices"] and out["choices"][0]["key"] == sub


def test_an_unknown_name_still_gives_a_full_preview_and_asks_by_chips():
    out = shop_autosetup.guess("Abc Xyz", place="")
    assert out["template"] == "general" and out["subcategory"] == "" and out["sure"] is False
    assert out["hours"] == shop_autosetup.DEFAULT_HOURS and "state_code" in out["guessed"]


def test_yes_makes_the_shop_and_its_details_in_one_go(tmp_path):
    store = PosStore(str(tmp_path / "s.db"))
    follows = ShopFollows(store.db_path)
    out = shop_autosetup.create(store, follows, OWNER, {
        "name": "Lakshmi Chicken Centre", "subcategory": "chicken", "state_code": "37",
        "description": "Fresh chicken daily.", "hours": "6:00 AM - 1:00 PM", "place": "Main Road, Vuyyuru",
        "lat": "16.36", "lng": "80.84"})
    shop = store.business(out["id"], OWNER)
    assert shop["name"] == "Lakshmi Chicken Centre" and shop["template"] == "meat_fish"
    with store._connect() as conn:
        fields = ShopFollows._fields(conn, out["id"])
    assert fields["subcategory"] == "chicken" and fields["hours"].startswith("6:00") and fields["address"].startswith("Main")
    assert shop["kit"]["subs"], "the kit follows the main pick"


def test_no_name_no_shop(tmp_path):
    store = PosStore(str(tmp_path / "s.db"))
    with pytest.raises(PosError):
        shop_autosetup.create(store, ShopFollows(store.db_path), OWNER, {"name": "  ", "state_code": "37"})


def test_board_photo_keeps_only_the_name():
    class Reader:
        anthropic_api_key = "k"

        def _analyze_claude(self, prompt, data, mime):
            assert "Never invent a name" in prompt
            return {"name": "  Sri  Durga Bakery ", "words": "cakes sweets", "phone": "9999999999"}

    out = shop_autosetup.read_board(Reader(), (b"jpg", "image/jpeg"))
    assert out == {"name": "Sri Durga Bakery", "words": "cakes sweets"}
    assert shop_autosetup.guess(out["name"], words=out["words"])["subcategory"] in ("bakery", "cakes", "sweets")
    assert shop_autosetup.read_board(None, (b"jpg", "image/jpeg")) == {"name": "", "words": ""}


def test_http_guess_and_create(monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "pos_store", None, raising=False)
    head = {"Authorization": f"Bearer {issue_token('app-phone-9400000911', container.settings.session_token_secret)}"}
    client = TestClient(app)
    assert client.post("/api/pos/auto-setup/guess", json={"name": "Sai Tiffins"}).status_code == 401
    got = client.post("/api/pos/auto-setup/guess", headers=head, json={"name": "Sai Tiffins", "place": "Guntur, Andhra Pradesh"})
    assert got.status_code == 200 and got.json()["subcategory"] == "tiffin"
    made = client.post("/api/pos/auto-setup/create", headers=head, json={
        "name": "Sai Tiffins", "subcategory": "tiffin", "state_code": "37", "hours": "7:00 AM - 10:30 PM"})
    assert made.status_code == 200, made.text
    assert made.json()["template"] == "restaurant"
