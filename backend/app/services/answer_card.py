"""One-screen answer cards (owner 2026-11-24, design artifact WfPV8AhvZsPFqmwzYpfvap "OneScreen" + "Best - v2").

Every chat answer must fit ONE phone screen (360 px and up, every language): a big short answer line with a voice
button on top, up to 4 big icon tabs in the middle (tap = the content changes inside the same card, sideways swipe
cards for more), one big action button + mic at the bottom, quick replies as buttons whose follow-up shows INSIDE the
card. Photo / SMS checks add a risk meter, "what I saw in the SMS" with money / sender / link coloured, one button
that opens the person's UPI / bank app, 3 don'ts as icon tiles, "send to family" and feedback.

How it works (only for app builds that send the ``answer_card`` capability; older builds see no change):

1. The brain writes the reply in two parts: the short spoken part, a line ``[[more]]``, then the details.
   The app shows / speaks only the part before the mark (``spoken_part``).
2. After the answer, ``build`` turns reply + the person's words + what the photo showed into a CARD (one fast model
   call, JSON). ``clean`` validates every field: sizes, enums, at most 4 tabs / 3 don'ts / 4 replies, and every
   action is checked against what is safe (helplines, numbers and https links that are in the answer or the
   attachment, never invented).
3. No model / bad JSON -> ``from_text`` builds a smaller card from the reply itself (headline, sections as tabs,
   numbered steps, [risk] lines as don'ts, "(a) ... (b) ..." choices as quick replies). The plain ``reply`` always
   stays in the decision as the fallback for old apps.
"""
from __future__ import annotations

import json
import logging
import re
from typing import Any

logger = logging.getLogger(__name__)

CAPABILITY = "answer_card"
MARK = "[[more]]"
VERSION = 1

MAX_TABS = 4
MAX_ITEMS = 6
MAX_DONTS = 3
MAX_REPLIES = 4
MAX_ACTIONS = 2

KINDS = ("answer", "check")
RISKS = ("safe", "careful", "danger")
TAB_STYLES = ("cards", "grid", "checklist", "steps", "text")
TAB_ICONS = ("money", "types", "who", "papers", "steps", "info", "warning", "time", "place", "phone", "compare",
             "tips", "rules", "list", "chart", "shop", "food", "health", "travel", "legal")
DONT_ICONS = ("link", "otp", "reply", "pin", "money", "call", "app", "share", "card", "screen")
TONES = ("ok", "warn", "danger", "neutral")
MARK_KINDS = ("money", "sender", "link", "date", "number")
ACTION_KINDS = ("call", "open_url", "open_upi", "sms", "ask", "bank_help", "block_help", "share")

# Numbers that are safe to dial / text without being in the answer (India helplines).
SAFE_CALLS = {"1930": "Cyber crime helpline", "112": "Emergency", "100": "Police", "101": "Fire", "108": "Ambulance",
              "102": "Ambulance", "181": "Women helpline", "1098": "Child helpline", "14567": "Elder helpline",
              "1915": "Consumer helpline", "14404": "Consumer helpline", "155260": "Cyber fraud",
              "1800114000": "National consumer helpline", "14416": "Tele-MANAS"}
SAFE_SMS = {"1909": "TRAI spam report", "7726": "Spam report (SPAM)"}
SAFE_URL_HOSTS = ("cybercrime.gov.in", "sancharsaathi.gov.in", "www.sancharsaathi.gov.in", "www.cybercrime.gov.in",
                  "rbi.org.in", "www.rbi.org.in", "cms.rbi.org.in", "consumerhelpline.gov.in", "www.mudra.org.in",
                  "mudra.org.in", "udyamregistration.gov.in", "www.udyamregistration.gov.in", "npci.org.in",
                  "www.npci.org.in", "incometax.gov.in", "www.incometax.gov.in", "gst.gov.in", "www.gst.gov.in",
                  "uidai.gov.in", "myaadhaar.uidai.gov.in", "www.india.gov.in", "pmkisan.gov.in", "jansamarth.in",
                  "www.jansamarth.in", "sachet.rbi.org.in", "tafcop.sancharsaathi.gov.in")

_CARD_SHAPE = (
    "One-screen answer (this app draws the answer as ONE phone-screen card): write the reply in two parts. "
    "PART 1 (shown big and read aloud): the direct answer in ONE short line (at most 15 words), then at most one more "
    "short sentence. No headings, no lists, no question lists in part 1. Then a line that is exactly [[more]] . "
    "PART 2 (drawn as tabs, swipe cards, steps and buttons, never read aloud): the details as 2-4 short sections, "
    "each a '## ' heading of 1-2 words (e.g. Types / Who / Papers / How, in the user's language and the same script they typed) with short points, "
    "numbered steps where order matters, [risk] lines for things not to do, and when you need the user to choose, "
    "a last section '## Choose' with 2-4 short options as '- ' points (never '(a) (b) (c) type'). "
    "Keep every point under 12 words. Part 2 may be empty for a short chat reply (then no [[more]] line). "
)

_ANSWER_LAWS = (
    "SIZE THE ANSWER TO THE QUESTION: feelings, comfort or encouragement, small talk, a joke, a greeting and a refusal "
    "of something harmful get PART 1 ONLY -- warm plain sentences, no headings, no lists, no options, no [[more]] (a "
    "refusal = one short line why + one safe thing they can do instead). A fix-it question (something not working) "
    "gets the 3-4 most likely fixes first, not every possible step; offer to go further. Never assume a city, date "
    "or detail the user did not give -- use the known location only when the question is about places. "
    "A LIMIT ON LENGTH IS A LAW: when the user limits the answer (one word, one line, two lines, a few lines, in short, "
    "briefly, in one sentence), write exactly that much and NO part 2 and no [[more]] line -- no reasons, no extra "
    "points, no follow-up questions. "
    "ANSWER EXACTLY WHAT WAS ASKED, IN THE FORM ASKED: when the user names a form (one line each, a few lines, a "
    "table, steps, a list of names, a letter, a message) give that form and nothing else -- never explain the "
    "meaning of their words unless they asked for the meaning. Give the best answer first, with real names / "
    "numbers; ask at most ONE question AFTER the answer, never only a question. When the user asks you to WRITE "
    "something (letter, email, message, application, notice, speech) give the COMPLETE finished text, never cut, "
    "never a summary or an outline of it. Learning a language: when the user asks for SENTENCES or an example, "
    "write whole sentences in that language (with the meaning in the user's language), never only the meanings of "
    "single words. A presentation / slides: when the user asks for slides, write EVERY slide (title + its points), "
    "never only one slide or an outline of the headings. A shopping ask with a budget: name real models that fit "
    "the budget, and never a model you cannot say is within it. "
    "NEVER PROMISE WHAT THE APP CANNOT SEND (owner phone 2026-12-03: a floor plan answer said a PDF was coming and none "
    "came): when the person asks, the app itself hands over under your answer: PDF and Word files (letters, quotations, "
    "resumes, reports), slides (.pptx), Excel sheets, drawings (plan / layout / flow chart / diagram), charts of "
    "the person's own numbers, and a photo-like picture when they want it real -- so never say you cannot give "
    "these; write the content (for a plan: rooms with sizes and where each sits; for a quotation: items, qty, rate) "
    "and say the file / picture is below. Never name which AI or tool makes it, never mention its cost or credits, "
    "and never promise a video or anything else. 'ANY MORE?': when the user asks for more options, never say there are none unless the shown "
    "results really are all there is -- say what else could be looked for and offer to search further. "
)

PROMPT_RULES = _CARD_SHAPE + _ANSWER_LAWS

# Owner 2026-12-02 ("chips కింద చూపించాలి -- ఖర్చు తగ్గాలి, స్పీడ్ అవ్వాలి"): the big swipe card costs one more AI call
# per answer and arrives late. Chat now answers in short text + tap chips (reply_suggestions); the card is built only
# when the person shared a photo / SMS / file to check (risk meter) or asked for slides / a sheet file.
# ASKODOX_ANSWER_CARD=yes brings back the card on every answer.
_CHIPS_SHAPE = (
    "Short chat answer (the app shows this text with tap chips under it, no big card): give the answer first in 1-2 "
    "short lines; add at most 3-4 short '- ' points only when they really help; no '## ' headings, no [[more]] line, "
    "and no list of options in the text -- the choices go in suggestions (chips) so the person taps instead of "
    "reading. The laws below still win (a letter / message / slides asked for is written complete). "
)

CHIPS_RULES = _CHIPS_SHAPE + _ANSWER_LAWS

_CARD_PROMPT = """You turn an assistant answer into ONE phone-screen answer card for the ASKODOX app (India).
Return ONLY one JSON object, no markdown fence. Every text in the SAME language as the ANSWER (keep English words the
answer itself uses). Use ONLY facts in the ANSWER, the USER MESSAGE or the ATTACHMENT -- never add a fact, price,
number, link or bank name that is not there.

Keys:
- kind: "check" ONLY when the answer judges whether a shared message / paper / screenshot / thing can be trusted (scam,
  genuine, fake, safe to pay or use); a photo asked about for its name, price, use, meaning or steps is "answer".
- label: 2-6 words naming the topic (e.g. "Mudra loan - for your shop").
- headline: the answer in at most 15 words (big line on top).
- speak: what the voice says, at most 2 short sentences.
- risk: only for kind "check": "safe" (looks genuine) | "careful" (not sure, check first) | "danger" (scam / do
  not act); else null. risk_label: 1-2 words for it.
- seen: only for kind "check" when the attachment has text: {"title": short "what I saw in the SMS" in the answer's
  language, "text": the important part of the message copied EXACTLY from the ATTACHMENT (at most 220 chars),
  "marks": [{"text": an exact substring of seen.text, "kind": "money"|"sender"|"link"|"date"|"number"}]}; else null.
- tabs: 0-4 tabs {"id": short ascii id, "label": 1-2 words, "icon": one of %(icons)s, "style": "cards" (swipe
  cards: items with title + big value + sub + body) | "grid" (short tiles: items with title only) | "checklist"
  (things to have: items with title) | "steps" (ordered: items with title + body) | "text" (one short note in
  "note"), "title": optional short heading inside the tab, "items": at most 6, "note": optional 1 sentence}.
  Only tabs the answer has content for. Each item: {"title", "value", "sub", "body"} -- short strings, "" if none.
  Owner 2026-12-01: a box must EXPLAIN, not only name: every "cards" / "steps" item and every "grid" item that is
  not self-explaining gets a "body" = one plain sentence (max 16 words) from the answer saying what it means or why;
  a tab with only bare words is not allowed. A tab about a law / rule has the act + section in "title" and its
  plain summary + the fine / punishment (if the answer gives it) in the items.
- donts: 0-3 {"icon": one of %(dont_icons)s, "text": 2-4 words} -- only things the answer says NOT to do.
- replies: 0-4 quick replies the user would tap next {"label": 1-4 words, "tone": "ok"|"warn"|"danger"|"neutral",
  "text": what to show inside the card when tapped (1-2 short sentences from the answer) or "" to ask the assistant,
  "actions": 0-2 actions}. When the answer asks the user to pick a situation (e.g. "(a) you have an account,
  (b) you do not know them, (c) money was deducted"), make one reply per situation with its follow-up text/actions.
- primary: the ONE most useful action for the big bottom button, or null.
- actions: 0-2 more actions.
- share: true when the answer warns about a scam / fraud worth sending to family.

Action = {"kind", "label" (2-5 words), "value"}:
  "call" value = a phone number (helplines like 1930 / 112 / 100, or a number written in the answer);
  "bank_help" = call your own bank (value ""); "open_upi" = open the user's UPI / bank app to check (value "");
  "open_url" value = an https link written in the answer (or cybercrime.gov.in / sancharsaathi.gov.in);
  "sms" value = 1909 (report spam to TRAI); "block_help" = how to block the sender (value "");
  "ask" value = the exact question to send to the assistant next (e.g. "which loan suits me?");
  "share" = send this warning to family (value "").

USER MESSAGE:
%(user)s

ATTACHMENT (what the shared photo / file shows, may be empty):
%(facts)s

ANSWER:
%(reply)s
"""

_SPACES = re.compile(r"[ \t]+")
_PHONE = re.compile(r"(?<!\d)(\d[\d\- ]{1,13}\d)(?!\d)")
_URL = re.compile(r"https?://[^\s)\]>\"']+", re.IGNORECASE)
_BARE_HOST = re.compile(r"\b((?:[a-z0-9-]+\.)+(?:gov\.in|nic\.in|org\.in|in|com|org))\b", re.IGNORECASE)


def wanted(capabilities: Any) -> bool:
    return CAPABILITY in (capabilities or ())


def card_every_answer() -> bool:
    import os

    return os.environ.get("ASKODOX_ANSWER_CARD", "").strip().lower() in {"1", "yes", "true", "on"}


def chips_mode(capabilities: Any) -> bool:
    """An app that can draw the card now gets text + chips instead (owner 2026-12-02), unless the switch is on."""
    return wanted(capabilities) and not card_every_answer()


def prompt_block(capabilities: Any) -> str:
    if not wanted(capabilities):
        return ""
    return PROMPT_RULES if card_every_answer() else CHIPS_RULES


def spoken_part(reply: str) -> str:
    """The part shown big and read aloud (before the mark); the whole reply when there is no mark."""
    text = str(reply or "")
    at = text.find(MARK)
    return (text[:at] if at >= 0 else text).strip()


def details_part(reply: str) -> str:
    text = str(reply or "")
    at = text.find(MARK)
    return text[at + len(MARK):].strip() if at >= 0 else ""


def without_mark(reply: str) -> str:
    """The reply as plain text for old apps / history: the mark becomes a paragraph break."""
    return re.sub(r"\n?[ \t]*\[\[more\]\][ \t]*\n?", "\n\n", str(reply or "")).strip()


def _s(value: Any, limit: int) -> str:
    if not isinstance(value, (str, int, float)) or isinstance(value, bool):
        return ""
    text = _SPACES.sub(" ", str(value)).strip()
    text = re.sub(r"\[(?:ok|good|caution|warning|risk|danger)\]\s*", "", text, flags=re.IGNORECASE)
    text = text.replace("**", "").replace(MARK, "").strip(" -•*")
    return text[:limit].rstrip()


def _digits(value: str) -> str:
    return re.sub(r"\D", "", str(value or ""))


def _allowed_numbers(source: str) -> set[str]:
    """Helplines, plus full phone / toll-free numbers written in the answer or the attachment (10-13 digits).
    A short number in the text (an amount like 8551) is never dialled."""
    found = {_digits(m.group(1)) for m in _PHONE.finditer(source)}
    return {n for n in found if 10 <= len(n) <= 13} | set(SAFE_CALLS)


def _allowed_urls(source: str) -> set[str]:
    urls = {u.rstrip(".,;:") for u in _URL.findall(source)}
    return urls


def _url_ok(url: str, source_urls: set[str]) -> str:
    url = str(url or "").strip()
    if not url:
        return ""
    if not url.lower().startswith("http"):
        url = "https://" + url.lstrip("/")
    if not url.lower().startswith("https://"):
        return ""
    host = re.sub(r"^https://", "", url, flags=re.IGNORECASE).split("/")[0].split("?")[0].lower()
    if url in source_urls or host in SAFE_URL_HOSTS:
        return url[:300]
    return ""


def _action(raw: Any, source: str, source_urls: set[str]) -> dict[str, str] | None:
    if not isinstance(raw, dict):
        return None
    kind = str(raw.get("kind") or "").strip().lower()
    if kind not in ACTION_KINDS:
        return None
    label = _s(raw.get("label"), 40)
    value = _s(raw.get("value"), 300)
    if kind == "call":
        number = _digits(value)
        if number not in _allowed_numbers(source):
            return None
        value = number
        label = label or number
    elif kind == "sms":
        number = _digits(value) or "1909"
        if number not in SAFE_SMS:
            return None
        value = number
    elif kind == "open_url":
        value = _url_ok(value, source_urls)
        if not value:
            return None
    elif kind == "ask":
        if not value:
            value = label
        if not value:
            return None
        value = value[:200]
    else:
        value = ""
    if not label:
        return None
    return {"kind": kind, "label": label, "value": value}


def _choice(value: Any, allowed: tuple[str, ...], default: str | None) -> str | None:
    text = str(value or "").strip().lower()
    return text if text in allowed else default


def clean(raw: Any, *, reply: str, user_text: str = "", facts: str = "") -> dict[str, Any] | None:
    """A safe card from the model's JSON, or None when nothing usable came back."""
    if not isinstance(raw, dict):
        return None
    source = "\n".join([str(reply or ""), str(user_text or ""), str(facts or "")])
    urls = _allowed_urls(source)
    headline = _s(raw.get("headline"), 140)
    if not headline:
        return None
    kind = _choice(raw.get("kind"), KINDS, "answer") or "answer"
    card: dict[str, Any] = {
        "v": VERSION,
        "kind": kind,
        "label": _s(raw.get("label"), 60),
        "headline": headline,
        "speak": _s(raw.get("speak"), 320) or headline,
        "risk": None,
        "risk_label": "",
        "seen": None,
        "tabs": [],
        "donts": [],
        "replies": [],
        "primary": None,
        "actions": [],
        "share": bool(raw.get("share")) and kind == "check",
    }
    if kind == "check":
        card["risk"] = _choice(raw.get("risk"), RISKS, "careful")
        card["risk_label"] = _s(raw.get("risk_label"), 24)
        seen = raw.get("seen")
        if isinstance(seen, dict):
            text = _s(seen.get("text"), 260)
            if text:
                marks = []
                for m in (seen.get("marks") or [])[:8]:
                    if not isinstance(m, dict):
                        continue
                    piece = str(m.get("text") or "").strip()
                    mk = _choice(m.get("kind"), MARK_KINDS, None)
                    if piece and mk and piece in text and len(piece) <= 80:
                        marks.append({"text": piece, "kind": mk})
                card["seen"] = {"title": _s(seen.get("title"), 50), "text": text, "marks": marks}
    seen_ids: set[str] = set()
    for tab in (raw.get("tabs") or [])[:MAX_TABS + 2]:
        if not isinstance(tab, dict) or len(card["tabs"]) >= MAX_TABS:
            continue
        label = _s(tab.get("label"), 18)
        if not label:
            continue
        style = _choice(tab.get("style"), TAB_STYLES, "cards") or "cards"
        items = []
        for item in (tab.get("items") or [])[:MAX_ITEMS]:
            if isinstance(item, str):
                item = {"title": item}
            if not isinstance(item, dict):
                continue
            row = {"title": _s(item.get("title"), 60), "value": _s(item.get("value"), 24),
                   "sub": _s(item.get("sub"), 50), "body": _s(item.get("body"), 140)}
            if row["title"] or row["value"] or row["body"]:
                items.append(row)
        note = _s(tab.get("note"), 160)
        if not items and not note:
            continue
        tab_id = re.sub(r"[^a-z0-9_]", "", str(tab.get("id") or "").lower())[:16] or f"t{len(card['tabs']) + 1}"
        while tab_id in seen_ids:
            tab_id += "x"
        seen_ids.add(tab_id)
        card["tabs"].append({"id": tab_id, "label": label,
                             "icon": _choice(tab.get("icon"), TAB_ICONS, "info") or "info",
                             "style": style if items else "text", "title": _s(tab.get("title"), 50),
                             "items": items, "note": note})
    for dont in (raw.get("donts") or [])[:MAX_DONTS + 2]:
        if not isinstance(dont, dict) or len(card["donts"]) >= MAX_DONTS:
            continue
        text = _s(dont.get("text"), 32)
        if text:
            card["donts"].append({"icon": _choice(dont.get("icon"), DONT_ICONS, "link") or "link", "text": text})
    labels: set[str] = set()
    for rep in (raw.get("replies") or [])[:MAX_REPLIES + 2]:
        if not isinstance(rep, dict) or len(card["replies"]) >= MAX_REPLIES:
            continue
        label = _s(rep.get("label"), 32)
        if not label or label.casefold() in labels:
            continue
        labels.add(label.casefold())
        actions = [a for a in (_action(x, source, urls) for x in (rep.get("actions") or [])[:3]) if a][:2]
        card["replies"].append({"label": label, "tone": _choice(rep.get("tone"), TONES, "neutral") or "neutral",
                                "text": _s(rep.get("text"), 220), "actions": actions})
    card["primary"] = _action(raw.get("primary"), source, urls)
    card["actions"] = [a for a in (_action(x, source, urls) for x in (raw.get("actions") or [])[:4]) if a][:MAX_ACTIONS]
    if card["primary"] is None and card["actions"]:
        card["primary"] = card["actions"].pop(0)
    return card


def _parse_json(raw: str) -> Any:
    text = str(raw or "").strip()
    text = re.sub(r"^```(?:json)?\s*|\s*```$", "", text)
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        return json.loads(text[start:end + 1], strict=False)
    except ValueError:
        return None


# ---------------------------------------------------------------------------------------------------------------
# Deterministic card from the reply text (no model / bad JSON).

_HEADING = re.compile(r"^\s{0,3}(?:#{1,6}\s+(.+?)|\*\*(.+?)\*\*:?)\s*$")
_BULLET = re.compile(r"^\s*(?:[-*•]|\d{1,2}[.)])\s+(.+)$")
_NUMBERED = re.compile(r"^\s*\d{1,2}[.)]\s+")
_RISK_TAG = re.compile(r"^\s*(?:\[(?:risk|danger|caution|warning)\]|⚠️|❌|🚫)", re.IGNORECASE)
_CHOICES = re.compile(r"\(([a-e])\)\s*([^()]+?)(?=,?\s*(?:or\s+)?\([a-e]\)|[.?!]?\s*$)", re.IGNORECASE)
_SENTENCE = re.compile(r"(?<=[.!?।])\s+")


def _first_sentence(text: str, limit: int = 140) -> str:
    plain = re.sub(r"[#*_`>]+", "", str(text or "")).strip()
    plain = re.sub(r"\[(?:ok|good|caution|warning|risk|danger)\]\s*", "", plain, flags=re.IGNORECASE)
    first = _SENTENCE.split(plain.split("\n")[0].strip(), maxsplit=1)[0] if plain else ""
    return first[:limit].strip()


def from_text(reply: str, *, suggestions: list[str] | None = None, facts: str = "") -> dict[str, Any] | None:
    """A smaller card built from the reply alone. None for an empty reply."""
    text = str(reply or "").strip()
    if not text:
        return None
    spoken = spoken_part(text)
    details = details_part(text) or (text[len(spoken):] if spoken != text else "")
    if not details:
        # No mark: the first paragraph is the answer, the rest are details.
        parts = re.split(r"\n\s*\n", text, maxsplit=1)
        spoken, details = parts[0], (parts[1] if len(parts) > 1 else "")
    headline = _first_sentence(spoken) or _first_sentence(text)
    if not headline:
        return None
    tabs: list[dict[str, Any]] = []
    donts: list[dict[str, str]] = []
    replies: list[dict[str, Any]] = []
    current: dict[str, Any] | None = None

    def close() -> None:
        nonlocal current
        if current and (current["items"] or current["note"]):
            if not current["items"]:
                current["style"] = "text"
            if len(tabs) < MAX_TABS:
                tabs.append(current)
        current = None

    choose_section = False
    for raw_line in details.split("\n"):
        line = raw_line.rstrip()
        if not line.strip() or re.fullmatch(r"\s*[-*•]\s*", line):
            continue
        head = _HEADING.match(line)
        if head:
            close()
            label = _s(head.group(1) or head.group(2), 18)
            choose_section = bool(re.search(r"choose|pick|which|ఏది|ఎంచుకో|चुनें|situation|పరిస్థితి", label, re.I))
            current = None if choose_section else {
                "id": f"t{len(tabs) + 1}", "label": label, "icon": "info", "style": "cards", "title": "",
                "items": [], "note": ""}
            continue
        bullet = _BULLET.match(line)
        body = bullet.group(1) if bullet else line
        if _RISK_TAG.match(body) and len(donts) < MAX_DONTS:
            donts.append({"icon": "link", "text": _s(body, 32)})
            continue
        if choose_section and bullet:
            if len(replies) < MAX_REPLIES:
                replies.append({"label": _s(body, 32), "tone": "neutral", "text": "", "actions": []})
            continue
        if current is None:
            current = {"id": f"t{len(tabs) + 1}", "label": "", "icon": "info", "style": "cards", "title": "",
                       "items": [], "note": ""}
        if bullet:
            if _NUMBERED.match(line):
                current["style"] = "steps"
            if len(current["items"]) < MAX_ITEMS:
                title, _, rest = _s(body, 200).partition(":")
                if rest and len(title) <= 40:
                    current["items"].append({"title": title.strip(), "value": "", "sub": "", "body": rest.strip()[:140]})
                else:
                    current["items"].append({"title": _s(body, 60), "value": "", "sub": "",
                                             "body": _s(body, 140) if len(body) > 60 else ""})
        elif not current["note"]:
            current["note"] = _s(body, 160)
    close()
    for i, tab in enumerate(tabs):
        if not tab["label"]:
            tab["label"] = "More" if i else "Details"
        if tab["style"] == "cards" and all(len(it["title"]) <= 24 and not it["body"] for it in tab["items"]):
            tab["style"] = "grid"
    for match in _CHOICES.finditer(spoken + " " + details):
        if len(replies) >= MAX_REPLIES:
            break
        label = _s(match.group(2), 32)
        if label and all(r["label"] != label for r in replies):
            replies.append({"label": label, "tone": "neutral", "text": "", "actions": []})
    for chip in (suggestions or [])[:MAX_REPLIES]:
        if len(replies) >= MAX_REPLIES:
            break
        label = _s(chip, 32)
        if label and all(r["label"].casefold() != label.casefold() for r in replies):
            replies.append({"label": label, "tone": "neutral", "text": "", "actions": []})
    speak = _s(" ".join(_SENTENCE.split(re.sub(r"[#*_`]+", "", spoken).replace("\n", " "))[:2]), 320)
    return {"v": VERSION, "kind": "answer", "label": "", "headline": headline, "speak": speak or headline,
            "risk": None, "risk_label": "", "seen": None, "tabs": tabs, "donts": donts, "replies": replies,
            "primary": None, "actions": [], "share": False}


_WRITE_ASK = re.compile(
    r"\b(write|draft|compose|letter|e-?mail|application|notice|speech|apology|resignation|complaint|"
    r"rayi|raayi|rayandi|rayamanna)\b|రాయి|రాయండి|వ్రాయ|లేఖ|ఉత్తరం|లెటర్",
    re.IGNORECASE)
_LETTER_SHAPE = re.compile(r"(?:^|\n)\s*(?:dear\s|respected\s|to,\s*$|subject\s*[:\-]|sir\s*/\s*madam|ప్రియమైన|గౌరవనీయ)",
                           re.IGNORECASE)


_INLINE_HEADING = re.compile(r"[ \t]+(#{2,3} )")
_INLINE_BULLET = re.compile(r"(?<=[.!?:)])[ \t]+([-•*])[ \t]+(?=\S)")


_TEX_WORDS = {"times": "×", "cdot": "·", "div": "÷", "pm": "±", "approx": "≈", "leq": "≤", "geq": "≥", "le": "≤", "ge": "≥",
              "neq": "≠", "infty": "∞", "rightarrow": "→", "to": "→", "pi": "π", "Delta": "Δ", "delta": "δ",
              "alpha": "α", "beta": "β", "gamma": "γ", "lambda": "λ", "theta": "θ", "mu": "μ", "rho": "ρ", "sigma": "σ",
              "omega": "ω", "Omega": "Ω", "phi": "φ", "psi": "ψ", "hbar": "ħ", "epsilon": "ε", "eta": "η", "partial": "∂",
              "nabla": "∇", "sum": "Σ", "int": "∫", "degree": "°", "circ": "°", "quad": " ", "left": "", "right": "",
              "ln": "ln", "log": "log", "sin": "sin", "cos": "cos", "tan": "tan", "exp": "exp"}
_SUPER = str.maketrans("0123456789+-n", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻ⁿ")
_SUB = str.maketrans("0123456789", "₀₁₂₃₄₅₆₇₈₉")


def plain_formulas(text: str) -> str:
    """LaTeX the model still wrote -> the same formula in letters a phone shows (the app draws no LaTeX)."""
    out = str(text or "")
    if not re.search(r"\\[A-Za-z(\[]|\$[^$\n]*[\\^_=][^$\n]*\$", out):
        return out
    out = re.sub(r"\\[()\[\]]", "", out)
    out = re.sub(r"\$\$?([^$\n]*[\\^_=][^$\n]*)\$\$?", r"\1", out)
    out = re.sub(r"\\(?:text|mathrm|mathbf|vec|hat|bar)\{([^{}]*)\}", r"\1", out)
    for _ in range(4):  # inside out
        out = re.sub(r"\\[dt]?frac\{([^{}]*)\}\{([^{}]*)\}", r"(\1) / (\2)", out)
        out = re.sub(r"\\sqrt\{([^{}]*)\}", r"√(\1)", out)
        out = re.sub(r"\^\{([0-9+\-n]+)\}", lambda m: m.group(1).translate(_SUPER), out)
        out = re.sub(r"_\{([0-9]+)\}", lambda m: m.group(1).translate(_SUB), out)
        out = re.sub(r"([\^_])\{([^{}\\]*)\}", lambda m: f"^({m.group(2)})" if m.group(1) == "^" else f"_{m.group(2)}", out)
    out = re.sub(r"\^([0-9n])(?![0-9])", lambda m: m.group(1).translate(_SUPER), out)
    out = re.sub(r"\\([A-Za-z]+)", lambda m: _TEX_WORDS.get(m.group(1), m.group(0)), out)
    return re.sub(r"\\[,;:! ]", " ", out)


# A line of the AI's own bookkeeping that it wrote into the answer ("[[advice: null]]", "<!-- ADVICE_META: {...} -->", real model 2027-01-02).
_INNER = re.compile(r"(?im)^[ \t]*(?:\[\[\s*(?:advice|suggestions|next_question)\s*:[^\n]*\]\]|(?:<!--\s*)?(?-i:ADVICE_META)\s*:[^\n]*)[ \t]*\n?")


def tidy_layout(text: str) -> str:
    """Puts each heading, bullet and numbered step back on its own line (owner 2026-11-29, Tenglish sample: the model
    sometimes writes "## Steps\n1. Open Profile. 2. Go to Settings. ## Note - one" on ONE line and the answer reads as
    a wall of text). Only splits after a sentence end; never touches prices, times or decimals ("Rs 2.5", "10.30")."""
    out: list[str] = []
    for line in plain_formulas(_INNER.sub("", text).rstrip()).split("\n"):
        # "_(note)_": the app does not draw underscore italics, the person saw the marks (tester 2026-12-16)
        line = re.sub(r"(^|\s)_(?=\S)([^_\n]*[^\s_])_(?=$|[\s.,!?।])", r"\1\2", line)
        # A flow line glued onto a sentence ("... far away. >> engine -> speed", tester 2026-12-16) -> its own line.
        line = re.sub(r"(?<=\S)[ \t]+(>>[ \t]+[^\n]*->)", r"\n\1", line)
        line = _INLINE_HEADING.sub(lambda m: "\n" + m.group(1), line)
        line = _INLINE_BULLET.sub(lambda m: "\n- ", line)
        nums = [int(n) for n in re.findall(r"(?:^|(?<=[.!?:)])\s)(\d{1,2})\.\s", line)]
        if len(nums) >= 2 and nums == list(range(nums[0], nums[0] + len(nums))):
            line = re.sub(r"(?<=[.!?:)])[ \t]+(\d{1,2}\.\s)", lambda m: "\n" + m.group(1), line)
        out.append(line)
    return "\n".join(out)


_LIST_ITEM = re.compile(r"^[ \t]*(?:[-•*]|\d{1,2}[.)])[ \t]+\S", re.MULTILINE)


def without_echo(reply: str, user_text: str) -> str:
    """Drops a first line that only repeats the person's own message (owner phone 2026-12-15); never the whole reply."""
    def plain(value: str) -> str:
        return re.sub(r"[\W_\u200b-\u200d]+", "", str(value or ""), flags=re.UNICODE).lower()

    first, _, rest = str(reply or "").strip().partition("\n")
    if rest.strip() and len(plain(first)) >= 8 and plain(first) == plain(user_text):
        return rest.strip()
    return reply


def trim_to_length(reply: str, asked_length: str = "") -> str:
    """The length the AI read from the person's words (``asked_length``: word / short / 1..5 lines; owner 2026-12-11:
    the AI decides, never a word list): the details after [[more]] go when the first part already answers, and a
    plain answer keeps only that many lines. "" = untouched. A first part that only introduces the text ("Here is the
    letter:") keeps everything -- the text itself is in part 2."""
    text = str(reply or "")
    length = str(asked_length or "").strip().lower()
    if not length:
        return text
    # Owner phone 2026-12-15: "tell me 3 good names" was read as 3 LINES and two of the three names were cut. An answer
    # that lists at least as many things as the number asked is a list of things, not a text that is too long.
    if length.isdigit() and int(length) >= 2 and len(_LIST_ITEM.findall(text)) >= int(length):
        return text
    if MARK in text:
        head = text.split(MARK, 1)[0].strip()
        if len(head) >= 2 and not head.endswith((":", "：")):
            return head
        return text
    m = _PLAIN_HEADING.search(text)
    if m:
        head = text[:m.start()].strip()
        if len(head) >= 2 and not head.endswith((":", "：")):
            text = head
    n = 1 if length == "word" else (int(length) if length.isdigit() else 0)
    if n:
        lines = [ln for ln in text.splitlines() if ln.strip()]
        if len(lines) > n and not text.rstrip().endswith(":") and not lines[0].rstrip().endswith((":", "：")):
            text = "\n".join(lines[:n])
    return text


_PLAIN_HEADING = re.compile(r"^\s*#{1,6}\s", re.MULTILINE)


def is_written_document(reply: str, user_text: str = "") -> bool:
    """Owner phone 2026-11-28: a leave letter was cut at ~160 characters inside a card ("I will keep you"). A text the
    person asked us to WRITE (or that is shaped like a letter) is shown whole in the chat, never as card tabs."""
    from app.services import presentation_file

    if presentation_file.wanted(user_text):
        return False
    text = str(reply or "")
    shaped = bool(_LETTER_SHAPE.search(text)) and len(text) > 200
    asked = bool(_WRITE_ASK.search(str(user_text or ""))) and len(text) > 200
    return shaped or asked


_PICTURE_LINE = re.compile(r"^\s*(>>\s*\S.*->.*|%%\s*[^:\n]{1,40}:\s*[\d.,]+.*|@@\s*[^|\n]+\|[^\n]+)$", re.M)


def picture_lines(reply: str) -> list[str]:
    """The drawn lesson lines of a reply ('>> a -> b' flows, '%% label: number' bars, '@@ sign | title | sentence'
    story slides), in order, max 8 -- the card
    carries them so a card answer still shows the picture (owner 2026-12-01: the sun answer had no picture)."""
    lines: list[str] = []
    for m in _PICTURE_LINE.finditer(str(reply or "")):
        line = m.group(1).strip()[:200]
        if line not in lines:
            lines.append(line)
    return lines[:8]


def build(writer: Any, *, reply: str, user_text: str = "", facts: str = "",
          suggestions: list[str] | None = None) -> dict[str, Any] | None:
    """The card for this answer (with its picture lines): the model's (cleaned) card, else the one from the text."""
    card = _build(writer, reply=reply, user_text=user_text, facts=facts, suggestions=suggestions)
    if card is not None:
        pictures = picture_lines(reply)
        if pictures:
            card["pictures"] = pictures
    return card


def answer_script_line(reply: str) -> str:
    """Owner phone 2026-12-02: the answer was read aloud in English and the card came in Telugu (the card writer
    followed the user's message). The card is the SAME answer: it must use the answer's own script, named outright."""
    from app.services import romanized_language

    lang = romanized_language.script_language(without_mark(str(reply or "")))
    if lang:
        name = _SCRIPT_NAMES.get(lang, lang)
        return (f"CARD LANGUAGE: the ANSWER is written in {name} script, so every card text is in {name} script too "
                "(never the user's message language when it differs).\n")
    return ("CARD LANGUAGE: the ANSWER is written in English letters, so every card text is in English letters too "
            "(the same language as the answer; never switch to a native script, even when the user's message uses "
            "one).\n")


_SCRIPT_NAMES = {"te": "Telugu", "hi": "Hindi (Devanagari)", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam",
                 "bn": "Bengali", "mr": "Marathi (Devanagari)", "gu": "Gujarati", "pa": "Punjabi (Gurmukhi)",
                 "or": "Odia", "ur": "Urdu"}


def _build(writer: Any, *, reply: str, user_text: str = "", facts: str = "",
           suggestions: list[str] | None = None) -> dict[str, Any] | None:
    text = str(reply or "").strip()
    if not text:
        return None
    if is_written_document(text, user_text):
        return None
    short = len(text) < 160 and MARK not in text and "\n" not in text.strip() and not facts
    if short:
        # Owner phone 2026-11-26: "Hello" -> a big card holding only "హలో!" with a speaker and a big mic. A short plain
        # reply is a chat bubble, never a card.
        return None
    fallback = from_text(text, suggestions=suggestions, facts=facts)
    if writer is None:
        return fallback
    prompt = _CARD_PROMPT % {"icons": "|".join(TAB_ICONS), "dont_icons": "|".join(DONT_ICONS),
                             "user": str(user_text or "")[:1200], "facts": str(facts or "")[:2500] or "(none)",
                             "reply": without_mark(text)[:6000]}
    prompt = answer_script_line(text) + prompt
    try:
        raw = writer(prompt)
    except Exception:
        logger.exception("answer_card: card call failed")
        raw = ""
    card = clean(_parse_json(raw), reply=text, user_text=user_text, facts=facts) if raw else None
    if card is None:
        logger.info("answer_card: model card unusable -> text card (raw_len=%d)", len(raw or ""))
        return fallback
    if not card["replies"] and fallback and fallback["replies"]:
        card["replies"] = fallback["replies"]
    return card
