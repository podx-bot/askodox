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
    assert [(e["id"], e["sure"], e["at"], e["count"]) for e in out["events"]] == [("a", True, 2, 3), ("b", False, 3, 1)]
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
    images = Images({"now": {"te": "బరువు చూస్తున్నారు"}, "events": [{"id": "a", "sure": True, "at": 1, "count": 1, "te": "గల్లా తెరిచారు"}]})
    out = eyes.live_watch(biz, OWNER, [JPEG, JPEG], [4.0, 0.0], [BOX], MARKS, [{"id": "a", "en": "opened", "ago": 40}], images)
    assert out["events"][0]["at"] == 1 and len(images.images) == 2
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
                             ("live-watch", {"pictures": [pic], "ago": [0.0], "orders": [order_row], "marks": MARKS, "told": [{"id": "a", "en": "x", "ago": 3}]}, "live_watch"),
                             ("live-read", {"data": pic, "name": "scale"}, "live_read")):
        out = client.post(at + path, json=body)
        assert out.status_code == 200 and out.json() == {"ok": name}, (path, out.text)
    assert len([c for c in calls if c[0] == "view_look"][0][1]) == 6  # what CameraEyes.view_look takes


def test_only_the_owner_or_a_manager(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    eyes.store.set_member(biz, OWNER, "9000000002", "accountant")
    for call in (lambda u: eyes.live_look(biz, u, JPEG, "image/jpeg", "", None), lambda u: eyes.live_order(biz, u, "x", [], [], [], "", 0, None),
                 lambda u: eyes.live_read(biz, u, JPEG, "image/jpeg", "scale", None)):
        with pytest.raises(EyesError) as e:
            call("app-phone-9000000002")
        assert e.value.status == 403
        call(OWNER)
