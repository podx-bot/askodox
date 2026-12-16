"""Photo count: POST /api/me/photo-count/read -- one photo + what to count -> the count with a dot on each one.

Signed in; one AI Credits ``image`` use per photo (free while charging is OFF; given back when nothing was counted).
Nothing is stored: the photo and the slip stay on the person's own phone.
"""
from __future__ import annotations

import base64
from typing import Any
import uuid

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel

from app.api.routes.ai_credits import ai_credits
from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import photo_count, rate_limit
from app.services.ai_credits import CreditsError

router = APIRouter(tags=["photo-count"])


class PhotoCountIn(BaseModel):
    data: str = ""
    mime: str = "image/jpeg"
    what: str = ""
    grades: list = []  # camera AI produce sorting: e.g. ["ripe", "half", "raw", "spoiled"]


@router.post("/api/me/photo-count/read")
async def photo_count_read(body: PhotoCountIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check(request, "photo-count", limit=30)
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
        raise HTTPException(status_code=400, detail="Send a photo.")
    container: Any = request.app.state.container
    credits = ai_credits(container)
    ref = f"count:{uuid.uuid4().hex}"
    try:
        credits.reserve(user, "photo_read", ref)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
        raise
    out = await run_in_threadpool(photo_count.count, getattr(container, "universal_image_service", None), (data, mime),
                                 body.what[:60], photo_count.grades_of(body.grades))
    if not out["read"]:
        credits.release(user, ref)
    return out
