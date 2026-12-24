"""Orders of several customers separated and given to one worker. See ``app/services/order_split.py``."""
from __future__ import annotations

from typing import Any, List

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _user
from app.api.routes.pos_frontdesk import _att, _desk
from app.services.order_split import OrderSplit

router = APIRouter(prefix="/api/pos/businesses/{business_id}/order-split", tags=["POS order split"])

LETTERS = {"te": "Telugu letters", "hi": "Hindi (Devanagari) letters", "ta": "Tamil letters", "kn": "Kannada letters",
           "ml": "Malayalam letters", "mr": "Marathi (Devanagari) letters", "bn": "Bengali letters", "gu": "Gujarati letters",
           "pa": "Punjabi (Gurmukhi) letters", "or": "Odia letters", "en": "English letters"}


def _split(request: Request) -> OrderSplit:
    from app.services.push_service import push_service

    desk = _desk(request)

    def reaches(user: str) -> bool:
        try:
            return bool(push_service(request.app.state.container).tokens(user))
        except Exception:
            return False

    return OrderSplit(_att(request), reaches=reaches,
                      ring=lambda user, title, body, route, key: desk._push([user], title, body, route, key, speak=True))


class ReadIn(BaseModel):
    text: str = Field(min_length=1, max_length=4000)
    before: List[str] = Field(default_factory=list, max_length=3)
    current: List[dict] = Field(default_factory=list, max_length=20)
    lang: str = Field(default="te", max_length=8)


class SendIn(BaseModel):
    txn: str = Field(min_length=8, max_length=64)
    orders: List[dict] = Field(min_length=1, max_length=20)
    ref: str = Field(min_length=1, max_length=20)
    again: bool = False


@router.post("/read")
def read_orders(business_id: str, body: ReadIn, request: Request) -> dict:
    user = _user(request, "order-split", 60)
    service: Any = getattr(request.app.state.container, "universal_ai_assistant_service", None)
    write = service.write_text if service is not None and getattr(service, "any_model", False) else None
    return _call(_split(request).read, business_id, user, body.text, write_text=write, before=body.before,
                 current=body.current, letters=LETTERS.get(body.lang.lower()[:2], ""))


@router.post("/send")
def send_orders(business_id: str, body: SendIn, request: Request) -> dict:
    return _call(_split(request).send, business_id, _user(request, "order-split-send", 60), body.txn, body.orders, body.ref,
                 body.again)


@router.get("/today")
def today(business_id: str, request: Request) -> dict:
    return _call(_split(request).today, business_id, _user(request, "order-split-today", 600))


@router.post("/{order_id}/cancel")
def cancel(business_id: str, order_id: str, request: Request) -> dict:
    return _call(_split(request).cancel, business_id, _user(request, "order-split-send", 60), order_id)


@router.post("/{order_id}/billed")
def billed(business_id: str, order_id: str, request: Request) -> dict:
    return _call(_split(request).billed, business_id, _user(request, "order-split-send", 60), order_id)
