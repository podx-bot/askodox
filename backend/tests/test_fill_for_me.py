"""Owner 2026-12-08: "ఆ బాక్స్ ఫిల్ చేయండి" got "say it in the chat"; names typed without rates got "no items found";
the eye said "I do not know" to everything. ASKODOX fills from what it knows, offers choices, reads names alone."""
from app.services import form_fill, pos_menu_voice

SHOP = [{"key": "shop", "label": "షాప్ పేరు", "kind": "text"},
        {"key": "phone", "label": "ఫోన్ నంబర్", "kind": "phone"},
        {"key": "kind", "label": "వ్యాపారం రకం", "kind": "choice", "options": ["Chicken shop", "Hotel", "Kirana"]},
        {"key": "hours", "label": "షాప్ సమయం", "kind": "text"}]
KNOWN = form_fill.known_facts({"name": "Manohar", "mobile": "app-phone-9876543210", "business_name": "Sri Chicken"},
                              [{"name": "Sri Chicken", "kit": {"names": [{"en": "Chicken shop", "te": "చికెన్ షాప్"}]}}],
                              [{"kind": "place", "value": "Vuyyuru"}], te=False)


def test_fill_words_are_detected_in_many_languages():
    for said in ("ఆ బాక్స్ ఫిల్ చేయండి", "మీరే నింపండి", "fill it for me", "भर दो"):
        assert form_fill.asks_to_fill(said), said
    assert not form_fill.asks_to_fill("ఈ పేజీ దేనికి?")


def test_fill_for_me_without_a_model_uses_only_own_records_and_option_choices():
    out = form_fill.fill(SHOP, "ఆ బాక్స్ ఫిల్ చేయండి", known=KNOWN)
    assert out["intent"] == "fill_for_me"
    assert out["values"] == {"shop": "Sri Chicken", "phone": "9876543210", "kind": "Chicken shop"}
    assert "hours" not in out["values"]  # nobody told ASKODOX the hours
    assert out["guesses"] == {}


def test_tap_fill_needs_no_words_and_never_overwrites_a_typed_box():
    fields = [dict(SHOP[0], value="My Own Name"), SHOP[1]]
    out = form_fill.fill(fields, "", want="fill", known=KNOWN)
    assert out["values"] == {"phone": "9876543210"}


def test_model_may_not_invent_values_and_guesses_stay_safe():
    answer = ('{"intent": "fill_for_me", "values": {"shop": "Lakshmi Stores", "hours": "9 AM - 9 PM"}, '
              '"guesses": {"hours": ["6 AM - 9 PM", "7 AM - 1 PM", "8 AM - 8 PM", "x"], "phone": ["9999999999"]}}')
    out = form_fill.fill(SHOP, "", want="fill", known=KNOWN, phrase=lambda p: answer)
    assert out["values"]["shop"] == "Sri Chicken"  # records win, the made-up name is dropped
    assert "hours" not in out["values"]
    assert out["guesses"] == {"hours": ["6 AM - 9 PM", "7 AM - 1 PM", "8 AM - 8 PM"]}


def test_a_question_still_fills_nothing():
    out = form_fill.fill(SHOP, "ఈ పేజీ దేనికి?", phrase=lambda p: '{"intent": "question", "values": {"shop": "x"}}')
    assert out["values"] == {} and out["intent"] == "question"


def test_said_values_keep_working_in_the_new_answer_shape():
    out = form_fill.fill(SHOP, "షాప్ పేరు Ravi Meats",
                         phrase=lambda p: '{"intent": "values", "values": {"shop": "Ravi Meats"}}')
    assert out["values"] == {"shop": "Ravi Meats"} and out["intent"] == "values"


def test_names_without_rates_become_items_without_inventing():
    said = "చికెన్ స్కిన్లెస్ బోన్లెస్ చికెన్ మటన్ కీమా తలకాయ మాంసం"
    reply = ('[{"name": "చికెన్ స్కిన్లెస్", "price": null, "unit": "kg"}, {"name": "బోన్లెస్ చికెన్", "price": null, '
             '"unit": "kg"}, {"name": "మటన్ కీమా", "price": 700, "unit": "kg"}, {"name": "తలకాయ మాంసం", "unit": "kg"}, '
             '{"name": "ఫిష్ ఫ్రై", "price": 200}]')
    items = pos_menu_voice.parse_menu_words(said, lambda p: reply, "pcs")
    assert [i["name"] for i in items] == ["చికెన్ స్కిన్లెస్", "బోన్లెస్ చికెన్", "మటన్ కీమా", "తలకాయ మాంసం"]
    assert items[0]["price_paise"] == 0 and items[2]["price_paise"] == 70000 and items[0]["unit"] == "kg"
    assert pos_menu_voice.parse_menu_words(said, None) == []


def test_each_empty_box_gets_one_plain_hint_and_a_shop_name_gets_name_ideas():
    answer = ('{"intent": "fill_for_me", "values": {}, "guesses": {"shop": ["Manohar Chicken Center", "Sri Fresh '
              'Chicken"]}, "hints": {"shop": "బోర్డు మీద ఉండే పేరు, 2-4 పదాలు. ఉదా: Sri Chicken", '
              '"hours": "తెరిచే - మూసే సమయం. ఉదా: 6 AM - 9 PM", "phone": "call https://x.y"}}')
    fields = [SHOP[0], SHOP[1], SHOP[3]]
    out = form_fill.fill(fields, "", want="fill", known={}, phrase=lambda p: answer)
    assert out["guesses"]["shop"] == ["Manohar Chicken Center", "Sri Fresh Chicken"]
    assert set(out["hints"]) == {"shop", "hours"}  # a hint with a link is dropped
    prompts = []
    form_fill.fill(fields, "", want="fill", phrase=lambda p: prompts.append(p) or "{}")
    assert "how much" in prompts[0]


def test_page_open_fills_only_own_records_without_a_model():
    fields = SHOP + [{"key": "q", "label": "షాప్ పేరు వెతుకు", "kind": "text"}]
    called = []
    out = form_fill.fill(fields, "", want="records", known=KNOWN, phrase=lambda p: called.append(p) or "{}")
    assert not called and out["used_ai"] is False
    assert out["values"] == {"shop": "Sri Chicken", "kind": "Chicken shop"}  # never a phone without asking
    assert out["guesses"] == {}


def test_page_open_never_puts_my_details_in_someone_elses_box():
    fields = [{"key": "c", "label": "Customer name", "kind": "text"},
              {"key": "a", "label": "Delivery address", "kind": "text"},
              {"key": "s", "label": "Supplier shop name", "kind": "text"},
              {"key": "o", "label": "OTP code", "kind": "text"},
              {"key": "h", "label": "Shop hours", "kind": "text"}]
    known = dict(KNOWN, hours="6 AM - 9 PM", address="Home street")
    out = form_fill.fill(fields, "", want="records", known=known)
    assert out["values"] == {"h": "6 AM - 9 PM"}



def test_a_search_box_is_never_filled():
    """Owner 2026-12-09 phone: the shop-finder box on a buyer page got the person's own shop name."""
    out = form_fill.fill([{"key": "q", "label": "షాప్ పేరు", "kind": "search"}], "", want="records", known=KNOWN)
    assert out["values"] == {}
