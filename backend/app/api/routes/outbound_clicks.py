"""Outbound taps routes (see ``app/services/outbound_clicks.py``, owner 2026-12-11).

App (guest or signed in):
  POST /api/out/click .................... {url, source, category, search, place, partner, install_id} -> {counted}
Staff (Command Center, analytics:view):
  GET  /admin/cc/outbound ................ ?days=1|7|30|90&kind=&site= -> taps / users per site, category, search, day
  GET  /admin/cc/outbound/report ......... ?site=&days=&format=pdf|html -> partner report, totals only (audited)
"""
from __future__ import annotations

import os
import re
import time
from typing import Any, Dict, Tuple

from fastapi import APIRouter, Request
from fastapi.responses import HTMLResponse, Response
from pydantic import BaseModel, Field

from app.services import rate_limit
from app.services.outbound_clicks import OutboundClicks, report_html, report_pdf

router = APIRouter(tags=["outbound-clicks"])
admin_router = APIRouter(prefix="/admin/cc", tags=["command-center"])

_TEAM_CACHE: Dict[str, Tuple[float, bool]] = {}
_TEAM_TTL_S = 600.0


def service(container: Any) -> OutboundClicks:
    existing = getattr(container, "outbound_clicks", None)
    if existing is None or existing.db_path != container.settings.database_path:
        secret = os.getenv("OUTBOUND_VISITOR_SECRET", "").strip() or container.settings.session_token_secret
        existing = OutboundClicks(container.settings.database_path, secret)
        container.outbound_clicks = existing
    return existing


def _signed_in_user(request: Request) -> str:
    """The signed-in user id when a valid token is sent, else ''. A tap from a guest still counts."""
    header = request.headers.get("authorization") or ""
    token = header[7:].strip() if header.lower().startswith("bearer ") else ""
    if not token:
        return ""
    from app.services.session_tokens import verify_token

    try:
        return verify_token(token, request.app.state.container.settings.session_token_secret) or ""
    except Exception:
        return ""


def _is_team(request: Request, user: str) -> bool:
    """ASKODOX staff and tester phones stay out of partner numbers (cached 10 minutes per user)."""
    if not user:
        return False
    now = time.monotonic()
    hit = _TEAM_CACHE.get(user)
    if hit and now - hit[0] < _TEAM_TTL_S:
        return hit[1]
    try:
        from app.api.routes.test_runs import who_tests

        staff, tester = who_tests(request, user)
        team = bool(staff) or bool(tester)
    except Exception:
        team = False
    if len(_TEAM_CACHE) > 5000:
        _TEAM_CACHE.clear()
    _TEAM_CACHE[user] = (now, team)
    return team


class ClickBody(BaseModel):
    url: str = Field(min_length=3, max_length=4000)
    source: str = Field(default="other", max_length=30)
    category: str = Field(default="", max_length=60)
    search: str = Field(default="", max_length=200)
    place: str = Field(default="", max_length=160)
    partner: bool = False
    install_id: str = Field(default="", max_length=64)


@router.post("/api/out/click")
def record_click(body: ClickBody, request: Request) -> Dict[str, Any]:
    """Count one tap that opened another site. Never fails the tap: the app opens the site whatever this says."""
    rate_limit.check(request, "outbound_click", limit=90)
    user = _signed_in_user(request)
    if user:
        rate_limit.check_key(user, "outbound_click_user", limit=60)
    return service(request.app.state.container).record(
        body.url, source=body.source, category=body.category, search=body.search, place=body.place,
        install_id=body.install_id, verified=bool(user), team=_is_team(request, user), partner=body.partner)


# --------------------------------------------------------------------- staff --
def _require(request: Request, permission: str) -> dict:
    from app.api.routes.command_center import _require as require

    return require(request, permission)


def _audit(request: Request, staff: dict, action: str, ref: str) -> None:
    try:
        from app.api.routes.command_center import command_center

        command_center(request.app.state.container).audit(staff["id"], action, "outbound_clicks", ref)
    except Exception:  # audit trail is best effort; never blocks staff
        pass


def _site(site: str) -> str:
    return re.sub(r"[^a-z0-9._-]", "", (site or "").lower())[:80]


@admin_router.get("/outbound")
def outbound_stats(request: Request, days: int = 7, kind: str = "", site: str = "") -> Dict[str, Any]:
    _require(request, "analytics:view")
    return service(request.app.state.container).stats(days, kind=kind, site=_site(site))


@admin_router.get("/outbound/report")
def outbound_report(request: Request, site: str = "", days: int = 30, format: str = "pdf") -> Response:
    staff = _require(request, "analytics:view")
    site = _site(site)
    rep = service(request.app.state.container).report(site, days)
    _audit(request, staff, "outbound_report", f"{site or 'all'}:{rep['days']}d:{format}")
    name = f"askodox-traffic-{site or 'all'}-{rep['days']}d"
    if format == "html":
        return HTMLResponse(report_html(rep))
    return Response(report_pdf(rep), media_type="application/pdf",
                    headers={"Content-Disposition": f'attachment; filename="{name}.pdf"'})
