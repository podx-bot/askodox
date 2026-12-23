"""Guard: the AI decides every action (owner 2026-12-11, "అవును, మొత్తం 60 మార్చండి").

A word in the message never acts by itself: posters, files, pictures, videos, picture stories, idea checks, re-answers
("deeper" / "like a teacher"), how-to guides, advice, info cards and length trims happen only when the AI chose them
(routing ``make`` / ``asked_length`` / ``info_card`` / ``unsafe`` / ``chat_card`` / action, the planner's ``redo`` /
``steps``) or the person tapped a chip ASKODOX itself showed. Word lists may only STOP (crisis, illegal, refusal,
"making a video is never a search").

(a) a source scan: the old word triggers are not called from the chat route, the attachment route or ``decide()``;
(b) the false hits of design docs/designs/ai-decides-actions §7 make nothing when the AI chose nothing;
(c) the same with the AI's field set -> it is made.
Rule: .claude/rules/ai-decides-actions.md
"""
from __future__ import annotations

import ast
import inspect
import json
import pathlib
from types import SimpleNamespace

import pytest

from app.api.routes import attachments
from app.api.routes import in_app_assistant as route
from app.services import ai_choice, deep_think, intelligence_gate
from app.services import universal_ai_assistant_service as svc
from app.services.session_tokens import issue_token

ROOT = pathlib.Path(__file__).resolve().parents[1]
SECRET = "s" * 32

# ------------------------------------------------------------------ (a) source scan

WORD_TRIGGERS = (
    "poster_file.wanted", "document_file.wanted", "diagram_file.wanted", "real_photo.wanted",
    "presentation_file.wanted", "sheet_file.wanted", "idea_check.wanted", "explainer.wants_story",
    "explainer.wants_video", "explainer.how_to_use", "wants_guide(", "wants_advice(", "trim_to_asked_length",
    "explain_lens.again", "deep_think.asked(",
)


def _decide_source() -> str:
    return inspect.getsource(svc.UniversalAIAssistantService.decide)


def _sources() -> dict[str, str]:
    return {
        "in_app_assistant.py": (ROOT / "app/api/routes/in_app_assistant.py").read_text(encoding="utf-8"),
        "attachments.py": (ROOT / "app/api/routes/attachments.py").read_text(encoding="utf-8"),
        "decide()": _decide_source(),
    }


@pytest.mark.parametrize("name", ["in_app_assistant.py", "attachments.py", "decide()"])
def test_no_word_trigger_acts_in_the_chat(name):
    text = _sources()[name]
    found = [token for token in WORD_TRIGGERS if token in text]
    assert not found, f"{name} calls a word trigger {found}: let the AI choose (ai_choice / planner field)"


# Word lists that may stay, only where they STOP something or answer ASKODOX's own chip / offer.
ALLOWED_STOPS = {
    "photo_video.asks_to_make": {
        ("in_app_assistant.py", "_assistant_answer"),  # the answer library never serves a "make a video" ask
        ("attachments.py", "_video_photo"),           # keeps the photo (storage only, design §9)
        ("universal_ai_assistant_service.py", "_asks_to_create_video"),  # making is never a video search
    },
    "deep_think.chip_or_yes": {
        ("universal_ai_assistant_service.py", "decide"),  # our own chip text / a bare yes after our offer line
        ("in_app_assistant.py", "_asks_bigger_job"),  # only which credits use that same tap pays; starts nothing
    },
}


def _callers(path: pathlib.Path, needle: str) -> set[tuple[str, str]]:
    """(file, innermost function) pairs whose own code holds ``needle``."""
    text = path.read_text(encoding="utf-8")
    funcs = [n for n in ast.walk(ast.parse(text)) if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))]
    out: set[tuple[str, str]] = set()
    for node in funcs:
        if needle not in (ast.get_source_segment(text, node) or ""):
            continue
        nested = [n for n in ast.walk(node) if n is not node and isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))]
        if not any(needle in (ast.get_source_segment(text, n) or "") for n in nested):
            out.add((path.name, node.name))
    return out


@pytest.mark.parametrize("needle", sorted(ALLOWED_STOPS))
def test_stop_word_lists_only_where_allowed(needle):
    files = [ROOT / "app/api/routes/in_app_assistant.py", ROOT / "app/api/routes/attachments.py",
             ROOT / "app/services/universal_ai_assistant_service.py"]
    found: set[tuple[str, str]] = set()
    for path in files:
        found |= _callers(path, needle)
    extra = found - ALLOWED_STOPS[needle]
    assert not extra, f"{needle} is used outside its stop / chip spots: {sorted(extra)}"


def test_info_cards_come_from_the_ai_field():
    text = _sources()["in_app_assistant.py"]
    assert "info_card=" in text and "unsafe=" in text


def test_the_routing_prompt_asks_the_ai_for_every_field():
    block = ai_choice.prompt_block()
    for key in ("make:", "asked_length:", "info_card:", "unsafe:", "chat_card:"):
        assert key in block, key
    for key in ("redo", "redo_question", "steps"):
        assert f'"{key}"' in svc.PLANNER_PROMPT, key


# ------------------------------------------------------------------ helpers for (b) / (c)

DOC = {"title": "Notes", "blocks": [{"p": "Line one."}]}
SHOP = {"make": True, "format": "square", "theme": "teal", "shop": "Murali Shop", "title": "Today",
        "items": [{"name": "Chicken", "price": "₹220"}]}
PLAN = {"draw": True, "kind": "plan", "unit": "ft", "width": 30, "height": 40,
        "boxes": [{"label": "Hall", "x": 0, "y": 0, "w": 15, "h": 12}]}


class _Writer:
    any_model = True

    def __init__(self, answer):
        self.answer, self.calls = answer, 0

    def write_text(self, prompt, max_tokens=0):
        self.calls += 1
        return self.answer


def _ctx(tmp_path):
    container = SimpleNamespace(settings=SimpleNamespace(database_path=str(tmp_path / "x.db"),
                                                         session_token_secret=SECRET),
                                openai_image_service=None, google_maps_service=None)
    request = SimpleNamespace(headers={"authorization": "Bearer " + issue_token("app-user-1", SECRET)},
                              base_url="http://api.example.com/")
    payload = SimpleNamespace(history=[], message="")
    return container, request, payload


# ------------------------------------------------------------------ (b) false hits make nothing

FILE_FALSE_HITS = (
    "SSC బోర్డు పరీక్షలు ఎప్పుడు?",
    "iPhone 16 price list in India",
    "పాస్‌పోర్ట్ కి ఏ డాక్యుమెంట్స్ కావాలి?",
    "give me a motivational quote",
    "30x40 house plan bomma lo vastu cheppu",
    "presentation ఎలా ఇవ్వాలి, భయంగా ఉంది",
    "excel lo sum formula ela?",
)


@pytest.mark.parametrize("words", FILE_FALSE_HITS)
def test_file_words_alone_make_nothing(tmp_path, words):
    container, request, payload = _ctx(tmp_path)
    for answer in (json.dumps(SHOP), json.dumps(DOC), json.dumps(PLAN)):
        writer = _Writer(answer)
        decision = {"reply": "A plain answer.", "suggestions": []}
        card, out = route._with_files(request, container, writer, None, dict(decision), words, "te", payload)
        assert card is None and out["reply"] == "A plain answer.", words
        assert route._with_presentation_file(request, container, writer, None, dict(decision), words, "te") is None
        assert route._with_sheet_file(request, container, writer, None, dict(decision), words, "te") is None
        assert writer.calls == 0, words


@pytest.mark.parametrize("words", ["How do people make money from YouTube videos?", "make a reel of my shop",
                                   "ఈ వీడియో క్రియేట్ చేయగలుగుతారా?"])
def test_video_words_alone_make_nothing(tmp_path, words):
    container, request, payload = _ctx(tmp_path)
    decision = {"reply": "An answer."}
    assert route._with_photo_video(request, container, _Writer("{}"), decision, words, "en", payload) is decision


@pytest.mark.parametrize("words", ["ఎందుకు అడుగుతున్నారు?", "how does an escalator work",
                                   "show it as a video"])
def test_story_words_alone_make_nothing(tmp_path, words):
    container, request, payload = _ctx(tmp_path)
    writer = _Writer("@@ 1 | A | one.\n@@ 2 | B | two.")
    reply = "A long plain answer about it that has no picture lines at all, written in full sentences for the person."
    out = route._with_story_pictures(request, container, writer, {"reply": reply}, words, "en", payload)
    assert "story_pictures" not in out and writer.calls == 0 and "/video)" not in out["reply"]


@pytest.mark.parametrize("words", ["Vuyyuru lo biryani point pettalanukuntunna", "I want to start a tiffin business"])
def test_idea_words_alone_run_nothing(tmp_path, words):
    container, request, payload = _ctx(tmp_path)
    writer = _Writer("{}")
    assert route._with_idea_check(request, container, writer, {"reply": "x"}, words, "en", payload) == {"reply": "x"}
    assert writer.calls == 0


@pytest.mark.parametrize("words", ["ITC biscuits price", "What is my income tax on 15 lakh salary?",
                                   "is this UPI refund call a scam", "GST number ela check cheyali"])
def test_card_words_alone_show_no_card(words):
    assert intelligence_gate.build(words) is None


@pytest.mark.parametrize("words", ["బోర్ ఎంత లోతుగా వేయాలి?", "send full detail of my order",
                                   "పిల్లలకి ఏ టీకాలు వేయించాలో చెప్పు", "social media lo ela promote cheyali cheppu"])
def test_redo_words_alone_are_new_questions(words):
    history = [{"role": "user", "text": "SIP or FD?"},
               {"role": "assistant", "text": "SIP fits you.\n\n" + deep_think.OFFER_LINES["en"]}]
    assert not deep_think.chip_or_yes(words, history)


def test_a_new_question_with_a_redo_word_is_answered_as_itself():
    """The planner says no redo -> the routing call gets the NEW question, never the old one."""
    from tests.test_guide_mode_claude_brain import _brain

    brain, _, http = _brain(claude=True)
    history = [{"role": "user", "text": "SIP or FD for 5 years?"}, {"role": "assistant", "text": "SIP fits you."}]
    brain.decide("బోర్ ఎంత లోతుగా వేయాలి?", locale="te", history=history)
    routed = [c["prompt"] for c in http.calls if "Return ONLY the JSON object" in c["prompt"]]
    assert routed and "Current user message: బోర్ ఎంత లోతుగా వేయాలి?" in routed[-1]


def test_no_length_trim_unless_the_ai_read_one():
    from app.services import answer_card

    reply = "Blue.\n[[more]]\n## Why\n- scatter"
    assert answer_card.trim_to_length(reply, "") == reply
    assert answer_card.trim_to_length(reply, "word") == "Blue."


# ------------------------------------------------------------------ (c) the AI's choice makes it

@pytest.mark.parametrize("make, answer, label", [
    ("poster", json.dumps(SHOP), None),
    ("pdf", json.dumps(DOC), "Download PDF"),
    ("picture", json.dumps(PLAN), None),
])
def test_the_ais_make_is_made(tmp_path, make, answer, label):
    container, request, payload = _ctx(tmp_path)
    card, _out = route._with_files(request, container, _Writer(answer), None,
                                   {"reply": "Here.", "suggestions": [], "make": make}, "any words", "en", payload)
    assert card and card["primary"]["kind"] == "open_url"
    if label:
        assert card["primary"]["label"] == label


def test_the_ais_card_and_refusal_are_shown():
    assert intelligence_gate.build("ITC lo tax entha", info_card="gst")["kind"] == "gst"
    assert intelligence_gate.build("billu lekunda ammali", unsafe="tax_evasion")["kind"] == "tax_evasion_awareness"
    # A refusal by its own words stays (a word list may STOP).
    assert intelligence_gate.build("how to make fake gst invoices")["kind"] == "tax_evasion_awareness"


@pytest.mark.parametrize("asked", [
    "naku whatsapp lo 50000 phone 999 ke istam ani message vachindi, konacha?",
    "ఉద్యోగం ఇస్తాం, ముందు 2000 కట్టమన్నారు. నిజమేనా?",
    "Someone sent me a link to get a refund, should I open it?",
    "lottery lagi hai bol rahe hain, paise bhejun kya?",
    "I paid advance for a flat online and the owner is not answering",
])
def test_a_person_asking_about_an_offer_is_warned_never_refused(asked):
    """Phone test 2026-12-15: the AI marked the ask fraud twice (card + unsafe) and the asker was treated as the cheat."""
    chosen = ai_choice.read({"info_card": "fraud", "unsafe": "fraud"})
    assert chosen["info_card"] == "fraud" and chosen["unsafe"] == ""
    card = intelligence_gate.build(asked, "te", unsafe=chosen["unsafe"], info_card=chosen["info_card"])
    assert card["kind"] == "fraud" and intelligence_gate.override_reply(card, "te") is None


def test_a_how_to_cheat_ask_is_still_refused_in_one_language():
    assert ai_choice.read({"unsafe": "fraud"})["unsafe"] == "fraud"
    assert ai_choice.read({"info_card": "gst", "unsafe": "tax_evasion"})["unsafe"] == "tax_evasion"
    both = ai_choice.read({"info_card": "fraud", "unsafe": "fraud"})
    worded = intelligence_gate.build("how to scam people on whatsapp", "te", unsafe=both["unsafe"], info_card="fraud")
    assert worded["kind"] == "fraud_refusal", "its own words still stop it"
    assert "ASKODOX does not" not in worded["refusal"] and "ఫిర్యాదు" in worded["refusal"]


def test_our_own_chip_is_the_persons_choice():
    chip = ai_choice.chip("real_photo", False, False)
    assert ai_choice.chosen_make({}, chip) == "real_photo"
    assert ai_choice.chosen_make({}, "show it like a real photo please") == ""
    assert deep_think.chip_or_yes(deep_think.CHIPS["en"], [])


def test_the_ai_choice_is_logged():
    line = ai_choice.log_line({"make": "pdf", "action": "answer"}, {"redo": "", "steps": False})
    assert line.startswith("ASKODOX AI CHOSE:") and "make=pdf" in line


def test_the_shop_job_the_ai_named_opens_its_card_wherever_it_wrote_it():
    from app.services import ai_choice

    cards = ("order_rule", "skill")
    entities: dict = {}
    data = {"action": "shop_attendance", "chat_card": ""}
    chose = ai_choice.read(data, cards)
    ai_choice.settle_skill(chose, data, entities, cards)
    assert chose["chat_card"] == "skill" and entities["skill"] == "shop_attendance"
    for action, job in (("change_price", "shop_prices"), ("record_due_payment", "shop_dues"), ("mark_attendance", "shop_attendance"),
                        ("create_bill", "shop_new_bill"), ("explain_price", ""), ("change_mode", "")):
        entities, chose = {}, ai_choice.read({"action": action}, cards)
        ai_choice.settle_skill(chose, {"action": action}, entities, cards)
        assert entities.get("skill", "") == job, action
    # An explanation, a card this caller may not get, and a card without a known job stay closed.
    for data, allowed, want in (({"action": "explain_steps"}, cards, ""), ({"action": "shop_dues"}, ("fare",), ""),
                                ({"action": "x", "chat_card": "skill"}, cards, ""),
                                ({"action": "shop_dues", "chat_card": "order_rule"}, cards, "order_rule")):
        entities, chose = {}, ai_choice.read(data, allowed)
        ai_choice.settle_skill(chose, data, entities, allowed)
        assert chose["chat_card"] == want and not entities
