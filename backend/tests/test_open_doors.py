"""Every address that answers WITHOUT a sign-in is known by name (full audit, owner 2026-12-28).

The audit found reminders, paid voice and paid searches open to strangers, because nobody noticed when a new route forgot
to ask who is calling. So: the open ones stand in tests/fixtures/open_doors.txt, each with the reason why it may be open. A
new route without a sign-in fails here until it asks for one, or gets its line there (what can a stranger do with it, what
does it cost, what stops them doing it ten thousand times?)."""
from __future__ import annotations

import inspect
import re
from pathlib import Path

LIST = Path(__file__).parent / "fixtures" / "open_doors.txt"

_ASKS = re.compile(r"_authenticated_app_user|authenticated_app_user|verify_token|require_admin|require_perm|_require\(|current_user|"
                   r"_user\(request|_me\(|_signed|_staff|admin_guard|_admin\(|signed_in_user|_caller|x-askodox|hmac|compare_digest|"
                   r"verify_signature|_matching_app_user|authorize|_auth\(|session_tokens")
_STOPS = re.compile(r"paid_guard|rate_limit|_voice_letters|_chat_guard|_listen_limit")


def _source(fn, depth: int, seen: set) -> str:
    """The handler's code with the code of the helpers it calls, three steps deep."""
    if fn in seen:
        return ""
    seen.add(fn)
    try:
        out = inspect.getsource(fn)
    except (OSError, TypeError):
        return ""
    if depth:
        names = getattr(fn, "__globals__", {})
        for name in set(re.findall(r"\b([A-Za-z_]\w*)\s*\(", out)):
            other = names.get(name)
            if inspect.isfunction(other) and other.__module__.startswith(("app.", "server")) and other.__module__ != "app.services.paid_guard":
                out += _source(other, depth - 1, seen)
    return out


def _codes() -> dict[str, str]:
    import server

    out = {}
    for route in server.app.routes:
        if hasattr(route, "endpoint") and getattr(route, "methods", None):
            code = _source(route.endpoint, 3, set())
            for dep in getattr(getattr(route, "dependant", None), "dependencies", []):
                code += _source(dep.call, 2, set())
            out.update({f"{m} {route.path}": code for m in route.methods if m not in ("HEAD", "OPTIONS")})
    return out


def open_doors() -> set[str]:
    return {name for name, code in _codes().items() if not _ASKS.search(code)}


def known() -> dict[str, str]:
    out, reason = {}, ""
    for line in LIST.read_text(encoding="utf-8").splitlines():
        if line.startswith("## "):
            reason = line[3:].strip()
        elif line.strip() and not line.startswith("#"):
            out[line.strip()] = reason
    return out


def test_no_new_address_answers_strangers_unseen():
    new = open_doors() - set(known())
    assert not new, ("these answer without a sign-in: ask who is calling (app/api/caller.py), or give each its line and reason in "
                     f"{LIST.name}: " + "; ".join(sorted(new)))


def test_the_list_is_true_and_every_line_has_a_reason():
    gone = set(known()) - open_doors()
    assert not gone, "no longer open (good): take them off the list: " + "; ".join(sorted(gone))
    assert all(len(reason) > 20 for reason in known().values())


def test_what_costs_money_is_counted():
    codes = _codes()
    free = [door for door, reason in known().items() if reason.startswith("costs money") and not _STOPS.search(codes.get(door, ""))]
    assert not free, "a stranger could call these for ever: use app/services/paid_guard.py: " + "; ".join(free)
