"""One photo of a saree -> a 360 view (services/cloth_view.py, owner 2026-12-25). Staff + testers make them; the view itself is a public page.

  POST   /api/me/cloth-views              {photo (base64), language} -> {id, name, about, voice, mrp, clear} or {problem}
  POST   /api/me/cloth-views/{id}/pallu   {photo}: the decorated end from its own photo -> {ok} or {problem}
  POST   /api/me/cloth-views/{id}/keep    {price, voice, name?, front? (base64)}: it stands in the demo saree shop
  DELETE /api/me/cloth-views/{id}
  GET    /api/cloth-view/{id}             the page that draws it (id = wine | blue | a made one); /cloth, /border, /pallu, /front .webp"""
from __future__ import annotations

import base64
import io
import logging
import re
from concurrent.futures import ThreadPoolExecutor
from typing import Any

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import HTMLResponse, Response
from PIL import Image
from pydantic import BaseModel, Field

from app.services import cloth_view as cv
from app.services import rate_limit
from app.services.ai_usage_meter import carry

logger = logging.getLogger(__name__)
router = APIRouter(tags=["cloth-view"])
_CSP = ("default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'")


class PhotoBody(BaseModel):
    photo: str = Field(max_length=14_000_000)
    language: str = Field(default="te", max_length=8)


class KeepBody(BaseModel):
    price: int = Field(ge=1, le=200_000)
    voice: bool = True
    name: str = Field(default="", max_length=60)
    words: str = Field(default="", max_length=400)  # what the voice says, when he changed it
    front: str = Field(default="", max_length=2_500_000)


def views(request: Request) -> cv.ClothViews:
    container: Any = request.app.state.container
    existing = getattr(container, "cloth_views", None)
    if existing is None or existing.db_path != container.settings.database_path:
        existing = cv.ClothViews(container.settings.database_path)
        container.cloth_views = existing
    return existing


def base_of(request: Request) -> str:
    """Our own public address as the phone called it (the proxy speaks http to us)."""
    host = request.headers.get("x-forwarded-host") or request.headers.get("host") or "admin.askodox.com"
    return ("http://" if re.match(r"^(localhost|127\.|10\.|testserver)", host) else "https://") + host


def _tester(request: Request) -> str:
    from app.api.routes.in_app_deal import _authenticated_app_user
    from app.api.routes.test_runs import who_tests

    user = _authenticated_app_user(request)
    if not any(who_tests(request, user)):
        raise HTTPException(status_code=403, detail="Only ASKODOX staff and tester numbers can use this now")
    return user


def _bytes(value: str) -> bytes:
    try:
        return base64.b64decode(value, validate=True)
    except ValueError:
        raise HTTPException(status_code=422, detail="That photo could not be read") from None


def _jpeg(data: bytes, longest: int) -> bytes:
    try:
        from PIL import ImageOps

        picture = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
    except Exception:
        raise HTTPException(status_code=422, detail="That photo could not be read") from None
    picture.thumbnail((longest, longest))
    out = io.BytesIO()
    picture.save(out, "JPEG", quality=88)
    return out.getvalue()


@router.post("/api/me/cloth-views")
def make(body: PhotoBody, request: Request) -> dict:
    user = _tester(request)
    rate_limit.check(request, "cloth_view", limit=6)
    service = getattr(request.app.state.container, "universal_image_service", None)
    if not getattr(service, "anthropic_api_key", ""):
        raise HTTPException(status_code=503, detail="Photos cannot be read now. Try again in a while")
    photo = _jpeg(_bytes(body.photo), 2600)
    language = body.language[:2].lower()
    try:
        small = _jpeg(photo, 1500)
        with ThreadPoolExecutor(max_workers=1) as beside:  # two small looks at once: the person waits for one
            more = beside.submit(carry(cv.parts_reader(service)), small, "image/jpeg")
            read = cv.reader(service, language)(small, "image/jpeg")
            try:
                parts = more.result(timeout=60)
            except Exception:
                logger.exception("cloth_view: border and pallu were not read")
                parts = None  # the saree still turns, without them
        made = cv.cloth_from(photo, read, parts)
    except cv.Refused as refused:
        print(f"ASKODOX CLOTH VIEW: problem={refused}", flush=True)
        return {"id": "", "problem": str(refused)}
    except Exception:
        logger.exception("cloth_view: failed")
        raise HTTPException(status_code=503, detail="The view could not be made. Try once more") from None
    view = views(request).add(user, made)
    print(f"ASKODOX CLOTH VIEW: made clear={made['clear']} scale={made['scale']} edge={made.get('edge')} end={made.get('end')}", flush=True)
    return {"id": view, "problem": "", **{k: made[k] for k in ("name", "about", "voice", "mrp", "clear")}, "border": "border" in made, "pallu": "pallu" in made}


@router.post("/api/me/cloth-views/{view}/pallu")
def pallu(view: str, body: PhotoBody, request: Request) -> dict:
    user = _tester(request)
    rate_limit.check(request, "cloth_view", limit=6)
    got = views(request).get(view)
    if not got or got["user"] != user:
        raise HTTPException(status_code=404, detail="That view is no longer here")
    service = getattr(request.app.state.container, "universal_image_service", None)
    if not getattr(service, "anthropic_api_key", ""):
        raise HTTPException(status_code=503, detail="Photos cannot be read now. Try again in a while")
    photo = _jpeg(_bytes(body.photo), 2600)
    try:
        read = cv.parts_reader(service)(_jpeg(photo, 1500), "image/jpeg")
        made = cv.pallu_from(Image.open(io.BytesIO(photo)).convert("RGB"), read.get("pallu"))
    except Exception:
        logger.exception("cloth_view: pallu failed")
        raise HTTPException(status_code=503, detail="The view could not be made. Try once more") from None
    print(f"ASKODOX CLOTH VIEW: pallu={bool(made)}", flush=True)
    if not made or not views(request).add_pallu(user, view, made):
        return {"ok": False, "problem": "no_pallu"}
    return {"ok": True, "problem": ""}


@router.post("/api/me/cloth-views/{view}/keep")
def keep(view: str, body: KeepBody, request: Request) -> dict:
    user = _tester(request)
    front = _jpeg(_bytes(body.front), 1100) if body.front else b""
    if not views(request).keep(user, view, price=body.price, voice=body.voice, front=front, name=body.name, words=body.words):
        raise HTTPException(status_code=404, detail="That view is no longer here")
    return {"ok": True}


@router.delete("/api/me/cloth-views/{view}")
def drop(view: str, request: Request) -> dict:
    views(request).drop(_tester(request), view)
    return {"ok": True}


@router.get("/api/cloth-view/{view}")
def show(view: str, request: Request, shot: int = 0) -> HTMLResponse:
    got = None if view in cv.READY else views(request).get(view)
    if got is None and view not in cv.READY:
        raise HTTPException(status_code=404, detail="Not found")
    return HTMLResponse(cv.page(view, got, bool(shot)), headers={"Content-Security-Policy": _CSP, "X-Content-Type-Options": "nosniff", "Cache-Control": "no-cache"})


@router.get("/api/cloth-view/{view}/about")
def about(view: str, request: Request) -> dict:
    """What the seller's voice says while it turns ('' = he did not want a voice)."""
    if view in cv.READY:
        return {"name": cv.READY[view]["name"], "voice": cv.READY[view]["voice"]}
    got = views(request).get(view)
    if got is None:
        raise HTTPException(status_code=404, detail="Not found")
    return {"name": got["name"], "voice": got["voice"] if got.get("say", True) else ""}


@router.get("/api/cloth-view/{view}/{part}.webp")
def part(view: str, part: str, request: Request) -> Response:
    got = views(request).get(view) if part in cv.PARTS else None
    data = (got or {}).get(part)
    if not data:
        raise HTTPException(status_code=404, detail="Not found")
    return Response(data, media_type="image/jpeg" if part == "front" else "image/webp", headers={"Cache-Control": "no-cache" if part == "pallu" else "public, max-age=86400", "X-Content-Type-Options": "nosniff"})
