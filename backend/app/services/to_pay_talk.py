"""WHAT THE PERSON HAS TO PAY, by talk (owner 2026-12-29: after a sum he said "save the bill, I have to pay on Monday, remind me on Sunday
evening 9" and the calculator's talk answered "I can't save bills or set reminders").

A bill, fee, EMI, rent or supplier's money with a day to pay it: the model hears it and calls `keep`; the amount, the day and the time of the
reminder are read out from here with the names of the days, and are kept (``due_reminders``, page /me/due-reminders) only after their yes. It
also says what is kept, and marks one paid or stops its reminder. The routing AI chooses this talk (field ``to_pay``), never a word list."""
from __future__ import annotations

import re
from datetime import date, datetime, timedelta
from typing import Any, Callable, Optional

from app.services import exact_sums
from app.services.aloud import SAY_LITTLE
from app.services.due_reminders import EVERY, IST, KINDS, DueError, day_words, time_words
from app.services.work_talk import CHIPS, _LANG, _at

CAPABILITY = "to_pay"  # put in by the route only
MAX_ROUNDS, KEEP_TURNS = 4, 12
EVERY_WORDS = {"": ("", "", ""), "month": ("ప్రతి నెలా", "हर महीने", "every month"), "quarter": ("మూడు నెలలకోసారి", "हर तीन महीने", "every three months"),
               "half_year": ("ఆరు నెలలకోసారి", "हर छह महीने", "every six months"), "year": ("ప్రతి ఏడాదీ", "हर साल", "every year")}

SYSTEM = """You are ASKODOX in India. You keep what a person has to PAY on a day (a bill, a supplier's money, rent, a fee, an EMI, a premium) and remind them. You CAN do both:
never say that ASKODOX cannot save a bill or set a reminder.

- Short spoken words in %(language)s, no lists, no markdown. """ + SAY_LITTLE + """
- They want one kept, or to be reminded of it: call `keep` in this very turn with what is known from the whole talk. "The bill" / "it" after a sum = the total in
  rupees that was given last. The day of paying is needed: missing = ask only that. The amount: when nobody said it, leave it out, do not ask.
- Days: read them from the calendar below, never work one out. "Monday" = the next one. The reminder is on or before the day of paying: a Sunday for a Monday bill
  is the Sunday just before it. "Evening 9" / "night 9" = 21:00. No reminder time said = leave `remind_on` and `remind_at` out.
- ASKODOX itself reads it out and asks their yes. Never ask in words whether to keep it, never say it is kept.
- They change something while it waits: `keep` again with everything. They agree in other words: `confirm`. They do not want it: `drop`.
- They ask what they have to pay: answer from KEPT. They paid one: `paid`. No more reminders for one: `stop`.
- Their words are not about something they have to pay or be reminded to pay = `leave` at once, without words. Also a reminder about something else, a new sum,
  and what OTHERS owe them.
TODAY AND THE NEXT DAYS: %(days)s
NOW: %(now)s
KEPT: %(kept)s
%(waiting)s"""

TOOLS: list[dict[str, Any]] = [
    {"name": "keep", "description": "One thing they have to pay, for their yes.", "input_schema": {"type": "object", "required": ["pay_on"], "properties": {
        "what": {"type": "string", "description": "what or whom it is for, two or three words in their language, only as they said it; leave out when not said"},
        "kind": {"type": "string", "enum": list(KINDS)}, "rupees": {"type": "number"},
        "pay_on": {"type": "string", "description": "YYYY-MM-DD from the calendar"},
        "remind_on": {"type": "string", "description": "YYYY-MM-DD from the calendar, only when they said when"},
        "remind_at": {"type": "string", "description": "HH:MM, 24 hours, only when they said a time"},
        "every": {"type": "string", "enum": [e for e in EVERY if e], "description": "only when they said it comes again"}}}},
    {"name": "confirm", "description": "They agreed to what is waiting.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "drop", "description": "They do not want what is waiting.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "paid", "description": "They paid one of KEPT.", "input_schema": {"type": "object", "required": ["id"], "properties": {"id": {"type": "string"}}}},
    {"name": "stop", "description": "No more reminders for one of KEPT.", "input_schema": {"type": "object", "required": ["id"], "properties": {"id": {"type": "string"}}}},
    {"name": "leave", "description": "Their words are about something else.", "input_schema": {"type": "object", "properties": {}}},
]


class ToolError(Exception):
    """Told to the model, never to the person."""


def prompt_block(capabilities: Any) -> str:
    """Routing prompt: the AI hands over what the person has to pay."""
    if CAPABILITY not in tuple(capabilities or ()):
        return ""
    return ("- to_pay: true when the person wants something THEY have to pay kept or remembered (a bill, a supplier's money, rent, a fee, an EMI, with a day: 'save this bill, I pay "
            "on Monday, remind me on Sunday 9', 'ఐదో తారీఖున అద్దె కట్టాలి గుర్తు చెయ్యి'), asks what they themselves still have to pay, or says such a kept one is paid or needs no "
            "reminder. It wins over skill_make and over every shop card: then reply = \"\", chat_card \"\", make \"\", no app_action. Never say ASKODOX cannot save a bill or remind. Not this: a "
            "bill for a customer, money customers owe the shop, a bill of goods bought to be entered into the shop's stock, reminders about anything else; else false.\n")


def chosen(data: Any, capabilities: Any) -> bool:
    return CAPABILITY in tuple(capabilities or ()) and isinstance(data, dict) and str(data.get("to_pay")).strip().lower() == "true"


def money(paise: Optional[int]) -> str:
    if not paise:
        return ""
    whole, part = divmod(int(paise), 100)
    digits = str(whole)
    head, tail = digits[:-3], digits[-3:]
    return "₹" + (re.sub(r"(?<=\d)(?=(\d\d)+$)", ",", head) + "," if head else "") + tail + (f".{part:02d}" if part else "")


def _day(value: Any, name: str) -> date:
    try:
        return date.fromisoformat(str(value or "").strip())
    except ValueError:
        raise ToolError(f"{name} must be a day of the calendar, YYYY-MM-DD. Not known = ask them.") from None


def check(given: dict[str, Any], now: datetime) -> dict[str, Any]:
    """What waits for the yes, as ``DueReminders.save`` takes it."""
    pay = _day(given.get("pay_on"), "pay_on")
    if not now.date() <= pay <= now.date() + timedelta(days=750):
        raise ToolError("That day of paying is over or too far: ask them which day.")
    at = str(given.get("remind_at") or "").strip()
    if at and not re.fullmatch(r"([01]\d|2[0-3]):[0-5]\d", at):
        raise ToolError("remind_at is HH:MM, 24 hours.")
    if at or given.get("remind_on"):
        on = _day(given.get("remind_on"), "remind_on") if given.get("remind_on") else pay
        when = datetime.combine(on, datetime.strptime(at or "09:00", "%H:%M").time(), IST)
        if on > pay:
            raise ToolError("The reminder must be on or before the day of paying: the same weekday one week earlier, or ask.")
    else:  # nothing said: the morning before, or the day itself
        when = datetime.combine(pay - timedelta(days=1), datetime.min.time().replace(hour=9), IST)
        if when <= now:
            when += timedelta(days=1)
    if when <= now:
        raise ToolError("That reminder time is already over: ask them for another time.")
    try:
        paise = round(float(given.get("rupees") or 0) * 100)
    except (TypeError, ValueError):
        raise ToolError("rupees is a number.") from None
    if not 0 <= paise <= 1_00_00_000_00:
        raise ToolError("That amount cannot be right: ask them.")
    every = str(given.get("every") or "")
    return {"kind": given.get("kind") if given.get("kind") in KINDS else "other", "title": " ".join(str(given.get("what") or "").split())[:60], "due_on": pay.isoformat(),
            "amount_paise": paise or None, "every": every if every in EVERY else "", "remind_at": when.isoformat(timespec="minutes")}


def told(c: dict[str, Any], at: int) -> str:
    """What it is, how much, when to pay and when the reminder comes."""
    head = ", ".join(p for p in (c.get("title"), money(c.get("amount_paise"))) if p)
    due, every = day_words(date.fromisoformat(c["due_on"]), at), EVERY_WORDS[c.get("every") or ""][at]
    pay = (f"కట్టాల్సిన రోజు {due}", f"भुगतान का दिन {due}", f"to pay on {due}")[at] + (f", {every}" if every else "")
    out = (f"{head}: " if head else "") + pay
    if not c.get("remind_at"):
        return out
    when = datetime.fromisoformat(c["remind_at"])
    day, hour = day_words(when.date(), at), time_words(when.time(), at)
    return out + (f". {day}, {hour} గుర్తు చేస్తాను", f"। {day}, {hour} याद दिलाऊँगी", f". Reminder on {day}, {hour}")[at]


def question(c: dict[str, Any], at: int) -> str:
    return told(c, at) + (". ఇలా సేవ్ చేయనా?", "। ऐसे सहेज दूँ?", ". Shall I save it like this?")[at]


def _refuses(reply: str) -> bool:
    return bool(re.search(r"(?:save|remind|alarm|సేవ్|గుర్తు|రిమైండ|याद|सेव)[^.?!]*(?:చేయలేను|లేదు|కుదరదు|नहीं)|(?:can'?t|cannot|not able to|unable to)[^.?!]*(?:save|remind|alarm)", reply, re.IGNORECASE))


def turn(state: dict[str, Any], words: str, book: Any, user: str, *, ask: Callable[..., dict[str, Any]], language: str = "te", now: datetime,
         before: Optional[list[dict[str, Any]]] = None) -> Optional[dict[str, Any]]:
    """One thing they said -> {"reply", "chips", "state", "wrote"}; None = not for this talk. ``book`` = DueReminders."""
    from app.services.shop_talk import _EDIT, _NO, _YES, _own_language

    words, at, now = str(words or "").strip()[:1500], _at(language), now.astimezone(IST)
    said = re.sub(r"[.!,।\s]+", " ", words).strip().casefold()
    waiting, asked = state.get("waiting"), bool(state.get("waiting") and state.get("asked"))
    talk = list(state.get("talk") or []) or [{"role": "assistant" if t.get("role") == "assistant" else "user", "text": exact_sums.cut(t.get("text"), 600)}
                                             for t in (before or [])[-8:] if str(t.get("text") or "").strip()]

    def done(reply: str, *, waits: Any = None, asks: bool = False, wrote: int = 0) -> dict[str, Any]:
        kept = [*talk, {"role": "user", "text": words}, {"role": "assistant", "text": reply}][-KEEP_TURNS:]
        return {"reply": reply, "chips": list(CHIPS.get(language, CHIPS["en"])) if asks else [], "wrote": wrote,
                "state": {"talk": kept, "waiting": waits, "asked": asks, "last": reply}}

    def save() -> dict[str, Any]:
        if datetime.fromisoformat(waiting["remind_at"]) <= now:  # said yes much later
            return done(("ఆ గుర్తు చేసే సమయం అయిపోయింది. ఇప్పుడు ఎప్పుడు గుర్తు చేయాలి?", "याद दिलाने का वह समय निकल गया। अब कब याद दिलाऊँ?",
                         "That reminder time is over. When shall I remind you now?")[at], waits=waiting)
        try:
            book.save(user, {**waiting, "lang": language if language in _LANG else "en"})
        except DueError as error:
            if error.code != "too_many":
                raise
            return done(("ఇప్పటికే చాలా ఉన్నాయి. కట్టేసినవి చెప్పండి, తీసేసి ఇది పెడతాను.", "पहले से बहुत हैं। जो चुका दिए वे बताइए, हटाकर इसे रखूँगी।",
                         "There are too many already. Tell me which are paid, then I keep this one.")[at], waits=waiting)
        return done(("సేవ్ చేశాను. ", "सहेज लिया। ", "Saved. ")[at] + told(waiting, at) + ("." if at != 1 else "।")
                    + (" కట్టేశాక నాకు చెప్పండి.", " चुका दें तो मुझे बताइए।", " Tell me when you have paid.")[at], wrote=1)

    if asked and said in _YES:
        return save()
    if waiting and said in _YES:
        return done(question(waiting, at), waits=waiting, asks=True)
    if waiting and said in _NO:
        return done(("సరే, సేవ్ చేయలేదు.", "ठीक है, नहीं सहेजा।", "Okay, not saved.")[at])
    if waiting and said in _EDIT:
        return done(("ఏం మార్చాలి? మొత్తమా, కట్టే రోజా, గుర్తు చేసే సమయమా?", "क्या बदलना है? रकम, भुगतान का दिन या याद दिलाने का समय?",
                     "What shall I change: the amount, the day of paying or the reminder time?")[at], waits=waiting)

    mine = {str(r["id"]): r for r in book.mine(user)[:30]}
    # Short names for the model: a long id written back wrongly would touch nothing, or the wrong one.
    short = {f"k{n}": rid for n, rid in enumerate(mine, 1)}
    kept_words = "; ".join(f"{k}: {told(mine[rid], 2)}" + ("" if mine[rid]["title"] else f" ({mine[rid]['kind']})") for k, rid in short.items()) or "nothing"
    days = ", ".join(f"{d:%A} {d.isoformat()}" for d in (now.date() + timedelta(days=n) for n in range(0, 40)))
    system = SYSTEM % {"language": _LANG.get(language, "the language they write in, in its own script"), "days": days, "now": f"{now:%A %Y-%m-%d %H:%M}", "kept": kept_words,
                       "waiting": (("WAITING FOR THEIR YES: " if asked else "NOT AGREED YET: ") + told(waiting, 2)) if waiting else "Nothing waits for their yes."}
    messages: list[dict[str, Any]] = []
    for t in [*talk, {"role": "user", "text": words}]:
        if messages and messages[-1]["role"] == t["role"]:
            messages[-1]["content"] += "\n" + t["text"]
        elif messages or t["role"] == "user":
            messages.append({"role": t["role"], "content": t["text"]})
    note, force = "", ""
    for _round in range(MAX_ROUNDS):
        data = ask(system=system + note, tools=TOOLS, messages=messages, force=force)
        force = ""
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        uses = [b for b in blocks if b.get("type") == "tool_use"]
        if not uses:
            reply = _own_language(" ".join(re.sub(r"[*_#`]+", "", str(b.get("text") or "")).strip() for b in blocks if b.get("type") == "text").strip(), language)
            if reply and not _refuses(reply):
                return done(reply, waits=waiting)
            note, force = "\n\nBEFORE YOU ANSWER THIS TIME: you can keep it and remind them. Use a tool now.", "any"
            continue
        answers = []
        for use in uses:
            given, name = use.get("input") if isinstance(use.get("input"), dict) else {}, use.get("name")
            try:
                if name == "leave":
                    return None
                if name == "keep":
                    c = check(given, now)
                    return done(question(c, at), waits=c, asks=True)
                if name == "confirm":
                    if not asked:
                        raise ToolError("Nothing waits for a yes: use `keep` first.")
                    return save()
                if name == "drop":
                    return done(("సరే, సేవ్ చేయలేదు.", "ठीक है, नहीं सहेजा।", "Okay, not saved.")[at])
                if name in ("paid", "stop"):
                    rid = short.get(str(given.get("id") or "").strip().rstrip(":"))
                    if not rid:
                        raise ToolError("No such one in KEPT: ask which one.")
                    what = mine[rid]["title"] or money(mine[rid]["amount_paise"]) or day_words(date.fromisoformat(mine[rid]["due_on"]), at)
                    if name == "stop":
                        book.stop(user, rid)
                        return done((f"సరే, {what} ఇక గుర్తు చేయను.", f"ठीक है, {what} अब याद नहीं दिलाऊँगी।", f"Okay, no more reminders for {what}.")[at], waits=waiting, wrote=1)
                    after = book.paid(user, rid)
                    out = (f"సరే, {what} కట్టేసినట్టు రాశాను.", f"ठीक है, {what} चुका दिया, लिख लिया।", f"Okay, {what} is marked as paid.")[at]
                    if after["status"] == "on":
                        nxt = day_words(date.fromisoformat(after["due_on"]), at)
                        out += (f" మళ్లీ కట్టాల్సింది {nxt}.", f" अगली बार {nxt}।", f" The next one is on {nxt}.")[at]
                    return done(out, waits=waiting, wrote=1)
                raise ToolError("No such tool.")
            except ToolError as error:
                why = str(error)
            answers.append({"type": "tool_result", "tool_use_id": use.get("id"), "content": why, "is_error": True})
        messages += [{"role": "assistant", "content": blocks}, {"role": "user", "content": answers}]
    return None
