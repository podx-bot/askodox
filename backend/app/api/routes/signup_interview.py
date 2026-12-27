"""Sign-up interview routes (see ``app/services/signup_interview.py``). All signed in; free for the person.

  GET    /api/me/interview ............ where the talk is: turns, the 'filling for you' strip, the review when ready
  POST   /api/me/interview/start ...... {name, language, restart} -> greeting + first question (no model call)
  POST   /api/me/interview/answer ..... {text, place} -> understood + the next question (or the review)
  POST   /api/me/interview/show ....... 'enough, show me' -> the review with what is known
  POST   /api/me/interview/change ..... 'ఇలా కాదు' {text} -> back to the talk (words = the next answer)
  POST   /api/me/interview/remove ..... ✕ {ref} on one review line
  POST   /api/me/interview/state ...... {ref, state_code} the State of a shop the talk did not place
  POST   /api/me/interview/pin ........ {lat, lng, label, ref} 📍 the phone's location = the shop's map pin
  POST   /api/me/interview/confirm .... the one yes: shops + closing times + 'about me' facts, then the fitting features
  POST   /api/me/interview/skip ....... 'later'
  DELETE /api/me/interview ............ forget the interview (the saved shops / facts stay; they have their own delete)
"""
from __future__ import annotations

from typing import Any, Dict

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import rate_limit
from app.services.signup_interview import InterviewError, SignupInterview

router = APIRouter(prefix="/api/me/interview", tags=["signup-interview"])


def service(container: Any) -> SignupInterview:
    found = getattr(container, "signup_interview", None)
    if found is None:
        def write_text(prompt: str) -> str:
            ai = getattr(container, "universal_ai_assistant_service", None)
            if ai is None or not hasattr(ai, "write_text"):
                return ""
            return ai.write_text(prompt, max_tokens=900) or ""

        def lessons() -> Any:  # what one interview teaches the next (Command Center -> Customers)
            from app.api.routes.platform import platform

            return platform(container).resources

        found = SignupInterview(container.settings.database_path, write_text=write_text, lessons=lessons)
        container.signup_interview = found
    return found


def _user(request: Request, bucket: str, limit: int = 120) -> str:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"interview-{bucket}:{user}", limit=limit)
    return user


def _call(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except InterviewError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message}) from None


class StartBody(BaseModel):
    name: str = Field(default="", max_length=60)
    language: str = Field(default="te", max_length=10)
    restart: bool = False


class AnswerBody(BaseModel):
    text: str = Field(default="", max_length=1200)
    place: str = Field(default="", max_length=160)
    seen: int = -1  # how many turns the app showed when the person answered (a double send is answered once)


class RefBody(BaseModel):
    ref: str = Field(min_length=1, max_length=80)


class StateBody(BaseModel):
    ref: str = Field(min_length=1, max_length=80)
    state_code: str = Field(min_length=1, max_length=2)


@router.get("")
def state(request: Request) -> Dict[str, Any]:
    return service(request.app.state.container).state(_user(request, "read"))


@router.post("/start")
def start(body: StartBody, request: Request) -> Dict[str, Any]:
    return service(request.app.state.container).start(_user(request, "start", 20), name=body.name,
                                                      language=body.language, restart=body.restart)


@router.post("/answer")
async def answer(body: AnswerBody, request: Request) -> Dict[str, Any]:
    user = _user(request, "answer", 40)
    return await run_in_threadpool(_call, service(request.app.state.container).answer, user, body.text,
                                   place=body.place, seen=body.seen)


@router.post("/show")
def show(request: Request) -> Dict[str, Any]:
    return _call(service(request.app.state.container).finish_talk, _user(request, "show", 30))


@router.post("/change")
async def change(body: AnswerBody, request: Request) -> Dict[str, Any]:
    user = _user(request, "answer", 40)
    return await run_in_threadpool(_call, service(request.app.state.container).back_to_talk, user, body.text,
                                   place=body.place)


@router.post("/remove")
def remove(body: RefBody, request: Request) -> Dict[str, Any]:
    return _call(service(request.app.state.container).remove, _user(request, "remove", 60), body.ref)


@router.post("/state")
def set_state(body: StateBody, request: Request) -> Dict[str, Any]:
    return _call(service(request.app.state.container).set_state, _user(request, "remove", 60), body.ref,
                 body.state_code)


class PinBody(BaseModel):
    lat: float
    lng: float
    label: str = Field(default="", max_length=160)
    ref: str = Field(default="", max_length=80)
    by: str = Field(default="", max_length=10)


@router.post("/pin")
def pin(body: PinBody, request: Request) -> Dict[str, Any]:
    return _call(service(request.app.state.container).pin, _user(request, "remove", 60), body.lat, body.lng,
                 body.label, body.ref, body.by)


@router.post("/confirm")
def confirm(request: Request) -> Dict[str, Any]:
    from app.api.routes.pos import _store
    from app.services.pos_closing_time import PosClosingTime
    from app.services.shop_follows import ShopFollows

    user = _user(request, "confirm", 10)
    store = _store(request)
    return _call(service(request.app.state.container).confirm, user, store, ShopFollows(store.db_path),
                 PosClosingTime(store))


@router.post("/skip")
def skip(request: Request) -> Dict[str, Any]:
    return service(request.app.state.container).skip(_user(request, "skip", 20))


@router.delete("")
def forget(request: Request) -> Dict[str, Any]:
    return {"deleted": service(request.app.state.container).delete(_user(request, "forget", 20))}
