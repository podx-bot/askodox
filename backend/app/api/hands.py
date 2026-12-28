"""The server's hands: quick work always finds a free one (full audit, owner 2026-12-28, speed-2).

Every ordinary page runs in one of the server's worker threads, its hands. There were 40 for everything, and a chat, a photo
look or a voice line holds one for as long as an outside company needs to answer. With 40 people waiting for an AI, a cashier's
bill, a new order and the Home page of everybody stood still for up to ten seconds. Now:

* `HANDS` hands are for quick work, always;
* work known to be slow (`LANES`) brings a hand of its own for as long as it runs, and only so many of each kind run at once; more
  wait in line for some seconds and are then asked, in plain words, to try again;
* anything else that still runs after `LONG` seconds brings its own hand from then on, so a new slow page needs no row here;
* a chat answer being written holds no hand at all (its words come over the loop), an open shop page waiting for news neither.

One address without a sign-in gets at most half of a line (a mobile company can put a whole town behind one address, so not less):
somebody who floods the open doors never takes all the places from everybody else.

A line is joined only when the whole request has arrived: a slow phone sending a photo keeps nobody waiting. Pure ASGI, one loop,
no lock. Change a number without a new build: env ``ASKODOX_HANDS=60``, ``ASKODOX_LANES={"voice": 90}``.
"""
from __future__ import annotations

import asyncio
import json
import os
import re
import weakref
from dataclasses import dataclass
from typing import Any, Callable, Dict, Optional, Tuple

import anyio.to_thread
from starlette.responses import JSONResponse

HANDS = 40
MORE = 200  # never more own hands than this, whatever runs
LONG = 2.0  # seconds
BUSY = {"detail": "Many people are asking right now. Please try again in a few seconds.",
        "message_te": "ఇప్పుడు చాలా మంది అడుగుతున్నారు. కొన్ని సెకన్ల తర్వాత మళ్లీ ప్రయత్నించండి."}


@dataclass(frozen=True)
class Lane:
    name: str
    most: int  # of these at once in one process
    wait: float  # how long one waits in line before "try again": shorter than the app's own patience
    own_hand: bool
    paths: "re.Pattern[str]"


LANES: Tuple[Lane, ...] = (
    # The answer is written in a thread of its own (in_app_assistant.py), so no hand; the number only keeps a flood out.
    Lane("chat", 100, 25.0, False, re.compile(r"^/api/in-app/assistant/stream$")),
    # Apart from the pictures: a shop's payment sound comes this way. The phone's own voice speaks after a "try again".
    Lane("voice", 60, 8.0, True, re.compile(r"^/api/in-app/voice/|^/c/[^/]+/voice$|^/api/buddy/(?:voice|answer|line/)")),
    Lane("slow", 80, 25.0, True, re.compile(
        r"^/api/in-app/(?:assistant$|guide/ask$|face-talk/|write-for-app$|explain/|photo-video/)"
        r"|^/api/(?:images/|attachments/|vision/inspect$|companion/guide/(?:start|step)$|money-study/insurer$|camera-study/clip$)"
        r"|^/api/me/(?:[a-z]+-talk$|cash-count/|photo-count/|product-check$|vault/read$|cloth-views$|auto-dub/(?:voice|draft(?:/file)?)$|"
        r"auto-dub/[^/]+/make$|mentor/ask$|interview/(?:start|answer|change)$|guide-session/turn$|page-wish/turn$|skills/draft$|"
        r"due-reminders/read$)"
        r"|^/api/buddy/(?:video|pet/videos)$|^/api/calls/[^/]+/ai-|^/api/pos/form-fill$|^/api/(?:auto-response|finance/items/[^/]+)/ask$"
        r"|^/api/videos/(?:native/)?[^/]+/(?:study|ask|market|explain)$|^/deals/(?:discover|similar|[^/]+/matches)$"
        r"|^/c/[^/]+/say$|^/b/[^/]+/return$|^/(?:vision|documents)/analyze"
        r"|/camera-eyes/(?:live-|clip-look|view-look|plan-look|event-look|guess$|ask$|say$)|/camera-work/(?:read|goods|reel)$"
        r"|/camera-study/[^/]+/clip|/cameras/(?:[^/]+/read|find-racks)$|/desk/(?:assist|menu/(?:photo|video(?:/file)?|parse|site|sort))$"
        r"|/(?:purchases|products)/photo$|^/api/pos/(?:businesses/[^/]+|me)/agents/[^/]+/ask$|^/api/pos/businesses/[^/]+/ask$"
        r"|^/admin/cc/(?:assistant/ask$|smart-entry$|workspace/(?:reviews/read|read-screenshot|fill-from-photos|image-edit|"
        r"items/[^/]+/(?:ai-video|reel)|collections/ai-video|studio/purchases/[^/]+/(?:video|edit|publish|youtube)|"
        r"finance/[^/]+/(?:documents|study))$)")),
)
# Waits on the loop, not in a hand: never counted as long.
NO_HAND = re.compile(r"/changes$|^/api/in-app/assistant/stream$")


def lane_of(path: str) -> Optional[Lane]:
    return next((lane for lane in LANES if lane.paths.search(path)), None)


def _numbers() -> Tuple[int, Dict[str, int]]:
    try:
        hands = max(8, int(os.getenv("ASKODOX_HANDS", "") or HANDS))
    except ValueError:
        hands = HANDS
    try:
        changed = {str(k): max(1, int(v)) for k, v in json.loads(os.getenv("ASKODOX_LANES", "") or "{}").items()}
    except (TypeError, ValueError, AttributeError):
        changed = {}
    return hands, {lane.name: changed.get(lane.name, lane.most) for lane in LANES}


class _Loop:
    """What runs now on ONE event loop (the server has one; tests make many)."""

    def __init__(self) -> None:
        self.hands, self.most = _numbers()
        self.limiter = anyio.to_thread.current_default_thread_limiter()
        self.line = {name: asyncio.Semaphore(n) for name, n in self.most.items()}
        self.running = {name: 0 for name in self.most}
        self.guests: Dict[Tuple[str, str], int] = {}  # (line, address) -> how many of its guests stand or run there
        self.own = 0  # requests that brought their own hand
        self.fit()

    def fit(self) -> None:
        self.limiter.total_tokens = self.hands + min(self.own, MORE)

    def bring(self, more: int) -> None:
        self.own += more
        self.fit()


_loops: "weakref.WeakKeyDictionary[Any, _Loop]" = weakref.WeakKeyDictionary()


def _here() -> _Loop:
    loop = asyncio.get_running_loop()
    found = _loops.get(loop)
    if found is None:
        found = _loops[loop] = _Loop()
    return found


def share() -> float:
    """How full this process is, 1.0 = no quick hand is free or a line is full (serve.py opens one more process then)."""
    here = _here()
    quick = (here.limiter.borrowed_tokens - min(here.own, MORE)) / here.hands
    return max(0.0, quick, *(here.running[name] / most for name, most in here.most.items()))


class _Full(ValueError):
    pass


class HandsMiddleware:
    def __init__(self, app: Any, signed_in: Optional[Callable[[Dict[bytes, bytes]], bool]] = None) -> None:
        self.app = app
        self.signed_in = signed_in

    def _guest(self, scope: Any, headers: Dict[bytes, bytes]) -> str:
        """The address of somebody who has not signed in, "" = signed in (or nobody told how to know)."""
        if self.signed_in is None or self.signed_in(headers):
            return ""
        from starlette.requests import Request

        from app.services.rate_limit import client_key

        return client_key(Request(scope))

    async def __call__(self, scope: Any, receive: Callable[..., Any], send: Callable[..., Any]) -> None:
        if scope.get("type") != "http":
            return await self.app(scope, receive, send)
        here, path = _here(), str(scope.get("path") or "")
        lane = lane_of(path)
        if lane is None:
            if NO_HAND.search(path):
                return await self.app(scope, receive, send)
            return await self._unknown(here, scope, receive, send)
        in_line = refused = answered = False
        headers = dict(scope.get("headers") or ())
        guest: Optional[Tuple[str, str]] = None

        async def join() -> None:
            nonlocal in_line, refused, guest
            address = self._guest(scope, headers)
            if address:
                mine = (lane.name, address)
                if here.guests.get(mine, 0) >= max(1, here.most[lane.name] // 2):
                    refused = True
                    raise _Full()
                guest = mine
                here.guests[mine] = here.guests.get(mine, 0) + 1
            try:
                await asyncio.wait_for(here.line[lane.name].acquire(), lane.wait)
            except asyncio.TimeoutError:
                refused = True
                raise _Full() from None
            in_line = True
            here.running[lane.name] += 1
            if lane.own_hand:
                here.bring(1)

        async def take() -> Any:
            message = await receive()
            if message.get("type") == "http.request" and not message.get("more_body") and not in_line and not answered:
                await join()  # everything has arrived: now it is this request's turn
            return message

        async def tell(message: Any) -> None:
            nonlocal answered
            if refused:
                if not answered:
                    answered = True
                    await _say_busy(send)
                return
            answered = True
            await send(message)

        try:
            if headers.get(b"content-length", b"0") == b"0" and b"transfer-encoding" not in headers:
                await join()  # nothing more to come
            await self.app(scope, take, tell)
        except Exception:
            if not refused:
                raise
            if not answered:
                await _say_busy(send)
        finally:
            if guest is not None:
                here.guests[guest] -= 1
                if here.guests[guest] <= 0:
                    del here.guests[guest]
            if in_line:
                here.running[lane.name] -= 1
                here.line[lane.name].release()
                if lane.own_hand:
                    here.bring(-1)

    async def _unknown(self, here: _Loop, scope: Any, receive: Any, send: Any) -> None:
        brought = False

        def long() -> None:
            nonlocal brought
            brought = True
            here.bring(1)

        clock = asyncio.get_running_loop().call_later(LONG, long)
        try:
            await self.app(scope, receive, send)
        finally:
            clock.cancel()
            if brought:
                here.bring(-1)


async def video_busy(request: Any, error: Exception) -> JSONResponse:
    """A person's video found no turn in time (services/video_turns.py): the same "try again"."""
    return JSONResponse(BUSY, status_code=503, headers={"Retry-After": "30"})


async def _say_busy(send: Callable[..., Any]) -> None:
    body = json.dumps(BUSY, ensure_ascii=False).encode()
    await send({"type": "http.response.start", "status": 503, "headers": [
        (b"content-type", b"application/json"), (b"content-length", str(len(body)).encode()), (b"retry-after", b"5")]})
    await send({"type": "http.response.body", "body": body})
