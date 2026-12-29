"""Town and way of installing, counted without anybody in it (services/app_counts.py).

GET /api/app-counts = the names a phone may look for in its own place. POST /api/app-counts {"town"} or {"way"} = one more.
Public on purpose: the app sends no sign-in here, so not even this server can tell whose count it is.
"""
from __future__ import annotations

from typing import Any, Dict

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from app.services import rate_limit
from app.services.app_counts import AppCounts, places

router = APIRouter(prefix="/api/app-counts", tags=["app-counts"])


class CountIn(BaseModel):
    town: str = Field(default="", max_length=40)
    way: str = Field(default="", max_length=20)


def counts(request: Request) -> AppCounts:
    state = request.app.state
    if getattr(state, "app_counts", None) is None:
        state.app_counts = AppCounts(state.container.settings.database_path)
    return state.app_counts


@router.get("")
def names(request: Request) -> Dict[str, Any]:
    rate_limit.check(request, "app-counts-names", limit=60)
    return {"on": True, **places()}


@router.post("")
def one_more(body: CountIn, request: Request) -> Dict[str, bool]:
    rate_limit.check(request, "app-counts", limit=30)  # a mobile network's many phones may share one address
    done = counts(request).installed(body.way) if body.way else counts(request).town(body.town)
    return {"ok": done}
