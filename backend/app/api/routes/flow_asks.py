"""The manager agent's setup asks for the chat card (flow_watch.py): GET the open asks, answer yes / edit / no."""
from __future__ import annotations

from typing import Any, Dict

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import rate_limit
from app.services.flow_watch import FlowWatch

router = APIRouter(prefix="/api/me/flow-asks", tags=["flow-asks"])


class AnswerBody(BaseModel):
    answer: str = Field(pattern="^(yes|edit|no)$")


def _watch(request: Request) -> FlowWatch:
    return FlowWatch(request.app.state.container.settings.database_path)


@router.get("")
def asks(request: Request, lang: str = "te") -> Dict[str, Any]:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"flow-asks:{user}", limit=120)
    watch = _watch(request)
    return {"asks": watch.asks(user, lang), "checklist": watch.checklist(user, lang)}


@router.post("/{flow}/{step}")
def answer(request: Request, flow: str, step: str, body: AnswerBody, subject: str = "") -> Dict[str, Any]:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"flow-asks-answer:{user}", limit=60)
    try:
        return _watch(request).answer(user, flow, subject, step, body.answer)
    except ValueError as error:
        raise HTTPException(status_code=400, detail=str(error)) from None
    except LookupError:
        raise HTTPException(status_code=404, detail="not_found") from None
