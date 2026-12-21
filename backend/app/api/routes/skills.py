"""ASKODOX Skill Engine routes (owner 2026-12-04). See ``app/services/skill_engine.py``.

  GET    /api/me/skills ......................... my skills + ready skills (made for everyone by the judge agent)
  POST   /api/me/skills/draft ................... {words, context, language} -> ONE draft (nothing runs yet)
  POST   /api/me/skills/ready/{template_id} ..... start a ready skill (no AI call) -> draft
  GET    /api/me/skills/{id} .................... one skill
  POST   /api/me/skills/{id}/yes ................ అవును: ON now (a business kit joins the kit at once)
  POST   /api/me/skills/{id}/no ................. సరిచెయ్యి: the next best guess {said} (the change the person says)
  POST   /api/me/skills/{id}/stop ............... కాదు: paused, nothing lost (owner 2026-12-20: no ఆపు word)
  POST   /api/me/skills/{id}/resume ............. back on
  POST   /api/me/skills/{id}/remove ............. gone
  POST   /api/me/skills/{id}/run ................ run it now (a skill that runs "when you ask")
  POST   /api/me/skills/{id}/time ............... {at: "HH:MM"} a time chip
  GET    /admin/cc/skills ....................... staff: every ready / held skill + counts
  POST   /admin/cc/skills/{template_id} ......... staff: {status: live | stopped}
"""
from __future__ import annotations

from typing import Any, Callable, Dict, Optional

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.pos import _user
from app.services.skill_engine import FEATURE, SkillEngine, SkillError

router = APIRouter(prefix="/api/me/skills", tags=["Skill Engine"])
admin_router = APIRouter(prefix="/admin/cc", tags=["Skill Engine (staff)"])


def engine(container: Any) -> SkillEngine:
    existing = getattr(container, "skill_engine", None)
    if existing is None:
        existing = SkillEngine(container.settings.database_path)
        try:
            container.skill_engine = existing
        except Exception:  # noqa: BLE001
            pass
    return existing


def writer_of(service: Any, max_tokens: int = 2500) -> Optional[Callable[[str], str]]:
    if service is not None and hasattr(service, "write_text") and getattr(service, "any_model", False):
        return lambda prompt: service.write_text(prompt, max_tokens=max_tokens)
    return None


def _writer(request: Request) -> Optional[Callable[[str], str]]:
    return writer_of(getattr(request.app.state.container, "universal_ai_assistant_service", None))


def _te(language: str) -> bool:
    return str(language or "te").lower().startswith("te")


def _call(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except SkillError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message}) from None


def add_kit(container: Any) -> Callable[[dict], str]:
    """A new business kind -> one Business Kit record (Command Center resource), live for every shop."""
    def add(kit: dict) -> str:
        from app.api.routes.platform import platform

        record = platform(container).resources.create("business_kit", {
            "key": kit["key"], "parent": kit["parent"], "label_en": kit["label_en"], "label_te": kit["label_te"],
            "flows": kit["flows"], "shop_kind": kit["shop_kind"], "details": kit.get("details", ""),
            "customer_questions": kit.get("customer_questions") or [], "aliases": kit.get("aliases") or []},
            actor="agent:skill_engine", status="ACTIVE")
        return str(record.get("id") or "")
    return add


def kit_status(container: Any) -> Callable[[str, bool], Any]:
    def set_status(record_id: str, live: bool) -> Any:
        from app.api.routes.platform import platform

        from app.services import business_kit

        out = platform(container).resources.action("business_kit", record_id, "restore" if live else "archive",
                                                   actor="staff:skill_engine")
        business_kit.refresh()
        return out
    return set_status


def run_hooks(container: Any) -> Dict[str, Any]:
    """What a skill run may use: web search, AI, a push, and the credits charge (free until staff set a rate)."""
    from app.services.ai_credits import AiCredits
    from app.services.push_service import push_service

    credits = AiCredits(container.settings.database_path)
    push = push_service(container)
    chain = getattr(container, "web_search_chain", None)
    return {
        "search": (lambda q, n: chain(q, n)) if chain is not None else None,
        "writer": writer_of(getattr(container, "universal_ai_assistant_service", None), 400),
        "notify": push.notify,
        "charge": lambda owner, ref: credits.reserve(owner, FEATURE, ref),
        "release": lambda owner, ref: credits.release(owner, ref),
    }


class DraftIn(BaseModel):
    words: str = Field(min_length=1, max_length=600)
    context: str = Field(default="", max_length=1200)
    language: str = Field(default="te", max_length=8)


class NoIn(BaseModel):
    said: str = Field(default="", max_length=300)
    language: str = Field(default="te", max_length=8)


class TimeIn(BaseModel):
    at: str = Field(pattern=r"^([01]\d|2[0-3]):[0-5]\d$")
    language: str = Field(default="te", max_length=8)


class LangIn(BaseModel):
    language: str = Field(default="te", max_length=8)


@router.get("")
def mine(request: Request, language: str = "te") -> Dict[str, Any]:
    user = _user(request, "skills", 240)
    return engine(request.app.state.container).mine(user, _te(language))


@router.post("/draft")
async def draft(body: DraftIn, request: Request) -> Dict[str, Any]:
    user = _user(request, "skills-draft", 30)
    eng = engine(request.app.state.container)
    return await run_in_threadpool(_call, eng.draft, user, body.words, _writer(request), context=body.context,
                                   language=body.language)


@router.post("/ready/{template_id}")
def from_ready(template_id: str, body: LangIn, request: Request) -> Dict[str, Any]:
    user = _user(request, "skills", 240)
    return _call(engine(request.app.state.container).from_template, user, template_id, _te(body.language))


@router.get("/{skill_id}")
def one(skill_id: str, request: Request, language: str = "te") -> Dict[str, Any]:
    user = _user(request, "skills", 240)
    return _call(engine(request.app.state.container).get, user, skill_id, _te(language))


@router.post("/{skill_id}/yes")
def yes(skill_id: str, body: LangIn, request: Request) -> Dict[str, Any]:
    user = _user(request, "skills", 240)
    container = request.app.state.container
    eng = engine(container)
    out = _call(eng.yes, user, skill_id, add_kit=add_kit(container), te=_te(body.language))
    if out.get("kind") != "kit":
        eng.judge_later(skill_id, _writer(request))
    return out


@router.post("/{skill_id}/no")
async def no(skill_id: str, body: NoIn, request: Request) -> Dict[str, Any]:
    user = _user(request, "skills-draft", 30)
    eng = engine(request.app.state.container)
    return await run_in_threadpool(_call, eng.no, user, skill_id, _writer(request), said=body.said,
                                   language=body.language)


@router.post("/{skill_id}/stop")
def stop(skill_id: str, body: LangIn, request: Request) -> Dict[str, Any]:
    return _call(engine(request.app.state.container).stop, _user(request, "skills", 240), skill_id, _te(body.language))


@router.post("/{skill_id}/resume")
def resume(skill_id: str, body: LangIn, request: Request) -> Dict[str, Any]:
    return _call(engine(request.app.state.container).resume, _user(request, "skills", 240), skill_id,
                 _te(body.language))


@router.post("/{skill_id}/remove")
def remove(skill_id: str, request: Request) -> Dict[str, Any]:
    return _call(engine(request.app.state.container).remove, _user(request, "skills", 240), skill_id)


@router.post("/{skill_id}/time")
def set_time(skill_id: str, body: TimeIn, request: Request) -> Dict[str, Any]:
    return _call(engine(request.app.state.container).set_time, _user(request, "skills", 240), skill_id, body.at,
                 _te(body.language))


@router.post("/{skill_id}/run")
async def run_now(skill_id: str, body: LangIn, request: Request) -> Dict[str, Any]:
    user = _user(request, "skills-run", 30)
    container = request.app.state.container
    eng = engine(container)
    hooks = run_hooks(container)
    hooks["notify"] = None  # the person is looking at the result; no push for a run they tapped
    return await run_in_threadpool(_call, eng.run, skill_id, owner=user, te=_te(body.language), **hooks)


# ------------------------------------------------------------------------------------------------- staff --
def _require(request: Request, permission: str) -> dict:
    from app.api.routes.command_center import _require as require

    return require(request, permission)


class StaffIn(BaseModel):
    status: str = Field(pattern="^(live|stopped)$")


@admin_router.get("/skills")
def staff_list(request: Request) -> Dict[str, Any]:
    _require(request, "analytics:view")
    return engine(request.app.state.container).staff_list()


@admin_router.post("/skills/{template_id}")
def staff_set(template_id: str, body: StaffIn, request: Request) -> Dict[str, Any]:
    principal = _require(request, "analytics:view")
    container = request.app.state.container
    return _call(engine(container).staff_set, template_id, body.status, str(principal.get("id") or "staff"),
                 kit_status(container))


def tick(container: Any) -> Dict[str, Any]:
    """Periodic job: every skill whose time has come runs once."""
    eng = engine(container)
    hooks = run_hooks(container)
    ran = 0
    for skill_id in eng.due():
        try:
            eng.run(skill_id, **hooks)
            ran += 1
        except Exception:  # noqa: BLE001 -- one broken skill never stops the others
            continue
    return {"ran": ran}
