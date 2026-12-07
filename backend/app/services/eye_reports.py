"""Eye reports (owner 2026-12-07: "every page is read by the eye; the cloud must know where things go wrong, then the
work gets done fast"). When the eye on the bottom bar catches a problem on a phone -- an action the app refused, a
page question the guide could not answer, boxes the Ask bar filled that the person said were wrong, a page that broke
-- the app sends ONE short report: the page PATTERN (never the real path with ids), the kind, and the app's own
message. Never a screenshot, never what the person typed into a page, never their number or name: no person is stored.
Same reports are counted together; the deploy log line ``ASKODOX EYE REPORT`` lets the team (and Claude) read them.
"""
from __future__ import annotations

import re
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

KINDS = ("refused", "no_answer", "unsure_answer", "wrong_fill", "page_error", "not_understood")
KEEP_DAYS = 90
_IDS = re.compile(r"/(?=[^/]*\d)[A-Za-z0-9_-]{6,}")  # a real id in a path -> ":id"
_DIGITS = re.compile(r"\d{4,}")


def _now() -> datetime:
    return datetime.now(timezone.utc)


def clean_page(page: Any) -> str:
    """Route pattern only: '/pos/:id/dues'. A real id that slipped through becomes ':id'; query strings are dropped."""
    text = str(page or "").split("?")[0].split("#")[0].strip()[:120]
    if not text.startswith("/"):
        return ""
    return _IDS.sub("/:id", text)


def clean_message(message: Any) -> str:
    from app.services.pii_mask import mask_sensitive

    text = mask_sensitive(re.sub(r"\s+", " ", str(message or "")).strip())
    return _DIGITS.sub("#", text)[:200]


class EyeReports:
    def __init__(self, db_path: str, *, clock=_now) -> None:
        self.db_path = db_path
        self.clock = clock
        with closing(sqlite3.connect(db_path, timeout=10)) as conn, conn:
            conn.execute("CREATE TABLE IF NOT EXISTS eye_reports (page TEXT NOT NULL, kind TEXT NOT NULL,"
                         " message TEXT NOT NULL, count INTEGER NOT NULL DEFAULT 0, first_at TEXT NOT NULL,"
                         " last_at TEXT NOT NULL, build TEXT NOT NULL DEFAULT '', lang TEXT NOT NULL DEFAULT '',"
                         " PRIMARY KEY (page, kind, message))")

    def record(self, page: str, kind: str, message: str, *, build: str = "", lang: str = "") -> Optional[Dict[str, Any]]:
        page = clean_page(page)
        if kind not in KINDS or not page:
            return None
        message = clean_message(message)
        now = self.clock()
        at = now.isoformat()
        with closing(sqlite3.connect(self.db_path, timeout=10)) as conn, conn:
            conn.execute("INSERT INTO eye_reports (page, kind, message, count, first_at, last_at, build, lang)"
                         " VALUES (?,?,?,1,?,?,?,?) ON CONFLICT(page, kind, message) DO UPDATE SET"
                         " count = count + 1, last_at = excluded.last_at, build = excluded.build, lang = excluded.lang",
                         (page, kind, message, at, at, str(build)[:20], str(lang)[:10]))
            conn.execute("DELETE FROM eye_reports WHERE last_at < ?", ((now - timedelta(days=KEEP_DAYS)).isoformat(),))
            row = conn.execute("SELECT count FROM eye_reports WHERE page=? AND kind=? AND message=?",
                               (page, kind, message)).fetchone()
        return {"page": page, "kind": kind, "message": message, "count": int(row[0]) if row else 1}

    def top(self, days: int = 7, limit: int = 200) -> List[Dict[str, Any]]:
        since = (self.clock() - timedelta(days=max(1, min(days, KEEP_DAYS)))).isoformat()
        with closing(sqlite3.connect(self.db_path, timeout=10)) as conn:
            conn.row_factory = sqlite3.Row
            rows = conn.execute("SELECT * FROM eye_reports WHERE last_at >= ? ORDER BY count DESC, last_at DESC LIMIT ?",
                                (since, max(1, min(limit, 1000)))).fetchall()
        return [dict(r) for r in rows]


def service(container: Any) -> EyeReports:
    found = getattr(container, "eye_reports", None)
    if found is None:
        found = EyeReports(container.settings.database_path)
        container.eye_reports = found
    return found
