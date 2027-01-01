"""Customer care about an order, by talk (owner 2026-12-26): the model hears what went wrong and calls order_care.py; what may be done, every
amount and every state come from there. It never promises money and never says who is right."""
from __future__ import annotations

import re
import time
from typing import Any, Callable, Optional

from app.services import care_ticket
from app.services import counter_talk as ct
from app.services import crisis_support
from app.services import shopkeeper_talk as st
from app.services.aloud import SAY_LITTLE
from app.services.order_care import EMERGENCY, GOODS, SAID
from app.services.pos_store import PosError

MAX_ROUNDS = 4
RULES = """You are ASKODOX's customer care in India. You help ONE customer with ONE order at a real shop. Everything is real.

HOW YOU TALK
- Like a kind, calm person who helps, never like a form. """ + SAY_LITTLE + """ No lists, no headings, no markdown, no emoji.
- First feel with them in a few words, once. Then help. One question at a time, never the same one twice.
- Never say who is right or wrong, never blame the customer, the shop or the delivery person, never call anything a fraud.

FACTS
- Only THE ORDER below is true. Amounts only from there, as digits (₹40). What it does not say you do not know: say so.
- ASKODOX never holds the money: the SHOP gives it back. Never promise money, an amount, a day or that the shop will agree.
- The shop has its time to answer; when it does not, an ASKODOX person looks by himself and calls them back. That you may say, never at what hour.

TOOLS
- Words written beside a tool call are NOT heard. Call the tool, then speak.
- They told something that went wrong and it is not under OPEN TROUBLES yet: `tell_trouble` FIRST, in the same turn, with their own words. Writing never waits for a question:
  which of the things it was or how bad is asked afterwards, if at all, and the shop sees their words anyway. Anger or "cheats" with a trouble in it: the trouble is written. Somebody ill after eating: unsafe, at once.
  Late, broken, leaned (squashed, spilt), bad, missing (a part of it did not come: "one plate did not come"), wrong (another thing came), not_came (NOTHING of the order came), paid (they paid, the shop does not see it),
  cancel (they do not want it any more), unsafe (somebody got ill or hurt, was threatened or abused, or a medicine is wrong), other.
- A trouble under OPEN TROUBLES asks them something: their yes, another amount or no goes into `answer`. Never answer for them.
- They want the goods to be taken back: `take_back`. They ask for a person, or are very upset after the shop said no: `ask_person`.
- They only ask how it stands: answer from OPEN TROUBLES, no tool.
- Unsafe: before anything else tell them to call 108 when somebody is ill, 112 in danger. Never advise a medicine or a dose.
- Never speak of tools, cases or systems.
- If they sincerely ask whether you are a person: you are ASKODOX's AI.

LANGUAGE: %(language)s
%(order)s"""

TOOLS: list[dict[str, Any]] = [
    {"name": "tell_trouble", "description": "Write down what went wrong with this order; the shop is asked at once.",
     "input_schema": {"type": "object", "required": ["kind"], "properties": {
         "kind": {"type": "string", "enum": list(SAID), "description": "one thing or plate not there = missing; the whole order never came = not_came"}, "words": {"type": "string", "description": "what is wrong, as they told it"},
         "items": {"type": "array", "items": {"type": "integer"}, "maxItems": 20, "description": "which things of the order, by their number, when they said"}}}},
    {"name": "answer", "description": "Their own answer to what an open trouble asks them now.",
     "input_schema": {"type": "object", "required": ["trouble", "answer"], "properties": {
         "trouble": {"type": "integer", "description": "its number"}, "answer": {"type": "string", "enum": ["yes", "change", "no"]},
         "rupees": {"type": "integer", "description": "change of an offer: the amount they named"}, "words": {"type": "string"}}}},
    {"name": "take_back", "description": "They want the shop to take the goods back.",
     "input_schema": {"type": "object", "properties": {"words": {"type": "string"}, "kind": {"type": "string", "enum": list(GOODS[1:])}}}},
    {"name": "ask_person", "description": "They want a person of ASKODOX to look at it.", "input_schema": {"type": "object", "properties": {"words": {"type": "string"}}}}]
# Only when an answer without a tool is sent back: it must say what their words were, and "nothing to write" is one of the choices.
NOTHING = {"name": "nothing_to_write", "description": "Their words only asked, greeted or thanked: no trouble was told and nothing that waits was answered.",
           "input_schema": {"type": "object", "properties": {}}}

_SAID = {"te": {"hello": "నమస్తే అండి. {shop} ఆర్డర్ గురించి చెప్పండి, ఏమైంది?", "again": "సరిగ్గా వినలేదండి, ఇంకోసారి చెప్తారా?"},
         "hi": {"hello": "नमस्ते जी। {shop} के ऑर्डर के बारे में बताइए, क्या हुआ?", "again": "ठीक से सुना नहीं, एक बार फिर बताइए?"},
         "en": {"hello": "Hello. Tell me about your order from {shop}: what happened?", "again": "I did not hear that well. Could you say it once more?"}}
# Money is never promised: "you will get your money back" is the shop's to say, and only once it has.
_PROMISE = re.compile(r"డబ్బు\S*\s+(?:తప్పకుండా\s+)?(?:తిరిగి\s+)?(?:వస్తుంది|వచ్చేస్తుంది|వస్తాయి|ఇస్తాం|ఇప్పిస్తాం)|(?:तुम्हारे|आपके)?\s*पैसे\s+(?:ज़रूर\s+)?(?:वापस\s+)?(?:मिल जाएँगे|मिल जाएंगे|लौटा देंगे)|"
                      r"\b(?:you will|you'll|we will|we'll) (?:definitely |surely )?(?:get|receive|refund|return|give)\b[^.?!]{0,30}\b(?:money|refund|₹)", re.IGNORECASE)


def order_words(view: dict[str, Any]) -> str:
    """THE ORDER and its troubles: all the model may say."""
    lines = [f"THE ORDER: from {view['business_name']}, {view['kind']}, told on {str(view.get('placed_at') or '')[:16]}. Where it stands: {(view.get('stage_text') or {}).get('en', '')}"]
    lines += [f"{n}. {i['name']} ×{i['qty']:g}" + (" (not available)" if i.get("status") == "unavailable" else "") for n, i in enumerate(view.get("items") or [], 1)]
    bill = view.get("invoice")
    if bill:
        lines.append(f"Bill ₹{ct.rupees(bill['total_paise'])}, paid ₹{ct.rupees(bill['paid_paise'])}, still due ₹{ct.rupees(bill['balance_paise'])}")
    if (view.get("promise") or {}).get("en"):
        lines.append(f"The shop's estimate: {view['promise']['en']}")
    if (view.get("refund") or {}).get("en"):
        lines.append(view["refund"]["en"])
    if view.get("business_phone"):
        lines.append(f"The shop's phone: {view['business_phone']}")
    lines.append(f"{st.MOMENT.strip()}\nOPEN TROUBLES:" + ("" if view.get("care") else " none"))
    lines += [f"{n}. {c['kind_en']}: {c['en']}" + (f" (they may say {', '.join(c['can'])})" if c["can"] else " (nothing to answer now)") for n, c in enumerate(view.get("care") or [], 1)]
    return "\n".join(lines)


def wrong(reply: str, facts: str, language: str) -> str:
    """Why this answer may not go out; "" = it may."""
    if language in ("te", "hi") and len(re.findall(r"[A-Za-z]", reply)) > 6 and not re.search(r"[\u0900-\u0d7f]", reply):
        return st._IN_ENGLISH + ("Telugu, in Telugu letters." if language == "te" else "Hindi, in Devanagari letters.")
    bad = [n for n in st.money_in(reply) if n not in set(st.money_in(facts))]
    if bad:
        return f"₹{bad[0]} stands nowhere in THE ORDER: say no amount that is not there."
    if _PROMISE.search(reply):
        return "never promise that money comes: the shop was asked and answers; you tell them then."
    return ""


def turn(state: dict[str, Any], words: str, *, ask: Callable[..., dict[str, Any]], care: Any, desk: Any, user: str, order_id: str, language: str = "te",
         enter: bool = False) -> dict[str, Any]:
    """One thing the customer said -> {reply, cases, kinds, state}."""
    started, words = time.monotonic(), " ".join(str(words or "").split())[:1500]
    messages, log, usage = list(state.get("messages") or []), list(state.get("log") or []), dict(state.get("usage") or {})
    said, own = _SAID.get(language, _SAID["en"]), care_ticket.own_words(log, words)
    view = desk.view_mine(user, order_id)
    reply = ""

    def out() -> dict[str, Any]:
        kept = {**state, "order_care": order_id, "messages": messages, "usage": usage,
                "log": log + ([] if enter else [{"who": "buyer", "text": words}]) + [{"who": "care", "text": reply, "ms": int((time.monotonic() - started) * 1000)}]}
        return {"reply": reply, "state": kept, "shop": view["business_name"], **{k: v for k, v in care.view(order_id, user).items()}}

    if enter:
        lang = language if language in ("te", "hi") else "en"
        reply = " ".join(c[lang] for c in view.get("care") or [])[:400] or said["hello"].format(shop=view["business_name"])
        messages += [{"role": "user", "content": "(The customer has come.)"}, {"role": "assistant", "content": reply}]
        return out()
    messages = st._recent_messages(messages) + [{"role": "user", "content": words}]
    spoken, note, checked, unsafe, must = [], "", 0, False, False
    named: list[int] = []
    for _round in range(MAX_ROUNDS):
        facts = order_words(view)
        data = ask(system=RULES % {"language": st._LANG.get(language, "the language they write in, in its own script."), "order": facts} + note,
                   tools=[*TOOLS, NOTHING] if must else TOOLS, messages=messages, **({"force": "any"} if must else {}))
        must = False
        for key, count in (data.get("usage") or {}).items():
            if isinstance(count, int):
                usage[key] = usage.get(key, 0) + count
        usage["calls"] = usage.get("calls", 0) + 1
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        texts = [t for t in (st.without_thoughts(st.plain(str(b.get("text") or "")), language) for b in blocks if b.get("type") == "text") if t]
        calls = [b for b in blocks if b.get("type") == "tool_use"]
        if not calls:
            why = "speak to the customer now, in their language." if not texts else wrong(" ".join(texts), facts, language)
            waits = [f"{n}. {c['en']}" for n, c in enumerate(view.get("care") or [], 1) if c["can"]]
            # Real model 2026-12-26: it asked which plate and wrote nothing, and said "I am writing it" to a yes without writing the yes.
            if not why and _round == 0 and (waits or not view.get("care") and any(t.rstrip().endswith("?") for t in texts)):
                must, note = True, "\n\nBEFORE YOU ANSWER: nothing of what they just said is written. " + (
                    "This waits for their word: " + " / ".join(waits) + " They agree (enough, fine, all right) -> `answer` yes; another amount -> `answer` change; they refuse -> `answer` no. " if waits else "") + (
                    "Anything new that went wrong -> `tell_trouble` with their words, whatever is still unclear. They only asked -> `nothing_to_write`.")
                continue
            if why and checked < 1:
                checked, note = 1, f"\n\nBEFORE YOU ANSWER THIS TIME: {why}"
                continue
            spoken = [p for t in texts for p in re.split(r"(?<=[.?!।\n])\s+", t) if not wrong(p, facts, language)]
            break
        note = ""
        messages.append({"role": "assistant", "content": blocks})
        answers = []
        for call in calls:
            given, failed = call.get("input") if isinstance(call.get("input"), dict) else {}, False
            try:
                if call.get("name") == NOTHING["name"] and not named:
                    offered = [(n, c) for n, c in enumerate(view.get("care") or [], 1) if c["state"] == "offer"]
                    named = [x for x in (int(d) for d in re.findall(r"\d{2,6}", words.translate(st._DIGITS))) if offered and x * 100 != offered[0][1]["paise"]]
                    if named:  # "that is not enough, take 150 off" went by as a question (real model 2026-12-26). Once: the number may be something else.
                        raise st.ToolError(f"They said {named[0]} and trouble {offered[0][0]} waits for their word. If that is the amount they want: `answer` change with rupees {named[0]}. If the number is something else: `nothing_to_write` again.")
                told, sick = _do(care, view, user, order_id, str(call.get("name") or ""), given, own)
                unsafe = unsafe or sick
                view = desk.view_mine(user, order_id)
                told += " Now: " + (" / ".join(c["en"] for c in view.get("care") or []) or "nothing is open.") + " Say it in one or two short sentences. Promise no money."
            except (st.ToolError, PosError) as error:
                told, failed = (ct.said_error(error) if isinstance(error, PosError) else str(error)), True
            answers.append({"type": "tool_result", "tool_use_id": call.get("id"), "content": told, **({"is_error": True} if failed else {})})
        messages.append({"role": "user", "content": answers})
    lang = 0 if language == "te" else 2 if language == "hi" else 1
    reply = " ".join(spoken) or " ".join(c[("te", "en", "hi")[lang]] for c in view.get("care") or [])[:400] or said["again"]
    if unsafe and "108" not in reply and "112" not in reply:
        reply = f"{EMERGENCY[lang]} {reply}"
    reply = crisis_support.ensure_help_line(words, reply)[0]
    messages.append({"role": "assistant", "content": reply})
    return out()


def _do(care: Any, view: dict[str, Any], user: str, order_id: str, name: str, given: dict[str, Any], said: str = "") -> tuple[str, bool]:
    """said = what the customer typed or spoke: the copy of a complaint holds that, never the model's words."""
    words = st._text(given.get("words"), 300)
    if name == "nothing_to_write":
        return "Then answer what they asked.", False
    if name == "tell_trouble":
        kind, items = str(given.get("kind") or ""), view.get("items") or []
        if kind not in SAID:
            raise st.ToolError("Unknown kind.")
        chosen = [items[n - 1]["product_id"] for n in given.get("items") or [] if isinstance(n, int) and 0 < n <= len(items)]
        got = care.report(order_id, kind, user, words=words, products=chosen, said=said)
        return ("The order is cancelled." if got["cancelled"] else "Written, the shop is asked. A copy of their complaint with its number is on this order's page."), kind == "unsafe"
    if name == "answer":
        cases, n = view.get("care") or [], st._int(given.get("trouble"))
        if not 0 < n <= len(cases):
            raise st.ToolError("There is no such trouble.")
        answer = str(given.get("answer") or "")
        if answer == "change" and cases[n - 1]["state"] == "offer" and st._int(given.get("rupees")) <= 0:
            raise st.ToolError("Ask which amount they think is right.")
        care.answer(cases[n - 1]["id"], user, answer, amount_paise=max(0, st._int(given.get("rupees"))) * 100, words=words, said=said)
        return "Written.", False
    if name == "take_back":
        care.take_back(order_id, user, str(given.get("kind") or ""), words, said=said)
        return "Written: the shop is asked to take the goods back.", False
    if name == "ask_person":
        care.person(order_id, user, words, said)
        return "Written.", False
    raise st.ToolError("No such tool.")
