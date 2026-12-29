"""Page feedback + tester groups routes (see ``app/services/page_feedback.py``).

Customer (signed in):
  GET    /api/me/page-feedback/seen ........... pages already asked / "ఈ పేజీలో మళ్ళీ అడగొద్దు" (never) pages + the person's tester group
  POST   /api/me/page-feedback/seen ........... {page, never}
  POST   /api/me/page-feedback ................ {page, understood, text, lang, build, consent:true}
  POST   /api/me/page-feedback/{id}/media ..... multipart file + kind photo|video (<= 700 KB / 8 MB)
  POST   /api/me/page-wish/turn ............... Early Access 🚧 page interview: next question (page_wish.py)
Staff (Command Center, analytics:view; group changes users:manage):
  GET    /admin/cc/page-feedback .............. {summary page x group, items}; ?since=&group=&page=&status=
  POST   /admin/cc/page-feedback/{id} ......... {status}; done = one push "మీరు చెప్పింది మార్చాం"
  GET    /admin/cc/page-feedback/media/{mid} .. the photo / video (staff only, audited)
  PUT    /admin/cc/testers/group .............. {phone, group}
  POST   /admin/cc/testers/import ............. {csv} from the sign-up form (phone + work columns)
"""
from __future__ import annotations

import mimetypes
from typing import Any, Dict, Optional

from fastapi import APIRouter, File, Form, HTTPException, Request, UploadFile
from fastapi.responses import Response
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import rate_limit, volume
from app.services.page_feedback import FeedbackError, PageFeedback

router = APIRouter(tags=["page-feedback"])
admin_router = APIRouter(prefix="/admin/cc", tags=["command-center"])


def feedback(container: Any) -> PageFeedback:
    service = getattr(container, "page_feedback", None)
    if service is None:
        def notify(user: str, title: str, body: str, route: str, event_key: str) -> None:
            push = getattr(container, "push_service", None)
            if push is not None:
                push.notify(user, title=title, body=body, route=route, event_key=event_key)

        service = PageFeedback(container.settings.database_path, notify=notify)
        container.page_feedback = service
    return service


def _user(request: Request, bucket: str, limit: int = 120) -> str:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"{bucket}:{user}", limit=limit)
    return user


def _call(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except FeedbackError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code}) from None


class WishTurnBody(BaseModel):
    page: str = Field(min_length=1, max_length=120)
    title: str = Field(default="", max_length=80)
    what: str = Field(default="", max_length=1200)
    lang: str = Field(default="te", max_length=10)
    talk: list[Dict[str, Any]] = Field(default_factory=list, max_length=40)
    said: str = Field(default="", max_length=1500)


@router.post("/api/me/page-wish/turn")
def page_wish_turn(body: WishTurnBody, request: Request) -> Dict[str, Any]:
    """Owner 2026-12-09 (Early Access): a page being built asks the person how they want it, one question a turn."""
    from app.services import page_wish

    _user(request, "page-wish", 60)
    container = request.app.state.container
    ai = getattr(container, "universal_ai_assistant_service", None)

    def write_text(prompt: str) -> str:
        return ai.write_text(prompt, max_tokens=700) or ""

    usable = ai is not None and hasattr(ai, "write_text")
    return page_wish.turn(title=body.title, what=body.what, lang=body.lang, talk=body.talk, said=body.said,
                          write_text=write_text if usable else None)


class SeenBody(BaseModel):
    page: str = Field(min_length=1, max_length=120)
    never: bool = False


class FeedbackBody(BaseModel):
    page: str = Field(min_length=1, max_length=120)
    understood: Optional[bool] = None
    text: str = Field(default="", max_length=4000)
    lang: str = Field(default="", max_length=10)
    build: str = Field(default="", max_length=20)
    kind: str = Field(default="page", max_length=20)
    consent: bool = False


@router.get("/api/me/page-feedback/seen")
def seen(request: Request) -> Dict[str, Any]:
    return feedback(request.app.state.container).seen(_user(request, "page-feedback"))


@router.post("/api/me/page-feedback/seen")
def mark_seen(body: SeenBody, request: Request) -> Dict[str, Any]:
    return _call(feedback(request.app.state.container).mark_seen, _user(request, "page-feedback", 60), body.page,
                 never=body.never)


@router.post("/api/me/page-feedback")
def submit(body: FeedbackBody, request: Request) -> Dict[str, Any]:
    return _call(feedback(request.app.state.container).submit, _user(request, "page-feedback", 40), page=body.page,
                 understood=body.understood, text=body.text, lang=body.lang, build=body.build, kind=body.kind,
                 consent=body.consent)


@router.post("/api/me/page-feedback/{feedback_id}/media")
def add_media(feedback_id: int, request: Request, kind: str = Form(default=""),
              file: UploadFile = File(...)) -> Dict[str, Any]:
    """The app's plain upload sends only the file (often as octet-stream): the type comes from the file name then."""
    user = _user(request, "page-feedback-media", 12)
    data = file.file.read(8 * 1024 * 1024 + 1)
    volume.need_room(request.app.state.container.settings.database_path, len(data))
    mime = (file.content_type or "").split(";")[0].strip().lower()
    if not mime or mime == "application/octet-stream":
        mime = (mimetypes.guess_type(file.filename or "")[0] or "").lower()
    kind = kind or ("video" if mime.startswith("video/") else "photo")
    out = _call(feedback(request.app.state.container).add_media, user, feedback_id, kind=kind, mime=mime, data=data)
    return {**out, "url": f"page-feedback-media:{out['id']}"}


# --------------------------------------------------------------------- staff --
def _require(request: Request, permission: str) -> dict:
    from app.api.routes.command_center import _require as require

    return require(request, permission)


def _audit(request: Request, staff: dict, action: str, ref: str) -> None:
    try:
        from app.api.routes.command_center import command_center

        command_center(request.app.state.container).audit(staff["id"], action, "page_feedback", ref)
    except Exception:  # audit trail is best effort; never blocks staff
        pass


class StatusBody(BaseModel):
    status: str = Field(max_length=20)


class GroupBody(BaseModel):
    phone: str = Field(min_length=10, max_length=20)
    group: str = Field(default="", max_length=20)


class ImportBody(BaseModel):
    csv: str = Field(min_length=1, max_length=500_000)


@admin_router.get("/page-feedback")
def staff_list(request: Request, since: str = "", group: str = "", page: str = "", status: str = "",
               days: int = 30, kind: str = "") -> Dict[str, Any]:
    _require(request, "analytics:view")
    service = feedback(request.app.state.container)
    return {"summary": service.summary(days=max(1, min(days, 365))),
            "items": service.items(since=since, group=group, page=page, status=status, kind=kind[:20])}


@admin_router.post("/page-feedback/{feedback_id}")
def staff_set(feedback_id: int, body: StatusBody, request: Request) -> Dict[str, Any]:
    _require(request, "analytics:view")
    return _call(feedback(request.app.state.container).set_status, feedback_id, body.status)


@admin_router.get("/page-feedback/media/{media_id}")
def staff_media(media_id: int, request: Request) -> Response:
    staff = _require(request, "analytics:view")
    item = feedback(request.app.state.container).media(media_id)
    if item is None:
        raise HTTPException(status_code=404, detail={"code": "not_found"})
    _audit(request, staff, "page_feedback_media", str(media_id))
    return Response(content=item["data"], media_type=item["mime"], headers={"Cache-Control": "no-store"})


@admin_router.put("/testers/group")
def staff_group(body: GroupBody, request: Request) -> Dict[str, Any]:
    staff = _require(request, "users:manage")
    return _call(feedback(request.app.state.container).set_group, body.phone, body.group,
                 added_by=str(staff.get("name") or staff.get("id") or ""))


@admin_router.post("/testers/import")
def staff_import(body: ImportBody, request: Request) -> Dict[str, Any]:
    staff = _require(request, "users:manage")
    return _call(feedback(request.app.state.container).import_csv, body.csv,
                 added_by=str(staff.get("name") or staff.get("id") or ""))
