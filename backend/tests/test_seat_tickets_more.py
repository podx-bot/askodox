"""Owner 2026-12-11 ("BookMyShow marichi poyam"): the no-partner ticket pieces on the seats engine -- gate QR check
with అవును / సరిచెయ్యి / కాదు, shows near me, repeat shows, the venue's cancel rule -- and partner inventory behind the
OFF flag tickets.partner_inventory (sandbox TEST only). Test accounts only."""
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.services import ticket_partners
from app.services.pos_seats import ENTRY_PREFIX, PosSeats, parse_entry
from app.services.pos_store import IST, PosError, PosStore
from app.services.session_tokens import issue_token
from app.services.shop_follows import ShopFollows


def _user():
    return f"app-phone-95{uuid.uuid4().int % 10**8:08d}"


@pytest.fixture()
def venue(tmp_path):
    store = PosStore(str(tmp_path / "pos.db"))
    owner = _user()
    biz = store.create_business(owner, {"name": "TEST Raja Theatre", "state_code": "37"})["id"]
    seats = PosSeats(store)
    unit = seats.save_unit(biz, owner, {"name": "Screen 1", "rows": 3, "per_row": 5, "classes": "A Silver, B-C Gold"})
    return store, seats, owner, biz, unit


def _show(seats, owner, biz, unit, title="TEST Movie", hours=5):
    return seats.add_show(biz, owner, {"unit_id": unit["id"], "title": title, "prices": {"all": 10000},
                                       "starts_at": (datetime.now(timezone.utc) + timedelta(hours=hours)).isoformat()})


def test_ticket_qr_lets_in_once_only_on_yes(venue):
    store, seats, owner, biz, unit = venue
    show = _show(seats, owner, biz, unit, hours=1)
    buyer = _user()
    ticket = seats.book(buyer, biz, show["id"], ["A1", "A2"])
    assert ticket["qr"].startswith(ENTRY_PREFIX) and parse_entry(ticket["qr"])[0] == ticket["id"]
    mine = seats.mine(buyer)
    assert mine[0]["qr"] == ticket["qr"], "the customer's ticket shows the same QR"

    pre = seats.entry_preview(biz, owner, ticket["qr"])
    assert pre["seats"] == ["A1", "A2"] and pre["reply"].endswith("లోపలికి పంపనా? అవును / సరిచెయ్యి / కాదు")
    assert pre["warn"] == ""
    for answer in ("no", "stop"):
        out = seats.entry_confirm(biz, owner, ticket["qr"], answer)
        assert out["let_in"] is False and out["status"] == "booked"
    out = seats.entry_confirm(biz, owner, ticket["qr"], "yes")
    assert out["let_in"] is True and out["status"] == "used"
    with pytest.raises(PosError) as again:
        seats.entry_preview(biz, owner, ticket["qr"])
    assert again.value.code == "used" and "వాడేశారు" in again.value.extra["te"]
    assert "qr" not in seats.mine(buyer)[0], "a used ticket has no gate QR any more"


def test_gate_refuses_wrong_token_cancelled_other_venue_and_strangers(venue, tmp_path):
    store, seats, owner, biz, unit = venue
    show = _show(seats, owner, biz, unit)
    buyer = _user()
    ticket = seats.book(buyer, biz, show["id"], ["B1"])
    ticket_id, token = parse_entry(ticket["qr"])
    with pytest.raises(PosError) as bad:
        seats.entry_preview(biz, owner, f"{ENTRY_PREFIX}{ticket_id}.{'x' * len(token)}")
    assert bad.value.code == "bad_code"
    with pytest.raises(PosError) as junk:
        seats.entry_preview(biz, owner, "ASKODOX-ORDER:abc")
    assert junk.value.code == "not_ticket"
    other_owner = _user()
    other = store.create_business(other_owner, {"name": "TEST Other Hall", "state_code": "37"})["id"]
    with pytest.raises(PosError) as elsewhere:
        seats.entry_preview(other, other_owner, ticket["qr"])
    assert elsewhere.value.code == "ticket", "another venue cannot let this ticket in"
    with pytest.raises(PosError) as stranger:
        seats.entry_preview(biz, _user(), ticket["qr"])
    assert stranger.value.code == "business"
    seats.cancel_mine(buyer, ticket["id"])
    with pytest.raises(PosError) as gone:
        seats.entry_confirm(biz, owner, ticket["qr"], "yes")
    assert gone.value.code == "cancelled"


def test_gate_warns_when_the_show_is_far_away(venue):
    store, seats, owner, biz, unit = venue
    show = _show(seats, owner, biz, unit, hours=30)
    ticket = seats.book(_user(), biz, show["id"], ["C1"])
    assert "జాగ్రత్త" in seats.entry_preview(biz, owner, ticket["qr"])["warn"]


def test_repeat_shows_make_a_week_and_skip_the_ones_already_there(venue):
    store, seats, owner, biz, unit = venue
    tomorrow = (datetime.now(IST) + timedelta(days=1)).date().isoformat()
    data = {"unit_id": unit["id"], "title": "TEST Movie", "times": ["11:00", "14:00", "18:00", "21:00"],
            "start_date": tomorrow, "days": 7, "prices": {"Silver": 8000, "Gold": 12000}}
    first = seats.add_shows_repeat(biz, owner, data)
    assert first["made"] == 28 and first["skipped"] == 0
    again = seats.add_shows_repeat(biz, owner, {**data, "days": 8})
    assert again["made"] == 4 and again["skipped"] == 28
    with pytest.raises(PosError):
        seats.add_shows_repeat(biz, owner, {**data, "times": ["25:00"]})
    with pytest.raises(PosError):
        seats.add_shows_repeat(biz, owner, {**data, "days": 15})
    with pytest.raises(PosError):
        seats.add_shows_repeat(biz, _user(), data)


def test_venue_cancel_rule(venue):
    store, seats, owner, biz, unit = venue
    assert seats.rules(biz, owner)["cancel_hours"] == 1
    show = _show(seats, owner, biz, unit, hours=5)
    buyer = _user()
    ticket = seats.book(buyer, biz, show["id"], ["A3"])
    seats.set_cancel_hours(biz, owner, 6)
    assert seats.show(biz, show["id"])["cancel_hours"] == 6
    with pytest.raises(PosError) as late:
        seats.cancel_mine(buyer, ticket["id"])
    assert late.value.code == "too_late" and late.value.extra["hours"] == 6
    seats.set_cancel_hours(biz, owner, 0)
    assert seats.cancel_mine(buyer, ticket["id"])["status"] == "cancelled"
    with pytest.raises(PosError):
        seats.set_cancel_hours(biz, owner, 73)
    with pytest.raises(PosError):
        seats.set_cancel_hours(biz, _user(), 2)


def test_shows_near_me_across_venues(venue):
    store, seats, owner, biz, unit = venue
    follows = ShopFollows(store.db_path)
    follows.save_profile(biz, owner, {"lat": "16.5062", "lng": "80.6480"})  # Vijayawada
    far_owner = _user()
    far = store.create_business(far_owner, {"name": "TEST Far Hall", "state_code": "36"})["id"]
    follows.save_profile(far, far_owner, {"lat": "17.3850", "lng": "78.4867"})  # Hyderabad
    far_unit = seats.save_unit(far, far_owner, {"name": "Hall", "rows": 1, "per_row": 5})
    _show(seats, owner, biz, unit, title="TEST Pushpa")
    _show(seats, owner, biz, unit, title="TEST Other Film", hours=6)
    _show(seats, far_owner, far, far_unit, title="TEST Pushpa")
    out = seats.near(16.51, 80.64)
    assert [s["title"] for s in out["shows"]] == ["TEST Pushpa", "TEST Other Film"]
    assert out["shows"][0]["venue"] == "TEST Raja Theatre" and out["shows"][0]["distance_km"] < 2
    assert [s["title"] for s in seats.near(16.51, 80.64, q="pushpa")["shows"]] == ["TEST Pushpa"]
    assert len(seats.near(17.38, 78.48)["shows"]) == 1
    with pytest.raises(PosError):
        seats.near("x", 1)
    merged = seats.near(16.51, 80.64, partner_shows=ticket_partners.SandboxTicketPartner().shows(16.5, 80.6))
    assert sum(1 for s in merged["shows"] if s["partner"]) == 3


def test_partner_inventory_is_off_and_sandbox_only():
    assert ticket_partners.providers({}) == []
    assert ticket_partners.providers({"ASKODOX_TICKET_PARTNER": "live"}) == []
    shows = ticket_partners.partner_shows(ticket_partners.providers({"ASKODOX_TICKET_PARTNER": "sandbox"}), 16.5, 80.6)
    assert shows and all(s["test"] and not s["bookable"] and s["title"].startswith("TEST") for s in shows)

    class Broken:
        def shows(self, *a):
            raise RuntimeError("down")

    assert ticket_partners.partner_shows([Broken()], 0, 0) == []
    from app.repositories.command_center_repository import FEATURE_FLAGS, FLAG_DEFAULTS

    assert ticket_partners.FLAG in FEATURE_FLAGS and FLAG_DEFAULTS[ticket_partners.FLAG] is False


def test_routes_gate_repeat_rules_and_near(monkeypatch):
    """Through the real HTTP routes, both sides: a TEST venue sets shows, a TEST buyer books, the gate lets in once."""
    from server import app, container
    from app.api.routes import command_center as cc, test_runs

    client = TestClient(app)
    owner, buyer = _user(), _user()
    ho = {"Authorization": f"Bearer {issue_token(owner, container.settings.session_token_secret)}"}
    hb = {"Authorization": f"Bearer {issue_token(buyer, container.settings.session_token_secret)}"}
    biz = client.post("/api/pos/businesses", headers=ho, json={"name": "TEST Gate Hall", "state_code": "37"}).json()["id"]
    unit = client.post(f"/api/pos/businesses/{biz}/seat-units", headers=ho,
                       json={"name": "Hall", "rows": 2, "per_row": 4}).json()
    day = (datetime.now(IST) + timedelta(days=2)).date().isoformat()
    made = client.post(f"/api/pos/businesses/{biz}/shows/repeat", headers=ho, json={
        "unit_id": unit["id"], "title": "TEST Drama", "times": ["18:30"], "start_date": day, "days": 2,
        "prices": {"all": 5000}})
    assert made.status_code == 200 and made.json()["made"] == 2, made.text
    assert client.post(f"/api/pos/businesses/{biz}/seat-rules", headers=ho, json={"cancel_hours": 3}).json()["cancel_hours"] == 3
    assert client.get(f"/api/pos/businesses/{biz}/seat-rules", headers=hb).status_code in (403, 404)
    show_id = client.get(f"/api/pos/shops/{biz}/shows", headers=hb).json()["shows"][0]["id"]
    ticket = client.post(f"/api/pos/shops/{biz}/shows/{show_id}/book", headers=hb, json={"seats": ["A1"]}).json()
    qr = client.get("/api/pos/me/tickets", headers=hb).json()["tickets"][0]["qr"]
    assert qr == ticket["qr"]
    assert client.post(f"/api/pos/businesses/{biz}/gate/preview", headers=hb, json={"code": qr}).status_code in (403, 404)
    pre = client.post(f"/api/pos/businesses/{biz}/gate/preview", headers=ho, json={"code": qr}).json()
    assert pre["reply"].endswith("అవును / సరిచెయ్యి / కాదు")
    yes = client.post(f"/api/pos/businesses/{biz}/gate/confirm", headers=ho, json={"code": qr, "answer": "yes"}).json()
    assert yes["let_in"] is True
    twice = client.post(f"/api/pos/businesses/{biz}/gate/confirm", headers=ho, json={"code": qr, "answer": "yes"})
    assert twice.status_code == 409 and twice.json()["detail"]["code"] == "used"

    # near: no pin = not listed; partner TEST shows only with the flag ON + a tester + sandbox
    near = client.get("/api/pos/shows/near?lat=16.5&lng=80.6", headers=hb)
    assert near.status_code == 200 and all(not s["partner"] for s in near.json()["shows"])
    monkeypatch.setenv("ASKODOX_TICKET_PARTNER", "sandbox")
    assert all(not s["partner"] for s in client.get("/api/pos/shows/near?lat=16.5&lng=80.6", headers=hb).json()["shows"])
    monkeypatch.setattr(test_runs, "who_tests", lambda request, user: (None, True))
    flags = cc.command_center(container)
    flags.set_flag(ticket_partners.FLAG, True, "test:tickets")
    try:
        shows = client.get("/api/pos/shows/near?lat=16.5&lng=80.6", headers=hb).json()["shows"]
        assert any(s["partner"] and s["test"] for s in shows)
    finally:
        flags.set_flag(ticket_partners.FLAG, False, "test:tickets")


def test_my_ticket_says_where_to_go(venue):
    """Owner 2026-12-27: the ticket names the hall, its address and its place on the map."""
    store, seats, owner, biz, unit = venue
    buyer = _user()
    seats.book(buyer, biz, _show(seats, owner, biz, unit)["id"], ["A1"])
    bare = seats.mine(buyer)[0]
    assert (bare["venue"], bare["address"], bare["lat"], bare["lng"]) == ("TEST Raja Theatre", "", None, None)
    ShopFollows(store.db_path).save_profile(biz, owner, {"address": "Station road", "lat": "16.5062", "lng": "80.6480"})
    there = seats.mine(buyer)[0]
    assert (there["address"], there["lat"], there["lng"]) == ("Station road", 16.5062, 80.648)
