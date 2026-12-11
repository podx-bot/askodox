"""What the chat itself just asked (owner 2026-12-11, tester note 24): the chat explained life insurance and asked
"how old are you?"; the person answered "40 పైన" (above 40) and got "for which item or service do you mean above
40?" -- the answer to the chat's OWN question was read as a new, unclear request.

Universal: no topic words. The code only finds the question sentences at the end of the chat's previous reply and
names them in the prompt, so the model reads a short next message as the answer to the question it fits.
"""
from __future__ import annotations

import re

from app.services import deep_think

# A sentence that ends in a question mark (Indian full stop '।' too).
_QUESTION = re.compile(r"[^.!?।\n]*\?")
_TAIL_CHARS = 600  # questions to the person sit at the END of a reply; a "What is X?" heading above is not one
MAX_QUESTIONS = 3


def _spoken(text: str) -> str:
    text = str(text or "")
    if "[[more]]" in text:
        text = text.split("[[more]]", 1)[0]
    for line in deep_think.OFFER_LINES.values():  # the code's own "bigger job?" line is not the AI's question
        text = text.replace(line, "")
    return text.strip()


def last_questions(history: list[dict[str, str]] | None) -> list[str]:
    """The questions the chat asked at the end of its LAST reply (only when that reply is the turn just before the
    person's new message)."""
    turns = list(history or [])
    if not turns or str(turns[-1].get("role") or "").lower() == "user":
        return []
    tail = _spoken(str(turns[-1].get("text") or ""))[-_TAIL_CHARS:]
    found: list[str] = []
    for match in _QUESTION.finditer(tail):
        question = " ".join(match.group(0).replace("*", "").replace("#", "").split()).lstrip("-•: ")
        if len(question) > 3 and question not in found:
            found.append(question[:220])
    return found[-MAX_QUESTIONS:]


def prompt_block(history: list[dict[str, str]] | None) -> str:
    """One prompt line naming the chat's own last questions, or "" when its last reply asked nothing."""
    questions = last_questions(history)
    if not questions:
        return ""
    named = " | ".join(f'"{q}"' for q in questions)
    return (
        f"YOUR OWN LAST QUESTION(S) to this person (end of your previous reply): {named}. Their latest message is "
        "their next turn: when it is short (a number, an amount or an age like 'above 40', yes / no, a name, a place, "
        "one of the choices), read it FIRST as their answer to the question above that it fits, and carry on the SAME "
        "topic with it. Never ask what it is for and never start a new topic when one of your own questions fits it; "
        "ask only when it fits none of them.\n"
    )
