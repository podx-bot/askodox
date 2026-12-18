"""Camera jobs routes (owner 2026-12-18, docs/designs/camera-jobs/design_draft.md).

The owner / a manager gives each person their camera jobs with one yes; the cameras' work then goes to those phones."""
from __future__ import annotations

from typing import Any, Dict, List, Literal, Optional

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _user
from app.services import camera_jobs
from app.services.camera_jobs import CameraJobs, JobsError

router = APIRouter(tags=["Camera jobs"])
PREFIX = "/api/pos/businesses/{business_id}/camera-jobs"


def _service(request: Request) -> CameraJobs:
    return camera_jobs.service(request.app.state.container)


def _run(fn, *args, **kwargs):
    try:
        return _call(fn, *args, **kwargs)
    except JobsError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})


class AssignIn(BaseModel):
    answer: Literal["yes", "no", "stop"]
    members: Dict[str, List[str]] = Field(default_factory=dict, max_length=500)


@router.get(PREFIX)
def view(business_id: str, request: Request) -> dict:
    return _run(_service(request).view, business_id, _user(request))


@router.post(PREFIX + "/assign")
def assign(business_id: str, body: AssignIn, request: Request) -> dict:
    return _run(_service(request).assign, business_id, _user(request), body.answer, body.members)


class NightIn(BaseModel):
    answer: Literal["yes", "stop"]


@router.post(PREFIX + "/night")
def night(business_id: str, body: NightIn, request: Request) -> dict:
    return _run(_service(request).night_switch, business_id, _user(request), body.answer)


class TeamIn(BaseModel):
    q: str = Field(default="", max_length=60)
    answer: Literal["yes", "no", "stop", "on"]


@router.post(PREFIX + "/team")
def team(business_id: str, body: TeamIn, request: Request) -> dict:
    return _run(_service(request).team_answer, business_id, _user(request), body.q, body.answer)


class ChecksIn(BaseModel):
    smoke: Optional[Literal["on", "off"]] = None
    night: Optional[Literal["on", "off"]] = None
    open: str = Field(default="", max_length=5)
    close: str = Field(default="", max_length=5)
    queue_people: Optional[int] = Field(default=None, ge=2, le=20)


@router.post(PREFIX + "/checks")
def checks(business_id: str, body: ChecksIn, request: Request) -> dict:
    return _run(_service(request).checks_set, business_id, _user(request), smoke=body.smoke, night=body.night,
                open_at=body.open, close_at=body.close, queue_people=body.queue_people)


class WhereIn(BaseModel):
    q: str = Field(min_length=1, max_length=80)


@router.post(PREFIX + "/where")
def where(business_id: str, body: WhereIn, request: Request) -> dict:
    """Board 29: any member asks "where is X?"; stock from POS and the camera racks that carry that word."""
    return _run(_service(request).where, business_id, _user(request), body.q)


class RedIn(BaseModel):
    answer: Literal["no", "stop"]


@router.post(PREFIX + "/{item_id}/red")
def red(business_id: str, item_id: int, body: RedIn, request: Request) -> dict:
    """A smoke / night-person alarm: "కాదు" (that camera sleeps an hour) or a boss's "ఆపు" (the check is off)."""
    return _run(_service(request).red_answer, business_id, _user(request), item_id, body.answer)


@router.post(PREFIX + "/{item_id}/going")
def going(business_id: str, item_id: int, request: Request) -> dict:
    return _run(_service(request).mark, business_id, _user(request), item_id, "going")


@router.post(PREFIX + "/{item_id}/done")
def done(business_id: str, item_id: int, request: Request) -> dict:
    return _run(_service(request).mark, business_id, _user(request), item_id, "done")


def jobs_tick(container: Any) -> Any:
    try:
        from app.services.push_service import push_service

        push = push_service(container)
    except Exception:
        push = None
    return camera_jobs.service(container).tick(push)
