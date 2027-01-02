"""I HAVE PREPARED THIS FOR YOU (owner 2027-01-02, docs/designs/prepared-for-you/): when a talk is finished and there is something ASKODOX can keep for
this very person, the answer ends with one line that offers it. The planner of every answer notices it (``keep`` = "later"); ``keep_talk.prepare``
then makes it ready beside the answer and writes the line. Here are only the stops and the memory of what was offered."""
from __future__ import annotations

import re
import sqlite3
from contextlib import closing
from datetime import date, datetime, timedelta
from typing import Any, Iterable, Optional

from app.services.due_reminders import IST

CAPABILITY = "prepared"  # put in by the route only, for signed-in people: the brain leaves these things to the offer
ON_PHONE = "keep_on_phone"  # sent by apps that put a warranty into the phone's own shelf, where that page is open for this person
HOME_LIST = "home_list"  # the page of the home's list is open for this person
KINDS = ("reminder", "to_pay", "warranty", "list")  # a new thing to keep = a name here + its tool in keep_talk
A_DAY, SAME_AGAIN, AFTER_NO, QUIET = 2, 90, 30, 30  # offers a day; days until the same one, until a refused kind, and after three without a yes
CHIPS = {"te": ("చూపించు", "వద్దు"), "hi": ("दिखाओ", "अभी नहीं")}
SCHEMA = ("CREATE TABLE IF NOT EXISTS prepared_offers (id INTEGER PRIMARY KEY AUTOINCREMENT, user_id TEXT NOT NULL, kind TEXT NOT NULL, about TEXT NOT NULL,"
          " day TEXT NOT NULL, answer TEXT NOT NULL DEFAULT '')",
          "CREATE INDEX IF NOT EXISTS idx_prepared_user ON prepared_offers(user_id, day)")


def may(kind: str, caps: Any) -> bool:
    """A warranty only where the app can keep it; the home's list where its page is open, not while they stand in their shop."""
    return not (kind == "warranty" and ON_PHONE not in caps or kind == "list" and (HOME_LIST not in caps or "seller_mode" in caps))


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

    def resting(self, user: str, today: date) -> str:
        """"" = something may be offered now; asked before anything is made ready."""
        rows = self.rows(user)
        if sum(r["day"] == today.isoformat() for r in rows) >= A_DAY:
            return "today"
        if len(rows) >= 3 and all(r["answer"] != "yes" for r in rows[:3]) and (today - date.fromisoformat(rows[0]["day"])).days < QUIET:
            return "quiet"
        return ""

    def why_not(self, user: str, kind: str, about: str, today: date, kept: Iterable[str] = ()) -> str:
        """"" = this one may be offered. ``kept`` = the names of what is kept for them already."""
        rows = self.rows(user)
        age = [(today - date.fromisoformat(r["day"])).days for r in rows]
        if resting := self.resting(user, today):
            return resting
        if any(_same(name, about) for name in kept):
            return "kept"
        if any(r["kind"] == kind and a < SAME_AGAIN and _same(r["about"], about) for r, a in zip(rows, age)):
            return "same"
        if any(r["kind"] == kind and r["answer"] == "no" and a < AFTER_NO for r, a in zip(rows, age)):
            return "refused"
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


def known(kept: Iterable[dict[str, Any]], offers: Iterable[dict[str, Any]], today: date) -> tuple[str, str]:
    """For the one who makes an offer ready: (what is kept already, what was offered lately)."""
    from app.services import keep_talk

    lines = [keep_talk.in_short(r) for r in kept][:12]
    said = [f"{o['about']} ({'they said no' if o['answer'] == 'no' else 'offered'})" for o in offers if (today - date.fromisoformat(o["day"])).days < SAME_AGAIN][:6]
    return "; ".join(lines), "; ".join(said)


def today(now: datetime) -> date:
    return now.astimezone(IST).date()
