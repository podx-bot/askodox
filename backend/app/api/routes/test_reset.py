"""Owner-only TEST RESET (owner 2026-12-07): every number that signed in starts again from step 1; staff side,
Command Center and staff-made things stay (``app.services.test_reset``). GET = what would go (counts only);
POST {"confirm": "RESET"} = takes a verified off-server backup first, then resets. Owner key / owner session only."""
from __future__ import annotations

from typing import Any

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.account_privacy import erase_account
from app.api.routes.db_backup import _audit, _owner
from app.services import auto_backup, rate_limit, test_reset

router = APIRouter(tags=["test-reset"])


class ResetBody(BaseModel):
    confirm: str = Field(default="", max_length=20)


def _db(request: Request) -> str:
    return request.app.state.container.settings.database_path


@router.get("/admin/cc/test-reset")
def test_reset_plan(request: Request) -> dict[str, Any]:
    _owner(request)
    return test_reset.plan(_db(request))


@router.post("/admin/cc/test-reset")
def test_reset_run(body: ResetBody, request: Request) -> dict[str, Any]:
    _owner(request)
    if body.confirm.strip().upper() != "RESET":
        raise HTTPException(status_code=422, detail="Type RESET to confirm")
    rate_limit.check(request, "test-reset", limit=2, window_seconds=3600)
    backup = auto_backup.run(_db(request), force=True)
    if backup.get("status") != "ok":
        _audit(request, "test_reset", "-", {"backup": backup.get("error") or backup.get("skipped")}, result="FAILED")
        raise HTTPException(status_code=409, detail="Backup did not finish, so nothing was reset: "
                                                    + str(backup.get("error") or backup.get("skipped") or "unknown"))
    result = test_reset.run(_db(request), erase_account)
    _audit(request, "test_reset", str(backup.get("day") or ""),
           {"accounts": result["accounts"], "shops": result["shops"], "rows": result["rows_total"],
            "backup": backup.get("object_key")})
    return {**result, "backup": {"day": backup.get("day"), "object_key": backup.get("object_key")}}
