"""Cash count: POST /api/me/cash-count/read -- one photo of notes / coins -> how many of each value + the total.

Signed in; one AI Credits ``image`` use per photo (free while charging is OFF; given back when nothing was counted).
Nothing is stored: the photo and the slip stay on the person's own phone.
"""
from __future__ import annotations

import base64
from typing import Any, Dict, List
import uuid

from fastapi import APIRouter, File, Form, HTTPException, Request, UploadFile
from pydantic import BaseModel, Field

from app.api import uploaded
from app.api.routes.ai_credits import ai_credits
from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import cash_count, cash_video, note_check, product_check, rate_limit
from app.services.ai_credits import CreditsError
from app.services.video_on_disk import Video

router = APIRouter(tags=["cash-count"])


class CashCountIn(BaseModel):
    data: str = ""
    mime: str = "image/jpeg"


@router.post("/api/me/cash-count/read")
def cash_count_read(body: CashCountIn, request: Request) -> dict:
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
        credits.reserve(user, "photo_read", ref)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
        raise
    out = cash_count.count(getattr(container, "universal_image_service", None), (data, mime))
    if not out["read"]:
        credits.release(user, ref)
    return out


class CashVideoIn(BaseModel):
    data: str = ""
    mime: str = "video/mp4"


@router.post("/api/me/cash-count/video")
def cash_count_video(body: CashVideoIn, request: Request) -> dict:
    """A video of notes being counted by hand -> an APPROXIMATE total with a range (owner 2026-12-02). Nothing kept."""
    user = _authenticated_app_user(request)
    rate_limit.check(request, "cash-count-video", limit=10)
    if len(body.data) > 82_000_000:
        raise HTTPException(status_code=413, detail="VIDEO_TOO_LARGE")
    try:
        data = base64.b64decode(body.data, validate=False)
    except Exception:
        raise HTTPException(status_code=400, detail="Video could not be read.") from None
    body.data = ""  # the text of a video is 60 MB: not kept for the minutes its reading takes
    if not data:
        raise HTTPException(status_code=400, detail="Send a video of the money.")
    return _count_video(request, user, data, body.mime)


@router.post("/api/me/cash-count/video/file")
def cash_count_video_file(request: Request, file: UploadFile = File(...), mime: str = Form("video/mp4", max_length=100)) -> dict:
    """The same with the video sent as the file it is (audit 2026-12-28): a third less to send, never in memory whole."""
    user = _authenticated_app_user(request)
    rate_limit.check(request, "cash-count-video", limit=10)
    with uploaded.on_disk(file, empty="Send a video of the money.") as video:
        return _count_video(request, user, video, mime)


def _count_video(request: Request, user: str, data: Video, said: str) -> dict:
    mime = str(said or "video/mp4").lower()
    if mime not in cash_video.VIDEO_MIMES:
        mime = "video/mp4"
    container: Any = request.app.state.container
    credits = ai_credits(container)
    ref = f"cashv:{uuid.uuid4().hex}"
    try:
        credits.reserve(user, "photo_read", ref)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
        raise
    try:
        out = cash_video.count_video(getattr(container, "universal_image_service", None), data, mime)
    except Exception:  # no turn for the video in time (video_turns.Busy): nothing was read, nothing is paid
        credits.release(user, ref)
        raise
    if not out["read"]:
        credits.release(user, ref)
    return out


@router.post("/api/me/cash-count/one")
def cash_count_one(body: CashCountIn, request: Request) -> dict:
    """Live counter: one small camera frame -> the single note / coin held in the box, or none."""
    _authenticated_app_user(request)
    rate_limit.check(request, "cash-count-live", limit=90)
    if len(body.data) > 2_000_000:
        raise HTTPException(status_code=413, detail="Frame too large.")
    try:
        data = base64.b64decode(body.data, validate=False)
    except Exception:
        raise HTTPException(status_code=400, detail="Frame could not be read.") from None
    mime = str(body.mime or "image/jpeg").lower()
    if mime not in ("image/jpeg", "image/png", "image/webp"):
        mime = "image/jpeg"
    container: Any = request.app.state.container
    return cash_video.read_one(getattr(container, "universal_image_service", None), data, mime)


class NoteCheckIn(BaseModel):
    # [{"kind": "flat"|"tilt"|"light"|"uv", "data": base64, "mime": ...}]
    photos: List[Dict[str, Any]] = Field(default_factory=list, max_length=4)


@router.post("/api/me/cash-count/note-check")
def note_check_read(body: NoteCheckIn, request: Request) -> dict:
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
        credits.reserve(user, "photo_read", ref)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
        raise
    out = note_check.check(getattr(container, "universal_image_service", None), photos)
    if not out["read"]:
        credits.release(user, ref)
    return out


class ProductCheckIn(BaseModel):
    # [{"kind": "front"|"back"|"barcode", "data": base64, "mime": ...}]
    photos: List[Dict[str, Any]] = Field(default_factory=list, max_length=3)


@router.post("/api/me/product-check")
def product_check_read(body: ProductCheckIn, request: Request) -> dict:
    """Owner 2026-12-05 (problem 2): a packed product in 2-3 photos -> what the label carries, warning signs, expiry
    worked out from the printed date, how to verify with the brand. Never says genuine / fake. Nothing stored."""
    user = _authenticated_app_user(request)
    rate_limit.check(request, "product-check", limit=20)
    photos, seen = [], set()
    for entry in body.photos[:3]:
        kind = str(entry.get("kind") or "").lower()
        if kind not in product_check.KINDS or kind in seen:
            raise HTTPException(status_code=400, detail="Each photo needs a kind: front, back or barcode (once each).")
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
    if "back" not in seen:
        raise HTTPException(status_code=400, detail="Send the back label photo (the small print), and the front if you can.")
    container: Any = request.app.state.container
    credits = ai_credits(container)
    ref = f"prodcheck:{uuid.uuid4().hex}"
    try:
        credits.reserve(user, "photo_read", ref)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
        raise
    out = product_check.check(getattr(container, "universal_image_service", None), photos)
    if not out["read"]:
        credits.release(user, ref)
    return out
