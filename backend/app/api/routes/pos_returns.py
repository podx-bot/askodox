"""Returns at any hour (owner 2026-12-05): customer asks from a bill, shop rules decide, pickup by the shop's own
people, refund recorded as the shop's credit note. See ``app/services/pos_returns.py``."""
from __future__ import annotations

from typing import Any, List

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _store, _user
from app.services.pos_returns import PosReturns

router = APIRouter(tags=["POS returns"])


def _returns(request: Request) -> PosReturns:
    from app.api.routes.pos_delivery import _jobs
    from app.services.push_service import push_service

    container: Any = request.app.state.container

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        try:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
        except Exception:
            pass

    try:
        jobs = _jobs(request)
    except Exception:
        jobs = None
    return PosReturns(_store(request), notify=notify, deliveries=jobs)


class LineIn(BaseModel):
    line_no: int = Field(ge=1)
    qty_milli: int = Field(default=0, ge=0)


class ReturnIn(BaseModel):
    invoice_id: str = Field(min_length=1, max_length=64)
    lines: List[LineIn] = Field(default_factory=list, max_length=50)
    reason: str = Field(max_length=20)
    note: str = Field(default="", max_length=200)
    when: str = Field(default="now", max_length=20)
    address: str = Field(default="", max_length=200)
    bring_self: bool = False


class DecideIn(BaseModel):
    yes: bool
    reason: str = Field(default="", max_length=160)


class ReceivedIn(BaseModel):
    method: str = Field(max_length=20)
    restock: bool = True


class SayIn(BaseModel):
    text: str = Field(min_length=1, max_length=300)


# ---------------------------------------------------------------------------- customer
@router.get("/api/me/returns")
def my_returns(request: Request) -> dict:
    return _call(_returns(request).mine, _user(request, "returns", 240))


@router.get("/api/me/returns/options/{invoice_id}")
def return_options(invoice_id: str, request: Request) -> dict:
    return _call(_returns(request).options, _user(request, "returns", 240), invoice_id)


@router.post("/api/me/returns")
def ask_return(body: ReturnIn, request: Request) -> dict:
    return _call(_returns(request).ask, _user(request, "returns-ask", 30), body.model_dump())


@router.post("/api/me/returns/{rid}/cancel")
def cancel_return(rid: str, request: Request) -> dict:
    return _call(_returns(request).cancel, _user(request, "returns", 240), rid)


# ---------------------------------------------------------------------------- shop
@router.get("/api/pos/businesses/{business_id}/returns")
def shop_returns(business_id: str, request: Request) -> dict:
    return _call(_returns(request).shop_list, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/returns/{rid}/decide")
def shop_decide(business_id: str, rid: str, body: DecideIn, request: Request) -> dict:
    return _call(_returns(request).decide_owner, business_id, _user(request), rid, body.yes, body.reason)


@router.post("/api/pos/businesses/{business_id}/returns/{rid}/pickup")
def shop_pickup(business_id: str, rid: str, request: Request) -> dict:
    return _call(_returns(request).pickup, business_id, _user(request), rid)


@router.post("/api/pos/businesses/{business_id}/returns/{rid}/received")
def shop_received(business_id: str, rid: str, body: ReceivedIn, request: Request) -> dict:
    return _call(_returns(request).received, business_id, _user(request), rid, body.method, body.restock)


@router.get("/api/pos/businesses/{business_id}/return-rules")
def get_rules(business_id: str, request: Request) -> dict:
    return _call(_returns(request).get_rules, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/return-rules/say")
def say_rules(business_id: str, body: SayIn, request: Request) -> dict:
    return _call(_returns(request).say_rules, business_id, _user(request), body.text)
