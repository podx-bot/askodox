"""Command Center: who uses ASKODOX and how much (services/usage_report.py) + the support desk (services/support_desk.py).

GET /admin/cc/usage (analytics:view): counts; a person is only the last 4 digits; shop names + kinds need users:view.
GET /admin/cc/support-desk (support:view): what waits, only the blocks this staff member may open.
"""
from __future__ import annotations

import sqlite3
from typing import Any, Dict, Set, Tuple

from fastapi import APIRouter, Request

from app.services.account_identity import phone_key
from app.services.support_desk import desk
from app.services.usage_report import usage_report

router = APIRouter(prefix="/admin/cc", tags=["command-center"])


def _team(container: Any) -> Tuple[Set[str], Set[str]]:
    """Phone keys of our own staff and of the testers (the same two lists ``who_tests`` asks one by one)."""
    from app.api.routes.command_center import command_center

    staff = {phone_key(s.get("app_user_id") or "") for s in command_center(container).list_staff() if s.get("active")}
    try:
        with sqlite3.connect(container.settings.database_path, timeout=10) as conn:
            testers = {r[0] for r in conn.execute("SELECT phone_key FROM test_testers")}
    except sqlite3.OperationalError:
        testers = set()
    return staff - {""}, testers - {""}


@router.get("/usage")
def usage(request: Request, days: int = 7, testers: int = 1) -> Dict[str, Any]:
    from app.api.routes.command_center import _can, _require

    principal = _require(request, "analytics:view")
    container = request.app.state.container
    staff_keys, tester_keys = _team(container)
    names = _can(principal, "users:view")
    out = usage_report(container).report(days=days, staff=staff_keys, testers=tester_keys,
                                         with_testers=bool(testers), names=names)
    return {**out, "can_see_shops": names}


@router.get("/support-desk")
def support_desk(request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _can, _require

    principal = _require(request, "support:view")
    return desk(request.app.state.container.settings.database_path, lambda perm: _can(principal, perm))
