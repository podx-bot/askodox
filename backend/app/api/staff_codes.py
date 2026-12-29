"""Staff pages never see a code that can be turned back into a phone number (full audit 2026-12-28).

The tables hold people under a plain hash of the account id (``command_center._ref``, ``test_diagnostics.user_ref`` and their
like). Those stay: blocks, consents and message switches hang on them. On the way OUT of every staff address the code is put
under the server's secret (``person_ref.cover``), on the way IN it is opened again (``person_ref.uncover``), so no single page has
to think of it. A code from a page that was opened before this change still works.
"""
from __future__ import annotations

import csv
import io
import re
from typing import Any
from urllib.parse import unquote, urlencode, parse_qsl

from starlette.concurrency import run_in_threadpool

from app.services import person_ref

STAFF = "/admin/"
LONG = 32_000  # letters: a longer page is worked through in a thread, everybody else goes on meanwhile
# Boxes that hold a person's code, and boxes that hold one now and then (who made it, what it was about).
PERSON = ("user_ref", "subject_ref", "seller_ref", "merchant_ref", "owner_ref")
SOMETIMES = ("created_by", "updated_by", "actor", "entity_id", "target", "customer")
_KEYED = re.compile(r'("(?:%s)"\s*:\s*")([0-9a-f]{10,16})(?=")' % "|".join(PERSON))
_BARE = re.compile(r'("(?:%s)"\s*:\s*")([0-9a-f]{16}|[0-9a-f]{12})(?=")' % "|".join(SOMETIMES))
_LISTED = re.compile(r'("user_refs"\s*:\s*)(\[[^\]]*\]|"[^"]*")')
_TAGGED = re.compile(r"\b(user:)([0-9a-f]{16})(?![0-9a-zA-Z])")
_CODE = re.compile(r"(?<![0-9a-zA-Z.])[0-9a-f]{10,16}(?![0-9a-zA-Z])")


def covered(text: str) -> str:
    """A JSON answer with every person's code under the secret."""
    def one(found: "re.Match[str]") -> str:
        return found.group(1) + person_ref.cover(found.group(2))

    for pattern in (_KEYED, _BARE, _TAGGED):
        text = pattern.sub(one, text)
    return _LISTED.sub(lambda m: m.group(1) + _CODE.sub(lambda c: person_ref.cover(c.group(0)), m.group(2)), text)


def covered_csv(text: str) -> str:
    rows = list(csv.reader(io.StringIO(text)))
    if not rows:
        return text
    where = [i for i, name in enumerate(rows[0]) if name in PERSON + SOMETIMES + ("user_refs",)]
    if not where:
        return text
    out = io.StringIO()
    writer = csv.writer(out)
    writer.writerow(rows[0])
    for row in rows[1:]:
        for i in where:
            if i < len(row):
                row[i] = _CODE.sub(lambda c: person_ref.cover(c.group(0)), row[i])
        writer.writerow(row)
    return out.getvalue()


def _hidden(kind: str, body: bytes) -> bytes:
    try:
        text = body.decode("utf-8")
    except UnicodeDecodeError:
        return body
    changed = covered(text) if kind == "json" else covered_csv(text)
    return body if changed == text else changed.encode("utf-8")


class StaffCodesMiddleware:
    """Innermost: the routes read and write the stored codes, the staff page only ever holds the covered ones."""

    def __init__(self, app: Any) -> None:
        self.app = app

    async def __call__(self, scope: Any, receive: Any, send: Any) -> None:
        if scope.get("type") != "http" or not str(scope.get("path") or "").startswith(STAFF):
            return await self.app(scope, receive, send)
        scope, receive = await self._opened(scope, receive)
        start: Any = None
        kind = ""
        parts: list[bytes] = []

        async def tell(message: Any) -> None:
            nonlocal start, kind
            if message.get("type") == "http.response.start":
                headers = {k.lower(): v for k, v in message.get("headers") or ()}
                said = headers.get(b"content-type", b"")
                kind = "json" if said.startswith(b"application/json") else "csv" if said.startswith(b"text/csv") else ""
                if not kind or b"content-encoding" in headers:
                    kind = ""
                    return await send(message)
                start = message
                return None
            if not kind or message.get("type") != "http.response.body":
                return await send(message)
            parts.append(message.get("body") or b"")
            if message.get("more_body"):
                return None
            body = b"".join(parts)
            body = _hidden(kind, body) if len(body) <= LONG else await run_in_threadpool(_hidden, kind, body)
            headers = [(k, str(len(body)).encode() if k.lower() == b"content-length" else v) for k, v in start.get("headers") or ()]
            await send({**start, "headers": headers})
            await send({"type": "http.response.body", "body": body})

        await self.app(scope, receive, tell)

    async def _opened(self, scope: Any, receive: Any) -> tuple[Any, Any]:
        path, query = str(scope.get("path") or ""), (scope.get("query_string") or b"").decode("latin-1")
        opened = person_ref.uncover(path)
        if opened != path:
            scope = {**scope, "path": opened, "raw_path": person_ref.uncover((scope.get("raw_path") or path.encode()).decode("latin-1")).encode("latin-1")}
        if "u." in unquote(query):
            pairs = [(k, person_ref.uncover(v)) for k, v in parse_qsl(query, keep_blank_values=True)]
            scope = {**scope, "query_string": urlencode(pairs).encode("latin-1")}
        headers = {k.lower(): v for k, v in scope.get("headers") or ()}
        if scope.get("method") in ("GET", "HEAD", "OPTIONS") or not headers.get(b"content-type", b"").startswith(b"application/json"):
            return scope, receive
        parts: list[bytes] = []
        while True:
            message = await receive()
            if message.get("type") != "http.request":
                gone = message

                async def left() -> Any:
                    return gone

                return scope, left
            parts.append(message.get("body") or b"")
            if not message.get("more_body"):
                break
        body = b"".join(parts)
        if b"u." in body:
            try:
                body = person_ref.uncover(body.decode("utf-8")).encode("utf-8")
            except UnicodeDecodeError:
                pass
            scope = {**scope, "headers": [(k, str(len(body)).encode() if k.lower() == b"content-length" else v)
                                          for k, v in scope.get("headers") or ()]}
        given = False

        async def take() -> Any:
            nonlocal given
            if given:
                return await receive()
            given = True
            return {"type": "http.request", "body": body, "more_body": False}

        return scope, take
