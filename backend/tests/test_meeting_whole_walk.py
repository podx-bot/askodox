"""The whole AI team meeting as the owner walks it: the real server (tools/meeting_server.py: believable shops, orders and costs, pretend voice
company, speech reader and AI company) and a real Chromium (tools/meeting_walk.cjs), at 360 and 1200 px. Skipped where there is no browser.
Pictures of every step: ASKODOX_MEETING_SHOTS=<folder>."""
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

from app.api.routes import admin_meeting_page as page
from app.services import company_meeting, elevenlabs_tts

TOOLS = Path(__file__).parent / "tools"
WALKS = ("phone", "wide", "reports", "limit", "restart", "ended")
VOICES = {person["voice"] or elevenlabs_tts.APP_VOICE for person in company_meeting.PEOPLE}


@pytest.fixture(scope="module")
def walked(tmp_path_factory):
    node = shutil.which("node")
    if not node:
        pytest.skip("no node here")
    shots = os.environ.get("ASKODOX_MEETING_SHOTS", "")
    if shots:
        Path(shots).mkdir(parents=True, exist_ok=True)
    env = {**os.environ, "NODE_PATH": os.environ.get("NODE_PATH") or str(Path(node).resolve().parent.parent / "lib" / "node_modules")}
    folder = tmp_path_factory.mktemp("walk")
    got = subprocess.run([node, str(TOOLS / "meeting_walk.cjs"), str(folder), sys.executable, *([shots] if shots else [])],
                         capture_output=True, text=True, timeout=900, env=env)
    if got.returncode == 3:
        pytest.skip("no browser here")
    assert got.returncode == 0, got.stderr[-3000:]
    return json.loads((folder / "walk.json").read_text("utf-8"))


def of(walk, to):
    return [x for x in walk["asked"] if x["to"] == to]


@pytest.mark.parametrize("name", WALKS)
def test_nothing_breaks_on_the_way(walked, name):
    walk = walked[name]
    assert walk["errors"] == [], walk["errors"]
    assert walk["bad"] == {"limit": ["409 /admin/cc/company-meeting/voice", "409 /admin/cc/company-meeting/ask"]}.get(name, []), walk["bad"]
    assert not [x for found in walk["cut"].values() for x in found], walk["cut"]
    assert walk["waited"] <= 2  # there is always a line that says what is going on
    assert not of(walk, "outside")


@pytest.mark.parametrize("name", WALKS)
def test_no_shop_and_no_number_leaves_the_house(walked, name):
    sent = " ".join([x["text"] for x in of(walked[name], "voice")] + [x["prompt"] for x in of(walked[name], "model")])
    assert not re.search(r"లక్ష్మి|Lakshmi|Sai Kirana|మురళి|గుడివాడ|ఉయ్యూరు|\d{10}", sent)
    used = {x["voice"] for x in of(walked[name], "voice")}
    assert used <= VOICES and (name != "phone" or sent and used == VOICES and len(used) == 6)  # each speaks with his own voice; said once a day, kept


@pytest.mark.parametrize("name", ("phone", "wide"))
def test_the_owner_goes_through_the_whole_meeting(walked, name):
    walk = walked[name]
    assert "AI టీమ్ మీటింగ్" in walk["card"] and all(s["name"] in walk["before"] for s in page.SEATS) and "నిజమైన మనుషులు కాదు" in walk["before"]
    assert walk["first_voice_ms"] < 3000 and walk["answer_ms"] < 6000
    assert walk["lit"] == ["ceo", "cfo", "shops", "cfo", "shops", "marketing", "cfo", "marketing", "quality", "shops", "quality", "care", "ceo"]
    # why the cost went up: two days side by side, the picture, and never the sum the model made up
    assert "ఎందుకు పెరిగింది?" in walk["answer"] and "₹93" in walk["answer"] and "₹172" in walk["answer"] and "98,765" not in json.dumps(walk, ensure_ascii=False)
    assert walk["bars"] == 5 and walk["answer"].count("డేటా\nలేదు") == 2 and walk["basis"] == "అంచనా"
    # the microphone: his words are read and answered, and it is closed afterwards
    assert "ఎందుకు పెరిగింది?" in walk["heard"] and walk["tracks"] == 0 and len(of(walk, "listen")) == 1
    # two shops of one name: he taps one; the name is on his screen only
    assert walk["which"] == ["శ్రీ లక్ష్మి టిఫిన్స్, గుడివాడ", "లక్ష్మి చికెన్ సెంటర్, ఉయ్యూరు"]
    assert "శ్రీ లక్ష్మి టిఫిన్స్: గత 7 రోజుల్లో" in walk["shop"] and "చివరి పని నిన్న" in walk["shop"] and "చికెన్" not in walk["shop"]
    # the decision: said another way, then yes; he stays in the meeting and its page opens on his tap
    assert all(word in walk["decision"] for word in ("అవును", "సరిచెయ్యి", "కాదు")) and walk["in_sight"] == [True] * 3
    assert "మాట్లాడదామా?" in walk["changed"] and "మార్చాం" in walk["changed"] and "✓ అవును అన్నారు" in walk["yes"]
    assert walk["stays"] == "#meeting" and walk["opened"] == {"phone": "#aicredits", "wide": "#shopretention"}[name]
    assert "మీటింగ్ అయిపోయింది" in walk["end"] and re.search(r"సుమారు ₹\d", walk["cost"])


def test_todays_reports_come_beside_the_meeting(walked):
    walk = walked["reports"]
    assert "అవును" in walk["offer"] and "₹" in walk["offer"] and walk["still"] == "live"
    assert walk["after"]["reports"]["state"] == "fresh" and len(walk["after"]["lines"]) >= 7


def test_the_days_money_runs_out_in_the_middle(walked):
    walk = walked["limit"]
    assert "ఖర్చు హద్దు" in walk["why"] and "రాతలో" in walk["why"] and "రేపు మళ్ళీ అడగొచ్చు" in walk["question"]
    assert walk["kept"] == "ఎందుకు పెరిగింది?" and not of(walk, "model")  # what he wrote is not lost, and nothing was paid for it
    assert walk["lit"] == ["ceo", "cfo", "shops", "marketing", "quality", "care", "ceo"]


def test_a_new_version_of_the_server_in_the_middle(walked):
    walk = walked["restart"]
    assert "చెప్పింది కింద చదవండి" in walk["written"] and walk["on"] == "live" and walk["voice_back"]
    assert "₹172" in walk["answer"] and walk["remembers"] and re.search(r"సుమారు ₹\d", walk["cost"])


def test_ended_in_the_middle_is_quiet_at_once(walked):
    walk = walked["ended"]
    assert walk["quiet"] == [True, 0] and not of(walk, "listen") and "మీటింగ్ అయిపోయింది" in walk["end"]
