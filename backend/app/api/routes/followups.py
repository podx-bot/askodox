"""Follow-up plans (followup_plans.py, owner 2026-12-01). Shop routes need the shop role ``customers``
(``PosStore._require``); customer routes act only on the caller's own plans (signed-in id or the same phone)."""
from __future__ import annotations

from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _store, _user
from app.services.followup_plans import FollowUpPlans

router = APIRouter(prefix="/api", tags=["Follow-up plans"])


def plans(request_or_container: Any) -> FollowUpPlans:
    container: Any = getattr(getattr(request_or_container, "app", None), "state", None)
    container = container.container if container is not None else request_or_container
    from app.services.pos_store import PosStore
    from app.services.push_service import push_service

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        if not user_id:
            return
        try:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
        except Exception:
            pass

    return FollowUpPlans(store, notify=notify)


def _te(request: Request) -> bool:
    return not str(request.query_params.get("lang") or "te").startswith("en")


class StepIn(BaseModel):
    task: str = Field(max_length=120)
    every: str = Field(default="daily", pattern="^(daily|every_days|once|km)$")
    times: str = Field(default="", max_length=40)
    every_days: int = Field(default=1, ge=1, le=365)
    due_date: str = Field(default="", max_length=10)
    due_km: int = Field(default=0, ge=0, le=10_000_000)
    proof: str = Field(default="tick", pattern="^(tick|photo|value|km)$")
    value_label: str = Field(default="", max_length=12)


class PlanIn(BaseModel):
    name: str = Field(max_length=60)
    phone: str = Field(max_length=20)
    title: str = Field(default="", max_length=80)
    template: str = Field(default="", max_length=20)
    source: str = Field(default="owner", pattern="^(owner|doctor|label|template|manual)$")
    start_date: str = Field(default="", max_length=10)
    days: int = Field(default=30, ge=1, le=730)
    visit_date: str = Field(default="", max_length=10)
    reward: str = Field(default="", max_length=120)
    steps: List[StepIn] = Field(min_length=1, max_length=12)


class StatusIn(BaseModel):
    status: str = Field(pattern="^(active|paused|stopped|done)$")


class RemindIn(BaseModel):
    plan_ids: List[str] = Field(min_length=1, max_length=200)


class CheckIn(BaseModel):
    state: str = Field(pattern="^(done|skipped)$")
    reason: str = Field(default="", max_length=20)
    value: str = Field(default="", max_length=20)
    slot: str = Field(default="", max_length=5)
    day: str = Field(default="", max_length=10)


class SettingsIn(BaseModel):
    remind: str = Field(default="", pattern="^(|normal|less|off)$")
    family_phone: Optional[str] = Field(default=None, max_length=20)
    family_ok: Optional[bool] = None
    stop: bool = False


@router.get("/pos/businesses/{business_id}/follow-ups")
def board(business_id: str, request: Request) -> Dict[str, Any]:
    return _call(plans(request).board, business_id, _user(request, "followups", 240))


@router.get("/pos/businesses/{business_id}/follow-ups/templates")
def templates(business_id: str, request: Request) -> Dict[str, Any]:
    return _call(plans(request).templates, business_id, _user(request, "followups", 240), _te(request))


@router.post("/pos/businesses/{business_id}/follow-ups")
def create(business_id: str, body: PlanIn, request: Request) -> Dict[str, Any]:
    data = body.model_dump()
    data["steps"] = [s.model_dump() for s in body.steps]
    return _call(plans(request).create, business_id, _user(request, "followups", 60), data)


@router.post("/pos/businesses/{business_id}/follow-ups/remind")
def remind(business_id: str, body: RemindIn, request: Request) -> Dict[str, Any]:
    return _call(plans(request).remind, business_id, _user(request, "followups", 30), body.plan_ids)


@router.get("/pos/businesses/{business_id}/follow-ups/{plan_id}")
def plan(business_id: str, plan_id: str, request: Request) -> Dict[str, Any]:
    return _call(plans(request).plan, business_id, _user(request, "followups", 240), plan_id)


@router.post("/pos/businesses/{business_id}/follow-ups/{plan_id}/status")
def status(business_id: str, plan_id: str, body: StatusIn, request: Request) -> Dict[str, Any]:
    return _call(plans(request).set_status, business_id, _user(request, "followups", 120), plan_id, body.status)


@router.get("/pos/businesses/{business_id}/follow-ups/{plan_id}/whatsapp")
def whatsapp(business_id: str, plan_id: str, request: Request) -> Dict[str, Any]:
    return _call(plans(request).wa_draft, business_id, _user(request, "followups", 120), plan_id)


@router.get("/me/follow-ups")
def my_today(request: Request) -> Dict[str, Any]:
    return _call(plans(request).today, _user(request, "followups-me", 240), _te(request))


@router.get("/me/follow-ups/progress")
def my_progress(request: Request) -> Dict[str, Any]:
    return _call(plans(request).progress, _user(request, "followups-me", 120))


@router.post("/me/follow-ups/{plan_id}/steps/{step_id}/check")
def my_check(plan_id: str, step_id: str, body: CheckIn, request: Request) -> Dict[str, Any]:
    return _call(plans(request).check, _user(request, "followups-me", 240), plan_id, step_id, body.model_dump())


@router.post("/me/follow-ups/{plan_id}/settings")
def my_settings(plan_id: str, body: SettingsIn, request: Request) -> Dict[str, Any]:
    return _call(plans(request).settings, _user(request, "followups-me", 60), plan_id, body.model_dump(exclude_none=True))
