"""Every inner page by the Business Kit (owner 2026-12-29): units, packs, details, size charts and ready items of ALL kits."""
from __future__ import annotations

import collections

import pytest

from app.services import business_kit, catalogue_templates, kit_items
from app.services.pos_store import UNITS

SUBS = business_kit._subs()


def _te(text: str) -> bool:
    return any("\u0c00" <= c <= "\u0c7f" for c in str(text))


def test_every_kind_of_business_has_its_own_row_and_nothing_is_left_over():
    assert set(kit_items._table()) == set(SUBS)
    specs, subs, ways = kit_items._detail_table()
    assert set(subs) <= set(SUBS) and set(ways) <= set(kit_items.WAYS)
    assert {i for ids in [*subs.values(), *ways.values()] for i in ids} == set(specs), "a detail nobody asks, or one that does not exist"


@pytest.mark.parametrize("key", sorted(SUBS))
def test_the_shop_gets_units_items_and_details_that_can_be_used(key):
    forms = business_kit.shop_kit("", key)["forms"]
    assert forms["units"] and set(forms["units"]) <= set(UNITS)
    assert _te(forms["example"]["te"]) and forms["example"]["en"]
    for unit in forms["units"]:
        names = [p["name"] for p in forms["packs"][unit]]
        assert len(set(names)) == len(names)
        for pack in forms["packs"][unit]:
            assert pack["factor_milli"] > 0 and pack["name"] != unit and pack["name"].replace(" ", "").replace("-", "").isalnum() and len(pack["name"]) <= 20
    ready = catalogue_templates.template(kit_items.catalogue_key([key]))
    items = [i for c in ready["categories"] for i in c["items"]]
    assert len(items) >= 5 and all(_te(i["name"]["te"]) for i in items)
    assert not [k for k, n in collections.Counter(i["key"] for i in items).items() if n > 1]
    assert ready["attributes"], "no detail is asked"
    for spec in ready["attributes"]:
        assert spec["options"] or spec["kind"] != "choice"  # a text may have ready answers too
        assert not (spec["kind"] == "number" and spec["options"])


def test_every_question_and_answer_is_in_telugu():
    for ident, spec in kit_items._detail_table()[0].items():
        assert _te(spec["label"]["te"]) or ident == "ram", ident
        for option in spec["options"]:
            words = (spec.get("option_words") or {}).get(option)
            assert _te((words or {}).get("te")) or not any(c.islower() for c in option.replace("Fe ", "")), (ident, option)


def test_a_chicken_shop_is_kilos_and_never_sees_a_size_chart():
    forms = business_kit.shop_kit("meat_fish", "chicken")["forms"]
    assert forms["units"][0] == "kg" and "pack" in forms["units"] and forms["ask"] is True
    assert forms["charts"] == [] and forms["exchange"] is False and forms["boxes"] == []
    chicken = business_kit.sub("chicken")
    assert kit_items.default_unit([chicken]) == "kg"
    assert kit_items.default_unit([chicken], "Eggs") == "pcs" and kit_items.default_unit([chicken], "గుడ్లు") == "pcs"
    assert kit_items.default_unit([chicken], "Masala", packed=True) == "pcs"
    cut = next(s for s in kit_items.details(["chicken"]) if s["key"] == "cut")
    assert kit_items.asked_for(cut, "kg") and not kit_items.asked_for(cut, "pcs"), "an egg has no cut"


def test_clothes_and_footwear_get_their_own_charts():
    assert [c["key"] for c in business_kit.shop_kit("", "footwear")["forms"]["charts"]] == ["mens_footwear", "ladies_footwear", "kids_footwear"]
    assert business_kit.shop_kit("", "kids_wear")["forms"]["charts"][0]["key"] == "kids"
    assert {k for k in SUBS if business_kit.shop_kit("", k)["forms"]["charts"]} == set(kit_items.CHART_SUBS)
    assert set(kit_items.EXCHANGE_SUBS) <= set(SUBS)


def test_two_kinds_in_one_shop_ask_each_thing_once():
    specs = kit_items.details(["chicken", "fish", "eggs"])
    keys = [s["key"] for s in specs]
    assert len(set(keys)) == len(keys) and keys[-1] == "delivery"
    cut = next(s for s in specs if s["key"] == "cut")
    assert {"Curry cut", "Pieces"} <= set(cut["options"]) and len(set(cut["options"])) == len(cut["options"])
    assert kit_items.forms([business_kit.sub("chicken"), business_kit.sub("eggs")])["units"][0] == "kg"


def test_a_kind_staff_add_later_still_gets_a_way_of_selling():
    new = {"key": "camel_milk", "kind": "kirana", "flows": ["1"], "en": "Camel milk", "te": "ఒంటె పాలు"}
    assert kit_items.forms([new])["units"][0] == "pcs"
    assert kit_items.forms([{**new, "kind": "general", "flows": ["3"]}])["units"][0] == "service"


def test_no_kind_chosen_hides_nothing():
    forms = kit_items.forms([])
    assert forms["units"] == [] and forms["goods"] and forms["exchange"] and set(forms["boxes"]) == {"barcode", "batch", "serial"}


def test_what_is_kept_is_read_back_in_the_readers_words():
    rows = {r["label"]["en"]: r["value"] for r in kit_items.facts({"cut": "Curry cut", "own_word": "x"})}
    assert rows["Own word"]["te"] == "x"
    cut = next(v for k, v in rows.items() if k != "Own word")
    assert cut["en"] == "Curry cut" and any("ఀ" <= c <= "౿" for c in cut["te"])
    assert kit_items.facts({"cut": "", "size": None, "colour": []}) == []
