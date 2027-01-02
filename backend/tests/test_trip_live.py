"""Live trip (owner 2026-12-01): points only from the person on the active trip and only with the agreement, at most
one per 8 s, gone after 24 h; arrival within 100 m; ETA once a minute; OTP / photo proofs."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services.trip_live import TripError, TripLive, metres

T0 = datetime(2026, 12, 1, 9, 0, tzinfo=timezone.utc)


class Maps:
    enabled = True
    calls = 0

    def compute_route(self, points):
        Maps.calls += 1
        return {"duration_minutes": 7.0, "distance_km": 2.1}


@pytest.fixture()
def t(tmp_path):
    now = [T0]
    live = TripLive(str(tmp_path / "t.db"), maps=Maps(), clock=lambda: now[0])
    live.now = now
    return live


def test_no_agreement_or_no_active_trip_means_no_point_is_kept(t):
    with pytest.raises(TripError) as free:
        t.record("network:j", "u1", 16.3, 80.8, on_trip=False, heading_to="pickup")
    assert free.value.code == "not_on_trip"
    with pytest.raises(TripError) as consent:
        t.record("network:j", "u1", 16.3, 80.8, on_trip=True, heading_to="pickup")
    assert consent.value.code == "location_consent"
    assert t.latest("network:j") is None


def test_points_are_spaced_arrival_is_100_m_and_old_points_are_deleted(t):
    t.agree("u1")
    t.set_targets("network:j", (16.3000, 80.8000), (16.4, 80.9))
    first = t.record("network:j", "u1", 16.3020, 80.8000, on_trip=True, heading_to="pickup")
    assert first["kept"] and not first["arrived"] and 200 < first["metres_to_target"] < 260
    t.now[0] += timedelta(seconds=3)
    assert t.record("network:j", "u1", 16.3005, 80.8000, on_trip=True, heading_to="pickup")["kept"] is False
    t.now[0] += timedelta(seconds=10)
    near = t.record("network:j", "u1", 16.3005, 80.8000, on_trip=True, heading_to="pickup")
    assert near["kept"] and near["arrived"]
    t.now[0] += timedelta(hours=25)
    assert t.purge()["points"] == 2 and t.latest("network:j") is None


def test_eta_uses_routes_at_most_once_a_minute(t):
    t.agree("u1")
    t.set_targets("network:k", (16.3, 80.8), None)
    t.record("network:k", "u1", 16.31, 80.81, on_trip=True, heading_to="pickup")
    before = Maps.calls
    assert t.eta("network:k", "pickup")["minutes"] == 7.0
    assert t.eta("network:k", "pickup")["basis"] == "routes" and Maps.calls == before + 1
    t.now[0] += timedelta(seconds=61)
    t.eta("network:k", "pickup")
    assert Maps.calls == before + 2


def test_otp_and_photo_proofs_and_withdrawal_deletes_points(t):
    codes = t.make_otps("network:p")
    assert set(codes) == {"pickup", "drop"} and len(codes["pickup"]) == 4
    assert t.make_otps("network:p") == codes, "the same codes, never new ones mid-trip"
    with pytest.raises(TripError):
        t.prove("network:p", "pickup", otp="xxxx" if codes["pickup"] != "xxxx" else "0000")
    assert t.prove("network:p", "pickup", otp=codes["pickup"])["method"] == "otp"
    assert t.prove("network:p", "drop", photo=b"\xff\xd8jpeg")["method"] == "photo"
    assert t.photo("network:p", "drop")[0] == b"\xff\xd8jpeg"
    t.agree("u2")
    t.record("network:p", "u2", 16.3, 80.8, on_trip=True, heading_to="drop")
    assert t.withdraw("u2")["agreed"] is False and t.latest("network:p") is None
    assert round(metres((16.3, 80.8), (16.3009, 80.8))) == 100


# ---- asked once a leg (owner 2027-01-02) ---------------------------------------------------------------------------------------------
def pressed(points):
    """Google's way of writing a line (only for these tests)."""
    out, last = "", [0, 0]
    for p in points:
        for i, v in enumerate(p):
            now = round(v * 1e5)
            step, last[i] = now - last[i], now
            step = ~(step << 1) if step < 0 else step << 1
            while step >= 32:
                out += chr((32 | (step & 31)) + 63)
                step >>= 5
            out += chr(step + 63)
    return out


class Way:
    """A road straight north, 0.02 degrees = 2.2 km, 10 minutes."""
    enabled = True

    def __init__(self):
        self.calls, self.minutes, self.line = 0, 10.0, None

    def compute_route(self, points):
        self.calls += 1
        a, b = ((p["latitude"], p["longitude"]) for p in points)
        return {"duration_minutes": self.minutes, "distance_km": 2.2, "encoded_polyline": self.line or pressed([a, b])}


@pytest.fixture()
def ride(tmp_path):
    now, way = [T0], Way()
    live = TripLive(str(tmp_path / "w.db"), maps=way, clock=lambda: now[0])
    live.now, live.way = now, way
    live.agree("u1")
    live.set_targets("network:w", (16.32, 80.8), (16.34, 80.8))

    def at(lat, lng=80.8, after=12, to="pickup"):
        now[0] += timedelta(seconds=after)
        live.record("network:w", "u1", lat, lng, on_trip=True, heading_to=to)
        return live.eta("network:w", to)

    live.at = at
    return live


def test_a_leg_is_asked_once_and_counted_down_on_its_way(ride):
    assert ride.at(16.30)["minutes"] == 10.0, "Google's own first answer, untouched"
    left = [ride.at(16.30 + 0.002 * i, after=60)["minutes"] for i in range(1, 10)]
    assert ride.way.calls == 1 and left == sorted(left, reverse=True) and left[-1] < 1.5
    assert 4 < left[4] < 6, "half the way, about half the minutes"


def test_another_road_is_asked_again_but_never_twice_in_a_minute(ride):
    ride.at(16.30)
    beside = ride.at(16.304, 80.803, after=12)
    assert beside["basis"] == "line" and ride.way.calls == 1, "300 m beside the way, 12 seconds later: a straight line for now"
    assert ride.at(16.305, 80.803, after=60)["basis"] == "routes" and ride.way.calls == 2
    for i in range(30):  # lanes that the map does not know: off the way at every look
        ride.at(16.305 + 0.0001 * i, 80.803 + 0.003 * (i % 2 + 1), after=30)
    assert ride.way.calls <= 2 + 9, "15 minutes of lanes"


def test_a_halt_a_turn_back_and_a_loop(ride):
    ride.at(16.30)
    ride.at(16.31, after=240)
    halt = [ride.at(16.31, after=30)["minutes"] for _ in range(8)]
    assert max(halt) < 9, "four minutes at a tea stall are no hours"
    assert ride.at(16.305, after=30)["minutes"] > halt[0], "he rode back: more is left"
    assert ride.way.calls == 1
    loop = TripLive(ride.db_path, maps=ride.way, clock=ride.clock)
    loop.set_targets("network:l", (16.30, 80.81), None)
    ride.way.line = pressed([(16.30, 80.80), (16.31, 80.80), (16.31, 80.81), (16.3001, 80.81), (16.3001, 80.8002), (16.30, 80.81)])
    loop.record("network:l", "u1", 16.30, 80.80, on_trip=True, heading_to="pickup")
    loop.eta("network:l", "pickup")
    ride.now[0] += timedelta(seconds=20)
    loop.record("network:l", "u1", 16.3005, 80.8, on_trip=True, heading_to="pickup")
    assert loop.eta("network:l", "pickup")["minutes"] > 8, "the way passes here again later: he is still at its start"


def test_next_leg_past_the_stop_and_an_old_point(ride):
    ride.at(16.30)
    assert ride.at(16.3201, after=300)["minutes"] <= 1
    assert ride.at(16.3225, after=70)["basis"] == "routes" and ride.way.calls == 2, "280 m past the shop: not 'one minute' for ever"
    assert ride.at(16.3225, after=12, to="drop")["minutes"] == 10.0 and ride.way.calls == 3, "the next leg has its own way"
    ride.now[0] += timedelta(minutes=6)
    assert ride.eta("network:w", "drop") is None, "his phone is off: no minutes"


def test_no_way_from_google_is_tried_again_and_the_line_goes(ride):
    ride.way.minutes = None
    assert ride.at(16.30)["basis"] == "line"
    ride.way.minutes = 8.0
    assert ride.at(16.301, after=61)["basis"] == "routes" and ride.way.calls == 2
    with ride._connect() as conn:
        assert conn.execute("SELECT line FROM trip_eta").fetchone()["line"]
    ride.withdraw("u1")
    with ride._connect() as conn:
        assert conn.execute("SELECT COUNT(*) n FROM trip_eta").fetchone()["n"] == 0
