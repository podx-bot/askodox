"""Glasses Mode (owner 2026-12-03): the chat can open the Glasses Mode page in a Phase 1 app."""

from app.services import chat_actions


def test_glasses_mode_is_a_phase1_chat_action_with_its_route():
    row = chat_actions.resolve("glasses_mode", phase1_only=True)
    assert row == {"key": "glasses_mode", "route": "/glasses", "label": "Glasses Mode"}
    assert chat_actions.resolve("glasses_mode", telugu=True)["label"] == "గ్లాసెస్ మోడ్"
