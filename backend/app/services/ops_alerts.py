"""Alerts that reach the owner's phone (owner 2026-12-16): a quota running out, a key refused, a failed build, affiliate
items that stopped working, repeated errors, a missing backup, our own bills. Design: docs/designs/own-bills-alerts/.

A check says what is wrong NOW and what it could not look at. A wrong thing opens ONE alert; when the check sees it right
again the alert closes itself; "could not look" changes nothing. Each alert = what happened, what to do, one button.
Nothing is fixed, paid, recharged or switched off from here.
"""
from __future__ import annotations

import json
import os
import re
import sqlite3
import threading
import time
import traceback
from collections import deque
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Deque, Dict, List, Optional, Tuple
from urllib.parse import urlparse

from app.services import shared_memory, volume

IST = timezone(timedelta(hours=5, minutes=30))
QUIET = (22, 7)  # orange alerts wait for the morning; red ones do not
ERROR_MIN, ERROR_WINDOW = 5, 3600
PUSH_TRIES = 8
KEEP_DAYS = 90
BILLS_PERM, OPS_PERM = "finance:view", "health:view"

# file -> (words, branch that counts; "" = any branch, because patches and Play bundles are built from their own branches)
WORKFLOWS: Dict[str, Tuple[str, str]] = {
    "android-apk.yml": ("APK build", "main"), "android-live-build.yml": ("APK / Play bundle build", ""),
    "shorebird.yml": ("App update (Shorebird)", ""), "web-app.yml": ("iPhone web app", "main"),
    "uptime.yml": ("Server check", "main"),
}
STORE_HOST = re.compile(r"(^|\.)(amazon\.in|flipkart\.com|meesho\.com|myntra\.com|ajio\.com|nykaa\.com|jiomart\.com)$")
_AFFILIATE_MARKS = re.compile(r"(?i)[?&](tag|affid|affExtParam\d|utm_source=aff|subid|clickid)=")


class Found:
    """One thing that is wrong now. ``looks`` = how many looks in a row must see it before anybody is told."""

    def __init__(self, key: str, level: str, title: str, todo: str, *, view: str = "", link: str = "", button: str = "చూడండి",
                 perm: str = OPS_PERM, looks: int = 1) -> None:
        self.key, self.level, self.title, self.todo = key[:160], level, title[:200], todo[:300]
        self.view, self.link, self.button, self.perm, self.looks = view, link, button, perm, looks


# ------------------------------------------------------------------------------- errors counted in memory (no people) --

_errors: Dict[str, Deque[float]] = {}
_errors_lock = threading.Lock()


def _shape(path: str) -> str:
    """/api/pos/businesses/ab12cd/invoices -> /api/pos/businesses/*/invoices (no ids, so one fault is one line)."""
    return "/".join("*" if re.search(r"\d", p) or len(p) > 24 else re.sub(r"[^A-Za-z_.\-]", "", p)
                    for p in str(path or "").split("?")[0].split("/")[:9])[:120]


def note_error(where: str, path: str, *, at: Optional[float] = None) -> None:
    """``where`` = server | app. Only the place is counted: never words, never who."""
    try:
        now = at if at is not None else time.time()
        with _errors_lock:
            key = f"{where}:{_shape(path)}"
            if key not in _errors and len(_errors) >= 300:
                return
            seen = _errors.setdefault(key, deque(maxlen=500))
            seen.append(now)
        if shared_memory.many() and at is None:
            shared_memory.shared().count("errors", key, ERROR_WINDOW, limit=500)
    except Exception:
        pass


SLOW_S, SLOW_MIN = 8.0, 20  # nineteen of twenty answers within this many seconds; fewer visits in an hour say nothing
ERROR_KEEP_DAYS = 30
_times: Dict[str, Deque[Tuple[float, float]]] = {}
_WAITS_ON_PURPOSE = re.compile(r"/changes$|^/admin/|^/media/|/video$|/stream$")


def note_time(path: str, seconds: float, *, at: Optional[float] = None) -> None:
    """How long a page took to answer. Pages that ask an AI or wait on purpose are left out: they are slow by nature."""
    try:
        from app.api.hands import lane_of

        if _WAITS_ON_PURPOSE.search(path) or lane_of(path) is not None:
            return
        shape = _shape(path)
        with _errors_lock:
            if shape not in _times and len(_times) >= 400:
                return
            _times.setdefault(shape, deque(maxlen=200)).append((at if at is not None else time.time(), seconds))
    except Exception:
        pass


def slow_now(now: float) -> Dict[str, float]:
    """page -> the time in which 95 of 100 answers came, for pages used enough in the last hour."""
    out: Dict[str, float] = {}
    with _errors_lock:
        for shape in list(_times):
            seen = _times[shape]
            while seen and seen[0][0] < now - ERROR_WINDOW:
                seen.popleft()
            if not seen:
                _times.pop(shape)
            elif len(seen) >= SLOW_MIN:
                out[shape] = sorted(s for _, s in seen)[int(len(seen) * 0.95) - 1]
    return out


def _own_line(error: BaseException) -> str:
    """Where in our own code it went wrong: file, line, function. Never a value."""
    here = ""
    for frame in traceback.extract_tb(error.__traceback__):
        name = frame.filename.replace("\\", "/")
        if "/app/" in name and "site-packages" not in name and "/app/api/ai_usage_user" not in name:
            here = f"{name.rsplit('/app/', 1)[-1]}:{frame.lineno} {frame.name}"
    return here[:160]


_written: Dict[str, float] = {}


def keep_error(db_path: str, path: str, error: BaseException, *, at: Optional[float] = None) -> None:
    """One line per fault in the database: page, kind of error, our own line, how often, first and last time. The server's
    log is gone after some days and nobody reads it; words of a person, ids and values are never written here."""
    now = at if at is not None else time.time()
    try:
        shape, kind, line = _shape(path), type(error).__name__[:80], _own_line(error)
        key = f"{shape}|{kind}|{line}"
        with _errors_lock:
            if at is None and now - _written.get(key, 0) < 5:  # a storm of the same fault must not load the database too
                return
            if len(_written) > 500:
                _written.clear()
            _written[key] = now
        with closing(sqlite3.connect(db_path, timeout=2)) as conn:
            conn.execute("CREATE TABLE IF NOT EXISTS server_errors (page TEXT NOT NULL, error TEXT NOT NULL, line TEXT NOT NULL,"
                         " n INTEGER NOT NULL, first_at REAL NOT NULL, last_at REAL NOT NULL, PRIMARY KEY (page, error, line))")
            conn.execute("INSERT INTO server_errors VALUES (?,?,?,1,?,?) ON CONFLICT (page, error, line) DO UPDATE SET n = n + 1,"
                         " last_at = excluded.last_at", (shape, kind, line, now, now))
            conn.execute("DELETE FROM server_errors WHERE last_at < ?", (now - ERROR_KEEP_DAYS * 86400,))
            conn.commit()
    except Exception:
        pass


def kept_errors(db_path: str, limit: int = 30) -> List[Dict[str, Any]]:
    try:
        with closing(sqlite3.connect(db_path, timeout=5)) as conn:
            conn.row_factory = sqlite3.Row
            return [dict(r) for r in conn.execute("SELECT * FROM server_errors ORDER BY last_at DESC LIMIT ?", (limit,))]
    except sqlite3.Error:
        return []


def errors_now(now: float) -> Dict[str, int]:
    with _errors_lock:
        for key in list(_errors):
            while _errors[key] and _errors[key][0] < now - ERROR_WINDOW:
                _errors[key].popleft()
            if not _errors[key]:
                _errors.pop(key)
        found = {k: len(v) for k, v in _errors.items()}
    if shared_memory.many():  # every process of the server counted into the same short memory
        found.update(shared_memory.shared().counts("errors", ERROR_WINDOW))
    return found


# ------------------------------------------------------------------------------------------------------------- store --

class OpsAlerts:
    def __init__(self, db_path: str, *, clock: Callable[[], float] = time.time) -> None:
        self.db_path, self.clock = db_path, clock
        self._running = threading.Lock()
        with closing(self._conn()) as conn:
            conn.executescript("""
                CREATE TABLE IF NOT EXISTS ops_alerts (
                    id INTEGER PRIMARY KEY AUTOINCREMENT, key TEXT UNIQUE NOT NULL, check_name TEXT NOT NULL,
                    level TEXT NOT NULL, title TEXT NOT NULL, todo TEXT NOT NULL, view TEXT NOT NULL, link TEXT NOT NULL,
                    button TEXT NOT NULL, perm TEXT NOT NULL, state TEXT NOT NULL, looks INTEGER NOT NULL DEFAULT 0,
                    first_at REAL NOT NULL, last_at REAL NOT NULL, opened_at REAL, closed_at REAL,
                    closed_by TEXT NOT NULL DEFAULT '', quiet_until REAL NOT NULL DEFAULT 0, pushed_at REAL,
                    push_tries INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE IF NOT EXISTS ops_checks (name TEXT PRIMARY KEY, last_at REAL NOT NULL, ok INTEGER NOT NULL,
                    note TEXT NOT NULL DEFAULT '');
                CREATE TABLE IF NOT EXISTS ops_link_looks (item_id TEXT PRIMARY KEY, last_at REAL NOT NULL, bad_since REAL);
            """)
            conn.commit()

    def _conn(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    # -- checks --

    def due(self, name: str, every: float) -> bool:
        """The last look is kept in the database: a restart does not ask everybody again."""
        with closing(self._conn()) as conn:
            row = conn.execute("SELECT last_at FROM ops_checks WHERE name=?", (name,)).fetchone()
        return row is None or self.clock() - row["last_at"] >= every - 5

    def look(self, name: str, check: Callable[[], Tuple[List[Found], Callable[[str], bool]]]) -> bool:
        """Run one check. It returns (wrong now, sure(key) = "I looked at this one"). A check that fails changes nothing."""
        ok, note = True, ""
        try:
            found, sure = check()
            self.apply(name, found, sure)
        except Exception as error:  # noqa: BLE001 - one check never stops the others
            ok, note = False, type(error).__name__
        with closing(self._conn()) as conn:
            conn.execute("INSERT OR REPLACE INTO ops_checks VALUES(?,?,?,?)", (name, self.clock(), int(ok), note))
            conn.commit()
        return ok

    def apply(self, name: str, found: List[Found], sure: Callable[[str], bool]) -> None:
        now = self.clock()
        keys = {f.key for f in found}
        with closing(self._conn()) as conn:
            conn.execute("BEGIN IMMEDIATE")
            old = {r["key"]: r for r in conn.execute("SELECT * FROM ops_alerts WHERE check_name=?", (name,))}
            for f in found:
                row = old.get(f.key)
                text = (f.level, f.title, f.todo, f.view, f.link, f.button, f.perm)
                if row is None:
                    state = "open" if f.looks <= 1 else "watch"
                    conn.execute("INSERT INTO ops_alerts(check_name, level, title, todo, view, link, button, perm, key, state,"
                                 " looks, first_at, last_at, opened_at) VALUES(?,?,?,?,?,?,?,?,?,?,1,?,?,?)",
                                 (name, *text, f.key, state, now, now, now if state == "open" else None))
                    continue
                conn.execute("UPDATE ops_alerts SET level=?, title=?, todo=?, view=?, link=?, button=?, perm=?, last_at=?,"
                             " looks=looks+1 WHERE key=?", (*text, now, f.key))
                worse = f.level == "red" and row["level"] != "red" and row["state"] == "open"
                opens = (row["state"] == "watch" and row["looks"] + 1 >= f.looks) or (row["state"] == "fixed" and f.looks <= 1)
                if row["state"] == "fixed" and not opens:
                    conn.execute("UPDATE ops_alerts SET state='watch', looks=1, first_at=? WHERE key=?", (now, f.key))
                if opens or worse:
                    conn.execute("UPDATE ops_alerts SET state='open', opened_at=?, closed_at=NULL, closed_by='',"
                                 " pushed_at=CASE WHEN ? AND pushed_at > ? THEN pushed_at ELSE NULL END,"
                                 " push_tries=0, first_at=CASE WHEN state='fixed' THEN ? ELSE first_at END WHERE key=?",
                                 (now, int(not worse), now - 6 * 3600, now, f.key))  # on and off again: told once in 6 h
            for key, row in old.items():
                if key in keys or row["state"] == "fixed" or not sure(key):
                    continue
                conn.execute("UPDATE ops_alerts SET state='fixed', looks=0, closed_at=?, closed_by='auto' WHERE key=?", (now, key))
            conn.execute("DELETE FROM ops_alerts WHERE state='fixed' AND closed_at < ?", (now - KEEP_DAYS * 86400,))
            conn.commit()

    # -- people --

    def list(self, can: Callable[[str], bool]) -> Dict[str, Any]:
        now = self.clock()
        with closing(self._conn()) as conn:
            rows = [dict(r) for r in conn.execute("SELECT * FROM ops_alerts WHERE opened_at IS NOT NULL AND state IN ('open','fixed','done')"
                                                  " ORDER BY level='red' DESC, opened_at DESC LIMIT 300")]
            checks = [dict(r) for r in conn.execute("SELECT * FROM ops_checks ORDER BY name")]
        rows = [r for r in rows if can(r["perm"])]
        shown = [{k: r[k] for k in ("id", "level", "title", "todo", "view", "link", "button", "state", "opened_at",
                                    "closed_at", "closed_by", "quiet_until")} for r in rows]
        live = [r for r in shown if r["state"] == "open"]
        return {"open": [r for r in live if r["quiet_until"] <= now], "later": [r for r in live if r["quiet_until"] > now],
                "fixed": [r for r in shown if r["state"] != "open" and (r["closed_at"] or 0) > now - 7 * 86400][:30],
                "checks": checks}

    def act(self, alert_id: int, what: str, who: str, can: Callable[[str], bool]) -> bool:
        """later = quiet for a day; done = a person says it is handled (it comes back only after it was right again)."""
        with closing(self._conn()) as conn:
            row = conn.execute("SELECT * FROM ops_alerts WHERE id=? AND state='open'", (alert_id,)).fetchone()
            manage = "finance:manage" if row is not None and row["perm"] == BILLS_PERM else "integrations:manage"
            if row is None or not can(row["perm"]) or not can(manage):
                return False
            if what == "later":
                conn.execute("UPDATE ops_alerts SET quiet_until=? WHERE id=?", (self.clock() + 86400, alert_id))
            else:
                conn.execute("UPDATE ops_alerts SET state='done', closed_at=?, closed_by=? WHERE id=?",
                             (self.clock(), who[:80], alert_id))
            conn.commit()
        return True

    def push(self, staff: List[Dict[str, Any]], allowed: Callable[[Any, str], bool], notify: Callable[..., int]) -> int:
        """Each open alert once to every staff phone that may see it; more than three at once = one message. Marked as told
        only when a phone really took it."""
        now = self.clock()
        hour = datetime.fromtimestamp(now, IST).hour
        night = hour >= QUIET[0] or hour < QUIET[1]
        with closing(self._conn()) as conn:
            rows = [dict(r) for r in conn.execute(
                "SELECT * FROM ops_alerts WHERE state='open' AND pushed_at IS NULL AND push_tries < ? AND quiet_until <= ?"
                " ORDER BY level='red' DESC, id", (PUSH_TRIES, now))]
        rows = [r for r in rows if r["level"] == "red" or not night]
        told, sent = set(), 0
        for person in staff:
            mine = [r for r in rows if allowed(person.get("permissions") or [], r["perm"])]
            if not mine:
                continue
            groups = [mine] if len(mine) > 3 else [[r] for r in mine]
            for group in groups:
                first, many = group[0], len(group) > 1
                count = notify(person["app_user_id"],
                               title=f"ASKODOX: {len(group)} హెచ్చరికలు" if many else ("🔴 " if first["level"] == "red" else "🟠 ") + first["title"],
                               body=" · ".join(r["title"] for r in group)[:170] if many else first["todo"][:170],
                               route="/admin/command-center",
                               event_key=f"ops:{first['id']}:{int(first['opened_at'] or 0)}:{first['push_tries']}:{len(group)}") or 0
                if count:
                    sent += int(count)
                    told.update(r["id"] for r in group)
        with closing(self._conn()) as conn:
            for r in rows:
                conn.execute("UPDATE ops_alerts SET push_tries=push_tries+1, pushed_at=? WHERE id=?",
                             (now if r["id"] in told else None, r["id"]))
            conn.commit()
        return sent


# ------------------------------------------------------------------------------------------------------------ checks --

def check_providers(rows: List[Dict[str, Any]]) -> Tuple[List[Found], Callable[[str], bool]]:
    """From API Health rows. Only a real good answer closes; after a restart nothing is known, so nothing closes."""
    found, live, balance = [], set(), set()
    words = {"billing_quota": ("{n}: డబ్బు / కోటా అయిపోయింది", "కంపెనీ పేజీలో రీఛార్జ్ చేయండి. అప్పటివరకు ఆ పని ఆగుతుంది.", "red", 1),
             "credential": ("{n}: కీ తీసుకోవట్లేదు", "కంపెనీ పేజీలో కొత్త కీ చేసి, Railway లో మార్చండి.", "red", 2),
             "rate_limit": ("{n}: ఒకేసారి ఎక్కువ అడుగుతున్నాం", "తగ్గకపోతే పెద్ద ప్లాన్ చూడండి.", "orange", 3),
             "downtime": ("{n}: పని చేయట్లేదు", "కొంతసేపట్లో మళ్ళీ చూస్తాం. తగ్గకపోతే కంపెనీ స్టేటస్ పేజీ చూడండి.", "orange", 3)}
    for r in rows:
        name, label = r["provider"], str(r["label"]).split(" (")[0]
        if r["state"] == "LIVE":
            live.add(f"api:{name}:")
        kind = r.get("failure_type")
        if kind in words:
            title, todo, level, looks = words[kind]
            found.append(Found(f"api:{name}:{kind}", level, title.format(n=label), todo, link=r["dashboard_url"],
                               button="Company page", looks=looks))
            live.add(f"api:{name}:")  # another kind of trouble on the same company is over
        left = (r.get("credits") or {}).get("remaining_pct")
        if left is None:
            continue
        balance.add(f"low:{name}")
        if left <= 20 and kind != "billing_quota":
            guess = " (అంచనా)" if r["credits"].get("source") == "estimate" else ""
            found.append(Found(f"low:{name}", "red" if left <= 5 else "orange", f"{label}: {left:.0f}% మాత్రమే మిగిలింది{guess}",
                               "అయిపోకముందే కంపెనీ పేజీలో రీఛార్జ్ చేయండి.", link=r["dashboard_url"], button="Company page"))
    return found, lambda key: key in balance or any(key.startswith(p) for p in live)


def check_builds(http: Any, repo: str, now: float) -> Tuple[List[Found], Callable[[str], bool]]:
    """GitHub's own public answer: the newest run that really finished. Cancelled / skipped runs say nothing."""
    found, seen = [], set()
    for file, (words, branch) in WORKFLOWS.items():
        params = {"per_page": 15, "status": "completed", **({"branch": branch} if branch else {})}
        answer = http.get(f"https://api.github.com/repos/{repo}/actions/workflows/{file}/runs", params=params,
                          headers={"Accept": "application/vnd.github+json"}, timeout=10)
        if answer.status_code in (403, 429):
            break  # asked too much: the next hour looks again
        if answer.status_code != 200:
            continue
        runs = (answer.json() or {}).get("workflow_runs") or []
        run = next((r for r in runs if r.get("conclusion") in ("success", "failure", "timed_out", "startup_failure")), None)
        seen.add(f"build:{file}:")
        if run is None or run["conclusion"] == "success":
            continue
        try:
            age = now - datetime.fromisoformat(str(run.get("updated_at")).replace("Z", "+00:00")).timestamp()
        except ValueError:
            age = 0
        if age > 7 * 86400:
            continue
        server = file == "uptime.yml"
        found.append(Found(f"build:{file}:{run.get('id')}", "red" if server else "orange",
                           "సర్వర్ జవాబు ఇవ్వలేదు" if server else f"{words} ఫెయిల్ అయింది",
                           "సర్వర్ పేజీ తెరుచుకుంటుందో చూడండి, Claude కి చెప్పండి." if server
                           else "Claude కి 'బిల్డ్ ఫెయిల్ అయింది, చూడు' అని చెప్పండి. పాత యాప్ పని చేస్తూనే ఉంటుంది.",
                           link=str(run.get("html_url") or "") if str(run.get("html_url") or "").startswith("https://github.com/") else "",
                           button="GitHub లో చూడండి"))
    if not seen:
        raise LookupError("no answer")  # shown as "could not look", never as fine
    return found, lambda key: any(key.startswith(p) for p in seen)


_LIVE = "deleted_at IS NULL AND active=1 AND COALESCE(review_status,'LIVE')='LIVE'"


def check_expiry(db_path: str, now: float) -> Tuple[List[Found], Callable[[str], bool]]:
    """LIVE items whose own end date has passed (they are out of the results) or comes in 3 days."""
    stamp = lambda t: datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S")  # noqa: E731
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        rows = conn.execute(f"SELECT title, substr(expires_at,1,19) FROM affiliate_products WHERE {_LIVE} AND expires_at GLOB"
                            " '20[0-9][0-9]-*' AND substr(expires_at,1,19) <= ?", (stamp(now + 3 * 86400),)).fetchall()
    over = [r for r in rows if r[1] < stamp(now)]
    soon = [r for r in rows if r[1] >= stamp(now)]
    out = []
    if over:
        out.append(Found("aff:over", "orange", f"{len(over)} ఐటమ్స్ గడువు అయిపోయింది", "ఇవి వెతికితే కనిపించవు: "
                         + ", ".join(str(r[0])[:30] for r in over[:3]) + ". కొత్త తేదీ పెట్టండి లేదా తీసేయండి.", view="affproducts"))
    if soon:
        out.append(Found("aff:soon", "orange", f"{len(soon)} ఐటమ్స్ గడువు 3 రోజుల్లో అయిపోతుంది",
                         ", ".join(str(r[0])[:30] for r in soon[:3]), view="affproducts"))
    return out, lambda key: True


def page_to_check(page: str, affiliate: str) -> bool:
    """Only a store's own product page. A commission link is never opened by us: stores treat that as a false click."""
    url = urlparse(str(page or "").strip())
    return (url.scheme == "https" and bool(STORE_HOST.search((url.hostname or "").lower())) and bool(url.path.strip("/"))
            and str(page).strip() != str(affiliate or "").strip() and not _AFFILIATE_MARKS.search(str(page)))


def check_pages(store: OpsAlerts, http: Any, *, limit: int = 10) -> Tuple[List[Found], Callable[[str], bool]]:
    """A few product pages each time: gone (404 / 410) on two looks at least 20 hours apart. Blocked / odd = not known."""
    now = store.clock()
    with closing(store._conn()) as conn:
        rows = conn.execute(f"SELECT p.id, p.title, COALESCE(NULLIF(p.canonical_url,''), p.original_product_url) page, p.affiliate_url,"
                            " l.bad_since, l.last_at FROM affiliate_products p LEFT JOIN ops_link_looks l ON l.item_id=CAST(p.id AS TEXT)"
                            f" WHERE {_LIVE.replace('deleted_at', 'p.deleted_at')} ORDER BY COALESCE(l.last_at, 0)").fetchall()
    good = [r for r in rows if page_to_check(r["page"], r["affiliate_url"])]
    looked = [r for r in good if (r["last_at"] or 0) < now - 20 * 3600][:limit]
    for r in looked:
        bad: Optional[float] = r["bad_since"]
        try:
            with http.stream("GET", r["page"], timeout=6, follow_redirects=False) as answer:
                code = answer.status_code
            bad = (bad or now) if code in (404, 410) else None if code == 200 else bad
        except Exception:
            pass
        with closing(store._conn()) as conn:
            conn.execute("INSERT OR REPLACE INTO ops_link_looks VALUES(?,?,?)", (str(r["id"]), now, bad))
            conn.commit()
    live = {str(r["id"]): str(r["title"]) for r in good}
    with closing(store._conn()) as conn:
        gone = [live[r["item_id"]] for r in conn.execute("SELECT * FROM ops_link_looks WHERE bad_since IS NOT NULL AND last_at - bad_since >= 72000")
                if r["item_id"] in live]
    found = [Found("aff:gone", "orange", f"{len(gone)} ఐటమ్స్ పేజీ స్టోర్‌లో లేదు", ", ".join(t[:30] for t in gone[:3])
                   + ": కొత్త లింక్ పెట్టండి లేదా తీసేయండి.", view="affproducts")] if gone else []
    return found, lambda key: True


def check_errors(now: float) -> Tuple[List[Found], Callable[[str], bool]]:
    found = []
    for key, count in errors_now(now).items():
        if count < ERROR_MIN:
            continue
        where, _, place = key.partition(":")
        found.append(Found("err:" + key, "red" if count >= 25 else "orange",
                           f"{'App' if where == 'app' else 'Server'} ఎర్రర్ గంటలో చాలాసార్లు: {place}",
                           "ఈ పేజీ కొందరికి పని చేయట్లేదు. Claude కి ఈ పేరు చెప్పండి, సరిచేస్తుంది.", view="incidents"))
    return found, lambda key: True


def _mb(size: float) -> str:
    return f"{size / volume.MB / 1024:.1f} GB" if size >= 1024 * volume.MB else f"{size / volume.MB:.0f} MB"


# What a folder on the disk is called for the owner.
PARTS = {"database": "bills, orders (database)", "wal": "database పని ఫైల్", "video_uploads": "వీడియోలు", "tts_cache": "మాటల ఆడియో",
         "answer_pictures": "చాట్ బొమ్మలు, కథలు", "own_pet_videos": "పెట్ వీడియోలు", "item_reels": "items వీడియోలు", "staff_uploads": "items ఫోటోలు",
         "photo_videos": "ఫోటో వీడియోలు", "print_files": "print ఫైల్స్"}


def check_disk(disk: Dict[str, Any], memory: Optional[int] = None) -> Tuple[List[Found], Callable[[str], bool]]:
    """Everything is on one small disk: when it is full, no shop can save a bill. So the owner hears it long before."""
    found = []
    if disk["free_pct"] < 25:
        most = ", ".join(f"{PARTS.get(name, name)} {_mb(size)}" for name, size in list(disk["parts"].items())[:3])
        red = disk["free_pct"] < 10
        found.append(Found("disk:low", "red" if red else "orange",
                           f"Server disk నిండుతోంది: {_mb(disk['free'])} మాత్రమే ఖాళీ ({disk['free_pct']:.0f}%)",
                           ("నిండితే ఏ షాపూ బిల్ చేయలేదు. " if red else "") + f"ఎక్కువ ఉన్నవి: {most}. Railway లో volume size పెంచండి, Claude కి చెప్పండి.",
                           link="https://railway.com/dashboard", button="Railway తెరవండి"))
    if memory is not None and memory < 150 * volume.MB:
        found.append(Found("memory:low", "orange", f"Server memory తక్కువగా ఉంది: {_mb(max(0, memory))} మిగిలింది",
                           "ఇలాగే ఉంటే server ఆగి మళ్ళీ మొదలవుతుంది. Railway లో memory పెంచండి, Claude కి చెప్పండి.",
                           link="https://railway.com/dashboard", button="Railway తెరవండి", looks=2))
    return found, lambda key: key == "disk:low" or (key == "memory:low" and memory is not None)


def check_slow(slow: Dict[str, float]) -> Tuple[List[Found], Callable[[str], bool]]:
    return [Found("slow:" + page, "orange", f"పేజీ నెమ్మదిగా వస్తోంది: {page}", f"కొందరికి {seconds:.0f} సెకన్లు పడుతోంది. Claude కి ఈ పేరు చెప్పండి.",
                  view="incidents", looks=2) for page, seconds in slow.items() if seconds > SLOW_S], lambda key: True


# The work that goes on by itself: what the owner knows it as.
JOBS = {"db_backup": "backup", "media_store": "వీడియోలు bucket కి పంపడం", "tidy_up": "పాతవి తీసేయడం", "dispatch_tick": "delivery / ride అడగడం",
        "payalert_missed": "payment sound", "dues_followup": "బాకీ గుర్తు చేయడం", "night_reports": "రాత్రి రిపోర్ట్", "reel_machine": "ఆటో రీల్స్",
        "due_reminders": "గుర్తు చేయడం", "desk_escalate": "కొత్త order చెప్పడం", "care_tick": "order సాయం", "online_plans": "నెల plans"}


def check_jobs(results: Dict[str, Any]) -> Tuple[List[Found], Callable[[str], bool]]:
    """Reminders, reports, backups ...: a job that stopped with an error two looks in a row."""
    bad = {name: str(r["error"]) for name, r in list(results.items()) if isinstance(r, dict) and r.get("error")}
    return [Found(f"job:{name}", "orange", f"వెనక జరిగే పని ఆగింది: {JOBS.get(name, name)}",
                  f"తనంతట తను జరగాల్సిన పని జరగట్లేదు ({name}: {error}). Claude కి ఇది చెప్పండి.", view="incidents", looks=2)
            for name, error in bad.items()], lambda key: key.partition(":")[2] in results


PAID = {"say": "మాట్లాడే voice", "say_short": "చిన్న మాటల voice", "pay": "payment sound voice", "guide": "కొత్త page మాటల voice",
        "listen": "మాట వినడం", "read": "ఫోటో చదవడం", "search": "web లో వెతకడం", "map": "map", "ask": "AI జవాబులు", "deep": "పెద్ద AI పనులు"}


def check_paid(reached: List[str]) -> Tuple[List[Found], Callable[[str], bool]]:
    """All guests together asked for more paid work than an hour or a day allows (paid_guard.py): a flood, or really many people."""
    return [Found(f"paid:{job}", "orange", f"Sign in చేయని వాళ్ళు చాలా వాడారు: {PAID.get(job, job)}",
                  "ఖర్చు పెరగకుండా వాళ్ళకి కాసేపు ఆపాం; sign in చేసినవాళ్ళకి మామూలుగా ఉంది. నిజంగా కొత్తవాళ్ళు వస్తే Claude కి చెప్పండి, పెంచుతుంది.",
                  view="usage") for job in reached], lambda key: True


def check_site_key(state: Optional[Dict[str, bool]]) -> Tuple[List[Found], Callable[[str], bool]]:
    """askodox.com hands its visitors on without the shared key (rate_limit.py): all of them then count as one person."""
    if not state:
        return [], lambda key: True
    which = ("server లో అది లేదు" if not state.get("server") else "website లో అది లేదు" if not state.get("site") else
             "రెండిట్లో వేరువేరుగా ఉంది")
    return [Found("site_key", "orange", "askodox.com కి వచ్చేవాళ్ళందరూ ఒక్కరిలా లెక్కపడుతున్నారు",
                  f"Railway లో server కి, website కి ASKODOX_PROXY_KEY ఒకటే ఉండాలి; ఇప్పుడు {which}. Claude కి చెప్పండి, సరిచేస్తుంది.")], lambda key: True


def check_crowd(now: Optional[Dict[str, Any]], day: str) -> Tuple[List[Found], Callable[[str], bool]]:
    """serve.py opened more of the server by itself because people came. Good news, told once a day each: the line stays
    until the next day is over, so opening and closing again is not told again and a night's news still comes at seven."""
    running, most = int((now or {}).get("running") or 1), int((now or {}).get("most") or 1)
    found = []
    if running >= 2:
        found.append(Found(f"crowd:more:{day}", "orange", "చాలామంది ఒకేసారి వచ్చారు: server రెండోది తెరిచింది",
                           "మంచి విషయం, ఏమీ చేయక్కర్లేదు: అందరికీ త్వరగా వచ్చేలా తనే తెరుచుకుంది, జనం తగ్గాక తనే మూసుకుంటుంది.", view="usage"))
    if running >= most > 1:
        found.append(Found(f"crowd:most:{day}", "red", f"Server తెరవగలిగినన్నీ తెరిచింది ({most})",
                           "ఇంకా ఎక్కువమంది వస్తే నెమ్మదిస్తుంది. Railway లో CPU, memory పెంచండి, Claude కి చెప్పండి.",
                           link="https://railway.com/dashboard", button="Railway తెరవండి"))
    before = (datetime.fromisoformat(day) - timedelta(days=1)).date().isoformat()
    return found, lambda key: key.rpartition(":")[2] < before


def check_backup(status: Dict[str, Any], now: float) -> Tuple[List[Found], Callable[[str], bool]]:
    last = status.get("last_ok") or {}
    at = last.get("at")
    try:
        when = float(at) if isinstance(at, (int, float)) else datetime.fromisoformat(str(at).replace("Z", "+00:00")).timestamp()
    except (TypeError, ValueError):
        when = 0.0
    if not status.get("recent"):
        return [], lambda key: False  # this server never made one (a test server): nothing to say
    if now - when < 14 * 3600:  # one every six hours: two in a row did not work
        return [], lambda key: True
    return [Found("backup:late", "red", "బ్యాకప్ కావడం లేదు", f"{(now - when) / 3600:.0f} గంటలుగా కొత్త బ్యాకప్ లేదు. Claude కి చెప్పండి."
                  if when else "ఒక్క బ్యాకప్ కూడా కాలేదు. Claude కి చెప్పండి.", view="testreset",
                  button="చూడండి")], lambda key: True


def check_bills(bills: Any) -> Tuple[List[Found], Callable[[str], bool]]:
    today = bills.today()
    this, last = today.isoformat()[:7], (today.replace(day=1) - timedelta(days=1)).isoformat()[:7]
    data = bills.month(this)
    found = [Found(f"bills:missing:{this}:{m['vendor']}", "orange", f"{m['vendor']} బిల్ ఇంకా రాలేదు",
                   f"ప్రతి నెల {m['usual_day']}వ తేదీ దగ్గర వచ్చేది. కంపెనీ పేజీలో PDF తీసుకుని పెట్టండి.", view="ownbills",
                   perm=BILLS_PERM) for m in data["missing"]]
    if today.day <= 10:
        old = bills.month(last)
        if old["count"]:
            left = old["count"] - old["ready"] + len(old["missing"])
            found.append(Found(f"bills:month:{last}", "orange", f"{last} బిల్లులు GST కి " + ("సిద్ధం" if not left else f"సిద్ధం చేయాలి ({left} చూడాలి)"),
                               "నెల ఫైల్ డౌన్‌లోడ్ చేసి CA కి పంపండి." if not left else "మిగిలినవి సరిచూసి, నెల ఫైల్ CA కి పంపండి.",
                               view="ownbills", perm=BILLS_PERM))
    return found, lambda key: True


def ops_alerts(container: Any) -> OpsAlerts:
    found = getattr(container, "ops_alerts", None)
    if found is None:
        found = container.ops_alerts = OpsAlerts(container.settings.database_path)
    return found


def _memory_left() -> Optional[int]:
    try:
        from serve import memory_left

        return memory_left()
    except Exception:
        return None


def look_at_machine(container: Any, store: OpsAlerts) -> None:
    """The server itself: disk, memory, slow pages, work that stopped, floods, and how many of it run."""
    from app.services import app_starts, paid_guard, rate_limit, start_check

    db = container.settings.database_path

    def disk() -> Tuple[List[Found], Callable[[str], bool]]:
        picture = volume.picture_of(db)
        print("ASKODOX DISK free_mb=%d free_pct=%s %s" % (picture["free"] // volume.MB, picture["free_pct"], " ".join(
            f"{name}_mb={size // volume.MB}" for name, size in picture["parts"].items())), flush=True)
        return check_disk(picture, _memory_left())

    store.look("disk", disk)
    store.look("slow", lambda: check_slow(slow_now(store.clock())))
    store.look("jobs", lambda: check_jobs(dict(getattr(getattr(container, "periodic_jobs", None), "last_results", None) or {})))
    store.look("start", start_check.check)
    store.look("starts", app_starts.check)
    store.look("paid", lambda: check_paid(paid_guard.reached()))
    store.look("site_key", lambda: check_site_key(rate_limit.site_key()))
    store.look("crowd", lambda: check_crowd(shared_memory.shared().get("processes", "now"),
                                            datetime.fromtimestamp(store.clock(), IST).date().isoformat()))


def run(container: Any) -> Dict[str, Any]:
    """All checks that are due, then the push. Only one run at a time."""
    import httpx

    from app.api.routes.affiliate_catalog import catalog
    from app.api.routes.command_center import command_center
    from app.services import api_billing, auto_backup
    from app.services import governance as gov
    from app.services.own_bills import own_bills
    from app.services.push_service import push_service

    store = ops_alerts(container)
    if not store._running.acquire(blocking=False):
        return {"skipped": "running"}
    try:
        db = container.settings.database_path
        # A busy database here stopped every alert, also the one about the backup (full audit 2026-12-28).
        for first in (lambda: own_bills(container).read_waiting(), lambda: catalog(container)):  # catalog: its table on a new server
            try:
                first()
            except Exception as error:  # noqa: BLE001
                print(f"ASKODOX OPS ALERTS: before the checks {type(error).__name__}", flush=True)

        def ask_elevenlabs() -> Tuple[List[Found], Callable[[str], bool]]:
            if not api_billing.refresh_elevenlabs():  # only fetches the number; "providers" below judges it
                raise LookupError("no answer")
            return [], lambda key: False

        if store.due("elevenlabs", 3600):
            store.look("elevenlabs", ask_elevenlabs)
        look_at_machine(container, store)
        store.look("providers", lambda: check_providers(api_billing.overview(container, db)["providers"]))
        store.look("errors", lambda: check_errors(store.clock()))
        store.look("bills", lambda: check_bills(own_bills(container)))
        store.look("backup", lambda: check_backup(auto_backup.status(db), store.clock()))
        from app.services import answer_again, answer_checker, app_checks
        from app.services.trip_safety import check_trips

        store.look("answers", lambda: answer_checker.found_wrong(db))  # what the answer checker found and nobody has answered
        store.look("answers_back", lambda: answer_again.found_back(db))  # a repaired mistake that is there again
        store.look("trips", lambda: check_trips(db))  # SOS / unanswered ride checks / many unpaid fees
        with httpx.Client() as http:
            if store.due("builds", 3600):
                store.look("builds", lambda: check_builds(http, os.getenv("ASKODOX_GITHUB_REPO", "podx-bot/askodox"), store.clock()))
            if store.due("checks", 21600):  # what the nightly page robot and tests found, for the company's tester and designer
                store.look("checks", lambda: app_checks.found(db, http))
            if store.due("expiry", 21600):
                store.look("expiry", lambda: check_expiry(db, store.clock()))
            if store.due("pages", 21600):
                store.look("pages", lambda: check_pages(store, http))
        staff = [s for s in command_center(container).list_staff() if s.get("active") and s.get("app_user_id")]
        return {"pushed": store.push(staff, gov.has_permission, push_service(container).notify)}
    finally:
        store._running.release()


def run_soon(container: Any) -> Dict[str, Any]:
    """From the periodic runner: pages on the internet are slow, so the work has its own thread."""
    threading.Thread(target=_quiet_run, args=(container,), name="ops-alerts", daemon=True).start()
    return {"started": True}


def _quiet_run(container: Any) -> None:
    try:
        run(container)
    except Exception as error:  # noqa: BLE001
        print(f"ASKODOX OPS ALERTS: {type(error).__name__}", flush=True)
