"""Early Access: the interview opens the pages that fit ONE person (owner 2026-12-09, design
docs/designs/interview-unlocks/). Only READY pages, a 'no' stays 'no', older interviews are backfilled once, nobody
reads another person's rows, rows go with the account."""
import json
import sqlite3

from app.services.early_access_unlocks import READY, EarlyAccessUnlocks, template_of

OWNER = "app-phone-9400000101"
OTHER = "app-phone-9400000102"

FEATURES = [
    {"id": "dues", "name": "Dues", "why": "You give credit", "how": "Tap a name", "route": "/pos/S1/dues"},
    {"id": "solve_sale", "name": "New bill", "why": "You said: slow bills", "how": "Say the items",
     "route": "/my-shop/sale"},
    {"id": "payment_voice", "name": "Payment voice", "why": "UPI", "how": "On", "route": "/payment-voice?shop=S1"},
    {"id": "menu", "name": "Items", "why": "photos", "how": "video", "route": "/desk/S1/menu"},
    {"id": "vault", "name": "Bills & warranty", "why": "Bike", "how": "Photo", "route": "/me/vault"},
    {"id": "not_ready", "name": "Seats", "why": "x", "how": "y", "route": "/biz/S1/seats"},
    {"id": "preview", "name": "No route yet", "why": "x", "how": "y", "route": ""},
]


def test_templates():
    assert template_of("/pos/AB12/dues?x=1") == "/pos/<id>/dues"
    assert template_of("/my-shop/sale") == "/pos/<id>/sale"
    assert template_of("/desk/AB12") == "/desk/<id>"
    assert template_of("/payment-voice?shop=AB12") == "/payment-voice"
    assert template_of("/me/vault/") == "/me/vault"
    assert template_of("/pos/new") == "/pos/new"


def test_record_only_ready_pages_and_a_no_stays_no(tmp_path):
    svc = EarlyAccessUnlocks(str(tmp_path / "a.db"))
    assert svc.record(OWNER, FEATURES) == 4
    pages = {p["page"]: p for p in svc.for_user(OWNER)}
    assert set(pages) == {"/pos/<id>/dues", "/pos/<id>/sale", "/desk/<id>/menu", "/me/vault"}, \
        "payment voice is open for everyone already; a page that is not READY never opens"
    assert all(p in READY for p in pages)
    assert pages["/pos/<id>/dues"]["route"] == "/pos/S1/dues" and pages["/pos/<id>/dues"]["state"] == "new"
    row = svc.answer(OWNER, pages["/me/vault"]["id"], "no")
    assert row["state"] == "no"
    assert svc.record(OWNER, FEATURES) == 0, "a second interview never re-opens what the person said no to"
    assert {p["page"]: p["state"] for p in svc.for_user(OWNER)}["/me/vault"] == "no"
    assert svc.answer(OTHER, pages["/pos/<id>/dues"]["id"], "yes") is None, "never another person's row"
    assert svc.for_user(OTHER) == []
    assert svc.delete(OWNER) == 4


def test_an_interview_done_before_this_round_is_backfilled_once(tmp_path):
    db = str(tmp_path / "a.db")
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE pos_members (business_id TEXT, app_user_id TEXT, active INTEGER)")
        conn.execute("INSERT INTO pos_members VALUES ('S9', ?, 1)", (OWNER,))
        conn.execute("CREATE TABLE signup_interviews (user_id TEXT, status TEXT, result_json TEXT)")
        conn.execute("INSERT INTO signup_interviews VALUES (?, 'done', ?)", (OWNER, json.dumps({"features": FEATURES})))
        conn.execute("INSERT INTO signup_interviews VALUES (?, 'open', ?)", (OTHER, json.dumps({"features": FEATURES})))
    svc = EarlyAccessUnlocks(db)
    assert {p["page"] for p in svc.for_user(OWNER)} == {"/pos/<id>/sale", "/me/vault"}, \
        "shop S1 is no longer this person's shop: its pages stay closed (the /my-shop page picks a live shop)"
    assert svc.for_user(OTHER) == [], "an unfinished interview opens nothing"


def test_routes_own_rows_only(monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    secret = container.settings.session_token_secret
    me = {"Authorization": f"Bearer {issue_token(OWNER, secret)}"}
    other = {"Authorization": f"Bearer {issue_token(OTHER, secret)}"}
    EarlyAccessUnlocks(container.settings.database_path).delete(OWNER)
    EarlyAccessUnlocks(container.settings.database_path).record(OWNER, FEATURES)
    client = TestClient(app)
    assert client.get("/api/me/early-access").status_code == 401
    got = client.get("/api/me/early-access", headers=me).json()
    assert got["staff"] is False and len(got["pages"]) == 4
    first = got["pages"][0]["id"]
    assert client.post(f"/api/me/early-access/{first}", headers=other, json={"answer": "yes"}).status_code == 404
    assert client.post(f"/api/me/early-access/{first}", headers=me, json={"answer": "maybe"}).status_code == 422
    done = client.post(f"/api/me/early-access/{first}", headers=me, json={"answer": "yes"})
    assert done.status_code == 200 and done.json()["state"] == "yes"
    assert client.get("/api/me/early-access", headers=other).json()["pages"] == []


def test_interview_confirm_opens_the_pages(tmp_path):
    from app.services import signup_interview

    db = str(tmp_path / "a.db")
    svc = signup_interview.SignupInterview(db)
    svc.start(OWNER, language="en")
    with sqlite3.connect(db) as conn:
        conn.execute("UPDATE signup_interviews SET status='review', draft_json=? WHERE user_id=?",
                     (json.dumps({"businesses": [], "facts": [], "problems": [], "flags": {"vehicle": True}}), OWNER))

    class _Store:
        def my_businesses(self, user):
            return []

    out = svc.confirm(OWNER, _Store(), None)
    opened = out["result"].get("opened")
    rows = EarlyAccessUnlocks(db).for_user(OWNER)
    assert opened == len(rows) and all(r["page"] in READY for r in rows)
    assert not any(r["page"] == "/rights" for r in rows), "open for everyone already (owner 2026-12-12): never asked again"
