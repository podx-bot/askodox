"""Marketplace wave 2B (owner 2026-12-11): prescription photo -> nearby pharmacies, person-to-person posts (used
items, rent / sale property, vehicles) and the shops directory. Identity from the bearer token only; pharmacy routes
need the shop role (``PosStore._require``); a person acts only on their own posts / asks. No money moves here."""
from __future__ import annotations

import base64
from typing import Any, Dict, List

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _store, _user
from app.api.routes.pos_work import _notify
from app.services.classifieds import Classifieds
from app.services.rx_orders import RxOrders
from app.services.shop_directory import ShopDirectory

router = APIRouter(prefix="/api", tags=["Prescriptions, people's posts and shops directory"])
admin_router = APIRouter(prefix="/admin/cc/posts", tags=["command-center"])

_PHOTO = 9_000_000  # base64 of a 6 MB photo


def _image_service(request: Request) -> Any:
    return getattr(request.app.state.container, "universal_image_service", None)


def _rx(request: Request) -> RxOrders:
    from app.api.routes.pos_frontdesk import _desk

    def place(user: str, code: str, payload: Dict[str, Any]) -> Dict[str, Any]:
        return _desk(request).place(user, code, payload)

    return RxOrders(_store(request), place=place, notify=_notify(request), image_service=_image_service(request))


def _posts(request: Request) -> Classifieds:
    return Classifieds(_store(request), notify=_notify(request), image_service=_image_service(request))


def _photo_out(pair) -> Dict[str, Any]:
    data, mime = pair
    return {"image_base64": base64.b64encode(data).decode("ascii"), "mime": mime}


def _photos_ok(photos: List[str]) -> List[str]:
    from app.services.pos_store import PosError

    if any(len(p) > _PHOTO for p in photos):
        raise PosError(400, "photo", "Send a photo (JPEG / PNG / WebP, up to 6 MB).")
    return photos


# ------------------------------------------------------------------ shops directory
@router.get("/pos/directory/kinds")
def directory_kinds(request: Request) -> Dict[str, Any]:
    _user(request, "directory", 120)
    return {"kinds": ShopDirectory.kinds()}


@router.get("/pos/directory")
def directory(request: Request, kind: str = "", lat: float = 0.0, lng: float = 0.0, km: float = 10.0, q: str = "",
              open_now: bool = False, offset: int = 0) -> Dict[str, Any]:
    _user(request, "directory", 120)
    return _call(ShopDirectory(_store(request)).find, kind=kind[:60], lat=lat, lng=lng, km=km, q=q[:60],
                 open_now=open_now, offset=max(0, min(offset, 2000)))


# ------------------------------------------------------------------ prescriptions: the buyer
class RxAskIn(BaseModel):
    photos: List[str] = Field(default_factory=list, max_length=3)
    lat: float = 0.0
    lng: float = 0.0
    area: str = Field(default="", max_length=600)  # the map's words are long; kept: 80 letters
    note: str = Field(default="", max_length=200)
    business_ids: List[str] = Field(default_factory=list, max_length=3)
    client_txn_id: str = Field(default="", max_length=64)


class RxAnswerIn(BaseModel):
    business_id: str = Field(default="", max_length=40)
    answer: str = Field(pattern="^(yes|no|stop|cancel)$")
    kind: str = Field(default="takeaway", pattern="^(takeaway|delivery)$")
    address: str = Field(default="", max_length=240)
    phone: str = Field(default="", max_length=20)
    lat: float | None = None  # never 0.0: that was a pin in the sea on every order from this page
    lng: float | None = None


@router.get("/pos/rx/pharmacies")
def rx_pharmacies(request: Request, lat: float = 0.0, lng: float = 0.0) -> Dict[str, Any]:
    _user(request, "rx", 60)
    return {"pharmacies": _call(_rx(request).pharmacies, lat, lng)}


@router.post("/pos/me/rx")
def rx_ask(body: RxAskIn, request: Request) -> Dict[str, Any]:
    user = _user(request, "rx-ask", 10)
    data = body.model_dump()
    _call(_photos_ok, data["photos"])
    return _call(_rx(request).ask, user, data)


@router.get("/pos/me/rx")
def rx_mine(request: Request) -> Dict[str, Any]:
    return {"requests": _call(_rx(request).mine, _user(request, "rx", 120))}


@router.post("/pos/me/rx/{rid}/answer")
def rx_answer(rid: str, body: RxAnswerIn, request: Request) -> Dict[str, Any]:
    user = _user(request, "rx", 30)
    rx = _rx(request)
    if body.answer == "cancel":
        return _call(rx.cancel, user, rid[:40])
    return _call(rx.answer, user, rid[:40], body.business_id, body.answer, body.model_dump())


@router.get("/pos/me/rx-photos/{photo_id}")
def rx_my_photo(photo_id: str, request: Request) -> Dict[str, Any]:
    return _photo_out(_call(_rx(request).photo, photo_id[:40], user=_user(request, "rx", 120)))


# ------------------------------------------------------------------ prescriptions: the pharmacy
class RxLineIn(BaseModel):
    product_id: str = Field(default="", max_length=40)
    name: str = Field(default="", max_length=80)
    qty: int = Field(default=1, ge=1, le=50)
    price_paise: int = Field(default=0, ge=0, le=10_000_000)


class RxReplyIn(BaseModel):
    available: bool = True
    checked: bool = False
    items: List[RxLineIn] = Field(default_factory=list, max_length=30)
    schedule_hx: bool = False
    note: str = Field(default="", max_length=160)


@router.get("/pos/businesses/{business_id}/rx")
def rx_shop(business_id: str, request: Request) -> Dict[str, Any]:
    return _call(_rx(request).shop_list, business_id, _user(request, "rx-shop", 240))


@router.post("/pos/businesses/{business_id}/rx/{rid}/reply")
def rx_reply(business_id: str, rid: str, body: RxReplyIn, request: Request) -> Dict[str, Any]:
    return _call(_rx(request).reply, business_id, _user(request, "rx-shop", 60), rid[:40], body.model_dump())


@router.get("/pos/businesses/{business_id}/rx-photos/{photo_id}")
def rx_shop_photo(business_id: str, photo_id: str, request: Request) -> Dict[str, Any]:
    user = _user(request, "rx-shop", 240)
    return _photo_out(_call(_rx(request).photo, photo_id[:40], business_id=business_id, staff_user=user))


# ------------------------------------------------------------------ people's posts
class PostDraftIn(BaseModel):
    kind: str = Field(pattern="^(item|rent|sale|vehicle)$")
    photos: List[str] = Field(default_factory=list, max_length=6)
    lat: float = 0.0
    lng: float = 0.0
    area: str = Field(default="", max_length=600)  # the map's words are long; kept: 80 letters
    title: str = Field(default="", max_length=60)
    about: str = Field(default="", max_length=600)
    details: Dict[str, str] = Field(default_factory=dict)
    price_paise: int = Field(default=0, ge=0, le=100_000_000_000)
    client_txn_id: str = Field(default="", max_length=64)


class PostEditIn(BaseModel):
    title: str | None = Field(default=None, max_length=60)
    about: str | None = Field(default=None, max_length=600)
    area: str | None = Field(default=None, max_length=600)
    details: Dict[str, str] | None = None
    price_paise: int | None = Field(default=None, ge=0, le=100_000_000_000)
    lat: float | None = None
    lng: float | None = None
    same_place: bool | None = None  # other area words, the same spot on the map


class PostAnswerIn(BaseModel):
    answer: str = Field(pattern="^(yes|no|stop)$")


class PostMarkIn(BaseModel):
    action: str = Field(pattern="^(sold|rented|renew|remove)$")


class MessageIn(BaseModel):
    text: str = Field(min_length=1, max_length=500)
    thread_id: str = Field(default="", max_length=40)


class VisitIn(BaseModel):
    day: str = Field(max_length=10)
    part: str = Field(pattern="^(morning|afternoon|evening)$")


class VisitAnswerIn(BaseModel):
    answer: str = Field(pattern="^(yes|no)$")


class ReportIn(BaseModel):
    reason: str = Field(default="fake", max_length=200)


@router.get("/posts/kinds")
def post_kinds(request: Request) -> Dict[str, Any]:
    _user(request, "posts", 120)
    return {"kinds": Classifieds.kinds()}


@router.get("/posts")
def browse_posts(request: Request, kind: str = "", lat: float = 0.0, lng: float = 0.0, km: float = 10.0,
                 min_paise: int = 0, max_paise: int = 0, q: str = "", offset: int = 0) -> Dict[str, Any]:
    user = _user(request, "posts", 120)
    return _call(_posts(request).browse, user, kind=kind[:10], lat=lat, lng=lng, km=km, min_paise=max(0, min_paise),
                 max_paise=max(0, max_paise), q=q[:60], offset=max(0, min(offset, 2000)))


@router.post("/posts")
def draft_post(body: PostDraftIn, request: Request) -> Dict[str, Any]:
    user = _user(request, "posts-new", 10)
    data = body.model_dump()
    _call(_photos_ok, data["photos"])
    return _call(_posts(request).draft, user, data)


@router.get("/posts/mine")
def my_posts(request: Request) -> Dict[str, Any]:
    return {"posts": _call(_posts(request).mine, _user(request, "posts", 120))}


@router.get("/posts/{pid}")
def one_post(pid: str, request: Request, lat: float = 0.0, lng: float = 0.0) -> Dict[str, Any]:
    return _call(_posts(request).post, _user(request, "posts", 240), pid[:40], lat, lng)


@router.patch("/posts/{pid}")
def edit_post(pid: str, body: PostEditIn, request: Request) -> Dict[str, Any]:
    data = {k: v for k, v in body.model_dump().items() if v is not None}
    return _call(_posts(request).edit, _user(request, "posts", 60), pid[:40], data)


@router.post("/posts/{pid}/answer")
def answer_post(pid: str, body: PostAnswerIn, request: Request) -> Dict[str, Any]:
    return _call(_posts(request).answer, _user(request, "posts", 30), pid[:40], body.answer)


@router.post("/posts/{pid}/mark")
def mark_post(pid: str, body: PostMarkIn, request: Request) -> Dict[str, Any]:
    return _call(_posts(request).mark, _user(request, "posts", 30), pid[:40], body.action)


@router.get("/posts/photos/{photo_id}")
def post_photo(photo_id: str, request: Request) -> Dict[str, Any]:
    return _photo_out(_call(_posts(request).photo, _user(request, "posts", 300), photo_id[:40]))


@router.post("/posts/{pid}/messages")
def post_message(pid: str, body: MessageIn, request: Request) -> Dict[str, Any]:
    return _call(_posts(request).send, _user(request, "posts-talk", 60), pid[:40], body.text, body.thread_id)


@router.get("/posts/{pid}/threads")
def post_threads(pid: str, request: Request) -> Dict[str, Any]:
    return {"threads": _call(_posts(request).threads, _user(request, "posts", 120), pid[:40])}


@router.get("/posts/{pid}/threads/{thread_id}")
def post_thread(pid: str, thread_id: str, request: Request) -> Dict[str, Any]:
    return _call(_posts(request).thread, _user(request, "posts", 240), pid[:40], thread_id[:40])


@router.post("/posts/{pid}/visits")
def ask_visit(pid: str, body: VisitIn, request: Request) -> Dict[str, Any]:
    return _call(_posts(request).ask_visit, _user(request, "posts-visit", 20), pid[:40], body.day, body.part)


@router.post("/posts/{pid}/visits/{visit_id}")
def answer_visit(pid: str, visit_id: str, body: VisitAnswerIn, request: Request) -> Dict[str, Any]:
    return _call(_posts(request).answer_visit, _user(request, "posts", 60), pid[:40], visit_id[:40], body.answer)


@router.post("/posts/{pid}/report")
def report_post(pid: str, body: ReportIn, request: Request) -> Dict[str, Any]:
    return _call(_posts(request).report, _user(request, "posts-report", 20), pid[:40], body.reason)


# ------------------------------------------------------------------ staff: reported posts
class StaffDecideIn(BaseModel):
    action: str = Field(pattern="^(keep|remove)$")


@admin_router.get("/hidden")
def staff_hidden(request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    _require(request, "support:view")
    return {"posts": _posts(request).staff_list()}


@admin_router.get("/photos/{photo_id}")
def staff_photo(photo_id: str, request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    _require(request, "support:view")
    return _photo_out(_call(_posts(request).photo, "", photo_id[:40], staff=True))


@admin_router.post("/{pid}/decide")
def staff_decide(pid: str, body: StaffDecideIn, request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    staff = _require(request, "support:manage")
    actor = f"staff:{staff.get('id') or staff.get('email') or 'staff'}"
    return _call(_posts(request).staff_decide, pid[:40], body.action, actor)
