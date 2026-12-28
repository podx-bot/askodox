"""Website, outside watch and releases (full audit 2026-12-28): what a customer sees while a new version starts, who notices
a bad version and goes back, which patch may reach the phones, and what outside build tools can touch.

The Caddy part needs a real Caddy: CADDY_BIN=/path/to/caddy (the "Website check" workflow sets it); without one it is
skipped and only the text of the Caddyfile is read."""
import http.client
import http.server
import importlib.util
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
import urllib.error
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = sorted((ROOT / ".github" / "workflows").glob("*.yml"))
CADDYFILE = ROOT / "website" / "server" / "Caddyfile"
WAIT = ROOT / "website" / "server" / "wait"
CADDY = os.environ.get("CADDY_BIN") or shutil.which("caddy")


def tool(name):
    """A script of tool/ as a module (they are run by GitHub before anything is installed)."""
    known = sys.modules.get(name)
    if known is not None and str(ROOT / "tool") in str(getattr(known, "__file__", "")):
        return known
    spec = importlib.util.spec_from_file_location(name, ROOT / "tool" / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


tell_owner = tool("tell_owner")
live_check = tool("live_check")
railway_back = tool("railway_back")
checks_green = tool("checks_green")
shorebird_patch = tool("shorebird_patch")
backend_tests = tool("backend_tests")
old_packages = tool("old_packages")


def workflow(name):
    said = yaml.safe_load((ROOT / ".github" / "workflows" / name).read_text(encoding="utf-8"))
    said["on"] = said.pop(True, None) or said.get("on")  # YAML reads the word `on` as true
    return said


def steps(said):
    return [(job, step) for job, body in said["jobs"].items() for step in body.get("steps") or []]


class Clock:
    """Time that only passes when somebody waits."""

    def __init__(self):
        self.now = 0.0

    def __call__(self):
        return self.now

    def sleep(self, seconds):
        self.now += seconds


# ------------------------------------------------------------------------------------------------- every workflow --

def test_every_workflow_can_be_read_and_asks_for_no_more_than_it_needs():
    assert len(WORKFLOWS) > 60
    for file in WORKFLOWS:
        said = workflow(file.name)
        assert said["on"], file.name
        assert said.get("permissions") is not None or all(j.get("permissions") is not None for j in said["jobs"].values()), \
            f"{file.name} takes every right the repository gives"
        for _, step in steps(said):
            assert ("uses" in step) != ("run" in step), (file.name, step)


def test_outside_actions_are_named_by_commit():
    """A tag like v2 can be moved by whoever owns (or takes over) that repository, and our keys are beside it."""
    for file in WORKFLOWS:
        for line in file.read_text(encoding="utf-8").splitlines():
            found = re.search(r"\buses:\s*(\S+)(.*)", line)
            if found and not found[1].startswith("./"):
                assert re.fullmatch(r"[\w.-]+/[\w./-]+@[0-9a-f]{40}", found[1]), (file.name, line.strip())
                assert re.search(r"# v\d", found[2]), f"{file.name}: say the version behind the commit: {line.strip()}"


def test_the_signing_key_and_the_patch_token_reach_only_the_steps_that_need_them():
    keys = re.compile(r"secrets\.(ANDROID_KEY|SHOREBIRD_TOKEN|RAILWAY_)")
    for file in WORKFLOWS:
        said = workflow(file.name)
        assert not keys.search(json.dumps(said.get("env") or {})), f"{file.name}: a key for every job"
        for job, body in said["jobs"].items():
            assert not keys.search(json.dumps(body.get("env") or {})), f"{file.name} {job}: a key for every step"
            written = None
            for step in body.get("steps") or []:
                if keys.search(json.dumps(step)):
                    assert "run" in step, f"{file.name}: an outside action gets a key: {step.get('name')}"
                if "askodox-release.jks" in step.get("run", "") and "base64" in step["run"] or "shorebird_prepare.sh" in step.get("run", ""):
                    written = step.get("name")
                if "rm -f android/app/askodox-release.jks" in step.get("run", ""):
                    written = None
            if file.name != "map-pin-e2e.yml":  # builds and removes it in the same step
                assert written is None, f"{file.name} {job}: the key stays on the disk after '{written}'"


# --------------------------------------------------------------------------------------------- the app's packages --

def test_the_app_is_built_with_the_versions_of_its_release():
    lock = yaml.safe_load((ROOT / "pubspec.lock").read_text(encoding="utf-8"))["packages"]
    assert "pubspec.lock" not in (ROOT / ".gitignore").read_text(encoding="utf-8").split()
    wanted = yaml.safe_load((ROOT / "pubspec.yaml").read_text(encoding="utf-8"))
    for name in {**wanted["dependencies"], **wanted["dev_dependencies"]}:
        assert name in lock, f"{name} is in pubspec.yaml and not in pubspec.lock"
    for name, version in (wanted.get("dependency_overrides") or {}).items():
        assert lock[name]["version"] == str(version).lstrip("^")
    helper = (ROOT / "tool" / "pub_get.sh").read_text(encoding="utf-8")
    assert "--enforce-lockfile" in helper and "git show HEAD:pubspec.lock" in helper


def test_every_build_and_every_test_uses_the_lock_and_one_flutter():
    seen = set()
    for file in [*WORKFLOWS, *(ROOT / "tool").glob("*.sh")]:
        if file.name == "pub_get.sh":
            continue
        text = file.read_text(encoding="utf-8")
        assert not re.search(r"^\s*(- )?(run: )?flutter pub get\s*$", text, re.M), f"{file.name}: use tool/pub_get.sh"
        seen |= set(re.findall(r"(?:FLUTTER_VERSION|flutter-version): *['\"]?(\d+\.\d+\.\d+)", text))
        made = [m.start() for m in re.finditer(r"flutter create --platforms", text)]
        if made:  # that command writes its own short list over the lock
            assert text.find("bash tool/pub_get.sh", made[-1]) > 0, f"{file.name}: tool/pub_get.sh comes after flutter create"
    assert seen == {"3.47.9"}, "tests and phones must use the same Flutter"


# ------------------------------------------------------------------------------------------------- every test runs --

def test_every_server_test_file_runs_in_exactly_one_part():
    said = workflow("backend-tests.yml")
    parts = said["jobs"]["part"]["strategy"]["matrix"]["part"]
    command = next(step["run"] for _, step in steps(said) if "backend_tests.py" in step.get("run", ""))
    assert parts == list(range(1, len(parts) + 1)) and f"--parts {len(parts)}" in command
    everything = sorted((ROOT / "backend" / "tests").glob("test_*.py"))
    assert len(everything) > 490
    split = [backend_tests.split(backend_tests.files(), part, len(parts)) for part in parts]
    assert sorted(file for part in split for file in part) == everything
    assert max(map(len, split)) < 2 * min(map(len, split)), "one part would take far longer than the others"


def test_backend_tests_cannot_be_left_out_of_a_pull_request():
    said = workflow("backend-tests.yml")
    assert said["on"]["pull_request"] is None, "a path filter would leave the required check missing"
    assert {"main", "claude/patch-*"} <= set(said["on"]["push"]["branches"]) and "paths" not in said["on"]["push"]
    last = said["jobs"]["backend-tests"]
    assert last["needs"] == "part" and "always()" in last["if"], "a skipped job counts as green at GitHub"
    assert "= 'success'" in last["steps"][0]["run"]


def test_a_failing_file_makes_the_run_red_and_a_shaky_one_is_named(tmp_path, capfd, monkeypatch):
    monkeypatch.delenv("GITHUB_STEP_SUMMARY", raising=False)
    tests = tmp_path / "tests"
    tests.mkdir()
    (tests / "test_good.py").write_text("import os\ndef test_a():\n    assert 'PODX_DATABASE_PATH' not in os.environ\n")
    (tests / "test_shaky.py").write_text(
        "from pathlib import Path\ndef test_a():\n    p = Path(__file__).with_name('seen')\n    was = p.exists()\n"
        "    p.write_text('')\n    assert was\n")
    assert backend_tests.main(["--folder", str(tests), "--side-by-side", "2"]) == 0
    assert "test_shaky.py failed beside other files" in capfd.readouterr().out
    (tests / "test_bad.py").write_text("def test_a():\n    assert False\n")
    (tests / "test_empty.py").write_text("x = 1\n")
    assert backend_tests.main(["--folder", str(tests), "--side-by-side", "2"]) == 1
    said = capfd.readouterr().out
    assert "FAILS: test_bad.py" in said and "FAILS: test_empty.py" in said and "2 of 4 files pass" in said
    assert backend_tests.main(["--folder", str(tests), "--only", "nothing-like-this"]) == 1


def test_a_file_that_skips_itself_is_no_fault_but_is_named(tmp_path, capfd, monkeypatch):
    """test_staff_page_browser.py skips itself where no browser program is: pytest ends with 5, as for an empty file, so the
    whole check would have been red for ever, and with it every patch and release refused."""
    monkeypatch.delenv("GITHUB_STEP_SUMMARY", raising=False)
    (tmp_path / "tests").mkdir()
    (tmp_path / "tests" / "test_browser.py").write_text(
        "import pytest\npytest.importorskip('no_such_program')\ndef test_a():\n    pass\n")
    (tmp_path / "tests" / "test_good.py").write_text("def test_a():\n    pass\n")
    assert backend_tests.main(["--folder", str(tmp_path / "tests")]) == 0
    said = capfd.readouterr().out
    assert "2 of 2 files pass" in said and "skipped everything here: test_browser.py" in said
    assert "skipped everything here: test_good.py" not in said


def test_the_page_tests_get_their_browser(capfd):
    text = (ROOT / ".github" / "workflows" / "backend-tests.yml").read_text(encoding="utf-8")
    command = next(s["run"] for _, s in steps(workflow("backend-tests.yml")) if "playwright install" in s.get("run", ""))
    word = re.search(r"grep -l '([^']+)'", command)[1]
    with_page = [f for f in backend_tests.files() if f.name != "test_audit_release.py" and word in f.read_text(encoding="utf-8")]
    assert with_page, "no test looks at a page any more: take the browser out of the workflow"
    assert "importorskip" in with_page[0].read_text(encoding="utf-8") and text.index("playwright") < text.index("Every test file of")
    assert backend_tests.main(["--part", "1", "--parts", "6", "--names"]) == 0
    assert capfd.readouterr().out.split() == [str(f) for f in backend_tests.split(backend_tests.files(), 1, 6)]


# --------------------------------------------------------------------------------------- a look at the live server --

@pytest.fixture()
def pages():
    """The pages the watch reads, answered by the real program inside this process."""
    from fastapi.testclient import TestClient

    import server

    client = TestClient(server.app, raise_server_exceptions=False)

    def ask(url):
        got = client.get(url.removeprefix("http://here"), follow_redirects=False)
        return got.status_code, got.text

    return ask, server


def test_the_real_program_passes_the_look(pages):
    assert live_check.look("http://here", pages[0]) == []
    assert 8 <= len(live_check.PAGES) <= 12


def test_a_version_whose_shop_tables_are_broken_is_seen_though_health_is_fine(pages, monkeypatch):
    from app.services import pos_store

    ask, server = pages

    def broken(self, *args, **kwargs):
        raise RuntimeError("no such column")

    monkeypatch.setattr(server.container, "pos_store", None, raising=False)
    for name in [n for n in vars(server.container) if n.startswith("pos_") or n in ("shop_links", "front_desk")]:
        monkeypatch.setattr(server.container, name, None, raising=False)
    monkeypatch.setattr(pos_store.PosStore, "__init__", broken)
    assert ask("http://here/health")[0] == 200
    wrong = " ".join(live_check.look("http://here", ask))
    assert "shop pages: /s/askodox-watch-no-such-shop answered 500" in wrong


NEW, OLD, THIRD = "a" * 40, "b" * 40, "c" * 40


def told(commit, status=200, wrong=()):
    return status, json.dumps({"status": "healthy", "app": "ASKODOX", "commit": commit[:12], "wrong": list(wrong)})


class Live:
    """A server whose state changes with the clock: [(from second, commit or None, pages well?)]."""

    def __init__(self, clock, *states, wrong=()):
        self.clock, self.states, self.wrong = clock, states, wrong

    def __call__(self, url):
        commit, well = [(c, w) for at, c, w in self.states if at <= self.clock.now][-1]
        path = "/" + url.split("/", 3)[3]
        if commit is None:
            return (503, told(NEW, 503, self.wrong)[1]) if self.wrong and path == "/health" else (0, "TimeoutError")
        if path == "/health":
            return told(commit)
        page = next(p for p in (*live_check.PAGES, *(page for _, page in live_check.ADDRESSES)) if p.path == path)
        return (page.status, page.has) if well else (500, "Internal Server Error")


def judge_new(*states, wrong=()):
    clock = Clock()
    code, said = live_check.after_deploy(NEW, base="http://x", ask=Live(clock, *states, wrong=wrong), sleep=clock.sleep, clock=clock)
    return code, " ".join(said), clock.now


def test_after_deploy_good_bad_and_a_single_bad_moment():
    assert judge_new((0, OLD, True), (400, None, True), (430, NEW, True))[0] == 0
    code, said, _ = judge_new((0, OLD, True), (400, NEW, False))
    assert code == 2 and "shop pages" in said
    # bad for one look only: nobody's version is changed for that
    assert judge_new((0, NEW, True), (29, NEW, False), (31, NEW, True))[0] == 0


def test_after_deploy_a_version_that_never_gets_well_is_bad_not_late():
    """The disk belongs to one version at a time: the old one is stopped first, so then nothing runs at all."""
    code, said, seconds = judge_new((0, OLD, True), (300, None, True), wrong=["pos._store:OperationalError"])
    assert code == 2 and "nothing healthy answers" in said and "pos._store:OperationalError" in said
    assert seconds < 300 + 6 * 60, "customers see nothing: that must not take the whole waiting time"


def test_after_deploy_a_build_that_fails_leaves_the_old_version_alone():
    code, said, _ = judge_new((0, OLD, True))
    assert code == 3 and OLD[:12] in said
    assert judge_new((0, NEW, False), (100, THIRD, False))[0] == 4, "somebody else's version is not judged as ours"


def test_the_watch_tells_once_and_says_when_it_is_over():
    clock, said = Clock(), []
    live = Live(clock, (0, OLD, True), (1000, OLD, False), (3000, OLD, True))
    falls = live_check.watch(90, base="http://x", ask=live, sleep=clock.sleep, clock=clock,
                             down=lambda wrong: said.append(("down", clock.now)), up=lambda: said.append(("up", clock.now)))
    assert falls == 1
    assert [word for word, _ in said] == ["up", "down", "up"]  # the first `up` closes what an earlier run left open
    assert said[1][1] - 1000 <= 300 + 120, "known within seven minutes"
    assert 85 * 60 <= clock.now <= 90 * 60


def test_the_half_minute_of_every_new_version_wakes_nobody():
    clock, said = Clock(), []
    live = Live(clock, (0, OLD, True), (290, None, True), (330, NEW, True))
    assert live_check.watch(30, base="http://x", ask=live, sleep=clock.sleep, clock=clock, down=said.append) == 0
    assert said == []


def test_the_watch_goes_on_and_tells_again_when_github_was_away():
    clock, tries = Clock(), []

    def down(wrong):
        tries.append(clock.now)
        if len(tries) < 3:
            raise urllib.error.URLError("away")

    live = Live(clock, (0, OLD, False))
    assert live_check.watch(60, base="http://x", ask=live, sleep=clock.sleep, clock=clock, down=down) == 1
    assert len(tries) == 3


def test_the_website_and_the_staff_address_are_watched_too():
    asked = []

    def ask(url):
        asked.append(url)
        return (0, "SSLCertVerificationError") if url.startswith("https://admin.") else (200, "")

    wrong = live_check.look("http://x", ask, live_check.ADDRESSES)
    assert "https://askodox.com/" in asked and "https://askodox.com/s/askodox-watch-no-such-shop" in asked
    assert any("staff console" in line and "SSLCert" in line for line in wrong)


# ---------------------------------------------------------------------------------------------------- one issue --

class GitHub:
    def __init__(self, person=True):
        self.issues, self.comments, self.person = [], [], person

    def __call__(self, method, path, body):
        if method == "GET":
            return [i for i in self.issues if i["state"] == "open"]
        if path == "/issues":
            if "assignees" in body and not self.person:
                raise urllib.error.HTTPError("u", 422, "no", {}, None)
            self.issues.append({**body, "number": len(self.issues) + 1, "state": "open", "user": {"login": "github-actions[bot]"}})
        elif path.endswith("/comments"):
            self.comments.append(body["body"])
        else:
            self.issues[int(path.rsplit("/", 1)[1]) - 1].update(body)
        return {}


@pytest.mark.parametrize("person", [True, False])
def test_one_issue_per_trouble_and_it_closes_by_itself(person, monkeypatch):
    monkeypatch.setenv("GITHUB_REPOSITORY", "someone/askodox")
    github = GitHub(person)
    assert tell_owner.start("server-down", "Down", "why", github) is True
    assert tell_owner.start("server-down", "Down", "why", github) is False
    assert len(github.issues) == 1 and github.comments == []
    assert "@" not in github.issues[0]["body"]
    assert tell_owner.start("old-packages", "Raise these", "why", github) is True, "another trouble is another issue"
    assert tell_owner.over("server-down", "fine", github) == 1
    assert [i["state"] for i in github.issues] == ["closed", "open"] and github.comments == ["fine"]
    assert tell_owner.over("server-down", "fine", github) == 0


def test_a_stranger_cannot_keep_a_dead_server_quiet(monkeypatch):
    """The repository is public and our mark can be read in it."""
    monkeypatch.setenv("GITHUB_REPOSITORY", "someone/askodox")
    github = GitHub()
    github.issues.append({"title": "hi", "body": "<!-- askodox-watch: server-down -->", "number": 1, "state": "open",
                          "user": {"login": "a-stranger"}})
    assert tell_owner.start("server-down", "Down", "why", github) is True
    assert tell_owner.over("server-down", "fine", github) == 1
    assert [i["state"] for i in github.issues] == ["open", "closed"], "his own issue is left alone"


# --------------------------------------------------------------------------------------- going back at Railway --

def deployment(number, commit, status="REMOVED", can=True, service="podx-ai-connect"):
    return {"node": {"id": f"d{number}", "status": status, "createdAt": f"2026-12-{number:02d}T00:00:00Z", "canRollback": can,
                     "meta": {"commitHash": commit}, "service": {"name": service}}}


class Railway:
    def __init__(self, *edges):
        self.edges, self.back = edges, []

    def __call__(self, query, variables=None):
        if "projectToken" in query:
            return {"projectToken": {"projectId": "p", "environmentId": "e"}}
        if query.startswith("mutation"):
            self.back.append(variables["id"])
            return {"deploymentRollback": True}
        assert variables["input"] == {"projectId": "p", "environmentId": "e"}
        return {"deployments": {"edges": list(self.edges)}}


def go_back(railway, verdicts=None, **more):
    said = {"live": "", **more}
    return railway_back.bring_back(NEW, ask=railway, judge=lambda c: (verdicts or {}).get(c, "unknown"), sleep=lambda s: None,
                                   live=lambda: said["live"], look=lambda: said.get("wrong", []),
                                   only_look=said.get("only_look", False))


def test_it_goes_back_to_the_last_version_that_was_good():
    railway = Railway(deployment(9, NEW, "SUCCESS"), deployment(8, THIRD), deployment(7, OLD),
                      deployment(10, "f" * 40, "SUCCESS", service="askodox-website"))
    assert go_back(railway, {THIRD: "bad", OLD: "good"}, live=OLD[:12]) == 0
    assert railway.back == ["d7"], "a version whose own watch was red is never taken"


@pytest.mark.parametrize("edges, expected", [
    # Railway calls a version that never got well FAILED; the one before it is stopped, so going back is the only way up
    ((deployment(9, NEW, "FAILED"), deployment(8, OLD)), ["d8"]),
    ((deployment(9, NEW, "SUCCESS"), deployment(8, THIRD, "FAILED"), deployment(7, OLD, can=False), deployment(6, "d" * 40)), ["d6"]),
    ((deployment(9, NEW, "SUCCESS"), deployment(8, NEW), deployment(7, OLD)), ["d7"]),
    # somebody already put another version there
    ((deployment(10, THIRD, "BUILDING"), deployment(9, NEW, "SUCCESS"), deployment(8, OLD)), []),
    ((deployment(9, NEW, "SUCCESS"),), []),
])
def test_which_version_it_takes(edges, expected):
    railway = Railway(*edges)
    go_back(railway, live=OLD[:12] if expected in (["d8"], ["d7"]) else "d" * 12)
    assert railway.back == expected


def test_only_look_changes_nothing_and_no_token_asks_nobody(monkeypatch, capsys):
    railway = Railway(deployment(9, NEW, "SUCCESS"), deployment(8, OLD))
    assert go_back(railway, only_look=True) == 0 and railway.back == []
    assert OLD[:12] in capsys.readouterr().out
    monkeypatch.delenv("RAILWAY_PROJECT_TOKEN", raising=False)
    monkeypatch.setattr(railway_back, "railway", lambda *a, **k: pytest.fail("asked without a token"))
    assert railway_back.main(["--bad", NEW]) == 5
    assert go_back(Railway(deployment(9, NEW, "SUCCESS"), deployment(8, OLD)), live=OLD[:12], wrong=["bills"]) == 1


def test_after_deploy_runs_only_for_a_new_server_on_main():
    said = workflow("after-deploy.yml")
    watched = json.loads((ROOT / "railway.json").read_text())["build"]["watchPatterns"]
    assert said["on"]["push"]["branches"] == ["main"]
    assert [p.replace("!/", "!").lstrip("/") for p in watched] == said["on"]["push"]["paths"], \
        "a push that starts no new server would be waited for in vain, and the other way round"
    assert set(said["jobs"]) == {"after-deploy", "try-token"} and railway_back.WATCH_JOB == "after-deploy"
    for body in said["jobs"].values():
        assert "github.ref == 'refs/heads/main'" in body["if"]
    assert "github.event_name == 'push'" in said["jobs"]["after-deploy"]["if"]
    assert "github.event_name" in said["concurrency"]["group"], "trying the token by hand would end a watch that runs"
    back = next(s for _, s in steps(said) if "railway_back.py --bad" in s.get("run", ""))
    assert back["if"] == "steps.watch.outputs.verdict == 'bad'"
    verdict = next(s for _, s in steps(said) if s.get("name") == "The verdict on this commit")
    assert "test \"$VERDICT\" = 'good'" in verdict["run"], "a bad version stays red also when the old one is back"
    trial = said["jobs"]["try-token"]["steps"][-1]["run"]
    assert "--only-look" in trial and "--bad" not in trial


def test_the_watch_never_ends_and_never_runs_twice():
    said = workflow("uptime.yml")
    body = said["jobs"]["ping"]
    look = next(s["run"] for s in body["steps"] if "live_check.py watch" in s.get("run", ""))
    minutes = int(re.search(r"--minutes (\d+)", look)[1])
    assert 300 <= minutes < body["timeout-minutes"] <= 360
    follow = body["steps"][-1]
    assert "gh workflow run uptime.yml" in follow["run"] and follow["if"] == "${{ !cancelled() }}"
    assert "sleep" in follow["run"], "a watch that falls over at once would start itself without end"
    assert said["concurrency"]["cancel-in-progress"] is False and said["permissions"]["actions"] == "write"
    assert "schedule" in said["on"] and "refs/heads/main" in body["if"]


# ------------------------------------------------------------------------------------------- patches for the phones --

def run_of(name, conclusion="success", status="completed", at=""):
    return {"name": name, "status": status, "conclusion": conclusion, "started_at": at}


ALL_GREEN = [run_of(name) for name in checks_green.NEEDED]


@pytest.mark.parametrize("runs, state", [
    (ALL_GREEN, "green"),
    ([*ALL_GREEN, run_of("something-else", "failure")], "green"),
    ([*ALL_GREEN[1:], run_of("askodox-ci", "failure")], "red"),
    ([*ALL_GREEN, run_of("registry", "timed_out")], "red"),
    ([*ALL_GREEN[1:], run_of("askodox-ci", None, "in_progress")], "wait"),
    ([*ALL_GREEN[1:], run_of("askodox-ci", "cancelled")], "wait"),
    ([*ALL_GREEN[1:], run_of("askodox-ci", "skipped")], "wait"),
    (ALL_GREEN[1:], "wait"),
    ([], "wait"),
    # the same commit tested twice: the newest answer counts, in whatever order GitHub lists them
    ([run_of("registry", at="2026-12-28T11:00:00Z"), run_of("registry", "failure", at="2026-12-28T10:00:00Z"),
      *(r for r in ALL_GREEN if r["name"] != "registry")], "green"),
    ([run_of("registry", "failure", at="2026-12-28T11:00:00Z"), run_of("registry", at="2026-12-28T10:00:00Z"),
      *(r for r in ALL_GREEN if r["name"] != "registry")], "red"),
    # cancelled by the second run of the same commit: its last job says "failure", while the parts of the new one run
    ([*ALL_GREEN[:-1], run_of("backend-tests", "failure"), run_of("part 2 of 6", None, "in_progress")], "wait"),
])
def test_which_checks_let_a_patch_out(runs, state):
    assert checks_green.judge(runs)[0] == state


def test_a_patch_waits_for_running_tests_and_gives_up_on_missing_ones():
    clock = Clock()

    def later(commit):
        return ALL_GREEN if clock.now > 1200 else [*ALL_GREEN[1:], run_of("askodox-ci", None, "in_progress")]

    def ask(runs):
        clock.now = 0
        return checks_green.wait_green(NEW, wait_minutes=75, runs=runs, sleep=clock.sleep, clock=clock)

    assert ask(later) == (True, [])
    ok, why = ask(lambda commit: ALL_GREEN[1:])
    assert not ok and "never ran" in why[0] and clock.now < 600
    assert ask(lambda commit: [run_of("registry", "failure")])[0] is False


def test_a_patch_waits_for_a_job_that_github_does_not_show_yet():
    """GitHub makes the last job of backend-tests.yml only when its six parts are done. The two other checks end after 20
    minutes, the parts later: the patch was refused with "backend-tests: never ran on this commit"."""
    clock, others = Clock(), [r for r in ALL_GREEN if r["name"] != "backend-tests"]
    parts = [f"part {n} of 6" for n in range(1, 7)]

    def runs(commit):
        if clock.now < 1500:
            return [*others, *(run_of(part, None, "queued" if part == parts[5] else "in_progress") for part in parts)]
        # for a moment after the last part nothing of the last job is there
        return [*others, *map(run_of, parts)] if clock.now < 1580 else [*ALL_GREEN, *map(run_of, parts)]

    assert checks_green.wait_green(NEW, wait_minutes=75, runs=runs, sleep=clock.sleep, clock=clock) == (True, [])
    said = workflow("backend-tests.yml")["jobs"]
    for name, before in checks_green.BEFORE_IT.items():
        assert said[said[name]["needs"]]["name"].startswith(before)


def test_the_needed_checks_really_run_on_main_and_on_patch_branches():
    for name in checks_green.NEEDED:
        homes = [workflow(file.name) for file in WORKFLOWS if name in workflow(file.name)["jobs"]]
        assert len(homes) == 1, name
        push = homes[0]["on"]["push"]
        assert push is None or {"main", "claude/patch-*"} <= set(push["branches"]), name
        assert push is None or "paths" not in push, name
        group = str((homes[0].get("concurrency") or {}).get("group") or "")
        assert not group or "github.sha" in group, f"{name}: the next merge would cancel the check of this one"
        assert "workflow_dispatch" in homes[0]["on"], f"{name}: a merge message with [skip ci] could never be mended"


def test_shorebird_sends_nothing_untested_and_can_take_it_back():
    said = workflow("shorebird.yml")
    asked = said["on"]["workflow_dispatch"]["inputs"]
    assert {"patch", "release", "rollback", "promote", "rollout"} <= set(asked["mode"]["options"])
    assert asked["track"]["default"] == "stable" and {"stable", "staging"} <= set(asked["track"]["options"])
    build = said["jobs"]["shorebird"]
    assert build["needs"] == "tests-green" and "needs.tests-green.result == 'success'" in build["if"]
    assert "checks_green.py --commit \"$GITHUB_SHA\"" in str(said["jobs"]["tests-green"]["steps"][-1]["run"])
    assert not re.search(r"inputs\.mode == 'init'.*always\(\)", build["if"])
    patch = next(s["run"] for s in build["steps"] if s.get("name", "").startswith("Shorebird patch"))
    assert '--track="$TRACK"' in patch and "--rollout=" in patch and "--allow-native-diffs --" not in patch
    assert "vars.ASKODOX_APP_PUBLIC == 'yes' && '10' || '100'" in json.dumps(build), "open to everybody: one phone in ten first, without typing it"
    steer = json.dumps(said["jobs"]["steer"])
    for word in ("patches rollback --release-version", "patches promote --release-version", "patches rollout --release-version"):
        assert word in steer
    assert "ANDROID_KEY" not in steer and "concurrency" not in said["jobs"]["steer"], "a way back never waits for a build"
    assert "concurrency" not in said


PATCHES = {"status": "success", "data": {"patches": [
    {"number": 14, "channel": "stable", "is_rolled_back": False, "rollout_percentage": 10, "artifacts": []},
    {"number": 15, "channel": "staging", "is_rolled_back": False, "artifacts": []},
    {"number": 13, "channel": "stable", "is_rolled_back": False, "rollout_percentage": 100, "artifacts": []},
    {"number": 16, "channel": "stable", "is_rolled_back": True, "artifacts": []},
]}}


def test_which_patch_is_meant():
    found = shorebird_patch.patches_of(PATCHES)
    assert len(found) == 4
    assert shorebird_patch.pick(found, "rollback") == 14
    assert shorebird_patch.pick(found, "promote") == 15
    assert shorebird_patch.pick(found, "rollout") == 14
    assert shorebird_patch.pick(found, "rollback", 13) == 13
    with pytest.raises(ValueError, match="patch 99 does not exist"):
        shorebird_patch.pick(found, "rollback", 99)
    with pytest.raises(ValueError):
        shorebird_patch.pick([found[3]], "rollback")


def test_the_registry_is_compared_with_what_was_there_before(tmp_path):
    """A push to main was compared with itself, a patch branch with features main got later (always red)."""
    step = next(s for _, s in steps(workflow("feature-registry-gate.yml")) if "approved_features.json\" >" in s.get("run", ""))

    def git(*words):
        return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", *words],
                              cwd=repo, check=True, capture_output=True, text=True).stdout.strip()

    def commit(features):
        (repo / "docs" / "approved_features.json").write_text(json.dumps({"features": features}))
        git("add", "-A")
        git("commit", "-qm", "x")
        return git("rev-parse", "HEAD")

    def compared(**env):
        out = tmp_path / "base.json"
        script = step["run"].replace("/tmp/base_features.json", str(out))
        subprocess.run(["bash", "-e", "-c", script], cwd=repo, check=True, capture_output=True,
                       env={**os.environ, "BASE_REF": "", "BEFORE": "", "EVENT": "push", "GITHUB_REF": "refs/heads/x", **env})
        return json.loads(out.read_text())["features"]

    repo = tmp_path / "repo"
    (repo / "docs").mkdir(parents=True)
    git("init", "-q", "-b", "main")
    first = commit(["a", "b"])
    git("checkout", "-qb", "claude/patch-9")
    commit(["a", "b", "patch"])
    git("checkout", "-q", "main")
    second = commit(["a"])  # b was lost
    git("update-ref", "refs/remotes/origin/main", second)
    assert compared(GITHUB_REF="refs/heads/main", BEFORE=first) == ["a", "b"], "the lost one must be seen on main"
    assert compared(GITHUB_REF="refs/heads/main", EVENT="workflow_dispatch") == ["a", "b"], "by hand it is seen too"
    git("checkout", "-qb", "claude/patch-10")
    assert compared(GITHUB_REF="refs/heads/claude/patch-10", BEFORE="0" * 40) == ["a", "b"], "a patch branch made from it"
    git("checkout", "-qb", "work")
    commit(["a", "new"])
    assert compared(BASE_REF="main", EVENT="pull_request") == ["a"]
    git("checkout", "-q", "claude/patch-9")
    assert compared(GITHUB_REF="refs/heads/claude/patch-9", BEFORE="0" * 40) == ["a", "b"]


# ------------------------------------------------------------------------------------------- packages with holes --

def test_packages_with_known_holes_are_looked_for_every_week(tmp_path, capsys):
    said = workflow("packages-audit.yml")
    assert re.fullmatch(r"\d+ \d+ \* \* [0-6]", said["on"]["schedule"][0]["cron"])
    assert re.search(r"pip-audit==\d", (ROOT / ".github" / "workflows" / "packages-audit.yml").read_text())
    holes = {"dependencies": [
        {"name": "fine", "version": "1.0", "vulns": []},
        {"name": "old", "version": "2.9.0", "vulns": [
            {"id": "PYSEC-1", "fix_versions": ["1.5", "2.10.0"], "aliases": ["CVE-1"]},
            {"id": "GHSA-1", "fix_versions": ["2.10.0"], "aliases": ["CVE-1"]},
            {"id": "CVE-2", "fix_versions": ["2.10.1", "3.0"], "aliases": []},
            {"id": "CVE-3", "fix_versions": [], "aliases": []}]}]}
    assert old_packages.rows(holes) == [("old", "2.9.0", "2.10.1, 1 not repaired by its makers yet", 3)]
    file = tmp_path / "holes.json"
    file.write_text(json.dumps(holes))
    assert old_packages.main([str(file)]) == 1
    file.write_text(json.dumps({"dependencies": holes["dependencies"][:1]}))
    assert old_packages.main([str(file)]) == 0
    file.write_text("")
    assert old_packages.main([str(file)]) == 3, "an answer that did not come is not 'all is well'"
    capsys.readouterr()


def test_a_hole_read_by_hand_is_quiet_only_while_it_has_no_repair_and_cannot_reach_us():
    def pillow(fixes):
        return {"dependencies": [{"name": "pillow", "version": "13.0.0", "vulns": [
            {"id": "CVE-2026-137940", "fix_versions": fixes, "aliases": ["GHSA-x"]}]}]}
    assert old_packages.rows(pillow([])) == []
    assert old_packages.rows(pillow(["13.0.1"])) == [("pillow", "13.0.0", "13.0.1", 1)]
    # Why it cannot reach us: the one sum we make with ImageMath is made of a["float"] numbers.
    uses = [(path.name, line) for path in (ROOT / "backend" / "app").rglob("*.py")
            for line in path.read_text(encoding="utf-8").splitlines() if "ImageMath." in line]
    assert [name for name, _ in uses] == ["cloth_view.py"]
    assert 'a["float"](a["c"])' in uses[0][1] and 'aim / (a["float"](a["s"]) + 6)' in uses[0][1] and "%" not in uses[0][1]


# --------------------------------------------------------------------------------------------- askodox.com, the text --

def test_every_page_of_the_server_goes_through_one_careful_place():
    text = CADDYFILE.read_text(encoding="utf-8")
    assert len(re.findall(r"^\s*reverse_proxy ", text, re.M)) == 1
    assert text.count("import askodox_reverse_proxy") >= 8
    assert "header_up X-ASKODOX-Client-IP {http.request.header.X-Real-IP}" in text
    assert not re.search(r"header_up.*\{(http\.request\.)?client_ip\}", text), "a visitor could write any address there"


def test_what_the_server_says_about_keeping_a_page_is_not_overruled():
    text = CADDYFILE.read_text(encoding="utf-8")
    left_alone = re.search(r"@pages not path (.*)", text)[1].split()
    paths = [p for line in re.findall(r"@askodox_(?!assetlinks|web_app|push_worker|print_upload)\w+ path (.*)", text)
             for p in line.split()]
    assert len(paths) >= 12
    for path in paths:
        assert any(path == known or (known.endswith("*") and path.startswith(known[:-1])) for known in left_alone), \
            f"{path} comes from the server: name it in @pages"


def test_the_waiting_pages_are_plain_and_a_sent_form_never_repeats_itself():
    opening, again = ((WAIT / name).read_text(encoding="utf-8") for name in ("opening.html", "send-again.html"))
    assert 'http-equiv="refresh" content="5"' in opening and "refresh" not in again
    for page in (opening, again):
        assert re.search(r"[\u0c00-\u0c7f]{3}", page) and re.search(r'lang="en">[A-Z]', page)
        assert "<script" not in page and "src=" not in page and "http://" not in page and "https://" not in page
    assert "COPY server/wait /etc/caddy/wait" in (ROOT / "website" / "Dockerfile").read_text()
    assert "caddy validate" in (ROOT / "website" / "Dockerfile").read_text(), "a broken Caddyfile must stop the build"


# --------------------------------------------------------------------------------------- askodox.com, a real Caddy --

class Behind:
    """A stand-in for our server and for the hosting that answers while our server is away."""

    def __init__(self):
        outer = self
        self.away, self.seen = False, []

        class Answer(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def answer(self):
                self.rfile.read(int(self.headers.get("Content-Length") or 0))
                outer.seen.append((self.command, self.path, {k.lower(): v for k, v in self.headers.items()}))
                if outer.away:
                    status, kind, body, own = 502, "application/json", b'{"message":"Application failed to respond"}', {}
                elif self.path.endswith("/busy"):
                    status, kind, body, own = 503, "application/json", b'{"detail":"the printer is busy"}', {"Referrer-Policy": "x"}
                else:
                    status, kind, body = 200, "text/html", b"<p>hello</p>"
                    own = {"Referrer-Policy": "x", "Cache-Control": "public, max-age=3600" if "/p/" in self.path else "no-store"}
                    if self.path.startswith("/t/"):
                        own["Permissions-Policy"] = "geolocation=(self)"  # as routes/pos_delivery.py
                self.send_response(status)
                for key, value in {**own, "Content-Type": kind, "Content-Length": str(len(body))}.items():
                    self.send_header(key, value)
                self.end_headers()
                if self.command != "HEAD":
                    self.wfile.write(body)

            do_GET = do_POST = do_HEAD = answer

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Answer)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def gone(self):
        self.server.shutdown()
        self.server.server_close()


PERSON = {"Accept": "text/html,application/xhtml+xml,*/*;q=0.8"}


@pytest.fixture()
def website(tmp_path):
    if not CADDY:
        pytest.skip("no Caddy here (CADDY_BIN)")
    behind = Behind()
    subprocess.run([sys.executable, "build.py", "--out", str(tmp_path / "site"), "--redirects", str(tmp_path / "generated.caddy")],
                   cwd=ROOT / "website", check=True, capture_output=True, env={**os.environ, "PYTHONDONTWRITEBYTECODE": "1"})
    config = tmp_path / "Caddyfile"
    config.write_text(CADDYFILE.read_text(encoding="utf-8").replace("/srv/", f"{tmp_path}/"), encoding="utf-8")
    with socket.socket() as free:
        free.bind(("127.0.0.1", 0))
        port = free.getsockname()[1]
    env = {**os.environ, "PORT": str(port), "ASKODOX_BACKEND_URL": f"http://127.0.0.1:{behind.server.server_port}",
           "ASKODOX_WAIT_PAGES": str(WAIT), "ASKODOX_PROXY_KEY": "shared", "HOME": str(tmp_path)}
    caddy = subprocess.Popen([CADDY, "run", "--adapter", "caddyfile", "--config", str(config)], env=env, cwd=tmp_path,
                             stdout=subprocess.DEVNULL, stderr=(tmp_path / "caddy.log").open("w"))

    def ask(path, method="GET", body=None, **headers):
        line = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
        line.request(method, path, body, {k.replace("_", "-"): v for k, v in headers.items()})
        got = line.getresponse()
        heads = [(k.lower(), v) for k, v in got.getheaders()]
        return got.status, heads, got.read().decode("utf-8")

    try:
        for _ in range(100):
            try:
                ask("/health")
                break
            except OSError:
                assert caddy.poll() is None, (tmp_path / "caddy.log").read_text()[-2000:]
                time.sleep(0.1)
        yield ask, behind
    finally:
        caddy.terminate()
        caddy.wait(timeout=10)
        behind.gone()


def all_of(heads, name):
    return [value for key, value in heads if key == name]


def test_caddy_one_rule_for_keeping_and_the_servers_own(website):
    ask, _ = website
    for path, expected in {"/s/x": "no-store", "/s/x/o/t": "no-store", "/s/x/p/1": "public, max-age=3600", "/t/a": "no-store",
                           "/p/1": "public, max-age=3600", "/shop": "no-store", "/v/a": "no-store", "/chat": "no-store",
                           "/print": "no-store", "/r/a": "no-store", "/b/a": "no-store", "/pay/upi/a": "no-store", "/c/a": "no-store", "/api/content": "no-store",
                           "/": "public, max-age=300, must-revalidate", "/static/css/none.css": "no-store"}.items():
        status, heads, _ = ask(path, **PERSON)
        assert all_of(heads, "cache-control") == [expected], path
        assert len(all_of(heads, "content-security-policy")) == 1, path
        assert status == (404 if "none" in path else 200), path


def test_caddy_a_page_may_use_what_it_needs_and_nothing_else(website, tmp_path):
    """The line for all pages was written last, over the pages' own: no "I am here" on the tracking page, no mic on an ask
    link, and no mic, camera or location in the web app of iPhones."""
    ask, _ = website
    (tmp_path / "site" / "app").mkdir(exist_ok=True)
    (tmp_path / "site" / "app" / "index.html").write_text("<html>")
    said = {path: all_of(ask(path, **PERSON)[1], "permissions-policy") for path in ("/t/a", "/c/a", "/app/", "/s/x", "/")}
    assert said["/t/a"] == ["geolocation=(self)"] and said["/c/a"] == ["microphone=(self)"]
    assert len(said["/app/"]) == 1 and "camera=(self), microphone=(self), geolocation=(self)" in said["/app/"][0]
    assert said["/s/x"] == said["/"] == ["camera=(), microphone=(), geolocation=(), payment=(), usb=()"]


def test_caddy_the_visitors_address_cannot_be_made_up(website):
    ask, behind = website
    ask("/s/x", X_Real_IP="203.0.113.9", X_Forwarded_For="198.51.100.1, 203.0.113.9", X_ASKODOX_Client_IP="198.51.100.2")
    assert behind.seen[-1][2]["x-askodox-client-ip"] == "203.0.113.9" and behind.seen[-1][2]["x-askodox-proxy-key"] == "shared"
    ask("/s/x", X_Forwarded_For="198.51.100.1", X_ASKODOX_Client_IP="198.51.100.2")
    assert "198.51.100" not in behind.seen[-1][2].get("x-askodox-client-ip", "")


@pytest.mark.parametrize("how", ["the hosting answers 502", "nobody answers"])
def test_caddy_a_friendly_page_while_a_new_version_starts(website, how):
    ask, behind = website
    assert ask("/s/x/busy", **PERSON)[2] == '{"detail":"the printer is busy"}', "our server's own words stay"
    if how == "nobody answers":
        behind.gone()
    behind.away = True
    status, heads, body = ask("/s/x", **PERSON)
    assert status == 503 and 'http-equiv="refresh"' in body and "ఒక్క నిమిషం" in body and "failed to respond" not in body
    assert all_of(heads, "cache-control") == ["no-store"] and all_of(heads, "content-type") == ["text/html; charset=utf-8"]
    assert "script-src" not in all_of(heads, "content-security-policy")[0]
    before = len(behind.seen)
    status, _, body = ask("/s/x/order", "POST", "name=a", **PERSON)
    assert status == 503 and "refresh" not in body and "మళ్ళీ పంపండి" in body
    assert len(behind.seen) - before <= 1, "an order must never be sent twice"
    status, _, body = ask("/api/in-app/assistant", "POST", "{}", Accept="*/*")
    assert status == 502 and "<html" not in body, "a script waits for an answer it can read, not for a page"
    assert ask("/s/x/p/1", Accept="image/*")[0] == 502
    for path in ("/b/x", "/b/x/return", "/pay/upi/x?t=1"):  # the links a shop sends most
        status, _, body = ask(path, **PERSON)
        assert status == 503 and "ఒక్క నిమిషం" in body, path
