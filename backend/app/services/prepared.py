"""I HAVE PREPARED THIS FOR YOU (owner 2027-01-02, docs/designs/prepared-for-you/): when a talk is finished and there is something ASKODOX can keep for
this very person, the answer ends with one line that offers it. The AI chooses whether, what and the words; here are only the stops and the
memory of what was offered. What follows the offer is ``keep_talk`` (a reminder, a warranty, a buying list) or ``to_pay_talk``."""
from __future__ import annotations

import re
import sqlite3
from contextlib import closing
from datetime import date, datetime, timedelta
from typing import Any, Iterable, Optional

from app.services.due_reminders import IST

CAPABILITY = "prepared"  # put in by the route only, for signed-in people
ON_PHONE = "keep_on_phone"  # sent by apps that put a warranty into the phone's own shelf, where that page is open for this person
HOME_LIST = "home_list"  # the page of the home's list is open for this person
# What can be kept: (kind, what it is). A new thing to keep = a row here + its tool in keep_talk.
KINDS = (
    ("reminder", "to be told at a time: tablets, a visit to the doctor, an exam, a vehicle's service, a birthday, anything that is NOT paying"),
    ("to_pay", "money THEY have to pay on a day: EMI, rent, fee, a bill"),
    ("warranty", "a thing they bought that has a guarantee"),
    ("list", "things to buy for the home"),
)
A_DAY, SAME_AGAIN, AFTER_NO, QUIET = 2, 90, 30, 30  # offers a day; days until the same one, until a refused kind, and after three without a yes
CHIPS = {"te": ("చూపించు", "వద్దు"), "hi": ("दिखाओ", "अभी नहीं")}
SCHEMA = ("CREATE TABLE IF NOT EXISTS prepared_offers (id INTEGER PRIMARY KEY AUTOINCREMENT, user_id TEXT NOT NULL, kind TEXT NOT NULL, about TEXT NOT NULL,"
          " day TEXT NOT NULL, answer TEXT NOT NULL DEFAULT '')",
          "CREATE INDEX IF NOT EXISTS idx_prepared_user ON prepared_offers(user_id, day)")


def _may(kind: str, caps: tuple[str, ...]) -> bool:
    """A warranty only where the app can keep it; the home's list where its page is open, not while they stand in their shop."""
    return not (kind == "warranty" and ON_PHONE not in caps or kind == "list" and (HOME_LIST not in caps or "seller_mode" in caps))


def prompt_block(capabilities: Any) -> str:
    """Routing prompt (cached part): the AI says what is worth keeping for this person."""
    caps = tuple(capabilities or ())
    if CAPABILITY not in caps:
        return ""
    kinds = "; ".join(f"{k} = {about}" for k, about in KINDS if _may(k, caps))
    return ("- prepared: {kind, about, line, asked}, or null (most answers). Something ASKODOX keeps for THIS person, so that they need not remember it. kind: " + kinds + ". about: two to four "
            "words naming it, in their language.\n"
            "  asked = true: they want such a thing kept now ('remind me daily at 6', 'గుర్తు చెయ్యి', 'add milk to the home list', 'keep the fridge's warranty'), or they ask about, change or stop one that "
            "ASKODOX keeps ('which reminders are there', 'stop the tablets one'). Then reply = \"\", no app_action. This wins over skill_make: skill_make stays only for a job that must look something up, "
            "watch for something or work something out. What they have to PAY and ask to keep is to_pay, with prepared null.\n"
            "  asked = false: they did not ask, but their matter is finished with this answer, and one of these would truly help THEM later, with a time, a day, a thing or a list they told in this talk "
            "('father takes tablets at 8 and 8, he keeps forgetting', 'bought a fridge today, 2 years guarantee', 'EMI goes on the 5th', 'exam on the 20th'). Then `reply` is your full answer "
            "as always, says nothing about keeping or reminding, and ends WITHOUT a question; line = ONE short sentence in their language and letters: you have it ready for them, what it is "
            "with the times or days they said, and will they look at it once. Nothing is kept yet: never say it is saved or set.\n"
            "  null when: you still need something from them, they look for something to buy or to go to, it is in what ASKODOX keeps or offered already, nothing of theirs comes again "
            "later, it is about their shop's own work, or the talk is sad, angry, urgent or about danger to somebody. Never an advert.\n")


def clean(raw: Any, capabilities: Any) -> Optional[dict[str, Any]]:
    """The AI's field -> {kind, about, line, asked}, or None."""
    caps = tuple(capabilities or ())
    if CAPABILITY not in caps or not isinstance(raw, dict):
        return None
    kind = str(raw.get("kind") or "").strip().lower()
    if kind not in [k for k, _ in KINDS] or not _may(kind, caps):
        return None
    asked = str(raw.get("asked")).strip().lower() == "true"
    about, line = (" ".join(str(raw.get(k) or "").split()) for k in ("about", "line"))
    line = re.sub(r"[*_#`]+|\[[^\]]*\]", "", line).strip()
    if not asked and not (about and 12 <= len(line) <= 300 and "http" not in line):
        return None
    return {"kind": kind, "about": about[:60], "line": line, "asked": asked}


# For the writer of a long answer, when something will be offered under it.
NO_QUESTION = "\nEnd this answer without a question, and say nothing about reminders: ASKODOX adds that itself.\n"


def asks(reply: str) -> bool:
    """The answer waits for something of theirs (its last sentence is a question): nothing is offered on top of it."""
    last = re.sub(r"[\s*_\"'”)\]]+$", "", str(reply or "").split("[[more]]", 1)[0])
    return last.endswith(("?", "？", "؟"))


def chips(language: str) -> tuple[str, str]:
    """(show it, not now) in their language."""
    from app.services import app_words

    lang = str(language or "")[:2].lower()
    words = app_words.checked(lang) if lang not in CHIPS and lang != "en" else {}
    return CHIPS.get(lang) or (words.get("Show me", "Show me"), words.get("Not now", "Not now"))


def joined(reply: str, line: str) -> str:
    """The answer with its offer, before the details so that it is seen and spoken."""
    head, more, tail = str(reply or "").partition("[[more]]")
    return head.rstrip() + "\n\n" + line + (("\n" + more + tail) if more else "")


class Offers:
    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        with closing(self._connect()) as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=30)
        conn.row_factory = sqlite3.Row
        return conn

    def rows(self, user: str) -> list[dict[str, Any]]:
        """Newest first."""
        from app.database.reader import read_conn
        from app.services import field_crypt

        return [{"id": i, "kind": kind, "about": str(field_crypt.open_(about) or ""), "day": day, "answer": answer} for i, kind, about, day, answer in read_conn(self.db_path).execute(
            "SELECT id, kind, about, day, answer FROM prepared_offers WHERE user_id = ? ORDER BY id DESC LIMIT 40", (user,))]

    def why_not(self, user: str, kind: str, about: str, today: date) -> str:
        """"" = it may be offered."""
        rows = self.rows(user)
        age = [(today - date.fromisoformat(r["day"])).days for r in rows]
        if sum(a == 0 for a in age) >= A_DAY:
            return "today"
        if any(r["kind"] == kind and a < SAME_AGAIN and _same(r["about"], about) for r, a in zip(rows, age)):
            return "same"
        if any(r["kind"] == kind and r["answer"] == "no" and a < AFTER_NO for r, a in zip(rows, age)):
            return "refused"
        if len(rows) >= 3 and all(r["answer"] != "yes" for r in rows[:3]) and age[0] < QUIET:
            return "quiet"
        return ""

    def offered(self, user: str, kind: str, about: str, today: date) -> int:
        from app.services import field_crypt

        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM prepared_offers WHERE day < ?", ((today - timedelta(days=SAME_AGAIN)).isoformat(),))
            row = conn.execute("INSERT INTO prepared_offers(user_id, kind, about, day) VALUES(?,?,?,?)", (user, kind, field_crypt.seal(about), today.isoformat())).lastrowid
            conn.commit()
        return int(row or 0)

    def answer(self, user: str, row: int, said: str) -> None:
        """yes = they looked, or kept it; no = they did not want it."""
        with closing(self._connect()) as conn:
            conn.execute("UPDATE prepared_offers SET answer = ? WHERE id = ? AND user_id = ?", (said, int(row or 0), user))
            conn.commit()


def _same(a: str, b: str) -> bool:
    one, two = ({w.casefold()[:5] for w in re.findall(r"\w+", x)} for x in (a, b))
    return bool(one and two) and len(one & two) * 2 >= min(len(one), len(two))


def known(kept: Iterable[dict[str, Any]], offers: Iterable[dict[str, Any]], today: date) -> list[str]:
    """For the brain, beside what it remembers of the person: what is kept already, and what was offered."""
    from app.services import keep_talk

    lines = [keep_talk.in_short(r) for r in kept][:8]
    said = [f"{o['about']} ({'they said no' if o['answer'] == 'no' else 'offered'})" for o in offers if (today - date.fromisoformat(o["day"])).days < SAME_AGAIN][:6]
    return ([f"ASKODOX keeps for them already: {'; '.join(lines)}"] if lines else []) + ([f"ASKODOX offered to keep for them before, never again: {'; '.join(said)}"] if said else [])


def today(now: datetime) -> date:
    return now.astimezone(IST).date()
