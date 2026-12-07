"""Eye reports (see ``app/services/eye_reports.py``).

  POST /api/eye/report        {page, kind, message, build, lang} -- one problem the eye caught (no person stored)
  GET  /admin/cc/eye-reports  staff: the most frequent problems of the last days (analytics:view)
"""
from __future__ import annotations

import logging
from typing import Any, Dict

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.services import eye_reports, rate_limit

router = APIRouter(tags=["eye-reports"])
logger = logging.getLogger("uvicorn.error")


class EyeReportIn(BaseModel):
    page: str = Field(min_length=1, max_length=160)
    kind: str = Field(min_length=2, max_length=30)
    message: str = Field(default="", max_length=600)
    build: str = Field(default="", max_length=20)
    lang: str = Field(default="", max_length=10)


@router.post("/api/eye/report")
def report(body: EyeReportIn, request: Request) -> Dict[str, Any]:
    rate_limit.check(request, "eye_report", limit=30)
    saved = eye_reports.service(request.app.state.container).record(body.page, body.kind, body.message,
                                                                     build=body.build, lang=body.lang)
    if saved is None:
        raise HTTPException(status_code=400, detail="eye_report_invalid")
    logger.info("ASKODOX EYE REPORT page=%s kind=%s count=%s build=%s lang=%s msg=%s", saved["page"], saved["kind"],
                saved["count"], body.build[:20], body.lang[:10], saved["message"])
    return {"ok": True, "count": saved["count"]}


@router.get("/admin/cc/eye-reports")
def top(request: Request, days: int = 7) -> Dict[str, Any]:
    from app.api.routes.command_center import _principal
    from app.services import governance as gov

    principal = _principal(request)
    if not gov.has_permission(principal["permissions"], "analytics:view"):
        raise HTTPException(status_code=403, detail=f"{gov.FORBIDDEN} (needs analytics:view)")
    rows = eye_reports.service(request.app.state.container).top(days)
    return {"days": days, "count": len(rows), "reports": rows}
