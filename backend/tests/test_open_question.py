"""Tester note 24 (2026-12-11): the chat explained life insurance and asked "how old are you?"; the person said
"40 పైన" (above 40) and got "for which item or service?". The chat's own last question is now named in the prompt,
and the code never adds a second question after the AI's own one. Universal: no topic words."""
from types import SimpleNamespace

from app.services import deep_think, open_question
from app.services import universal_ai_assistant_service as svc

from tests.test_guide_mode_claude_brain import _Gemini, _decision

INSURANCE_REPLY = (
    "టర్మ్ ఇన్సూరెన్స్ ఎంచుకునే ముందు claim settlement ratio చూడండి. ఇవి సాధారణ సమాచారం మాత్రమే. "
    "మీ వయసు ఎంత? అది చెబితే ప్రీమియం అంచనాలు ఇవ్వడంలో సహాయం చేస్తాను.\n\n" + deep_think.OFFER_LINES["te"]
)
HISTORY = [{"role": "user", "text": "ఏ ఇన్సూరెన్స్ కంపెనీ మంచిది?"},
           {"role": "assistant", "text": INSURANCE_REPLY}]


def test_the_chats_own_last_question_is_found_and_the_code_offer_line_is_not():
    assert open_question.last_questions(HISTORY) == ["మీ వయసు ఎంత?"]
    block = open_question.prompt_block(HISTORY)
    assert '"మీ వయసు ఎంత?"' in block and "answer to the question" in block
    assert deep_think.OFFER_LINES["te"] not in block


def test_no_line_when_the_last_reply_asked_nothing_or_the_person_spoke_last():
    assert open_question.prompt_block([]) == ""
    assert open_question.prompt_block([{"role": "user", "text": "hi"},
                                       {"role": "assistant", "text": "Hello! Rice is Rs 60 a kg."}]) == ""
    assert open_question.prompt_block(HISTORY + [{"role": "user", "text": "ఉండు"}]) == ""
    # details after [[more]] are not questions to the person; questions in any language / letters count
    assert open_question.last_questions([{"role": "assistant", "text": "Which city? \n[[more]]\nWhy? Because."}]) \
        == ["Which city?"]
    assert open_question.last_questions([{"role": "assistant", "text": "Budget kitna hai? Aur size?"}]) \
        == ["Budget kitna hai?", "Aur size?"]


def test_routing_prompt_carries_the_question_so_a_short_answer_keeps_the_topic():
    gemini = _Gemini(_decision(transactional=False, action="answer", reply="40 ఏళ్ల పైన అయితే..."))
    brain = svc.UniversalAIAssistantService(None, api_key="g", model="m", client=SimpleNamespace(models=gemini),
                                            anthropic_api_key="")
    brain.decide("40 పైన", locale="te", history=HISTORY)
    routing = next(p for p in gemini.prompts if "Conversation history JSON" in p)
    assert "YOUR OWN LAST QUESTION(S)" in routing and '"మీ వయసు ఎంత?"' in routing
    assert routing.index("YOUR OWN LAST QUESTION(S)") < routing.index("Current user message: 40 పైన")


def test_advice_prompt_carries_it_too():
    import inspect
    assert "open_question.prompt_block(history)" in inspect.getsource(svc.UniversalAIAssistantService._advise)


def test_the_bigger_job_line_is_never_a_second_question():
    asked = "Term plan is better for you. How old are you?\n[[more]]\nDetails"
    assert deep_think.with_offer(asked, "which insurance", "en") == asked
    plain = "Term plan is better for you.\n[[more]]\nDetails"
    assert deep_think.OFFER_LINES["en"] in deep_think.with_offer(plain, "which insurance", "en")
    # a question far above the end (a heading) does not stop the offer
    heading = "What is a term plan?\nIt pays your family. It is cheap. Buy early."
    assert deep_think.with_offer(heading, "which insurance", "en").endswith(deep_think.OFFER_LINES["en"])
