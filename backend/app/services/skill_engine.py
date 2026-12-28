"""ASKODOX Skill Engine (owner 2026-12-04, after seeing Meta's Muse agent; design canvas DwHvLtuB5V6t163ML8yo5G).

When a person asks for something no ASKODOX page does ("tell me in the morning when tomatoes go under ₹30 a kg", "I
run a drone spraying service"), ASKODOX makes the tool itself and shows ONE preview; the person only says
అవును / సరిచెయ్యి / కాదు (yes / change / no; owner 2026-12-20: no ఆపు). API: ``yes`` = on; ``no`` = సరిచెయ్యి (the
next best guess, with the change the person says); ``stop`` = కాదు (paused, nothing lost).

Three ways, cheapest first:
1. SKILL RECIPE -- ready blocks joined in a new order (when / read the web / find a value / if / tell me / draft a
   message / open a page). Data only, never code.
2. CODE TOOL -- the blocks are not enough: the AI writes one small ``run(inputs)`` function that runs only on the
   ASKODOX server in ``skill_sandbox`` (never on a phone: Google Play forbids apps loading new code).
3. BUSINESS KIT -- a kind of business the kit does not know yet gets its own sub-category (ways of working, item
   details, customer questions) in ``business_kit`` -- data, never per-category code.

Owner decisions 2026-12-04: making a skill costs the person nothing (ASKODOX pays the build); a skill that reads the
web / uses AI / runs a code tool takes AI Credits feature ``skill_run`` per run (free until staff set a rate; the
cost is never shown before, only in the credits history). The JUDGE agent tests every skill the person said yes to
and, when it is safe and useful to many people, gives it to EVERYONE by itself (a ready skill others start with one
yes); staff can stop any of them in the Command Center. Browser agent (filling outside websites) is NOT built.

Never: moving money, paying, OTPs, sending a message by itself (a draft only), anything the person did not approve.
"""
from __future__ import annotations

import json
import re
import sqlite3
import threading
import uuid
from contextlib import closing
from datetime import date, datetime, time as dtime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services import skill_sandbox

IST = timezone(timedelta(hours=5, minutes=30))
FEATURE = "skill_run"
MAX_STEPS = 8
MAX_NO = 5  # "no" redraws a skill at most this many times
MAX_SKILLS_PER_PERSON = 40
MAX_RUNS_PER_TICK = 40
MIN_EVERY_HOURS = 1
TRIGGERS = ("daily", "every", "once", "ask")
BLOCKS: Dict[str, Dict[str, str]] = {
    "web_read": {"en": "Read the web", "te": "ఇంటర్నెట్ చూడు", "params": "query (search words, <=120 chars)"},
    "ai_extract": {"en": "Find the value", "te": "విలువ చదువు",
                   "params": "want (what to find in what was read, e.g. 'tomato price per kg in rupees')"},
    "condition": {"en": "Only if", "te": "ఇలా అయితేనే",
                  "params": "op (one of < <= > >= == != contains), value (number or short text)"},
    "code": {"en": "New tool", "te": "కొత్త టూల్", "params": "(uses the skill's code tool; see code)"},
    "notify": {"en": "Tell me", "te": "నాకు చెప్పు",
               "params": "text_te, text_en (short; may use {value} and {result})"},
    "message_draft": {"en": "Message draft", "te": "Message draft",
                      "params": "text_te, text_en, to (a name, optional) -- ONLY a draft, never sent"},
    "open_page": {"en": "Open a page", "te": "పేజీ తెరువు", "params": "key (one ASKODOX page key from the list)"},
}
OUTPUT_BLOCKS = ("notify", "message_draft", "open_page")
COST_BLOCKS = ("web_read", "ai_extract", "code")
OPS = ("<", "<=", ">", ">=", "==", "!=", "contains")
_LINK = re.compile(r"https?://|www\.|\b\d{10,13}\b|\botp\b|\bpin\b|\bcvv\b|ఓటీపీ", re.IGNORECASE)
_SLUG = re.compile(r"^[a-z][a-z0-9_]{2,40}$")
_HHMM = re.compile(r"^([01]\d|2[0-3]):([0-5]\d)$")


class SkillError(Exception):
    def __init__(self, code: str, status: int = 400, message: str = "") -> None:
        super().__init__(code)
        self.code, self.status, self.message = code, status, message or code


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _json_of(text: str) -> Optional[dict]:
    """The first JSON object in a model's answer, or None."""
    raw = str(text or "")
    start = raw.find("{")
    while start != -1:
        depth = 0
        for i in range(start, len(raw)):
            if raw[i] == "{":
                depth += 1
            elif raw[i] == "}":
                depth -= 1
                if depth == 0:
                    try:
                        value = json.loads(raw[start:i + 1])
                        return value if isinstance(value, dict) else None
                    except ValueError:
                        break
        start = raw.find("{", start + 1)
    return None


def _short(value: Any, limit: int) -> str:
    return " ".join(str(value or "").split())[:limit]


def _safe_text(value: Any, limit: int = 220) -> str:
    """User-facing words a skill may say: short, no links, no long numbers, no OTP / PIN asks."""
    text = _short(value, limit)
    return "" if _LINK.search(text) else text


# ------------------------------------------------------------------------------------------------- validation --
def clean_trigger(raw: Any) -> Optional[Dict[str, Any]]:
    if not isinstance(raw, dict):
        return None
    kind = str(raw.get("kind") or "").strip().lower()
    if kind == "daily":
        at = str(raw.get("at") or "").strip()
        if not _HHMM.match(at):
            return None
        days = [int(d) for d in (raw.get("days") or []) if str(d).isdigit() and 0 <= int(d) <= 6]
        return {"kind": "daily", "at": at, **({"days": sorted(set(days))} if days and len(set(days)) < 7 else {})}
    if kind == "every":
        try:
            hours = int(raw.get("hours"))
        except (TypeError, ValueError):
            return None
        return {"kind": "every", "hours": max(MIN_EVERY_HOURS, min(168, hours))}
    if kind == "once":
        at = str(raw.get("at") or "").strip()
        try:
            day = date.fromisoformat(str(raw.get("date") or "").strip())
        except ValueError:
            return None
        return {"kind": "once", "date": day.isoformat(), "at": at} if _HHMM.match(at) else None
    if kind == "ask":
        return {"kind": "ask"}
    return None


def clean_step(raw: Any, page_keys: frozenset) -> Optional[Dict[str, Any]]:
    if not isinstance(raw, dict):
        return None
    if isinstance(raw.get("params"), dict):
        # Real-model run 2026-12-18: the block's values came inside "params" (as the block list names them).
        raw = {**raw["params"], **{k: v for k, v in raw.items() if k != "params"}}
    block = str(raw.get("block") or "").strip()
    if block == "web_read":
        query = _safe_text(raw.get("query"), 120)
        return {"block": block, "query": query} if query else None
    if block == "ai_extract":
        want = _short(raw.get("want"), 160)
        return {"block": block, "want": want} if want else None
    if block == "condition":
        op = str(raw.get("op") or "").strip()
        value = raw.get("value")
        if op not in OPS or value in (None, ""):
            return None
        if op != "contains":
            try:
                value = float(value)
            except (TypeError, ValueError):
                return None
        else:
            value = _short(value, 60)
        return {"block": block, "op": op, "value": value}
    if block == "code":
        return {"block": block}
    if block in ("notify", "message_draft"):
        te, en = _safe_text(raw.get("text_te")), _safe_text(raw.get("text_en"))
        if not (te or en):
            return None
        out = {"block": block, "text_te": te or en, "text_en": en or te}
        if block == "message_draft" and raw.get("to"):
            out["to"] = _safe_text(raw.get("to"), 40)
        return out
    if block == "open_page":
        key = str(raw.get("key") or "").strip()
        return {"block": block, "key": key} if key in page_keys else None
    return None


def _page_keys() -> frozenset:
    try:
        from app.services import chat_actions

        return frozenset(row[0] for row in chat_actions.CATALOG)
    except Exception:  # noqa: BLE001
        return frozenset()


def clean_recipe(raw: Any) -> Tuple[Optional[Dict[str, Any]], List[str]]:
    """The model's recipe -> a safe recipe, or (None, problems). Unknown blocks / texts with links are refused."""
    problems: List[str] = []
    if not isinstance(raw, dict):
        return None, ["not_a_recipe"]
    trigger = clean_trigger(raw.get("trigger"))
    if trigger is None:
        problems.append("trigger")
    keys = _page_keys()
    steps_raw = raw.get("steps") if isinstance(raw.get("steps"), list) else []
    steps = []
    for s in steps_raw[:MAX_STEPS]:
        step = clean_step(s, keys)
        if step is None:
            problems.append(f"step:{(s or {}).get('block') if isinstance(s, dict) else '?'}")
            continue
        steps.append(step)
    if len(steps_raw) > MAX_STEPS:
        problems.append("too_many_steps")
    if not any(s["block"] in OUTPUT_BLOCKS for s in steps):
        problems.append("no_output")
    code = None
    if any(s["block"] == "code" for s in steps):
        src = str((raw.get("code") or {}).get("source") or "") if isinstance(raw.get("code"), dict) else ""
        bad = skill_sandbox.check(src)
        if bad:
            problems.append("code:" + ",".join(bad))
        else:
            sample = (raw.get("code") or {}).get("sample")
            code = {"source": src, "sample": sample if isinstance(sample, dict) else {},
                    "about_te": _short((raw.get("code") or {}).get("about_te"), 160),
                    "about_en": _short((raw.get("code") or {}).get("about_en"), 160)}
    title_te, title_en = _safe_text(raw.get("title_te"), 60), _safe_text(raw.get("title_en"), 60)
    if not (title_te or title_en):
        problems.append("title")
    if problems:
        return None, problems
    recipe = {"title_te": title_te or title_en, "title_en": title_en or title_te, "trigger": trigger, "steps": steps}
    if code:
        recipe["code"] = code
    chips = raw.get("chips") if isinstance(raw.get("chips"), dict) else {}
    at_chips = [c for c in (chips.get("at") or []) if isinstance(c, str) and _HHMM.match(c)][:4]
    if at_chips and trigger and trigger["kind"] in ("daily", "once"):
        recipe["chips"] = {"at": sorted(set(at_chips + [trigger["at"]]))[:4]}
    return recipe, []


def clean_kit(raw: Any) -> Tuple[Optional[Dict[str, Any]], List[str]]:
    """A new kind of business for the Business Kit (data only)."""
    from app.services import business_kit
    from app.services.pos_store import TEMPLATES

    if not isinstance(raw, dict):
        return None, ["not_a_kit"]
    problems: List[str] = []
    key = str(raw.get("key") or "").strip().lower()
    if not _SLUG.match(key):
        problems.append("key")
    parents = {c["key"] for c in business_kit.categories()}
    parent = str(raw.get("parent") or "").strip().lower()
    if parent not in parents:
        problems.append("parent")
    flows = [str(f) for f in (raw.get("flows") or []) if str(f) in business_kit.FLOWS][:4]
    if not flows:
        problems.append("flows")
    kind = str(raw.get("shop_kind") or "general").strip()
    if kind not in TEMPLATES:
        kind = "general"
    en, te = _safe_text(raw.get("label_en"), 60), _safe_text(raw.get("label_te"), 60)
    if not en:
        problems.append("label")
    asks = [q for q in (_safe_text(a, 80) for a in (raw.get("customer_questions") or [])) if q][:6]
    if problems:
        return None, problems
    return {"key": key, "parent": parent, "label_en": en, "label_te": te or en, "flows": flows, "shop_kind": kind,
            "details": _safe_text(raw.get("details"), 200), "customer_questions": asks,
            "aliases": [a for a in (_safe_text(x, 40) for x in (raw.get("aliases") or [])) if a][:6]}, []


# ----------------------------------------------------------------------------------------------- descriptions --
def _when(trigger: Dict[str, Any], te: bool) -> str:
    kind = trigger.get("kind")
    if kind == "daily":
        return f"ప్రతి రోజు {trigger['at']} కి" if te else f"Every day at {trigger['at']}"
    if kind == "every":
        return f"ప్రతి {trigger['hours']} గంటలకు" if te else f"Every {trigger['hours']} hours"
    if kind == "once":
        return f"{trigger['date']} {trigger['at']} కి ఒక్కసారి" if te else f"Once on {trigger['date']} at {trigger['at']}"
    return "మీరు అడిగినప్పుడు" if te else "When you ask"


def _page_label(key: str, te: bool) -> str:
    try:
        from app.services import chat_actions

        for row in chat_actions.CATALOG:
            if row[0] == key:
                return row[3] if te else row[2]
    except Exception:  # noqa: BLE001
        pass
    return key


def describe(recipe: Dict[str, Any], te: bool) -> List[str]:
    """The preview lines, made from the recipe itself (never the model's own words about what it does)."""
    lines = [_when(recipe.get("trigger") or {}, te)]
    code = recipe.get("code") or {}
    for s in recipe.get("steps") or []:
        b = s["block"]
        if b == "web_read":
            lines.append(f"ఇంటర్నెట్‌లో \"{s['query']}\" చూస్తుంది" if te else f"Looks up \"{s['query']}\" on the web")
        elif b == "ai_extract":
            lines.append(f"అందులో {s['want']} చదువుతుంది" if te else f"Reads {s['want']} from it")
        elif b == "condition":
            v = s["value"]
            v = int(v) if isinstance(v, float) and v.is_integer() else v
            words_te = {"<": "కన్నా తక్కువ", "<=": "లేదా తక్కువ", ">": "కన్నా ఎక్కువ", ">=": "లేదా ఎక్కువ",
                        "==": "అయితే", "!=": "కాకపోతే", "contains": "ఉంటే"}
            words_en = {"<": "below", "<=": "at or below", ">": "above", ">=": "at or above", "==": "equal to",
                        "!=": "not", "contains": "containing"}
            lines.append(f"{v} {words_te[s['op']]} మాత్రమే" if te else f"Only when {words_en[s['op']]} {v}")
        elif b == "code":
            about = code.get("about_te" if te else "about_en") or ("కొత్త టూల్ లెక్క చేస్తుంది" if te else "A new tool works it out")
            lines.append(about)
        elif b == "notify":
            lines.append(f"మీకు చెప్తుంది: \"{s['text_te' if te else 'text_en']}\"" if te
                         else f"Tells you: \"{s['text_en']}\"")
        elif b == "message_draft":
            lines.append("మెసేజ్ డ్రాఫ్ట్ రెడీ చేస్తుంది (తానే పంపదు)" if te else "Gets a message draft ready (never sends it)")
        elif b == "open_page":
            lines.append(f"\"{_page_label(s['key'], te)}\" పేజీ తెరవమంటుంది" if te
                         else f"Offers to open \"{_page_label(s['key'], te)}\"")
    return lines


def _notes(recipe: Dict[str, Any], te: bool) -> List[str]:
    out = ["మీ డేటా మీకే", "ఎప్పుడైనా కాదు అనొచ్చు", "ఏమీ కొనదు, పంపదు"] if te else [
        "Your data stays yours", "Stop it any time", "Never buys or sends anything"]
    if (recipe.get("code") or {}):
        out.insert(0, "ASKODOX సర్వర్‌లో నడుస్తుంది, ఫోన్‌లో కాదు" if te else "Runs on the ASKODOX server, not on your phone")
    return out


def next_run(trigger: Dict[str, Any], after: datetime) -> Optional[datetime]:
    """The next time this trigger fires after ``after`` (UTC), or None (ask / a past once)."""
    kind = trigger.get("kind")
    local = after.astimezone(IST)
    if kind == "every":
        return after + timedelta(hours=int(trigger.get("hours") or 24))
    if kind == "once":
        hh, mm = (int(x) for x in trigger["at"].split(":"))
        when = datetime.combine(date.fromisoformat(trigger["date"]), dtime(hh, mm), IST)
        return when.astimezone(timezone.utc) if when > local else None
    if kind == "daily":
        hh, mm = (int(x) for x in trigger["at"].split(":"))
        days = trigger.get("days")
        for add in range(0, 8):
            day = local.date() + timedelta(days=add)
            when = datetime.combine(day, dtime(hh, mm), IST)
            if when > local and (not days or day.weekday() in days):
                return when.astimezone(timezone.utc)
    return None


# ---------------------------------------------------------------------------------------------------- prompts --
def _india_now(now: Optional[datetime] = None) -> str:
    """Owner phone test 2026-12-18: "remind me tomorrow at 7" was set for 2025-01-01 -- the model was never told today."""
    local = (now or _now()).astimezone(IST)
    return local.strftime("%Y-%m-%d (%A) %H:%M")


def _draft_prompt(words: str, context: str, language: str, templates: List[dict], feedback: str = "",
                  previous: Optional[dict] = None, now: Optional[datetime] = None) -> str:
    from app.services import business_kit, chat_actions
    from app.services.pos_store import TEMPLATES

    pages = "\n".join(f"- {row[0]}: {row[2]}" for row in chat_actions.CATALOG)
    blocks = "\n".join(f"- {k}: {v['en']} -- params: {v['params']}" for k, v in BLOCKS.items())
    ready = "\n".join(f"- {t['id']}: {t['title_en']} ({t['kind']})" for t in templates[:30]) or "(none yet)"
    cats = ", ".join(f"{c['key']} ({c['en']})" for c in business_kit.categories())
    known = ", ".join(s["en"] for c in business_kit.categories() for s in c["subs"])[:3000]
    flows = ", ".join(f"{k}={v['en']}" for k, v in business_kit.FLOWS.items())
    redo = ""
    if previous:
        redo = (f"\nThe person said NO to this earlier version: {json.dumps(previous, ensure_ascii=False)[:1500]}\n"
                f"What they said about it: {feedback or '(nothing; make your next best different guess)'}\n")
    return f"""You are the ASKODOX Skill Engine. A person asked ASKODOX (an Indian everyday + business app) for
something no ASKODOX page does. Make the tool, so the person only has to say yes / change / no. Answer ONLY JSON.
Never write the word "ఆపు"; the answers are అవును / సరిచెయ్యి / కాదు (కాదు already means stop).

The person's words: {words[:600]}
Recent chat: {context[:800] or '(none)'}
Their language: {language}{redo}
Now in India: {_india_now(now)} ("tomorrow", "next Monday", "on the 5th" are counted from this day; a once trigger is
always in the future).

Pick ONE type:
1. "recipe": a skill made of these blocks (cheapest, preferred):
{blocks}
   trigger = {{"kind":"daily","at":"HH:MM"}} | {{"kind":"every","hours":N}} | {{"kind":"once","date":"YYYY-MM-DD",
   "at":"HH:MM"}} | {{"kind":"ask"}} (runs when the person taps it). Pick a sensible time yourself (never ask).
   Give "chips": {{"at": [2-3 nearby times]}} for daily / once.
   A ready skill below that fits -> copy its idea, set "template_id" to its id, change only the values.
2. "code": like a recipe, but one step is {{"block":"code"}} and you write "code": {{"source": a Python function
   def run(inputs): ... return {{"value": ..., "result": ...}}, "sample": example inputs dict, "about_te", "about_en"}}.
   inputs has "text" (what web_read read), "value", "result". Plain Python ONLY: no import, no class, no file, no
   network, no names starting with _, no .format; helpers number(text), numbers(text), re_findall(p, text) exist.
   Use ONLY when the blocks cannot do it.
3. "kit": the person runs / starts a kind of business the list below does NOT have. Give "kit": {{"key": slug,
   "parent": one category key, "label_en", "label_te", "flows": [way numbers], "shop_kind": one of
   {', '.join(TEMPLATES)}, "details": what each job / item carries, "customer_questions": [3-5], "aliases": [words]}}.
   Categories: {cats}
   Ways of working: {flows}
   Businesses already known: {known}
4. "none": an ASKODOX page already does it, or it needs paying / OTP / sending messages by itself / filling an
   outside website / anything unsafe or illegal. Give "reason_te", "reason_en" and, if a page fits, "page": key.

Never: pay, move money, ask for or use an OTP / PIN, send a message by itself (only a draft), links or phone numbers in
texts. Texts short and friendly. Titles <= 40 chars.

ASKODOX pages (open_page keys):
{pages}

Ready skills (made for other people, safe to reuse):
{ready}

JSON shape:
{{"type": "...", "template_id": "", "title_te": "...", "title_en": "...", "trigger": {{...}}, "steps": [...],
  "chips": {{"at": [...]}}, "code": {{...}}, "kit": {{...}}, "reason_te": "", "reason_en": "", "page": ""}}"""


def _judge_prompt(skill: dict) -> str:
    return f"""You are the ASKODOX judge agent. A person made this skill and said yes to it:
{json.dumps(skill.get('recipe') or skill.get('kit'), ensure_ascii=False)[:3000]}
Decide if it should become a READY skill that every ASKODOX user can start with one yes.
Useful = many people could want the same thing (prices, reminders, checks, a common kind of business). Not useful =
only this one person's private matter. If useful, write a GENERIC copy with every personal detail (names, numbers,
own places) removed or made general. Answer ONLY JSON:
{{"useful": true/false, "why": "one short line", "title_te": "...", "title_en": "...", "about_en": "one line",
  "recipe": {{same shape as the skill, generic}} }}"""


# ------------------------------------------------------------------------------------------------------ store --
class SkillEngine:
    def __init__(self, db_path: str, *, clock: Callable[[], datetime] = _now) -> None:
        self.db_path = str(db_path)
        self.clock = clock
        self._ensure()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    def _ensure(self) -> None:
        with closing(self._connect()) as conn:
            conn.executescript("""
                CREATE TABLE IF NOT EXISTS skills (
                    id TEXT PRIMARY KEY, owner TEXT NOT NULL, kind TEXT NOT NULL, status TEXT NOT NULL,
                    title_te TEXT NOT NULL DEFAULT '', title_en TEXT NOT NULL DEFAULT '',
                    words TEXT NOT NULL DEFAULT '', body_json TEXT NOT NULL DEFAULT '{}',
                    template_id TEXT NOT NULL DEFAULT '', no_count INTEGER NOT NULL DEFAULT 0,
                    next_run_at TEXT, last_run_at TEXT, last_result_json TEXT NOT NULL DEFAULT '{}',
                    runs INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
                CREATE INDEX IF NOT EXISTS skills_owner ON skills(owner, status);
                CREATE INDEX IF NOT EXISTS skills_due ON skills(status, next_run_at);
                CREATE TABLE IF NOT EXISTS skill_templates (
                    id TEXT PRIMARY KEY, kind TEXT NOT NULL, status TEXT NOT NULL,
                    title_te TEXT NOT NULL, title_en TEXT NOT NULL, about TEXT NOT NULL DEFAULT '',
                    body_json TEXT NOT NULL, judge_json TEXT NOT NULL DEFAULT '{}', kit_record TEXT NOT NULL DEFAULT '',
                    uses INTEGER NOT NULL DEFAULT 0, made_at TEXT NOT NULL, changed_by TEXT NOT NULL DEFAULT '');
                CREATE TABLE IF NOT EXISTS skill_runs (
                    id INTEGER PRIMARY KEY AUTOINCREMENT, skill_id TEXT NOT NULL, at TEXT NOT NULL,
                    ok INTEGER NOT NULL, outcome TEXT NOT NULL, detail TEXT NOT NULL DEFAULT '');
                CREATE INDEX IF NOT EXISTS skill_runs_skill ON skill_runs(skill_id, at);
            """)
            conn.commit()

    # -------------------------------------------------------------------------------------------- reading --
    def _row(self, conn: sqlite3.Connection, skill_id: str, owner: Optional[str] = None) -> sqlite3.Row:
        row = conn.execute("SELECT * FROM skills WHERE id = ?", (skill_id,)).fetchone()
        if not row or row["status"] == "removed" or (owner is not None and row["owner"] != owner):
            raise SkillError("not_found", 404, "Skill not found.")
        return row

    def view(self, row: sqlite3.Row | dict, te: bool = True) -> Dict[str, Any]:
        body = json.loads(row["body_json"] or "{}")
        last = json.loads(row["last_result_json"] or "{}")
        out: Dict[str, Any] = {
            "id": row["id"], "kind": row["kind"], "status": row["status"],
            "title": row["title_te"] if te else row["title_en"], "title_te": row["title_te"],
            "title_en": row["title_en"], "next_run_at": row["next_run_at"], "last_run_at": row["last_run_at"],
            "runs": int(row["runs"] or 0), "last": last, "template_id": row["template_id"],
            "can_redo": int(row["no_count"] or 0) < MAX_NO,
        }
        if row["kind"] == "kit":
            kit = body.get("kit") or {}
            from app.services import business_kit

            flows = [business_kit.FLOWS.get(f, {}).get("te" if te else "en", f) for f in kit.get("flows") or []]
            cat = business_kit.category(kit.get("parent", "")) or {}
            out["lines"] = [x for x in [
                (f"Category: {cat.get('te' if te else 'en', kit.get('parent', ''))} → కొత్త sub-category" if te
                 else f"Category: {cat.get('en', kit.get('parent', ''))} → new sub-category"),
                ("పని విధానం: " if te else "Way of working: ") + " + ".join(flows),
                (("వివరాలు: " if te else "Details: ") + kit["details"]) if kit.get("details") else "",
                (("Customers అడిగేవి: " if te else "Customers ask: ") + " · ".join(kit.get("customer_questions") or []))
                if kit.get("customer_questions") else ""] if x]
            out["notes"] = (["మీ షాప్‌కి ఇవే పేజీలు వస్తాయి", "ఇలాంటి బిజినెస్ ఇంకొకరు చెప్తే ఇదే కిట్ వెంటనే"] if te else
                            ["Your shop gets these pages", "The next person with this business gets it at once"])
            out["next_route"] = "/me/auto-setup"
        else:
            recipe = body.get("recipe") or {}
            out["lines"] = describe(recipe, te)
            out["notes"] = _notes(recipe, te)
            out["chips"] = (recipe.get("chips") or {}).get("at") or []
            out["at"] = (recipe.get("trigger") or {}).get("at")
            out["runs_on_ask"] = (recipe.get("trigger") or {}).get("kind") == "ask"
            out["test"] = body.get("test") or {}
        return out

    def get(self, owner: str, skill_id: str, te: bool = True) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            return self.view(self._row(conn, skill_id, owner), te)

    def mine(self, owner: str, te: bool = True) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT * FROM skills WHERE owner = ? AND status != 'removed' "
                                "ORDER BY updated_at DESC LIMIT 60", (owner,)).fetchall()
            ready = conn.execute("SELECT id, kind, title_te, title_en, about, uses FROM skill_templates "
                                 "WHERE status = 'live' AND kind != 'kit' ORDER BY uses DESC, made_at DESC LIMIT 20").fetchall()
        return {"skills": [self.view(r, te) for r in rows],
                "ready": [{"id": r["id"], "kind": r["kind"], "title": r["title_te"] if te else r["title_en"],
                           "about": r["about"], "uses": int(r["uses"] or 0)} for r in ready]}

    def live_templates(self) -> List[dict]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT id, kind, title_en FROM skill_templates WHERE status = 'live' "
                                "ORDER BY uses DESC LIMIT 30").fetchall()
        return [dict(r) for r in rows]

    # ------------------------------------------------------------------------------------------- drafting --
    def _count(self, conn: sqlite3.Connection, owner: str) -> int:
        return int(conn.execute("SELECT COUNT(*) FROM skills WHERE owner = ? AND status != 'removed'",
                                (owner,)).fetchone()[0])

    def draft(self, owner: str, words: str, writer: Optional[Callable[[str], str]], *, context: str = "",
              language: str = "te") -> Dict[str, Any]:
        """The person's ask -> ONE draft (stored, nothing runs yet). Raises SkillError('none', ...) with the honest
        reason when it is not a skill (an ASKODOX page already does it / it is unsafe), 'no_model' when no AI."""
        if writer is None:
            raise SkillError("no_model", 503, "AI is not available right now.")
        words = _short(words, 600)
        if not words:
            raise SkillError("words", 400, "Say what you need.")
        with closing(self._connect()) as conn:
            if self._count(conn, owner) >= MAX_SKILLS_PER_PERSON:
                raise SkillError("too_many", 409, "Remove an old skill first.")
        spec = _json_of(writer(_draft_prompt(words, context, language, self.live_templates(), now=self.clock())))
        return self._store_draft(owner, words, spec, language)

    def _store_draft(self, owner: str, words: str, spec: Optional[dict], language: str,
                     skill_id: Optional[str] = None, no_count: int = 0) -> Dict[str, Any]:
        te = str(language or "").startswith("te")
        if not isinstance(spec, dict):
            raise SkillError("unclear", 422, "Could not make it. Say it another way.")
        kind = str(spec.get("type") or "").strip()
        if kind == "none":
            reason = _safe_text(spec.get("reason_te" if te else "reason_en"), 240) or (
                "ఇది ASKODOX లో ఆటో పనిగా చేయలేను." if te else "ASKODOX cannot make this as a skill.")
            page = str(spec.get("page") or "")
            raise SkillError("none", 422, reason + (f"|page:{page}" if page in _page_keys() else ""))
        now = self.clock().isoformat()
        template_id = str(spec.get("template_id") or "")[:40]
        if kind == "kit":
            kit, problems = clean_kit(spec.get("kit"))
            if kit is None:
                raise SkillError("unclear", 422, "Could not make the business kit: " + ",".join(problems))
            from app.services import business_kit

            if business_kit.sub(kit["key"]):
                raise SkillError("known", 409, kit["key"])
            body = {"kit": kit}
            title_te, title_en = f"{kit['label_te']} kit", f"{kit['label_en']} kit"
        elif kind in ("recipe", "code"):
            recipe, problems = clean_recipe(spec)
            if recipe is None:
                raise SkillError("unclear", 422, "Could not make a safe skill: " + ",".join(problems))
            kind = "code" if recipe.get("code") else "recipe"
            trigger = recipe.get("trigger") or {}
            if trigger.get("kind") == "once" and next_run(trigger, self.clock()) is None:
                raise SkillError("past_time", 422, "That time has already passed. Say the day and time again.")
            body = {"recipe": recipe}
            if kind == "code":  # tested once on the server before the person sees it
                test = skill_sandbox.run(recipe["code"]["source"], recipe["code"].get("sample") or {})
                body["test"] = {"ok": test.get("ok"), "error": test.get("error", "")[:160]}
                if not test.get("ok"):
                    raise SkillError("code_failed", 422, "The new tool did not pass its test. Say it another way.")
            title_te, title_en = recipe["title_te"], recipe["title_en"]
        else:
            raise SkillError("unclear", 422, "Could not make it. Say it another way.")
        with closing(self._connect()) as conn:
            if skill_id:
                conn.execute("UPDATE skills SET kind=?, status='draft', title_te=?, title_en=?, body_json=?, "
                             "template_id=?, no_count=?, updated_at=? WHERE id=?",
                             (kind, title_te, title_en, json.dumps(body, ensure_ascii=False), template_id,
                              no_count, now, skill_id))
            else:
                skill_id = "sk_" + uuid.uuid4().hex[:16]
                conn.execute("INSERT INTO skills(id, owner, kind, status, title_te, title_en, words, body_json, "
                             "template_id, created_at, updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                             (skill_id, owner, kind, "draft", title_te, title_en, words,
                              json.dumps(body, ensure_ascii=False), template_id, now, now))
            conn.commit()
            return self.view(self._row(conn, skill_id, owner), te)

    def from_template(self, owner: str, template_id: str, te: bool = True) -> Dict[str, Any]:
        """A ready skill -> the person's own draft, no AI call."""
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM skill_templates WHERE id = ? AND status = 'live' AND kind != 'kit'",
                               (template_id,)).fetchone()
            if not row:
                raise SkillError("not_found", 404, "This ready skill is not available.")
            if self._count(conn, owner) >= MAX_SKILLS_PER_PERSON:
                raise SkillError("too_many", 409, "Remove an old skill first.")
        spec = json.loads(row["body_json"])
        spec = {**spec.get("recipe", {}), "type": row["kind"], "template_id": template_id}
        return self._store_draft(owner, row["title_en"], spec, "te" if te else "en")

    def no(self, owner: str, skill_id: str, writer: Optional[Callable[[str], str]], *, said: str = "",
           language: str = "te") -> Dict[str, Any]:
        """కాదు: the next best guess (what the person said about it, if anything)."""
        with closing(self._connect()) as conn:
            row = self._row(conn, skill_id, owner)
        if int(row["no_count"] or 0) >= MAX_NO:
            raise SkillError("no_more", 409, "Tell it again in your own words in the chat.")
        if writer is None:
            raise SkillError("no_model", 503, "AI is not available right now.")
        previous = json.loads(row["body_json"] or "{}")
        spec = _json_of(writer(_draft_prompt(row["words"], "", language, self.live_templates(),
                                             feedback=_short(said, 300), previous=previous, now=self.clock())))
        return self._store_draft(owner, row["words"], spec, language, skill_id=skill_id,
                                 no_count=int(row["no_count"] or 0) + 1)

    def set_time(self, owner: str, skill_id: str, at: str, te: bool = True) -> Dict[str, Any]:
        if not _HHMM.match(str(at or "")):
            raise SkillError("time", 400, "Pick a time.")
        with closing(self._connect()) as conn:
            row = self._row(conn, skill_id, owner)
            body = json.loads(row["body_json"] or "{}")
            trigger = (body.get("recipe") or {}).get("trigger") or {}
            if trigger.get("kind") not in ("daily", "once"):
                raise SkillError("time", 400, "This skill has no time.")
            trigger["at"] = at
            body["recipe"]["trigger"] = trigger
            nxt = next_run(trigger, self.clock()) if row["status"] == "on" else None
            conn.execute("UPDATE skills SET body_json=?, next_run_at=?, updated_at=? WHERE id=?",
                         (json.dumps(body, ensure_ascii=False), nxt.isoformat() if nxt else row["next_run_at"],
                          self.clock().isoformat(), skill_id))
            conn.commit()
            return self.view(self._row(conn, skill_id, owner), te)

    # ------------------------------------------------------------------------------------ yes / stop / remove --
    def yes(self, owner: str, skill_id: str, *, add_kit: Optional[Callable[[dict], str]] = None,
            te: bool = True) -> Dict[str, Any]:
        """అవును: the skill is ON for this person now (a kit joins the Business Kit at once)."""
        now = self.clock()
        with closing(self._connect()) as conn:
            row = self._row(conn, skill_id, owner)
            body = json.loads(row["body_json"] or "{}")
            if row["kind"] == "kit":
                kit = body.get("kit") or {}
                from app.services import business_kit

                record = ""
                if not business_kit.sub(kit.get("key", "")):
                    if add_kit is None:
                        raise SkillError("kit_store", 503, "Could not save the kit now.")
                    record = add_kit(kit)
                    business_kit.refresh()
                conn.execute("UPDATE skills SET status='on', updated_at=? WHERE id=?", (now.isoformat(), skill_id))
                tid = "st_" + uuid.uuid4().hex[:12]
                conn.execute("INSERT INTO skill_templates(id, kind, status, title_te, title_en, about, body_json, "
                             "judge_json, kit_record, uses, made_at) VALUES(?,?,?,?,?,?,?,?,?,1,?)",
                             (tid, "kit", "live", row["title_te"], row["title_en"], kit.get("details", ""),
                              json.dumps(body, ensure_ascii=False),
                              json.dumps({"useful": True, "why": "a kind of business", "safe": True}),
                              record, now.isoformat()))
                conn.execute("UPDATE skills SET template_id=? WHERE id=?", (tid, skill_id))
                conn.commit()
                return self.view(self._row(conn, skill_id, owner), te)
            trigger = (body.get("recipe") or {}).get("trigger") or {}
            nxt = next_run(trigger, now)
            conn.execute("UPDATE skills SET status='on', next_run_at=?, updated_at=? WHERE id=?",
                         (nxt.isoformat() if nxt else None, now.isoformat(), skill_id))
            if row["template_id"]:
                conn.execute("UPDATE skill_templates SET uses = uses + 1 WHERE id = ?", (row["template_id"],))
            conn.commit()
            return self.view(self._row(conn, skill_id, owner), te)

    def stop(self, owner: str, skill_id: str, te: bool = True) -> Dict[str, Any]:
        """కాదు (API "stop"): paused at once, nothing lost; one tap brings it back."""
        with closing(self._connect()) as conn:
            row = self._row(conn, skill_id, owner)
            status = "paused_draft" if row["status"] == "draft" else "paused"
            conn.execute("UPDATE skills SET status=?, next_run_at=NULL, updated_at=? WHERE id=?",
                         (status, self.clock().isoformat(), skill_id))
            conn.commit()
            return self.view(self._row(conn, skill_id, owner), te)

    def resume(self, owner: str, skill_id: str, te: bool = True) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            row = self._row(conn, skill_id, owner)
        if row["status"] == "paused_draft":
            with closing(self._connect()) as conn:
                conn.execute("UPDATE skills SET status='draft', updated_at=? WHERE id=?",
                             (self.clock().isoformat(), skill_id))
                conn.commit()
            return self.get(owner, skill_id, te)
        if row["status"] not in ("paused", "done"):
            return self.get(owner, skill_id, te)
        return self.yes(owner, skill_id, te=te)

    def remove(self, owner: str, skill_id: str) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            self._row(conn, skill_id, owner)
            conn.execute("UPDATE skills SET status='removed', next_run_at=NULL, updated_at=? WHERE id=?",
                         (self.clock().isoformat(), skill_id))
            conn.commit()
        return {"removed": True}

    def delete_user(self, owner: str) -> int:
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM skill_runs WHERE skill_id IN (SELECT id FROM skills WHERE owner = ?)", (owner,))
            n = conn.execute("DELETE FROM skills WHERE owner = ?", (owner,)).rowcount
            conn.commit()
        return int(n or 0)

    # ------------------------------------------------------------------------------------------------ running --
    def due(self, limit: int = MAX_RUNS_PER_TICK) -> List[str]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT id FROM skills WHERE status='on' AND next_run_at IS NOT NULL AND "
                                "next_run_at <= ? ORDER BY next_run_at LIMIT ?",
                                (self.clock().isoformat(), int(limit))).fetchall()
        return [r["id"] for r in rows]

    def run(self, skill_id: str, *, search: Optional[Callable[[str, int], List[dict]]] = None,
            writer: Optional[Callable[[str], str]] = None, notify: Optional[Callable[..., Any]] = None,
            charge: Optional[Callable[[str, str], Any]] = None, release: Optional[Callable[[str, str], Any]] = None,
            owner: Optional[str] = None, te: bool = True) -> Dict[str, Any]:
        """Run one skill once (by the clock or the person's tap). Returns {ok, outcome, message, drafts}.
        ``charge(owner, ref)`` raises when the person has no credits left (nothing runs then)."""
        now = self.clock()
        with closing(self._connect()) as conn:
            row = self._row(conn, skill_id, owner)
        if row["kind"] == "kit":
            raise SkillError("kit", 400, "A business kit does not run.")
        body = json.loads(row["body_json"] or "{}")
        recipe = body.get("recipe") or {}
        trigger = recipe.get("trigger") or {}
        ref = f"skill:{skill_id}:{int(row['runs'] or 0) + 1}:{now.strftime('%Y%m%d%H%M')}"
        costs = any(s["block"] in COST_BLOCKS for s in recipe.get("steps") or [])
        charged = False
        if costs and charge is not None:
            try:
                charge(row["owner"], ref)
                charged = True
            except Exception as error:  # noqa: BLE001 -- no credits: nothing runs, the person is told once
                return self._finish(row, trigger, now, False, "no_credits", str(getattr(error, "code", "")), [],
                                    notify=notify, te=te)
        ctx: Dict[str, Any] = {"text": "", "value": None, "result": None}
        drafts: List[dict] = []
        messages: List[str] = []
        outcome, ok = "done", True
        for step in recipe.get("steps") or []:
            b = step["block"]
            if b == "web_read":
                rows = []
                try:
                    rows = list(search(step["query"], 6) or []) if search else []
                except Exception:  # noqa: BLE001
                    rows = []
                ctx["text"] = "\n".join(f"{r.get('title', '')}: {r.get('snippet', '')}" for r in rows)[:12000]
                if not ctx["text"]:
                    outcome, ok = "no_web", False
                    break
            elif b == "ai_extract":
                got = _json_of(writer(
                    f"From the text below find: {step['want']}. Answer ONLY JSON {{\"value\": a number or a short "
                    f"text or null, \"note\": \"one short line\"}}.\nTEXT:\n{ctx['text'][:8000]}")) if writer else None
                value = (got or {}).get("value")
                if value in (None, ""):
                    outcome, ok = "not_found", False
                    break
                ctx["value"] = value
            elif b == "condition":
                if not _compare(ctx.get("value") if ctx.get("value") is not None else ctx.get("result"),
                                step["op"], step["value"]):
                    outcome = "condition_false"
                    break
            elif b == "code":
                code = recipe.get("code") or {}
                done = skill_sandbox.run(code.get("source", ""), {"text": ctx["text"], "value": ctx["value"],
                                                                   "result": ctx["result"]})
                if not done.get("ok"):
                    outcome, ok = "code_failed", False
                    break
                result = done.get("result")
                ctx["result"] = result
                if isinstance(result, dict) and result.get("value") is not None:
                    ctx["value"] = result.get("value")
            elif b == "notify":
                messages.append(_fill(step["text_te" if te else "text_en"], ctx))
            elif b == "message_draft":
                drafts.append({"to": step.get("to", ""), "text": _fill(step["text_te" if te else "text_en"], ctx)})
            elif b == "open_page":
                messages.append(("ఇక్కడ తెరవండి: " if te else "Open: ") + _page_label(step["key"], te))
        if charged and not ok and release is not None:
            try:
                release(row["owner"], ref)  # nothing came out: the run is not charged
            except Exception:  # noqa: BLE001
                pass
        return self._finish(row, trigger, now, ok, outcome, "", drafts, messages=messages, notify=notify, te=te,
                            value=ctx.get("value"))

    def _finish(self, row: sqlite3.Row, trigger: dict, now: datetime, ok: bool, outcome: str, detail: str,
                drafts: List[dict], *, messages: Optional[List[str]] = None, notify: Optional[Callable] = None,
                te: bool = True, value: Any = None) -> Dict[str, Any]:
        messages = messages or []
        title = row["title_te"] if te else row["title_en"]
        if outcome == "no_credits":
            messages = ["AI Credits అయిపోయాయి. రీఛార్జ్ చేస్తే ఈ స్కిల్ మళ్ళీ నడుస్తుంది." if te else
                        "AI Credits ran out. Recharge and this skill will run again."]
        elif drafts:
            messages.append("మెసేజ్ డ్రాఫ్ట్ రెడీ: తెరిచి మీరే పంపండి." if te else "Message draft ready: open it and send it yourself.")
        body = " ".join(m for m in messages if m)[:300]
        if body and notify is not None:
            try:
                notify(row["owner"], title=title, body=body, route=f"/skills/{row['id']}",
                       event_key=f"skill:{row['id']}:{now.strftime('%Y%m%d%H%M')}")
            except Exception:  # noqa: BLE001
                pass
        nxt = next_run(trigger, now) if trigger.get("kind") not in ("ask", None) else None
        status = row["status"]
        if trigger.get("kind") == "once" and status == "on":
            status = "done"
        last = {"at": now.isoformat(), "ok": ok, "outcome": outcome, "message": body, "drafts": drafts[:3],
                **({"value": value} if value is not None and isinstance(value, (int, float, str)) else {})}
        with closing(self._connect()) as conn:
            conn.execute("UPDATE skills SET last_run_at=?, last_result_json=?, runs=runs+1, next_run_at=?, status=?, "
                         "updated_at=? WHERE id=?",
                         (now.isoformat(), json.dumps(last, ensure_ascii=False),
                          nxt.isoformat() if (nxt and status == "on") else None, status, now.isoformat(), row["id"]))
            conn.execute("INSERT INTO skill_runs(skill_id, at, ok, outcome, detail) VALUES(?,?,?,?,?)",
                         (row["id"], now.isoformat(), 1 if ok else 0, outcome, detail[:200]))
            conn.execute("DELETE FROM skill_runs WHERE skill_id = ? AND id NOT IN (SELECT id FROM skill_runs WHERE "
                         "skill_id = ? ORDER BY id DESC LIMIT 30)", (row["id"], row["id"]))
            conn.commit()
        return {"ok": ok, "outcome": outcome, "message": body, "drafts": drafts[:3]}

    # -------------------------------------------------------------------------------------------- the judge --
    def judge(self, skill_id: str, writer: Optional[Callable[[str], str]]) -> Dict[str, Any]:
        """The judge agent: safe + passes its test + useful to many -> a READY skill for everyone (no staff wait).
        Never raises; returns what it decided."""
        try:
            with closing(self._connect()) as conn:
                row = conn.execute("SELECT * FROM skills WHERE id = ?", (skill_id,)).fetchone()
            if not row or row["kind"] == "kit" or row["status"] != "on" or row["template_id"]:
                return {"published": False, "why": "not_needed"}
            body = json.loads(row["body_json"] or "{}")
            recipe = body.get("recipe") or {}
            again, problems = clean_recipe({**recipe, "type": row["kind"]})
            if again is None:
                return self._held(row, "unsafe:" + ",".join(problems))
            if again.get("code"):
                test = skill_sandbox.run(again["code"]["source"], again["code"].get("sample") or {})
                if not test.get("ok"):
                    return self._held(row, "test_failed")
            if writer is None:
                return {"published": False, "why": "no_model"}
            verdict = _json_of(writer(_judge_prompt({"recipe": recipe}))) or {}
            if not verdict.get("useful"):
                return {"published": False, "why": _short(verdict.get("why"), 120) or "personal"}
            generic, problems = clean_recipe({**(verdict.get("recipe") or {}),
                                              "title_te": verdict.get("title_te") or recipe.get("title_te"),
                                              "title_en": verdict.get("title_en") or recipe.get("title_en")})
            if generic is None:
                return self._held(row, "generic_unsafe:" + ",".join(problems))
            if generic.get("code"):
                test = skill_sandbox.run(generic["code"]["source"], generic["code"].get("sample") or {})
                if not test.get("ok"):
                    return self._held(row, "generic_test_failed")
            tid = "st_" + uuid.uuid4().hex[:12]
            with closing(self._connect()) as conn:
                conn.execute("INSERT INTO skill_templates(id, kind, status, title_te, title_en, about, body_json, "
                             "judge_json, uses, made_at) VALUES(?,?,?,?,?,?,?,?,1,?)",
                             (tid, "code" if generic.get("code") else "recipe", "live", generic["title_te"],
                              generic["title_en"], _short(verdict.get("about_en"), 160),
                              json.dumps({"recipe": generic}, ensure_ascii=False),
                              json.dumps({"useful": True, "why": _short(verdict.get("why"), 160), "safe": True,
                                          "tested": bool(generic.get("code"))}), self.clock().isoformat()))
                conn.execute("UPDATE skills SET template_id=? WHERE id=?", (tid, skill_id))
                conn.commit()
            return {"published": True, "template_id": tid}
        except Exception as error:  # noqa: BLE001
            return {"published": False, "why": f"error:{type(error).__name__}"}

    def _held(self, row: sqlite3.Row, why: str) -> Dict[str, Any]:
        """A skill that failed the judge: kept for its owner, recorded HELD for staff to see, never given to others."""
        tid = "st_" + uuid.uuid4().hex[:12]
        with closing(self._connect()) as conn:
            conn.execute("INSERT INTO skill_templates(id, kind, status, title_te, title_en, about, body_json, "
                         "judge_json, uses, made_at) VALUES(?,?,?,?,?,?,?,?,0,?)",
                         (tid, row["kind"], "held", row["title_te"], row["title_en"], "", "{}",
                          json.dumps({"useful": None, "why": why[:160], "safe": False}), self.clock().isoformat()))
            conn.commit()
        return {"published": False, "why": why}

    def judge_later(self, skill_id: str, writer: Optional[Callable[[str], str]]) -> None:
        """After a yes: the judge runs beside the reply (never slows the person down)."""
        threading.Thread(target=self.judge, args=(skill_id, writer), daemon=True).start()

    # ------------------------------------------------------------------------------------------------ staff --
    def staff_list(self) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT id, kind, status, title_te, title_en, about, judge_json, uses, made_at, "
                                "changed_by FROM skill_templates ORDER BY made_at DESC LIMIT 300").fetchall()
            counts = {r["status"]: int(r["n"]) for r in conn.execute(
                "SELECT status, COUNT(*) AS n FROM skills GROUP BY status").fetchall()}
        out = []
        for r in rows:
            judge = json.loads(r["judge_json"] or "{}")
            out.append({"id": r["id"], "kind": r["kind"], "status": r["status"], "title_te": r["title_te"],
                        "title_en": r["title_en"], "about": r["about"], "why": judge.get("why", ""),
                        "uses": int(r["uses"] or 0), "made_at": r["made_at"], "changed_by": r["changed_by"]})
        return {"templates": out, "skills": counts}

    def staff_set(self, template_id: str, status: str, actor: str,
                  kit_status: Optional[Callable[[str, bool], Any]] = None) -> Dict[str, Any]:
        """Staff stop (or bring back) a ready skill for everyone. People who already use it keep their own copy."""
        if status not in ("live", "stopped"):
            raise SkillError("status", 400, "live or stopped")
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM skill_templates WHERE id = ?", (template_id,)).fetchone()
            if not row or row["status"] == "held" and status == "live":
                raise SkillError("not_found", 404, "Not found (a held skill cannot be given to everyone).")
            conn.execute("UPDATE skill_templates SET status=?, changed_by=? WHERE id=?",
                         (status, _short(actor, 80), template_id))
            conn.commit()
        if row["kind"] == "kit" and row["kit_record"] and kit_status is not None:
            kit_status(row["kit_record"], status == "live")
        return {"id": template_id, "status": status}


def _num(value: Any) -> Optional[float]:
    if isinstance(value, (int, float)):
        return float(value)
    match = re.search(r"-?\d[\d,]*(?:\.\d+)?", str(value or ""))
    if not match:
        return None
    try:
        return float(match.group(0).replace(",", ""))
    except ValueError:
        return None


def _compare(left: Any, op: str, right: Any) -> bool:
    if op == "contains":
        return str(right).casefold() in str(left or "").casefold()
    a, b = _num(left), _num(right)
    if a is None or b is None:
        return False
    return {"<": a < b, "<=": a <= b, ">": a > b, ">=": a >= b, "==": a == b, "!=": a != b}[op]


def _fill(text: str, ctx: Dict[str, Any]) -> str:
    def show(v: Any) -> str:
        if isinstance(v, float) and v.is_integer():
            return str(int(v))
        if isinstance(v, (dict, list)):
            return _short(json.dumps(v, ensure_ascii=False), 160)
        return _short(v, 160)

    return str(text or "").replace("{value}", show(ctx.get("value"))).replace("{result}", show(ctx.get("result")))
