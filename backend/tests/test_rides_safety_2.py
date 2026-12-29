"""Rides safety PR2 (owner 2026-12-22, docs/designs/rides-safety V2): SOS (112 on the phone, staff told, never the
other person), share my ride with family (link dies at the end), "అంతా బాగుందా?" check, partner rates the customer
(seen only after accept, 3 ratings), SOS points kept 7 days, consent v2 says so, account deletion clears it all."""
import os
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, os.path.dirname(__file__))
from test_dispatch_http import _driver, _town, _user, env  # noqa: E402,F401

from app.api.routes import dispatch as routes  # noqa: E402
from app.services import delivery_jobs as dj  # noqa: E402
from app.services import trip_live  # noqa: E402
from app.services.trip_safety import TripSafety, check_trips  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]


def _ride(client, container):
    pickup, drop = _town()
    cid, customer = _user(container)
    did, h1 = _user(container)
    _driver(client, h1, pickup)
    card = client.post("/api/dispatch/request", headers=customer,
                       json={"vehicle": "auto", "pickup": pickup, "drop": drop}).json()
    assert client.post(f"/api/dispatch/offers/network/{card['job_id']}/answer", headers=h1,
                       json={"answer": "accept"}).status_code == 200
    return card["job_id"], (cid, customer), (did, h1), pickup, drop


def test_sos_reaches_staff_never_the_other_person(env, monkeypatch):
    client, container, now = env
    pushed = []
    monkeypatch.setattr(routes, "_push", lambda c, user, title, body, key, route="/": pushed.append((user, title)))
    started = []
    monkeypatch.setattr("app.services.ops_alerts.run_soon", lambda c: started.append(1) or {})
    job_id, (cid, customer), (did, h1), *_ = _ride(client, container)
    pushed.clear()
    _, stranger = _user(container)
    assert client.post(f"/api/dispatch/trips/network/{job_id}/sos", headers=stranger).status_code == 404
    out = client.post(f"/api/dispatch/trips/network/{job_id}/sos", headers=customer).json()
    assert out["link"].startswith("https://askodox.com/r/") and out["share_te"] and out["note_te"]
    assert did not in [u for u, _ in pushed], "never the other person on the ride"
    assert started, "staff are told at once (not in 15 minutes)"
    again = client.post(f"/api/dispatch/trips/network/{job_id}/sos", headers=customer).json()
    assert again["link"] == out["link"] and len(started) == 1, "a second press is the same SOS"
    found, sure = check_trips(container.settings.database_path)
    assert any(f.key == f"sos:{job_id}" and f.level == "red" for f in found)
    # a parcel has no SOS
    pickup, drop = _town()
    _, c2 = _user(container)
    parcel = client.post("/api/dispatch/request", headers=c2, json={"kind": "parcel", "pickup": pickup, "drop": drop}).json()
    assert client.post(f"/api/dispatch/trips/network/{parcel['job_id']}/sos", headers=c2).status_code == 409


def test_share_link_shows_the_ride_without_numbers_and_stops_an_hour_after_the_end(env):
    client, container, now = env
    job_id, (cid, customer), (did, h1), pickup, drop = _ride(client, container)
    link = client.post(f"/api/dispatch/trips/network/{job_id}/share", headers=customer).json()["link"]
    token = link.rsplit("/", 1)[1]
    page = client.get(f"/r/{token}")
    assert page.status_code == 200 and "script-src 'none'" in page.headers["content-security-policy"]
    assert "+91" not in page.text and "OTP" not in page.text and "₹" not in page.text
    assert client.delete(f"/api/dispatch/trips/network/{job_id}/share", headers=customer).json()["stopped"] == 1
    assert client.get(f"/r/{token}").status_code == 404, "stopped = dead at once"
    token = client.post(f"/api/dispatch/trips/network/{job_id}/share", headers=customer).json()["link"].rsplit("/", 1)[1]
    js = __import__("app.api.routes.delivery", fromlist=["jobs"]).jobs(container)
    with js._connect() as conn:
        conn.execute("UPDATE delivery_jobs SET status=?, updated_at=? WHERE id=?", (dj.DELIVERED, datetime.now(timezone.utc).isoformat(), job_id))
    page = client.get(f"/r/{token}")
    assert page.status_code == 200 and "maps" not in page.text, "for an hour it says HOW the ride ended, no place"
    with js._connect() as conn:
        conn.execute("UPDATE delivery_jobs SET updated_at=? WHERE id=?", ((datetime.now(timezone.utc) - timedelta(minutes=61)).isoformat(), job_id))
    assert client.get(f"/r/{token}").status_code == 404, "then the link is dead"
    assert client.get("/r/nope").status_code == 404


def test_ride_signal_is_pure():
    now = datetime.now(timezone.utc)
    a, b = (16.50, 80.60), (16.50, 80.70)

    def pts(*ll, start=1):
        return [{"lat": x, "lng": y, "at": (now - timedelta(minutes=start - i)).isoformat()} for i, (x, y) in enumerate(ll)]

    assert TripSafety.ride_signal([], a, b, 10, now) == "silent"
    assert TripSafety.ride_signal(pts((16.5, 80.62), (16.5, 80.64)), a, b, 10, now) == ""
    assert TripSafety.ride_signal(pts((16.6, 80.62), (16.62, 80.64)), a, b, 10, now) == "off_route"
    still = [{"lat": 16.5, "lng": 80.65, "at": (now - timedelta(minutes=m)).isoformat()} for m in (8, 6, 4, 2, 0)]
    assert TripSafety.ride_signal(still, a, b, 10, now) == "stopped"


def test_check_asked_once_per_15_minutes_and_answered(tmp_path):
    s = TripSafety(str(tmp_path / "c.db"))
    assert s.ask_check("j1", "c", "stopped") is True
    assert s.ask_check("j1", "c", "stopped") is False
    assert s.answer_check("j1", "c", "yes")["answer"] == "yes"


def test_partner_rates_customer_shown_only_after_three(env):
    client, container, now = env
    job_id, (cid, customer), (did, h1), *_ = _ride(client, container)
    early = client.post(f"/api/dispatch/trips/network/{job_id}/rate-customer", headers=h1, json={"stars": 4})
    assert early.status_code == 409
    js = __import__("app.api.routes.delivery", fromlist=["jobs"]).jobs(container)
    with js._connect() as conn:
        conn.execute("UPDATE delivery_jobs SET status=? WHERE id=?", (dj.DELIVERED, job_id))
    assert client.post(f"/api/dispatch/trips/network/{job_id}/rate-customer", headers=customer,
                       json={"stars": 5}).status_code == 404, "only the partner of that trip"
    assert client.post(f"/api/dispatch/trips/network/{job_id}/rate-customer", headers=h1,
                       json={"stars": 2, "reason": "late"}).json()["ok"]
    assert routes._customer_stars(container, cid) is None, "fewer than 3 ratings = new customer"
    d = routes.dispatcher(container)
    d.rate("customer", "x1", cid, 4, "p")
    d.rate("customer", "x2", cid, 3, "p")
    assert routes._customer_stars(container, cid) == 3.0


def test_sos_points_kept_seven_days_and_consent_says_so(tmp_path):
    assert trip_live.CONSENT_VERSION.endswith("v2") and "7" in trip_live.CONSENT_TEXT["te"]
    db = str(tmp_path / "p.db")
    t = trip_live.TripLive(db)
    old = (datetime.now(timezone.utc) - timedelta(days=2)).isoformat()
    with t._connect() as conn:
        for key in ("network:a", "network:b"):
            conn.execute("INSERT INTO trip_points (trip_key, person, lat, lng, at) VALUES (?,?,?,?,?)",
                         (key, "d", 16.5, 80.6, old))
    t.purge(keep=["network:a"])
    with t._connect() as conn:
        left = [r[0] for r in conn.execute("SELECT trip_key FROM trip_points")]
    assert left == ["network:a"]


def test_caddy_serves_ride_links_without_script():
    caddy = (ROOT / "website/server/Caddyfile").read_text(encoding="utf-8")
    block = caddy[caddy.index("@askodox_rides path /r/*"):]
    block = block[:block.index("\n\t}\n")]
    assert "script-src 'none'" in block and "geolocation" not in block
