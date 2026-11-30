"""Way 8 seats / tickets (owner 2026-11-30): cinema screens, buses, event halls -- one engine."""

import uuid
from datetime import datetime, timedelta, timezone

import pytest

from app.services import business_kit
from app.services.pos_seats import PosSeats, parse_classes, seat_names
from app.services.pos_store import PosError, PosStore


def _owner():
    return f"app-phone-95{uuid.uuid4().int % 10**8:08d}"


@pytest.fixture()
def shop(tmp_path):
    store = PosStore(str(tmp_path / "pos.db"))
    owner = _owner()
    biz = store.create_business(owner, {"name": "Raja Theatre", "state_code": "37"})
    return store, owner, biz["id"]


def test_classes_and_seat_names():
    assert seat_names(2, 3) == ["A1", "A2", "A3", "B1", "B2", "B3"]
    assert parse_classes("A-B Silver, C Gold", 4) == {"A": "Silver", "B": "Silver", "C": "Gold", "D": "Normal"}


def test_a_seat_is_sold_once_and_the_price_follows_its_class(shop):
    store, owner, biz = shop
    seats = PosSeats(store)
    unit = seats.save_unit(biz, owner, {"name": "Screen 1", "rows": 4, "per_row": 10, "classes": "A-B Silver, C-D Gold"})
    show = seats.add_show(biz, owner, {"unit_id": unit["id"], "title": "Movie", "prices": {"Silver": 10000, "Gold": 15000},
                                       "starts_at": (datetime.now(timezone.utc) + timedelta(days=1)).isoformat()})
    customer = _owner()
    ticket = seats.book(customer, biz, show["id"], ["A1", "C1"])
    assert ticket["amount_paise"] == 25000
    with pytest.raises(PosError) as taken:
        seats.sell(biz, owner, show["id"], ["C1", "C2"])
    assert taken.value.code == "taken"
    assert seats.show(biz, show["id"])["free"] == 38
    assert seats.cancel_mine(customer, ticket["id"])["status"] == "cancelled"
    assert seats.show(biz, show["id"])["free"] == 40, "cancelled seats are free again"
    assert seats.sell(biz, owner, show["id"], ["C1"])["amount_paise"] == 15000


def test_only_the_shop_runs_units_and_shows(shop):
    store, owner, biz = shop
    seats = PosSeats(store)
    with pytest.raises(PosError):
        seats.save_unit(biz, _owner(), {"name": "Bus", "rows": 10, "per_row": 4})
    with pytest.raises(PosError):
        seats.add_show(biz, owner, {"unit_id": "nope", "title": "X", "starts_at": "2026-12-05T18:30"})


def test_kit_has_way_8_for_cinema_and_buses():
    assert "8" in business_kit.FLOWS
    subs = {s["key"]: s for c in business_kit.DEFAULT_CATEGORIES for s in c["subs"]}
    for key in ("cinema_theatre", "bus_operator_fleet", "event_tickets"):
        assert "8" in subs[key]["flows"], key


def test_new_kit_rows_reach_an_existing_store(monkeypatch):
    from server import container

    from app.api.routes.platform import platform

    rows = platform(container).resources.repo.list("business_kit", include_archived=True)
    keys = {str((r.get("data") or {}).get("key") or "") for r in rows}
    assert {"cinema_theatre", "bus_operator_fleet", "school"} <= keys, "every default sub-category is in the store"
    cinema = next(r for r in rows if (r.get("data") or {}).get("key") == "cinema_theatre")
    assert "8" in cinema["data"]["flows"]
    assert business_kit.seed_missing(platform(container).resources) == 0, "nothing added twice"
