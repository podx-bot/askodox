"""The buy-and-sell CEO (services/commerce_chief.py), owner 2027-01-01.

  GET /admin/cc/commerce-chief   every step of every sale now: what runs, what stopped, what was done, what was put right today"""
from __future__ import annotations

from types import SimpleNamespace
from typing import Any, Dict

from fastapi import APIRouter, Request

from app.services import platform_settings
from app.services.commerce_chief import CommerceChief

admin_router = APIRouter(prefix="/admin/cc", tags=["command-center"])
TASK_KEY = "chief:"


def engine_of(container: Any) -> CommerceChief:
    from app.api.routes.pos_delivery import _jobs
    from app.api.routes.pos_frontdesk import _desk

    request: Any = SimpleNamespace(app=SimpleNamespace(state=SimpleNamespace(container=container)))  # those helpers read only the container

    def person(row: Dict[str, Any], what: str) -> None:
        from app.api.routes.platform import platform
        from app.api.routes.staff_workspace import create_task_once
        from app.services import call_back
        from app.services.push_service import push_service

        short = str(row["thing"])[-5:]
        record, new = create_task_once(platform(container), {
            "title": f"అమ్మకం ఆగింది {short}", "kind": "support", "priority": "high", "assignee_role": "customer_support", "dedupe_key": f"{TASK_KEY}{row['id']}",
            "why": f"{what}. ఏజెంట్ షాపుకి, కస్టమర్‌కి చెప్పినా ముందుకి కదల్లేదు.",
            "expected_action": "Command Center: 'కొనుగోలు అమ్మకాల CEO' పేజీ తెరవండి. ముందు షాపుకి కాల్ చేయండి, తర్వాత కస్టమర్‌కి ఏం జరుగుతోందో చెప్పండి."}, actor="system:commerce_chief")
        if new:
            for who in call_back.people(container):
                try:
                    push_service(container).notify_async(who, title="ఒక అమ్మకం ఆగింది, మనిషి చూడాలి · A sale has stopped", body=f"#{short}: {what}", route="/admin/command-center",
                                                         event_key=f"staff_task:{record.get('id')}")
                except Exception:  # noqa: BLE001 - the task stands in the list without the push
                    pass

    def finished(trouble_id: str) -> None:
        from app.api.routes.platform import platform

        pf = platform(container)
        for record in pf.repo.list("staff_tasks"):
            if (record.get("data") or {}).get("dedupe_key") == f"{TASK_KEY}{trouble_id}" and record.get("status") in ("OPEN", "IN_PROGRESS", "WAITING"):
                pf.resources.action("staff_tasks", record["id"], "done", actor="system:commerce_chief")

    return CommerceChief(_desk(request), riders=_jobs(request), person=person, finished=finished, on=lambda: bool(platform_settings.get("chief.on", 1)))


@admin_router.get("/commerce-chief")
def board(request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    _require(request, "support:view")
    return engine_of(request.app.state.container).board()
