"""The AI team meeting's page (docs/designs/admin-meeting/design_draft.md V2): its rules, and the whole meeting in a real Chromium.

The browser part runs tests/tools/meeting_browser.cjs against a small stub server that answers as section 8.1 of the design says: no real
server, no model, no voice company. It is skipped where there is no node, no Playwright or no browser."""
import json
import re
import shutil
import subprocess
from pathlib import Path

import pytest

from app.api.routes import admin_console, admin_console_nav as nav
from app.api.routes import admin_meeting_page as page
from app.services import company_meeting

HERE = Path(__file__).resolve().parent
JS, WHOLE = page.script(), page.CSS + page.script()
ALL_SAID = ["ceo", "cfo", "shops", "marketing", "quality", "care", "ceo"]


# ---- the rules of the module
def test_the_module_is_two_strings_that_go_into_the_one_page():
    assert "<script" not in WHOLE and "</script" not in WHOLE and "</style" not in WHOLE and "__MT_" not in JS
    for left in ("__MEETING_CSS__", "__MEETING_JS__", "__MT_SEATS__"):
        assert left not in admin_console.PAGE
    assert admin_console.PAGE.count("function mtPage()") == 1 and admin_console.PAGE.count("async function meeting(){mtPage()}") == 1


def test_every_name_begins_with_mt_so_nothing_of_the_console_is_overwritten():
    names = re.findall(r"^(?:async )?function (\w+)|^const (\w+)", JS, re.M)
    assert len(names) > 50 and all((a or b).lower().startswith("mt") for a, b in names), names
    classes = set(re.findall(r"\.([a-zA-Z][\w-]*)", re.sub(r"\{[^{}]*\}", "{}", re.sub(r"/\*.*?\*/", "", page.CSS, flags=re.S))))
    console = {"bar", "muted", "gbtn", "card", "none", "last", "on", "quiet", "pick", "stop"}  # words of the console, or used inside an .mt box
    assert {c for c in classes if not c.startswith("mt")} <= console
    # what is called is there
    called = set(re.findall(r"\b(mt[A-Z]\w*)\(", JS))
    assert called - {a or b for a, b in names} == set()


def test_the_words_are_his_words():
    for word in ("అవును", "సరిచెయ్యి", "కాదు", "మీటింగ్ ముగించు", "🎤 నొక్కి అడగండి", "వింటున్నాం… అయిపోతే నొక్కండి", "వినిపించలేదు. ఇంకోసారి చెప్పండి.",
                 "చూస్తున్నాం…", "ఏ షాపు?", "కొనసాగించు", "ఈ రోజు నిర్ణయం ఏమీ లేదు.", "డేటా<br>లేదు", "AI టీమ్ మీటింగ్ · <em>మొదలుపెట్టండి</em>"):
        assert word in JS, word
    assert re.search(r"[A-Za-z] · [\u0C00-\u0C7F]", WHOLE) is None  # one mixed text, never two languages side by side


def test_the_six_faces_are_the_servers_six_people():
    assert [(s["key"], s["name"], s["title"]) for s in page.SEATS] == [(p["key"], p["name"], p["title"]) for p in company_meeting.PEOPLE]
    roles = dict(re.findall(r"(\w+):\"(\w+)\"", JS.split("MT_ROLE={", 1)[1].split("}", 1)[0]))
    for role, seat in company_meeting.SEAT_OF.items():
        assert roles.get(role, role) == seat


def test_the_microphone_and_the_sound_as_the_design_says():
    assert "audioBitsPerSecond:32000" in JS and "60000" in JS and "rec.mimeType" in JS and "R.long<500" in JS
    assert "BroadcastChannel(\"askodox_meeting\")" in JS and "visibilitychange" in JS and "l.text.length*60" in JS and "Math.max(2500," in JS
    headers = admin_console.admin_console().headers
    assert headers["permissions-policy"] == "camera=(), microphone=(self), geolocation=()"
    assert "media-src 'self' blob:" in headers["content-security-policy"] and "frame-ancestors 'none'" in headers["content-security-policy"]


def test_it_stands_in_the_menu_right_under_the_today_page():
    first = nav.NAV[0]["cats"][0]["items"]
    assert [i["id"] for i in first[:2]] == ["today", "meeting"] and first[1]["perm"] == "staff:manage"
    assert any("మీటింగ్" in g and "meeting" in g for g in nav.SEARCH_WORDS)
    # the word that finds the staff page still finds it
    assert next(g for g in nav.SEARCH_WORDS if any(x.startswith("టీమ్") or "టీమ్".startswith(x) for x in g))[0] == "staff"
    assert "can(\"staff:manage\")?mtCard()" in admin_console.PAGE


def test_one_way_to_answer_a_proposal_and_it_reads_what_the_server_sends():
    html = admin_console.PAGE
    assert html.count("company-agents/proposals/") == 1 and html.count("await agentAnswer(") == 2
    assert "r&&r.open||{}" in html and "r&&r.view" not in html


# ---- the meeting itself, in a browser
@pytest.fixture(scope="module")
def seen(tmp_path_factory):
    node = shutil.which("node")
    if not node:
        pytest.skip("no node here")
    here = tmp_path_factory.mktemp("meeting")
    answer = admin_console.admin_console()
    (here / "page.html").write_bytes(answer.body)
    (here / "headers.json").write_text(json.dumps(dict(answer.headers)))
    shutil.copytree(Path(page.__file__).resolve().parents[2] / "assets" / "meeting_faces", here / "faces")
    try:
        done = subprocess.run([node, str(HERE / "tools" / "meeting_browser.cjs"), str(here)], capture_output=True, text=True, timeout=400)
    except subprocess.TimeoutExpired:
        pytest.fail("the browser did not finish")
    if done.returncode == 3:
        pytest.skip("no browser here: " + done.stderr[-200:])
    assert done.returncode == 0, done.stderr[-1500:]
    return json.loads((here / "result.json").read_text("utf-8"))  # a file: what a process still has to print is lost when it exits


def test_nothing_breaks_nothing_is_cut_off_and_no_wait_is_without_words(seen):
    for name, one in seen.items():
        assert one["errors"] == [], (name, one["errors"])
        assert all(c == [] for c in one["cut"].values()), (name, one["cut"])
        assert one["silent"] == 0, name


@pytest.mark.parametrize("size", ["phone", "small", "wide"])
def test_the_whole_meeting(seen, size):
    one = seen[size]
    assert "వీళ్ళు AI టీమ్" in one["before"] and "మీటింగ్ మొదలుపెట్టండి" in one["before"] and "విక్రమ్" in one["before"] and "మార్కెటింగ్" in one["before"]
    # one after the other; the CFO answers in the middle, and Madhavi says her interrupted line again
    assert one["lit"] == ["ceo", "cfo", "shops", "cfo", "shops", "marketing", "quality", "care", "ceo"]
    assert one["now"].startswith("CFO: నిన్న AI ఖర్చు") and one["above"][0] <= one["above"][1]  # his words stand above the button
    # each line is asked for once, though one was said twice
    assert one["seen"]["voice"] == ["l0", "l1", "l2", "l3", "a1", "l4", "l5", "l6"]
    assert "ఆగుతారు" in one["typing"] and one["seen"]["ask"] == [{"meeting": "m1", "question": "ఎందుకు పెరిగింది?", "seat": ""}]
    for word in ("₹180", "₹1,312", "డేటా\nలేదు", "సోమ", "మంగళ", "ఆది", "అంచనా", "మీరు: ఎందుకు పెరిగింది?", "CFO: ఒకే మాటని"):
        assert word in one["answer"], word
    assert one["bars"] == 6  # seven days, one without data
    assert "3 షాపులకి" in one["decision"] and "చెప్పింది: మాధవి, షాపులు" in one["decision"] and "మీరు చెప్పకుండా ఏదీ జరగదు" in one["after"]
    assert one["seen"]["answers"] == [{"answer": "change", "words": "రేపు ఉదయం మాట్లాడదాం"}, {"answer": "yes", "words": ""}]
    assert "రేపు ఉదయం మాట్లాడదామా?" in one["changed"] and "సరిచెయ్యి" in one["changed"]
    assert "అవును అన్నారు" in one["yes"] and one["stays"] == "#meeting" and one["opened"] == "#supportdesk"  # he stays; a button opens the page
    assert "3 షాపులకి" in one["agreed"] and "రేపు ఉదయం మాట్లాడదామా?" in one["agreed"]  # what he said yes to is found again, on this page
    assert one["cost"].startswith("ఈ మీటింగ్ ఖర్చు")


def test_without_a_voice_it_still_goes_to_the_end(seen):
    assert "పరిమితి" in seen["refused"]["why"] and seen["refused"]["lit"] == ["ceo", "cfo", "ceo"]
    assert seen["refused"]["seen"]["voice"] == ["l0"] and seen["refused"]["ms"] >= 7500  # over the limit: not asked again; time to read each
    assert seen["one_voice_missing"]["seen"]["voice"] == ["l1", "l2"]  # one person's voice is missing: the next one is still asked for
    assert seen["voice_off"]["seen"]["voice"] == [] and "ఈ రోజు నిర్ణయం ఏమీ లేదు." in seen["voice_off"]["decision"] and seen["voice_off"]["letter"] == "వ"
    assert seen["read_only"]["seen"]["voice"] == ["l2"]


def test_he_asks_with_his_voice(seen):
    one = seen["mic"]
    assert "వింటున్నాం… అయిపోతే నొక్కండి" in one["label"] and one["quiet"] is True and one["tracks"] == 0
    assert one["recorder"]["audioBitsPerSecond"] == 32000
    heard = one["seen"]["hear"][0]  # two seconds of silence sent it; the microphone was closed before anything went out
    assert heard["meeting"] and heard["open"] == 0 and heard["type"][0] == "question.webm" and heard["type"][1].startswith("audio/webm")
    assert one["seen"]["ask"][0]["question"] == "ఎందుకు పెరిగింది?" and "మీరు: ఎందుకు పెరిగింది?" in one["answer"]
    assert "వినిపించలేదు" in seen["mic_short"]["said"] and seen["mic_short"]["seen"]["hear"] == []
    assert len(seen["mic_hold"]["seen"]["hear"]) == 1 and len(seen["mic_hold"]["seen"]["ask"]) == 1  # hold, let go
    assert len(seen["mic_nothing"]["seen"]["hear"]) == 1 and seen["mic_nothing"]["seen"]["ask"] == []
    assert seen["mic_refused"]["seen"]["hear"] == []
    assert seen["mic_decision"]["box"] == "ఎందుకు పెరిగింది?" and seen["mic_decision"]["seen"]["answers"] == []  # spoken into the box, sent by him


def test_it_waits_for_him(seen):
    (still, at), (runs, then) = seen["away"]["at"], seen["away"]["then"]
    assert still is True and runs is False  # paused, then playing
    assert at > 0.2 and then >= at and seen["away"]["seen"]["voice"] == ["l1", "l2"]  # it goes on from the same place
    assert seen["other_page"]["quiet"][0] is True and "mt" not in seen["other_page"]["quiet"][1]
    assert seen["second_tab"]["first"] is True


def test_the_other_ways_in_and_the_buttons(seen):
    assert "మొదలుపెట్టండి" in seen["home"]["card"] and seen["home"]["seen"]["opens"] == 1  # one tap on the home card and somebody speaks
    assert "మాధవిని అడగండి" in seen["face"]["label"] and seen["face"]["seen"]["ask"][0]["seat"] == "shops" and "quiet" in seen["face"]["dim"]
    assert seen["ready"]["left"] == 2 and seen["ready"]["seen"]["ask"][0]["question"] == "ఏ షాపులు ఆగాయి?"
    assert [a.get("shop") for a in seen["which"]["seen"]["ask"]] == [None, "b"]
    assert "₹1" in seen["reports"]["offer"] and seen["reports"]["seen"]["reports"] == 1 and seen["reports"]["seen"]["opens"] == 2
    assert seen["today_yes"]["opened"] == "#supportdesk"
    top, low, button = seen["long"]["above"]
    assert 60 <= top < low <= button


def test_the_honest_ends(seen):
    assert seen["not_owner"]["again"] == "మళ్ళీ మొదలుపెట్టండి" and seen["not_owner"]["seen"]["voice"] == []
    assert seen["over"]["seen"]["opens"] == 2
    assert seen["no_answer"]["kept"] == "ఎందుకు?"  # his words are not lost


def test_reports_that_did_not_come_are_said_and_offered_again(seen):
    assert seen["reports_failed"]["offer"].split("\n")[0] == "AI ఇప్పుడు జవాబు ఇవ్వలేదు. మళ్ళీ ప్రయత్నిద్దామా?"
    assert "అవును" in seen["reports_failed"]["offer"] and "కాదు" in seen["reports_failed"]["offer"] and seen["reports_failed"]["seen"]["reports"] == 2
    one = seen["reports_nothing"]
    assert one["offer"] == "కొత్తగా చెప్పేది ఏమీ లేదు. డబ్బు ఏమీ ఖర్చు కాలేదు." and one["buttons"] == 0 and one["seen"]["opens"] == 1


def test_the_offer_stands_where_the_decision_would(seen):
    now, offer, after, height = seen["offer_last"]["at"]
    assert seen["offer_last"]["decision"] == "" and offer < after and 0 <= offer < height - 90  # in front of his eyes, before everything below


def test_a_first_day_makes_no_promises(seen):
    one = seen["quiet_day"]
    assert one["whole"].count("నిర్ణయం ఏమీ లేదు") == 1 and "అందరూ చెప్పారు" not in one["whole"] and one["pill"] == 0 and one["ready"] == 0


def test_a_tapped_question_closes_the_open_microphone(seen):
    one = seen["mic_then_ready"]
    assert one["rec"] == [False, 0] and one["seen"]["hear"] == [] and [a["question"] for a in one["seen"]["ask"]] == ["ఏ షాపులు ఆగాయి?"]


def test_a_second_question_waits_its_turn(seen):
    one = seen["two_questions"]
    assert one["all"] == one["off"] == 3 and "ఇది అయ్యాక అది అడుగుతాం" in one["said"]
    assert [a["question"] for a in one["seen"]["ask"]] == ["మొదటిది?", "రెండోది?"]


def test_a_face_after_the_end_offers_a_new_meeting(seen):
    assert "అడగాలంటే మళ్ళీ మొదలుపెట్టండి" in seen["face_after_the_end"]["said"] and seen["face_after_the_end"]["seen"]["opens"] == 2


def test_the_browsers_answer_is_never_cut_off():
    assert "result.json" in (HERE / "tools" / "meeting_browser.cjs").read_text("utf-8")
    assert "console.log(JSON.stringify(out))" not in (HERE / "tools" / "meeting_browser.cjs").read_text("utf-8")
