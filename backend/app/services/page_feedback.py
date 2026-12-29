"""Page feedback + tester groups (owner 2026-12-09; design ``docs/designs/page-feedback/design_draft.md`` section 10).

* After a person finishes a page's main job, the app asks once "ఈ పేజీ మీకు అర్థమైందా?" (yes / no / stop) and, after
  "no", takes advice by voice (sent as TEXT: the audio is never kept), photo or a short video.
* One row per advice, kept apart from the name-less feature inbox. Staff never get a user id: only page, group, build,
  language, time, the words and the last 4 digits of the number.
* Tester group lives on the tester list (``test_testers.tester_group``), matched by PHONE only and set by staff or a CSV
  of the sign-up form -- never from the app body.
* Media 90 days, words 1 year (``purge``), everything goes with the account (``erase``).
"""
from __future__ import annotations

import csv
import io
import re
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.database.columns import add_column
from app.services.account_identity import phone_key
from app.services.pii_mask import mask_sensitive

GROUPS = ("shop_owner", "delivery", "shop_staff", "buyer", "tech", "low_tech")
STATUSES = ("new", "seen", "doing", "done")
MEDIA_KINDS = {"photo": ("image/jpeg", "image/png", "image/webp"), "video": ("video/mp4", "video/3gpp", "video/webm")}
PHOTO_MAX_BYTES = 700 * 1024
VIDEO_MAX_BYTES = 8 * 1024 * 1024
MEDIA_PER_ITEM = 3
MEDIA_PER_DAY = 6
# Owner / staff test rows ("Claude కి చూపించు"): screen picture + up to 3 gallery screenshots, many tests a day.
CLAUDE_TEST_MEDIA_PER_ITEM = 4
CLAUDE_TEST_MEDIA_PER_DAY = 80
ITEMS_PER_DAY = 30
CLAUDE_TEST = "claude_test"  # owner + staff test button rows (read by Claude through the staff reader)
MEDIA_KEEP_DAYS = 90
TEXT_KEEP_DAYS = 365
_PATH = re.compile(r"^/[A-Za-z0-9_:/\-]{0,119}$")
_URL = re.compile(r"https?://\S+|www\.\S+", re.I)
_LONG_NUMBER = re.compile(r"\d[\d\s-]{8,}\d")
DONE_TEXT = {
    "te": ("మీరు చెప్పింది మార్చాం", "మీ సలహాతో ఆ పేజీని మార్చాం. చూడండి."),
    "en": ("We changed what you told us", "That page was changed with your advice. Have a look."),
    "hi": ("आपने जो कहा, हमने बदल दिया", "आपकी सलाह से वह पेज बदल दिया गया। देखिए।"),
}
_GROUP_WORDS = {
    "shop_owner": ("shop", "owner", "kirana", "hotel", "chicken", "mobile", "clothes", "business", "షాప్", "యజమాని", "దుకాణం"),
    "delivery": ("delivery", "auto", "bike", "driver", "rider", "డెలివరీ", "ఆటో"),
    "shop_staff": ("staff", "worker", "cashier", "salesman", "సిబ్బంది", "పనివాళ్ళు"),
    "buyer": ("buyer", "housewife", "employee", "customer", "గృహిణి", "ఉద్యోగి"),
    "tech": ("tech", "student", "it", "software", "developer", "విద్యార్థి"),
    "low_tech": ("elder", "low", "old", "పెద్ద", "తక్కువ"),
}


class FeedbackError(Exception):
    def __init__(self, code: str, status: int = 400) -> None:
        super().__init__(code)
        self.code, self.status = code, status


def _now() -> datetime:
    return datetime.now(timezone.utc)


def clean_text(value: Any, limit: int = 1200) -> str:
    """The person's words without links, long numbers or private details (names of others stay as said)."""
    text = mask_sensitive(str(value or ""))
    text = _URL.sub("", text)
    text = _LONG_NUMBER.sub("", text)
    return re.sub(r"\s+", " ", text).strip()[:limit]


def page_ok(path: str) -> bool:
    """A router PATTERN (/pos/:id/sale), never a real id."""
    return bool(_PATH.match(path or "")) and not re.search(r"/\d{3,}|[a-f0-9]{16,}", path)


def group_of_words(text: str) -> str:
    """The form's free "what work do you do" answer -> a group ('' when unclear; staff fix it)."""
    raw = (text or "").strip().lower()
    if raw in GROUPS:
        return raw
    for group, words in _GROUP_WORDS.items():
        if any(re.search(rf"(^|\W){re.escape(w)}($|\W)", raw) for w in words):
            return group
    return ""


def last4(user: str) -> str:
    digits = phone_key(user)
    return digits[-4:] if len(digits) >= 4 else ""


class PageFeedback:
    def __init__(self, db_path: str, *, notify: Optional[Callable[[str, str, str, str, str], None]] = None,
                 clock: Callable[[], datetime] = _now) -> None:
        self.db_path = db_path
        self.notify = notify  # (user, title, body, route, event_key)
        self.clock = clock
        with closing(self._connect()):
            pass

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path)
        conn.row_factory = sqlite3.Row
        conn.execute("""CREATE TABLE IF NOT EXISTS page_feedback (
            id INTEGER PRIMARY KEY AUTOINCREMENT, user_id TEXT NOT NULL, kind TEXT NOT NULL DEFAULT 'page',
            page TEXT NOT NULL, understood INTEGER, text TEXT NOT NULL DEFAULT '', lang TEXT NOT NULL DEFAULT '',
            build TEXT NOT NULL DEFAULT '', tester_group TEXT NOT NULL DEFAULT '', status TEXT NOT NULL DEFAULT 'new',
            told_at TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)""")
        conn.execute("CREATE INDEX IF NOT EXISTS idx_page_feedback_page ON page_feedback(page, tester_group)")
        conn.execute("CREATE INDEX IF NOT EXISTS idx_page_feedback_user ON page_feedback(user_id)")
        conn.execute("""CREATE TABLE IF NOT EXISTS page_feedback_media (
            id INTEGER PRIMARY KEY AUTOINCREMENT, feedback_id INTEGER NOT NULL, kind TEXT NOT NULL, mime TEXT NOT NULL,
            data BLOB NOT NULL, bytes INTEGER NOT NULL, created_at TEXT NOT NULL)""")
        conn.execute("CREATE INDEX IF NOT EXISTS idx_page_feedback_media_item ON page_feedback_media(feedback_id)")
        conn.execute("""CREATE TABLE IF NOT EXISTS page_feedback_seen (
            user_id TEXT NOT NULL, page TEXT NOT NULL, never INTEGER NOT NULL DEFAULT 0, at TEXT NOT NULL,
            PRIMARY KEY (user_id, page))""")
        conn.execute("CREATE TABLE IF NOT EXISTS test_testers (phone_key TEXT PRIMARY KEY, name TEXT NOT NULL "
                     "DEFAULT '', level TEXT NOT NULL DEFAULT '', added_by TEXT NOT NULL DEFAULT '', added_at TEXT NOT NULL)")
        cols = {r[1] for r in conn.execute("PRAGMA table_info(test_testers)").fetchall()}
        if "tester_group" not in cols:
            add_column(conn, "ALTER TABLE test_testers ADD COLUMN tester_group TEXT NOT NULL DEFAULT ''")
        conn.commit()
        return conn

    # ------------------------------------------------------------- the person --
    def group_for(self, user: str) -> str:
        key = phone_key(user)
        if not key:
            return ""
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT tester_group FROM test_testers WHERE phone_key=?", (key,)).fetchone()
        return (row["tester_group"] if row else "") or ""

    def seen(self, user: str) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT page, never FROM page_feedback_seen WHERE user_id=?", (user,)).fetchall()
        return {"pages": [r["page"] for r in rows], "never": [r["page"] for r in rows if r["never"]],
                "tester_group": self.group_for(user)}

    def mark_seen(self, user: str, page: str, *, never: bool = False) -> Dict[str, Any]:
        if not page_ok(page):
            raise FeedbackError("bad_page")
        with closing(self._connect()) as conn:
            conn.execute("INSERT INTO page_feedback_seen(user_id, page, never, at) VALUES(?,?,?,?) "
                         "ON CONFLICT(user_id, page) DO UPDATE SET never=MAX(never, excluded.never), at=excluded.at",
                         (user, page, 1 if never else 0, self.clock().isoformat()))
            conn.commit()
        return {"ok": True}

    def submit(self, user: str, *, page: str, understood: Optional[bool], text: str = "", lang: str = "",
               build: str = "", kind: str = "page", consent: bool = False) -> Dict[str, Any]:
        if not consent:
            raise FeedbackError("consent_needed")
        if not page_ok(page):
            raise FeedbackError("bad_page")
        if kind not in ("page", "interview_note", "page_wish", CLAUDE_TEST):
            raise FeedbackError("bad_kind")
        # Owner 2026-12-09: the floating "Claude కి చూపించు" button sends the screen, the spoken words and the app's
        # last pages / errors in one row for Claude to read and fix; longer text, never marks the page as asked.
        words = clean_text(text, 3000 if kind == CLAUDE_TEST else 1200)
        if understood is None and not words:
            raise FeedbackError("empty")
        now = self.clock()
        day = now.strftime("%Y-%m-%d")
        group = self.group_for(user)
        with closing(self._connect()) as conn:
            count = conn.execute("SELECT COUNT(*) FROM page_feedback WHERE user_id=? AND substr(created_at,1,10)=?",
                                 (user, day)).fetchone()[0]
            if count >= ITEMS_PER_DAY:
                raise FeedbackError("too_many", 429)
            cur = conn.execute(
                "INSERT INTO page_feedback(user_id, kind, page, understood, text, lang, build, tester_group, status, "
                "created_at, updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                (user, kind, page, None if understood is None else int(bool(understood)), words,
                 re.sub(r"[^a-z-]", "", (lang or "").lower())[:8], re.sub(r"[^0-9A-Za-z.+-]", "", build or "")[:20],
                 group, "new", now.isoformat(), now.isoformat()))
            if kind != CLAUDE_TEST:
                conn.execute("INSERT INTO page_feedback_seen(user_id, page, never, at) VALUES(?,?,0,?) "
                             "ON CONFLICT(user_id, page) DO UPDATE SET at=excluded.at", (user, page, now.isoformat()))
            conn.commit()
        return {"id": cur.lastrowid, "tester_group": group}

    def add_media(self, user: str, feedback_id: int, *, kind: str, mime: str, data: bytes) -> Dict[str, Any]:
        mime = (mime or "").split(";")[0].strip().lower()
        if kind not in MEDIA_KINDS or mime not in MEDIA_KINDS[kind]:
            raise FeedbackError("bad_media")
        limit = PHOTO_MAX_BYTES if kind == "photo" else VIDEO_MAX_BYTES
        if not data or len(data) > limit:
            raise FeedbackError("too_big", 413)
        now = self.clock()
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT user_id, kind FROM page_feedback WHERE id=?", (feedback_id,)).fetchone()
            if row is None or row["user_id"] != user:
                raise FeedbackError("not_found", 404)
            on_item = conn.execute("SELECT COUNT(*) FROM page_feedback_media WHERE feedback_id=?",
                                   (feedback_id,)).fetchone()[0]
            test = row["kind"] == CLAUDE_TEST
            # Test rows and ordinary rows each have their own day count (a day of testing never blocks advice photos).
            today = conn.execute(
                "SELECT COUNT(*) FROM page_feedback_media m JOIN page_feedback f ON f.id=m.feedback_id "
                "WHERE f.user_id=? AND substr(m.created_at,1,10)=? AND (f.kind=?) = ?",
                (user, now.strftime("%Y-%m-%d"), CLAUDE_TEST, 1 if test else 0)).fetchone()[0]
            per_item = CLAUDE_TEST_MEDIA_PER_ITEM if test else MEDIA_PER_ITEM
            per_day = CLAUDE_TEST_MEDIA_PER_DAY if test else MEDIA_PER_DAY
            if on_item >= per_item or today >= per_day:
                raise FeedbackError("too_many", 429)
            cur = conn.execute("INSERT INTO page_feedback_media(feedback_id, kind, mime, data, bytes, created_at) "
                               "VALUES(?,?,?,?,?,?)", (feedback_id, kind, mime, data, len(data), now.isoformat()))
            conn.commit()
        return {"id": cur.lastrowid}

    # ------------------------------------------------------------------ staff --
    def _staff_row(self, row: sqlite3.Row, media: List[Dict[str, Any]]) -> Dict[str, Any]:
        return {"id": row["id"], "kind": row["kind"], "page": row["page"],
                "understood": None if row["understood"] is None else bool(row["understood"]),
                "text": row["text"], "lang": row["lang"], "build": row["build"], "group": row["tester_group"],
                "status": row["status"], "phone_last4": last4(row["user_id"]), "at": row["created_at"],
                "media": media}

    def items(self, *, since: str = "", group: str = "", page: str = "", status: str = "",
              limit: int = 200, kind: str = "") -> List[Dict[str, Any]]:
        sql, args = "SELECT * FROM page_feedback WHERE 1=1", []
        for col, val in (("tester_group", group), ("page", page), ("status", status), ("kind", kind)):
            if val:
                sql += f" AND {col}=?"
                args.append(val)
        if since:
            sql += " AND created_at >= ?"
            args.append(since)
        sql += " ORDER BY created_at DESC LIMIT ?"
        args.append(max(1, min(int(limit), 500)))
        with closing(self._connect()) as conn:
            rows = conn.execute(sql, args).fetchall()
            media: Dict[int, List[Dict[str, Any]]] = {}
            ids = [r["id"] for r in rows]
            if ids:
                marks = ",".join("?" * len(ids))
                for m in conn.execute(f"SELECT id, feedback_id, kind, bytes FROM page_feedback_media "
                                      f"WHERE feedback_id IN ({marks})", ids).fetchall():
                    media.setdefault(m["feedback_id"], []).append({"id": m["id"], "kind": m["kind"], "bytes": m["bytes"]})
        return [self._staff_row(r, media.get(r["id"], [])) for r in rows]

    def summary(self, *, days: int = 30) -> List[Dict[str, Any]]:
        """Page x group: shown, yes / no %, advice count; most people hurt first (no-count x distinct people)."""
        since = (self.clock() - timedelta(days=days)).isoformat()
        with closing(self._connect()) as conn:
            rows = conn.execute(
                "SELECT page, tester_group AS grp, "
                " SUM(CASE WHEN understood=1 THEN 1 ELSE 0 END) AS yes, "
                " SUM(CASE WHEN understood=0 THEN 1 ELSE 0 END) AS no, "
                " SUM(CASE WHEN text<>'' THEN 1 ELSE 0 END) AS advice, "
                " COUNT(DISTINCT CASE WHEN understood=0 THEN user_id END) AS hurt, "
                " SUM(CASE WHEN status<>'done' THEN 1 ELSE 0 END) AS open "
                "FROM page_feedback WHERE kind='page' AND created_at >= ? GROUP BY page, tester_group", (since,)).fetchall()
        out = []
        for r in rows:
            asked = (r["yes"] or 0) + (r["no"] or 0)
            out.append({"page": r["page"], "group": r["grp"] or "", "yes": r["yes"] or 0, "no": r["no"] or 0,
                        "advice": r["advice"] or 0, "people_hurt": r["hurt"] or 0, "open": r["open"] or 0,
                        "yes_pct": round(100 * (r["yes"] or 0) / asked) if asked else None,
                        "no_pct": round(100 * (r["no"] or 0) / asked) if asked else None})
        out.sort(key=lambda x: (-(x["no"] * x["people_hurt"]), -x["no"], -(x["advice"])))
        return out

    def media(self, media_id: int) -> Optional[Dict[str, Any]]:
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT mime, data FROM page_feedback_media WHERE id=?", (media_id,)).fetchone()
        return {"mime": row["mime"], "data": row["data"]} if row else None

    def set_status(self, feedback_id: int, status: str) -> Dict[str, Any]:
        if status not in STATUSES:
            raise FeedbackError("bad_status")
        now = self.clock().isoformat()
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM page_feedback WHERE id=?", (feedback_id,)).fetchone()
            if row is None:
                raise FeedbackError("not_found", 404)
            tell = status == "done" and not row["told_at"]
            conn.execute("UPDATE page_feedback SET status=?, updated_at=?, told_at=COALESCE(told_at, ?) WHERE id=?",
                         (status, now, now if tell else None, feedback_id))
            conn.commit()
        if tell and self.notify is not None:
            lang = row["lang"] if row["lang"] in DONE_TEXT else "te"
            title, body = DONE_TEXT[lang]
            try:
                self.notify(row["user_id"], title, body, "/", f"page_feedback_done:{feedback_id}")
            except Exception:  # a push failure never undoes the staff change
                pass
        return {"ok": True, "told": tell}

    # ---------------------------------------------------------------- testers --
    def set_group(self, phone: str, group: str, *, added_by: str = "") -> Dict[str, Any]:
        key = phone_key(phone)
        if len(key) < 10:
            raise FeedbackError("bad_phone")
        if group and group not in GROUPS:
            raise FeedbackError("bad_group")
        with closing(self._connect()) as conn:
            conn.execute("INSERT INTO test_testers(phone_key, name, level, added_by, added_at, tester_group) "
                         "VALUES(?, '', '', ?, ?, ?) ON CONFLICT(phone_key) DO UPDATE SET tester_group=excluded.tester_group",
                         (key, added_by[:60], self.clock().isoformat(), group))
            conn.commit()
        return {"phone_last4": key[-4:], "group": group}

    def import_csv(self, text: str, *, added_by: str = "") -> Dict[str, Any]:
        """The sign-up form's CSV: a phone column + a work / group column. Nameless: only number + group are kept."""
        reader = csv.DictReader(io.StringIO(text or ""))
        fields = [f or "" for f in (reader.fieldnames or [])]
        phone_col = next((f for f in fields if re.search(r"phone|mobile|number|ఫోన్|నంబర్", f, re.I)), None)
        group_col = next((f for f in fields if re.search(r"group|work|పని", f, re.I)), None)
        if not phone_col or not group_col:
            raise FeedbackError("columns_missing")
        added, unclear = 0, 0
        for row in reader:
            group = group_of_words(row.get(group_col) or "")
            if not group or len(phone_key(row.get(phone_col) or "")) < 10:
                unclear += 1
                continue
            self.set_group(row[phone_col], group, added_by=added_by)
            added += 1
        return {"added": added, "unclear": unclear}

    # ---------------------------------------------------------------- privacy --
    def purge(self) -> Dict[str, int]:
        now = self.clock()
        media_before = (now - timedelta(days=MEDIA_KEEP_DAYS)).isoformat()
        text_before = (now - timedelta(days=TEXT_KEEP_DAYS)).isoformat()
        with closing(self._connect()) as conn:
            media = conn.execute("DELETE FROM page_feedback_media WHERE created_at < ?", (media_before,)).rowcount
            old = [r[0] for r in conn.execute("SELECT id FROM page_feedback WHERE created_at < ?", (text_before,))]
            for fid in old:
                conn.execute("DELETE FROM page_feedback_media WHERE feedback_id=?", (fid,))
            items = conn.execute("DELETE FROM page_feedback WHERE created_at < ?", (text_before,)).rowcount
            conn.commit()
        return {"media": media, "items": items}

    def erase(self, user: str) -> None:
        with closing(self._connect()) as conn:
            erase_in(conn, user)
            conn.commit()


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """Account deletion: the person's feedback, media, seen marks and tester group (inside the caller's transaction)."""
    tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    if "page_feedback" in tables:
        if "page_feedback_media" in tables:
            conn.execute("DELETE FROM page_feedback_media WHERE feedback_id IN "
                         "(SELECT id FROM page_feedback WHERE user_id=?)", (user,))
        conn.execute("DELETE FROM page_feedback WHERE user_id=?", (user,))
    if "page_feedback_seen" in tables:
        conn.execute("DELETE FROM page_feedback_seen WHERE user_id=?", (user,))
    if "test_testers" in tables:
        cols = {r[1] for r in conn.execute("PRAGMA table_info(test_testers)").fetchall()}
        key = phone_key(user)
        if "tester_group" in cols and key:
            conn.execute("UPDATE test_testers SET tester_group='' WHERE phone_key=?", (key,))
