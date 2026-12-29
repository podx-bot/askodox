"""Change at the door (change_money.py): the customer's own order, the delivery person's own job, the shop, the tracking link."""
from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Depends, Request
from starlette.datastructures import FormData
from pydantic import BaseModel, Field

from app.api.read_first import whole_form
from app.api.routes.pos import _call, _store, _user
from app.services.change_money import ChangeMoney
from app.services.shop_changes import bump

router = APIRouter(tags=["Change at the door"])


def engine(request: Request) -> ChangeMoney:
    from app.services.push_service import push_service

    container: Any = request.app.state.container

    def push(user_id: str, title: str, body: str, route: str, key: str) -> None:
        try:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=key)
        except Exception:
            pass

    return ChangeMoney(_store(request), push)


class NoteIn(BaseModel):
    note_paise: int


class AnswerIn(BaseModel):
    answer: str = Field(pattern="^(yes|change|no)$")
    seen_given_paise: int
    seen_back_paise: int
    given_paise: int = 0


class HasIn(BaseModel):
    has: str = Field(pattern="^(yes|shop|no)$")


class DoorIn(BaseModel):
    given_paise: int
    no_change: bool = False


def _shop_of(request: Request, order_id: str) -> str:
    with _store(request)._connect() as conn:
        row = conn.execute("SELECT business_id FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
    return row["business_id"] if row else ""


@router.post("/api/pos/order-desk/mine/{order_id}/cash-note")
def cash_note(order_id: str, body: NoteIn, request: Request) -> dict:
    user = _user(request, "change-note", 30)
    out = _call(engine(request).note, order_id, body.note_paise, user)
    bump(_shop_of(request, order_id))
    return {"change": out}


@router.post("/api/pos/order-desk/mine/{order_id}/change")
def my_answer(order_id: str, body: AnswerIn, request: Request) -> dict:
    user = _user(request, "change-answer", 30)
    out = _call(engine(request).customer_answer, order_id, body.answer, body.seen_given_paise, body.seen_back_paise,
                body.given_paise, user)
    bump(_shop_of(request, order_id))
    return {"change": out}


@router.post("/api/me/delivery-jobs/{job_id}/change")
def rider_has(job_id: str, body: HasIn, request: Request) -> dict:
    return {"change": _call(engine(request).rider_has, _user(request, "change-has", 30), job_id, body.has)}


@router.post("/api/me/delivery-jobs/{job_id}/door")
def at_door(job_id: str, body: DoorIn, request: Request) -> dict:
    return {"change": _call(engine(request).at_door, _user(request, "change-door", 30), job_id, body.given_paise, body.no_change)}


@router.post("/api/pos/businesses/{business_id}/desk/orders/{order_id}/change-paid")
def shop_gave(business_id: str, order_id: str, request: Request) -> dict:
    out = _call(engine(request).shop_gave, business_id, _user(request), order_id)
    bump(business_id)
    return {"change": out}


@router.post("/t/{token}/cash", include_in_schema=False)
def link_answer(token: str, request: Request, form: FormData = Depends(whole_form)):
    """The same answers without the app (plain forms on the tracking page)."""
    from fastapi.responses import RedirectResponse
    from app.services import rate_limit
    from app.services.pos_store import PosError

    rate_limit.check(request, "track-cash", limit=20)

    def number(key: str) -> int:
        try:
            return int(str(form.get(key) or "0"))
        except ValueError:
            return 0

    def save() -> str:
        work = engine(request)
        order_id, act = work.order_by_link(token), str(form.get("act") or "")
        if not order_id:
            return ""
        try:
            if act == "note":
                work.note(order_id, number("value"))
            else:
                work.customer_answer(order_id, act, number("given"), number("back"), number("value"))
        except PosError as exc:
            return "?cash=1" if exc.code in ("changed", "change_low") else ""
        bump(_shop_of(request, order_id))
        return ""

    return RedirectResponse(f"/t/{token}{save()}", status_code=303)
