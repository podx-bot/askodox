"""'Which one should I choose' answers are short: pick, three reasons, one watch-out (owner 2026-12-01)."""
from app.services import universal_ai_assistant_service as svc


def test_short_decision_rule_is_in_the_reasoning_rules():
    rules = svc.FRIEND_REASONING_RULES
    assert "SHORT DECISION ANSWER" in rules
    assert "My pick" in rules and "exactly three short reasons" in rules and "ONE line" in rules
    assert "never tilted toward a costlier option" in rules
