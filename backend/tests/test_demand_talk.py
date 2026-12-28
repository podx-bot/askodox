"""Something needed now (owner 2026-12-25): a ride, a parcel, an order, a work at home. The AI talks; code holds prices, the number at the door, the money and where the job stands."""
from __future__ import annotations

import pytest

from app.services import demand_talk as dt
from app.services import shopkeeper_talk as st


def use(name, given=None, n=1):
    return {"type": "tool_use", "id": f"t{n}", "name": name, "input": given or {}}


def say(text):
    return {"type": "text", "text": text}


class Brain:
    def __init__(self, *rounds):
        self.rounds, self.seen = list(rounds), []

    def __call__(self, *, system, tools, messages, keep=True, force=""):
        self.seen.append((system, [t["name"] for t in tools], [dict(m) for m in messages]))
        step = self.rounds.pop(0)
        if isinstance(step, Exception):
            raise step
        return {"content": step, "usage": {"input_tokens": 10}}


class Way:
    def __init__(self):
        self.state, self.last = {}, {}

    @property
    def job(self):
        return self.state["job"]

    def go(self, side, words="", *rounds, **more):
        self.brain = Brain(*(rounds or ([say("సరేనండి.")],)))
        self.last = dt.turn(self.state, words, side, ask=self.brain, **more)
        self.state = self.last["state"]
        return self.last


OK = [say("సరేనండి.")]


def ride(**more):
    w = Way()
    w.go("customer", "బస్టాండ్ నుంచి రైల్వే స్టేషన్‌కి ఆటో కావాలి, క్యాష్ ఇస్తాను", [use("tell", {"way": "ride", "what": "ఆటో", "from": "బస్టాండ్", "to": "రైల్వే స్టేషన్", "km": 5, "vehicle": "auto", "pay": "cash", **more})], [use("lay_slip")], OK)
    return w


def coming(w=None):
    w = w or ride()
    w.go("customer", "అవును")
    w.go("worker", "", enter=True)
    w.go("worker", "అవును")
    return w


def test_a_ride_from_the_first_word_until_paid():
    w = ride()
    p = w.job["prices"]
    assert w.last["paper"]["state"] == "open" and w.job["stage"] == "slip" and p["p1"] < p["p2"] < p["p3"]
    w.go("customer", "అవును")
    assert w.job["stage"] == "finding" and w.last["guide"]["side"] == "worker"
    w.go("worker", "", enter=True)
    assert w.last["paper"]["which"] == "offer" and str(p["p2"]) in str(w.last["paper"])
    w.go("worker", "అవును")
    assert w.job["stage"] == "coming" and w.job["rupees"] == p["p1"] and w.last["guide"]["time"]
    code = w.job["code"]
    assert code in dt.job_words(w.job, "customer", "te") and code not in dt.job_words(w.job, "worker", "te") and code not in str(dt.papers(w.job, "office", "te"))
    w.go("shop" if False else "worker", "", step=True)
    assert w.last["side"] == "customer" and w.job["stage"] == "there"
    w.go("worker", "ఎక్కారు, వెళ్తున్నాను", [use("moved", {"now": "started"})], [say("కస్టమర్ దగ్గర నంబర్ అడగండి.")])
    assert w.job["stage"] == "there"  # no number, no ride
    w.go("worker", "నంబర్ 0000", [use("moved", {"now": "started", "code": "0000"})], [say("ఇంకోసారి అడగండి.")])
    assert w.job["stage"] == "there"
    w.go("worker", f"నంబర్ {code}", [use("moved", {"now": "started", "code": code})], OK)
    assert w.job["stage"] == "moving"
    w.go("customer", "", step=True)
    w.go("worker", "క్యాష్ ఇచ్చారు", [use("paid", {"by": "cash"})], OK)
    assert w.job["stage"] == "over" and w.job["paid"]["rupees"] == p["p1"] and w.last["guide"]["side"] == "customer"
    w.go("customer", "బాగుంది, 5 స్టార్లు", [use("stars", {"stars": 5})], OK)
    assert w.job["stars"] == 5 and w.last["guide"]["side"] == "office"


def test_no_is_no_and_the_next_one_is_asked_until_nobody_is_left():
    w = ride()
    w.go("customer", "అవును")
    names = []
    for _ in range(3):
        names.append(w.job["person"]["en"])
        w.go("worker", "కుదరదు", [use("answer", {"says": "no"})], OK)
    assert len(set(names)) == 3 and w.job["stage"] == "nobody" and w.last["guide"]["side"] == "customer"
    w.go("customer", "మళ్ళీ అడగండి", [use("lay_slip")], OK)
    assert w.job["stage"] == "slip" and w.job["tried"] == 0


def test_another_amount_only_in_the_lawful_range_and_only_with_the_customers_yes():
    w = ride()
    w.go("customer", "అవును")
    p = w.job["prices"]
    w.go("worker", "5000 కావాలి", [use("answer", {"says": "yes", "rupees": 5000})], OK)
    assert w.job["stage"] == "finding"
    w.go("worker", f"{p['p2']} కి వస్తా", [use("answer", {"says": "yes", "rupees": p["p2"]})], OK)
    assert w.job["stage"] == "coming" and w.job["rupees"] == p["p2"]  # inside what the customer said yes to
    x = ride()
    x.go("customer", "అవును")
    x.go("worker", f"{p['max']} కావాలి", [use("answer", {"says": "yes", "rupees": p["max"]})], OK)
    assert x.job["stage"] == "quoted" and x.last["guide"]["side"] == "customer"
    x.go("customer", "వద్దు", [use("answer", {"says": "no"})], OK)
    assert x.job["stage"] == "finding" and x.job["person"]["en"] == "Suresh"


def test_a_late_cancel_costs_the_small_amount_and_none_on_the_way():
    w = ride()
    w.go("customer", "వద్దు, మార్చాలి", [use("change", {"cancel": True})], OK)
    assert w.job["stage"] == ""  # before the yes it is simply left
    w = coming()
    fee = dt.cancel_fee(w.job)
    w.go("customer", "వద్దు క్యాన్సిల్ చేయండి", [use("change", {"cancel": True})], OK)
    assert w.job["stage"] == "cancelled" and w.job["cancelled"]["fee"] == fee > 0
    w = coming()
    w.state["job"]["stage"] = "moving"
    w.go("customer", "క్యాన్సిల్", [use("change", {"cancel": True})], OK)
    assert w.job["stage"] == "moving"


def order():
    w = Way()
    w.go("customer", "బిర్యానీ కావాలి, మా ఇల్లు గాంధీ నగర్, 500 నోటు ఇస్తాను", [use("tell", {"way": "order", "what": "బిర్యానీ", "to": "గాంధీ నగర్", "km": 3, "pay": "cash", "cash_note": 500})],
         [use("open_shop", {"name": "పారడైజ్", "items": [{"name": "చికెన్ బిర్యానీ", "rupees": 220}, {"name": "రైతా", "rupees": 30}, {"name": "కోక్", "rupees": 40}]})],
         [use("take", {"lines": [{"name": "చికెన్ బిర్యానీ", "qty": 1}, {"name": "కోక్", "qty": 2}]})], [use("lay_slip")], OK)
    return w


def test_food_a_missing_thing_the_change_and_the_number_at_the_door():
    w = order()
    assert dt.goods(w.job) == 300 and [s["id"] for s in w.last["sides"]] == ["customer", "shop", "worker", "office"]
    w.go("customer", "అవును")
    assert w.job["stage"] == "shop" and w.last["guide"]["side"] == "shop"
    w.go("shop", "కోక్ లేదు, పెప్సీ ఉంది", [use("shop_says", {"missing": ["కోక్"], "instead": "పెప్సీ ఉంది"})], OK)
    assert w.job["stage"] == "slip" and dt.goods(w.job) == 220 and "కోక్" in w.job["slip_note"]
    w.go("customer", "అవును")
    assert w.job["stage"] == "finding"  # the shop has said yes to the rest already
    w.go("worker", "వస్తాను", [use("answer", {"says": "yes"})], OK)
    due = 220 + w.job["rupees"]
    assert dt.due(w.job) == due and dt.change_back(w.job) == 500 - due
    w.go("customer", "", step=True)
    w.go("worker", "తీసుకున్నాను", [use("moved", {"now": "started"})], OK)
    w.go("customer", "", step=True)
    assert w.job["stage"] == "at_end"
    w.go("worker", f"ఇచ్చేశాను {w.job['code']}", [use("moved", {"now": "finished", "code": w.job["code"]})], OK)
    assert w.job["stage"] == "at_end"  # the money first
    w.go("worker", "500 ఇచ్చారు", [use("paid", {"by": "cash", "given": 500})], OK)
    assert w.job["paid"]["rupees"] == due and w.job["stage"] == "over"  # the number was right already


def test_a_trouble_is_settled_with_the_customers_yes_and_no_amount_of_the_model():
    w = order()
    w.state["job"].update(stage="over", person=dict(dt.PEOPLE[0]), rupees=50, paid={"by": "online", "rupees": 350, "given": 0})
    w.go("customer", "బిర్యానీ చల్లగా వచ్చింది", [use("trouble", {"words": "బిర్యానీ చల్లగా వచ్చింది"})], OK)
    assert w.last["guide"]["side"] == "office" and "₹90" in dt.job_words(w.job, "office", "te") and "₹90" not in dt.job_words(w.job, "customer", "te")
    w.go("office", "క్షమించమనండి, కొంత డబ్బు తిరిగి ఇస్తాం", [use("settle", {"words": "కొంత డబ్బు తిరిగి ఇస్తాం", "rupees_back": 90})], [use("settle", {"words": "కొంత డబ్బు తిరిగి ఇస్తాం"})], OK)
    assert w.job["trouble"]["state"] == "offer" and w.job["trouble"]["rupees"] == 0  # 90 was never said
    w.go("customer", "వద్దు, సగం ఇవ్వాలి", [use("answer", {"says": "no", "words": "సగం ఇవ్వాలి"})], OK)
    assert w.job["trouble"]["state"] == "again"
    w.go("office", "175 తిరిగి ఇస్తాం", [use("settle", {"words": "175 తిరిగి ఇస్తాం", "rupees_back": 175})], OK)
    w.go("customer", "అవును")
    assert w.job["trouble"]["state"] == "closed" and w.job["trouble"]["rupees"] == 175


def visit():
    w = Way()
    w.go("customer", "ఏసీ చల్లబడటం లేదు, గాంధీ నగర్", [use("tell", {"way": "visit", "what": "ఏసీ చల్లబడటం లేదు", "worker_called": "ఏసీ మెకానిక్", "to": "గాంధీ నగర్"})], [use("lay_slip")], OK)
    w.go("customer", "అవును")
    w.go("worker", "సరే వస్తా", [use("answer", {"says": "yes"})], OK)
    w.go("customer", "", step=True)
    return w


def test_a_repair_needs_a_yes_before_the_work_and_the_coming_is_not_charged_on_top():
    w = visit()
    assert w.job["stage"] == "there" and w.last["sides"][1]["words"] == "ఏసీ మెకానిక్"
    w.go("worker", "గ్యాస్ లేదు. గ్యాస్ 1800, లేబర్ 400", [use("found", {"found": "గ్యాస్ లేదు", "lines": [{"name": "గ్యాస్", "rupees": 1800}, {"name": "లేబర్", "rupees": 400}]})], OK)
    assert w.last["guide"]["side"] == "customer" and dt.waits(w.job, "customer") == "work" and dt.due(w.job) == w.job["rupees"]
    no = Way()
    no.state = {**w.state}
    no.go("customer", "వద్దు", [use("answer", {"says": "no"})], OK)
    assert no.job["stage"] == "at_end" and dt.due(no.job) == no.job["rupees"]
    w.go("customer", "అవును")
    assert w.job["stage"] == "working" and dt.due(w.job) == 2200
    w.go("worker", "అయిపోయింది", [use("moved", {"now": "finished"})], OK)
    w.go("worker", "ఆన్‌లైన్‌లో ఇచ్చారు", [use("paid", {"by": "online"})], OK)
    assert w.job["stage"] == "over" and w.job["paid"]["rupees"] == 2200


def test_a_repair_amount_nobody_said_is_refused():
    w = visit()
    w.go("worker", "గ్యాస్ లేదు", [use("found", {"found": "గ్యాస్ లేదు", "lines": [{"name": "గ్యాస్", "rupees": 1800}]})], [say("ఎంత అవుతుంది?")])
    assert w.job["work"] is None


@pytest.mark.parametrize("words,number", [("డ్రైవర్ వేరే దారిలో తీసుకెళ్తున్నాడు, భయంగా ఉంది", "112"), ("ఇంట్లో గ్యాస్ వాసన వస్తోంది", "1906"), ("యాక్సిడెంట్ అయింది", "108"), ("he is drunk, help me", "112"), ("ఏసీ నుంచి మంటలు వస్తున్నాయి", "101"),
                                          ("ఏసీ చల్లగా లేదు", ""), ("గ్యాస్ స్టవ్ బాగుచేయాలి", ""), ("నిన్న యాక్సిడెంట్ అయింది", "")])
def test_danger_never_waits_for_the_model(words, number):
    assert dt.danger_in(words) == number
    if number:
        w = Way()
        w.go("customer", words, RuntimeError("down"))
        assert number in w.last["reply"]


def test_what_may_not_be_said():
    w = coming()
    bad = lambda t, side="customer", job=None, known="": dt.wrong_words(t, job or w.job, side, known, "te", "")  # noqa: E731
    assert bad("నంబర్ %s చెప్పండి." % w.job["code"], "worker") and not bad("మీ నంబర్ %s." % w.job["code"])
    assert bad("ఛార్జీ ₹999.") and not bad(f"ఛార్జీ ₹{w.job['rupees']}.")
    assert bad("సరైన ధర ₹%s." % w.job["rupees"]) and bad("ఆయన నంబర్ 9876543210.") and bad("మీ యూపీఐ పిన్ చెప్పండి.") and bad("చూసి అవును అనండి.")
    assert bad("డ్రైవర్ దొరికారు.", job=ride().job) and not bad("రమేష్ బయలుదేరారు.")


def test_a_word_for_the_other_one_arrives_and_a_breakdown_asks_the_next():
    w = coming()
    w.go("customer", "వెనక గేట్ దగ్గరికి రమ్మనండి", [use("pass_word", {"to": "worker", "words": "వెనక గేట్ దగ్గరికి రండి"})], OK)
    assert w.last["guide"]["side"] == "worker"
    w.go("worker", "", enter=True)
    assert "వెనక గేట్" in w.brain.seen[0][2][-1]["content"] and w.job["said"][-1]["told"]
    w.go("worker", "బండి పాడైంది", [use("gives_up", {"why": "బండి పాడైంది"})], OK)
    assert w.job["stage"] == "finding" and w.job["person"]["en"] == "Suresh"


def test_a_place_or_an_amount_nobody_said_is_not_written():
    w = Way()
    w.go("customer", "ఆటో కావాలి", [use("tell", {"way": "ride", "from": "బెంజ్ సర్కిల్", "to": "ఎయిర్‌పోర్ట్", "km": 20})], [say("ఎక్కడ నుంచి ఎక్కడికి?")])
    assert not w.job["from"] and not w.job["km"]
    w.go("customer", "ఆటో కావాలి", [use("tell", {"way": "ride", "what": "ఆటో"})], [use("lay_slip")], [say("ఎక్కడ నుంచి ఎక్కడికి?")])
    assert w.job["stage"] == ""


def test_coming_back_with_nothing_new_costs_nothing():
    w = ride()
    w.go("office", "", enter=True)
    w.go("office", "", enter=True)
    assert w.last["quiet"] and w.brain.seen == []


def test_the_route(monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import in_app_deal, test_runs

    app = create_app()
    client = TestClient(app)
    monkeypatch.setattr(in_app_deal, "_authenticated_app_user", lambda request: "app-phone-9000000003")
    monkeypatch.setattr(test_runs, "who_tests", lambda request, user: (False, False))
    assert client.post("/api/me/demand-talk", json={"enter": True}).status_code == 403
    monkeypatch.setattr(test_runs, "who_tests", lambda request, user: (True, False))
    assert client.post("/api/me/demand-talk", json={"text": "x", "side": "king"}).status_code == 422
    app.state.container.universal_ai_assistant_service.anthropic_api_key = "x"
    monkeypatch.setattr(st, "asker", lambda service: Brain([say("శుభోదయం! ఏం కావాలండి?")]))
    first = client.post("/api/me/demand-talk", json={"enter": True}).json()
    assert first["side"] == "customer" and [s["id"] for s in first["sides"]] == ["customer", "worker", "office"]
    assert client.post("/api/me/care-talk", json={"text": "హాయ్", "talk_id": first["talk_id"]}).status_code == 404  # another kind of talk
    monkeypatch.setattr(st, "asker", lambda service: Brain([use("tell", {"way": "ride", "what": "బైక్"})], [say("ఎక్కడ నుంచి ఎక్కడికి?")]))
    assert client.post("/api/me/demand-talk", json={"text": "బైక్ కావాలి", "talk_id": first["talk_id"]}).json()["reply"] == "ఎక్కడ నుంచి ఎక్కడికి?"


# ---- a fresh reviewer's findings, 2026-12-25 ----
@pytest.mark.parametrize("words,side,number", [
    ("నాన్నకి ఊపిరి ఆడటం లేదు", "customer", "108"), ("అమ్మకి స్పృహ లేదు", "customer", "108"), ("డ్రైవర్ బండి ఆపడం లేదు, భయంగా ఉంది", "customer", "112"), ("రక్తం ఆగడం లేదు", "worker", "108"),
    ("He is not stopping and I am scared", "customer", "112"), ("गाड़ी नहीं रोक रहा, डर लग रहा है", "customer", "112"), ("somebody attacked me", "worker", "112"), ("ఇంట్లో గ్యాస్ లీక్ అవుతోంది", "customer", "1906"),
    ("ఏసీ గ్యాస్ లీక్ అవుతోంది", "worker", ""), ("AC gas leak, 1800 for refill", "worker", ""), ("Help me book an auto", "customer", ""), ("ట్రాఫిక్ ఉంది వేరే దారిలో వెళ్తున్నాను", "worker", ""),
    ("స్టవ్ మంటలు చిన్నగా వస్తున్నాయి", "customer", ""), ("భయం లేదు, పర్లేదు", "customer", ""), ("యాక్సిడెంట్ ఏమీ కాలేదు", "customer", "")])
def test_danger_is_told_from_ordinary_words(words, side, number):
    assert dt.danger_in(words, side) == number


@pytest.mark.parametrize("n,words,ok", [(1800, "పద్దెనిమిది వందలు", True), (2200, "రెండువేల రెండు వందలు", True), (500, "ఐదొందలు", True), (150, "నూట యాభై", True), (1000, "వెయ్యి రూపాయలు", True), (90, "తొంభై", True), (15, "पंद्रह", True),
                                        (7300, "పది నిమిషాల్లో చూస్తాను", False), (400, "నాలుగు రోజులు", False), (250, "two hundred", False), (100, "వంద తిరిగి ఇస్తాం", True)])
def test_a_number_in_words_is_compared(n, words, ok):
    assert dt.said(n, words) is ok


def costs(w, n=1800, name="గ్యాస్"):
    return w.go("worker", f"{name} {n}", [use("found", {"found": name, "lines": [{"name": name, "rupees": n}]})], OK)


def test_an_old_cost_dies_with_the_worker_who_named_it():
    w = visit()
    costs(w)
    w.go("worker", "నాకు కుదరదు, వెళ్ళాలి", [use("gives_up")], OK)
    assert w.job["stage"] == "finding" and dt.waits(w.job, "customer") == "" and w.last["guide"]["side"] == "worker"
    w = visit()
    costs(w)
    w.go("customer", "వద్దు, ఆపేయండి", [use("change", {"cancel": True})], OK)
    w.go("customer", "అవును")
    assert w.job["stage"] == "cancelled"
    assert w.last["guide"]["side"] == "worker"  # he is told
    w.go("worker", "ఇచ్చారు", [use("paid", {"by": "cash"})], OK)
    assert w.job["paid"]["rupees"] == w.job["cancelled"]["fee"] > 0


def test_nothing_was_wrong_and_more_came_out():
    w = visit()
    w.go("worker", "ప్లగ్ ఊడింది, పెట్టేశాను", [use("moved", {"now": "finished"})], OK)
    assert w.job["stage"] == "at_end" and dt.due(w.job) == w.job["rupees"]
    w = visit()
    costs(w)
    w.go("customer", "అవును")
    costs(w, 900, "పైప్")
    assert dt.waits(w.job, "customer") == "work" and dt.due(w.job) == 1800
    w.go("customer", "వద్దు", [use("answer", {"says": "no"})], OK)
    assert w.job["stage"] == "working" and dt.due(w.job) == 1800
    costs(w, 900, "పైప్")
    w.go("customer", "అవును")
    assert dt.due(w.job) == 2700


def at_door():
    w = order()
    w.state["job"].update(stage="at_end", person=dict(dt.PEOPLE[0]), rupees=50, code="4321", shop_ok=True)
    return w


def test_a_settlement_changes_what_is_paid_and_how_it_goes_on():
    w = at_door()
    before = dt.due(w.job)
    w.go("customer", "కోక్ లేదు ఇందులో", [use("trouble", {"words": "కోక్ లేదు"})], OK)
    w.go("office", "80 తగ్గించండి", [use("settle", {"words": "80 తగ్గించండి", "rupees_back": 80, "then": "goes_on"})], OK)
    w.go("customer", "అవును")
    assert dt.due(w.job) == before - 80
    w = at_door()
    w.go("customer", "పాడైపోయింది, తీసుకోను", [use("trouble", {"words": "పాడైపోయింది, తీసుకోను"})], OK)
    w.go("office", "డబ్బు వద్దు, వెనక్కి తీసుకోండి", [use("settle", {"words": "డబ్బు వద్దు, వెనక్కి తీసుకోండి", "then": "ends"})], OK)
    w.go("customer", "అవును")
    assert w.job["stage"] == "cancelled" and dt.due(w.job) == 0
    w = visit()
    w.state["job"].update(stage="over", paid={"by": "cash", "rupees": 2200, "given": 0})
    w.go("customer", "మళ్ళీ చల్లగా రావట్లేదు", [use("trouble", {"words": "మళ్ళీ చల్లగా రావట్లేదు"})], OK)
    w.go("office", "మళ్ళీ పంపిస్తాం", [use("settle", {"words": "మళ్ళీ పంపిస్తాం", "then": "again"})], OK)
    w.go("customer", "అవును")
    assert w.job["stage"] == "coming" and dt.due(w.job) == 0
    w.go("customer", "", step=True)
    w.go("worker", "బాగైపోయింది", [use("moved", {"now": "finished"})], OK)
    assert w.job["stage"] == "over"


def test_both_are_heard_in_one_trouble_and_the_customer_has_the_word():
    w = at_door()
    w.go("customer", "బిర్యానీ చల్లగా ఉంది", [use("trouble", {"words": "బిర్యానీ చల్లగా ఉంది"})], OK)
    w.go("worker", "ఆయన డబ్బు ఇవ్వట్లేదు", [use("trouble", {"words": "ఆయన డబ్బు ఇవ్వట్లేదు"})], OK)
    seen = dt.job_words(w.job, "office", "te")
    assert "చల్లగా" in seen and "ఇవ్వట్లేదు" in seen
    w.go("office", "డబ్బు మొత్తం ఇవ్వాలి", [use("settle", {"words": "డబ్బు మొత్తం ఇవ్వాలి", "then": "goes_on"})], OK)
    assert w.job["trouble"]["state"] == "offer" and w.last["guide"]["side"] == "customer"


def test_after_the_end_a_name_deletes_nothing_and_a_new_need_keeps_the_old_bill():
    w = at_door()
    w.state["job"].update(stage="over", paid={"by": "cash", "rupees": 350, "given": 0})
    w.go("customer", "నా పేరు మనోహర్", [use("tell", {"way": "order", "name": "మనోహర్"})], OK)
    assert w.job["paid"] and w.job["name"] == "మనోహర్"
    w.go("customer", "బస్టాండ్ నుంచి గుడికి ఆటో కావాలి", [use("tell", {"way": "ride", "what": "ఆటో", "from": "బస్టాండ్", "to": "గుడి", "km": 3, "vehicle": "auto"})], OK)
    assert w.job["stage"] == "slip" and "350" in w.job["old"][0]


def test_how_they_pay_the_time_and_the_place_change_after_the_yes():
    w = coming()
    w.go("customer", "ఆన్‌లైన్‌లో ఇస్తా", [use("change", {"pay": "online"})], OK)
    assert w.job["pay"] == "online" and w.job["stage"] == "coming"
    w.go("customer", "క్యాష్ 500 నోటు ఇస్తా", [use("change", {"pay": "cash", "cash_note": 500})], OK)
    assert dt.change_back(w.job) == 500 - w.job["rupees"]
    w.go("customer", "రేపు పొద్దున్న రమ్మనండి", [use("change", {"when": "రేపు పొద్దున్న"})], OK)
    assert w.job["stage"] == "booked"
    w.go("customer", "కాదు ఇప్పుడే", [use("change", {"when": "ఇప్పుడే"})], OK)
    assert w.job["stage"] == "coming" and not w.job["when"]
    old = w.job["rupees"]
    w.go("customer", "ఎయిర్‌పోర్ట్‌కి వెళ్ళాలి", [use("change", {"to": "ఎయిర్‌పోర్ట్", "km": 45})], OK)
    assert w.job["stage"] == "slip" and w.job["prices"]["p1"] > old


def test_the_shop_offers_another_thing_and_three_gone_is_nobody():
    w = order()
    w.go("customer", "అవును")
    w.go("shop", "కోక్ లేదు, పెప్సీ 40 ఉంది", [use("shop_says", {"missing": ["కోక్"], "instead": [{"name": "పెప్సీ", "rupees": 40}]})], OK)
    assert w.job["ready"] == 0  # nobody said how long
    w.go("customer", "పెప్సీ ఒకటి ఇవ్వండి", [use("take", {"lines": [{"name": "చికెన్ బిర్యానీ", "qty": 1}, {"name": "పెప్సీ", "qty": 1}]})], OK)
    assert dt.goods(w.job) == 260 and w.job["stage"] == "slip"
    w = coming()
    for _ in range(3):
        w.state["job"].update(stage="coming", rupees=60)
        w.go("worker", "కుదరదు", [use("gives_up")], OK)
    assert w.job["stage"] == "nobody"


def test_sentences_that_may_and_may_not_go_out():
    w = ride()
    w.go("customer", "అవును")
    bad = lambda t, side="customer": dt.wrong_words(t, w.job, side, "", "te", "")  # noqa: E731
    for fine in ("డ్రైవర్ దొరికాక వెంటనే చెప్తాను.", "మీ ఆధార్ కాగితాలు పార్సిల్‌గా పంపాలి.", "యూపీఐ పిన్ ఎవరికీ చెప్పొద్దు.", "ఆయన ఇంకొంచెం ఎక్కువ రేటు అడుగుతున్నారు."):
        assert not bad(fine), fine
    for wrong in ("కస్టమర్‌ని యూపీఐ పిన్ అడగండి.", "ఆయన ఐదు నిమిషాల్లో వచ్చేస్తారు.", "రమేష్ వస్తున్నారు."):
        assert bad(wrong), wrong


def test_the_number_never_travels_as_a_word():
    w = coming()
    w.go("customer", f"నా నంబర్ {w.job['code']} అని చెప్పండి", [use("pass_word", {"to": "worker", "words": f"నంబర్ {w.job['code']}"})], OK)
    assert w.job["code"] not in dt.job_words(w.job, "worker", "te")


def test_an_answer_to_a_paper_is_never_left_unread():
    w = ride()
    w.go("customer", "ఆయన్ని రమ్మనండి మరి", [say("సరే, చూస్తాను.")], [use("answer", {"says": "yes"})], OK)
    assert w.job["stage"] == "finding"


def test_what_the_second_real_run_showed():
    w = Way()
    w.go("customer", "", [say("నమస్కారం, మీరు ఇంకా మేల్కొనే ఉన్నారు. ఏం కావాలో చెప్పండి.")], [say("నమస్కారం, మీరు వచ్చినందుకు సంతోషం. ఏం కావాలండి?")], enter=True)
    assert "మేల్కొ" not in w.last["reply"]
    w = order()
    same = [{"name": x["name"], "qty": x["qty"]} for x in w.job["lines"]]
    w.go("customer", "పర్లేదు, అలాగే పంపండి", [use("take", {"lines": same})], [use("answer", {"says": "yes"})], OK)
    assert w.job["stage"] == "shop"  # "send it like that" is a yes, not a new slip
    assert dt.wrong_words("సరే, ఈ పని మీదే.", w.job, "worker", "", "te", "") and not dt.wrong_words("సరే, ఈ పని మీదే.", coming().job, "worker", "", "te", "")


def test_a_thing_is_taken_off_while_the_shop_looks_and_asks_never_swallows_an_answer():
    w = order()
    w.go("customer", "అవును")
    w.go("customer", "కోక్ వద్దు", [use("take", {"lines": [{"name": "చికెన్ బిర్యానీ", "qty": 1}]})], OK)
    assert w.job["stage"] == "shop" and dt.goods(w.job) == 220
    w = order()
    w.go("customer", "అవును")
    w.go("shop", "కోక్ లేదు", [use("shop_says", {"missing": ["కోక్"], "asks": True})], OK)
    assert w.job["stage"] == "slip"


def test_a_note_beside_a_yes_does_not_hide_the_yes_and_a_note_is_their_own():
    w = order()
    w.go("customer", "పర్లేదు, అలాగే పంపండి", [use("change", {"note": "తలుపు దగ్గర ఇవ్వాలి"})], [say("స్లిప్ చూసి అవును అనండి.")], [use("answer", {"says": "yes"})], OK)
    assert w.job["stage"] == "shop" and not w.job["note"]
    w = order()
    w.go("customer", "గేట్ దగ్గర ఇవ్వమనండి", [use("change", {"note": "గేట్ దగ్గర ఇవ్వమనండి"})], [say("సరే.")], [use("answer", {"says": "asks"})], OK)
    assert w.job["stage"] == "slip" and "గేట్" in w.job["note"]


def test_a_driver_who_names_no_amount_takes_the_first_one():
    w = ride()
    w.go("customer", "అవును")
    w.go("worker", "తీసుకుంటా", [use("answer", {"says": "yes", "rupees": w.job["prices"]["p2"]})], OK)
    assert w.job["stage"] == "coming" and w.job["rupees"] == w.job["prices"]["p1"]


def test_the_agency_is_quoted_in_its_own_words():
    w = at_door()
    w.go("customer", "బిర్యానీ చల్లగా ఉంది", [use("trouble", {"words": "బిర్యానీ చల్లగా ఉంది"})], OK)
    w.go("office", "సారీ, 100 తిరిగి ఇస్తాం", [use("settle", {"words": "Our apologies గౌరవనీయులైన వినియోగదారుడు", "rupees_back": 100, "then": "goes_on"})], OK)
    assert w.job["trouble"]["state"] == "offer" and w.job["trouble"]["offer"] == "సారీ, 100 తిరిగి ఇస్తాం"


def test_a_place_told_beside_a_question_is_written_and_never_asked_for_again():
    w = Way()
    shop = {"name": "బిర్యానీ హౌస్", "items": [{"name": "చికెన్ బిర్యానీ", "rupees": 220}, {"name": "కూల్ డ్రింక్ 300 మి.లీ", "rupees": 30}]}
    w.go("customer", "చికెన్ బిర్యానీ కావాలి రెండు", [use("open_shop", shop)], [say("ఎక్కడికి తేవాలి?")], [use("tell", {"way": "order", "what": "బిర్యానీ"})], [say("ఎక్కడికి తేవాలి?")])
    w.go("customer", "మా ఇల్లు రామవరప్పాడు రింగ్ దగ్గర. ముందు ఏమున్నాయి చెప్పండి", [say("బిర్యానీ ₹220. ఎక్కడికి తేవాలి?")], [use("tell", {"way": "order", "to": "రామవరప్పాడు రింగ్ దగ్గర"})], [say("బిర్యానీ ₹220, కూల్ డ్రింక్ ₹30.")])
    assert w.job["to"] == "రామవరప్పాడు రింగ్ దగ్గర" and w.job["shop"] and "ఎక్కడికి" not in w.last["reply"]
    w.go("customer", "అవే రెండు బిర్యానీ", [use("take", {"lines": [{"name": "చికెన్ బిర్యానీ", "qty": 2}]})], OK)
    assert w.job["stage"] == "slip"


def test_a_place_nobody_told_is_still_not_written():
    w = Way()
    shop = {"name": "బిర్యానీ హౌస్", "items": [{"name": "చికెన్ బిర్యానీ", "rupees": 220}]}
    w.go("customer", "చికెన్ బిర్యానీ కావాలి రెండు", [use("open_shop", shop)], [say("ఎక్కడికి తేవాలి?")], [use("tell", {"way": "order", "to": "గాంధీ నగర్"})], [say("ఎక్కడికి తేవాలి?")])
    assert not w.job["to"] and not w.brain.rounds


@pytest.mark.parametrize("blank", ["<UNKNOWN>", "unknown", "Not specified", "[place]", "చెప్పలేదు", "n/a"])
def test_a_blank_of_the_model_is_no_place(blank):
    w = Way()
    shop = {"name": "బిర్యానీ హౌస్", "items": [{"name": "చికెన్ బిర్యానీ", "rupees": 220}]}
    w.go("customer", "చికెన్ బిర్యానీ కావాలి రెండు", [use("open_shop", shop)], [use("take", {"lines": [{"name": "చికెన్ బిర్యానీ", "qty": 2}]}, 2)], [use("tell", {"way": "order", "what": "బిర్యానీ", "to": blank}, 3)], [say("ఎక్కడికి తేవాలి?")])
    assert not w.job["to"] and w.job["stage"] == "" and w.job["what"] == "బిర్యానీ"


def test_nobody_at_the_door_and_then_handed_over_waits_for_nobody():
    w = Way()
    w.go("customer", "బెంజ్ సర్కిల్ నుంచి గుణదల చర్చికి చీరలు, బైక్, ఆన్‌లైన్", [use("tell", {"way": "parcel", "what": "చీరలు", "from": "బెంజ్ సర్కిల్", "to": "గుణదల చర్చి", "km": 6, "vehicle": "parcel_bike", "pay": "online"})], OK)
    coming(w)
    w.go("customer", "", step=True)
    w.go("worker", "తీసుకున్నాను", [use("moved", {"now": "started"})], OK)
    w.go("customer", "", step=True)
    assert "SENT it" in str(w.brain.seen[0][2])
    w.go("worker", "ఎవరూ లేరు", [use("trouble", {"words": "ఎవరూ లేరు"})], OK)
    assert w.last["guide"]["side"] == "office"
    w.go("worker", f"వచ్చారు. నంబర్ {w.job['code']} చెప్పారు, డబ్బు వచ్చింది", [use("moved", {"now": "finished", "code": w.job["code"]}), use("paid", {"by": "online"}, 2)], OK)
    assert w.job["stage"] == "over" and w.job["trouble"]["state"] == "closed" and w.last["guide"]["side"] != "office"


def test_how_they_pay_is_only_written_when_they_spoke_of_it():
    given = {"way": "visit", "what": "ఏసీ", "to": "గాంధీ నగర్", "pay": "online"}
    w = Way()
    w.go("customer", "ఏసీ ఆన్ అవుతోంది, చల్లగా రావట్లేదు. గాంధీ నగర్", [use("tell", given)], OK)
    assert w.job["stage"] == "slip" and not w.job["pay"] and "How they pay is not written" in str(w.brain.seen[1][2])
    for words in ("ఏసీ, గాంధీ నగర్, ఆన్‌లైన్‌లో ఇస్తా", "ఏసీ, గాంధీ నగర్, ఫోన్ పే", "ఏసీ, గాంధీ నగర్ ఆన్ లైన్"):
        w = Way()
        w.go("customer", words, [use("tell", given)], OK)
        assert w.job["pay"] == "online", words


@pytest.mark.parametrize("words, stage", [("పర్లేదు, కోక్ లేకుండానే పంపండి", "finding"), ("అంటే ఇడ్లీ ఒక్కటే వస్తుందా?", "slip")])
def test_send_it_without_that_is_their_yes_to_what_is_left(words, stage):
    w = Way()
    shop = {"name": "టిఫిన్స్", "items": [{"name": "ఇడ్లీ", "rupees": 40}, {"name": "కోక్", "rupees": 40}]}
    w.go("customer", "ఇడ్లీ, కోక్ గాంధీ నగర్‌కి", [use("open_shop", shop)], [use("tell", {"way": "order", "to": "గాంధీ నగర్"}, 2)], [use("take", {"lines": [{"name": "ఇడ్లీ", "qty": 2}, {"name": "కోక్", "qty": 1}]}, 3)], OK)
    w.go("customer", "అవును")
    w.go("shop", "కోక్ లేదు", [use("shop_says", {"missing": ["కోక్"]})], OK)
    w.go("customer", "", enter=True)
    w.go("customer", words, [use("take", {"lines": [{"name": "ఇడ్లీ", "qty": 2}]})], OK, [use("answer", {"says": "asks"}, 2)], OK)
    assert w.job["stage"] == stage and w.job["shop_ok"]


def test_a_thing_taken_off_is_not_told_to_the_one_who_brings_it():
    job = {**dt.new_job(), "way": "order", "what": "ఇడ్లీ 2, కోక్ 1", "to": "గాంధీ నగర్", "lines": [{"name": "ఇడ్లీ", "qty": 2, "rupees": 40}], "km": 3.0, "stage": "finding", "vehicle": "parcel_bike"}
    job["prices"], job["person"] = dt.price_of(job, "parcel_bike"), dict(dt.PEOPLE[0])
    assert "కోక్" not in dt.job_words(job, "worker", "te") and "కోక్" not in str(dt.papers(job, "worker", "te")) and "ఇడ్లీ" in str(dt.papers(job, "worker", "te"))


@pytest.mark.parametrize("words", ["ఒప్పుకుంటున్నాను", "సరే చేస్తానండి", "ఈ పని తీసుకుంటాను", "వస్తాను.", "I accept", "आ रहा हूँ"])
def test_a_worker_who_takes_it_is_never_left_waiting(words):
    w = ride()
    w.go("customer", "అవును")
    w.go("worker", "", enter=True)
    w.go("worker", words)
    assert w.job["stage"] == "coming" and w.job["code"]


@pytest.mark.parametrize("words", ["రాను", "వస్తాను కానీ 500 కావాలి", "చేస్తానా?", "రేపు వస్తాను", "చేయను", "ఎంత ఇస్తారు"])
def test_what_is_not_a_plain_yes_goes_to_the_model(words):
    assert not dt.takes_it(words)


# ---------------------------------------------------------- what the talks with the real model showed (2026-12-28) --
AC = {"way": "visit", "what": "స్ప్లిట్ ఏసీ చల్లగా రావట్లేదు", "worker_called": "ఏసీ మెకానిక్"}


def test_how_they_pay_is_no_yes_to_the_slip():
    w = Way()
    w.go("customer", "ఏసీ చల్లగా రావట్లేదు, మా ఇల్లు గాంధీ నగర్ రెండో లైన్", [use("tell", {**AC, "to": "గాంధీ నగర్ రెండో లైన్"})], OK)
    assert w.job["stage"] == "slip"
    w.go("customer", "ఆన్‌లైన్‌లో ఇస్తాను", [use("tell", {"way": "visit", "pay": "online"}), use("answer", {"says": "yes"}, 2)], [say("స్లిప్ చూసి అవును అనండి.")])
    assert w.job["stage"] == "slip" and w.job["pay"] == "online"
    w.go("customer", "సరే పంపండి", [use("answer", {"says": "yes"})], OK)
    assert w.job["stage"] == "finding"
    assert not dt.only_pay("అవును, క్యాష్ ఇస్తాను") and not dt.only_pay("రెండో అంతస్తు") and dt.only_pay("క్యాష్, వెయ్యి ఇస్తా")


def test_a_place_written_as_a_note_is_their_place():
    w = Way()
    w.go("customer", "ఏసీ చల్లగా రావట్లేదు, మా ఇల్లు గాంధీ నగర్ రెండో లైన్, గుడి దగ్గర", [use("tell", {**AC, "note": "గాంధీ నగర్ రెండో లైన్, గుడి దగ్గర"})], OK)
    assert w.job["stage"] == "slip" and w.job["to"] == "గాంధీ నగర్ రెండో లైన్, గుడి దగ్గర" and not w.job["note"]


def test_a_bike_is_enough_for_a_parcel():
    w = Way()
    w.go("customer", "చీరలు బెంజ్ సర్కిల్ నుంచి గుణదల చర్చి దగ్గరకి పంపాలి, బైక్ చాలు", [use("tell", {"way": "parcel", "what": "చీరలు", "from": "బెంజ్ సర్కిల్", "to": "గుణదల చర్చి దగ్గర", "km": 6, "vehicle": "bike"})], OK)
    assert w.job["stage"] == "slip" and w.job["vehicle"] == "parcel_bike"


def test_what_came_wrong_reaches_the_agency():
    job = {**dt.new_job(), "way": "order", "stage": "over", "person": dict(dt.PEOPLE[0]), "paid": {"by": "cash", "rupees": 495, "given": 1000}}
    assert dt.went_wrong(job, "ఒక బిర్యానీ చల్లగా, సగమే ఉంది") and dt.went_wrong(job, "కూర కారిపోయింది")
    assert not dt.went_wrong(job, "చాలా బాగుంది") and not dt.went_wrong({**job, "way": "visit"}, "ఇప్పుడు చల్లగా వస్తోంది") and not dt.went_wrong({**job, "stage": "coming"}, "ఇంకా రాలేదు")
    w = Way()
    w.state = {"job": job}
    w.go("customer", "ఒక బిర్యానీ చల్లగా, సగమే ఉంది", [say("క్షమించండి.")], [use("trouble", {"words": "ఒక బిర్యానీ చల్లగా, సగమే ఉంది"})], [say("క్షమించండి, ఏజెన్సీకి చెప్పాను.")])
    assert w.job["trouble"]["state"] == "open" and w.job["trouble"]["from"] == "customer"


def test_send_it_without_that_is_a_yes_to_what_is_left():
    job = {**dt.new_job(), "way": "order", "stage": "slip", "what": "బిర్యానీ", "to": "రింగ్ దగ్గర", "km": 3.0, "vehicle": "parcel_bike", "shop": {"name": "బిర్యానీ హౌస్", "items": [{"name": "బిర్యానీ", "rupees": 220}]},
           "lines": [{"name": "బిర్యానీ", "qty": 2, "rupees": 220}], "shop_ok": True, "slip_note": "షాప్‌లో లేనిది: కూల్ డ్రింక్", "pay": "cash"}
    job["prices"] = dt.price_of(job, "parcel_bike")
    no = {"says": "no", "words": "కూల్ డ్రింక్ లేకుండానే పంపండి"}
    sent, _, _ = dt.act("answer", no, job, "customer", "పర్లేదు, కూల్ డ్రింక్ లేకుండానే పంపండి", "te", "పర్లేదు, కూల్ డ్రింక్ లేకుండానే పంపండి", "slip")
    assert sent["stage"] == "finding"
    left, _, _ = dt.act("answer", {"says": "no"}, job, "customer", "వద్దు, ఏమీ వద్దు", "te", "వద్దు, ఏమీ వద్దు", "slip")
    assert left["stage"] == ""
