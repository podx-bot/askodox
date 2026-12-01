"""GET /api/privacy/notices -- the full "what we take and why" list for the Privacy Center (public, no sign-in:
the sign-in screen links to it before an account exists)."""

from __future__ import annotations

from typing import Any, Dict

from fastapi import APIRouter

from app.services import data_notices

router = APIRouter(prefix="/api/privacy", tags=["privacy"])


@router.get("/notices")
def privacy_notices(language: str = "en") -> Dict[str, Any]:
    return data_notices.notices(language)
