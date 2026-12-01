"""Play Integrity, WATCH mode only (see ``app/services/app_integrity.py``). Nothing is ever blocked here."""
from __future__ import annotations

from typing import Any, Dict

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from app.services.app_integrity import app_integrity

router = APIRouter(prefix="/api/app-integrity", tags=["app-integrity"])
admin_router = APIRouter(prefix="/admin/cc/app-integrity", tags=["command-center"])


class ReportIn(BaseModel):
    token: str = Field("", max_length=12000)
    nonce: str = Field("", max_length=100)
    build: str = Field("", max_length=20)
    error: str = Field("", max_length=120)


@router.post("/nonce")
def nonce(request: Request) -> Dict[str, Any]:
    from app.services import rate_limit

    rate_limit.check(request, "app_integrity_nonce", limit=20, window_seconds=3600)
    return {"nonce": app_integrity(request.app.state.container).nonce(), "mode": "watch"}


@router.post("/report")
def report(request: Request, body: ReportIn) -> Dict[str, Any]:
    from app.api.routes.in_app_assistant import _optional_app_user
    from app.services import rate_limit

    rate_limit.check(request, "app_integrity_report", limit=20, window_seconds=3600)
    try:
        user = _optional_app_user(request)
        user = "" if user == "guest" else user
    except Exception:
        user = ""
    out = app_integrity(request.app.state.container).report(token=body.token, nonce=body.nonce, user_id=user,
                                                            build=body.build, error=body.error)
    return {"outcome": out["outcome"], "mode": "watch"}


@admin_router.get("")
def summary(request: Request, days: int = 7) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    _require(request, "analytics:view")
    return app_integrity(request.app.state.container).summary(days)
