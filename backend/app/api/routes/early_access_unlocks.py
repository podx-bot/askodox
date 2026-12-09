"""Early Access pages opened for ONE person by their interview (design docs/designs/interview-unlocks/).

  GET  /api/me/early-access         {staff, pages: [{id, page, route, name, why, how, state}]} -- own rows only
  POST /api/me/early-access/{id}    {answer: yes|no}: yes = keep it open, no = back to 🚧 for this person
"""

from __future__ import annotations

from typing import Any, Dict

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import rate_limit
from app.services.early_access_unlocks import EarlyAccessUnlocks

router = APIRouter(prefix="/api/me/early-access", tags=["early-access-unlocks"])


def unlocks(request: Request) -> EarlyAccessUnlocks:
    return EarlyAccessUnlocks(request.app.state.container.settings.database_path)


def _staff(request: Request, user: str) -> bool:
    try:
        from app.api.routes.test_runs import who_tests

        return bool(who_tests(request, user)[0])
    except Exception:
        return False


@router.get("")
def mine(request: Request) -> Dict[str, Any]:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"early-access:{user}", limit=60)
    return {"staff": _staff(request, user), "pages": unlocks(request).for_user(user)}


class AnswerIn(BaseModel):
    answer: str = Field(pattern="^(yes|no)$")


@router.post("/{unlock_id}")
def answer(unlock_id: int, body: AnswerIn, request: Request) -> Dict[str, Any]:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"early-access-answer:{user}", limit=60)
    row = unlocks(request).answer(user, unlock_id, body.answer)
    if row is None:
        raise HTTPException(status_code=404, detail="Not found")
    return row
