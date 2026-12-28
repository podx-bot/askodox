"""Full audit 2026-12-28, what the last readers still found open about PEOPLE: what is remembered about one person never answers
another, a short code never gives a phone number away, a person is found by his account, made-up link orders have an end.
Each test failed before its repair and goes through the real address where there is one."""
from __future__ import annotations

import hashlib
import json
import sqlite3
import uuid

import pytest
from fastapi.testclient import TestClient

from app.services import memory_facts, person_ref, rate_limit
from app.services.session_tokens import issue_token

FULL_CAPS = ["answer_card", "suggestions"]


def _number() -> str:
    return "9" + str(uuid.uuid4().int)[:9]


def _person() -> str:
    return "app-phone-91" + _number()


@pytest.fixture()
def api():
    from server import app

    return TestClient(app)


def _auth(user: str) -> dict[str, str]:
    from server import container

    return {"Authorization": "Bearer " + issue_token(user, container.settings.session_token_secret)}


# ---------------------------------------------------------------------- kept answers (open-routes part b, inputs-secrets MISSED)
class _TellsBack:
    """A stand-in for the brain: it says again what it was told about the person, as a real one may."""
    any_model = True

    def __init__(self) -> None:
        self.asked = 0

    def decide(self, message, user_memory=None, **kw):
        self.asked += 1
        told = "; ".join(user_memory or [])
        return {"reply": f"Plants make their food from light. {told}", "domain": "GENERAL", "transactional": False, "action": "",
                "confidence": 0.9, "entities": {}, "mode": "chat"}

    def split_app_context(self, message):
        return message, "", False

    def attachment_facts_of(self, message):
        return ""

    def write_text(self, prompt, max_tokens=1024):
        return ""

    def _needs_lookup(self, words):
        return False


def _ask(api, words: str, user: str = "") -> dict:
    return api.post("/api/in-app/assistant", json={"message": words, "locale": "en", "capabilities": ["suggestions"]},
                    headers=_auth(user) if user else {}).json()


def test_what_is_remembered_about_one_person_never_answers_another(api, monkeypatch):
    from app.api.routes import in_app_assistant
    from server import container

    brain = _TellsBack()
    monkeypatch.setattr(container, "universal_ai_assistant_service", brain)
    reads, real = [], in_app_assistant._user_memory
    monkeypatch.setattr(in_app_assistant, "_user_memory", lambda request: reads.append(1) or real(request))
    known, word = _person(), "leaf" + uuid.uuid4().hex[:8]
    memory_facts.save(container.settings.database_path, known, [{"kind": "family", "label": "Family", "value": "a baby comes in May"}])
    question = f"how does {word} photosynthesis work"

    mine = _ask(api, question, known)
    assert "a baby comes in May" in mine["reply"] and mine["source"] == "universal_ai"
    assert len(reads) == 1, "read once for one question"
    stranger = _ask(api, question)
    assert "baby" not in stranger["reply"] and stranger["source"] == "universal_ai", "the first person's answer was not kept"

    # An answer made from the words alone is still kept for everybody who has nothing remembered ...
    again = _ask(api, question, _person())
    assert again["source"] == "library" and brain.asked == 2
    # ... and the person with a memory gets his own answer, not the general one.
    before = len(reads)
    own = _ask(api, question, known)
    assert own["source"] == "universal_ai" and "a baby comes in May" in own["reply"]
    assert len(reads) == before + 1


def test_an_answer_for_one_kind_of_shop_is_not_kept_for_everybody(api, monkeypatch):
    from app.api.routes import in_app_assistant
    from server import container

    brain = _TellsBack()
    monkeypatch.setattr(container, "universal_ai_assistant_service", brain)
    question = f"how does {'fan' + uuid.uuid4().hex[:8]} cooling work"
    monkeypatch.setattr(in_app_assistant, "_business_lessons", lambda request: ["KNOW-HOW: chicken shops sell most at 11"])
    _ask(api, question, _person())
    monkeypatch.setattr(in_app_assistant, "_business_lessons", lambda request: [])
    assert _ask(api, question)["source"] == "universal_ai"


# ------------------------------------------------------------ short codes and the number behind them (ownership-rest MISSED)
def _found_out(answer: str, number: str, scope: str) -> bool:
    """What a colleague can do: hash the number the ways the old codes were made and look for it in the answer."""
    guesses = [f"{scope}|app-phone-{number}", f"{scope}:app-phone-{number}", f"{scope}:{number}", f"testmode:app-phone-{number}",
               f"askodox-user:app-phone-{number}"]
    return any(getattr(hashlib, way)(g.encode()).hexdigest()[:10] in answer for g in guesses for way in ("sha256", "sha1"))


def _shop(api) -> tuple[str, str, str]:
    """(shop, owner, cashier): real accounts through the real addresses."""
    owner, cashier = "app-phone-" + _number(), "app-phone-" + _number()
    made = api.post("/api/pos/businesses", headers=_auth(owner), json={
        "name": "Test Stores", "template": "kirana", "invoice_prefix": "TS", "state_code": "37", "registration_type": "unregistered"})
    assert made.status_code in (200, 201), made.text
    biz = made.json()["id"]
    from server import container
    from app.services.pos_store import PosStore

    store = PosStore(container.settings.database_path)
    store.set_member(biz, owner, cashier[-10:], "cashier")
    with store._connect() as conn:
        assert store.role_of(conn, biz, cashier) == "cashier"
    return biz, owner, cashier


def test_the_payment_sound_list_gives_no_number_away_and_old_choices_go_on(api):
    from server import container
    from app.services.pos_payment_alerts import PosPaymentAlerts
    from app.services.pos_store import PosStore

    biz, owner, cashier = _shop(api)
    alerts = PosPaymentAlerts(PosStore(container.settings.database_path))
    base = f"/api/pos/businesses/{biz}/payment-alerts"
    api.put(f"{base}/settings", headers=_auth(owner), json={"enabled": True})
    old = lambda user: hashlib.sha256(f"{biz}|{user}".encode()).hexdigest()[:12]  # noqa: E731 - what older answers gave

    # A page opened before this change still sends the old code, and what it chose is kept.
    got = api.put(f"{base}/share", headers=_auth(cashier), json={"mode": "some", "listeners": [old(owner)]})
    assert got.status_code == 200, got.text
    body = got.json()
    everything = json.dumps([body, api.get(f"/api/pos/businesses/{biz}/payment-sound", headers=_auth(owner)).json(), api.get(f"{base}/settings", headers=_auth(owner)).json()])
    for person in (owner, cashier):
        assert not _found_out(everything, person[-10:], biz) and person[-10:] not in everything
    with alerts.store._connect() as conn:
        assert alerts._tells(conn, biz, cashier, owner) == "owner"
        assert alerts._receivers(conn, biz, alerts._settings_row(conn, biz), exclude=cashier, source=cashier) in ([], [owner])

    # The new code is understood too, for sharing and for "quiet this one".
    seen = api.get(f"{base}/settings", headers=_auth(owner)).json()
    staff = next(p for p in seen["people"] if not p["me"])
    assert person_ref.is_ref(staff["ref"])
    again = api.put(f"{base}/share", headers=_auth(owner), json={"mode": "some", "listeners": [staff["ref"]]}).json()
    assert again["my_share"]["listeners"] == [staff["ref"]]
    quiet = api.put(f"{base}/listening", headers=_auth(owner), json={"source": staff["ref"], "muted": True})
    assert quiet.status_code == 200 and quiet.json()["my_listening"][staff["ref"]]["muted"] is True
    assert api.put(f"{base}/listening", headers=_auth(owner), json={"source": old(cashier), "muted": False}).status_code == 200


def test_a_walking_team_gives_no_number_away_also_an_old_one(api):
    from server import container

    first, second = "app-phone-" + _number(), "app-phone-" + _number()
    team = api.post("/api/work/team", headers=_auth(first), json={"name": "Amma", "team_name": "Home", "job": "tea", "size": "small", "wear": "saree"})
    assert team.status_code in (200, 201), team.text
    code = team.json()["team"]["code"]
    api.post("/api/work/team/join", headers=_auth(second), json={"code": code, "name": "Nanna", "wear": "lungi"})
    with sqlite3.connect(container.settings.database_path) as conn:
        team_id = conn.execute("SELECT id FROM work_teams WHERE code = ?", (code,)).fetchone()[0]
        conn.execute("UPDATE work_team_members SET member = 'm_' || ? WHERE team_id = ? AND user_id = ?",  # as it stood before
                     (hashlib.sha256(f"{team_id}:{second}".encode()).hexdigest()[:10], team_id, second))
    got = api.get("/api/work/team", headers=_auth(first)).json()
    members = got["team"]["members"]
    assert [m["name"] for m in members] == ["Amma", "Nanna"] and len({m["member"] for m in members}) == 2
    assert not _found_out(json.dumps(got), second[-10:], team_id)


@pytest.fixture()
def staff(api, monkeypatch):
    """The Command Center with the owner's key."""
    import dataclasses

    from server import container

    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key="people-key"))
    return {"X-ASKODOX-Admin-Key": "people-key"}


def test_a_staff_page_never_holds_a_code_that_gives_the_number_away_and_a_block_still_blocks(api, staff):
    from app.api.routes.platform import is_blocked_user, user_ref
    from server import container

    seller = "app-phone-" + _number()
    with sqlite3.connect(container.settings.database_path) as conn:
        now = "2026-12-28T00:00:00+00:00"
        conn.execute("INSERT INTO seller_products (seller_user_id, subject, active, created_at, updated_at) VALUES (?, 'Lamp', 1, ?, ?)", (seller, now, now))
    listed = api.get("/admin/cc/users", headers=staff)
    assert listed.status_code == 200, listed.text
    row = next(u for u in listed.json()["items"] if u["user"].endswith(seller[-4:]) and u["active_listings"])
    assert user_ref(seller) not in listed.text and not _found_out(listed.text, seller[-10:], "")
    shown = row["user_ref"]

    # What the page sends back works: the block is kept under the stored code, or it would never be found again.
    done = api.post(f"/admin/cc/platform/accounts/user/{shown}", headers=staff, json={"blocked": True, "confirm": True})
    assert done.status_code == 200, done.text
    assert is_blocked_user(container, seller)
    states = api.get("/admin/cc/platform/accounts/user", headers=staff)
    assert next(s for s in states.json()["items"] if s["subject_ref"] == shown)["blocked"], "the page joins the two lists by this code"
    assert user_ref(seller) not in states.text
    log = api.get("/admin/cc/audit", headers=staff, params={"limit": 50})
    assert user_ref(seller) not in log.text and shown in log.text
    # A page opened before this change sends the old code: understood as before.
    api.post(f"/admin/cc/platform/accounts/user/{user_ref(seller)}", headers=staff, json={"blocked": False})
    assert not is_blocked_user(container, seller)
    off = api.post(f"/admin/cc/users/{shown}/listings", headers=staff, json={"active": False, "reason": "test", "confirm": True})
    assert off.status_code == 200, off.text


def test_the_testers_pages_too_and_their_filter_goes_on(api, staff):
    from app.services import test_diagnostics as td
    from server import container

    tester = "app-phone-" + _number()
    store = td.TestDiagnosticsStore(container.settings.database_path)
    store.set_enabled(tester, True, staff_name="Test")
    store.record(tester, [{"kind": "note", "screen": "/x", "detail": {}}])
    people = api.get("/admin/cc/test-mode/testers", headers=staff)
    events = api.get("/admin/cc/test-mode/events", headers=staff)
    for page in (people, events):
        assert page.status_code == 200 and not _found_out(page.text, tester[-10:], ""), page.text[:300]
    shown = events.json()["items"][-1]["user_ref"]
    assert shown in {p["user_ref"] for p in people.json()["items"]}
    for code in (shown, td.user_ref(tester)):  # as shown now, and as older pages hold it
        assert [e["screen"] for e in api.get("/admin/cc/test-mode/events", headers=staff, params={"ref": code}).json()["items"]] == ["/x"]


def test_camera_work_shares_staff_by_a_safe_code_and_takes_the_older_one():
    from app.services import camera_jobs

    key, shop = _number(), "biz_1"
    assert not _found_out(camera_jobs.member_id(shop, key), key, shop) and camera_jobs.member_id(shop, key) == camera_jobs.member_id(shop, key)
    assert _found_out(camera_jobs._older_id(shop, key), key, shop), "the way it was"


def test_a_stored_code_goes_out_covered_and_comes_back_open():
    from app.api import staff_codes

    kept = hashlib.sha256(b"askodox-user:app-phone-9100000011").hexdigest()[:16]
    shown = person_ref.cover(kept)
    assert shown != kept and kept not in shown and person_ref.cover(kept) == shown
    assert person_ref.uncover(f"/admin/cc/users/{shown}/listings") == f"/admin/cc/users/{kept}/listings"
    assert person_ref.uncover(kept) == kept and person_ref.uncover("u." + "0" * 48) == "u." + "0" * 48
    row = json.dumps({"id": "user_0011223344556677", "user_ref": kept, "created_by": f"user:{kept}", "entity_id": kept, "user_refs": f"{kept[:10]},{kept}",
                      "note": kept}, separators=(",", ":"))
    out = json.loads(staff_codes.covered(row))
    assert out["id"] == "user_0011223344556677" and out["user_ref"] == shown == out["entity_id"] and out["created_by"] == f"user:{shown}"
    assert kept[:10] not in out["user_refs"] and json.loads(person_ref.uncover(json.dumps(out))) == json.loads(row)
    table = staff_codes.covered_csv(f"id,user_ref,amount\r\n1,{kept},9876543210\r\n")
    assert kept not in table and shown in table and "9876543210" in table


# ---------------------------------------------------------- a person is found by the account, never by an id built from the number
def _signed_in(number: str, *, short: bool) -> str:
    """The account of a number as it was made at the first sign-in: typed with or without 91."""
    from app.services import account_identity
    from server import container

    return account_identity.resolve(container.settings.database_path, number if short else "91" + number)["user_id"]


def test_a_distributor_with_the_older_account_gets_his_page(api, staff):
    number = _number()
    account = _signed_in(number, short=True)
    assert account == f"app-phone-{number}"
    made = api.post("/admin/cc/services/distributors", headers=staff, json={"phone": number, "name": "Manohar"})
    assert made.status_code == 200, made.text
    page = api.get("/api/services/distributor/retailers", headers=_auth(account))
    assert page.status_code == 200, page.text
    twice = api.post("/admin/cc/services/distributors", headers=staff, json={"phone": "91" + number, "name": "Manohar"})
    assert twice.json()["id"] == made.json()["id"], "one distributor per number"


def test_a_distributor_made_before_he_signed_in_or_under_the_wrong_spelling_is_found(api, staff):
    number = _number()
    made = api.post("/admin/cc/services/distributors", headers=staff, json={"phone": number, "name": "Early"}).json()
    account = _signed_in(number, short=True)
    assert api.get("/api/services/distributor/retailers", headers=_auth(account)).status_code == 200
    assert api.post("/admin/cc/services/distributors", headers=staff, json={"phone": number, "name": "Early"}).json()["id"] == made["id"]
    # Somebody else's number that only ends alike, or another account, gets nothing.
    assert api.get("/api/services/distributor/retailers", headers=_auth(_person())).status_code == 403
    assert api.get("/api/services/distributor/retailers", headers=_auth("app-phone-1" + number)).status_code == 403


def test_a_retailer_and_a_worker_with_the_older_account_are_told_at_once(tmp_path):
    from app.services import account_identity, assisted_services

    db, told = str(tmp_path / "svc.db"), []
    svc = assisted_services.AssistedServices(db, notify=lambda user, *rest: told.append(user))
    numbers = [_number() for _ in range(3)]
    accounts = [account_identity.resolve(db, n)["user_id"] for n in numbers]
    svc.make_distributor("staff", numbers[0], "Dist")
    shop = svc.add_retailer(accounts[0], {"name": "Ravi", "phone": numbers[1], "shop_name": "Ravi Mobiles"})
    assert shop["joined"] and told == [accounts[1]]
    svc.add_worker(accounts[1], shop["id"], "Sita", numbers[2])
    assert svc.my_teams(accounts[2]), "her page knows the team"
