"""An outside company that does not answer gets a short rest (full audit, owner 2026-12-28, speed-8).

Before, nobody remembered that a company was down: every chat, every spoken line and every map question waited through its whole
time limit again, one after the other, nearly a minute for one message. Every call goes through httpx, so one hook covers all of
them, also the ones written later:

* three times in a row no answer (no connection, too slow, a server error): the next calls fail at once for `rest` seconds and
  the caller goes on to its other company or its honest words;
* then ONE call tries again, the others still go past; when it is answered everybody comes back;
* no money left there (402, "insufficient quota" ...): ten minutes, for everything of that company;
* "too many just now" (429) is no failure, and Claude's "busy" (503 / 529) is waited for by the caller itself.

Claude's rest is short (10 s): the companies behind it often have no credit, so a long rest would mean no answer for anybody.
The processes of the server know it from each other (`shared_memory`). Only the company's name and the kind of failure are kept or
logged, never what was asked.
"""
from __future__ import annotations

import contextvars
import time
from contextlib import contextmanager
from dataclasses import dataclass
from typing import Any, Dict, Iterator, List, Optional, Tuple

import httpx

from app.services.shared_memory import shared

TIMES = 3  # in a row
FORGET = 120.0  # seconds: failures further apart than this are not "in a row"
TRY_FOR = 10.0  # while the one try runs, the others go past
_KIND = "company_rest"


@dataclass(frozen=True)
class Company:
    name: str
    rest: float = 30.0
    no_money: float = 600.0
    busy_is_down: bool = True  # False: the caller waits a moment and asks again by itself


COMPANIES: Dict[str, Company] = {
    "api.anthropic.com": Company("anthropic", rest=10.0, no_money=60.0, busy_is_down=False),
    "generativelanguage.googleapis.com": Company("gemini"),
    "api.openai.com": Company("openai"),
    "api.elevenlabs.io": Company("elevenlabs"),
    "api.sarvam.ai": Company("sarvam"),
    "maps.googleapis.com": Company("google maps"),
    "places.googleapis.com": Company("google places"),
    "routes.googleapis.com": Company("google routes"),
    # Web search has its own rest (brave_web_search_provider.py, web_search_chain.py); money and pushes are always asked.
}
_NO_MONEY = ("insufficient_quota", "quota_exceeded", "credit balance", "credits are depleted", "prepayment", "billing_not_active",
             "insufficient credits")
_ANYWAY: "contextvars.ContextVar[bool]" = contextvars.ContextVar("askodox_company_anyway", default=False)


class Resting(httpx.ConnectError):
    """Not asked at all: this company did not answer a moment ago."""


def _part(host: str, path: str) -> str:
    """What fails apart from the rest: one Gemini model, OpenAI's pictures, ElevenLabs' listening ..."""
    if "/models/" in path:
        return f"{host}/{path.split('/models/', 1)[1].split(':', 1)[0]}"
    steps = [s for s in path.split("/") if s]
    return f"{host}/{steps[1] if len(steps) > 1 else steps[0] if steps else ''}"


def _keys(host: str, path: str) -> Tuple[str, str]:
    return host, _part(host, path)


def may_ask(host: str, path: str, request: Optional[httpx.Request] = None) -> None:
    """Raises `Resting` while the company rests. After its rest the first caller becomes the one try."""
    company = COMPANIES.get(host)
    if company is None or _ANYWAY.get():
        return
    for key in _keys(host, path):
        seen = shared().get(_KIND, key)
        if not seen or not seen.get("until"):
            continue
        now = time.time()
        if seen["until"] <= now:  # its rest is over: is this call the one that tries?
            mine: List[bool] = []

            def take(state: Any) -> Any:
                if not state or not state.get("until") or state["until"] <= now:
                    mine.append(True)
                    return {**(state or {}), "times": TIMES - 1, "until": now + TRY_FOR}
                return state

            shared().change(_KIND, key, take, company.no_money + FORGET)
            if mine:
                continue
        raise Resting(f"{company.name} rests: {seen.get('why', '')}", request=request)


def answered(host: str, path: str) -> None:
    for key in _keys(host, path):
        if shared().get(_KIND, key):
            shared().pop(_KIND, key)


def _begun(host: str, path: str) -> None:
    """A streamed answer has begun: nobody goes past any more. Only its reader knows whether it also ended (`answered`)."""
    for key in _keys(host, path):
        if (shared().get(_KIND, key) or {}).get("until"):
            shared().change(_KIND, key, lambda state: {**state, "until": 0} if state else None, FORGET)


def failed(host: str, path: str, why: str, *, no_money: bool = False) -> None:
    company = COMPANIES.get(host)
    if company is None:
        return
    started: List[float] = []

    def more(state: Any) -> Any:
        state = dict(state or {})
        state["times"] = int(state.get("times") or 0) + 1
        state["why"] = why
        if no_money or state["times"] >= TIMES:
            rest = company.no_money if no_money else company.rest
            state["until"] = time.time() + rest
            started.append(rest)
        return state

    key = host if no_money else _part(host, path)
    shared().change(_KIND, key, more, company.no_money + FORGET if no_money else company.rest + FORGET)
    if started:
        print(f"ASKODOX COMPANY RESTS: {company.name} for={int(started[0])}s why={why}", flush=True)


def _looks_like_failure(company: Company, response: httpx.Response) -> Tuple[str, bool]:
    """(why, no money) -- ("", False) = it answered."""
    status = response.status_code
    if status < 400:
        return "", False
    if status in (400, 401, 402, 403, 429):
        words = ""
        try:
            words = str(response.read()[:4000], "utf-8", "ignore").lower()
        except Exception:  # noqa: BLE001 - the caller reads the answer (and its error) itself
            pass
        if status == 402 or any(w in words for w in _NO_MONEY):
            return f"no money ({status})", True
        return "", False
    if status >= 500 and (company.busy_is_down or status not in (503, 529)):
        return f"error {status}", False
    return "", False


def is_failure(error: BaseException) -> bool:
    """No answer came from the company. Our own full line (`PoolTimeout`) and a wrong address are not its fault."""
    return isinstance(error, httpx.TransportError) and not isinstance(error, (Resting, httpx.PoolTimeout, httpx.UnsupportedProtocol))


def resting() -> List[Dict[str, Any]]:
    """Who rests now, for the owner's pages: [{company, part, seconds, why}]."""
    now = time.time()
    out = []
    for key, state in shared().items(_KIND):
        left = float((state or {}).get("until") or 0) - now
        host, _, part = key.partition("/")
        if left > 0 and host in COMPANIES:
            out.append({"company": COMPANIES[host].name, "part": part, "seconds": int(left), "why": str(state.get("why") or "")})
    return out


def rests(company: str) -> bool:
    return any(row["company"] == company for row in resting())


@contextmanager
def ask_anyway() -> Iterator[None]:
    """A person of the staff presses "check now" (after a recharge): the company is really asked, and an answer ends its rest."""
    token = _ANYWAY.set(True)
    try:
        yield
    finally:
        _ANYWAY.reset(token)


def install() -> None:
    """The one hook, once in a process."""
    if getattr(httpx.Client.send, "_askodox_rest", False):
        return
    original = httpx.Client.send

    def send(self: httpx.Client, request: httpx.Request, *args: Any, **kwargs: Any) -> httpx.Response:
        host = request.url.host or ""
        company = COMPANIES.get(host)
        if company is None:
            return original(self, request, *args, **kwargs)
        path = request.url.path
        may_ask(host, path, request)
        try:
            response = original(self, request, *args, **kwargs)
        except Exception as error:
            if is_failure(error):
                failed(host, path, type(error).__name__)
            raise
        why, no_money = _looks_like_failure(company, response)
        if why:
            failed(host, path, why, no_money=no_money)
        elif kwargs.get("stream"):
            _begun(host, path)
        else:
            answered(host, path)
        return response

    send._askodox_rest = True  # type: ignore[attr-defined]
    httpx.Client.send = send  # type: ignore[assignment]
