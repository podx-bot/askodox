"""How big a request may be (full audit, owner 2026-12-28).

FastAPI reads a whole request into memory before any sign-in check or limit runs, so a few huge ones from a stranger could
stop the only server for every shop. This stands in front of everything:

* somebody signed in may send as much as the biggest page needs; the page's own smaller limit comes after;
* a guest may send `GUEST` bytes, and more only at the doors where guests really send photos, sound or files (`DOORS`);
* all JSON being received at one moment has one ceiling: above it the next big one waits its turn (503, "try again");
* a `Range` header asks for one piece of a file, a few at most. A long one kept the whole server busy while it was read
  (CVE-2025-62727: the time grows with the square of its length), so such a header is left out and the whole file goes.

A new page where people WITHOUT sign-in send files needs one row in `DOORS`.
"""
from __future__ import annotations

import json
from typing import Any, Callable

MB = 1024 * 1024
GUEST = 2 * MB
SIGNED = 90 * MB
FORM = 140 * MB  # somebody signed in, a file sent as a form: it goes to the disk, not into memory
DOORS: tuple[tuple[str, int], ...] = (
    ("/api/attachments/", 72 * MB), ("/vision/", 72 * MB), ("/documents/", 30 * MB), ("/api/vision/inspect", 72 * MB),
    ("/api/in-app/voice/transcribe", 12 * MB), ("/api/camera-study/", 130 * MB), ("/c/", 6 * MB), ("/b/", 14 * MB),
    ("/t/", 14 * MB), ("/s/", 30 * MB), ("/print", 30 * MB), ("/api/inbound/", 30 * MB), ("/ondc/", 5 * MB),
)
RANGE_LETTERS, RANGE_PIECES = 200, 5  # players and phones ask for ONE piece
BIG = MB  # only what is bigger than this is counted together
TOGETHER = 250 * MB
TOO_BIG = {"detail": "This is too big to send. Please send a smaller photo or a shorter video.",
           "message_te": "ఇది చాలా పెద్దగా ఉంది. చిన్న ఫోటో లేదా తక్కువ నిడివి వీడియో పంపండి."}
BUSY = {"detail": "Many big files are coming in right now. Please try again in a minute.",
        "message_te": "ఇప్పుడు చాలా పెద్ద ఫైళ్లు వస్తున్నాయి. ఒక నిమిషం తర్వాత మళ్లీ ప్రయత్నించండి."}


def limit_for(path: str, signed: bool, form: bool = False) -> int:
    if signed:
        return FORM if form else SIGNED
    return next((size for door, size in DOORS if path.startswith(door)), GUEST)


def without_long_range(scope: Any) -> Any:
    headers = scope.get("headers") or ()
    if not any(name.lower() == b"range" and (len(value) > RANGE_LETTERS or value.count(b",") >= RANGE_PIECES)
               for name, value in headers):
        return scope
    return {**scope, "headers": [(n, v) for n, v in headers if n.lower() != b"range"]}


class BodyLimitMiddleware:
    def __init__(self, app: Any, signed_in: Callable[[dict[bytes, bytes]], bool]) -> None:
        self.app = app
        self.signed_in = signed_in
        self.coming = 0  # bytes of big JSON requests being received now, in this process (one event loop: no lock)

    async def __call__(self, scope: Any, receive: Any, send: Any) -> None:
        if scope.get("type") == "http":
            scope = without_long_range(scope)
        if scope.get("type") != "http" or scope.get("method") in ("GET", "HEAD", "OPTIONS"):
            return await self.app(scope, receive, send)
        headers = dict(scope.get("headers") or ())
        path = str(scope.get("path") or "")
        try:
            said = int(headers.get(b"content-length") or 0)
        except ValueError:
            said = 0
        form = b"multipart/" in (headers.get(b"content-type") or b"")
        most = limit_for(path, False)
        if said > most or b"content-length" not in headers:  # only then is it worth asking who is sending
            most = max(most, limit_for(path, self.signed_in(headers), form))
        if said > most:
            return await _answer(send, 413, TOO_BIG)
        in_memory = not form
        if in_memory and said > BIG and self.coming + said > TOGETHER:
            return await _answer(send, 503, BUSY)
        got, counted, over, answered = 0, 0, False, False

        async def take() -> Any:
            nonlocal got, counted, over
            message = await receive()
            if message.get("type") == "http.request":
                got += len(message.get("body") or b"")
                if in_memory and got > BIG and got > counted:
                    self.coming += got - counted
                    counted = got
                if got > most:
                    over = True
                    raise ValueError("request too big")
            return message

        async def tell(message: Any) -> None:
            nonlocal answered
            if over:
                if not answered:
                    answered = True
                    await _answer(send, 413, TOO_BIG)
                return
            answered = True
            await send(message)

        try:
            await self.app(scope, take, tell)
        except ValueError:
            if not over:
                raise
            if not answered:
                await _answer(send, 413, TOO_BIG)
        finally:
            self.coming -= counted


async def _answer(send: Any, status: int, words: dict[str, str]) -> None:
    body = json.dumps(words, ensure_ascii=False).encode()
    await send({"type": "http.response.start", "status": status, "headers": [
        (b"content-type", b"application/json"), (b"content-length", str(len(body)).encode()), (b"connection", b"close")]})
    await send({"type": "http.response.body", "body": body})
