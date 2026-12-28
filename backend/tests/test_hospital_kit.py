"""Hospital Kit (owner 2026-12-01): words -> that hospital's doctors (never a diagnosis), danger words skip the queue,
tokens per doctor, 30-second history, allergy needs the doctor's confirm, stock from the shop's own book, the
prescription becomes a follow-up plan (regular medicines only, never a dose of ours), the patient's own history."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services import business_kit
from app.services.followup_plans import FollowUpPlans
from app.services.hospital_kit import HospitalKit, match_words
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9300005001"
PATIENT = "app-phone-9300005050"
STRANGER = "app-phone-9300005099"
IST = timezone(timedelta(hours=5, minutes=30))
START = datetime(2026, 12, 1, 10, 0, tzinfo=IST)  # a Tuesday


@pytest.fixture()
def env(tmp_path):
    now = [START]
    clock = lambda: now[0].astimezone(timezone.utc)  # noqa: E731
    store = PosStore(str(tmp_path / "h.db"), clock=clock)
    biz = store.create_business(OWNER, {"name": "Sai Hospital", "state_code": "37"})["id"]
    sent = []
    notify = lambda *a: sent.append(a)  # noqa: E731
    followups = FollowUpPlans(store, notify=notify, clock=clock)
    kit = HospitalKit(store, followups, notify=notify, clock=clock)
    surgeon = kit.save_doctor(biz, OWNER, {"name": "Dr. Rao", "department": "general_surgery", "room": "4", "minutes": 8})["id"]
    physician = kit.save_doctor(biz, OWNER, {"name": "Dr. Lakshmi", "department": "general_medicine", "room": "2"})["id"]
    return kit, store, biz, surgeon, physician, sent, followups


def test_words_point_to_a_department_in_any_script_and_danger_words_are_caught():
    assert match_words("3 రోజులుగా కడుపు నొప్పి, కొంచెం జ్వరం")["departments"][:2] == ["general_surgery", "general_medicine"] or \
        set(match_words("3 రోజులుగా కడుపు నొప్పి, కొంచెం జ్వరం")["departments"][:2]) == {"general_surgery", "general_medicine"}
    assert match_words("my knee hurts")["departments"][0] == "orthopaedics"
    assert match_words("amma ki aayasam")["departments"][0] == "pulmonology"
    assert match_words("ఛాతి నొప్పి గా ఉంది")["emergency"] is True
    assert match_words("cough and cold")["emergency"] is False


def test_hospitals_get_way_nine_even_over_an_older_staff_copy():
    assert "9" in business_kit.shop_kit("health", "hospital")["flows"]
    assert "9" in business_kit.shop_kit("health", "clinic")["flows"]
    assert "9" not in business_kit.shop_kit("grocery", "kirana")["flows"]
    business_kit.set_source(lambda: [{"data": {"key": "clinic", "parent": "health", "flows": "3"}}], key="t")
    try:
        assert "9" in business_kit.shop_kit("health", "clinic")["flows"]
    finally:
        business_kit.set_source(None)


def test_op_suggests_this_hospitals_doctor_and_never_diagnoses(env):
    kit, _, biz, surgeon, physician, _, _ = env
    answer = kit.suggest(biz, "కడుపు నొప్పి కుడి కింద")
    assert answer["doctors"][0]["id"] == surgeon and answer["emergency"] is False and "తేల్చడం కాదు" in answer["note"]
    assert kit.suggest(biz, "nothing I can name")["doctors"][0]["id"] == physician  # general medicine is the fallback
    danger = kit.suggest(biz, "chest pain since morning", te=False)
    assert danger["emergency"] is True and "108" in danger["message"]


def test_tokens_queue_and_the_wait(env):
    kit, _, biz, surgeon, _, sent, _ = env
    first = kit.take_token(biz, PATIENT, {"doctor_id": surgeon, "name": "Suresh", "complaint": "stomach pain"})
    assert first["number"] == 1 and first["ahead"] == 0
    with pytest.raises(PosError) as error:
        kit.take_token(biz, PATIENT, {"doctor_id": surgeon, "name": "Suresh"})
    assert error.value.status == 409
    walk_in = kit.take_token(biz, OWNER, {"doctor_id": surgeon, "name": "Walk in", "phone": "", "complaint": "accident"},
                             by_staff=True)
    assert walk_in["number"] == 2 and walk_in["wait_minutes"] == 8 and walk_in["emergency"] is True
    assert any("Emergency" in s[1] for s in sent)
    queue = kit.queue(biz, OWNER)
    assert [t["number"] for t in queue["tokens"]] == [2, 1]  # danger words first
    assert "phone" not in queue["tokens"][0] and queue["tokens"][1]["phone_last4"] == "5050"
    with pytest.raises(PosError):
        kit.queue(biz, STRANGER)
    kit.set_token(biz, OWNER, first["id"], "in")
    assert any(s[0] == PATIENT and "your turn" in s[1] for s in sent)


def test_prescription_allergy_stock_and_follow_up_plan(env):
    kit, store, biz, surgeon, _, _, followups = env
    item = store.add_product(biz, OWNER, {"name": "Pantop 40", "unit": "pcs", "price_paise": 1000, "track_stock": True}) \
        if hasattr(store, "add_product") else None
    tok = kit.take_token(biz, PATIENT, {"doctor_id": surgeon, "name": "Suresh", "complaint": "stomach pain"})
    kit.set_allergies(biz, OWNER, tok["id"], "sulfa, penicillin")
    lines = [{"medicine": "Penicillin V 250", "dose": "1 tab", "times": "09:00,21:00", "food": "after", "days": 5},
             {"medicine": "Pantop 40", "dose": "1 tab", "times": "08:00", "food": "before", "days": 5},
             {"medicine": "Paracetamol 500", "when_needed": True, "note": "max 3 a day"}]
    with pytest.raises(PosError) as error:
        kit.prescribe(biz, OWNER, tok["id"], {"lines": lines, "follow_up": "2026-12-08"})
    assert error.value.code == "allergy"
    with pytest.raises(PosError) as error:
        kit.prescribe(biz, OWNER, tok["id"], {"lines": [{"medicine": "Something", "days": 3}]})
    assert error.value.code == "times"
    rx = kit.prescribe(biz, OWNER, tok["id"], {"lines": lines, "follow_up": "2026-12-08", "confirm_allergy": True})
    assert rx["allergy_confirmed"] is True and rx["plan_id"]
    assert rx["lines"][2]["stock"]["state"] in ("not_listed", "unknown")
    if item:
        assert rx["lines"][1]["stock"]["state"] in ("out", "in_stock")
    today = followups.today(PATIENT)
    tasks = [i["task"] for i in today["items"]]
    assert any(t.startswith("Penicillin V 250 1 tab") and "భోజనం తర్వాత" in t for t in tasks)
    assert not any("Paracetamol" in t for t in tasks), "only-when-needed medicines are never reminded"
    plan = followups.plan(biz, OWNER, rx["plan_id"])
    assert plan["source"] == "doctor" and plan["visit_date"] == "2026-12-08"
    history = kit.patient(biz, OWNER, kit.take_token(biz, OWNER, {"doctor_id": surgeon, "name": "Suresh",
                                                                  "phone": "9300005050"}, by_staff=True)["id"])
    assert history["allergies"] == "sulfa, penicillin" and history["prescriptions"][0]["lines"][0]["medicine"] == "Penicillin V 250"
    assert kit.pharmacy(biz, OWNER)["prescriptions"][0]["token"] == 1
    mine = kit.history(PATIENT)["visits"]
    assert mine and mine[-1]["prescription"]["plan_id"] == rx["plan_id"] and mine[0]["hospital"] == "Sai Hospital"
    assert kit.history(STRANGER)["visits"] == []
    assert kit.delete_user(PATIENT) >= 1 and kit.history(PATIENT)["visits"] == []


def test_body_view_page_says_not_an_xray_and_keeps_video_on_the_phone():
    from fastapi.testclient import TestClient

    from server import app

    page = TestClient(app).get("/body-view")
    assert page.status_code == 200
    assert "X-ray కాదు" in page.text and "NOT an X-ray" in page.text
    csp = page.headers["content-security-policy"]
    assert "connect-src 'self' https://cdn.jsdelivr.net https://storage.googleapis.com" in csp  # no upload target
    assert "fetch(" not in page.text and "XMLHttpRequest" not in page.text
    assert page.headers["permissions-policy"] == "camera=(self)"
