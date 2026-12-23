"""Owner 2026-12-24: on ASKODOX Desk "half a kilo of chicken" was taken as one kilo. Every item sold by the kilo / litre /
metre takes a part amount, in every shop; plates, pieces and packs stay whole; older apps still get whole numbers."""

import json

import pytest

from app.services import pos_menu_ai, pos_menu_voice

MENU = [
    {"id": "c", "name": "Chicken", "name_te": "చికెన్", "price_paise": 24000, "unit": "kg"},
    {"id": "m", "name": "Mutton", "name_te": "మటన్", "price_paise": 80000, "unit": "kg"},
    {"id": "k", "name": "Milk", "name_te": "పాలు", "price_paise": 6000, "unit": "l"},
    {"id": "t", "name": "Tea", "name_te": "టీ", "price_paise": 1000, "unit": "pcs"},
    {"id": "h", "name": "Half Biryani", "price_paise": 9000, "unit": "plate"},
]


def _add(text, **kw):
    out = pos_menu_voice.assist(text, MENU, parts=True, **kw)
    return {a["product_id"]: a["qty"] for a in out["add"]}


@pytest.mark.parametrize("said,want", [
    ("అర కిలో చికెన్", {"c": 0.5}), ("చికెన్ అర కిలో కావాలి", {"c": 0.5}), ("అరకిలో చికెన్", {"c": 0.5}),
    ("పావు కిలో మటన్", {"m": 0.25}), ("ముప్పావు కిలో చికెన్", {"c": 0.75}), ("కిలోన్నర చికెన్", {"c": 1.5}),
    ("రెండున్నర కిలోల చికెన్", {"c": 2.5}), ("చికెన్ కిలో పావు", {"c": 1.25}), ("చికెన్ పావు కిలో", {"c": 0.25}),
    ("half kg chicken", {"c": 0.5}), ("one and a half kg chicken", {"c": 1.5}), ("1.5 kg chicken", {"c": 1.5}),
    ("three quarter kg chicken", {"c": 0.75}), ("250 grams chicken", {"c": 0.25}), ("300g mutton", {"m": 0.3}),
    ("500 ml milk", {"k": 0.5}), ("అర లీటర్ పాలు", {"k": 0.5}), ("आधा किलो chicken", {"c": 0.5}), ("डेढ़ किलो chicken", {"c": 1.5}),
    ("రెండు కిలోల చికెన్", {"c": 2}), ("2kg chicken", {"c": 2}), ("చికెన్", {"c": 1}), ("రెండు టీ", {"t": 2}),
    ("అర కిలో చికెన్ రెండు కిలోలు మటన్", {"c": 0.5, "m": 2}),
    ("చికెన్ అర కిలో మటన్ రెండు కిలోలు", {"c": 0.5, "m": 2}),
    ("half kg chicken and 2 tea", {"c": 0.5, "t": 2}),
])
def test_part_amounts_as_people_say_them(said, want):
    assert _add(said) == want


def test_a_word_of_an_item_name_is_not_an_amount():
    assert _add("one half biryani") == {"h": 1}


def test_the_reply_says_the_amount_in_words_and_the_right_money():
    out = pos_menu_voice.assist("అర కిలో చికెన్", MENU, parts=True)
    assert "అర కిలో" in out["reply"] and "0.5" not in out["reply"]
    assert pos_menu_voice.amount_words(1.5, "kg", True) == "1.5 కిలోలు"
    assert pos_menu_voice.amount_words(0.3, "kg", True) == "300 గ్రాములు"
    done = pos_menu_voice.assist("అంతే", MENU, cart=[{"product_id": "c", "qty": 0.5, "price_paise": 24000}], parts=True)
    assert done["confirm"] and "₹120" in done["reply"]


def test_an_older_app_still_gets_whole_numbers():
    for said in ("అర కిలో చికెన్", "2 kg chicken"):
        for a in pos_menu_voice.assist(said, MENU)["add"]:
            assert isinstance(a["qty"], int) and a["qty"] >= 1
    last = [{"product_id": "c", "qty": 0.5}]
    assert pos_menu_voice.assist("same as last time", MENU, last_items=last)["add"][0]["qty"] == 1
    assert pos_menu_voice.assist("same as last time", MENU, last_items=last, parts=True)["add"][0]["qty"] == 0.5


def test_the_ai_reads_part_amounts_only_for_weighed_items():
    seen = []

    def writer(prompt):
        seen.append(prompt)
        return json.dumps({"intent": "order", "add": [{"id": "c", "qty": 0.5}, {"id": "t", "qty": 1.6}]})

    out = pos_menu_ai.assist("అర కిలో చికెన్, టీ", MENU, writer=writer, parts=True)
    assert [a["qty"] for a in out["add"]] == [0.5, 2]
    assert "అర కిలో" in out["reply"] and "₹120" in out["reply"]
    assert "₹240 per kg" in seen[0] and "0.25" in seen[0]
    old = pos_menu_ai.assist("అర కిలో చికెన్", MENU, writer=writer)
    assert old["add"][0]["qty"] == 1 and "per kg" not in seen[1]


def test_bad_amounts_from_the_ai_never_break_the_order():
    for bad in (0, -1, "x", None, float("nan")):
        assert pos_menu_ai._qty(bad, True) == 1
    assert pos_menu_ai._qty(900, True) == 50
