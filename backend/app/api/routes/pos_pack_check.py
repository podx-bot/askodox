"""Packing photo + the customer's yes / no before the order leaves (owner 2026-12-05). See
``app/services/pos_pack_check.py``."""
from __future__ import annotations

from typing import Any, List

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _store, _user
from app.services.pos_pack_check import PHOTO_MAX, PosPackCheck, read_pack

router = APIRouter(tags=["POS packing photo"])


def pack_check(request: Request) -> PosPackCheck:
    from app.services.push_service import push_service

    container: Any = request.app.state.container

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        try:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
        except Exception:
            pass

    image_service = getattr(container, "universal_image_service", None)
    return PosPackCheck(_store(request), notify=notify, reader=lambda photos, items: read_pack(image_service, photos, items))


class PackIn(BaseModel):
    photos: List[str] = Field(min_length=1, max_length=PHOTO_MAX)


class AnswerIn(BaseModel):
    yes: bool
    note: str = Field(default="", max_length=160)


@router.post("/api/pos/businesses/{business_id}/desk/orders/{order_id}/pack-photo")
def send_pack_photo(business_id: str, order_id: str, body: PackIn, request: Request) -> dict:
    return _call(pack_check(request).send, business_id, _user(request, "pack-photo", 30), order_id, body.photos)


@router.get("/api/pos/businesses/{business_id}/desk/orders/{order_id}/pack")
def shop_pack(business_id: str, order_id: str, request: Request) -> dict:
    return _call(pack_check(request).latest_for_shop, business_id, _user(request), order_id)


@router.get("/api/pos/businesses/{business_id}/desk/orders/{order_id}/pack/photo/{pid}")
def shop_pack_photo(business_id: str, order_id: str, pid: str, request: Request) -> dict:
    return _call(pack_check(request).photo_for_shop, business_id, _user(request), order_id, pid)


@router.get("/api/pos/order-desk/mine/{order_id}/pack")
def my_pack(order_id: str, request: Request) -> dict:
    return _call(pack_check(request).latest_for_customer, _user(request, "pack", 240), order_id)


@router.get("/api/pos/order-desk/mine/{order_id}/pack/photo/{pid}")
def my_pack_photo(order_id: str, pid: str, request: Request) -> dict:
    return _call(pack_check(request).photo_for_customer, _user(request, "pack", 240), order_id, pid)


@router.post("/api/pos/order-desk/mine/{order_id}/pack/answer")
def my_pack_answer(order_id: str, body: AnswerIn, request: Request) -> dict:
    return _call(pack_check(request).answer, _user(request, "pack", 60), order_id, body.yes, body.note)
