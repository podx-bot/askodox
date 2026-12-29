"""Command Center: the AI team meeting (services/company_meeting.py; what each route answers = docs/designs/admin-meeting/design_draft.md 8.1).

The owner only, on every route. The faces alone are open: six drawn people, no sign-in, so that an <img> can show them.
"""
from __future__ import annotations

from pathlib import Path
from typing import Any, Dict

from fastapi import APIRouter, File, Form, HTTPException, Query, Request, UploadFile
from fastapi.responses import JSONResponse, Response
from pydantic import BaseModel, Field

from app.services import company_meeting as meeting
from app.services import governance

router = APIRouter(prefix="/admin/cc/company-meeting", tags=["command-center"])
faces = APIRouter(tags=["command-center"])
FACES = Path(__file__).resolve().parents[2] / "assets" / "meeting_faces"


class VoiceIn(BaseModel):
    meeting: str = Field(max_length=60)
    line: str = Field(max_length=60)


class AskIn(BaseModel):
    meeting: str = Field(max_length=60)
    question: str = Field(max_length=2000)
    seat: str = Field(default="", max_length=20)
    shop: str = Field(default="", max_length=20)  # the button he tapped under "ఏ షాపు?" (a key of ``which``)


def _owner(request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require
    from app.api.routes.platform import platform

    principal = _require(request, "analytics:view")
    if not governance.is_super(principal):
        raise HTTPException(status_code=403, detail="ఈ మీటింగ్ ఓనర్‌కి మాత్రమే.")
    platform(request.app.state.container)  # the settings are read through it
    return principal


def _audit(request: Request, principal: Dict[str, Any], action: str, ref: str) -> None:
    from app.api.routes.command_center import command_center

    command_center(request.app.state.container).audit(principal["id"], action, "company_meeting", ref)


def _sorry(error: meeting.MeetingError) -> JSONResponse:
    return JSONResponse({"detail": error.message, "code": error.code}, status_code=error.status)


@router.post("/open")
def open_meeting(request: Request) -> Any:
    principal = _owner(request)
    out = meeting.open_meeting(request.app.state.container)
    _audit(request, principal, "meeting_opened", out["id"])
    return out


@router.get("/state")
def state(request: Request, meeting_id: str = Query(default="", alias="meeting", max_length=60)) -> Any:
    _owner(request)
    try:
        return meeting.state(request.app.state.container, meeting_id)
    except meeting.MeetingError as error:
        return _sorry(error)


@router.post("/voice")
def voice(body: VoiceIn, request: Request) -> Any:
    _owner(request)
    try:
        audio = meeting.line_voice(request.app.state.container, body.meeting, body.line)
    except meeting.MeetingError as error:
        return _sorry(error)
    return Response(content=audio, media_type="audio/mpeg", headers={"Cache-Control": "no-store"})


@router.post("/hear")
def hear(request: Request, audio: UploadFile = File(...), meeting_id: str = Form(default="", alias="meeting", max_length=60)) -> Any:
    """His question, said. The recording is read here once and never kept."""
    _owner(request)
    data = audio.file.read(meeting.MAX_HEAR_BYTES + 1)
    try:
        return {"words": meeting.hear(request.app.state.container, meeting_id, data, audio.content_type, audio.filename)}
    except meeting.MeetingError as error:
        return _sorry(error)


@router.post("/ask")
def ask(body: AskIn, request: Request) -> Any:
    principal = _owner(request)
    container = request.app.state.container
    try:
        out = meeting.ask(container, body.meeting, body.question, body.seat, shop=body.shop)
    except meeting.MeetingError as error:
        return _sorry(error)
    _audit(request, principal, "meeting_question", f"{body.meeting}:{len(body.question)}")  # how long it was, never what he asked
    return out


@router.post("/reports")
def reports(request: Request) -> Any:
    principal = _owner(request)
    try:
        out = meeting.asked_reports(request.app.state.container)
    except meeting.MeetingError as error:
        return _sorry(error)
    _audit(request, principal, "meeting_reports", "asked")
    return out


@faces.get("/admin/console/face/{seat}.webp", include_in_schema=False)
def face(seat: str) -> Response:
    if seat not in meeting.SEATS:  # six fixed names, never a path
        raise HTTPException(status_code=404, detail="Not found")
    return Response((FACES / f"{seat}.webp").read_bytes(), media_type="image/webp", headers={"Cache-Control": "public, max-age=86400"})
