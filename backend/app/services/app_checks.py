"""What the app's own nightly checks found (GitHub), kept here for the company's tester and designer (company_team_facts.py).

The robot that opens every page (``screen-audit.yml``) and the test runs already work every night, but their result stayed on GitHub where
the owner never looks. Read every six hours: public answers only, no key, no person's data. Not reached = the older result
stays and says its day; nothing is ever made up.
"""
from __future__ import annotations

import json
import os
import re
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

REPO = "podx-bot/askodox"
# workflow -> what it is called to the owner
TESTS: Dict[str, str] = {
    "flutter-ci.yml": "యాప్ పరీక్షలు", "backend-tests.yml": "సర్వర్ పరీక్షలు", "screen-audit.yml": "ప్రతి పేజీ తెరిచి చూసే పరీక్ష",
    "demo-world.yml": "నమూనా షాపుల పరీక్ష", "chat-quality.yml": "చాట్ జవాబుల పరీక్ష",
}
AUDIT = "screen-audit.yml"
LAW = "legal-ready.yml"  # tool/legal_ready.py: read by the law agent alone, not one of the tester's
MAX_REPORT = 6 * 1024 * 1024
OLD_DAYS = 8  # an older result says nothing about today's app
# kinds of the page robot's report (test/audit/screen_audit_test.dart)
BROKEN = ("error", "overflow", "overlap", "offscreen", "no_eye_bar", "box_no_name", "no_label")
LOOKS = {"small_tap": "బటన్ చిన్నగా ఉంది", "low_contrast": "అక్షరాలు వెలిసినట్టు ఉన్నాయి", "bar_covers": "కింది చాట్ బాక్స్ ఏదో కప్పేస్తోంది"}

_SCHEMA = "CREATE TABLE IF NOT EXISTS app_checks (name TEXT PRIMARY KEY, body TEXT NOT NULL, at TEXT NOT NULL)"


def _keep(db: str, name: str, body: Any) -> None:
    with closing(sqlite3.connect(db, timeout=15, isolation_level=None)) as conn:
        conn.execute(_SCHEMA)
        conn.execute("INSERT INTO app_checks(name, body, at) VALUES(?, ?, ?) ON CONFLICT(name) DO UPDATE SET body = excluded.body, at = excluded.at",
                     (name, json.dumps(body, ensure_ascii=False), datetime.now(timezone.utc).isoformat()))


def kept(db: str, name: str) -> Any:
    with closing(sqlite3.connect(db, timeout=10)) as conn:
        try:
            row = conn.execute("SELECT body FROM app_checks WHERE name = ?", (name,)).fetchone()
        except sqlite3.OperationalError:
            return None
    try:
        return json.loads(row[0]) if row else None
    except ValueError:
        return None


def sum_up(report: Dict[str, Any]) -> Dict[str, Any]:
    """The robot's long report as counts: {"pages", "kinds": {kind: pages}, "worst": [{"route", "kinds"}]}. A page that is there only to
    send people on (an old address, the staff console without a sign-in) is not a fault."""
    kinds: Dict[str, set] = {}
    by_page: Dict[str, Dict[str, int]] = {}
    sent_on = set()
    for row in report.get("results") or []:
        route = str(row.get("route") or "")
        found = [str(p.get("kind") or "") for p in row.get("problems") or [] if isinstance(p, dict)]
        if "redirected" in found:
            sent_on.add(route)
        for kind in found:
            if kind in BROKEN or kind in LOOKS:
                by_page.setdefault(route, {})
                by_page[route][kind] = by_page[route].get(kind, 0) + 1
    by_page = {r: k for r, k in by_page.items() if r not in sent_on and not r.startswith("/admin")}
    for route, have in by_page.items():
        for kind in have:
            kinds.setdefault(kind, set()).add(route)
    worst = sorted(by_page.items(), key=lambda kv: (-sum(n for k, n in kv[1].items() if k in BROKEN), -sum(kv[1].values()), kv[0]))
    return {"pages": int(report.get("routes") or 0), "kinds": {k: len(v) for k, v in kinds.items()},
            "worst": [{"route": r, "kinds": k} for r, k in worst[:40]]}


def fetch(db: str, http: Any) -> Dict[str, Any]:
    """Every part on its own: one that does not answer leaves what is kept."""
    repo = os.getenv("ASKODOX_GITHUB_REPO", REPO)
    runs: List[Dict[str, Any]] = []
    for file in (*TESTS, LAW):
        try:
            answer = http.get(f"https://api.github.com/repos/{repo}/actions/workflows/{file}/runs",
                              params={"per_page": 10, "status": "completed", "branch": "main"}, headers={"Accept": "application/vnd.github+json"},
                              timeout=10)
            if answer.status_code != 200:
                continue
            found = [r for r in (answer.json() or {}).get("workflow_runs") or [] if r.get("conclusion") in ("success", "failure", "timed_out")]
        except Exception as error:  # noqa: BLE001
            print(f"ASKODOX APP CHECKS: {file} {type(error).__name__}", flush=True)
            continue
        if found:
            run = found[0]
            runs.append({"file": file, "ok": run["conclusion"] == "success", "at": str(run.get("updated_at") or ""), "number": int(run.get("run_number") or 0)})
    if runs:
        _keep(db, "runs", runs)
    audit = next((r for r in runs if r["file"] == AUDIT), None)
    have = kept(db, "audit") or {}
    if audit and audit["number"] and audit["number"] != have.get("number"):
        try:
            answer = http.get(f"https://github.com/{repo}/releases/download/screen-audit-{audit['number']}/report.json",
                              timeout=20, follow_redirects=True)
            if answer.status_code == 200 and len(answer.content) <= MAX_REPORT:
                _keep(db, "audit", {**sum_up(answer.json()), "number": audit["number"], "at": audit["at"]})
        except Exception as error:  # noqa: BLE001
            print(f"ASKODOX APP CHECKS: report {type(error).__name__}", flush=True)
    return {"runs": len(runs)}


def found(db: str, http: Any) -> Any:
    """For the hourly watcher (ops_alerts.py): it only fetches; what it finds is for the tester and the designer, not an alarm."""
    if not fetch(db, http)["runs"]:
        raise LookupError("no answer")
    return [], lambda _key: False


def fresh(at: str, now: datetime) -> Optional[int]:
    """Whole days since it ran, or None when it is too old (or has no time) to say anything about today's app."""
    if not re.match(r"\d{4}-\d\d-\d\dT", at or ""):
        return None
    then = datetime.fromisoformat(at.replace("Z", "+00:00"))
    then = then if then.tzinfo else then.replace(tzinfo=timezone.utc)
    age = now.astimezone(timezone.utc) - then
    return None if age > timedelta(days=OLD_DAYS) else max(0, age.days)
