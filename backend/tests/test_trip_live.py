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
