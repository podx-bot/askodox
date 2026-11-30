"""Owner 2026-11-30: services ASKODOX does not run are answered honestly; learners of any board are tutored."""

import inspect

from app.services import universal_ai_assistant_service as brain


def test_rule_names_every_kind_and_every_board():
    rule = brain.OUTSIDE_SERVICES_AND_LEARNING_RULES
    for word in ["movie", "bus", "flight", "hotel", "recharge", "insurance", "not available yet", "Never say"]:
        assert word in rule
    for board in ["CBSE", "ICSE", "state board", "IB", "Cambridge", "any country"]:
        assert board in rule


def test_rule_reaches_both_routing_and_advice_prompts():
    source = inspect.getsource(brain)
    assert source.count("+ OUTSIDE_SERVICES_AND_LEARNING_RULES") == 2
