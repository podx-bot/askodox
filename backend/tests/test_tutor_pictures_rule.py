"""Tuition mode (owner 2026-11-30): lessons draw small pictures the app renders (flows and bars), never AI images."""

from app.services import universal_ai_assistant_service as svc


def test_learning_rules_ask_for_drawn_flows_and_bars():
    rules = svc.OUTSIDE_SERVICES_AND_LEARNING_RULES
    assert "'>> step one -> step two" in rules and "'%% label: number'" in rules
    assert "never say you made an image" in rules
