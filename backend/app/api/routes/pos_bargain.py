"""Price talk with the shop (owner 2026-12-05): the buyer offers, the owner's own rule answers by itself, otherwise
the owner says yes / no / his price. See ``app/services/pos_bargain.py``."""
from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _store, _user
from app.services.pos_bargain import PosBargain

router = APIRouter(tags=["POS price talk"])


def _bargain(request: Request) -> PosBargain:
    from app.services.push_service import push_service

    container: Any = request.app.state.container

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        try:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
        except Exception:
            pass

    return PosBargain(_store(request), notify=notify)


class OfferIn(BaseModel):
    product_id: str = Field(min_length=1, max_length=64)
    qty: float = Field(default=1, gt=0, le=1000)
    price_paise: int = Field(gt=0, le=100_000_000)


class CounterAnswerIn(BaseModel):
    yes: bool


class DecideIn(BaseModel):
    answer: str = Field(max_length=10)
    price_paise: int = Field(default=0, ge=0, le=100_000_000)
    note: str = Field(default="", max_length=120)


class SayIn(BaseModel):
    text: str = Field(min_length=1, max_length=300)


@router.post("/api/pos/order-desk/{business_id}/bargain")
def offer(business_id: str, body: OfferIn, request: Request) -> dict:
    return _call(_bargain(request).offer, _user(request, "bargain", 20), business_id, body.model_dump())


@router.get("/api/pos/order-desk/bargains/mine")
def mine(request: Request, shop: str = "") -> dict:
    return _call(_bargain(request).mine, _user(request, "bargain-read", 240), shop[:64])


@router.post("/api/pos/order-desk/bargains/{bid}/answer")
def answer_counter(bid: str, body: CounterAnswerIn, request: Request) -> dict:
    return _call(_bargain(request).answer_counter, _user(request, "bargain", 60), bid, body.yes)


@router.get("/api/pos/businesses/{business_id}/bargains")
def shop_list(business_id: str, request: Request) -> dict:
    return _call(_bargain(request).shop_list, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/bargains/{bid}/decide")
def owner_decide(business_id: str, bid: str, body: DecideIn, request: Request) -> dict:
    return _call(_bargain(request).owner_decide, business_id, _user(request), bid, body.answer, body.price_paise, body.note)


@router.get("/api/pos/businesses/{business_id}/bargain-rules")
def get_rules(business_id: str, request: Request) -> dict:
    return _call(_bargain(request).get_rules, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/bargain-rules/say")
def say_rules(business_id: str, body: SayIn, request: Request) -> dict:
    return _call(_bargain(request).say_rules, business_id, _user(request), body.text)


# ---------------------------------------------------------------------------- buy together (problem 7)
def _groups(request: Request):
    from app.services.pos_group_buy import PosGroupBuy

    return PosGroupBuy(_store(request), notify=_bargain(request).notify)


class GroupStartIn(BaseModel):
    product_id: str = Field(min_length=1, max_length=64)
    qty: float = Field(gt=0, le=1000)


class GroupJoinIn(BaseModel):
    qty: float = Field(gt=0, le=1000)


@router.get("/api/pos/order-desk/{business_id}/group-buy/info")
def group_info(business_id: str, request: Request, product: str = "") -> dict:
    _user(request, "group-buy-read", 240)
    return _call(_groups(request).info, business_id, product[:64])


@router.post("/api/pos/order-desk/{business_id}/group-buy")
def group_start(business_id: str, body: GroupStartIn, request: Request) -> dict:
    return _call(_groups(request).start, _user(request, "group-buy", 10), business_id, body.product_id, body.qty)


@router.get("/api/pos/group-buys/mine")
def group_mine(request: Request) -> dict:
    return _call(_groups(request).mine, _user(request, "group-buy-read", 240))


@router.get("/api/pos/group-buys/{code}")
def group_view(code: str, request: Request) -> dict:
    return _call(_groups(request).view, _user(request, "group-buy-read", 240), code)


@router.post("/api/pos/group-buys/{code}/join")
def group_join(code: str, body: GroupJoinIn, request: Request) -> dict:
    return _call(_groups(request).join, _user(request, "group-buy", 30), code, body.qty)


@router.post("/api/pos/group-buys/{code}/leave")
def group_leave(code: str, request: Request) -> dict:
    return _call(_groups(request).leave, _user(request, "group-buy", 30), code)
