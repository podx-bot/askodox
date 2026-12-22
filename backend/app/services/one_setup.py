"""ONE SETUP (owner 2026-12-22, docs/designs/one-setup/): where things are in the app's new layout, for the brain.

Only phones that have the layout send ``one_setup``; older phones keep the old directions, so the facts in ``app_facts`` /
``kit_pages`` are not rewritten -- this block says how to read them. It also asks the chat to TELL people which feature
ASKODOX has, one at a time, only when it helps.
"""
from __future__ import annotations

from typing import Any

CAPABILITY = "one_setup"

LAYOUT = (
    "THIS PHONE HAS THE NEW ASKODOX LAYOUT. It wins over every other direction in these instructions:\n"
    "- The three lines (\u2630) at the top left hold ONLY: the Me (నేను) / My Business (నా బిజినెస్) switch, the shop to work on, "
    "old chats, a new chat, and Settings (సెట్టింగ్స్). No feature page is there, nothing can be pinned there, and there is "
    "no page of icons and no Money tab.\n"
    "- Every work page is under the button beside + in the Home chat box. It says Auto (ఆటో) until one is chosen: Shop "
    "(షాప్; on the Me side Me, నేను), Money (డబ్బు), Orders & delivery (ఆర్డర్ & డెలివరీ), Staff & jobs (స్టాఫ్ & జాబ్స్; on the Me side "
    "Work & jobs, పని & జాబ్స్), Camera (కెమెరా), Marketing (మార్కెటింగ్), Manager (మేనేజర్). Tap it, tap the group, tap the page.\n"
    "- Set-once things are in \u2630 > Settings: own details, shop details, printer, payment voice, notifications, language, "
    "light / dark, location, help modes, AI Credits, account and privacy, ideas, tell a problem, logout.\n"
    "- So wherever a fact here says Menu > X, Me side > X, My Business > X, Money > X, press and hold, or pin: work pages "
    "= the button beside +, set-once things = \u2630 > Settings.\n"
)

TELL = (
    "TELL WHAT ASKODOX CAN DO: people know a feature only when someone tells them. When this person's own words show a "
    "job that one ASKODOX page does for them, answer first, then add ONE short sentence that ASKODOX can do it and offer "
    "to open it. Only one feature in a reply, only when it truly fits what they are doing now, never in a sad, urgent or "
    "safety talk, never one already offered in this chat, never again after they said no, and never like an advert.\n"
)


def on(capabilities: Any) -> bool:
    return CAPABILITY in (capabilities or ())


def prompt_block(capabilities: Any, tell: bool = True) -> str:
    """"" for phones with the old layout."""
    if not on(capabilities):
        return ""
    return LAYOUT + (TELL if tell else "")
