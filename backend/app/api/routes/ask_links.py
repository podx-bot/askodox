"""AI ask links (ask_links.py): the sender's own links (sign-in) + the public page /c/<token> (no sign-in).

The page answers only from the sender's facts; each AI answer is one AI Credits `chat` use of the SENDER (free while
charging is OFF; given back when no model answered). Public calls are rate-limited per client.
"""
from __future__ import annotations

import uuid
from typing import Any, List

from fastapi import APIRouter, File, Form, HTTPException, Request, UploadFile
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import HTMLResponse, RedirectResponse, Response
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import paid_guard, rate_limit
from app.services.ask_link_page import SCRIPT, render
from app.services.ask_links import AskLinkError, AskLinks

router = APIRouter(tags=["AI ask links"])
CSP = ("default-src 'self'; script-src 'self'; style-src 'unsafe-inline'; img-src 'self' data:; media-src 'self' blob:;"
       " connect-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'")


def _links(request: Request) -> AskLinks:
    container: Any = request.app.state.container
    existing = getattr(container, "ask_links", None)
    if existing is not None:
        return existing
    ai = getattr(container, "universal_ai_assistant_service", None)

    def answer(prompt: str) -> str:
        return ai.write_text(prompt, max_tokens=300) if ai is not None else ""

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        try:
            from app.services.push_service import push_service

            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
        except Exception:
            pass

    existing = AskLinks(container.settings.database_path, answer=answer, notify=notify)
    try:
        container.ask_links = existing
    except Exception:
        pass
    return existing


def _call(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except AskLinkError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})


def _credits(request: Request):
    """Reserve / give back one `chat` use of the link's SENDER for one AI answer."""
    from app.api.routes.ai_credits import ai_credits
    from app.services.ai_credits import CreditsError

    credits = ai_credits(request.app.state.container)
    refs: dict = {}

    def charge(owner: str) -> bool:
        ref = f"asklink:{uuid.uuid4().hex}"
        try:
            credits.reserve(owner, "chat", ref)
        except CreditsError:
            return False
        refs[owner] = ref
        return True

    def refund(owner: str) -> None:
        if owner in refs:
            credits.release(owner, refs.pop(owner))

    return charge, refund


# ------------------------------------------------------------------ sender (signed in)
class AskLinkIn(BaseModel):
    owner_label: str = Field(default="", max_length=60)
    to_name: str = Field(default="", max_length=40)
    ask: str = Field(default="", max_length=400)
    facts: str = Field(default="", max_length=1500)
    choices: List[str] = Field(default_factory=list, max_length=4)
    lang: str = Field(default="te", max_length=8)


class SayIn(BaseModel):
    text: str = Field(default="", max_length=500)


@router.get("/api/me/ask-links")
def my_ask_links(request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"links": _links(request).mine(user)}


@router.post("/api/me/ask-links")
def create_ask_link(body: AskLinkIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check(request, "ask-link-create", limit=20)
    link = _call(_links(request).create, user, owner_label=body.owner_label, to_name=body.to_name, ask=body.ask,
                 facts=body.facts, choices=body.choices, lang=body.lang)
    return {"link": link}


@router.post("/api/me/ask-links/{token}/say")
def owner_say(token: str, body: SayIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"link": _call(_links(request).owner_say, user, token, body.text)}


@router.post("/api/me/ask-links/{token}/seen")
def owner_seen(token: str, request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"link": _call(_links(request).seen, user, token)}


@router.post("/api/me/ask-links/{token}/close")
def owner_close(token: str, request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"link": _call(_links(request).close, user, token)}


# ------------------------------------------------------------------ the person (public, no sign-in)
@router.get("/c/static/ask.js")
def ask_script() -> Response:
    return Response(SCRIPT, media_type="application/javascript", headers={"Cache-Control": "public, max-age=600"})


@router.get("/c/{token}", response_class=HTMLResponse)
def ask_page(token: str, request: Request) -> HTMLResponse:
    rate_limit.check(request, "ask-link-view", limit=60)
    data = _links(request).view(token)
    return HTMLResponse(render(data, token), status_code=200 if data else 404,
                        headers={"Cache-Control": "no-store", "Referrer-Policy": "no-referrer",
                                 "Content-Security-Policy": CSP, "X-Frame-Options": "DENY"})


@router.post("/c/{token}/say")
async def ask_page_say(token: str, request: Request, text: str = Form(default="")) -> Response:
    rate_limit.check(request, "ask-link-say", limit=20)
    links = _links(request)
    if links.view(token) is None:
        raise HTTPException(status_code=404, detail="gone")
    charge, refund = _credits(request)
    try:
        await run_in_threadpool(links.say, token, text, charge=charge, refund=refund)
    except AskLinkError:
        pass  # the page shows the state (closed / empty) on reload
    return RedirectResponse(f"/c/{token}", status_code=303)


@router.post("/c/{token}/voice")
async def ask_page_voice(token: str, request: Request, audio: UploadFile = File(...)) -> dict:
    rate_limit.check(request, "ask-link-say", limit=20)
    links = _links(request)
    if links.view(token) is None:
        raise HTTPException(status_code=404, detail="gone")
    data = await audio.read(4_000_001)
    if not data or len(data) > 4_000_000:
        raise HTTPException(status_code=400, detail="audio")
    if not links.open_for_words(token):  # closed, or enough was said: nothing is paid for a talk that cannot go on
        raise HTTPException(status_code=409, detail="closed")
    await run_in_threadpool(paid_guard.allow, request, "listen")
    container: Any = request.app.state.container
    mime = str(audio.content_type or "audio/webm").split(";")[0]
    result = await run_in_threadpool(container.voice_assistant_service.transcribe, audio_bytes=data, mime_type=mime)
    said = str((result or {}).get("transcript") or (result or {}).get("text") or "").strip()
    if not said:
        raise HTTPException(status_code=422, detail="not_heard")
    charge, refund = _credits(request)
    out = await run_in_threadpool(_call, links.say, token, said, charge=charge, refund=refund)
    return {"heard": said, **out}
