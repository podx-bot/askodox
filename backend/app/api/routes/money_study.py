"""Money study library: public, free, no AI call. Topics to read (insurance, loans, cards, score, frauds, savings,
agents), pictures with worked numbers, and a loan offers comparison. Questions go to the chat, not to this route."""

from __future__ import annotations

from typing import Any, Dict

from fastapi import APIRouter, HTTPException, Request

from app.services import money_library, rate_limit

router = APIRouter(prefix="/api/money-study", tags=["money-study"])


@router.get("/topics")
def money_topics(language: str = "en", side: str = "") -> Dict[str, Any]:
    side = side if side in ("me", "agent") else ""
    return {"groups": money_library.groups(language, side), "note": money_library.NOTE[money_library._lang(language)]}


@router.get("/topic/{topic_id}")
def money_topic(topic_id: str, language: str = "en") -> Dict[str, Any]:
    got = money_library.card(topic_id, language)
    if not got:
        raise HTTPException(status_code=404, detail="topic not found")
    return got


@router.post("/find")
def money_find(request: Request, body: Dict[str, Any]) -> Dict[str, Any]:
    rate_limit.check(request, "money_study", limit=60, window_seconds=60)
    side = str(body.get("side") or "")
    return money_library.find(str(body.get("text") or "")[:2000], str(body.get("language") or "en"),
                              str(body.get("topic") or ""), side if side in ("me", "agent") else "")


@router.post("/compare-loans")
def money_compare_loans(request: Request, body: Dict[str, Any]) -> Dict[str, Any]:
    rate_limit.check(request, "money_study", limit=60, window_seconds=60)
    offers = body.get("offers")
    return money_library.compare_loans(offers if isinstance(offers, list) else [], str(body.get("language") or "en"))
