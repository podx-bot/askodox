"""Sign-up interview: talk -> draft (Me + My Business) -> review -> one yes -> shops, facts, closing time, features."""
import json

import pytest

from app.services import memory_facts
from app.services.pos_closing_time import PosClosingTime
from app.services.pos_store import PosStore
from app.services.shop_follows import ShopFollows
from app.services.signup_interview import FEATURES, SignupInterview, features, merge, empty_draft

OWNER = "app-phone-9400000977"


def _model(replies):
    """A fake small model: returns the given JSON answers in order and records the prompts."""
    seen = []

    def write_text(prompt):
        seen.append(prompt)
        return json.dumps(replies[min(len(seen), len(replies)) - 1], ensure_ascii=False)

    return write_text, seen


TURN1 = {"understood": {"businesses": [
    {"name": "Lakshmi Chicken Centre", "subcategory": "chicken", "town": "Vuyyuru", "state_code": "37"},
    {"name": "Sai Mobile Recharge", "subcategory": "not_a_key", "words": "mobile recharge"}]},
    "reply": "రెండు వ్యాపారాలు రాసుకున్నాను. పనివాళ్ళు ఉన్నారా?", "chips": ["ఉన్నారు", "లేరు"], "done": False}
TURN2 = {"understood": {"businesses": [
    {"name": "Lakshmi Chicken Centre", "staff": 2, "delivery": True, "dues": True, "pay": "both", "close": "21:00",
     "address": "Main road, near bus stand", "bank": "ICICI", "bank_asked": True, "media": "yes",
     "has": ["cctv", "spare_phone"], "has_asked": True},
    {"name": "Sai Mobile Recharge", "staff": 0, "delivery": False, "dues": False, "pay": "cash", "open": "09:00",
     "close": "20:00", "media": "no", "has_asked": True, "skip": ["town", "location"]}],
    "routine": {"wake": "05:00", "open": "06:00", "close": "21:00"},
    "facts": [{"kind": "other", "label": "Vehicle", "value": "బైక్"},
              {"kind": "family", "label": "Family", "value": "భార్య, ఇద్దరు పిల్లలు"},
              {"kind": "other", "label": "Health", "value": "sugar patient"}],
    "vehicle": True, "family": True, "asked_more": True}, "reply": "ధన్యవాదాలు", "done": True}


def test_start_greets_by_name_with_no_model_call(tmp_path):
    write_text, seen = _model([TURN1])
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=write_text)
    out = svc.start(OWNER, name="మనోహర్", language="te")
    assert out["status"] == "open" and "మనోహర్" in out["turns"][0]["text"]
    assert out["turns"][1]["chips"], "the first question has tap answers"
    assert seen == []


def test_talk_fills_both_sides_and_a_bad_kit_key_is_guessed(tmp_path):
    write_text, seen = _model([TURN1, TURN2])
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=write_text)
    svc.start(OWNER, name="Ravi", language="te")
    one = svc.answer(OWNER, "నాకు చికెన్ షాప్ ఉంది, పక్కన మొబైల్ రీఛార్జ్ షాప్")
    assert one["status"] == "open" and one["turns"][-1]["chips"] == ["ఉన్నారు", "లేరు"]
    keys = [b["subcategory"] for b in one["draft"]["businesses"]]
    assert keys[0] == "chicken" and keys[1] and keys[1] != "not_a_key", "unknown keys are guessed from the words"
    assert "Lakshmi Chicken Centre · Vuyyuru" in one["filled"]["business"]
    two = svc.answer(OWNER, "ఇద్దరు పనివాళ్ళు, డెలివరీ ఉంది, 5 కి లేస్తా, రాత్రి 9 కి మూసేస్తా, బైక్ ఉంది")
    assert two["status"] == "review" and two["preview"]
    chicken = two["draft"]["businesses"][0]
    assert chicken["staff"] == 2 and chicken["delivery"] is True and chicken["close"] == "21:00"
    labels = [f["label"] for f in two["draft"]["facts"]]
    assert "Vehicle" in labels and "Health" not in labels, "health is never kept"
    assert "Kit" not in seen[0][:0] and "chicken:" in seen[0], "the model sees the real kit keys"
    shops = two["preview"]["shops"]
    assert shops[0]["missing"] == [] and any("21:00" in p for p in shops[0]["pages"])
    assert shops[1]["missing"] == ["state"], "a shop without its State is flagged, never guessed"


def test_no_model_still_asks_plain_questions_and_guesses_the_shop(tmp_path):
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=None)
    svc.start(OWNER, language="en")
    out = svc.answer(OWNER, "I run a tiffin hotel")
    assert out["draft"]["businesses"][0]["subcategory"] == "tiffin"
    assert out["turns"][-1]["text"], "the next plain question comes"
    for _ in range(6):
        if out["status"] == "review":
            break
        out = svc.answer(OWNER, "skip")
    assert out["status"] == "review"


def test_remove_and_change_before_the_yes(tmp_path):
    write_text, _ = _model([TURN1, TURN2, TURN2])
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=write_text)
    svc.start(OWNER, language="te")
    svc.answer(OWNER, "two shops")
    svc.answer(OWNER, "details")
    after = svc.remove(OWNER, "biz:b2")
    assert [b["ref"] for b in after["draft"]["businesses"]] == ["b1"]
    after = svc.remove(OWNER, "fact:Vehicle")
    assert "Vehicle" not in [f["label"] for f in after["draft"]["facts"]]
    fixed = svc.set_state(OWNER, "biz:b1", "36")
    assert fixed["draft"]["businesses"][0]["state_code"] == "36"
    with pytest.raises(Exception):
        svc.set_state(OWNER, "biz:b1", "99")
    back = svc.back_to_talk(OWNER)
    assert back["status"] == "open"


def test_one_yes_makes_shops_closing_time_and_facts_and_never_twice(tmp_path):
    db = str(tmp_path / "a.db")
    store = PosStore(db)
    write_text, _ = _model([TURN1, TURN2])
    svc = SignupInterview(db, write_text=write_text)
    svc.start(OWNER, language="te")
    svc.answer(OWNER, "two shops")
    svc.answer(OWNER, "details")
    done = svc.confirm(OWNER, store, ShopFollows(db), PosClosingTime(store))
    result = done["result"]
    assert done["status"] == "done"
    assert [s["name"] for s in result["shops"]] == ["Lakshmi Chicken Centre"]
    assert result["skipped"][0]["reason"] == "state", "the shop with no State waits, nothing is invented"
    shop_id = result["shops"][0]["id"]
    assert store.business(shop_id, OWNER)["template"] == "meat_fish"
    assert PosClosingTime(store).get(shop_id, OWNER)["closing_time"] == "21:00"
    saved = {f["label"] for f in memory_facts.facts(db, OWNER)}
    assert {"Vehicle", "Family", "Wakes up"} <= saved and "Health" not in saved
    ids = [f["id"] for f in result["features"]]
    assert {"payment_voice", "shop_cameras", "dues", "deliveries", "staff_today", "yield", "vault", "family_list",
            "items_media", "desk_phone"} <= set(ids)
    assert ids[:3] == ["items_media", "shop_cameras", "desk_phone"], "what they SAID comes first"
    assert "bank_mail" not in ids, "bank mails are hidden for now (owner 2026-12-20)"
    assert all(f["how"] for f in result["features"]), "every feature says how to use it"
    assert "cash_count" not in ids and "note_check" not in ids, "camera cash counting was removed (owner 2026-12-07)"
    fields = ShopFollows(db).get(shop_id, OWNER)["profile"]["fields"]
    assert "Main road" in fields["address"] and "స్టాఫ్: 2" in fields["extra"] and "CCTV" in fields["extra"]
    assert "డెలివరీ" in fields["delivery"], "what the talk learnt is on the shop's page"
    assert all(shop_id in f["route"] for f in result["features"] if f["id"] == "shop_cameras")
    # A second interview that names the same shop does not make it again.
    svc2 = SignupInterview(db, write_text=_model([TURN1, TURN2])[0])
    svc2.start(OWNER, language="te", restart=True)
    svc2.answer(OWNER, "two shops")
    svc2.answer(OWNER, "details")
    again = svc2.confirm(OWNER, store, ShopFollows(db), PosClosingTime(store))
    assert again["result"]["shops"][0]["existing"] is True
    assert len(store.my_businesses(OWNER)) == 1


def test_bank_mail_is_offered_only_when_bank_mails_are_switched_on(tmp_path, monkeypatch):
    """Owner 2026-12-20: bank mails hidden (env ASKODOX_BANK_MAIL off); the row comes back with the switch."""
    write_text, _ = _model([TURN1, TURN2])
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=write_text)
    svc.start(OWNER, language="te")
    svc.answer(OWNER, "two shops")
    draft = svc.answer(OWNER, "details")["draft"]
    monkeypatch.delenv("ASKODOX_BANK_MAIL", raising=False)
    assert "bank_mail" not in [f["id"] for f in features(draft, "te", need_route=False)]
    monkeypatch.setenv("ASKODOX_BANK_MAIL", "on")
    found = [f for f in features(draft, "en", need_route=False) if f["id"] == "bank_mail"]
    assert found and "ICICI" in found[0]["why"]


def test_features_are_data_with_real_when_keys():
    whens = {"always", "shop", "staff", "delivery", "dues", "upi", "printer", "food", "meat", "vehicle", "family", "kids"}
    assert all(row["when"] in whens for row in FEATURES)
    assert len({row["id"] for row in FEATURES}) == len(FEATURES)
    plain = features(empty_draft(), "te", need_route=False)
    assert [f["id"] for f in plain] == ["rights"], "a person who said nothing only gets the always-on one"
    draft = merge(empty_draft(), {"businesses": [{"name": "X Tiffins", "subcategory": "tiffin", "state_code": "36"}]})
    preview_ids = [f["id"] for f in features(draft, "en", need_route=False)]
    assert "desk_phone" in preview_ids and all(f["route"] == "" for f in features(draft, "en", need_route=False)
                                                 if f["id"] == "desk_phone")


def test_http_flow(monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "signup_interview", None, raising=False)
    monkeypatch.setattr(container, "pos_store", None, raising=False)
    write_text, _ = _model([TURN1, TURN2])
    monkeypatch.setattr(container, "signup_interview",
                        SignupInterview(container.settings.database_path, write_text=write_text), raising=False)
    head = {"Authorization": f"Bearer {issue_token('app-phone-9400000978', container.settings.session_token_secret)}"}
    client = TestClient(app)
    assert client.get("/api/me/interview").status_code == 401
    assert client.post("/api/me/interview/start", headers=head,
                       json={"name": "Ravi", "language": "te", "restart": True}).json()["status"] == "open"
    client.post("/api/me/interview/answer", headers=head, json={"text": "two shops"})
    got = client.post("/api/me/interview/answer", headers=head, json={"text": "details"}).json()
    assert got["status"] == "review"
    done = client.post("/api/me/interview/confirm", headers=head)
    assert done.status_code == 200, done.text
    assert done.json()["result"]["shops"][0]["name"] == "Lakshmi Chicken Centre"
    assert client.delete("/api/me/interview", headers=head).json()["deleted"] == 1


BUSY = {"understood": {"businesses": [{"name": "చికెన్ మరియు మటన్ షాప్", "subcategory": "chicken", "town": "ఉయ్యూరు",
                                       "state_code": "37", "staff": 3}],
                       "facts": [{"kind": "other", "label": "Staff", "value": "3 మంది సహాయకులు"},
                                 {"kind": "payment", "label": "Payment", "value": "UPI"},
                                 {"kind": "other", "label": "Udhar", "value": "ఉధార్ ఇవ్వరు"},
                                 {"kind": "other", "label": "Vehicle", "value": "బైక్"}]},
        "reply": "ధన్యవాదాలు", "done": True}


def test_business_details_never_land_under_me_and_the_talk_does_not_end_before_the_shop_page_is_known(tmp_path):
    """Owner phone 2026-12-07: staff / credit / payment showed under BOTH sides, and the talk ended after 14 answers
    without the board name, the location or photos."""
    write_text, _ = _model([BUSY])
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=write_text)
    svc.start(OWNER, language="te")
    out = svc.answer(OWNER, "నాకు చికెన్ మటన్ షాప్ ఉంది, ముగ్గురు పనిచేస్తారు")
    assert [f["label"] for f in out["draft"]["facts"]] == ["Vehicle"], "business details stay in the business"
    assert out["status"] == "open", "the model said done, but the shop page is not known yet"
    assert out["still_to_ask"][0]["item"] == "name", "a kind ('chicken and mutton shop') is not the board name"
    assert "బోర్డు" in out["turns"][-1]["text"] and out["turns"][-1]["chips"] == ["పేరు లేదు"]
    items = [t["item"] for t in out["still_to_ask"]]
    assert {"location", "hours", "media", "equipment"} <= set(items) and "staff" not in items


def test_asked_twice_and_not_answered_moves_on_and_stop_ends(tmp_path):
    silent = {"understood": {}, "reply": "", "done": True}
    write_text, _ = _model([BUSY, silent, silent, {"understood": {}, "reply": "సరే", "stop": True}])
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=write_text)
    svc.start(OWNER, language="te")
    svc.answer(OWNER, "చికెన్ షాప్")
    first = svc.answer(OWNER, "హ్మ్")
    assert first["still_to_ask"][0]["item"] == "name", "asked once more"
    second = svc.answer(OWNER, "హ్మ్ హ్మ్")
    assert second["still_to_ask"][0]["item"] != "name", "never asked a third time"
    end = svc.answer(OWNER, "చాలు ఆపేయ్")
    assert end["status"] == "review", "the person can always stop"


def test_a_break_resumes_where_it_stopped_and_a_double_send_is_answered_once(tmp_path):
    write_text, seen = _model([TURN1, TURN2])
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=write_text)
    svc.start(OWNER, name="Ravi", language="te")
    shown = len(svc.state(OWNER)["turns"])
    svc.answer(OWNER, "రెండు షాపులు", seen=shown)
    again = svc.answer(OWNER, "రెండు షాపులు", seen=shown)
    assert len(seen) == 1 and again["answers"] == 1, "the same words sent twice for one question = one answer"
    svc.skip(OWNER)
    back = svc.start(OWNER, name="Ravi", language="te", restart=True)
    assert back["status"] == "open" and back["answers"] == 1, "a break never starts the talk again"
    assert back["turns"][-1]["text"].startswith("మళ్ళీ కలిశాం") and "పనివాళ్ళు" in back["turns"][-1]["text"]
    assert len(back["draft"]["businesses"]) == 2


def test_the_phone_location_becomes_the_shop_pin_and_is_saved(tmp_path):
    db = str(tmp_path / "a.db")
    write_text, _ = _model([BUSY])
    svc = SignupInterview(db, write_text=write_text)
    svc.start(OWNER, language="te")
    svc.answer(OWNER, "చికెన్ షాప్")
    pinned = svc.pin(OWNER, 16.3611, 80.8530, "Gandigunta, Vuyyuru")
    biz = pinned["draft"]["businesses"][0]
    assert biz["lat"] == "16.361100" and biz["address"] == "Gandigunta, Vuyyuru"
    assert pinned["turns"][-2]["text"].startswith("📍") and "location" not in [t["item"] for t in pinned["still_to_ask"]]
    with pytest.raises(Exception):
        svc.pin(OWNER, 0, 0)
    # the model can never set the pin itself
    later = merge(pinned["draft"], {"businesses": [{"name": "చికెన్ మరియు మటన్ షాప్", "lat": "1", "lng": "2"}]})
    assert later["businesses"][0]["lat"] == "16.361100"
    store = PosStore(db)
    done = svc.confirm(OWNER, store, ShopFollows(db), PosClosingTime(store))
    shop_id = done["result"]["shops"][0]["id"]
    assert ShopFollows(db).get(shop_id, OWNER)["profile"]["fields"]["lat"] == "16.361100"


def test_the_model_prompt_carries_the_list_still_to_ask_and_the_whole_talk(tmp_path):
    write_text, seen = _model([BUSY, BUSY])
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=write_text)
    svc.start(OWNER, language="te")
    svc.answer(OWNER, "నా మొదటి మాట: చికెన్ షాప్")
    svc.answer(OWNER, "రెండోది")
    assert "STILL TO ASK" in seen[1] and ": name" in seen[1] and "నా మొదటి మాట" in seen[1]
    assert "never ask again" in seen[1].lower() or "NEVER ask again" in seen[1]


FLOW = {"understood": {
    "businesses": [{"name": "Lakshmi Chicken Centre", "subcategory": "chicken", "town": "Vuyyuru", "state_code": "37",
                    "qa": [{"question": "skinless ఉందా?", "answer": "ఉంది, కిలోకి 20 ఎక్కువ"}]}],
    "problems": [{"said": "బాకీలు తిరిగి రావట్లేదు", "solution": "బాకీ ఇచ్చే రోజు రాసుకుంటే ముందే గుర్తు, WhatsApp రెడీ",
                  "action": "shop_dues"},
                 {"said": "something", "solution": "made up page", "action": "not_a_page"}]},
    "reply": "బాకీలకు ఇలా చేయొచ్చు... మీ షాప్ ఎప్పుడు తెరుస్తారు?", "done": False}


def test_the_talk_is_a_flow_problems_get_their_solution_page_and_customer_questions_are_asked(tmp_path):
    """Owner 2026-12-07: not a locked list -- answer what they ask, give the way out for a problem they mention (a page
    the model picks from the WHOLE app), ask what customers of their kind usually ask."""
    db = str(tmp_path / "a.db")
    write_text, seen = _model([FLOW, FLOW])
    svc = SignupInterview(db, write_text=write_text)
    svc.start(OWNER, language="te")
    out = svc.answer(OWNER, "చికెన్ షాప్, బాకీలు తిరిగి రావట్లేదు")
    assert "ASKODOX pages that solve things" in seen[0] and "shop_dues" in seen[0], "the whole app is offered"
    assert [p["action"] for p in out["draft"]["problems"]] == ["shop_dues"], "an invented page is dropped"
    svc.answer(OWNER, "ఉదయం 6")
    assert "skinless" not in seen[1].split("Questions customers")[1].split("ASKODOX pages")[0], \
        "an answered customer question is not asked again"
    store = PosStore(db)
    svc.finish_talk(OWNER)
    done = svc.confirm(OWNER, store, ShopFollows(db), PosClosingTime(store))
    first = done["result"]["features"][0]
    assert first["id"] == "solve_shop_dues" and "బాకీలు తిరిగి రావట్లేదు" in first["why"] and first["how"]
    assert sum(1 for f in done["result"]["features"] if f["route"].endswith("/dues")) == 1, "one page, not twice"
    shop_id = done["result"]["shops"][0]["id"]
    answers = ShopFollows(db).known_answers(shop_id)
    assert any("20 ఎక్కువ" in str(a) for a in answers), "customers now get the owner's own answer"


def _platform(monkeypatch, tmp_path):
    import dataclasses

    from app.api.routes.platform import platform
    from app.services import interview_lessons
    from server import container

    interview_lessons.clear_cache()
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings,
                                                                   database_path=str(tmp_path / "lessons.db")))
    monkeypatch.setattr(container, "platform", None, raising=False)
    return platform(container).resources


def test_anything_else_is_asked_once_before_the_end(tmp_path):
    """Owner 2026-12-07: 'ఇంకా ఏమైనా ఉంటే చెప్పండి' -- asked once when everything is known, then the end."""
    done_no_more = {"understood": {"businesses": [{"name": "Sai Tiffins", "subcategory": "tiffin", "town": "Vuyyuru",
                                                   "state_code": "37", "address": "Bus stand", "open": "06:00",
                                                   "close": "11:00", "staff": 1, "delivery": False, "dues": False,
                                                   "pay": "cash", "media": "no", "has_asked": True}]},
                    "reply": "ధన్యవాదాలు", "done": True}
    write_text, _ = _model([done_no_more, {"understood": {}, "reply": "సరే", "done": True}])
    svc = SignupInterview(str(tmp_path / "a.db"), write_text=write_text)
    svc.start(OWNER, language="te")
    one = svc.answer(OWNER, "టిఫిన్ సెంటర్")
    assert one["status"] == "open" and one["turns"][-1]["text"].startswith("ఇంకా ఏమైనా ఉందా")
    assert one["turns"][-1]["chips"] == ["లేదు, చాలు"]
    two = svc.answer(OWNER, "లేదు, చాలు")
    assert two["status"] == "review"


def test_what_one_person_raised_is_asked_to_the_next_person_of_that_kind(monkeypatch, tmp_path):
    """Owner 2026-12-07: '...those questions and answers we keep -- they help another user'."""
    pf = _platform(monkeypatch, tmp_path)
    taught = {"understood": {"businesses": [{"name": "Lakshmi Chicken Centre", "subcategory": "chicken"}]},
              "learn": [{"for": "chicken", "question": "Can the daily rate board be shared with customers each morning?",
                         "answer": "Yes -- the rate board on the yield page is sent as one WhatsApp picture.",
                         "action": "shop_dues"},
                        {"for": "chicken", "question": "Call me on 9876543210 for my order?", "answer": "sure"},
                        {"for": "mobile_shop", "question": "Not this person's kind of business?", "answer": "x y z"}],
              "reply": "సరే. షాప్ ఎప్పుడు తెరుస్తారు?", "done": False}
    db = str(tmp_path / "lessons.db")
    first = SignupInterview(db, write_text=_model([taught, taught])[0], lessons=lambda: pf)
    first.start(OWNER, language="te")
    first.answer(OWNER, "చికెన్ షాప్, రోజూ రేట్ బోర్డు కస్టమర్లకు పంపాలి")
    first.answer(OWNER, "మళ్ళీ అదే")
    rows = pf.list("interview_lessons")
    assert len(rows) == 1, "a number / another kind of business is never kept"
    assert rows[0]["status"] == "SHARED" and rows[0]["data"]["users"] == 1, "the same person counts once"
    assert "9876543210" not in str(rows[0]["data"])
    write_text, seen = _model([BUSY])
    second = SignupInterview(db, write_text=write_text, lessons=lambda: pf)
    second.start("app-phone-9400000979", language="te")
    second.answer("app-phone-9400000979", "నాకు చికెన్ షాప్ ఉంది")
    others = seen[0].split("What OTHER people")[1].split("ASKODOX pages")[0]
    assert "rate board" in others, "the next chicken shop owner's interview knows it"
    pf.action("interview_lessons", rows[0]["id"], "block", actor="staff")
    from app.services import interview_lessons
    interview_lessons.clear_cache()
    write_text, seen = _model([BUSY])
    third = SignupInterview(db, write_text=write_text, lessons=lambda: pf)
    third.start("app-phone-9400000980", language="te")
    third.answer("app-phone-9400000980", "చికెన్ షాప్")
    assert "rate board" not in seen[0], "a blocked lesson is never used"


def test_the_personal_profile_is_filled_too_without_overwriting(tmp_path):
    """Owner 2026-12-07: the personal profile too -- a seller is a buyer as well."""
    from app.repositories.user_profile_repository import UserProfileRepository

    db = str(tmp_path / "a.db")
    UserProfileRepository(db).update(OWNER, {"address": "My own typed address"})
    flow = {"understood": {"businesses": [{"name": "Lakshmi Chicken Centre", "subcategory": "chicken", "town": "Vuyyuru",
                                           "state_code": "37", "open": "06:00", "close": "21:00"}],
                           "facts": [{"kind": "place", "label": "Town", "value": "Vijayawada"}],
                           "problems": [{"said": "ఇంట్లో సరుకులు రెండుసార్లు కొంటున్నాం", "solution": "కుటుంబ లిస్ట్‌లో రాస్తే అందరికీ",
                                         "action": "family_list", "side": "me"}]},
            "reply": "సరే", "done": False}
    svc = SignupInterview(db, write_text=_model([flow])[0])
    svc.start(OWNER, language="te")
    svc.answer(OWNER, "చికెన్ షాప్")
    svc.finish_talk(OWNER)
    store = PosStore(db)
    done = svc.confirm(OWNER, store, ShopFollows(db), PosClosingTime(store))
    prof = UserProfileRepository(db).get(OWNER)
    assert {"buyer", "seller"} <= set(prof["roles"])
    assert prof["address"] == "My own typed address", "what the person typed is never overwritten"
    assert prof["business_name"] == "Lakshmi Chicken Centre"
    assert prof["role_details"]["seller"]["working_hours"] == "06:00 - 21:00"
    mine = [f for f in done["result"]["features"] if f["side"] == "me"]
    assert mine and mine[0]["id"] == "solve_family_list", "a home problem is answered on the Me side"
