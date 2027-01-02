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
    assert "in Me (last business: 2)" in mp.facts(ROWS, "b2", standing=False)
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


def test_buying_follows_what_they_say_it_is_for():
    buy = {"action": "search_products", "side": "shop"}
    assert mp.moves(buy, ROWS, "b1", **ON_ME) == (None, "")
    assert mp.moves({**buy, "said_for": "shop", "shop": 1}, ROWS, "b2", **ON_ME) == ("seller", "b1")  # "a fridge for my hotel"
    assert mp.moves({**buy, "side": "me", "said_for": "shop", "shop": 1}, ROWS, "b2", **ON_ME) == ("seller", "b1")
    assert mp.moves({**buy, "said_for": "home"}, ROWS, "b2", **IN) == ("buyer", "")  # "intlo ki 1 kg chicken konali" in the chicken shop, real model
    assert mp.moves(buy, ROWS, "b1", **IN) == (None, "") and mp.moves({"action": "search_products"}, ROWS, "b1", **IN) == ("buyer", "")


def test_in_real_doubt_it_asks_once_with_the_name():
    """The AI says what it heard (real model: asked for a fridge, forgot for a TV, an AC, a plumber); code draws the line."""
    fridge = {"action": "search_products", "side": "me", "shop_use": True, "home_use": True, "said_for": ""}
    assert mp.in_doubt(fridge, ROWS, **IN) and mp.in_doubt({**fridge, "action": "clarify_need", "side": "shop"}, ROWS, **IN)
    for other in ({"said_for": "home"}, {"shop_use": False}, {"home_use": False}, {"side": "same"}, {"action": "ask_side"}, {"chat_card": "shop_talk"}, {"action": "answer_general"}):
        assert not mp.in_doubt({**fridge, **other}, ROWS, **IN), other
    assert not mp.in_doubt(fridge, ROWS, **ON_ME) and not mp.in_doubt(fridge, [], **IN)
    assert mp.question(fridge, ROWS, "b2", "te") == ("ఇది చికెన్ మరియు మటన్ షాప్ కోసమా, మీ కోసమా?", ["చికెన్ మరియు మటన్ షాప్", "నా కోసం"])
    assert mp.question({**fridge, "shop": 1}, ROWS, "b2", "ur")[1] == ["అమరావతి గ్రాండ్", mp.FOR_ME["ur"]] and mp.question(fridge, ROWS, "b3", "sat")[1] == ["Xerox point", "For me"]
    assert set(mp._ASKED) == set(mp.FOR_ME)
    for lang in mp._ASKED:  # every one of them is known again as that question
        asks, chips = mp.question(fridge, ROWS, "b1", lang)
        talk = [{"role": "user", "text": "fridge"}, {"role": "assistant", "text": asks}]
        assert mp.told(chips[0], ROWS, talk) == ("shop", "b1") and mp.told(chips[1], ROWS, talk) == ("me", ""), lang


def test_the_answer_is_understood_by_code_and_never_asked_again():
    talk = [{"role": "user", "text": "ఫ్రిజ్ కావాలి"}, {"role": "assistant", "text": "ఇది అమరావతి గ్రాండ్ కోసమా, మీ కోసమా?"}]
    assert mp.told("అమరావతి గ్రాండ్", ROWS, talk) == ("shop", "b1") and mp.told("నా కోసం.", ROWS, talk) == ("me", "") and mp.told("For me", ROWS, talk) == ("me", "")
    assert mp.told("పెద్దది కావాలి", ROWS, talk) is None and mp.told("అమరావతి గ్రాండ్", ROWS, []) is None
    assert mp.moves({"side": "same"}, ROWS, "b1", answered=("me", ""), **IN) == ("buyer", "")
    assert mp.moves({"side": "me", "action": "search_products"}, ROWS, "b2", answered=("shop", "b1"), **IN) == (None, "b1")
    assert "Go on with that matter" in mp.facts(ROWS, "b1", standing=True, answered=("shop", "b1"))
    assert mp.asked_lately(ROWS, talk) == 1 and mp.asked_lately(ROWS, [*talk, {"role": "assistant", "text": "ఎన్ని లీటర్లు?"}]) == 2
    assert mp.asked_lately(ROWS, [*talk, *[{"role": "assistant", "text": "సరే"}] * 6]) == 0


def test_a_number_needs_words_behind_it():
    """Real model: "a commercial stove for the kitchen", said in the hotel, came back as business 2."""
    assert mp.proven({"shop": 2, "points": ""}, "కిచెన్‌కి స్టవ్ కావాలి")["shop"] == 0 and mp.proven({"shop": 2, "points": "chicken shop"}, "ఆఫర్ పెట్టు")["shop"] == 0
    assert mp.proven({"shop": 2, "points": "Chicken shop"}, "chicken shop lo ee roju entha")["shop"] == 2
    assert mp.proven({"shop": 2, "points": "మటన్ షాప్"}, "మటన్ షాపులో రాజు బాకీ ఎంత")["shop"] == 2, "the ending may differ"
    assert mp.proven({"shop": 1, "points": "హోటల్"}, "మా హోటల్\u200cకి ఫ్రిజ్ కావాలి")["shop"] == 1
    assert mp.proven({"said_for": "home", "for_words": ""}, "I want to buy a TV")["said_for"] == ""
    assert mp.proven({"said_for": "shop", "for_words": "hotel ki"}, "200 litres", "maa hotel ki fridge kavali")["said_for"] == "shop", "said earlier in the talk"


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


# ---------------------------------------------------------------------------------------------- the whole answer
def _chat(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "app.db"))
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "my-places-test-secret-0000000000001")
    app = create_app()
    client, head = TestClient(app), {"Authorization": f"Bearer {issue_token('app-phone-919000000321', app.state.container.settings.session_token_secret)}"}
    ids = [client.post("/api/pos/businesses", headers=head, json={"name": name, "registration_type": "unregistered", "state_code": "37"}).json()["id"]
           for name in ("అమరావతి గ్రాండ్", "చికెన్ మరియు మటన్ షాప్")]
    service, prompts, says = app.state.container.universal_ai_assistant_service, [], {}
    monkeypatch.setattr(service, "anthropic_api_key", "k", raising=False)
    monkeypatch.setattr(service, "_plan", lambda *a, **k: {"search": False, "level": "simple", "steps": False})
    monkeypatch.setattr(service, "_live_grounding", lambda *a, **k: (None, ""))
    monkeypatch.setattr(service, "_needs_lookup", lambda *a, **k: True)
    monkeypatch.setattr(service, "_call_claude", lambda *a, **k: "")
    monkeypatch.setattr(service, "write_text", lambda *a, **k: "")
    monkeypatch.setattr(service, "_decision_json", lambda prompt, *a, **k: (prompts.append(prompt), {
        "reply": "ఎన్ని లీటర్లు కావాలి?", "domain": "GENERAL", "transactional": False, "action": "search_products", "confidence": 0.9, "entities": {"subject": "fridge"}, **says})[1])

    def ask(words, *, shop="", history=(), seller=True, caps=(), **work):
        out = client.post("/api/in-app/assistant", headers=head, json={
            "message": words, "locale": "te", "history": list(history), "work": {"agent": "auto", "shop": shop or ids[0], **work},
            "capabilities": ["suggestions", "one_setup", "auto_side", "place_on_top", "chat_cards", "seller_mode" if seller else "buyer_mode", *caps]})
        assert out.status_code == 200, out.text
        return out.json()

    return ask, ids, prompts, says


def test_the_talk_moves_asks_once_and_goes_on(tmp_path, monkeypatch):
    ask, (hotel, chicken), prompts, says = _chat(tmp_path, monkeypatch)
    says.update(side="me", shop_use=True, home_use=True, said_for="", shop=0)
    got = ask("ఫ్రిజ్ కావాలి", shop=hotel)
    assert got["reply"] == "ఇది అమరావతి గ్రాండ్ కోసమా, మీ కోసమా?" and got["suggestions"] == ["అమరావతి గ్రాండ్", "నా కోసం"] and got["action"] == "ask_side"
    assert not got["switch_mode"] and not got["switch_shop"] and "2 = చికెన్ మరియు మటన్ షాప్" in prompts[-1]
    talk = [{"role": "user", "text": "ఫ్రిజ్ కావాలి"}, {"role": "assistant", "text": got["reply"]}]
    me = ask("నా కోసం", shop=hotel, history=talk)
    assert me["switch_mode"] == "buyer" and me["action"] != "ask_side" and "for THEMSELVES" in prompts[-1]
    here = ask("అమరావతి గ్రాండ్", shop=hotel, history=talk)
    assert not here["switch_mode"] and not here["switch_shop"] and here["reply"].startswith("ఎన్ని లీటర్లు")
    # A bill is open, they went back by hand, or they stand in Me: nothing is asked.
    for how in ({"open": True}, {"whose": "asked"}, {"whose": "held"}, {"asked": "shop_items"}, {"seller": False}):
        assert ask("ఫ్రిజ్ కావాలి", shop=hotel, **how)["action"] != "ask_side", how


def test_the_answer_says_which_business(tmp_path, monkeypatch):
    ask, (hotel, chicken), _prompts, says = _chat(tmp_path, monkeypatch)
    says.update(action="advise_business", side="shop", shop=2, points="చికెన్ షాప్")
    assert (got := ask("చికెన్ షాప్‌కి కస్టమర్లు ఎలా వస్తారు", shop=hotel, seller=False))["switch_mode"] == "seller" and got["switch_shop"] == chicken
    assert (got := ask("చికెన్ షాప్‌కి కస్టమర్లు ఎలా వస్తారు", shop=hotel))["switch_shop"] == chicken and not got["switch_mode"]
    says.update(shop=2, points="")
    assert ask("కస్టమర్లు ఎలా వస్తారు", shop=chicken, seller=False)["switch_shop"] == chicken  # the one they used last
    assert not ask("కస్టమర్లు ఎలా వస్తారు", shop=chicken)["switch_shop"]
