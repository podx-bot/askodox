"""Our person calls the customer back (services/call_back.py; owner 2026-12-27).

  GET  /admin/cc/call-back                       who waits for a call, on the staff page (support:view; masked)
  POST /admin/cc/call-back/{kind}/{ref}/number   the number, for the one who calls now (support:edit, audited, only while it is open)
  POST /admin/cc/call-back/{kind}/{ref}          {result: talked | no_answer}; no_answer = the customer is told we tried
"""
from __future__ import annotations

from typing import Any, Dict, Tuple

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.services import call_back, rate_limit

router = APIRouter(prefix="/admin/cc/call-back", tags=["command-center"])


class ResultIn(BaseModel):
    result: str = Field(pattern="^(talked|no_answer)$")


def _who(request: Request, kind: str, ref: str) -> Tuple[Dict[str, Any], Dict[str, Any], str]:
    from app.api.routes.command_center import _require

    principal = _require(request, "support:edit")
    db = request.app.state.container.settings.database_path
    who = call_back.customer(db, kind, ref)
    if not who["found"]:
        raise HTTPException(status_code=404, detail="ఇది కనిపించలేదు · Not found")
    if not who["open"]:
        raise HTTPException(status_code=409, detail="ఇది ముగిసింది · This is closed")
    return principal, who, db


def _audit(request: Request, principal: Dict[str, Any], action: str, kind: str, ref: str) -> None:
    from app.api.routes.command_center import command_center

    command_center(request.app.state.container).audit(principal["id"], action, f"call_back_{kind}", ref, role=principal["role"])


@router.get("")
def waiting(request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    _require(request, "support:view")
    return {"waiting": call_back.waiting(request.app.state.container.settings.database_path)}


@router.post("/{kind}/{ref}/number")
def number(kind: str, ref: str, request: Request) -> Dict[str, Any]:
    principal, who, _db = _who(request, kind, ref)
    rate_limit.check(request, "call_back_number", limit=60)
    if not who["phone"]:
        raise HTTPException(status_code=404, detail="వీళ్ళ నంబర్ లేదు. ఇక్కడే రాసి జవాబివ్వండి · No number: answer in writing")
    _audit(request, principal, "customer_number_seen", kind, ref)  # who saw it and for what, never the number
    return {"phone": who["phone"]}


@router.post("/{kind}/{ref}")
def result(kind: str, ref: str, body: ResultIn, request: Request) -> Dict[str, Any]:
    principal, who, db = _who(request, kind, ref)
    container = request.app.state.container
    missed = call_back.write(db, kind, ref, str(principal["id"]), body.result)
    _audit(request, principal, f"call_back.{body.result}", kind, ref)
    if kind == "ticket":
        from app.repositories.hybrid_support_repository import SupportEscalationRepository

        repo = SupportEscalationRepository(db)
        repo.add_history(int(ref), str(principal["id"]), "call_back", {"result": body.result})
        if body.result == "talked":
            repo.mark_first_response(int(ref))
            if (repo.get(int(ref)) or {}).get("status") == "OPEN":
                repo.set_status(int(ref), "IN_PROGRESS", actor=str(principal["id"]))
    if body.result == "no_answer" and who["user"].startswith("app-"):
        try:
            from app.services.push_service import push_service

            push_service(container).notify_async(who["user"], title="మీకు కాల్ చేశాం, మీరు ఎత్తలేదు · We called you", body="మళ్ళీ కాల్ చేస్తాం · We will call again",
                                                 route="/", event_key=f"callback:missed:{kind}:{ref}:{missed}")
        except Exception:
            pass
    return {"calls": call_back.calls(db, kind, ref)}
