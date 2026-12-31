"""Command Center: ASKODOX's own company agents (services/company_agents.py says what the answers look like).

GET needs analytics:view; the money reports (CFO, CEO) finance:view; shop names users:view. Answers and settings = the owner only.
"""
from __future__ import annotations

from typing import Any, Dict, Optional

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.services import company_agents as agents
from app.services import governance, platform_settings

router = APIRouter(prefix="/admin/cc/company-agents", tags=["command-center"])
MONEY = ("cfo", "ceo")


class AnswerIn(BaseModel):
    answer: str = Field(max_length=10)
    words: str = Field(default="", max_length=1000)


class SettingsIn(BaseModel):
    on: Optional[bool] = None
    rupees_a_night: Optional[float] = Field(default=None, ge=0, le=500)


def _staff(request: Request, *, owner: bool = False) -> Dict[str, Any]:
    from app.api.routes.command_center import _require
    from app.api.routes.platform import platform

    principal = _require(request, "analytics:view")
    if owner and not governance.is_super(principal):
        raise HTTPException(status_code=403, detail="ఇది ఓనర్ మాత్రమే చెప్పగలరు.")
    platform(request.app.state.container)  # the settings are read through it
    return principal


def _audit(request: Request, principal: Dict[str, Any], action: str, ref: str) -> None:
    from app.api.routes.command_center import command_center

    command_center(request.app.state.container).audit(principal["id"], action, "company_agents", ref)


def keep_settings(container: Any, who: str, wanted: Dict[str, Any], reason: str) -> Dict[str, Any]:
    """Write platform settings (a value of None is left alone); what was written comes back."""
    from app.api.routes.platform import platform

    store, done = platform(container).resources, {}
    for key, value in wanted.items():
        if value is None:
            continue
        rows = [r for r in store.list("platform_settings") if r["data"].get("key") == key]
        for row in rows:
            store.update("platform_settings", row["id"], {"value": value}, actor=who)
            if row["status"] != "ACTIVE":
                store.action("platform_settings", row["id"], "enable", actor=who)
        if not rows:
            store.create("platform_settings", {"key": key, "value": value, "reason": reason}, actor=who)
        done[key] = value
    platform_settings.invalidate()
    return done


@router.get("")
def company_agents(request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _can

    principal = _staff(request)
    out = agents.latest(request.app.state.container.settings.database_path, names=_can(principal, "users:view"))
    if not _can(principal, "finance:view"):
        for part, key in (("roles", "key"), ("reports", "role"), ("proposals", "role")):
            out[part] = [r for r in out[part] if r[key] not in MONEY]
    return {**out, "can_answer": governance.is_super(principal)}


@router.get("/work")
def work(request: Request) -> Dict[str, Any]:
    """The agreed work, for whoever makes it (Claude's own read-only key is enough)."""
    _staff(request)
    return agents.work_list(request.app.state.container.settings.database_path)


class DoneIn(BaseModel):
    note: str = Field(default="", max_length=300)


@router.put("/work/{proposal_id}")
def work_done(proposal_id: str, body: DoneIn, request: Request) -> Dict[str, Any]:
    principal = _staff(request)
    try:
        out = agents.finish(request.app.state.container.settings.database_path, proposal_id, body.note)
    except agents.CompanyError as error:
        raise HTTPException(status_code=error.status, detail=error.message)
    _audit(request, principal, "company_agents.done", proposal_id)
    return out


@router.post("/proposals/{proposal_id}")
def answer(proposal_id: str, body: AnswerIn, request: Request) -> Dict[str, Any]:
    principal = _staff(request, owner=True)
    container = request.app.state.container
    ai = getattr(container, "universal_ai_assistant_service", None)
    has_model = ai is not None and getattr(ai, "any_model", False)
    try:
        out = agents.answer(container.settings.database_path, proposal_id, body.answer, words=body.words, who=principal["id"], names=True,
            writer=(lambda prompt, top: ai.write_text(prompt, max_tokens=top)) if has_model else None,
            model=str(getattr(ai, "anthropic_model", "") or "claude-haiku-5-5"))
    except agents.CompanyError as error:
        raise HTTPException(status_code=error.status, detail=error.message)
    _audit(request, principal, f"company_{body.answer}", proposal_id)
    return out


@router.put("/settings")
def save(body: SettingsIn, request: Request) -> Dict[str, Any]:
    """The same rows as Settings -> platform settings, so there is one place they live."""
    principal = _staff(request, owner=True)
    wanted = {"company.on": None if body.on is None else int(body.on), "company.rupees_a_night": body.rupees_a_night}
    for key, value in keep_settings(request.app.state.container, principal["id"], wanted, "company agents").items():
        _audit(request, principal, "company_setting", f"{key}={value}")
    return {"on": bool(platform_settings.get("company.on")), "rupees_a_night": platform_settings.get("company.rupees_a_night")}
