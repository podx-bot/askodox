"""Rupees instead of credits, and who joins and stays (owner 2026-12-29, docs/designs/users-and-cost)."""
import dataclasses
import json
import sqlite3
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.api.app_factory import create_app
from app.api.routes import admin_console
from app.services import ai_usage_meter as meter
from app.services import app_counts, cost_report, join_report, online_plans
from app.services.ai_credits import DEFAULT_SETTINGS
from app.services.usage_report import UsageReport

NOW = datetime(2027, 1, 20, 9, 0, tzinfo=timezone.utc)  # 14:30 in India
DAY = "2027-01-20"
RATES = DEFAULT_SETTINGS["rates_paise"]
KEY = "owner-cost-" + uuid.uuid4().hex[:6]
ADMIN = {"X-ASKODOX-Admin-Key": KEY}


@pytest.fixture()
def db(tmp_path):
    path = str(tmp_path / "c.db")
    UsageReport(path)
    with closing(sqlite3.connect(path)) as conn:
        online_plans.ensure_schema(conn)
        meter._schema(conn)
        conn.execute("CREATE TABLE IF NOT EXISTS pos_businesses (id TEXT, owner_user_id TEXT, name TEXT, address TEXT, created_at TEXT)")
        conn.execute("CREATE TABLE IF NOT EXISTS auth_accounts (phone_key TEXT PRIMARY KEY, user_id TEXT NOT NULL, created_at TEXT NOT NULL, last_sign_in_at TEXT NOT NULL,"
                     " sign_ins INTEGER NOT NULL DEFAULT 0)")
        conn.execute("CREATE TABLE IF NOT EXISTS account_deletions (user_id TEXT PRIMARY KEY, deleted_at INTEGER NOT NULL)")
        conn.execute("CREATE TABLE IF NOT EXISTS pf_events (event TEXT, at TEXT, detail_json TEXT)")
        conn.commit()
    return path


def put(path, sql, *rows):
    with closing(sqlite3.connect(path)) as conn:
        conn.executemany(sql, rows)
        conn.commit()


HOURS = "INSERT INTO ai_cost_hours(day, hour, place, work, uses, calls, cost_paise) VALUES(?,?,?,?,?,?,?)"
DAYS = "INSERT INTO ai_cost_days(day, place, who, work, uses, calls, cost_paise) VALUES(?,?,?,?,?,?,?)"


def test_nothing_recorded_is_no_data_and_never_zero(db):
    out = cost_report.report(db, RATES, now=NOW)
    assert out["cost_paise"] is None and out["value_paise"] is None and out["hours"] is None and out["works"] == [] and out["each"] == {"person": None, "shop": None}
    assert out["sms"]["count"] is None and out["orders"]["order_paise"] is None
    put(db, HOURS, ("2026-12-29", 9, "own", "chat", 1, 1, 5.0))
    assert cost_report.report(db, RATES, day="2026-12-20", now=NOW)["before_book"] is True


def test_real_cost_beside_our_rates(db):
    put(db, HOURS, (DAY, 10, "own", "chat", 4, 6, 100.0), (DAY, 10, "own", "voice_out", 9, 9, 300.0), (DAY, 23, "own", "picture", 2, 2, 900.0), (DAY, 2, "shop", "reasoning", 1, 3, 60.0),
        (DAY, 11, "customer", "chat", 5, 5, 200.0), (DAY, 11, "customer", "voice_out", 5, 5, 250.0), (DAY, 11, "own", "voice_in", 3, 3, 10.0), (DAY, 11, "own", "video", 1, 1, 5800.0))
    out = cost_report.report(db, RATES, now=NOW)
    works = {w["work"]: w for w in out["works"]}
    assert out["ai_paise"] == out["cost_paise"] == 7620
    assert works["voice_out"]["uses"] == 14 and works["voice_out"]["value_paise"] == 4 * RATES["voice"], "a long answer comes in pieces: at most one voice for each answer; a shop's customer never pays"
    assert works["picture"]["value_paise"] == 2 * RATES["image"] and works["reasoning"]["value_paise"] == RATES["reasoning"]
    assert works["video"]["value_paise"] == 4500, "never under its least price"
    assert works["chat"]["value_paise"] == works["voice_in"]["value_paise"] == 0
    assert out["value_paise"] == sum(w["value_paise"] for w in out["works"])
    assert sum(out["hours"]) == 7620 and {p["key"]: p["paise"] for p in out["parts"]} == {"morning": 400, "noon": 6260, "evening": 0, "night": 960}


def test_a_month_has_its_days_and_a_deleted_person_changes_no_sum(db):
    for back in (0, 1, 5):
        day = (NOW.date() - timedelta(days=back)).isoformat()
        put(db, HOURS, (day, 9, "own", "chat", 1, 1, 100.0))
        put(db, DAYS, (day, "own", f"u{back}", "chat", 1, 1, 100.0))
    put(db, HOURS, ("2026-12-31", 9, "own", "chat", 1, 1, 100.0))
    with closing(sqlite3.connect(db)) as conn:
        meter.erase_in(conn, "u0")
        conn.commit()
    out = cost_report.report(db, RATES, month="2027-01", now=NOW)
    assert out["cost_paise"] == 300 and out["kind"] == "month" and out["last"] == DAY and len(out["days"]) == 20 and out["days"][-1] == {"day": DAY, "paise": 100}
    assert out["each"]["person"] == {"count": 2, "paise": 100}
    december = cost_report.report(db, RATES, month="2026-12", now=NOW)
    assert december["cost_paise"] == 100 and december["days"][0]["day"] == "2026-12-31" and december["part_book"] is True
    assert cost_report.report(db, RATES, month="2027-09", now=NOW)["month"] == "2027-01", "a month to come = this month"


def test_a_town_of_few_shops_is_not_told(db):
    for i, address in enumerate(["Main Road, Vuyyuru, AP", "5-12, ఉయ్యూరు", "vuyyuru"] + ["Main Road, Gudivada", ""]):
        put(db, "INSERT INTO pos_businesses(id, owner_user_id, name, address, created_at) VALUES(?,?,?,?,?)", (f"b{i}", f"o{i}", "Secret Shop", address, "2027-01-02T00:00:00+00:00"))
        put(db, DAYS, (DAY, "shop", f"b{i}", "photo", 1, 1, 100.0))
    out = cost_report.report(db, RATES, now=NOW)
    assert out["towns"] == [{"town": "ఉయ్యూరు", "shops": 3, "paise": 300}, {"town": "", "shops": 2, "paise": 200}]
    text = json.dumps([out, cost_report.csv_rows(out)], ensure_ascii=False)
    assert "గుడివాడ" not in text and "Main Road" not in text and "Secret" not in text and "b0" not in text

    put(db, "UPDATE pos_businesses SET owner_user_id = ?", ("one-owner",))
    assert [t["town"] for t in cost_report.report(db, RATES, now=NOW)["towns"]] == [""], "three shops of one owner point to that person"


def test_plan_prices_are_judged_only_by_enough_orders_made_by_talk(db):
    talk = "INSERT INTO ai_talk_costs(talk_id, kind, business_id, order_id, day, turns, chat_paise, voice_out_paise) VALUES(?,?,?,?,?,?,?,?)"
    put(db, talk, *[(f"t{i}", "counter", "b", f"o{i}" if i < 29 else "", DAY, 3, 100.0, 100.0) for i in range(58)])
    few = cost_report.report(db, RATES, now=NOW)["orders"]
    assert few["by_talk"] == 29 and few["talk_paise"] == 400 and few["plans"] == [], "the talks that bought nothing are paid too"
    put(db, talk, ("t99", "counter", "b", "o99", DAY, 3, 0.0, 0.0))
    plans = cost_report.report(db, RATES, now=NOW, plan_of=lambda code: {"price": 1000} if code == "online_100" else None)["orders"]["plans"]
    first = next(p for p in plans if p["orders"] == 100)
    each = round(58 * 200 / 30) + few["rest_paise"]
    assert {p["camera"] for p in plans} == {False, True}
    assert first["price_paise"] == 100_000 and first["cost_paise"] == 100 * each + 300_00 and first["left_paise"] == first["price_paise"] - first["cost_paise"]


def test_sms_by_the_code_sent_and_a_typed_bill_wins(db):
    sent = [("signin_trace", "2027-01-20T01:00:00+00:00", json.dumps({"outcome": "code_sent"})) for _ in range(12)]
    put(db, "INSERT INTO pf_events(event, at, detail_json) VALUES(?,?,?)", *sent, ("signin_trace", "2027-01-20T01:00:00+00:00", json.dumps({"outcome": "signed_in"})),
        ("signin_trace_test", "2027-01-20T01:00:00+00:00", json.dumps({"outcome": "code_sent"})))
    out = cost_report.report(db, RATES, now=NOW)
    each = 0.07 * 88 * 1.18 * 100
    assert out["sms"]["count"] == 12 and out["sms"]["paise"] == round(2 * each) == out["cost_paise"], "ten a day are free"
    put(db, "INSERT INTO company_month_bills(month, service, paise, by, at) VALUES(?,?,?,?,?)", ("2027-01", "sms", 31000, "o", "x"))
    out = cost_report.report(db, RATES, now=NOW)
    assert out["sms"]["typed"] and out["cost_paise"] == 1000


# ------------------------------------------------------------------------------------------------------------- who joins --

def _joined(db):
    account = "INSERT INTO auth_accounts(phone_key, user_id, created_at, last_sign_in_at) VALUES(?,?,?,?)"
    uses = "INSERT INTO usage_days(day, user_id, business_id, side, area, uses) VALUES(?,?,?,?,?,?)"
    users = [f"app-phone-987650000{i}" for i in range(8)]
    for user in users:  # 1 January, 01:30 in India = the evening before by UTC
        put(db, account, (user[-10:], user, "2026-12-31T20:00:00+00:00", "2026-12-31T20:00:00+00:00"))
        put(db, uses, ("2027-01-01", user, "", "own", "chat", 2))
    for user in users[:4]:
        put(db, uses, ("2027-01-05", user, "", "own", "mic", 1))
    put(db, "INSERT INTO pos_businesses(id, owner_user_id, name, address, created_at) VALUES(?,?,?,?,?)", ("b1", users[7], "Secret Shop", "", "2027-01-10T00:00:00+00:00"))
    put(db, "INSERT INTO online_orders(order_id, business_id, kind, counted_at, day) VALUES(?,?,?,?,?)", ("o1", "b1", "pickup", "x", DAY))
    return users


def test_joined_by_india_days_people_and_shops_apart(db):
    users = _joined(db)
    out = join_report.report(db, days=30, staff={users[0][-10:]}, testers={users[1][-10:]}, now=NOW)
    assert out["joined"]["people"]["all"] == 5, "one is staff, one a tester, one has a shop"
    assert out["joined"]["shops"]["all"] == 1 and next(t for t in out["trend"] if t["day"] == "2027-01-01")["people"] == 5
    assert join_report.report(db, days=30, staff={users[0][-10:]}, testers={users[1][-10:]}, with_testers=True, now=NOW)["joined"]["people"]["all"] == 6
    assert [o["shops"] for o in out["orders"]] == [0, 1, 0, 0]
    text = json.dumps(out, ensure_ascii=False)
    assert "98765" not in text and "Secret" not in text and "b1" not in text


def test_who_came_back_and_a_deleted_person_is_not_one_who_stayed_away(db):
    users = _joined(db)
    week, month = join_report.report(db, days=30, now=NOW)["back"]["people"]
    assert (week["of"], week["came"], week["percent"]) == (7, 4, 57) and month["of"] == 0 and month["percent"] is None
    put(db, "INSERT INTO account_deletions(user_id, deleted_at) VALUES(?,?)", (users[6], int(NOW.timestamp())))
    out = join_report.report(db, days=30, now=NOW)
    assert out["back"]["people"][0]["of"] == out["joined"]["people"]["all"] == 6 and out["left"] == 1


def test_sign_in_tries_are_read_even_when_their_trail_was_cut(db):
    put(db, "INSERT INTO pf_events(event, at, detail_json) VALUES(?,?,?)", ("signin_trace", "2027-01-19T01:00:00+00:00", json.dumps({"outcome": "code_sent", "lines": ["x" * 9000]})[:4000]),
        ("signin_trace", "2027-01-19T01:00:00+00:00", json.dumps({"outcome": "late_code_sent"})), ("signin_trace", "2027-01-19T01:00:00+00:00", json.dumps({"outcome": "signed_in"})),
        ("signin_trace", "2026-10-01T01:00:00+00:00", json.dumps({"outcome": "failed"})))
    assert join_report.report(db, days=7, now=NOW)["sign_in"] == {"code_sent": 2, "signed_in": 1, "failed": 0}


def test_nobody_yet(db):
    out = join_report.report(db, now=NOW)
    assert out["joined"]["people"]["all"] == 0 and out["sign_in"] is None and out["back"]["people"] is None and out["areas"] == []


# ------------------------------------------------------------------------------------------------------------- the pages --

def test_the_pages_are_for_who_may_see_them(monkeypatch):
    app = create_app()
    container = app.state.container
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=KEY))
    client = TestClient(app)
    for path in ("cost-report", "join-report"):
        assert client.get("/admin/cc/" + path).status_code in (401, 403)
        assert client.get("/admin/cc/" + path, headers=ADMIN).status_code == 200, path
    assert client.get("/admin/cc/cost-report?month=2026-12", headers=ADMIN).json()["kind"] == "month"
    assert client.get("/admin/cc/cost-report?day=nonsense", headers=ADMIN).status_code == 422
    assert client.get("/admin/cc/cost-report?month=2026-13", headers=ADMIN).status_code == 422
    assert client.get("/admin/cc/cost-report?sheet=1", headers=ADMIN).json()["rows"][0][-1] == "మన రేటుకి ₹"
    for view in ("costbook", "joined"):
        assert f"async function {view}(" in admin_console.PAGE and f",{view}," in admin_console.PAGE


def test_town_and_install_way_are_counted_with_nobody_in_them(db):
    counts = app_counts.AppCounts(db)
    for name in ("vuyyuru", "vuyyuru", "ఉయ్యూరు", "Telangana", "other"):
        assert counts.town(name, now=NOW)
    assert counts.town("guntur", now=NOW - timedelta(days=30))  # the month before
    assert not counts.town("D.No 5-3, Main Road", now=NOW) and not counts.town("", now=NOW), "a word that is not of the list is never kept"
    assert counts.installed("play", now=NOW) and counts.installed("shop_link", now=NOW - timedelta(days=40)) and not counts.installed("utm_source=x", now=NOW)
    with closing(sqlite3.connect(db)) as conn:
        assert [c[1] for c in conn.execute("PRAGMA table_info(app_count_days)")] == ["day", "what", "which", "n"], "no column for a person"
        assert {d for (d,) in conn.execute("SELECT day FROM app_count_days WHERE what = 'town'")} == {"2027-01-01", "2026-12-01"}, "a town is kept by month alone"
    got = join_report.report(db, days=30, now=NOW)["app"]
    this, last = got["months"]
    assert (this["month"], this["all"], this["rest"]) == ("2027-01", 5, 2)
    assert this["towns"] == [{"town": "ఉయ్యూరు", "state": False, "people": 3}], "a town of one phone is not named"
    assert (last["month"], last["towns"], last["rest"]) == ("2026-12", [], 1)
    assert got["ways"] == [{"key": "play", "n": 1}] and got["since"] == "2026-12-11"
    assert set(app_counts.places()["towns"]) >= {"vuyyuru", "ఉయ్యూరు"} and "andhra pradesh" in app_counts.places()["states"]


def test_app_counts_route_needs_no_sign_in_and_counts_no_use(tmp_path, monkeypatch):
    from app.services.usage_report import _BACKGROUND_RE

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "a.db"))
    client = TestClient(create_app())
    names = client.get("/api/app-counts").json()
    assert names["on"] is True and "vijayawada" in names["towns"]
    assert client.post("/api/app-counts", json={"town": "vijayawada"}).json() == {"ok": True}
    assert client.post("/api/app-counts", json={"way": "ad"}).json() == {"ok": True}
    assert client.post("/api/app-counts", json={"town": "somewhere"}).json() == {"ok": False}
    assert _BACKGROUND_RE.match("/api/app-counts")


def test_the_privacy_line_is_there_before_anything_is_counted():
    from pathlib import Path

    from app.services import data_notices, tidy_up

    days = {row["id"]: row.get("days") for row in data_notices.RETENTION}
    assert days["town_counts"] == app_counts.KEEP_DAYS == next(r.days for r in tidy_up.CLEAN if r.table == "app_count_days")
    assert "Town and how you got the app: counts only." in (Path(__file__).resolve().parents[2] / "website/pages.py").read_text(encoding="utf-8")
