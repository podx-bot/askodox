"""Keep the goods, pay less (fair_deal.py): the customer's order, the tracking link, the shop, the delivery person, staff."""
from __future__ import annotations

from typing import Any, Dict, List

from fastapi import APIRouter, Depends, Request
from starlette.datastructures import FormData
from pydantic import BaseModel, Field

from app.api.read_first import whole_form
from app.api.routes.pos import _call, _store, _user
from app.services.fair_deal import FairDeal
from app.services.shop_changes import bump

router = APIRouter(tags=["Fair deal"])
admin_router = APIRouter(prefix="/admin/cc", tags=["command-center"])


def engine_of(container: Any, store: Any = None) -> FairDeal:
    from app.services.pos_returns import read_photos
    from app.services.pos_store import PosStore
    from app.services.push_service import push_service

    def push(user_id: str, title: str, body: str, route: str, key: str) -> None:
        try:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=key)
        except Exception:
            pass

    def reader(photos: list, reason: str, items: list, packing: Any = None) -> Dict[str, str]:
        return read_photos(getattr(container, "universal_image_service", None), photos, reason, items, packing)

    return FairDeal(store or PosStore(container.settings.database_path), push, reader)


def engine(request: Request) -> FairDeal:
    return engine_of(request.app.state.container, _store(request))


class ReportIn(BaseModel):
    kind: str = Field(max_length=20)
    lines: List[int] = Field(default_factory=list, max_length=50)
    note: str = Field(default="", max_length=200)
    photos: List[str] = Field(default_factory=list, max_length=3)


class AnswerIn(BaseModel):
    answer: str = Field(pattern="^(yes|change|no)$")
    seen_paise: int = 0
    amount_paise: int = Field(default=0, ge=0, le=1_00_00_00_000)


class DecideIn(AnswerIn):
    reason: str = Field(default="", max_length=160)


class RuleIn(BaseModel):
    late_pct: int = Field(ge=0, le=100)
    small_pct: int = Field(ge=0, le=100)
    big_pct: int = Field(ge=0, le=100)
    max_paise: int = Field(ge=0, le=1_00_000_00)


class PaidIn(BaseModel):
    how: str = Field(pattern="^(cash|upi)$")
    seen_paise: int


class ClearIn(BaseModel):
    id: str = Field(min_length=5, max_length=40)


def _bump(request: Request, order_id: str) -> None:
    with _store(request)._connect() as conn:
        row = conn.execute("SELECT business_id FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
    if row:
        bump(row["business_id"])


# ---------------------------------------------------------------- the customer
@router.get("/api/pos/order-desk/mine/{order_id}/fair")
def my_fair(order_id: str, request: Request) -> dict:
    return _call(engine(request).view, order_id, _user(request, "fair-view", 300))


@router.post("/api/pos/order-desk/mine/{order_id}/fair")
def report(order_id: str, body: ReportIn, request: Request) -> dict:
    user = _user(request, "fair-report", 10)
    out = _call(engine(request).report, order_id, body.kind, lines=body.lines, note=body.note, photos=body.photos, customer=user)
    _bump(request, order_id)
    return out


@router.post("/api/pos/order-desk/mine/{order_id}/fair/{fair_id}/answer")
def answer(order_id: str, fair_id: str, body: AnswerIn, request: Request) -> dict:
    user = _user(request, "fair-answer", 30)
    out = _call(engine(request).answer, order_id, fair_id, body.answer, body.seen_paise, body.amount_paise, user)
    _bump(request, order_id)
    return out


@router.post("/api/pos/order-desk/mine/{order_id}/fair/{fair_id}/got")
def got(order_id: str, fair_id: str, body: AnswerIn, request: Request) -> dict:
    user = _user(request, "fair-answer", 30)
    out = _call(engine(request).got, order_id, fair_id, body.answer, body.seen_paise, body.amount_paise, user)
    _bump(request, order_id)
    return out


@router.post("/api/me/delivery-jobs/{job_id}/refused")
def refused(job_id: str, request: Request) -> dict:
    return _call(engine(request).refused_at_door, _user(request, "fair-door", 10), job_id)


# ---------------------------------------------------------------- the shop
@router.get("/api/pos/businesses/{business_id}/fair")
def shop_fair(business_id: str, request: Request) -> dict:
    return _call(engine(request).shop_view, business_id, _user(request, "fair-shop", 300))


@router.put("/api/pos/businesses/{business_id}/fair/rule")
def shop_rule(business_id: str, body: RuleIn, request: Request) -> dict:
    return _call(engine(request).set_rule, business_id, _user(request), body.model_dump())


@router.post("/api/pos/businesses/{business_id}/fair/{fair_id}/decide")
def decide(business_id: str, fair_id: str, body: DecideIn, request: Request) -> dict:
    out = _call(engine(request).decide, business_id, _user(request), fair_id, body.answer, body.seen_paise, body.amount_paise, body.reason)
    bump(business_id)
    return out


@router.post("/api/pos/businesses/{business_id}/fair/{fair_id}/paid")
def paid(business_id: str, fair_id: str, body: PaidIn, request: Request) -> dict:
    out = _call(engine(request).shop_paid, business_id, _user(request), fair_id, body.how, body.seen_paise)
    bump(business_id)
    return out


@router.get("/api/pos/businesses/{business_id}/fair/{fair_id}/photo/{photo_id}")
def photo(business_id: str, fair_id: str, photo_id: str, request: Request) -> dict:
    return _call(engine(request).photo, business_id, _user(request, "fair-photo", 300), fair_id, photo_id)


# ---------------------------------------------------------------- no app: plain forms on the tracking page
@router.post("/t/{token}/fair", include_in_schema=False)
def link_fair(token: str, request: Request, form: FormData = Depends(whole_form)):
    from fastapi.responses import RedirectResponse
    from app.services import rate_limit
    from app.services.pos_store import PosError

    rate_limit.check(request, "track-fair", limit=20)

    def number(key: str) -> int:
        try:
            return int(str(form.get(key) or "0"))
        except ValueError:
            return 0

    def save() -> str:
        work = engine(request)
        order_id, act, fid = work.order_by_link(token), str(form.get("act") or ""), str(form.get("id") or "")
        if not order_id:
            return ""
        try:
            if act == "report":
                work.report(order_id, str(form.get("kind") or ""), note=str(form.get("note") or ""))
            elif act.startswith("got-"):
                work.got(order_id, fid, act[4:], number("seen"), number("rupees") * 100)
            else:
                work.answer(order_id, fid, act, number("seen"), number("rupees") * 100)
        except PosError:
            return "?fair=1"
        _bump(request, order_id)
        return ""

    return RedirectResponse(f"/t/{token}{save()}", status_code=303)


# ---------------------------------------------------------------- staff
@admin_router.get("/fair")
def staff_fair(request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    _require(request, "support:view")
    return engine_of(request.app.state.container).staff_view()


@admin_router.post("/fair/clear")
def staff_clear(body: ClearIn, request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    principal = _require(request, "support:edit")
    return _call(engine_of(request.app.state.container).clear_mark, body.id, str(principal.get("id") or principal.get("name") or "staff"))
