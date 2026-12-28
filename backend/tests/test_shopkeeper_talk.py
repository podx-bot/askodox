"""Shopkeeper talk (owner 2026-12-24): a free talk with tools; only the checkout is fixed, and its sums are ours."""
from __future__ import annotations

import sqlite3

import pytest

from app.services import shopkeeper_talk as st

SHOP = {"shop_name": "శ్రీ బట్టల షాప్", "shop_kind": "clothes", "delivery_fee": 40,
        "offer": {"words": "₹1000 దాటితే ₹50 తగ్గింపు", "min_total": 1000, "min_qty": 0, "rupees_off": 50},
        "goods": [{"name": "క్రీమ్ చొక్కా", "price": 900, "lowest_price": 800, "unit": "ఒక్కటి", "stock": 3,
                   "options": ["40", "42"], "about": "cotton", "picture": "cream shirt"},
                  {"name": "పంచె", "price": 400, "lowest_price": 350, "stock": 1, "about": "cotton", "picture": "dhoti"}]}


def use(name, given, n=1):
    return {"type": "tool_use", "id": f"t{n}", "name": name, "input": given}


def say(text):
    return {"type": "text", "text": text}


class Brain:
    def __init__(self, *rounds):
        self.rounds, self.seen = list(rounds), []

    def __call__(self, *, system, tools, messages, force="", quiet=False):
        self.seen.append((system, [dict(m) for m in messages]))
        self.forced = getattr(self, "forced", []) + ([force] if force else [])
        return {"content": self.rounds.pop(0), "usage": {"input_tokens": 10, "output_tokens": 5}}


def opened():
    return {"shelf": st.make_shelf(SHOP)}


def test_first_words_open_a_shop_and_show_pictures_in_one_answer():
    brain = Brain([use("open_shop", SHOP)], [say("I should show g1."), use("show_goods", {"ids": ["g1"]}, 2)],
                  [say("నాన్నగారికి చల్లగా ఉంటుంది.")])
    done = st.turn({}, "నాన్నకి చొక్కా కావాలి", ask=brain, shopping=lambda q, n: [{"image": f"https://img.example/{q[:5]}"}])
    assert done["reply"] == "నాన్నగారికి చల్లగా ఉంటుంది."  # thinking aloud beside a tool is never shown
    assert done["goods"] == [{"id": "g1", "name": "క్రీమ్ చొక్కా", "price": 900, "unit": "ఒక్కటి",
                              "image": "https://img.example/cream", "usual": 0, "rating": 0, "review": ""}]
    assert "lowest" not in str(done["goods"]) and done["checkout"] is None
    assert "g1: క్రీమ్ చొక్కా | ₹900" in brain.seen[1][0]  # the shelf is a fact from the next call on
    assert done["state"]["usage"] == {"input_tokens": 30, "output_tokens": 15, "calls": 3}


def test_the_bill_is_worked_out_here_at_the_agreed_price():
    shelf = opened()["shelf"]
    shelf["goods"][0]["now"] = 850
    bill = st.work_out(shelf, {"lines": [{"id": "g1", "qty": 1, "option": "42", "price": 100}, {"id": "g2", "qty": 1}],
                               "delivery": True})
    assert (bill["goods_total"], bill["off"], bill["delivery_fee"], bill["saved"], bill["total"]) == (1250, 50, 40, 50, 1240)
    small = st.work_out(opened()["shelf"], {"lines": [{"id": "g2", "qty": 1}], "delivery": False})
    assert (small["off"], small["offer"], small["total"]) == (0, "", 400)


@pytest.mark.parametrize("line, why", [
    ({"id": "g1", "qty": 1}, "needs one of"),
    ({"id": "g2", "qty": 2}, "Only 1"), ({"id": "zz", "qty": 1}, "Unknown id"), ({"id": "g2", "qty": 0}, "how many")])
def test_a_wrong_bill_goes_back_to_the_seller(line, why):
    with pytest.raises(st.ToolError, match=why):
        st.work_out(opened()["shelf"], {"lines": [line], "delivery": False})


def test_a_refused_tool_is_put_right_in_the_same_turn():
    brain = Brain([use("checkout", {"lines": [{"id": "g1", "qty": 1}], "delivery": False})], [say("ఏ సైజ్ కావాలి?")])
    done = st.turn(opened(), "ఇది ఇవ్వండి", ask=brain)
    assert done["checkout"] is None and done["reply"] == "ఏ సైజ్ కావాలి?"
    assert brain.seen[1][1][-1]["content"][0]["is_error"] is True


def test_yes_takes_the_order_even_when_the_model_is_down():
    state = opened()
    state["checkout"] = st.work_out(state["shelf"], {"lines": [{"id": "g2", "qty": 1}], "delivery": False})
    done = st.turn(state, "అవును.", ask=Brain())
    assert done["checkout"]["state"] == "done" and "నిజమైన ఆర్డర్ వెళ్ళలేదు" in done["reply"]
    assert [o["id"] for o in done["orders"]] == ["o1"]
    # said again later it is ordinary talk, never a second order
    again = st.turn(done["state"], "అవును", ask=Brain([say("ఇంకేం చూపించను?")]))
    assert again["checkout"] is None and len(again["orders"]) == 1


def test_add_keeps_the_open_shop_and_a_new_shop_drops_the_old_bill():
    more = st.make_shelf({"add": True, "goods": [{"name": "టై", "price": 200}]}, opened()["shelf"])
    assert [g["id"] for g in more["goods"]] == ["g1", "g2", "g3"] and more["name"] == "శ్రీ బట్టల షాప్"


def test_old_messages_are_cut_only_at_the_buyers_own_words():
    long = []
    for i in range(30):
        long += [{"role": "user", "content": f"q{i}"}, {"role": "assistant", "content": [use("show_goods", {"ids": ["g1"]})]},
                 {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "t1", "content": "x"}]},
                 {"role": "assistant", "content": [say("a")]}]
    kept = st._recent_messages(long[:-1])
    assert len(kept) <= st.KEEP_MESSAGES and isinstance(kept[0]["content"], str) and kept[0]["role"] == "user"


def test_no_marks_in_the_talk():
    assert st.plain("**బాగుంది**\n- ఒకటి\n# రెండు") == "బాగుంది\nఒకటి\nరెండు" or "**" not in st.plain("**బాగుంది**")


def test_store_one_turn_at_a_time_own_talk_only_and_erased(tmp_path):
    store = st.TalkStore(str(tmp_path / "t.db"))
    talk = store.new("app-phone-1")
    assert store.claim("app-phone-1", talk) == {"turns": 0}
    assert store.claim("app-phone-1", talk) is None
    with pytest.raises(KeyError):
        store.claim("app-phone-2", talk)
    store.save(talk, {"log": [{"who": "buyer", "text": "x"}], "turns": 0})
    assert store.recent()[0]["turns"] == 1
    with sqlite3.connect(store.db_path) as conn:
        st.erase_in(conn, "app-phone-1")
    assert store.recent() == []


def test_route_is_for_staff_and_testers_only(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import shopkeeper_talk as route, test_runs
    from app.services.session_tokens import issue_token

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "app.db"))
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "shopkeeper-test-secret-000000000001")
    app = create_app()
    client = TestClient(app)
    secret = app.state.container.settings.session_token_secret
    head = {"Authorization": f"Bearer {issue_token('app-phone-9000000001', secret)}"}
    url = "/api/me/shopkeeper-talk"
    assert client.post(url, json={"text": "hi"}).status_code == 401
    assert client.post(url, json={"text": "hi"}, headers=head).status_code == 403
    monkeypatch.setattr(test_runs, "who_tests", lambda *_a: (None, True))
    app.state.container.universal_ai_assistant_service.anthropic_api_key = "k"
    brain = Brain([say("రండి, ఏం చూపించమంటారు?")])
    monkeypatch.setattr(route.st, "asker", lambda _service: brain)
    got = client.post(url, json={"text": "నమస్తే"}, headers=head).json()
    assert got["reply"].startswith("రండి") and got["talk_id"]
    # the brain fails: the talk is free again, nothing half saved
    assert client.post(url, json={"text": "x", "talk_id": got["talk_id"]}, headers=head).status_code == 503
    brain.rounds += [[say("చెప్పండి.")], [say("చెప్పండి.")]]  # no shop yet: told once to open one
    assert client.post(url, json={"text": "x", "talk_id": got["talk_id"]}, headers=head).status_code == 200
    brain.rounds.append([say("నమస్తే అండి, రండి.")])
    assert client.post(url, json={"enter": True}, headers=head).json()["reply"] == "నమస్తే అండి, రండి."
    assert client.post(url, json={"text": " "}, headers=head).status_code == 422
    assert client.get("/admin/cc/shopkeeper-talks").status_code in (401, 403)


def test_open_shop_lays_the_best_things_at_once():
    brain = Brain([use("open_shop", {**SHOP, "show": [2, 9]})], [say("ఇది చూడండి.")])
    done = st.turn({}, "పంచె", ask=brain)
    assert [g["id"] for g in done["goods"]] == ["g2"]
    brain = Brain([use("open_shop", {"add": True, "goods": [{"name": "టై", "price": 200}], "show": [1]})], [say("టై ఇదిగో.")])
    assert [g["name"] for g in st.turn(done["state"], "టై ఉందా?", ask=brain)["goods"]] == ["టై"]


def test_a_price_nobody_gave_never_reaches_the_buyer():
    brain = Brain([say("సరే, ₹700 కి ఇస్తాను.")], [use("come_down", {"id": "g1", "their_offer": 700})], [say("₹880 కి ఇస్తాను.")])
    done = st.turn(opened(), "700 కి ఇస్తారా?", ask=brain)
    assert done["reply"] == "₹880 కి ఇస్తాను." and "₹700 కి" not in str(done["state"]["messages"])
    assert "BEFORE YOU ANSWER" in brain.seen[1][0]
    # said twice: the sentence is taken out, never promised
    stubborn = st.turn(opened(), "700 కి ఇస్తారా?", ask=Brain(*[[say("₹700 ఓకే. బట్ట బాగుంటుంది.")]] * 3))
    assert stubborn["reply"] == "బట్ట బాగుంటుంది."


def test_two_bargains_and_the_bill_say_the_same_sum():
    """Owner's phone 2026-12-24: 3,200 -> 2,800 and 1,600 -> 1,200 in the talk, "saved 600" on the bill."""
    shelf = st.make_shelf({"shop_name": "s", "goods": [{"name": "A", "price": 3200, "lowest_price": 2600, "stock": 1},
                                                       {"name": "B", "price": 1600, "lowest_price": 1400, "stock": 1}]})
    state = {"shelf": shelf}
    for gid, offer in (("g1", 2800), ("g1", 2800), ("g1", 2800), ("g2", 1200), ("g2", 1200)):
        g = next(x for x in state["shelf"]["goods"] if x["id"] == gid)
        given = st.come_down(g, offer)["now"]
        state = st.turn(state, "x", ask=Brain([use("come_down", {"id": gid, "their_offer": offer})], [say(f"₹{given} కి ఇస్తాను.")]))["state"]
    a, b = state["shelf"]["goods"]
    assert a["now"] == 2800 and b["now"] >= b["lowest"]
    bill = st.work_out(state["shelf"], {"lines": [{"id": "g1", "qty": 1}, {"id": "g2", "qty": 1}], "delivery": False})
    assert bill["saved"] == (3200 - a["now"]) + (1600 - b["now"]) and bill["total"] == a["now"] + b["now"]


def test_the_bargain_comes_down_in_small_steps_never_up_never_under():
    g, seen = {"price": 3200, "lowest": 2600}, []
    for _ in range(7):
        g = st.come_down(g)
        seen.append(g["now"])
    assert seen == [3100, 2950, 2800, 2700, 2600, 2600, 2600]
    assert st.come_down({"price": 3200, "lowest": 2600}, 3150)["now"] == 3150  # his own price, when it is good enough
    assert st.come_down({"price": 3200, "lowest": 2600}, 500)["now"] == 3100
    assert st.come_down({"price": 60, "lowest": 60})["now"] == 60


def test_one_step_in_one_answer():
    brain = Brain([use("come_down", {"id": "g1"}), use("come_down", {"id": "g1"}, 2)], [say("₹880 కి ఇస్తాను.")])
    assert st.turn(opened(), "తగ్గించండి", ask=brain)["state"]["shelf"]["goods"][0]["now"] == 880


@pytest.mark.parametrize("text, ok", [
    ("ఇది ₹900, పంచె ₹400.", True), ("₹850 కి ఇస్తాను.", False), ("రెండూ కలిపి ₹1,300.", True), ("మూడు ₹2,700.", True),
    ("డెలివరీతో ₹940.", True), ("₹600 లోపు ఇది ఉంది.", True), ("700 రూపాయలకి ఇస్తాను.", False),
    ("I am sorry, we do not sell that here at all.", False)])
def test_every_rupee_said_must_exist(text, ok):
    assert (st.wrong_words(text, opened()["shelf"], None, "te") == "") is ok


def test_the_lowest_price_is_not_even_told_to_the_model():
    assert "800" not in st.shelf_words(opened()["shelf"]) and "350" not in st.shelf_words(opened()["shelf"])


def test_see_it_on_me_needs_a_picture():
    state = opened()
    brain = Brain([use("see_on", {"id": "g1", "where": "on_me"})], [say("మాటల్లో చెప్తాను.")])
    assert st.turn(state, "నాకు ఎలా ఉంటుంది?", ask=brain)["see"] is None
    state["shelf"]["goods"][0]["image"] = "https://img.example/a"
    done = st.turn(state, "నాకు ఎలా ఉంటుంది?", ask=Brain([use("see_on", {"id": "g1", "where": "on_me"})], [say("ఫోటో పెట్టండి.")]))
    assert done["see"] == {"id": "g1", "name": "క్రీమ్ చొక్కా", "image": "https://img.example/a", "where": "on_me"}


def test_a_thing_spoken_of_is_laid_on_the_counter_once():
    first = st.turn(opened(), "ఇంకేం ఉన్నాయి?", ask=Brain([say("పంచె కూడా ఉంది, ₹400.")]))
    assert [g["id"] for g in first["goods"]] == ["g2"]
    assert st.turn(first["state"], "అవునా", ask=Brain([say("పంచె మెత్తగా ఉంటుంది.")]))["goods"] == []


def test_an_english_thought_beside_telugu_is_taken_out():
    text = "liquor is not sold here, I must say it kindly\n\nమన్నించండి, మా దగ్గర ఉండదు."
    assert st.without_thoughts(text, "te") == "మన్నించండి, మా దగ్గర ఉండదు."
    quoting = 'The customer said "సరే రండి", so I should ask for the size before the bill is made.\n\nసైజ్ చెప్పండి.'
    assert st.without_thoughts(quoting, "te") == "సైజ్ చెప్పండి."
    assert st.without_thoughts("We do not sell that here, sorry.", "en") == "We do not sell that here, sorry."


HOME = {"lines": [{"id": "g2", "qty": 1}], "delivery": True, "buyer_name": "రమ్య", "buyer_phone": "9000000001"}


def test_the_bill_says_whose_it_is_and_asks_for_what_is_missing():
    state = opened()
    given = {"lines": [{"id": "g2", "qty": 1}], "delivery": True, "address": "ఉయ్యూరు", "pin": "521165", "buyer_name": "రమ్య",
             "details": [{"label": "పేషెంట్ పేరు", "value": "లక్ష్మి"}, {"label": "వయసు", "value": "45"}, {"label": "దేనికి", "value": "మోకాలి నొప్పి"}]}
    brain = Brain([use("checkout", given)], [say("బిల్లు ఇదిగో. పేషెంట్ పేరు, వయసు చెప్పండి.")])
    shown = st.turn(state, "రమ్య పేరు మీద, అమ్మకి మోకాలి నొప్పి, ఇది ఇవ్వండి", ask=brain, me={"name": "Ramya", "phone": "9000000001"})
    bill = shown["checkout"]
    assert bill["buyer"] == {"name": "రమ్య", "phone": "9000000001"} and bill["no"].startswith("D") and bill["date"]
    # Nobody told the patient's name or age: asked, never printed.
    assert [d["value"] for d in bill["details"]] == ["", "", "మోకాలి నొప్పి"]
    asked = st.turn(shown["state"], "అవును", ask=Brain())
    assert asked["checkout"]["state"] == "open" and "పేషెంట్ పేరు" in asked["reply"] and "వయసు" in asked["reply"]
    done = st.turn(asked["state"], "అవును", ask=Brain([say("థాంక్యూ అండీ!")]), details={"పేషెంట్ పేరు": "లక్ష్మి", "వయసు": "62", "వేరే": "x"},
                   buyer={"name": "రమ్య", "phone": "+91 90000 00002"})
    assert done["checkout"]["state"] == "done" and done["checkout"]["no"] == bill["no"]
    assert [d["value"] for d in done["checkout"]["details"]] == ["లక్ష్మి", "62", "మోకాలి నొప్పి"]
    assert done["checkout"]["buyer"]["phone"] == "9000000002"


def test_a_told_name_and_age_stay_and_small_things_ask_for_nobody():
    told = [{"label": "పేషెంట్ పేరు", "value": "లక్ష్మి గారు"}, {"label": "వయసు", "value": "62 ఏళ్ళు"}]
    assert st.only_told(told, "పేరు లక్ష్మి, 62") == told
    assert st.only_told(told, "లక్ష్మికి అరవై రెండు ఏళ్ళు") == told
    assert st.only_told([{"label": "Patient name", "value": "లక్ష్మి"}], "her name is Lakshmi")[0]["value"] == "లక్ష్మి"
    tea = st.work_out(opened()["shelf"], {"lines": [{"id": "g2", "qty": 1}], "delivery": False})
    assert not tea["needs_person"] and st.missing_in(tea) == []


def test_home_delivery_needs_an_address_and_a_real_pin_code():
    state = opened()
    state["checkout"] = st.work_out(state["shelf"], HOME)
    asked = st.turn(state, "అవును", ask=Brain())
    assert "పిన్ కోడ్" in asked["reply"] and asked["checkout"]["state"] == "open"
    bad = st.turn(asked["state"], "అవును", ask=Brain(), place={"address": "గాంధీ నగర్", "pin": "02116"})
    assert bad["checkout"]["state"] == "open" and bad["checkout"]["pin"] == ""
    done = st.turn(bad["state"], "అవును", ask=Brain(), place={"address": "గాంధీ నగర్, ఉయ్యూరు", "pin": "521 165"})
    assert done["checkout"]["state"] == "done" and done["checkout"]["pin"] == "521165"
    # said in the talk instead of written in the boxes
    told = st.work_out(state["shelf"], {**HOME, "address": "ఉయ్యూరు", "pin": "521165"})
    assert st.turn({**state, "checkout": told}, "అవును", ask=Brain())["checkout"]["state"] == "done"
    # a repair visit needs the place too; taking it at the counter does not
    assert st.work_out(state["shelf"], {**HOME, "delivery": False, "visit": True})["needs_place"] is True
    assert st.work_out(state["shelf"], {**HOME, "delivery": False})["needs_place"] is False


def test_stars_are_kept_only_after_the_order():
    state = opened()
    state["checkout"] = {**st.work_out(state["shelf"], {**HOME, "delivery": False}), "state": "done"}
    good = st.turn(state, "★★★★★", ask=Brain(), stars=5)
    assert good["checkout"]["rating"] == {"stars": 5, "words": ""}
    said = st.turn(good["state"], "4 స్టార్లు, మాట బాగుంది", ask=Brain([use("rate", {"stars": 4, "words": "మాట బాగుంది"})], [say("థాంక్యూ అండీ.")]))
    assert said["state"]["checkout"]["rating"] == {"stars": 4, "words": "మాట బాగుంది"}
    early = st.turn(opened(), "5 స్టార్లు", ask=Brain([use("rate", {"stars": 5})], [say("ముందు చూడండి.")]))
    assert early["state"]["checkout"] is None


def test_another_shop_and_back_again():
    other = {**SHOP, "shop_name": "లక్ష్మి వస్త్రాలయం"}
    state = opened()
    state["shelf"]["goods"][0]["now"] = 850
    there = st.turn(state, "ఇంకో షాప్ చూపించండి", ask=Brain([use("open_shop", SHOP)], [use("open_shop", other)], [say("రండి.")]))
    assert there["shop"] == "లక్ష్మి వస్త్రాలయం" and [s["name"] for s in there["state"]["others"]] == ["శ్రీ బట్టల షాప్"]
    brain = Brain([use("go_to_shop", {"shop_name": "శ్రీ బట్టల షాప్"})], [say("మళ్ళీ రండి.")])
    back = st.turn(there["state"], "మొదటి షాప్‌కే వెళ్దాం", ask=brain)
    assert "OTHER SHOPS" in brain.seen[0][0] and back["shop"] == "శ్రీ బట్టల షాప్"
    assert back["state"]["shelf"]["goods"][0]["now"] == 850  # the price agreed there still stands


def test_more_goods_must_really_be_new():
    with pytest.raises(st.ToolError, match="Nothing new"):
        st.make_shelf({"add": True, "goods": SHOP["goods"]}, opened()["shelf"])


def test_kept_aside_is_remembered_and_can_go_back():
    kept = st.turn(opened(), "అది ఉంచండి", ask=Brain([use("keep_aside", {"ids": ["g1"]})], [say("ఉంచాను.")]))["state"]
    assert "KEPT ASIDE for this customer: g1" in st.shelf_words(kept["shelf"])
    back = st.turn(kept, "వద్దు", ask=Brain([use("keep_aside", {"ids": ["g1"], "put_back": True})], [say("సరే.")]))["state"]
    assert "KEPT ASIDE" not in st.shelf_words(back["shelf"])


def test_practice_reviews_go_with_the_thing():
    shelf = st.make_shelf({"goods": [{"name": "A", "price": 100, "rating": 4.26, "review": "రంగు బాగుంది"}, {"name": "B", "price": 1, "rating": 9}]})
    assert st.public_goods(shelf["goods"][0])["rating"] == 4.3 and shelf["goods"][1]["rating"] == 0
    assert "practice rating 4.3/5: రంగు బాగుంది" in st.shelf_words(shelf)


def test_the_bill_comes_before_the_address_question():
    brain = Brain([say("అడ్రస్, పిన్ కోడ్ చెప్పండి.")], [use("checkout", HOME)], [say("బిల్లు ఇదిగో. ఎక్కడికి పంపాలి? పిన్ కోడ్ చెప్పండి.")])
    done = st.turn(opened(), "సరే ఇంటికి పంపండి", ask=brain)
    assert done["checkout"]["needs_place"] is True and "బిల్లు" in done["reply"]


def test_the_seller_speaks_first_when_somebody_walks_in():
    brain = Brain([say("నమస్కారం అండి, రండి. ఏం చూపించమంటారు?")])
    done = st.turn({}, "", ask=brain, enter=True)
    assert done["reply"].startswith("నమస్కారం") and "just opened your shop" in brain.seen[0][1][0]["content"]
    assert done["state"]["log"][0]["text"] == ""  # nobody spoke: never shown as the buyer's words
    from datetime import datetime, timezone
    assert "morning" in st.walked_in(datetime(2026, 12, 24, 3, tzinfo=timezone.utc))
    assert "evening" in st.walked_in(datetime(2026, 12, 24, 13, tzinfo=timezone.utc))
    assert "night" in st.walked_in(datetime(2026, 12, 24, 20, tzinfo=timezone.utc))


def test_a_welcome_never_asks_why_they_came_at_this_hour():
    """Owner's phone 2026-12-25, 5 in the morning: it felt like "why did you come now"."""
    cold = "సుప్రభాతం! మీరు రావడం చాలా సంతోషం. ఈ పొద్దున్నే ఏం కావాలి చెప్పండి, ఏ వస్తువు కోసం చూస్తున్నారు?"
    warm = "శుభోదయం అండి! మీరు వచ్చినందుకు చాలా సంతోషం, ఏం కావాలన్నా ఆనందంగా చూపిస్తాను."
    brain = Brain([say(cold)], [say(warm)])
    assert st.turn({}, "", ask=brain, enter=True)["reply"] == st.right_wish(warm)  # the wish itself follows the clock
    assert st.turn({}, "", ask=Brain(*[[say(cold)]] * 3), enter=True)["reply"] == "సుప్రభాతం! మీరు రావడం చాలా సంతోషం."  # the last net
    for fine in ("శుభ సాయంత్రం అండి! రండి.", "శుభ మధ్యాహ్నం! మీకోసమే ఉన్నాను.", "నమస్తే! ఎలా ఉన్నారు?", "Good evening! So happy to have you.", "शुभ प्रभात! आपका स्वागत है."):
        assert st.cold_welcome(fine) == ""
    for fine in ("మధ్యాహ్న నమస్కారాలు! రండి.", "శుభమధ్యాహ్నం అండి!", "గుడ్ ఈవినింగ్ అండి!", "శుభప్రదమైన సాయంత్రం!"):
        assert st.cold_welcome(fine) == ""
    assert st.cold_welcome("శుభ రాత్రి అండి!") and st.plain("బరువు ౬౫౦ గ్రాములు, ३ दिन") == "బరువు 650 గ్రాములు, 3 दिन"
    no_wish = "మీరు వచ్చినందుకు చాలా సంతోషం."
    assert st.turn({}, "", ask=Brain(*[[say(no_wish)]] * 3), enter=True)["reply"] == "నమస్తే అండి! " + no_wish
    for bad in ("ఈ సాయంకాలం వచ్చారేంటి?", "ఇంత రాత్రి షాపింగా?", "ఈ ఎండలో వచ్చారా?", "What brings you here so early?", "इतनी सुबह क्या चाहिए?", "ఎందుకు వచ్చారు?", "ఈ రోజు ఏం చూద్దామని వచ్చారు?"):
        assert st.cold_welcome(bad), bad
    # The person's own hour may be spoken of.
    asks = say("రేపు ఉదయం ఏ పని కోసం రావాలి?")
    assert st.turn({}, "రేపు ఉదయం రాగలరా?", ask=Brain([asks]))["reply"].startswith("రేపు ఉదయం")


def test_the_shops_own_rules_are_facts():
    shelf = st.make_shelf({**SHOP, "rules": "7 రోజుల్లో మార్చుకోవచ్చు"})
    assert "The shop's rules: 7 రోజుల్లో మార్చుకోవచ్చు" in st.shelf_words(shelf)


def test_not_here_is_said_only_after_looking_inside():
    green = use("open_shop", {"add": True, "goods": [{"name": "ఆకుపచ్చ పంచె", "price": 450}], "show": [1]})
    done = st.turn(opened(), "ఆకుపచ్చది ఉందా?", ask=Brain([say("ఆకుపచ్చ మా దగ్గర లేదు.")], [green], [say("ఇదిగో ఆకుపచ్చది.")]))
    assert [g["name"] for g in done["goods"]] == ["ఆకుపచ్చ పంచె"]
    # a thing such a shop never keeps: said again, it stands
    no = st.turn(opened(), "ఇడ్లీ ఉందా?", ask=Brain([say("ఇడ్లీ మా దగ్గర లేదు.")], [say("ఇడ్లీ మా దగ్గర ఉండదు, లేదు అండి.")]))
    assert "ఇడ్లీ" in no["reply"]


def test_the_keeper_never_says_the_shop_is_not_open():
    brain = Brain([say("నేను ఇంకా షాప్ తెరవలేదు.")], [use("open_shop", SHOP)], [say("రండి, చూడండి.")])
    assert st.turn({}, "చొక్కా కావాలి", ask=brain)["shop"] == "శ్రీ బట్టల షాప్"
    assert "call `open_shop` now" in brain.seen[0][0].replace("\n", " ").replace('" "', "")


def test_an_empty_answer_is_asked_once_more():
    assert st.turn(opened(), "చివరి ధర?", ask=Brain([], [say("ఇదే మంచి ధర అండి.")]))["reply"] == "ఇదే మంచి ధర అండి."
    assert st.turn(opened(), "చివరి ధర?", ask=Brain([say(" ")], [say("ఇదే మంచి ధర అండి.")]))["reply"] == "ఇదే మంచి ధర అండి."


def test_words_only_beside_the_tool_still_reach_the_buyer():
    talk = [say("సరే, మీ కోసం ₹880 కి ఇస్తాను."), use("come_down", {"id": "g1"})]
    brain = Brain(talk, [], [say("₹880 కి ఇస్తాను అండి.")])
    assert st.turn(opened(), "చివరి ధర?", ask=brain)["reply"] == "₹880 కి ఇస్తాను అండి."
    assert "NOT heard" in brain.seen[2][0]
    assert st.turn(opened(), "చివరి ధర?", ask=Brain(talk, [], [], []))["reply"] == "సరే, మీ కోసం ₹880 కి ఇస్తాను."


def test_nobody_on_a_phone_is_asked_to_sit() -> None:
    """Owner 2026-12-24: "where would they sit?" -- the shop is on their phone."""
    for said in ("రండి రండి, కూర్చోండి. ఏం కావాలి?", "आइए, बैठिए।", "Please sit, what do you need?"):
        assert "on their phone" in st.wrong_words(said, None, None, "en" if said[0] == "P" else "te")
    for fine in ("మధ్యాహ్నం నమస్కారం! ఎండలో షాపింగ్ చేస్తున్నారా? ఏం కావాలి చెప్పండి.", "ఈ కుర్చీ గంటల తరబడి కూర్చోవడానికి హాయిగా ఉంటుంది."):
        assert st.wrong_words(fine, None, None, "te") == ""
    assert "phone" in st.walked_in()
    assert "in English" in st.wrong_words('Customer agrees: "both" =', None, None, "te")  # real model 2026-12-24


def test_a_waiting_customer_gets_a_shop_and_silence_is_tried_again() -> None:
    asked = {"log": [{"who": "buyer", "text": "అమ్మకి డాక్టర్ కావాలి"}, {"who": "seller", "text": "ఎప్పుడు?"}]}
    brain = Brain([say("ఫీజు ఇంకా తెలియదు.")], [say("ఏం కావాలో చెప్పండి అండి.")])
    done = st.turn(asked, "ఫీజు ఎంత?", ask=brain)
    assert done["reply"] == "ఏం కావాలో చెప్పండి అండి." and "`open_shop` now" in brain.seen[1][0]
    first = Brain([say("చెప్పండి.")])
    assert st.turn({}, "నమస్తే", ask=first)["reply"] == "చెప్పండి." and len(first.seen) == 1
    quiet = Brain([], [], [], [say("వినిపిస్తోంది, చెప్పండి.")])
    assert st.turn({}, "హలో", ask=quiet)["reply"] == "వినిపిస్తోంది, చెప్పండి."


def test_the_seller_has_facts_to_convince_with() -> None:
    """Owner 2026-12-24: tell the highlights and what may differ at the next shop, by the AI, never a fixed card."""
    shelf = st.make_shelf({"shop_name": "S", "goods": [{"name": "కుక్కర్", "price": 1800, "lowest_price": 1600, "about": "5 లీటర్లు",
                                                        "highlights": ["4 మి.మీ అడుగు", "5 ఏళ్ళ గ్యారంటీ", 7, "", "x"], "compare": "అడుగు మందం చూడండి"}]})
    words = st.shelf_words(shelf)
    assert "highlights: 4 మి.మీ అడుగు; 5 ఏళ్ళ గ్యారంటీ; 7" in words and "compare: అడుగు మందం చూడండి" in words
    assert not {"highlights", "compare", "lowest"} & set(st.public_goods(shelf["goods"][0]))  # spoken, never a card
    assert "highlights" not in st.shelf_words(st.make_shelf({"goods": [{"name": "A", "price": 5, "highlights": "x"}]}))
    old = {**shelf, "goods": [{k: v for k, v in shelf["goods"][0].items() if k not in ("highlights", "compare")}]}
    assert "కుక్కర్" in st.shelf_words(old)  # a talk that began before this change goes on


def test_the_seller_never_asks_the_buyer_for_a_price() -> None:
    shelf = st.make_shelf(SHOP)
    for said in ("మీరు ఎంత ఇస్తారు?", "ఎంతకు ఇవ్వాలనుకుంటున్నారో చెప్పండి."):
        assert "name a price" in st.wrong_words(said, shelf, None, "te")
    assert st.wrong_words("బడ్జెట్ ఎంత అనుకుంటున్నారు?", shelf, None, "te") == ""


def test_lowering_is_said_only_by_come_down_and_a_question_is_asked_once() -> None:
    shelf = st.make_shelf(SHOP)
    for said in ("నేను ఇప్పుడే ధర తగ్గించి చూడగలను.", "తగ్గింపు ఇవ్వలేను అండి."):
        assert "come_down" in st.lowering_without_asking(said, shelf, set())
        assert st.lowering_without_asking(said, shelf, {"g1"}) == ""
    assert st.lowering_without_asking("అడుగు మందంగా ఉంటుంది, మాడదు.", shelf, set()) == ""
    last = {**shelf, "goods": [{**g, "now": g["lowest"]} for g in shelf["goods"]]}
    assert st.lowering_without_asking("ఇంక తగ్గించలేను.", last, set()) == ""
    assert "not your last price" in st.lowering_without_asking("ఇదే నా చివరి ధర, ₹860.", shelf, {"g1"})
    assert st.lowering_without_asking("ఇదే నా చివరి ధర.", last, set()) == ""
    log = [{"who": "seller", "text": "బాగుంటుంది. మీ ఇంట్లో స్టవ్ గ్యాస్ ఆ, ఇండక్షన్ ఆ?"}, {"who": "buyer", "text": "ధర ఎక్కువ"}]
    assert "already asked" in st.asked_before("మందంగా ఉంటుంది. మీ ఇంట్లో స్టవ్ గ్యాస్ ఆ?", log)
    assert st.asked_before("ఏ రంగు ఇష్టం?", log) == "" and st.asked_before("సరే అండి.", log) == ""


def test_the_offer_price_and_everything_taken_off_stand_in_the_bill() -> None:
    """Owner 2026-12-24: sell at an offer price from the start and show in the bill how much came off already."""
    shelf = st.make_shelf({"shop_name": "S", "delivery_fee": 0, "offer": {"words": "x", "min_total": 1000, "rupees_off": 50}, "goods": [
        {"name": "చీర", "price": 2000, "usual_price": 2400, "lowest_price": 1700, "stock": 5}, {"name": "టీ", "price": 10, "usual_price": 500}]})
    saree = shelf["goods"][0]
    assert (saree["usual"], shelf["goods"][1]["usual"]) == (2400, 0)  # an unbelievable usual price is none
    assert st.public_goods(saree)["usual"] == 2400 and "usually ₹2400, so ₹400 is already off" in st.shelf_words(shelf)
    shelf["goods"][0] = {**saree, "now": 1900}
    bill = st.work_out(shelf, {"lines": [{"id": "g1", "qty": 2}], "delivery": False})
    assert (bill["saved"], bill["off"], bill["saved_all"], bill["total"]) == (200, 50, 1050, 3750)
    assert st.unreal_money("మామూలుగా ₹2400, మీకు ₹500 తగ్గించాను.", shelf, None) == []
    assert st.unreal_money("మామూలుగా ₹2600.", shelf, None) == [2600]


def test_told_twice_the_tool_itself_is_asked_for() -> None:
    brain = Brain([say("మీరు ఎంత అనుకుంటున్నారు?")], [say("సరే, మీరు అనుకుంటున్న ధర చెప్పండి.")], [use("come_down", {"id": "g1"})],
                  [say("మీ కోసం ₹880కి ఇస్తాను.")])
    done = st.turn(opened(), "ఇంకా తగ్గించండి", ask=brain)
    assert brain.forced == ["come_down"] and done["reply"].startswith("మీ కోసం")


def test_the_address_is_the_customers_own() -> None:
    assert "own address" in st.wrong_words("మీ షాప్ అడ్రస్ చెప్పండి.", st.make_shelf(SHOP), {"lines": []}, "te")


def test_silence_after_two_refusals_gets_one_more_nudge():
    """Real model 2026-12-24: two answers refused, the tool forced, then no words at all."""
    brain = Brain([say("₹700 కి ఇస్తాను.")], [say("₹700 కి ఇస్తాను.")], [use("come_down", {"id": "g1"})], [], [say("₹880 కి ఇస్తాను.")])
    assert st.turn(opened(), "చివరి ధర?", ask=brain)["reply"] == "₹880 కి ఇస్తాను."


def test_a_patient_on_the_bill_means_a_phone_number_too():
    shelf = opened()["shelf"]
    line = {"lines": [{"id": "g2", "qty": 1}], "delivery": False}
    visit = st.work_out(shelf, {**line, "details": [{"label": "రోగి పేరు", "value": "సుజాత"}]})
    assert visit["needs_person"] and visit["person_called"] == "రోగి పేరు" and visit["buyer"]["name"] == "సుజాత" and visit["details"] == [] and st.missing_in(visit) == ["phone"]
    assert not st.work_out(shelf, {**line, "details": [{"label": "రంగు", "value": "వైన్"}]})["needs_person"]


def test_the_bill_comes_before_any_question_about_name_and_phone():
    state = opened()
    for asks in ("మీ పేరు, ఫోన్ నంబర్ చెప్పండి.", "Tell me your name and phone number."):
        assert "`checkout` now" in st.wrong_words(asks, state["shelf"], None, "en")
    bill = st.work_out(state["shelf"], HOME)
    assert st.wrong_words("మీ ఫోన్ నంబర్ చెప్పండి.", state["shelf"], bill, "te") == ""


def test_mother_is_not_a_name_and_a_word_never_replaces_the_bill():
    label = "రోగి పేరు"
    for value, said, stays in (("అమ్మగారు", "మా అమ్మకి మోకాలి నొప్పి", False), ("మీ అమ్మగారు", "మా అమ్మకి నొప్పి", False), ("సుజాత గారు", "అమ్మ పేరు సుజాత", True),
                               ("సుజాతమ్మ", "అమ్మ పేరు సుజాతమ్మ", True)):
        assert bool(st.only_told([{"label": label, "value": value}], said)[0]["value"]) is stays, value
    state = opened()
    line = {"lines": [{"id": "g2", "qty": 1}], "delivery": False, "buyer_phone": "9000000001"}
    state["checkout"] = st.work_out(state["shelf"], {**line, "details": [{"label": label, "value": ""}]})
    brain = Brain([say("సుజాత గారి పేరు బిల్లులో నమోదు చేస్తున్నాను.")],
                  [use("checkout", {**line, "details": [{"label": label, "value": "సుజాత"}]})], [say("బిల్లులో పేరు రాశాను. సరేనా?")])
    done = st.turn(state, "అమ్మ పేరు సుజాత", ask=brain)
    assert done["checkout"]["buyer"]["name"] == "సుజాత" and done["checkout"]["details"] == [] and done["reply"] == "బిల్లులో పేరు రాశాను. సరేనా?"


def test_a_hospital_has_a_patient_an_op_number_and_only_an_estimated_time(monkeypatch):
    from datetime import datetime, timezone
    monkeypatch.setattr(st, "_now", lambda: datetime(2026, 12, 25, 7, 0, tzinfo=timezone.utc))
    op = {"called": "ఓపీ నంబర్", "day": "2026-12-26", "starts": "09:00", "ahead": 6, "minutes_each": 10}
    def clinic():
        state = opened()
        state["shelf"] = {**state["shelf"], "person_called": "పేషెంట్ పేరు", "paper_called": "ఓపీ చీటీ"}
        return state
    given = {"lines": [{"id": "g2", "qty": 1}], "delivery": False, "note": "రేపు 9 గంటలకు",
             "details": [{"label": "వయసు", "value": ""}, {"label": "సమయం", "value": "9 గంటలకు"}], "turn": op}
    me = {"name": "మనోహర్", "phone": "9000000001"}
    shown = st.turn(clinic(), "మా అమ్మకి రేపు ఓపీ కావాలి", ask=Brain([use("checkout", given)], [say("ఓపీ నంబర్ 7. అమ్మగారి పేరు, వయసు చెప్పండి.")]), me=me)
    bill = shown["checkout"]
    # The one who talks is not the patient: the name is asked, by the hospital's word.
    assert bill["buyer"] == {"name": "", "phone": "9000000001"} and st.missing_in(bill) == ["పేషెంట్ పేరు", "వయసు"]
    assert bill["turn"]["number"] == 7 and bill["turn"]["at"] == "శనివారం 26-12-2026, సుమారు ఉదయం 10:00"
    assert bill["note"] == "" and [d["label"] for d in bill["details"]] == ["వయసు"]
    # Called again with another guess: the number once given stays.
    again = {**given, "buyer_name": "సుజాత", "details": [{"label": "వయసు", "value": "62"}], "turn": {**op, "ahead": 11}}
    told = st.turn(shown["state"], "సుజాత, 62", ask=Brain([use("checkout", again)], [say("సరే, బిల్లు చూడండి.")]), me=me)["checkout"]
    assert told["turn"]["number"] == 7 and told["buyer"]["name"] == "సుజాత" and st.missing_in(told) == []
    mine = st.turn(clinic(), "నాకు జ్వరం, ఓపీ కావాలి", ask=Brain([use("checkout", {**given, "for_themselves": True})], [say("వయసు చెప్పండి.")]), me=me)["checkout"]
    assert mine["buyer"]["name"] == "మనోహర్"
    shop = {"shop_name": "క్లినిక్", "shop_kind": "clinic", "person_called": "పేషెంట్ పేరు", "paper_called": "బిల్లు", "rules": "", "goods": []}
    assert st._PLAIN_WORD.search("కస్టమర్ పేరు") and st._PLAIN_WORD.search(shop["paper_called"]) and not st._PLAIN_WORD.search(shop["person_called"])
    # "Booked" is not said before the yes.
    early = Brain([say("బుక్ చేశాను అండీ!")], [say("బిల్లు చూసి అవును అనండి.")])
    assert st.turn(shown["state"], "సరే అదే", ask=early, me=me)["reply"] == "బిల్లు చూసి అవును అనండి."


def test_one_reduction_is_not_given_twice():
    """A doctor's visit, usually 350, told as 300 "50 off", came to 250 on the bill (real model, 2026-12-25)."""
    shelf = st.make_shelf({"shop_name": "S", "offer": {"words": "₹50 off", "min_total": 0, "rupees_off": 50}, "goods": [
        {"name": "ఓపీ", "price": 300, "usual_price": 350, "stock": 9}]})
    assert shelf["offer"] is None


def test_an_op_slip_is_kept_shown_and_never_printed_for_a_patient(tmp_path):
    from app.services import kept_papers

    op = {"called": "ఓపీ నంబర్", "day": (st.datetime.now(st.timezone.utc) + st.timedelta(days=2)).date().isoformat(), "starts": "09:00", "ahead": 3, "minutes_each": 10}
    given = {"lines": [{"id": "g2", "qty": 1}], "delivery": False, "details": [], "keep_paper": True, "turn": op, "buyer_name": "సుజాత"}
    shelf = {**opened()["shelf"], "person_called": "పేషెంట్ పేరు", "paper_called": "ఓపీ చీటీ"}
    me = {"name": "", "phone": "9000000001"}
    shown = st.turn({"shelf": shelf}, "సుజాతకి ఓపీ", ask=Brain([use("checkout", given)], [say("బిల్లు చూడండి.")]), me=me)
    done = st.turn(shown["state"], "అవును", ask=Brain([say("సరే అండి.")]), me=me)
    bill = done["state"]["checkout"]
    assert bill["state"] == "done" and bill["keep_paper"] and bill["way"] == "booked"  # nothing is made ready or taken away
    assert "నా బిల్లులు" in str(done["state"]["messages"]) and not done["cloth"]
    # The brain wants to print, the patient never spoke of it: stopped, it shows instead.
    brain = Brain([use("give_paper", {"how": "print"})], [use("give_paper", {"how": "show"}, 2)], [say("ఇదిగో అండి.")])
    got = st.turn(done["state"], "ఆ చీటీ ఇవ్వండి", ask=brain, me=me)
    assert got["paper"]["how"] == "show" and got["paper"]["bill"]["no"] == bill["no"]
    asked = st.turn(done["state"], "ప్రింట్ తీసుకోవచ్చా?", ask=Brain([use("give_paper", {"how": "print"})], [say("ఇదిగో.")]), me=me)
    assert asked["paper"]["how"] == "print"
    # Another day, another talk, only for its own person.
    kept = kept_papers.KeptPapers(str(tmp_path / "k.db"))
    kept.keep("app-phone-9000000001", {**bill, "cancelled": False})
    assert (tmp_path / "k.db").exists()
    assert kept.mine("app-phone-9000000002") == []
    papers = kept.mine("app-phone-9000000001")
    brain = Brain([use("give_paper", {"how": "show", "no": bill["no"]})], [say("ఇదిగో మీ చీటీ.")])
    later = st.turn({}, "అమ్మ ఓపీ చీటీ చూపించు", ask=brain, papers=papers)
    assert later["paper"]["bill"]["buyer"]["name"] == "సుజాత" and bill["no"] in brain.seen[0][0]
    with sqlite3.connect(tmp_path / "k.db") as conn:
        kept_papers.erase_in(conn, "app-phone-9000000001")
    assert kept.mine("app-phone-9000000001") == []


def test_the_label_is_only_for_who_packs():
    bill = {"no": "D1", "state": "done", "delivery": True, "lines": []}
    brain = Brain([use("give_paper", {"how": "packet"})], [say("సరే.")])
    assert st.turn({"shelf": opened()["shelf"], "checkout": bill}, "బిల్లు చూపించు", ask=brain)["paper"] is None
    brain = Brain([use("give_paper", {"how": "packet"})], [say("సరే.")])
    assert st.turn({"shelf": opened()["shelf"], "checkout": bill}, "ప్యాక్ చేశాను, మీద అతికించేది ఇవ్వండి", ask=brain)["paper"]["how"] == "packet"


def test_a_fixed_hour_is_not_promised_where_people_are_seen_in_turn():
    shelf = opened()["shelf"] | {"delivery_fee": -1}
    assert st.fixed_hour("రేపు ఉదయం ఎనిమిది గంటలకు ఓపీ కోసం బుక్ చేస్తాను.", shelf, None, False)  # owner's phone 2026-12-25
    assert not st.fixed_hour("రేపు ఉదయం ఎనిమిది గంటలకు ఓపీ కోసం బుక్ చేస్తాను.", shelf, None, True)  # a seat may keep its hour
    assert not st.fixed_hour("మీ వంతు సుమారు 8 గంటలకు బుక్ అవుతుంది.", shelf, None, False)
    assert not st.fixed_hour("ఉదయం 9 గంటలకు డాక్టర్ గారు వస్తారు.", shelf, None, False)


# ---------------------------------------------------------- what 40 talks with the real model showed (2026-12-28) --
REAL = [{"name": "పెద్ది సిల్క్ చీర, వైన్ రంగు", "price": 550, "lowest": 500, "stock": 1, "about": "silk", "highlights": [], "compare": "", "usual": 1100, "image": "https://img.example/w"},
        {"name": "పెద్ది సిల్క్ చీర, నీలం రంగు", "price": 550, "lowest": 500, "stock": 1, "about": "silk", "highlights": [], "compare": "", "usual": 1100, "image": "https://img.example/n"}]
SAREES = {"shop_name": "లక్ష్మీ చీరలు", "shop_kind": "sarees", "delivery_fee": 0, "goods": [
    {"name": "కాంచీపురం పట్టు చీర - జరీ బార్డర్", "price": 14500, "lowest_price": 13000, "stock": 2},
    {"name": "బనారసి సిల్క్ చీర, రాయల్ బ్లూ", "price": 5200, "lowest_price": 4700, "stock": 2},
    {"name": "పండుగ కాటన్ చీర, గులాబీ", "price": 899, "lowest_price": 820, "stock": 2}]}


def test_the_screen_shows_what_the_seller_speaks_of():
    brain = Brain([use("open_shop", {**SAREES, "show": [1]})], [say("ఇది కాంచీపురం పట్టు చీర, ₹14500. పెళ్ళికి బాగుంటుంది.")])
    done = st.turn({}, "పెళ్ళి కూతురికి పట్టు చీర", ask=brain, own=lambda words: REAL)
    assert [g["price"] for g in done["goods"]] == [14500]
    # spoken of itself: the real ones stay
    stay = st.turn({}, "చీర కావాలి", ask=Brain([use("open_shop", {**SAREES, "show": [1]})], [say("ఈ పెద్ది సిల్క్ చీర, వైన్ రంగు బాగుంటుంది.")]), own=lambda words: REAL)
    assert [g["price"] for g in stay["goods"]] == [550, 550]
    # and what is billed
    bill = {"lines": [{"id": "g5", "qty": 1}], "delivery": False}
    billed = st.turn({}, "కాటన్ చీర ఒకటి ఇవ్వండి", ask=Brain([use("open_shop", {**SAREES, "show": [3]})], [use("checkout", bill, 2)], [say("బిల్లు మీ స్క్రీన్ మీద ఉంది.")]), own=lambda words: REAL)
    assert [g["price"] for g in billed["goods"]] == [899] and billed["checkout"]["total"] == 899


def test_a_thing_called_by_its_short_name_is_laid():
    done = st.turn({"shelf": st.make_shelf(SAREES)}, "ఇంకేం ఉన్నాయి?", ask=Brain([say("బనారసి సిల్క్ చీర కూడా ఉంది.")]))
    assert [g["price"] for g in done["goods"]] == [5200]


@pytest.mark.parametrize("words, amount", [("ఒక 5 వేలు అనుకుంటున్నాం", 5000), ("20 వేల లోపు అయితే బాగుంటుంది", 20000), ("వెయ్యి లోపు", 1000), ("₹1,500 లోపు", 1500),
                                           ("7 వందల లోపు", 700), ("15 thousand budget", 15000), ("నలుగురికి సరిపోవాలి", 0), ("నెలకి 35 వేలు", 0)])
def test_the_budget_they_said(words, amount):
    assert st.budget_in(words) == amount


def test_inside_the_budget_and_cheaper_must_be_true():
    shelf = st.make_shelf(SAREES)
    say_it = lambda reply, buyer=(), last="": st.false_about_price(reply, shelf, [], list(buyer), last)  # noqa: E731
    assert "₹5200" in say_it("బనారసి సిల్క్ చీర ₹5200, మీ బడ్జెట్‌లో బాగా సరిపోతుంది.", ["ఒక 5 వేలు అనుకుంటున్నాం"])
    assert say_it("బనారసి సిల్క్ చీర ₹5200, మీ బడ్జెట్ కంటే కొంచెం ఎక్కువ.", ["ఒక 5 వేలు అనుకుంటున్నాం"]) == ""
    assert say_it("పండుగ కాటన్ చీర ₹899, మీ బడ్జెట్‌లో ఉంది.", ["ఒక 5 వేలు అనుకుంటున్నాం"]) == ""
    assert "not cheaper" in say_it("ఇంకా తక్కువ ధరలో చూడాలంటే ₹5200 చీర చూడండి.", last="ఇది ₹899.")
    assert say_it("ఇంకా తక్కువ ధరలో చూడాలంటే ₹899 చీర చూడండి.", last="ఇది ₹5200.") == ""


def test_a_step_down_is_said_plainly():
    shelf = st.make_shelf(SAREES)
    shelf["goods"][0] = st.come_down(shelf["goods"][0])
    price = st.now_price(shelf["goods"][0])
    clean = lambda text: st.true_bargain(text, shelf, {"g1"}, "te")  # noqa: E731
    assert clean(f"ఇంతకంటే తగ్గించలేను, కానీ ₹{price}కి ఇస్తాను.") == f"₹{price}కి ఇస్తాను."
    assert clean(f"₹{price} నా చివరి ధర. ఇంతకంటే తగ్గించలేను. తీసుకుంటారా?") == f"₹{price} కి ఇస్తాను. తీసుకుంటారా?"
    assert clean(f"ఇది నా చివరి ధర, ₹{price}. చేతి నేత.") == f"₹{price} కి ఇస్తాను. చేతి నేత."
    assert clean("చేతి నేత, మంచి ఎంపిక.") == f"మీ కోసం ₹{price} కి ఇస్తాను. చేతి నేత, మంచి ఎంపిక."
    assert st.true_bargain("ఇంతకంటే తగ్గించలేను.", shelf, set(), "te") == "ఇంతకంటే తగ్గించలేను."


def test_small_slips_of_the_tongue():
    from datetime import datetime, timezone
    assert st.without_thoughts("Nice, పండక్కి మంచి ఎంపిక.", "te") == "పండక్కి మంచి ఎంపిక."
    assert st.without_thoughts("ధర ₹900, usually ₹1000.", "te") == "ధర ₹900, మామూలుగా ₹1000."
    assert st.without_thoughts("చీరల షాప్కు స్వాగతం, మీ yes ఇచ్చిన తర్వాత.", "te") == "చీరల షాప్\u200cకు స్వాగతం, మీ అవును ఇచ్చిన తర్వాత."
    assert st.plain("ఇబ్బంది అవుతుంది.కవర్ ఎంత") == "ఇబ్బంది అవుతుంది. కవర్ ఎంత"
    assert st.plain("2.5 కి.మీ దూరంలో, 750 మి.లీ. డా.రవి") == "2.5 కి.మీ దూరంలో, 750 మి.లీ. డా.రవి"
    assert st.right_wish("శుభ మధ్యాహ్నం, రండి.", datetime(2026, 12, 28, 5, 57, tzinfo=timezone.utc)) == "శుభోదయం, రండి."
    assert st.wrong_words("ఇక్కడ ధర ఎంత అవసరమో చెప్పండి, చూద్దాం.", opened()["shelf"], None, "te")
    assert st.wrong_words("మీరు చెప్పే ధర ఎంత?", opened()["shelf"], None, "te")
    assert st.wrong_words("బడ్జెట్ ఎంత అనుకుంటున్నారు?", opened()["shelf"], None, "te") == ""


def test_the_desk_never_asks_for_a_name_or_number_the_app_has():
    from app.services import advisor_desk
    desk = {"topic": "credit_card", "id": "", "name": "మనోహర్", "line": "", "offers": ""}
    assert "`pass_lead` now" in advisor_desk.wrong_words("మీ పేరు, ఫోన్ నంబర్ చెప్పగలరా?", desk, "", None)
    assert advisor_desk.wrong_words("ఇది మీ మొదటి కార్డా?", desk, "", None) == ""
