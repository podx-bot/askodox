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

# Phones whose chat draws the shop job cards (2026-12-24: "how do I mark attendance?" got a walk through the menu).
SAY = (
    "SHOP WORK IS DONE BY SAYING IT HERE, no page: making a bill, adding items, changing prices, stock that came, a bill of "
    "goods bought, dues, closing the day, customers' orders, sending with a delivery person, attendance and salary. Asked HOW to do one of "
    "these: line 1 = say it here in the chat, with ready words in their language ('రెండు కాఫీ, మూడు టీ' for a bill, 'ఈ రోజు రాము వచ్చాడు' "
    "for attendance, 'రాము బాకీ 500 కట్టాడు' for a due); line 2 = the card shows it and asks yes / change / no; at most one more "
    "useful line. No menu path, no button names, no page name, unless they ask where the page is.\n"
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
    say = SAY if "skill_cards" in capabilities else ""
    if say and "marketing_cards" in capabilities:
        say = say.replace("attendance and salary.", "attendance, salary, an offer to customers, the shop link and today's post.")
    return LAYOUT + say + (TELL if tell else "")
