"""Owner 2026-12-31 (a reel, "7 AI ki company"): the four agents who make the app -- product manager, designer, developer, tester."""
import json
import re
import sqlite3
from datetime import timedelta, timezone

from app.services import app_checks, company_agents as ca, company_facts as cf, company_meeting as cm
from app.services.company_facts import Night
from tests.test_company_agents import ADMIN, TUESDAY, Model, box, shop  # noqa: F401

AT = (TUESDAY - timedelta(hours=3)).astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
REPORT = {"routes": 339, "passes": ["phone_te"], "results": [
    {"pass": "phone_te", "route": "/me/bills", "problems": [{"kind": "small_tap", "what": "x"}, {"kind": "overflow", "what": "x"}]},
    {"pass": "phone_te", "route": "/order-desk/enter", "problems": [{"kind": "small_tap", "what": "x"}]},
    {"pass": "phone_te", "route": "/pos", "problems": [{"kind": "redirected", "what": "went to /"}, {"kind": "error", "what": "x"}]},
    {"pass": "phone_te", "route": "/admin/x", "problems": [{"kind": "error", "what": "x"}]},
    {"pass": "phone_te", "route": "/cart", "problems": []}]}


class Said:
    def __init__(self, status, body):
        self.status_code, self._body, self.content = status, body, json.dumps(body).encode()

    def json(self):
        return self._body


class GitHub:
    def __init__(self, bad=(), down=()):
        self.bad, self.down, self.asked = bad, down, []

    def get(self, url, **_):
        self.asked.append(url)
        if url.endswith("/report.json"):
            return Said(200, REPORT)
        file = re.search(r"workflows/([^/]+)/", url)[1]
        if file in self.down:
            raise TimeoutError()
        return Said(200, {"workflow_runs": [{"conclusion": "cancelled", "updated_at": AT, "run_number": 44},
                                            {"conclusion": "failure" if file in self.bad else "success", "updated_at": AT, "run_number": 42}]})


def words(container, role):
    s = cf.sheet(Night(container, TUESDAY), role)
    return " | ".join(f["text"] for f in s.facts), s


def test_the_team_is_whole_and_the_ceo_reads_last():
    assert {"pm", "designer", "developer", "tester"} <= set(ca.BY_KEY) and ca.ROLES[-1]["key"] == "ceo"
    assert set(cf.READS) | set(cf.TEAM) == set(ca.BY_KEY)
    assert all(set(r["kinds"]) <= set(ca.KINDS) for r in ca.ROLES)
    assert not set(cm.NO_CHAIR["quality"] + cm.NO_CHAIR["ceo"]) & {p["role"] for p in cm.PEOPLE}


def test_what_the_page_robot_found_is_counted_without_pages_that_only_send_on(box):
    container, _ = box
    db = container.settings.database_path
    git = GitHub(bad=("chat-quality.yml",), down=("demo-world.yml",))
    app_checks.fetch(db, git)
    app_checks.fetch(db, git)
    assert sum(u.endswith("/report.json") for u in git.asked) == 1, "the same report is not read twice"
    assert app_checks.kept(db, "audit")["kinds"] == {"small_tap": 2, "overflow": 1}
    said, sheet = words(container, "tester")
    assert "చూసిన పరీక్షలు 4, పాస్ కానివి 1" in said and "చాట్ జవాబుల పరీక్ష" in said and "339" in said
    assert "test:chat-quality.yml" in sheet.abouts and "broken:/me/bills" in sheet.abouts and not any("/pos" in k for k in sheet.abouts)
    said, sheet = words(container, "designer")
    assert "బటన్ చిన్నగా ఉంది: 2 పేజీలు" in said and "look:small_tap" in sheet.abouts


def test_an_old_result_says_nothing_and_no_result_says_nothing(box):
    container, _ = box
    assert not words(container, "tester")[1].facts
    app_checks.fetch(container.settings.database_path, GitHub())
    late = Night(container, TUESDAY + timedelta(days=12))
    assert not cf.sheet(late, "tester").facts and not cf.sheet(late, "designer").facts


def test_the_product_manager_hears_what_people_ask_for_without_names_or_numbers(box):
    container, _ = box
    db = container.settings.database_path
    from app.services.guide_session import GuideSessions

    GuideSessions(db)
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS guide_feature_requests (id INTEGER PRIMARY KEY, canonical TEXT, text TEXT, count INTEGER DEFAULT 1, status TEXT DEFAULT 'new', created_at TEXT, updated_at TEXT)")
        for text, count in (("వంటింటి టైమర్ కావాలి 9876543210", 3), ("పాత బిల్లులు ఎక్సెల్‌లో", 1)):
            conn.execute("INSERT INTO guide_feature_requests(canonical, text, count, created_at, updated_at) VALUES(?,?,?,?,?)", (text, text, count, AT, AT))
    said, sheet = words(container, "pm")
    assert "వంటింటి టైమర్" in said and "3 సార్లు" in said and "9876543210" not in said
    assert [a["kinds"] for a in sheet.abouts.values()] == [("build",)] * 2


def test_a_yes_goes_to_the_work_list_and_done_closes_it(box):
    container, client = box
    db = container.settings.database_path
    app_checks.fetch(db, GitHub(bad=("chat-quality.yml",)))
    model = Model()
    states = ca.run(container, now=TUESDAY, writer=model)["states"]
    assert states["tester"] == "ok" and states["designer"] == "ok"
    assert any("tester" not in p and "టెస్టర్" in p for p in model.prompts)
    p = next(p for p in client.get("/admin/cc/company-agents", headers=ADMIN).json()["proposals"] if p["role"] == "tester")
    assert client.get("/admin/cc/company-agents/work", headers=ADMIN).json()["open"] == []
    assert client.post(f"/admin/cc/company-agents/proposals/{p['id']}", json={"answer": "yes"}, headers=ADMIN).status_code == 200
    work = client.get("/admin/cc/company-agents/work", headers=ADMIN).json()
    assert [w["id"] for w in work["open"]] == [p["id"]]
    assert "మిగిలాయి" in " ".join(f["mouth"] for f in words(container, "developer")[1].facts) or "ఇంకా చేయనివి 1" in words(container, "developer")[0]
    assert client.put(f"/admin/cc/company-agents/work/{p['id']}", json={"note": "PR 1253"}, headers=ADMIN).json()["state"] == "done"
    assert client.put(f"/admin/cc/company-agents/work/{p['id']}", json={}, headers=ADMIN).status_code == 409
    work = client.get("/admin/cc/company-agents/work", headers=ADMIN).json()
    assert work["open"] == [] and work["done"][0]["note"] == "PR 1253"
    assert client.get("/admin/cc/company-agents/work").status_code in (401, 403)


def test_items_without_a_photo(box):
    container, _ = box
    db = container.settings.database_path
    from app.services.pos_catalogue import PosCatalogue  # noqa: F401  (its table)

    sid = shop(db)
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS pos_product_photos (product_id TEXT PRIMARY KEY, business_id TEXT, image BLOB, mime TEXT, updated_at TEXT)")
        for i, sku in enumerate(("a", "b", "ASKODOX-ADD-1")):
            conn.execute("INSERT INTO pos_products(id, business_id, name, sku, unit, price_paise, created_at, updated_at) VALUES(?,?,?,?,'pcs',100,?,?)",
                         (f"p{i}", sid, f"n{i}", sku, AT, AT))
        conn.execute("INSERT INTO pos_product_photos(product_id, business_id, image, mime, updated_at) VALUES('p0', ?, x'00', 'image/jpeg', ?)", (sid, AT))
    assert "ఐటమ్స్ 2, ఫోటో లేనివి 1, షాపులు 1" in words(container, "designer")[0]


def test_the_law_agent_says_when_the_policies_and_the_app_differ(box):
    """Owner 2027-01-01: "even when I forget, the agent must not" (tool/legal_ready.py runs on GitHub, this one tells him)."""
    container, _ = box
    db = container.settings.database_path
    assert not words(container, "law")[1].facts, "no look yet = nothing is claimed"
    app_checks.fetch(db, GitHub())
    said, sheet = words(container, "law")
    assert "తేడా లేదు" in said and not sheet.abouts
    app_checks.fetch(db, GitHub(bad=(app_checks.LAW,)))
    said, sheet = words(container, "law")
    assert "తేడా ఉంది" in said and "law:check" in sheet.abouts
    assert "చట్టం" not in words(container, "tester")[0]
