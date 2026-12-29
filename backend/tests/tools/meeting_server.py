"""The REAL server (backend/server.py) for a whole AI team meeting in a browser, with a pretend voice company, speech reader and AI company.

    python meeting_server.py <folder> <port> facts|fresh

Used by tests/tools/meeting_walk.cjs (tests/test_meeting_whole_walk.py). The pretend companies stand at the last step before the network: all of
the app's own code runs as on the live server (keys, prices, money limits, the check of an answer, the kept files), and nothing can leave this
machine: a call to anybody else is refused and written down. What they were asked goes to <folder>/asked.jsonl, one JSON a line.

``facts`` = no report of today, one waiting proposal of the CEO and one about a shop. ``fresh`` = every report of today is there.
Started again with the same folder and port = the same database after a new version came up (its short memory is new, as on a real deploy).
"""
import json
import os
import re
import sqlite3
import subprocess
import sys
import threading
import time
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

BACKEND = Path(__file__).resolve().parents[2]
FOLDER, PORT, KIND = Path(sys.argv[1]).resolve(), int(sys.argv[2]), sys.argv[3]
KEY = "owner-key-of-the-walk"
os.environ.update(PODX_DATABASE_PATH=str(FOLDER / "walk.db"), ADMIN_SEED_KEY=KEY, ANTHROPIC_API_KEY="not-a-key", ELEVENLABS_API_KEY="not-a-key")
sys.path.insert(0, str(BACKEND))
os.chdir(FOLDER)

import httpx  # noqa: E402

IST = timezone(timedelta(hours=5, minutes=30))
REAL = datetime.now(IST)
# Between midnight and half past three no report may be asked for; a walk at that hour plays the same day at nine.
SHIFT = REAL.replace(hour=9, minute=0) - REAL if REAL.hour < 4 else timedelta(0)
TODAY = (REAL + SHIFT).date()
_write = threading.Lock()


def note(**what):
    with _write, open(FOLDER / "asked.jsonl", "a", encoding="utf-8") as out:
        out.write(json.dumps(what, ensure_ascii=False) + "\n")


# ------------------------------------------------------------------------------------------------ the voice company --
def mp3(seconds: float, tone: int) -> bytes:
    """A real MP3, so that the browser plays what it plays on the owner's phone."""
    kept = FOLDER / f"tone_{tone}_{int(seconds * 10)}.mp3"
    if not kept.exists():
        import imageio_ffmpeg

        subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-v", "error", "-y", "-f", "lavfi", "-i", f"sine=frequency={tone}:duration={seconds}",
                        "-ar", "44100", "-b:a", "64k", str(kept)], check=True)
    return kept.read_bytes()


def speak(request) -> httpx.Response:
    said, voice = json.loads(request.content), request.url.path.rsplit("/", 1)[-1]
    note(to="voice", voice=voice, model=said["model_id"], text=said["text"])
    time.sleep(0.15)
    return httpx.Response(200, content=mp3(min(1.8, 0.8 + len(said["text"]) // 60 * 0.2), 200 + 40 * (sum(map(ord, voice)) % 6)),
                          headers={"content-type": "audio/mpeg"})


def listen(request) -> httpx.Response:
    body = request.read()
    note(to="listen", bytes=len(body), webm=b"\x1a\x45\xdf\xa3" in body, model="scribe_v2" if b"scribe_v2" in body else "?")
    time.sleep(0.3)
    return httpx.Response(200, json={"text": "ఎందుకు పెరిగింది?", "language_code": "tel"})


# --------------------------------------------------------------------------------------------------- the AI company --
def answer_of(prompt: str) -> dict:
    """What a well behaved model would write: it reads the facts it was given and answers from them, never from outside."""
    if "HIS QUESTION:" in prompt:
        facts, question = prompt.split("FACTS:\n", 1)[1].split("SAID IN THIS MEETING", 1)[0], prompt.rsplit("HIS QUESTION:", 1)[1].strip()
        shop = re.search(r"SHOP_[A-Z]+", question)
        if shop:
            known = [line[2:] for line in facts.splitlines() if line.startswith(f"- {shop[0]}")]
            return {"seat": "shops", "lines": known[-2:], "chart": "", "missing": "" if known else "no_data"}
        if "పెరిగింది" in question or "ఖర్చు" in question:
            total = re.search(r"AI ఖర్చు: నిన్న (₹[\d,.]+\d), మొన్న (₹[\d,.]+\d)", facts)
            voice = re.search(r"AI మాట ఖర్చు \(అంచనా\): నిన్న (₹[\d,.]+\d), (\d+) సార్లు.*?మొన్న (₹[\d,.]+\d), (\d+) సార్లు", facts)
            return {"seat": "cfo", "chart": "ai_cost", "missing": "", "lines": [
                f"మొన్న {total[2]}, నిన్న {total[1]}. వాయిస్ ఖర్చు {voice[3]} నుంచి {voice[1]} అయింది.",
                f"నిన్న {voice[2]} సార్లు చదివించాం, మొన్న {voice[4]} సార్లు. దాచుకుంటే తగ్గుతుంది. లాభం ₹98,765 వస్తుంది."]}  # the last is made up
        return {"seat": "ceo", "lines": [], "chart": "", "missing": "not_counted"}
    if "THE OWNER SAID:" in prompt:
        return {"text": "నమస్తే. రేపు ఉదయం ఒకసారి మాట్లాడదామా?", "picture": ""}
    facts, abouts = prompt.split("FACTS:\n", 1)[1].split("A PROPOSAL MAY BE ABOUT", 1)
    lines = [line[2:] for line in facts.strip().splitlines() if line.startswith("- ")][:2]
    code = re.search(r"^(T[a-z]{2}) \| .* \| (\w+)", abouts, re.M)
    return {"lines": lines, "proposals": [{"about": code[1], "kind": code[2], "what": "వాయిస్ ఖర్చు తగ్గించే పని ముందు చేద్దామా?",
                                           "why": "ఖర్చు పెరుగుతోంది.", "text": "ఒకసారి చదివింది దాచుకోవాలి."}] if code else []}


def think(request) -> httpx.Response:
    asked = json.loads(request.content)
    content = asked["messages"][0]["content"]
    prompt = content if isinstance(content, str) else "".join(b.get("text", "") for b in content)
    note(to="model", model=asked["model"], prompt=prompt)
    time.sleep(0.5)
    text = "```json\n" + json.dumps(answer_of(prompt), ensure_ascii=False) + "\n```"
    return httpx.Response(200, json={"content": [{"type": "text", "text": text}], "stop_reason": "end_turn",
                                     "usage": {"input_tokens": len(prompt) // 3, "output_tokens": len(text) // 2}})


def last_step(_transport, request) -> httpx.Response:
    host, path = request.url.host, request.url.path
    request.read()
    if request.method == "GET":  # the server's own watch over its services (ops_alerts.py, by its clock): no part of the meeting
        note(to="watch", host=host)
        if host != "api.elevenlabs.io":
            raise httpx.ConnectError("nobody else is reached from the walk", request=request)
        return httpx.Response(200, json={})
    made = (speak(request) if "/text-to-speech/" in path else listen(request)) if host == "api.elevenlabs.io" else think(request) if host == \
        "api.anthropic.com" else None
    if made is None:
        note(to="outside", host=host)
        raise httpx.ConnectError("nobody else is reached from the walk", request=request)
    return made


async def nobody(_transport, request):
    note(to="outside", host=request.url.host)
    raise httpx.ConnectError("nobody else is reached from the walk", request=request)


httpx.HTTPTransport.handle_request = last_step
httpx.AsyncHTTPTransport.handle_async_request = nobody


# ------------------------------------------------------------------------------------------------ a believable company --
def seed(container) -> None:
    from app.api.routes.platform import platform
    from app.services import ai_usage_meter, company_agents
    from app.services.page_feedback import PageFeedback
    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_store import PosStore
    from app.services.shop_retention import shop_retention
    from app.services.usage_report import usage_report

    db = container.settings.database_path
    platform(container), PosFrontDesk(PosStore(db), None), shop_retention(container), usage_report(container), ai_usage_meter.report(db, days=1)
    PageFeedback(db)._connect().close(), company_agents._connect(db).close()
    now = datetime.now(IST) + SHIFT
    iso = lambda hours: (now - timedelta(hours=hours)).astimezone(timezone.utc).isoformat()  # noqa: E731
    day = lambda back: (TODAY - timedelta(days=back)).isoformat()  # noqa: E731
    with sqlite3.connect(db, timeout=20) as conn:
        def put(table, **row):
            must = {r[1]: 0 if "INT" in r[2] or "REAL" in r[2] else "" for r in conn.execute(f"PRAGMA table_info({table})") if r[3] and r[4] is None}
            row = {**must, **row}
            conn.execute(f"INSERT INTO {table}({','.join(row)}) VALUES({','.join('?' * len(row))})", tuple(row.values()))

        shops = {}
        for name, place, worked in (("శ్రీ లక్ష్మి టిఫిన్స్", "గుడివాడ", (1, 2, 3, 4, 5, 6)), ("లక్ష్మి చికెన్ సెంటర్", "ఉయ్యూరు", (9, 10, 12)),
                                    ("Sai Kirana Stores", "ఉయ్యూరు", (1, 3, 5)), ("మురళి మెడికల్", "గుడివాడ", ())):
            shops[name] = sid = "b" + uuid.uuid4().hex[:10]
            put("pos_businesses", id=sid, owner_user_id="app-phone-9000000001", name=name, address=place, state_code="37", registration_type="unregistered",
                template="restaurant", invoice_prefix="INV", created_at=iso(24 * 40), updated_at=iso(24 * 40))
            for back in worked:
                conn.execute("INSERT INTO shop_activity_days(business_id, day, bills) VALUES(?,?,4)", (sid, day(back)))
        tiffins = shops["శ్రీ లక్ష్మి టిఫిన్స్"]
        for back, many in ((6, 3), (5, 5), (4, 4), (3, 6), (2, 4), (1, 9)):
            for i in range(many):
                put("pos_desk_orders", id=uuid.uuid4().hex, business_id=tiffins, placed_at=iso(24 * back), updated_at=iso(24 * back),
                    customer_user=f"app-phone-90000001{i:02d}", customer_phone=f"90000001{i:02d}", stage="cancelled" if back == 2 and i < 2 else "done",
                    client_txn_id=uuid.uuid4().hex)
        put("pos_desk_orders", id=uuid.uuid4().hex, business_id=shops["Sai Kirana Stores"], placed_at=iso(3), updated_at=iso(3), stage="placed",
            customer_user="app-phone-9000000177", customer_phone="9000000177", client_txn_id=uuid.uuid4().hex)
        # AI cost: yesterday far more voice than the day before
        for back, calls, letters, words in ((5, 15, 14000, 200000), (4, 18, 17000, 240000), (3, 16, 16000, 220000), (2, 20, 19000, 270000),
                                            (1, 41, 38000, 280000)):
            put("ai_usage_daily", day=day(back), feature="voice_out", provider="elevenlabs", model="eleven_v4_turbo", calls=calls, chars=letters)
            put("ai_usage_daily", day=day(back), feature="chat", provider="anthropic", model="claude-haiku-5-5", calls=90, output_tokens=words)
        for back, people in ((6, 5), (5, 7), (4, 6), (3, 9), (2, 8), (1, 12)):
            for i in range(people):
                put("usage_days", day=day(back), user_id=f"app-phone-90000002{i:02d}", side="own", area="chat", uses=3)
        for i in range(6):
            conn.execute("INSERT INTO pf_events(event, at, category, location, detail_json) VALUES('search',?,'food','Gudivada',?)",
                         (iso(30 + i), json.dumps({"subject": "home tiffin", "results": 2, "local": 0})))
        for i in range(2):
            put("page_feedback", user_id=f"app-phone-90000003{i:02d}", page="/me/bills", understood=0, created_at=iso(28), updated_at=iso(28))

        def proposal(role, kind, what, text, hours, view, business=""):
            pid = uuid.uuid4().hex[:12]
            put("company_proposals", id=pid, night=day(0), role=role, kind=kind, skey=pid, about=pid, what=what, why="ఖర్చు పెరిగింది", text=text, facts="",
                view=view, business_id=business, state="waiting", at=iso(hours))

        proposal("ceo", "fix", "వాయిస్ ఖర్చు తగ్గించే పని ఈ వారం ముందు చేద్దామా?", "ఒకసారి చదివిన మాట దాచుకోవాలి.", 4, "aicredits")
        proposal("sellers", "call_shop", "{shop:" + shops["లక్ష్మి చికెన్ సెంటర్"] + "} కి ఈ రోజు ఫోన్ చేద్దామా?",
                 "నమస్తే, మీ షాపులో బిల్లు వేయడంలో ఏమైనా ఇబ్బంది ఉందా?", 5, "shopretention", shops["లక్ష్మి చికెన్ సెంటర్"])
        if KIND == "fresh":
            lines = {"cfo": ["నిన్న AI ఖర్చు ఎక్కువైంది. వాయిస్ ఎక్కువ సార్లు చదివించాం.", "ఈ నెల మన బిల్లులు ఇంకా 2 రావాలి."],
                     "sellers": ["{shop:" + shops["లక్ష్మి చికెన్ సెంటర్"] + "} 9 రోజులుగా పని చేయలేదు.", "కొత్తగా చేరిన షాపులు లేవు."],
                     "marketing": ["ఇంటి టిఫిన్ 6 సార్లు అడిగారు, దగ్గర్లో అమ్మేవాళ్లు లేరు."], "social": ["వారం పోస్టులు సిద్ధం."],
                     "audit": ["బిల్లుల పేజీ 2 మందికి అర్థం కాలేదు."], "care": ["ఒక ఆర్డర్ 3 గంటలుగా షాపు చూడలేదు."],
                     "ceo": ["షాపులు పెరుగుతున్నాయి, ఖర్చు కూడా పెరుగుతోంది."]}
            conn.execute("INSERT INTO company_nights(night, state, started_at) VALUES(?, 'done', ?)", (day(0), iso(5)))
            for role, said in lines.items():
                conn.execute("INSERT INTO company_reports(night, role, state, lines, at) VALUES(?,?,'ok',?,?)",
                             (day(0), role, json.dumps(said, ensure_ascii=False), iso(5)))


if SHIFT:
    class Clock(datetime):
        @classmethod
        def now(cls, tz=None):
            return datetime.now(tz) + SHIFT

    from app.services import company_agents as _agents, company_meeting as _meeting

    _agents.datetime = _meeting.datetime = Clock

import uvicorn  # noqa: E402

fresh_folder = not (FOLDER / "walk.db").exists()
import server  # noqa: E402

if fresh_folder:
    seed(server.container)
uvicorn.run(server.app, host="127.0.0.1", port=PORT, log_level="warning")
