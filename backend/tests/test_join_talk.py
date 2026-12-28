"""A business joins ASKODOX by a talk (owner 2026-12-25): the AI writes, code keeps out what nobody said, only the last paper is fixed."""
from __future__ import annotations

import base64
import io

import pytest

from app.services import business_kit
from app.services import join_talk as jt
from app.services import shopkeeper_talk as st

TOLD = "మాది శ్రీ సాయి హాస్పిటల్, ఉయ్యూరు. డాక్టర్ రమేష్ గారు ఎముకల డాక్టర్, ఉదయం 9 నుంచి 1, ఫీజు 300, ఒక్కొక్కరికి 10 నిమిషాలు"
HOSPITAL = {"kind": "hospital", "name": "శ్రీ సాయి హాస్పిటల్", "town": "ఉయ్యూరు", "customer_called": "పేషెంట్", "paper_called": "ఓపీ చీటీ",
            "troubles": [{"trouble": "ఉదయం రద్దీ", "help": "ఓపీ నంబర్ ఫోన్ నుంచే"}],
            "people": [{"name": "డాక్టర్ రమేష్", "what": "ఎముకల డాక్టర్", "days": "సోమ - శని", "hours": "ఉదయం 9 - 1", "fee": 300, "minutes": 10}]}


def use(name, given=None, n=1):
    return {"type": "tool_use", "id": f"t{n}", "name": name, "input": given or {}}


def say(text):
    return {"type": "text", "text": text}


class Brain:
    def __init__(self, *rounds):
        self.rounds, self.seen = list(rounds), []

    def __call__(self, *, system, tools, messages):
        self.seen.append((system, [dict(m) for m in messages]))
        step = self.rounds.pop(0)
        if isinstance(step, Exception):
            raise step
        return {"content": step, "usage": {"input_tokens": 10, "output_tokens": 5}}


def registered():
    first = jt.turn({}, TOLD, ask=Brain([use("write", HOSPITAL)], [use("show_paper")], [say("ఒకసారి చూసి అవును అనండి.")]))
    return jt.turn(first["state"], "అవును", ask=Brain([say("చాలా సంతోషం! ఇక మీ పేషెంట్లు ఫోన్ నుంచే ఓపీ నంబర్ తీసుకోవచ్చు.")]))


def test_every_way_of_working_of_the_kit_is_ready_to_join():
    assert set(business_kit.FLOWS) <= set(jt.COVER) and set(business_kit.FLOWS) <= set(jt.NOT_YET)
    for kind in (s for c in business_kit.categories() for s in c["subs"]):
        words = jt.kind_words({**jt.new_file(), "kind": kind["key"]})
        assert "COVERS" in words and jt.COVER[str(kind["flows"][0])][:20] in words


def test_a_hospital_joins_and_only_its_own_yes_registers_it():
    brain = Brain([say("thinking"), use("write", HOSPITAL)], [use("show_paper")], [say("ఒకసారి చూసి అవును అనండి.")])
    done = jt.turn({}, TOLD, ask=brain)
    paper = done["paper"]
    assert (paper["state"], paper["name"], paper["kind"], paper["people"][0]["fee"]) == ("open", "శ్రీ సాయి హాస్పిటల్", "హాస్పిటల్", 300)
    assert paper["open"] == ["వీధి, అడ్రస్"] and done["reply"] == "ఒకసారి చూసి అవును అనండి."
    assert "OP" in brain.seen[1][0] and "lab or scan reports" in brain.seen[1][0] and "Aarogyasri" in brain.seen[1][0]  # what it covers comes once the kind is known
    assert "easier for THEM" in str(brain.seen[1][1][-1])
    after = jt.turn(done["state"], "అవును", ask=Brain([say("సంతోషం!")]))
    assert after["paper"]["state"] == "done" and after["state"]["paper"] == "done"


def test_the_yes_never_waits_for_the_model():
    done = jt.turn({}, TOLD, ask=Brain([use("write", HOSPITAL)], [use("show_paper")], [say("చూడండి.")]))
    after = jt.turn(done["state"], "ఔను సరే", yes=True, ask=Brain(RuntimeError("down")))
    assert after["paper"]["state"] == "done" and after["reply"]


def test_what_nobody_said_is_not_written():
    file, refused = jt.write({}, {**HOSPITAL, "people": [{"name": "Dr. సుధాకర్", "fee": 500}, {"name": "డాక్టర్ రమేష్", "fee": 500, "what": "ఎముకలు"}]}, TOLD.replace("ఒక్కొక్కరికి 10", ""))
    assert [p["name"] for p in file["people"]] == ["డాక్టర్ రమేష్"] and file["people"][0]["fee"] == 0
    assert len(refused) == 2
    photo, none = jt.write({}, {"people": [{"name": "Dr. సుధాకర్", "fee": 500}]}, "ఈ బోర్డు చూడండి", photo=True)
    assert photo["people"][0]["fee"] == 500 and none == []
    words, none = jt.write({}, {"people": [{"name": "రమేష్", "fee": 300}]}, "రమేష్ గారికి మూడు వందలు")
    assert words["people"][0]["fee"] == 300 and none == []


def test_a_change_goes_into_the_same_row_and_a_wrong_one_goes_out():
    file, _ = jt.write({}, {**HOSPITAL, "facts": [{"label": "ఎమర్జెన్సీ", "value": "ఉంది"}]}, TOLD)
    file, _ = jt.write(file, {"people": [{"name": "రమేష్", "fee": 400}], "facts": [{"label": "ఎమర్జెన్సీ", "value": "24 గంటలు"}]}, "ఫీజు 400")
    assert len(file["people"]) == 1 and file["people"][0]["fee"] == 400 and file["people"][0]["hours"] == "ఉదయం 9 - 1"
    assert file["facts"] == [{"label": "ఎమర్జెన్సీ", "value": "24 గంటలు"}]
    file, _ = jt.write(file, {"take_out": ["Dr. రమేష్", "ఎమర్జెన్సీ"]}, "ఆయన మానేశారు")
    assert file["people"] == [] and file["facts"] == []


def test_no_paper_without_a_name_and_no_registered_before_the_yes():
    brain = Brain([use("write", {"kind": "hospital"})], [use("show_paper")], [say("మీ హాస్పిటల్ రిజిస్టర్ అయ్యింది!")], [say("బోర్డు మీద పేరు ఏమని ఉంటుంది?")])
    done = jt.turn({}, "మాది హాస్పిటల్", ask=brain)
    assert done["paper"] is None and done["reply"] == "బోర్డు మీద పేరు ఏమని ఉంటుంది?"
    assert "before their yes" in brain.seen[3][0]


@pytest.mark.parametrize("bad", ["మీ ఆధార్ నంబర్ చెప్పండి.", "నెలకి ₹999 మాత్రమే.", "పేరు? ఊరు? టైమింగ్స్?", "సంతోషం Sunitha గారు."])
def test_words_that_may_not_go_out_are_said_again(bad):
    done = jt.turn({}, "మాది హాస్పిటల్", ask=Brain([say(bad)], [say("మీ హాస్పిటల్ ఎక్కడ ఉంది?")]))
    assert done["reply"] == "మీ హాస్పిటల్ ఎక్కడ ఉంది?"


def test_the_paper_waits_once_for_their_trouble():
    plain = {k: v for k, v in HOSPITAL.items() if k != "troubles"}
    brain = Brain([use("write", plain)], [use("show_paper")], [say("రోజులో మీకు ఎక్కువ ఇబ్బంది ఏంటి?")])
    done = jt.turn({}, TOLD, ask=brain)
    assert done["paper"] is None and "what troubles them" in str(brain.seen[2][1][-1])
    assert jt.turn(done["state"], "ఇక చాలు", ask=Brain([use("show_paper")], [say("చూడండి.")]))["paper"]["state"] == "open"
    at_once = Brain([use("write", plain)], [use("show_paper", {"they_want_to_finish": True})], [say("చూడండి.")])
    assert jt.turn({}, TOLD, ask=at_once)["paper"]["state"] == "open"


def test_an_english_thought_between_the_words_is_left_out():
    assert st.without_thoughts("Sorry, the shop is already open. Dr. అనిల్ గారు ఉంటారు. బాబు వయసు ఎంత?", "te") == "Dr. అనిల్ గారు ఉంటారు. బాబు వయసు ఎంత?"
    done = jt.turn({}, "మాది హాస్పిటల్", ask=Brain([say("Written.")], [say("సంతోషం అండి.")]))
    assert done["reply"] == "సంతోషం అండి."


def test_a_silent_model_loses_nothing_that_was_told():
    beside = Brain([say("చాలా సంతోషం అండి. ఇంకా ఎవరు ఉన్నారు?"), use("write", HOSPITAL)], [], [], [], [])
    done = jt.turn({}, TOLD, ask=beside)
    assert done["reply"] == "చాలా సంతోషం అండి. ఇంకా ఎవరు ఉన్నారు?" and done["file"]["name"]
    done = jt.turn({}, TOLD, ask=Brain([use("write", HOSPITAL)], [], [], [], []))
    assert done["reply"] and done["state"]["file"]["people"]
    with pytest.raises(RuntimeError):
        jt.turn({}, "హలో", ask=Brain([], [], [], []))


def test_a_question_of_theirs_is_answered_first():
    brain = Brain([say("ఉంటుంది అండి.")])
    jt.turn({}, "ఇది యాప్‌లో ఉంటుందా?", ask=brain)
    assert "Answer exactly that first" in brain.seen[0][0] and "Answer exactly" not in str(brain.seen[0][1])


def test_not_a_clerk_and_no_wish_of_the_models_own():
    log = [{"who": "seller", "text": "పేరు రాసుకున్నాను. ఇప్పుడు చెప్పండి, ఊరు ఏది?"}]
    assert jt.less_clerk("చిరునామా రాసుకున్నాను. ఇప్పుడు చెప్పండి, ఏ రోజులు తెరుస్తారు?", log) == "ఏ రోజులు తెరుస్తారు?"
    assert jt.less_clerk("సరే, రాసుకున్నాను.", log) == "సరే, రాసుకున్నాను."
    named = [{"who": "seller", "text": "మనోహర్ గారు, పేరు ఏమిటి?"}]
    assert jt.less_clerk("మనోహర్ గారు, మటన్ కిలో ఎంత అమ్ముతారు?", named) == "మటన్ కిలో ఎంత అమ్ముతారు?"
    file, refused = jt.write({}, {"wishes": ["పించ్ వెరి వారికి కిలో ప్రాంతాల రేటు కాదు", "ల్యాబ్ రిపోర్టులు పేషెంట్ ఫోన్‌కి"]}, "ల్యాబ్ రిపోర్టులు పేషెంట్ల ఫోన్‌కి వెళ్తే బాగుండు")
    assert file["wishes"] == ["ల్యాబ్ రిపోర్టులు పేషెంట్ ఫోన్‌కి"] and len(refused) == 1


def test_the_file_comes_back_with_the_writing_and_rules_never_stand_beside_their_words():
    brain = Brain([use("write", HOSPITAL)], [say("సంతోషం.")])
    done = jt.turn({}, TOLD, ask=brain)
    assert "THE FILE so far" in str(brain.seen[1][1][-1]) and "fee ₹300" in str(brain.seen[1][1][-1]) and "THE FILE so far" not in brain.seen[1][0]
    long = {**done["state"], "messages": done["state"]["messages"] * 60}
    later = Brain([say("సరేనండి.")])
    jt.turn(long, "ఇంకోటి", ask=later)
    assert "THE FILE so far" in later.seen[0][0] and later.seen[0][1][-1]["content"] == "ఇంకోటి"


def test_a_yes_in_their_own_words_registers_it():
    done = jt.turn({}, TOLD, ask=Brain([use("write", HOSPITAL)], [use("register")], [use("show_paper")], [say("చూడండి.")]))
    assert done["paper"]["state"] == "open"  # nothing is registered before they saw it
    after = jt.turn(done["state"], "మిగతావన్నీ సరిగ్గానే ఉన్నాయి, అవును", ask=Brain([use("register")], [say("సంతోషం!")]))
    assert after["paper"]["state"] == "done"
    twice = Brain([use("register")], [say("సంతోషం!")])  # the button's yes registered it, the model does it once more
    assert jt.turn(done["state"], "అవును", ask=twice)["reply"] == "సంతోషం!" and "registered already" in str(twice.seen[1][1][-1])


def test_a_photo_is_seen_once():
    picture = {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": "QUJD"}}
    brain = Brain([use("write", {"people": [{"name": "Dr. సుధాకర్", "what": "కళ్ళ డాక్టర్", "fee": 250}]})], [say("రాసుకున్నాను.")])
    done = jt.turn({"file": jt.new_file()}, "", photo=picture, ask=brain)
    assert brain.seen[0][1][-1]["content"][0] == picture
    assert done["state"]["file"]["people"][0]["fee"] == 250 and "QUJD" not in str(done["state"]["messages"])


def test_the_owner_walks_into_his_own_hospital_as_a_patient():
    done = registered()
    early = jt.turn({}, "మాది హాస్పిటల్", ask=Brain([use("go_in_as_customer")], [say("ముందు కొంచెం చెప్పండి.")]))
    assert early["go"] is False
    came = jt.turn(done["state"], "పేషెంట్‌గా చూస్తాను", ask=Brain([use("go_in_as_customer")], [say("మీ హాస్పిటల్ తెరుచుకుంటోంది.")]))
    assert came["go"] is True
    shelf = jt.shelf_from(done["state"]["file"])
    assert (shelf["goods"][0]["name"], shelf["goods"][0]["price"], shelf["person_called"], shelf["paper_called"]) == ("డాక్టర్ రమేష్, ఎముకల డాక్టర్", 300, "పేషెంట్ పేరు", "ఓపీ చీటీ")

    class Seller(Brain):
        def __call__(self, *, system, tools, messages, force="", quiet=False):
            return super().__call__(system=system, tools=tools, messages=messages)

    more = {"add": True, "shop_name": "శ్రీ సాయి హాస్పిటల్", "shop_kind": "hospital", "goods": [{"name": "Dr. New", "price": 100}]}
    seller = Seller([use("open_shop", more)], [say("నమస్తే అండి! శ్రీ సాయి హాస్పిటల్‌కి స్వాగతం. ఎలా సాయం చేయను?")])
    inside = st.turn({"shelf": shelf}, "", ask=seller, enter=True)
    assert "always with `turn`" in seller.seen[0][0] and "JOINED ASKODOX" in seller.seen[0][0] and "Nothing can be added" in str(seller.seen[1][1])
    assert len(inside["state"]["shelf"]["goods"]) == 1 and inside["shop"] == "శ్రీ సాయి హాస్పిటల్"


def test_the_route(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient
    from PIL import Image

    from app.api.app_factory import create_app
    from app.api.routes import in_app_deal, test_runs

    app = create_app()
    client = TestClient(app)
    monkeypatch.setattr(in_app_deal, "_authenticated_app_user", lambda request: "app-phone-9000000001")
    monkeypatch.setattr(test_runs, "who_tests", lambda request, user: (False, False))
    assert client.post("/api/me/join-talk", json={"enter": True}).status_code == 403
    monkeypatch.setattr(test_runs, "who_tests", lambda request, user: (True, False))
    assert client.post("/api/me/join-talk", json={"text": " "}).status_code == 422
    app.state.container.universal_ai_assistant_service.anthropic_api_key = "x"
    rounds = [[use("write", HOSPITAL)], [use("show_paper")], [say("చూడండి.")]]
    monkeypatch.setattr(st, "asker", lambda service: Brain(*rounds))
    out = io.BytesIO()
    Image.new("RGB", (40, 30), "white").save(out, "JPEG")
    first = client.post("/api/me/join-talk", json={"text": TOLD, "photo": base64.b64encode(out.getvalue()).decode()}).json()
    assert first["paper"]["state"] == "open" and first["go"] is False
    visit = {"enter": True, "from_join": first["talk_id"]}
    assert client.post("/api/me/shopkeeper-talk", json=visit).status_code == 404  # no yes yet
    rounds = [[say("సంతోషం.")]]
    assert client.post("/api/me/join-talk", json={"text": "అవును", "talk_id": first["talk_id"]}).json()["paper"]["state"] == "done"
    assert client.post("/api/me/shopkeeper-talk", json={"text": "హాయ్", "talk_id": first["talk_id"]}).status_code == 404  # not a buyer's talk

    class Seller(Brain):
        def __call__(self, *, system, tools, messages, force="", quiet=False):
            return super().__call__(system=system, tools=tools, messages=messages)

    monkeypatch.setattr(st, "asker", lambda service: Seller([say("నమస్తే అండి! శ్రీ సాయి హాస్పిటల్‌కి స్వాగతం.")]))
    inside = client.post("/api/me/shopkeeper-talk", json=visit).json()
    assert inside["shop"] == "శ్రీ సాయి హాస్పిటల్" and inside["reply"].startswith("నమస్తే")


def test_not_there_yet_comes_with_the_way_that_works_today():
    file, _ = jt.write({}, {"wishes": [{"wish": "ఇన్సూరెన్స్ క్లెయిమ్ పెట్టడం", "today": "మీ ఇన్సూరెన్స్ డెస్క్ మనిషి పెడతారు"}]}, "ఇన్సూరెన్స్ క్లెయిమ్ కూడా పెట్టాలి")
    assert file["wishes"] == ["ఇన్సూరెన్స్ క్లెయిమ్ పెట్టడం"]
    assert jt.paper_of({**jt.new_file(), **file}, "open")["wishes"] == ["ఇన్సూరెన్స్ క్లెయిమ్ పెట్టడం\nఇప్పటికి ఇలా: మీ ఇన్సూరెన్స్ డెస్క్ మనిషి పెడతారు"]
