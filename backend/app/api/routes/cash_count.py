"""Cash count: POST /api/me/cash-count/read -- one photo of notes / coins -> how many of each value + the total.

Signed in; one AI Credits ``image`` use per photo (free while charging is OFF; given back when nothing was counted).
Nothing is stored: the photo and the slip stay on the person's own phone.
"""
from __future__ import annotations

import base64
from typing import Any, Dict, List
import uuid

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.ai_credits import ai_credits
from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import cash_count, note_check, rate_limit
from app.services.ai_credits import CreditsError

router = APIRouter(tags=["cash-count"])


class CashCountIn(BaseModel):
    data: str = ""
    mime: str = "image/jpeg"


@router.post("/api/me/cash-count/read")
async def cash_count_read(body: CashCountIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check(request, "cash-count", limit=30)
    if len(body.data) > 6_000_000:
        raise HTTPException(status_code=413, detail="Photo too large. Use a smaller picture.")
    try:
        data = base64.b64decode(body.data, validate=False)
    except Exception:
        raise HTTPException(status_code=400, detail="Photo could not be read.") from None
    mime = str(body.mime or "image/jpeg").lower()
    if mime not in ("image/jpeg", "image/png", "image/webp"):
        raise HTTPException(status_code=400, detail="Send a JPEG or PNG photo.")
    if not data:
        raise HTTPException(status_code=400, detail="Send a photo of the money.")
    container: Any = request.app.state.container
    credits = ai_credits(container)
    ref = f"cash:{uuid.uuid4().hex}"
    try:
        credits.reserve(user, "image", ref)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
        raise
    out = await run_in_threadpool(cash_count.count, getattr(container, "universal_image_service", None), (data, mime))
    if not out["read"]:
        credits.release(user, ref)
    return out


class NoteCheckIn(BaseModel):
    # [{"kind": "flat"|"tilt"|"light"|"uv", "data": base64, "mime": ...}]
    photos: List[Dict[str, Any]] = Field(default_factory=list, max_length=4)


@router.post("/api/me/cash-count/note-check")
async def note_check_read(body: NoteCheckIn, request: Request) -> dict:
    """One note in 3-4 photos -> which RBI security features were seen. Never says genuine / fake."""
    user = _authenticated_app_user(request)
    rate_limit.check(request, "note-check", limit=20)
    photos, seen = [], set()
    for entry in body.photos[:4]:
        kind = str(entry.get("kind") or "").lower()
        if kind not in note_check.KINDS or kind in seen:
            raise HTTPException(status_code=400, detail="Each photo needs a kind: flat, tilt, light or uv (once each).")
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
            seen.add(kind)
            photos.append((kind, data, mime))
    if "flat" not in seen or len(photos) < 2:
        raise HTTPException(status_code=400, detail="Send the flat photo and at least one more (tilted or against light).")
    container: Any = request.app.state.container
    credits = ai_credits(container)
    ref = f"note:{uuid.uuid4().hex}"
    try:
        credits.reserve(user, "image", ref)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
        raise
    out = await run_in_threadpool(note_check.check, getattr(container, "universal_image_service", None), photos)
    if not out["read"]:
        credits.release(user, ref)
    return out
