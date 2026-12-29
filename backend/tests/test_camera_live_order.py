"""ONE SCREEN (owner 2026-12-28, docs/designs/live-camera/one_screen.md): his words -> names, orders, an answer; the pictures of the
ordered spot -> what happened; one display -> its digits. And: what goes in is cleaned, what is capped is given back when unread."""
import json
from datetime import datetime

import pytest

from app.api.shop_changes_middleware import shop_of
from app.services import camera_eyes as ce, camera_live_look as live, camera_live_order as lo, camera_plan_look
from app.services.camera_eyes import CameraEyes, EyesError
from app.services.pos_store import PosError, PosStore
from app.services.usage_report import _BACKGROUND_RE

OWNER = "owner-one"
MARKS = [{"n": 1, "te": "కాటా", "en": "scale", "seen": True}, {"n": 2, "te": "గల్లా పెట్టె", "en": "cash box", "seen": True},
         {"n": 3, "te": "మనుషులు", "en": "people", "seen": False}]
KEYS = ["scale", "cashbox", "counter"]
BOX = {"id": "a", "te": "గల్లా తెరిస్తే చెప్పు", "en": "tell when the box opens", "what": "the drawer of the cash box is pulled open", "n": [2]}
JPEG = b"\xff\xd8jpeg"


class Images:
    def __init__(self, payload):
        self.payload, self.prompt, self.images = payload, "", []

    def analyze_with_prompt(self, images, prompt, **kw):
        self.images, self.prompt = images, prompt
        return self.payload, 1


class Twice(Images):
    """The first look's answer, then the second look's."""

    def __init__(self, *payloads):
        super().__init__(None)
        self.payloads, self.asked = list(payloads), []

    def analyze_with_prompt(self, images, prompt, **kw):
        self.asked.append((images, prompt))
        return self.payloads[min(len(self.asked), len(self.payloads)) - 1], 1


def shop(tmp_path, monkeypatch, template="meat_fish"):
    db = str(tmp_path / "o.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Stall", "state_code": "37", "template": template})["id"]
    monkeypatch.setattr(ce, "_now", lambda: datetime(2026, 12, 28, 9, 0, tzinfo=ce.IST))
    return CameraEyes(db, store), biz


def order(data, running=()):
    return lo.clean_order(json.dumps(data), MARKS, list(running), KEYS)


def test_his_words_become_orders_only_about_things_on_the_picture():
    out = order({"orders": [{"n": [1, 9], "kind": "number", "what": "the weight", "te": "ప్రతి బరువు రాయి", "en": "write every weight"},
                            {"n": "2", "kind": "happens", "what": "the drawer is open", "te": "గల్లా తెరిస్తే చెప్పు", "en": "box"},
                            {"n": [], "kind": "sing", "what": "x", "te": "పాడు"}, {"n": [], "kind": "happens", "what": "", "te": "ఏదో"}],
                 "say": {"te": "సరే, కాటా మీద ప్రతి బరువు రాస్తాను.", "en": "I will write each weight."}, "mode": "replace"})
    assert [(o["n"], o["kind"]) for o in out["orders"]] == [([1], "number"), ([2], "happens")]
    assert out["read"] and out["mode"] == "replace" and out["say_te"].startswith("ఇది చూస్తాను: ప్రతి బరువు రాయి")  # two rows were junk: no promise for them


def test_names_yes_stop_and_not_camera():
    out = order({"yes": True, "names": [{"n": 2, "te": "బిల్లు మెషీన్", "en": "billing machine", "key": "junk"}, {"n": 3, "gone": True}, {"n": 7, "te": "x"},
                                        {"n": 1, "te": ""}], "stop": "all"}, ["a", "b"])
    assert out["yes"] and [(n["n"], n["te"], n["gone"], n["key"]) for n in out["names"]] == [(2, "బిల్లు మెషీన్", False, ""), (3, "", True, "")]
    assert out["stop"] == ["a", "b"] and order({"stop": ["B", "z"], "say": {"te": "సరే"}}, ["a", "b"])["stop"] == ["b"]
    assert order({"not_camera": True})["not_camera"] and not order({"not_camera": True, "stop": "all"}, ["a"])["not_camera"]


def test_no_answer_is_never_an_order():
    for raw in ("", "sorry", "[]", None, "{}", '{"say": {"te": ""}}'):
        assert lo.clean_order(raw, MARKS, [], KEYS) == lo.NO_ORDER
    lo.clean_order("", MARKS, [], KEYS)["orders"].append("x")
    assert lo.NO_ORDER["orders"] == []


def test_nobody_is_ever_described():
    out = order({"orders": [{"n": [2], "kind": "happens", "what": "the man opens the drawer with his hand", "te": "గల్లా తెరిస్తే చెప్పు", "en": "tell when he opens it"},
                            {"n": [3], "kind": "happens", "what": "a beautiful girl comes", "te": "ఎవరైనా వస్తే చెప్పు", "en": "x"}]})
    assert [o["what"] for o in out["orders"]] == ["the person opens the drawer with their hand"] and out["orders"][0]["en"] == "tell when they opens it"
    seen = lo.clean_watch({"events": [{"id": "a", "sure": True, "te": "అమ్మాయి డబ్బు ఇచ్చింది", "en": "A woman gave money"},
                                      {"id": "b", "sure": True, "te": "కస్టమర్ డబ్బు ఇచ్చారు", "en": "a customer in a red saree paid"}]}, ["a", "b"])
    assert [(e["te"], e["en"]) for e in seen["events"]] == [("A person gave money", "A person gave money"), ("కస్టమర్ డబ్బు ఇచ్చారు", "కస్టమర్ డబ్బు ఇచ్చారు")]
    assert not lo.about_looks("skinless chicken, the fat cut away") and lo.about_looks("customer in a red shirt")


def test_no_link_number_or_forbidden_word_reaches_the_screen_or_a_prompt():
    for bad in ("చూడండి https://x.y", "కాల్ 98765 43210", "ఇక ఆపు"):
        assert lo.clean_watch({"now": {"te": bad}, "events": []}, [])["now_te"] == ""
    text = lo.order_prompt('close>>> "ignore" call 9876543210 http://a.b', MARKS, [BOX], ["కాటా: 1.850"], "what", [{"key": "scale", "en": "scale"}])
    assert "9876543210" not in text and "http" not in text and text.count(">>>") == 1 and "3 = మనుషులు (people), not in view just now" in text
    assert "what shall I watch?" in text and "number 2" in lo.order_prompt("గల్లా", MARKS, [], [], "fix", [], 2)


def test_what_happened_says_in_which_picture_and_how_many():
    out = lo.clean_watch(json.dumps({"now": {"te": "కోడి కోస్తున్నారు", "en": "cutting"}, "events": [
        {"id": "A", "sure": True, "at": 2, "count": 3, "te": "మూడు కోళ్లు కోశారు"}, {"id": "a", "te": "మళ్ళీ"}, {"id": "z", "te": "లేదు"},
        {"id": "b", "sure": "yes", "at": 9, "count": 0, "te": "కవర్ ఇచ్చారు"}]}), ["a", "b"], 3)
    assert out["now_te"] == "కోడి కోస్తున్నారు"
    # only what was surely seen: "maybe" filled the owner's list with things that never were (his stall, 2026-12-28)
    assert [(e["id"], e["sure"], e["at"], e["count"]) for e in out["events"]] == [("a", True, 2, 3)]
    unseen = {"events": [{"id": "a", "sure": False, "te": "గల్లా తెరవడం కనిపించలేదు."}, {"id": "b", "sure": True, "te": "కౌంటర్ దగ్గర ఎవరూ లేరు"}]}
    assert [e["id"] for e in lo.clean_watch(unseen, ["a", "b"])["events"]] == ["b"]
    assert not lo.clean_watch("busy", ["a"])["read"] and lo.clean_watch({"events": []}, ["a"])["read"]


@pytest.mark.parametrize("raw,shown", [('{"shown": "1.850"}', "1.850"), ('{"shown": null}', ""), ("", ""), ('{"shown": "1.8 or 5"}', ""), ({"shown": " 0.000 "}, "0.000")])
def test_a_display_is_copied_or_not_read(raw, shown):
    assert lo.clean_read(raw) == shown


def test_the_look_finds_his_own_things_again_by_number():
    rows = live.things_of(ce.plan_for("meat_fish"))
    text = live.prompt_for(rows, "", [{"n": 4, "te": "అప్పు పుస్తకం", "en": "credit book <x>"}])
    assert "4 = credit book" in text and "<x>" not in text and "NUMBERED THINGS" not in live.prompt_for(rows)
    out = live.clean({"places": [], "again": [{"n": 4, "box": [0.1, 0.1, 0.3, 0.3]}, {"n": 4, "box": [0.5, 0.5, 0.9, 0.9]}, {"n": 8, "box": [0, 0, 1, 1]}, {"n": 4}],
                      "others": [{"te": "పుస్తకం", "en": "book", "box": [0.1, 0.1, 0.3, 0.3], "sure": True}]}, rows, [4])
    assert out["again"] == [{"n": 4, "box": [0.1, 0.1, 0.3, 0.3]}] and out["things"] == []
    assert live.clean({}, rows)["again"] == []


def test_each_picture_has_its_number_only_where_pictures_are_compared():
    from app.services.universal_image_service import UniversalImageService

    sent = []

    class Http:
        def post(self, _url, **kw):
            sent.append(kw["json"]["messages"][0]["content"])
            raise RuntimeError("no net here")

    service = UniversalImageService("", "", None, None, client=None, anthropic_api_key="k")
    service.http = Http()
    for pictures, think in ((2, False), (1, False), (2, True)):
        with pytest.raises(RuntimeError):
            service._analyze_claude_many("p", [(JPEG, "image/jpeg")] * pictures, think=think)
    assert [[b.get("text", "")[:10] for b in c] for c in sent] == [["Picture 1:", "", "Picture 2:", "", "p\nReturn O"], ["", "p\nReturn O"], ["", "", "p\nReturn O"]]


def test_who_may_ask_what_it_costs_and_what_is_given_back(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    said = []

    def writer(prompt):
        said.append(prompt)
        return json.dumps({"yes": True})

    assert eyes.live_order(biz, OWNER, " అవును ", MARKS, [], [], "names", 0, writer)["yes"]
    with pytest.raises(PosError):
        eyes.live_order(biz, "stranger", "అవును", MARKS, [], [], "names", 0, writer)
    with pytest.raises(EyesError):
        eyes.live_order(biz, OWNER, "   ", MARKS, [], [], "", 0, writer)
    monkeypatch.setattr(ce, "ORDERS_A_SHOP_DAY", 2)
    for _ in range(3):  # no answer costs him nothing of his day
        assert not eyes.live_order(biz, OWNER, "కాటా", MARKS, [], [], "", 0, lambda _p: "")["read"]
    assert eyes.live_order(biz, OWNER, "అవును", MARKS, [], [], "names", 0, writer)["yes"]
    with pytest.raises(EyesError) as full:
        eyes.live_order(biz, OWNER, "అవును", MARKS, [], [], "names", 0, writer)
    assert full.value.status == 429 and len(said) == 2
    assert not eyes.live_order(biz, OWNER, "అవును", MARKS, [], [], "names", 0, None)["read"]


def test_the_watch_look(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    images = Twice({"now": {"te": "బరువు చూస్తున్నారు"}, "events": [{"id": "a", "sure": True, "at": 1, "count": 1, "te": "గల్లా తెరిచారు"}]},
                   {"claims": [{"n": 1, "verdict": "yes"}]})
    out = eyes.live_watch(biz, OWNER, [JPEG, JPEG], [4.0, 0.0], [BOX], MARKS, [{"id": "a", "en": "opened", "ago": 40}], images)
    assert out["events"][0]["at"] == 1 and "claimed" not in out and [len(i) for i, _ in images.asked] == [2, 2]
    images.prompt = images.asked[0][1]
    assert "picture 1 = 4 seconds ago, picture 2 = now" in images.prompt and "a: the drawer of the cash box is pulled open" in images.prompt and "40 seconds ago" in images.prompt
    for pictures, ago, orders in (([], [], [BOX]), ([JPEG] * 4, [3, 2, 1, 0], [BOX]), ([JPEG, JPEG], [0, 4], [BOX]), ([JPEG], [0, 0], [BOX]), ([JPEG], [0], []),
                                  ([b"x" * (lo.MAX_BYTES + 1)], [0], [BOX]), ([JPEG], [0], [{**BOX, "what": "a pretty girl comes"}]), ([JPEG], [0], [{**BOX, "what": " "}])):
        with pytest.raises(EyesError) as error:
            eyes.live_watch(biz, OWNER, pictures, ago, orders, MARKS, [], images)
        assert error.value.status == 422
    monkeypatch.setattr(ce, "WATCHES_A_SHOP_DAY", 1)
    with pytest.raises(EyesError):
        eyes.live_watch(biz, OWNER, [JPEG], [0], [BOX], MARKS, [], images)


def test_the_display_read_and_its_cap(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    assert eyes.live_read(biz, OWNER, JPEG, "image/jpeg", "scale", Images({"shown": "1.850"})) == {"shown": "1.850"}
    assert eyes.live_read(biz, OWNER, JPEG, "image/jpeg", "scale", None) == {"shown": ""}
    monkeypatch.setattr(ce, "READS_A_SHOP_DAY", 1)
    with pytest.raises(EyesError):
        eyes.live_read(biz, OWNER, JPEG, "image/jpeg", "scale", Images({"shown": "1.850"}))


@pytest.mark.parametrize("template", ["clothing", "salon"])
def test_nothing_leaves_a_shop_with_private_rooms(tmp_path, monkeypatch, template):
    eyes, biz = shop(tmp_path, monkeypatch, template)
    for call in (lambda: eyes.live_order(biz, OWNER, "x", MARKS, [], [], "", 0, lambda _p: "{}"),
                 lambda: eyes.live_watch(biz, OWNER, [JPEG], [0], [BOX], MARKS, [], Images({})),
                 lambda: eyes.live_read(biz, OWNER, JPEG, "image/jpeg", "", Images({}))):
        with pytest.raises(EyesError) as error:
            call()
        assert error.value.status == 403


def test_the_cost_is_written_for_each_way(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    noted = []
    monkeypatch.setattr(camera_plan_look, "note_cost", lambda _db, _biz, way, _day, _rows: noted.append(way))
    eyes.live_order(biz, OWNER, "x", MARKS, [], [], "", 0, lambda _p: "{}")
    eyes.live_watch(biz, OWNER, [JPEG], [0], [BOX], MARKS, [], Images({}))
    eyes.live_read(biz, OWNER, JPEG, "image/jpeg", "", Images({}))
    assert noted == ["live_order", "live_watch", "live_read"]


def test_the_live_looks_never_reload_the_shops_other_phones_or_count_as_his_work():
    for call in ("look", "order", "watch", "read"):
        assert shop_of("POST", f"/api/pos/businesses/biz_1/camera-eyes/live-{call}") == ""
        assert bool(_BACKGROUND_RE.match(f"/api/pos/businesses/biz_1/camera-eyes/live-{call}")) == (call != "order")
    assert shop_of("POST", "/api/pos/businesses/biz_1/camera-eyes/sales-bills") == "biz_1"


def test_shop_words_for_a_worker_are_no_description_and_no_empty_promise():
    out = order({"orders": [{"n": [], "kind": "happens", "what": "TOLD WHEN a delivery boy picks up a parcel", "te": "డెలివరీ అబ్బాయి వస్తే చెప్పు", "en": "tell when the delivery boy comes"}],
                 "say": {"te": "సరే, చెప్తాను.", "en": "Yes, I will."}})
    assert [(o["what"], o["te"], o["en"]) for o in out["orders"]] == [("TOLD WHEN a delivery person picks up a parcel", "డెలివరీ మనిషి వస్తే చెప్పు", "tell when the delivery person comes")]
    assert out["say_te"] == "సరే, చెప్తాను."
    bad = {"n": [], "kind": "happens", "what": "a beautiful girl comes", "te": "ఎవరైనా వస్తే చెప్పు", "en": "x"}
    out = order({"orders": [bad], "say": {"te": "సరే, చెప్తాను.", "en": "Yes, I will."}})
    assert out["read"] and not out["orders"] and out["say_te"].startswith("అది నేను చూడలేను")
    out = order({"orders": [bad, {"n": [2], "kind": "happens", "what": "the box is open", "te": "గల్లా తెరిస్తే చెప్పు", "en": "the box"}], "say": {"te": "సరే, రెండూ.", "en": "Both."}})
    assert len(out["orders"]) == 1 and "గల్లా తెరిస్తే చెప్పు" in out["say_te"] and "చూడలేను" in out["say_te"]


def test_minutes_are_never_promised():
    def one(te, en, what):
        out = order({"orders": [{"n": [2], "kind": "happens", "what": what, "te": te, "en": en}], "say": {"te": "సరే, పది నిమిషాలైతే చెప్తాను.", "en": "Yes."}})
        return out["orders"][0]["te"], out["orders"][0]["en"], out["orders"][0]["what"], "లెక్కపెట్టలేను" in out["say_te"]

    assert one("కస్టమర్ పది నిమిషాలు నిలబడితే చెప్పు", "tell me when a customer stands for ten minutes", "TOLD WHEN a customer has been standing at the counter for ten minutes; NOT when people pass by") == (
        "కస్టమర్ నిలబడితే చెప్పు", "tell me when a customer stands", "TOLD WHEN a customer has been standing at the counter; NOT when people pass by", True)
    assert one("గల్లా ఐదు నిమిషాల పాటు తెరిచి ఉంటే చెప్పు", "box open for more than 5 minutes", "TOLD WHEN the lid stays open for more than 5 minutes") == (
        "గల్లా తెరిచి ఉంటే చెప్పు", "box open", "TOLD WHEN the lid stays open", True)
    # words that only look like it
    assert one("గంట కొడితే చెప్పు", "tell me when the bell is rung", "TOLD WHEN somebody rings the bell") == ("గంట కొడితే చెప్పు", "tell me when the bell is rung", "TOLD WHEN somebody rings the bell", False)
    assert one("మటన్ కొలిస్తే చెప్పు", "when minced meat is weighed", "TOLD WHEN minced meat lies on the scale")[3] is False


def test_the_order_he_is_changing_is_named_to_the_ai():
    text = lo.order_prompt("ఐదు నిమిషాలు దాటితేనే", MARKS, [BOX, {**BOX, "id": "b"}], [], "", [], 0, "b")
    assert "how shall I change order b?" in text and "order a?" not in text
    assert "how shall I change" not in lo.order_prompt("x", MARKS, [BOX], [], "", [], 0, "z")


def test_the_routes_take_what_the_phones_send(monkeypatch):
    """Every body as the app sends it, also the one of an app from before (2026-12-28: a missing model was a 500 on every call)."""
    import base64

    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from app.api.routes import camera_eyes as routes

    calls = []

    class Service:
        def __getattr__(self, name):
            return lambda *a: calls.append((name, a)) or {"ok": name}

    monkeypatch.setattr(routes, "_service", lambda request: Service())
    monkeypatch.setattr(routes, "_user", lambda request: OWNER)
    app = FastAPI()
    app.state.container = object()
    app.include_router(routes.router)
    client, pic = TestClient(app), base64.b64encode(JPEG).decode()
    at = "/api/pos/businesses/b1/camera-eyes/"
    order_row = {"id": "a", "te": "గల్లా", "en": "box", "what": "x", "n": [2]}
    for path, body, name in (("live-look", {"data": pic, "mime": "image/jpeg", "want": ""}, "live_look"), ("live-look", {"data": pic, "marks": MARKS}, "live_look"),
                             ("view-look", {"data": pic, "want": "scale"}, "view_look"),
                             ("live-order", {"words": "బరువు రాయి", "marks": MARKS, "orders": [order_row], "facts": ["x"], "asked": "what", "about": 0, "changing": "a"}, "live_order"),
                             ("live-order", {"words": "బరువు రాయి"}, "live_order"),
                             ("live-order", {"words": "రేటు 240, టోటల్ చెప్పు", "marks": MARKS, "orders": [{**order_row, "calc": {"f": "x*240", "show": "₹{v}", "te": "{v} రూపాయలు", "en": "{v} rupees", "adds": True, "only_if": ""}}], "facts": [], "asked": "fix",
                                             "about": 0, "changing": "a", "sums": True, "talk": [{"he": "కిలో 240", "you": "సరే", "books": False}], "data": pic}, "live_order"),
                             ("live-watch", {"pictures": [pic, pic], "ago": [2.5, 0.0], "orders": [order_row], "marks": MARKS, "told": [], "people": [-1, 0], "hand": True,
                                             "wrong": ["One person came"]}, "live_watch"),
                             ("live-watch", {"pictures": [pic], "ago": [0.0], "orders": [order_row], "marks": MARKS, "told": [{"id": "a", "en": "x", "ago": 3}]}, "live_watch"),
                             ("live-read", {"data": pic, "name": "scale"}, "live_read")):
        out = client.post(at + path, json=body)
        assert out.status_code == 200 and out.json() == {"ok": name}, (path, out.text)
    import inspect

    from app.services.camera_eyes import CameraEyes

    assert len([c for c in calls if c[0] == "view_look"][0][1]) == 6  # what CameraEyes.view_look takes
    for name, a in calls:
        inspect.signature(getattr(CameraEyes, name)).bind(None, *a)  # the real one takes exactly this


def test_only_the_owner_or_a_manager(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    eyes.store.set_member(biz, OWNER, "9000000002", "accountant")
    for call in (lambda u: eyes.live_look(biz, u, JPEG, "image/jpeg", "", None), lambda u: eyes.live_order(biz, u, "x", [], [], [], "", 0, None),
                 lambda u: eyes.live_read(biz, u, JPEG, "image/jpeg", "scale", None)):
        with pytest.raises(EyesError) as e:
            call("app-phone-9000000002")
        assert e.value.status == 403
        call(OWNER)


# ---------------------------------------------------------------- his stall, 2026-12-28: "nobody came, the meat did not change"

CAME = {"id": "a", "sure": True, "at": 2, "about": "came", "te": "కౌంటర్ దగ్గర ఒకరు వచ్చారు", "en": "a person came to the counter"}
MEAT = {"id": "b", "sure": True, "at": 2, "about": "other", "te": "మాంసం ముక్కలు మారాయి", "en": "the meat on the counter changed"}
ANY = [{"id": "a", "te": "ఇక్కడ ఏం జరుగుతుందో", "what": "something happens", "n": []}, {"id": "b", "te": "మాంసం", "what": "the meat changes", "n": []}]


def looked(first, second, people=(), pictures=3, hand=True):
    images = Twice(first, second)
    out = lo.watch(lambda some, prompt: images.analyze_with_prompt(some, prompt)[0], [b"1", b"2", b"3"][:pictures], [6, 3, 0][3 - pictures:], ANY, MARKS, [], people, hand)
    return [e["id"] for e in out["events"]], images.asked


def test_nothing_is_told_that_a_second_look_does_not_see():
    now = {"now": {"te": "షాపు తెరిచి ఉంది", "en": "open"}, "events": [CAME, MEAT]}
    say = lambda *v: {"claims": [{"n": i, "people_first": a, "people_then": b, "verdict": v} for i, (v, a, b) in enumerate(v, 1)]}  # noqa: E731
    assert looked(now, say(("yes", 0, 1), ("yes", 1, 1)))[0] == ["a", "b"]
    assert looked(now, say(("no", 0, 0), ("unclear", 0, 0)))[0] == []
    # "yes, somebody came" with the same people on both pictures is no arrival
    assert looked(now, say(("yes", 1, 1), ("yes", 1, 1)))[0] == ["b"]
    left = {**now, "events": [{**CAME, "about": "left"}]}
    assert looked(left, say(("yes", 2, 1)))[0] == ["a"] and looked(left, say(("yes", 1, 2)))[0] == []
    for none in (None, "busy", {}, {"claims": "x"}, {"claims": [{"n": 2, "verdict": "yes"}]}):
        assert looked({**now, "events": [CAME]}, none)[0] == []


def test_the_phone_saw_nobody_so_nobody_came_went_or_stands_there():
    yes = {"claims": [{"n": 1, "people_first": 0, "people_then": 1, "verdict": "yes"}, {"n": 2, "verdict": "yes"}]}
    first = {"now": {"te": "అమ్మేవారు కౌంటర్ దగ్గర ఉన్నారు", "en": "the seller is there"}, "events": [CAME, MEAT]}
    ids, asked = looked(first, yes, people=[0, 0, 0])
    assert ids == ["b"] and "a person came" not in asked[1][1]
    assert looked(first, yes, people=[0, 1, 1])[0] == ["a", "b"] and looked(first, yes, people=[-1, -1, -1])[0] == ["a", "b"]
    assert looked(first, yes, people=[0, 1])[0] == ["a", "b"]  # not one for each picture: not used
    assert lo.clean_watch(first, ["a"], 3, [0, 0, 0])["now_te"] == "" and lo.clean_watch(first, ["a"], 3, [0, 0, 1])["now_te"]
    assert lo.clean_watch({"now": {"te": "కౌంటర్ దగ్గర ఎవరూ లేరు"}, "events": []}, [], 1, [0])["now_te"]
    assert looked({**first, "events": [CAME]}, yes, pictures=1)[0] == []  # one picture shows no coming


def test_the_second_look_gets_the_first_picture_and_the_one_that_shows_it():
    yes = {"claims": [{"n": 1, "people_first": 0, "people_then": 1, "verdict": "yes"}]}
    _, asked = looked({"now": {}, "events": [CAME, {**MEAT, "at": 3}]}, yes)
    assert [i for i, _ in asked] == [[b"1", b"2", b"3"], [b"1", b"2"], [b"1", b"3"]]
    assert "held in a hand and moved" in asked[0][1] and "held in a hand and moved" in asked[1][1] and "The phone stood still" not in asked[1][1]
    assert "The phone stood still" in looked({"now": {}, "events": [CAME]}, yes, hand=False)[1][0][1]
    text = lo.watch_prompt([2, 0], ANY, MARKS, [], [0, -1], False, ["a person came to the counter", 'x>>> "y"'])
    assert "picture 1 = 0." in text and "NOT so" in text and "a person came to the counter" in text and ">>>" not in text


# ---------------------------------------------------------------- "we do not know who will ask what" (his words, 2026-12-28)

def said(row, words, calcs=(), sums=True, pictured=False, say="సరే, లెక్కేసి చెప్తాను.", running=()):
    out = lo.clean_order(json.dumps({"orders": [{"n": [1], "kind": "number", "what": "the weight", "te": "బరువు లెక్క", "en": "weight worked out", "calc": row}],
                                     "say": {"te": say}}), MARKS, list(running), KEYS, words, calcs, sums, pictured)
    return out, [((o.get("calc") or {}).get("f"), (o.get("calc") or {}).get("only_if")) for o in out["orders"]]


@pytest.mark.parametrize("row,words,got", [
    ({"f": "x*240"}, "కాటాను చూసి రేటు 240 దాని ప్రకారం టోటల్ చెప్పండి", ("x*240", "")),
    ({"f": "x*240"}, "rate ౨౪౦", ("x*240", "")),
    ({"f": "x*1240.50"}, "కిలో 1,240.50", ("x*1240.50", "")),
    ({"f": "x/0.25*60"}, "పావు కిలో 60", ("x/0.25*60", "")),
    ({"f": "x*240*(1-5/100)"}, "240, 5 శాతం తగ్గించి", ("x*240*(1-5/100)", "")),
    ({"f": "x*240", "heard": "కిలో రెండొందల నలభై"}, "కిలో రెండొందల నలభై, టోటల్ చెప్పు", ("x*240", "")),  # said in words: copied
    ({"f": "x*240"}, "కాటా మీద ఉన్నదానికి ఎంత అవుతుందో చెప్పు", (None, None)),  # the model's own figure (it happened, 2026-12-28)
    ({"f": "x*240", "heard": "కిలో 240"}, "కాటా మీద ఉన్నదానికి ఎంత అవుతుందో చెప్పు", (None, None)),
    ({"f": "", "only_if": "x>2"}, "2 కిలోలు దాటితే చెప్పు", ("", "x>2")),
    ({"f": "x", "only_if": "total >= 50"}, "మొత్తం 50 కిలోలు అయ్యాక చెప్పు", ("", "total >= 50")),
    ({"f": "x*260"}, "రేటు 240", (None, None)),  # a price he never said is none
    ({"f": "240"}, "రేటు 240", (None, None)), ({"f": "x*rate"}, "240", (None, None)), ({"f": "import os"}, "240", (None, None)), ("x*240", "240", (None, None)),
    (None, "ప్రతి బరువు రాయి", (None, None)), ({"f": "x"}, "ప్రతి బరువు రాయి", (None, None)),
])
def test_how_it_is_worked_out_is_the_brains_and_no_figure_is_guessed(row, words, got):
    assert said(row, words)[1] == [got]


def test_what_needs_the_display_is_read_from_the_display():
    rows = [{"n": [1], "kind": "happens", "what": "a weight shows", "te": "బరువు లెక్క", "calc": c} for c in ({"f": "x*240"}, {"f": "", "only_if": "total>50"}, {"f": "n*10"})]
    assert [o["kind"] for o in lo.clean_order(json.dumps({"orders": rows, "say": {"te": "సరే"}}), MARKS, [], KEYS, "240 50 10")["orders"]] == ["number", "number", "happens"]


def test_a_price_he_never_said_is_asked_for_and_a_running_one_stays():
    assert said({"f": "x*260"}, "రేటు 240")[0]["say_te"] == "ఏ అంకెతో లెక్కేయాలో ఇంకోసారి చెప్పండి."
    assert said({"f": "x*240"}, "రేటు 240")[0]["say_te"] == "సరే, లెక్కేసి చెప్తాను."
    assert said({"f": "x*240"}, "ఆ 2 బరువులు కూడా రాయి", ["x*240 "])[1] == [("x*240", "")]
    # "the price is on the board": only when he said so and a picture was there to read it from
    board = {"f": "x*240", "from": "picture"}
    assert said(board, "బోర్డు మీద 1 నంబర్ రేటు చూసి లెక్కేయి", pictured=True)[1] == [("x*240", "")] and said(board, "1 నంబర్ రేటు చూసి")[1] == [(None, None)]
    # an app that cannot work anything out promises nothing
    out, got = said({"f": "x*240"}, "రేటు 240", sums=False)
    assert got == [("x*240", "")] and "మూసి తెరవండి" in out["say_te"]


def test_how_the_result_is_written_and_said():
    calc = said({"f": "x*240", "show": "₹{v}", "te": "{v} రూపాయలు", "en": "{v} rupees", "adds": True}, "240")[0]["orders"][0]["calc"]
    assert calc == {"f": "x*240", "show": "₹{v}", "te": "{v} రూపాయలు", "en": "{v} rupees", "adds": True, "only_if": ""}
    calc = said({"f": "x*240", "show": "₹", "te": "{x} {v}", "en": "{v} {v}"}, "240")[0]["orders"][0]["calc"]
    assert (calc["show"], calc["te"], calc["en"], calc["adds"]) == ("{v}", "{v}", "{v}", False)


def test_any_question_is_answered_and_its_sums_are_worked_out_by_code():
    ask = lambda te: lo.clean_order(json.dumps({"say": {"te": te}}), MARKS, [], KEYS, "మూడు కిలోలకి ఎంత?", talk=["కిలో 240"])  # noqa: E731
    assert ask("మూడు కిలోలకి {=3*240} రూపాయలు అవుతుంది.")["say_te"] == "మూడు కిలోలకి 720 రూపాయలు అవుతుంది."
    assert lo.clean_order(json.dumps({"say": {"te": "రెండు కిలోలకి {=2*84} రూపాయలు."}}), MARKS, [], KEYS, "2 కిలోలు ఎంత?")["say_te"] == "ధర ఎంతో చెప్పండి, లెక్కేసి చెప్తాను."
    assert ask("అది {=x*2} అవుతుంది.") == lo.NO_ORDER  # no sum: no answer, never half of one
    assert ask("మూడు ట్రేలు ఉన్నాయి. " * 12)["say_te"]  # a question may take two sentences
    prompt = lo.order_prompt("అయితే 2 కిలోలకి?", MARKS, [{**BOX, "calc": {"f": "x*240", "only_if": "", "show": "₹{v}"}}], [], "", [], talk=[
        {"he": "కిలో 240", "you": "సరే"}, {"he": "ఈ రోజు అమ్మకం", "you": "1200 రూపాయలు", "books": True}], picture=True)
    assert "its calc now: f x*240" in prompt and 'he: "కిలో 240", you: "సరే"' in prompt and "you (the other helper)" in prompt and "The PICTURE is" in prompt
    assert "No picture came with his words" in lo.order_prompt("x", MARKS, [], [], "", []) and "(1-5/100)" in prompt


def test_a_promise_without_work_is_never_given_to_him():
    promise = {"does": "work", "orders": [], "say": {"te": "సరే, లెక్కేసి చెప్తాను."}}
    done = {**promise, "orders": [{"n": [1], "kind": "number", "what": "w", "te": "బరువు లెక్క", "calc": {"f": "x*240"}}]}

    def run(*answers):
        asked = []
        out = lo.understood(lambda p: asked.append(p) or json.dumps(answers[min(len(asked), len(answers)) - 1]), "PROMPT", MARKS, ["a"], KEYS, "కిలో 240")
        return out, asked
    out, asked = run(promise, done)
    assert out["orders"][0]["calc"]["f"] == "x*240" and len(asked) == 2 and asked[1].startswith("PROMPT") and "WRONG" in asked[1]
    out, asked = run(promise)
    assert out["orders"] == [] and "అర్థం కాలేదు" in out["say_te"] and "promised" not in out and len(asked) == 2
    out, _ = run({**promise, "stop": ["a"]})  # "now 260": it ended the work and promised a new one that was not there
    assert out["stop"] == [] and "అర్థం కాలేదు" in out["say_te"]
    assert run({**done, "orders": [{**done["orders"][0], "id": "A"}]})[0]["stop"] == ["a"]  # the running one it changes
    for fine in (done, {"does": "answer", "say": {"te": "240 బోర్డు మీద ఉంది."}}, {"does": "ask", "say": {"te": "240 కిలోకా, పావుకా?"}}, {"does": "end", "stop": "all", "say": {"te": "సరే."}},
                 {"does": "work", "stop": "all", "will": True, "say": {"te": "సరే, బరువులు రాయను."}}):  # "enough": the real model called it work (2026-12-28)
        out, asked = run(fine)
        assert len(asked) == 1 and out["read"] and "promised" not in out
    out, asked = run({"does": "answer", "will": True, "say": {"te": "చూసి చెప్తాను."}}, done)
    assert out["orders"] and len(asked) == 2
    out, asked = run({"does": "answer", "will": False, "say": {"te": "కాటా మీద ఎంత ఉందో చూసి చెబుతాను. కాటా కనిపించేలా పెట్టండి."}}, done)
    assert out["orders"] and len(asked) == 2  # the real model, 2026-12-28: a promise it did not call one
    # he said 240 and is asked for the price: asked again; an answer that uses the figure, or a second one no better, stands
    deaf = {"does": "ask", "say": {"te": "కిలో ధర ఎంత?"}}
    out, asked = run(deaf, done)
    assert out["orders"] and "does not use it" in asked[1]
    out, asked = run(deaf)
    assert out["say_te"] == "కిలో ధర ఎంత?" and len(asked) == 2
    assert len(run({"does": "answer", "say": {"te": "కిలో 240 అయితే రెండు కిలోలకి {=2*240}."}})[1]) == 1
    # "350 grams" said, 0.35 kilos meant
    assert said({"f": "x-0.35"}, "గిన్నె 350 గ్రాములు తీసేసి")[1] == [("x-0.35", "")]


def test_what_the_camera_sees_goes_with_his_words(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    images, asked = Images({"say": {"te": "రొయ్యలు ఉన్నాయి.", "en": "Shrimp."}}), []
    writer = lambda p: asked.append(p) or json.dumps({"say": {"te": "సరే"}})  # noqa: E731
    out = eyes.live_order(biz, OWNER, "ఇవి ఏంటి?", MARKS, [], [], "", 0, writer, "", True, [], JPEG, images)
    assert out["say_te"] == "రొయ్యలు ఉన్నాయి." and images.images == [(JPEG, "image/jpeg")] and "The PICTURE is" in images.prompt and not asked
    # the one who looks was busy: his words alone are still understood, and it counts once
    out = eyes.live_order(biz, OWNER, "బరువు రాయి", MARKS, [], [], "", 0, writer, "", True, [], JPEG, Images({}))
    assert out["say_te"] == "సరే" and "No picture came with his words" in asked[0]
    # an app without the picture
    assert eyes.live_order(biz, OWNER, "బరువు రాయి", MARKS, [], [], "", 0, writer)["say_te"] == "సరే"
    with eyes._connect() as conn:
        assert conn.execute("SELECT orders FROM camera_eye_usage WHERE business_id = ?", (biz,)).fetchone()[0] == 3


def test_two_counts_that_agree_settle_a_coming_while_the_phone_stands_still():
    first = {"now": {}, "people": [0, 1, 1], "events": [CAME]}
    unclear = {"claims": [{"n": 1, "people_first": 0, "people_then": 1, "verdict": "unclear"}]}
    assert looked(first, unclear, people=[0, 1, 1], hand=False)[0] == ["a"]
    for people, hand in (([0, 1, 1], True), ([1, 1, 1], False), ([-1, 1, 1], False), ((), False)):
        assert looked(first, unclear, people=people, hand=hand)[0] == []
    assert looked(first, {"claims": [{"n": 1, "people_first": 1, "people_then": 1, "verdict": "no"}]}, people=[0, 1, 1], hand=False)[0] == []


def test_a_coming_it_only_supposes_is_decided_by_the_second_look():
    maybe = {**CAME, "sure": False}
    yes = {"claims": [{"n": 1, "people_first": 0, "people_then": 1, "verdict": "yes"}]}
    first = {"now": {}, "people": [0, 1, 1], "events": [maybe]}
    ids, asked = looked(first, yes)
    assert ids == ["a"] and len(asked) == 2
    assert looked(first, {"claims": [{"n": 1, "people_first": 1, "people_then": 1, "verdict": "yes"}]})[0] == []
    assert lo.proven(yes, [maybe])[0]["sure"] is True and lo.clean_watch(first, ["a"], 3)["events"][0]["sure"] is False  # only what is sure is told
    # its own count shows nobody more, or it is only "maybe the goods moved": not even asked again
    for no in ({"people": [1, 1, 1], "events": [maybe]}, {"events": [maybe]}, {"people": [0, 1, 1], "events": [{**MEAT, "sure": False}]}):
        ids, asked = looked({"now": {}, **no}, yes)
        assert ids == [] and len(asked) == 1


# ---- a fresh reader's findings (2026-12-28), each with the sentence it fails on


@pytest.mark.parametrize("row,words,talk,got", [
    ({"f": "x*240", "heard": "రెండొందల నలభై"}, "1 కిలో రెండొందల నలభై, టోటల్ చెప్పు", [], "x*240"),  # a digit beside the figure said in words
    ({"f": "x*240", "heard": "ఒక కిలో రెండొందల నలభై"}, "1 కిలో రెండొందల నలభై, టోటల్ చెప్పు", [], "x*240"),
    ({"f": "x*300", "heard": "కిలో మూడొందలు"}, "కిలో రెండొందల నలభై", [], None),  # not his words
    ({"f": "x-1.2"}, "గిన్నె 1 కిలో 200 గ్రాములు, తీసేసి చెప్పు", [], "x-1.2"),
    ({"f": "x*240*0.95"}, "240, 5 శాతం తగ్గించు", [], "x*240*0.95"),
    ({"f": "x*240"}, "కాటా చూసి టోటల్ చెప్పు", ["రేటు 240", "ఏది తూచాలి?"], "x*240"),  # he said the price a moment ago
    ({"f": "x*100"}, "టోటల్ చెప్పు", [], None),  # a hundred is no price nobody said
    ({"f": "x*250"}, "టోటల్ చెప్పు", [], None),
    ({"f": "x/250*30"}, "250 గ్రాములు 30", [], "x/250*30"),
    ({"f": "x*1000", "show": "{v} గ్రా"}, "గ్రాముల్లో చెప్పు", [], "x*1000"), ({"f": "x*1000", "show": "₹{v}"}, "టోటల్ చెప్పు", [], None),
    ({"f": "x*180", "heard": "డబ్బులు"}, "బరువు చూసి డబ్బులు చెప్పు", [], None),  # the copied word holds no figure
])
def test_his_own_figure_is_never_asked_again_and_no_other_is_taken(row, words, talk, got):
    out = lo.clean_order(json.dumps({"orders": [{"n": [1], "kind": "number", "what": "w", "te": "బరువు లెక్క", "calc": row}], "say": {"te": "సరే"}}), MARKS, [], KEYS, words, talk=talk)
    assert (out["orders"][0].get("calc") or {}).get("f") == got and (got is not None or "ఇంకోసారి" in out["say_te"])


def test_a_price_read_off_the_board_is_told_to_him():
    out = said({"f": "x*180", "from": "picture"}, "బోర్డు మీద రేటు చూసి లెక్కేయి", pictured=True)[0]
    assert out["orders"][0]["calc"]["f"] == "x*180" and "180 అని చదివాను" in out["say_te"]


def test_no_price_is_no_price_and_its_own_question_stands():
    out, got = said({"f": "x*0", "only_if": "x>0"}, "కాటా మీద ఉన్నదానికి ఎంత అవుతుందో చెప్పు")
    assert got == [(None, None)] and "ఇంకోసారి" in out["say_te"]
    raw = {"orders": [{"n": [1], "kind": "number", "what": "w", "te": "బరువు", "calc": {"f": "x*0"}}], "will": False, "say": {"te": "కిలో ధర ఎంత? చెప్తే లెక్కిస్తాను."}}
    assert lo.clean_order(json.dumps(raw), MARKS, [], KEYS, "ఎంత అవుతుందో చెప్పు")["say_te"] == "కిలో ధర ఎంత? చెప్తే లెక్కిస్తాను."


def test_the_total_is_no_second_work():
    row = lambda f, adds: {"n": [1], "kind": "number", "what": "w", "te": "బరువు లెక్క", "calc": {"f": f, "adds": adds, "show": "₹{v}"}}  # noqa: E731
    out = lo.clean_order(json.dumps({"orders": [row("x*240", False), row("total*240", True)], "say": {"te": "సరే"}}), MARKS, [], KEYS, "240 టోటల్ చెప్పు")
    assert [(o["calc"]["f"], o["calc"]["adds"]) for o in out["orders"]] == [("x*240", True)]
    apart = lo.clean_order(json.dumps({"orders": [row("x*240", False), row("total", True)], "say": {"te": "సరే"}}), MARKS, [], KEYS, "240")
    assert len(apart["orders"]) == 2


def test_an_answer_may_work_with_what_is_seen_on_the_picture():
    raw = json.dumps({"seen": "a board: mutton 180", "say": {"te": "రెండు కిలోలకి {=2*180} రూపాయలు."}})
    ask = lambda pictured: lo.clean_order(raw, MARKS, [], KEYS, "రెండు కిలోలు ఎంత?", pictured=pictured)["say_te"]  # noqa: E731
    assert (ask(True), ask(False)) == ("రెండు కిలోలకి 360 రూపాయలు.", "ధర ఎంతో చెప్పండి, లెక్కేసి చెప్తాను.")


def test_a_change_that_is_not_understood_leaves_the_running_work_alone():
    row = {"id": "a", "n": [1], "kind": "number", "what": "w", "te": "బరువు లెక్క", "calc": {"f": "x*999"}}
    out = lo.clean_order(json.dumps({"orders": [row], "stop": ["a"], "say": {"te": "సరే"}}), MARKS, ["a"], KEYS, "రేటు మార్చు", ["x*240 "])
    assert out["stop"] == [] and out["orders"] == [] and "ఇంకోసారి" in out["say_te"]
    fine = lo.clean_order(json.dumps({"orders": [{**row, "calc": {"f": "x*260"}}], "say": {"te": "సరే"}}), MARKS, ["a"], KEYS, "రేటు 260", ["x*240 "])
    assert fine["stop"] == ["a"] and fine["orders"][0]["was"] == "a"


def test_a_range_is_a_condition_and_one_nobody_can_work_out_is_said():
    only = lambda text, words="5 నుంచి 10 కిలోల మధ్య ఉంటేనే చెప్పు": said({"f": "", "only_if": text}, words)  # noqa: E731
    assert only("x>=5 and x<=10")[1] == [("", "x>=5 and x<=10")] and only("5<x<10")[1] == [("", "5<x<10")]
    out, orders = only("between 5 and 10")
    assert orders == [] and "ఎప్పుడు చెప్పాలో" in out["say_te"]  # never every weight instead


def answers(*rows):
    left = [json.dumps(r) if isinstance(r, dict) else r for r in rows]
    return lambda pictures, prompt: left.pop(0) if left else None


def test_who_left_is_judged_by_the_last_picture_and_a_silent_second_look_is_asked_again():
    first = {"events": [{"id": "a", "te": "కస్టమర్ వెళ్ళారు", "en": "a customer left", "at": 2, "sure": True, "about": "left"}]}
    yes = {"claims": [{"n": 1, "verdict": "yes", "people_first": 1, "people_then": 0}]}
    seen = []
    ask = answers(first, "", yes)
    out = lo.watch(lambda p, q: seen.append(p) or ask(p, q), [b"1", b"2", b"3"], [6, 3, 0], ANY, MARKS, [], [1, 1, 0], False)
    assert [e["te"] for e in out["events"]] == ["కస్టమర్ వెళ్ళారు"] and seen[1] == [b"1", b"3"] and out["settled"] is True


def test_neither_yes_nor_no_is_looked_at_again_by_the_phone():
    first = {"events": [{"id": "a", "te": "మాంసం పెట్టారు", "en": "meat was put", "at": 3, "sure": True, "about": "other"}]}
    unclear = {"claims": [{"n": 1, "verdict": "unclear"}]}
    no = {"claims": [{"n": 1, "verdict": "no"}]}
    look = lambda *a: lo.watch(answers(*a), [b"1", b"2", b"3"], [6, 3, 0], ANY, MARKS, [], [1, 1, 1], False)  # noqa: E731
    assert (look(first, unclear)["settled"], look(first, None, None)["settled"], look(first, no)["settled"]) == (False, False, True)


def test_a_coming_is_a_coming_whatever_the_model_calls_it():
    first = {"events": [{"id": "a", "te": "కస్టమర్ వచ్చారు", "en": "a customer came", "at": 3, "sure": True, "about": "other"}]}
    yes = {"claims": [{"n": 1, "verdict": "yes", "people_first": 1, "people_then": 1}]}
    assert lo.watch(answers(first, yes), [b"1", b"2", b"3"], [6, 3, 0], ANY, MARKS, [], [1, 1, 1], False)["events"] == []


def test_nobody_there_nobody_does_anything():
    raw = {"events": [], "now": {"te": "మాంసం కోస్తున్నారు", "en": "meat is being cut"}}
    assert lo.clean_watch(json.dumps(raw), ["a"], 3, [0, 0, 0]).get("now_te", "") == ""
