"""Wave 2B through the real HTTP routes: people's posts (draft -> yes -> browse -> talk), the shops directory, the
prescription ask (a chosen pharmacy) and the pharmacy's reply; strangers cannot see private photos."""

import base64
import io
import uuid

from PIL import Image


def _photo() -> str:
    out = io.BytesIO()
    Image.new("RGB", (40, 30), (10, 120, 200)).save(out, "PNG")
    return base64.b64encode(out.getvalue()).decode()


def test_routes_posts_directory_and_prescriptions():
    from fastapi.testclient import TestClient

    from app.services.session_tokens import issue_token
    from server import app, container

    client = TestClient(app)
    poster, buyer, other = (f"app-phone-96{uuid.uuid4().int % 10**8:08d}" for _ in range(3))
    head = {u: {"Authorization": f"Bearer {issue_token(u, container.settings.session_token_secret)}"}
            for u in (poster, buyer, other)}
    assert client.get("/api/posts/kinds").status_code == 401
    kinds = client.get("/api/posts/kinds", headers=head[buyer]).json()["kinds"]
    assert {k["key"] for k in kinds} == {"item", "rent", "sale", "vehicle"}
    lat, lng = 16.5062 + (uuid.uuid4().int % 1000) / 1e5, 80.6480
    d = client.post("/api/posts", headers=head[poster], json={
        "kind": "item", "photos": [_photo()], "lat": lat, "lng": lng, "title": "TEST study table",
        # what the map says of a place it found by search: longer than an area is kept
        "area": "Kanaka Durga Temple, Arjuna Street, Mallikarjunapeta, Indrakeeladri, Vijayawada, Andhra Pradesh, near Bus stand",
        "price_paise": 150000, "details": {"condition": "good"}, "client_txn_id": f"t-{uuid.uuid4().hex[:10]}"}).json()
    assert 0 < len(d["area"]) <= 80
    assert d["status"] == "draft" and d["choices"] == ["yes", "no", "stop"]
    assert client.get(f"/api/posts/photos/{d['photos'][0]}", headers=head[buyer]).status_code == 404
    live = client.post(f"/api/posts/{d['id']}/answer", headers=head[poster], json={"answer": "yes"}).json()
    assert live["status"] == "live"
    found = client.get("/api/posts", headers=head[buyer],
                       params={"kind": "item", "lat": lat, "lng": lng, "km": 1, "q": "study table"}).json()
    assert d["id"] in [p["id"] for p in found["posts"]]
    talk = client.post(f"/api/posts/{d['id']}/messages", headers=head[buyer],
                       json={"text": "available? call 9848022334"}).json()
    assert "9848022334" not in talk["messages"][0]["text"]
    threads = client.get(f"/api/posts/{d['id']}/threads", headers=head[poster]).json()["threads"]
    assert len(threads) == 1 and buyer not in str(threads)
    assert client.get(f"/api/posts/{d['id']}/threads", headers=head[other]).status_code == 404
    assert client.post(f"/api/posts/{d['id']}/mark", headers=head[poster],
                       json={"action": "sold"}).json()["status"] == "sold"

    dkinds = client.get("/api/pos/directory/kinds", headers=head[buyer]).json()["kinds"]
    assert any(s["key"] == "medical_shop" for c in dkinds for s in c["subs"])
    assert "shops" in client.get("/api/pos/directory", headers=head[buyer], params={"kind": "health"}).json()
    assert client.get("/api/pos/directory", headers=head[buyer], params={"kind": "nope"}).status_code == 400

    shop = client.post("/api/pos/businesses", headers=head[other],
                       json={"name": "TEST Sai Medicals", "state_code": "36", "template": "pharmacy"}).json()["id"]
    ask = client.post("/api/pos/me/rx", headers=head[buyer], json={
        "photos": [_photo()], "business_ids": [shop], "client_txn_id": f"rx-{uuid.uuid4().hex[:10]}"}).json()
    assert ask["status"] == "open" and ask["replies"][0]["business_id"] == shop
    photo = ask["photos"][0]
    assert client.get(f"/api/pos/me/rx-photos/{photo}", headers=head[poster]).status_code == 404
    assert client.get(f"/api/pos/businesses/{shop}/rx-photos/{photo}", headers=head[other]).json()["mime"]
    listed = client.get(f"/api/pos/businesses/{shop}/rx", headers=head[other]).json()["requests"]
    assert listed[0]["id"] == ask["id"]
    assert client.get(f"/api/pos/businesses/{shop}/rx", headers=head[buyer]).status_code == 404
    unchecked = client.post(f"/api/pos/businesses/{shop}/rx/{ask['id']}/reply", headers=head[other],
                            json={"items": [{"name": "TEST ORS", "qty": 1, "price_paise": 2000}]})
    assert unchecked.status_code == 400
    replied = client.post(f"/api/pos/businesses/{shop}/rx/{ask['id']}/reply", headers=head[other],
                          json={"checked": True, "items": [{"name": "TEST ORS", "qty": 1, "price_paise": 2000}]}).json()
    assert replied["status"] == "replied" and replied["total_paise"] == 2000
    picked = client.post(f"/api/pos/me/rx/{ask['id']}/answer", headers=head[buyer],
                         json={"business_id": shop, "answer": "yes"}).json()
    assert picked["status"] == "picked" and picked["order"]["id"]
