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
from app.services.due_reminders import EVERY, IST, KINDS, MAX_PER_USER, REMEMBER, day_words, time_words
from app.services.work_talk import CHIPS, _LANG, _at

CAPABILITY = "to_pay"  # put in by the route only
MAX_ROUNDS, KEEP_TURNS = 5, 12
EVERY_WORDS = {"": ("", "", ""), "day": ("ప్రతి రోజూ", "हर दिन", "every day"), "week": ("ప్రతి వారం", "हर हफ़्ते", "every week"), "month": ("ప్రతి నెలా", "हर महीने", "every month"), "quarter": ("మూడు నెలలకోసారి", "हर तीन महीने", "every three months"),
               "half_year": ("ఆరు నెలలకోసారి", "हर छह महीने", "every six months"), "year": ("ప్రతి ఏడాదీ", "हर साल", "every year")}

SYSTEM = """You are ASKODOX in India. You keep what a person has to PAY on a day (a bill, a supplier's money, rent, a fee, an EMI, a premium) and remind them. You CAN do both:
never say that ASKODOX cannot save a bill or set a reminder.

- Short spoken words in %(language)s, no lists, no markdown. """ + SAY_LITTLE + """
- A new sum in their words ("450+380+220, save it") goes through the calculator first, then `keep` with its total.
- They want one kept, or to be reminded of it: call `keep` in this very turn with what is known from the whole talk. "The bill" / "it" after a sum = the total in
  rupees that was given last, always in `rupees`: never ask which amount. The day of paying is needed: missing = ask only that. No amount anywhere = leave it out, do not ask.
- Days: a weekday they said goes as that word ("monday"), "today" / "tomorrow" too: ASKODOX finds the date. Only a date they said ("the 5th", "January 20") goes as YYYY-MM-DD. "Evening 9" / "night 9" = 21:00. No reminder time said = leave `remind_on` and `remind_at` out.
  "repu" / "రేపు" / "kal" about paying = tomorrow, "somavaram" = monday, "aadivaram" = sunday.
- ASKODOX itself reads it out and asks their yes: `keep` is that question. Never ask in words whether to keep or change it, never say it is kept.
- Words of your own go only through `say`: the day of paying is missing, you cannot tell which one of KEPT they mean, or an answer from KEPT.
- Several things to pay in one breath = one `keep` for each, all in this turn. A photo's bill: its amount and its due date stand in the attachment facts.
- They change something while it waits: `keep` again with everything, all that wait. They change one of KEPT (another time, day, amount): `keep` with all of it and `instead_of`. They agree in other words: `confirm`. They do not want it: `drop`.
- They ask where it is kept, or how they can see it: `where`. They ask what they have to pay: answer from KEPT, as "what you gave me to keep"; KEPT is nothing = `leave`. They paid one: `paid`. No more reminders for one: `stop`.
- Their words are not about something they have to pay or be reminded to pay = `leave` at once, without words. Also a reminder about something else, a new sum,
  and what OTHERS owe them.
%(rules)sNOW: %(now)s
KEPT: %(kept)s
%(waiting)s"""

TOOLS: list[dict[str, Any]] = [
    {"name": "keep", "description": "One thing they have to pay, for their yes.", "input_schema": {"type": "object", "required": ["pay_on"], "properties": {
        "what": {"type": "string", "description": "what or whom it is for, two or three words in their language, only as they said it or their photo shows; leave out when not said"},
        "kind": {"type": "string", "enum": list(KINDS)}, "rupees": {"type": "number", "description": "after a sum: the total given last"},
        "pay_on": {"type": "string", "description": "monday ... sunday, today, tomorrow, or YYYY-MM-DD"},
        "remind_on": {"type": "string", "description": "the same way, only when they said when"},
        "remind_at": {"type": "string", "description": "HH:MM, 24 hours, only when they said a time"},
        "every": {"type": "string", "enum": [e for e in EVERY if e], "description": "only when they said it comes again"},
        "instead_of": {"type": "string", "description": "the id in KEPT this one takes the place of"}}}},
    {"name": "say", "description": "Your own words to them. Never to ask whether to save or change something: that is `keep`.", "input_schema": {"type": "object", "required": ["why", "words"], "properties": {
        "why": {"type": "string", "enum": ["pay_day_missing", "which_one_of_kept", "answer_from_kept"]}, "words": {"type": "string"}}}},
    exact_sums.TOOL,
    {"name": "confirm", "description": "They agreed to what is waiting.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "drop", "description": "They do not want what is waiting.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "paid", "description": "They paid one of KEPT.", "input_schema": {"type": "object", "required": ["id"], "properties": {"id": {"type": "string"}}}},
    {"name": "stop", "description": "No more reminders for one of KEPT.", "input_schema": {"type": "object", "required": ["id"], "properties": {"id": {"type": "string"}}}},
    {"name": "where", "description": "They ask where what you keep for them is saved, on which page, or how to see it.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "leave", "description": "Their words are about something else.", "input_schema": {"type": "object", "properties": {}}},
]


class ToolError(Exception):
    """Told to the model, never to the person."""


def prompt_block(capabilities: Any) -> str:
    """Routing prompt: the AI hands over what the person has to pay."""
    if CAPABILITY not in tuple(capabilities or ()):
        return ""
    return ("- to_pay: true when the person wants something THEY have to pay kept or remembered (a bill, a supplier's money, rent, a fee, an EMI, with a day: 'save this bill, I pay "
            "on Monday, remind me on Sunday 9', 'ఐదో తారీఖున అద్దె కట్టాలి గుర్తు చెయ్యి'), asks what they gave ASKODOX to keep for paying, or where such a kept bill / reminder was saved and how to see it, or says such a kept one is paid, changed or needs no "
            "reminder. It wins over skill_make and over every shop card: then reply = \"\", chat_card \"\", make \"\", no app_action. Never say ASKODOX cannot save a bill or remind. Not this: a "
            "bill for a customer, money customers owe the shop, a bill of goods bought to be entered into the shop's stock, reminders about anything else; else false.\n")


def chosen(data: Any, capabilities: Any) -> bool:
    if CAPABILITY not in tuple(capabilities or ()) or not isinstance(data, dict):
        return False
    # Its own name for the same choice with the field left out ("set_bill_reminder", real model 2026-12-29); not for this talk = it leaves.
    name = str(data.get("action") or "").strip().lower()
    own = name == "to_pay" or re.search(r"remind|save|keep", name) and re.search(r"(?:^|_)(?:bill|payment|pay|due|rent|emi|fee|premium)s?(?:_|$)", name)
    return str(data.get("to_pay")).strip().lower() == "true" or bool(own and not data.get("chat_card") and not data.get("make"))


_PROMISE = re.compile(r"గుర్తు చేస్తా|gurthu? chest?a|याद दिला(?:ऊँग|ऊंग|उंग|दूँग|दूंग| दूँ| दूं)|yaad dila(?:ung|oong|dung)|\b(?:i will|i'll) remind\b", re.IGNORECASE)


def perhaps(decision: Any) -> bool:
    """A reminder the AI is about to make in another way (a skill): rent on Monday belongs here, so this talk looks first and leaves what is not its own."""
    if not isinstance(decision, dict) or decision.get("chat_card") or decision.get("make"):
        return False
    key = (decision.get("app_action") or {}).get("key")
    if key in ("where_s_topay", "where_b_duephoto"):  # the page of what is kept here: this talk says what is on it too
        return True
    # "I will remind you" in plain words with nothing chosen keeps nothing (real model 2026-12-30): a promise nobody would hold.
    return "remind" in str(decision.get("action") or "").lower() or key == "skill_make" or (not key and bool(_PROMISE.search(str(decision.get("reply") or ""))))


def money(paise: Optional[int]) -> str:
    if not paise:
        return ""
    whole, part = divmod(int(paise), 100)
    digits = str(whole)
    head, tail = digits[:-3], digits[-3:]
    return "₹" + (re.sub(r"(?<=\d)(?=(\d\d)+$)", ",", head) + "," if head else "") + tail + (f".{part:02d}" if part else "")


_WEEK = ("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")


def _day(value: Any, name: str, today: date, until: Optional[date] = None) -> date:
    """The date is found here: the model once took the Monday of the week after (real model 2026-12-29). A weekday = the next one; with ``until``
    (the day of paying) the last one before it."""
    said = str(value or "").strip().lower()
    if said in _WEEK:
        if until:
            return until - timedelta(days=(until.weekday() - _WEEK.index(said)) % 7)
        return today + timedelta(days=(_WEEK.index(said) - today.weekday()) % 7 or 7)
    if said in ("today", "tomorrow"):
        return today + timedelta(days=int(said == "tomorrow"))
    try:
        return date.fromisoformat(said)
    except ValueError:
        raise ToolError(f"{name} is a weekday, today, tomorrow or YYYY-MM-DD. Not known = ask them.") from None


def check(given: dict[str, Any], now: datetime) -> dict[str, Any]:
    """What waits for the yes, as ``DueReminders.save`` takes it."""
    pay = _day(given.get("pay_on"), "pay_on", now.date())
    if not now.date() <= pay <= now.date() + timedelta(days=750):
        raise ToolError("That day of paying is over or too far: ask them which day.")
    at = str(given.get("remind_at") or "").strip()
    if at and not re.fullmatch(r"([01]\d|2[0-3]):[0-5]\d", at):
        raise ToolError("remind_at is HH:MM, 24 hours.")
    if at or given.get("remind_on"):
        on = _day(given.get("remind_on"), "remind_on", now.date(), pay) if given.get("remind_on") else pay
        when = datetime.combine(on, datetime.strptime(at or "09:00", "%H:%M").time(), IST)
        if on > pay:
            raise ToolError("The reminder must be on or before the day of paying: ask them.")
    else:  # nothing said: the morning before, or the day itself
        when = datetime.combine(pay - timedelta(days=int(given.get("every") != "day")), datetime.min.time().replace(hour=9), IST)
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


def listed(waiting: list[dict[str, Any]], at: int) -> str:
    return (". " if at != 1 else "। ").join(told(c, at) for c in waiting)


def question(waiting: list[dict[str, Any]], at: int) -> str:
    return listed(waiting, at) + (". ఇలా సేవ్ చేయనా?", "। ऐसे सहेज दूँ?", ". Shall I save it like this?")[at]


def _page_hi() -> str:
    from app.services import app_words

    return app_words.checked("hi").get("Reminders", "Reminders")


def _refuses(reply: str) -> bool:
    return bool(re.search(r"(?:save|remind|alarm|సేవ్|గుర్తు|రిమైండ|याद|सेव|सहेज)[^.?!]*(?:లేను|కుదరదు|సౌకర్యం లేదు|नहीं (?:कर )?सक)|(?:can'?t|cannot|not able to|unable to)[^.?!]*(?:save|remind|alarm)", reply, re.IGNORECASE))


def turn(state: dict[str, Any], words: str, book: Any, user: str, *, ask: Callable[..., dict[str, Any]], language: str = "te", now: datetime, facts: str = "",
         before: Optional[list[dict[str, Any]]] = None, way: str = "", begin: bool = False) -> Optional[dict[str, Any]]:
    """One thing they said -> {"reply", "chips", "state", "wrote"}; None = not for this talk. ``book`` = DueReminders, ``facts`` = what their photo shows, ``way`` = how
    to reach the page of what is kept (one_setup.way), ``begin`` = they want to see what was offered and waits in ``state``."""
    from app.services.shop_talk import _EDIT, _NO, _YES, _own_language

    words, at, now = str(words or "").strip()[:1500], _at(language), now.astimezone(IST)
    said = re.sub(r"[.!,।\s]+", " ", words).strip().casefold()
    waiting: list[dict[str, Any]] = list(state.get("waiting") or [])
    asked = bool(waiting and state.get("asked"))
    shown = exact_sums.with_facts(words, facts)
    talk = list(state.get("talk") or []) or [{"role": "assistant" if t.get("role") == "assistant" else "user", "text": exact_sums.cut(t.get("text"), 600)}
                                             for t in (before or [])[-8:] if str(t.get("text") or "").strip()]
    mine = {str(r["id"]): r for r in book.mine(user) if r["kind"] != REMEMBER}  # tablets and visits are keep_talk.py's
    lang = language if language in _LANG else "en"

    def done(reply: str, *, waits: Any = None, asks: bool = False, wrote: int = 0) -> dict[str, Any]:
        kept = [*talk, {"role": "user", "text": shown}, {"role": "assistant", "text": reply}][-KEEP_TURNS:]
        return {"reply": reply, "chips": list(CHIPS.get(language, CHIPS["en"])) if asks else [], "wrote": wrote,
                "state": {"talk": kept, "waiting": waits or [], "asked": asks, "last": reply}}

    def save() -> dict[str, Any]:
        if any(datetime.fromisoformat(c["remind_at"]) <= now for c in waiting):  # said yes much later
            return done(("ఆ గుర్తు చేసే సమయం అయిపోయింది. ఇప్పుడు ఎప్పుడు గుర్తు చేయాలి?", "याद दिलाने का वह समय निकल गया। अब कब याद दिलाऊँ?",
                         "That reminder time is over. When shall I remind you now?")[at], waits=waiting)
        if len(mine) + len(waiting) > MAX_PER_USER:
            return done(("ఇప్పటికే చాలా ఉన్నాయి. కట్టేసినవి చెప్పండి, తీసేసి ఇది పెడతాను.", "पहले से बहुत हैं। जो चुका दिए वे बताइए, हटाकर इसे रखूँगी।",
                         "There are too many already. Tell me which are paid, then I keep this one.")[at], waits=waiting)
        for c in waiting:
            book.save(user, {**c, "lang": lang})
            if c.get("instead_of") in mine:
                book.delete(user, c["instead_of"])
        return done(("సేవ్ చేశాను. ", "सहेज लिया। ", "Saved. ")[at] + listed(waiting, at) + ("." if at != 1 else "।")
                    + (" కట్టేశాక నాకు చెప్పండి.", " चुका दें तो मुझे बताइए।", " Tell me when you have paid.")[at]
                    + (" ఇది గుర్తులు పేజీలో ఉంది.", " यह \"" + _page_hi() + "\" पेज में है।", " It is on the Reminders page.")[at], wrote=1)

    if asked and said in _YES:
        return save()
    if begin and waiting:  # made ready beside an answer that offered it (prepared.py)
        return done(question(waiting, at), waits=waiting, asks=True)
    if waiting and said in _YES:
        return done(question(waiting, at), waits=waiting, asks=True)
    if waiting and said in _NO:
        return done(("సరే, సేవ్ చేయలేదు.", "ठीक है, नहीं सहेजा।", "Okay, not saved.")[at])
    if waiting and said in _EDIT:
        return done(("ఏం మార్చాలి? మొత్తమా, కట్టే రోజా, గుర్తు చేసే సమయమా?", "क्या बदलना है? रकम, भुगतान का दिन या याद दिलाने का समय?",
                     "What shall I change: the amount, the day of paying or the reminder time?")[at], waits=waiting)

    # Short names for the model: a long id written back wrongly would touch nothing, or the wrong one.
    short = {f"k{n}": rid for n, rid in enumerate(mine, 1)}
    kept_words = "; ".join(f"{k}: {told(mine[rid], 2)}" + ("" if mine[rid]["title"] else f" ({mine[rid]['kind']})") for k, rid in short.items()) or "nothing"
    system = SYSTEM % {"language": _LANG.get(language, "the language they write in, in its own script"), "now": f"{now:%A %Y-%m-%d %H:%M}", "kept": kept_words, "rules": exact_sums.RULES,
                       "waiting": (("WAITING FOR THEIR YES: " if asked else "NOT AGREED YET: ") + listed(waiting, 2)) if waiting else "Nothing waits for their yes."}
    messages: list[dict[str, Any]] = []
    for t in [*talk, {"role": "user", "text": shown}]:
        if messages and messages[-1]["role"] == t["role"]:
            messages[-1]["content"] += "\n" + t["text"]
        elif messages or t["role"] == "user":
            messages.append({"role": t["role"], "content": t["text"]})
    seen = "\n".join([*(t["text"] for t in talk), shown, listed(waiting, 2), kept_words])
    may, note, force, doubted, sure = exact_sums.numbers(seen), "", "any", False, False

    def one_of_kept(given: dict[str, Any]) -> str:
        rid = short.get(str(given.get("id") or given.get("instead_of") or "").strip().rstrip(":"))
        if not rid:
            raise ToolError("No such one in KEPT: ask which one.")
        return rid

    for _round in range(MAX_ROUNDS):
        data = ask(system=system + note, tools=TOOLS, messages=messages, force=force)
        force = "any"  # left free, it asked "shall I save it?" in its own words and the yes that followed kept nothing (real model 2026-12-29)
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        uses = [b for b in blocks if b.get("type") == "tool_use"]
        spoken = [str((u.get("input") or {}).get("words") or "") for u in uses if u.get("name") == "say"] if all(u.get("name") == "say" for u in uses) else []
        if spoken or not uses:
            texts = spoken or [str(b.get("text") or "") for b in blocks if b.get("type") == "text"]
            reply = _own_language(" ".join(re.sub(r"[*_#`]+", "", t).strip() for t in texts).strip(), language)
            own = {n for n in exact_sums.numbers(reply) - may if n > 31 and n != now.year and n != now.year + 1}
            if reply and not own and not _refuses(reply):
                return done(reply, waits=waiting)
            note = "\n\nBEFORE YOU ANSWER THIS TIME: " + ("say only amounts from KEPT, their words or `calculate`." if own else "you can keep it and remind them. Use a tool now.")
            force = "calculate" if own else "any"
            continue
        names = [u.get("name") for u in uses]
        if "leave" in names:
            return None
        if "where" in names and mine and way:
            some = sorted(mine.values(), key=lambda r: str(r["due_on"]))[:3]
            head = (f"మీరు దాచమన్నవి {len(mine)} ఉన్నాయి. ", f"आपकी रखवाई हुई {len(mine)} चीज़ें हैं। ", f"I am keeping {len(mine)} for you. ")[at] if len(mine) > 3 else ""
            return {**done(head + listed(some, at) + ("। " if at == 1 else ". ") + way, waits=waiting, asks=asked), "page": True}
        if "where" in names:
            return None  # nothing of theirs is kept here: they mean something else
        if "confirm" in names and asked:
            return save()
        if "drop" in names and (sure or not re.search(r"\d", words)):  # "15000 cheyi" was taken for a no (real model 2027-01-02)
            return done(("సరే, సేవ్ చేయలేదు.", "ठीक है, नहीं सहेजा।", "Okay, not saved.")[at])
        # Everything is looked at before anything is written: several can come in one breath, and none may be lost or done twice.
        new, over, answers, wrong = [], [], [], False
        for use in uses:
            given, name, bad = use.get("input") if isinstance(use.get("input"), dict) else {}, use.get("name"), False
            try:
                if name == "calculate":
                    answer, figures = exact_sums.run(given, seen)
                    may |= figures
                elif name == "keep":
                    c = check(given, now)
                    if given.get("instead_of"):
                        c["instead_of"] = one_of_kept({"id": given["instead_of"]})
                    amount = (c["amount_paise"] or 0) / 100
                    if not doubted and (amount not in may if amount else any(n >= 100 for n in exact_sums.numbers(seen) if n not in (now.year, now.year + 1))):
                        doubted = True
                        raise ToolError(f"rupees {amount:g} stands nowhere in this talk. After a sum it is the total given last; a new sum = `calculate` first. They said it in words = the same again." if amount else
                                        "`rupees` is missing. An amount for it stands in this talk (after a sum: the total given last) = `keep` again with it; truly none = the same again.")
                    new.append(c)
                    answer = "ready"
                elif name == "say":
                    answer = "Not said: something else comes with it."
                elif name in ("paid", "stop"):
                    over.append((name, one_of_kept(given)))
                    answer = "ready"
                else:
                    sure = sure or name == "drop"
                    raise ToolError("They gave a number: that changes what is waiting, make it again with it. Truly a no = drop again." if name == "drop" else
                                    "Nothing waits for a yes: use `keep` first." if name == "confirm" else "No such tool.")
            except (ToolError, exact_sums.SumError) as error:
                answer, bad, wrong = str(error), True, True
            answers.append({"type": "tool_result", "tool_use_id": use.get("id"), "content": answer, **({"is_error": True} if bad else {})})
        if wrong or "calculate" in names:
            for a in answers:
                if a["content"] == "ready":
                    a["content"] = "Right, but not done yet: call it again together with the corrected ones."
            messages += [{"role": "assistant", "content": blocks}, {"role": "user", "content": answers}]
            continue
        lines = []
        for name, rid in dict.fromkeys(over):
            what = mine[rid]["title"] or money(mine[rid]["amount_paise"]) or day_words(date.fromisoformat(mine[rid]["due_on"]), at)
            if name == "stop":
                book.stop(user, rid)
                lines.append((f"సరే, {what} ఇక గుర్తు చేయను.", f"ठीक है, {what} अब याद नहीं दिलाऊँगी।", f"Okay, no more reminders for {what}.")[at])
                continue
            after = book.paid(user, rid)
            lines.append((f"సరే, {what} కట్టేసినట్టు రాశాను.", f"ठीक है, {what} चुका दिया, लिख लिया।", f"Okay, {what} is marked as paid.")[at])
            if after["status"] == "on":
                nxt = day_words(date.fromisoformat(after["due_on"]), at)
                lines.append((f"మళ్లీ కట్టాల్సింది {nxt}.", f"अगली बार {nxt}।", f"The next one is on {nxt}.")[at])
        if new:
            return done(" ".join([*lines, question(new, at)]), waits=new, asks=True, wrote=int(bool(over)))
        return done(" ".join(lines), waits=waiting, wrote=1)
    return None
