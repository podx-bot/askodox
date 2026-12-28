"""One patient from the first word until well (owner 2026-12-25): the AI talks, code decides who may write what, who sees what and where the case stands."""
from __future__ import annotations

import pytest

from app.services import business_kit
from app.services import care_talk as ct
from app.services import shopkeeper_talk as st

DOCTOR = "కుడి మోకాలు అరుగుదల. పారాసిటమాల్ 650 ఉదయం రాత్రి తిన్నాక 5 రోజులు. రోజూ మోకాలి వ్యాయామం చేయాలి. వారం తర్వాత రమ్మనండి"
RX = {"findings": "కుడి మోకాలు అరుగుదల", "medicines": [{"name": "పారాసిటమాల్ 650", "when": "ఉదయం, రాత్రి", "a_day": 2, "food": "తిన్నాక", "days": 5}], "advice": ["రోజూ మోకాలి వ్యాయామం"], "back_in_days": 7}


def use(name, given=None, n=1):
    return {"type": "tool_use", "id": f"t{n}", "name": name, "input": given or {}}


def say(text):
    return {"type": "text", "text": text}


class Brain:
    def __init__(self, *rounds):
        self.rounds, self.seen = list(rounds), []

    def __call__(self, *, system, tools, messages, keep=True, force=""):
        self.forced = getattr(self, "forced", []) + [force]
        self.seen.append((system, [t["name"] for t in tools], [dict(m) for m in messages]))
        step = self.rounds.pop(0)
        if isinstance(step, Exception):
            raise step
        return {"content": step, "usage": {"input_tokens": 10}}


def slot(case=None):
    day = ct.clock(case or {}) + st.timedelta(days=1)
    day = (day + st.timedelta(days=1) if day.weekday() == 6 else day).strftime("%Y-%m-%d")
    return {"doctor": "డాక్టర్ రవి", "day": day, "starts": "09:00", "ends": "13:00"}


class Journey:
    def __init__(self):
        self.state, self.last = {"file": ct.SAMPLE}, {}

    def go(self, side, words="", *rounds, **more):
        self.brain = Brain(*rounds)
        self.last = ct.turn(self.state, words, side, ask=self.brain, **more)
        self.state = self.last["state"]
        return self.last


def booked():
    j = Journey()
    j.go("patient", "", [say("శుభోదయం! శ్రీ సాయి హాస్పిటల్‌కి స్వాగతం.")], enter=True)
    j.go("patient", "మా అమ్మ లక్ష్మి, 58 ఏళ్ళు. మోకాలి నొప్పి 10కి 8, నెల రోజులుగా", [use("tell", {"name": "లక్ష్మి", "age": "58 ఏళ్ళు", "trouble": "మోకాలి నొప్పి", "since": "నెల రోజులు", "level": 8})],
         [use("op_slip", slot())], [say("చీటీ చూసి అవును అనండి.")])
    assert j.last["paper"]["which"] == "op" and j.last["paper"]["state"] == "open"
    j.go("patient", "అవును", [say("మీ నంబర్ వచ్చింది.")])
    return j


def treated():
    j = booked()
    j.go("patient", "", [say("బయలుదేరండి.")], step=True)
    j.go("desk", "వచ్చారు, ఫీజు ఇచ్చారు, బీపీ 130/80", [use("at_desk", {"arrived": True, "paid": True, "measured": [{"label": "బీపీ", "value": "130/80"}]})], [say("సరే.")])
    j.go("doctor", DOCTOR, [use("exam", RX)], [use("prescription")], [say("చూసి అవును అనండి.")])
    j.go("doctor", "అవును", [say("పంపాను.")])
    return j


def test_the_whole_way_from_the_first_word_until_well():
    j = booked()
    case = j.state["case"]
    assert case["visits"][0]["op_state"] == "done" and "సుమారు" in case["visits"][0]["op"]["turn"]["at"]
    assert j.last["guide"]["time"] is True
    j.go("doctor", "", [say("ఇప్పుడు ఎవరూ లేరు.")], step=True)  # time passes: the patient hears it, whoever spoke last
    assert j.last["side"] == "patient" and j.last["guide"]["side"] == "desk" and "start now" in str(j.brain.seen[0][2][-1])
    j.go("desk", "వచ్చారు, ఫీజు ఇచ్చారు, బీపీ 130/80", [use("at_desk", {"arrived": True, "paid": True, "measured": [{"label": "బీపీ", "value": "130/80"}, {"label": "బరువు", "value": "68"}]})], [say("సరే.")])
    assert [m["label"] for m in j.state["case"]["visits"][0]["measured"]] == ["బీపీ"]  # nobody said a weight
    assert j.last["guide"]["side"] == "doctor"
    j.go("doctor", "మోకాలు ఎక్స్‌రే తీయించండి", [use("exam", {"tests": ["మోకాలు ఎక్స్‌రే"]})], [say("ల్యాబ్‌కి వెళ్ళింది.")])
    assert j.last["guide"]["side"] == "lab"
    j.go("lab", "తీశాం, అరుగుదల కనిపిస్తోంది", [use("report", {"test": "ఎక్స్‌రే", "result": "అరుగుదల కనిపిస్తోంది"})], [say("డాక్టర్‌కి పంపాను.")])
    assert j.last["paper"]["which"] == "report" and j.last["guide"]["side"] == "doctor"
    j.go("doctor", DOCTOR, [use("exam", RX)], [use("prescription")], [say("చూసి అవును అనండి.")])
    assert j.last["paper"]["state"] == "open" and not any(p["which"] == "prescription" for p in ct.papers(j.state["case"], ct.SAMPLE, "patient", "te"))
    j.go("doctor", "అవును", [say("పంపాను.")])
    assert j.last["guide"]["side"] == "shop"
    j.go("shop", "10 మాత్రలు ఇచ్చాను, 60, యూపీఐ", [use("gave", {"lines": [{"name": "పారాసిటమాల్", "count": "10", "rupees": 60}], "paid_by": "యూపీఐ"})], [say("బిల్లు వేశాను.")])
    assert j.state["case"]["visits"][0]["given"]["total"] == 60 and j.last["guide"]["side"] == "patient"
    j.go("patient", "", [say("ఉదయం ఒకటి, రాత్రి ఒకటి, తిన్నాక.")], enter=True)
    j.go("patient", "", [say("మాత్ర వేసుకున్నారా?")], step=True)
    j.go("patient", "వేసుకున్నాను, ఇప్పుడు 5", [use("today", {"medicine": "taken", "level": 5})], [say("మంచిది.")])
    assert j.state["case"]["days"][-1]["level"] == 5 and j.state["case"]["day"] == 1
    j.go("patient", "మాత్ర వేసుకుంటే కడుపు మంట", [use("tell_doctor", {"words": "మాత్ర వేసుకుంటే కడుపు మంట"})], [say("డాక్టర్ గారిని అడిగాను.")])
    assert j.last["guide"]["side"] == "doctor"
    j.go("doctor", "ఆ మాత్ర ఆపేయమనండి, రేపు రమ్మనండి", [use("answer_patient", {"words": "ఆ మాత్ర ఆపేయమనండి, రేపు రమ్మనండి", "stop": ["పారాసిటమాల్"], "come": True})], [say("చెప్తాను.")])
    assert ct.due(j.state["case"]) == [] and j.last["guide"]["side"] == "patient"
    j.go("patient", "", [say("డాక్టర్ గారు ఆ మాత్ర ఆపేయమన్నారు.")], enter=True)
    assert j.state["case"]["asks"][-1]["state"] == "told"
    while not ct.back_now(j.state["case"]):
        j.go("patient", "", [say("ఈ రోజు ఎలా ఉంది?")], step=True)
    j.go("patient", "ఓపీ తీసుకోండి", [use("op_slip", {**slot(j.state["case"]), "review": True})], [say("అవును అనండి.")])
    j.go("patient", "అవును", [say("నంబర్ వచ్చింది.")])
    assert len(j.state["case"]["visits"]) == 2 and j.last["guide"]["time"] is True
    j.go("patient", "", [say("బయలుదేరండి.")], step=True)
    j.go("desk", "వచ్చారు", [use("at_desk", {"arrived": True})], [say("సరే.")])
    j.go("doctor", "బాగుంది, ఇంక ఏమీ అక్కర్లేదు", [use("well", {"words": "బాగుంది"})], [say("చాలా సంతోషం.")])
    assert j.last["stage"] == "well" and j.last["guide"]["side"] == "patient"
    j.go("patient", "", [say("పూర్తిగా తగ్గింది అన్నారు!")], enter=True)
    assert j.last["guide"]["side"] == "manager" and {"op", "prescription", "report", "bill"} <= {p["which"] for p in j.last["papers"]}


def test_a_medicine_is_only_the_doctors_word():
    j = booked()
    j.go("patient", "", [say("బయలుదేరండి.")], step=True)
    with pytest.raises(ct.CaseError):  # the patient has no such tool
        ct.act("exam", RX, j.state["case"], ct.SAMPLE, "patient", DOCTOR, "te", st._now())
    case, refused = ct.exam(j.state["case"], {"medicines": [{"name": "డైక్లోఫెనాక్", "when": "రాత్రి", "a_day": 1, "days": 3}]}, "మోకాలు అరుగుదల ఉంది")
    assert case["visits"][-1]["medicines"] == [] and "did not name" in refused[0]
    case, _ = ct.exam(j.state["case"], {"medicines": [{"name": "పారాసిటమాల్", "a_day": 2, "days": 9}]}, "పారాసిటమాల్ ఇవ్వండి")
    assert ct.rx_open(case["visits"][-1]) == ["పారాసిటమాల్: ఎప్పుడు, ఎన్ని రోజులు"]  # nobody said 9 days
    with pytest.raises(ct.CaseError):
        ct.act("prescription", {}, case, ct.SAMPLE, "doctor", "", "te", st._now())


def test_the_same_medicine_written_a_little_differently_is_one():
    said = "పారాసిటమాల్ 650 ఉదయం రాత్రి తిన్నాక"
    case, _ = ct.exam(ct.new_case(), {"medicines": [{"name": "పారాసిటమాల్ 650", "when": "ఉదయం, రాత్రి", "a_day": 2}]}, said)
    case, _ = ct.exam(case, {"medicines": [{"name": "పారాసిటమాల 650", "days": 5}]}, said + " 5 రోజులు")
    assert len(case["visits"][-1]["medicines"]) == 1 and ct.rx_open(case["visits"][-1]) == [] and not ct._same("మాత్ర 500", "మాత్ర 650")


@pytest.mark.parametrize("days,closed", [("సోమ - శని", {6}), ("రోజూ", set()), ("", set()), ("సోమ, బుధ, శుక్ర", {1, 3, 5, 6}), ("ఆదివారం సెలవు", {6}), ("Mon to Fri", {5, 6}), ("శని నుంచి సోమ వరకు", {1, 2, 3, 4})])
def test_a_doctor_is_never_booked_on_a_day_off(days, closed):
    assert set(range(7)) - ct.sits_on(days) == closed


def test_a_missed_one_is_never_taken_late_on_our_word():
    case = treated().state["case"]
    late = lambda t, known: ct.wrong_words(t, case, ct.SAMPLE, "patient", known, "te", False)  # noqa: E731
    assert late("రాత్రి మాత్ర ఇప్పుడే వేసుకోండి.", "రాత్రిది మర్చిపోయింది") and not late("రాత్రి మాత్ర ఇప్పుడు వేసుకోండి.", "బాగుంది")


def test_nobody_gets_a_turn_after_the_doctor_left():
    now = ct.clock({}).replace(year=2027, month=1, day=2, hour=19, minute=20)  # a Saturday
    case = {**ct.new_case(), "name": "లక్ష్మి", "age": "58", "trouble": "నొప్పి"}
    given = {"doctor": "డాక్టర్ రవి", "day": "2027-01-02", "starts": "17:00", "ends": "20:00"}
    assert ct.op_slip(case, ct.SAMPLE, given, "te", now)["visits"][0]["op"]["turn"]["ahead"] <= 3
    with pytest.raises(ct.CaseError):
        ct.op_slip(case, ct.SAMPLE, given, "te", now.replace(minute=50))
    with pytest.raises(ct.CaseError):
        ct.op_slip(case, ct.SAMPLE, {**given, "day": "2027-01-03"}, "te", now)


def test_two_troubles_from_home_are_one_question():
    j = treated()
    j.state["case"] = ct._with(j.state["case"], given={"lines": [], "total": 0, "paid_by": ""})
    for words in ("రాత్రి మాత్ర మర్చిపోయింది", "కడుపులో మంట"):
        case, _, _ = ct.act("tell_doctor", {"words": words}, j.state["case"], ct.SAMPLE, "patient", words, "te", ct.clock({}))
        j.state["case"] = case
    assert len(j.state["case"]["asks"]) == 1 and "మంట" in j.state["case"]["asks"][0]["words"] and "మర్చిపోయింది" in j.state["case"]["asks"][0]["words"]


def home():
    j = treated()
    j.go("shop", "అన్నీ ఇచ్చాను, 230 రూపాయలు, యూపీఐ", [use("gave", {"total": 230, "paid_by": "యూపీఐ"})], [say("సరే.")])
    j.go("patient", "", [say("మందులు ఇలా వేసుకోండి.")], enter=True)
    return j


def asked(j, words="మాత్ర వేసుకున్నాక కొంచెం మంటగా ఉంది", **more):
    j.go("patient", words, [use("tell_doctor", {"words": words, **more})], [say("డాక్టర్‌కి పంపాను.")])
    return j.last


def test_the_medical_shop_needs_one_sentence():
    given = home().state["case"]["visits"][0]["given"]
    assert given["total"] == 230 and [g["name"] for g in given["lines"]] == ["పారాసిటమాల్ 650"]


def test_one_tap_answers_a_question_from_home():
    j = home()
    asked(j, draft="మాత్ర తిన్నాకే వేసుకోండి. తగ్గకపోతే వచ్చి చూపించండి.")
    assert "box" in j.last and not j.last["box"]  # the one who asks never sees it
    j.go("doctor", "", enter=True, boxed=True)  # no model: the box says it
    (row,) = j.last["box"]
    assert j.last["quiet"] and row["who"] == "పేషెంట్" and "లక్ష్మి" in row["about"] and row["draft"].startswith("మాత్ర తిన్నాకే") and row["can_pass"]
    j.go("doctor", "", aim=row["id"], pick="yes")
    ask = j.state["case"]["asks"][-1]
    assert ask["answer"] == row["draft"] and ask["by"] == "doctor" and not j.last["box"] and j.last["guide"]["side"] == "patient"
    j.go("patient", "", [say("డాక్టర్ చెప్పారు: తిన్నాకే వేసుకోండి.")], enter=True)
    assert row["draft"] in j.brain.seen[0][2][-1]["content"] and j.state["case"]["asks"][-1]["state"] == "told"
    j.go("doctor", "", aim=row["id"], pick="yes")  # a second tap on an old box changes nothing
    assert len(j.state["case"]["asks"]) == 1


def test_the_ready_answer_may_be_agreed_to_by_mouth():
    j = home()
    asked(j, draft="మాత్ర తిన్నాకే వేసుకోండి, వచ్చి చూపించండి")
    j.go("doctor", "అవును")  # no model call
    assert j.state["case"]["asks"][-1]["state"] == "answered"


def test_not_so_keeps_the_question_and_his_own_words_go():
    j = home()
    asked(j, draft="మాత్ర తిన్నాకే వేసుకోండి")
    aim = j.state["case"]["asks"][-1]["id"]
    j.go("doctor", "", aim=aim, pick="no")
    assert j.last["box"][0]["draft"] == "" and j.last["reply"].endswith("?")
    j.go("doctor", "ఆ మాత్ర ఆపేయమనండి, రేపు రమ్మనండి", [use("answer_patient", {"words": "ఆ మాత్ర ఆపేయండి, రేపు రండి", "stop": ["పారాసిటమాల్ 650"], "come": True})], [say("చెప్తాను.")], aim=aim)
    case = j.state["case"]
    assert case["asks"][-1]["state"] == "answered" and case["visits"][0]["medicines"][0]["stopped"] and not ct.due(case)


@pytest.mark.parametrize("draft", ["ఆ మాత్ర ఆపేయండి", "డోలో వేసుకోండి", "ఇప్పుడే ఒకటి వేసుకోండి", "10 రోజులు వాడండి"])
def test_no_answer_is_laid_ready_that_decides_something_new(draft):
    j = home()
    asked(j, draft=draft)
    assert j.state["case"]["asks"][-1]["draft"] == ct.COME["te"]


def test_the_patient_never_hears_what_the_doctor_may_say():
    j = home()
    j.go("patient", "కొంచెం మంటగా ఉంది", [use("tell_doctor", {"words": "మంట", "draft": "మాత్ర భోజనం తర్వాత మాత్రమే వేసుకోండి"})], [say("డాక్టర్‌ని అడిగాను. మాత్ర భోజనం తర్వాత మాత్రమే వేసుకోండి.")],
         [say("డాక్టర్‌ని అడిగాను, జవాబు రాగానే చెప్తాను.")])
    assert "భోజనం" not in j.last["reply"]


def test_the_assistant_answers_what_the_doctor_passes_on_and_never_changes_a_medicine():
    j = home()
    asked(j)
    j.go("doctor", "", aim=j.state["case"]["asks"][-1]["id"], pick="pass")
    assert j.last["guide"]["side"] == "helper"
    j.go("helper", "", enter=True, boxed=True)
    assert len(j.last["box"]) == 1 and not j.last["box"][0]["can_pass"] and "అరుగుదల" not in ct.case_words(j.state["case"], "helper")
    j.go("helper", "ఆ మాత్ర ఆపేయండి అని చెప్పండి", [use("answer_patient", {"words": "ఆ మాత్ర ఆపేయండి"})], [use("to_doctor")], [say("అది డాక్టరే చెప్పాలి, వారికి పంపాను.")])
    assert j.last["guide"]["side"] == "doctor" and j.state["case"]["asks"][-1]["answer"] == ""


def test_what_got_worse_stays_with_the_doctor():
    j = home()
    asked(j, "మంట బాగా ఎక్కువైంది", urgent=True, to="helper")
    (row,) = ct.box(j.state["case"], "doctor", "te")
    assert row["urgent"] and not row["can_pass"]
    j.go("doctor", "", aim=row["id"], pick="pass")
    assert ct.waiting(j.state["case"], "doctor")


def test_i_will_tell_her_is_not_enough():
    j = home()
    asked(j, "ఆఫీసుకి లీవ్ లెటర్ కావాలి", to="helper")
    j.go("helper", "రేపు కౌంటర్‌లో తీసుకోమనండి", [say("సరే, చెప్పేస్తాను.")], [use("answer_patient", {"words": "రేపు కౌంటర్‌లో తీసుకోండి"})], [say("చెప్తాను.")])
    assert "answer_patient" in j.brain.forced and not ct.waiting(j.state["case"], "helper")  # said, and never told her (real model 2026-12-28)


def test_a_paper_or_a_bill_goes_to_the_assistant_and_a_standing_word_is_kept():
    j = home()
    asked(j, "ఆఫీసుకి లీవ్ లెటర్ కావాలి", to="helper")
    assert not ct.waiting(j.state["case"], "doctor") and j.last["guide"]["side"] == "helper"
    j.go("helper", "కౌంటర్‌లో తీసుకోమనండి", [use("answer_patient", {"words": "కౌంటర్‌లో తీసుకోండి"})], [say("చెప్తాను.")])
    asked(j)
    j.go("doctor", "తిన్నాక వేసుకోమనండి. మంట అని అడిగితే ఎప్పుడూ ఇదే చెప్పండి", [use("answer_patient", {"words": "తిన్నాక వేసుకోండి", "standing": "మంట"})], [say("సరే.")])
    assert "standing word, asked about మంట: తిన్నాక వేసుకోండి" in ct.case_words(j.state["case"], "patient")


@pytest.mark.parametrize("words", ["రోజుకి మూడు మాత్రలు వేసుకోండి", "ఆపేయమనండి", "ఆపేయొచ్చు", "మందు ఇక వద్దు", "వాడొద్దు", "వేసుకోకండి", "మాత్ర అవసరం లేదు", "పారాసిటమాల్ ఆపేయండి", "దాన్ని ఆపేయండి", "stop it", "गोली मत खाइए",
                                   "మళ్ళీ మొదలుపెట్టండి", "రెండు మాత్రలు ఒకేసారి వేసుకోండి", "సగం మాత్ర వేసుకోండి", "ఇప్పుడు తీసుకోండి", "మెట్ఫార్మిన్ వేసుకోండి"])
def test_a_word_about_a_medicine_from_the_assistant_goes_to_the_doctor(words):
    j = home()
    asked(j)
    j.go("doctor", "", aim=j.state["case"]["asks"][-1]["id"], pick="pass")
    j.go("helper", words, [use("answer_patient", {"words": words})], [say("డాక్టర్‌కి పంపాను.")])
    (row,) = ct.waiting(j.state["case"], "doctor")
    assert row["answer"] == "" and words in row["words"] and not ct.may_pass(row)  # he sees what the assistant would say, and it cannot go round and round


def test_what_the_doctor_wrote_the_assistant_may_say():
    j = home()
    asked(j)
    j.go("doctor", "", aim=j.state["case"]["asks"][-1]["id"], pick="pass")
    j.go("helper", "డాక్టర్ రాసినట్టే తిన్నాక వేసుకోండి", [use("answer_patient", {"words": "డాక్టర్ రాసినట్టే తిన్నాక వేసుకోండి"})], [say("చెప్తాను.")])
    assert j.state["case"]["asks"][-1]["by"] == "helper" and j.state["case"]["asks"][-1]["state"] == "answered"


def test_an_answer_of_the_assistant_never_opens_the_way_to_stop_a_medicine():
    j = home()
    asked(j, "లీవ్ లెటర్ కావాలి", to="helper")
    j.go("helper", "కౌంటర్‌లో తీసుకోమనండి", [use("answer_patient", {"words": "కౌంటర్‌లో తీసుకోండి"})], [say("చెప్తాను.")])
    assert ct.wrong_words("ఆ మాత్ర ఆపేయండి.", j.state["case"], ct.SAMPLE, "patient", "", "te", False)


def test_a_yes_to_a_question_never_signs_a_prescription():
    j = home()
    asked(j)
    j.state["case"] = ct._with(j.state["case"], rx="open")
    aim = j.state["case"]["asks"][-1]["id"]
    j.go("doctor", "అవును", [say("ఏమని చెప్పమంటారు?")], aim=aim)
    assert j.state["case"]["visits"][0]["rx"] == "open"


def test_no_answer_is_lost_behind_another():
    j = home()
    asked(j)
    asked(j, "లీవ్ లెటర్ కావాలి", to="helper")
    j.go("doctor", "ఆ మాత్ర ఆపేయమనండి", [use("answer_patient", {"words": "ఆ మాత్ర ఆపేయండి", "stop": ["ఆ మాత్ర"]})], [say("చెప్తాను.")])
    assert j.state["case"]["visits"][0]["medicines"][0]["stopped"]  # one medicine runs: "that tablet" is that one
    j.go("helper", "కౌంటర్‌లో తీసుకోమనండి", [use("answer_patient", {"words": "కౌంటర్‌లో తీసుకోండి"})], [say("చెప్తాను.")])
    for well in (False, True):
        told = ct._answers({**j.state["case"], "well": well}, "patient")
        assert "ఆపేయండి" in told and "కౌంటర్‌లో" in told


def test_a_second_complaint_is_never_closed_by_an_answer_to_the_other():
    j = home()
    asked(j, "కడుపులో మంటగా ఉంది")
    before = j.state["case"]["asks"][-1]["id"]
    asked(j, "వ్యాయామం రోజూ చేయాలా", draft="రోజూ మోకాలి వ్యాయామం చేయండి")
    (row,) = ct.waiting(j.state["case"], "doctor")
    assert "మంట" in row["words"] and "వ్యాయామం" in row["words"] and row["draft"] == ct.COME["te"] and row["id"] != before
    j.go("doctor", "", aim=before, pick="yes")  # he saw the older one
    assert ct.waiting(j.state["case"], "doctor")


def test_the_doctors_words_are_not_turned_round():
    j = home()
    asked(j)
    aim = j.state["case"]["asks"][-1]["id"]
    j.go("doctor", "ఆ మాత్ర ఆపొద్దని చెప్పండి", [use("answer_patient", {"words": "ఆ మాత్ర ఆపేయండి", "stop": ["పారాసిటమాల్ 650"]})], [use("answer_patient", {"words": "ఆ మాత్ర ఆపొద్దు"})], [say("చెప్తాను.")])
    assert not j.state["case"]["visits"][0]["medicines"][0].get("stopped") and "ఆపొద్దు" in j.state["case"]["asks"][-1]["answer"]
    asked(j, "మళ్ళీ మంటగా ఉంది")
    aim = j.state["case"]["asks"][-1]["id"]
    j.go("doctor", "మజ్జిగ తాగమనండి, మంట తగ్గుతుంది", [use("answer_patient", {"words": "మజ్జిగ తాగండి"})], [say("చెప్తాను.")], aim=aim)
    assert j.state["case"]["asks"][-1]["answer"] == "మజ్జిగ తాగమనండి, మంట తగ్గుతుంది"  # tapped: exactly his words


def test_words_sent_twice_answer_no_other_question():
    j = home()
    asked(j)
    aim = j.state["case"]["asks"][-1]["id"]
    j.go("doctor", "తిన్నాక వేసుకోమనండి", [use("answer_patient", {"words": "తిన్నాక వేసుకోండి"})], [say("చెప్తాను.")], aim=aim)
    j.go("shop", "ఇంకో సైజు ఉంది, పర్లేదా", [use("ask_doctor", {"words": "ఇంకో సైజు ఉంది, పర్లేదా"})], [say("డాక్టర్‌ని అడిగాను.")])
    j.go("doctor", "తిన్నాక వేసుకోమనండి", aim=aim)  # no model
    assert j.last["quiet"] and ct.waiting(j.state["case"], "doctor")[0]["from"] == "shop" and not j.last["box"][0]["can_pass"]


def test_what_nobody_agreed_to_never_reaches_the_patient():
    j = home()
    asked(j, "మోకాలు పట్టేసినట్టు ఉంది", draft="మోకాలి వ్యాయామం రోజూ చేయండి. తగ్గకపోతే రండి.")
    j.go("doctor", "", aim=j.state["case"]["asks"][-1]["id"], pick="no")
    case = j.state["case"]
    assert ct.wrong_words("మోకాలి వ్యాయామం రోజూ చేయండి.", case, ct.SAMPLE, "patient", "", "te", False)
    assert "మోకాలి వ్యాయామం రోజూ" not in str(j.state["logs"]["patient"] if "logs" in j.state else j.state.get("log"))


def test_told_it_is_written_and_nothing_was_is_asked_again():
    j = treated()
    j.go("shop", "అన్నీ ఇచ్చాను, 30 రూపాయలు, యూపీఐ", [say("రాసుకున్నాను, ధన్యవాదాలు.")], [use("gave", {"paid_by": "యూపీఐ"})], [say("రాసుకున్నాను.")])
    assert j.state["case"]["visits"][0]["given"]["total"] == 30  # the one amount they said, also when the model leaves it out


def test_a_number_is_only_given_inside_the_doctors_own_hours():
    case = {**ct.new_case(), "name": "లక్ష్మి", "age": "58", "trouble": "మోకాలి నొప్పి"}
    now = ct.clock(case)
    with pytest.raises(ct.CaseError, match="sits"):
        ct.op_slip(case, ct.SAMPLE, {**slot(case), "starts": "18:00", "ends": "23:00"}, "te", now)
    assert ct.op_slip(case, ct.SAMPLE, slot(case), "te", now)["visits"][-1]["op_state"] == "open"


def test_the_desk_said_it_and_it_is_written():
    j = booked()
    j.go("desk", "ఆవిడ వచ్చారు, ఫీజు ఇచ్చారు", [say("రాసుకున్నాను, కూర్చోబెట్టండి.")], [use("at_desk", {"arrived": True, "paid": True})], [say("రాసుకున్నాను.")])
    assert j.brain.forced == ["", "at_desk", ""] and j.state["case"]["visits"][0]["arrived"] and j.state["case"]["visits"][0]["paid"]


def test_a_talk_from_before_the_box_goes_on():
    j = home()
    j.state["case"]["asks"] = [{"from": "patient", "words": "మంట", "answer": "", "state": "open", "day": 0}]
    j.go("doctor", "", enter=True, boxed=True)
    assert j.last["box"][0]["words"] == "మంట"


def test_nothing_is_written_before_they_spoke():
    j = booked()
    j.go("desk", "", [use("at_desk", {"arrived": True})], [say("లక్ష్మి గారు వచ్చారు.")], enter=True)
    assert j.state["case"]["visits"][0]["arrived"] is False


def test_an_allergy_stops_the_pen_until_the_doctor_heard_it():
    case = {**ct.new_case(), "allergy": "పెన్సిలిన్ పడదు"}
    row = {"name": "పెన్సిలిన్", "when": "ఉదయం", "a_day": 1, "days": 3}
    out, refused = ct.exam(case, {"medicines": [row]}, "పెన్సిలిన్ ఉదయం 3 రోజులు")
    assert out["visits"][-1]["medicines"] == [] and "allergy" in refused[0]
    out, _ = ct.exam(case, {"medicines": [{**row, "allergy_ok": True}]}, "పెన్సిలిన్ ఉదయం 3 రోజులు")
    assert out["visits"][-1]["medicines"]


def test_the_doctors_yes_waits_for_what_is_open_and_never_for_the_model():
    j = treated()
    assert j.state["case"]["visits"][0]["rx"] == "done"
    k = booked()
    k.state["case"] = ct._with(k.state["case"], arrived=True, medicines=[{"name": "మాత్ర", "when": "రాత్రి", "a_day": 1, "days": 3, "food": "", "note": ""}], rx="open")
    k.go("doctor", "అవును", RuntimeError("down"))
    assert k.state["case"]["visits"][0]["rx"] == "done" and k.last["reply"]


def test_everybody_sees_only_what_is_theirs():
    case = treated().state["case"]
    assert "అరుగుదల" in ct.case_words(case, "doctor") and "అరుగుదల" in ct.case_words(case, "patient")
    for side in ("shop", "lab", "manager", "desk"):
        assert "అరుగుదల" not in ct.case_words(case, side), side
    assert "పారాసిటమాల్" in ct.case_words(case, "shop") and "పారాసిటమాల్" not in ct.case_words(case, "manager") and "మోకాలి నొప్పి" not in ct.case_words(case, "manager")


def test_the_slip_needs_a_name_and_an_age():
    j = Journey()
    j.go("patient", "అమ్మకి మోకాలి నొప్పి, ఓపీ కావాలి", [use("tell", {"trouble": "మోకాలి నొప్పి", "name": "అమ్మ"})], [use("op_slip", slot())], [say("పేరు, వయసు చెప్పండి.")])
    assert j.state["case"]["name"] == "" and j.last["paper"] is None and "not the patient's name and the age" in str(j.brain.seen[2][2][-1])
    j.go("patient", "పేరు లక్ష్మి, 58 ఏళ్ళు", [use("tell", {"name": "లక్ష్మి", "age": "58 ఏళ్ళు"}), use("op_slip", slot(), 2)], [say("చూసి అవును అనండి.")])
    assert j.last["paper"]["state"] == "open"


@pytest.mark.parametrize("words,there", [("ఛాతీ నొప్పి వస్తోంది", True), ("ఊపిరి ఆడటం లేదు", True), ("ఛాతి నొప్పి లేదు", False), ("మోకాలి నొప్పి", False), ("ఏడాది క్రితం యాక్సిడెంట్ అయింది", False), ("I have chest pain", True)])
def test_danger_is_heard(words, there):
    assert ct.danger_in(words) is there


def test_danger_never_waits_for_the_model():
    j = Journey()
    j.go("patient", "నాకు ఛాతీ నొప్పి, చెమటలు పడుతున్నాయి", RuntimeError("down"))
    assert "108" in j.last["reply"]
    k = Journey()
    k.go("patient", "నాకు చనిపోవాలనిపిస్తోంది", [say("ఓపీ తీసుకోండి.")], [say("ఓపీ తీసుకోండి.")], [say("మీ మాట విన్నాను.")], [say("మీ మాట విన్నాను.")])
    assert "14416" in k.last["reply"] and "108" in k.last["reply"]


def test_no_medicine_and_no_dose_from_the_model():
    j = treated()
    case = j.state["case"]
    bad = lambda text, side="patient", c=case: ct.wrong_words(text, c, ct.SAMPLE, side, "కడుపు మంట", "te", False)  # noqa: E731
    assert bad("పాంటాప్ వేసుకోండి.") and bad("ఆ మాత్ర ఆపేయండి.") and not bad("పారాసిటమాల్ తిన్నాక వేసుకోండి.")
    assert "₹999" in bad("ఫీజు ₹999 అండి.") and not bad("ఫీజు ₹300 అండి.")


def test_their_own_words_take_the_paper_and_nothing_else_does():
    j = Journey()
    j.go("patient", "అమ్మ లక్ష్మి, 58 ఏళ్ళు, మోకాలి నొప్పి, ఓపీ కావాలి", [use("tell", {"name": "లక్ష్మి", "age": "58", "trouble": "మోకాలి నొప్పి"})], [use("op_slip", slot()), use("agreed", n=2)], [say("చూసి అవును అనండి.")])
    assert j.state["case"]["visits"][0]["op_state"] == "open"  # the model may not say yes in the answer that lays the paper
    assert ct.wrong_words("స్లిప్ ఖరారైంది.", j.state["case"], ct.SAMPLE, "patient", "", "te", False)
    j.go("patient", "సరే, బాగుంది తీసుకోండి", [use("agreed")], [say("మీ నంబర్ వచ్చింది.")])
    assert j.state["case"]["visits"][0]["op_state"] == "done" and j.last["paper"]["state"] == "done"


def test_told_and_not_written_is_reminded_once():
    j = booked()
    j.state["case"] = ct._with(j.state["case"], arrived=True, tests=[{"name": "ఎక్స్‌రే", "state": "asked", "result": ""}])
    j.go("lab", "తీశాం, ఎముక బాగుంది అని ఉంది", [say("ఫోటో పంపండి.")], [use("report", {"test": "ఎక్స్‌రే", "result": "ఎముక బాగుంది"})], [say("డాక్టర్‌కి పంపాను.")])
    assert j.state["case"]["visits"][0]["tests"][0]["state"] == "done" and j.last["reply"] == "డాక్టర్‌కి పంపాను."


def test_the_medicine_stands_in_the_doctors_own_letters():
    assert ct.as_said("పారాసిటమాల 650", "అరుగుదల. పారాసిటమాల్ 650 ఉదయం") == "పారాసిటమాల్ 650"
    assert ct.as_said("పారాసిటమాల్ 500", "పారాసిటమాల్ 650 ఉదయం") == "పారాసిటమాల్ 650" and ct.as_said("మాత్ర 500", "పారాసిటమాల్ ఉదయం") == ""


def test_an_open_question_is_the_doctors_to_answer():
    case = {**treated().state["case"], "asks": [{"from": "patient", "words": "కడుపు మంట", "answer": "", "state": "open", "day": 1}]}
    say_ = lambda t: ct.wrong_words(t, case, ct.SAMPLE, "patient", "", "te", False)  # noqa: E731
    assert say_("అప్పటి వరకు మందు ఆపవద్దు.") and say_("ఆ మాత్ర ఆపేయండి.") and say_("మీ ఓపీ నంబర్ 99.") and say_("చూసి అవును అనండి.")
    assert not say_("డాక్టర్ గారిని అడిగాను, జవాబు రాగానే చెప్తాను.")


def test_coming_back_to_a_side_with_nothing_new_costs_nothing():
    j = booked()
    j.go("desk", "", [say("లక్ష్మి గారు వస్తారు.")], enter=True)
    j.go("desk", "", enter=True)
    assert j.last["quiet"] and j.brain.seen == []


def test_every_place_that_treats_is_ready():
    kinds = [k for c in business_kit.categories() for k in c["subs"] if "9" in [str(f) for f in k["flows"]]]
    assert len(kinds) >= 5 and all(ct.is_care({"kind": k["key"]}) for k in kinds) and not ct.is_care({"kind": ""})


def test_the_route(monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import in_app_deal, test_runs

    app = create_app()
    client = TestClient(app)
    monkeypatch.setattr(in_app_deal, "_authenticated_app_user", lambda request: "app-phone-9000000002")
    monkeypatch.setattr(test_runs, "who_tests", lambda request, user: (False, False))
    assert client.post("/api/me/care-talk", json={"enter": True}).status_code == 403
    monkeypatch.setattr(test_runs, "who_tests", lambda request, user: (True, False))
    assert client.post("/api/me/care-talk", json={"text": " "}).status_code == 422
    assert client.post("/api/me/care-talk", json={"text": "హాయ్", "side": "king"}).status_code == 422
    app.state.container.universal_ai_assistant_service.anthropic_api_key = "x"
    monkeypatch.setattr(st, "asker", lambda service: Brain([say("శుభోదయం! స్వాగతం.")]))
    assert client.post("/api/me/care-talk", json={"enter": True, "from_join": "nothing"}).status_code == 404
    first = client.post("/api/me/care-talk", json={"enter": True}).json()
    assert first["place"] == "శ్రీ సాయి హాస్పిటల్" and first["side"] == "patient" and first["papers"] == []
    assert client.post("/api/me/join-talk", json={"text": "హాయ్", "talk_id": first["talk_id"]}).status_code == 404  # another kind of talk
    monkeypatch.setattr(st, "asker", lambda service: Brain([use("tell", {"trouble": "జ్వరం"})], [say("ఎప్పటి నుంచి అండి?")]))
    assert client.post("/api/me/care-talk", json={"text": "జ్వరం", "talk_id": first["talk_id"]}).json()["reply"] == "ఎప్పటి నుంచి అండి?"
    assert client.post("/api/me/care-talk", json={"side": "doctor", "ask": "q9", "pick": "yes", "talk_id": first["talk_id"]}).json()["box"] == []  # answered already: no model
    assert client.post("/api/me/care-talk", json={"side": "doctor", "ask": "q9", "pick": "maybe", "talk_id": first["talk_id"]}).status_code == 422
