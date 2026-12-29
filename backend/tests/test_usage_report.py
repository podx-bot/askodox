"""Owner 2026-12-16: who uses ASKODOX, how much, for which business; the support desk; the seven headings."""
import dataclasses
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.api.app_factory import create_app
from app.api.routes import admin_console_nav as nav
from app.services import data_notices
from app.services.session_tokens import issue_token
from app.services.support_desk import desk
from app.services.usage_report import AREA_NAMES, AREAS, KEEP_DAYS, SHOP_AREAS, UsageReport, classify, shop_of

NOW = datetime(2026, 12, 16, 6, 0, tzinfo=timezone.utc)
KEY = "owner-usage-" + uuid.uuid4().hex[:6]
ADMIN = {"X-ASKODOX-Admin-Key": KEY}
A, B, C = "app-phone-9876500001", "app-phone-919876500002", "app-phone-9876500003"


@pytest.mark.parametrize("path,found", [
    ("/api/pos/businesses/b1/invoices", ("business", "bills", "b1")),
    ("/api/pos/businesses/b1/desk/orders/o1/advance", ("business", "orders", "b1")),
    ("/api/pos/businesses/b1/something-new", ("business", "other", "b1")),
    ("/api/shops/b1/posts", ("business", "items", "b1")),
    ("/api/shops/b1/follow", ("own", "shopping", "")),
    ("/api/pos/me/bookings", ("own", "shopping", "")),
    ("/api/pos/me/order-rules/say", ("business", "orders", "")),
    ("/api/in-app/assistant/decide", ("own", "chat", "")),
    ("/api/me/reels/auto/switch", ("own", "videos", "")),
    ("/api/me/counter-talk/t1/say", ("own", "shop_talk", "")),
    ("/api/me/join-talk", ("business", "join", "")),
    ("/api/pos/businesses", ("business", "join", "")),
    ("/api/pos/businesses/b1/ask", ("business", "shop_ai", "b1")),
    ("/api/in-app/voice/transcribe", ("own", "mic", "")),
    ("/api/referrals/claim", ("own", "invite", "")),
])
def test_paths_land_on_the_right_side(path, found):
    assert classify("POST", path) == found
    assert classify("GET", path) is None


@pytest.mark.parametrize("path,found", [
    ("/api/pos/businesses/b1/ask", ("shop", "b1")), ("/api/shops/b1/posts", ("shop", "b1")),
    ("/api/shops/b1/ask", ("customer", "b1")), ("/api/pos/shops/b1/orders", ("customer", "b1")),
    ("/api/pos/businesses", ("", "")), ("/api/in-app/assistant/decide", ("", "")),
])
def test_whose_shop_an_ai_call_works_for(path, found):
    assert shop_of(path) == found


def test_every_area_has_its_words():
    assert {a for _p, _s, a in AREAS} | set(SHOP_AREAS.values()) <= set(AREA_NAMES)


@pytest.mark.parametrize("path", [
    "/api/me/push-token", "/api/me/session/renew", "/api/me/conversations/c1", "/api/me", "/api/me/payment-shapes",
    "/api/pos/me/payment-alerts/heartbeat", "/api/pos/businesses/b1/payment-alerts/events",
    "/api/pos/businesses/b1/camera-eyes/alive", "/api/pos/businesses/b1/cameras/2/read", "/api/camera-ai/alert",
    "/api/dispatch/trips/delivery/t1/location", "/api/me/cash-count/one", "/api/me/cart/checkout/preview",
    "/api/notices/preview", "/api/pos/form-fill", "/api/pos/businesses/b1/desk/menu/photo", "/api/mobility/estimate",
    "/api/in-app/voice/speak", "/api/diagnostics/client-error", "/admin/cc/staff", "/webhook",
])
def test_calls_a_phone_sends_alone_or_previews_are_never_a_use(path):
    assert classify("POST", path) is None


def test_chat_side_comes_from_the_chat_and_a_look_is_not_a_use():
    assert classify("POST", "/api/in-app/assistant/decide", "business") == ("business", "chat", "")
    assert classify("POST", "/api/services/flow", "none") is None


class Clock:
    def __init__(self):
        self.now = NOW

    def __call__(self):
        return self.now


def _db(tmp_path):
    db = str(tmp_path / "u.db")
    with sqlite3.connect(db) as c:
        c.execute("CREATE TABLE pos_businesses (id TEXT, owner_user_id TEXT, name TEXT, template TEXT)")
        c.execute("CREATE TABLE shop_profiles (business_id TEXT, data TEXT)")
        c.execute("INSERT INTO pos_businesses VALUES('b1', ?, 'Sri Shop', 'restaurant')", (A,))
        c.execute("INSERT INTO pos_businesses VALUES('b2', ?, 'Team Shop', 'restaurant')", (C,))
    return db


def test_report_counts_people_sides_minutes_daily_and_leaves_staff_out(tmp_path):
    clock = Clock()
    r = UsageReport(_db(tmp_path), clock=clock)
    for d in range(5, -1, -1):  # A uses the shop on 6 days
        clock.now = NOW - timedelta(days=d)
        r.note(A, "POST", "/api/pos/businesses/b1/invoices", 200)
        r.note(A, "POST", "/api/pos/businesses/b1/invoices", 200)  # same minute: 2 uses, 1 minute
        r.flush()
        r.note(A, "POST", "/api/in-app/assistant/decide", 200)     # after a flush, still the same minute
        r.flush()
    r.note(B, "POST", "/api/in-app/assistant/decide", 200)
    r.note(B, "POST", "/api/in-app/assistant/decide", 500)          # a failed call is not a use
    r.note(C, "POST", "/api/pos/businesses/b2/invoices", 200)
    out = r.report(days=7, staff={"9876500003"}, testers={"9876500002"}, names=True)
    assert out["people"] == {"today": 2, "days_7": 2, "days_30": 2, "own_only": 1, "business_only": 0, "both": 1}
    assert out["uses"] == {"own": 7, "business": 12}
    assert out["daily"]["people"] == 1
    top = out["top"][0]
    assert top["who"] == "••••0001" and top["shops"] == ["Sri Shop"] and top["daily"] and top["days"] == 6
    assert top["minutes"] == 12  # one business minute + one own minute a day, never 18
    assert [k["shops"] for k in out["kinds"]] == [1]  # the team's shop is not a customer
    assert out["trend"][-1] == {"day": "2026-12-16", "own": 2, "business": 1, "people": 2}
    assert r.report(days=7, testers={"9876500002"}, with_testers=False)["people"]["days_7"] == 2  # A + C
    quiet = r.report(days=1, names=False)
    assert all("shops" not in t and "kinds" not in t for t in quiet["top"])
    assert A not in str(quiet) and "9876500001" not in str(quiet)


def test_a_deleted_person_never_comes_back(tmp_path):
    db = _db(tmp_path)
    r = UsageReport(db, clock=Clock())
    with sqlite3.connect(db) as c:
        c.execute("CREATE TABLE account_deletions (user_id TEXT PRIMARY KEY, deleted_at INTEGER)")
        c.execute("INSERT INTO account_deletions VALUES(?, 1000)", (A,))
    r.note(A, "POST", "/api/in-app/assistant/decide", 200, issued=900)   # an old sign-in
    r.note(B, "POST", "/api/in-app/assistant/decide", 200, issued=900)
    r.forget(B)
    assert r.flush()["uses"] == 0
    r.note(A, "POST", "/api/in-app/assistant/decide", 200, issued=2000)  # signed up again after deleting
    assert r.flush()["uses"] == 1


def test_a_locked_database_keeps_the_counts_and_old_days_are_purged(tmp_path, monkeypatch):
    db, clock = _db(tmp_path), Clock()
    r = UsageReport(db, clock=clock)
    r.note(A, "POST", "/api/in-app/assistant/decide", 200)
    r.db_path = str(tmp_path / "missing" / "x.db")
    with pytest.raises(sqlite3.Error):
        r.flush()
    r.db_path = db
    assert r.flush() == {"uses": 1, "minutes": 1}
    clock.now = NOW + timedelta(days=KEEP_DAYS + 1)
    assert r.purge() == 2
    assert {x["id"]: x.get("days") for x in data_notices.RETENTION}["usage_counts"] == KEEP_DAYS


def test_no_numbers_yet_is_said_not_guessed(tmp_path):
    out = UsageReport(str(tmp_path / "e.db"), clock=Clock()).report()
    assert out["since"] is None and out["average"]["minutes_a_day"] is None and out["kinds"] == []
    assert "ఇంకా తెలియదు" in out["questions"][0]["answer"]


def test_desk_shows_only_allowed_blocks_and_longest_wait_first(tmp_path):
    now = datetime.now(timezone.utc)  # the ticket store works out OVERDUE with the real clock
    db = str(tmp_path / "s.db")
    NOW = datetime.now(timezone.utc)  # overdue is judged by the real clock in the ticket store: a fixed day broke a day later
    from app.repositories.hybrid_support_repository import SupportEscalationRepository

    repo = SupportEscalationRepository(db)
    repo.list()
    with sqlite3.connect(db) as c:
        info = c.execute("PRAGMA table_info(support_escalations)").fetchall()
        for n, (status, hours) in enumerate((("OPEN", 1), ("OPEN", 50), ("WAITING_FOR_USER", 90), ("CLOSED", 99)), 1):
            at = (now - timedelta(hours=hours)).isoformat()
            cols = {x[1]: 0 if "INT" in (x[2] or "").upper() else "" for x in info if x[3] and x[4] is None}
            cols.update(id=n, status=status, created_at=at, updated_at=at, issue=f"t{n}",
                        sla_due_at=(now - timedelta(hours=hours) + timedelta(hours=24)).isoformat())
            c.execute(f"INSERT INTO support_escalations({','.join(cols)}) VALUES({','.join('?' * len(cols))})",
                      list(cols.values()))
    out = desk(db, lambda p: p == "support:view", now=now)
    assert [w["id"] for w in out["waiting"]] == [2, 1] and out["overdue"] == 1 and out["waiting_for_user"] == 1
    assert {b["id"] for b in out["blocks"]} == {"tickets", "recharge", "order_care"}
    assert len(desk(db, lambda p: True, now=now)["blocks"]) == 7


def test_every_page_is_placed_under_seven_headings():
    assert [s["id"] for s in nav.NAV] == ["today", "usage", "support", "money", "catalogue", "people", "system"]
    assert all(c["label"] != nav._UNPLACED for s in nav.NAV for c in s["cats"]), "place the new page in _HEADINGS"
    placed = [p for h in nav._HEADINGS for _, ids in h[5] for p in ids]
    assert len(placed) == len(set(placed))
    assert set(placed) == {i["id"] for s in nav.NAV for c in s["cats"] for i in c["items"]}


def test_a_real_request_is_counted_and_staff_pages_need_permission(monkeypatch):
    app = create_app()
    container = app.state.container
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=KEY))
    client = TestClient(app)
    user = "app-phone-98765" + str(uuid.uuid4().int)[:5]
    token = issue_token(user, container.settings.session_token_secret)
    before = client.get("/admin/cc/usage", headers=ADMIN)
    assert before.status_code == 200, before.text
    made = client.post("/api/pos/businesses", json={"name": "Usage Shop", "state_code": "37"},
                       headers={"Authorization": f"Bearer {token}"})
    assert made.status_code < 400, made.text
    after = client.get("/admin/cc/usage?days=1", headers=ADMIN).json()
    assert after["people"]["today"] == before.json()["people"]["today"] + 1
    assert client.get("/admin/cc/support-desk", headers=ADMIN).status_code == 200
    assert client.get("/admin/cc/usage").status_code in (401, 403)
    assert client.get("/admin/cc/support-desk").status_code in (401, 403)
    gone = client.delete("/api/me?confirm=DELETE", headers={"Authorization": f"Bearer {token}"})
    assert gone.status_code == 200, gone.text
    assert client.get("/admin/cc/usage?days=1", headers=ADMIN).json()["people"]["today"] == before.json()["people"]["today"]
