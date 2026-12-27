"""Owner 2026-12-27: what the cameras saw, the work they found and who does it are talked about, no card."""
from types import SimpleNamespace

from app.services import ai_choice, shop_talk as st
from app.services.pos_attendance import PosAttendance
from app.services.pos_bills import PosBills
from app.services.pos_dues_followup import PosDuesFollowup
from test_camera_jobs import OWNER, _cams, _yes, shop  # noqa: F401
from test_shop_talk import Brain, say, use


def desk_of(jobs, store, cams):
    bills = PosBills(store)
    return st.Desk(OWNER, store=store, bills=bills, attendance=PosAttendance(store), dues=PosDuesFollowup(store, bills, notify=lambda *a: None),
                   eyes=SimpleNamespace(jobs=jobs, cameras=cams))


def test_the_work_a_camera_found_is_told_and_finished_by_talk(shop):  # noqa: F811
    jobs, biz, store, db, clock = shop
    cams = _cams(db, store, biz)
    _yes(jobs, biz)
    item = jobs._open(biz, "rack_empty", "Rice", 1)
    brain = Brain([use("cameras")], [say("బియ్యం ర్యాక్ ఖాళీగా ఉంది.")])
    first = st.turn({}, "కెమెరాలు ఏం చూశాయి?", desk_of(jobs, store, cams), ask=brain)
    told = brain.seen[1][1][-1]["content"][0]["content"]
    assert f"w{item}: Rack is empty, Rice" in told and "Camera jobs that can be given" in told and first["chips"] == []
    asked = st.turn(first["state"], "నింపేశాం", desk_of(jobs, store, cams), ask=Brain([use("propose", changes=[{"kind": "camera_done", "id": f"w{item}"}])]))
    assert asked["reply"] == "“ర్యాక్ ఖాళీ (Rice)” పని అయ్యింది. ఇలా రాయనా?"
    assert any(i["status"] == "open" for i in jobs.view(biz, OWNER)["items"])
    st.turn(asked["state"], "అవును", desk_of(jobs, store, cams), ask=Brain())
    assert [i["done_how"] for i in jobs.view(biz, OWNER)["items"]] == ["hand"]
    brain = Brain([use("propose", changes=[{"kind": "camera_false", "id": f"w{item}"}])], [say("అది అయిపోయింది.")])
    st.turn({}, "అది నిజం కాదు", desk_of(jobs, store, cams), ask=brain)
    assert "Unknown id" in brain.seen[1][1][-1]["content"][0]["content"]


def test_camera_work_is_given_to_a_worker_after_the_yes(shop):  # noqa: F811
    jobs, biz, store, db, clock = shop
    cams = _cams(db, store, biz)
    desk = desk_of(jobs, store, cams)
    desk.look()
    who = next(k for k, v in desk.staff.items() if v["ref"].endswith("5004"))
    asked = st.turn({}, "కెమెరా పని ఇతనికి", desk_of(jobs, store, cams), ask=Brain([use("propose", changes=[{"kind": "camera_jobs", "id": who, "jobs": ["stock"]}])]))
    assert "ర్యాక్ నింపడం" in asked["reply"] and asked["chips"]
    st.turn(asked["state"], "అవును", desk_of(jobs, store, cams), ask=Brain())
    assert next(p for p in jobs.view(biz, OWNER)["people"] if p["last4"] == "5004")["jobs"] == ["stock"]
    no_camera = Brain([use("cameras")], [say("ఇంకా కెమెరా పెట్టలేదు.")])
    other = store.create_business(OWNER, {"name": "Other", "state_code": "37", "template": "kirana"})["id"]
    lone = desk_of(jobs, store, cams)
    lone.in_view = other
    st.turn({}, "కెమెరాలు?", lone, ask=no_camera)
    assert "No camera is set up" in no_camera.seen[1][1][-1]["content"][0]["content"]


def test_the_camera_cards_go_and_counting_from_a_photo_stays():
    caps = ["chat_cards", "seller_mode", "skill_cards", "camera_cards"]
    cards = ai_choice.allowed_cards(caps, signed_in=True, has_shop=True, shop_talk=True)
    for key, card in (("shop_find", "shop_talk"), ("camera_today", "shop_talk"), ("camera_people", "shop_talk"), ("shop_count", "skill")):
        data = {"chat_card": "skill", "entities": {"skill": key}}
        chose, entities = ai_choice.read(data, cards), dict(data["entities"])
        ai_choice.settle_skill(chose, data, entities, cards)
        assert chose["chat_card"] == card, key
