"""The first page follows the person (owner 2027-01-02, docs/designs/home-for-you/).

"The Home cards are only fixed. Show them by the buyer's way; who has a business too, show business; looking for a job now, giving jobs later: does
it change by itself?" It did not: four lines for Me and four for the shop, the same for everybody.

Now the AI writes the lines that stand ready on Home, and one offer, from what ASKODOX already knows of THIS person (``told`` = the same lines the
chat's brain gets, + their shops). There is no table "job seeker -> these lines". Code decides when to ask again, what is never shown (somebody else
may see the phone), and leaves the page its old fixed lines when nothing is known or no AI answers.
"""
from __future__ import annotations

import hashlib
import json
import logging
import re
import sqlite3
import threading
import time
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Iterable

from app.services import auto_language, memory_facts, platform_settings, profile_memory, read_script, romanized_language

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))
LINES = 4
LONGEST, MOST_WORDS, OFFER_LONGEST = 44, 8, 110
AGAIN_AFTER = 6 * 3600   # only the talk changed
TALK_A_DAY, ALL_A_DAY = 2, 8
AFTER_A_MISS = 3600
AT_ONCE = 4              # calls beside the chat's own, which share the provider's limit
DAILY_MAX = "home_lines.daily_max"  # staff's brake for everybody together; 0 = off
OPEN_NEED = 14 * 24 * 3600
NOTHING: dict[str, Any] = {"me": [], "shop": [], "shops": {}, "offer": None}
_making: set[str] = set()
_lock = threading.Lock()

_PROMPT = """ASKODOX is a chat app in India: a person buys, finds and asks anything there ("Me") and runs their own shop or business there ("My Business").
Below is what it knows about ONE person. Write what stands ready for them on the first page of the app, where other people can see it.
Return ONLY JSON: {{"leave_out": ["..."], "me": [4 lines], "shop": [4 lines], "offer": {{"words": "...", "say": "..."}} or null}}

leave_out comes FIRST: copy every line of what is known that must stay between them and ASKODOX: an illness or diet of anybody at home, a doctor, a medicine, pregnancy, debts, loans,
pay, religion, politics, a quarrel, a divorce, a lawyer, the police, anything sad or shameful. Nothing of it may be seen in the lines or the offer, not even in other words. Nothing like that = [].

A line = what THE PERSON would say to ASKODOX (a tap says it for them): a request or a question in their own voice. SHORT: 2 to 5 words, never more than 38 letters, no full stop.
- me = their own life and home, never a matter of their shop; the newest matter first. Only what makes sense now: nothing was bought, ordered or booked unless it says so. What is [completed] is over: then what comes
  after it. Somebody who wants a JOB: jobs of that kind near them, a resume, the interview. Somebody who wants WORKERS is not looking for a job. Somebody who studies: that subject.
- shop = today's work in THEIR kind of business, in the words of that trade (a tailor's, a hotel's, a clinic's day are not the same). "not the owner" = only the day's work, never
  sales totals, pay or offers. No business = how they could begin, close to what they do: put their shop on ASKODOX, find customers for their skill, a small business that suits them.
- Every line asks for something to be shown, made or told; never a statement about themselves ("I have no shop").
- In each list three lines fit what is known; one is something useful ASKODOX does that they have not used yet, close to their life. All lines different.
- offer = ASKODOX's one friendly question about the ONE thing they were looking for lately and have not got yet, at most 80 letters; its YES must mean "go on and show me"
  (like "You were looking at scooters. Shall I show a few?"). "say" = the whole request in their voice, which names the thing again and never begins with "yes" (like "Show me a few
  scooters"). Nothing like that = null.
ASKODOX does: find, compare and order things; shops and services near them; jobs and workers; a ride or a parcel; reminders of bills to pay; what they spent
(from payment messages); what to cook; explain, teach, write, make a poster or a picture; for a business: bills, dues, stock, today's sales, orders, tables,
bookings, workers' attendance, offers, the shop's link, item photos, GST. Nothing else.
Never a person's name or a phone number; a place, a price or a number only when it is below.

WHAT IS KNOWN
{known}

Write every line and the offer in {language}, in {letters}, also where the lines above are in other letters; easy everyday words. {words}
"""
# More than one business (owner 2027-01-02, docs/designs/one-name-on-top/): a hotel's morning is not a butcher's.
_EACH = """
They run MORE THAN ONE business, numbered above. Instead of "shop" return "shops": {{"1": [4 lines], "2": [4 lines]}}, one list for EACH number ({numbers}): every line is today's work of THAT business, in the
words of its own trade, and needs no name of a business.
"""
_YES = re.compile(r"^(?:అవును|ఆ|హా|हाँ|हां|yes|avunu|haan?)[\s,!.]+", re.IGNORECASE)
# The AI says what is private (leave_out); these only catch the plainest words it let through, on their own side and in the offer. The shop's side is free
# of them: patients, medicines and dues ARE the day's work of a clinic, a medical shop, a kirana.
_PRIVATE = re.compile(r"షుగర్|బీపీ|క్యాన్సర్|గర్భ|వ్యాధి|జ్వరం|రోగ|మతం|కులం|ఆత్మహత్య|అప్పు|డాక్టర్|లాయర్|విడాకు|शुगर|बीपी|कैंसर|गर्भ|बीमार|रोग|जाति|धर्म|कर्ज|उधार|डॉक्टर|वकील|तलाक"
                      r"|\b(?:fever|patient|pain|sugar|bp|appu\w*|karz\w*|loans?|jwaram|bukhar|doctor|lawyer|divorce)\b", re.IGNORECASE)
_NO_OFFER = re.compile(r"health|medic|doctor|hospital|clinic|pharm|lawyer|legal|advocate|matrimon|loan|insur|డాక్టర్|ఆస్పత్రి|ఆసుపత్రి|లాయర్|మందు|డాక్టరు|डॉक्टर|अस्पताल|वकील|दवा", re.IGNORECASE)
_HAS_NONE = re.compile(r"(?:లేదు|కాదు|नहीं(?: है)?)$|^i (?:have|do) (?:no|not)\b", re.IGNORECASE)
_ODD = re.compile(r"https?:|www\.|[@#*{}\[\]<>|\\]")


# ------------------------------------------------------------------------------------------------------------- what is known
def told(db: str, user: str) -> list[str]:
    """What this person told or asked before, as lines for an AI; nothing when they switched memory off."""
    from app.services import conversation_backup

    if not profile_memory.enabled(db, user):
        return []
    lines = memory_facts.prompt_lines(db, user, 8)
    for item in profile_memory.items(db, user)[:8]:
        details = ", ".join(f"{k}: {v}" for k, v in list((item.get("details") or {}).items())[:4])
        lines.append(f"{item['role']} -- {item['subject']}" + (f" ({details})" if details else "") + f" [{item['status']}]")
    # After "clear my personalization", only chats saved later may personalize answers.
    return [*lines, *conversation_backup.recent_requests(db, user, 6, since=profile_memory.cleared_at(db, user))][:18]


def _living(shops: Iterable[dict[str, Any]]) -> list[dict[str, Any]]:
    """Shops that are there: one closed for good is not their life any more; one still being set up is."""
    from app.services.pos_store import in_setup

    return [s for s in shops if (s.get("status") or "open") != "closed" or in_setup({"status": s.get("status"), "status_note": s.get("status_note")})]


def shop_lines(shops: Iterable[dict[str, Any]]) -> list[str]:
    shops, out = list(shops), []
    for shop in list(shops)[:4]:
        kinds = ", ".join(str(n.get("en") or "") for n in ((shop.get("kit") or {}).get("names") or [])[:3]) or str(shop.get("template") or "")
        out.append((f"{len(out) + 1}. " if len(shops) > 1 else "") + f"{'owns' if shop.get('role') == 'owner' else 'works in (not the owner)'}: {shop.get('name')} [{kinds}]")
    return out


def owns_shop(shops: list[dict[str, Any]]) -> bool | None:
    """True = theirs; None = they only work in one (the app then opens where it was left); False = no shop."""
    return True if any(s.get("role") == "owner" for s in shops) else None if shops else False


def _open_need(db: str, user: str, now: float) -> str:
    """The one thing they looked for lately and did not say is done ('' = none): only then is there an offer, and a No to it is a No to this need, however
    the AI words it next time."""
    if not profile_memory.enabled(db, user):
        return ""
    return next((f"n{i['id']}" for i in profile_memory.items(db, user)[:20]
                 if i["status"] in ("active", "updated") and i["kind"] == "need" and now - float(i["updated_at"] or 0) < OPEN_NEED
                 and not _NO_OFFER.search(f"{i['category'] or ''} {i['subject']}")), "")


def language_of(db: str, user: str, phone: str) -> tuple[str, str]:
    """(language, 'native' | 'latin'). The app's own, like the rest of the page; the one they asked for, or the one they speak when they said that they read its
    letters, wins. (Telugu in English letters is not written well enough by a small model to stand on a page.)"""
    wish, usual, _ = auto_language.remembered(db, user)
    letters, phone = read_script.saved(db, user), auto_language.code(phone) or "en"
    return wish or (usual if letters == "native" else "") or phone, letters or "native"


# ------------------------------------------------------------------------------------------------------------- what is kept
def _connect(db: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db, timeout=10)
    conn.row_factory = sqlite3.Row
    conn.execute("CREATE TABLE IF NOT EXISTS home_lines (user_id TEXT NOT NULL, lang TEXT NOT NULL, shape TEXT NOT NULL, talk TEXT NOT NULL, lines_json TEXT NOT NULL, "
                 "made_at REAL NOT NULL, tried_at REAL NOT NULL, day TEXT NOT NULL, talks INTEGER NOT NULL DEFAULT 0, runs INTEGER NOT NULL DEFAULT 0, "
                 "PRIMARY KEY (user_id, lang))")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_home_lines_day ON home_lines(day)")
    return conn


def forget(db: str, user: str) -> None:
    """They deleted something ASKODOX remembered: lines made from it go too."""
    with closing(_connect(db)) as conn:
        if conn.execute("SELECT 1 FROM home_lines WHERE user_id = ?", (user,)).fetchone():
            conn.execute("DELETE FROM home_lines WHERE user_id = ?", (user,))
            conn.commit()


def _key(*parts: Any) -> str:
    return hashlib.sha256(json.dumps(parts, ensure_ascii=False, sort_keys=True, default=str).encode()).hexdigest()[:24]


def _due(row: sqlite3.Row | None, shape: str, talk: str, now: float, talks: int, runs: int) -> str:
    """'shape' (another shop, another kind of work: at once), 'talk' (a few times a day at most) or ''. ``talks`` / ``runs`` = today's, in all languages."""
    if runs >= ALL_A_DAY:
        return ""
    if row is None:
        return "shape"
    if row["tried_at"] > row["made_at"] and now - row["tried_at"] < AFTER_A_MISS:
        return ""
    if row["shape"] != shape:
        return "shape"
    return "talk" if row["talk"] != talk and now - row["made_at"] >= AGAIN_AFTER and talks < TALK_A_DAY else ""


# ------------------------------------------------------------------------------------------------------------- what comes back
def _fine(text: Any, known: str, native: bool, language: str, *, longest: int, words: int, shop: bool = False) -> str:
    line = " ".join(str(text or "").split()).strip(" .।\"'-")
    if not 2 < len(line) <= longest or len(line.split()) > words or _ODD.search(line) or re.search(r"\d[\d\s-]{5,}\d", line):
        return ""
    if _HAS_NONE.search(line):  # "I have no business": asks for nothing
        return ""
    if not shop and (_PRIVATE.search(line) or memory_facts._blocked(line)):
        return ""
    if any(n not in known for n in re.findall(r"\d{2,}", line)):
        return ""
    if native and language != "en" and re.search(r"[a-z]{3,}", line):  # "deep freezer" in a Telugu line: who reads only Telugu letters cannot read it
        return ""
    script = romanized_language.script_language(line)
    return line if language == "en" and not script or language != "en" and bool(script) == native else ""


def prompt(known: str, language: str, script: str, businesses: int = 1) -> str:
    own = language != "en" and not script.startswith("English")
    words = ("English words everybody uses are fine, but write them in these letters too, never in English letters (only names like ASKODOX, GST, EMI stay): some people here cannot "
             "read English letters." if own else "")
    return _PROMPT.format(language=auto_language.NAMES.get(language, "English"), letters=script, known=known, words=words) + (
        _EACH.format(numbers=", ".join(str(n) for n in range(1, businesses + 1))) if businesses > 1 else "")


def letters_of(language: str, letters: str) -> str:
    """How the prompt names the letters; two words of the script itself say it best."""
    name = auto_language.NAMES.get(language, "Telugu")
    own = {"te": "తెలుగు", "hi": "देवनागरी", "ta": "தமிழ்", "kn": "ಕನ್ನಡ", "ml": "മലയാളം", "bn": "বাংলা", "mr": "देवनागरी", "gu": "ગુજરાતી", "pa": "ਗੁਰਮੁਖੀ", "or": "ଓଡ଼ିଆ"}.get(language)
    return "plain words" if language == "en" else (f"{name} letters" + (f" ({own})" if own else "")) if letters == "native" else "English letters (as people type it on a phone)"


def _content(text: str) -> set[str]:
    """The beginnings of its longer words: "fridge" and "fridges" are one thing, in every script."""
    return {w[:5] for w in auto_language.words_of(text.replace("\u200c", "")) if len(w) >= 4}


def clean(raw: str, known: str, language: str, letters: str, offer: str, ids: Iterable[str] = ()) -> dict[str, Any] | None:
    """The AI's lines that may stand on a screen; None = nothing usable."""
    found = re.search(r"\{.*\}", str(raw or ""), re.DOTALL)
    try:
        data = json.loads(found.group(0)) if found else None
    except ValueError:
        data = None
    if not isinstance(data, dict):
        return None
    native, out = letters == "native", {"me": [], "shop": [], "shops": {}, "offer": None}
    ids = list(ids)[:4]
    # What the AI itself called private: no line may share a word with it (the words of the other lines are free).
    secret = [str(x) for x in data.get("leave_out") or []] if isinstance(data.get("leave_out"), list) else []
    free = {w for line in known.splitlines() if not any(line.strip() in x or x in line for x in secret if x.strip()) for w in _content(line)}
    hidden = {w for x in secret for w in _content(x)} - free

    def good(rows: Any, shop: bool) -> list[str]:
        lines: list[str] = []
        for row in rows if isinstance(rows, list) else []:
            line = _fine(row, known, native, language, longest=LONGEST, words=MOST_WORDS, shop=shop)
            if line and not hidden & _content(line) and line.casefold() not in {x.casefold() for x in lines}:
                lines.append(line)
        return lines[:LINES] if len(lines) >= 2 else []

    out["me"], out["shop"] = good(data.get("me"), False), good(data.get("shop"), True)
    if len(ids) > 1 and isinstance(data.get("shops"), dict):
        out["shops"] = {one: lines for n, one in enumerate(ids, 1) if (lines := good(data["shops"].get(str(n)), True))}
        out["shop"] = out["shop"] or out["shops"].get(ids[0]) or []
    asked = data.get("offer") if offer and isinstance(data.get("offer"), dict) else {}
    words, say = (_fine(asked.get(k), known, native, language, longest=n, words=w) for k, n, w in (("words", OFFER_LONGEST, 20), ("say", 60, 10)))
    say = _YES.sub("", say)
    say = say[:1].upper() + say[1:] if language == "en" else say
    if words and _content(say) & _content(words) and not hidden & (_content(words) | _content(say)):
        out["offer"] = {"id": offer, "words": words, "say": say}
    return out if out["me"] or out["shop"] else None  # an offer alone = the lines came in other letters: asked once more


def lines_for(db: str, user: str, phone: str, shops: list[dict[str, Any]], ask: Callable[[str], str] | None, *,
              now: float | None = None, run: Callable[[Callable[[], None]], None] | None = None) -> dict[str, Any]:
    """What stands on this person's Home now; made again beside it (``run``) when their life changed. Never waits for the AI."""
    now = now or time.time()
    day = datetime.fromtimestamp(now, IST).strftime("%Y-%m-%d")
    shops = _living(shops)
    past, mine, own = told(db, user), shop_lines(shops), owns_shop(shops)
    if not past and not mine:
        forget(db, user)
        return {**NOTHING, "own_shop": own, "making": False}
    language, letters = language_of(db, user, phone)
    lang = f"{language}-{letters}"
    roles = sorted({line.split(" -- ")[0] for line in past if " -- " in line and not line.startswith("About")})
    shape, talk = _key(mine, roles), _key(past)
    ids = [str(s["id"]) for s in shops[:4] if s.get("id")]
    with closing(_connect(db)) as conn:
        row = conn.execute("SELECT * FROM home_lines WHERE user_id = ? AND lang = ?", (user, lang)).fetchone()
        talks, runs = conn.execute("SELECT coalesce(sum(talks), 0), coalesce(sum(runs), 0) FROM home_lines WHERE user_id = ? AND day = ?", (user, day)).fetchone()
        why = _due(row, shape, talk, now, talks, runs) if ask else ""
        if why and conn.execute("SELECT coalesce(sum(runs), 0) FROM home_lines WHERE day = ?", (day,)).fetchone()[0] >= platform_settings.get(DAILY_MAX):
            why = ""
    shown = {**NOTHING, **(json.loads(row["lines_json"]) if row else {})}
    need = _open_need(db, user, now)
    if shown["offer"] and shown["offer"]["id"] != need:
        shown["offer"] = None  # it was found, or it is long ago
    with _lock:
        start = bool(why) and user not in _making and len(_making) < AT_ONCE  # full: the next opening tries again
        making = bool(why) and (start or user in _making)
        if start:
            _making.add(user)
    if start:
        known = "\n".join([*mine, *(["no shop or business on ASKODOX"] if not mine else []), *past]).replace("service_taker -- ", "looks for a job, a worker or a service -- ")[:3000]

        def make() -> None:
            made = None
            try:
                script = letters_of(language, letters)
                words = prompt(known, language, script, len(ids))
                for again in ("", f"\nYour last answer was not in {script}, or no JSON. Every line in {auto_language.NAMES.get(language, 'English')}, in {script}."):
                    raw = ask(words + again) if ask else ""
                    made = clean(raw, known, language, letters, need, ids)
                    if made or not raw:
                        break
            except Exception:  # noqa: BLE001 -- the page keeps what it has
                logger.exception("home_for_you: not made")
            finally:
                try:
                    if _key(told(db, user)) == talk and not _gone(db, user, now):  # deleted meanwhile: what was made of it never comes back
                        _save(db, user, lang, shape, talk, made, now, day, why)
                    print(f"ASKODOX HOME LINES: why={why} ok={int(made is not None)} me={len((made or NOTHING)['me'])} shop={len((made or NOTHING)['shop'])} "
                          f"offer={int(bool((made or NOTHING)['offer']))} language={lang}", flush=True)
                finally:
                    with _lock:
                        _making.discard(user)

        (run or (lambda job: threading.Thread(target=job, daemon=True).start()))(make)
    return {**shown, "own_shop": own, "making": making}


def _gone(db: str, user: str, since: float) -> bool:
    try:
        with closing(_connect(db)) as conn:
            return conn.execute("SELECT 1 FROM account_deletions WHERE user_id = ? AND deleted_at >= ?", (user, since - 1)).fetchone() is not None
    except sqlite3.Error:
        return False


def _save(db: str, user: str, lang: str, shape: str, talk: str, made: dict[str, Any] | None, now: float, day: str, why: str) -> None:
    with closing(_connect(db)) as conn:
        row = conn.execute("SELECT day, talks, runs FROM home_lines WHERE user_id = ? AND lang = ?", (user, lang)).fetchone()
        talks, runs = (row["talks"], row["runs"]) if row is not None and row["day"] == day else (0, 0)
        if made is None:  # asked again after an hour; the old lines stay
            conn.execute("INSERT INTO home_lines(user_id, lang, shape, talk, lines_json, made_at, tried_at, day, talks, runs) VALUES(?,?,?,?,?,?,?,?,?,?) "
                         "ON CONFLICT(user_id, lang) DO UPDATE SET tried_at = excluded.tried_at, day = excluded.day, talks = excluded.talks, runs = excluded.runs",
                         (user, lang, "", "", json.dumps({}), 0, now, day, talks, runs + 1))
        else:
            conn.execute("INSERT OR REPLACE INTO home_lines(user_id, lang, shape, talk, lines_json, made_at, tried_at, day, talks, runs) VALUES(?,?,?,?,?,?,?,?,?,?)",
                         (user, lang, shape, talk, json.dumps(made, ensure_ascii=False), now, now, day, talks + (why == "talk"), runs + 1))
        conn.commit()
