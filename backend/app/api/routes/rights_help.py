"""Rights help (law library): public, free, no AI call. The person speaks / types what is happening; the page shows
the four sides (rights / officer may / you must / never do) of the matching situation."""

from __future__ import annotations

from typing import Any, Dict

from fastapi import APIRouter, Request

from app.services import law_library, rate_limit

router = APIRouter(prefix="/api/rights", tags=["rights"])


@router.get("/situations")
def rights_situations(language: str = "en") -> Dict[str, Any]:
    return {"situations": law_library.situations(language), "help": law_library.card("arrest", language)["help"]}


@router.post("/help")
def rights_help(request: Request, body: Dict[str, Any]) -> Dict[str, Any]:
    rate_limit.check(request, "rights_help", limit=30, window_seconds=60)
    text = str(body.get("text") or "")[:2000]
    return law_library.help_for(text, str(body.get("language") or "en"), str(body.get("situation") or ""))
