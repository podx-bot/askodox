"""Camera Study routes (owner 2026-11-30). Owner side needs the shop's OWNER (bearer token); a spare phone uses only
the study's 6-digit code; ASKODOX staff use the Staff Workspace session. A recording is deleted right after reading."""
from __future__ import annotations

import os
import tempfile
from typing import Any, Dict

import base64

from fastapi import APIRouter, File, Form, HTTPException, Request, UploadFile
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _store, _user
from app.services import rate_limit
from app.services.camera_study import MAX_BYTES, CameraStudy

router = APIRouter(tags=["Camera study"])


def _service(request: Request) -> CameraStudy:
    container: Any = request.app.state.container
    existing = getattr(container, "camera_study", None)
    if existing is None:
        from app.services.push_service import push_service

        def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
            try:
                push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
            except Exception:
                pass

        existing = CameraStudy(container.settings.database_path, _store(request), notify=notify)
        try:
            container.camera_study = existing
        except Exception:
            pass
    return existing


def _images(request: Request) -> Any:
    return getattr(request.app.state.container, "universal_image_service", None)


def _writer(request: Request):
    service = getattr(request.app.state.container, "universal_ai_assistant_service", None)
    if service is None or not hasattr(service, "write_text"):
        raise HTTPException(status_code=503, detail={"code": "writer_off", "message": "Not available now."})
    return lambda prompt: service.write_text(prompt, max_tokens=2500)


async def _save_upload(file: UploadFile) -> str:
    fd, path = tempfile.mkstemp(suffix=".mp4")
    size = 0
    with os.fdopen(fd, "wb") as out:
        while True:
            chunk = await file.read(1024 * 1024)
            if not chunk:
                break
            size += len(chunk)
            if size > MAX_BYTES:
                out.close()
                os.remove(path)
                raise HTTPException(status_code=413, detail={"code": "too_big", "message": "Send a shorter recording."})
            out.write(chunk)
    return path


class DecideIn(BaseModel):
    yes: bool


class ApplyIn(BaseModel):
    answers: Dict[str, str] = Field(default_factory=dict)


class ProposeIn(BaseModel):
    language: str = Field(default="te", max_length=5)


# --------------------------------------------------------------- the owner --
@router.get("/api/pos/businesses/{business_id}/camera-study")
def list_studies(business_id: str, request: Request) -> dict:
    return _call(_service(request).for_shop, business_id, _user(request, "camstudy", 120))


@router.post("/api/pos/businesses/{business_id}/camera-study")
def start_study(business_id: str, request: Request) -> dict:
    return _call(_service(request).owner_start, business_id, _user(request, "camstudy", 20))


@router.post("/api/pos/businesses/{business_id}/camera-study/{study_id}/decide")
def decide(business_id: str, study_id: str, body: DecideIn, request: Request) -> dict:
    return _call(_service(request).owner_decide, business_id, _user(request, "camstudy", 30), study_id, body.yes)


@router.post("/api/pos/businesses/{business_id}/camera-study/{study_id}/clip")
async def owner_clip(business_id: str, study_id: str, request: Request, file: UploadFile = File(...)) -> dict:
    user = _user(request, "camstudy", 30)
    service = _service(request)
    rows = _call(service.for_shop, business_id, user)["studies"]
    if not any(s["id"] == study_id for s in rows):
        raise HTTPException(status_code=404, detail={"code": "not_found", "message": "No such study."})
    path = await _save_upload(file)
    return await run_in_threadpool(_call, service.add_clip, study_id, path, _images(request))


class ClipIn(BaseModel):
    data: str = Field(max_length=60 * 1024 * 1024)  # base64 of the recording (the app's way of sending files)


@router.post("/api/pos/businesses/{business_id}/camera-study/{study_id}/clip64")
def owner_clip64(business_id: str, study_id: str, body: ClipIn, request: Request) -> dict:
    user = _user(request, "camstudy", 30)
    service = _service(request)
    if not any(s["id"] == study_id for s in _call(service.for_shop, business_id, user)["studies"]):
        raise HTTPException(status_code=404, detail={"code": "not_found", "message": "No such study."})
    try:
        raw = base64.b64decode(body.data, validate=False)
    except Exception:
        raise HTTPException(status_code=400, detail={"code": "bad_file", "message": "Could not read this file."})
    fd, path = tempfile.mkstemp(suffix=".mp4")
    with os.fdopen(fd, "wb") as out:
        out.write(raw)
    del raw
    return _call(service.add_clip, study_id, path, _images(request))


@router.post("/api/pos/businesses/{business_id}/camera-study/{study_id}/propose")
def owner_propose(business_id: str, study_id: str, body: ProposeIn, request: Request) -> dict:
    user = _user(request, "camstudy", 10)
    service = _service(request)
    if not any(s["id"] == study_id for s in _call(service.for_shop, business_id, user)["studies"]):
        raise HTTPException(status_code=404, detail={"code": "not_found", "message": "No such study."})
    return {"proposal": _call(service.propose, study_id, _writer(request), body.language)}


@router.post("/api/pos/businesses/{business_id}/camera-study/{study_id}/apply")
def apply(business_id: str, study_id: str, body: ApplyIn, request: Request) -> dict:
    return _call(_service(request).owner_apply, business_id, _user(request, "camstudy", 20), study_id, body.answers)


# ------------------------------------------------------------- spare phone --
@router.post("/api/camera-study/clip")
async def code_clip(request: Request, code: str = Form(..., max_length=8), file: UploadFile = File(...)) -> dict:
    rate_limit.check(request, "camstudy_code", limit=20)
    service = _service(request)
    study_id = _call(service.by_code, code)
    path = await _save_upload(file)
    out = await run_in_threadpool(_call, service.add_clip, study_id, path, _images(request))
    out.pop("note", None)  # the spare phone sees only that it was taken
    return out


STUDY_PAGE = """<!doctype html><html lang="te"><head><meta charset="utf-8"><meta name="viewport"
content="width=device-width,initial-scale=1"><title>ASKODOX Camera Study</title><style>body{font-family:sans-serif;
background:#FFF6E8;color:#2B1A0B;max-width:480px;margin:auto;padding:20px}input,button{font-size:18px;width:100%;
padding:14px;margin:8px 0;border-radius:14px;border:1px solid #EBD9BF;box-sizing:border-box}button{background:#FF8A3D;
border:0;font-weight:700}#s{min-height:2em}</style></head><body><h2>ASKODOX Camera Study</h2>
<p>షాప్ యజమాని ఇచ్చిన 6 అంకెల కోడ్ వేయండి, తర్వాత పని జరుగుతున్నప్పుడు 1-3 నిమిషాల వీడియో తీయండి.
వీడియో చదివిన వెంటనే తొలగిస్తాం; ఎవరి ముఖమూ గుర్తించం.<br>Enter the owner's 6-digit code, then record 1-3 minutes
of work. The video is deleted right after reading; no faces are recognised.</p>
<input id="c" inputmode="numeric" maxlength="6" placeholder="కోడ్ / Code">
<input id="f" type="file" accept="video/*" capture="environment">
<button id="b">పంపు / Send</button><p id="s"></p>
<script>document.getElementById('b').onclick=async()=>{const s=document.getElementById('s'),f=document.getElementById('f')
.files[0];if(!f){s.textContent='వీడియో ఎంచుకోండి / Choose a video';return}s.textContent='పంపుతున్నాం... / Sending...';
const d=new FormData();d.append('code',document.getElementById('c').value.trim());d.append('file',f);
try{const r=await fetch('/api/camera-study/clip',{method:'POST',body:d});const j=await r.json();
s.textContent=r.ok?('అందింది ✓ ('+j.clips+') / Received ✓'):((j.detail&&j.detail.message)||'Try again')}catch(e){
s.textContent='మళ్ళీ ప్రయత్నించండి / Try again'}}</script></body></html>"""


@router.get("/study", response_class=HTMLResponse)
def study_page() -> HTMLResponse:
    """A spare phone needs no app and no sign-in: this page + the study's code."""
    return HTMLResponse(STUDY_PAGE, headers={"Content-Security-Policy": "default-src 'self'; script-src 'unsafe-inline';"
                                             " style-src 'unsafe-inline'"})


# ------------------------------------------------------------- ASKODOX staff --
class StaffAskIn(BaseModel):
    business_id: str = Field(max_length=60)


def _staff(request: Request) -> dict:
    from app.api.routes.staff_workspace import _can, _workspace

    principal = _workspace(request)
    if not (_can(principal, "tasks:view") or _can(principal, "support:view")):
        raise HTTPException(status_code=403, detail={"code": "forbidden", "message": "Not allowed."})
    return principal


@router.post("/admin/cc/workspace/camera-study")
def staff_ask(body: StaffAskIn, request: Request) -> dict:
    principal = _staff(request)
    return _call(_service(request).staff_ask, body.business_id.strip(), str(principal.get("id")))


@router.get("/admin/cc/workspace/camera-study/{study_id}")
def staff_view(study_id: str, request: Request) -> dict:
    _staff(request)
    return _call(_service(request).for_staff, study_id)


@router.post("/admin/cc/workspace/camera-study/{study_id}/clip")
async def staff_clip(study_id: str, request: Request, file: UploadFile = File(...)) -> dict:
    _staff(request)
    path = await _save_upload(file)
    return await run_in_threadpool(_call, _service(request).add_clip, study_id, path, _images(request))


@router.post("/admin/cc/workspace/camera-study/{study_id}/propose")
def staff_propose(study_id: str, body: ProposeIn, request: Request) -> dict:
    _staff(request)
    return {"proposal": _call(_service(request).propose, study_id, _writer(request), body.language)}
