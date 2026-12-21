"""Demo test of marketplace wave 2 through the real HTTP routes, both sides (owner 2026-12-11): pickup -> work -> drop
at a test tailor, size chart / compare / old-phone exchange at a test mobile shop, a prescription photo to test
pharmacies, people's posts (sell an item, book a house visit) and the shops directory. Test accounts only: no real
money, no real people."""
import base64
import io
import uuid
from datetime import date, timedelta

from fastapi.testclient import TestClient
from PIL import Image

from app.services.session_tokens import issue_token


def _photo(color=(10, 120, 200)) -> str:
    out = io.BytesIO()
    Image.new("RGB", (40, 30), color).save(out, "PNG")
    return base64.b64encode(out.getvalue()).decode()


def _people(container, n):
    users = [f"app-phone-95{uuid.uuid4().int % 10**8:08d}" for _ in range(n)]
    return users, {u: {"Authorization": f"Bearer {issue_token(u, container.settings.session_token_secret)}"}
                   for u in users}


def _shop(client, headers, name, template):
    out = client.post("/api/pos/businesses", headers=headers,
                      json={"name": name, "template": template, "state_code": "37"})
    assert out.status_code == 200, out.text
    return out.json()["id"]


def _ok(resp):
    assert resp.status_code == 200, resp.text
    return resp.json()


def test_wave2_both_sides_demo():
    from server import app, container

    client = TestClient(app)
    tag = uuid.uuid4().hex[:6]
    (tailor, mobiles, pharm_a, pharm_b, buyer, neighbour), h = _people(container, 6)

    # 1. service order: tailoring with a measurement set, quote with warranty, yes, then pickup -> work -> drop -> done
    t = _shop(client, h[tailor], f"TEST Tailor {tag}", "clothing")
    ms = _ok(client.post("/api/pos/me/measurements", headers=h[buyer],
                         json={"label": "My kurta", "values": {"chest": 38, "length": 40}}))
    job = _ok(client.post(f"/api/pos/shops/{t}/service-requests", headers=h[buyer], json={
        "kind": "tailoring", "item": "kurta stitching", "measurement_id": ms["id"], "pickup": True,
        "pickup_addr": "TEST 1-1 Demo Street", "pickup_when": "evening", "photos": [_photo()],
        "client_txn_id": f"so-{tag}"}))
    assert job["status"] == "asked"
    quoted = _ok(client.post(f"/api/pos/businesses/{t}/jobs/{job['id']}/quote", headers=h[tailor],
                             json={"estimate_paise": 60000, "warranty_days": 30, "ready_by": "2026-12-20"}))
    assert quoted["status"] == "quoted" and quoted["measurements"]["values"]["chest"] == 38.0
    mine = _ok(client.get("/api/pos/me/service-orders", headers=h[buyer]))["orders"]
    assert mine[0]["reply"].endswith("అవును / సరిచెయ్యి / కాదు")
    assert _ok(client.post(f"/api/pos/me/service-orders/{job['id']}/answer", headers=h[buyer],
                           json={"answer": "yes"}))["status"] == "pickup"
    for step in ("received", "working", "ready", "drop", "delivered"):
        _ok(client.patch(f"/api/pos/businesses/{t}/jobs/{job['id']}", headers=h[tailor], json={"status": step}))
    done = [o for o in _ok(client.get("/api/pos/me/service-orders", headers=h[buyer]))["orders"] if o["id"] == job["id"]]
    assert done[0]["status"] == "delivered"
    # the "no" path: a second ask, quoted, declined
    second = _ok(client.post(f"/api/pos/shops/{t}/service-requests", headers=h[neighbour],
                             json={"kind": "tailoring", "item": "blouse alteration"}))
    _ok(client.post(f"/api/pos/businesses/{t}/jobs/{second['id']}/quote", headers=h[tailor],
                    json={"estimate_paise": 15000}))
    assert _ok(client.post(f"/api/pos/me/service-orders/{second['id']}/answer", headers=h[neighbour],
                           json={"answer": "no"}))["status"] == "declined"
    assert client.post(f"/api/pos/businesses/{t}/jobs/{second['id']}/quote", headers=h[buyer],
                       json={"estimate_paise": 1}).status_code in (403, 404)

    # 2. shop extras at a test mobile + clothes shop: size chart, compare, old-phone exchange
    m = _shop(client, h[mobiles], f"TEST Mobiles {tag}", "electronics")
    ids = [_ok(client.post(f"/api/pos/businesses/{m}/products", headers=h[mobiles],
                           json={"name": n, "unit": "pcs", "price_paise": p}))["id"]
           for n, p in (("TEST Phone A", 1000000), ("TEST Phone B", 1100000), ("TEST Shirt", 80000))]
    _ok(client.post(f"/api/pos/businesses/{m}/size-charts", headers=h[mobiles], json={
        "name": "TEST shirts", "unit": "in", "measures": ["chest"], "product_ids": [ids[2]],
        "rows": [{"size": "M", "values": {"chest": 38}}, {"size": "L", "values": {"chest": 40}}]}))
    _ok(client.post("/api/pos/me/measurements", headers=h[buyer], json={"label": "Shirt", "values": {"chest": 39}}))
    size = _ok(client.get(f"/api/pos/shops/{m}/products/{ids[2]}/size", headers=h[buyer]))
    assert size["size"] in ("M", "L")
    compared = _ok(client.post(f"/api/pos/shops/{m}/compare", headers=h[buyer], json={"product_ids": ids[:2]}))
    assert len(compared["items"]) == 2
    _ok(client.post(f"/api/pos/businesses/{m}/exchange/prices", headers=h[mobiles],
                    json={"model": "TEST Old Phone", "base_paise": 300000}))
    questions = _ok(client.get("/api/pos/exchange-questions", headers=h[buyer]))["questions"]
    ask = _ok(client.post(f"/api/pos/shops/{m}/exchange", headers=h[buyer], json={
        "model": "TEST Old Phone", "answers": {k: v[0]["key"] for k, v in questions.items()},
        "photos": [_photo((200, 30, 30))], "client_txn_id": f"ex-{tag}"}))
    assert ask["id"] in [a["id"] for a in _ok(client.get(f"/api/pos/businesses/{m}/exchange", headers=h[mobiles]))["asks"]]
    _ok(client.post(f"/api/pos/businesses/{m}/exchange/{ask['id']}/offer", headers=h[mobiles],
                    json={"offer_paise": 280000}))
    assert _ok(client.post(f"/api/pos/me/exchange/{ask['id']}/answer", headers=h[buyer],
                           json={"answer": "yes"}))["status"] == "accepted"

    # 3. prescription photo to two test pharmacies; one replies with checked items, the buyer orders from it
    pa = _shop(client, h[pharm_a], f"TEST Medicals A {tag}", "pharmacy")
    pb = _shop(client, h[pharm_b], f"TEST Medicals B {tag}", "pharmacy")
    rx = _ok(client.post("/api/pos/me/rx", headers=h[buyer], json={
        "photos": [_photo()], "business_ids": [pa, pb], "client_txn_id": f"rx-{tag}"}))
    assert rx["status"] == "open" and {r["business_id"] for r in rx["replies"]} == {pa, pb}
    assert client.get(f"/api/pos/businesses/{pa}/rx", headers=h[pharm_b]).status_code in (403, 404)
    replied = _ok(client.post(f"/api/pos/businesses/{pa}/rx/{rx['id']}/reply", headers=h[pharm_a], json={
        "checked": True, "items": [{"name": "TEST ORS", "qty": 2, "price_paise": 2000}]}))
    assert replied["total_paise"] == 4000
    picked = _ok(client.post(f"/api/pos/me/rx/{rx['id']}/answer", headers=h[buyer],
                             json={"business_id": pa, "answer": "yes"}))
    assert picked["status"] == "picked" and picked["order"]["id"]

    # 4. people's posts: sell a used item (talk, sold); a house to rent gets a visit the owner says yes to
    lat, lng = 16.5062 + (uuid.uuid4().int % 1000) / 1e5, 80.6480
    item = _ok(client.post("/api/posts", headers=h[neighbour], json={
        "kind": "item", "photos": [_photo()], "lat": lat, "lng": lng, "title": f"TEST cycle {tag}",
        "price_paise": 300000, "details": {"condition": "good"}, "client_txn_id": f"p1-{tag}"}))
    assert _ok(client.post(f"/api/posts/{item['id']}/answer", headers=h[neighbour],
                           json={"answer": "yes"}))["status"] == "live"
    found = _ok(client.get("/api/posts", headers=h[buyer], params={"lat": lat, "lng": lng, "km": 1, "q": tag}))
    assert item["id"] in [p["id"] for p in found["posts"]]
    _ok(client.post(f"/api/posts/{item['id']}/messages", headers=h[buyer], json={"text": "Is it still there?"}))
    assert len(_ok(client.get(f"/api/posts/{item['id']}/threads", headers=h[neighbour]))["threads"]) == 1
    assert _ok(client.post(f"/api/posts/{item['id']}/mark", headers=h[neighbour],
                           json={"action": "sold"}))["status"] == "sold"
    house = _ok(client.post("/api/posts", headers=h[neighbour], json={
        "kind": "rent", "photos": [_photo((30, 200, 30))], "lat": lat, "lng": lng, "title": f"TEST 2BHK {tag}",
        "price_paise": 1200000, "details": {}, "client_txn_id": f"p2-{tag}"}))
    _ok(client.post(f"/api/posts/{house['id']}/answer", headers=h[neighbour], json={"answer": "yes"}))
    day = (date.today() + timedelta(days=2)).isoformat()
    visit = _ok(client.post(f"/api/posts/{house['id']}/visits", headers=h[buyer],
                            json={"day": day, "part": "evening"}))
    assert visit["status"] == "asked"
    assert client.post(f"/api/posts/{house['id']}/visits/{visit['id']}", headers=h[buyer],
                       json={"answer": "yes"}).status_code in (403, 404)
    assert _ok(client.post(f"/api/posts/{house['id']}/visits/{visit['id']}", headers=h[neighbour],
                           json={"answer": "yes"}))["status"] == "ok"

    # 5. shops directory: the test shops are listed by name, with their order code
    listed = _ok(client.get("/api/pos/directory", headers=h[buyer], params={"q": tag}))
    names = {s["name"] for s in listed["shops"]}
    assert {f"TEST Tailor {tag}", f"TEST Mobiles {tag}", f"TEST Medicals A {tag}"} <= names
    assert all(s["code"].startswith("ASKODOX-ORDER:") for s in listed["shops"])
