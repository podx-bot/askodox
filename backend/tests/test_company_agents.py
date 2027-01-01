"""Owner 2026-12-26 (full-setup part E): ASKODOX's own company agents. Counted facts, one call a role, a money cap, and proposals the
owner answers with yes / change / no. Nothing is posted, sent or paid."""
import dataclasses
import json
import re
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.api.app_factory import create_app
from app.api.routes import admin_console_nav as nav
from app.services import company_agents as ca
from app.services import company_facts as cf
from app.services import data_notices, periodic_jobs, platform_settings
from app.services.company_facts import Night

KEY = "owner-company-" + uuid.uuid4().hex[:6]
ADMIN = {"X-ASKODOX-Admin-Key": KEY}
TUESDAY = datetime(2026, 12, 29, 3, 10, tzinfo=cf.IST)
MONDAY = datetime(2026, 12, 28, 3, 10, tzinfo=cf.IST)


@pytest.fixture()
def box(monkeypatch, tmp_path):
    """The whole app on its own empty database, the agents switched on."""
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "company.db"))
    app = create_app()
    container = app.state.container
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=KEY,
                                                                   database_path=str(tmp_path / "company.db")))
    client = TestClient(app)
    assert client.put("/admin/cc/company-agents/settings", json={"on": True}, headers=ADMIN).json() == {"on": True, "rupees_a_night": 10}
    yield container, client
    platform_settings.set_source(lambda: [], key="test-over-" + uuid.uuid4().hex)


def shop(db, name="లక్ష్మి టిఫిన్స్", owner="app-phone-9876500001", days=20):
    from app.services.pos_store import PosStore

    PosStore(db)
    sid = "b" + uuid.uuid4().hex[:8]
    made = (TUESDAY - timedelta(days=days)).astimezone(timezone.utc).isoformat()
    with sqlite3.connect(db) as conn:
        conn.execute("INSERT INTO pos_businesses(id, owner_user_id, name, state_code, registration_type, template, invoice_prefix, created_at,"
                     " updated_at) VALUES(?,?,?,'37','unregistered','restaurant','INV',?,?)", (sid, owner, name, made, made))
    return sid


class Model:
    """Answers each role from what it was shown; remembers every prompt."""

    def __init__(self, make=None):
        self.prompts, self.make = [], make

    def __call__(self, prompt, top):
        self.prompts.append(prompt)
        if self.make:
            return self.make(prompt)
        facts = [line[2:] for line in prompt.split("FACTS:")[-1].split("A PROPOSAL")[0].splitlines() if line.startswith("- ")]
        found = re.search(r"^(T[a-z]{2}) \| .* \| (\w+)", prompt, re.M)
        return json.dumps({"lines": facts[:1], "proposals": [{"about": found[1], "kind": found[2], "what": "ఒకసారి చూడండి", "why": facts[0][:200],
                                                              "text": "నమస్కారం, ఏమైనా సాయం కావాలా?"}] if found else []}, ensure_ascii=False)


def test_on_since_his_yes_and_only_at_night(box):
    container, client = box
    model = Model()
    assert ca.run(container, now=TUESDAY.replace(hour=12), writer=model) == {"hours": False}
    client.put("/admin/cc/company-agents/settings", json={"on": False}, headers=ADMIN)
    assert ca.run(container, now=TUESDAY, writer=model) == {"off": True} and not model.prompts
    assert dict((k, d) for k, (_, _, d) in __import__("app.services.platform_schema", fromlist=["x"]).SETTING_BOUNDS.items())["company.on"] == 1
    assert any(name == "company_agents" for name, _, _ in periodic_jobs.default_jobs())
    assert ca.in_hours(datetime(2026, 12, 28, 23, 59, tzinfo=timezone.utc)) and not ca.in_hours(datetime(2026, 12, 29, 0, 0, tzinfo=timezone.utc))


def test_a_night_counts_the_facts_and_writes_one_report_a_role(box):
    container, client = box
    db = container.settings.database_path
    sid = shop(db)
    ca._connect(db).execute("INSERT INTO company_proposals(id, night, role, kind, skey, about, what, at, day) VALUES"
                            "('w', '2026-12-28', 'social', 'post', 'topic:tools', 'topic:tools', 'x', '2026-12-27T21:40:00+00:00', '2026-12-28')")
    model = Model()
    out = ca.run(container, now=TUESDAY, writer=model)
    assert out["states"]["sellers"] == "ok" and out["states"]["ceo"] == "ok"
    assert out["states"]["marketing"] == "nothing"  # nobody searched: no call
    assert len(model.prompts) == sum(1 for s in out["states"].values() if s == "ok")
    sellers = next(p for p in model.prompts if "షాపుల మేనేజర్" in p)
    assert "SHOP_A" in sellers and sid not in sellers and "లక్ష్మి" not in sellers  # a letter, never the shop's name or id
    assert ca.run(container, now=TUESDAY, writer=model) == {"night": "2026-12-29", "done": True}
    seen = client.get("/admin/cc/company-agents", headers=ADMIN).json()
    report = next(r for r in seen["reports"] if r["role"] == "sellers")
    assert report["state"] == "ok" and report["lines"] and report["night"] == "2026-12-29"
    assert seen["night"] == "2026-12-29" and seen["spent_paise"] > 0 and "అంచనా" in seen["basis"] and seen["unread"] == []
    assert seen["can_answer"] is True
    call = next(p for p in seen["proposals"] if p["kind"] == "call_shop")
    assert call["view"] == "shopretention" and call["state"] == "waiting"
    # the same facts the next night: no second call, the old words stay with a plain note
    before = len(model.prompts)
    again = ca.run(container, now=TUESDAY + timedelta(minutes=10, days=0), writer=model)
    assert again["done"] and len(model.prompts) == before


def test_the_same_facts_make_no_new_call(box, monkeypatch):
    container, _ = box
    monkeypatch.setitem(cf.READS, "care", (("x", lambda n, s: s.add("ఆగి ఉన్నవి 4")),))
    for role in ("cfo", "sellers", "marketing", "audit", "ceo"):
        monkeypatch.setitem(cf.READS, role, ())
    model = Model(lambda p: json.dumps({"posts": []}) if "TOPICS" in p else json.dumps({"lines": ["ఆగి ఉన్నవి 4"]}))
    assert ca.run(container, now=TUESDAY, writer=model)["states"]["care"] == "ok"
    second = ca.run(container, now=TUESDAY + timedelta(days=1), writer=model)
    assert second["states"]["care"] == "same"
    report = next(r for r in ca.latest(container.settings.database_path)["reports"] if r["role"] == "care")
    assert report["state"] == "same" and report["lines"] == ["ఆగి ఉన్నవి 4"] and report["night"] == "2026-12-29" and report["note"]


@pytest.mark.parametrize("line,kept", [
    ("ఈ వారం 12 ఆర్డర్లు వచ్చాయి", True), ("ఖర్చు ₹1,240 అయింది", True), ("ఖర్చు ₹1240.00 అయింది", True), ("౧౨ ఆర్డర్లు", True),
    ("దాదాపు 13 ఆర్డర్లు", False), ("సగం ఆర్డర్లు పోయాయి", False), ("ఐదుగురు ఆగారు", False), ("Ten shops stopped", False),
    ("చూడండి www.bad.example", False), ("9876543210 కి call చేయండి", False), ("100% గ్యారంటీ", False), ("", False),
    ("\u0c06\u0c2a\u0c41 అని నొక్కండి", False), ("\u0c06\u0c2a\u0c41తున్నారు అని కాదు", True),
])
def test_a_number_that_is_not_in_the_facts_never_shows(line, kept):
    facts = "ఆర్డర్లు 12, ఖర్చు ₹1,240"
    assert bool(ca.clean(line, ca.numbers(facts), 260, facts=facts)) is kept


def test_made_up_shops_kinds_and_numbers_are_dropped(box, monkeypatch):
    container, _ = box
    db = container.settings.database_path
    sid = shop(db)

    def answer(prompt):
        if "షాపుల మేనేజర్" not in prompt:
            return "{}"
        code = re.search(r"^(T[a-z]{2}) \| SHOP_A", prompt, re.M)[1]
        base = {"about": code, "kind": "call_shop", "what": "SHOP_A కి ఫోన్ చేయండి", "why": "ఇంకా వాడలేదు", "text": "SHOP_A గారూ, సాయం కావాలా?"}
        return json.dumps({"lines": ["SHOP_Z ఆగింది", "SHOP_A ఇంకా వాడలేదు", "77 షాపులు"],
                           "proposals": [dict(base, kind="price"), dict(base, about="shop:x"), dict(base, text="50% తగ్గింపు ఇస్తాం"), base, base]})

    ca.run(container, now=TUESDAY, writer=Model(answer))
    quiet, open_ = ca.latest(db, now=TUESDAY), ca.latest(db, names=True, now=TUESDAY)
    lines = lambda x: next(r for r in x["reports"] if r["role"] == "sellers")["lines"]  # noqa: E731
    assert lines(open_) == ["లక్ష్మి టిఫిన్స్ ఇంకా వాడలేదు"] and lines(quiet) == ["ఒక షాపు ఇంకా వాడలేదు"]
    assert [p["text"] for p in open_["proposals"]] == ["లక్ష్మి టిఫిన్స్ గారూ, సాయం కావాలా?"]
    assert sid not in json.dumps(open_)


def test_yes_only_marks_change_writes_once_more_and_no_stays_away_14_days(box):
    container, client = box
    db = container.settings.database_path
    shop(db)
    ca.run(container, now=TUESDAY, writer=Model())
    first = next(p for p in ca.latest(db, now=TUESDAY)["proposals"] if p["role"] == "sellers")
    with pytest.raises(ca.CompanyError) as none:
        ca.answer(db, first["id"], "change", words="", writer=Model(), now=TUESDAY)
    assert none.value.status == 422
    with pytest.raises(ca.CompanyError):  # the model used a number nobody said: the old words stay
        ca.answer(db, first["id"], "change", words="చిన్నగా", writer=Model(lambda p: '{"text": "రేపు 8 గంటలకి వస్తాం"}'), now=TUESDAY)
    seen = []
    new = ca.answer(db, first["id"], "change", words="రేపు 7 గంటలకి వస్తాం అని చెప్పు. 9876543210", now=TUESDAY,
                    writer=lambda p, top: seen.append(p) or '{"text": "రేపు 7 గంటలకి వస్తాం."}')
    assert new["proposal"]["text"] == "రేపు 7 గంటలకి వస్తాం." and new["proposal"]["changes"] == 1 and new["proposal"]["state"] == "waiting"
    assert "9876543210" not in seen[0] and new["open"] == {"view": "", "text": ""}
    said = client.post(f"/admin/cc/company-agents/proposals/{first['id']}", json={"answer": "yes"}, headers=ADMIN)
    assert said.status_code == 200, said.text
    assert said.json()["open"] == {"view": "shopretention", "text": "రేపు 7 గంటలకి వస్తాం."} and said.json()["proposal"]["state"] == "yes"
    assert client.post(f"/admin/cc/company-agents/proposals/{first['id']}", json={"answer": "yes"}, headers=ADMIN).status_code == 200
    assert client.post(f"/admin/cc/company-agents/proposals/{first['id']}", json={"answer": "no"}, headers=ADMIN).status_code == 409
    assert client.post("/admin/cc/company-agents/proposals/none", json={"answer": "no"}, headers=ADMIN).status_code == 404
    with ca._connect(db) as conn:
        key = conn.execute("SELECT skey, answered_at FROM company_proposals WHERE id = ?", (first["id"],)).fetchone()
        when = datetime.fromisoformat(key["answered_at"])
        assert key["skey"] in ca._blocked(conn, when + timedelta(days=13)) and key["skey"] not in ca._blocked(conn, when + timedelta(days=20))


def test_the_night_never_spends_more_than_its_cap(box):
    container, client = box
    db = container.settings.database_path
    shop(db)
    client.put("/admin/cc/company-agents/settings", json={"rupees_a_night": 0.2}, headers=ADMIN)
    model = Model()
    out = ca.run(container, now=TUESDAY, writer=model)
    assert "over_cap" in out["states"].values() and out["spent_paise"] <= 20
    client.put("/admin/cc/company-agents/settings", json={"rupees_a_night": 0}, headers=ADMIN)
    calls = len(model.prompts)
    assert ca._call(db, "2026-12-29", model, "x", 100, "claude-haiku-5-5") == ("", 0.0, False) and len(model.prompts) == calls


def week(prompt):
    days = re.search(r"these days: ([^.]+)\.", prompt)[1].split(", ")
    topics = re.findall(r"^(\w+): ", prompt.split("TOPICS")[1], re.M)
    posts = [{"day": d, "time": "19:00", "page": "Facebook", "topic": t, "words": "డబ్బు వచ్చిందా అని ఫోన్ చూస్తున్నారా?\nASKODOX పైకి చెబుతుంది.",
              "picture": "కౌంటర్ దగ్గర మోగుతున్న ఫోన్ బొమ్మ", "photo": "photo_a"} for d, t in zip(days, topics)]
    bad = [dict(posts[0], day="2031-01-01"), dict(posts[1], page="twitter"), dict(posts[1], topic="miracle"), dict(posts[1], words="రోజుకి 500 సంపాదించండి")]
    return json.dumps({"posts": bad + posts + posts[:2]}, ensure_ascii=False)


def test_the_week_of_posts_is_planned_once_and_a_photo_needs_the_shops_yes(box, monkeypatch):
    container, client = box
    db = container.settings.database_path
    for role in ("cfo", "sellers", "marketing", "audit", "care", "ceo"):
        monkeypatch.setitem(cf.READS, role, ())
    sid = shop(db)
    ca.photo_yes(db, sid, "item-9", "app-phone-9876500001")
    model = Model(week)
    assert ca.run(container, now=MONDAY, writer=model)["states"]["social"] == "ok"
    seen = ca.latest(db, now=MONDAY)
    posts = seen["week"]["posts"]
    assert [p["day"] for p in posts] == [f"2026-12-{d}" for d in (28, 29, 30, 31)] + [f"2027-01-0{d}" for d in (1, 2, 3)]
    assert len({p["why"] for p in posts}) == 7 and seen["today"] == posts[:1] and not seen["proposals"]
    assert posts[0]["picture_from"] == "shop_photo" and posts[0]["photo_ref"] == "item-9"
    ca.photo_back(db, sid, "item-9")
    assert ca.latest(db, now=MONDAY)["today"][0]["picture_from"] == "own_drawing"
    yes = ca.answer(db, posts[0]["id"], "yes", now=MONDAY)
    assert yes["open"]["text"].endswith("\naskodox.com") and yes["proposal"]["page_name"] == "Facebook"
    ca.run(container, now=TUESDAY, writer=model)  # the week is there: no second plan
    assert len(ca.latest(db, now=TUESDAY)["week"]["posts"]) == 7 and sum("TOPICS" in p for p in model.prompts) == 1
    ca.run(container, now=MONDAY + timedelta(days=7), writer=model)
    third = MONDAY + timedelta(days=14)
    ca.run(container, now=third, writer=model)
    assert len(ca.latest(db, now=third)["week"]["posts"]) == 7  # the first week's topics are free again


def test_a_night_cut_short_goes_on_and_keeps_what_was_written(box):
    container, _ = box
    db = container.settings.database_path
    shop(db)
    assert ca._claim(db, "2026-12-29", TUESDAY) and not ca._claim(db, "2026-12-29", TUESDAY + timedelta(minutes=5))
    with ca._connect(db) as conn:
        conn.execute("INSERT INTO company_reports(night, role, state, lines, at) VALUES('2026-12-29', 'cfo', 'ok', '[\"ఖర్చు 5\"]', '2026-12-28T21:41:00+00:00')")
    model = Model()
    out = ca.run(container, now=TUESDAY + timedelta(minutes=40), writer=model)
    assert out["states"]["cfo"] == "ok" and not any("You are the CFO" in p for p in model.prompts)
    assert "ఖర్చు 5" in next(p for p in model.prompts if "You are the CEO" in p)


def test_every_reader_reads_real_rows_and_a_broken_one_is_named(box, monkeypatch):
    container, _ = box
    db = container.settings.database_path
    sid = shop(db)
    from app.api.routes.platform import platform
    from app.services import ai_usage_meter
    from app.services.fair_deal import SCHEMA as FAIR
    from app.services.page_feedback import PageFeedback
    from app.services.pos_frontdesk import SCHEMA as DESK
    from app.services.shop_links import SCHEMA as LINKS
    from app.services.shop_plans import SCHEMA as PLANS

    now = datetime.now(timezone.utc)
    iso, soon = (now - timedelta(hours=2)).isoformat(), (now + timedelta(days=2)).isoformat()
    PageFeedback(db)
    with sqlite3.connect(db) as conn:
        for statement in (*FAIR, *DESK, *LINKS, *PLANS):
            try:
                conn.execute(statement)
            except sqlite3.OperationalError:
                pass  # an index on a column a later migration adds
        try:
            conn.execute("ALTER TABLE pos_desk_orders ADD COLUMN is_test INTEGER DEFAULT 0")
        except sqlite3.OperationalError:
            pass
        yesterday = (now - timedelta(days=1)).astimezone(timezone.utc).isoformat()  # the week is seven whole days, as in the chart
        for i, test in enumerate((0, 0, 1)):
            conn.execute("INSERT INTO pos_desk_orders(id, business_id, source, kind, items_json, stage, client_txn_id, placed_at, updated_at,"
                         " is_test) VALUES(?,?,'app','delivery','[]','placed',?,?,?,?)", (f"o{i}", sid, f"c{i}", yesterday, yesterday, test))
        conn.execute("INSERT INTO shop_plan_terms(id, owner_user_id, code, kind, mode, starts_at, ends_at, purchase_id, status, created_at)"
                     " VALUES('t', 'u', 'online_trial', 'trial', 'live', ?, ?, 'p', 'ACTIVE', ?)", (iso, soon, iso))
        conn.execute("INSERT INTO shop_plan_shops VALUES('t', ?)", (sid,))
        conn.execute("CREATE TABLE gst_owed (id INTEGER, amount_paise INTEGER)")
        conn.execute("INSERT INTO gst_owed VALUES(1, 12345)")
        conn.execute("INSERT INTO page_feedback(user_id, page, understood, text, created_at, updated_at) VALUES('u', '/me/bills', 0, 'నా పేరు రాము', ?, ?)", (iso, iso))
    for _ in range(2):
        platform(container).repo.record_event("search", detail={"subject": "washing machine", "results": 0, "local": 0}, location="Vuyyuru, AP")
    monkeypatch.setitem(ai_usage_meter._state, "db", db)
    ai_usage_meter.record(provider="elevenlabs", model="v4", feature="voice_out", chars=10000)
    ai_usage_meter.record(provider="anthropic", model="claude-haiku-5-5", feature="chat", ok=False)
    with sqlite3.connect(db) as conn:  # it was yesterday: today's hours are no whole day yet
        conn.execute("UPDATE ai_usage_daily SET day = ?", ((now.astimezone(cf.IST).date() - timedelta(days=1)).isoformat(),))
    night = Night(container, now)
    text = {role: " | ".join(f["text"] for f in cf.sheet(night, role).facts) for role in cf.READS}
    assert night.unread == []
    assert "AI మాట: 7 రోజుల్లో ₹42" in text["cfo"] and "(అంచనా)" in text["cfo"] and "₹123" in text["cfo"]
    assert "ట్రయల్ 3 రోజుల్లో అయిపోతుంది" in text["sellers"]
    assert "washing machine, 2 సార్లు" in text["marketing"]
    assert "పని చేయనివి 1" in text["audit"] and "/me/bills" in text["audit"] and "ఆర్డర్లు 2" in text["audit"]
    assert "చూడని ఆర్డర్లు 2" in text["care"]  # the test order is no order
    assert "రాము" not in " ".join(text.values())  # what a person wrote never goes to the model
    monkeypatch.setitem(cf.READS, "care", (("సపోర్ట్", lambda n, s: 1 / 0),))
    assert cf.sheet(night, "care").facts == [] and night.unread == ["సపోర్ట్"]


def test_pages_exist_and_a_deleted_account_takes_its_rows(box):
    container, client = box
    db = container.settings.database_path
    views = {i["id"] for h in nav.NAV for c in h["cats"] for i in c["items"]}
    source = open(cf.__file__, encoding="utf-8").read()
    used = set(re.findall(r'\),?\)?, "([a-z]+)"(?:\)|, (?:r\[|n\.))', source))
    assert len(used) > 6 and used <= views, used - views
    assert [r["key"] for r in ca.ROLES] and {*cf.READS, *cf.TEAM} == set(ca.BY_KEY) and ca.ROLES[-1]["key"] == "ceo"
    sid = shop(db)
    ca.photo_yes(db, sid, "p1", "app-phone-9876500001")
    ca.run(container, now=TUESDAY, writer=Model())
    from app.api.routes.account_privacy import erase_account

    erase_account(db, "app-phone-9876500001")
    with ca._connect(db) as conn:
        assert conn.execute("SELECT COUNT(*) FROM company_photo_ok").fetchone()[0] == 0
        assert conn.execute("SELECT COUNT(*) FROM company_proposals WHERE business_id = ?", (sid,)).fetchone()[0] == 0
        assert sid not in str([tuple(r) for r in conn.execute("SELECT * FROM company_reports")])
        ca.purge(db, TUESDAY + timedelta(days=ca.KEEP_DAYS + 1))
        assert conn.execute("SELECT COUNT(*) FROM company_reports").fetchone()[0] == 0
    assert {r["id"]: r.get("days") for r in data_notices.RETENTION}["company_reports"] == ca.KEEP_DAYS
    assert client.get("/admin/cc/company-agents").status_code in (401, 403)
    assert client.put("/admin/cc/company-agents/settings", json={"on": True}).status_code in (401, 403)


@pytest.mark.parametrize("hour", [3, 11])
def test_yesterday_is_the_whole_day_before_whatever_the_hour(box, hour):
    """2026-12-28: at 03:10 "yesterday's AI cost" held the three hours since midnight (the meter had moved to India days)."""
    from app.services import ai_usage_meter as meter

    container, _ = box
    db = container.settings.database_path
    now = datetime(2026, 12, 28, hour, 10, tzinfo=cf.IST)
    with sqlite3.connect(db) as conn:
        meter._schema(conn)
        for day, calls in (("2026-12-20", 1000), ("2026-12-21", 7), ("2026-12-27", 40), ("2026-12-28", 9)):
            conn.execute("INSERT INTO ai_usage_daily(day, feature, provider, model, calls, errors, input_tokens, output_tokens) VALUES(?, 'chat', 'anthropic', 'claude-haiku', ?, 1, 1000000, 0)", (day, calls))
    one, week = meter.report(db, days=1, before="2026-12-28"), meter.report(db, days=7, before="2026-12-28")
    assert (one["features"][0]["calls"], week["features"][0]["calls"]) == (40, 47)
    said = "\n".join(f["text"] for role in ("cfo", "audit") for f in cf.sheet(Night(container, now), role).facts)
    assert "40 సార్లు, అందులో పని చేయనివి 1" in said and "47 సార్లు" in said


def test_the_ceo_is_asked_again_when_the_others_did_not_come(box, monkeypatch):
    """The AI failed for the one with news, so the CEO had nothing to read: that is no "nothing today"."""
    container, _client = box
    for role in cf.READS:
        monkeypatch.setitem(cf.READS, role, cf.READS["ceo"] if role == "ceo" else ())
    monkeypatch.setitem(cf.READS, "care", (("x", lambda n, s: s.add("ఆగి ఉన్నవి 4")),))
    now = datetime(2026, 12, 28, 9, 0, tzinfo=cf.IST)
    db = container.settings.database_path
    assert ca.run(container, now=now, writer=lambda _p, _t: "", asked=True)["states"] == {
        "cfo": "nothing", "sellers": "nothing", "marketing": "nothing", "audit": "nothing", "care": "no_answer", "ceo": "no_answer",
        "pm": "nothing", "designer": "nothing", "developer": "nothing", "tester": "nothing", "law": "nothing"}
    assert ca.missing(db, "2026-12-28") == ["care", "ceo"]
    again = ca.run(container, now=now, writer=lambda _p, _t: json.dumps({"lines": ["ఆగి ఉన్నవి 4"]}), asked=True)
    assert again["states"]["care"] == again["states"]["ceo"] == "ok"


def test_what_he_said_yes_to_is_found_for_a_month(box):
    container, _client = box
    db, now = container.settings.database_path, datetime(2026, 12, 28, 9, 0, tzinfo=cf.IST)
    with ca._connect(db) as conn:
        for pid, state, days in (("a", "yes", 5), ("b", "yes", 29), ("c", "yes", 31), ("d", "no", 5)):
            at = (now - timedelta(days=days)).astimezone(timezone.utc).isoformat()
            ca._keep(conn, id=pid, night="2026-12-01", role="ceo", kind="fix", skey=pid, about=pid, what="పని " + pid, text="మాట", state=state, at=at, answered_at=at)
    out = ca.latest(db, now=now)
    assert [p["id"] for p in out["agreed"]] == ["a", "b"] and out["agreed"][0]["what"] == "పని a" and out["proposals"] == []


def test_only_claude_is_asked_so_one_call_has_one_price():
    """write_text goes on to two other companies when Claude gives nothing; the money was set aside for one call."""
    calls = []
    ai = type("Ai", (), {"any_model": True, "anthropic_model": "claude-haiku-5-5", "anthropic_api_key": "k",
                         "_call_claude": lambda self, prompt, **k: calls.append((prompt, k["max_tokens"])) or "",
                         "write_text": lambda self, *_a, **_k: calls.append("others") or "x"})()
    writer, model = ca.claude(type("Box", (), {"universal_ai_assistant_service": ai})())
    assert writer("p", 700) == "" and calls == [("p", 700)] and model == "claude-haiku-5-5"
    ai.anthropic_api_key = ""
    assert ca.claude(type("Box", (), {"universal_ai_assistant_service": ai})())[0] is None


def test_what_customers_typed_goes_out_without_a_name(box):
    from app.api.routes.platform import platform
    from app.services.pos_store import PosStore

    container, _client = box
    db = container.settings.database_path
    sid = PosStore(db).create_business("app-phone-9000000001", {"name": "Sri Lakshmi Tiffins", "state_code": "37", "registration_type": "unregistered"})["id"]
    iso = datetime.now(timezone.utc).isoformat()
    with sqlite3.connect(db) as conn:
        cols = [r[1:4] for r in conn.execute("PRAGMA table_info(pos_customers)")]
        row = {n: (0 if "INT" in t or "REAL" in t else "") for n, t, must in cols if must}
        row.update(id="c1", business_id=sid, name="Venkatesh Rao", **{k: iso for k in ("created_at", "updated_at") if k in {c[0] for c in cols}})
        conn.execute(f"INSERT INTO pos_customers({','.join(row)}) VALUES({','.join('?' * len(row))})", tuple(row.values()))
    for subject in ("lakshmi tiffins owner ramesh", "వెంకటేష్ ఇంటి అడ్రస్", "dr sudhakar clinic", "washing machine"):
        for _ in range(2):
            platform(container).repo.record_event("search", detail={"subject": subject, "results": 0, "local": 0}, location="Vuyyuru, AP")
    night = Night(container, datetime.now(timezone.utc))
    facts = cf.sheet(night, "marketing")
    out = " ".join([f["text"] + f["mouth"] for f in facts.facts] + [a["label"] for a in facts.abouts.values()]).lower()
    assert not any(name in out for name in ("lakshmi", "ramesh", "వెంకటేష్", "sudhakar", "venkatesh")), out
    assert "washing machine, 2 సార్లు" in out and night.shop(sid).lower() + ", 2 సార్లు" in out and "ఒక మనిషి, 2 సార్లు" in out
    assert all(f["private"] for f in facts.facts if "సార్లు అడిగారు" in f["mouth"])


def test_every_page_name_is_the_apps_own():
    """assets/page_names_te.json is made from the app's screen help: a page the app does not have any more is found here."""
    import pathlib

    root = pathlib.Path(__file__).resolve().parents[2] / "lib" / "features"
    dart = (root / "guide" / "screen_help.dart").read_text("utf-8") + (root / "pos" / "domain" / "shop_page_names.dart").read_text("utf-8").replace("<id>", ":id")
    names = cf._page_names()
    assert len(names) > 250 and [r for r in names if f"'{r}'" not in dart] == []
    assert cf.page_name("/me/bills?x=1") == "నా బిల్లులు" and cf.page_name("/pos/b123/dues") == names["/pos/:id/dues"] and cf.page_name("/no/such") == ""
