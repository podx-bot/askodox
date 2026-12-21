"""Skill Engine (owner 2026-12-04, after Meta's Muse agent): ASKODOX makes the missing tool itself, the person says only
yes / no / stop; making it is free, runs that use AI take AI Credits; the judge agent gives safe + useful skills to
everyone by itself; code tools run only in the server sandbox; browser agent is not built."""
import json
from datetime import datetime, timedelta, timezone

import pytest

from app.services import skill_sandbox
from app.services.skill_engine import (SkillEngine, SkillError, clean_recipe, describe, next_run)

IST = timezone(timedelta(hours=5, minutes=30))
NOW = datetime(2026, 12, 4, 22, 0, tzinfo=IST).astimezone(timezone.utc)
ME = "app-phone-9300005001"
OTHER = "app-phone-9300005002"

TOMATO = {
    "type": "recipe", "title_te": "టమాటా ధర కాపలా", "title_en": "Tomato price watch",
    "trigger": {"kind": "daily", "at": "07:00"},
    "steps": [{"block": "web_read", "query": "tomato price per kg today Vijayawada"},
              {"block": "ai_extract", "want": "tomato price per kg in rupees"},
              {"block": "condition", "op": "<=", "value": 30},
              {"block": "notify", "text_te": "టమాటా kg ₹{value}", "text_en": "Tomato is ₹{value} a kg"}],
    "chips": {"at": ["06:00", "08:00"]},
}
CODE = {
    "type": "code", "title_te": "రేట్ + 20%", "title_en": "Rate + 20%", "trigger": {"kind": "ask"},
    "steps": [{"block": "web_read", "query": "chicken rate today"}, {"block": "code"},
              {"block": "notify", "text_te": "కొత్త ధర ₹{value}", "text_en": "New price ₹{value}"}],
    "code": {"source": "def run(inputs):\n    vals = numbers(inputs.get('text', ''))\n"
                       "    return {'value': round(min(vals) * 1.2) if vals else None}\n",
             "sample": {"text": "chicken 200 per kg"}, "about_te": "రేటు మీద 20% కలుపుతుంది",
             "about_en": "Adds 20% to the rate"},
}
KIT = {
    "type": "kit", "kit": {"key": "drone_spraying", "parent": "", "label_en": "Drone spraying service",
                           "label_te": "Drone మందు పిచికారీ సేవ", "flows": ["3", "4"], "shop_kind": "general",
                           "details": "crop, acres, chemical, village, date",
                           "customer_questions": ["Rate per acre?", "When can you come?"], "aliases": ["drone"]},
}


class Writer:
    """A fake model: answers in order; records every prompt."""

    def __init__(self, *answers):
        self.answers = list(answers)
        self.prompts = []

    def __call__(self, prompt):
        self.prompts.append(prompt)
        answer = self.answers.pop(0) if self.answers else "{}"
        return answer if isinstance(answer, str) else json.dumps(answer, ensure_ascii=False)


@pytest.fixture()
def eng(tmp_path):
    clock = {"now": NOW}
    e = SkillEngine(str(tmp_path / "s.db"), clock=lambda: clock["now"])
    e.clock_box = clock
    return e


def _parent():
    from app.services import business_kit

    return business_kit.categories()[0]["key"]


def test_a_recipe_draft_is_stored_described_from_its_own_steps_and_runs_nothing(eng):
    out = eng.draft(ME, "టమాటా kg 30 కన్నా తక్కువ అయితే ఉదయం చెప్పు", Writer(TOMATO))
    assert out["status"] == "draft" and out["kind"] == "recipe"
    assert out["lines"][0] == "ప్రతి రోజు 07:00 కి"
    assert any("30" in line for line in out["lines"]) and out["chips"] == ["06:00", "07:00", "08:00"]
    assert out["next_run_at"] is None and eng.due() == []


@pytest.mark.parametrize("bad", [
    {**TOMATO, "steps": [{"block": "pay", "amount": 10}, TOMATO["steps"][3]]},
    {**TOMATO, "steps": [{"block": "notify", "text_en": "open https://x.y", "text_te": ""}]},
    {**TOMATO, "steps": [{"block": "notify", "text_en": "send OTP", "text_te": ""}]},
    {**TOMATO, "steps": [TOMATO["steps"][0]]},
    {**TOMATO, "trigger": {"kind": "daily", "at": "7am"}},
    {**TOMATO, "steps": [{"block": "open_page", "key": "no_such_page"}]},
])
def test_unsafe_or_broken_recipes_are_refused(bad):
    recipe, problems = clean_recipe(bad)
    assert recipe is None and problems


def test_none_answers_honestly_and_points_at_the_page(eng):
    with pytest.raises(SkillError) as err:
        eng.draft(ME, "pay my electricity bill every month", Writer({"type": "none", "reason_te": "ఇది చేయలేను",
                                                                     "reason_en": "Cannot pay", "page": "my_bills"}))
    assert err.value.code == "none" and err.value.message.endswith("|page:my_bills")


def test_no_ai_means_no_draft(eng):
    with pytest.raises(SkillError) as err:
        eng.draft(ME, "remind me", None)
    assert err.value.code == "no_model"


def test_yes_schedules_the_next_morning_and_a_run_tells_only_when_the_condition_holds(eng):
    sid = eng.draft(ME, "tomato", Writer(TOMATO))["id"]
    on = eng.yes(ME, sid)
    assert on["status"] == "on"
    assert datetime.fromisoformat(on["next_run_at"]).astimezone(IST).strftime("%d %H:%M") == "05 07:00"
    pushes, charged, released = [], [], []
    hooks = dict(search=lambda q, n: [{"title": "Tomato", "snippet": "Rs 28 per kg"}],
                 writer=Writer({"value": 28}), notify=lambda *a, **k: pushes.append(k),
                 charge=lambda o, r: charged.append(r), release=lambda o, r: released.append(r))
    eng.clock_box["now"] = NOW + timedelta(hours=10)
    assert eng.due() == [sid]
    out = eng.run(sid, **hooks)
    assert out["ok"] and out["outcome"] == "done" and "₹28" in out["message"]
    assert pushes and pushes[0]["route"] == f"/skills/{sid}" and len(charged) == 1 and not released
    hooks["writer"] = Writer({"value": 41})
    out = eng.run(sid, **hooks)
    assert out["outcome"] == "condition_false" and len(pushes) == 1, "price above 30: nothing is said"


def test_a_run_that_reads_nothing_is_given_back(eng):
    sid = eng.draft(ME, "tomato", Writer(TOMATO))["id"]
    eng.yes(ME, sid)
    charged, released = [], []
    out = eng.run(sid, search=lambda q, n: [], writer=Writer(), notify=None,
                  charge=lambda o, r: charged.append(r), release=lambda o, r: released.append(r))
    assert out["outcome"] == "no_web" and released == charged


def test_no_credits_runs_nothing_and_says_recharge(eng):
    sid = eng.draft(ME, "tomato", Writer(TOMATO))["id"]
    eng.yes(ME, sid)
    pushes = []

    def broke(owner, ref):
        raise RuntimeError("insufficient")

    searched = []
    out = eng.run(sid, search=lambda q, n: searched.append(q) or [], writer=Writer(),
                  notify=lambda *a, **k: pushes.append(k), charge=broke)
    assert out["outcome"] == "no_credits" and not searched and "Recharge" in pushes[0]["body"]


def test_stop_keeps_everything_and_resume_brings_it_back(eng):
    sid = eng.draft(ME, "tomato", Writer(TOMATO))["id"]
    assert eng.stop(ME, sid)["status"] == "paused_draft"
    assert eng.resume(ME, sid)["status"] == "draft"
    eng.yes(ME, sid)
    assert eng.stop(ME, sid)["status"] == "paused" and eng.due() == []
    assert eng.resume(ME, sid)["status"] == "on"
    eng.remove(ME, sid)
    with pytest.raises(SkillError):
        eng.get(ME, sid)


def test_another_person_never_sees_or_changes_my_skill(eng):
    sid = eng.draft(ME, "tomato", Writer(TOMATO))["id"]
    for fn in (eng.get, eng.yes, eng.stop, eng.remove):
        with pytest.raises(SkillError) as err:
            fn(OTHER, sid)
        assert err.value.status == 404


def test_a_time_chip_moves_the_time(eng):
    sid = eng.draft(ME, "tomato", Writer(TOMATO))["id"]
    eng.yes(ME, sid)
    out = eng.set_time(ME, sid, "06:00")
    assert out["at"] == "06:00" and out["lines"][0] == "ప్రతి రోజు 06:00 కి"


def test_no_gives_the_next_guess_with_what_was_said_and_stops_after_five(eng):
    sid = eng.draft(ME, "tomato", Writer(TOMATO))["id"]
    writer = Writer({**TOMATO, "trigger": {"kind": "daily", "at": "06:00"}})
    out = eng.no(ME, sid, writer, said="ఇంకా ముందు")
    assert out["at"] == "06:00" and "ఇంకా ముందు" in writer.prompts[0] and out["status"] == "draft"
    for _ in range(4):
        eng.no(ME, sid, Writer(TOMATO))
    with pytest.raises(SkillError) as err:
        eng.no(ME, sid, Writer(TOMATO))
    assert err.value.code == "no_more"


def test_a_code_tool_is_tested_on_the_server_before_the_person_sees_it(eng):
    out = eng.draft(ME, "rate plus 20", Writer(CODE))
    assert out["kind"] == "code" and out["test"]["ok"] and "ASKODOX server" in out["notes"][0]
    eng.yes(ME, out["id"])
    res = eng.run(out["id"], search=lambda q, n: [{"title": "x", "snippet": "chicken 200 per kg"}], writer=None,
                  notify=None, charge=None)
    assert res["ok"] and "240" in res["message"]
    bad = {**CODE, "code": {**CODE["code"], "source": "import os\ndef run(i): return os.listdir('/')"}}
    with pytest.raises(SkillError):
        eng.draft(ME, "x", Writer(bad))
    crash = {**CODE, "code": {**CODE["code"], "source": "def run(i):\n    return 1 / 0\n"}}
    with pytest.raises(SkillError) as err:
        eng.draft(ME, "x", Writer(crash))
    assert err.value.code == "code_failed"


def test_a_new_business_kind_joins_the_kit_on_yes_and_becomes_ready_for_everyone(eng):
    from app.services import business_kit

    kit = json.loads(json.dumps(KIT))
    kit["kit"]["parent"] = _parent()
    out = eng.draft(ME, "drone spraying", Writer(kit))
    assert out["kind"] == "kit" and out["next_route"] == "/me/auto-setup"
    added = []
    on = eng.yes(ME, out["id"], add_kit=lambda k: added.append(k) or "bkt_1")
    assert on["status"] == "on" and added[0]["key"] == "drone_spraying" and added[0]["flows"] == ["3", "4"]
    staff = eng.staff_list()["templates"]
    assert staff[0]["kind"] == "kit" and staff[0]["status"] == "live"
    switched = []
    eng.staff_set(staff[0]["id"], "stopped", "staff", kit_status=lambda rec, live: switched.append((rec, live)))
    assert switched == [("bkt_1", False)]
    assert business_kit.sub("drone_spraying") is None  # the fake add never touched the real kit


def test_a_known_business_is_left_to_the_normal_shop_setup(eng):
    from app.services import business_kit

    cat = business_kit.categories()[0]
    known = {"type": "kit", "kit": {**KIT["kit"], "key": cat["subs"][0]["key"], "parent": cat["key"]}}
    with pytest.raises(SkillError) as err:
        eng.draft(ME, "my shop", Writer(known))
    assert err.value.code == "known"


def test_the_judge_gives_a_useful_safe_skill_to_everyone_and_keeps_personal_ones(eng):
    sid = eng.draft(ME, "tomato", Writer(TOMATO))["id"]
    eng.yes(ME, sid)
    generic = {**TOMATO, "steps": [{**TOMATO["steps"][0], "query": "tomato price per kg today"}, *TOMATO["steps"][1:]]}
    verdict = eng.judge(sid, Writer({"useful": True, "why": "many watch vegetable prices", "title_te": "టమాటా ధర",
                                     "title_en": "Tomato price", "about_en": "Tells when tomato gets cheap",
                                     "recipe": generic}))
    assert verdict["published"]
    ready = eng.mine(OTHER)["ready"]
    assert ready and ready[0]["title"] == "టమాటా ధర"
    started = eng.from_template(OTHER, ready[0]["id"])
    assert started["status"] == "draft" and "Vijayawada" not in json.dumps(started)
    sid2 = eng.draft(ME, "remind me of my wife's birthday", Writer({**TOMATO, "title_en": "Wife birthday"}))["id"]
    eng.yes(ME, sid2)
    assert not eng.judge(sid2, Writer({"useful": False, "why": "personal"}))["published"]


def test_the_judge_holds_a_generic_copy_that_breaks_the_rules(eng):
    sid = eng.draft(ME, "tomato", Writer(TOMATO))["id"]
    eng.yes(ME, sid)
    bad = {**TOMATO, "steps": [{"block": "notify", "text_en": "call 9876543210", "text_te": ""}]}
    verdict = eng.judge(sid, Writer({"useful": True, "recipe": bad}))
    assert not verdict["published"]
    held = [t for t in eng.staff_list()["templates"] if t["status"] == "held"]
    assert held and eng.mine(OTHER)["ready"] == []
    with pytest.raises(SkillError):
        eng.staff_set(held[0]["id"], "live", "staff")


def test_staff_stop_takes_a_ready_skill_away_from_new_people_only(eng):
    sid = eng.draft(ME, "tomato", Writer(TOMATO))["id"]
    eng.yes(ME, sid)
    eng.judge(sid, Writer({"useful": True, "recipe": TOMATO}))
    tid = eng.mine(OTHER)["ready"][0]["id"]
    eng.staff_set(tid, "stopped", "staff")
    assert eng.mine(OTHER)["ready"] == [] and eng.get(ME, sid)["status"] == "on"


def test_once_runs_one_time_and_ask_never_runs_by_the_clock():
    after = datetime(2026, 12, 4, 10, 0, tzinfo=timezone.utc)
    once = next_run({"kind": "once", "date": "2026-12-05", "at": "09:30"}, after)
    assert once.astimezone(IST).strftime("%Y-%m-%d %H:%M") == "2026-12-05 09:30"
    assert next_run({"kind": "once", "date": "2026-12-01", "at": "09:30"}, after) is None
    assert next_run({"kind": "ask"}, after) is None
    assert describe({"trigger": {"kind": "ask"}, "steps": []}, False) == ["When you ask"]


def test_deleting_the_account_removes_the_persons_skills(eng):
    sid = eng.draft(ME, "tomato", Writer(TOMATO))["id"]
    eng.yes(ME, sid)
    assert eng.delete_user(ME) == 1 and eng.mine(ME)["skills"] == []


def test_sandbox_refuses_escapes_and_stops_endless_loops():
    for src in ("import os\ndef run(i): return 1", "def run(i): return ().__class__",
                "def run(i): return '{0.__class__}'.format(i)", "def run(i): return open('/etc/passwd').read()",
                "def run(i): return getattr(i, 'x')", "class A: pass\ndef run(i): return 1"):
        assert skill_sandbox.check(src), src
    assert skill_sandbox.run("def run(i):\n    while True:\n        pass\n", {})["ok"] is False
    assert skill_sandbox.run("def run(i):\n    return {'n': len(i['x'])}\n", {"x": [1, 2]}) == {"ok": True,
                                                                                         "result": {"n": 2}}


def test_routes_need_a_sign_in_and_the_console_needs_staff():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    for method, path in (("get", "/api/me/skills"), ("post", "/api/me/skills/draft"),
                         ("post", "/api/me/skills/sk_x/yes"), ("get", "/admin/cc/skills"),
                         ("post", "/admin/cc/skills/st_x")):
        resp = getattr(client, method)(path, **({"json": {}} if method == "post" else {}))
        assert resp.status_code in (401, 403, 422), (path, resp.status_code)


def test_the_brain_can_pick_the_skill_keys_in_a_phase1_build():
    from app.services import chat_actions

    keys = chat_actions.keys_for(["phase1_only"])
    assert {"skill_make", "kit_make", "my_skills"} <= keys
    assert chat_actions.resolve({"key": "skill_make"}, True, keys)["route"] == "/skills"


def test_the_chat_turns_the_brains_skill_pick_into_one_preview_button(tmp_path, monkeypatch):
    from types import SimpleNamespace

    from app.api.routes import in_app_assistant, in_app_deal

    container = SimpleNamespace(settings=SimpleNamespace(database_path=str(tmp_path / "c.db")))
    service = SimpleNamespace(any_model=True, write_text=lambda prompt, max_tokens=0: json.dumps(TOMATO))
    payload = SimpleNamespace(history=[])
    plain = {"reply": "ok", "app_action": {"key": "my_bills", "route": "/me/bills", "label": "x"}}
    assert in_app_assistant._with_skill(None, container, service, plain, "bills", "te", payload) is plain
    picked = {"reply": "ok", "app_action": {"key": "skill_make", "route": "/skills", "label": "x"}}

    def anonymous(request):
        raise RuntimeError("401")

    monkeypatch.setattr(in_app_deal, "_authenticated_app_user", anonymous)
    assert in_app_assistant._with_skill(None, container, service, picked, "tomato", "te", payload) is picked
    monkeypatch.setattr(in_app_deal, "_authenticated_app_user", lambda request: ME)
    out = in_app_assistant._with_skill(None, container, service, picked, "టమాటా తగ్గితే చెప్పు", "te", payload)
    assert out["app_action"]["route"].startswith("/skills/sk_") and "అవును / సరిచెయ్యి / కాదు" in out["reply"]
    assert "07:00" in out["reply"]
    refuse = SimpleNamespace(any_model=True, write_text=lambda prompt, max_tokens=0: json.dumps(
        {"type": "none", "reason_te": "డబ్బు కట్టడం skill చేయదు.", "page": "my_bills"}))
    out = in_app_assistant._with_skill(None, container, refuse, picked, "bill kattu", "te", payload)
    assert out["reply"] == "డబ్బు కట్టడం skill చేయదు." and out["app_action"]["key"] == "my_bills"


def test_a_reminder_the_brain_names_only_in_its_action_still_becomes_a_skill(tmp_path, monkeypatch):
    """Owner 2026-12-11: 'share market holidays ki reminder pettu, chupinchu' got action set_reminder / answer_reminder_status
    and no app_action -> nothing was made. The brain's own action name now leads to the skill maker / My skills."""
    from types import SimpleNamespace

    from app.api.routes import in_app_assistant, in_app_deal

    container = SimpleNamespace(settings=SimpleNamespace(database_path=str(tmp_path / "c.db")))
    service = SimpleNamespace(any_model=True, write_text=lambda prompt, max_tokens=0: json.dumps(TOMATO))
    payload = SimpleNamespace(history=[], capabilities=["app_actions", "phase1_only"])
    monkeypatch.setattr(in_app_deal, "_authenticated_app_user", lambda request: ME)
    out = in_app_assistant._with_skill(None, container, service, {"reply": "Reminder set!", "action": "set_reminder"},
                                       "share market holidays ki reminder pettu", "te", payload)
    assert out["app_action"]["route"].startswith("/skills/sk_") and "అవును / సరిచెయ్యి / కాదు" in out["reply"]
    assert "Reminder set!" not in out["reply"]
    shown = in_app_assistant._with_skill(None, container, service, {"reply": "ok", "action": "answer_reminder_status"},
                                         "reminder chupinchu", "te", payload)
    assert shown["app_action"]["key"] == "my_skills" and shown["app_action"]["route"] == "/skills"
    for name in ("explain_payment_alerts", "open_notification_settings", "answer_market_holidays", "schedule_delivery"):
        same = {"reply": "ok", "action": name}
        assert in_app_assistant._with_skill(None, container, service, same, "x", "te", payload) is same
    chosen = {"reply": "ok", "action": "set_reminder", "app_action": {"key": "my_bills", "route": "/me/bills"}}
    assert in_app_assistant._with_skill(None, container, service, chosen, "x", "te", payload) is chosen
    old_app = SimpleNamespace(history=[])
    plain = {"reply": "ok", "action": "set_reminder"}
    assert in_app_assistant._with_skill(None, container, service, plain, "x", "te", old_app) is plain
