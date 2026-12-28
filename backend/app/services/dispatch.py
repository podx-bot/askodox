"""AI DISPATCHER -- ONE offer loop for both delivery engines (owner 2026-12-01).

Engines: ``network`` (delivery_jobs.py: rides, parcels, goods, food / grocery / medical deliveries, home-service visits by
ASKODOX partners) and ``shop`` (pos_delivery_jobs.py: a shop's own delivery people). Neither engine has its own loop.

The loop, the same for every category:
1. the free people are RANKED: nearest first (1 km steps), best rated inside a step, then the exact distance;
2. ONE person is asked; the offer lives ``OFFER_SECONDS`` (20 s);
3. a decline (one tap, a reason from ``DECLINE_REASONS``) or no answer = a MISS -> the next person;
4. after ``SINGLE_MISSES`` (2) misses the next ``WAVE_SIZE`` (3) people are asked AT ONCE: the first to accept wins;
5. a QUOTE (bid model, network engine) is not a win: it opens a ``QUOTE_SECONDS`` window in which the others still
   asked may answer; when it ends the customer's pick, else the LOWEST quote (a better rating breaks a tie) wins.
   The customer may pick a higher-rated quote at any time;
   A run with a ``limit`` (``meta``: the amount the customer said yes to, owner 2026-12-26) never books above it by itself: up to it
   the first one wins at once, more than it waits for the customer's own yes (``choose``) or no (``refuse``);
6. nobody left and nobody waiting -> ``nobody``: the engine says so honestly (outside apps, join invite).

Nothing here pushes or books: ``tick`` / ``answer`` return what changed and the engine's adapter does the rest. Time
comes from ``clock`` (tests move it). The loop advances on every read (``tick``) and from the periodic job
``dispatch_tick``, so a 20 s timer never waits for a 30 s runner.
"""
from __future__ import annotations

import json
import sqlite3
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, Iterable, List, Optional

from app.database.columns import add_column

OFFER_SECONDS = 20
QUOTE_SECONDS = 20
SINGLE_MISSES = 2
WAVE_SIZE = 3
NEW_PERSON_RATING = 4.0  # no stars yet: neither first nor last among people with stars
DECLINE_REASONS = ("too_far", "price_low", "break", "busy")
DECLINE_WORDS = {
    "too_far": ("చాలా దూరం", "Too far"),
    "price_low": ("ధర తక్కువ", "Price too low"),
    "break": ("బ్రేక్‌లో ఉన్నా", "On a break"),
    "busy": ("పనిలో ఉన్నా", "Busy"),
}
ENGINES = ("network", "shop")
RUNNING, QUOTING, WON, NOBODY, STOPPED = "running", "quoting", "won", "nobody", "stopped"
OPEN_STATES = (RUNNING, QUOTING)

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS dispatch_runs (key TEXT PRIMARY KEY, engine TEXT NOT NULL, job_id TEXT NOT NULL,"
    " queue_json TEXT NOT NULL, asked_json TEXT NOT NULL DEFAULT '[]', misses INTEGER NOT NULL DEFAULT 0,"
    " state TEXT NOT NULL, winner TEXT NOT NULL DEFAULT '', amount REAL, quote_until TEXT, chosen TEXT NOT NULL"
    " DEFAULT '', meta_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_dispatch_runs_state ON dispatch_runs(state)",
    "CREATE TABLE IF NOT EXISTS dispatch_ratings (engine TEXT NOT NULL, job_id TEXT NOT NULL, person TEXT NOT NULL,"
    " stars INTEGER NOT NULL, by_user TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (engine, job_id, person))",
]


class DispatchError(ValueError):
    def __init__(self, code: str, message: str, status: int = 409) -> None:
        super().__init__(message)
        self.code = code
        self.status = status


def rank(candidates: Iterable[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """Nearest first in 1 km steps, then the best rating, then the exact distance (no distance = after everyone with
    one). Pure; the same order for every category."""
    def key(c: Dict[str, Any]):
        km = c.get("km")
        rating = c.get("rating")
        rating = float(rating) if isinstance(rating, (int, float)) else NEW_PERSON_RATING
        has_km = isinstance(km, (int, float))
        return (0 if has_km else 1, int(float(km)) if has_km else 0, -rating, float(km) if has_km else 0.0,
                str(c.get("id") or ""))
    seen, out = set(), []
    for c in sorted(candidates, key=key):
        if c.get("id") and c["id"] not in seen:
            seen.add(c["id"])
            out.append(dict(c))
    return out


def pick_quote(quotes: List[Dict[str, Any]], chosen: str = "") -> Optional[Dict[str, Any]]:
    """The customer's pick, else the LOWEST amount (a higher rating wins a tie, then the earlier quote)."""
    if not quotes:
        return None
    if chosen:
        mine = [q for q in quotes if q["id"] == chosen]
        if mine:
            return mine[0]
    return sorted(quotes, key=lambda q: (float(q.get("amount") or 0), -float(q.get("rating") or NEW_PERSON_RATING),
                                         str(q.get("at") or "")))[0]


class Dispatcher:
    def __init__(self, db_path: str, *, clock: Optional[Callable[[], datetime]] = None) -> None:
        self.db_path = db_path
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        with self._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            cols = {r[1] for r in conn.execute("PRAGMA table_info(dispatch_ratings)")}
            if "reason" not in cols:  # 2026-12-22: why a low star (one chip)
                add_column(conn, "ALTER TABLE dispatch_ratings ADD COLUMN reason TEXT NOT NULL DEFAULT ''")

    @contextmanager
    def _connect(self):
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        try:
            yield conn
            conn.commit()
        finally:
            conn.close()

    def _now(self) -> datetime:
        return self.clock()

    @staticmethod
    def key(engine: str, job_id: str) -> str:
        return f"{engine}:{job_id}"

    @staticmethod
    def _out(row: sqlite3.Row) -> Dict[str, Any]:
        data = dict(row)
        data["queue"] = json.loads(data.pop("queue_json") or "[]")
        data["asked"] = json.loads(data.pop("asked_json") or "[]")
        data["meta"] = json.loads(data.pop("meta_json") or "{}")
        return data

    def get(self, engine: str, job_id: str) -> Optional[Dict[str, Any]]:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM dispatch_runs WHERE key = ?", (self.key(engine, job_id),)).fetchone()
        return self._out(row) if row else None

    def _write(self, conn: sqlite3.Connection, run: Dict[str, Any]) -> None:
        conn.execute("UPDATE dispatch_runs SET queue_json = ?, asked_json = ?, misses = ?, state = ?, winner = ?,"
                     " amount = ?, quote_until = ?, chosen = ?, meta_json = ?, updated_at = ? WHERE key = ?",
                     (json.dumps(run["queue"]), json.dumps(run["asked"]), run["misses"], run["state"], run["winner"],
                      run.get("amount"), run.get("quote_until"), run.get("chosen") or "", json.dumps(run["meta"]),
                      self._now().isoformat(), run["key"]))

    # ------------------------------------------------------------------ ratings
    def rating_of(self, engine: str, person: str) -> Optional[float]:
        with self._connect() as conn:
            row = conn.execute("SELECT AVG(stars) AS a, COUNT(*) AS n FROM dispatch_ratings WHERE engine = ? AND"
                               " person = ?", (engine, person)).fetchone()
        return round(float(row["a"]), 2) if row and row["n"] else None

    def ratings(self, engine: str, people: Iterable[str]) -> Dict[str, Optional[float]]:
        return {p: self.rating_of(engine, p) for p in people}

    def rating_count(self, engine: str, person: str) -> int:
        with self._connect() as conn:
            return int(conn.execute("SELECT COUNT(*) FROM dispatch_ratings WHERE engine = ? AND person = ?",
                                    (engine, person)).fetchone()[0])

    def rate(self, engine: str, job_id: str, person: str, stars: int, by_user: str, reason: str = "") -> Dict[str, Any]:
        """engine ``network`` / ``shop`` = stars for a partner; ``customer`` = a partner's stars for the customer."""
        if not 1 <= int(stars) <= 5:
            raise DispatchError("stars", "Give 1 to 5 stars.", 400)
        with self._connect() as conn:
            conn.execute("INSERT OR REPLACE INTO dispatch_ratings (engine, job_id, person, stars, by_user, at, reason)"
                         " VALUES (?,?,?,?,?,?,?)", (engine, job_id, person, int(stars), by_user, self._now().isoformat(),
                                                    str(reason or "")[:40]))
        return {"person": person, "rating": self.rating_of(engine, person)}

    # ------------------------------------------------------------------ the loop
    def start(self, engine: str, job_id: str, candidates: Iterable[Dict[str, Any]],
              meta: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        if engine not in ENGINES:
            raise DispatchError("engine", "Unknown engine.", 400)
        queue = rank(candidates)
        now = self._now().isoformat()
        with self._connect() as conn:
            conn.execute("INSERT OR REPLACE INTO dispatch_runs (key, engine, job_id, queue_json, asked_json, misses,"
                         " state, meta_json, created_at, updated_at) VALUES (?,?,?,?,?,?,?,?,?,?)",
                         (self.key(engine, job_id), engine, job_id, json.dumps(queue), "[]", 0, RUNNING,
                          json.dumps(meta or {}), now, now))
        return self.tick(engine, job_id)

    @staticmethod
    def offer_seconds(meta: Dict[str, Any]) -> int:
        """A ride waits 20 s for one person; a visit at home gets longer (``meta`` offer_seconds)."""
        return int((meta or {}).get("offer_seconds") or OFFER_SECONDS)

    @staticmethod
    def _limit(run: Dict[str, Any]) -> float:
        return float((run.get("meta") or {}).get("limit") or 0)

    def _waiting(self, run: Dict[str, Any]) -> List[Dict[str, Any]]:
        return [a for a in run["asked"] if a["state"] == "waiting"]

    def _quotes(self, run: Dict[str, Any]) -> List[Dict[str, Any]]:
        return [a for a in run["asked"] if a["state"] == "quoted"]

    def _advance(self, run: Dict[str, Any]) -> Dict[str, Any]:
        """Expire, then offer the next person / wave, close a quote window. Returns the changes."""
        now = self._now()
        changes: Dict[str, Any] = {"new": [], "expired": [], "won": None, "nobody": False}
        if run["state"] not in OPEN_STATES:
            return changes
        for a in run["asked"]:
            if a["state"] == "waiting" and datetime.fromisoformat(a["until"]) <= now:
                a["state"] = "missed"
                run["misses"] += 1
                changes["expired"].append(a["id"])
        if run["state"] == QUOTING and self._limit(run) and datetime.fromisoformat(run["quote_until"]) <= now:
            for a in self._quotes(run):  # more than the customer agreed to, and no answer from them: never booked by itself
                a["state"] = "refused"
                changes["expired"].append(a["id"])
            run["state"], run["quote_until"] = RUNNING, None
        if run["state"] == QUOTING and datetime.fromisoformat(run["quote_until"]) <= now:
            # The window is over: the customer's pick, else the lowest quote.
            best = pick_quote(self._quotes(run), run.get("chosen") or "")
            if best is not None:
                self._win(run, best["id"], best.get("amount"))
                changes["won"] = {"id": best["id"], "amount": best.get("amount"), "by": "lowest"}
                return changes
        if self._waiting(run):
            return changes
        asked_ids = {a["id"] for a in run["asked"]}
        left = [c for c in run["queue"] if c["id"] not in asked_ids]
        if not left:
            if run["state"] == QUOTING:  # nobody else to ask: the quotes wait for the window to end
                return changes
            run["state"] = NOBODY
            changes["nobody"] = True
            return changes
        size = 1 if run["misses"] < SINGLE_MISSES else WAVE_SIZE
        until = (now + timedelta(seconds=self.offer_seconds(run["meta"]))).isoformat()
        wave = 1 + max([a.get("wave", 0) for a in run["asked"]] or [0])
        for c in left[:size]:
            entry = {"id": c["id"], "label": c.get("label", ""), "km": c.get("km"), "rating": c.get("rating"),
                     "state": "waiting", "at": now.isoformat(), "until": until, "wave": wave, "reason": "",
                     "amount": None}
            run["asked"].append(entry)
            changes["new"].append(entry)
        return changes

    def _win(self, run: Dict[str, Any], person: str, amount: Any) -> None:
        run["state"] = WON
        run["winner"] = person
        run["amount"] = amount
        for a in run["asked"]:
            if a["state"] == "waiting":
                a["state"] = "closed"

    def tick(self, engine: str, job_id: str) -> Dict[str, Any]:
        """Advance one run (may offer twice in a row when everyone asked has already been missed)."""
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute("SELECT * FROM dispatch_runs WHERE key = ?", (self.key(engine, job_id),)).fetchone()
            if row is None:
                raise DispatchError("not_found", "No dispatch for this job.", 404)
            run = self._out(row)
            changes = self._advance(run)
            self._write(conn, run)
        return {**changes, "run": self._public(run)}

    def tick_all(self) -> List[Dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute("SELECT engine, job_id FROM dispatch_runs WHERE state IN (?, ?)", OPEN_STATES).fetchall()
        out = []
        for r in rows:
            try:
                got = self.tick(r["engine"], r["job_id"])
            except DispatchError:
                continue
            if got["new"] or got["won"] or got["nobody"] or got["expired"]:
                out.append({"engine": r["engine"], "job_id": r["job_id"], **got})
        return out

    def answer(self, engine: str, job_id: str, person: str, kind: str, *, reason: str = "",
               amount: Optional[float] = None) -> Dict[str, Any]:
        """accept (first wins) | quote (opens the quote window) | decline (reason required)."""
        if kind not in ("accept", "quote", "decline"):
            raise DispatchError("answer", "Answer accept, quote or decline.", 400)
        if kind == "decline" and reason not in DECLINE_REASONS:
            raise DispatchError("reason", "Choose a reason: too far, price low, break or busy.", 400)
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute("SELECT * FROM dispatch_runs WHERE key = ?", (self.key(engine, job_id),)).fetchone()
            if row is None:
                raise DispatchError("not_found", "No dispatch for this job.", 404)
            run = self._out(row)
            self._advance(run)  # an answer after the 20 s is a miss, never a win
            mine = next((a for a in run["asked"] if a["id"] == person), None)
            if run["state"] == WON:
                raise DispatchError("taken", "Someone else took it." if run["winner"] != person else "It is yours.")
            if mine is None or mine["state"] != "waiting":
                self._write(conn, run)
                raise DispatchError("not_asked", "This offer is not open for you (time over or not asked).")
            limit = self._limit(run)
            if limit and kind != "decline" and amount is not None:  # what he asks against what the customer agreed to
                kind = "accept" if float(amount) <= limit else "quote"
            changes: Dict[str, Any] = {"new": [], "expired": [], "won": None, "nobody": False}
            mine["answered_at"] = self._now().isoformat()
            if kind == "accept":
                mine["state"] = "accepted"
                self._win(run, person, amount)
                changes["won"] = {"id": person, "amount": amount, "by": "first"}
            elif kind == "quote":
                mine["state"] = "quoted"
                mine["amount"] = round(float(amount or 0), 2)
                if run["state"] != QUOTING:
                    run["state"] = QUOTING
                    run["quote_until"] = (self._now() + timedelta(seconds=int(run["meta"].get("quote_seconds") or QUOTE_SECONDS))).isoformat()
            else:
                mine["state"] = "declined"
                mine["reason"] = reason
                run["misses"] += 1
                changes = self._advance(run)
            self._write(conn, run)
        return {**changes, "run": self._public(run)}

    def choose(self, engine: str, job_id: str, person: str) -> Dict[str, Any]:
        """The customer picks one quote (e.g. a higher-rated one): it wins at once at that person's amount."""
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute("SELECT * FROM dispatch_runs WHERE key = ?", (self.key(engine, job_id),)).fetchone()
            if row is None:
                raise DispatchError("not_found", "No dispatch for this job.", 404)
            run = self._out(row)
            if run["state"] == WON:
                raise DispatchError("taken", "Already booked.")
            quote = next((a for a in self._quotes(run) if a["id"] == person), None)
            if quote is None:
                raise DispatchError("no_quote", "That person has not quoted.", 400)
            run["chosen"] = person
            self._win(run, person, quote["amount"])
            self._write(conn, run)
        return {"new": [], "expired": [], "won": {"id": person, "amount": quote["amount"], "by": "customer"},
                "nobody": False, "run": self._public(run)}

    def refuse(self, engine: str, job_id: str, person: str) -> Dict[str, Any]:
        """The customer does not want this amount: the others go on being asked."""
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute("SELECT * FROM dispatch_runs WHERE key = ?", (self.key(engine, job_id),)).fetchone()
            run = self._out(row) if row else None
            quote = next((a for a in self._quotes(run) if a["id"] == person), None) if run and run["state"] == QUOTING else None
            if quote is None:
                raise DispatchError("no_quote", "That amount is no longer waiting.", 400)
            quote["state"] = "refused"
            run["misses"] += 1
            if not self._quotes(run):
                run["state"], run["quote_until"] = RUNNING, None
            changes = self._advance(run)
            self._write(conn, run)
        return {**changes, "run": self._public(run)}

    def more(self, engine: str, job_id: str, candidates: Iterable[Dict[str, Any]]) -> Dict[str, Any]:
        """Nobody took it and the customer wants to wait: ask the people who are free now and were not asked yet."""
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute("SELECT * FROM dispatch_runs WHERE key = ?", (self.key(engine, job_id),)).fetchone()
            if row is None:
                raise DispatchError("not_found", "No dispatch for this job.", 404)
            run = self._out(row)
            asked = {a["id"] for a in run["asked"]} | set(run["meta"].get("not") or [])
            fresh = [c for c in rank(candidates) if c["id"] not in asked]
            changes: Dict[str, Any] = {"new": [], "expired": [], "won": None, "nobody": False}
            if run["state"] not in OPEN_STATES and fresh:  # nobody took it, or the one who had it gave it back
                run["queue"] = [*run["queue"], *fresh]
                run["state"], run["winner"], run["amount"], run["quote_until"] = RUNNING, "", None, None
                changes = self._advance(run)
                self._write(conn, run)
        return {**changes, "run": self._public(run)}

    def stop(self, engine: str, job_id: str) -> None:
        with self._connect() as conn:
            conn.execute("UPDATE dispatch_runs SET state = ?, updated_at = ? WHERE key = ? AND state IN (?, ?)",
                         (STOPPED, self._now().isoformat(), self.key(engine, job_id), *OPEN_STATES))

    def restart(self, engine: str, job_id: str, candidates: Iterable[Dict[str, Any]]) -> Dict[str, Any]:
        """The winner backed out before pickup: ask the people not asked yet (and those who missed) again."""
        run = self.get(engine, job_id) or {}
        before = {a["id"] for a in run.get("asked") or [] if a["state"] in ("declined", "accepted")}
        meta = run.get("meta") or {}
        before |= set(meta.get("not") or [])
        return self.start(engine, job_id, [c for c in candidates if c.get("id") not in before], {**meta, "not": sorted(before)} if before else meta)

    def offers_for(self, engine: str, people: Iterable[str]) -> List[Dict[str, Any]]:
        """Open offers waiting for one of these people's answer, with the seconds left."""
        ids = set(people)
        if not ids:
            return []
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM dispatch_runs WHERE engine = ? AND state IN (?, ?)",
                                (engine, *OPEN_STATES)).fetchall()
        now = self._now()
        out = []
        for row in rows:
            run = self._out(row)
            for a in run["asked"]:
                if a["id"] in ids and a["state"] == "waiting":
                    left = int((datetime.fromisoformat(a["until"]) - now).total_seconds())
                    if left > 0:
                        out.append({"engine": engine, "job_id": run["job_id"], "person": a["id"], "seconds_left": left,
                                    "wave": a["wave"], "meta": run["meta"]})
        return out

    def _public(self, run: Dict[str, Any]) -> Dict[str, Any]:
        now = self._now()
        waiting = self._waiting(run)
        quotes = sorted(self._quotes(run), key=lambda q: float(q.get("amount") or 0))
        best = pick_quote(quotes, run.get("chosen") or "")
        return {
            "engine": run["engine"], "job_id": run["job_id"], "state": run["state"], "winner": run["winner"],
            "amount": run.get("amount"), "misses": run["misses"], "asked_now": len(waiting),
            "asked_total": len(run["asked"]), "pool": len(run["queue"]),
            "seconds_left": max([int((datetime.fromisoformat(a["until"]) - now).total_seconds()) for a in waiting] or [0]),
            "quote_seconds_left": max(0, int((datetime.fromisoformat(run["quote_until"]) - now).total_seconds()))
            if run.get("quote_until") and run["state"] == QUOTING else 0,
            "quotes": [{"id": q["id"], "label": q.get("label", ""), "amount": q.get("amount"), "rating": q.get("rating"),
                        "km": q.get("km"), "default": best is not None and q["id"] == best["id"]} for q in quotes],
            "declines": [{"reason": a["reason"]} for a in run["asked"] if a["state"] == "declined"],
        }

    def view(self, engine: str, job_id: str) -> Optional[Dict[str, Any]]:
        run = self.get(engine, job_id)
        return self._public(run) if run else None
