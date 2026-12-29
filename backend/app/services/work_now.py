"""The work the person stands in, told to the chat's AI (owner phone test 2026-12-28).

He chose Marketing on the chat box's button, said "New Year wishes" and got a greeting back; a misheard "poster create"
became custard cream biscuits and the app changed him from owner to buyer. The AI had no way to know where he stood:
the choice never left the phone. Now it travels with the words as CONTEXT. It never limits a question and never starts
an action by itself (rule ai-decides-actions): the AI reads the words with it, and the AI chooses."""
from __future__ import annotations

from typing import Any

# The ids of the app's ``AskodoxAgent`` list (lib/features/agents/agent_pages.dart), in a line of meaning each.
WORK = {
    "shop": "their shop's daily work: bills, tables, bookings, items, prices, stock, goods bought for the shop",
    "money": "money: dues to collect, payments, today's count, cash book, GST",
    "orders": "orders and delivery",
    "people": "work, staff, attendance and salaries",
    "camera": "the cameras",
    "marketing": "marketing of their own shop: posters, wishes and price boards, a post for the followers, telling people an "
                 "offer, the shop's web link, the customer list",
    "manager": "the manager's view: what happened today and what needs them",
    "me": "their own home and life: health, kitchen, advice",
}
# On the "Me" side the same button means their own things, not a shop's.
WORK_ME = {**WORK, "money": "their own money: payments, dues, bills, reminders", "orders": "buying, their orders and bookings",
           "people": "finding work, giving work", "marketing": "their own posts and reels", "manager": "their own day"}

# What the app asked in one line instead of opening an empty box (the app's `askodoxCardQuestion` keys).
ASKED = {
    "shop_items": "the new items to add with their rates",
    "shop_prices": "which item's price to change, to how much",
    "shop_stock_in": "which goods came in and how many",
    "shop_send": "what to send with the delivery person, and where",
    "send_offer": "which offer to tell people",
    "shop_post": "what today's post is about, or what to change in the poster on the screen",
    "shop_customers": "a new customer's name and number, or whose details they want",
    "shop_count": "which item to count from a photo",
    "shop_find": "which item they are looking for",
}


def prompt_block(work: str, *, seller: bool, asked: str = "", poster: dict[str, Any] | None = None) -> str:
    """The lines for this turn; "" when nothing was chosen, asked or made."""
    meaning = (WORK if seller else WORK_ME).get(str(work or ""), "")
    out = []
    if meaning:
        out.append(
            f"THE WORK THEY CHOSE: they opened this work on the app's own button and stand in it now: {meaning}. It is where to "
            "read their words FROM, never a limit: a plain question about anything still gets its answer. Read a message that is "
            "short, half heard or odd from this work first. Speech is often written wrong ('కస్టల్ creates' = 'poster create', "
            "'post her' = 'poster'): when a word makes no sense here but SOUNDS like a word of this work, take it as that word. "
            "Never turn it into a thing to buy, never leave this work or change the side because of it (transactional false, "
            "switch_mode null); if two readings are left, ask ONE short line that says your best guess.")
        if work == "marketing" and seller:
            out.append(
                "In marketing, saying IS making: an occasion, a wish, an offer or a subject said alone ('నూతన సంవత్సర శుభాకాంక్షలు', "
                "'ఆదివారం ఆఫర్', 'happy new year', 'today's chicken rate board') asks for the poster of it for their shop: make \"poster\", "
                "never wish them back, never ask what it is for, never ask the shop's name, phone or prices (the app has them). 'Make a "
                "good one', 'put the shop name and everything', 'change the colour' = make \"poster\" again. A poster with a real or AI "
                "photo on it ('AI ఫోటోతో పోస్టర్') = make \"poster\" too, never \"real_photo\"; the app tells the price itself.")
    if poster:
        about = " / ".join(str(poster.get(k) or "") for k in ("headline", "shop") if poster.get(k))[:120]
        out.append(f"A POSTER YOU MADE is on their screen ({about}). Words that change it, add to it, take something off it, or say "
                   "it is not good (name, phone, colour, words, prices, size, another design, 'ఇంకా బాగా', 'పేరు పెట్టు') = make "
                   "\"poster\" again, chat_card \"\", never a question back and never a setting page.")
        from app.services.poster_shop import photo_asked

        if photo_asked(poster) is not None:
            out.append("THE APP HAS JUST TOLD THEM THE PRICE of an AI photo for that poster and waits for a yes. A plain yes to it in "
                       "any words ('సరే చెయ్యి', 'ok do it') = make \"real_photo\". A no, a doubt or a question = nothing is made; "
                       "answer it in one line. Other words are read as they are.")
    if asked in ASKED:
        out.append(f"THE APP HAS JUST ASKED THEM for this: {ASKED[asked]}. Words that answer it go to that job at once (chat_card with "
                   f"its card, entities.skill = \"{asked}\" where the card is skill), however short they are; words about something "
                   "else are answered as they are.")
    return "".join(line + "\n" for line in out)
