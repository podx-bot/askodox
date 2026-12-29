from __future__ import annotations

from fastapi import APIRouter, HTTPException, Query, Request
from pydantic import BaseModel, Field

from app.api.caller import own_id
from app.services.scheduled_task_delivery_service import ScheduledTaskDeliveryService
from app.services.scheduled_task_service import ScheduledTaskService

router = APIRouter(prefix="/tasks", tags=["Scheduled Tasks"])


class ScheduledTaskCreateRequest(BaseModel):
    user_id: str = Field(default="", max_length=128)
    title: str = Field(min_length=1, max_length=160)
    prompt: str = Field(min_length=1, max_length=4000)
    kind: str = Field(default="reminder")
    run_at: str = Field(min_length=1)
    recurrence: str = Field(default="once")
    timezone: str = Field(default="UTC", min_length=1, max_length=64)
    condition: dict | None = None


class ScheduledTaskCancelRequest(BaseModel):
    user_id: str = Field(default="", max_length=128)


class ScheduledTaskReadRequest(BaseModel):
    user_id: str = Field(default="", max_length=128)


def _service(request: Request) -> ScheduledTaskService:
    service = getattr(request.app.state.container, "scheduled_task_service", None)
    if service is None:
        database_path = request.app.state.container.settings.database_path
        service = ScheduledTaskService(database_path)
        request.app.state.container.scheduled_task_service = service
    return service


def _delivery_service(request: Request) -> ScheduledTaskDeliveryService:
    service = getattr(request.app.state.container, "scheduled_task_delivery_service", None)
    if service is None:
        database_path = request.app.state.container.settings.database_path
        service = ScheduledTaskDeliveryService(database_path)
        request.app.state.container.scheduled_task_delivery_service = service
    return service


@router.post("")
def create_scheduled_task(payload: ScheduledTaskCreateRequest, request: Request) -> dict:
    try:
        task = _service(request).create(
            user_id=own_id(request, payload.user_id),
            title=payload.title,
            prompt=payload.prompt,
            kind=payload.kind,
            run_at=payload.run_at,
            recurrence=payload.recurrence,
            timezone_name=payload.timezone,
            condition=payload.condition,
        )
    except ValueError as error:
        raise HTTPException(status_code=422, detail=str(error)) from error
    return {"status": "success", "task": task}


@router.get("")
def list_scheduled_tasks(
    request: Request,
    user_id: str = Query(default="", max_length=128),
    include_disabled: bool = False,
) -> dict:
    tasks = _service(request).list(user_id=own_id(request, user_id), include_disabled=include_disabled)
    return {"status": "success", "tasks": tasks, "count": len(tasks)}


@router.get("/inbox")
def list_scheduled_task_inbox(
    request: Request,
    user_id: str = Query(default="", max_length=128),
    unread_only: bool = False,
    limit: int = Query(default=50, ge=1, le=200),
) -> dict:
    deliveries = _delivery_service(request).list(
        user_id=own_id(request, user_id),
        unread_only=unread_only,
        limit=limit,
    )
    return {"status": "success", "deliveries": deliveries, "count": len(deliveries)}


@router.post("/inbox/{delivery_id}/read")
def mark_scheduled_task_delivery_read(
    delivery_id: int,
    payload: ScheduledTaskReadRequest,
    request: Request,
) -> dict:
    try:
        delivery = _delivery_service(request).mark_read(
            delivery_id=delivery_id,
            user_id=own_id(request, payload.user_id),
        )
    except KeyError as error:
        raise HTTPException(status_code=404, detail="Delivery not found") from error
    return {"status": "success", "delivery": delivery}


@router.get("/{task_id}")
def get_scheduled_task(task_id: str, request: Request, user_id: str = Query(default="", max_length=128)) -> dict:
    try:
        task = _service(request).get(task_id=task_id, user_id=own_id(request, user_id))
    except KeyError as error:
        raise HTTPException(status_code=404, detail="Task not found") from error
    return {"status": "success", "task": task}


@router.post("/{task_id}/cancel")
def cancel_scheduled_task(task_id: str, payload: ScheduledTaskCancelRequest, request: Request) -> dict:
    try:
        task = _service(request).cancel(task_id=task_id, user_id=own_id(request, payload.user_id))
    except KeyError as error:
        raise HTTPException(status_code=404, detail="Task not found") from error
    return {"status": "success", "task": task}
