"""Shop auto-setup (owner 2026-12-04): the person gives only the shop's name (or a photo of its board); ASKODOX fills
the rest and shows ONE preview; nothing is created until the person says yes. See ``shop_autosetup.py``."""
from __future__ import annotations

import base64
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _store, _user
from app.services import shop_autosetup, shop_ready
from app.services.shop_follows import ShopFollows

router = APIRouter(prefix="/api/pos/auto-setup", tags=["Shop auto-setup"])


class GuessIn(BaseModel):
    name: str = Field(default="", max_length=120)
    place: str = Field(default="", max_length=160)
    words: str = Field(default="", max_length=200)


class BoardIn(BaseModel):
    data: str = ""
    mime: str = "image/jpeg"


class CreateIn(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    subcategory: str = Field(default="", max_length=80)
    category: str = Field(default="", max_length=80)
    state_code: str = Field(default="", max_length=2)
    description: str = Field(default="", max_length=600)
    hours: str = Field(default="", max_length=120)
    place: str = Field(default="", max_length=200)
    lat: str = Field(default="", max_length=12, pattern=r"^(-?\d{1,2}(\.\d{1,8})?)?$")
    lng: str = Field(default="", max_length=12, pattern=r"^(-?\d{1,3}(\.\d{1,8})?)?$")
    not_here: bool = False  # "Is your shop here?" was answered no (owner 2026-12-27)


@router.post("/guess")
def guess(body: GuessIn, request: Request) -> Dict[str, Any]:
    """Name (+ area) -> the whole setup as a preview. Instant, free, nothing stored."""
    _user(request, "auto-setup", 120)
    if not body.name.strip() and not body.words.strip():
        raise HTTPException(status_code=400, detail={"code": "name", "message": "Say the shop's name."})
    return shop_autosetup.guess(body.name, place=body.place, words=body.words)


@router.post("/board")
def board(body: BoardIn, request: Request) -> Dict[str, Any]:
    """A photo of the shop's name board -> the name it shows (one small vision call; the photo is not kept)."""
    _user(request, "auto-setup-board", 20)
    if len(body.data) > 6_000_000:
        raise HTTPException(status_code=413, detail="Photo too large. Use a smaller picture.")
    try:
        data = base64.b64decode(body.data, validate=False)
    except Exception:
        raise HTTPException(status_code=400, detail="Photo could not be read.") from None
    mime = str(body.mime or "image/jpeg").lower()
    if mime not in ("image/jpeg", "image/png", "image/webp") or not data:
        raise HTTPException(status_code=400, detail="Send a JPEG or PNG photo.")
    container: Any = request.app.state.container
    return shop_autosetup.read_board(getattr(container, "universal_image_service", None),
                                   (data, mime))


@router.post("/create")
def create(body: CreateIn, request: Request) -> Dict[str, Any]:
    """The person said yes: the shop + its details are made in one go (they can change any line later)."""
    user = _user(request, "auto-setup-create", 10)
    store = _store(request)
    made = _call(shop_autosetup.create, store, ShopFollows(store.db_path), user, body.model_dump())
    shop_ready.begin_quietly(request.app.state.container, store, made["id"], user)  # its items, rates and details start filling
    return made


class ReadyItemIn(BaseModel):
    key: str = Field(min_length=1, max_length=160)
    price_paise: int = Field(default=0, ge=0)
    about: str = Field(default="", max_length=200)


class ReadyIn(BaseModel):
    items: List[ReadyItemIn] = Field(min_length=1, max_length=400)
    rate_bp: Optional[int] = None


@router.get("/ready/{business_id}")
def ready(business_id: str, request: Request) -> Dict[str, Any]:
    """The shop-ready agent (``shop_ready.py``): every item this kind of shop sells with a rate estimate and its details, and
    what is still empty in the items that are there. Nothing is in the shop before the yes."""
    user, store = _user(request, "shop-ready", 120), _store(request)
    return _call(shop_ready.for_request(request.app.state.container, store).look, business_id, user)


@router.post("/ready/{business_id}")
def ready_yes(business_id: str, body: ReadyIn, request: Request) -> Dict[str, Any]:
    """The owner's one yes: all of it goes into the shop, each rate as he saw or changed it."""
    user, store = _user(request, "shop-ready-yes", 30), _store(request)
    out = _call(shop_ready.for_request(request.app.state.container, store).put, business_id, user, body.model_dump())
    try:
        from app.api.routes.pos import _online_sync

        _online_sync(request, business_id, [i["id"] for i in out["added"] + out["filled"]])
    except Exception as error:  # noqa: BLE001 - the items are in the shop; the buyers' list follows at the next change
        print(f"ASKODOX SHOP READY: online {type(error).__name__}", flush=True)
    return out
