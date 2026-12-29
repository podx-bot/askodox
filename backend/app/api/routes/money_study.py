"""Money study library: public, free, no AI call. Topics to read (insurance, loans, cards, score, frauds, savings,
agents), pictures with worked numbers, and a loan offers comparison. Questions go to the chat, not to this route."""

from __future__ import annotations

from typing import Any, Dict

from fastapi import APIRouter, HTTPException, Request

from app.services import money_library, money_study_live, paid_guard, rate_limit

router = APIRouter(prefix="/api/money-study", tags=["money-study"])


@router.get("/topics")
def money_topics(request: Request, language: str = "en", side: str = "") -> Dict[str, Any]:
    side = side if side in ("me", "agent") else ""
    lang = str(language or "en").lower()[:10]
    if lang.split("-")[0] in ("te", "en"):
        groups = money_library.groups(lang, side)
    else:
        rate_limit.check(request, "money_study_lang", limit=30, window_seconds=60)
        groups = money_study_live.service(request.app.state.container).groups(lang, side)
    return {"groups": groups, "note": money_library.NOTE[money_library._lang(lang)]}


@router.get("/topic/{topic_id}")
def money_topic(topic_id: str, request: Request, language: str = "en") -> Dict[str, Any]:
    """Telugu / English from the library; any other language translated once and kept for everyone."""
    lang = str(language or "en").lower()[:10]
    if lang.split("-")[0] in ("te", "en"):
        got = money_library.card(topic_id, lang)
    else:
        rate_limit.check(request, "money_study_lang", limit=30, window_seconds=60)
        got = money_study_live.service(request.app.state.container).card(topic_id, lang)
    if not got:
        raise HTTPException(status_code=404, detail="topic not found")
    return got


@router.post("/insurer")
def money_insurer(request: Request, body: Dict[str, Any]) -> Dict[str, Any]:
    """A company's own published numbers (claim ratios, solvency, complaints) with year + source -- looked up live,
    every figure checked against its snippet, kept 30 days for everyone. Numbers only, never a verdict."""
    rate_limit.check(request, "money_study_insurer", limit=10, window_seconds=60)
    paid_guard.allow(request, "search")
    return money_study_live.service(request.app.state.container).insurer(
        str(body.get("name") or "")[:120], str(body.get("language") or "en"))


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
