"""The live look (owner 2026-12-27, docs/designs/live-camera section 8): one picture of what the held phone shows -> which of
this shop's things are there, what to ask, what to do."""
import sqlite3
from datetime import datetime

import pytest

from app.services import camera_clip_look, camera_eyes as ce, camera_live_look as live, camera_plan_look
from app.services.camera_eyes import CameraEyes, EyesError
from app.services.pos_store import PosStore
from app.services.universal_image_service import UniversalImageService

OWNER = "owner-live"
CHICKEN = ce.plan_for("meat_fish", ["1"], ["chicken"])
ROWS = live.things_of(CHICKEN)
SCALE = {"key": "scale", "box": [0.3, 0.3, 0.7, 0.6], "sure": True, "how": "clear", "digits": [0.42, 0.5, 0.56, 0.55]}


class Images:
    def __init__(self, payload):
        self.payload, self.prompt, self.kw = payload, "", {}

    def analyze_with_prompt(self, images, prompt, **kw):
        self.prompt, self.kw = prompt, kw
        return self.payload, 1


def shop(tmp_path, monkeypatch, template="meat_fish"):
    db = str(tmp_path / "l.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Stall", "state_code": "37", "template": template})["id"]
    monkeypatch.setattr(ce, "_now", lambda: datetime(2026, 12, 27, 18, 0, tzinfo=ce.IST))
    return CameraEyes(db, store), biz


def place(out, key):
    return next(p for p in out["places"] if p["key"] == key)


def test_things_not_camera_jobs_and_every_kind_of_shop():
    assert [t["key"] for t in ROWS] == ["scale", "cashbox", "counter", "cutting", "door"]
    for kind in ce.PLANS:
        rows = live.things_of(ce.plan_for(kind))
        assert rows and "cashbox" in [t["key"] for t in rows], kind
        assert ("scale" in [t["key"] for t in rows]) == any("display" in p["pieces"] for p in ce.plan_for(kind)["places"]), kind
    assert "table" in [t["key"] for t in live.things_of(ce.plan_for("restaurant", ["2"]))]
    text = live.prompt_for(ROWS, "scale")
    assert "showing you the scale now" in text and "night" not in text and "showing you" not in live.prompt_for(ROWS, "junk")


def test_a_good_scale_is_asked_by_name_with_its_digits():
    out = live.clean({"places": [SCALE]}, ROWS)
    row = place(out, "scale")
    assert out["read"] and row["state"] == "clear" and row["display"] == [0.42, 0.5, 0.56, 0.55] and row["say_te"] == ""
    assert row["ask_te"] == "ఇది కాటా కదా?" and row["ask_en"] == "This is the scale, right?"
    unsure = place(live.clean({"places": [{**SCALE, "sure": "yes"}]}, ROWS), "scale")
    assert unsure["sure"] is False and unsure["ask_te"].endswith("అవునా?")
    assert place(out, "cashbox")["state"] == "not_seen" and place(out, "cashbox")["box"] is None


@pytest.mark.parametrize("change, state, moves, words", [
    ({"box": [0.45, 0.4, 0.55, 0.5]}, "far", ["closer"], "దగ్గరగా రండి"),
    ({"how": "blurred"}, "blurred", [], "అంకెల ఎదురుగా"),
    ({"how": "dark"}, "dark", [], "లైట్ వేయండి"),
    ({"how": "hidden"}, "hidden", [], "అడ్డుగా"),
    ({"box": [0.0, 0.3, 0.4, 0.6]}, "half", ["left"], "ఎడమకి తిప్పండి"),
    ({"digits": None}, "no_digits", [], "అంకెల వైపు"),
    ({"digits": [0, 0, 1, 1]}, "no_digits", [], "అంకెల వైపు"),   # the whole picture is not a digit window
    ({"how": "wonderful"}, "clear", [], ""),
])
def test_what_to_do_is_worked_out_in_code(change, state, moves, words):
    row = place(live.clean({"places": [{**SCALE, **change}]}, ROWS), "scale")
    assert (row["state"], row["moves"]) == (state, moves) and words in row["say_te"] and bool(row["say_en"]) == bool(words)


def test_a_dark_picture_is_dark_even_when_the_model_says_clear():
    out = live.clean({"dark": True, "places": [SCALE]}, ROWS)
    assert out["dark"] and place(out, "scale")["state"] == "dark" and out["say_te"] == ""  # the scale's own line says it
    # nothing found because it is dark: that is said, never "I cannot see the scale" (also in a shop without a scale)
    for rows in (ROWS, live.things_of(ce.plan_for("restaurant", ["2"]))):
        out = live.clean({"dark": True, "places": []}, rows)
        assert out["read"] and "చీకటిగా" in out["say_te"] and "dark" in out["say_en"]


def test_no_answer_is_not_an_empty_answer():
    """The AI was busy: the page must not say "I cannot see the scale" while he holds the phone right at it."""
    for nothing in (None, {}, [], "sorry", {"error": "x"}, {"places": "x", "others": 3}):
        assert live.clean(nothing, ROWS) == {"read": False, "dark": False, "say_te": "", "say_en": "", "places": [], "things": [], "again": [], "can": []}
    wall = live.clean({"dark": False, "places": [], "others": []}, ROWS)
    assert wall["read"] and all(p["state"] == "not_seen" for p in wall["places"]) and wall["say_te"] == ""


def test_junk_never_becomes_a_box():
    for junk in ({"places": [None, {"key": "scale"}]},
                 {"places": [{"key": "scale", "box": [0.5, 0.5, 0.5, 0.5]}, {"key": "scale", "box": [0, 0, 1, 1]}]},
                 {"places": [{"key": "night", "box": [0.1, 0.1, 0.5, 0.5]}]}):
        out = live.clean(junk, ROWS)
        assert out["things"] == [] and all(p["state"] == "not_seen" for p in out["places"])


def test_one_thing_one_question_and_the_surer_one_wins():
    same = [0.31, 0.3, 0.7, 0.61]
    out = live.clean({"places": [{"key": "cashbox", "box": same, "sure": True}, SCALE]}, ROWS)
    assert place(out, "scale")["box"] and place(out, "cashbox")["box"] is None
    two = live.clean({"places": [{**SCALE, "sure": False}, {**SCALE, "box": [0.1, 0.1, 0.4, 0.4]}]}, ROWS)
    assert place(two, "scale")["box"] == [0.1, 0.1, 0.4, 0.4] and place(two, "scale")["sure"]


def test_others_are_goods_never_people_numbers_or_the_same_thing_again():
    box = [0.05, 0.05, 0.2, 0.2]
    out = live.clean({"places": [SCALE], "others": [
        {"te": "కోడి", "en": "Chicken", "box": box}, {"te": "కోడి", "en": "chicken", "box": [0.5, 0.05, 0.7, 0.2]},
        {"te": "మనిషి", "en": "A man", "box": box}, {"te": "చేయి", "en": "Hands", "box": box},
        {"te": "బోర్డు", "en": "9876543210", "box": box}, {"te": "తూకం", "en": "Balance", "box": SCALE["box"]},
        {"te": "", "en": "Knife", "box": box}, "x"]}, ROWS)
    assert [t["en"] for t in out["things"]] == ["Chicken"]


@pytest.mark.parametrize("te, en, goods", [
    ("మేక తల", "Goat head", True), ("కోడి కాళ్ళు", "Chicken legs", True), ("చేతులు కడిగే సబ్బు", "Hand wash", True),
    ("బేబీ పౌడర్", "Baby powder", True), ("బెండకాయ", "Lady finger", True), ("ఫ్రిజ్", "Fridge", True),
    ("కోడి పిల్లలు", "Chicks", True), ("మేక పిల్ల", "Goat kid", True), ("మేక పిల్ల", "Baby goat", True), ("పిల్లి", "Cat", True),
    ("పిల్లో", "Pillow", True), ("పాప", "Small one", False), ("పిల్లాడు", "Kid", False),
    ("కసాయి", "Butcher", False), ("పిల్లలు", "Children", False), ("చెయ్యి", "Worker's hand", False), ("ముఖం", "Raised face", False),
    ("చెయ్యి", "Left hands", False), ("మనిషి", "Object", False)])
def test_cut_meat_is_goods_and_a_person_never_is(te, en, goods):
    assert live._is_person(te, en) is not goods


def test_who_may_look_what_it_costs_and_the_daily_cap(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    images = Images({"places": [SCALE]})
    out = eyes.live_look(biz, OWNER, b"jpeg", "image/jpeg", "", images)
    assert out["read"] and images.kw["think"] is False
    with pytest.raises(Exception):
        eyes.live_look(biz, "stranger", b"jpeg", "image/jpeg", "", images)
    assert not eyes.live_look(biz, OWNER, b"jpeg", "image/jpeg", "", None)["read"]
    monkeypatch.setattr(ce, "LIVES_A_SHOP_DAY", 1)
    with pytest.raises(EyesError) as e:
        eyes.live_look(biz, OWNER, b"jpeg", "image/jpeg", "", images)
    assert (e.value.status, e.value.code) == (429, "daily_cap")
    # its own count: the phone being stood somewhere else is not stopped by it
    assert eyes.view_look(biz, OWNER, b"jpeg", "image/jpeg", "", Images({}))["read"] is False


def test_no_picture_leaves_a_private_kind_of_shop(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch, "salon")
    images = Images({"places": [SCALE]})
    with pytest.raises(EyesError) as e:
        eyes.live_look(biz, OWNER, b"jpeg", "image/jpeg", "", images)
    assert e.value.status == 403 and images.prompt == ""


def test_an_older_database_gets_the_new_count(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    with sqlite3.connect(eyes.db_path) as conn:
        conn.execute("ALTER TABLE camera_eye_usage DROP COLUMN lives")
    CameraEyes(eyes.db_path, eyes.store).live_look(biz, OWNER, b"j", "image/jpeg", "", Images({"places": []}))
    with sqlite3.connect(eyes.db_path) as conn:
        assert conn.execute("SELECT lives FROM camera_eye_usage").fetchone()[0] == 1


def test_a_look_the_ai_did_not_answer_is_given_back(tmp_path, monkeypatch):
    eyes, biz = shop(tmp_path, monkeypatch)
    monkeypatch.setattr(ce, "LIVES_A_SHOP_DAY", 1)
    for _ in range(3):
        assert not eyes.live_look(biz, OWNER, b"j", "image/jpeg", "", Images({}))["read"]
    assert eyes.live_look(biz, OWNER, b"j", "image/jpeg", "", Images({"places": []}))["read"]
    with pytest.raises(EyesError):
        eyes.live_look(biz, OWNER, b"j", "image/jpeg", "", Images({"places": []}))


def test_thinking_is_off_only_for_the_live_look():
    sent = []

    class Answer:
        def __init__(self, status):
            self.status_code, self.text = status, "thinking: not allowed" if status == 400 else ""

        def raise_for_status(self):
            assert self.status_code == 200

        def json(self):
            return {"content": [{"type": "text", "text": '{"places": []}'}]}

    class Http:
        refuse = False

        def post(self, url, headers=None, json=None, timeout=None):  # noqa: A002 - httpx keyword
            sent.append(json)
            return Answer(400 if self.refuse and "thinking" in json else 200)

    http = Http()
    service = UniversalImageService(api_key="", model="", pending_repository=None, live_capture_service=None, client=None,
                                    http_client=http, anthropic_api_key="a", anthropic_model="m")
    service.analyze_with_prompt([(b"x", "image/jpeg")], "p", fast=True)
    assert "thinking" not in sent[-1]
    service.analyze_with_prompt([(b"x", "image/jpeg")], "p", fast=True, think=False)
    assert sent[-1]["thinking"] == {"type": "disabled"}
    http.refuse = True
    assert service.analyze_with_prompt([(b"x", "image/jpeg")], "p", think=False)[0] == {"places": []}
    assert "thinking" in sent[-2] and "thinking" not in sent[-1]


def test_he_does_not_wait_for_a_second_reader_after_a_slow_one(monkeypatch):
    waits, asked = [], []

    class Http:
        def post(self, url, headers=None, json=None, timeout=None):  # noqa: A002 - httpx keyword
            waits.append(timeout)
            raise OSError("busy")

    class Gemini:
        class models:  # noqa: N801 - the library's own shape
            @staticmethod
            def generate_content(**kw):
                asked.append(kw["model"])
                return type("A", (), {"text": '{"places": []}'})()

    service = UniversalImageService(api_key="", model="", pending_repository=None, live_capture_service=None, client=Gemini(),
                                    http_client=Http(), anthropic_api_key="a", anthropic_model="m")
    look = lambda **kw: service.analyze_with_prompt([(b"x", "image/jpeg")], "p", fast=True, **kw)[0]  # noqa: E731
    assert look(think=False) == {"places": []} and waits[-1] == 15.0 and len(asked) == 1  # refused at once: the next one
    now = iter(range(0, 10_000, 14))
    monkeypatch.setattr("app.services.universal_image_service.time.monotonic", lambda: next(now))
    assert look(think=False) == {} and len(asked) == 1
    assert look() == {"places": []} and waits[-1] == 75.0  # every other caller as before


def test_after_a_video_the_works_that_ring_come_first():
    opts = camera_plan_look.options(CHICKEN)
    rings = [o["key"] for o in opts if o["rings"]]
    quiet = [o["key"] for o in opts if not o["rings"]]
    assert rings and quiet
    out = camera_clip_look.clean({"story": {"te": "x", "en": "x"}, "jobs": [quiet[0], rings[0]]}, [0], opts)
    assert [(j["key"], j["rings"]) for j in out["jobs"]] == [(rings[0], True), (quiet[0], False)]
