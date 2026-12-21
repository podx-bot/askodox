"""A person's own pet in AI videos (docs/designs/own-pet-videos). Signed in.

GET    /api/buddy/pet                     -> {can_make, pet, actions}
POST   /api/buddy/pet                     {photos: [base64 x 1-5]} -> the same + the photo chosen
PUT    /api/buddy/pet/memory              {memory}  a pet that is gone: no hospital / vaccine
DELETE /api/buddy/pet                     the pet, its photo and its videos go
POST   /api/buddy/pet/videos              {action} -> {id}  (one AI Credits use; given back when nothing came out)
GET    /api/buddy/pet/videos/{video_id}   -> {video_b64}
"""
from __future__ import annotations

import base64
import binascii
from typing import Any, List

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.ai_credits import ai_credits
from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import pet_videos, rate_limit
from app.services.ai_credits import CREDITS_PER_RUPEE, CreditsError
from app.services.pet_videos import PetError, PetVideos
from app.services.push_service import push_service

router = APIRouter(tags=["Own pet videos"])


class PhotosIn(BaseModel):
    photos: List[str] = Field(min_length=1, max_length=pet_videos.MAX_PHOTOS)


class MemoryIn(BaseModel):
    memory: bool


class MakeIn(BaseModel):
    action: str = Field(min_length=2, max_length=20)


def _store(container: Any) -> PetVideos:
    service = getattr(container, "pet_videos", None)
    if service is None or service.db_path != container.settings.database_path:
        service = PetVideos(container.settings.database_path)
        container.pet_videos = service
    return service


def _err(status: int, code: str) -> HTTPException:
    """The app turns the code into plain words (own_pet.dart ``askodoxOwnPetWords``)."""
    return HTTPException(status_code=status, detail={"code": code, "message": code})


def _fail(error: PetError) -> HTTPException:
    return _err(error.status, error.code)


def _can_make(request: Request, user: str) -> bool:
    staff = False
    try:
        from app.api.routes.test_runs import who_tests

        row, tester = who_tests(request, user)
        staff = bool(row) or bool(tester)
    except Exception:
        staff = False
    return pet_videos.may_make(staff=staff, charging=bool(ai_credits(request.app.state.container).settings()["charging"]))


def _give_back_stale(container: Any) -> None:
    credits = ai_credits(container)
    for row in _store(container).stale():
        credits.release(row["user_id"], f"pet:{row['id']}")


def _view(request: Request, user: str) -> dict:
    container = request.app.state.container
    _give_back_stale(container)
    store = _store(container)
    pet = store.pet(user)
    made = store.videos(user) if pet else {}
    actions = []
    for row in pet_videos.actions_for(pet["grp"], store.gone(pet)) if pet else []:
        video = made.get(row["id"])
        actions.append({"id": row["id"], "emoji": row["emoji"], "te": row["te"], "en": row["en"], "hi": row["hi"],
                        "state": video["state"] if video else "", "video": video["id"] if video and video["state"] == "ready" else ""})
    return {"can_make": _can_make(request, user), "actions": actions,
            "credits": ai_credits(container).price(pet_videos.FEATURE) * CREDITS_PER_RUPEE // 100,
            "pet": {"photo_b64": base64.b64encode(pet["photo"]).decode(), "memory": None if pet["memory"] is None else bool(pet["memory"]),
                    "group": pet["grp"]} if pet else None}


@router.get("/api/buddy/pet")
def my_pet(request: Request) -> dict:
    return _view(request, _authenticated_app_user(request))


@router.post("/api/buddy/pet")
def new_pet(request: Request, body: PhotosIn) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check_key(user, "pet-photo", limit=6, window_seconds=600)
    if not _can_make(request, user):
        raise _err(403, "NOT_OPEN")
    photos: List[bytes] = []
    for text in body.photos:
        if len(text) > pet_videos.MAX_PHOTO_BYTES * 4 // 3 + 8:
            raise _err(413, "TOO_MANY")
        try:
            photos.append(base64.b64decode(text, validate=True))
        except (binascii.Error, ValueError) as error:
            raise _err(415, "NOT_A_PHOTO") from error
    container = request.app.state.container
    if any(v["state"] == "making" for v in _store(container).videos(user).values()):
        raise _err(409, "ONE_AT_A_TIME")
    reader = getattr(container, "universal_image_service", None)
    if reader is None or not getattr(reader, "anthropic_api_key", ""):
        raise _err(503, "BUSY")
    try:
        pet = pet_videos.pick_photo(photos, reader._analyze_claude_many)
    except PetError as error:
        raise _fail(error)
    _store(container).save_pet(user, pet)
    return _view(request, user)


@router.put("/api/buddy/pet/memory")
def pet_memory(request: Request, body: MemoryIn) -> dict:
    user = _authenticated_app_user(request)
    if not _store(request.app.state.container).set_memory(user, body.memory):
        raise _err(409, "NO_PET_YET")
    return _view(request, user)


@router.delete("/api/buddy/pet")
def forget_pet(request: Request) -> dict:
    user = _authenticated_app_user(request)
    store = _store(request.app.state.container)
    if any(v["state"] == "making" for v in store.videos(user).values()):
        raise _err(409, "ONE_AT_A_TIME")  # its credits are taken: it must land first
    store.delete(user)
    return _view(request, user)


def _make(container: Any, user: str, video_id: str, pet: dict, action: str) -> None:
    store = _store(container)
    code = "ENGINE_DOWN"
    try:
        clip = pet_videos.for_phone(pet_videos.gemini_video(
            pet["photo"], pet_videos.prompt_for(action, pet["animal"], pet["look"], bool(pet["memory"]))))
        done = store.finish(video_id, clip=clip)
        print(f"ASKODOX PET VIDEO made action={action} bytes={len(clip)}", flush=True)
        if done:
            try:
                push_service(container).notify(user, title="🐾 వీడియో రెడీ", body="మీ పెట్ వీడియో తయారైంది. నొక్కి చూడండి.",
                                               route="/me/buddy?start=pet", event_key=f"pet_video:{video_id}")
            except Exception as error:  # the video is there either way
                print(f"ASKODOX PET VIDEO push {type(error).__name__}", flush=True)
        return
    except PetError as error:
        code = error.code
    except Exception as error:  # never leave a row 'making' or the credits taken
        print(f"ASKODOX PET VIDEO failed {type(error).__name__}", flush=True)
    if store.finish(video_id, code=code):
        ai_credits(container).release(user, f"pet:{video_id}")


@router.post("/api/buddy/pet/videos")
def make_video(request: Request, body: MakeIn) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check_key(user, "pet-video", limit=10, window_seconds=600)
    container = request.app.state.container
    if not _can_make(request, user):
        raise _err(403, "NOT_OPEN")
    _give_back_stale(container)
    store = _store(container)
    try:
        video_id = store.start(user, body.action)
    except PetError as error:
        raise _fail(error)
    try:
        ai_credits(container).reserve(user, pet_videos.FEATURE, f"pet:{video_id}")
    except CreditsError as error:
        store.finish(video_id, code="AI_CREDITS_LOW")
        if error.code == "insufficient":
            raise _err(402, "AI_CREDITS_LOW") from None
        raise
    except Exception:
        store.finish(video_id, code="ENGINE_DOWN")
        raise
    pet = store.pet(user)
    pet_videos.make_soon(lambda: _make(container, user, video_id, pet, body.action))
    return {"id": video_id, "state": "making"}


@router.get("/api/buddy/pet/videos/{video_id}")
def pet_video(request: Request, video_id: str) -> dict:
    clip = _store(request.app.state.container).clip(_authenticated_app_user(request), video_id)
    if clip is None:
        raise _err(404, "GONE")
    return {"video_b64": base64.b64encode(clip).decode()}
