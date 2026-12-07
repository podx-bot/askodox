"""ASKODOX Mentor routes (see ``app/services/mentor.py``). All signed in.

  GET    /api/me/mentor ................ topics by side, my shops, the week-later follow-up, my last answers
  POST   /api/me/mentor/ask ............ {text, topic, shop, language, page} -> lines + steps + ONE ready setup
  POST   /api/me/mentor/{id}/choice .... {choice: yes | no | stop} -> yes = the setup to open, no = the other ways
  POST   /api/me/mentor/{id}/followed .. the week-later question was answered / dismissed
  DELETE /api/me/mentor ................ forget my mentor notes

A shop's advice takes one AI Credits ``chat`` use (given back when no model answered); the Me / job / start sides are
free. Nothing here sends, pays or changes anything: a yes only opens the page where the setup is ready.
"""
from __future__ import annotations

import uuid
from typing import Any, Dict, List

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import rate_limit
from app.services.mentor import Mentor, MentorError
from app.services.pos_store import PosError

router = APIRouter(prefix="/api/me/mentor", tags=["mentor"])


def mentor(container: Any) -> Mentor:
    found = getattr(container, "mentor", None)
    if found is None:
        ai = getattr(container, "universal_ai_assistant_service", None)

        def write_text(prompt: str) -> str:
            if ai is None or not hasattr(ai, "write_text"):
                return ""
            return ai.write_text(prompt, max_tokens=900) or ""

        found = Mentor(container.settings.database_path, write_text=write_text)
        container.mentor = found
    return found


def _user(request: Request, bucket: str, limit: int = 120) -> str:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"mentor-{bucket}:{user}", limit=limit)
    return user


def _fail(error: Exception) -> HTTPException:
    return HTTPException(status_code=getattr(error, "status", 400),
                         detail={"code": getattr(error, "code", "error"), "message": getattr(error, "message", "")})


def _shops(request: Request, user: str) -> List[Dict[str, Any]]:
    from app.api.routes.pos import _store

    try:
        return _store(request).my_businesses(user)
    except Exception:
        return []


def _shop_facts(request: Request, user: str, shop: str) -> List[str]:
    """The shop's own week + its agents meeting lines (each part only for a member allowed to see it)."""
    from app.api.routes.automations import agents_meeting, automations
    from app.api.routes.pos import _store
    from app.api.routes.pos_frontdesk import _bills, dues_followup

    container = request.app.state.container
    store = _store(request)
    service = mentor(container)
    business = store.business(shop, user)  # a stranger gets the shop's 404 here
    week = service.week_sales(store, shop, user, service.clock())
    meeting = None
    try:
        from app.services.pos_memberships import PosMemberships

        meeting = agents_meeting(container).shop(store, dues_followup(container, store, _bills(request)),
                                                 automations(container), shop, user, PosMemberships(store))
    except PosError as error:
        if error.status == 404:
            raise
    except Exception:
        meeting = None
    return service.facts_lines(shop=business, week=week, meeting=meeting)


def _about(container: Any, user: str) -> List[Dict[str, Any]]:
    try:
        from app.services import memory_facts

        return memory_facts.facts(container.settings.database_path, user)
    except Exception:
        return []


class AskBody(BaseModel):
    text: str = Field(default="", max_length=1200)
    topic: str = Field(default="", max_length=40)
    shop: str = Field(default="", max_length=80)
    language: str = Field(default="te", max_length=10)
    page: str = Field(default="", max_length=160)


class ChoiceBody(BaseModel):
    choice: str = Field(min_length=2, max_length=4)


@router.get("")
def overview(request: Request) -> Dict[str, Any]:
    user = _user(request, "read")
    return mentor(request.app.state.container).overview(user, _shops(request, user))


@router.post("/ask")
async def ask(body: AskBody, request: Request) -> Dict[str, Any]:
    user = _user(request, "ask", limit=30)
    container = request.app.state.container
    service = mentor(container)
    shop = body.shop.strip()
    facts: List[str] = []
    try:
        if shop:
            facts = await run_in_threadpool(_shop_facts, request, user, shop)
        about = _about(container, user)
        if about:
            facts = facts + service.facts_lines(about=about)
    except PosError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message}) from None
    credits = None
    ref = ""
    if shop:  # My Business side = AI Credits (owner 2026-12-04); Me / job / start = free
        from app.api.routes.ai_credits import ai_credits
        from app.services.ai_credits import CreditsError

        credits = ai_credits(container)
        ref = f"mentor:{uuid.uuid4().hex}"
        try:
            credits.reserve(user, "chat", ref)
        except CreditsError as error:
            if error.code == "insufficient":
                raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
            raise
    try:
        out = await run_in_threadpool(service.ask, user, text=body.text, topic_id=body.topic.strip(), shop=shop,
                                      language=body.language, page=body.page, facts=facts)
    except MentorError as error:
        if credits is not None:
            credits.release(user, ref)
        raise _fail(error) from None
    if credits is not None and out.get("source") != "model":
        credits.release(user, ref)  # no model answered: the fixed lines are free
    return out


@router.post("/{note_id}/choice")
def choice(note_id: str, body: ChoiceBody, request: Request) -> Dict[str, Any]:
    user = _user(request, "choice")
    try:
        return mentor(request.app.state.container).choose(user, note_id, body.choice.strip().lower())
    except MentorError as error:
        raise _fail(error) from None


@router.post("/{note_id}/followed")
def followed(note_id: str, request: Request) -> Dict[str, Any]:
    user = _user(request, "choice")
    return {"ok": mentor(request.app.state.container).followed(user, note_id)}


@router.delete("")
def forget(request: Request) -> Dict[str, Any]:
    user = _user(request, "forget", limit=20)
    return {"removed": mentor(request.app.state.container).forget(user)}


def weekly_tick(container: Any) -> Dict[str, int]:
    """Periodic job: Monday morning, one 'this week's review is ready' push per active shop owner."""
    from app.services.mentor import weekly_text
    from app.services.pos_store import PosStore
    from app.services.push_service import push_service

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    items = mentor(container).weekly_due(store)
    push = push_service(container)
    sent = 0
    for item in items:
        t = weekly_text(item)
        sent += bool(push.notify(item["user"], title=t["title"], body=t["body"], route=t["route"], event_key=t["key"]))
    return {"due": len(items), "pushed": sent}
