"""Camera trial routes (owner 2026-12-18, docs/designs/camera-trial/design_draft.md).

The owner / manager says yes to a 2-3 day look, gets a report with graphs and an estimate, then yes (with a plan) /
no / stop. No and stop delete what the trial added."""
from __future__ import annotations

import base64
import binascii
from typing import Any, Literal

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _user
from app.services import camera_trial
from app.services.camera_trial import CameraTrial, TrialError

router = APIRouter(tags=["Camera trial"])
PREFIX = "/api/pos/businesses/{business_id}/camera-trial"


def _service(request: Request) -> CameraTrial:
    return camera_trial.service(request.app.state.container)


def _push(request: Request) -> Any:
    try:
        from app.services.push_service import push_service

        return push_service(request.app.state.container)
    except Exception:
        return None


def _run(fn, *args, **kwargs):
    try:
        return _call(fn, *args, **kwargs)
    except TrialError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})


class ConsentIn(BaseModel):
    version: str = Field(max_length=40)
    pictures: bool = False  # the card shown named the trial pictures (app from slice 1b)


class AnswerIn(BaseModel):
    answer: Literal["yes", "no", "stop"]
    plan: int = Field(default=0, ge=0, le=3)


@router.get(PREFIX)
def state(business_id: str, request: Request) -> dict:
    return _run(_service(request).state, business_id, _user(request))


@router.post(PREFIX + "/consent")
def consent(business_id: str, body: ConsentIn, request: Request) -> dict:
    return _run(_service(request).consent, business_id, _user(request), body.version, _push(request), body.pictures)


@router.post(PREFIX + "/not-now")
def not_now(business_id: str, request: Request) -> dict:
    return _run(_service(request).not_now, business_id, _user(request))


@router.get(PREFIX + "/report")
def report(business_id: str, request: Request) -> dict:
    return _run(_service(request).report, business_id, _user(request))


@router.post(PREFIX + "/answer")
def answer(business_id: str, body: AnswerIn, request: Request) -> dict:
    return _run(_service(request).answer, business_id, _user(request), body.answer, body.plan, _push(request))


class MomentIn(BaseModel):
    token: str = Field(min_length=8, max_length=64)
    data: str = Field(max_length=110_000)  # base64 of at most 80 KB


@router.post(PREFIX + "/moment")
def moment(business_id: str, body: MomentIn, request: Request) -> dict:
    """Slice 1b: the shop phone's face- and text-blurred, coarse picture for a token the reading gave it."""
    try:
        data = base64.b64decode(body.data, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=400, detail={"code": "picture", "message": "Picture could not be read."})
    return _run(_service(request).moment_put, business_id, _user(request), body.token, data)


@router.get(PREFIX + "/moment/{moment_id}")
def moment_picture(business_id: str, moment_id: int, request: Request) -> dict:
    """One trial picture, owner / manager only."""
    return _run(_service(request).moment_picture, business_id, _user(request), moment_id)


def trial_tick(container: Any) -> Any:
    push = None
    try:
        from app.services.push_service import push_service

        push = push_service(container)
    except Exception:
        push = None
    return camera_trial.service(container).tick(push)
