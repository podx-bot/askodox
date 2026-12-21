"""Document due-date reminders (owner 2026-12-11): /api/me/due.

* POST /api/me/due/read  -- a photo of a policy / bill / RC -> the అవును / సరిచెయ్యి / కాదు card (nothing saved; one AI Credits
  ``image`` use, given back when nothing could be read).
* POST /api/me/due       -- the person's yes: what the card listed is kept.
* GET  /api/me/due       -- their reminders. POST /{id}/paid ("కట్టాను"), POST /{id}/stop ("ఇక గుర్తు చేయొద్దు"; owner 2026-12-20: no ఆపు), DELETE /{id}.
"""
from __future__ import annotations

import base64
import uuid
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import due_reminders, rate_limit
from app.services.due_reminders import DueError, DueReminders

router = APIRouter(prefix="/api/me/due", tags=["due reminders"])


def service(container: Any) -> DueReminders:
    existing = getattr(container, "due_reminders", None)
    if existing is None or existing.db_path != container.settings.database_path:
        from app.services.push_service import push_service

        push = push_service(container)

        def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
            push.notify(user_id, title=title, body=body, route=route, event_key=event_key)

        existing = DueReminders(container.settings.database_path, notify=notify)
        try:
            container.due_reminders = existing
        except Exception:
            pass
    return existing


def _call(fn, *args):
    try:
        return fn(*args)
    except DueError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message}) from None


class DueReadIn(BaseModel):
    images: List[Dict[str, Any]] = Field(default_factory=list, max_length=2)


class DueSaveIn(BaseModel):
    kind: str = Field(max_length=20)
    title: str = Field(default="", max_length=60)
    last4: str = Field(default="", max_length=4)
    due_on: str = Field(max_length=10)
    amount_paise: Optional[int] = Field(default=None, ge=0)
    every: str = Field(default="", max_length=10)
    marks: List[int] = Field(default_factory=list, max_length=4)


@router.post("/read")
async def due_read(body: DueReadIn, request: Request) -> dict:
    from app.api.routes.ai_credits import ai_credits
    from app.services.ai_credits import CreditsError

    user = _authenticated_app_user(request)
    rate_limit.check(request, "due-read", limit=20)
    photos = []
    for entry in body.images:
        raw = str(entry.get("data") or "")
        if len(raw) > 6_000_000:
            raise HTTPException(status_code=413, detail="Photo too large. Use a smaller picture.")
        try:
            data = base64.b64decode(raw, validate=False)
        except Exception:
            raise HTTPException(status_code=400, detail="Photo could not be read.") from None
        mime = str(entry.get("mime") or "image/jpeg").lower()
        if mime not in ("image/jpeg", "image/png", "image/webp"):
            raise HTTPException(status_code=400, detail="Send a JPEG or PNG photo.")
        if data:
            photos.append((data, mime))
    if not photos:
        raise HTTPException(status_code=400, detail="Send a photo of the paper.")
    container: Any = request.app.state.container
    credits = ai_credits(container)
    ref = f"due:{uuid.uuid4().hex}"
    try:
        credits.reserve(user, "photo_read", ref)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
        raise
    out = await run_in_threadpool(due_reminders.read_paper, getattr(container, "universal_image_service", None), photos)
    if not out["read"]:
        credits.release(user, ref)
    return due_reminders.card(out)


@router.get("")
def due_list(request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"reminders": service(request.app.state.container).mine(user)}


@router.post("")
def due_save(body: DueSaveIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check(request, "due-save", limit=30)
    return _call(service(request.app.state.container).save, user, body.model_dump())


@router.post("/{rid}/paid")
def due_paid(rid: str, request: Request) -> dict:
    return _call(service(request.app.state.container).paid, _authenticated_app_user(request), rid)


@router.post("/{rid}/stop")
def due_stop(rid: str, request: Request) -> dict:
    return _call(service(request.app.state.container).stop, _authenticated_app_user(request), rid)


@router.delete("/{rid}")
def due_delete(rid: str, request: Request) -> dict:
    return _call(service(request.app.state.container).delete, _authenticated_app_user(request), rid)


def send_due(container: Any) -> Any:
    return service(container).send_due()
