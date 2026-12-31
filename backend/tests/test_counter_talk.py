"""One AI seller for a REAL shop behind the customer's phone and the desk phone (owner 2026-12-26)."""
import json
import uuid

import pytest

from app.services import counter_talk as ct
from app.services import platform_settings
from app.services.pos_bargain import PosBargain
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER, BUYER, STRANGER = "app-phone-9400000801", "app-phone-9400000803", "app-phone-9400000809"
ME = {"name": "Ravi", "phone": "9400000803"}


def use(name, given):
    return {"type": "tool_use", "id": f"t{uuid.uuid4().hex[:6]}", "name": name, "input": given}


def say(text):
    return {"type": "text", "text": text}


class Brain:
    def __init__(self, *rounds):
        self.rounds, self.systems = list(rounds), []

    def __call__(self, *, system, tools, messages, force="", quiet=False, keep=True):
        self.systems.append(system)
        self.tools, self.messages = [t["name"] for t in tools], messages
        return {"content": self.rounds.pop(0), "usage": {"input_tokens": 1}}


class Talk:
    """A customer in the shop: keeps the state between turns as the route does."""

    def __init__(self, env, door="phone", user=BUYER, code="", bargain=None):
        self.desk, self.biz = env["desk"], env["biz"]
        self.door, self.user, self.code, self.bargain, self.state, self.id = door, user, code or self.biz, bargain, {}, uuid.uuid4().hex

    def __call__(self, words="", *rounds, **more):
        self.brain = Brain(*rounds)
        shop = ct.shop_now(self.desk, self.user, door=self.door, code=self.code, business_id=self.biz, photo=lambda b, p: f"https://x/{p}")
        out = ct.turn(self.state, words, ask=self.brain, desk=self.desk, shop=shop, user=self.user, talk=self.id, me=ME, bargain=self.bargain, **more)
        if not out["quiet"]:
            self.state = json.loads(json.dumps(out["state"], ensure_ascii=False))
        return out


@pytest.fixture()
def env(tmp_path):
    saved = (platform_settings._SOURCE, platform_settings._SOURCE_KEY)
    platform_settings.set_source(lambda: [])
    platform_settings.invalidate()
    pushes = []
    store = PosStore(str(tmp_path / "c.db"))
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda u, t, b, r, k, *_a: pushes.append((u, t, r)), pay_to=lambda *a: [])
    biz = store.create_business(OWNER, {"name": "లక్ష్మి చికెన్", "state_code": "37"})["id"]
    items = {}
    for key, name, unit, price in (("chicken", "Chicken", "kg", 24000), ("egg", "Egg", "pcs", 700), ("tea", "Tea", "pcs", 1250)):
        items[key] = store.add_product(biz, OWNER, {"name": name, "unit": unit, "price_paise": price})["id"]
    yield {"desk": desk, "store": store, "biz": biz, "items": items, "pushes": pushes}
    platform_settings._SOURCE, platform_settings._SOURCE_KEY = saved
    platform_settings.invalidate()


def _orders(env):
    with env["store"]._connect() as conn:
        return [dict(r) for r in conn.execute("SELECT * FROM pos_desk_orders ORDER BY placed_at")]


CHICKEN, EGG = "i1", "i2"


def test_the_welcome_costs_nothing_and_knows_the_last_order(env):
    talk = Talk(env)
    out = talk(enter=True)
    assert "లక్ష్మి చికెన్" in out["reply"] and talk.brain.systems == []
    env["desk"].place(BUYER, env["biz"], {"client_txn_id": "before-1234", "items": [{"product_id": env["items"]["egg"], "qty": 6}]})
    assert "6 Egg" in Talk(env)(enter=True)["reply"]
    assert "6 Egg" not in Talk(env, door="desk", user=OWNER)(enter=True)["reply"], "a shared phone never tells who came before"


def test_nothing_goes_to_the_shop_before_the_yes_and_then_exactly_one_order(env):
    talk = Talk(env)
    out = talk("కిలో చికెన్, 6 గుడ్లు ఇవ్వండి", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN, "qty": 1}, {"id": EGG, "qty": 6}]})],
               [say("మొత్తం ₹282 అయింది అండి, సరేనా?")])
    bill = out["checkout"]
    assert bill["total"] == 282 and bill["state"] == "open" and "items" not in bill and _orders(env) == []
    before = json.loads(json.dumps(talk.state))
    out = talk("అవును")
    assert talk.brain.systems == [], "the yes never waits for the model"
    assert out["checkout"]["state"] == "done" and len(_orders(env)) == 1
    row = _orders(env)[0]
    assert row["customer_user"] == BUYER and row["customer_phone"] == "9400000803" and row["kind"] == "takeaway" and row["source"] == "shop_qr"
    assert any(p[0] == OWNER for p in env["pushes"]), "the shop hears it"
    assert out["orders"][0]["id"] == row["id"] and out["orders"][0]["news_in"] > 0
    talk.state = before  # the answer was lost on the way: the same yes again
    talk("అవును")
    assert len(_orders(env)) == 1


def test_half_a_kilo_and_a_hundred_rupees_worth(env):
    talk = Talk(env)
    out = talk("అర కిలో", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN, "qty": 0.5}]})], [say("సరేనా?")])
    assert out["checkout"]["total"] == 120
    out = talk("₹60 కి", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN, "rupees": 60}]})], [say("సరేనా?")])
    assert out["checkout"]["lines"][0]["qty"] == 0.25 and out["checkout"]["total"] == 60
    out = talk("₹50 కి గుడ్లు", [use("checkout", {"way": "pickup", "lines": [{"id": EGG, "rupees": 50}]})], [say("ఏడు గుడ్లు వస్తాయి అండి, ఇవ్వనా?")])
    assert out["checkout"] is None, "an egg is not cut"
    out = talk("రెండు టీ", [use("checkout", {"way": "pickup", "lines": [{"id": "i3", "qty": 3}]})], [say("సరేనా?")])
    assert out["checkout"]["total"] in (37.5, 38), "paise are not lost"


def test_a_price_nobody_gave_never_reaches_the_customer(env):
    talk = Talk(env)
    out = talk("ఎంత?", [say("మీకు ₹200కే ఇస్తాను.")], [say("మీకు ₹210కి ఇస్తాను.")], [say("చికెన్ కిలో ₹240. మీకు ₹200కి ఇస్తాను.")])
    assert "₹240" in out["reply"] and "200" not in out["reply"]


def test_ordered_is_never_said_before_the_yes(env):
    out = Talk(env)("కిలో ఇవ్వండి", [say("మీ ఆర్డర్ పెట్టాను అండి.")], [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN}]})], [say("బిల్లు చూసి అవును అనండి.")])
    assert out["reply"] == "బిల్లు చూసి అవును అనండి." and out["checkout"]["total"] == 240


def test_the_price_changed_while_they_thought(env):
    talk = Talk(env)
    talk("కిలో", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN}]})], [say("సరేనా?")])
    env["store"].update_product(env["biz"], OWNER, env["items"]["chicken"], {"price_paise": 26000})
    out = talk("అవును")
    assert out["checkout"]["total"] == 260 and out["checkout"]["state"] == "open" and "260" in out["reply"] and _orders(env) == []
    assert talk("అవును")["checkout"]["state"] == "done" and len(_orders(env)) == 1


def test_finished_meanwhile_nothing_goes(env):
    talk = Talk(env)
    talk("కిలో", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN}]})], [say("సరేనా?")])
    env["desk"].set_availability(env["biz"], OWNER, env["items"]["chicken"], False)
    out = talk("అవును")
    assert out["checkout"] is None and "Chicken" in out["reply"] and _orders(env) == [] and talk.state["checkout"] is None


def test_home_delivery_asks_the_place_then_goes(env):
    talk = Talk(env)
    out = talk("ఇంటికి కిలో పంపండి", [use("checkout", {"way": "delivery", "lines": [{"id": CHICKEN}]})], [say("అడ్రస్ చెప్పండి.")])
    assert out["checkout"]["needs_place"] is True and out["checkout"]["delivery_fee"] == 0 and out["checkout"]["delivery"] is False
    assert "పిన్" in talk("అవును")["reply"] and _orders(env) == []
    out = talk("అవును", place_={"address": "గాంధీ నగర్ 3వ వీధి, ఉయ్యూరు", "pin": "521165"})
    row = _orders(env)[0]
    assert out["checkout"]["state"] == "done" and row["kind"] == "delivery" and "521165" in row["address"]


def test_a_shop_that_does_not_deliver(env):
    env["desk"].set_order_rules(env["biz"], OWNER, {"no_delivery": True})
    out = Talk(env)("ఇంటికి పంపండి", [use("checkout", {"way": "delivery", "lines": [{"id": CHICKEN}]})], [say("మేము ఇంటికి పంపడం లేదండి, వచ్చి తీసుకుంటారా?")])
    assert out["checkout"] is None


def test_the_owners_rule_says_no_and_no_order_is_claimed(env):
    env["desk"].set_order_rules(env["biz"], OWNER, {"auto_accept": True, "min_order_paise": 50000})
    talk = Talk(env)
    talk("కిలో", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN}]})], [say("సరేనా?")])
    assert "₹500" in talk.brain.systems[0], "the seller knows the smallest order beforehand"
    out = talk("అవును")
    assert out["checkout"] is None and "వెళ్ళింది" not in out["reply"] and not talk.state.get("order")


def test_the_shops_real_steps_are_told_only_when_they_change(env):
    env["desk"].set_order_rules(env["biz"], OWNER, {"auto_accept": False})
    talk = Talk(env)
    talk("కిలో", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN}]})], [say("సరేనా?")])
    talk("అవును")
    assert talk(tick=True)["quiet"] is True
    env["desk"].confirm(env["biz"], OWNER, _orders(env)[0]["id"])
    out = talk(tick=True)
    assert out["quiet"] is False and out["reply"] and out["orders"][0]["steps"][1]["done"] is True and talk.brain.systems == []


def test_desk_phone_one_shared_phone_gives_a_token(env):
    talk = Talk(env, door="desk", user=OWNER)
    talk(enter=True)
    out = talk("ఒక టీ ఇక్కడే", [use("checkout", {"way": "here", "lines": [{"id": "i3", "qty": 2}]})], [say("సరేనా?")])
    assert out["checkout"]["needs_place"] is False and "offer_price" not in talk.brain.tools
    out = talk("అవును")
    row = _orders(env)[0]
    assert out["placed"]["id"] == row["id"] and row["source"] == "desk_phone" and "Eat here" in row["notes"] and row["customer_phone"] == ""
    assert "టోకెన్ 1" in out["reply"] and out["orders"] == []
    with pytest.raises(PosError):
        ct.shop_now(env["desk"], STRANGER, door="desk", business_id=env["biz"])


def test_bargaining_goes_by_the_owners_own_rule(env):
    bargains = PosBargain(env["store"], notify=lambda *a: None)
    bargains.say_rules(env["biz"], OWNER, "5% వరకు తగ్గించొచ్చు")

    class Mine:
        def offer(self, pid, qty, rupees):
            return bargains.offer(BUYER, env["biz"], {"product_id": pid, "qty": qty, "price_paise": rupees * 100})

        def take(self, bid):
            return bargains.answer_counter(BUYER, bid, True)

        def mine(self, bid):
            return bargains.mine_one(BUYER, bid)

        def give_back(self, order_id):
            bargains.give_back(BUYER, order_id)

    talk = Talk(env, bargain=Mine())
    talk("₹200 కి ఇస్తారా?", [use("offer_price", {"id": CHICKEN, "price": 200, "qty": 2})], [say("₹228 కి ఇవ్వగలను అండి.")])
    assert "228" in talk.state["log"][-1]["text"]
    out = talk("సరే రెండు కిలోలు", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN, "qty": 2}]})], [say("మొత్తం ₹456, సరేనా?")])
    assert out["checkout"]["total"] == 456 and out["checkout"]["saved"] == 24
    talk("అవును")
    assert json.loads(_orders(env)[0]["items_json"])[0]["price_paise"] == 22800
    # two kinds of pieces at the agreed price: nothing is lost; the shop's rule refuses the order: the price stays theirs
    env["desk"].set_order_rules(env["biz"], OWNER, {"auto_accept": True, "min_order_paise": 100000})
    talk = Talk(env, bargain=Mine())
    talk("₹230 కి మూడు కిలోలు?", [use("offer_price", {"id": CHICKEN, "price": 230, "qty": 5})], [say("సరే ₹230 కి ఇస్తాను.")])
    both = [{"id": CHICKEN, "qty": 1, "note": "small"}, {"id": CHICKEN, "qty": 2, "note": "big"}]
    out = talk("కిలో చిన్నవి, రెండు పెద్దవి", [use("checkout", {"way": "pickup", "lines": both})], [say("సరేనా?")])
    assert out["checkout"]["lines"][0]["qty"] == 3 and out["checkout"]["total"] == 690
    assert talk("అవును")["checkout"] is None
    out = talk("ఐదు కిలోలు", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN, "qty": 5}]})], [say("సరేనా?")])
    assert out["checkout"]["total"] == 1150
    # a price they did not say is never put to the shop in their name
    talk("ఇంకా తగ్గించండి", [use("offer_price", {"id": CHICKEN, "price": 150, "qty": 1})], [say("కిలో ₹240 అండి.")])
    assert "Do not name one" in json.dumps(talk.state["messages"])


def test_a_yes_after_no_or_after_another_question_orders_nothing(env):
    """Fresh review 2026-12-26: "no" -> "shall I show eggs too?" -> "yes" sent the order."""
    talk = Talk(env)
    talk("కిలో", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN}]})], [say("సరేనా?")])
    talk("కాదు, ఇప్పుడు వద్దు", [say("సరే అండి. గుడ్లు కూడా చూపించనా?")])
    talk("అవును", [use("show_goods", {"ids": [EGG]})], [say("ఇవిగో అండి.")])
    assert _orders(env) == []
    assert "AN EARLIER BILL" in talk.brain.systems[0]


def test_a_lost_answer_gives_the_same_order_again(env):
    for door, user in (("desk", OWNER), ("phone", BUYER)):
        talk = Talk(env, door=door, user=user)
        talk("ఒక టీ", [use("checkout", {"way": "pickup", "lines": [{"id": "i3", "qty": 2}]})], [say("సరేనా?")])
        first, second = talk("అవును"), talk("అవును")
        assert first["reply"] == second["reply"] and second["checkout"]["state"] == "done"
        if door == "desk":
            assert first["placed"]["id"] == second["placed"]["id"]
    assert len(_orders(env)) == 2


def test_the_desk_qr_asks_what_the_bill_said(env):
    from app.services import pos_collect_refs

    env["store"].update_product(env["biz"], OWNER, env["items"]["tea"], {"offer": {"kind": "bxgy", "buy": 1, "free": 1}})
    talk = Talk(env, door="desk", user=OWNER)
    told = talk("రెండు టీ", [use("checkout", {"way": "here", "lines": [{"id": "i3", "qty": 2}]})], [say("సరేనా?")])["checkout"]["total"]
    placed = talk("అవును")["placed"]
    with env["store"]._connect() as conn:
        amount, _label = pos_collect_refs._label_amount(conn, env["biz"], "desk", placed["id"], "")
    assert amount == placed["bill_paise"] == round(told * 100) < 2500


def test_after_closing_time_the_running_order_is_still_followed(env):
    env["desk"].set_order_rules(env["biz"], OWNER, {"auto_accept": False})
    talk = Talk(env)
    talk("కిలో", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN}]})], [say("సరేనా?")])
    talk("అవును")
    env["store"].set_status(env["biz"], OWNER, "paused")
    with pytest.raises(PosError):
        ct.shop_now(env["desk"], BUYER, door="phone", code=env["biz"])
    assert ct.shop_now(env["desk"], BUYER, door="phone", code=env["biz"], running=True)["name"]


def test_an_unknown_question_reaches_the_owner(env):
    talk = Talk(env)
    talk("ఈ చికెన్ ఎప్పుడు కోశారు?", [use("ask_shop", {"question": "Chicken ఎప్పుడు కోశారు?"})], [say("నాకు తెలియదండి, ఓనర్‌కి చెప్పాను.")])
    assert any(p[0] == OWNER and "profile?qa=1" in p[2] for p in env["pushes"])


def test_the_moving_part_stands_after_the_shelf(env):
    talk = Talk(env)
    talk("నమస్తే", [say("చెప్పండి.")])
    shelf, _, moment = talk.brain.systems[0].partition(ct.st.MOMENT)
    assert "i1: Chicken" in shelf and "₹240 per kg" in shelf and "THE BILL (" not in shelf and moment


def test_the_route_real_order_testers_only(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import pos_frontdesk, shopkeeper_talk as route, test_runs
    from app.services.session_tokens import issue_token

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "app.db"))
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "shopkeeper-test-secret-000000000001")
    app = create_app()
    client, url = TestClient(app), "/api/me/counter-talk"
    secret = app.state.container.settings.session_token_secret
    head = {"Authorization": f"Bearer {issue_token(BUYER, secret)}"}
    owner = {"Authorization": f"Bearer {issue_token(OWNER, secret)}"}
    biz = client.post("/api/pos/businesses", json={"name": "Sri Tea", "state_code": "37"}, headers=owner).json()["id"]
    assert client.post(f"/api/pos/businesses/{biz}/products", json={"name": "Tea", "unit": "pcs", "price_paise": 1000}, headers=owner).status_code < 300
    assert client.post(url, json={"enter": True, "code": biz}).status_code == 401
    assert client.post(url, json={"enter": True, "code": biz}, headers=head).status_code == 403
    monkeypatch.setattr(test_runs, "who_tests", lambda *_a: (None, True))
    app.state.container.universal_ai_assistant_service.anthropic_api_key = "k"
    brain = Brain()
    monkeypatch.setattr(route.st, "asker", lambda _service: brain)
    assert client.post(url, json={"enter": True, "code": "biz_doesnotexist"}, headers=head).status_code == 404
    assert client.post(url, json={"enter": True, "desk": biz}, headers=head).status_code == 404, "the desk phone is the shop's own"
    got = client.post(url, json={"enter": True, "code": biz}, headers=head).json()
    assert "Sri Tea" in got["reply"] and got["real"] is True
    talk = {"talk_id": got["talk_id"]}
    brain.rounds += [[use("checkout", {"way": "pickup", "lines": [{"id": "i1", "qty": 2}]})], [say("మొత్తం ₹20, సరేనా?")]]
    assert client.post(url, json={**talk, "text": "రెండు టీ"}, headers=head).json()["checkout"]["total"] == 20
    assert client.post("/api/me/shopkeeper-talk", json={**talk, "text": "అవును"}, headers=head).status_code == 404, "a real talk never goes on in the demo shop"
    done = client.post(url, json={**talk, "text": "అవును", "can": ["see", "turn", "paper"]}, headers=head).json()
    assert done["checkout"]["state"] == "done" and done["orders"][0]["id"].startswith("dsk_") and done["paper"] is None
    mine = client.get("/api/me/kept-papers", headers=head).json()["papers"]
    assert len(mine) == 1 and mine[0]["real"] is True and mine[0]["demo"] is False and mine[0]["cancelled"] is False and "status" not in mine[0]
    brain.rounds += [[use("give_paper", {"how": "show"})], [say("ఇదిగో మీ బిల్లు.")]]
    assert client.post(url, json={**talk, "text": "బిల్లు చూపించు", "can": ["paper"]}, headers=head).json()["paper"]["bill"]["no"] == mine[0]["no"]
    assert client.post(url, json={**talk, "tick": True}, headers=head).status_code == 200


def test_a_shoppers_free_answers_of_the_day_end_in_words_and_a_yes_still_works(tmp_path, monkeypatch):
    from datetime import datetime, timezone

    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import shopkeeper_talk as route, test_runs
    from app.services import online_plans
    from app.services.session_tokens import issue_token

    path = str(tmp_path / "app.db")
    monkeypatch.setenv("PODX_DATABASE_PATH", path)
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "shopkeeper-test-secret-000000000001")
    app = create_app()
    client, url, secret = TestClient(app), "/api/me/counter-talk", app.state.container.settings.session_token_secret
    head, owner = ({"Authorization": f"Bearer {issue_token(who, secret)}"} for who in (BUYER, OWNER))
    biz = client.post("/api/pos/businesses", json={"name": "Sri Tea", "state_code": "37", "phone": "9400000101"}, headers=owner).json()["id"]
    client.post(f"/api/pos/businesses/{biz}/products", json={"name": "Tea", "unit": "pcs", "price_paise": 1000}, headers=owner)
    monkeypatch.setattr(test_runs, "who_tests", lambda *_a: (None, True))
    app.state.container.universal_ai_assistant_service.anthropic_api_key = "k"
    brain = Brain()
    monkeypatch.setattr(route.st, "asker", lambda _service: brain)
    monkeypatch.setitem(online_plans.BOXES, "talk.voice_free_a_day", (1, 0, 9, "", ""))
    monkeypatch.setitem(online_plans.BOXES, "talk.free_a_day", (2, 1, 9, "", ""))
    talk = {"talk_id": client.post(url, json={"enter": True, "code": biz}, headers=head).json()["talk_id"]}
    brain.rounds += [[use("checkout", {"way": "pickup", "lines": [{"id": "i1", "qty": 2}]})], [say("మొత్తం ₹20, సరేనా?")]]
    first = client.post(url, json={**talk, "text": "రెండు టీ", "spoken": True}, headers=head).json()
    assert first["voice"] is True and first["checkout"]["total"] == 20
    assert online_plans.talk_left(path, BUYER, datetime.now(timezone.utc)) == {"answers": False, "voice": False}
    over = client.post(url, json={**talk, "text": "ఇంకేం ఉన్నాయి?"}, headers=head).json()
    assert over["limit"] == "answers" and "రేపు" in over["reply"] and "9400000101" in over["reply"]
    done = client.post(url, json={**talk, "text": "అవును"}, headers=head).json()
    assert done["checkout"]["state"] == "done" and done["voice"] is False


# ------------------------------------------------------- after the yes, by talk --
def _after(env):
    from app.services.change_money import ChangeMoney
    from app.services.counter_after import After
    from app.services.fair_deal import FairDeal

    return After(env["desk"], ChangeMoney(env["store"]), FairDeal(env["store"]), BUYER)


def _ordered(env, way="pickup", **place):
    talk, after = Talk(env), _after(env)
    talk("chicken", [use("checkout", {"lines": [{"id": CHICKEN, "qty": 1}], "way": way, **({"address": "Gandhi road 4", "pin": "521165"} if way == "delivery" else {})})], [say("సరేనా?")], after=after)
    out = talk("అవును", after=after, **place)
    return talk, after, out, _orders(env)[-1]


def _step(env, order, *stages):
    if env["desk"].view_mine(BUYER, order["id"])["stage"] == "placed":
        env["desk"].confirm(env["biz"], OWNER, order["id"])
    for stage in stages:
        if env["desk"].view_mine(BUYER, order["id"])["stage"] != stage:
            env["desk"].advance(env["biz"], OWNER, order["id"], stage)


def test_from_the_yes_until_it_was_good(env):
    talk, after, out, order = _ordered(env)
    assert "about_order" not in getattr(talk.brain, "tools", [])
    _step(env, order)
    out = talk("క్యాష్ ఇస్తాను", [use("about_order", {"what": "pay_cash", "note_rupees": 500})], [say("సరే అండి.")], after=after)
    assert "about_order" in talk.brain.tools and out["reply"] == "సరే అండి."
    now = env["desk"].view_mine(BUYER, order["id"])
    assert now["pay_choice"] == "cash"
    assert "THE ORDER" in talk.brain.systems[-1]
    _step(env, order, "preparing", "ready")
    out = talk("తీసుకున్నాను", [use("about_order", {"what": "came"})], [say("అంతా బాగుందా?")], after=after)
    assert env["desk"].view_mine(BUYER, order["id"])["stage"] in ("handed", "done")
    talk("చాలా బాగుంది, ఐదు స్టార్లు", [say("చాలా సంతోషం.")], after=after)  # written without the model's tool (real model 2026-12-28)
    with env["store"]._connect() as conn:
        assert conn.execute("SELECT stars FROM pos_ratings WHERE ref = ? AND product_id = ''", (order["id"],)).fetchone()["stars"] == 5


def test_something_wrong_reaches_the_shop_and_no_money_is_promised(env):
    talk, after, _, order = _ordered(env)
    _step(env, order)
    env["desk"].bill(env["biz"], OWNER, order["id"], [{"method": "cash", "amount_paise": 24000}])
    _step(env, order, "preparing", "ready", "handed")
    talk("చికెన్ బాగాలేదు", [use("about_order", {"what": "trouble", "kind": "bad", "ids": [CHICKEN], "words": "వాసన వస్తోంది"})], [say("క్షమించండి. షాపుకి చెప్పాను.")], after=after)
    told = [b for m in talk.brain.messages for b in (m["content"] if isinstance(m["content"], list) else []) if b.get("type") == "tool_result"]
    assert "Promise no money" in told[-1]["content"] and not told[-1].get("is_error"), told
    case, = after.fair.view(order["id"], BUYER)["cases"]
    assert case["status"] == "asked" and case["kind"] == "bad"
    after.fair.decide(env["biz"], OWNER, case["id"], "change", case["offer_paise"], 5000)
    assert ct.order_facts(after.view(order["id"])), after.fair.view(order["id"], BUYER)
    talk("ఏమైంది?", [say("₹50 తగ్గిస్తారు, సరేనా?")], after=after)
    assert "the shop offers ₹" in talk.brain.systems[-1]
    talk("సరే", [use("about_order", {"what": "take_offer"})], [say("ధన్యవాదాలు.")], after=after)
    assert after.fair.view(order["id"], BUYER)["cases"][0]["status"] == "agreed"


def test_news_of_the_goods_in_hand_asks_once_whether_all_is_well(env):
    talk, after, _, order = _ordered(env)
    _step(env, order, "preparing", "ready", "handed")
    out = talk(tick=True, after=after)
    assert out["reply"].endswith("అంతా బాగుందా అండీ?")
    assert talk(tick=True, after=after)["quiet"]


def test_a_far_place_is_measured_and_an_unknown_one_waits_for_the_owner(env):
    env["desk"].set_order_rules(env["biz"], OWNER, {"max_km": 5})
    env["desk"].shop_pins = lambda ids: {i: (16.36, 80.84) for i in ids}
    # nobody could say where it is: the shop decides, it is never taken by itself
    *_, order = _ordered(env, "delivery")
    assert env["desk"].view_mine(BUYER, order["id"])["stage"] == "placed"
    from datetime import datetime, timezone

    from app.services import shop_order_rules
    verdict = shop_order_rules.decide({"max_km": 5}, {"kind": "delivery", "items": ["Chicken"]}, datetime.now(timezone.utc), short=[], alternatives=[])
    assert (verdict["action"], verdict["code"]) == ("owner", "distance_unknown")
    # marked on the map 60 km away: the owner's rule says no
    *_, out, order = _ordered(env, "delivery", place_={"address": "Gandhi road 4", "pin": "521165", "lat": 16.9, "lng": 80.84})
    assert order["stage"] == "rejected" and "5 km" in out["reply"]
    # near by, found from the address
    *_, order = _ordered(env, "delivery", locate=lambda words: [16.37, 80.84])
    assert order["lat"] == 16.37 and order["stage"] != "rejected"


def test_the_note_they_will_hand_over_at_the_door(env):
    talk, after, _, order = _ordered(env, "delivery")
    _step(env, order)
    talk("500 నోటు ఇస్తాను", [use("about_order", {"what": "pay_cash", "note_rupees": 500})], [say("₹260 చిల్లర తెస్తారు.")], after=after)
    now = env["desk"].view_mine(BUYER, order["id"])
    assert now["change"]["note_paise"] == 50000


def test_how_long_it_takes_comes_from_the_shops_own_clock():
    view = {"stage": "accepted", "pay_choice": "cash", "invoice": None, "promise": {"en": "Ready for pickup by 6:30 PM today"}}
    assert any("6:30 PM" in line and "estimate" in line for line in ct.order_facts(view))
    assert any("no time" in line for line in ct.order_facts({**view, "promise": None}))


def test_i_sent_the_money_reaches_the_shop_also_when_nothing_was_asked_first(env):
    talk, after, _, order = _ordered(env)
    _step(env, order)
    before = env["desk"].view_mine(BUYER, order["id"])
    assert before["invoice"]["balance_paise"] == 24000 and not before.get("said_paid")
    talk("డబ్బు పంపేశాను, వచ్చిందా?", [use("about_order", {"what": "paid"})], [say("షాపు చూసి చెప్తుంది.")], after=after)
    now = env["desk"].view_mine(BUYER, order["id"])
    assert now["said_paid"] and now["invoice"]["balance_paise"] == 24000 and any("they have paid" in f for f in ct.order_facts(now))
    # never "nothing is due" while the shop has not written it
    out = talk("వచ్చిందా?", [say("పేమెంట్ ఏమీ పెండింగ్‌లో లేదు అండి.")], [say("షాపు ఇంకా చూస్తోంది అండి.")], after=after)
    assert out["reply"] == "షాపు ఇంకా చూస్తోంది అండి."
    env["desk"].bill(env["biz"], OWNER, order["id"], [{"method": "upi", "amount_paise": 24000}])
    paid = env["desk"].view_mine(BUYER, order["id"])
    assert not paid.get("said_paid") and "Paid in full, the shop has written it" in ct.order_facts(paid)
    with pytest.raises(PosError):
        env["desk"].said_paid(BUYER, order["id"])


@pytest.mark.parametrize("words, stars", [("చాలా బాగుంది, ఐదు స్టార్లు", 5), ("5 స్టార్స్ ఇస్తా", 5), ("మూడు స్టార్లే", 3), ("four stars", 4), ("पाँच स्टार", 5), ("aidu star", 5),
                                          ("ఐదు స్టార్లు ఎలా ఇవ్వాలి?", 0), ("ఒక్క స్టార్ కూడా ఇవ్వను", 0), ("ఐదు గుడ్లు", 0), ("బాగుంది", 0), ("15 స్టార్", 0)])
def test_stars_they_said(words, stars):
    assert ct.stars_said(words) == stars


# ------------------------------- what the practice shop had, in a real one (owner 2026-12-31) --
ALL = ["see", "turn", "paper"]


def test_see_it_on_me_only_where_the_app_can_and_never_food(env, monkeypatch):
    shelf = ct.shelf_of
    monkeypatch.setattr(ct, "shelf_of", lambda menu, photo: [{**g, "image": "https://x/p" if g["id"] != EGG else "", "turn": "tv1" if g["id"] == CHICKEN else "", "food": "veg" if g["id"] == "i3" else ""} for g in shelf(menu, photo)])
    talk = Talk(env)
    talk("చూపించు", [say("ఇదిగో")])
    assert not {"see_on", "give_paper"} & set(talk.brain.tools) and "360" not in talk.brain.systems[0], "an older app is never told of what it cannot draw"
    out = talk("నా మీద ఎలా ఉంటుంది", [use("see_on", {"id": CHICKEN, "where": "on_me"}), use("show_goods", {"ids": [CHICKEN, EGG]})], [say("మీ ఫోటో పెట్టండి.")], can=ALL)
    assert out["see"] == {"id": CHICKEN, "name": "Chicken", "image": "https://x/p", "where": "on_me"}
    assert [g.get("turn") for g in out["goods"]] == ["tv1", None] and "| 360" in talk.brain.systems[0]
    for bad in (EGG, "i3", "i99"):
        assert talk("ఇది?", [use("see_on", {"id": bad, "where": "on_me"})], [say("చెప్తాను.")], can=ALL)["see"] is None
    desk = Talk(env, door="desk", user=OWNER)
    desk("చూపించు", [say("ఇదిగో")], can=ALL)
    assert not {"see_on", "give_paper"} & set(desk.brain.tools), "a shared phone hands out nobody's papers"


def test_the_bill_is_theirs_after_the_yes_with_the_shops_own_money(env):
    talk = Talk(env)
    out = talk("కిలో", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN}]})], [say("సరేనా?")], can=ALL)
    assert out["checkout"]["buyer"] == ME and out["keep"] is None
    assert talk("బిల్లు పంపు", [use("give_paper", {"how": "whatsapp"})], [say("ముందు అవును అనండి.")], can=ALL)["paper"] is None
    talk("మళ్ళీ బిల్లు", [use("checkout", {"way": "pickup", "lines": [{"id": CHICKEN}]})], [say("సరేనా?")], can=ALL)
    out = talk("అవును", can=ALL)
    kept, order = out["keep"], _orders(env)[0]
    assert kept["shop_id"] == env["biz"] and kept["real"] and kept["order"] == order["id"] and "items" not in kept and "total_paise" not in kept
    assert out["orders"][0]["facts"]["status"] and "invoice_no" not in out["orders"][0]["facts"]
    env["desk"].confirm(env["biz"], OWNER, order["id"])
    env["desk"].bill(env["biz"], OWNER, order["id"], [{"method": "cash", "amount_paise": 10000}], customer_id=env["store"].add_customer(env["biz"], OWNER, {"name": "Ravi", "phone": "9400000803"})["id"])
    out = talk("బిల్లు వాట్సాప్ చేయి", [use("give_paper", {"how": "whatsapp"})], [say("ఎవరికో ఎంచుకోండి.")], can=ALL)
    bill = out["paper"]["bill"]
    assert out["paper"]["how"] == "whatsapp" and bill["total"] == 240 and bill["invoice_no"] and bill["invoice_total"] == 240 and (bill["paid"], bill["due"]) == (100, 140)
    assert talk("బిల్లు", [use("give_paper", {"how": "print"})], [say("చూపిస్తాను.")], can=ALL)["paper"] is None, "printing only when they speak of it"
    later = Talk(env)
    out = later("పోయిన బిల్లు చూపించు", [use("give_paper", {"how": "show"})], [say("ఇదిగో.")], can=ALL, papers=[{**kept, "shop_id": "biz_other"}, kept])
    assert out["paper"]["bill"]["due"] == 140 and "PAPERS" in later.brain.systems[0]
    stranger = Talk(env, user=STRANGER)
    assert stranger("చూపించు", [use("give_paper", {"how": "show", "no": kept["no"]})], [say("లేదు.")], can=ALL, papers=[])["paper"] is None




def test_a_photo_is_never_asked_for_without_a_place_to_put_it(env, monkeypatch):
    shelf = ct.shelf_of
    monkeypatch.setattr(ct, "shelf_of", lambda menu, photo: [{**g, "image": "https://x/p"} for g in shelf(menu, photo)])
    talk = Talk(env)
    out = talk("నా మీద ఎలా ఉంటుంది", [say("మీ ఫోటో పంపితే చూపిస్తాను.")], [use("see_on", {"id": EGG, "where": "on_me"})], [say("మీ ఫోటో పెట్టండి.")], can=ALL)
    assert out["see"] and out["reply"] == "మీ ఫోటో పెట్టండి." and "no place to put one" in talk.brain.systems[1]
    for asks in ("आप अपनी फोटो भेज दीजिए", "Please send me your photo", "మీ అమ్మ ఫోటో ఇస్తే చూపిస్తా"):
        assert ct._WANTS_PHOTO.search(asks)
    for fine in ("ఫోటో మీద ట్యాప్ చేసి తిప్పి చూడండి", "नीचे तस्वीर में दिख रहा है", "It is in the photo below"):
        assert not ct._WANTS_PHOTO.search(fine)
