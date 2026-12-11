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
    assert page_wish.turn(title="", what="", lang="te", talk=[], said="ఆపు")["done"] is True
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
