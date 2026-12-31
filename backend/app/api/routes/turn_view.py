"""An item turned by the finger and zoomed, made from a short video round it (services/turn_view.py, owner 2026-12-31).

  GET    /api/pos/businesses/{id}/products/{pid}/turn          -> {turn: the view on this item, or ''}
  POST   /api/pos/businesses/{id}/products/{pid}/turn          the video as a file -> {turn, closed} (a draft) or {problem: short | still | unreadable}
  POST   /api/pos/businesses/{id}/products/{pid}/turn/{view}/keep     the seller's yes
  DELETE /api/pos/businesses/{id}/products/{pid}/turn/{view}
  GET    /api/turn-view/{view}                                 the page; /all.webp and /0.webp ... its pictures (public, like an item's photo)"""
from __future__ import annotations

import logging
from typing import Any

from fastapi import APIRouter, File, Form, HTTPException, Request, UploadFile
from fastapi.responses import HTMLResponse, Response

from app.api import uploaded
from app.api.routes.pos import _call, _store, _user
from app.services import cash_video, rate_limit, turn_view, video_turns

logger = logging.getLogger(__name__)
router = APIRouter(tags=["turn-view"])
_AT = "/api/pos/businesses/{business_id}/products/{product_id}/turn"


def views(request: Request) -> turn_view.TurnViews:
    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "turn_views", None)
    if existing is None or existing.store is not store:
        existing = container.turn_views = turn_view.TurnViews(store)
    return existing


@router.get(_AT)
def on_item(business_id: str, product_id: str, request: Request) -> dict:
    return _call(views(request).of, business_id, _user(request, "turn", 300), product_id)


@router.post(_AT)
def make(business_id: str, product_id: str, request: Request, file: UploadFile = File(...), mime: str = Form("video/mp4", max_length=100)) -> dict:
    user = _user(request, "turn-make", 6)
    said = mime.lower() if mime.lower() in cash_video.VIDEO_MIMES else "video/mp4"
    with uploaded.on_disk(file) as video:
        try:
            made = _call(views(request).make, business_id, user, product_id, video, said)
        except turn_view.Refused as refused:
            print(f"ASKODOX TURN VIEW: problem={refused}", flush=True)
            return {"turn": "", "problem": str(refused)}
        except video_turns.subprocess.TimeoutExpired:
            raise HTTPException(status_code=503, detail={"code": "busy", "message": "Many videos are being made right now. Please try again in a minute.",
                                                         "message_te": "ఇప్పుడు చాలా వీడియోలు తయారవుతున్నాయి. ఒక నిమిషం తర్వాత మళ్లీ ప్రయత్నించండి."}) from None
    print(f"ASKODOX TURN VIEW: made closed={made['closed']} bytes={made['bytes']}", flush=True)
    return {"turn": made["turn"], "closed": made["closed"], "problem": ""}


@router.post(_AT + "/{view}/keep")
def keep(business_id: str, product_id: str, view: str, request: Request) -> dict:
    return _call(views(request).keep, business_id, _user(request, "turn", 60), product_id, view)


@router.delete(_AT + "/{view}")
def drop(business_id: str, product_id: str, view: str, request: Request) -> dict:
    return _call(views(request).drop, business_id, _user(request, "turn", 60), product_id, view)


def _row(request: Request, view: str) -> Any:
    rate_limit.check(request, "turn-view", limit=600)
    row = views(request).row(view)
    if row is None:
        raise HTTPException(status_code=404, detail="Not found")
    return row


@router.get("/api/turn-view/{view}")
def show(view: str, request: Request) -> HTMLResponse:
    return HTMLResponse(turn_view.page(_row(request, view), f"/api/turn-view/{view}"),
                        headers={"Content-Security-Policy": turn_view.CSP, "X-Content-Type-Options": "nosniff", "Cache-Control": "no-cache", "X-Robots-Tag": "noindex"})


@router.get("/api/turn-view/{view}/{name}.webp")
def picture(view: str, name: str, request: Request) -> Response:
    return turn_view.picture(_store(request).db_path, _row(request, view), name) or Response(status_code=404)
