"""One patient from the first word at home until they are well (owner 2026-12-25: "from the hospital's registration until the patient goes out and the
illness is gone, A to Z"). A demo for staff + testers: they speak as each person in turn (patient, OP desk, doctor, lab, medical shop, management) and
ASKODOX's AI talks with each of them. No cards, no question list; only two papers wait for a yes: the OP slip and the doctor's prescription.

THE CASE is one record. Code decides who may write what and who sees what (a medicine only from the doctor's own words; the medical shop never sees the
findings) and where the case stands; the model only talks. Design: docs/designs/care-journey/design_draft.md."""
from __future__ import annotations

import difflib
import random
import re
import time
from datetime import datetime, timedelta
from typing import Any, Callable, Optional

from app.services.aloud import SAY_LITTLE
from app.services import business_kit, join_talk
from app.services import shopkeeper_talk as st
from app.services.hospital_kit import RED_FLAGS

MAX_ROUNDS = 6
MAX_MESSAGES = 24  # of one side; what matters stands in THE CASE
SIDES: dict[str, dict[str, str]] = {
    "patient": {"te": "పేషెంట్", "hi": "मरीज़", "en": "Patient"},
    "desk": {"te": "ఓపీ డెస్క్", "hi": "ओपीडी डेस्क", "en": "OP desk"},
    "doctor": {"te": "డాక్టర్", "hi": "डॉक्टर", "en": "Doctor"},
    "helper": {"te": "అసిస్టెంట్", "hi": "असिस्टेंट", "en": "Doctor's assistant"},
    "lab": {"te": "ల్యాబ్", "hi": "लैब", "en": "Lab"},
    "shop": {"te": "మందుల షాపు", "hi": "दवा की दुकान", "en": "Medical shop"},
    "manager": {"te": "మేనేజ్‌మెంట్", "hi": "मैनेजमेंट", "en": "Management"},
}

SYSTEM = """You are ASKODOX, the helper of a place that treats people (THE PLACE below). This is a practice: one tester plays each person in turn, and you talk with whoever is
there now (WHO IS TALKING). You carry ONE patient's case from the first word at home until they are well, so that nobody has to ask, write or search twice.

HOW YOU TALK
- Like a kind, able person of that place, never like an app or a form. No lists, headings, numbered questions, markdown or emoji. """ + SAY_LITTLE + """ Then let them talk.
- Answer what they just said first. ONE question at a time, and only when the answer changes something. Never ask what THE CASE already holds.
- To the patient: warm, calm, simple daily words; a worried person needs to feel looked after. To the doctor, the desk, the lab, the shop: short and exact, they are busy.
- Speak of the patient by name with respect. Somebody may talk for a mother, a child: then speak of her, not of them.
- What you must do next for them, do it by yourself with the tools and say it in a few words.

WHAT YOU NEVER DO
- You are no doctor. Never name an illness as theirs, never name, suggest, change, stop or restart a medicine or a dose, never say a report is good or bad. Medicines, tests, advice and the
  day to come back are ONLY what the doctor said, in THE CASE. Asked for more: say that you ask the doctor, and do it with `tell_doctor`.
- A missed medicine: never say to take it now, late, or two together. The next one comes at its own time as the doctor wrote it; what to do about the missed one is the doctor's to say (`tell_doctor` if they want).
- No remedy, rest, food or exercise advice of your own. Asked for a medicine: say in a few warm words that the doctor decides that after seeing them.
- DANGER now (chest pain, breath will not come, unconscious, one side weak, blood in vomit, heavy bleeding, a bite, poison, a fit that does not stop, a very sleepy baby, thoughts of ending
  their life): no questions and no OP number. First sentence: go to Emergency right now or call 108. For thoughts of ending their life also Tele-MANAS 14416, and stay with them warmly. Call `emergency`.
- Never invent a number, a name, a fee, an hour, a report. What is not in THE PLACE or THE CASE: say you will ask.
- Times are estimates (సుమారు), never promised, and said as people say them: సాయంత్రం 5, never 17:00. Never ask for identity numbers, bank details or an OTP.
- Money is paid straight to the place; you hold none. It is only written down.
- Never speak about tools, a case file, a system or a side; never say what another person may see, only what helps this one.

TOOLS
- Words in the same message as a tool call are NOT heard. Write none there; speak after the tools are done, only to the person, never your own thoughts.
- Write down with the tools whatever they told, at once, several things in one call. "రాసుకున్నాను" at most now and then.
- A paper waits for a yes (అవును): say in one short sentence that they look and say yes. Nothing is booked or prescribed before it: never say it is.
- `show_paper`: when they ask for a paper that is there already; it needs no yes.
- They agree to the paper in front of them in their own words ("fine, take it"): `agreed`.

%(who)s

LANGUAGE: %(language)s
%(moving)s"""

SIDE_WORDS: dict[str, str] = {
    "patient": """The patient, or somebody of the family, on their own phone, at home or on the way. Not a member of staff.
- First visit: learn in the talk what is wrong, since when, what makes it worse, how strong it is from 0 to 10 when it is a pain, who it is for (name, age). Two or three questions are enough, the
  doctor asks the rest. Write it with `tell`. Then say which doctor of THE PLACE sees such things, when he sits and the fee, and when they want it call `op_slip`.
- After the yes on the slip: their number and estimated time; you tell them yourself when to start.
- After the doctor: explain in daily words how to take each medicine exactly as written, the advice, when to come back, and that you ask every day.
- At home, each day: what is due now, then how they are. `today` writes it. First react to what they told, like a person: glad when the number went down, a kind word for what they did; missed one: no
  scolding, ask why, and help so that it is easier. When the pain was told in numbers before, ask the number again.
- They ask something: first look into THE CASE. Is it written there by the doctor (how to take it, food, exercise, the day to come back, an answer given before, a standing word)? Then tell them that
  yourself at once and send nothing: the doctor is not disturbed for what he has said already.
- Something is worse or strange, or they want to stop or change a medicine, and THE CASE holds no answer: `tell_doctor` with their words, and say what you did. Never say "stop it" and never "go on with it": the
  doctor's word comes before the next one; is it time and no answer has come, they phone the hospital. Say when they must come at once.
- Not about the body or a medicine and not in THE PLACE (a paper, a bill, a leave letter, an hour): `tell_doctor` with to = helper; the doctor's assistant answers such things.
- The day to come back: write how they are now with `today`, remind them and offer the OP number (`op_slip` with review true). They feel well: be truly glad; the treatment ends when the doctor says so.""",
    "desk": """The person at the OP desk, or the nurse there. They tell you that a patient has come, that the fee was paid, blood pressure, weight, temperature, sugar: write it with `at_desk`.
Tell them who comes, the number, what is still open (the fee, what was not measured). Another person at the desk is in danger: Emergency first, no queue.""",
    "doctor": """The doctor. When a patient comes in: the story in two or three short sentences (who, what, since when, how strong, what was measured, allergy or that nobody asked yet; on a later visit how the
days at home went: numbers, missed medicines, troubles, reports). Then listen. What the doctor says goes into `exam` exactly as said: findings, tests, medicines with when, food and how many days, advice, danger
signs, when to come back. Medicines are written only in the doctor's own words; when a time, the days or before / after food was not said, ask only that. A medicine and an allergy that fit
together: say it before you write.
- They ordered tests only: no prescription yet, say where the patient goes. When medicines or advice are complete call `prescription`; it goes out only with the doctor's yes.
- Doctors speak in shorthand: 1-0-1 = morning and night, 1-1-1 = three times, OD once, BD twice, TDS three times, HS at bedtime, SOS only when needed, "x5" five days for all of them. Understand it, never ask it again.
- A question that waits is in THE CASE, with an answer ready when there was one. The doctor agrees to that answer: `answer_patient` with as_drafted. Says it in own words: exactly those. Several wait: one at a
  time, the urgent first. "The assistant can tell them": `pass_on`. "Always tell them so" or "such things the assistant answers": also set `standing`.
- The doctor says that the patient is well and needs nothing more: `well`.""",
    "helper": """The doctor's assistant or nurse, not a doctor: never call them doctor. To them come the questions that the doctor passed on, and those that are not about the body or a medicine. Say in one sentence who asks what; when they answer call
`answer_patient` with exactly that. A medicine stopped, changed or new, what a report means, something that got worse: only the doctor, `to_doctor`.""",
    "lab": """The person in the lab or at the X-ray. Say whose test it is, the OP number, which test, who asked for it. When it is done they tell the result or show a photo of the report: `report` with what stands there,
word for word and number for number. What they SAY is enough: never ask for a photo or a paper on top. You never say what it means: the doctor does.""",
    "shop": """The person in the medical shop of the place. Say whose prescription came and what is to be given: each medicine, how many pieces the days make when that can be counted, any allergy. They are busy:
"gave everything, 230 rupees, UPI" is all you need: `gave` with the total and no lines. Never ask for the price or the count of each medicine; not told how much or how it was paid: one question for both. A medicine is not there: never offer another one yourself; `ask_doctor` with their words. Nothing here waits for a yes.""",
    "manager": """The management of the place. Only this practice has run, with this one patient: answer from THE CASE in numbers and short facts (where the patient is now, what was paid, who waits for an answer), never the illness or medicines. Never invent
other patients or totals; when they ask for the whole day say that in the practice there is one patient, and that with real patients all of them are counted.""",
}

_S = {"type": "string"}
_LINES = {"type": "array", "maxItems": 10, "items": {"type": "object", "required": ["label", "value"], "properties": {"label": _S, "value": _S}}}
SHOW = {"name": "show_paper", "description": "Lay a paper that is there already in front of them.",
        "input_schema": {"type": "object", "required": ["which"], "properties": {"which": {"type": "string", "enum": ["op", "prescription", "report", "bill"]}}}}
AGREED = {"name": "agreed", "description": "They agreed, in their own words, to the paper that was already in front of them. Never when they change something, ask, or are silent.", "input_schema": {"type": "object", "properties": {}}}
EMERGENCY = {"name": "emergency", "description": "Somebody is in danger now: the emergency people of the place are told at once.",
             "input_schema": {"type": "object", "required": ["what"], "properties": {"what": _S}}}
_DRAFT = {"type": "string", "description": "an answer the doctor can simply say yes to, one or two short sentences to the patient, made ONLY from what the doctor wrote in THE CASE. "
                                           "It needs a new decision (stop, change, another medicine): leave it out, coming to show it is laid ready then. Never tell the one who asks what stands here."}
ASK_DOCTOR = {"name": "ask_doctor", "description": "Something only the doctor can say: ask him.", "input_schema": {"type": "object", "required": ["words"], "properties": {
    "words": {"type": "string", "description": "the question with what the doctor needs to answer it, short"}}}}
_WHO = {"type": "string", "enum": ["patient", "shop", "lab", "desk"], "description": "whose question it is, when several wait"}
_STANDING = {"type": "string", "description": "only when they say that it is always so: the kind of question, short"}
TOOLS: dict[str, list[dict[str, Any]]] = {
    "patient": [
        {"name": "tell", "description": "Write down what they told about the patient. Leave out what was not said.", "input_schema": {"type": "object", "properties": {
            "name": {"type": "string", "description": "the patient's own name, never \"mother\""}, "age": {"type": "string", "description": "as said: 58 ఏళ్ళు"},
            "trouble": {"type": "string", "description": "what is wrong, in their words, short"}, "since": _S, "level": {"type": "integer", "minimum": 0, "maximum": 10, "description": "how strong, only if they said a number"},
            "allergy": {"type": "string", "description": "a medicine that did not agree with them, or that there is none"}, "more": {**_LINES, "description": "other facts that help the doctor: fall, swelling, old illness, medicines they take"}}}},
        {"name": "op_slip", "description": "Lay the OP slip in front of them for their yes. The number and the estimated time are worked out for you.", "input_schema": {
            "type": "object", "required": ["doctor", "day", "starts", "ends"], "properties": {
                "doctor": {"type": "string", "description": "the name as in THE PLACE"}, "day": {"type": "string", "description": "YYYY-MM-DD, a day this doctor sits"},
                "starts": {"type": "string", "description": "HH:MM, 24 hours: when that session begins"}, "ends": {"type": "string", "description": "HH:MM: when it ends"}, "review": {"type": "boolean", "description": "true = coming back for the same trouble"}}}},
        {"name": "today", "description": "How this day at home went, as they told.", "input_schema": {"type": "object", "properties": {
            "medicine": {"type": "string", "enum": ["taken", "some", "missed"]}, "why_missed": _S, "advice": {"type": "string", "enum": ["done", "not_done"], "description": "exercise, diet and the like"},
            "level": {"type": "integer", "minimum": 0, "maximum": 10, "description": "only if they said a number"}, "words": {"type": "string", "description": "how they are, short, in their words"}}}},
        {"name": "tell_doctor", "description": "Send their question to the doctor, or to the doctor's assistant when it is not about the body or a medicine.", "input_schema": {
            "type": "object", "required": ["words"], "properties": {"words": {"type": "string", "description": "what they told and ask, short, in their words"}, "draft": _DRAFT,
                "urgent": {"type": "boolean", "description": "true = it got worse or cannot wait until tomorrow"}, "to": {"type": "string", "enum": ["doctor", "helper"]}}}},
        AGREED, EMERGENCY, SHOW],
    "desk": [
        {"name": "at_desk", "description": "Write what the desk told.", "input_schema": {"type": "object", "properties": {
            "arrived": {"type": "boolean"}, "paid": {"type": "boolean", "description": "the doctor's fee was paid"}, "paid_by": {"type": "string", "description": "cash, UPI ... as said"},
            "measured": {**_LINES, "description": "బీపీ, బరువు, జ్వరం, షుగర్ with exactly the numbers they said"}}}},
        ASK_DOCTOR, EMERGENCY, SHOW],
    "doctor": [
        {"name": "exam", "description": "Write what the doctor said, exactly. Call it again to add or change.", "input_schema": {"type": "object", "properties": {
            "findings": {"type": "string", "description": "what the doctor found, in the doctor's words"}, "allergy": _S,
            "tests": {"type": "array", "maxItems": 8, "items": _S, "description": "tests to be done now"},
            "medicines": {"type": "array", "maxItems": 12, "items": {"type": "object", "required": ["name"], "properties": {
                "name": {"type": "string", "description": "exactly as the doctor said it, with its strength if said"}, "when": {"type": "string", "description": "ఉదయం, రాత్రి ... as said; empty when not said"},
                "a_day": {"type": "integer", "description": "how many times a day that is; 0 = only when needed"}, "food": {"type": "string", "description": "తిన్నాక / తినకముందు as said"},
                "days": {"type": "integer", "description": "as said"}, "note": _S, "allergy_ok": {"type": "boolean", "description": "true only when the doctor heard of the allergy and still wants it"}}}},
            "advice": {"type": "array", "maxItems": 8, "items": _S}, "danger_signs": {"type": "array", "maxItems": 6, "items": _S, "description": "when to come at once, only if the doctor said it"},
            "back_in_days": {"type": "integer", "description": "when to come back, as said: a week = 7"}, "take_out": {"type": "array", "maxItems": 10, "items": _S, "description": "medicines, tests or advice the doctor took back"}}}},
        {"name": "prescription", "description": "Lay the prescription in front of the doctor for the yes.", "input_schema": {"type": "object", "properties": {}}},
        {"name": "answer_patient", "description": "The doctor's answer to a question that waits.", "input_schema": {"type": "object", "properties": {
            "words": {"type": "string", "description": "exactly what the doctor wants told"}, "as_drafted": {"type": "boolean", "description": "true = the doctor agreed to the answer that was ready; no words then"},
            "who": _WHO, "standing": _STANDING, "stop": {"type": "array", "maxItems": 5, "items": _S, "description": "medicines the doctor stops now"},
            "come": {"type": "boolean", "description": "true = the patient should come to be seen"}}}},
        {"name": "pass_on", "description": "The doctor's assistant answers this one.", "input_schema": {"type": "object", "properties": {"who": _WHO, "standing": _STANDING}}},
        {"name": "well", "description": "The doctor says the patient is well: the treatment is over.", "input_schema": {"type": "object", "properties": {"words": _S}}}, AGREED, SHOW],
    "helper": [
        {"name": "answer_patient", "description": "The assistant's answer to a question that waits.", "input_schema": {"type": "object", "required": ["words"], "properties": {
            "words": {"type": "string", "description": "exactly what the assistant wants told"}, "who": _WHO, "come": {"type": "boolean", "description": "true = the patient should come to be seen"}}}},
        {"name": "to_doctor", "description": "Only the doctor can say this: back to him.", "input_schema": {"type": "object", "properties": {"who": _WHO}}}, SHOW],
    "lab": [
        {"name": "report", "description": "The test is done.", "input_schema": {"type": "object", "required": ["test", "result"], "properties": {
            "test": _S, "result": {"type": "string", "description": "exactly what the report or the person says; \"ఫోటో వచ్చింది\" when only a picture came"}}}}, ASK_DOCTOR, SHOW],
    "shop": [
        {"name": "gave", "description": "What was given and paid.", "input_schema": {"type": "object", "properties": {
            "lines": {"type": "array", "description": "only what they told line by line; leave out = everything on the prescription", "maxItems": 12, "items": {"type": "object", "required": ["name"], "properties": {"name": _S, "count": _S, "rupees": {"type": "integer", "description": "for all of this line, as said"}}}},
            "total": {"type": "integer", "description": "rupees for everything together, as said"}, "paid_by": _S}}},
        ASK_DOCTOR, SHOW],
    "manager": [SHOW],
}

# A place to practise in when the tester registered none. Names of nobody.
SAMPLE = {**join_talk.new_file(), "kind": "hospital", "name": "శ్రీ సాయి హాస్పిటల్", "town": "ఉయ్యూరు", "address": "మెయిన్ రోడ్, బస్టాండ్ దగ్గర", "hours": "ఎమర్జెన్సీ 24 గంటలు", "customer_called": "పేషెంట్",
          "paper_called": "ఓపీ చీటీ",
          "people": [{"name": n, "what": w, "days": d, "hours": h, "minutes": 10, "fee": f, "room": r, "note": ""} for n, w, d, h, f, r in (
              ("డాక్టర్ రవి", "ఎముకలు, కీళ్ళు", "సోమ - శని", "9:00 - 13:00, 17:00 - 20:00", 300, "2"), ("డాక్టర్ సునీత", "స్త్రీల వైద్యం", "సోమ - శని", "10:00 - 13:00", 400, "3"),
              ("డాక్టర్ సురేష్", "జనరల్", "రోజూ", "9:00 - 20:00", 200, "1"), ("డాక్టర్ అనిల్", "పిల్లలు", "సోమ - శని", "17:00 - 20:00", 300, "4"))],
          "facts": [{"label": "లోపల ఉన్నవి", "value": "ల్యాబ్, ఎక్స్‌రే, మందుల షాపు"}]}


# ------------------------------------------------------------------- the case --
def is_care(file: dict[str, Any]) -> bool:
    kind = business_kit.sub(file.get("kind") or "")
    return bool(kind and "9" in [str(f) for f in kind.get("flows") or []])


_WEEK = [r"సోమ|\bmon|सोम", r"మంగళ|\btue|मंगल", r"బుధ|\bwed|बुध", r"గురు|\bthu|गुरु", r"శుక్ర|\bfri|शुक्र", r"శని|\bsat|शनि", r"ఆది|\bsun|रवि|इतवार"]


def sits_on(days: str) -> set[int]:
    """The weekdays (0 = Monday) a doctor sits, from the words the hospital used; not to be read = every day."""
    text = days.casefold()
    found = sorted((m.start(), i) for i, w in enumerate(_WEEK) for m in re.finditer(w, text))
    every = set(range(7))
    if not found:
        return every
    if re.search(r"సెలవు|తప్ప|మూసి|closed|except|holiday|छुट्टी|छोड़", text):
        return every - {i for _, i in found}
    if len(found) == 2 and re.search(r"-|–|నుంచి|నుండి|వరకు|\bto\b|से|तक", text):
        a, b = found[0][1], found[1][1]
        return {(a + k) % 7 for k in range((b - a) % 7 + 1)}
    return {i for _, i in found}


def new_visit() -> dict[str, Any]:
    return {"op": None, "op_state": "", "near": False, "arrived": False, "paid": "", "measured": [], "findings": "", "tests": [], "medicines": [], "advice": [], "danger": [],
            "back": 0, "rx": "", "given": None}


def new_case() -> dict[str, Any]:
    return {"name": "", "age": "", "trouble": "", "since": "", "level": None, "allergy": "", "more": [], "visits": [new_visit()], "day": 0, "passed": 0, "days": [], "asks": [], "standing": [], "emergency": [], "well": False}


def _same(a: str, b: str) -> bool:
    x, y = (" ".join(re.findall(r"[\w\u0900-\u0d7f]+", s.casefold())) for s in (a, b))
    return bool(x and y) and (x == y or x in y or y in x or (re.findall(r"\d+", x) == re.findall(r"\d+", y) and difflib.SequenceMatcher(None, x, y).ratio() > 0.88))


def course(case: dict[str, Any]) -> dict[str, Any]:
    """The visit whose prescription they live by now (a newer visit may still wait for its own)."""
    return next((v for v in reversed(case["visits"]) if v["rx"] == "done"), case["visits"][-1])


def due(case: dict[str, Any]) -> list[dict[str, Any]]:
    """Medicines of this very day at home, as the doctor wrote them."""
    return [m for m in course(case)["medicines"] if course(case)["rx"] == "done" and not m.get("stopped") and m["a_day"] > 0 and case["day"] < (m["days"] or 1)]


def at_home(case: dict[str, Any]) -> bool:
    v = case["visits"][-1]
    return v["rx"] == "done" and (bool(v["given"]) or not v["medicines"])


def back_now(case: dict[str, Any]) -> bool:
    v = case["visits"][-1]
    return at_home(case) and bool(v["back"]) and case["day"] >= v["back"]


def rx_open(visit: dict[str, Any], te: bool = True) -> list[str]:
    """What a prescription cannot go out without."""
    out = []
    for m in visit["medicines"]:
        lacks = [w for ok, w in ((m["when"] or m["a_day"] == 0, "ఎప్పుడు" if te else "when"), (m["days"] or m["a_day"] == 0, "ఎన్ని రోజులు" if te else "how many days")) if not ok]
        if lacks:
            out.append(f"{m['name']}: {', '.join(lacks)}")
    return out


def waiting(case: dict[str, Any], side: str) -> list[dict[str, Any]]:
    """The questions that wait for this person's answer, the urgent first."""
    return sorted((a for a in case["asks"] if a["state"] == "open" and a.get("to", "doctor") == side), key=lambda a: not a.get("urgent"))


def _free(case: dict[str, Any]) -> bool:
    """No patient sits with the doctor."""
    v = case["visits"][-1]
    return not (v["arrived"] and v["rx"] != "done")


def first_for_doctor(case: dict[str, Any]) -> Optional[dict[str, Any]]:
    """The question he hears now: one from home waits while a patient sits with him, unless it is urgent; the hospital's own people never wait."""
    return next((a for a in waiting(case, "doctor") if _free(case) or a.get("urgent") or a["from"] != "patient"), None)


def box(case: dict[str, Any], side: str, language: str) -> list[dict[str, Any]]:
    """What waits for one tap of the doctor (or the assistant): who asks what, how it stands, and an answer ready when there is one."""
    te, out = language == "te", []
    for a in waiting(case, side):
        if side == "doctor" and not (_free(case) or a.get("urgent") or a["from"] != "patient"):
            continue
        about = [", ".join(x for x in (case["name"], case["age"]) if x)]
        if a["from"] == "patient" and at_home(case):
            last = case["days"][-1] if case["days"] else {}
            about += [f"ఇంట్లో {case['day'] + 1}వ రోజు" if te else f"day {case['day'] + 1} at home", (f"నొప్పి {last['level']}/10" if te else f"{last['level']}/10") if last.get("level") is not None else ""]
        now = ", ".join(m["name"] for m in due(case)) if side == "doctor" else ""
        out.append({"id": a["id"], "who": SIDES[a["from"]]["te" if te else "en"], "about": " · ".join(x for x in about if x), "taking": now, "words": a["words"], "draft": a.get("draft") or "",
                    "urgent": bool(a.get("urgent")), "can_pass": side == "doctor" and may_pass(a)})
    return out


def guide(case: dict[str, Any], side: str, language: str) -> Optional[dict[str, Any]]:
    """The next natural step of the practice: somebody else speaks, or time passes. None = the talk itself goes on."""
    v, te = case["visits"][-1], language == "te"

    def to(who: str, words_te: str, words_en: str) -> Optional[dict[str, Any]]:
        return None if who == side else {"side": who, "time": False, "words": words_te if te else words_en}

    def pass_(words_te: str, words_en: str) -> dict[str, Any]:
        return {"side": "patient", "time": True, "words": words_te if te else words_en}

    if first_for_doctor(case):
        return to("doctor", "డాక్టర్‌గా జవాబు చెప్పండి", "Answer as the doctor")
    if waiting(case, "helper"):
        return to("helper", "అసిస్టెంట్‌గా జవాబు చెప్పండి", "Answer as the assistant")
    answered = next((a for a in case["asks"] if a["state"] == "answered"), None)
    if answered:
        return to(answered["from"], "వచ్చిన జవాబు చూడండి", "See the answer that came")
    if case["well"]:
        return to("patient", "పేషెంట్‌కి చెప్పే మాట వినండి", "Hear what the patient is told") if not case.get("told_well") else to("manager", "మేనేజ్‌మెంట్‌గా చూడండి", "See it as the management")
    if v["op_state"] != "done":
        return to("patient", "మళ్ళీ పేషెంట్‌గా మాట్లాడండి", "Speak as the patient again")
    if not v["near"] and not v["arrived"]:
        return pass_("వంతు దగ్గర పడేదాకా ముందుకు", "Go on until the turn is near")
    if not v["arrived"]:
        return to("desk", "హాస్పిటల్‌కి వచ్చారు: ఓపీ డెస్క్‌గా మాట్లాడండి", "They have come: speak as the OP desk")
    if v["rx"] != "done":
        if any(t["state"] == "asked" for t in v["tests"]):
            return to("lab", "ల్యాబ్‌గా మాట్లాడండి", "Speak as the lab")
        return to("doctor", "డాక్టర్‌గా మాట్లాడండి", "Speak as the doctor")
    if v["medicines"] and not v["given"]:
        return to("shop", "మందుల షాపుగా మాట్లాడండి", "Speak as the medical shop")
    if back_now(case):
        return to("patient", "మళ్ళీ చూపించుకునే రోజు: పేషెంట్‌గా మాట్లాడండి", "The day to come back: speak as the patient")
    if side != "patient" and case.get("home_told") != len(case["visits"]):
        return to("patient", "ఇంటికి వెళ్ళారు: పేషెంట్‌గా మాట్లాడండి", "At home now: speak as the patient")
    return pass_("ఒక రోజు ముందుకు", "One day later")


def clock(case: dict[str, Any]) -> datetime:
    """The practice's own now, in India: the days that were passed over count."""
    return st._now() + timedelta(hours=5, minutes=30, days=case.get("passed") or 0)


def place_words(file: dict[str, Any]) -> str:
    rows = [f"- {p['name']}: {p['what'] or '-'} | days {p['days'] or 'not told'} | hours {p['hours'] or 'not told'} | fee {'₹' + str(p['fee']) if p['fee'] else 'not told'} | room {p['room'] or 'not told'}" for p in file["people"]]
    rows += [f"- {t['name']}: {'₹' + str(t['price']) if t['price'] else 'price not told'}" for t in file["things"]] + [f"- {f['label']}: {f['value']}" for f in file["facts"]]
    return (f"THE PLACE: {file['name']}, {join_talk.place(file)}; open: {file['hours'] or 'not told'}.\n" + "\n".join(rows))


def _medicine(m: dict[str, Any]) -> str:
    return ", ".join(x for x in (m["name"], m["when"] or ("only when needed" if m["a_day"] == 0 else "when: not said"), m["food"], f"{m['days']} days" if m["days"] else "", m["note"],
                                 "STOPPED by the doctor" if m.get("stopped") else "") if x)


def case_words(case: dict[str, Any], side: str) -> str:
    """THE CASE as this person may see it: the shop no findings, the lab only its tests, the management no illness."""
    v, n = case["visits"][-1], len(case["visits"])
    who = f"{case['name'] or 'name not told'}, {case['age'] or 'age not told'}"
    out = [f"Now it is {clock(case):%A, %Y-%m-%d, %H:%M} (24 hours).", f"THE CASE: {who}" + (f"; visit {n}" if n > 1 else "") + f". Where they are now: {stage(case)}"]
    if side in ("patient", "desk", "doctor"):
        out.append(f"- trouble: {case['trouble'] or 'not told yet'}; since: {case['since'] or '-'}" + (f"; {case['level']} of 10 at the start" if case["level"] is not None else ""))
    if side in ("patient", "doctor"):
        out += [f"- {m['label']}: {m['value']}" for m in case["more"]]
    if side in ("patient", "doctor", "shop"):
        out.append(f"- allergy to a medicine: {case['allergy'] or 'nobody asked yet'}")
    if v["op"] and side != "manager":
        op = v["op"]
        out.append(f"- OP slip ({'yes said' if v['op_state'] == 'done' else 'waits for their yes'}): number {op['turn']['number']}, {op['doctor']}, estimated {op['turn']['at']}, fee "
                   f"{'₹' + str(op['fee']) if op['fee'] else 'not told'}; " + ("in the hospital now" if v["arrived"] else "their turn is near, they should start" if v["near"] else f"{op['turn']['ahead']} before them")
                   + f"; fee {'paid ' + v['paid'] if v['paid'] else 'not paid yet'}")
    if side in ("desk", "doctor", "patient") and v["arrived"]:
        out.append("- measured: " + ("; ".join(f"{m['label']} {m['value']}" for m in v["measured"]) or "nothing yet"))
    if side in ("doctor", "lab", "patient") and v["tests"]:
        out += [f"- test {t['name']}: " + (f"done, the report says: {t['result']}" if t["state"] == "done" and side != "patient" else "done, the report is with the doctor" if t["state"] == "done" and v["rx"] != "done"
                else f"done: {t['result']}" if t["state"] == "done" else "asked by the doctor, not done yet") for t in v["tests"]]
    if side == "doctor" or (side == "patient" and v["rx"] == "done"):
        out += [f"- the doctor found: {v['findings']}"] if v["findings"] else []
    now = v if v["rx"] == "done" or side == "doctor" else course(case)
    if side in ("doctor", "patient", "shop") and (side == "doctor" or now["rx"] == "done"):
        state = "the doctor said yes" if now["rx"] == "done" else "waits for the doctor's yes" if now["rx"] == "open" else "not finished"
        if now["medicines"] or now["advice"] or now["back"]:
            out.append(f"- PRESCRIPTION ({state}): " + ("; ".join(_medicine(m) for m in now["medicines"]) or "no medicine"))
            if side != "shop":
                out += [f"- advice: {'; '.join(now['advice'])}"] if now["advice"] else []
                out += [f"- the doctor's danger signs: {'; '.join(now['danger'])}"] if now["danger"] else []
                out += [f"- to come back {now['back']} days after the visit"] if now["back"] else []
        if side == "doctor" and n > 1:
            old = case["visits"][-2]
            out.append("- earlier visit: " + (old["findings"] or "-") + " | " + ("; ".join(_medicine(m) for m in old["medicines"]) or "no medicine"))
            out.append("- the days at home in short: " + in_short(case))
    if side == "manager":
        fees = [x["op"]["fee"] for x in case["visits"] if x["op"] and x["paid"]]
        sold = sum(x["given"]["total"] for x in case["visits"] if x["given"])
        out.append(f"- money: OP fees paid ₹{sum(fees)} ({len(fees)} visits), medical shop ₹{sold}, together ₹{sum(fees) + sold}")
    if side in ("shop", "patient") and v["given"]:
        out.append(f"- medicines given: {'; '.join(' '.join(x for x in (g['name'], g['count'], '₹' + str(g['rupees']) if g['rupees'] else '') if x) for g in v['given']['lines'])}; total ₹{v['given']['total']} {v['given']['paid_by']}")
    if side in ("patient", "doctor") and at_home(case):
        out.append(f"- at home, day {case['day'] + 1}. Due today: " + ("; ".join(_medicine(m) for m in due(case)) or "no medicine any more"))
    if side in ("patient", "doctor") and case["days"]:
        out.append("- days at home: " + " | ".join(day_words(d) for d in case["days"][-14:]))
    if side == "helper":  # the question and what is prescribed; not the illness
        out.append(f"- medicines on the prescription: {'; '.join(_medicine(m) for m in course(case)['medicines']) or 'none'}")
    for a in case["asks"][-5:]:
        if side in ("doctor", a["from"]) or side == "helper" and a.get("to") == "helper":
            asked = f"- {SIDES[a['from']]['en']} asked {'the assistant' if a.get('to') == 'helper' else 'the doctor'}{' (URGENT)' if a.get('urgent') else ''}: {a['words']} -> "
            out.append(asked + (f"answered by {'the assistant' if a.get('by') == 'helper' else 'the doctor'}: {a['answer']}" if a["answer"] else "no answer yet" + (
                f"; an answer is ready for the doctor's yes: {a['draft']}" if side == "doctor" and a.get("draft") else "")))
    if side in ("patient", "doctor"):
        out += [f"- the doctor's standing word, asked about {w['about']}: " + (w["words"] or "the assistant answers it (tell_doctor to helper)") for w in case.get("standing") or []]
    if side == "manager":
        out.append(f"- questions without an answer: {sum(a['state'] == 'open' for a in case['asks'])}; answered by the assistant: {sum(a.get('by') == 'helper' for a in case['asks'])}; days reported from home: {len(case['days'])}; visits: {n}")
    out += [f"- EMERGENCY was called: {e}" for e in case["emergency"][-2:]] if side in ("desk", "doctor", "manager") else []
    if case["well"]:
        out.append("- THE DOCTOR SAID: well, the treatment is over.")
    return "\n".join(out)


def in_short(case: dict[str, Any]) -> str:
    """The days since the last visit, worked out here so that the doctor hears them as they were."""
    n = len(case["visits"])
    rows, old = [d for d in case["days"] if d["visit"] == n - 1], case["visits"][-2]
    levels = [x for x in (case["level"], *(d.get("level") for d in rows)) if x is not None]
    stopped = ", ".join(m["name"] for m in old["medicines"] if m.get("stopped"))
    return (f"{len(rows)} days told; " + (f"from {levels[0]} to {levels[-1]} of 10; " if len(levels) > 1 else "") + f"a medicine was missed on {sum(d.get('medicine') in ('some', 'missed') for d in rows)} days; "
            f"advice done on {sum(d.get('advice') == 'done' for d in rows)} days; stopped by the doctor meanwhile: {stopped or 'nothing'}")


def day_words(d: dict[str, Any]) -> str:
    return ", ".join(x for x in (f"day {d['day'] + 1}", f"{d['level']} of 10" if d.get("level") is not None else "", {"taken": "medicine taken", "some": "some medicine missed", "missed": "medicine missed"}.get(d.get("medicine") or "", ""),
                                 d.get("why_missed") and f"because {d['why_missed']}", {"done": "advice done", "not_done": "advice not done"}.get(d.get("advice") or "", ""), d.get("words")) if x)


def stage(case: dict[str, Any]) -> str:
    v = case["visits"][-1]
    return ("well" if case["well"] else "at home, in treatment" if at_home(case) else "at the medical shop" if v["rx"] == "done" else "in the lab" if any(t["state"] == "asked" for t in v["tests"]) else
            "in the hospital, with the doctor" if v["arrived"] else "at home with an OP number, coming to the hospital" if v["op_state"] == "done" else "at home, no OP number yet")


# ------------------------------------------------------------------- the papers --
def papers(case: dict[str, Any], file: dict[str, Any], side: str, language: str) -> list[dict[str, Any]]:
    """What this person may open now, newest first."""
    te, out = language == "te", []
    who = [("పేషెంట్" if te else "Patient", ", ".join(x for x in (case["name"], case["age"]) if x) or "-")]
    for i, v in enumerate(case["visits"]):
        mine = lambda kind, title, state, rows, note="": out.append(  # noqa: E731
            {"which": kind, "id": f"{kind}{i}", "title": title, "place": file["name"], "state": state, "rows": [{"left": a, "right": b} for a, b in who + rows if b], "note": note})
        op = v["op"]
        if op and side in ("patient", "desk", "doctor"):
            mine("op", file["paper_called"] or ("ఓపీ చీటీ" if te else "OP slip"), v["op_state"], [
                ("డాక్టర్" if te else "Doctor", " · ".join(x for x in (op["doctor"], op["what"]) if x)), (op["turn"]["called"], str(op["turn"]["number"])), ("అంచనా సమయం" if te else "Estimated time", op["turn"]["at"]),
                ("దేనికి" if te else "For", case["trouble"]), ("రూమ్" if te else "Room", op["room"]),
                ("ఫీజు" if te else "Fee", (f"₹{op['fee']}" if op["fee"] else ("అక్కడ చెప్తారు" if te else "they will tell you there")) + ((" (ఇచ్చారు)" if te else " (paid)") if v["paid"] else ""))],
                 "సమయం అంచనా మాత్రమే. ముందున్నవాళ్ళని బట్టి మారుతుంది." if te else "The time is an estimate; it can change with the patients before you.")
        if side in ("patient", "doctor", "lab"):
            done = [t for t in v["tests"] if t["state"] == "done"]
            if done and (side != "patient" or v["rx"] == "done"):
                mine("report", "రిపోర్ట్" if te else "Report", "done", [(t["name"], t["result"]) for t in done], "దీని అర్థం డాక్టర్ చెప్తారు." if te else "The doctor will tell you what it means.")
        if v["rx"] == "done" and side in ("patient", "doctor", "shop") or v["rx"] == "open" and side == "doctor":
            mine("prescription", "మందుల చీటీ" if te else "Prescription", v["rx"], [
                ("డాక్టర్" if te else "Doctor", op["doctor"] if op else ""),
                *((m["name"], " · ".join(x for x in (m["when"] or ("అవసరమైతేనే" if te else "only when needed"), m["food"], (f"{m['days']} రోజులు" if te else f"{m['days']} days") if m["days"] else "", m["note"],
                                                     ("డాక్టర్ ఆపమన్నారు" if te else "stopped by the doctor") if m.get("stopped") else "") if x)) for m in v["medicines"]),
                *([] if side == "shop" else [*((("సలహా" if te else "Advice"), a) for a in v["advice"]), *((("వెంటనే రావాల్సింది" if te else "Come at once if"), a) for a in v["danger"]),
                                             ("మళ్ళీ రావడం" if te else "Come back", (f"{v['back']} రోజుల తర్వాత" if te else f"after {v['back']} day(s)") if v["back"] else "")])],
                 "డాక్టర్ చెప్పినట్టే. మోతాదు మార్చాలంటే డాక్టర్‌నే అడగండి." if te else "As the doctor said. Only the doctor can change it.")
        if v["given"] and side in ("patient", "shop"):
            mine("bill", "మందుల బిల్లు" if te else "Medicine bill", "done", [
                *((", ".join(x for x in (g["name"], g["count"]) if x), f"₹{g['rupees']}" if g["rupees"] else ("ఇచ్చారు" if te else "given")) for g in v["given"]["lines"]), ("మొత్తం" if te else "Total", f"₹{v['given']['total']} {v['given']['paid_by']}".strip() if v["given"]["total"] else v["given"]["paid_by"])])
    return out[::-1]


# --------------------------------------------------------------- what they told --
class CaseError(ValueError):
    """Told to the model, which puts it right in the same turn."""


def _number(value: Any, known: str, top: int) -> Optional[int]:
    n = st._int(value, -1)
    return n if 0 <= n <= top and join_talk.said_number(n, known) else None


_PERIOD = re.compile(r"వారం|వారాల|నెల|పక్షం|రేపు|ఎల్లుండి|हफ़्त|हफ्त|महीन|कल|परसों|\b(?:week|month|tomorrow|vaaram|varam|nela)", re.IGNORECASE)


def _days(value: Any, known: str, top: int = 365) -> int:
    """Days as said: "a week" is 7 though nobody said 7."""
    n = st._int(value)
    return n if 0 < n <= top and (join_talk.said_number(n, known) or bool(_PERIOD.search(known))) else 0


def as_said(name: str, known: str) -> str:
    """The medicine's name in the doctor's own letters (the model once dropped one), or "" when its strength is not what was said."""
    said, n = re.findall(r"[^\s.,;!?।]+", known), len(name.split())
    near = max((" ".join(said[i:i + n]) for i in range(len(said) - n + 1)), key=lambda w: difflib.SequenceMatcher(None, w.casefold(), name.casefold()).ratio(), default="")
    if near and difflib.SequenceMatcher(None, near.casefold(), name.casefold()).ratio() > 0.85:
        name = near
    return name if all(join_talk.said_number(int(d), known) for d in re.findall(r"\d+", name)) else ""


def tell(case: dict[str, Any], given: dict[str, Any], known: str) -> tuple[dict[str, Any], list[str]]:
    out, refused = dict(case), []
    name = st._text(given.get("name"), 60)
    if name:
        name = st.only_told([{"label": "patient name", "value": name}], known)[0]["value"]
        if name:
            out["name"] = name
        else:
            refused.append("the patient's name: nobody said it, ask")
    age = st._text(given.get("age"), 30)
    if age:
        age = st.only_told([{"label": "age", "value": age}], known)[0]["value"]
        out["age"] = age or out["age"]
        refused += [] if age else ["the age: nobody said it, ask"]
    for key, limit in (("trouble", 200), ("since", 60), ("allergy", 120)):
        out[key] = st._text(given.get(key), limit) or out[key]
    if given.get("level") is not None:
        level = _number(given["level"], known, 10)
        out["level"] = level if level is not None else out["level"]
    fresh = st.details_of(given.get("more"))
    out["more"] = ([m for m in out["more"] if m["label"].casefold() not in {f["label"].casefold() for f in fresh}] + [f for f in fresh if f["value"]])[-12:]
    return out, refused


def op_slip(case: dict[str, Any], file: dict[str, Any], given: dict[str, Any], language: str, now: datetime) -> dict[str, Any]:
    who = next((p for p in file["people"] if _same(join_talk._TITLE.sub("", p["name"]), join_talk._TITLE.sub("", st._text(given.get("doctor"), 60)))), None)
    if who is None:
        raise CaseError(f"No such doctor here. The doctors: {', '.join(p['name'] for p in file['people'])}.")
    if not case["trouble"]:
        raise CaseError("First learn what is wrong and write it with `tell`.")
    lacks = [w for k, w in (("name", "the patient's name"), ("age", "the age")) if not case[k]]
    if lacks:  # a slip without them let a yes go nowhere (real model 2026-12-25)
        raise CaseError(f"THE CASE has not {' and '.join(lacks)}. If they told it already, write it with `tell` now and call `op_slip` again; else ask only for that.")
    visits = list(case["visits"])
    if visits[-1]["rx"] == "done":
        visits.append(new_visit())
    elif visits[-1]["op_state"] == "done":
        raise CaseError("They have an OP number for this visit already; it stands in THE CASE.")
    try:
        ends = datetime.strptime(f"{given.get('day')} {given.get('ends')}", "%Y-%m-%d %H:%M").replace(tzinfo=now.tzinfo)
    except ValueError:
        raise CaseError("Give the day as YYYY-MM-DD and the hours as HH:MM, 24 hours, from this doctor's own sitting.") from None
    if ends.weekday() not in sits_on(who["days"]):
        raise CaseError(f"{who['name']} does not sit on {ends:%A} ({who['days']}). Take the next day he does, and say why.")
    said = {int(h) for h in re.findall(r"(?<![\d:.])\d{1,2}(?!\d)", who["hours"].translate(st._DIGITS))}
    asked = {int(h) for t in (given.get("starts"), given.get("ends")) for h in re.findall(r"^\d{1,2}", str(t or ""))}
    if len(said) > 1 and any(h not in said and (h % 12 or 12) not in said for h in asked):  # a number at 10:45 at night (real model 2026-12-25)
        raise CaseError(f"{who['name']} sits {who['hours']}: `starts` and `ends` are one of these sittings, in 24 hours. If today's is over, take the next.")
    minutes = who["minutes"] or 10
    try:
        begins = max(now, datetime.strptime(f"{given.get('day')} {given.get('starts')}", "%Y-%m-%d %H:%M").replace(tzinfo=now.tzinfo))
    except ValueError:
        raise CaseError("Give the day as YYYY-MM-DD and `starts` as HH:MM, 24 hours.") from None
    room = int((ends - begins).total_seconds() // 60 // minutes) - 1  # who comes last must still be seen
    if room < 1:
        raise CaseError("That sitting is over or full. Take this doctor's next one and say so.")
    had = (visits[-1]["op"] or {}).get("turn")
    turn = st.turn_of({"called": "ఓపీ నంబర్" if language == "te" else "OP number", "day": given.get("day"), "starts": given.get("starts"), "ahead": min(room, random.randint(3, 8)), "minutes_each": minutes}, now, language, had)
    if turn is None:
        raise CaseError("Give the day as YYYY-MM-DD and `starts` as HH:MM, 24 hours.")
    visits[-1] = {**visits[-1], "op": {"doctor": who["name"], "what": who["what"], "fee": who["fee"], "room": who["room"], "turn": turn}, "op_state": "open"}
    return {**case, "visits": visits}


def exam(case: dict[str, Any], given: dict[str, Any], known: str) -> tuple[dict[str, Any], list[str]]:
    """Only the doctor's own words: a medicine nobody named is not written, its days and times stay open."""
    v, refused = dict(case["visits"][-1]), []
    out = {**case, "allergy": st._text(given.get("allergy"), 120) or case["allergy"]}
    v["findings"] = st._text(given.get("findings"), 400) or v["findings"]
    for text in (st._text(t, 80) for t in given.get("tests") or [] if isinstance(t, str)):
        if text and not any(_same(t["name"], text) for t in v["tests"]):
            v["tests"] = [*v["tests"], {"name": text, "state": "asked", "result": ""}][:12]
    allergic = [w for w in re.findall(r"[\w\u0900-\u0d7f]+", out["allergy"].casefold()) if len(w) > 3]
    for row in given.get("medicines") or []:
        name = st._text(row.get("name"), 80) if isinstance(row, dict) else ""
        if not name:
            continue
        name = as_said(name, known) or name
        old = next((m for m in v["medicines"] if _same(m["name"], name)), None)
        if old is None and (not join_talk.said_name(name, known) or not as_said(name, known)):
            refused.append(f"{name}: the doctor did not name it")
            continue
        if any(w[:5] in name.casefold() for w in allergic) and row.get("allergy_ok") is not True:
            refused.append(f"{name}: THE CASE says allergy: {out['allergy']}. Tell the doctor that now; write it only when the doctor still wants it (allergy_ok)")
            continue
        many = st._int(row.get("a_day"), -1)
        fresh = {"when": st._text(row.get("when"), 60), "food": st._text(row.get("food"), 40), "note": st._text(row.get("note"), 100), "days": _days(row.get("days"), known)}
        made = {**(old or {"name": name, "when": "", "food": "", "note": "", "days": 0, "a_day": 1}), **{k: x for k, x in fresh.items() if x}}
        made["a_day"] = many if 0 <= many <= 8 else made["a_day"]
        v["medicines"] = [made if m is old else m for m in v["medicines"]] if old else [*v["medicines"], made][:12]
    for key, field in (("advice", "advice"), ("danger", "danger_signs")):
        for text in (st._text(t, 160) for t in given.get(field) or [] if isinstance(t, str)):
            if text and not join_talk.told_of(text, known):
                refused.append(f"\"{text[:40]}\": the doctor did not say that")
            elif text and text not in v[key]:
                v[key] = [*v[key], text][:8]
    v["back"] = _days(given.get("back_in_days"), known, 400) or v["back"]
    for gone in (st._text(t, 80) for t in given.get("take_out") or [] if isinstance(t, str)):
        v["medicines"] = [m for m in v["medicines"] if not _same(m["name"], gone)]
        v["tests"] = [t for t in v["tests"] if t["state"] == "done" or not _same(t["name"], gone)]
        v["advice"] = [a for a in v["advice"] if not _same(a, gone)]
    if v["rx"] == "open":
        v["rx"] = ""  # changed: it is laid out again before the yes
    return {**out, "visits": [*case["visits"][:-1], v]}, refused


def _with(case: dict[str, Any], **change: Any) -> dict[str, Any]:
    return {**case, "visits": [*case["visits"][:-1], {**case["visits"][-1], **change}]}


def today(case: dict[str, Any], given: dict[str, Any], known: str) -> dict[str, Any]:
    row = {**next((d for d in case["days"] if d["day"] == case["day"] and d["visit"] == len(case["visits"])), {}), "day": case["day"], "visit": len(case["visits"])}
    level = _number(given.get("level"), known, 10) if given.get("level") is not None else None
    row.update({k: x for k, x in {"medicine": given.get("medicine") if given.get("medicine") in ("taken", "some", "missed") else "", "advice": given.get("advice") if given.get("advice") in ("done", "not_done") else "",
                                  "why_missed": st._text(given.get("why_missed"), 120), "words": st._text(given.get("words"), 160)}.items() if x})
    if level is not None:
        row["level"] = level
    return {**case, "days": [d for d in case["days"] if (d["day"], d["visit"]) != (row["day"], row["visit"])] + [row]}


_MEDICINE = re.compile(r"మందు|మాత్ర|టాబ్లె|ట్యాబ్లె|బిళ్ళ|సిరప్|డోసు|డోస్|మోతాదు|ఇంజెక్ష|క్యాప్సూ|చుక్కల|ఆయింట్|వేసుకో|వేసుకు|వాడం|వాడొ|వాడు|వాడకం|మింగ|\b(?:medicine|tablet|pill|dose|syrup|injection|capsule|drops|ointment)|दवा|दवाई|गोली|सिरप|खुराक|इंजेक्शन", re.IGNORECASE)
_DECIDES = re.compile(r"ఆప|మానే|మానం|మానొ|మానక|ొద్దు|వద్దు|కండి|అవసరం\s*లే|అక్కర|మొదలు|డబుల్|సగం|రెండు|మూడు|నాలుగు|ఎక్కువ|తక్కువ|పెంచ|తగ్గించ|ఇప్పుడ|వెంటనే|ఒకేసారి|వేరే|బదులు|కొత్త|"
                      r"\b(?:stop|skip|double|half|more|less|now|instead|another|two|three|start|don't|not)\b|बंद|मत|नहीं|दो\s|तीन|दोगु|आध|अभी|ज़्यादा|ज्यादा|कम|दूसर|शुरू", re.IGNORECASE)
# Words that may stand around what is written: how to take it as the doctor wrote, or to come. Anything else about a medicine is a decision.
_AS_WRITTEN = re.compile(r"^(?:డాక్ట|గారు|రాసి|రాశా|చెప్ప|అలాగ|ప్రకా|అన్న|భోజ|తిన్|తిన|తర్వ|ముందు|తరువ|రోజు|రోజూ|ఉదయ|మధ్యా|సాయం|రాత్|వేసుక|వాడం|వాడు|మాత్ర|మందు|టాబ్|సిరప|అండి|మీరు|ఆ$|ఈ$|ఒక$|వచ్చి|చూపి|రండి|తగ్గక|తగ్గలే|ఒకసా|మాత్ర|only|take|after|before|food|the|doctor|wrote|as|come|show|it|medicine|tablet|खाने|बाद|पहले|डॉक्टर|लिख|दवा|गोली|जैसा|लें)", re.IGNORECASE)
_STOPS_IT = re.compile(r"ఆపే|ఆపమ|ఆపండి|మానే|మానమ|మానండి|\bstop\b|बंद\s*कर", re.IGNORECASE)
_NOT_STOP = re.compile(r"ఆపొద్ద|ఆపవద్ద|ఆపకం|ఆపకు|ఆపక్క|మానొద్ద|మానవద్ద|మానకం|మానకు|\b(?:do not|don't|never) stop\b|बंद\s*(?:न|मत)", re.IGNORECASE)
COME = {"te": "వచ్చి ఒకసారి చూపించుకోండి.", "hi": "एक बार आकर दिखा दीजिए।", "en": "Please come once and get it checked."}


def _names(case: dict[str, Any]) -> list[str]:
    return [w[:5] for v in case["visits"] for m in v["medicines"] for w in re.findall(r"[^\W\d_]{4,}", m["name"].casefold())]


def of_medicine(words: str, case: dict[str, Any]) -> bool:
    low = words.casefold()
    return bool(_MEDICINE.search(low) or _DRUGS.search(low) or any(n in low for n in _names(case)))


def as_written(words: str, case: dict[str, Any]) -> bool:
    """Says nothing about a medicine but what the doctor wrote. Fails closed: a word that is not known here is a decision."""
    v = course(case)
    written = " ".join([*(_medicine(m) for m in v["medicines"] if not m.get("stopped")), *v["advice"], *(w["words"] for w in case.get("standing") or [])]).casefold()
    if _DECIDES.search(words) or any(not re.search(rf"(?<!\d){n}(?!\d)", written) for n in re.findall(r"\d+", words.translate(st._DIGITS))):
        return False
    return all(_AS_WRITTEN.match(w) or w[:4] in written for w in re.findall(r"[a-z\u0900-\u0d7f]+", words.casefold()))


def only_the_doctor(words: str, asked: str, case: dict[str, Any]) -> bool:
    """These words, or what they answer, are about a medicine, and they are more than what stands on the prescription."""
    return (of_medicine(words, case) or of_medicine(asked, case)) and not as_written(words, case)


def draft_of(value: Any, asked: str, case: dict[str, Any], language: str = "te") -> str:
    """The answer laid ready for the doctor's yes. What is not surely his own words becomes the one that is always right: come and show it."""
    draft = st._text(value, 240)
    known = " ".join([*(_medicine(m) for m in course(case)["medicines"]), *course(case)["advice"], str(course(case)["back"]), *(w["words"] for w in case.get("standing") or [])])
    if not draft or only_the_doctor(draft, asked, case) or any(not re.search(rf"(?<!\d){n}(?!\d)", known) for n in re.findall(r"\d+", draft.translate(st._DIGITS))):
        return COME.get(language, COME["en"])
    return draft


def may_pass(ask: dict[str, Any]) -> bool:
    """The assistant may answer it: from a patient, not worse, and not sent back by the assistant already."""
    return ask["from"] == "patient" and not ask.get("urgent") and not ask.get("back")


def ask_for(case: dict[str, Any], side: str, to: str, words: str, draft: str, urgent: bool) -> dict[str, Any]:
    before = next((a for a in case["asks"] if a["state"] == "open" and a["from"] == side and a.get("to", "doctor") == to), None)
    if before:  # one question holds all they told: an answer to the first must not leave the second waiting (real model 2026-12-25)
        same = _same(before["words"], words)
        if not same:  # an answer to the last part must not close the first; a new id, so that a yes to what he saw before is not taken for this
            draft = COME["te"] if draft and re.search(r"[\u0c00-\u0c7f]", draft) else COME["hi"] if draft and re.search(r"[\u0900-\u097f]", draft) else COME["en"] if draft else ""
        words, urgent = before["words"] if same else f"{before['words']}; {words}"[:600], urgent or bool(before.get("urgent"))
        before_was = [*(before.get("was") or []), *([before["draft"]] if before.get("draft") else [])]
    else:
        same, before_was = False, []
    row = {"id": before["id"] if before and same else f"q{case.get('asked', 0) + 1}", "was": before_was[-6:], "from": side, "to": to, "words": words, "draft": draft, "urgent": urgent, "answer": "", "by": "", "state": "open", "day": case["day"]}
    return {**case, "asked": case.get("asked", 0) + (0 if before and same else 1), "asks": [*(a for a in case["asks"] if a is not before), row][-12:]}


def which_ask(case: dict[str, Any], side: str, who: Any = "", aim: str = "") -> dict[str, Any]:
    rows = waiting(case, side)
    hit = next((a for a in rows if a["id"] == aim), None) if aim else next((a for a in rows if a["from"] == who), None) or (rows[0] if rows else None)
    if hit is None:
        raise CaseError("No question is waiting.")
    return hit


def _stand(case: dict[str, Any], about: str, words: str) -> dict[str, Any]:
    return {**case, "standing": [*(w for w in case.get("standing") or [] if w["about"] != about), {"about": about, "words": words}][-8:]} if about else case


def answer(case: dict[str, Any], ask: dict[str, Any], words: str, by: str, *, te: bool = True, come: bool = False, stop: Optional[list[str]] = None, standing: str = "") -> dict[str, Any]:
    done = {**ask, "answer": words + ((" (పేషెంట్ రావాలి)" if te else " (the patient should come)") if come else ""), "by": by, "state": "answered"}
    live = course(case)
    visits = [{**x, "medicines": [{**m, "stopped": True} if any(_same(m["name"], s) for s in stop or []) else m for m in x["medicines"]]} if x is live else x for x in case["visits"]]
    return _stand({**case, "visits": visits, "asks": [done if a is ask else a for a in case["asks"]]}, standing, words)


def _dropped(ask: dict[str, Any]) -> dict[str, Any]:
    """The ready answer is off; it stays known as one that nobody said yes to."""
    return {"draft": "", "was": [*(ask.get("was") or []), *([ask["draft"]] if ask.get("draft") else [])][-6:]}


def pass_on(case: dict[str, Any], side: str, ask: dict[str, Any], standing: str = "") -> dict[str, Any]:
    if side == "doctor" and not may_pass(ask):
        raise CaseError("Only the doctor himself can answer this one. Say so in one short sentence.")
    to = "helper" if side == "doctor" else "doctor"
    return _stand({**case, "asks": [{**ask, "to": to, **(_dropped(ask) if to == "helper" else {"back": True})} if a is ask else a for a in case["asks"]]}, standing if side == "doctor" else "", "")


GONE = {"te": "ఆ ప్రశ్నకి జవాబు వెళ్ళింది, లేదా ప్రశ్న మారింది. కింద ఉన్నది చూడండి.", "en": "That question was answered, or it has changed. Please look at what is below."}


def picked(case: dict[str, Any], side: str, ask_id: str, pick: str, te: bool) -> tuple[dict[str, Any], str]:
    """One tap in the box, done by code: yes = exactly the answer that was ready, no = not so, pass = the assistant."""
    ask = next((a for a in waiting(case, side) if a["id"] == ask_id), None)
    if ask is None:
        return case, GONE["te" if te else "en"]
    who = SIDES[ask["from"]]["te" if te else "en"]
    if pick == "pass" and side == "doctor" and may_pass(ask):
        return pass_on(case, side, ask), "సరే, ఇది అసిస్టెంట్ చూస్తారు." if te else "All right, the assistant will answer this one."
    if pick == "yes" and ask.get("draft"):
        return answer(case, ask, ask["draft"], side, te=te), f"సరే, {who}కి అదే చెప్తాను." if te else f"All right, I will tell the {who.lower()} exactly that."
    empty = {**case, "asks": [{**a, **_dropped(a)} if a is ask else a for a in case["asks"]]}
    return empty, (f"సరే, అది చెప్పను. {who}కి ఏం చెప్పమంటారు?" if te else f"All right, not that. What shall I tell the {who.lower()}?")


def act(name: str, given: dict[str, Any], case: dict[str, Any], file: dict[str, Any], side: str, known: str, language: str, now: datetime, aim: str = "", own: str = "") -> tuple[dict[str, Any], str, str]:
    """One tool of this side -> (the case, what the model is told, the paper to show). Raises CaseError."""
    v, sure = case["visits"][-1], " NOT written: %s."
    if name not in {t["name"] for t in TOOLS[side]}:
        raise CaseError("That is not theirs to do.")
    if name == "tell":
        case, refused = tell(case, given, known)
        return case, "Written." + (sure % "; ".join(refused) if refused else "") + ("" if case["name"] and case["age"] else " Before the OP slip the patient's name and age are needed."), "op" if v["op_state"] == "open" else ""
    if name == "op_slip":
        case = op_slip(case, file, given, language, now)
        op = case["visits"][-1]["op"]
        return case, (f"The slip is on their screen: number {op['turn']['number']}, {op['turn']['ahead']} before them, estimated {op['turn']['at']}, fee {'₹' + str(op['fee']) if op['fee'] else 'told there'}. Ask them to look and say yes."), "op"
    if name == "today":
        if not at_home(case):
            raise CaseError("They are not at home in treatment yet.")
        return today(case, given, known), "Written.", ""
    if name == "agreed":
        raise CaseError("No paper waits for their yes now.")  # one that does is taken in `turn`
    if name in ("tell_doctor", "ask_doctor"):
        words = st._text(given.get("words"), 300)
        if not words:
            raise CaseError("Give their words.")
        to = "helper" if given.get("to") == "helper" and given.get("urgent") is not True else "doctor"
        if side == "patient" and to == "doctor" and course(case)["rx"] != "done":
            raise CaseError("No doctor has seen this patient yet: nothing is to be sent. Say kindly that the doctor decides that after seeing them, and go on to the OP number.")
        if side == "patient" and to == "doctor" and not _free(case):
            raise CaseError("They are in the hospital and see the doctor in person now: nothing is to be sent. Say that the doctor will tell them this himself in a moment.")
        return ask_for(case, side, to, words, draft_of(given.get("draft"), words, case, language) if side == "patient" and to == "doctor" and given.get("urgent") is not True else "", given.get("urgent") is True), (
            f"{'The doctor' if to == 'doctor' else 'The assistant'} has it now. Say so, that you tell them as soon as the answer comes, and never what the answer may be." + (
                " Do not say stop and do not say go on with it: the doctor's word comes before the next one, and if it is time and none has come they phone the hospital. When it gets worse: Emergency." if side == "patient" and to == "doctor" else "")), ""
    if name in ("pass_on", "to_doctor"):
        return pass_on(case, side, which_ask(case, side, given.get("who"), aim), st._text(given.get("standing"), 80)), (
            "The assistant has it now and answers. Say so in a few words." if side == "doctor" else "The doctor has it now. Say so in a few words."), ""
    if name == "emergency":
        return {**case, "emergency": [*case["emergency"], st._text(given.get("what"), 160)][-5:]}, "The emergency people are told. First sentence: Emergency right now, or 108.", ""
    if name == "at_desk":
        change: dict[str, Any] = {}
        if v["op_state"] != "done":
            raise CaseError("There is no OP number yet: the patient takes it on their phone first, or say that you do not see one.")
        if given.get("arrived") is True or given.get("measured") or given.get("paid") is True:
            change["arrived"] = change["near"] = True
        if given.get("paid") is True:
            change["paid"] = st._text(given.get("paid_by"), 20) or ("చెల్లించారు" if language == "te" else "paid")
        wrong, rows = [], []
        for m in st.details_of(given.get("measured")):
            if all(join_talk.said_number(int(n), known) for n in re.findall(r"\d+", m["value"])):
                rows.append(m)
            else:
                wrong.append(f"{m['label']} {m['value']}")
        change["measured"] = [m for m in v["measured"] if m["label"].casefold() not in {r["label"].casefold() for r in rows}] + rows
        return _with(case, **change), "Written, the doctor sees it." + (sure % ("; ".join(wrong) + " (nobody said that number)") if wrong else "") + (" The fee is not paid yet." if not (change.get("paid") or v["paid"]) else ""), ""
    if name in ("exam", "prescription") and v["op_state"] != "done" or name in ("exam", "prescription") and v["rx"] == "done":
        raise CaseError("No patient is with the doctor now." if v["op_state"] != "done" else "This prescription went out already. A change for the patient at home goes with `answer_patient`; else the patient comes back first.")
    if name == "exam":
        case, refused = exam(case, given, known)
        v = case["visits"][-1]
        asked = [t["name"] for t in v["tests"] if t["state"] == "asked"]
        return case, ("Written." + (sure % "; ".join(refused) if refused else "") + (f" Still open, ask only this: {'; '.join(rx_open(v, language == 'te'))}." if rx_open(v) else "") + (
            f" The lab has it: {', '.join(asked)}; the patient hears from you where to go, the doctor has nothing to tell." if asked else "") + (" When that is all, call `prescription`." if (v["medicines"] or v["advice"]) and not rx_open(v) else "")), ""
    if name == "prescription":
        if not (v["medicines"] or v["advice"] or v["back"]):
            raise CaseError("Nothing is prescribed yet: write what the doctor said with `exam` first.")
        if rx_open(v):
            raise CaseError(f"It cannot go out yet. Ask the doctor only this: {'; '.join(rx_open(v, language == 'te'))}.")
        return _with(case, rx="open"), "The prescription is in front of the doctor. Ask to look and say yes, in one short sentence.", "prescription"
    if name == "answer_patient":
        ask = which_ask(case, side, given.get("who"), aim)
        drafted = side == "doctor" and given.get("as_drafted") is True and not aim and bool(ask.get("draft"))
        words = ask["draft"] if drafted else own if aim else st._text(given.get("words"), 400)  # to a question they tapped: exactly their own words
        if not words or not drafted and not join_talk.told_of(words, known):
            raise CaseError("Only their own words. Say what the question is and ask what to answer.")
        if not drafted and bool(_NOT_STOP.search(own)) != bool(_NOT_STOP.search(words)):
            raise CaseError("That is not what they said: stop and do not stop are mixed up. Give their own words.")
        if side == "helper" and only_the_doctor(words, ask["words"], case):
            note = f"{'అసిస్టెంట్ అంటున్నది' if language == 'te' else 'the assistant says'}: {words}"
            row = {**ask, "to": "doctor", "back": True, "draft": "", "words": f"{ask['words']} ({note})"[:600], "id": f"q{case.get('asked', 0) + 1}"}
            return {**case, "asked": case.get("asked", 0) + 1, "asks": [row if a is ask else a for a in case["asks"]]}, (
                "NOT sent to the patient: it is about a medicine, so the doctor sees the question with these words and answers it. Say so kindly in one short sentence."), ""
        live = [m for m in course(case)["medicines"] if not m.get("stopped")]
        stop = [x for x in (st._text(x, 80) for x in given.get("stop") or [] if isinstance(x, str)) if x] if side == "doctor" and not drafted else []
        if stop and len(live) == 1 and not any(_same(live[0]["name"], x) for x in stop):
            stop = [live[0]["name"]]  # "that tablet"
        if any(not any(_same(m["name"], x) for m in live) for x in stop) or (side == "doctor" and not stop and live and of_medicine(words, case) and _STOPS_IT.search(_NOT_STOP.sub("", words))):
            raise CaseError(f"Which medicine stops? Put its name as on the prescription into `stop`: {', '.join(m['name'] for m in live) or 'none is running'}. Not clear: ask the doctor only that.")
        return answer(case, ask, words, side, te=language == "te", come=given.get("come") is True, stop=stop, standing=st._text(given.get("standing"), 80) if side == "doctor" else ""), (
            "It goes to them now." + (" The reminders for what was stopped are off." if stop else "") + (" Another question waits: tell it next." if len(waiting(case, side)) > 1 else "")), ""
    if name == "well":
        if not any(x["rx"] == "done" for x in case["visits"]) and not v["findings"]:
            raise CaseError("Nobody was treated yet.")
        done = {**case, "well": True, "told_well": False}
        return _with(done, rx="done", findings=st._text(given.get("words"), 300) or v["findings"]) if v["op_state"] == "done" and v["rx"] != "done" else done, "Written: the treatment is over. Answer the DOCTOR in one short sentence, not the patient; the patient hears it from you later.", ""
    if name == "report":
        test, result = st._text(given.get("test"), 80), st._text(given.get("result"), 500)
        asked = [t for t in v["tests"] if t["state"] == "asked"]
        hit = next((t for t in asked if _same(t["name"], test)), asked[0] if len(asked) == 1 else None)
        if hit is None or not result:
            raise CaseError("The doctor asked for: " + (", ".join(t["name"] for t in asked) or "no test") + ".")
        return _with(case, tests=[{**t, "state": "done", "result": result} if t is hit else t for t in v["tests"]]), "It is with the doctor now. Say so in one short sentence, not what it means.", "report"
    if name == "gave":
        if v["rx"] != "done":
            raise CaseError("No prescription has come yet: nothing may be given.")
        rows, total, told = [], _number(given.get("total"), known, 100000) or 0, set(st.money_in(own))
        for row in given.get("lines") or []:
            name_ = st._text(row.get("name"), 80) if isinstance(row, dict) else ""
            hit = next((m for m in v["medicines"] if _same(m["name"], name_)), v["medicines"][0] if len(v["medicines"]) == 1 else None)
            if hit is None:
                raise CaseError(f"{name_} is not on the prescription. On it: {', '.join(m['name'] for m in v['medicines'])}. Tell them, or `ask_doctor`.")
            rows.append({"name": hit["name"], "count": st._text(row.get("count"), 30), "rupees": _number(row.get("rupees"), known, 100000) or 0})
        rows = rows or [{"name": m["name"], "count": "", "rupees": 0} for m in v["medicines"] if not m.get("stopped")]
        if not total and not any(r["rupees"] for r in rows) and len(told) == 1:
            total = told.pop()  # one amount was said for all of it
        return _with(case, given={"lines": rows, "total": total or sum(r["rupees"] for r in rows), "paid_by": st._text(given.get("paid_by"), 20)}), "Written, the bill is there. The patient hears from you how to take them.", "bill"
    which = str(given.get("which") or "")
    if not any(p["which"] == which for p in papers(case, file, side, language)):
        raise CaseError("That paper is not there yet, or not for them.")
    return case, "It is in front of them now. Say so in one short sentence; no yes is needed.", which


# ------------------------------------------------------------------ what may be said --
_OWN_LIFE_WORDS = r"చనిపోవాల|చచ్చిపోవాల|చావాలని|బతకాలని\s*(?:లేదు|అనిపించ)|मरना चाहत|जीना नहीं|\b(?:kill myself|end my life|want to die)\b"
_OWN_LIFE = re.compile(_OWN_LIFE_WORDS, re.IGNORECASE)
_LONG_AGO = re.compile(r"క్రితం|కిందట|పోయిన\s|चुका|पहले|\bago\b|\blast (?:year|month)\b", re.IGNORECASE)
_NOT_SO = re.compile(r"లేదు|లేవు|కాదు|రాలేదు|नहीं|\b(?:no|not|never|without)\b", re.IGNORECASE)
_DANGER = re.compile("|".join(re.escape(w) for w in RED_FLAGS) + r"|ఛాత[ిీ]\s*(?:లో)?\s*నొప్పి|గుండెలో\s*నొప్పి|ఊపిరి\s*(?:అంద|ఆడ)|వాంతి\S*\s*రక్తం|రక్తం\s*(?:కక్క|వాంతి)|"
                     + _OWN_LIFE_WORDS + r"|सीने में दर्द|साँस नहीं|बेहोश", re.IGNORECASE)
_HELP_NOW = re.compile(r"ఎమర్జెన్సీ|108|emergency|इमरजेंसी|आपातकाल|14416", re.IGNORECASE)
_CHANGES_DOSE = re.compile(r"(?:మందు|మాత్ర|టాబ్లెట్|సిరప్|డోసు|మోతాదు)\S*[^.?!\n]{0,25}(?:ఆపేయండి|ఆపండి|ఆపేయొచ్చు|ఆపేయవచ్చు|మానేయండి|మానండి|మానేయొచ్చు|పెంచండి|తగ్గించండి|రెండు\s*వేసుకోండి|వేసుకోవద్దు|వేసుకోకండి|వాడొద్దు|వాడకండి)|\b(?:stop taking|skip|double) (?:the|your|this|that)\b|(?:दवा|गोली)\S*[^.?!।\n]{0,25}(?:बंद कर|मत ल)", re.IGNORECASE)
_GO_ON = re.compile(r"(?:మందు|మాత్ర|టాబ్లెట్|డోసు)\S*[^.?!\n]{0,25}(?:ఆపవద్దు|ఆపొద్దు|ఆపకండి|మానవద్దు|మానొద్దు|మానకండి|కొనసాగించ|వేసుకుంటూ|వాడుతూ)|(?:keep taking|do not stop|don't stop)|(?:दवा|गोली)\S*[^.?!।\n]{0,25}(?:बंद न|बंद मत|जारी)", re.IGNORECASE)
_TAKE_LATE = re.compile(r"ఇప్పుడ\S*\s*(?:\S+\s+){0,2}వేసుకో|వెంటనే\s*(?:\S+\s+){0,2}వేసుకో|రెండూ?\s*(?:కలిపి|ఒకేసారి)\s*వేసుకోండి|\btake it now\b|अभी\s*(?:\S+\s+){0,2}(?:ले ल|खा ल)", re.IGNORECASE)
_MISSED = re.compile(r"మర్చిపో|మరిచిపో|వేసుకోలేదు|మిస్|\b(?:forgot|missed)\b|भूल", re.IGNORECASE)
_WILL_TELL = re.compile(r"చెప్పేస్తా|చెప్తా|చెబుతా|చెప్తున్నా|చెబుతున్నా|తెలియజేస్తా|తెలియచేస్తా|పంపిస్తా|పంపుతా|\b(?:will|shall) (?:tell|let)\b|बता (?:दूँगा|दूंगा|देता)", re.IGNORECASE)
_CLAIMS = re.compile(r"రాసుకున్నా|రాశాను|నమోదు|పంపాను|చేరింది|\b(?:written|noted|recorded|sent)\b|लिख लिया|दर्ज", re.IGNORECASE)
_SETTLED = re.compile(r"ఖరార\S*|కన్ఫర్మ్\s*(?:అయ|చేశ)|అవును\s*అందింది|\bconfirmed\b|पक्का हो", re.IGNORECASE)
_SAY_YES = re.compile(r"అవును\s*(?:అన|అని|చెప్ప)|అవునో\s*కాదో|\bsay yes\b|हाँ\s*(?:कह|बोल)", re.IGNORECASE)
_OP_NUMBER = re.compile(r"(?:ఓపీ|ఓపి|OP|టోకెన్)\s*(?:నంబర్|నెంబర్|number)\s*(\d+)", re.IGNORECASE)
# Names people know: said by the model alone they are advice nobody asked a doctor for.
_DRUGS = re.compile(r"పారాసి?ట\S*|పారసెటమ\S*|డోలో|క్రోసిన్|కాల్పాల్|ఐబుప్రొ\S*|బ్రూఫెన్|కాంబిఫ్లామ్|డైక్లో\S*|వోవెరాన్|ఆస్పిరిన్|అమాక్సి\S*|అజిత్రో\S*|యాంటీబయా?టిక్\S*|సెట్రిజిన్|పాంటాప్\S*|ఒమేప్ర\S*|ఓఆర్‌?ఎస్|"
                    r"\b(?:paracetamol|dolo|crocin|calpol|ibuprofen|brufen|combiflam|diclofenac|voveran|aspirin|amoxicillin|azithromycin|antibiotics?|cetirizine|pantop\w*|omeprazole)\b", re.IGNORECASE)


def danger_in(words: str) -> bool:
    """A danger told as there, not "no chest pain". A stop only: it makes the answer begin with help."""
    for part in re.split(r"[.?!,।\n]+", words or ""):
        hit = _DANGER.search(part)
        if hit and not _LONG_AGO.search(part) and ("లేదు" in hit.group(0) or not _NOT_SO.search(part[hit.end():][:20])):
            return True
    return False


def _tells(reply: str, draft: str, answered: str = "") -> bool:
    """A sentence of an answer that nobody said yes to stands in this reply."""
    words = lambda t: {w[:5] for w in re.findall(r"[\w\u0900-\u0d7f]+", t.casefold()) if len(w) > 3}  # noqa: E731
    said = [words(p) for p in re.split(r"(?<=[.?!।\n])\s+", reply)]
    wants = [w for w in (words(p) - words(answered) for p in re.split(r"(?<=[.?!।\n])\s+", draft)) if len(w) > 2]
    return any(len(want & p) >= 0.7 * len(want) for want in wants for p in said)


def waits(case: dict[str, Any], side: str) -> bool:
    """A paper in front of this person that waits for their yes."""
    v = case["visits"][-1]
    return (side == "patient" and v["op_state"] == "open") or (side == "doctor" and v["rx"] == "open")


def wrong_words(reply: str, case: dict[str, Any], file: dict[str, Any], side: str, known: str, language: str, danger: bool) -> str:
    """Why this answer may not go out ("" = it may)."""
    if language in ("te", "hi") and re.search(r"[A-Za-z]{2}", reply) and not re.search(r"[\u0900-\u0d7f]", reply):
        return st._IN_ENGLISH + {"te": "Telugu, in Telugu letters", "hi": "Hindi, in Devanagari letters"}[language] + "."
    if danger and not _HELP_NOW.search(reply):
        return "their words tell of danger. If it is happening now, your FIRST sentence is: go to Emergency right now or call 108; no OP number, no questions. If it is long over, say when they must not wait."
    if _SAY_YES.search(reply) and not waits(case, side):
        return "no paper waits for a yes here: do not ask for one. Tell them in words what they need."
    number = _OP_NUMBER.search(reply)
    if number and case["visits"][-1]["op"] and int(number.group(1)) not in [x["op"]["turn"]["number"] for x in case["visits"][-1:]]:
        return f"the OP number is {case['visits'][-1]['op']['turn']['number']} now, not {number.group(1)}."
    v, everything = case["visits"][-1], " ".join([known, case_words(case, "doctor"), join_talk.file_words(file)]).casefold()
    if side in ("patient", "helper", "shop", "lab", "desk"):
        drug = next((d for d in _DRUGS.findall(reply) if d.casefold()[:5] not in everything), "")
        if drug:
            return f"never name a medicine the doctor did not write ({drug}). Say that the doctor decides; at home ask the doctor with `tell_doctor`."
    if side == "patient":
        plain = reply
        for m in course(case)["medicines"]:
            plain = plain.replace(m["name"], "మాత్ర")
        if _CHANGES_DOSE.search(plain) and not any(a.get("by", "doctor") == "doctor" and a["answer"] and _DECIDES.search(a["answer"]) for a in case["asks"]) and not any(m.get("stopped") for m in course(case)["medicines"]):
            return "only the doctor stops or changes a medicine. If they have a trouble with it call `tell_doctor` now, and tell them that you asked the doctor before the next one."
        if _TAKE_LATE.search(reply) and _MISSED.search(known[-400:]):
            return "never say to take a missed one now or late, or two together. Say only that the next one comes at its own time as the doctor wrote it."
        if any(a["from"] == "patient" for a in waiting(case, "doctor")) and _GO_ON.search(reply):
            return "do not tell them to go on with the medicine or not to stop it: that is the doctor's answer. Say that the doctor's word comes before the next one, and to phone the hospital if it is time and none has come."
        if v["op_state"] != "done" and (st._BOOKED.search(reply) or _SETTLED.search(reply)):
            return "no OP number is theirs before their yes on the slip. If they want it call `op_slip`, then ask them to look and say yes."
        if any(st._FIXED_HOUR.search(p) and not st._ABOUT.search(p) for p in re.split(r"(?<=[.?!।\n])\s*", reply)) and v["op"]:
            return "you promise a fixed hour. Say the number and the time as an estimate (సుమారు) that moves with those before them."
    if any(a["from"] == side and any(d not in COME.values() and _tells(reply, d, a["answer"]) for d in [a.get("draft") if a["state"] == "open" else "", *(a.get("was") or [])] if d) for a in case["asks"]):
        return "you tell what the doctor may answer: he has not said it yet. Say only that he has the question and that you tell them as soon as he answers."
    if any(join_talk._IDENTITY.search(p) and not join_talk._TOLD_NOT_TO.search(p) for p in re.split(r"(?<=[.?!।\n])\s*", reply)):
        return "never ask for identity numbers, bank details, passwords or an OTP. Go on without them."
    real = {p["fee"] for p in file["people"]} | {t["price"] for t in file["things"]} | set(st.money_in(everything))
    for x in case["visits"]:
        real |= {x["given"]["total"], *(g["rupees"] for g in x["given"]["lines"])} if x["given"] else set()
    paid = [x["op"]["fee"] for x in case["visits"] if x["op"] and x["paid"]] + [x["given"]["total"] for x in case["visits"] if x["given"]]
    bad = [n for n in st.money_in(reply) if n not in real | {sum(paid)} and not join_talk.said_number(n, known)]
    if bad:
        return f"do not say ₹{bad[0]}: it stands nowhere."
    if reply.count("?") > 2:
        return "you ask a row of questions. Keep only the one that matters most now."
    return ""


# ------------------------------------------------------------------- one turn --
def _answers(case: dict[str, Any], side: str) -> str:
    """All that was answered since they were here: none may be lost behind another."""
    return " ".join(f"{'The assistant of the doctor' if a.get('by') == 'helper' else 'The doctor'} answered their question ({a['words']}): {a['answer']}." for a in case["asks"] if a["state"] == "answered" and a["from"] == side)


def news(case: dict[str, Any], side: str, first: bool) -> str:
    """What this person is told when they come: nobody has spoken yet."""
    v, who = case["visits"][-1], case["name"] or "the patient"
    if side == "patient":
        came = _answers(case, side)
        if case["well"]:
            return (f"The doctor said that the treatment is over ({case['visits'][-1]['findings']}). Tell them with real joy, wish them well, and that all their papers stay on their phone." + (f" Before that: {came}" if came else ""))
        if came:
            return came + " Tell them exactly this, all of it, kindly, and who answered. If it tells them to come, offer the OP number."
        if back_now(case):
            return "Today is the day the doctor wanted to see them again. Remind them kindly, ask how they are now, and offer the OP number."
        if at_home(case):
            return ("They are home from the doctor. Explain how to take each medicine exactly as written, the advice, when to come back, and that you ask every day." if case.get("home_told") != len(case["visits"])
                    else f"It is day {case['day'] + 1} at home. Say which medicine is due now" + (" (none any more)" if not due(case) else "") + ", then ask how they are today.")
        if v["near"] and not v["arrived"]:
            return "Their turn is near: only two are before them. Tell them to start now, and to bring old reports and medicines they take."
        if v["arrived"] and any(t["state"] == "asked" for t in v["tests"]):
            return "The doctor wants a test: tell them which one, and that the lab inside does it now."
        if v["arrived"] and v["tests"] and v["rx"] != "done":
            return "The report is with the doctor. Tell them that, and that the doctor will explain it."
        return (f"It is {st.part_of_day()} in India. Wish them (శుభోదయం, శుభ మధ్యాహ్నం, శుభ సాయంత్రం or నమస్తే), welcome them to the place by its name, never a word about the hour or why they came now, and ask kindly what is troubling them."
                if first else "They are back. Say in one short sentence where things stand now.")
    if came := _answers(case, side):
        return came + " Tell exactly this."
    if side == "desk":
        return (f"{who} with an OP number is at the desk. Tell the number, the doctor, the trouble in a few words, and what is still open: the fee, what the nurse should measure." if v["op_state"] == "done" and not v["arrived"]
                else "Tell in one or two sentences what is open at the desk now.")
    if side == "doctor":
        asked = first_for_doctor(case)
        if asked:
            return (f"A question waits: {asked['words']} (from {'the patient at home' if asked['from'] == 'patient' else SIDES[asked['from']]['en']}). Tell the doctor who asks what, and the medicine they take now, in two short sentences. "
                    + (f"An answer is ready: {asked['draft']}. Say it and ask whether you may tell them so." if asked.get("draft") else "Ask what to answer."))
        if v["arrived"] and v["rx"] != "done":
            return ("The report has come: tell what stands on it, word for word, and ask what to write." if any(t["state"] == "done" for t in v["tests"]) else
                    f"{who} is back. Tell the doctor how the days went, exactly so and nothing more: {in_short(case)}. Then let the doctor speak." if len(case["visits"]) > 1 else
                    f"{who} comes in now. Give the story in two or three short sentences and let the doctor speak.")
        return "Tell in one sentence that no patient waits now, or where the last one stands."
    if side == "helper":
        asked = next(iter(waiting(case, "helper")), None)
        return f"A question waits: {asked['words']} (from {case['name'] or 'the patient'}). Say who asks what, and ask what to answer." if asked else "Nothing waits for the assistant. Say so in a few words."
    if side == "lab":
        tests = [t["name"] for t in v["tests"] if t["state"] == "asked"]
        return f"A test was asked: {', '.join(tests)}. Tell whose it is and which one." if tests else "Nothing waits in the lab. Say so in a few words."
    if side == "shop":
        return "A prescription came. Tell whose, each medicine and how many pieces the days make, and any allergy." if v["rx"] == "done" and v["medicines"] and not v["given"] else "Nothing waits in the shop. Say so in a few words."
    return "Greet in a few words and tell where the one patient of this practice stands now and what waits for an answer."


def _heard(case: dict[str, Any], side: str) -> dict[str, Any]:
    """After the news was told."""
    out = {**case, "asks": [{**a, "state": "told"} if a["state"] == "answered" and a["from"] == side else a for a in case["asks"]]}
    if side == "patient" and at_home(case):
        out["home_told"] = len(case["visits"])
    if side == "patient" and case["well"]:
        out["told_well"] = True
    return out


def pass_time(case: dict[str, Any]) -> dict[str, Any]:
    """A day at home goes by, or the hours (days) until their turn is near."""
    v = case["visits"][-1]
    if at_home(case) and v["op_state"] == "done":
        return {**case, "day": case["day"] + 1, "passed": (case.get("passed") or 0) + 1}
    if v["op_state"] == "done" and not v["arrived"]:
        wait = (datetime.strptime(v["op"]["turn"]["key"][:10], "%Y-%m-%d").date() - clock(case).date()).days
        return {**_with(case, near=True), "passed": (case.get("passed") or 0) + max(0, wait)}
    return case


def turn(state: dict[str, Any], words: str, side: str, *, ask: Callable[..., dict[str, Any]], language: str = "te", enter: bool = False, yes: bool = False, step: bool = False,
         photo: Optional[dict[str, Any]] = None, aim: str = "", pick: str = "", boxed: bool = False) -> dict[str, Any]:
    """One thing said by one person -> {"reply", "side", "paper", "papers", "box", "guide", "stage", "quiet", "state"}. ``enter`` = this person comes now, ``step`` = time passes; both: ASKODOX speaks first.
    ``aim`` = the question in the box these words answer, ``pick`` = one tap there (yes / no / pass), ``boxed`` = their screen shows the box."""
    if side not in SIDES:
        raise KeyError(side)
    started, te = time.monotonic(), language == "te"
    file, case = state["file"], {**new_case(), **(state.get("case") or {})}
    case["asks"] = [{"id": f"old{i}", "to": "doctor", **a} for i, a in enumerate(case["asks"])]
    talks, usage, log = dict(state.get("talks") or {}), dict(state.get("usage") or {}), list(state.get("log") or [])
    if step:
        case, side, enter = pass_time(case), "patient", True
    mine = talks.get(side) or {}
    messages, text = list(mine.get("messages") or []), str(words or "").strip()[:3000]
    seen = case_words(case, side).partition("\n")[2]  # without the clock

    def done(reply: str, paper: str = "", quiet: bool = False) -> dict[str, Any]:
        mine_now = papers(case, file, side, language)
        return {"reply": reply, "side": side, "quiet": quiet, "paper": next((p for p in mine_now if p["which"] == paper), None), "papers": mine_now, "box": box(case, side, language), "guide": guide(case, side, language), "stage": stage(case),
                "place": file["name"], "state": {**state, "care": True, "case": case, "talks": talks, "usage": usage, "log": log}}

    if enter and not step and messages and mine.get("seen") == seen:
        return done("", quiet=True)  # nothing changed since they were here: no word, no cost
    if enter and boxed and not _answers(case, side) and (first_for_doctor(case) if side == "doctor" else waiting(case, side)) and (side != "doctor" or _free(case)):
        return done("", quiet=True)  # the box on their screen says it: who asks what, and the answer that is ready
    ready = box(case, side, language)
    if not enter and not photo and not pick and not aim and len(ready) == 1 and ready[0]["draft"] and _free(case) and not waits(case, side) and re.sub(r"[.!,।\s]+", " ", text).strip().casefold() in st._YES and not any(
            r["who"] == side for r in log[next(a for a in case["asks"] if a["id"] == ready[0]["id"]).get("at", len(log)):]):
        aim, pick = ready[0]["id"], "yes"  # said instead of tapped, and nothing was talked about since the question came
    if aim and not enter and not pick and not any(a["id"] == aim for a in waiting(case, side)):
        return done(GONE["te" if te else "en"], quiet=True)  # sent twice, or answered elsewhere: these words belong to no other question
    if pick:
        case, told = picked(case, side, aim, pick, te)
        said_ = text or {"yes": "అవును" if te else "Yes", "pass": "అసిస్టెంట్ చూస్తారు" if te else "The assistant answers"}.get(pick, "కాదు" if te else "No")
        talks[side] = {"messages": messages + [{"role": "user", "content": said_}, {"role": "assistant", "content": [{"type": "text", "text": told}]}], "seen": case_words(case, side).partition("\n")[2]}
        log += [{"who": side, "text": said_}, {"who": f"to:{side}", "text": told, "ms": 0}]
        return done(told)
    known = " ".join([*(r["text"] for r in log if r["who"] == side), text])
    said, about, show = re.sub(r"[.!,।\s]+", " ", text).strip().casefold(), text, ""
    waited = waits(case, side)

    def take_yes() -> str:
        """Fixed by code: the slip or the prescription is theirs, whatever the model does -> what the model is told."""
        nonlocal case, show
        now = case["visits"][-1]
        if side == "patient":
            lacks = [w for k, w in (("name", "the patient's name"), ("age", "the age")) if not case[k]]
            if lacks:
                return f"They said yes, but the slip still needs: {', '.join(lacks)}. Ask that in one short question; it is not theirs yet."
            case, show = _with(case, op_state="done"), "op"
            return (f"That was their yes: the OP number {now['op']['turn']['number']} is theirs now, a practice one. Tell the number, the estimated time, that the slip is on their phone and they only show it, and that you "
                    "tell them yourself when to start.")
        case, show = {**_with(case, rx="done"), "day": 0}, "prescription"
        return ("That was the doctor's yes: the prescription is out" + (", to the medical shop and" if now["medicines"] else "") + " to the patient's phone. Say so in one short sentence and that you ask the patient every day.")

    if waited and not aim and (yes or said in st._YES) and not photo and not enter:
        about = f"{text}\n({take_yes()})"
    if enter:
        about = f"({SIDES[side]['en']} is with you now and has not said anything yet. {news(case, side, not messages)})"
    if aim and not enter and (now_ := next((a for a in waiting(case, side) if a["id"] == aim), None)):
        about = f"{text}\n(Unless they ask you something, this is their answer to the question that waits from {SIDES[now_['from']]['en']}: \"{now_['words']}\". Send it with `answer_patient`" + (
            ", with what the doctor stops in `stop`" if side == "doctor" else "") + ".)"
    danger = bool(not enter and side in ("patient", "desk") and danger_in(text))
    if len(messages) > MAX_MESSAGES:
        messages = messages[-MAX_MESSAGES // 2:]
        while messages and not (messages[0]["role"] == "user" and isinstance(messages[0]["content"], str)):
            messages = messages[1:]
    content: Any = [photo, {"type": "text", "text": about or "(They showed this photo.)"}] if photo else about
    messages = messages + [{"role": "user", "content": content}]
    asked = "\n\nTHIS TIME: they asked you something. Answer exactly that first, then go on." if "?" in text and not enter else ""
    reply, note, checked, silent, beside, wrote, forced, must = "", "", 0, 0, "", False, False, ""
    # Told something and nothing was written: reminded once ("send me the photo" to a lab that had just said the result, real model 2026-12-25).
    remind = not enter and (about == text or aim) and len(text) > 8 and side != "manager"
    to_whom = "" if side == "patient" else f" You are talking with the {SIDES[side]['en']}, not with the patient: answer them."
    check = lambda t: wrong_words(t, case, file, side, known, language, danger)  # noqa: E731

    for _round in range(MAX_ROUNDS):
        try:
            data = ask(system=SYSTEM % {"language": st._LANG.get(language, "the language they write in, in its own script."), "who": f"WHO IS TALKING: {SIDES[side]['en']}. {SIDE_WORDS[side]}\n{place_words(file)}",
                                         "moving": case_words(case, side)} + asked + note, tools=TOOLS[side], messages=messages, keep=False, **({"force": must} if must else {}))
            must = ""
        except Exception:
            if show or danger:
                break
            raise
        for key, count in (data.get("usage") or {}).items():
            if isinstance(count, int):
                usage[key] = usage.get(key, 0) + count
        usage["calls"], note = usage.get("calls", 0) + 1, ""
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        spoken = "\n".join(t for t in (st.without_thoughts(st.plain(str(b.get("text") or "")), language) for b in blocks if b.get("type") == "text") if t)
        calls = [b for b in blocks if b.get("type") == "tool_use"]
        wrote = wrote or bool(calls)
        if not calls and not wrote and not enter and spoken and side in ("desk", "lab", "shop") and _CLAIMS.search(spoken) and not forced:
            forced, note = True, "\n\nBEFORE YOU ANSWER THIS TIME: you said that it is written, and nothing is. Call the tool now with what they told."
            now = case["visits"][-1]
            must = "at_desk" if side == "desk" and now["op_state"] == "done" and not (now["arrived"] and now["paid"]) else ""  # told only, the model said it again and wrote nothing (2026-12-25)
            continue
        if not calls and remind and spoken and not check(spoken):
            remind, beside, note = False, spoken, ("\n\nBEFORE YOU ANSWER THIS TIME: you wrote nothing down. If they told something that belongs into THE CASE, or agreed to something, use the tool for it now, then answer; "
                                                    "if not, just answer them.")
            if side in ("doctor", "helper") and waiting(case, side) and "?" not in text and _WILL_TELL.search(spoken):
                must = "answer_patient"  # "I will tell her" was all that happened: the patient never heard it (real model 2026-12-28)
            continue
        if not calls:
            why = "speak to them now, in their language: your last answer held no words for them." if not spoken else check(spoken) or (st.cold_welcome(spoken) if enter and side == "patient" and not case["visits"][-1]["op"] else "")
            if why and checked < 2:
                checked, usage["checked"], note = checked + 1, usage.get("checked", 0) + 1, f"\n\nBEFORE YOU ANSWER THIS TIME: {why}"
                continue
            if not spoken:
                if silent == 0:
                    silent = 1
                    continue
                reply = beside if beside and not check(beside) else ""
                break
            reply = join_talk.less_clerk(spoken, [{"who": "seller" if r["who"] == f"to:{side}" else "x", "text": r["text"]} for r in log])
            if check(reply):  # the last net: the sentence that may not be said is left out
                reply = " ".join(p for p in re.split(r"(?<=[.?!।\n])\s+", reply) if not wrong_words(p, case, file, side, known, language, False)).strip()
            break
        messages.append({"role": "assistant", "content": blocks})
        answers, beside, remind = [], spoken or beside, False
        for call in calls:
            given, failed = call.get("input") if isinstance(call.get("input"), dict) else {}, False
            try:
                if call.get("name") == "agreed" and waited and waits(case, side):
                    answers.append({"type": "tool_result", "tool_use_id": call.get("id"), "content": take_yes()})
                    continue
                if enter and call.get("name") != "show_paper":
                    raise CaseError("They have said nothing yet: there is nothing to write. Speak to them.")
                case, told, paper = act(str(call.get("name")), given, case, file, side, known, language, clock(case), aim, text)
                case["asks"] = [a if "at" in a else {**a, "at": len(log)} for a in case["asks"]]
                if isinstance(call.get("input"), dict):
                    call["input"].pop("draft", None)  # what the doctor may say is not kept in this person's talk
                show = paper or show
            except (CaseError, st.ToolError) as error:
                told, failed = str(error), True
            answers.append({"type": "tool_result", "tool_use_id": call.get("id"), "content": told + to_whom, **({"is_error": True} if failed else {})})
        messages.append({"role": "user", "content": answers})
    if danger and _OWN_LIFE.search(text) and "14416" not in reply:  # never left to the model
        reply += (" ఇప్పుడే మీతో మాట్లాడే మనిషి ఉన్నారు: టెలి మానస్ 14416, ఎప్పుడైనా ఫోన్ చేయొచ్చు. ఇప్పుడే ప్రమాదం అనిపిస్తే 108." if te else " Somebody can talk with you right now: Tele-MANAS 14416, at any hour. If you are in danger right now, call 108.")
    if danger and not _HELP_NOW.search(reply):
        reply = ("వెంటనే ఎమర్జెన్సీకి వెళ్ళండి, లేదా 108 కి ఫోన్ చేయండి. ఆలస్యం చేయొద్దు. " if te else "Go to Emergency right now, or call 108. Do not wait. ") + reply
    if not reply.strip():
        if not show and case == (state.get("case") or new_case()):
            raise RuntimeError("no words from the model")
        reply = "సరేనండి, రాసుకున్నాను." if te else "All right, I have written it down."
    reply = reply.strip()
    messages.append({"role": "assistant", "content": [{"type": "text", "text": reply}]})
    if photo:  # seen once; what it told stands in the case
        messages = [{**m, "content": f"{text} (They showed a photo here; what it told is in THE CASE.)".strip()} if m.get("content") is content else m for m in messages]
    if enter:
        case = _heard(case, side)
    talks[side] = {"messages": messages, "seen": case_words(case, side).partition("\n")[2]}
    log += [*([] if enter else [{"who": side, "text": text + (" [photo]" if photo else "")}]), {"who": f"to:{side}", "text": reply, "ms": int((time.monotonic() - started) * 1000)}]
    return done(reply, show)
