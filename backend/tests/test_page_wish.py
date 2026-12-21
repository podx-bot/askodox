"""Early Access page interview (owner 2026-12-09)."""
from app.services import page_wish


def test_without_a_model_the_fixed_questions_come_in_order_then_thanks():
    talk = []
    seen = []
    for _ in range(len(page_wish.FALLBACK) + 1):
        out = page_wish.turn(title="Dues", what="", lang="te", talk=talk, said="నోట్ బుక్ లో రాస్తా")
        seen.append(out["reply"])
        talk += [{"who": "me", "text": "x"}, {"who": "askodox", "text": out["reply"]}]
    assert seen[0] == page_wish.FALLBACK[0]["te"]
    assert seen[-1] == page_wish.THANKS["te"]


def test_model_reply_used_and_numbers_links_removed():
    out = page_wish.turn(title="Stock", what="", lang="en", talk=[], said="hi",
                         write_text=lambda p: '{"reply": "Call 9876543210 or see https://x.y -- how much a day?", "done": false}')
    assert out["used_ai"] and "9876543210" not in out["reply"] and "https" not in out["reply"]


def test_stop_word_ends_and_broken_model_falls_back():
    assert page_wish.turn(title="", what="", lang="te", talk=[], said="ఆపు")["done"] is True  # heard-word
    out = page_wish.turn(title="", what="", lang="hi", talk=[], said="x", write_text=lambda p: "not json")
    assert out["reply"] == page_wish.FALLBACK[0]["hi"]


def test_route_answers(client_factory=None):
    from fastapi.testclient import TestClient  # noqa: F401  (route import check)
    from app.api.routes import page_feedback

    assert page_feedback.page_wish_turn


def test_asked_about_the_page_the_prompt_says_what_it_will_do():
    """Tester advice 26 (2026-12-11): "tell me about the page" got "sure, I will tell!" and then only the question again."""
    seen = {}

    def model(prompt):
        seen["prompt"] = prompt
        return '{"reply": "It answers money questions with pictures. How do you keep track today?", "done": false}'

    out = page_wish.turn(title="Money study", what="Ask any money question: the AI answers it fully.", lang="te",
                         talk=[{"who": "askodox", "text": "How do you do this work today?"}],
                         said="చెప్పండి పేజీ గురించి", write_text=model)
    assert out["used_ai"]
    assert seen["prompt"].count("Ask any money question: the AI answers it fully.") >= 2
    assert 'never only "I will tell you"' in seen["prompt"]


def test_the_talk_opens_with_what_the_page_does_and_an_example_then_the_question():
    """Tester advice 29 / 30 / 32 (2026-12-13): "first tell me what you do and how, then I will tell"."""
    seen = {}

    def model(prompt):
        seen["prompt"] = prompt
        return '{"reply": "This page is coming soon. Every payment in one list -- for example ₹500 from Ramesh. How do you keep it today?", "done": false}'

    what = "Every payment, bill and account in one list."
    out = page_wish.turn(title="My money", what=what, lang="te", talk=[], said="", write_text=model)
    assert out["opening"] and out["used_ai"] and not out["done"]
    assert "for example" in out["reply"]
    assert what in seen["prompt"] and "ONE small everyday example" in seen["prompt"]
    assert "Telugu" in seen["prompt"]


def test_opening_without_a_model_lets_the_app_use_its_own_page_line():
    out = page_wish.turn(title="My money", what="x", lang="te", talk=[], said="")
    assert out == {"reply": "", "done": False, "used_ai": False, "opening": True}
    broken = page_wish.turn(title="My money", what="x", lang="en", talk=[], said="", write_text=lambda p: "no json")
    assert broken["reply"] == "" and broken["opening"]


def test_you_means_askodox_a_question_about_how_askodox_does_it_is_about_the_page():
    """Tester 2026-12-13: "how will you prepare this?" was read as "how do YOU prepare stock"."""
    seen = {}

    def model(prompt):
        seen["prompt"] = prompt
        return '{"reply": "Every payment the phone hears comes here. How do you note them today?", "done": false}'

    long_what = "Every payment, bill and account in one list. " * 12
    page_wish.turn(title="My money", what=long_what, lang="te",
                   talk=[{"who": "askodox", "text": "How do you do this today?"}, {"who": "me", "text": "notebook"}],
                   said="అసలు మీరు ఎలా ప్రిపేర్ చేస్తారు అసలు దీన్ని", write_text=model)
    assert 'means ASKODOX' in seen["prompt"]
    assert "question ABOUT THE PAGE" in seen["prompt"]
    assert long_what.strip()[:500] in seen["prompt"], "the whole page plan reaches the model, not 200 letters"
