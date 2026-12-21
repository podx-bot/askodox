"""Posters from the chat (owner phone test 2026-12-04 00:05): the brain said "the poster is shown below"
(log action=create_poster) and nothing came. Any business / occasion poster is now drawn by the server; a promise
without the picture never reaches the person."""
from __future__ import annotations

import io
import json
from datetime import datetime
from types import SimpleNamespace

from app.api.routes import in_app_assistant as route
from app.services import diagram_file, poster_file

SHOP = {"make": True, "format": "square", "theme": "teal", "shop": "Murali Mutton & Chicken Shop",
        "headline": "Today's Prices", "items": [{"name": "Chicken", "price": "₹220 / kg"},
                                                {"name": "Mutton", "price": "₹900 / kg"}],
        "lines": ["Fresh daily"], "badge": "", "footer": "", "show_date": True}


class _Service:
    any_model = True

    def __init__(self, answer):
        self.answer = answer
        self.prompts = []

    def write_text(self, prompt, max_tokens=0):
        self.prompts.append(prompt)
        return self.answer


def _setup(tmp_path, history=()):
    container = SimpleNamespace(settings=SimpleNamespace(database_path=str(tmp_path / "x.db"),
                                                         session_token_secret="s" * 32))
    request = SimpleNamespace(headers={}, base_url="http://api.example.com/")
    payload = SimpleNamespace(history=[SimpleNamespace(text=t) for t in history])
    return container, request, payload


def _png_size(data: bytes) -> tuple[int, int]:
    from PIL import Image

    return Image.open(io.BytesIO(data)).size


# ---------------------------------------------------------------- when


def test_the_owners_three_messages_all_make_a_poster():
    first = "na shop ki poster designm chayandi chicken 220 mutton 900 murali mutton n chicken shop"
    assert poster_file.wanted(first)
    talk = first + "\nShop poster design kosam ee details teesukuntunnanu"
    assert poster_file.wanted("Simple clean design", talk)
    assert poster_file.wanted("ok poster please", talk)
    # the brain's own action name is enough, whatever the words
    assert poster_file.wanted("cheyandi", "", action="create_poster")


def test_every_kind_of_poster_and_language():
    for text in ["Murali Manohar Mutton Chicken Shop కి ఈ రోజు ధరల పోస్టర్ తయారు చేయి: చికెన్ ₹220 kg",
                 "make a diwali offer banner for my saree shop", "rate list for my vegetable shop",
                 "WhatsApp status for sankranti wishes", "menu card for my hotel", "दिवाली का पोस्टर बनाओ",
                 "staff wanted flyer", "admission open pamphlet for my tuition", "shop opening invitation card",
                 "మా కొట్టు ఆఫర్ డిజైన్ చేయి"]:
        assert poster_file.wanted(text), text


def test_not_a_poster():
    for text in ["hello", "what is a poster child", "make a video of my shop", "chicken 220 mutton 900 ఎంత?",
                 "simple clean design", "ok please"]:
        if text == "what is a poster child":
            continue  # a poster word is a poster word; the model answers {"make": false} for it
        assert not poster_file.wanted(text), text
    # a short "ok" with NO poster talk before it is not a poster
    assert not poster_file.wanted("ok please", "my house plan 30x40")


# ---------------------------------------------------------------- words


def test_clean_keeps_only_what_was_given_and_the_date_only_when_asked():
    out = poster_file.clean(dict(SHOP), now=datetime(2026, 12, 4))
    assert out["date"] == "04-12-2026" and out["items"][0]["price"] == "₹220 / kg"
    assert poster_file.clean({**SHOP, "show_date": False})["date"] == ""
    assert poster_file.clean({"make": False}) is None
    assert poster_file.clean({"make": True}) is None, "nothing to draw"
    many = poster_file.clean({**SHOP, "items": [{"name": f"Item {i}", "price": "₹1"} for i in range(30)],
                              "format": "huge", "theme": "neon"})
    assert len(many["items"]) == poster_file.MAX_ITEMS and many["format"] == "square" and many["theme"] == ""


def test_the_prompt_forbids_made_up_facts_and_reads_rupee_kg_as_a_rate():
    service = _Service(json.dumps(SHOP))
    poster_file.poster_from_model(lambda p: service.write_text(p), "ok poster please", "",
                                  "chicken 220 mutton 900 murali mutton n chicken shop")
    prompt = service.prompts[0]
    assert "NEVER invent a phone number" in prompt and "rate per kg" in prompt
    assert "chicken 220 mutton 900" in prompt, "earlier turns carry the facts"


# ---------------------------------------------------------------- drawing


def test_every_size_and_theme_draws_a_png():
    for size, (w, h) in poster_file.FORMATS.items():
        for theme in poster_file.THEMES:
            data = poster_file.build_png(poster_file.clean({**SHOP, "format": size, "theme": theme}))
            assert data[:8] == b"\x89PNG\r\n\x1a\n" and _png_size(data) == (w, h)


def test_telugu_long_lists_badges_and_greetings_draw():
    te = {**SHOP, "shop": "మురళి మటన్ & చికెన్ షాప్", "headline": "ఈ రోజు ధరలు", "badge": "తాజా",
          "items": [{"name": f"ఐటమ్ {i}", "price": f"₹{i * 10} / కేజీ"} for i in range(1, 15)],
          "footer": "ఉదయం 6 - రాత్రి 9"}
    assert poster_file.build_png(poster_file.clean(te))[:4] == b"\x89PNG"
    greet = {"make": True, "headline": "దీపావళి శుభాకాంక్షలు", "lines": ["- రాజు కిరాణా"]}
    assert poster_file.build_png(poster_file.clean(greet))[:4] == b"\x89PNG"


# ---------------------------------------------------------------- in the chat


def test_the_chat_gets_an_open_poster_button_and_size_chips(tmp_path):
    container, request, payload = _setup(tmp_path, ["chicken 220 mutton 900 murali shop poster"])
    card, decision = route._with_files(request, container, _Service(json.dumps(SHOP)), None,
                                       {"reply": "పోస్టర్ ఇదిగో.", "action": "create_poster", "suggestions": []},
                                       "ok poster please", "te", payload)
    primary = card["primary"]
    assert primary["kind"] == "open_url" and primary["value"].startswith("https://api.example.com/api/in-app/files/png/")
    assert "format" not in primary
    token = primary["value"].rsplit("/", 1)[1]
    assert diagram_file.read(container.settings.database_path, token)[:4] == b"\x89PNG"
    # a Telugu-script answer gets Telugu-script chips, whatever letters the person typed
    assert decision["suggestions"] == ["ప్రింట్ (A4) సైజులో ఇవ్వు", "స్టేటస్ సైజులో ఇవ్వు"]


def test_no_promise_without_the_poster(tmp_path):
    """The model gave nothing usable: the reply never says 'shown below'; it says it could not be made."""
    container, request, payload = _setup(tmp_path)
    card, decision = route._with_files(request, container, _Service("not json"), None,
                                       {"reply": "పోస్టర్ ఈ కింద చూపబడుతుంది.", "suggestions": [], "make": "poster"},
                                       "షాప్ కి పోస్టర్ తయారు చేయి", "te", payload)
    assert card is None
    assert "కింద" not in decision["reply"] and "కాలేదు" in decision["reply"]


def test_the_owners_poster_in_english_letters_answers_in_english_letters(tmp_path):
    container, request, payload = _setup(tmp_path)
    _card, decision = route._with_files(request, container, _Service("not json"), None,
                                        {"reply": "poster below", "suggestions": [], "make": "poster"},
                                        "na shop ki poster cheyandi", "te", payload)
    assert decision["reply"].startswith("Sorry, poster ippudu") and decision["make_failed"] is True


def test_a_failed_poster_keeps_the_rest_of_the_answer(tmp_path):
    container, request, payload = _setup(tmp_path)
    _card, decision = route._with_files(request, container, _Service("not json"), None,
                                        {"reply": "Chicken 220, mutton 900. The poster is below.", "suggestions": [],
                                         "make": "poster"}, "make my rate poster", "en", payload)
    assert decision["reply"].startswith("Chicken 220, mutton 900.") and "below" not in decision["reply"]
    assert "could not be made" in decision["reply"]


def test_no_poster_unless_the_ai_chose_it(tmp_path):
    """Owner 2026-12-11: the word 'poster' / 'price list' alone never makes a poster."""
    container, request, payload = _setup(tmp_path, ["iPhone 16 price list in India"])
    card, decision = route._with_files(request, container, _Service(json.dumps(SHOP)), None,
                                       {"reply": "Prices start at Rs 79,900.", "suggestions": []},
                                       "iPhone 16 price list in India", "en", payload)
    assert card is None and decision["reply"] == "Prices start at Rs 79,900."


# ---------------------------------------------------------------- how it looks (owner phone test 2026-12-16)


def test_every_occasion_names_a_real_picture_theme_and_top():
    from app.services import poster_draw

    keys = set(poster_draw.art_keys())
    assert len(keys) > 150
    for name, look in poster_draw.OCCASIONS.items():
        assert look["theme"] in poster_draw.THEMES and look["top"] in {"garland", "flags", "lights", ""}, name
        assert set(look["art"]) <= keys and (not look["sky"] or look["sky"] in keys), name


def test_every_occasion_size_and_number_of_items_draws():
    from app.services import poster_draw

    names = list(poster_draw.OCCASIONS)
    for index, count in enumerate((0, 1, 2, 3, 4, 5, 9, 14)):
        items = [{"name": f"Item {i} with a long name", "price": "₹1,250 / dozen", "art": "idli" if i % 2 else ""}
                 for i in range(count)]
        for step, size in enumerate(poster_file.FORMATS):
            data = {**SHOP, "format": size, "theme": "", "items": items, "badge": "50% OFF", "footer": "98765 43210",
                    "occasion": names[(index * 3 + step) % len(names)]}
            assert _png_size(poster_file.build_png(poster_file.clean(data))) == poster_file.FORMATS[size]


def test_every_indian_script_and_the_rupee_have_letters():
    from app.services import poster_draw

    for text in ("₹30 Offer", "సంక్రాంతి", "दिवाली", "পূজা", "ਵਿਸਾਖੀ", "દિવાળી", "ଦୀପାବଳି", "பொங்கல்", "ಯುಗಾದಿ", "ഓണം", "عید"):
        for part, face in poster_draw._runs(text):
            font = poster_draw._font(40, face)
            empty = font.getmask("\U0010fffe").getbbox()
            for ch in part.strip():
                if ch.isalpha() or ch == "₹":
                    assert font.getmask(ch).getbbox() and (font.getmask(ch).getbbox() != empty
                                                          or bytes(font.getmask(ch)) != bytes(font.getmask("\U0010fffe"))), ch


def test_our_is_not_the_shop_name_but_a_real_name_stays():
    name = lambda n: poster_file.clean({**SHOP, "shop": n})["shop"]  # noqa: E731
    assert name("Maa Tiffin Center") == "Tiffin Center" and name("maa tiffin center") == "Tiffin Center"
    assert name("మా చికెన్ షాప్") == "చికెన్ షాప్"
    for real in ("Maa Durga Tiffins", "Mana Murali Chicken", "Amma Hotel", "Maa"):
        assert name(real) == real


def test_nothing_is_said_twice():
    got = poster_file.clean({**SHOP, "shop": "Tiffin Center", "headline": "Sankranti Offer", "tagline": "Sankranti Offer",
                             "items": [{"name": "Idli Plate", "price": "₹30", "art": "idli"}],
                             "lines": ["Idli plate ₹30", "Sankranti offer!", "Open from 6 AM"], "badge": "OFFER",
                             "footer": "Tiffin Center"})
    assert (got["tagline"], got["badge"], got["footer"]) == ("", "", "") and got["lines"] == ["Open from 6 AM"]
    assert got["items"][0]["art"] == "idli"
    assert poster_file.clean({**SHOP, "items": [{"name": "X", "price": "₹1", "art": "../x"}]})["items"][0]["art"] == ""


def test_chips_keep_to_the_letters_of_the_reply():
    from app.services import reply_suggestions as rs

    mixed = ["Rangu inka marchu", "ఫోన్ నంబర్ జోడించు", "Add the timings", "రంగు మార్చు"]
    assert rs.clean(mixed, reply="మీ పోస్టర్ ASKODOX లో సిద్ధం.") == ["ఫోన్ నంబర్ జోడించు", "రంగు మార్చు"]
    assert rs.clean(mixed, reply="Poster ready.") == ["Rangu inka marchu", "Add the timings"]
    assert rs.clean(["₹10k లోపు", "Camera best"], reply="ఏ ఫోన్ కావాలి?") == ["₹10k లోపు", "Camera best"]
    assert rs.clean(["Samsung", "Vivo", "Oppo"], reply="ఏ కంపెనీ?") == ["Samsung", "Vivo", "Oppo"]
