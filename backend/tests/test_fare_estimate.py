"""Ride / parcel fare ESTIMATE (owner 2026-12-01): the apps' model -- minimum fare for the first km, then per km;
busy 1.3x, peak 2x cap -- with every number labelled an estimate and no booking claim."""

from fastapi.testclient import TestClient

from app.services import fare_estimate as fares


def test_reads_places_vehicle_and_km():
    assert fares.looks_like_fare_ask("Vuyyuru nunchi Vijayawada ki auto entha")
    assert fares.places("Vuyyuru nunchi Vijayawada ki auto entha") == ("Vuyyuru", "Vijayawada")
    assert fares.places("cab fare from Guntur to Tenali?") == ("Guntur", "Tenali")
    assert fares.vehicles_named("ఉయ్యూరు నుంచి విజయవాడ కి ఆటో ఎంత") == ["auto"]
    assert fares.vehicles_named("tata ace shifting 12 km entha") == ["tata_ace"]
    assert fares.km_said("auto 12 km entha") == 12
    assert not fares.looks_like_fare_ask("auto ante enti")


def test_prices_follow_minimum_then_per_km_and_caps():
    auto = fares.VEHICLES["auto"]
    p = fares.price(auto, 1)
    assert p["fair"] == 40 and p["minimum"] == 40, "inside the minimum km = the minimum fare (rounded to 5)"
    p = fares.price(auto, 12)
    assert p["fair"] == fares._round5(36 + 10 * 18)
    assert p["medium"] >= p["fair"] and p["high"] <= fares._round5(p["fair"] * 2) + 5


def test_answer_is_labelled_estimate_and_asks_km_when_unknown():
    out = fares.estimate("auto entha", None, None)
    assert out["card"] is None and out["pending"] and "కిలోమీటర్లు" in out["reply"]
    out = fares.estimate("auto entha", 10, None, a="A", b="B")
    assert out["card"]["estimate"] and out["card"]["rows"][0]["vehicle"] == "auto"
    assert "అంచనా" in out["reply"] and "ఇప్పుడే వెతుకు" in out["reply"]
    goods = fares.estimate("parcel pampali 5 km", 5, None, te=False)
    assert {r["vehicle"] for r in goods["card"]["rows"]} <= {"parcel_bike", "goods_3w", "tata_ace"}
    assert "Estimates only" in goods["reply"]


def test_rates_can_be_changed_without_code():
    t = fares.rates('{"auto": {"per_km": 20, "evil": 1}, "nope": {}}')
    assert t["auto"]["per_km"] == 20 and "evil" not in t["auto"]


def test_route_answers_with_km_in_the_words():
    from app.api.app_factory import create_app

    client = TestClient(create_app())
    r = client.post("/api/mobility/estimate", json={"text": "bike 6 km entha", "te": True})
    assert r.status_code == 200 and r.json()["card"]["km"] == 6
