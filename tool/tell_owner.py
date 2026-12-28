#!/usr/bin/env python3
"""One open GitHub issue per trouble, so the owner gets ONE mail when it starts and one when it is over.

Why not "the run fails and GitHub mails": GitHub mails only the account that started a run. A run started by the clock or
by another run belongs to a robot, so nobody hears of it (full audit 2026-12-28). An issue in the owner's own repository
does reach him, and an issue that is still open is not opened again.

    python3 tool/tell_owner.py open  --topic server-down --title "..." --text "..."
    python3 tool/tell_owner.py close --topic server-down --text "..."

Needs GITHUB_REPOSITORY and GH_TOKEN (permission `issues: write`). Everybody can read these issues: never a name, a
number, a token or a customer's words in them. Standard library only.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.request
from typing import Any, Callable, List, Optional

Ask = Callable[[str, str, Optional[dict]], Any]


def github(method: str, path: str, body: Optional[dict] = None) -> Any:
    """One signed GitHub call. `path` starts after /repos/<owner>/<name>."""
    request = urllib.request.Request(
        f"{os.environ.get('GITHUB_API_URL', 'https://api.github.com')}/repos/{os.environ['GITHUB_REPOSITORY']}{path}",
        method=method, data=None if body is None else json.dumps(body).encode("utf-8"),
        headers={"Authorization": f"Bearer {os.environ['GH_TOKEN']}", "Accept": "application/vnd.github+json",
                 "Content-Type": "application/json", "User-Agent": "askodox-watch"})
    with urllib.request.urlopen(request, timeout=30) as answer:  # noqa: S310 (fixed https address)
        text = answer.read().decode("utf-8")
    return json.loads(text) if text else None


def _mark(topic: str) -> str:
    """Invisible in the issue. A label would not do: GitHub drops one it may not set, without a word."""
    return f"<!-- askodox-watch: {topic} -->"


def _owner() -> str:
    return os.environ.get("GITHUB_REPOSITORY", "/").split("/")[0]


def open_issues(topic: str, ask: Ask = github) -> List[dict]:
    """Only those this program wrote (the robot of our workflows, or the owner by hand). The repository is public: anybody
    can write an issue with our mark in it, and "one is open already" would then keep a dead server quiet."""
    found = ask("GET", "/issues?state=open&per_page=100", None) or []
    return [issue for issue in found if "pull_request" not in issue and _mark(topic) in (issue.get("body") or "")
            and (issue.get("user") or {}).get("login") in ("github-actions[bot]", _owner())]


def start(topic: str, title: str, text: str, ask: Ask = github, again: bool = False) -> bool:
    """True when a new issue was opened. One that is open already stays as it is (`again` = one more line on it)."""
    already = open_issues(topic, ask)
    if already:
        if again:
            ask("POST", f"/issues/{already[0]['number']}/comments", {"body": text})
        return False
    issue = {"title": title, "body": f"{text}\n\n{_mark(topic)}"}
    try:
        ask("POST", "/issues", {**issue, "assignees": [_owner()]})
    except urllib.error.HTTPError as error:
        if error.code != 422:
            raise
        ask("POST", "/issues", issue)  # an organisation cannot be the one it is given to
    return True


def over(topic: str, text: str, ask: Ask = github) -> int:
    """Says that it is over and closes; how many were open."""
    already = open_issues(topic, ask)
    for issue in already:
        ask("POST", f"/issues/{issue['number']}/comments", {"body": text})
        ask("PATCH", f"/issues/{issue['number']}", {"state": "closed"})
    return len(already)


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("what", choices=["open", "close"])
    parser.add_argument("--topic", required=True)
    parser.add_argument("--title", default="")
    parser.add_argument("--text", default="")
    parser.add_argument("--text-file", default="")
    parser.add_argument("--again", action="store_true", help="add the text to an issue that is open already")
    args = parser.parse_args(argv)
    text = args.text
    if args.text_file:
        with open(args.text_file, encoding="utf-8") as handle:
            text = f"{text}\n\n{handle.read()}".strip()
    text = text[:60_000]
    if args.what == "open":
        print("issue opened" if start(args.topic, args.title or args.topic, text, again=args.again) else "issue is open already")
    else:
        print(f"issues closed: {over(args.topic, text)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
