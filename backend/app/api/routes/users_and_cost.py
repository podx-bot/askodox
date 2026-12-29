"""Command Center: what we spend in rupees (services/cost_report.py), who joins and stays (services/join_report.py).

GET /admin/cc/cost-report?day=YYYY-MM-DD | ?month=YYYY-MM (finance:view; neither = today in India); &sheet=1 = the same as lines for a sheet.
GET /admin/cc/join-report?days=7|30|90&testers=0|1 (analytics:view): counts only, nobody named.
"""
from __future__ import annotations

from typing import Any, Dict

from fastapi import APIRouter, HTTPException, Query, Request

from app.services import cost_report, join_report

router = APIRouter(prefix="/admin/cc", tags=["command-center"])


@router.get("/cost-report")
def cost(request: Request, day: str = Query("", max_length=10), month: str = Query("", max_length=7), sheet: int = 0) -> Dict[str, Any]:
    from app.api.routes.ai_credits import ai_credits
    from app.api.routes.command_center import _require
    from app.api.routes.growth import growth
    from app.api.routes.shop_plans import shop_plans

    _require(request, "finance:view")
    container = request.app.state.container
    shop_plans(container)  # writes the plans of the catalog once, so their prices of today can be read
    try:
        settings = ai_credits(container).settings()
        out = cost_report.report(container.settings.database_path, settings["rates_paise"], day=day, month=month, charging=bool(settings["charging"]),
                                 plan_of=growth(container).plan)
    except ValueError:
        raise HTTPException(status_code=422, detail="day = YYYY-MM-DD, month = YYYY-MM") from None
    return {"rows": cost_report.csv_rows(out)} if sheet else out


@router.get("/join-report")
def join(request: Request, days: int = 30, testers: int = 0) -> Dict[str, Any]:
    from app.api.routes.command_center import _require
    from app.api.routes.usage_report import _team

    _require(request, "analytics:view")
    container = request.app.state.container
    staff_keys, tester_keys = _team(container)
    return join_report.report(container.settings.database_path, days=days, staff=staff_keys, testers=tester_keys, with_testers=bool(testers))
