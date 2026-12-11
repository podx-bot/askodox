"""Camera AI at home: pair a listening phone with a watching phone, and send its fixed alerts (owner 2026-12-11).

Signed in (bearer token). Nothing here carries a picture or a sound; alerts are fixed words per kind."""
from __future__ import annotations

from typing import Any, Literal

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import camera_ai, rate_limit
from app.services.camera_ai import CameraAi, CameraAiError

router = APIRouter(tags=["Camera AI"])


def _service(request: Request) -> CameraAi:
    return camera_ai.service(request.app.state.container)


def _push(request: Request) -> Any:
    try:
        from app.services.push_service import push_service

        return push_service(request.app.state.container)
    except Exception:
        return None


async def _run(fn, *args, **kwargs):
    try:
        return await run_in_threadpool(fn, *args, **kwargs)
    except CameraAiError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})


class JoinIn(BaseModel):
    code: str = Field(max_length=40)


class ApproveIn(BaseModel):
    yes: bool


class AlertIn(BaseModel):
    kind: Literal["baby_cry", "fall", "scream", "smoke_alarm", "glass", "herd_missing", "birth"]
    lang: Literal["te", "en", "hi"] = "te"
    push_token: str = Field(default="", max_length=400)  # the watching phone itself never rings


@router.post("/api/camera-ai/pair/start")
async def pair_start(request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check_key(user, "camera-ai-pair", limit=10)
    return await _run(_service(request).pair_start, user)


@router.post("/api/camera-ai/pair/join")
async def pair_join(body: JoinIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check(request, "camera-ai-join", limit=20)
    return await _run(_service(request).pair_join, user, body.code, _push(request))


@router.get("/api/camera-ai/listeners")
async def links(request: Request) -> dict:
    return await _run(_service(request).links, _authenticated_app_user(request))


@router.post("/api/camera-ai/listeners/{listener}/approve")
async def approve(listener: str, body: ApproveIn, request: Request) -> dict:
    return await _run(_service(request).approve, _authenticated_app_user(request), listener[:80], body.yes)


@router.delete("/api/camera-ai/listeners/{other}")
async def remove(other: str, request: Request) -> dict:
    return await _run(_service(request).remove, _authenticated_app_user(request), other[:80])


@router.post("/api/camera-ai/alert")
async def alert(body: AlertIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check_key(user, "camera-ai-alert", limit=30)
    return await _run(_service(request).alert, user, body.kind, body.lang, body.push_token, _push(request))


@router.get("/api/camera-ai/alerts")
async def alerts(request: Request) -> dict:
    return await _run(_service(request).alerts, _authenticated_app_user(request))
