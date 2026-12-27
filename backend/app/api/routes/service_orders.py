"""Marketplace wave 2 (owner 2026-12-11): service orders from the app (pickup -> work -> drop, on the job card), the
customer's own measurements, size charts, compare, old-item exchange. Identity from the bearer token only; shop routes
need the shop role (``PosStore._require``); customer routes act only on the caller's own rows. No money moves here."""
from __future__ import annotations

import base64
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _store, _user
from app.api.routes.pos_work import _notify
from app.services.service_orders import ServiceOrders
from app.services.shop_extras import ShopExtras

router = APIRouter(prefix="/api/pos", tags=["POS service orders and shop extras"])

_PHOTO = 9_000_000  # base64 of a 6 MB photo
_FILE = 12_000_000  # base64 of an 8 MB file


def _image_service(request: Request) -> Any:
    return getattr(request.app.state.container, "universal_image_service", None)


def _orders(request: Request) -> ServiceOrders:
    return ServiceOrders(_store(request), notify=_notify(request), image_service=_image_service(request))


def _extras(request: Request) -> ShopExtras:
    return ShopExtras(_store(request), notify=_notify(request), image_service=_image_service(request))


def _photo_out(pair) -> Dict[str, Any]:
    data, mime = pair
    return {"image_base64": base64.b64encode(data).decode("ascii"), "mime": mime}


class ServiceAskIn(BaseModel):
    kind: str = Field(max_length=30)
    item: str = Field(max_length=80)
    details: str = Field(default="", max_length=600)
    pickup: bool = False
    pickup_addr: str = Field(default="", max_length=200)
    pickup_lat: Optional[float] = None
    pickup_lng: Optional[float] = None
    pickup_when: str = Field(default="", max_length=20)
    photos: List[str] = Field(default_factory=list, max_length=4)
    file: str = Field(default="", max_length=_FILE)
    file_name: str = Field(default="", max_length=80)
    measurement_id: str = Field(default="", max_length=40)
    client_txn_id: str = Field(default="", max_length=64)


class AnswerIn(BaseModel):
    answer: str = Field(pattern="^(yes|no|stop|cancel)$")


class QuoteIn(BaseModel):
    estimate_paise: int = Field(gt=0)
    note: str = Field(default="", max_length=160)
    warranty_days: int = Field(default=0, ge=0, le=730)
    ready_by: str = Field(default="", max_length=10)
    pickup_when: str = Field(default="", max_length=20)


class PhotoIn(BaseModel):
    stage: str = Field(pattern="^(before|after)$")
    photo: str = Field(max_length=_PHOTO)


class CountIn(BaseModel):
    count: int = Field(ge=1, le=500)


class MeasurementIn(BaseModel):
    id: str = Field(default="", max_length=40)
    label: str = Field(max_length=40)
    unit: str = Field(default="in", pattern="^(in|cm)$")
    values: Dict[str, float] = Field(default_factory=dict)
    note: str = Field(default="", max_length=120)


class ChartRowIn(BaseModel):
    size: str = Field(max_length=10)
    values: Dict[str, float] = Field(default_factory=dict)


class ChartIn(BaseModel):
    id: str = Field(default="", max_length=40)
    name: str = Field(max_length=40)
    unit: str = Field(default="in", pattern="^(in|cm)$")
    measures: List[str] = Field(default_factory=list, max_length=8)
    rows: List[ChartRowIn] = Field(default_factory=list, max_length=20)
    product_ids: List[str] = Field(default_factory=list, max_length=200)


class CompareIn(BaseModel):
    product_ids: List[str] = Field(min_length=2, max_length=3)


class ExchangeAskIn(BaseModel):
    model: str = Field(max_length=60)
    answers: Dict[str, str] = Field(default_factory=dict)
    photos: List[str] = Field(default_factory=list, max_length=4)
    client_txn_id: str = Field(default="", max_length=64)


class ExchangePriceIn(BaseModel):
    model: str = Field(max_length=60)
    base_paise: int = Field(gt=0)


class CutsIn(BaseModel):
    cuts: Dict[str, Dict[str, int]] = Field(default_factory=dict)


class OfferIn(BaseModel):
    offer_paise: int = Field(gt=0)
    note: str = Field(default="", max_length=120)


def _photos_ok(photos: List[str]) -> List[str]:
    from app.services.pos_store import PosError

    if any(len(p) > _PHOTO for p in photos):
        raise PosError(400, "photo", "Send a photo (JPEG / PNG / WebP, up to 6 MB).")
    return photos


# ---- service orders: the customer
@router.get("/service-kinds")
def service_kinds(request: Request) -> Dict[str, Any]:
    from app.services.service_orders import KINDS

    _user(request, "service-kinds", 120)
    return {"kinds": [{"key": k, "en": en, "te": te} for k, (en, te) in KINDS.items()]}


@router.post("/shops/{business_id}/service-requests")
def ask_service(business_id: str, body: ServiceAskIn, request: Request) -> Dict[str, Any]:
    user = _user(request, "service-ask", 20)
    data = body.model_dump()
    _call(_photos_ok, data["photos"])
    return _call(_orders(request).ask, user, business_id, data)


@router.get("/me/service-orders")
def my_service_orders(request: Request) -> Dict[str, Any]:
    return {"orders": _call(_orders(request).mine, _user(request, "service-me", 120))}


@router.post("/me/service-orders/{job_id}/answer")
def answer_service(job_id: str, body: AnswerIn, request: Request) -> Dict[str, Any]:
    orders = _orders(request)
    user = _user(request, "service-me", 30)
    if body.answer == "cancel":
        return _call(orders.cancel_mine, user, job_id)
    return _call(orders.answer, user, job_id, body.answer)


@router.get("/me/service-photos/{photo_id}")
def my_service_photo(photo_id: str, request: Request) -> Dict[str, Any]:
    return _photo_out(_call(_orders(request).photo, photo_id, user=_user(request, "service-me", 120)))


# ---- service orders: the shop
@router.get("/businesses/{business_id}/jobs/{job_id}")
def shop_job(business_id: str, job_id: str, request: Request) -> Dict[str, Any]:
    return _call(_orders(request).shop_job, business_id, _user(request, "jobs", 240), job_id)


@router.post("/businesses/{business_id}/jobs/{job_id}/quote")
def quote_job(business_id: str, job_id: str, body: QuoteIn, request: Request) -> Dict[str, Any]:
    return _call(_orders(request).quote, business_id, _user(request, "jobs", 120), job_id, body.model_dump())


@router.post("/businesses/{business_id}/jobs/{job_id}/photos")
def job_photo(business_id: str, job_id: str, body: PhotoIn, request: Request) -> Dict[str, Any]:
    return _call(_orders(request).add_photo, business_id, _user(request, "jobs", 60), job_id, body.stage, body.photo)


@router.post("/businesses/{business_id}/jobs/{job_id}/count")
def job_count(business_id: str, job_id: str, body: CountIn, request: Request) -> Dict[str, Any]:
    return _call(_orders(request).set_count, business_id, _user(request, "jobs", 120), job_id, body.count)


@router.get("/businesses/{business_id}/service-photos/{photo_id}")
def shop_service_photo(business_id: str, photo_id: str, request: Request) -> Dict[str, Any]:
    return _photo_out(_call(_orders(request).photo, photo_id, user=_user(request, "jobs", 240),
                            business_id=business_id))


# ---- measurements (the customer's own)
@router.get("/me/measurements")
def my_measurements(request: Request) -> Dict[str, Any]:
    return {"measurements": _call(_orders(request).measurements, _user(request, "measure", 120))}


@router.post("/me/measurements")
def save_measurement(body: MeasurementIn, request: Request) -> Dict[str, Any]:
    return _call(_orders(request).save_measurement, _user(request, "measure", 30), body.model_dump())


@router.delete("/me/measurements/{mid}")
def delete_measurement(mid: str, request: Request) -> Dict[str, Any]:
    return _call(_orders(request).delete_measurement, _user(request, "measure", 30), mid)


# ---- size charts
@router.get("/businesses/{business_id}/size-charts")
def size_charts(business_id: str, request: Request) -> Dict[str, Any]:
    return {"charts": _call(_extras(request).charts, business_id, _user(request, "size-charts", 120))}


@router.post("/businesses/{business_id}/size-charts")
def save_size_chart(business_id: str, body: ChartIn, request: Request) -> Dict[str, Any]:
    return _call(_extras(request).save_chart, business_id, _user(request, "size-charts", 30), body.model_dump())


@router.delete("/businesses/{business_id}/size-charts/{chart_id}")
def delete_size_chart(business_id: str, chart_id: str, request: Request) -> Dict[str, Any]:
    return _call(_extras(request).delete_chart, business_id, _user(request, "size-charts", 30), chart_id)


@router.get("/shops/{business_id}/products/{product_id}/size")
def buyer_size(business_id: str, product_id: str, request: Request, measurement_id: str = "") -> Dict[str, Any]:
    user = _user(request, "size-buyer", 120)
    return _call(_extras(request).chart_for_buyer, business_id, product_id, user, measurement_id)


# ---- compare
@router.post("/shops/{business_id}/compare")
def compare(business_id: str, body: CompareIn, request: Request) -> Dict[str, Any]:
    _user(request, "compare", 120)
    return _call(_extras(request).compare, business_id, body.product_ids)


# ---- old-item exchange
@router.get("/exchange-questions")
def exchange_questions(request: Request) -> Dict[str, Any]:
    _user(request, "exchange", 120)
    return {"questions": ShopExtras.questions()}


@router.post("/shops/{business_id}/exchange")
def exchange_ask(business_id: str, body: ExchangeAskIn, request: Request) -> Dict[str, Any]:
    user = _user(request, "exchange-ask", 10)
    data = body.model_dump()
    _call(_photos_ok, data["photos"])
    return _call(_extras(request).exchange_ask, user, business_id, data)


@router.get("/me/exchange")
def my_exchange(request: Request) -> Dict[str, Any]:
    return {"exchanges": _call(_extras(request).exchange_mine, _user(request, "exchange", 120))}


@router.post("/me/exchange/{rid}/answer")
def exchange_answer(rid: str, body: AnswerIn, request: Request) -> Dict[str, Any]:
    return _call(_extras(request).exchange_answer, _user(request, "exchange", 30), rid, body.answer)


@router.get("/businesses/{business_id}/exchange")
def shop_exchange(business_id: str, request: Request) -> Dict[str, Any]:
    extras = _extras(request)
    user = _user(request, "exchange-shop", 240)
    return {"asks": _call(extras.exchange_for_shop, business_id, user),
            **_call(extras.exchange_table, business_id, user)}


@router.post("/businesses/{business_id}/exchange/prices")
def save_exchange_price(business_id: str, body: ExchangePriceIn, request: Request) -> Dict[str, Any]:
    return _call(_extras(request).save_exchange_price, business_id, _user(request, "exchange-shop", 60),
                 body.model_dump())


@router.delete("/businesses/{business_id}/exchange/prices/{price_id}")
def delete_exchange_price(business_id: str, price_id: str, request: Request) -> Dict[str, Any]:
    return _call(_extras(request).delete_exchange_price, business_id, _user(request, "exchange-shop", 60), price_id)


@router.post("/businesses/{business_id}/exchange/cuts")
def save_exchange_cuts(business_id: str, body: CutsIn, request: Request) -> Dict[str, Any]:
    return _call(_extras(request).save_cuts, business_id, _user(request, "exchange-shop", 30), body.cuts)


@router.post("/businesses/{business_id}/exchange/{rid}/offer")
def exchange_offer(business_id: str, rid: str, body: OfferIn, request: Request) -> Dict[str, Any]:
    return _call(_extras(request).exchange_offer, business_id, _user(request, "exchange-shop", 60), rid,
                 body.model_dump())
