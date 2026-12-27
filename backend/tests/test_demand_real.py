"""Something needed now, for real (owner 2026-12-26, docs/designs/full-setup part F): the same talk over the delivery engines. Real people are asked (testers only), code holds the amounts, the
customer's number, the estimate of a work and whose turn it is; the model only talks."""
from __future__ import annotations

import dataclasses
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.api.routes import dispatch as rd
from app.api.routes import test_runs
from app.repositories.command_center_repository import CommandCenterRepository
from app.services import demand_real as dr
from app.services import shopkeeper_talk as st
from app.services.dispatch import Dispatcher
from app.services.session_tokens import issue_token
from tests.test_demand_talk import OK, Brain, say, use

KEY = "owner-dr-key-" + uuid.uuid4().hex[:6]
ADMIN = {"X-ASKODOX-Admin-Key": KEY}


class Maps:
    """Only the places of this test are on the map."""
    enabled = True

    def __init__(self, places):
        self.places, self.asked = places, []

    def geocode(self, query):
        self.asked.append(query)
        hit = next((p for name, p in self.places.items() if query.startswith(name)), None)
        return {"name": f"{query}, map", "latitude": hit[0], "longitude": hit[1]} if hit else None

    def search_places(self, words, **near):
        self.looked = [*getattr(self, "looked", []), words]
        return getattr(self, "shops", {}).get(words, [])

    def compute_route(self, points):
        return {"distance_km": 5.0, "duration_minutes": 14, "encoded_polyline": "_p~iF~ps|U_ulLnnqC"}


class World:
    def __init__(self, monkeypatch, tmp_path):
        from server import app, container

        self.box, self.client = container, TestClient(app)
        monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=KEY))
        monkeypatch.setattr(container, "command_center_repository", CommandCenterRepository(str(tmp_path / "m.db")), raising=False)
        self.now = [datetime.now(timezone.utc)]
        monkeypatch.setattr(container, "dispatcher", Dispatcher(container.settings.database_path, clock=lambda: self.now[0]), raising=False)
        lat, lng = 10 + (uuid.uuid4().int % 6000) / 1000, 75 + (uuid.uuid4().int % 6000) / 1000
        self.a, self.b = (round(lat, 4), round(lng, 4)), (round(lat + 0.03, 4), round(lng + 0.03, 4))
        self.maps = Maps({"బస్టాండ్": self.a, "రైల్వే స్టేషన్": self.b, "గాంధీ నగర్": self.a, "Bus stand": self.a})
        monkeypatch.setattr(container, "google_maps_service", self.maps, raising=False)
        monkeypatch.setattr(container.universal_ai_assistant_service, "anthropic_api_key", "x", raising=False)
        self.pushed = []
        monkeypatch.setattr(rd, "_push", lambda box, user, title, body, key, route="/": self.pushed.append((user, title, body, route)))
        monkeypatch.setattr(st, "asker", lambda service: self.brain)
        from app.services import rate_limit

        monkeypatch.setattr(rate_limit, "check", lambda *a, **k: None)
        self.brain, self.talks = Brain(), {}

    def person(self, tester=True):
        uid = "app-phone-91" + str(9000000000 + uuid.uuid4().int % 999999999)
        if tester:
            test_runs._store(self.box).add_tester(uid[-10:], name="T")
        return uid

    def head(self, user):
        return {"Authorization": f"Bearer {issue_token(user, self.box.settings.session_token_secret)}"}

    def worker(self, *services, tester=True, at=None, name="Ravi", trades=()):
        user, h = self.person(tester), None
        h = self.head(user)
        motor = services[0] != "home_service"
        made = self.client.post("/api/delivery/partners/apply", headers=h, json={"name": name, "services": list(services), "vehicle": "three_wheeler" if motor else "any", "trip_location_consent": True, "trades": list(trades)}).json()
        self.client.post(f"/admin/cc/platform/r/delivery_partners/{made['id']}/actions/approve", headers=ADMIN, json={})
        self.client.patch(f"/admin/cc/platform/r/delivery_partners/{made['id']}", headers=ADMIN, json={"data": {"docs_checked": ["driving_licence", "vehicle_rc", "insurance", "id_proof"]}})
        lat, lng = at or self.a
        on = self.client.post("/api/delivery/partners/me/availability", headers=h, json={"available": True, "latitude": lat, "longitude": lng})
        assert on.status_code == 200, on.text
        return user

    def go(self, user, text="", *rounds, status=200, **more):
        self.brain = Brain(*rounds)
        got = self.client.post("/api/me/demand-talk", headers=self.head(user), json={"real": True, "text": text, "talk_id": self.talks.get(user, ""), **more})
        assert got.status_code == status, got.text
        out = got.json()
        assert not self.brain.rounds, "every answer of the model was needed"
        if status == 200:
            self.talks[user] = out["talk_id"]
        return out

    def job(self, out):
        return rd._delivery().jobs(self.box).get(out["job_id"])


@pytest.fixture()
def w(monkeypatch, tmp_path):
    return World(monkeypatch, tmp_path)


def rows(paper):
    return {r["left"]: r["right"] for r in paper["rows"]}


def slip(w, user, **more):
    return w.go(user, "బస్టాండ్ నుంచి రైల్వే స్టేషన్‌కి ఆటో కావాలి, క్యాష్ ఇస్తాను, 500 నోటు", [use("tell", {"way": "ride", "what": "ఆటో", "from": "బస్టాండ్", "to": "రైల్వే స్టేషన్", "vehicle": "auto", "pay": "cash", "cash_note": 500, **more})], [say("సరేనండి, చూడండి.")])


def visit_slip(w, user):
    return w.go(user, "ఏసీ చల్లగా రావట్లేదు, గాంధీ నగర్ లో", [use("tell", {"way": "visit", "what": "ఏసీ చల్లగా రావట్లేదు", "worker_called": "ఏసీ మెకానిక్", "to": "గాంధీ నగర్"})], [say("సరేనండి, చూడండి.")])


def test_a_ride_from_the_first_word_to_the_stars(w):
    customer, driver = w.person(), w.worker("ride_auto")
    first = slip(w, customer)
    amount = rd.fares.suggest("ride_auto", 5.0, vehicle="auto")["p1"]
    assert first["paper"]["which"] == "slip" and rows(first["paper"])["ఛార్జీ"] == f"₹{amount}", "one amount, the engine's, on the engine's road"
    assert first["real"] and [s["id"] for s in first["sides"]] == ["customer"] and first["job_id"] == ""
    asked = w.go(customer, "అవును", [say("అడుగుతున్నాను.")], yes=True, card=first["paper"]["card"])
    job = w.job(asked)
    assert asked["stage"] == "finding" and asked["live"] and job["is_test"] == 1 and job["distance_km"] == 5.0
    push = next(p for p in w.pushed if p[0] == driver)
    assert push[3] == f"/shopkeeper-talk?mode=demand&job={job['id']}" and "20 s" in push[2]

    offer = w.go(driver, enter=True, job=job["id"])  # no model: the brain has nothing to say
    assert offer["side"] == "worker" and offer["paper"]["which"] == "offer" and f"₹{amount}" in offer["reply"] and 0 < offer["seconds"] <= 20
    assert " · ₹" not in str(offer["paper"]["rows"]), "one amount, not three"
    taken = w.go(driver, "సరే వెళ్తాను")  # said, still no model
    assert taken["stage"] == "coming" and f"₹{amount}" in taken["reply"] and "చిల్లర" in taken["reply"]

    news = w.go(customer, tick=True)
    code = rd.trips(w.box).proofs(f"network:{job['id']}")["pickup"]["otp"]
    assert "Ravi" in news["reply"] and code in news["reply"] and w.go(customer, tick=True)["quiet"], "told once"
    w.go(driver, "కస్టమర్ నంబర్ ఏంటి?", [say("కస్టమర్‌ని అడగండి.")], [say("కస్టమర్‌ని అడగండి.")])
    assert code not in str(w.brain.seen), "his talk does not even know the number"

    w.go(driver, "వచ్చేశాను", [use("moved", {"now": "arrived"})], OK)
    wrong = "0000" if code != "0000" else "1111"
    assert w.go(driver, f"నంబర్ {wrong}", [use("moved", {"now": "started", "code": wrong})], [say("మళ్ళీ అడగండి.")])["stage"] == "there"
    assert w.go(driver, f"నంబర్ {code}", [use("moved", {"now": "started", "code": code})], OK)["stage"] == "moving"
    assert w.go(customer, tick=True)["stage"] == "moving"
    end = w.go(driver, "దించేశాను", [use("moved", {"now": "finished"})], [say("డబ్బు వచ్చిందా?")])
    assert end["stage"] == "at_end"
    over = w.go(driver, "క్యాష్ వచ్చింది", [use("paid", {"by": "cash"})], OK)
    assert over["stage"] == "over" and w.job(over)["status"] == "DELIVERED"
    done = w.go(customer, tick=True)
    assert done["stage"] == "over" and any(p["which"] == "bill" for p in done["papers"]) and not done["live"]
    w.go(customer, "బాగుంది, ఐదు స్టార్లు", [use("stars", {"stars": 5})], OK)
    assert w.job(done)["status"] == "CONFIRMED" and rd.dispatcher(w.box).rating_of("network", job["partner_id"] or w.job(done)["partner_id"]) == 5.0


def test_only_testers_are_asked_and_the_job_is_in_no_figure(w):
    customer = w.person()
    outsider = w.worker("ride_auto", tester=False, name="Outsider")
    before = rd._delivery().jobs(w.box).analytics()
    slip(w, customer)
    got = w.go(customer, "అవును", [say("ఎవరూ దొరకలేదండి.")], yes=True)
    assert got["stage"] == "nobody" and got["paper"]["which"] == "retry" and not any(p[0] == outsider for p in w.pushed)
    assert rd._delivery().jobs(w.box).analytics() == before
    assert w.client.get("/admin/cc/mobility/dispatch", headers=ADMIN).json()["outside_demand"]["top_areas"].get(rd.outside_apps.OutsideDemand.area({"latitude": w.a[0], "longitude": w.a[1]}), 0) == 0
    from app.services.trip_safety import TripSafety

    assert TripSafety(w.box.settings.database_path).demand_near("ride_auto", {"latitude": w.a[0], "longitude": w.a[1]}, "someone") == 0
    w.go(w.person(tester=False), enter=True, status=403)
    w.go(outsider, enter=True, job=got["job_id"], status=403)
    w.go(w.person(), enter=True, job=got["job_id"], status=404)


def test_more_than_the_customer_agreed_to_waits_for_their_yes(w):
    customer, one, two = w.person(), w.worker("ride_auto", name="Ravi"), w.worker("ride_auto", name="Kiran", at=(w.a[0] + 0.03, w.a[1]))
    slip(w, customer)
    asked = w.go(customer, "అవును", OK, yes=True)
    p1 = rd._prices(w.job(asked))["p1"]
    w.go(one, enter=True, job=asked["job_id"])
    far = w.go(one, "5000 రూపాయలు")
    assert "లోపల" in far["reply"] and far["stage"] == "finding", "above twice: said at once, he may name another"
    wants = w.go(one, f"{p1 + 20} ఇస్తే వస్తాను")
    assert wants["stage"] == "quoted" and w.job(asked)["status"] == "PARTNER_SEARCH"
    told = w.go(customer, tick=True)
    assert told["stage"] == "quoted" and f"₹{p1 + 20}" in told["reply"] and told["paper"]["state"] == "open"
    no = w.go(customer, "కాదు", [say("సరే, ఇంకొకరిని అడుగుతున్నాను.")], no=True, card=told["paper"]["card"])
    assert no["stage"] == "finding"
    w.go(two, enter=True, job=asked["job_id"])
    assert w.go(two, f"{p1 - 5} చాలు".replace(" చాలు", " రూపాయలు"))["stage"] == "coming", "up to the agreed amount he has it at once"
    assert w.job(asked)["agreed_fare"] == p1 - 5
    assert w.go(one, tick=True)["stage"] == ""


def test_a_yes_to_a_paper_that_changed_books_nothing(w):
    customer, one = w.person(), w.worker("ride_auto")
    first = slip(w, customer)
    asked = w.go(customer, "అవును", OK, yes=True, card=first["paper"]["card"])
    p1 = rd._prices(w.job(asked))["p1"]
    w.go(one, enter=True, job=asked["job_id"])
    w.go(one, f"{p1 + 10}")
    w.now[0] += timedelta(seconds=60)
    rd.tick_all(w.box)  # an amount above the agreed one is never booked by itself
    late = w.go(customer, "అవును", yes=True, card=first["paper"]["card"])  # the tap was meant for the old slip
    assert "మారింద" in late["reply"] and late["stage"] == "quoted" and w.job(asked)["status"] == "PARTNER_SEARCH"
    assert w.go(customer, "అవును", OK, yes=True, card=late["paper"]["card"])["stage"] == "coming"
    assert w.job(asked)["agreed_fare"] == p1 + 10


def test_nobody_and_ten_minutes_more(w):
    customer = w.person()
    near = w.worker("ride_auto", name="First")
    slip(w, customer)
    asked = w.go(customer, "అవును", OK, yes=True)
    w.go(near, enter=True, job=asked["job_id"])
    assert w.go(near, "కాదు", no=True)["reply"].startswith("సరేనండి")
    none = w.go(customer, tick=True)
    assert none["stage"] == "nobody" and none["paper"]["which"] == "retry" and none["apps"] == []
    look = w.go(customer, "అవును", [say("వెతుకుతూ ఉంటాను.")], yes=True, card=none["paper"]["card"])
    assert look["stage"] == "finding" and look["live"] and w.job(asked)["retry_until"]
    w.pushed.clear()
    late = w.worker("ride_auto", name="Late")
    w.now[0] += timedelta(seconds=30)
    rd.tick_all(w.box)
    assert [p[0] for p in w.pushed if "New trip" in p[1]] == [late], "somebody new is asked, nobody twice"
    w.now[0] += timedelta(seconds=25)
    rd.tick_all(w.box)
    assert w.job(asked)["status"] == "NEEDS_PARTNER" and w.go(customer, tick=True)["quiet"], "still looking"
    w.now[0] += timedelta(minutes=11)
    rd.tick_all(w.box)
    over = w.go(customer, tick=True)
    assert over["stage"] == "nobody" and not w.job(asked)["retry_until"]
    stop = w.go(customer, "వద్దు", [use("answer", {"says": "no"})], [say("సరేనండి.")])
    assert {a["id"] for a in stop["apps"]} >= {"uber", "rapido"} and stop["paper"] is None


def test_the_customer_stops_the_looking(w):
    customer = w.person()
    slip(w, customer)
    w.go(customer, "అవును", OK, yes=True)
    w.go(customer, "అవును", OK, yes=True)
    stop = w.go(customer, "ఇక వెతకొద్దు", [use("keep_looking", {"on": False})], [say("సరేనండి.")])
    assert stop["stage"] == "nobody" and not w.job(stop)["retry_until"] and stop["apps"]
    fresh = slip(w, customer)
    assert fresh["job_id"] == "" and fresh["stage"] == "slip", "a new need is a new job"


def test_a_work_at_home_with_its_estimate(w):
    customer, man = w.person(), w.worker("home_service", name="Suresh")
    assert w.client.put("/api/dispatch/visit-fee", headers=w.head(man), json={"rupees": 250}).json() == {"visit_fee": 250}
    first = visit_slip(w, customer)
    assert rows(first["paper"])["వచ్చి చూడటానికి"] == "₹250", "the worker's own amount"
    asked = w.go(customer, "అవును", OK, yes=True)
    offer = w.go(man, enter=True, job=asked["job_id"])
    assert 170 < offer["seconds"] <= 180 and "3 min" in next(p for p in w.pushed if p[0] == man)[2]
    assert w.go(man, "అవును", yes=True, card=offer["paper"]["card"])["stage"] == "coming"
    w.go(man, "వచ్చాను", [use("moved", {"now": "arrived"})], OK)
    step = w.client.post(f"/api/delivery/jobs/{asked['job_id']}/status", headers=w.head(man), json={"status": "PICKED_UP"})
    assert step.status_code == 409 and step.json()["detail"]["code"] == "needs_yes", "no work before the customer's yes, by any door"
    w.go(man, "గ్యాస్ తగ్గింది. గ్యాస్ 1800, లేబర్ 400", [use("found", {"found": "గ్యాస్ తగ్గింది", "lines": [{"name": "గ్యాస్", "rupees": 1800}, {"name": "లేబర్", "rupees": 400}]})], [say("ఆగండి, అడుగుతున్నాను.")])
    ask = w.go(customer, tick=True)
    assert ask["paper"]["which"] == "work" and "₹2200" in ask["reply"]
    # the worker corrects it meanwhile: the old card says yes to nothing
    w.go(man, "లేబర్ 300 చాలు, గ్యాస్ 1800", [use("found", {"found": "గ్యాస్ తగ్గింది", "lines": [{"name": "గ్యాస్", "rupees": 1800}, {"name": "లేబర్", "rupees": 300}]})], OK)
    late = w.go(customer, "అవును", yes=True, card=ask["paper"]["card"])
    assert "₹2100" in late["reply"] and w.job(asked)["status"] == "ARRIVED_PICKUP"
    assert w.go(customer, "అవును", OK, yes=True, card=late["paper"]["card"])["stage"] == "working"
    assert "పని" in w.go(man, tick=True)["reply"]
    # more work = a new yes, a no leaves the rest
    w.go(man, "పైప్ కూడా మార్చాలి 500", [use("found", {"found": "పైప్", "lines": [{"name": "పైప్", "rupees": 500}]})], OK)
    assert w.go(man, "అయిపోయింది", [use("moved", {"now": "finished"})], [say("వాళ్ళు చెప్పే వరకు ఆగండి.")])["stage"] == "working"
    assert w.go(customer, "కాదు", OK, no=True)["stage"] == "working"
    end = w.go(man, "అయిపోయింది", [use("moved", {"now": "finished"})], OK)
    assert end["stage"] == "at_end" and "₹2100" in w.go(customer, tick=True)["reply"], "the coming is not charged on top"
    over = w.go(man, "ఆన్‌లైన్‌లో వచ్చింది", [use("paid", {"by": "online"})], OK)
    assert over["stage"] == "over" and w.job(over)["details"]["talk"]["paid"]["rupees"] == 2100


def test_only_the_one_who_can_do_the_work_is_asked(w):
    """An AC that does not cool is not a plumber's work; one who never told what he does is asked for everything."""
    customer, plumber, cooler = w.person(), w.worker("home_service", name="Raju", trades=["plumber"]), w.worker("home_service", name="Suresh", trades=["ac_fridge", "appliances"])
    w.go(customer, "ఏసీ చల్లగా రావట్లేదు, గాంధీ నగర్", [use("tell", {"way": "visit", "what": "ఏసీ చల్లగా రావట్లేదు", "trade": "ac_fridge", "to": "గాంధీ నగర్"})], OK)
    asked = w.go(customer, "అవును", OK, yes=True)
    assert w.job(asked)["details"]["trade"] == "ac_fridge"
    offer = w.go(cooler, enter=True, job=asked["job_id"])
    assert offer["paper"]["which"] == "offer"
    assert plumber not in [p[0] for p in w.pushed] and cooler in [p[0] for p in w.pushed]
    w.go(cooler, "కాదు", no=True, card=offer["paper"]["card"])
    w.now[0] += timedelta(seconds=200)
    w.go(customer, tick=True)
    assert plumber not in [p[0] for p in w.pushed], "nor when the first one says no"


def test_a_no_to_the_work_pays_only_the_coming(w):
    customer, man = w.person(), w.worker("home_service")
    visit_slip(w, customer)
    asked = w.go(customer, "అవును", OK, yes=True)
    fee = w.job(asked)["details"]["visit_fee"]
    w.go(man, enter=True, job=asked["job_id"])
    w.go(man, "వస్తాను")
    w.go(man, "వచ్చాను", [use("moved", {"now": "arrived"})], OK)
    w.go(man, "కంప్రెసర్ పోయింది 9000", [use("found", {"found": "కంప్రెసర్", "lines": [{"name": "కంప్రెసర్", "rupees": 9000}]})], OK)
    no = w.go(customer, "కాదు", OK, no=True)
    assert no["stage"] == "at_end" and w.job(asked)["status"] == "ARRIVED_DROP"
    assert w.go(man, "క్యాష్ ఇచ్చారు", [use("paid", {"by": "cash"})], OK)["stage"] == "over"
    assert w.job(asked)["details"]["talk"]["paid"]["rupees"] == fee


def test_his_own_rate_above_the_slip_is_asked_first(w):
    customer = w.person()
    near, far = w.worker("home_service", name="Near"), w.worker("home_service", name="Far", at=(w.a[0] + 0.03, w.a[1]))
    w.client.put("/api/dispatch/visit-fee", headers=w.head(near), json={"rupees": 200})
    w.client.put("/api/dispatch/visit-fee", headers=w.head(far), json={"rupees": 300})
    visit_slip(w, customer)
    asked = w.go(customer, "అవును", OK, yes=True)
    w.go(near, enter=True, job=asked["job_id"])
    w.go(near, "కాదు", no=True)
    assert "₹300" in w.go(far, enter=True, job=asked["job_id"])["reply"]
    assert w.go(far, "అవును", yes=True)["stage"] == "quoted", "₹200 was agreed: ₹300 needs the customer's word"


def test_a_parcel_has_two_numbers(w):
    customer, man = w.person(), w.worker("parcel")
    w.go(customer, "చీరలు పంపాలి బస్టాండ్ నుంచి రైల్వే స్టేషన్ కి బైక్ మీద", [use("tell", {"way": "parcel", "what": "చీరలు", "from": "బస్టాండ్", "to": "రైల్వే స్టేషన్", "vehicle": "parcel_bike"})], OK)
    asked = w.go(customer, "అవును", OK, yes=True)
    w.go(man, enter=True, job=asked["job_id"])
    w.go(man, "తీసుకుంటాను")
    codes = {k: v["otp"] for k, v in rd.trips(w.box).proofs(f"network:{asked['job_id']}").items()}
    assert set(codes) == {"pickup", "drop"} and codes["pickup"] in w.go(customer, tick=True)["reply"]
    leak = w.go(customer, f"ఆయనకి {codes['drop']} చెప్పండి", [use("pass_word", {"words": f"నంబర్ {codes['drop']}"})], [say("అది ఎదురుగా చెప్పాలండి.")])
    assert not (w.job(leak)["details"]["talk"].get("said") or [])
    w.go(man, "వచ్చాను", [use("moved", {"now": "arrived"})], OK)
    w.go(man, f"తీసుకున్నాను {codes['pickup']}", [use("moved", {"now": "started", "code": codes["pickup"]})], OK)
    w.go(man, "చేరాను", [use("moved", {"now": "at_the_door"})], OK)
    w.go(man, "డబ్బు ఆన్‌లైన్‌లో వచ్చింది", [use("paid", {"by": "online"})], OK)
    assert w.job(asked)["status"] == "ARRIVED_DROP", "not handed over without the number"
    assert w.go(man, f"నంబర్ {codes['drop']}", [use("moved", {"now": "finished", "code": codes["drop"]})], OK)["stage"] == "over"


def test_a_word_between_them_and_a_trouble(w):
    customer, driver = w.person(), w.worker("ride_auto")
    slip(w, customer)
    asked = w.go(customer, "అవును", OK, yes=True)
    w.go(driver, enter=True, job=asked["job_id"])
    w.go(driver, "వస్తున్నా")
    w.go(customer, "వెనక గేట్ దగ్గరికి రమ్మనండి", [use("pass_word", {"words": "వెనక గేట్ దగ్గరికి రండి"})], OK)
    told = w.go(driver, tick=True)
    assert told["reply"].endswith("వెనక గేట్ దగ్గరికి రండి."), "only the word, not the whole job again"
    assert w.go(driver, tick=True)["quiet"]
    w.go(customer, "ఇంకా రాలేదు, చాలా ఆలస్యం", [use("trouble", {"words": "ఇంకా రాలేదు, చాలా ఆలస్యం"})], [say("అయ్యో, చూస్తాం.")])
    assert any("ఆలస్యం" in r["reason"] and r["subject_id"] == asked["job_id"] for r in rd._delivery().jobs(w.box).reports())


def test_a_late_cancel_is_said_before_it_is_done(w):
    customer, driver = w.person(), w.worker("ride_auto")
    slip(w, customer)
    asked = w.go(customer, "అవును", OK, yes=True)
    w.go(driver, enter=True, job=asked["job_id"])
    w.go(driver, "వస్తున్నా")
    w.go(driver, "వచ్చేశాను", [use("moved", {"now": "arrived"})], OK)
    with sqlite3.connect(w.box.settings.database_path) as conn:  # he took it a while ago
        conn.execute("UPDATE delivery_jobs SET accepted_at=? WHERE id=?", ((datetime.now(timezone.utc) - timedelta(minutes=20)).isoformat(), asked["job_id"]))
    twice = w.go(customer, "రద్దు చేయండి", [use("change", {"cancel": True})], [use("change", {"cancel": True})], [say("ఇప్పుడు వద్దంటే ₹25 ఇవ్వాలి. సరేనా?")])
    assert twice["stage"] == "there", "the amount is told first, whatever the model does"
    gone = w.go(customer, "సరే రద్దు చేయండి", [use("change", {"cancel": True})], [say("రద్దు చేశాను.")])
    assert gone["stage"] == "cancelled" and "₹25" in w.go(driver, tick=True)["reply"]
    w.go(driver, "ఇచ్చారు", [use("paid", {"by": "cash"})], OK)
    assert rd.safety(w.box).fees_of(partner_user=driver) == []


def test_he_gives_it_back_and_the_next_one_is_asked(w):
    customer, one, two = w.person(), w.worker("ride_auto", name="Ravi"), w.worker("ride_auto", name="Kiran", at=(w.a[0] + 0.03, w.a[1]))
    slip(w, customer)
    asked = w.go(customer, "అవును", OK, yes=True)
    w.go(one, enter=True, job=asked["job_id"])
    w.go(one, "వస్తున్నా")
    assert w.go(customer, tick=True)["stage"] == "coming"
    w.go(one, "బండి ఆగిపోయింది, రాలేను", [use("gives_up", {"why": "బండి ఆగిపోయింది"})], OK)
    assert w.go(customer, tick=True)["stage"] == "finding"
    assert w.go(two, enter=True, job=asked["job_id"])["stage"] == "finding"


def test_a_place_that_is_not_on_the_map_is_marked_by_hand(w):
    customer = w.person()
    first = w.go(customer, "మా ఇల్లు నుంచి రైల్వే స్టేషన్ కి ఆటో", [use("tell", {"way": "ride", "from": "మా ఇల్లు", "to": "రైల్వే స్టేషన్", "vehicle": "auto"})], [say("ఇల్లు ఎక్కడో మ్యాప్‌లో పెట్టండి.")])
    assert first["pin"] == {"which": "from", "words": "మా ఇల్లు"} and first["paper"] is None
    put = w.go(customer, "", mark="from", marked={"lat": w.a[0], "lng": w.a[1], "address": "Gandhi road"})
    assert put["pin"] is None and put["paper"]["which"] == "slip" and rows(put["paper"])["మ్యాప్‌లో (నుంచి)"] == "Gandhi road"
    here = w.person()
    got = w.go(here, "నేను ఉన్న చోటు నుంచి రైల్వే స్టేషన్ కి ఆటో", [use("tell", {"way": "ride", "from_here": True, "to": "రైల్వే స్టేషన్", "vehicle": "auto"})], OK, here={"lat": w.a[0], "lng": w.a[1], "address": "Vuyyuru"})
    assert got["paper"]["which"] == "slip" and "రైల్వే స్టేషన్, Vuyyuru" in w.maps.asked, "looked for near them first"


def test_a_phone_that_tells_no_place_gets_the_map_button(w):
    """Real model 2026-12-26: "from my home" was refused, nothing was written and no map button came."""
    customer = w.person()
    got = w.go(customer, "ఇక్కడి నుంచి రైల్వే స్టేషన్ కి ఆటో", [use("tell", {"way": "ride", "from_here": True, "to": "రైల్వే స్టేషన్", "vehicle": "auto"})], [say("మీ చోటు మ్యాప్‌లో పెట్టండి.")])
    assert got["pin"] == {"which": "from", "words": "మీరు ఉన్న చోటు"} and "మీరు ఉన్న చోటు" not in " ".join(w.maps.asked)
    put = w.go(customer, "", mark="from", marked={"lat": w.a[0], "lng": w.a[1], "address": "Gandhi road"})
    assert put["paper"]["which"] == "slip"
    again = w.go(customer, "మా ఇంటి నుంచే, క్యాష్ ఇస్తాను", [use("tell", {"way": "ride", "from": "మా ఇల్లు", "to": "రైల్వే స్టేషన్", "vehicle": "auto", "pay": "cash"}), use("answer", {"says": "asks"})], OK)
    assert again["pin"] is None and again["stage"] == "slip" and [p["which"] for p in again["papers"]] == ["slip"], "what they marked themselves stays"
    still = w.go(customer, "ఇక్కడి నుంచే", [use("tell", {"way": "ride", "from_here": True, "to": "రైల్వే స్టేషన్", "vehicle": "auto"}), use("answer", {"says": "asks"})], OK)
    assert still["pin"] is None and still["stage"] == "slip"
    late = w.person()  # the address told only after the map button was asked for (real model 2026-12-26: noted in words, never looked up)
    w.go(late, "ఏసీ చల్లగా రావట్లేదు", [use("tell", {"way": "visit", "what": "ఏసీ", "to_here": True})], OK)
    found = w.go(late, "స్ప్లిట్ ఏసీ, గాంధీ నగర్", [say("రాసుకున్నాను.")], [use("tell", {"way": "visit", "what": "స్ప్లిట్ ఏసీ", "to": "గాంధీ నగర్"})], OK)
    assert found["pin"] is None and found["paper"]["which"] == "slip"
    named = w.go(w.person(), "ఇక్కడ ఏసీ పని, గాంధీ నగర్", [use("tell", {"way": "visit", "what": "ఏసీ పని", "to_here": True, "to": "గాంధీ నగర్"})], OK)
    assert named["pin"] is None and named["paper"]["which"] == "slip", "the name they said is looked up"


def test_the_money_that_came_is_written_not_asked_about(w):
    customer, man = w.person(), w.worker("ride_auto", name="Ravi")
    slip(w, customer)
    asked = w.go(customer, "అవును", OK, yes=True)
    offer = w.go(man, enter=True, job=asked["job_id"])
    w.go(man, "అవును", yes=True, card=offer["paper"]["card"])
    w.go(man, "వచ్చాను", [use("moved", {"now": "arrived"})], OK)
    code = rd.trips(w.box).proofs(f"network:{asked['job_id']}")["pickup"]["otp"]
    w.go(man, f"నంబర్ {code}", [use("moved", {"now": "started", "code": code})], OK)
    w.go(man, "దించేశాను", [use("moved", {"now": "finished"})], OK)
    asks = w.go(man, "చిల్లర లేదు ఏం చేయాలి?", [say("ఎంత ఇచ్చారు?")], [use("nothing_to_write", {})], [say("పక్క షాపులో అడగండి.")])
    assert asks["stage"] == "at_end" and asks["reply"] == "పక్క షాపులో అడగండి."
    assert w.go(man, "క్యాష్ ఇచ్చారు", [say("ఎంత ఇచ్చారు?")], [use("paid", {"by": "cash", "given": 500})], OK)["stage"] == "over", "the 500 stood on the slip, he did not say it"


def test_a_typed_yes_never_agrees_to_an_amount_that_was_not_shown(w):
    customer, one, two = w.person(), w.worker("home_service", name="Suresh"), w.worker("home_service", name="Kiran")
    visit_slip(w, customer)
    asked = w.go(customer, "అవును", OK, yes=True)
    first = one if any(p[0] == one for p in w.pushed) else two
    other = two if first == one else one
    w.go(first, "అవును", yes=True, card=w.go(first, enter=True, job=asked["job_id"])["paper"]["card"])
    w.go(first, "వచ్చాను", [use("moved", {"now": "arrived"})], OK)
    w.go(first, "గ్యాస్ 400", [use("found", {"found": "గ్యాస్", "lines": [{"name": "గ్యాస్", "rupees": 400}]})], OK)
    assert "₹400" in w.go(customer, tick=True)["reply"]
    w.go(first, "గ్యాస్ 4000", [use("found", {"found": "గ్యాస్", "lines": [{"name": "గ్యాస్", "rupees": 4000}]})], OK)
    late = w.go(customer, "అవును")
    assert "₹4000" in late["reply"] and late["stage"] == "there", "shown first, nothing is begun"
    # he gives it up: his figure and what the customer says after it are not his, and not the next one's figure
    w.go(first, "నేను చేయలేను", [use("gives_up", {"why": "పని ఉంది"})], OK)
    w.go(other, "అవును", yes=True, card=w.go(other, enter=True, job=asked["job_id"])["paper"]["card"])
    w.go(customer, "9 గంటలకి రమ్మనండి", [use("pass_word", {"words": "9 గంటలకి రండి"})], OK)
    assert "9 గంటలకి" not in str(w.go(first, tick=True)) and "9 గంటలకి" in w.go(other, tick=True)["reply"]
    w.go(other, "వచ్చాను", [use("moved", {"now": "arrived"})], OK)
    now = w.go(customer, tick=True)
    assert "4000" not in str(now["paper"]) and "4000" not in now["reply"]


def test_an_amount_beside_other_words_is_never_lost(w):
    customer, one = w.person(), w.worker("ride_auto", name="Ravi")
    slip(w, customer)
    asked = w.go(customer, "అవును", OK, yes=True)
    more = rd._prices(w.job(asked))["p1"] + 20
    w.go(one, enter=True, job=asked["job_id"])
    assert w.go(one, f"{more} నిమిషాల్లో రాగలనా?", [use("answer", {"says": "asks"})], [use("answer", {"says": "asks"})], [say("వెళ్తారా?")])["stage"] == "finding"
    got = w.go(one, f"ట్రాఫిక్ ఎక్కువ, {more} ఇస్తే వస్తాను")  # no model
    assert got["stage"] == "quoted" and f"₹{more}" in w.go(customer, tick=True)["reply"]


def test_the_tools_of_the_practice_do_not_exist_here(w):
    names = {t["name"] for ts in dr.TOOLS.values() for t in ts}
    assert not names & {"open_shop", "take", "shop_says", "settle"}
    tell = next(t for t in dr.TOOLS["customer"] if t["name"] == "tell")["input_schema"]["properties"]
    assert not {"km", "visit_fee", "when"} & set(tell) and tell["way"]["enum"] == ["ride", "parcel", "visit"]
    customer = w.person()
    out = w.go(customer, "బిర్యానీ కావాలి", [use("find_shop", {"words": "zzqxv qqzzx"})], [say("ఆ షాప్ ఇంకా లేదండి.")])
    assert out["doors"] == []
    join = w.go(customer, "నేను ఆటో నడుపుతాను, చేరాలి", [use("other_door", {"to": "join"})], OK)
    assert join["doors"][0]["route"] == "/me/join-partner"


def test_the_practice_is_untouched_and_the_two_do_not_mix(w):
    user = w.person()
    w.brain = Brain([say("నమస్కారం, ఏం కావాలండి?")])
    old = w.client.post("/api/me/demand-talk", headers=w.head(user), json={"enter": True}).json()
    assert [s["id"] for s in old["sides"]] == ["customer", "worker", "office"] and "real" not in old
    w.talks[user] = old["talk_id"]
    w.go(user, "ఆటో కావాలి", status=404)


def test_what_is_kept_and_what_goes_with_the_account(w):
    customer, man = w.person(), w.worker("home_service")
    w.client.put("/api/dispatch/visit-fee", headers=w.head(man), json={"rupees": 200})
    visit_slip(w, customer)
    asked = w.go(customer, "అవును", OK, yes=True)
    kept = st.TalkStore(w.box.settings.database_path).read(customer, w.talks[customer])["job"]
    assert set(kept) <= {"id", "old", "fee_said"}, "no place or number of a real job is copied into the talk"
    w.go(man, enter=True, job=asked["job_id"])
    w.go(man, "వస్తాను")
    w.go(man, "వచ్చాను", [use("moved", {"now": "arrived"})], OK)
    w.go(man, "పైప్ 300", [use("found", {"found": "పైప్", "lines": [{"name": "పైప్", "rupees": 300}]})], OK)
    with sqlite3.connect(w.box.settings.database_path) as conn:
        dr.erase_in(conn, man)
        assert conn.execute("SELECT COUNT(*) FROM visit_estimates WHERE worker=?", (man,)).fetchone()[0] == 0
        assert conn.execute("SELECT COUNT(*) FROM partner_visit_fee WHERE user_id=?", (man,)).fetchone()[0] == 0


@pytest.mark.parametrize("language", ["te", "hi", "en", "ta"])
def test_every_line_can_be_said(language):
    values = {k: "1" for k in ("who", "words", "name", "wants", "minutes", "number", "apps", "found", "total", "due", "fee", "what", "from", "to", "km", "p1", "away", "rupees", "first", "change", "minimum", "max", "n", "code")}
    for key in (*dr._LINES, *dr._BITS):
        assert "{" not in dr._line(key, language, **values)


@pytest.mark.parametrize("tester", [True, False])
def test_a_ride_asked_in_the_home_chat_opens_the_talk_with_their_words(w, monkeypatch, tester):
    """Owner's phone 2026-12-27: the home chat answered with the old fare card. Testers go to the real talk; others keep the card."""
    from urllib.parse import parse_qs, urlparse

    from types import SimpleNamespace

    # A service of its own: another test may have left its own stand-in on the shared container.
    service = SimpleNamespace(anthropic_api_key="x", decide=lambda *_a, **_k: {"reply": "ok", "domain": "GENERAL", "transactional": False, "action": "search_ride", "confidence": 0.9, "chat_card": "fare", "entities": {}})
    monkeypatch.setattr(w.box, "universal_ai_assistant_service", service)
    said = "bus stand నుంచి railway station దగ్గరికి ఆటో కావాలి... 2+1 మంది ~ 5 & 'ఇప్పుడే'?"
    got = w.client.post("/api/in-app/assistant", headers=w.head(w.person(tester)), json={"message": said, "locale": "te", "capabilities": ["chat_cards", "app_actions", "auto_open"]}).json()
    if tester:
        at = urlparse(got["app_action"]["route"])
        assert at.path == "/shopkeeper-talk" and parse_qs(at.query) == {"mode": ["demand"], "real": ["1"], "say": [said]} and got["chat_card"] == "" and not got["transactional"]
        # The phone drops a link it does not find plain: its own rule, read from the app (owner's phone 2026-12-27: nothing opened).
        import re
        from pathlib import Path

        dart = (Path(__file__).resolve().parents[2] / "lib/services/in_app_assistant_service.dart").read_text(encoding="utf-8")
        rule = re.search(r"bool askodoxIsInternalRoute.*?RegExp\(r'(.+?)'\)", dart, re.S).group(1)
        assert re.match(rule, got["app_action"]["route"]) and ".." not in got["app_action"]["route"]
    else:
        assert got["chat_card"] == "fare" and not got["app_action"]


# ------------------------------------------------------------------ the trip card (owner's phone 2026-12-27, docs/designs/ride-map)
def spot(at, name="Benz Circle"):
    return {"lat": at[0], "lng": at[1], "address": name}


def test_the_card_is_there_at_once_and_a_ride_is_booked_with_fingers_only(w):
    one, me = w.worker("ride_auto", name="Ravi"), w.person()
    here = {"here": spot(w.a, "Vuyyuru, Andhra Pradesh"), "here_exact": True}
    first = w.go(me, enter=True, **here)["trip"]
    assert first["from"]["words"] == "మీరు ఉన్న చోటు" and first["from"]["lat"] == w.a[0] and first["needs"] == ["to", "vehicle"] and not first["open"] and first["rupees"] == 0
    put = w.go(me, mark="to", marked=spot(w.b), **here)
    trip = put["trip"]
    assert trip["open"] and trip["way"] == "ride" and trip["vehicle"] == "auto" and trip["pay"] == "cash" and trip["needs"] == [] and trip["minutes"] == 14 and trip["line"] and trip["km"] == 5.0
    assert {v["id"]: v["rupees"] for v in trip["vehicles"]}["auto"] == trip["rupees"] and len(trip["vehicles"]) == 4 and trip["card"] == put["paper"]["card"]
    bike = w.go(me, vehicle="bike", **here)["trip"]
    assert bike["vehicle"] == "bike" and bike["rupees"] == {v["id"]: v["rupees"] for v in trip["vehicles"]}["bike"] and bike["card"] != trip["card"]
    auto = w.go(me, vehicle="auto", pay="online", **here)["trip"]
    assert auto["pay"] == "online"
    said = w.go(me, "క్యాష్ ఇస్తాను", [use("tell", {"way": "ride", "pay": "cash", "to": "Benz Circle"}), use("answer", {"says": "asks"})], OK, **here)["trip"]
    assert said["minutes"] == 14 and said["line"] and said["pay"] == "cash" and said["to"]["lat"] == w.b[0], "the words after it lose neither the road nor the pin"
    asked = w.go(me, "అవును", OK, yes=True, card=said["card"], **here)
    assert asked["job_id"] and asked["trip"] is None
    assert w.job(asked)["pickup"]["label"] == "Vuyyuru, Andhra Pradesh", "the driver never reads 'where you are'"
    assert "Vuyyuru" in w.go(one, enter=True, job=asked["job_id"])["reply"]


def test_a_moved_pin_is_never_booked_with_the_old_yes(w):
    w.worker("ride_auto")
    me = w.person()
    w.go(me, mark="from", marked=spot(w.a, "Vuyyuru"))
    old = w.go(me, mark="to", marked=spot(w.b, "Vuyyuru"))["trip"]
    new = w.go(me, mark="to", marked=spot((w.b[0] + 0.01, w.b[1]), "Vuyyuru"))["trip"]
    assert new["open"] and new["rupees"] == old["rupees"] and new["card"] != old["card"], "same name, same amount, another place"
    late = w.go(me, "అవును", yes=True, card=old["card"])
    assert not late["job_id"] and late["trip"]["open"]
    same = w.go(me, mark="to", marked=spot(w.a, "Vuyyuru"))["trip"]
    assert not same["open"] and same["problem"] and same["rupees"] == 0 and same["card"] == ""
    no_card = w.go(me, "", yes=True, card=new["card"])
    assert not no_card["job_id"]
    back = w.go(me, mark="to", marked=spot(w.b, "Vuyyuru"))["trip"]
    turned = w.go(me, swap=True)["trip"]
    assert turned["open"] and (turned["from"]["lat"], turned["to"]["lat"]) == (back["to"]["lat"], back["from"]["lat"])


def test_no_on_the_card_books_nothing_and_a_tap_begins_again(w):
    me = w.person()
    w.go(me, mark="from", marked=spot(w.a))
    card = w.go(me, mark="to", marked=spot(w.b))["trip"]["card"]
    no = w.go(me, "కాదు", no=True, card=card)
    assert no["trip"]["needs"] == ["to"] and not no["trip"]["open"] and not no["job_id"] and no["trip"]["from"]["lat"] == w.a[0]
    assert w.go(me, mark="to", marked=spot(w.b))["trip"]["open"]


def test_a_parcel_by_fingers_waits_for_what_it_is(w):
    me = w.person()
    w.go(me, mark="from", marked=spot(w.a))
    w.go(me, mark="to", marked=spot(w.b))
    parcel = w.go(me, way="parcel")["trip"]
    assert parcel["needs"] == ["what"] and not parcel["open"] and parcel["vehicle"] == "parcel_bike" and all(v["rupees"] for v in parcel["vehicles"])
    told = w.go(me, "పుస్తకాల పెట్టె", [use("tell", {"way": "parcel", "what": "పుస్తకాల పెట్టె"})], OK)["trip"]
    assert told["open"] and told["what"] == "పుస్తకాల పెట్టె"


def test_a_whole_town_is_never_taken_for_the_station(w):
    me, asked = w.person(), []
    town = {"name": "Vuyyuru, Andhra Pradesh 521165, India", "latitude": w.a[0], "longitude": w.a[1], "types": ["locality", "political"]}
    w.maps.geocode = lambda q: asked.append(q) or (dict(town) if "Vuyyuru" in q else None)
    here = {"here": spot(w.a, "Vuyyuru, Andhra Pradesh"), "here_exact": True}
    tell = [use("tell", {"way": "ride", "from_here": True, "to": "railway station", "vehicle": "auto"})]
    lost = w.go(me, "ఇక్కడి నుంచి railway station కి ఆటో", tell, OK, **here)
    assert lost["trip"]["needs"] == ["to"] and not lost["trip"]["open"] and lost["paper"] is None
    count = len(asked)
    w.go(me, "క్యాష్", [use("tell", {"way": "ride", "to": "railway station", "pay": "cash"})], OK, **here)
    assert len(asked) == count, "a place that was not found is not paid for again"
    w.maps.shops = {"railway station": [{"name": "Gudivada Junction", "address": "9R8V+XCV, Gudivada, Andhra Pradesh", "latitude": w.b[0], "longitude": w.b[1], "types": ["train_station"]}]}
    got = w.go(w.person(), "ఇక్కడి నుంచి railway station కి ఆటో", tell, OK, **here)["trip"]
    assert got["open"] and got["to"]["label"] == "Gudivada Junction, Gudivada, Andhra Pradesh"


def test_a_town_picked_by_hand_is_not_where_they_stand(w):
    me = w.person()
    rough = {"here": spot(w.a, "Vuyyuru"), "here_exact": False}
    assert w.go(me, enter=True, **rough)["trip"]["from"]["lat"] is None
    got = w.go(me, "ఇక్కడి నుంచి రైల్వే స్టేషన్ కి ఆటో", [use("tell", {"way": "ride", "from_here": True, "to": "రైల్వే స్టేషన్", "vehicle": "auto"})], OK, **rough)
    assert got["trip"]["needs"] == ["from"] and got["pin"]["which"] == "from"


def test_my_home_is_never_looked_for_and_a_work_at_home_has_no_trip_card(w):
    me = w.person()
    got = w.go(me, "మా ఇల్లు నుంచి రైల్వే స్టేషన్ కి ఆటో", [use("tell", {"way": "ride", "from": "మా ఇల్లు", "to": "రైల్వే స్టేషన్", "vehicle": "auto"})], OK)
    assert got["trip"]["needs"] == ["from"] and not any("ఇల్లు" in q for q in w.maps.asked)
    assert w.go(w.person(), "గాంధీ నగర్ లో ఏసీ పని", [use("tell", {"way": "visit", "what": "ఏసీ పని", "to": "గాంధీ నగర్"})], OK)["trip"] is None


def ride(to, **more):
    return use("tell", {"way": "ride", "to": to, **more})


def test_a_pin_put_by_hand_moves_only_when_another_place_is_named(w):
    me, far = w.person(), (w.b[0] + 0.02, w.b[1])
    w.maps.places["Benz Circle"] = far
    w.go(me, mark="from", marked=spot(w.a, "Vuyyuru"))
    w.go(me, mark="to", marked=spot(w.b, "Benz Circle, Vijayawada"))
    short = w.go(me, "బైక్ కావాలి", [ride("Benz Circle", vehicle="bike"), use("answer", {"says": "asks"})], OK)["trip"]
    assert short["open"] and short["to"]["lat"] == w.b[0]
    other = w.go(me, "క్యాష్ ఇస్తాను", [ride("గాంధీ సెంటర్", pay="cash"), use("answer", {"says": "asks"})], OK)["trip"]
    assert other["to"]["lat"] == w.b[0] and other["to"]["words"] == "Benz Circle", "nobody named it: neither the pin nor its name changes"
    lost = w.go(me, "no, to the railway station", [ride("railway station"), use("answer", {"says": "asks"})], OK)["trip"]
    assert lost["needs"] == ["to"] and not lost["open"], "never the old pin under a new name"


def test_a_work_at_home_never_goes_where_the_ride_was_to_go(w):
    me = w.person()
    w.go(me, mark="from", marked=spot(w.a))
    w.go(me, mark="to", marked=spot(w.b))
    got = w.go(me, "మా ఇంట్లో ఏసీ పని చేయట్లేదు", [use("tell", {"way": "visit", "what": "ఏసీ", "to_here": True}), use("answer", {"says": "asks"})], OK, here=spot(w.a, "Vuyyuru"), here_exact=True)
    assert got["trip"] is None and dict(rows(got["paper"])) and "Benz Circle" not in str(got["paper"])
    nowhere = w.person()
    w.go(nowhere, mark="to", marked=spot(w.b))
    asked = w.go(nowhere, "మా ఇంట్లో ఏసీ పని చేయట్లేదు", [use("tell", {"way": "visit", "what": "ఏసీ", "to_here": True})], OK)
    assert asked["paper"] is None and asked["pin"]["which"] == "to"


def test_only_a_town_they_named_is_taken_as_a_town(w):
    town = {"name": "Vuyyuru, Andhra Pradesh 521165, India", "latitude": w.b[0], "longitude": w.b[1], "types": ["locality", "political"]}
    w.maps.geocode = lambda q: dict(town) if "Vuyyuru" in q else None
    here = {"here": spot(w.a, "Penamaluru"), "here_exact": True}
    say_to = lambda words: w.go(w.person(), f"ఇక్కడి నుంచి {words} కి ఆటో", [ride(words, from_here=True, vehicle="auto")], OK, **here)["trip"]  # noqa: E731
    assert say_to("Vuyyuru railway station")["needs"] == ["to"]
    assert say_to("Vuyyuru")["open"]
    w.maps.shops = {"ఉయ్యూరు": [{"name": "Vuyyuru", "address": "Vuyyuru, Andhra Pradesh", **{k: town[k] for k in ("latitude", "longitude", "types")}}]}
    assert say_to("ఉయ్యూరు")["open"]


@pytest.mark.parametrize("words", ["మా ఆఫీస్", "my office", "ఇక్కడ", "మా ఇంటి నుంచి", "मेरा घर"])
def test_words_only_they_understand_are_never_looked_up(w, words):
    w.maps.search_places = lambda *a, **k: [{"name": "Sai Office", "address": "", "latitude": w.a[0], "longitude": w.a[1], "types": ["store"]}]
    got = w.go(w.person(), f"{words} రైల్వే స్టేషన్ ఆటో", [ride("రైల్వే స్టేషన్", vehicle="auto", **{"from": words})], OK, here=spot(w.a, "Vuyyuru"), here_exact=False)
    assert got["trip"]["needs"] == ["from"]
