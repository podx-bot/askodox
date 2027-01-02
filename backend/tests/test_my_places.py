"""One name on top: Me or one of my businesses (owner 2027-01-02, docs/designs/one-name-on-top/)."""
from app.services import home_for_you as hf, my_places as mp, one_setup
from app.services import universal_ai_assistant_service as svc

ROWS = [{"id": "b1", "name": "అమరావతి గ్రాండ్", "kinds": ["Restaurant", "Lodge"], "owner": True},
        {"id": "b2", "name": "చికెన్ మరియు మటన్ షాప్", "kinds": ["Chicken & mutton"], "owner": True},
        {"id": "b3", "name": "Xerox point", "kinds": ["Xerox"], "owner": False}]
IN, ON_ME = {"standing": True}, {"standing": False}
APP = ["one_setup", "auto_side", "place_on_top"]


def test_the_ai_gets_the_businesses_by_name_and_where_the_app_stands():
    told = mp.facts(ROWS, "b2", standing=True)
    assert "in business 2" in told and "1 = అమరావతి గ్రాండ్ [Restaurant, Lodge]" in told and "3 = Xerox point [Xerox], they work there" in told
    assert "in Me (last business: 2)" in mp.facts(ROWS, "b2", standing=False) and "not allowed now" in mp.facts(ROWS, "b1", standing=True, may_ask=False)
    assert "no business" in mp.facts([], "", standing=False)


def test_rules_only_for_the_app_with_one_name():
    new, old = svc.app_mode_rules([*APP, "seller_mode"]), svc.app_mode_rules(["auto_side", "seller_mode"])
    assert mp.RULES in new and "THE SIDE FOLLOWS THE WORDS" not in new and mp.RULES not in old and "THE SIDE FOLLOWS THE WORDS" in old
    assert mp.RULES not in svc.app_mode_rules(["buyer_mode", "place_on_top"])  # kept here by hand: only the chip


def test_any_matter_of_a_business_goes_to_that_business():
    """Owner: not for the one sentence "how much did I sell today": for whatever they say about it."""
    assert mp.moves({"side": "shop", "shop": 1}, ROWS, "b2", **ON_ME) == ("seller", "b1")
    assert mp.moves({"side": "shop", "shop": "2"}, ROWS, "b1", **IN) == (None, "b2")  # from one business to the other
    assert mp.moves({"side": "shop", "shop": 1}, ROWS, "b1", **IN) == (None, "")
    assert mp.moves({"side": "shop"}, ROWS, "b2", **ON_ME) == ("seller", "b2") and mp.moves({"side": "shop", "shop": 9}, ROWS, "", **ON_ME) == ("seller", "b1")
    assert mp.moves({"side": "me", "shop": 0}, ROWS, "b1", **IN) == ("buyer", "") and mp.moves({"side": "me"}, ROWS, "b1", **ON_ME) == (None, "")
    for side in ("same", "ask", "", "what"):
        assert mp.moves({"side": side}, ROWS, "b1", **IN) == (None, "")
    assert mp.moves({"side": "shop"}, [], "", **ON_ME) == ("seller", "")  # starting a business: the side that helps with it


def test_buying_stays_where_they_stand_unless_they_say_for_whom():
    buy = {"action": "search_products", "side": "shop"}
    assert mp.moves(buy, ROWS, "b1", **ON_ME) == (None, "")
    assert mp.moves({**buy, "said_for": "shop", "shop": 1}, ROWS, "b2", **ON_ME) == ("seller", "b1")  # "a fridge for my hotel"
    assert mp.moves(buy, ROWS, "b1", **IN) == (None, "") and mp.moves({"action": "search_products"}, ROWS, "b1", **IN) == ("buyer", "")


def test_in_real_doubt_it_asks_once_with_the_names():
    asked = mp.question({"side": "ask", "reply": "ఫ్రిజ్ అమరావతి గ్రాండ్ కోసమా, ఇంటికా?"}, ROWS, "b1", "te")
    assert asked == ("ఫ్రిజ్ అమరావతి గ్రాండ్ కోసమా, ఇంటికా?", ["అమరావతి గ్రాండ్", "నా కోసం"])
    # No question in its words, or no name: the plain one, never nothing.
    assert mp.question({"side": "ask", "reply": "సరే"}, ROWS, "b2", "te") == ("ఇది చికెన్ మరియు మటన్ షాప్ కోసమా, మీ కోసమా?", ["చికెన్ మరియు మటన్ షాప్", "నా కోసం"])
    both = mp.question({"side": "ask", "reply": "అమరావతి గ్రాండ్ కోసమా, చికెన్ మరియు మటన్ షాప్ కోసమా, మీ కోసమా?"}, ROWS, "b1", "te")
    assert both[1] == ["అమరావతి గ్రాండ్", "చికెన్ మరియు మటన్ షాప్", "నా కోసం"]
    assert mp.question({"side": "ask", "reply": "x"}, ROWS, "b1", "or") is None and mp.question({"side": "me"}, ROWS, "b1", "te") is None
    assert mp.question({"side": "ask", "reply": "x?"}, [], "", "te") is None


def test_the_answer_is_understood_by_code_and_never_asked_again():
    talk = [{"role": "user", "text": "ఫ్రిజ్ కావాలి"}, {"role": "assistant", "text": "ఇది అమరావతి గ్రాండ్ కోసమా, మీ కోసమా?"}]
    assert mp.told("అమరావతి గ్రాండ్", ROWS, talk) == ("shop", "b1") and mp.told("నా కోసం.", ROWS, talk) == ("me", "") and mp.told("For me", ROWS, talk) == ("me", "")
    assert mp.told("పెద్దది కావాలి", ROWS, talk) is None and mp.told("అమరావతి గ్రాండ్", ROWS, []) is None
    assert mp.moves({"side": "same"}, ROWS, "b1", answered=("me", ""), **IN) == ("buyer", "")
    assert mp.moves({"side": "me", "action": "search_products"}, ROWS, "b2", answered=("shop", "b1"), **IN) == (None, "b1")
    assert "Go on with that matter" in mp.facts(ROWS, "b1", standing=True, answered=("shop", "b1"))
    assert mp.asked_lately(ROWS, talk) == 1 and mp.asked_lately(ROWS, [*talk, {"role": "assistant", "text": "ఎన్ని లీటర్లు?"}]) == 2
    assert mp.asked_lately(ROWS, [*talk, *[{"role": "assistant", "text": "సరే"}] * 3]) == 0


def test_the_way_to_a_page_goes_over_the_name_on_top():
    for lang in ("te", "hi", "en"):
        here, there = one_setup.way("s.dues", lang, [*APP, "seller_mode"]), one_setup.way("s.dues", lang, [*APP, "buyer_mode"])
        assert there.endswith(here) and len(there) > len(here) and "☰" not in there
    block = one_setup.prompt_block([*APP, "buyer_mode"])
    assert "The name at the top of the chat" in block and "switch" not in block.split("The same")[0].split("Every work page")[0]
    assert "The name at the top" not in one_setup.prompt_block(["one_setup", "side_on_button"])


def test_each_business_has_its_own_ready_lines():
    shops = [{"id": "b1", "name": "Amaravathi Grand", "role": "owner", "kit": {"names": [{"en": "Restaurant"}]}}, {"id": "b2", "name": "Chicken shop", "role": "owner", "template": "meat_fish"}]
    lines = hf.shop_lines(shops)
    assert lines[0].startswith("1. owns: Amaravathi") and lines[1].startswith("2. owns: Chicken") and not hf.shop_lines(shops[:1])[0].startswith("1.")
    assert '"shops"' in hf.prompt("x", "en", "plain words", 2) and '"shops"' not in hf.prompt("x", "en", "plain words")
    raw = '{"leave_out": [], "me": ["Find a fridge", "Cook mutton curry"], "shops": {"1": ["Show free tables", "New orders today"], "2": ["Change chicken rate", "Today\'s sales"]}, "offer": null}'
    got = hf.clean(raw, "x", "en", "native", "", ["b1", "b2"])
    assert got["shops"] == {"b1": ["Show free tables", "New orders today"], "b2": ["Change chicken rate", "Today's sales"]} and got["shop"] == got["shops"]["b1"]
