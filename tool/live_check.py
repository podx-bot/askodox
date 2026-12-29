#!/usr/bin/env python3
"""Looks at the live ASKODOX server from outside (full audit 2026-12-28).

`/health` only says that the program runs. A version whose shop pages all answer "error" passes it, so a few real pages
are read too. They only read, cost no money, and ask for things that do not exist: "no such shop, 404" proves that the
shop tables, the bills and the deliveries can be read; a broken one answers 500 there.

    python3 tool/live_check.py look                        one look, exit 1 when something is wrong
    python3 tool/live_check.py after-deploy --commit SHA   waits for that version, watches it for two minutes
    python3 tool/live_check.py watch --minutes 330         a look every five minutes; tells the owner once

after-deploy ends with 0 = good, 2 = the new version is bad (its pages fail, or since it came nothing healthy answers), 3 =
the new version never came and the old one still runs, 4 = another version took its place meanwhile. Standard library only: it runs before anything is installed.
"""
from __future__ import annotations

import argparse
import datetime
import json
import os
import sys
import time
import urllib.error
import urllib.request
from typing import Callable, List, NamedTuple, Optional, Sequence, Tuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tell_owner  # noqa: E402

SERVER = "https://podx-ai-connect-production-3279.up.railway.app"
SITE = "https://askodox.com"
ADMIN = "https://admin.askodox.com"
TOPIC = "server-down"


class Page(NamedTuple):
    path: str
    status: int
    has: str = ""  # a piece of the answer that must be there
    what: str = ""  # said to a person


# Read only, free, no sign-in. A new area of the server that shops live on = one line here.
PAGES: Tuple[Page, ...] = (
    Page("/health", 200, '"healthy"', "server"),
    Page("/api/flags", 200, '"flags"', "app settings"),
    Page("/api/content", 200, '"items"', "news and items"),
    Page("/shop", 200, "<html", "product page"),
    Page("/s/askodox-watch-no-such-shop", 404, "<html", "shop pages"),
    Page("/b/askodox-watch-no-such-bill", 404, "bill link is not valid", "bills"),
    Page("/t/askodox-watch-no-such-parcel", 404, "", "delivery tracking"),
    Page("/api/pos/businesses", 401, "detail", "shop counter sign-in"),
    Page("/chat", 200, "<html", "web chat"),
)

# The addresses people type: the website, a server page through the website, the staff address with its own certificate.
ADDRESSES: Tuple[Tuple[str, Page], ...] = (
    (SITE, Page("/", 200, "ASKODOX", "website")),
    (SITE, Page("/s/askodox-watch-no-such-shop", 404, "<html", "shop pages through the website")),
    (SITE, Page("/b/askodox-watch-no-such-bill", 404, "bill link is not valid", "bills through the website")),
    (ADMIN, Page("/admin/console", 200, "<html", "staff console")),
)

Get = Callable[[str], Tuple[int, str]]


class _Stay(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):  # a page that sends us elsewhere is not the page we asked for
        return None


def get(url: str) -> Tuple[int, str]:
    """Status and the start of the answer; 0 = no answer at all."""
    request = urllib.request.Request(url, headers={"User-Agent": "askodox-watch", "Accept": "*/*"})
    try:
        with urllib.request.build_opener(_Stay).open(request, timeout=20) as answer:  # noqa: S310 (https addresses above)
            return answer.status, answer.read(400_000).decode("utf-8", "replace")
    except urllib.error.HTTPError as error:
        return error.code, error.read(400_000).decode("utf-8", "replace")
    except Exception as error:  # no address, no line, a bad certificate, too slow
        return 0, type(error).__name__


def look(base: str = SERVER, ask: Get = get, addresses: Sequence[Tuple[str, Page]] = ()) -> List[str]:
    """What is wrong now, in words; empty = all is well."""
    wrong, silent = [], set()
    for where, page in [*((base, page) for page in PAGES), *addresses]:
        if where in silent:  # one line is enough, and ten pages of waiting would lose minutes
            continue
        status, text = ask(where + page.path)
        if status == 0:
            silent.add(where)
        if status != page.status:
            wrong.append(f"{page.what}: {page.path} answered {status or text or 'nothing'}, expected {page.status}")
        elif page.has and page.has not in text:
            wrong.append(f"{page.what}: {page.path} answered {status} without its usual content")
        elif page.path == "/health" and _own_word(text):  # let in after its longest wait, though something is broken
            wrong.append(f"{page.what}: the version says of itself: {_own_word(text)}")
    return wrong


def _own_word(text: str) -> str:
    try:
        return ", ".join(map(str, json.loads(text).get("wrong") or []))
    except (ValueError, AttributeError, TypeError):
        return ""


class Health(NamedTuple):
    well: bool
    commit: str
    wrong: str  # what a new version found wrong in itself (backend/app/services/start_check.py)


def health(base: str = SERVER, ask: Get = get) -> Health:
    """A new version that finds itself broken answers 503 with its own number and what is wrong."""
    status, text = ask(base + "/health")
    try:
        said = json.loads(text)
        commit, wrong = str(said.get("commit") or ""), ", ".join(map(str, said.get("wrong") or []))
    except (ValueError, AttributeError, TypeError):
        commit, wrong = "", ""
    return Health(status == 200 and bool(commit), commit, wrong)


def live_commit(base: str = SERVER, ask: Get = get) -> str:
    """The version that answers now, '' when nothing healthy answers."""
    now = health(base, ask)
    return now.commit if now.well else ""


def same(short: str, full: str) -> bool:
    return bool(short) and len(short) >= 7 and full.startswith(short)


def _say(text: str) -> None:
    print(f"{datetime.datetime.now(datetime.timezone.utc):%H:%M:%S} {text}", flush=True)


def after_deploy(commit: str, *, base: str = SERVER, ask: Get = get, wait_minutes: float = 25, dark_minutes: float = 5,
                 looks: int = 5, every: float = 30, sleep: Callable[[float], None] = time.sleep,
                 clock: Callable[[], float] = time.monotonic) -> Tuple[int, List[str]]:
    """(0 good / 2 bad / 3 never came / 4 replaced, what was wrong)."""
    until, dark_since = clock() + wait_minutes * 60, None
    while True:
        now = health(base, ask)
        if now.well and same(now.commit, commit):
            break
        # The disk belongs to one version at a time, so the old one is stopped before the new one is well: when the new one
        # never gets well, NOTHING runs. A normal change is dark for half a minute, a slow start for less than two.
        dark_since = None if now.well else (clock() if dark_since is None else dark_since)
        if dark_since is not None and clock() - dark_since >= dark_minutes * 60:
            return 2, [f"nothing healthy answers for {dark_minutes:g} minutes"
                       + (f"; the new version says: {now.wrong}" if now.wrong else "")]
        if clock() >= until and dark_since is None:
            return 3, [f"{commit[:12]} did not come within {wait_minutes:g} minutes; {now.commit} still runs"]
        _say(f"waiting for {commit[:12]}, now {now.commit or 'silence'}" + ("" if now.well else f" (not well {now.wrong})"))
        sleep(20)
    _say(f"{commit[:12]} is live, looking at {len(PAGES)} pages {looks} times")
    in_a_row, last = 0, []
    for number in range(looks):
        if number:
            sleep(every)
        wrong = look(base, ask)
        in_a_row = in_a_row + 1 if wrong else 0
        last = wrong or last
        _say(f"look {number + 1}: " + ("; ".join(wrong) if wrong else "all well"))
    # one bad moment is no reason to change the version for everybody: the last three looks must all be bad
    if in_a_row < min(3, looks):
        return 0, []
    now = live_commit(base, ask)
    if now and not same(now, commit):
        return 4, [f"{now} is live now, not {commit[:12]}"]
    return 2, last


def _tell(way: Optional[Callable], *words) -> bool:
    try:
        if way:
            way(*words)
        return True
    except Exception as error:  # GitHub itself may be away: the watch goes on
        _say(f"could not tell: {type(error).__name__}")
        return False


def watch(minutes: float, *, base: str = SERVER, ask: Get = get, addresses: Sequence[Tuple[str, Page]] = ADDRESSES,
          every: float = 300, again_after: float = 60, tries: int = 3, sleep: Callable[[float], None] = time.sleep,
          clock: Callable[[], float] = time.monotonic,
          down: Optional[Callable[[List[str]], None]] = None, up: Optional[Callable[[], None]] = None) -> int:
    """Looks until the time is over. A new version darkens the server for about half a minute, so only what is wrong in
    three looks over two minutes counts. Returns how often it went down."""
    until, is_down, falls = clock() + minutes * 60, None, 0
    while True:
        wrong = look(base, ask, addresses)
        tried = 1
        while wrong and tried < tries:
            _say("not well, looking again: " + "; ".join(wrong))
            sleep(again_after)
            wrong = look(base, ask, addresses)
            tried += 1
        _say("; ".join(wrong) if wrong else "all well")
        if wrong and is_down is not True:
            falls += 0 if is_down == "untold" else 1
            is_down = True if _tell(down, wrong) else "untold"  # not told = told again at the next look
        elif not wrong and is_down is not False:  # also at the start: an issue of the run before is closed
            is_down = False if _tell(up) else is_down
        if clock() + every >= until:
            return falls
        sleep(every)


def _issue_down(wrong: List[str]) -> None:
    run = os.environ.get("RUN_URL", "")
    tell_owner.start(TOPIC, "ASKODOX server is not answering well",
                     "The outside watch looked three times in two minutes and these were wrong:\n\n"
                     + "\n".join(f"- {line}" for line in wrong)
                     + "\n\nWhat to do: docs/RELEASE_ROLLBACK.md (bring the last good version back)."
                     + "\nThis closes by itself when all is well again." + (f"\n\n{run}" if run else ""))


def _issue_up() -> None:
    if tell_owner.over(TOPIC, "All pages answer again."):
        _say("the issue is closed")


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("what", choices=["look", "after-deploy", "watch"])
    parser.add_argument("--base", default=SERVER)
    parser.add_argument("--commit", default="")
    parser.add_argument("--minutes", type=float, default=330)
    parser.add_argument("--wait-minutes", type=float, default=25)
    args = parser.parse_args(argv)
    if args.what == "look":
        wrong = look(args.base, addresses=ADDRESSES if args.base == SERVER else ())
        print("\n".join(wrong) or "all well")
        return 1 if wrong else 0
    if args.what == "after-deploy":
        if len(args.commit) < 12:
            parser.error("--commit needs the full commit id")
        code, wrong = after_deploy(args.commit, base=args.base, wait_minutes=args.wait_minutes)
        print("\n".join(wrong) or "The new version is good.")
        if os.environ.get("GITHUB_OUTPUT"):
            with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
                out.write(f"verdict={ {0: 'good', 2: 'bad', 3: 'never-came', 4: 'replaced'}[code] }\n")
                out.write("wrong<<ASKODOX_END\n" + "\n".join(wrong) + "\nASKODOX_END\n")
        return code
    tells = bool(os.environ.get("GH_TOKEN") and os.environ.get("GITHUB_REPOSITORY"))
    falls = watch(args.minutes, base=args.base, down=_issue_down if tells else None, up=_issue_up if tells else None)
    return 1 if falls else 0


if __name__ == "__main__":
    sys.exit(main())
