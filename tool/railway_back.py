#!/usr/bin/env python3
"""Brings the last good server version back through Railway's public API (full audit 2026-12-28).

    python3 tool/railway_back.py --bad <commit> [--only-look]

Needs RAILWAY_PROJECT_TOKEN: a PROJECT token of the production environment (Railway -> the project -> Settings ->
Tokens). It opens nothing outside that one environment and is never printed. Without it: exit 5, nothing is changed.

"Good" = the watch after its own deploy ended green (GitHub keeps that verdict on the commit). A version whose watch was
red is never chosen. When no watched version is left to go back to, the newest one that nobody called bad is taken.
Railway keeps old versions only for some days (its `canRollback` says so) and brings back that version's variables too.

Ends with 0 = the good version is back and well, 1 = could not or it is not well, 5 = no token.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request
from typing import Any, Callable, Dict, List, NamedTuple, Optional

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import live_check  # noqa: E402
import tell_owner  # noqa: E402

RAILWAY = "https://backboard.railway.com/graphql/v2"
SERVICE = "podx-ai-connect"
WATCH_JOB = "after-deploy"  # the job name in .github/workflows/after-deploy.yml = the verdict on a commit
RAN = {"SUCCESS", "REMOVED", "REMOVING", "SLEEPING"}  # it was live once; FAILED / CRASHED never were or fell over
NEVER_BEGAN = {"SKIPPED", "NEEDS_APPROVAL"}

WHERE = "query { projectToken { projectId environmentId } }"
LIST = """query ($input: DeploymentListInput!, $first: Int) {
  deployments(input: $input, first: $first) {
    edges { node { id status createdAt canRollback meta service { name } } }
  }
}"""
BACK = "mutation ($id: String!) { deploymentRollback(id: $id) }"


class Version(NamedTuple):
    id: str
    commit: str
    status: str
    created: str
    can: bool


def railway(query: str, variables: Optional[dict] = None) -> Dict[str, Any]:
    request = urllib.request.Request(
        RAILWAY, data=json.dumps({"query": query, "variables": variables or {}}).encode("utf-8"),
        headers={"Project-Access-Token": os.environ["RAILWAY_PROJECT_TOKEN"].strip(),
                 "Content-Type": "application/json", "User-Agent": "askodox-watch"})
    try:
        with urllib.request.urlopen(request, timeout=30) as answer:  # noqa: S310 (fixed https address)
            said = json.loads(answer.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        raise RuntimeError(f"Railway answered {error.code}") from None
    if said.get("errors"):
        raise RuntimeError("Railway refused: " + "; ".join(str(e.get("message"))[:200] for e in said["errors"][:3]))
    return said.get("data") or {}


def versions(ask: Callable[..., Dict[str, Any]] = railway, service: str = SERVICE) -> List[Version]:
    """This service's deployments, newest first."""
    where = ask(WHERE)["projectToken"]
    data = ask(LIST, {"input": {"projectId": where["projectId"], "environmentId": where["environmentId"]}, "first": 100})
    out = []
    for edge in data["deployments"]["edges"]:
        node = edge["node"]
        if (node.get("service") or {}).get("name") != service:
            continue
        meta = node.get("meta") or {}
        out.append(Version(node["id"], str(meta.get("commitHash") or ""), node["status"], node["createdAt"],
                           bool(node.get("canRollback"))))
    return sorted(out, key=lambda v: v.created, reverse=True)


def verdict(commit: str, ask: tell_owner.Ask = tell_owner.github) -> str:
    """good / bad / unknown: what the watch after that commit's own deploy said."""
    try:
        runs = (ask("GET", f"/commits/{commit}/check-runs?check_name={WATCH_JOB}&per_page=20", None) or {}).get("check_runs") or []
    except OSError:  # GitHub is away: people should not wait for that
        return "unknown"
    said = {run.get("conclusion") for run in runs}
    return "bad" if "failure" in said else "good" if "success" in said else "unknown"


def choose(found: List[Version], bad: str, judge: Callable[[str], str]) -> Optional[Version]:
    """The version to go back to. None = the bad one is not what runs now, or nothing can be brought back."""
    # a version that never got well is FAILED at Railway, and the one before it is stopped already: it counts as the newest
    began = [v for v in found if v.status not in NEVER_BEGAN]
    if not began or began[0].commit != bad:
        return None  # somebody already put another version there
    older, seen = [], {bad}
    for version in began[1:]:
        if version.commit and version.commit not in seen and version.can and version.status in RAN:
            seen.add(version.commit)
            older.append(version)
    second: Optional[Version] = None
    for version in older[:12]:
        said = judge(version.commit)
        if said == "good":
            return version
        if said == "unknown" and second is None:
            second = version
    return second


def bring_back(bad: str, *, only_look: bool = False, ask: Callable[..., Dict[str, Any]] = railway,
               judge: Callable[[str], str] = verdict, sleep: Callable[[float], None] = time.sleep,
               live: Callable[[], str] = live_check.live_commit, look: Callable[[], List[str]] = live_check.look) -> int:
    try:
        found = versions(ask)
        if only_look:
            bad = next((v.commit for v in found if v.status not in NEVER_BEGAN), "")
        version = choose(found, bad, judge)
    except (RuntimeError, KeyError, TypeError, OSError) as error:
        print(f"Railway could not be asked: {error}")
        return 1
    if version is None:
        print("There is no version to go back to: another one runs already, or Railway keeps no older one.")
        return 1
    print(f"Going back to {version.commit[:12]} of {version.created[:16]}")
    if only_look:
        print("Only looked: nothing was changed.")
        return 0
    try:
        done = ask(BACK, {"id": version.id}).get("deploymentRollback")
    except (RuntimeError, OSError) as error:
        print(f"Railway did not go back: {error}")
        return 1
    if not done:
        print("Railway did not go back.")
        return 1
    for _ in range(45):  # 15 minutes at most
        sleep(20)
        if live_check.same(live(), version.commit):
            wrong = look()
            if wrong:
                sleep(30)
                wrong = look()
            print("\n".join(wrong) or f"{version.commit[:12]} is back and all pages answer.")
            return 1 if wrong else 0
    print(f"{version.commit[:12]} was asked back but does not answer yet: look at Railway.")
    return 1


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--bad", default="")
    parser.add_argument("--only-look", action="store_true", help="say what it would go back to, change nothing")
    args = parser.parse_args(argv)
    if not os.environ.get("RAILWAY_PROJECT_TOKEN", "").strip():
        print("The repository secret RAILWAY_PROJECT_TOKEN is not there: nothing was changed, go back by hand.")
        return 5
    if not args.only_look and len(args.bad) != 40:
        parser.error("--bad needs the full commit id")
    return bring_back(args.bad, only_look=args.only_look)


if __name__ == "__main__":
    sys.exit(main())
