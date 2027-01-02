"""WHAT ASKODOX KEEPS FOR A PERSON, by talk (owner 2027-01-02, docs/designs/prepared-for-you/): a reminder that is not about paying, a thing's warranty, a buying
list for the home. It begins after ASKODOX's own offer ("I have this ready, will you look?") or when they ask for it. Sibling of ``to_pay_talk``:
the model hears and calls a tool; dates and times are found and read out here, and nothing is kept before their yes. A time nobody told is asked."""
from __future__ import annotations

import re
import uuid
from datetime import date, datetime, time, timedelta
from typing import Any, Callable, Optional

from app.services import exact_sums
from app.services.aloud import SAY_LITTLE
from app.services.due_reminders import EVERY, IST, MAX_PER_USER, REMEMBER, day_words, next_moment, time_words
from app.services.to_pay_talk import EVERY_WORDS, _WEEK, ToolError, _day
from app.services.work_talk import CHIPS, _LANG, _at

MAX_ROUNDS, KEEP_TURNS, MAX_TIMES, MAX_ITEMS = 5, 12, 6, 30


class ToPay(Exception):
    """It is money they have to pay: to_pay_talk keeps that."""


SYSTEM = """You are ASKODOX in India. You keep for a person what they should not have to remember. Three things: a REMINDER at their times (tablets, a visit to the doctor, an
exam, a service, a birthday ...; it comes as a notification on their phone), the WARRANTY of something they bought, a LIST of things to buy for the home. You CAN do all three.

- FIRST: is it MONEY they have to give or pay on a day (rent, a supplier, an EMI, a bill, a fee; "pay 8000 rent on Monday, remind me")? Then `pay`, at once, also when they say "remind me": another
  part keeps money with its amount.
- Short spoken words in %(language)s, no lists, no markdown. """ + SAY_LITTLE + """
- Everything needed may stand in the talk before: use it, never ask again what was said. Call the tool in this very turn.
- `remind` needs WHAT and WHEN. A part of the day without an hour ("morning", "after food") is no time. If the day or the time was not said: `say` and ask only that. NEVER choose a time yourself, never for
  medicine, and never say how much of a medicine to take.
- It comes every day or every week and they did not say from when: from now on, never ask from which day. Once, without a day: the next time that hour comes ("today" or "tomorrow").
- Days: a weekday they said goes as that word ("monday"), also "today" / "tomorrow"; ASKODOX finds the date. Only a date they said goes as YYYY-MM-DD. "Night 9" = 21:00, "8 and 8" of tablets = 08:00 and 20:00.
  "repu" / "రేపు" / "kal" about something to come = tomorrow. A visit, an exam or a function on a day, and they did not say when to be told: the evening before, 19:00 (never so for
  medicine); `what` then also says the day and hour of the visit itself.
- `warranty` needs the thing; the day of buying and how long are asked once together when both are missing. They do not know = leave it out.
- ASKODOX itself reads it out and asks their yes: the tool is that question. Never ask in words whether to keep or change it, never say it is kept or set.
- Several things in one breath = one tool call for each, all in this turn. They change something while it waits: the tool again with everything. They change one of KEPT: the tool with all of it and
  `instead_of`. They agree in other words: `confirm`. They do not want it: `drop`. No more reminders for one: `stop`. They ask which there are, or where they are: `where`.
- Something that must be looked up, watched or worked out each time, or their words are about something else: `leave`, at once.
NOW: %(now)s
KEPT: %(kept)s
%(waiting)s"""

_WHEN = {"type": "string", "description": "monday ... sunday, today, tomorrow, or YYYY-MM-DD"}
TOOLS: list[dict[str, Any]] = [
    {"name": "remind", "description": "One reminder, for their yes.", "input_schema": {"type": "object", "required": ["what", "times"], "properties": {
        "what": {"type": "string", "description": "two to five words in their language: what they will read on the phone at that time"},
        "times": {"type": "array", "items": {"type": "string"}, "description": "HH:MM, 24 hours, each time of the day they said"},
        "every": {"type": "string", "enum": [e for e in EVERY if e], "description": "how it comes again; leave out = once"},
        "days": {"type": "array", "items": {"type": "string", "enum": list(_WEEK)}, "description": "every week on these days"},
        "on": {**_WHEN, "description": "the day, or the first day: " + _WHEN["description"]},
        "instead_of": {"type": "string", "description": "the id in KEPT this one takes the place of"}}}},
    {"name": "warranty", "description": "The warranty of one thing they bought, for their yes.", "input_schema": {"type": "object", "required": ["item"], "properties": {
        "item": {"type": "string", "description": "brand and thing, as they said it or their bill shows"}, "shop": {"type": "string"}, "bought_on": _WHEN,
        "months": {"type": "integer", "description": "how long the warranty is, in months"}}}},
    {"name": "list", "description": "Things to buy for the home, for their yes.", "input_schema": {"type": "object", "required": ["items"], "properties": {
        "items": {"type": "array", "items": {"type": "string"}, "description": "each thing with its quantity when said, in their language"}}}},
    {"name": "say", "description": "Your own words to them. Never to ask whether to keep something.", "input_schema": {"type": "object", "required": ["why", "words"], "properties": {
        "why": {"type": "string", "enum": ["time_or_day_missing", "warranty_details_missing", "what_missing", "which_one_of_kept", "answer_from_kept"]}, "words": {"type": "string"}}}},
    {"name": "confirm", "description": "They agreed to what is waiting.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "drop", "description": "They do not want what is waiting.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "stop", "description": "No more reminders for one of KEPT.", "input_schema": {"type": "object", "required": ["id"], "properties": {"id": {"type": "string"}}}},
    {"name": "where", "description": "They ask which reminders there are, or where what you keep for them is.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "pay", "description": "It is money they have to pay.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "leave", "description": "Their words are about something else.", "input_schema": {"type": "object", "properties": {}}},
]


def _said(value: Any, limit: int) -> str:
    return " ".join(str(value or "").split())[:limit]


def reminder(given: dict[str, Any], now: datetime) -> dict[str, Any]:
    """What ``DueReminders.remember`` takes, with the next moment."""
    what = _said(given.get("what"), 60)
    times = sorted({str(t).strip().zfill(5) for t in given.get("times") or []})
    if not what or not times:
        raise ToolError("`what` and `times` are needed. Not said = ask them with `say`.")
    if len(times) > MAX_TIMES or not all(re.fullmatch(r"([01]\d|2[0-3]):[0-5]\d", t) for t in times):
        raise ToolError(f"times are HH:MM, 24 hours, at most {MAX_TIMES}.")
    every, days = str(given.get("every") or ""), sorted({_WEEK.index(d) for d in given.get("days") or [] if d in _WEEK})
    every = "week" if days else every if every in EVERY else ""
    if not every and not given.get("on"):
        raise ToolError("Once, on which day? `on` is missing; if it comes again, give `every`. Not said = ask them.")
    start = _day(given["on"], "on", now.date()) if given.get("on") else now.date()
    if not now.date() <= start <= now.date() + timedelta(days=750):
        raise ToolError("That day is over or too far: ask them which day.")
    if every == "week" and not days and not given.get("on"):
        raise ToolError("Every week on which day? Give `days`, or ask them.")
    when = next_moment(times, every, start, now, days)
    if when is None:
        raise ToolError("That time is already over: ask them for another time.")
    return {"kind": "reminder", "what": what, "times": times, "every": every, "days": days, "start": start.isoformat(), "next": when.isoformat(timespec="minutes")}


def warranty(given: dict[str, Any], now: datetime) -> dict[str, Any]:
    from app.services.pos_memberships import add_months

    item = _said(given.get("item"), 80)
    if not item:
        raise ToolError("`item` is needed.")
    said = str(given.get("bought_on") or "").strip().lower()
    bought = None
    if said:
        bought = _day(said, "bought_on", now.date())
        if said in _WEEK and bought > now.date():  # bought on a Monday = the last one
            bought -= timedelta(days=7)
        if not now.date() - timedelta(days=3700) <= bought <= now.date():
            raise ToolError("That day of buying cannot be: ask them.")
    months = given.get("months")
    months = int(months) if isinstance(months, (int, float)) and 0 < months <= 240 else 0
    until = add_months(bought, months) if bought and months else None
    return {"kind": "warranty", "id": f"p{uuid.uuid4().hex[:12]}", "item": item, "shop": _said(given.get("shop"), 60), "bought_on": bought.isoformat() if bought else "",
            "until": until.isoformat() if until else ""}


def things(given: dict[str, Any], others: int) -> dict[str, Any]:
    items = list(dict.fromkeys(i for i in (_said(x, 80) for x in given.get("items") or []) if i))[:MAX_ITEMS]
    if not items:
        raise ToolError("`items` is needed.")
    return {"kind": "list", "items": items, "others": others}


def _hours(times: list[str], at: int) -> str:
    return ", ".join(time_words(time(*map(int, t.split(":"))), at) for t in times)


def _when(c: dict[str, Any], at: int) -> str:
    """Every day, morning 8, night 8. / Sunday, January 3, evening 7."""
    start, every = date.fromisoformat(c["start"]), c.get("every") or ""
    if c.get("days"):
        from app.services.due_reminders import _DAYS

        day = (EVERY_WORDS["week"][at] + " " if at != 2 else "every ") + ", ".join(_DAYS[at][d] for d in c["days"])
    elif every == "day":
        day = EVERY_WORDS["day"][at]
    elif every == "week":
        from app.services.due_reminders import _DAYS

        day = (EVERY_WORDS["week"][at] + " " if at != 2 else "every ") + _DAYS[at][start.weekday()]
    else:
        day = (EVERY_WORDS[every][at] + ", " if every else "") + day_words(start, at)
    return f"{day}, {_hours(c['times'], at)}"


def _of_row(row: dict[str, Any]) -> dict[str, Any]:
    return {"what": row["title"], "times": row["times"], "days": row["days"], "every": row["every"], "start": str(row["due_on"])}


def when_words(row: dict[str, Any], at: int) -> str:
    """When a kept reminder comes, for its page."""
    return _when(_of_row(row), at)


def in_short(row: dict[str, Any]) -> str:
    """One kept row for the brain."""
    from app.services import to_pay_talk

    return f"{row['title']}: {_when(_of_row(row), 2)}" if row["kind"] == REMEMBER else to_pay_talk.told({**row, "remind_at": ""}, 2)


def told(c: dict[str, Any], at: int) -> str:
    if c["kind"] == "reminder":
        return f"**{c['what']}**: {_when(c, at)}"
    if c["kind"] == "list":
        return (f"**{('కొనాల్సినవి', 'खरीदना है', 'To buy')[at]}**: " + ", ".join(c["items"]))
    bought, until = (day_words(date.fromisoformat(c[k]), at) + f", {c[k][:4]}" if c[k] else "" for k in ("bought_on", "until"))
    parts = [c["shop"], (f"కొన్న రోజు {bought}", f"खरीदा {bought}", f"bought on {bought}")[at] if bought else "",
             (f"వారంటీ {until} వరకు", f"वारंटी {until} तक", f"warranty until {until}")[at] if until else ""]
    return f"**{c['item']}**" + (": " if any(parts) else "") + ", ".join(p for p in parts if p)


def question(waiting: list[dict[str, Any]], at: int) -> str:
    """What will be kept, how it comes, and the one question."""
    stop = "। " if at == 1 else ". "
    out = stop.join(told(c, at) for c in waiting) + stop
    kinds = {c["kind"] for c in waiting}
    if "reminder" in kinds:
        out += ("ఆ సమయానికి మీ ఫోన్‌కి నోటిఫికేషన్ వస్తుంది. ", "उस समय आपके फ़ोन पर सूचना आएगी। ", "A notification comes to your phone at that time. ")[at]
    if "warranty" in kinds:
        out += ("ఇది మీ ఫోన్‌లోనే ఉంటుంది. ", "यह आपके फ़ोन में ही रहेगा। ", "It stays on your phone only. ")[at]
    others = max((c.get("others") or 0 for c in waiting), default=0)
    if others:
        out += (f"ఇంటి లిస్ట్‌లో ఉన్న ఇంకో {others} మందికి కూడా కనిపిస్తుంది. ", f"घर की लिस्ट के {others} और लोगों को भी दिखेगा। ", f"{others} more people of your home list see it too. ")[at]
    return out + ("ఇలా ఉంచనా?", "ऐसे रख दूँ?", "Shall I keep it like this?")[at]


OFFER = """You work inside ASKODOX, an app used in India. A person talks with ASKODOX about something, and that is being answered by another part. You look at ONE thing only: did THEY
tell a fact in this talk that matters to them again later, so that ASKODOX should keep it for them? People do not know that ASKODOX can do this. Call exactly one tool.

- `remind`: something at times of the day (tablets), or a day that is coming (exam, interview, doctor, vaccination, function, the next service of a vehicle). Tablets need the times THEY told; none told =
  `nothing`. For a day that is coming: the evening before at 19:00, and `what` names the day and hour itself ("రేపు 10కి ఇంటర్వ్యూ" the way they would read it that evening). "Come again in three months" after a
  service today = that day, 09:00. Never a time of your own for medicine.
- `warranty`: they bought a thing and told how long its warranty is, or the day they bought it.
- `pay`: MONEY that they themselves must pay on a day they told (EMI, rent, fee), also when the bank takes it by itself: then they keep it ready in time. "On the 5th of every month" = the next 5th, every
  month. Never for anything else.
- `list`: the best answer to them is a list of things to buy for cooking or for the home.
- `nothing`: none of these, it is in KEPT or OFFERED, they only ask in general, it is their shop's or office's work, or there is a death, an illness that is worrying now, pain, anger or danger.
- `line`: ONE short sentence to them in %(language)s, in the letters THEY write in: it is READY for them (say what, with the times or the day), and will they look at it once. Nothing is kept yet: never
  "saved", "kept", "set", "I will remind you". Warm, plain, never an advert. Like these, in their language: "నాన్నగారి మాత్రలకి ఉదయం 8, రాత్రి 8 గుర్తు సిద్ధం చేశాను, ఒకసారి చూస్తారా?" / "nanna tablets ki udayam 8,
  ratri 8 gurthu siddham chesanu, okasari chustara?" / "ఫ్రిజ్ వారంటీ మీ కోసం రాసి సిద్ధంగా ఉంచాను, ఒకసారి చూస్తారా?" / "माँ की गोली के लिए सुबह 7, रात 9 का रिमाइंडर तैयार है, एक बार देखेंगे?" / "I have a reminder ready for
  the interview on the 11th, will you look at it once?"
- Days: a weekday they said goes as that word ("monday"), also "today" / "tomorrow"; any other day as YYYY-MM-DD, worked out from NOW.
NOW: %(now)s
KEPT: %(kept)s
OFFERED: %(offered)s"""


def _offer_tools(may: Callable[[str], bool]) -> list[dict[str, Any]]:
    from app.services import to_pay_talk

    line = {"type": "string", "description": "the one sentence to them"}
    by = {t["name"]: t for t in TOOLS} | {"pay": next(t for t in to_pay_talk.TOOLS if t["name"] == "keep")}
    out = []
    for name, kind in (("remind", "reminder"), ("warranty", "warranty"), ("pay", "to_pay")):
        if may(kind):
            schema = by[name]["input_schema"]
            props = {k: v for k, v in schema["properties"].items() if k != "instead_of"}
            need = [*schema["required"], *(["what", "rupees"] if name == "pay" else []), "line"]
            out.append({"name": name, "description": by[name]["description"], "input_schema": {**schema, "properties": {**props, "line": line}, "required": need}})
    if may("list"):
        out.append({"name": "list", "description": "A list of things to buy, which the answer gives them.", "input_schema": {"type": "object", "required": ["about", "line"], "properties": {
            "about": {"type": "string", "description": "two to four words naming it, in their language"}, "line": line}}})
    return [*out, {"name": "nothing", "description": "Nothing to keep.", "input_schema": {"type": "object", "properties": {}}}]


_DONE = re.compile(r"\b(?:saved|stored|have (?:kept|set)|i(?:'ll| will) remind)\b|సేవ్ చేశా|దాచాను|సెట్ చేశా|గుర్తు చేస్తా|सहेज (?:लिया|दिया)|सेव कर|याद दिला(?:ऊँ|ऊं|उं)", re.IGNORECASE)


def _honest(line: str, language: str) -> str:
    """Nothing is kept when it is offered: a line that says so is said again without it."""
    if not _DONE.search(line):
        return line
    return ("మీ కోసం ఇది రాసి సిద్ధం చేశాను, ఒకసారి చూస్తారా?", "यह आपके लिए तैयार है, एक बार देखेंगे?", "I have this ready for you, will you look at it once?")[_at(language)]


def prepare(words: str, before: list[dict[str, Any]], *, ask: Callable[..., dict[str, Any]], language: str, now: datetime, may: Callable[[str], bool], kept: str = "", offered: str = "",
            facts: str = "") -> Optional[dict[str, Any]]:
    """Beside the answer: what should be kept for them, made ready -> {"kind", "about", "line", "waiting"}, or None. Nothing is kept here."""
    from app.services import to_pay_talk

    now = now.astimezone(IST)
    system = OFFER % {"language": _LANG.get(language, "the language they write in"), "now": f"{now:%A %Y-%m-%d %H:%M}", "kept": kept or "nothing", "offered": offered or "nothing"}
    talk = "\n".join(f"{'ASKODOX' if t.get('role') == 'assistant' else 'PERSON'}: {exact_sums.cut(t.get('text'), 400)}" for t in before[-6:] if str(t.get("text") or "").strip())
    messages: list[dict[str, Any]] = [{"role": "user", "content": (f"THE TALK BEFORE:\n{talk}\n\n" if talk else "") + f"THE PERSON NOW: {exact_sums.with_facts(words[:1500], facts)}"}]
    for _round in range(2):
        blocks = [b for b in (ask(system=system, tools=_offer_tools(may), messages=messages, force="any", keep=False).get("content") or []) if isinstance(b, dict)]
        use = next((b for b in blocks if b.get("type") == "tool_use"), None)
        given = use.get("input") if use and isinstance(use.get("input"), dict) else {}
        name, line = (use or {}).get("name"), _honest(re.sub(r"[*_#`]+", "", _said(given.get("line"), 300)).strip(), language)
        if name not in ("remind", "warranty", "pay", "list") or len(line) < 12 or "http" in line:
            return None
        try:
            if name == "list":
                return {"kind": "list", "about": _said(given.get("about"), 60), "line": line, "waiting": []}
            if name == "pay":
                c = to_pay_talk.check(given, now)
                return {"kind": "to_pay", "about": c["title"], "line": line, "waiting": [c]} if c["amount_paise"] else None
            c = reminder(given, now) if name == "remind" else warranty(given, now)
            if name == "warranty" and not (c["bought_on"] or c["until"]):
                return None
            return {"kind": c["kind"], "about": c.get("what") or c.get("item") or "", "line": line, "waiting": [c]}
        except ToolError as error:
            messages += [{"role": "assistant", "content": blocks},
                         {"role": "user", "content": [{"type": "tool_result", "tool_use_id": use.get("id"), "content": f"{error} Not told by them = `nothing`.", "is_error": True}]}]
    return None


def turn(state: dict[str, Any], words: str, book: Any, home: Any, user: str, *, ask: Callable[..., dict[str, Any]], language: str = "te", now: datetime, facts: str = "",
         before: Optional[list[dict[str, Any]]] = None, begin: Optional[dict[str, Any]] = None, on_phone: bool = False, list_open: bool = True, shop_side: bool = False,
         own: Optional[Callable[[str], str]] = None) -> Optional[dict[str, Any]]:
    """One thing they said -> {"reply", "chips", "state", "wrote", "page", "keep"}; None = not for this talk. ``book`` = DueReminders, ``home`` = FamilyLists,
    ``begin`` = what was offered ({kind, about}) and is looked at now, ``on_phone`` = this app can keep a warranty, ``list_open`` = it has the home's list,
    ``own`` = puts a fixed English sentence into their language. Raises ``ToPay``."""
    from app.services import app_words
    from app.services.shop_talk import _EDIT, _NO, _YES, _own_language

    words, at, now = str(words or "").strip()[:1500], _at(language), now.astimezone(IST)
    mine_words = app_words.checked(language) if at == 2 and language != "en" else {}
    three = CHIPS.get(language) or [mine_words.get(w, w) for w in CHIPS["en"]]
    plain = re.sub(r"[.!,।\s]+", " ", words).strip().casefold()
    yes, edit, no = _YES | {three[0].casefold()}, _EDIT | {three[1].casefold()}, _NO | {three[2].casefold()}
    waiting: list[dict[str, Any]] = list(state.get("waiting") or [])
    asked = bool(waiting and state.get("asked"))
    shown = exact_sums.with_facts(words, facts)
    talk = list(state.get("talk") or []) or [{"role": "assistant" if t.get("role") == "assistant" else "user", "text": exact_sums.cut(t.get("text"), 600)}
                                             for t in (before or [])[-10:] if str(t.get("text") or "").strip()]
    mine = {str(r["id"]): r for r in book.mine(user) if r["kind"] == REMEMBER}
    lang = language if language in _LANG else "en"

    def put(line: str) -> str:
        return (own(line) or line) if own and at == 2 and language != "en" else line

    def done(reply: str, *, waits: Any = None, asks: bool = False, wrote: int = 0, **more: Any) -> dict[str, Any]:
        kept = [*talk, {"role": "user", "text": shown}, {"role": "assistant", "text": reply}][-KEEP_TURNS:]
        return {"reply": reply, "chips": list(three) if asks else [], "wrote": wrote, "page": "", "keep": None, **more,
                "state": {"talk": kept, "waiting": waits or [], "asked": asks, "last": reply, "offer": state.get("offer")}}

    def save() -> dict[str, Any]:
        late = [c for c in waiting if c["kind"] == "reminder" and next_moment(c["times"], c["every"], date.fromisoformat(c["start"]), now, c["days"]) is None]
        if late:  # said yes much later
            return done(put(("ఆ సమయం అయిపోయింది. ఇప్పుడు ఎప్పుడు గుర్తు చేయాలి?", "वह समय निकल गया। अब कब याद दिलाऊँ?", "That time is over. When shall I remind you now?")[at]), waits=waiting)
        new = [c for c in waiting if c["kind"] == "reminder"]
        if len(book.mine(user)) + len(new) > MAX_PER_USER:
            return done(put(("ఇప్పటికే చాలా గుర్తులు ఉన్నాయి. ఏవి వద్దో చెప్పండి, తీసేసి ఇది పెడతాను.", "पहले से बहुत रिमाइंडर हैं। जो नहीं चाहिए बताइए, हटाकर इसे रखूँगी।",
                             "There are too many reminders already. Tell me which ones are not needed, then I keep this one.")[at]), waits=waiting)
        first = None
        for c in new:
            row = book.remember(user, c["what"], c["times"], date.fromisoformat(c["start"]), c["every"], c["days"], lang)
            first = min(filter(None, (first, row["remind_at"])))
            if c.get("instead_of") in mine:
                book.delete(user, c["instead_of"])
        bought = [i for c in waiting if c["kind"] == "list" for i in c["items"]]
        if bought:
            home.add_items(user, home.mine(user)["lists"][0]["id"], bought)
        shelf = next((c for c in waiting if c["kind"] == "warranty"), None)
        out = [("సరే, ఉంచాను.", "ठीक है, रख लिया।", "Done, it is kept.")[at]]
        if first:
            moment = datetime.fromisoformat(first)
            out.append((f"మొదటిది {day_words(moment.date(), 0)}, {time_words(moment.time(), 0)}.", f"पहला {day_words(moment.date(), 1)}, {time_words(moment.time(), 1)}।",
                        f"The first one is on {day_words(moment.date(), 2)}, {time_words(moment.time(), 2)}.")[at])
        if shelf:
            out.append(("ఇప్పుడు బిల్లు ఫోటో కూడా పెట్టండి: రిపేర్‌కి వెళ్తే అదే అడుగుతారు.", "अब बिल की फ़ोटो भी रख दीजिए: मरम्मत के समय वही माँगेंगे।",
                        "Now add the bill's photo too: that is what they ask for when it needs repair.")[at])
        else:
            out.append(("ఇంకోటి కావాలంటే ఇలాగే చాట్‌లో చెప్పండి చాలు.", "और कुछ रखना हो तो ऐसे ही चैट में बता दीजिए।", "For another one just tell me here in the chat.")[at])
        kinds = {c["kind"] for c in waiting}
        return done(put(" ".join(out)), wrote=1, page="warranty" if shelf else "reminder" if "reminder" in kinds else "list",
                    keep=[{k: v for k, v in c.items()} for c in waiting if c["kind"] == "warranty"] or None)

    if begin and waiting:  # made ready beside the answer that offered it
        return done(put(question(waiting, at)), waits=waiting, asks=True)
    if asked and plain in yes:
        return save()
    if waiting and plain in yes:
        return done(put(question(waiting, at)), waits=waiting, asks=True)
    if waiting and plain in no:
        return {**done(put(("సరే, ఉంచలేదు.", "ठीक है, नहीं रखा।", "Okay, not kept.")[at])), "refused": True}
    if waiting and plain in edit:
        return done(put(("ఏం మార్చాలి?", "क्या बदलना है?", "What shall I change?")[at]), waits=waiting)

    short = {f"k{n}": rid for n, rid in enumerate(mine, 1)}
    kept_words = "; ".join(f"{k}: {in_short(mine[rid])}" for k, rid in short.items()) or "no reminders"
    stands = ("WAITING FOR THEIR YES: " if asked else "NOT AGREED YET: ") + "; ".join(told(c, 2) for c in waiting) if waiting else "Nothing waits for their yes."
    if begin:
        stands += f"\nThey want to see what was just offered: {begin['kind']}, {begin['about']}. Make it now from this talk (a list: everything the answer named, with the quantities)."
    if not on_phone:
        stands += "\nThis phone's app cannot keep a warranty: `leave` for that."
    if not list_open:
        stands += "\nA buying list cannot be kept on this phone yet: `leave` for that."
    if shop_side:
        stands += "\nThey speak as the keeper of their shop now: what a CUSTOMER took (tablets for 2 months), owes or ordered stands in the shop's own books, also when they say remind me: `leave` for that, never `pay`."
    system = SYSTEM % {"language": _LANG.get(language, "the language they write in, in its own script"), "now": f"{now:%A %Y-%m-%d %H:%M}", "kept": kept_words, "waiting": stands}
    messages: list[dict[str, Any]] = []
    for t in [*talk, {"role": "user", "text": shown}]:
        if messages and messages[-1]["role"] == t["role"]:
            messages[-1]["content"] += "\n" + t["text"]
        elif messages or t["role"] == "user":
            messages.append({"role": t["role"], "content": t["text"]})

    def one_of_kept(key: Any) -> str:
        rid = short.get(str(key or "").strip().rstrip(":"))
        if not rid:
            raise ToolError("No such one in KEPT: ask which one.")
        return rid

    doubted, sure = bool(waiting), False
    for _round in range(MAX_ROUNDS):
        data = ask(system=system, tools=TOOLS, messages=messages, force="any")
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        uses = [b for b in blocks if b.get("type") == "tool_use"]
        names = [u.get("name") for u in uses]
        if not uses or "leave" in names:
            return None
        if "pay" in names:
            raise ToPay
        if all(n == "say" for n in names):
            reply = _own_language(" ".join(re.sub(r"[*_#`]+", "", str((u.get("input") or {}).get("words") or "")).strip() for u in uses).strip(), language)
            return done(reply, waits=waiting) if reply else None
        if "where" in names:
            if not mine:
                return None
            some = sorted(mine.values(), key=lambda r: str(r["remind_at"]))[:5]
            head = (f"{len(mine)} గుర్తులు ఉన్నాయి. ", f"{len(mine)} रिमाइंडर हैं। ", f"There are {len(mine)} reminders. ")[at]
            listed = ("। " if at == 1 else ". ").join(told({"kind": "reminder", **_of_row(r)}, at) for r in some)
            return done(put(head + listed + ("।" if at == 1 else ".")), waits=waiting, asks=asked, page="reminder")
        if "confirm" in names and asked:
            return save()
        if "drop" in names and (sure or not re.search(r"\d", words)):  # "15000 cheyi" was taken for a no (real model 2027-01-02)
            return {**done(put(("సరే, ఉంచలేదు.", "ठीक है, नहीं रखा।", "Okay, not kept.")[at])), "refused": True}
        # Everything is looked at before anything is written.
        new, over, answers, wrong = [], [], [], False
        for use in uses:
            given, name, bad = use.get("input") if isinstance(use.get("input"), dict) else {}, use.get("name"), False
            try:
                answer = "ready"
                if name == "remind":
                    c = reminder(given, now)
                    if not doubted and any(n >= 100 and n not in (now.year, now.year + 1) for n in exact_sums.numbers(f"{words} {c['what']}")):
                        doubted = True  # "give the supplier 12000 on Monday, remind me" was kept without its amount (real model 2027-01-02)
                        raise ToolError("An amount stands in their words. Money they have to pay or give = `pay`. It is no money = the same again.")
                    if given.get("instead_of"):
                        c["instead_of"] = one_of_kept(given["instead_of"])
                    new.append(c)
                elif name == "warranty":
                    if not on_phone:
                        raise ToolError("This phone's app cannot keep a warranty: `leave`.")
                    new.append(warranty(given, now))
                elif name == "list":
                    if not list_open:
                        raise ToolError("A buying list cannot be kept on this phone yet: `leave`.")
                    new.append(things(given, home.others(user)))
                elif name == "stop":
                    over.append(one_of_kept(given.get("id")))
                elif name == "say":
                    answer = "Not said: something else comes with it."
                else:
                    sure = sure or name == "drop"
                    raise ToolError("They gave a number: that changes what is waiting, make it again with it. Truly a no = drop again." if name == "drop" else
                                    "Nothing waits for a yes: use the tool for it first." if name == "confirm" else "No such tool.")
            except ToolError as error:
                answer, bad, wrong = str(error), True, True
            answers.append({"type": "tool_result", "tool_use_id": use.get("id"), "content": answer, **({"is_error": True} if bad else {})})
        if wrong:
            for a in answers:
                if a["content"] == "ready":
                    a["content"] = "Right, but not done yet: call it again together with the corrected ones."
            messages += [{"role": "assistant", "content": blocks}, {"role": "user", "content": answers}]
            continue
        lines = []
        for rid in dict.fromkeys(over):
            book.stop(user, rid)
            lines.append((f"సరే, {mine[rid]['title']} ఇక గుర్తు చేయను.", f"ठीक है, {mine[rid]['title']} अब याद नहीं दिलाऊँगी।", f"Okay, no more reminders for {mine[rid]['title']}.")[at])
        if new:
            return done(put(" ".join([*lines, question(new, at)])), waits=new, asks=True, wrote=int(bool(over)))
        if lines:
            return done(put(" ".join(lines)), waits=waiting, wrote=1)
    return None
