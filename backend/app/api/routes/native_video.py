"""ASKODOX-native videos: upload from the phone, review, publish, feed,
report, and a native message to the video's business (auto-answered only
from the business's APPROVED FAQ, otherwise handed to the owner).

Customer / seller:
  POST /api/videos/upload            multipart (file, title, caption, category, products, language,
                                     video_type, as_business, submit)
  GET  /api/videos/feed              ACTIVE ASKODOX-hosted videos (newest first)
  POST /api/videos/mine/{id}/{submit|pause|resume|remove}
  POST /api/videos/{id}/report       (3 distinct reports pause an ACTIVE video for staff review)
  POST /api/videos/{id}/message      native DM to the business: FAQ auto-reply or handoff
  GET  /api/videos/mine/messages, POST /api/videos/messages/{id}/reply
  POST /api/videos/native/{id}/study  deep study from the real file (then /api/videos/nv_<id>/ask)
  GET  /media/videos/{name}          the file (Range supported); unpublished files only to the owner / staff
Staff: GET /admin/cc/videos/reports

Nothing is published without staff review (resource ``videos``: DRAFT ->
PENDING_REVIEW -> ACTIVE). External social platforms are separate
(``social_dm``) and never involved here.
"""
from __future__ import annotations

import hashlib
import logging
import os
import re
import sqlite3
import threading
import uuid
from contextlib import contextmanager
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, File, Form, HTTPException, Request, UploadFile
from fastapi.responses import FileResponse, Response
from pydantic import BaseModel, ConfigDict, Field

from app.api.routes.in_app_deal import _authenticated_app_user

router = APIRouter(tags=["native-video"])
_log = logging.getLogger("askodox.video")

# The app screen that holds the owner's video inbox and the viewer's sent questions (lib/config/router).
VIDEO_INBOX_ROUTE = "/videos/native"
REPORTS_TO_PAUSE = 3
UPLOADS_A_DAY = 20  # for one person; the disk behind it is small and shared with every shop's bills (full audit 2026-12-28)
_NAME = re.compile(r"[0-9a-f]{32}\.(mp4|webm|jpg|png)")


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _pf(request: Request):
    from app.api.routes.platform import platform

    return platform(request.app.state.container)


def _folder(request: Request) -> str:
    return os.path.join(os.path.dirname(os.path.abspath(request.app.state.container.settings.database_path)),
                        "video_uploads")


@contextmanager
def _db(request: Request):
    conn = sqlite3.connect(request.app.state.container.settings.database_path)
    conn.row_factory = sqlite3.Row
    try:
        conn.execute("""CREATE TABLE IF NOT EXISTS video_reports (
            id TEXT PRIMARY KEY, video_id TEXT NOT NULL, reporter TEXT NOT NULL, reason TEXT NOT NULL,
            created_at TEXT NOT NULL, UNIQUE(video_id, reporter))""")
        conn.execute("""CREATE TABLE IF NOT EXISTS video_messages (
            id TEXT PRIMARY KEY, video_id TEXT NOT NULL, sender TEXT NOT NULL, owner TEXT NOT NULL,
            text TEXT NOT NULL, reply TEXT, reply_source TEXT, status TEXT NOT NULL, created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL)""")
        yield conn
        conn.commit()
    finally:
        conn.close()


def _max_bytes(request: Request) -> int:
    try:
        from app.services import platform_settings

        mb = float(platform_settings.get("video_upload.max_mb", 60) or 60)
    except Exception:
        mb = 60
    return int(max(1, min(mb, 200)) * 1024 * 1024)


def _video_ext(data: bytes) -> Optional[str]:
    if len(data) > 12 and data[4:8] == b"ftyp":
        return ".mp4"  # MP4 / MOV / 3GP containers
    if data.startswith(b"\x1aE\xdf\xa3"):
        return ".webm"
    return None


def _image_ext(data: bytes) -> Optional[str]:
    if data.startswith(b"\xff\xd8\xff"):
        return ".jpg"
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return ".png"
    return None


def _save(request: Request, data: bytes, ext: str) -> str:
    """One place where a sent video or its picture reaches the disk: only while there is room, and only whole."""
    from app.services import media_store, volume

    name = hashlib.sha256(data).hexdigest()[:32] + ext
    path = os.path.join(_folder(request), name)
    if not os.path.exists(path):
        volume.need_room(path, len(data))
    media_store.wanted(request.app.state.container.settings.database_path, path)  # before it is written: see there
    if not os.path.exists(path):
        volume.save_whole(path, data)
    return name


def _base(request: Request) -> str:
    # Railway terminates TLS in front of the app; links are always https.
    return str(request.base_url).rstrip("/").replace("http://", "https://")


def _public(record: Dict[str, Any]) -> Dict[str, Any]:
    d = record.get("data") or {}
    return {"id": record["id"], "status": record["status"], "title": d.get("title") or record.get("name"),
            "caption": d.get("description") or "", "url": d.get("url"), "thumbnail_url": d.get("thumbnail_url"),
            "categories": d.get("categories") or [], "products": d.get("products") or [],
            "language": d.get("language") or "", "video_type": d.get("video_type") or "",
            "label": "From the business" if d.get("relationship") == "merchant" else "Shared on ASKODOX",
            "descriptions": {"en": d.get("description") or "", "te": d.get("description_te") or "",
                             "ta": d.get("description_ta") or ""},
            "buy": ({"item_id": d.get("store_item_id"), "title": d.get("buy_title") or "", "price": d.get("buy_price") or "",
                     "url": d.get("buy_url")} if d.get("buy_url") else None),
            "created_at": record.get("created_at")}


@router.post("/api/videos/upload")
def upload_video(request: Request, file: UploadFile = File(...), title: str = Form("", max_length=140),
                       caption: str = Form("", max_length=2000), category: str = Form("", max_length=60),
                       products: str = Form("", max_length=400), language: str = Form("", max_length=10),
                       video_type: str = Form("demo", max_length=30), as_business: bool = Form(False),
                       submit: bool = Form(True), thumbnail: Optional[UploadFile] = File(None)) -> dict:
    """A user / seller uploads a video from the camera or gallery. It is
    stored on ASKODOX and goes to staff review (or stays a draft)."""
    user = _authenticated_app_user(request)
    from app.api.routes.command_center import feature_enabled
    from app.api.routes.platform import user_ref
    from app.services import pii_mask, rate_limit

    # The app's uploader sends only the file part; its details come as query
    # parameters (same names). Form fields win when both are present.
    q = request.query_params
    title = (title or q.get("title", ""))[:140]
    caption = (caption or q.get("caption", ""))[:2000]
    category = (category or q.get("category", ""))[:60]
    products = (products or q.get("products", ""))[:400]
    language = (language or q.get("language", ""))[:10]
    if "video_type" in q and video_type == "demo":
        video_type = q.get("video_type", "demo")[:30]
    if "as_business" in q:
        as_business = q.get("as_business") in ("1", "true", "yes")
    if "submit" in q:
        submit = q.get("submit") in ("1", "true", "yes")
    if not title.strip():
        raise HTTPException(status_code=422, detail="Give the video a title")
    if not feature_enabled(request.app.state.container, "videos.upload"):
        raise HTTPException(status_code=409, detail="Video upload is switched off right now")
    rate_limit.check(request, "video_upload", limit=10)
    pf = _pf(request)
    if pf.repo.account_state("user", user_ref(user))["blocked"]:
        raise HTTPException(status_code=403, detail="Account blocked")
    today = _now()[:10]
    if sum(1 for r in pf.resources.repo.list("videos", include_archived=True, owner_ref=user)
           if str(r.get("created_at") or "")[:10] == today) >= UPLOADS_A_DAY:
        raise HTTPException(status_code=429, detail={
            "code": "day_full", "message": f"That is {UPLOADS_A_DAY} videos today. Please add more tomorrow.",
            "message_te": f"ఈ రోజుకి {UPLOADS_A_DAY} వీడియోలు అయ్యాయి. మిగిలినవి రేపు పెట్టండి."})
    limit = _max_bytes(request)
    from app.services import volume

    # Before it is read: the upload and its copy with the ASKODOX mark, by its own size (a small clip still fits when a
    # 60 MB one does not).
    volume.need_room(_folder(request), 2 * min(limit, file.size or limit))
    data = file.file.read(limit + 1)
    if len(data) > limit:
        raise HTTPException(status_code=413, detail=f"Videos up to {limit // (1024 * 1024)} MB")
    ext = _video_ext(data)
    if ext is None:
        raise HTTPException(status_code=415, detail="MP4 or WebM videos only")
    name = _save(request, data, ext)
    thumb_url = None
    if thumbnail is not None:
        tdata = thumbnail.file.read(3 * 1024 * 1024 + 1)
        text = _image_ext(tdata)
        if text and len(tdata) <= 3 * 1024 * 1024:
            from app.services import small_picture

            tdata, mime = small_picture.small(tdata)
            thumb_url = f"{_base(request)}/media/videos/{_save(request, tdata, '.jpg' if mime == 'image/jpeg' else text)}"
    from app.services.platform_schema import VIDEO_TYPES

    record = pf.resources.create("videos", {
        "title": pii_mask.mask_sensitive(title.strip())[:140] or "Video",
        "platform": "askodox", "url": f"{_base(request)}/media/videos/{name}",
        "thumbnail_url": thumb_url, "description": pii_mask.mask_sensitive(caption.strip()),
        "categories": [category.strip().lower()] if category.strip() else [],
        "products": [p.strip() for p in products.split(",") if p.strip()][:10],
        "keywords": [w for w in re.findall(r"[^\W_]{3,}", f"{title} {category}".lower())][:12],
        "language": language.strip().lower(), "video_type": video_type if video_type in VIDEO_TYPES else "demo",
        "relationship": "merchant" if as_business else "creator", "merchant_ref": user_ref(user),
    }, actor=f"user:{user_ref(user)}", owner_ref=user, status="PENDING_REVIEW" if submit else "DRAFT")
    if feature_enabled(request.app.state.container, "videos.watermark"):
        # ASKODOX mark on videos posted inside ASKODOX only (owner rule
        # 2026-10-31); runs after this answer, the original stays on disk.
        from app.services import video_watermark

        video_watermark.start(pf.resources.repo, record["id"], _folder(request), name, _base(request))
    return _public(record)


@router.get("/api/videos/{video_id}/description")
def video_description(video_id: str, request: Request, lang: str = "en") -> dict:
    """The description in the viewer's language. Staff text wins; a machine
    translation is made once and saved for every later viewer."""
    from app.services import rate_limit, video_localization

    rate_limit.check(request, "video_description", limit=120)
    record = _video(request, video_id)
    if record["status"] != "ACTIVE":
        raise HTTPException(status_code=404, detail="Video not found")
    code = (lang or "en").strip().lower()[:5]
    api_key = str(getattr(request.app.state.container.settings, "sarvam_api_key", "") or "").strip()
    text, source = video_localization.describe(_pf(request), record, code, api_key)
    return {"id": video_id, "lang": code, "text": text, "source": source}


@router.get("/api/videos/feed")
def video_feed(request: Request, category: str = "", limit: int = 20) -> dict:
    pf = _pf(request)
    rows = [r for r in pf.resources.repo.list("videos") if r.get("status") == "ACTIVE" and not r.get("archived")
            and (r.get("data") or {}).get("platform") == "askodox"]
    if category.strip():
        rows = [r for r in rows if category.strip().lower() in [c.lower() for c in (r["data"].get("categories") or [])]]
    rows.sort(key=lambda r: r.get("updated_at") or r.get("created_at") or "", reverse=True)
    return {"items": [_public(r) for r in rows[:max(1, min(limit, 50))]],
            "empty_reason": None if rows else "No ASKODOX videos are published yet."}


def _own_video(request: Request, video_id: str, user: str) -> Dict[str, Any]:
    try:
        return _pf(request).resources.get("videos", video_id, owner_ref=user)
    except KeyError:
        raise HTTPException(status_code=404, detail="Video not found") from None


_OWNER_MOVES = {"submit": ({"DRAFT", "REJECTED"}, "PENDING_REVIEW"), "pause": ({"ACTIVE"}, "PAUSED"),
                "resume": ({"PAUSED"}, "PENDING_REVIEW")}


@router.post("/api/videos/mine/{video_id}/{action}")
def my_video_action(video_id: str, action: str, request: Request) -> dict:
    """The owner submits a draft, pauses / resumes (resume goes back to
    review) or removes their video."""
    user = _authenticated_app_user(request)
    record = _own_video(request, video_id, user)
    repo = _pf(request).resources.repo
    if action == "remove":
        gone = repo.update(video_id, actor=f"user:{user}", action="archive", archived=True)
        from app.services.video_files import names_of

        let_files_go(request, names_of(gone.get("data") or {}))  # taken off = its files go too
        return _public(gone)
    if action not in _OWNER_MOVES:
        raise HTTPException(status_code=404, detail="Unknown action")
    allowed, to = _OWNER_MOVES[action]
    if record["status"] not in allowed:
        raise HTTPException(status_code=409, detail=f"Cannot {action} a {record['status'].lower()} video")
    return _public(repo.update(video_id, actor=f"user:{user}", action=action, status=to))


def let_files_go(request: Request, names: Any) -> None:
    """Files nobody needs any more go: at once from the disk, soon from the bucket (video_files.py)."""
    from app.services import media_store, video_files

    db = request.app.state.container.settings.database_path
    with sqlite3.connect(db, timeout=10) as conn:
        video_files.let_go(conn, names)
    media_store.forget_marked(db)


class ReportBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(min_length=3, max_length=500)


def _video(request: Request, video_id: str) -> Dict[str, Any]:
    record = _pf(request).resources.repo.get(video_id)
    if not record or record.get("resource") != "videos" or record.get("archived"):
        raise HTTPException(status_code=404, detail="Video not found")
    return record


@router.post("/api/videos/{video_id}/report")
def report_video(video_id: str, body: ReportBody, request: Request) -> dict:
    user = _authenticated_app_user(request)
    from app.services import pii_mask, rate_limit

    rate_limit.check(request, "video_report", limit=20)
    record = _video(request, video_id)
    with _db(request) as conn:
        conn.execute("INSERT OR IGNORE INTO video_reports VALUES(?,?,?,?,?)",
                     ("vr_" + uuid.uuid4().hex[:12], video_id, user, pii_mask.mask_sensitive(body.reason), _now()))
        count = conn.execute("SELECT COUNT(*) FROM video_reports WHERE video_id=?", (video_id,)).fetchone()[0]
    paused = False
    if count >= REPORTS_TO_PAUSE and record["status"] == "ACTIVE":
        _pf(request).resources.repo.update(video_id, actor="system:reports", action="auto_pause", status="PAUSED")
        paused = True
    return {"reported": True, "reports": count, "paused_for_review": paused}


class MessageBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    text: str = Field(min_length=1, max_length=1000)


def _push_uploader(request: Request, owner: str, message_id: str) -> None:
    """Tell the uploader a viewer question waits (generic text, no question, no viewer details).
    Once per message; a failed push never fails the viewer's request."""
    from app.services import video_ask_flow
    from app.services.push_service import push_service

    try:
        text = video_ask_flow.uploader_push_text()
        push_service(request.app.state.container).notify_async(
            owner, title=text["title"], body=text["body"], route=VIDEO_INBOX_ROUTE,
            event_key=f"video_msg:{message_id}")
    except Exception:  # best effort: the message is already stored; a failure is logged, never raised
        _log.warning("video message push to the uploader failed", exc_info=True)


def _push_sender(request: Request, sender: str, message_id: str) -> None:
    """Tell the viewer the uploader replied (no reply text in the push)."""
    from app.services import video_ask_flow
    from app.services.push_service import push_service

    try:
        text = video_ask_flow.sender_push_text()
        push_service(request.app.state.container).notify_async(
            sender, title=text["title"], body=text["body"], route=VIDEO_INBOX_ROUTE,
            event_key=f"video_reply:{message_id}")
    except Exception:  # best effort: the reply is already stored; a failure is logged, never raised
        _log.warning("video reply push to the viewer failed", exc_info=True)


@router.post("/api/videos/{video_id}/message")
def message_business(video_id: str, body: MessageBody, request: Request) -> dict:
    """Native ASKODOX DM about a video. The business's APPROVED FAQ answers
    when it covers the question; otherwise the owner gets it in
    /api/videos/mine/messages. Contact details stay masked both ways."""
    user = _authenticated_app_user(request)
    from app.api.routes.command_center import feature_enabled
    from app.services import auto_response, pii_mask, rate_limit

    rate_limit.check(request, "video_message", limit=30)
    record = _video(request, video_id)
    if record["status"] != "ACTIVE":
        raise HTTPException(status_code=404, detail="Video not found")
    owner = record.get("owner_ref") or ""
    if not owner:
        raise HTTPException(status_code=409, detail="This video has no ASKODOX business to message")
    if owner == user:
        raise HTTPException(status_code=422, detail="This is your own video")
    text = pii_mask.mask_sensitive(body.text.strip())
    result = {"status": "unknown", "text": None, "source": None}
    if feature_enabled(request.app.state.container, "autoresponse.enabled"):
        rule = auto_response.rule_for(_pf(request).repo.list("auto_response_rules"), owner, trigger="video",
                                      target=video_id, message=text)
        if rule is not None:
            result = auto_response.answer(text, rule)
    answered = result["status"] in ("answered", "out_of_hours") and bool(result["text"])
    status = "AUTO_ANSWERED" if answered else "WAITING_FOR_OWNER"
    mid = "vm_" + uuid.uuid4().hex[:14]
    with _db(request) as conn:
        conn.execute("INSERT INTO video_messages VALUES(?,?,?,?,?,?,?,?,?,?)",
                     (mid, video_id, user, owner, text, result["text"] if answered else None,
                      result["source"] if answered else None, status, _now(), _now()))
    if status == "WAITING_FOR_OWNER":
        _push_uploader(request, owner, mid)
    return {"id": mid, "status": status, "reply": result["text"] if answered else None,
            "reply_label": ("Auto-reply" if result["status"] == "answered" else "Auto-reply (outside business hours)")
            if answered else None,
            "handoff_to_owner": not answered or result["status"] == "out_of_hours"}


@router.get("/api/videos/mine/messages")
def my_video_messages(request: Request) -> dict:
    """Owner inbox + the customer's own sent questions (no phone numbers)."""
    user = _authenticated_app_user(request)
    with _db(request) as conn:
        inbox = [dict(r) for r in conn.execute("SELECT * FROM video_messages WHERE owner=? ORDER BY created_at DESC "
                                               "LIMIT 100", (user,)).fetchall()]
        sent = [dict(r) for r in conn.execute("SELECT * FROM video_messages WHERE sender=? ORDER BY created_at DESC "
                                              "LIMIT 100", (user,)).fetchall()]
    strip = lambda rows: [{k: v for k, v in r.items() if k not in ("sender", "owner")} for r in rows]  # noqa: E731
    return {"inbox": strip(inbox), "sent": strip(sent)}


@router.post("/api/videos/messages/{message_id}/reply")
def reply_video_message(message_id: str, body: MessageBody, request: Request) -> dict:
    user = _authenticated_app_user(request)
    from app.services import pii_mask

    with _db(request) as conn:
        row = conn.execute("SELECT * FROM video_messages WHERE id=?", (message_id,)).fetchone()
        if not row or row["owner"] != user:
            raise HTTPException(status_code=404, detail="Message not found")
        reply = pii_mask.mask_sensitive(body.text.strip())
        conn.execute("UPDATE video_messages SET reply=?, reply_source='owner', status='ANSWERED', updated_at=? "
                     "WHERE id=?", (reply, _now(), message_id))
    _push_sender(request, row["sender"], message_id)
    return {"id": message_id, "status": "ANSWERED", "reply": reply}


class StudyBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    language: str = Field(default="en", max_length=8)


@router.post("/api/videos/native/{video_id}/study")
def study_native_video(video_id: str, body: StudyBody, request: Request) -> dict:
    """Deep Video Study of an ASKODOX-native video from its REAL stored file
    (the same video analysis as a chat upload). Facts come only from what
    the analysis found in the video -- never from the title or caption.
    Owner rule (2026-11-27): only the UPLOADER starts a study, and only once.
    Its cost is reserved from the uploader's AI Credits (feature
    ``video_study``) and kept only when the analysis answers. Everyone else
    reads the stored study for free, or gets ``not_studied`` -- a viewer never
    starts a paid study. One model call per video (cached under ``nv_<id>``);
    ask questions with POST /api/videos/nv_<id>/ask."""
    from app.api.routes.ai_credits import ai_credits
    from app.services import rate_limit
    from app.services.ai_credits import CreditsError
    from app.services.video_study import eligibility, mp4_duration_seconds

    record = _video(request, video_id)
    user = None
    try:
        user = _authenticated_app_user(request)
    except HTTPException:
        pass
    if record["status"] != "ACTIVE" and (user is None or user != record.get("owner_ref")):
        raise HTTPException(status_code=404, detail="Video not found")
    d = record.get("data") or {}
    if d.get("platform") != "askodox":
        raise HTTPException(status_code=409, detail="Only ASKODOX-hosted videos are studied here")
    ref = "nv_" + video_id
    pf = _pf(request)
    cached = pf.video_study.cached(ref)
    if cached:
        return _study_reply(ref, cached, body.language, cached=True)
    if user is None or user != record.get("owner_ref"):
        return {"ref": ref, "status": "not_studied", "cached": False,
                "message": "The uploader has not studied this video yet."}
    with _study_guard(ref):
        cached = pf.video_study.cached(ref)  # a second tap waited for the first study: read it, charge nothing
        if cached:
            return _study_reply(ref, cached, body.language, cached=True)
        name = str(d.get("url") or "").rsplit("/", 1)[-1]
        from app.services import media_store

        path = os.path.join(_folder(request), name)
        if not _NAME.fullmatch(name) or not media_store.ensure_local(
                request.app.state.container.settings.database_path, path):
            return {"ref": ref, "status": "unavailable", "message": "The video file is not available."}
        with open(path, "rb") as handle:
            data = handle.read()
        duration = mp4_duration_seconds(data)
        gate = eligibility(duration, body.language)
        if not gate["eligible"]:
            return {"ref": ref, "status": "not_eligible", **gate}
        container = request.app.state.container
        service = getattr(container, "universal_image_service", None)
        if service is None or not hasattr(service, "analyze_video"):
            return {"ref": ref, "status": "unavailable", "message": "Video analysis is not available right now."}
        rate_limit.check(request, "native_video_study", limit=6)
        credits = ai_credits(container)
        attempt = f"study:{video_id}:{uuid.uuid4().hex}"  # one reservation per attempt; a failed one is given back
        try:
            credits.reserve(user, "video_study", attempt)
        except CreditsError as error:
            if error.code != "insufficient":
                raise
            return {"ref": ref, "status": "credits_low", "cached": False,
                    "message": "Not enough AI Credits to study this video. Add credits, then try again."}
        try:
            analysis = service.analyze_video(video_bytes=data, mime_type="video/webm" if name.endswith(".webm")
                                             else "video/mp4", caption=None)
        except Exception:
            analysis = None
        if not analysis:
            credits.release(user, attempt)
            return {"ref": ref, "status": "unavailable", "message": "The video could not be analysed right now."}
        try:
            study = pf.video_study.study_from_upload(ref, analysis, duration, body.language)
        except Exception:
            credits.release(user, attempt)
            raise
    return _study_reply(ref, study, body.language, cached=False)


_STUDY_LOCKS_GUARD = threading.Lock()
_STUDY_LOCKS: Dict[str, threading.Lock] = {}


@contextmanager
def _study_guard(ref: str):
    """One study at a time per video: a parallel tap waits and then reads the stored study,
    so the uploader can never be charged twice for the same video."""
    from app.services.shared_memory import one_at_a_time

    with _STUDY_LOCKS_GUARD:
        lock = _STUDY_LOCKS.setdefault(ref, threading.Lock())
    with lock, one_at_a_time("study-" + hashlib.sha256(ref.encode()).hexdigest()[:2]):  # also across processes
        yield


def _study_reply(ref: str, study: Dict[str, Any], language: str, *, cached: bool) -> dict:
    from app.services.video_study import suggested_questions

    out = {"ref": ref, "status": study.get("status"), "cached": cached, "summary": study.get("summary") or "",
           "facts_count": len(study.get("facts") or [])}
    if cached or study.get("status") == "ready":
        out["suggested_questions"] = suggested_questions(study, language)
    return out


@router.get("/admin/cc/videos/reports")
def video_reports(request: Request) -> dict:
    from app.api.routes.command_center import _require

    _require(request, "content:view")
    with _db(request) as conn:
        rows = conn.execute("SELECT video_id, COUNT(*) AS reports, MAX(created_at) AS last_at, "
                            "GROUP_CONCAT(reason, ' | ') AS reasons FROM video_reports GROUP BY video_id "
                            "ORDER BY last_at DESC LIMIT 200").fetchall()
    return {"items": [dict(r) for r in rows]}


def _may_preview(request: Request, url_name: str) -> bool:
    pf = _pf(request)
    owners = []
    for r in pf.resources.repo.list("videos"):
        d = r.get("data") or {}
        if str(d.get("url") or "").endswith("/" + url_name) or str(d.get("thumbnail_url") or "").endswith(
                "/" + url_name):
            if r.get("status") == "ACTIVE" and not r.get("archived"):
                return True
            owners.append(r.get("owner_ref"))
    try:
        if _authenticated_app_user(request) in owners:
            return True
    except HTTPException:
        pass
    try:
        from app.api.routes.command_center import _require

        _require(request, "content:view")
        return True
    except HTTPException:
        return False


@router.get("/media/videos/{name}")
def video_media(name: str, request: Request) -> Response:
    if not _NAME.fullmatch(name):
        raise HTTPException(status_code=404, detail="Not found")
    from app.services import media_store

    path = os.path.join(_folder(request), name)
    db = request.app.state.container.settings.database_path
    if not media_store.exists(db, path) or not _may_preview(request, name):
        raise HTTPException(status_code=404, detail="Not found")
    media = {"mp4": "video/mp4", "webm": "video/webm", "jpg": "image/jpeg", "png": "image/png"}[name.rsplit(".", 1)[1]]
    answer = media_store.response(db, path, media_type=media, headers={"Cache-Control": "public, max-age=3600",
                                                                       "X-Content-Type-Options": "nosniff"})
    if answer is None:
        raise HTTPException(status_code=404, detail="Not found")
    return answer
