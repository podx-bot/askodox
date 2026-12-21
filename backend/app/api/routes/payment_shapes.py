"""Share a learned bank-SMS wording with every phone (see ``app/services/payment_shapes.py``).

Signed in:
  POST /api/me/payment-shapes ........ {shapes: [{s, k, c}]} the shapes this phone learned -> {taken: ["S|k"], refused}
  GET  /api/me/payment-shapes ........ the agreed shapes every phone uses: {shapes: [{s, k, c}]}
Staff (payments:view / payments:manage):
  GET  /admin/cc/payment-shapes ...... every shape with its answers and whether phones get it
  POST /admin/cc/payment-shapes ...... {s, k, state: approve | block | clear, c?}
"""
from __future__ import annotations

from typing import Any, Dict, List

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import rate_limit
from app.services.payment_shapes import PaymentShapes, ShapeError

router = APIRouter(tags=["payment-shapes"])


def shapes(container: Any) -> PaymentShapes:
    found = getattr(container, "payment_shapes", None)
    if found is None:
        found = PaymentShapes(container.settings.database_path)
        container.payment_shapes = found
    return found


def _require(request: Request, permission: str) -> dict:
    from app.api.routes.command_center import _require as require

    return require(request, permission)


class ShapeIn(BaseModel):
    s: str = Field(min_length=3, max_length=9)
    k: str = Field(min_length=3, max_length=300)
    c: str = Field(pattern="^(in|out|none)$")


class ShapesIn(BaseModel):
    shapes: List[ShapeIn] = Field(default_factory=list, max_length=40)


class DecideIn(BaseModel):
    s: str = Field(min_length=3, max_length=9)
    k: str = Field(min_length=3, max_length=300)
    state: str = Field(pattern="^(approve|block|clear)$")
    c: str = Field(default="", pattern="^(|in|out|none)$")


@router.post("/api/me/payment-shapes")
async def send_shapes(body: ShapesIn, request: Request) -> Dict[str, Any]:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"payment-shapes-send:{user}", limit=30)
    store = shapes(request.app.state.container)
    try:
        return await run_in_threadpool(store.take, user, [s.model_dump() for s in body.shapes])
    except ShapeError as error:
        raise HTTPException(status_code=400, detail=str(error)) from error


@router.get("/api/me/payment-shapes")
async def get_shapes(request: Request) -> Dict[str, Any]:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"payment-shapes-get:{user}", limit=60)
    store = shapes(request.app.state.container)
    return {"shapes": await run_in_threadpool(store.for_phones)}


@router.get("/admin/cc/payment-shapes")
async def review(request: Request) -> Dict[str, Any]:
    _require(request, "payments:view")
    store = shapes(request.app.state.container)
    return {"shapes": await run_in_threadpool(store.review)}


@router.post("/admin/cc/payment-shapes")
async def decide(body: DecideIn, request: Request) -> Dict[str, Any]:
    staff = _require(request, "payments:manage")
    store = shapes(request.app.state.container)
    try:
        return await run_in_threadpool(store.decide, body.s, body.k, body.state, body.c, str(staff.get("id", "")))
    except ShapeError as error:
        raise HTTPException(status_code=400, detail=str(error)) from error
