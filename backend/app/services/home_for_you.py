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

from app.services import auto_language, memory_facts, profile_memory, read_script, romanized_language

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))
LINES = 4
LONGEST, MOST_WORDS, OFFER_LONGEST = 44, 8, 110
AGAIN_AFTER = 6 * 3600   # only the talk changed
TALK_A_DAY, ALL_A_DAY = 2, 8
AFTER_A_MISS = 3600
OPEN_NEED = 14 * 24 * 3600
NOTHING: dict[str, Any] = {"me": [], "shop": [], "offer": None}
_making: set[str] = set()
_lock = threading.Lock()

_PROMPT = """ASKODOX is a chat app in India: a person buys, finds and asks anything there ("Me") and runs their own shop or business there ("My Business").
Below is what it knows about ONE person. Write what stands ready for them on the first page of the app, where other people can see it.
Return ONLY JSON: {{"leave_out": ["..."], "me": [4 lines], "shop": [4 lines], "offer": {{"words": "...", "say": "..."}} or null}}

leave_out comes FIRST: copy every line of what is known that must stay between them and ASKODOX: an illness or diet of anybody at home, a medicine, pregnancy, debts, loans, pay,
religion, politics, a quarrel, the police, anything sad or shameful. Nothing of it may be seen in the lines or the offer, not even in other words. Nothing like that = [].

A line = what THE PERSON would say to ASKODOX (a tap says it for them): a request or a question in their own voice. SHORT: 2 to 5 words, never more than 38 letters, no full stop.
- me = their own life and home, never a matter of their shop; the newest matter first. Only what makes sense now: nothing was bought, ordered or booked unless it says so. What is [completed] is over: then what comes
  after it. Somebody who wants a JOB: jobs of that kind near them, a resume, the interview. Somebody who wants WORKERS is not looking for a job. Somebody who studies: that subject.
- shop = today's work in THEIR kind of business, in the words of that trade (a tailor's, a hotel's, a clinic's day are not the same). "not the owner" = only the day's work, never
  sales totals, pay or offers. No business = how they could begin, close to what they do: put their shop on ASKODOX, find customers for their skill, a small business that suits them.
- In each list three lines fit what is known; one is something useful ASKODOX does that they have not used yet, close to their life. All lines different.
- offer = ASKODOX's one friendly question about the ONE thing they were looking for lately and have not got yet, at most 80 letters; its YES must mean "go on and show me"
  (like "You were looking at scooters. Shall I show a few?"). "say" = the whole request in their voice, which names the thing again and never begins with "yes" (like "Show me a few
  scooters"). Nothing like that = null.
ASKODOX does: find, compare and order things; shops and services near them; jobs and workers; a ride or a parcel; reminders of bills to pay; what they spent
(from payment messages); what to cook; explain, teach, write, make a poster or a picture; for a business: bills, dues, stock, today's sales, orders, tables,
bookings, workers' attendance, offers, the shop's link, item photos, GST. Nothing else.
Never a person's name, a phone number, a price or a number that is not below.

WHAT IS KNOWN
{known}

Write every line and the offer in {language}, in {letters}, also where the lines above are in other letters; easy everyday words, the English words everybody uses stay.
"""
_YES = re.compile(r"^(?:అవును|ఆ|హా|हाँ|हां|yes|avunu|haan?)[\s,!.]+", re.IGNORECASE)
# The AI says what is private (leave_out); this only catches the plainest words it let through.
_PRIVATE = re.compile(r"షుగర్|బీపీ|క్యాన్సర్|గర్భ|వ్యాధి|జ్వరం|రోగ|మతం|కులం|ఆత్మహత్య|అప్పు|शुगर|बीपी|कैंसर|गर्भ|बीमार|रोग|जाति|धर्म|कर्ज|उधार"
                      r"|\b(?:fever|patient|pain|sugar|bp|appu\w*|karz\w*|loans?|jwaram|bukhar)\b", re.IGNORECASE)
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


def shop_lines(shops: Iterable[dict[str, Any]]) -> list[str]:
    out = []
    for shop in list(shops)[:4]:
        kinds = ", ".join(str(n.get("en") or "") for n in ((shop.get("kit") or {}).get("names") or [])[:3]) or str(shop.get("template") or "")
        out.append(f"{'owns' if shop.get('role') == 'owner' else 'works in (not the owner)'}: {shop.get('name')} [{kinds}]")
    return out


def owns_shop(shops: Iterable[dict[str, Any]]) -> bool:
    return any(s.get("role") == "owner" for s in shops)


def _open_need(db: str, user: str, now: float) -> bool:
    """Something they looked for lately and did not say is done: only then is there an offer."""
    if not profile_memory.enabled(db, user):
        return False
    return any(i["status"] in ("active", "updated") and i["kind"] == "need" and now - float(i["updated_at"] or 0) < OPEN_NEED
               for i in profile_memory.items(db, user)[:20])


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
    conn.execute("CREATE TABLE IF NOT EXISTS home_lines (user_id TEXT PRIMARY KEY, shape TEXT NOT NULL, talk TEXT NOT NULL, lines_json TEXT NOT NULL, "
                 "made_at REAL NOT NULL, tried_at REAL NOT NULL, day TEXT NOT NULL, talks INTEGER NOT NULL DEFAULT 0, runs INTEGER NOT NULL DEFAULT 0)")
    return conn


def forget(db: str, user: str) -> None:
    """They deleted something ASKODOX remembered: lines made from it go too."""
    with closing(_connect(db)) as conn:
        conn.execute("DELETE FROM home_lines WHERE user_id = ?", (user,))
        conn.commit()


def _key(*parts: Any) -> str:
    return hashlib.sha256(json.dumps(parts, ensure_ascii=False, sort_keys=True, default=str).encode()).hexdigest()[:24]


def _due(row: sqlite3.Row | None, shape: str, talk: str, now: float, day: str) -> str:
    """'shape' (another shop, another kind of work, another language: at once), 'talk' (a few times a day at most) or ''."""
    if row is None:
        return "shape"
    today = row["day"] == day
    if (today and row["runs"] >= ALL_A_DAY) or (row["tried_at"] > row["made_at"] and now - row["tried_at"] < AFTER_A_MISS):
        return ""
    if row["shape"] != shape:
        return "shape"
    if row["talk"] != talk and now - row["made_at"] >= AGAIN_AFTER and not (today and row["talks"] >= TALK_A_DAY):
        return "talk"
    return ""


# ------------------------------------------------------------------------------------------------------------- what comes back
def _fine(text: Any, known: str, native: bool, language: str, *, longest: int, words: int, shop: bool = False) -> str:
    line = " ".join(str(text or "").split()).strip(" .।\"'-")
    plain = re.sub(r"salar\w+|income", "", line, flags=re.IGNORECASE) if shop else line  # paying the workers is a shop's work
    if not 2 < len(line) <= longest or len(line.split()) > words or _ODD.search(line) or _PRIVATE.search(line) or memory_facts._blocked(plain):
        return ""
    if any(n not in known for n in re.findall(r"\d{2,}", line)):
        return ""
    script = romanized_language.script_language(line)
    return line if language == "en" and not script or language != "en" and bool(script) == native else ""


def prompt(known: str, language: str, script: str) -> str:
    return _PROMPT.format(language=auto_language.NAMES.get(language, "English"), letters=script, known=known)


def letters_of(language: str, letters: str) -> str:
    """How the prompt names the letters; two words of the script itself say it best."""
    name = auto_language.NAMES.get(language, "Telugu")
    own = {"te": "తెలుగు", "hi": "देवनागरी", "ta": "தமிழ்", "kn": "ಕನ್ನಡ", "ml": "മലയാളം", "bn": "বাংলা", "mr": "देवनागरी", "gu": "ગુજરાતી", "pa": "ਗੁਰਮੁਖੀ", "or": "ଓଡ଼ିଆ"}.get(language)
    return "plain words" if language == "en" else (f"{name} letters" + (f" ({own})" if own else "")) if letters == "native" else "English letters (as people type it on a phone)"


def _content(text: str) -> set[str]:
    """The beginnings of its longer words: "fridge" and "fridges" are one thing, in every script."""
    return {w[:5] for w in auto_language.words_of(text.replace("\u200c", "")) if len(w) >= 4}


def clean(raw: str, known: str, language: str, letters: str, offer: bool) -> dict[str, Any] | None:
    """The AI's lines that may stand on a screen; None = nothing usable."""
    found = re.search(r"\{.*\}", str(raw or ""), re.DOTALL)
    try:
        data = json.loads(found.group(0)) if found else None
    except ValueError:
        data = None
    if not isinstance(data, dict):
        return None
    native, out = letters == "native", {"me": [], "shop": [], "offer": None}
    # What the AI itself called private: no line may share a word with it (the words of the other lines are free).
    secret = [str(x) for x in data.get("leave_out") or []] if isinstance(data.get("leave_out"), list) else []
    free = {w for line in known.splitlines() if not any(line.strip() in x or x in line for x in secret if x.strip()) for w in _content(line)}
    hidden = {w for x in secret for w in _content(x)} - free
    for side in ("me", "shop"):
        rows = data.get(side) if isinstance(data.get(side), list) else []
        for row in rows:
            line = _fine(row, known, native, language, longest=LONGEST, words=MOST_WORDS, shop=side == "shop")
            if line and not hidden & _content(line) and line.casefold() not in {x.casefold() for x in out[side]}:
                out[side].append(line)
        out[side] = out[side][:LINES] if len(out[side]) >= 2 else []
    asked = data.get("offer") if offer and isinstance(data.get("offer"), dict) else {}
    words, say = (_fine(asked.get(k), known, native, language, longest=n, words=w) for k, n, w in (("words", OFFER_LONGEST, 20), ("say", 60, 10)))
    say = _YES.sub("", say)
    say = say[:1].upper() + say[1:] if language == "en" else say
    if words and _content(say) & _content(words) and not hidden & (_content(words) | _content(say)):
        out["offer"] = {"id": _key(words)[:10], "words": words, "say": say}
    return out if out["me"] or out["shop"] or out["offer"] else None


def lines_for(db: str, user: str, phone: str, shops: list[dict[str, Any]], ask: Callable[[str], str] | None, *,
              now: float | None = None, run: Callable[[Callable[[], None]], None] | None = None) -> dict[str, Any]:
    """What stands on this person's Home now; made again beside it (``run``) when their life changed. Never waits for the AI."""
    now = now or time.time()
    day = datetime.fromtimestamp(now, IST).strftime("%Y-%m-%d")
    past, mine = told(db, user), shop_lines(shops)
    own = owns_shop(shops)
    if not past and not mine:
        forget(db, user)
        return {**NOTHING, "own_shop": own, "making": False}
    language, letters = language_of(db, user, phone)
    roles = sorted({line.split(" -- ")[0] for line in past if " -- " in line and not line.startswith("About")})
    shape, talk = _key(mine, roles, language, letters), _key(past)
    with closing(_connect(db)) as conn:
        row = conn.execute("SELECT * FROM home_lines WHERE user_id = ?", (user,)).fetchone()
    why = _due(row, shape, talk, now, day) if ask else ""
    kept = json.loads(row["lines_json"]) if row else {}
    shown = {**NOTHING, **kept}
    if shown["offer"] and not _open_need(db, user, now):
        shown["offer"] = None  # it was found, or it is long ago
    with _lock:
        start = bool(why) and user not in _making
        making = bool(why)
        if start:
            _making.add(user)
    if start:
        known = "\n".join([*mine, *(["no shop or business on ASKODOX"] if not mine else []), *past])[:3000]

        def make() -> None:
            try:
                script = letters_of(language, letters)
                made, offer = None, _open_need(db, user, now)
                for _ in range(2):  # once more when it wrote in other letters or no JSON
                    raw = ask(prompt(known, language, script)) if ask else ""
                    made = clean(raw, known, language, letters, offer)
                    if made or not raw:
                        break
                _save(db, user, shape, talk, made, now, day, why)
                print(f"ASKODOX HOME LINES: why={why} ok={int(made is not None)} me={len((made or NOTHING)['me'])} shop={len((made or NOTHING)['shop'])} "
                      f"offer={int(bool((made or NOTHING)['offer']))} language={language} {letters}", flush=True)
            except Exception:  # noqa: BLE001 -- the page keeps what it has
                logger.exception("home_for_you: not made")
                _save(db, user, shape, talk, None, now, day, why)
            finally:
                with _lock:
                    _making.discard(user)

        (run or (lambda job: threading.Thread(target=job, daemon=True).start()))(make)
    return {**shown, "own_shop": own, "making": making}


def _save(db: str, user: str, shape: str, talk: str, made: dict[str, Any] | None, now: float, day: str, why: str) -> None:
    with closing(_connect(db)) as conn:
        row = conn.execute("SELECT * FROM home_lines WHERE user_id = ?", (user,)).fetchone()
        today = row is not None and row["day"] == day
        talks, runs = (row["talks"], row["runs"]) if today else (0, 0)
        if made is None:  # asked again after an hour; the old lines stay
            conn.execute("INSERT INTO home_lines(user_id, shape, talk, lines_json, made_at, tried_at, day, talks, runs) VALUES(?,?,?,?,?,?,?,?,?) "
                         "ON CONFLICT(user_id) DO UPDATE SET tried_at = excluded.tried_at, day = excluded.day, talks = excluded.talks, runs = excluded.runs",
                         (user, "", "", json.dumps({}), 0, now, day, talks, runs + 1))
        else:
            conn.execute("INSERT OR REPLACE INTO home_lines(user_id, shape, talk, lines_json, made_at, tried_at, day, talks, runs) VALUES(?,?,?,?,?,?,?,?,?)",
                         (user, shape, talk, json.dumps(made, ensure_ascii=False), now, now, day, talks + (why == "talk"), runs + 1))
        conn.commit()
