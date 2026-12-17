"""What the talking friend can DO when the person asks (owner 2026-12-17: "ask and it does it").

DATA: id -> what it is, for the model. The model decides by meaning in any language (rule ai-decides-actions); there is no
word list. Brownie's acts are video clips `pet-brownie-<id>-v1.mp4`: an act whose file is not on the server is not offered,
so a new act = one row here + its name in app_files + the file.
"""
from __future__ import annotations

import os
import re
from typing import Dict, Tuple

BROWNIE: Dict[str, str] = {
    "shake": "gives her paw to shake hands (shake hand, high five, namaste, hello with the paw)",
    "tail": "stands up and wags her tail (happy to see the person, wag your tail, stand up)",
    "joy": "jumps and plays with joy (play, jump, dance, great news, run around)",
    "hungry": "shows she is hungry (are you hungry, do you want food)",
    "sleep": "lies down and sleeps (go to sleep, good night)",
    "tickle": "is tickled and laughs (tickle, laugh)",
    "biscuit": "eats a biscuit", "milk": "drinks milk", "rice": "eats rice", "chicken": "eats chicken",
    "walk": "goes for a walk", "party": "is at a birthday party",
    "hospital": "gets a check-up at the vet", "vaccine": "gets her vaccine",
}
FOODS = ("biscuit", "milk", "rice", "chicken")
OWN_PET = "own_pet"  # not a clip: the page that makes such videos from the person's own pet's photos

_DO = re.compile(r"^\s*\[\s*do\s*:\s*([a-z_]{2,20})\s*\]\s*", re.IGNORECASE)


def ready(character: str, mode: str, folder: str) -> Dict[str, str]:
    """The acts this friend can do now."""
    acts: Dict[str, str] = {}
    if character == "puppy":
        acts = {name: what for name, what in BROWNIE.items()
                if os.path.isfile(os.path.join(folder, f"pet-brownie-{name}-v1.mp4"))}
    if mode != "kids":
        acts[OWN_PET] = ("opens the page that makes such videos from photos of the person's OWN pet or farm animal (only "
                         "when they ask for a video / photo of their own pet)")
    return acts


def rule(acts: Dict[str, str]) -> str:
    if not acts:
        return ""
    rows = "; ".join(f"{name} = {what}" for name, what in acts.items())
    return ("You can also really DO things on the screen: " + rows + ". When the person asks you to do one of these, or "
            "offers it, or doing it is plainly the best reply, begin with [do:id] (one id from this list) and then still "
            "say your short line as you do it. If they ask for something not in the list, say lovingly that you will "
            "learn it, with no [do:]. Ordinary talk has no [do:].\n")


def split(text: str, acts: Dict[str, str]) -> Tuple[str, str]:
    """(act or '', the words). An id that is not offered is dropped."""
    raw = str(text or "")
    found = _DO.match(raw)
    if not found:
        return "", raw
    name = found.group(1).lower()
    return (name if name in acts else ""), raw[found.end():]
