"""Pages the sign-up interview opens for ONE person during Early Access (owner 2026-12-09, design
``docs/designs/interview-unlocks/design_draft.md``).

Early Access keeps payment voice open and every other page 🚧 (``lib/core/flags/early_access.dart``). After the
introduction + interview the pages that fit what THIS person said open for them -- already filled by the interview's
yes (the shop it made, the profile) -- and a card shows them one at a time: yes / no / stop. Only pages in ``READY``
(pages that really work, owner's rule) are ever opened; everything else stays 🚧 with its page interview.

Never raises into the interview: ``record`` is best effort.
"""

from __future__ import annotations

import json
import re
import sqlite3
import time
from contextlib import closing
from typing import Any, Dict, Iterable, List, Optional

# Page templates that may be opened for a person. A page becomes READY when it really works -- add its template here,
# nothing else (the app matches routes to templates with ``askodoxShopPagePlace``). ``<id>`` = the person's shop.
READY = (
    # the interview's own FEATURES rows (signup_interview.FEATURES)
    # (payment voice pages and the help pages /rights, /learn, /intel, /tools, /me/solutions are open for everyone
    # already, so they are not here -- they would only use up the 8 rows)
    "/desk/<id>/menu", "/pos/<id>/cameras", "/pos/<id>/desk-phone",
    "/pos/<id>/dues", "/pos/<id>/deliveries", "/biz/<id>/staff/today", "/pos/<id>/yield", "/pos/<id>/purchase/new",
    "/pos/<id>/link", "/pos/<id>/printer", "/pos/<id>/meeting", "/glasses", "/face-talk", "/me/vault",
    "/me/family-list",
    # finished shop pages a problem the person said may point at (signup_interview._solutions)
    "/pos/<id>/sale", "/desk/<id>", "/pos/<id>/invoices", "/pos/<id>/customers", "/pos/<id>/items", "/me/bills",
    # QR print (owner 2026-12-13): the print shop's setup (rates, QR stand, computer)
    "/pos/<id>/print",
)

# `/my-shop/<tool>` (chat buttons) -> its page template; the same map as the app's `askodoxShopToolPages`.
SHOP_TOOLS = {
    "sale": "/pos/<id>/sale", "payment-alerts": "/pos/<id>/payment-alerts", "collect": "/pos/<id>/collect",
    "orders": "/desk/<id>", "tables": "/pos/<id>/tables", "kitchen": "/pos/<id>/kitchen", "items": "/pos/<id>/items",
    "ready": "/pos/<id>/ready",
    "suppliers": "/pos/<id>/suppliers", "expiry": "/pos/<id>/stock-report", "customers": "/pos/<id>/customers",
    "dues": "/pos/<id>/dues", "agents": "/pos/<id>/agents", "bills": "/pos/<id>/invoices", "day": "/pos/<id>/day",
    "gst": "/pos/<id>/gst", "staff": "/pos/<id>/staff", "attendance": "/biz/<id>/staff/today",
    "split": "/biz/<id>/staff/split", "printer": "/pos/<id>/printer", "advance": "/pos/<id>/advance",
    "selfshop": "/pos/<id>/selfshop", "deskphone": "/pos/<id>/desk-phone", "returns": "/pos/<id>/returns",
    "bargains": "/pos/<id>/bargains", "camera-eyes": "/pos/<id>/camera",
    "camera-work": "/pos/<id>/camera-work", "camera-ai": "/pos/<id>/camera-ai",
    "print": "/pos/<id>/print",
}

MAX_FROM_ONE_INTERVIEW = 8
STATES = ("new", "yes", "no")

_SHOP_ROUTE = re.compile(r"^/(pos|biz|desk)/([^/]+)(/.*)?$")


def template_of(route: str, shop_ids: Iterable[str] = ()) -> str:
    """``/pos/A1/dues?x=1`` -> ``/pos/<id>/dues``; ``/my-shop/dues`` -> ``/pos/<id>/dues``; others -> the path."""
    path = str(route or "").split("?", 1)[0].rstrip("/") or ""
    mine = re.match(r"^/my-shop/([^/]+)$", path)
    if mine:
        return SHOP_TOOLS.get(mine.group(1), path)
    m = _SHOP_ROUTE.match(path)
    if m and m.group(2) not in ("new", "me"):
        return f"/{m.group(1)}/<id>{m.group(3) or ''}"
    return path


def _connect(db_path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db_path, timeout=10)
    conn.row_factory = sqlite3.Row
    conn.execute(
        """CREATE TABLE IF NOT EXISTS early_access_unlocks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id TEXT NOT NULL,
            page TEXT NOT NULL,
            route TEXT NOT NULL,
            name TEXT NOT NULL DEFAULT '',
            why TEXT NOT NULL DEFAULT '',
            how TEXT NOT NULL DEFAULT '',
            source TEXT NOT NULL DEFAULT 'interview',
            state TEXT NOT NULL DEFAULT 'new',
            created_at REAL NOT NULL,
            answered_at REAL,
            UNIQUE(user_id, page)
        )"""
    )
    return conn


def _view(row: sqlite3.Row) -> Dict[str, Any]:
    return {"id": row["id"], "page": row["page"], "route": row["route"], "name": row["name"], "why": row["why"],
            "how": row["how"], "state": row["state"]}


class EarlyAccessUnlocks:
    def __init__(self, db_path: str) -> None:
        self.db_path = db_path

    def record(self, user: str, features: Iterable[Dict[str, Any]], *, source: str = "interview") -> int:
        """One row per READY feature route. A row that exists is never changed (a 'no' stays 'no')."""
        added = 0
        now = time.time()
        with closing(_connect(self.db_path)) as conn:
            for feature in list(features or [])[:30]:
                if added >= MAX_FROM_ONE_INTERVIEW:
                    break
                route = str((feature or {}).get("route") or "").strip()
                if not route.startswith("/"):
                    continue
                page = template_of(route)
                if page not in READY:
                    continue
                cur = conn.execute(
                    "INSERT OR IGNORE INTO early_access_unlocks (user_id, page, route, name, why, how, source, state,"
                    " created_at) VALUES (?, ?, ?, ?, ?, ?, ?, 'new', ?)",
                    (user, page, route[:300], str(feature.get("name") or "")[:120], str(feature.get("why") or "")[:400],
                     str(feature.get("how") or "")[:900], source, now))
                added += cur.rowcount
            conn.commit()
        if added:
            print(f"ASKODOX EARLY ACCESS: unlocked pages={added} source={source}", flush=True)
        return added

    def for_user(self, user: str) -> List[Dict[str, Any]]:
        with closing(_connect(self.db_path)) as conn:
            rows = conn.execute("SELECT * FROM early_access_unlocks WHERE user_id=? ORDER BY id", (user,)).fetchall()
        if not rows and self._backfill(user):
            with closing(_connect(self.db_path)) as conn:
                rows = conn.execute("SELECT * FROM early_access_unlocks WHERE user_id=? ORDER BY id",
                                    (user,)).fetchall()
        return [_view(r) for r in rows]

    def _backfill(self, user: str) -> int:
        """A person who finished the interview before this round: open their pages once from the stored result."""
        try:
            with closing(_connect(self.db_path)) as conn:
                found = conn.execute("SELECT name FROM sqlite_master WHERE type='table' AND name='signup_interviews'")
                if found.fetchone() is None:
                    return 0
                row = conn.execute("SELECT status, result_json FROM signup_interviews WHERE user_id=?",
                                   (user,)).fetchone()
        except sqlite3.Error:
            return 0
        if row is None or row["status"] != "done":
            return 0
        try:
            result = json.loads(row["result_json"] or "{}") or {}
        except ValueError:
            return 0
        shops = self._shops_of(user)
        live = []
        for feature in result.get("features") or []:
            m = _SHOP_ROUTE.match(str(feature.get("route") or "").split("?", 1)[0])
            if m is None or m.group(2) in shops:
                live.append(feature)
        return self.record(user, live, source="interview")

    def _shops_of(self, user: str) -> set:
        """Shops this person still owns / works in (a shop deleted or reset since the interview opens nothing)."""
        try:
            with closing(_connect(self.db_path)) as conn:
                if conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='pos_members'").fetchone() is None:
                    return set()
                return {r[0] for r in conn.execute(
                    "SELECT business_id FROM pos_members WHERE app_user_id=? AND active=1", (user,))}
        except sqlite3.Error:
            return set()

    def answer(self, user: str, unlock_id: int, answer: str) -> Optional[Dict[str, Any]]:
        if answer not in ("yes", "no"):
            raise ValueError("answer")
        with closing(_connect(self.db_path)) as conn:
            row = conn.execute("SELECT * FROM early_access_unlocks WHERE id=? AND user_id=?",
                               (int(unlock_id), user)).fetchone()
            if row is None:
                return None
            conn.execute("UPDATE early_access_unlocks SET state=?, answered_at=? WHERE id=?",
                         (answer, time.time(), row["id"]))
            conn.commit()
            return _view(conn.execute("SELECT * FROM early_access_unlocks WHERE id=?", (row["id"],)).fetchone())

    def delete(self, user: str) -> int:
        with closing(_connect(self.db_path)) as conn:
            cur = conn.execute("DELETE FROM early_access_unlocks WHERE user_id=?", (user,))
            conn.commit()
            return cur.rowcount
