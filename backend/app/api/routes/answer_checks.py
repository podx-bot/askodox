"""Command Center: the agent that checks the chat's answers (services/answer_checker.py).

GET needs analytics:view (also the read-only key Claude uses to repair what is under ``to_fix``). An answer needs feedback:edit, the switch config:manage.
"""
from __future__ import annotations

from typing import Any, Dict, Optional

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.services import answer_checker as checker

router = APIRouter(prefix="/admin/cc/answer-checks", tags=["command-center"])


class AnswerIn(BaseModel):
    answer: str = Field(max_length=10)
    words: str = Field(default="", max_length=1000)


class SettingsIn(BaseModel):
    on: Optional[bool] = None
    rupees_a_day: Optional[float] = Field(default=None, ge=0, le=1000)


def _staff(request: Request, permission: str) -> Dict[str, Any]:
    from app.api.routes.command_center import _require
    from app.api.routes.platform import platform

    principal = _require(request, permission)
    platform(request.app.state.container)  # the settings are read through it
    return principal


@router.get("")
def answer_checks(request: Request) -> Dict[str, Any]:
    _staff(request, "analytics:view")
    return checker.latest(request.app.state.container.settings.database_path)


@router.post("/{check_id}")
def say(check_id: str, body: AnswerIn, request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import command_center

    principal, container = _staff(request, "feedback:edit"), request.app.state.container
    try:
        out = checker.answer(container, check_id, body.answer, words=body.words, who=principal["id"])
    except checker.CheckError as error:
        raise HTTPException(status_code=error.status, detail=error.detail) from None
    command_center(container).audit(principal["id"], f"answer_check_{body.answer}", "answer_checks", check_id)
    return out


@router.put("/settings")
def save(body: SettingsIn, request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import command_center
    from app.api.routes.company_agents import keep_settings

    principal, container = _staff(request, "config:manage"), request.app.state.container
    for key, value in keep_settings(container, principal["id"], {"checker.on": None if body.on is None else int(body.on), "checker.rupees_a_day": body.rupees_a_day},
                                    "answer checker").items():
        command_center(container).audit(principal["id"], "checker_setting", "answer_checks", f"{key}={value}")
    return {k: v for k, v in checker.latest(container.settings.database_path).items() if k in ("on", "rupees_a_day")}
