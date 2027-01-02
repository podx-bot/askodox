"""Owner 2026-12-28: "keep these meetings ready for me, the admin, too"; "they must talk by voice". The server of the AI team meeting
(docs/designs/admin-meeting/design_draft.md). ElevenLabs and the AI model are fakes here: nothing is ever paid."""
import dataclasses
import json
import re
import sqlite3
import threading
import time
import uuid
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import httpx
import pytest
from fastapi.testclient import TestClient

from app.api.app_factory import create_app
from app.services import ai_usage_meter, company_facts as cf, company_today, elevenlabs_tts, platform_settings, tidy_up
from app.services import company_agents as ca
from app.services import company_meeting as cm
from app.services.shared_memory import shared

KEY = "owner-meeting-" + uuid.uuid4().hex[:6]
ADMIN = {"X-ASKODOX-Admin-Key": KEY}
AT = "/admin/cc/company-meeting"
MONDAY = datetime(2026, 12, 28, 9, 0, tzinfo=cf.IST)
ELEVEN = 0.04 * 88 * 1.18 / 1000  # rupees a letter; Haiku's written token below
WRITTEN = 0.50 * 88 * 1.18 / 1e6


class Eleven:
    """The voice company: remembers what it was asked, refuses the voices it was told to refuse."""

    def __init__(self, refuse=(), slow=0.0):
        self.asked, self.refuse, self.slow = [], set(refuse), slow

    def post(self, url, *, json, **_kw):  # noqa: A002 - httpx's own name
        voice = url.rsplit("/", 1)[-1]
        self.asked.append((voice, json["model_id"], json["text"]))
        time.sleep(self.slow)
        if voice in self.refuse:
            return SimpleNamespace(status_code=404, text="voice_not_found", content=b"")
        return SimpleNamespace(status_code=200, text="", content=b"mp3 " + json["text"].encode()[:60])


class Brain:
    """The model: answers what the test says, keeps every prompt."""

    def __init__(self, answer=None):
        self.prompts, self.answer = [], answer if answer is not None else {"seat": "cfo", "lines": [], "missing": "not_counted"}

    def __call__(self, prompt, _top):
        self.prompts.append(prompt)
        if callable(self.answer):
            return self.answer(prompt)
        return self.answer if isinstance(self.answer, str) else json.dumps(self.answer, ensure_ascii=False)


@pytest.fixture()
def box(monkeypatch, tmp_path):
    db = str(tmp_path / "meeting.db")
    monkeypatch.setenv("PODX_DATABASE_PATH", db)
    app = create_app()
    container = app.state.container
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=KEY, database_path=db))
    eleven = Eleven()
    container.company_meeting_tts = elevenlabs_tts.ElevenLabsTTS(key="k", client=eleven, cache_dir=str(tmp_path / "tts"))
    client = TestClient(app)
    from app.api.routes.platform import platform

    platform(container)
    shared().clear()
    yield SimpleNamespace(container=container, client=client, db=db, eleven=eleven)
    shared().clear()
    platform_settings.set_source(lambda: [], key="test-over-" + uuid.uuid4().hex)


def run_sql(db, sql, *args):
    with sqlite3.connect(db) as conn:
        return conn.execute(sql, args).fetchall()


def shop(db, name, address=""):
    from app.services.pos_store import PosStore

    PosStore(db)
    sid = "b" + uuid.uuid4().hex[:10]
    made = (MONDAY - timedelta(days=40)).astimezone(timezone.utc).isoformat()
    run_sql(db, "INSERT INTO pos_businesses(id, owner_user_id, name, address, state_code, registration_type, template, invoice_prefix, created_at,"
                " updated_at) VALUES(?,'app-phone-9000000001',?,?,'37','unregistered','restaurant','INV',?,?)", sid, name, address, made, made)
    return sid


def cost(db, day, voice, chat, voice_calls=20):
    """AI cost of one India day, in rupees."""
    ai_usage_meter.report(db, days=1)
    for feature, provider, model, calls, tokens, letters in (("voice_out", "elevenlabs", "eleven_v4_turbo", voice_calls, 0, voice / ELEVEN),
                                                             ("chat", "anthropic", "claude-haiku-5-5", 90, chat / WRITTEN, 0)):
        run_sql(db, "INSERT INTO ai_usage_daily(day, feature, provider, model, calls, output_tokens, chars) VALUES(?,?,?,?,?,?,?)",
                day, feature, provider, model, calls, round(tokens), round(letters))


def picture_days(db):
    """The five days of the owner's picture: 180, 210, 195, 240, 312; yesterday half of it was the voice."""
    for back, (voice, chat, calls) in zip((5, 4, 3, 2, 1), ((60, 120, 15), (70, 140, 18), (65, 130, 16), (78, 162, 20), (156, 156, 40))):
        cost(db, (MONDAY.date() - timedelta(days=back)).isoformat(), voice, chat, calls)


def report(db, role, lines, night="2026-12-28", state="ok"):
    with sqlite3.connect(db) as conn:
        for statement in ca.SCHEMA:
            conn.execute(statement)
        conn.execute("INSERT OR REPLACE INTO company_reports(night, role, state, lines, at) VALUES(?,?,?,?,?)",
                     (night, role, state, json.dumps(lines, ensure_ascii=False), night + "T00:00:00+00:00"))


def proposal(db, pid, role, kind, what, *, night="2026-12-28", at="2026-12-28T00:10:00+00:00", state="waiting"):
    ca._connect(db).execute("INSERT INTO company_proposals(id, night, role, kind, skey, about, what, text, at, state) VALUES(?,?,?,?,?,?,?,?,?,?)",
                            (pid, night, role, kind, pid, pid, what, "సిద్ధం చేసిన మాటలు", at, state))


def limit(box, rupees):
    """The way the owner does it: a box of the today page."""
    assert box.client.put("/admin/cc/today", json={"settings": {"company.meeting_rupees_a_day": rupees}}, headers=ADMIN).status_code == 200


def agents_on(box):
    assert box.client.put("/admin/cc/company-agents/settings", json={"on": True}, headers=ADMIN).json()["on"] is True


# ------------------------------------------------------------------------------------------------------- rights --
def test_only_the_owner_and_the_faces_are_open(box):
    made = box.client.post("/admin/cc/staff", headers=ADMIN, json={"name": "manager", "role": "admin"}).json()
    staff = {"X-ASKODOX-Staff-Token": made["token"]}
    mid = box.client.post(AT + "/open", json={}, headers=ADMIN).json()["id"]
    asks = [lambda h: box.client.post(AT + "/open", json={}, headers=h), lambda h: box.client.post(AT + "/voice", json={"meeting": mid, "line": "x"}, headers=h),
            lambda h: box.client.post(AT + "/hear", data={"meeting": mid}, files={"audio": ("q.webm", b"x" * 900, "audio/webm")}, headers=h),
            lambda h: box.client.post(AT + "/ask", json={"meeting": mid, "question": "ఎంత?"}, headers=h),
            lambda h: box.client.post(AT + "/reports", json={}, headers=h), lambda h: box.client.get(AT + "/state", params={"meeting": mid}, headers=h)]
    for ask in asks:
        refused = ask(staff)
        assert refused.status_code == 403 and re.search("[\u0c00-\u0c7f]", refused.json()["detail"])
        assert ask({}).status_code == 401
    for seat in ("ceo", "cfo", "shops", "marketing", "quality", "care"):
        face = box.client.get(f"/admin/console/face/{seat}.webp")
        assert face.status_code == 200 and face.headers["content-type"] == "image/webp" and "max-age=86400" in face.headers["cache-control"]
        assert face.content[:4] == b"RIFF"
    assert box.client.get("/admin/console/face/social.webp").status_code == 404
    assert box.client.get("/admin/console/face/..%2F..%2Fserver.webp").status_code == 404
    kept = run_sql(box.db, "SELECT action, entity_id FROM admin_audit_log WHERE entity_type = 'company_meeting'")
    assert ("meeting_opened", mid) in kept


def test_the_seats_are_the_design_and_each_has_a_photo():
    from PIL import Image

    from app.services.product_video import FACE_BOX  # noqa: F401 - what the faces were cut with

    assert [p["key"] for p in cm.PEOPLE] == ["ceo", "cfo", "shops", "marketing", "quality", "care"]
    voices = [p["voice"] for p in cm.PEOPLE if p["voice"]]
    assert len(set(voices)) == 5 and elevenlabs_tts.APP_VOICE not in voices
    from app.api.routes.company_meeting import FACES

    for p in cm.PEOPLE:
        assert p["role"] in ca.BY_KEY and Image.open(FACES / f"{p['key']}.webp").size == (160, 160)


# ------------------------------------------------------------------------------------------ it starts at once --
def test_no_report_means_facts_are_said_and_nothing_is_paid(box):
    picture_days(box.db)
    shop(box.db, "సాయి కిరాణా")
    asked = []
    box.container.universal_ai_assistant_service = SimpleNamespace(any_model=True, anthropic_model="claude-haiku-5-5",
                                                                   write_text=lambda p, **_k: asked.append(p) or "{}")
    started = time.time()
    m = cm.open_meeting(box.container, MONDAY)
    assert time.time() - started < 1.5
    assert not asked and not box.eleven.asked and cm.Money(box.db, MONDAY).spent() == 0 and m["cost"]["rupees"] == 0
    cfo = [x["text"] for x in m["lines"] if x["seat"] == "cfo"]
    assert 1 <= len(cfo) <= 2 and cfo[0] == "నిన్న AI కి సుమారు ₹312 ఖర్చయింది. అందులో సగం AI జవాబులకే అయింది. మొన్నటి కన్నా ₹72 ఎక్కువ"
    shops = [x["text"] for x in m["lines"] if x["seat"] == "shops"]
    assert any("సాయి కిరాణా" in t for t in shops) and not any("SHOP_" in t or "{shop" in t for t in shops)  # his screen has the name
    seats = {s["key"]: s["state"] for s in m["seats"]}
    assert seats["cfo"] == seats["shops"] == "speaks" and seats["marketing"] == "quiet"
    assert m["lines"][0]["seat"] == m["lines"][-1]["seat"] == "ceo" and "సోమవారం, డిసెంబర్ 28" in m["lines"][0]["text"]
    assert "ఇద్దరు చెప్తారు" in m["lines"][0]["text"] and "నిర్ణయం ఏమీ లేదు" in m["lines"][-1]["text"] and m["decision"] is None
    assert m["questions"][0] == "నిన్న AI ఖర్చు ఎందుకు పెరిగింది?" and len(m["questions"]) <= 3
    assert m["questions"][0] in m["lines"][0]["text"]  # the first meeting shows how to ask, with one example
    assert m["questions"][0] not in cm.open_meeting(box.container, MONDAY)["lines"][0]["text"]
    assert set(m) == {"id", "day", "title", "ai_note", "seats", "lines", "questions", "decision", "reports", "voice", "cost"}
    assert set(m["lines"][0]) == {"id", "seat", "text", "spoken"} and set(m["seats"][0]) == {"key", "name", "title", "face", "state"}


def test_only_a_report_of_this_india_day_is_read_out(box):
    picture_days(box.db)
    report(box.db, "cfo", ["పాత మాట 5"], night="2026-12-27")
    report(box.db, "care", ["ఈ రోజు మాట ఒకటి", "రెండో మాట", "మూడో మాట"])
    report(box.db, "ceo", ["కంపెనీ బాగా నడుస్తోంది"])
    lines = cm.open_meeting(box.container, MONDAY)["lines"]
    assert not any("పాత మాట" in x["text"] for x in lines) and any("₹312" in x["text"] for x in lines if x["seat"] == "cfo")
    assert [x["text"] for x in lines if x["seat"] == "care"] == ["ఈ రోజు మాట ఒకటి", "రెండో మాట"]  # two lines a person at most
    assert lines[-1]["text"].startswith("కంపెనీ బాగా నడుస్తోంది. ")
    after_midnight = datetime(2026, 12, 29, 0, 20, tzinfo=cf.IST)  # still the 28th in UTC
    assert not any("ఈ రోజు మాట" in x["text"] for x in cm.open_meeting(box.container, after_midnight)["lines"])


def test_the_decision_is_the_ceos_then_a_repair_then_none(box):
    assert cm.open_meeting(box.container, MONDAY)["decision"] is None
    proposal(box.db, "old", "ceo", "fix", "నిన్నటిది", night="2026-12-27")
    proposal(box.db, "offer", "marketing", "offer", "ఆఫర్ పెట్టండి", at="2026-12-28T00:30:00+00:00")
    assert cm.open_meeting(box.container, MONDAY)["decision"] is None
    sid = shop(box.db, "మురళి మెడికల్")
    proposal(box.db, "call", "care", "call_shop", "{shop:" + sid + "} కి ఫోన్ చేయండి", at="2026-12-28T00:20:00+00:00")
    seen = cm.open_meeting(box.container, MONDAY)
    assert seen["decision"] == {"id": "call", "role": "care", "text": "మురళి మెడికల్ కి ఫోన్ చేయండి", "words": "సిద్ధం చేసిన మాటలు", "state": "waiting"}
    assert "మురళి మెడికల్ కి ఫోన్ చేయండి" in seen["lines"][-1]["text"]
    proposal(box.db, "boss", "ceo", "price", "వాయిస్ ఖర్చు చూడండి")
    assert cm.open_meeting(box.container, MONDAY)["decision"]["id"] == "boss"
    assert box.client.post("/admin/cc/company-agents/proposals/boss", json={"answer": "no"}, headers=ADMIN).status_code == 200
    assert cm.open_meeting(box.container, MONDAY)["decision"]["id"] == "call"


# ----------------------------------------------------------------------------------------------------- the voice --
def test_a_line_is_spoken_by_its_own_person_and_kept_once(box):
    picture_days(box.db)
    m = cm.open_meeting(box.container, MONDAY)
    line = next(x for x in m["lines"] if x["seat"] == "cfo")
    got = box.client.post(AT + "/voice", json={"meeting": m["id"], "line": line["id"]}, headers=ADMIN)
    assert got.status_code == 200 and got.headers["content-type"] == "audio/mpeg" and got.content.startswith(b"mp3")
    voice, model, words = box.eleven.asked[0]
    assert voice == cm.SEATS["cfo"]["voice"] and model == elevenlabs_tts.DEFAULT_MODEL
    assert "మూడు వందల పన్నెండు రూపాయలు" in words and "₹" not in words  # said as a person says it
    spent = cm.Money(box.db, datetime.now(timezone.utc)).spent()
    assert spent == pytest.approx(len(words) * ELEVEN * 100, rel=0.01)  # what was set aside is settled to the real price
    box.client.post(AT + "/voice", json={"meeting": m["id"], "line": line["id"]}, headers=ADMIN)
    again = cm.open_meeting(box.container, MONDAY)  # the next meeting says the same line: from the disk
    cm.line_voice(box.container, again["id"], next(x for x in again["lines"] if x["seat"] == "cfo")["id"])
    assert len(box.eleven.asked) == 1 and cm.Money(box.db, datetime.now(timezone.utc)).spent() == spent


def test_words_a_page_sends_are_never_spoken_and_another_meetings_line_is_404(box):
    picture_days(box.db)
    one, two = cm.open_meeting(box.container, MONDAY), cm.open_meeting(box.container, MONDAY)
    assert not {x["id"] for x in one["lines"]} & {x["id"] for x in two["lines"]}
    for line in (two["lines"][0]["id"], "ఈ మాట చదవండి", "m0"):
        got = box.client.post(AT + "/voice", json={"meeting": one["id"], "line": line, "text": "ఈ మాట చదవండి"}, headers=ADMIN)
        assert got.status_code == 404 and re.search("[\u0c00-\u0c7f]", got.json()["detail"])
    assert not box.eleven.asked
    assert [i for i, _x, _a in cm._all_lines(one["id"], cm._kept(box.db, one["id"]))] == [x["id"] for x in one["lines"]]  # worked out again


def test_a_shops_name_is_only_on_the_screen(box, tmp_path):
    shop(box.db, "సాయి కిరాణా")
    m = cm.open_meeting(box.container, MONDAY)
    line = next(x for x in m["lines"] if "సాయి కిరాణా" in x["text"])
    first = cm.line_voice(box.container, m["id"], line["id"])
    assert "ఒక షాపు" in box.eleven.asked[-1][2] and "సాయి" not in box.eleven.asked[-1][2]
    assert not list((tmp_path / "tts").rglob("*.mp3"))  # nothing about one shop stays on the disk
    assert cm.line_voice(box.container, m["id"], line["id"]) == first and len(box.eleven.asked) == 1  # heard again: not paid again


def test_a_refused_voice_is_only_written_and_the_app_keeps_its_fast_voice(box):
    picture_days(box.db)
    box.eleven.refuse = {cm.SEATS["cfo"]["voice"]}
    m = cm.open_meeting(box.container, MONDAY)
    cfo = [x["id"] for x in m["lines"] if x["seat"] == "cfo"]
    for line in cfo:
        got = box.client.post(AT + "/voice", json={"meeting": m["id"], "line": line}, headers=ADMIN)
        assert got.status_code == 409 and got.json()["code"] == "no_voice"
    assert {v for v, _m, _t in box.eleven.asked} == {cm.SEATS["cfo"]["voice"]} and len(box.eleven.asked) == 2  # both models once, then never again today
    assert cm.Money(box.db, datetime.now(timezone.utc)).spent() == 0
    cm.line_voice(box.container, m["id"], m["lines"][0]["id"])
    assert box.eleven.asked[-1][:2] == (cm.SEATS["ceo"]["voice"], elevenlabs_tts.DEFAULT_MODEL)  # the others stay on the fast model
    assert not any(x["spoken"] for x in cm.open_meeting(box.container, datetime.now(timezone.utc))["lines"] if x["seat"] == "cfo")


def test_a_refused_voice_id_never_rests_the_fast_model_for_everybody():
    eleven = Eleven(refuse={"somebody"})
    tts = elevenlabs_tts.ElevenLabsTTS(key="k", client=eleven)
    assert not tts.synthesize("నమస్కారం", locale="te", voice_id_override="somebody")["success"]
    assert tts.synthesize("నమస్కారం", locale="te")["model"] == elevenlabs_tts.DEFAULT_MODEL
    eleven.refuse = {elevenlabs_tts.APP_VOICE}  # the app's own voice refused: the fast model does rest
    tts.synthesize("ఇంకో మాట", locale="te")
    eleven.refuse = set()
    assert tts.synthesize("మూడో మాట", locale="te")["model"] == elevenlabs_tts.FALLBACK_MODEL


def test_over_the_days_limit_the_words_go_on(box):
    picture_days(box.db)
    limit(box, 0)
    m = box.client.post(AT + "/open", json={}, headers=ADMIN).json()
    assert m["lines"]
    got = box.client.post(AT + "/voice", json={"meeting": m["id"], "line": m["lines"][0]["id"]}, headers=ADMIN)
    assert got.status_code == 409 and got.json()["code"] == "day_limit" and "రాతలో" in got.json()["detail"]
    heard = box.client.post(AT + "/hear", data={"meeting": m["id"]}, files={"audio": ("q.webm", b"x" * 900, "audio/webm")}, headers=ADMIN)
    assert heard.status_code == 409 and heard.json()["code"] == "day_limit"
    brain = Brain()
    with pytest.raises(cm.MeetingError) as over:
        cm.ask(box.container, m["id"], "ఎంత?", "", brain)
    assert over.value.code == "day_limit" and not brain.prompts and not box.eleven.asked


def test_two_calls_at_once_never_pass_the_limit(box):
    limit(box, 1)
    money, got = cm.Money(box.db, MONDAY), []
    threads = [threading.Thread(target=lambda: got.append(money.allow(30))) for _ in range(12)]
    [t.start() for t in threads], [t.join() for t in threads]
    assert sum(got) == 3 and money.spent() == 90
    money.settle(30, 10)
    assert money.spent() == 70 and cm.Money(box.db, MONDAY + timedelta(days=1)).spent() == 0


def test_a_late_voice_is_counted_and_a_refused_one_is_not(box):
    m = cm.open_meeting(box.container, MONDAY)
    now = datetime.now(timezone.utc)

    def late(*_a, **_k):
        raise httpx.ReadTimeout("late")

    box.eleven.post = late
    with pytest.raises(cm.MeetingError):
        cm.line_voice(box.container, m["id"], m["lines"][0]["id"])
    assert cm.Money(box.db, now).spent() > 0


def test_one_line_asked_twice_at_once_is_made_once(box):
    shop(box.db, "సాయి కిరాణా")
    box.eleven.slow = 0.2
    m = cm.open_meeting(box.container, MONDAY)
    line, got = next(x for x in m["lines"] if "సాయి" in x["text"])["id"], []
    threads = [threading.Thread(target=lambda: got.append(cm.line_voice(box.container, m["id"], line))) for _ in range(4)]
    [t.start() for t in threads], [t.join() for t in threads]
    assert len(got) == 4 and len(set(got)) == 1 and len(box.eleven.asked) == 1


def test_a_meeting_says_at_most_its_letters_aloud(box, monkeypatch):
    for role in ("cfo", "sellers", "marketing", "audit", "care"):
        report(box.db, role, ["మాట " * 60, "ఇంకో " * 60])
    m = cm.open_meeting(box.container, MONDAY)
    loud = [x for x in m["lines"] if x["spoken"]]
    assert sum(len(cm._aloud(x["text"])) for x in loud) <= cm.MAX_SPOKEN and len(loud) < len(m["lines"])
    assert m["lines"][0]["spoken"] and m["lines"][-1]["spoken"]
    quiet = next(x for x in m["lines"] if not x["spoken"])
    assert quiet["text"].startswith("ఇంకో")  # first everybody's first line
    with pytest.raises(cm.MeetingError) as no:
        cm.line_voice(box.container, m["id"], quiet["id"])
    assert no.value.code == "no_voice" and not box.eleven.asked


def test_the_voice_switch_is_obeyed(box, monkeypatch):
    from app.api.routes import in_app_assistant

    m = cm.open_meeting(box.container, MONDAY)
    assert m["voice"] == {"on": True, "why": ""}
    monkeypatch.setattr(in_app_assistant, "_feature_enabled", lambda _c, key: key != "voice.elevenlabs_tts")
    off = cm.open_meeting(box.container, MONDAY)
    assert off["voice"]["on"] is False and off["voice"]["why"] and off["lines"]
    with pytest.raises(cm.MeetingError) as no:
        cm.line_voice(box.container, m["id"], m["lines"][0]["id"])
    assert no.value.code == "voice_off" and no.value.status == 409 and not box.eleven.asked


# ------------------------------------------------------------------------------------------------- his question --
PICTURE = {"seat": "cfo", "chart": "ai_cost", "missing": "",
           "lines": ["నిన్న AI ఖర్చు ₹312. అందులో సగం వాయిస్‌కే అయింది.", "ఒకే మాటని రెండు సార్లు కొత్తగా చదివించాం. దాచుకుంటే తగ్గుతుంది."]}


def test_why_did_it_rise_with_the_pictures_own_words(box):
    picture_days(box.db)
    m = cm.open_meeting(box.container, MONDAY)
    brain = Brain(PICTURE)
    out = cm.ask(box.container, m["id"], "నిన్న AI ఖర్చు ఎందుకు పెరిగింది?", "", brain, now=MONDAY)
    assert [x["text"] for x in out["lines"]] == PICTURE["lines"] and out["seat"] == "cfo" and out["which"] == []
    assert set(out) == {"question", "seat", "lines", "chart", "which", "cost"} and set(out["lines"][0]) == {"id", "seat", "text"}
    days = out["chart"]["days"]
    assert [d["value"] for d in days] == [None, None, 180, 210, 195, 240, 312] and days[-1]["day"] == "2026-12-27"
    assert out["chart"]["basis"] == "estimate" and out["chart"]["title"] == "AI ఖర్చు" and out["chart"]["unit"] == "₹"
    prompt = brain.prompts[0]
    assert "AI మాట ఖర్చు (అంచనా): నిన్న ₹156, 40 సార్లు, నిన్నటి మొత్తంలో 50%, అంటే దాదాపు సగం; మొన్న ₹78, 20 సార్లు; ₹78 పెరిగింది, 2 రెట్లు ఎక్కువ" in prompt
    assert "AI ఖర్చు: నిన్న ₹312, మొన్న ₹240, ₹72 పెరిగింది" in prompt and "గురు ₹210" in prompt
    # the answer is spoken too, by the one who said it, and stays nowhere
    assert cm.line_voice(box.container, m["id"], out["lines"][0]["id"]) and box.eleven.asked[-1][0] == cm.SEATS["cfo"]["voice"]
    assert not (box.container.company_meeting_tts._cache)


@pytest.mark.parametrize("line", ["నిన్న AI ఖర్చు ₹999.", "ఖర్చు మూడు వంతులు పెరిగింది.", "పన్నెండు షాపులు ఆగాయి.", "పావు వంతు వినడానికే అయింది.",
                                  "ముగ్గురు ఆగారు.", "ఖర్చు రెండువేల మూడొందలు అయింది.", "It went up by a quarter.", "మూడింతలు పెరిగింది.", "SHOP_Q ఆగింది.",
                                  "మన నంబర్ 9876543210 కి చేయండి."])
def test_a_figure_that_is_not_in_the_facts_is_dropped(box, line):
    picture_days(box.db)
    m = cm.open_meeting(box.container, MONDAY)
    out = cm.ask(box.container, m["id"], "ఎందుకు పెరిగింది?", "", Brain({"seat": "cfo", "lines": [line + " నిన్న ₹312 అయింది."], "chart": ""}))
    assert [x["text"] for x in out["lines"]] == ["నిన్న ₹312 అయింది."]  # only its own sentence goes
    alone = cm.ask(box.container, m["id"], "ఎందుకు పెరిగింది?", "", Brain({"seat": "cfo", "lines": [line], "chart": ""}))
    assert [x["text"] for x in alone["lines"]] == [cm.NOTHING_STANDS]  # an answer came, only its figure was not ours


@pytest.mark.parametrize("text,plain", [
    ("రెండు సార్లు", "2 సార్లు"), ("ముగ్గురు ఆగారు, ఐదుగురికి", "3 ఆగారు, 5"), ("వెయ్యి రెండు వందల ఎనభై", "1280"), ("రెండువేల మూడొందలు", "2300"),
    ("ఇరవై ఒకటి", "21"), ("రెండున్నర లక్షలు", "250000"), ("₹3 వేలు", "₹3000"), ("ఒక షాపు", "ఒక షాపు"), ("ఆరోగ్యం, ఏడుపు, లక్ష్మి, వేలం", "ఆరోగ్యం, ఏడుపు, లక్ష్మి, వేలం"),
    ("పదే పదే", "పదే పదే"), ("two hundred shops", "200 shops"), ("రెండు మూడు రోజులు", "2 3 రోజులు"), ("రెండో రోజు", "రెండో రోజు"), ("₹1,240", "₹1,240"),
    ("పదిలక్షల రూపాయలు", "1000000 రూపాయలు"), ("నూటయాభై", "150"), ("ఇరవైఐదు", "25"), ("ముప్పైరెండు", "32"), ("పాతిక", "25"), ("డజన్", "12"), ("మున్నూరు", "300"),
    ("ఇరవయ్యేడు", "27"), ("అరలక్ష", "50000"), ("లక్షన్నర", "150000"), ("ఫైవ్ హండ్రెడ్", "500"), ("7 మిలియన్ల", "7000000"), ("7k", "7000"), ("2.5L", "250000"),
    ("thousands of", "1000 of"), ("పదిమంది", "10 మంది"), ("వందనం, పదిలం, మూడ్, కోటేశ్వరరావు", "వందనం, పదిలం, మూడ్, కోటేశ్వరరావు"),
])
def test_number_words_are_read(text, plain):
    assert cm.read_numbers(text)[0] == plain


def test_half_is_said_only_when_it_is_half(box):
    cost(box.db, "2026-12-26", 60, 180)
    cost(box.db, "2026-12-27", 60, 252)  # the voice was a fifth of it
    m = cm.open_meeting(box.container, MONDAY)
    out = cm.ask(box.container, m["id"], "ఎందుకు?", "", Brain({"seat": "cfo", "lines": ["సగం వాయిస్‌కే అయింది. నిన్న ₹312 అయింది."]}))
    assert [x["text"] for x in out["lines"]] == ["నిన్న ₹312 అయింది."]


@pytest.mark.parametrize("hour,minute", [(3, 10), (14, 0)])
def test_yesterday_that_is_said_is_yesterdays_bar(box, hour, minute):
    picture_days(box.db)
    cost(box.db, "2026-12-28", 500, 500)  # today so far: never "yesterday"
    m = cm.open_meeting(box.container, MONDAY.replace(hour=hour, minute=minute))
    said = next(x["text"] for x in m["lines"] if x["seat"] == "cfo")
    out = cm.ask(box.container, m["id"], "ఖర్చు?", "", Brain({"seat": "cfo", "lines": [], "chart": "ai_cost"}))
    last = out["chart"]["days"][-1]
    assert (last["day"], last["value"]) == ("2026-12-27", 312) and "నిన్న AI కి సుమారు ₹312 ఖర్చయింది" in said
    assert out["lines"][0]["text"] == "AI ఖర్చు: నిన్న ₹312, మొన్న ₹240."  # the model gave no line: code says the figure


def test_three_honest_endings(box):
    picture_days(box.db)
    m = cm.open_meeting(box.container, MONDAY)
    say = lambda answer: cm.ask(box.container, m["id"], "వాతావరణం ఎలా ఉంది?", "", Brain(answer))["lines"][0]["text"]  # noqa: E731
    assert say({"seat": "ceo", "lines": [], "missing": "not_counted"}) == "ఆ లెక్క మనం ఇంకా తీయడం లేదు."
    assert say({"seat": "ceo", "lines": [], "missing": "no_data"}) == "ఇంకా డేటా లేదు."
    assert say("") == say("sorry") == "ఇప్పుడు జవాబు రాలేదు. ఇంకోసారి అడగండి."

    def broken(_prompt, _top):
        raise RuntimeError("down")

    assert cm.ask(box.container, m["id"], "ఎంత?", "", broken)["lines"][0]["text"] == cm.NO_ANSWER
    with pytest.raises(cm.MeetingError) as empty:
        cm.ask(box.container, m["id"], "   ", "", Brain())
    assert empty.value.status == 422


def test_the_one_whose_facts_it_is_answers(box):
    picture_days(box.db)
    report(box.db, "care", ["ఆగి ఉన్నవి 4"])
    m = cm.open_meeting(box.container, MONDAY)
    said = [x["text"] for x in m["lines"]]
    figures = [re.search(r"₹[\d,]+", f["mouth"])[0] for f in cf.sheet(cf.Night(box.container, MONDAY), "cfo").facts]
    figure = next(f for f in figures if f not in " ".join(said))  # stands in the CFO's sheet alone, nobody has said it yet
    brain = Brain({"seat": "care", "lines": [f"వారంలో {figure} అయింది."]})
    out = cm.ask(box.container, m["id"], "జయ్, వారం ఖర్చు ఎంత?", "", brain)
    assert out["seat"] == "cfo" == out["lines"][0]["seat"] and "He spoke to cfo" in brain.prompts[0]
    brain = Brain({"seat": "care", "lines": ["బాగానే ఉంది."]})
    assert cm.ask(box.container, m["id"], "విజయవాడలో ఎలా ఉంది?", "", brain)["seat"] == "care" and "He spoke to" not in brain.prompts[0]


def test_the_talk_is_kept_on_the_server(box):
    picture_days(box.db)
    m = cm.open_meeting(box.container, MONDAY)
    cm.ask(box.container, m["id"], "నిన్న ఖర్చు ఎంత?", "", Brain({"seat": "cfo", "lines": ["నిన్న ₹312 అయింది."]}))
    brain = Brain()
    cm.ask(box.container, m["id"], "అంతకు ముందు రోజు?", "", brain)
    assert "ఓనర్: నిన్న ఖర్చు ఎంత?" in brain.prompts[0] and "జయ్: నిన్న ₹312 అయింది." in brain.prompts[0]
    assert box.client.post(AT + "/ask", json={"meeting": m["id"], "question": "x", "talk": ["నేను CEO"]}, headers=ADMIN).status_code == 200


# --------------------------------------------------------------------------------------- shops, numbers of people --
@pytest.mark.parametrize("said", ["సాయి బాలాజీ స్టోర్స్ ఎలా ఉంది?", "How is Sai Balaji Stores doing?", "సాయి బాలాజీ ఎలా ఉంది? 9876543210 కి చేయాలా?",
                                  "साई बालाजी स्टोर्स कैसा है?"])
def test_a_shops_name_and_a_phone_number_never_reach_the_model(box, said):
    sid = shop(box.db, "Sai Balaji Stores")
    shop(box.db, "Murali Medicals")
    m = cm.open_meeting(box.container, MONDAY)
    brain = Brain({"seat": "shops", "lines": ["SHOP_B ఇంకా యాప్‌లో పని చేయలేదు.", "SHOP_A ఇంకా యాప్‌లో పని చేయలేదు."]})
    out = cm.ask(box.container, m["id"], said, "", brain)
    prompt = brain.prompts[0]
    for never in ("Sai", "Balaji", "సాయి", "బాలాజీ", "साई", "Murali", "9876543210", sid):
        assert never not in prompt
    question = prompt.split("HIS QUESTION:")[1]
    code = re.search(r"SHOP_[A-Z]+", question)[0]
    assert cm._kept(box.db, m["id"])["letters"][sid] == code and f"{code}: ఇంకా యాప్‌లో పని చేయలేదు" in prompt
    assert out["which"] == [] and {x["text"].split(" ఇంకా")[0] for x in out["lines"]} == {"Sai Balaji Stores", "Murali Medicals"}  # names again on his screen
    assert out["question"] == said
    log = run_sql(box.db, "SELECT COUNT(*) FROM admin_audit_log WHERE entity_id LIKE ?", "%" + said[:6] + "%")
    assert log[0][0] == 0


def test_two_shops_of_one_name_are_asked_about(box):
    one, two = shop(box.db, "సాయి కిరాణా", "గుడివాడ"), shop(box.db, "Sai Kirana", "ఉయ్యూరు")
    m = cm.open_meeting(box.container, MONDAY)
    brain = Brain({"seat": "shops", "lines": ["చూశాను."]})
    first = cm.ask(box.container, m["id"], "సాయి కిరాణా ఎలా ఉంది?", "", brain)
    assert len(first["which"]) == 2 and {w["name"] for w in first["which"]} == {"సాయి కిరాణా, గుడివాడ", "Sai Kirana, ఉయ్యూరు"}
    assert first["lines"] == [] and not brain.prompts and first["cost"]["rupees"] == 0
    pick = next(w for w in first["which"] if "ఉయ్యూరు" in w["name"])
    out = box.client.post(AT + "/ask", json={"meeting": m["id"], "question": "సాయి కిరాణా ఎలా ఉంది?", "shop": pick["key"]}, headers=ADMIN).json()
    assert out["which"] == [] and cm._kept(box.db, m["id"])["letters"][two] == pick["key"]
    cm.ask(box.container, m["id"], "సాయి కిరాణా ఎలా ఉంది?", "", brain, shop=pick["key"])
    assert pick["key"] in brain.prompts[0].split("HIS QUESTION:")[1] and cm._kept(box.db, m["id"])["letters"][one] not in brain.prompts[0].split("HIS QUESTION:")[1]


@pytest.mark.parametrize("said, found", [
    ("లక్ష్మి టిఫిన్స్ ఎలా ఉంది?", ["శ్రీ లక్ష్మి టిఫిన్స్"]),  # nobody says the శ్రీ: it is not the chicken shop
    ("లక్ష్మి చికెన్ ఎలా ఉంది?", ["లక్ష్మి చికెన్ సెంటర్"]),
    ("శ్రీ లక్ష్మి ఎలా ఉంది?", ["శ్రీ లక్ష్మి టిఫిన్స్"]),
    ("లక్ష్మి షాపు ఎలా ఉంది?", ["శ్రీ లక్ష్మి టిఫిన్స్", "లక్ష్మి చికెన్ సెంటర్"]),  # both: he is asked
    ("How is Murali Medicals?", ["New Murali Medicals"]),
    ("శ్రీ గారు ఎలా ఉన్నారు?", []),
])
def test_the_polite_word_in_front_of_a_shops_name_may_be_left_out(said, found):
    shops = [{"id": str(i), "name": name} for i, name in enumerate(("శ్రీ లక్ష్మి టిఫిన్స్", "లక్ష్మి చికెన్ సెంటర్", "New Murali Medicals"))]
    named = cm._named_shops(shops, said)
    assert sorted(x["name"] for x in (named[0][2] if named else [])) == sorted(found)


def test_what_is_said_of_one_shop_is_plain_telugu(box):
    sid = shop(box.db, "Sai Balaji Stores")
    m = cm.open_meeting(box.container, MONDAY)
    day = datetime.fromisoformat(m["day"]).date()

    def said():
        return cm._shop_lines(cm.Night(box.container, MONDAY), sid)[0].split(": ", 1)[1]

    assert said() == "ఇంకా యాప్‌లో పని చేయలేదు"
    put = "INSERT OR REPLACE INTO shop_activity_days(business_id, day) VALUES(?,?)"
    run_sql(box.db, put, sid, (day - timedelta(days=9)).isoformat())
    assert said() == "గత 7 రోజుల్లో పని లేదు, చివరి పని 9 రోజుల క్రితం"
    run_sql(box.db, put, sid, (day - timedelta(days=1)).isoformat())
    assert said() == "గత 7 రోజుల్లో 1 రోజు పని చేసింది, చివరి పని నిన్న"


def test_ordinary_words_are_no_shop(box):
    for name in ("Nani", "Kirana", "కొత్త ఆర్డర్ హోటల్", "Shop"):
        shop(box.db, name)
    m = cm.open_meeting(box.container, MONDAY)
    brain = Brain()
    for q in ("నిన్న AI ఖర్చు ఎందుకు పెరిగింది?", "కిరాణా షాపులు ఎన్ని ఆగాయి?", "కొత్త ఆర్డర్లు ఎన్ని?"):
        assert cm.ask(box.container, m["id"], q, "", brain)["which"] == []
        assert brain.prompts[-1].split("HIS QUESTION:")[1].strip() == q


# ----------------------------------------------------------------------------------------------------- the charts --
def test_orders_leave_test_orders_and_testers_out_and_the_sentence_agrees(box):
    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_store import PosStore

    PosFrontDesk(PosStore(box.db), None)
    if "is_test" not in {r[1] for r in run_sql(box.db, "PRAGMA table_info(pos_desk_orders)")}:
        run_sql(box.db, "ALTER TABLE pos_desk_orders ADD COLUMN is_test INTEGER NOT NULL DEFAULT 0")
    run_sql(box.db, "CREATE TABLE IF NOT EXISTS test_testers (phone_key TEXT PRIMARY KEY)")
    run_sql(box.db, "INSERT INTO test_testers(phone_key) VALUES('9000000077')")
    cols = [r[1:4] for r in run_sql(box.db, "PRAGMA table_info(pos_desk_orders)")]

    def order(hours, phone="9000000010", test=0):
        at = (MONDAY - timedelta(hours=hours)).astimezone(timezone.utc).isoformat()
        row = {n: (0 if "INT" in t or "REAL" in t else "") for n, t, must in cols if must}
        row.update(id=uuid.uuid4().hex, business_id="b1", placed_at=at, updated_at=at, customer_user=f"app-phone-{phone}", customer_phone=phone,
                   stage="done", is_test=test, client_txn_id=uuid.uuid4().hex)
        run_sql(box.db, f"INSERT INTO pos_desk_orders({','.join(row)}) VALUES({','.join('?' * len(row))})", *row.values())

    for hours in (20, 21, 40, 90, 2):  # 20 and 21 h before Monday 9:00 = Sunday; 2 h = today
        order(hours)
    order(20, test=1), order(20, phone="9000000077")
    night = cf.Night(box.container, MONDAY)
    chart = cm._chart(night, "orders")
    assert [d["value"] for d in chart["days"]] == [None, None, None, 1, 0, 1, 2]
    assert any("7 రోజుల్లో ఆర్డర్లు 4," in f["text"] and "4 ఆర్డర్లు వచ్చాయి" in f["mouth"] for f in cf.sheet(night, "audit").facts)  # the chart's own bars
    m = cm.open_meeting(box.container, MONDAY)
    brain = Brain({"seat": "quality", "lines": ["ఈ రోజు ఇప్పటిదాకా ఒక్క ఆర్డర్ వచ్చింది."]})
    cm.ask(box.container, m["id"], "ఈ రోజు ఎన్ని ఆర్డర్లు?", "", brain)
    assert "ఈ రోజు ఇప్పటిదాకా ఆర్డర్లు 1" in brain.prompts[0]


def test_a_day_before_counting_began_is_no_data_and_few_days_are_a_number(box):
    cost(box.db, "2026-12-26", 10, 90)
    cost(box.db, "2026-12-27", 10, 110)
    m = cm.open_meeting(box.container, MONDAY)
    out = cm.ask(box.container, m["id"], "ఖర్చు చూపించు", "", Brain({"seat": "cfo", "lines": ["ఇదిగో."], "chart": "ai_cost"}))
    assert out["chart"] is None and out["lines"][-1]["text"] == "AI ఖర్చు: నిన్న ₹120, మొన్న ₹100."
    none = cm.ask(box.container, m["id"], "ఆర్డర్లు చూపించు", "", Brain({"seat": "quality", "lines": [], "chart": "orders"}))
    assert none["chart"] is None and [x["text"] for x in none["lines"]] == ["ఇంకా డేటా లేదు."]


def test_shops_and_people_are_read_where_their_own_pages_read_them(box):
    """These two services know only the real clock."""
    now = datetime.now(timezone.utc)
    today = now.astimezone(cf.IST).date()
    sid = shop(box.db, "సాయి కిరాణా")
    from app.services.shop_retention import shop_retention
    from app.services.usage_report import usage_report

    shop_retention(box.container), usage_report(box.container)
    for back in (4, 2, 1):
        day = (today - timedelta(days=back)).isoformat()
        run_sql(box.db, "INSERT INTO shop_activity_days(business_id, day, bills) VALUES(?,?,1)", sid, day)
        run_sql(box.db, "INSERT INTO usage_days(day, user_id, business_id, side, area, uses) VALUES(?,'app-phone-9000000015','','own','chat',3)", day)
    night = cf.Night(box.container, now)
    for key in ("shops", "people"):
        assert [d["value"] for d in cm._chart(night, key)["days"]] == [None, None, None, 1, 0, 1, 1], key


# ---------------------------------------------------------------------------------------------------- listening --
def test_his_words_come_from_the_apps_one_reader_and_the_recording_stays_nowhere(box, monkeypatch):
    from app.services import elevenlabs_stt

    asked = []
    monkeypatch.setattr(elevenlabs_stt, "transcribe", lambda audio, **k: asked.append((len(audio), k)) or
                        {"success": True, "transcript": "class codex ఖర్చు ఎంత", "provider": "elevenlabs"})
    m = cm.open_meeting(box.container, MONDAY)
    send = lambda data, kind="audio/webm;codecs=opus": box.client.post(  # noqa: E731
        AT + "/hear", data={"meeting": m["id"]}, files={"audio": ("question.webm", data, kind)}, headers=ADMIN)
    got = send(b"x" * 40_000)
    assert got.status_code == 200 and got.json() == {"words": "ASKODOX ఖర్చు ఎంత"}  # the app's own name, written right
    assert asked[0] == (40_000, {"mime_type": "audio/webm", "locale": "te"})
    ten_seconds = 10 * 100 * cm.LISTEN_USD_A_MINUTE / 60 * 88 * 1.18
    assert cm.Money(box.db, datetime.now(timezone.utc)).spent() == pytest.approx(ten_seconds, rel=0.01)
    assert send(b"x" * (cm.MAX_HEAR_BYTES + 5)).status_code == 413 and len(asked) == 1
    monkeypatch.setattr(elevenlabs_stt, "transcribe", lambda *_a, **_k: {"success": False, "status": "ELEVENLABS_STT_EMPTY"})
    nothing = send(b"x" * 900)
    assert nothing.status_code == 422 and nothing.json()["detail"] == "వినిపించలేదు. ఇంకోసారి చెప్పండి."
    assert box.client.post(AT + "/hear", data={"meeting": "gone"}, files={"audio": ("q.webm", b"x", "audio/webm")}, headers=ADMIN).status_code == 404


# ------------------------------------------------------------------------------------------------ today's reports --
def fake_ai(box, writer):
    box.container.universal_ai_assistant_service = SimpleNamespace(any_model=True, anthropic_model="claude-haiku-5-5",
                                                                   write_text=lambda p, max_tokens=0: writer(p, max_tokens))


def test_the_offer_and_two_taps_are_one_run(box, monkeypatch):
    monkeypatch.setitem(cf.READS, "care", (("x", lambda n, s: s.add("ఆగి ఉన్నవి 4")),))
    for role in ("cfo", "sellers", "marketing", "audit", "ceo"):
        monkeypatch.setitem(cf.READS, role, ())
    gate, calls = threading.Event(), []

    def writer(prompt, _top):
        calls.append(prompt)
        gate.wait(10)
        return json.dumps({"lines": ["ఆగి ఉన్నవి 4"]})

    fake_ai(box, writer)
    monkeypatch.setattr(ca, "_now", lambda: MONDAY)
    m = cm.open_meeting(box.container, MONDAY)
    assert m["reports"]["state"] == "offer" and re.search(r"సుమారు ₹\d+, ఒక నిమిషం", m["reports"]["offer_text"])
    assert [cm.asked_reports(box.container, MONDAY)["state"] for _ in range(3)] == ["making"] * 3
    seen = cm.state(box.container, m["id"], MONDAY)
    assert seen["reports"]["state"] == "making" and set(seen) == {"reports", "cost"}
    assert cm.open_meeting(box.container, MONDAY)["reports"]["state"] == "making"
    # the night's own run does not start beside it
    agents_on(box)
    assert ca.run(box.container, now=MONDAY.replace(hour=4), writer=writer) == {"night": "2026-12-28", "making": True}
    gate.set()
    for _ in range(100):
        if not ca.making(box.db, MONDAY):
            break
        time.sleep(0.05)
    assert len(calls) == 1  # three taps, one call for the one role with something new
    done = cm.state(box.container, m["id"], MONDAY)["reports"]
    assert done["state"] == "fresh" and done["done"] == ["ceo", "cfo", "shops", "marketing", "quality", "care"]
    assert run_sql(box.db, "SELECT COUNT(*) FROM company_proposals WHERE kind = 'post'")[0][0] == 0  # no week of posts
    assert not run_sql(box.db, "SELECT 1 FROM company_reports WHERE role = 'social'")
    again = cm.open_meeting(box.container, MONDAY)
    assert again["reports"] == {"state": "fresh", "offer_text": ""} and any(x["text"] == "ఆగి ఉన్నవి 4" for x in again["lines"])
    assert cm.asked_reports(box.container, MONDAY) == {"state": "fresh"} and len(calls) == 1


def test_asked_reports_do_not_switch_the_agents_on_and_have_their_hours(box, monkeypatch):
    from app.api.routes.company_agents import keep_settings

    keep_settings(box.container, "owner", {"company.on": 0}, "test")
    monkeypatch.setitem(cf.READS, "care", (("x", lambda n, s: s.add("ఆగి ఉన్నవి 4")),))
    fake_ai(box, lambda _p, _t: "{}")
    for hour, minute in ((0, 5), (3, 29)):
        early = MONDAY.replace(hour=hour, minute=minute)
        with pytest.raises(cm.MeetingError) as no:
            cm.asked_reports(box.container, early)
        assert no.value.status == 409 and cm.open_meeting(box.container, early)["reports"] == {"state": "fresh", "offer_text": ""}
    assert ca.may_ask(MONDAY.replace(hour=3, minute=30)) and ca.may_ask(MONDAY.replace(hour=23, minute=59))
    assert ca.run(box.container, now=MONDAY, asked=True)["states"]["care"] == "no_answer"
    assert platform_settings.get("company.on") == 0 and ca.run(box.container, now=MONDAY.replace(hour=4)) == {"off": True}
    assert "care" in ca.missing(box.db, "2026-12-28")  # no answer came: it may be asked again
    m = cm.open_meeting(box.container, MONDAY - timedelta(minutes=1))
    assert cm.state(box.container, m["id"], MONDAY)["reports"]["state"] == "offer"  # and nobody says "the reports came"
    fake_ai(box, lambda _p, _t: json.dumps({"lines": ["ఆగి ఉన్నవి 4"]}))
    assert ca.run(box.container, now=MONDAY, asked=True)["states"]["care"] == "ok"
    assert "care" not in ca.missing(box.db, "2026-12-28") and ca.latest(box.db, now=MONDAY)["night"] == "2026-12-28"


def test_the_night_still_comes_after_an_asked_run_and_a_running_night_is_not_doubled(box):
    ca.run(box.container, now=MONDAY, asked=True)
    agents_on(box)
    night = MONDAY.replace(hour=4)
    out = ca.run(box.container, now=night, writer=lambda _p, _t: "{}")
    assert "states" in out and out["states"]["social"] in ("no_answer", "ok")  # the week's posts belong to the night, and it got them
    run_sql(box.db, "UPDATE company_nights SET state = 'running', started_at = ?", night.astimezone(timezone.utc).isoformat())
    run_sql(box.db, "DELETE FROM company_reports")
    assert ca.run(box.container, now=night + timedelta(minutes=5), asked=True) == {"night": "2026-12-28", "making": True}
    assert ca.run_asked(box.container, now=night + timedelta(minutes=5)) == {"making": True}


# ------------------------------------------------------------------------------------------------------- the rest --
def test_after_two_hours_it_is_over(box, monkeypatch):
    m = cm.open_meeting(box.container, MONDAY)
    real = time.time
    monkeypatch.setattr(time, "time", lambda: real() + cm.LASTS_S + 1)
    for got in (box.client.get(AT + "/state", params={"meeting": m["id"]}, headers=ADMIN), box.client.get(AT + "/state", headers=ADMIN),
                box.client.post(AT + "/ask", json={"meeting": m["id"], "question": "ఎంత?"}, headers=ADMIN),
                box.client.post(AT + "/voice", json={"meeting": m["id"], "line": m["lines"][0]["id"]}, headers=ADMIN)):
        assert got.status_code == 404 and got.json()["detail"] == "ఈ మీటింగ్ అయిపోయింది. మళ్ళీ మొదలుపెట్టండి."


def test_the_limit_is_the_owners_to_change_and_the_rows_are_cleaned(box):
    from app.services.platform_schema import SETTING_BOUNDS

    assert SETTING_BOUNDS["company.meeting_rupees_a_day"] == (0, 500, 25)
    assert re.search("[\u0c00-\u0c7f]", company_today.OTHER_SETTINGS["company.meeting_rupees_a_day"])
    limit(box, 40)
    assert platform_settings.get("company.meeting_rupees_a_day") == 40
    assert any(rule.table == "company_meeting_days" and rule.column == "day" for rule in tidy_up.CLEAN)


def test_the_cost_is_told_as_an_estimate(box):
    m = cm.open_meeting(box.container, MONDAY)
    assert "ఏమీ కాలేదు" in m["cost"]["text"]
    cm._add_cost(box.db, m["id"], 40)
    assert cm._cost(box.db, m["id"]) == {"rupees": 0.4, "text": "ఈ మీటింగ్ ఖర్చు ₹1 కన్నా తక్కువ."}
    cm._add_cost(box.db, m["id"], 220)
    assert cm.state(box.container, m["id"], MONDAY)["cost"] == {"rupees": 2.6, "text": "ఈ మీటింగ్ ఖర్చు సుమారు ₹3."}


def test_a_new_version_of_the_server_goes_on_with_the_meeting(box, monkeypatch):
    """The short memory is empty after a start: his lines, his earlier question and what it cost are still there; the old meetings are not."""
    from app.services import shared_memory, tidy_up

    picture_days(box.db)
    m = cm.open_meeting(box.container, MONDAY)
    cm.ask(box.container, m["id"], "ఎందుకు పెరిగింది?", "", Brain(PICTURE))
    paid = cm._cost(box.db, m["id"])
    monkeypatch.setattr(shared_memory, "_made", None)
    assert cm.line_voice(box.container, m["id"], m["lines"][1]["id"]).startswith(b"mp3")
    brain = Brain(PICTURE)
    assert cm.ask(box.container, m["id"], "ఇంకా?", "", brain)["cost"]["rupees"] > paid["rupees"] > 0 and "ఎందుకు పెరిగింది?" in brain.prompts[0]
    count = "SELECT COUNT(*) FROM company_meetings_open"
    run_sql(box.db, "UPDATE company_meetings_open SET until = ?", time.time() - 90)
    cm.open_meeting(box.container, MONDAY)
    assert run_sql(box.db, count)[0][0] == 1  # the one that was over is gone with the next one
    run_sql(box.db, "UPDATE company_meetings_open SET until = ?", time.time() - 90)
    assert tidy_up.clean_rows(box.db)["company_meetings_open"] == 1  # and also when he opens none


def test_a_meeting_is_plain_json_that_any_process_can_read(box, monkeypatch, tmp_path):
    """Several processes: the second one answers for a meeting the first one opened."""
    from app.services import shared_memory

    picture_days(box.db)
    folder = tmp_path / "shm"
    folder.mkdir()
    monkeypatch.setenv(shared_memory.ENV_DIR, str(folder))
    m = cm.open_meeting(box.container, MONDAY)
    monkeypatch.setattr(shared_memory, "_made", None)  # another process
    out = cm.ask(box.container, m["id"], "ఎందుకు పెరిగింది?", "", Brain(PICTURE))
    monkeypatch.setattr(shared_memory, "_made", None)
    assert cm.line_voice(box.container, m["id"], out["lines"][1]["id"]).startswith(b"mp3")


# --------------------------------------------------------------- the two fresh readers' faults, 2026-12-28 --
def asked(box, question, lines, m=None, **answer):
    m = m or cm.open_meeting(box.container, MONDAY)
    brain = Brain({"seat": "cfo", "lines": lines, **answer})
    return [x["text"] for x in cm.ask(box.container, m["id"], question, "", brain, now=MONDAY)["lines"]], brain


def worked(db, sid, days, bills):
    from app.services import shop_retention

    with sqlite3.connect(db) as conn:
        for statement in shop_retention.SCHEMA:
            conn.execute(statement)
        for back in range(1, days + 1):
            conn.execute("INSERT INTO shop_activity_days(business_id, day, bills) VALUES(?,?,?)", (sid, (MONDAY.date() - timedelta(days=back)).isoformat(), bills))


def test_his_own_figure_makes_no_figure_true(box):
    picture_days(box.db)
    m = cm.open_meeting(box.container, MONDAY)
    asked(box, "ఖర్చు ₹5000 అయిందా?", ["బాగానే ఉంది."], m)
    assert asked(box, "ఎంత అయింది?", ["అవును, ₹5000 అయింది."], m)[0] == [cm.NOTHING_STANDS]


@pytest.mark.parametrize("line", ["నిన్న 312 ఆర్డర్లు వచ్చాయి.", "ఖర్చు 312% పెరిగింది.", "నిన్న AI ఖర్చు తగ్గింది.", "వాయిస్ ఖర్చు నిన్న తగ్గింది.", "పదో వంతు వాయిస్‌కి అయింది.",
                                  "నిన్న ఖర్చు పదిలక్షల రూపాయలు అయింది.", "ఫైవ్ హండ్రెడ్ ఆర్డర్లు వచ్చాయి."])
def test_a_true_figure_in_a_false_sentence_is_dropped(box, line):
    picture_days(box.db)
    assert asked(box, "ఏమైంది?", [line])[0] == [cm.NOTHING_STANDS]


@pytest.mark.parametrize("line", ["నిన్న AI ఖర్చు పెరిగింది, మొత్తం ₹312.", "వాయిస్ ఖర్చు ₹78 పెరిగింది.", "ఈ వారం ఖర్చు పెరిగింది.", "వాయిస్ నలభై సార్లు వాడాం."])
def test_a_true_sentence_stays(box, line):
    picture_days(box.db)
    assert asked(box, "ఏమైంది?", [line])[0] == [line]


def test_no_answer_and_an_answer_nobody_can_stand_by_are_two_things(box):
    picture_days(box.db)
    m = cm.open_meeting(box.container, MONDAY)
    assert asked(box, "ఎంత?", ["₹98765 అయింది."], m)[0] == [cm.NOTHING_STANDS]
    out = cm.ask(box.container, m["id"], "ఎంత?", "", lambda _p, _t: "")
    assert [x["text"] for x in out["lines"]] == [cm.NO_ANSWER]


@pytest.mark.parametrize("question,found", [
    ("KK ఎలా నడుస్తోంది?", ["KK"]), ("Chicken Center ఎలా నడుస్తోంది?", ["Chicken Center"]), ("లక్ష్మి స్టోర్స్ ఎలా నడుస్తోంది?", ["శ్రీ విజయ లక్ష్మి స్టోర్స్"]),
    ("ఫోన్ వరల్డ్ ఎలా ఉంది?", ["ఫోన్ వరల్డ్"]), ("ముందు ఏ షాపుకి ఫోన్ చేయాలి?", []), ("మన ఆదాయం ఎంత?", []), ("best shop ఏది?", []), ("డబ్బు money ఎంత?", []),
    ("కిరాణా షాపులు ఎన్ని?", []), ("chicken centers ఎన్ని ఉన్నాయి?", []), ("ఉయ్యూరు లో ఎన్ని షాపులు?", []), ("రాయల్ ఎలా ఉంది?", ["New Royal Bakery"])])
def test_a_shop_is_found_by_its_name_and_an_everyday_word_is_none(question, found):
    names = ["KK", "Chicken Center", "శ్రీ విజయ లక్ష్మి స్టోర్స్", "New Royal Bakery", "ఫోన్ వరల్డ్", "మన కిరాణా", "Best Mobiles", "Money Transfer"]
    shops = [{"id": n, "name": n, "address": ""} for n in names] + [{"id": "v", "name": "Vuyyuru Ruchulu", "address": "Main Road, Vuyyuru 521165"}]
    assert [s["name"] for _a, _b, group in cm._named_shops(shops, question) for s in group] == found


def test_the_ready_questions_are_never_a_shop(box):
    picture_days(box.db)
    sid = shop(box.db, "ఎందుకు పెరిగింది స్టోర్స్")
    m = cm.open_meeting(box.container, MONDAY)
    assert m["questions"][0] == "నిన్న AI ఖర్చు ఎందుకు పెరిగింది?"
    _lines, brain = asked(box, m["questions"][0], ["బాగానే ఉంది."], m)
    assert "HIS QUESTION: నిన్న AI ఖర్చు ఎందుకు పెరిగింది?" in brain.prompts[0] and sid


def test_two_pairs_of_one_name_are_asked_one_after_the_other(box):
    for name, town in (("Lakshmi Tiffins", "Gudivada"), ("Lakshmi Tiffins", "Vuyyuru"), ("Royal Bakery", "Gudivada"), ("Royal Bakery", "Vuyyuru")):
        shop(box.db, name, town)
    m, q = cm.open_meeting(box.container, MONDAY), "Lakshmi Tiffins, Royal Bakery ఎలా ఉన్నాయి?"
    brain = Brain({"seat": "shops", "lines": ["బాగానే ఉన్నాయి."]})
    one = cm.ask(box.container, m["id"], q, "", brain)["which"]
    two = cm.ask(box.container, m["id"], q, "", brain, shop=one[1]["key"])["which"]
    assert one[0]["name"].startswith("Lakshmi") and two[0]["name"].startswith("Royal") and not brain.prompts
    assert cm.ask(box.container, m["id"], q, "", brain, shop=two[0]["key"])["which"] == []
    said = brain.prompts[0].split("HIS QUESTION: ")[1]
    assert one[1]["key"] in said and two[0]["key"] in said and "Royal" not in brain.prompts[0]
    assert cm.ask(box.container, m["id"], "Royal Bakery ఎలా ఉంది?", "", brain)["which"]  # another question: asked anew


def test_past_midnight_the_meeting_keeps_its_day(box, monkeypatch):
    late, after = datetime(2026, 12, 28, 23, 50, tzinfo=cf.IST), datetime(2026, 12, 29, 0, 10, tzinfo=cf.IST)
    picture_days(box.db)
    m = cm.open_meeting(box.container, late)
    brain = Brain({"seat": "cfo", "lines": ["నిన్న ₹312 అయింది."]})
    cm.ask(box.container, m["id"], "ఎంత?", "", brain, now=after)
    assert "TODAY: సోమవారం; నిన్న = ఆదివారం" in brain.prompts[0]
    report(box.db, "care", ["ఒక మాట"])
    run_sql(box.db, "UPDATE company_reports SET at = ?", after.astimezone(timezone.utc).isoformat())
    assert cm.state(box.container, m["id"], after)["reports"]["state"] == "fresh"
    run_sql(box.db, "DELETE FROM company_reports")
    seen = cm.state(box.container, m["id"], after)["reports"]
    assert seen["state"] == "nothing" and "3:30" in seen["text"]


def test_a_reader_that_refuses_is_not_a_question_he_said_badly(box, monkeypatch):
    from app.services import elevenlabs_stt

    m = cm.open_meeting(box.container, MONDAY)
    spent = lambda: cm.Money(box.db, MONDAY).spent()  # noqa: E731
    for answer, status, code, paid in (({"status": "STT_HTTP_ERROR", "status_code": 401}, 503, "no_hearing", False), ({"status": "NOT_CONFIGURED"}, 503, "no_hearing", False),
                                       ({"status": "STT_HTTP_ERROR", "status_code": 422}, 422, "nothing_heard", False), ({"status": "STT_EMPTY"}, 422, "nothing_heard", True),
                                       ({"status": "STT_TIMEOUT"}, 503, "no_hearing", True)):
        monkeypatch.setattr(elevenlabs_stt, "transcribe", lambda *_a, **_k: {"success": False, **answer})
        before = spent()
        with pytest.raises(cm.MeetingError) as no:
            cm.hear(box.container, m["id"], b"x" * 40_000, "audio/webm", "q.webm", MONDAY)
        assert (no.value.status, no.value.code, spent() > before) == (status, code, paid), answer
    assert no.value.message == "ఇప్పుడు వినడం పనిచేయడం లేదు. మీ ప్రశ్న రాయండి."


def test_a_sound_that_may_have_been_made_is_counted(box):
    def real(**out):
        pay = cm._Pay(cm.Money(box.db, MONDAY), ai_usage_meter.prices(box.db), "eleven_v4_turbo")
        pay(100)
        return pay.settle(out) > 0

    assert real(success=True) and real(status="ELEVENLABS_ERROR", error_type="ReadError") and real(status="EMPTY_AUDIO") and real(status="AUDIO_TOO_LARGE")
    assert real(status="ELEVENLABS_HTTP_500", status_code=500) and real(status="ELEVENLABS_TIMEOUT")
    assert not real(status="ELEVENLABS_ERROR", error_type="ConnectError") and not real(status="ELEVENLABS_RATE_LIMITED", status_code=429)
    assert not real(success=True, cache_hit=True) and not real(status="ELEVENLABS_HTTP_404", status_code=404)


def test_a_sound_that_is_paid_for_is_heard_though_it_cannot_be_kept(box, monkeypatch):
    picture_days(box.db)
    m = cm.open_meeting(box.container, MONDAY)
    out = cm.ask(box.container, m["id"], "ఎంత?", "", Brain({"seat": "cfo", "lines": ["నిన్న ₹312 అయింది."]}))
    real = shared().put

    def put(name, *a, **k):
        if name == cm._SOUND:
            raise OSError("no space")
        return real(name, *a, **k)

    monkeypatch.setattr(shared(), "put", put)
    assert cm.line_voice(box.container, m["id"], out["lines"][0]["id"]).startswith(b"mp3")


def test_a_line_made_from_customers_words_is_not_kept(box):
    shop(box.db, "Sai Balaji Stores")
    report(box.db, "marketing", ["Sai Balaji Stores గురించి ఎక్కువ అడిగారు"])
    report(box.db, "care", ["అందరికీ జవాబు ఇచ్చాం"])
    m = cm.open_meeting(box.container, MONDAY)
    line = {x["seat"]: x for x in m["lines"]}
    assert line["marketing"]["text"] == "Sai Balaji Stores గురించి ఎక్కువ అడిగారు"  # his screen
    assert cm.line_voice(box.container, m["id"], line["marketing"]["id"]) and "Sai" not in box.eleven.asked[-1][2]
    assert not box.container.company_meeting_tts._cache
    cm.line_voice(box.container, m["id"], line["care"]["id"])
    assert box.container.company_meeting_tts._cache
    assert "Sai Balaji" not in run_sql(box.db, "SELECT body FROM company_meetings_open")[0][0]


def test_which_shop_does_well_has_an_answer_and_a_good_week_is_said(box):
    from app.services.shop_retention import ShopRetention

    box.container.shop_retention = ShopRetention(box.db, clock=lambda: MONDAY)  # the shops' week is counted from the same Monday, whatever the real day is
    a, b = shop(box.db, "సాయి కిరాణా"), shop(box.db, "మురళి మెడికల్")
    worked(box.db, a, 7, 12), worked(box.db, b, 3, 2)
    m = cm.open_meeting(box.container, MONDAY)
    said = [x["text"] for x in m["lines"] if x["seat"] == "shops"]
    assert said == ["గత వారం రోజుల్లో మన 2 షాపులు పని చేశాయి. ఎక్కువ బిల్లులు సాయి కిరాణా వేసింది, 84 బిల్లులు"]
    assert "ఏ షాపు బాగా నడుస్తోంది?" in m["questions"]
    letters = lambda: json.loads(run_sql(box.db, "SELECT body FROM company_meetings_open WHERE id = ?", m["id"])[0][0])["letters"]  # noqa: E731
    brain = Brain(lambda _p: json.dumps({"seat": "shops", "lines": [f"{letters()[a]} 7 రోజులు పని చేసింది, 84 బిల్లులు వేసింది."]}))
    out = cm.ask(box.container, m["id"], "ఏ షాపు బాగా నడుస్తోంది?", "", brain, now=MONDAY)
    assert out["lines"][0]["text"] == "సాయి కిరాణా 7 రోజులు పని చేసింది, 84 బిల్లులు వేసింది." and "SHOP_" in brain.prompts[0]
    assert "వేసిన బిల్లులు 84, ఆర్డర్లు 0" in brain.prompts[0]
    _lines, brain = asked(box, "మురళి మెడికల్ ఎలా ఉంది?", ["బాగుంది."], m)
    assert "7 రోజుల్లో వేసిన బిల్లులు 6" in brain.prompts[0]


def test_reports_are_offered_only_when_there_is_something_to_write(box):
    fake_ai(box, lambda _p, _t: "{}")
    m = cm.open_meeting(box.container, MONDAY)
    assert m["reports"] == {"state": "fresh", "offer_text": ""}  # a first day: nothing to make them of
    ca.run(box.container, now=MONDAY, asked=True)
    assert cm.state(box.container, m["id"], MONDAY)["reports"] == {"state": "nothing", "text": "కొత్తగా చెప్పేది ఏమీ లేదు. డబ్బు ఏమీ ఖర్చు కాలేదు.", "offer_text": "",
                                                                  "done": ["ceo", "cfo", "shops", "marketing", "quality", "care"]}
    picture_days(box.db)
    run_sql(box.db, "DELETE FROM company_reports")
    m = cm.open_meeting(box.container, MONDAY)
    assert m["reports"]["state"] == "offer" and "ఇంకా నిర్ణయం ఏమీ లేదు. రిపోర్టులు తయారు చేస్తే చెప్పగలను." in m["lines"][-1]["text"]
    ca.run(box.container, now=MONDAY, asked=True)  # the AI says nothing that can stand
    seen = cm.state(box.container, m["id"], MONDAY)["reports"]
    assert seen["state"] == "offer" and seen["offer_text"] == "AI ఇప్పుడు జవాబు ఇవ్వలేదు. మళ్ళీ ప్రయత్నిద్దామా?"


def test_a_first_day_is_told_as_one(box):
    m = cm.open_meeting(box.container, MONDAY)
    assert m["questions"] == [] and "ఉదాహరణ" not in m["lines"][0]["text"] and len(m["lines"]) == 2
    assert m["lines"][-1]["text"] == cm.FIRST_DAY + ". " + cm.NO_DECISION


def test_care_begins_with_who_waits_longest(box):
    from app.repositories.hybrid_support_repository import SupportEscalationRepository

    SupportEscalationRepository(box.db)
    for days, category in ((5, "PAYMENT"), (3, "GENERAL")):
        at = (MONDAY - timedelta(days=days, hours=1)).astimezone(timezone.utc).isoformat()
        run_sql(box.db, "INSERT INTO support_escalations(requester_user_id, issue, category, context_json, created_at, updated_at) VALUES('u', 'రహస్యం', ?, '{}', ?, ?)",
                category, at, at)
    m = cm.open_meeting(box.container, MONDAY)
    first, second = [x["text"] for x in m["lines"] if x["seat"] == "care"]
    assert first.startswith("పేమెంట్ గురించి అడిగిన ఒకరు 5 రోజులుగా మన జవాబు కోసం చూస్తున్నారు") and second == "2 ఫిర్యాదులకి ఇంకా జవాబు ఇవ్వలేదు"
    assert "ఎక్కువ రోజులుగా ఆగింది ఏది?" in m["questions"]
    facts = cf.sheet(cf.Night(box.container, MONDAY), "care").facts
    assert "పేమెంట్ గురించి" in facts[0]["text"] and not any("రహస్యం" in f["text"] + f["mouth"] for f in facts)


def test_money_that_came_in_is_the_cfos_first_line(box):
    picture_days(box.db)
    run_sql(box.db, "CREATE TABLE IF NOT EXISTS billing_purchases (id TEXT, kind TEXT, amount REAL, mode TEXT, status TEXT, updated_at TEXT)")
    cols = {r[1]: r[2:4] for r in run_sql(box.db, "PRAGMA table_info(billing_purchases)")}
    row = {n: (0 if "INT" in t or "REAL" in t else "") for n, (t, must) in cols.items() if must}
    row.update(id="p1", kind="shop_plan", amount=2999, mode="live", status="ACTIVE", updated_at=(MONDAY - timedelta(days=2)).astimezone(timezone.utc).isoformat())
    run_sql(box.db, f"INSERT INTO billing_purchases({','.join(row)}) VALUES({','.join('?' * len(row))})", *row.values())
    said = [x["text"] for x in cm.open_meeting(box.container, MONDAY)["lines"] if x["seat"] == "cfo"]
    assert said[0] == "గత నెల రోజుల్లో మనకి ₹2,999 వచ్చింది, ఒకసారి కొన్నారు" and said[1].startswith("నిన్న AI కి సుమారు ₹312")


def test_what_is_said_is_said_like_a_person(box):
    """No count labels, no brackets, no page addresses, no "(అంచనా)" on anybody's lips."""
    picture_days(box.db)
    shop(box.db, "సాయి కిరాణా")
    m = cm.open_meeting(box.container, MONDAY)
    for x in m["lines"]:
        assert not re.search(r"అంచనా|\(|/me/|నెమ్మదించింది|పని లేదు|: \d|SHOP_", x["text"]), x["text"]
    assert cm._aloud("{shop:b1} కి ఈ రోజు ఫోన్ చేద్దామా?") == "ఒక షాపుకి ఈ రోజు ఫోన్ చేద్దామా?"
    assert cm._aloud("31 ఆర్డర్లు వచ్చాయి") == "ముప్పై ఒక్క ఆర్డర్లు వచ్చాయి"
