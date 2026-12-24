"""Shopkeeper talk API (services/shopkeeper_talk.py, owner 2026-12-24): a DEMO shop, Claude sells, the tester buys.

  POST /api/me/shopkeeper-talk        {talk_id?, text, language, place?, stars?, enter?} -> the seller's words, pictures, checkout (staff + testers)
  GET  /admin/cc/shopkeeper-talks     the latest talks with their cost numbers (analytics:view)"""
from __future__ import annotations

import logging
from typing import Any, Optional

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.services import rate_limit
from app.services import shopkeeper_talk as st

logger = logging.getLogger(__name__)
router = APIRouter(tags=["shopkeeper-talk"])


class Place(BaseModel):
    address: str = Field(default="", max_length=300)
    pin: str = Field(default="", max_length=10)


class TalkBody(BaseModel):
    talk_id: str = Field(default="", max_length=40)
    text: str = Field(default="", max_length=1500)
    enter: bool = False  # the page just opened: the seller speaks first
    language: str = Field(default="te", max_length=8)
    place: Optional[Place] = None  # from the bill's own boxes
    stars: int = Field(default=0, ge=0, le=5)  # tapped after the order


def store(request: Request) -> st.TalkStore:
    container: Any = request.app.state.container
    existing = getattr(container, "shopkeeper_talk_store", None)
    if existing is None or existing.db_path != container.settings.database_path:
        existing = st.TalkStore(container.settings.database_path)
        container.shopkeeper_talk_store = existing
    return existing


def _shopping(container: Any) -> Any:
    chain = getattr(container, "web_search_chain", None)
    return next((p.shopping for p in getattr(chain, "providers", []) if hasattr(p, "shopping")
                 and getattr(p, "configured", True)), None)


@router.post("/api/me/shopkeeper-talk")
def talk(body: TalkBody, request: Request) -> dict:
    from app.api.routes.in_app_deal import _authenticated_app_user
    from app.api.routes.test_runs import who_tests

    user = _authenticated_app_user(request)
    if not any(who_tests(request, user)):
        raise HTTPException(status_code=403, detail="Only ASKODOX staff and tester numbers can use the demo shop")
    rate_limit.check(request, "shopkeeper_talk", limit=20)
    if not body.text.strip() and not body.enter:
        raise HTTPException(status_code=422, detail="Say something")
    container = request.app.state.container
    service = getattr(container, "universal_ai_assistant_service", None)
    if not getattr(service, "anthropic_api_key", ""):
        raise HTTPException(status_code=503, detail="The seller is not here now. Try again in a while")
    db = store(request)
    talk_id = body.talk_id or db.new(user)
    try:
        state = db.claim(user, talk_id)
    except KeyError:
        raise HTTPException(status_code=404, detail="That talk is over. Start a new one")
    if state is None:
        raise HTTPException(status_code=409, detail="The seller is still answering")
    if state["turns"] >= st.MAX_TURNS:
        db.save(talk_id, None)
        raise HTTPException(status_code=409, detail="This talk is long enough. Start a new shop")
    try:
        done = st.turn(state, body.text, ask=st.asker(service), language=body.language[:2].lower(),
                       shopping=_shopping(container), stars=body.stars, enter=body.enter and not state["turns"],
                       place=body.place.model_dump() if body.place else None)
    except Exception:
        db.save(talk_id, None)
        logger.exception("shopkeeper_talk: turn failed")
        raise HTTPException(status_code=503, detail="The seller could not answer. Say it once more")
    db.save(talk_id, done["state"])
    use = done["state"]["usage"]
    print(f"ASKODOX SHOPKEEPER TALK: calls={use.get('calls', 0)} in={use.get('input_tokens', 0)} "
          f"out={use.get('output_tokens', 0)} goods={len(done['goods'])} bill={bool(done['checkout'])}", flush=True)
    return {"talk_id": talk_id, **{k: done[k] for k in ("reply", "goods", "checkout", "see", "shop")}}


@router.get("/admin/cc/shopkeeper-talks")
def talks(request: Request, limit: int = 20) -> dict:
    from app.api.routes.command_center import _require

    _require(request, "analytics:view")
    return {"items": store(request).recent(limit)}
