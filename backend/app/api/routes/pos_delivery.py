"""Delivery jobs for the shop's own people (owner plan 2026-11-24, step 1) + the person's colour status. Identity from the
bearer token only; shop routes need the shop role; /api/me routes act only on the caller's own offers / jobs."""
from __future__ import annotations

from typing import Any, Dict, List, Optional, Union

from fastapi import APIRouter, Depends, Request
from starlette.datastructures import FormData
from pydantic import BaseModel, Field

from app.api.read_first import whole_form
from app.api.routes.pos import _call, _payment_alerts, _store, _user
from app.api.routes.pos_frontdesk import StaffOrderIn
from app.services.pos_delivery_jobs import PosDeliveryJobs

router = APIRouter(tags=["POS delivery jobs"])


def _jobs(request: Request) -> PosDeliveryJobs:
    from app.services.push_service import push_service

    container: Any = request.app.state.container

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        try:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
        except Exception:
            pass

    from app.api.routes.dispatch import dispatcher, trips

    # Owner 2026-12-01: the shop's own people run on the SAME dispatcher loop + live trip as the network.
    return PosDeliveryJobs(_store(request), notify=notify, maps=getattr(container, "google_maps_service", None),
                           collect=_payment_alerts(request), dispatcher=dispatcher(container), trips=trips(container))


class DraftIn(BaseModel):
    text: str = Field(min_length=1, max_length=400)


class JobIn(BaseModel):
    from_: str = Field(default="", alias="from", max_length=80)
    to: str = Field(max_length=80)
    item: str = Field(default="", max_length=80)
    fee_paise: int = Field(default=0, ge=0)
    collect_paise: int = Field(default=0, ge=0)
    km: Optional[float] = None
    minutes: Optional[int] = None
    # "auto" (the AI dispatcher: one free person at a time, 20 s, then three at once) | "free" (all green people at
    # once) | "all" | one / some person ids
    ask: Union[str, List[str]] = "auto"
    auto_first: bool = False
    note: str = Field(default="", max_length=200)
    # Owner 2026-12-11: the buyer's order this delivery is for -> the buyer's order page shows the live tracking
    desk_order_id: str = Field(default="", max_length=64)
    client_txn_id: str = Field(default="", max_length=64)  # the same tap sent twice asks for one person, not two

    model_config = {"populate_by_name": True}


class GiveIn(BaseModel):
    person: str = Field(min_length=1, max_length=80)


class AnswerIn(BaseModel):
    answer: str = Field(pattern="^(now|10|20|30|no)$")
    reason: str = Field(default="", pattern="^(|too_far|price_low|break|busy)$")


class StepIn(BaseModel):
    step: str = Field(pattern="^(picked|done|cancelled)$")
    money: str = Field(default="", pattern="^(|cash|upi|prepaid)$")
    code: str = Field(default="", max_length=8)  # the customer's 4-digit delivery code
    no_code: str = Field(default="", max_length=80)  # why the code could not be had (the owner is told)


class StatusIn(BaseModel):
    colour: str = Field(pattern="^(free|busy|off)$")


@router.post("/api/pos/businesses/{business_id}/delivery-jobs/draft")
def draft(business_id: str, payload: DraftIn, request: Request) -> dict:
    from app.api.routes.pos import _phraser

    return _call(_jobs(request).draft, business_id, _user(request), payload.text, lambda: _phraser(request, "te")[0])


@router.post("/api/pos/businesses/{business_id}/delivery-jobs")
def create(business_id: str, payload: JobIn, request: Request) -> dict:
    data = payload.model_dump(by_alias=True)
    return _call(_jobs(request).create, business_id, _user(request), data)


@router.get("/api/pos/businesses/{business_id}/delivery-jobs")
def jobs(business_id: str, request: Request, id: str = "") -> dict:
    return _call(_jobs(request).jobs, business_id, _user(request), id[:40])


@router.get("/api/pos/businesses/{business_id}/delivery-jobs/people")
def people(business_id: str, request: Request) -> dict:
    return _call(_jobs(request).people, business_id, _user(request))


@router.get("/api/pos/businesses/{business_id}/delivery-jobs/day")
def day(business_id: str, request: Request, date: str = "") -> dict:
    return _call(_jobs(request).day, business_id, _user(request), date)


@router.post("/api/pos/businesses/{business_id}/delivery-jobs/{job_id}/give")
def give(business_id: str, job_id: str, payload: GiveIn, request: Request) -> dict:
    return _call(_jobs(request).give, business_id, _user(request), job_id, payload.person)


@router.post("/api/pos/businesses/{business_id}/delivery-jobs/{job_id}/shared")
def shared(business_id: str, job_id: str, request: Request) -> dict:
    """The shop sent the customer the tracking text with the code: delivery now needs that code."""
    return _call(_jobs(request).mark_shared, business_id, _user(request), job_id)


class FastOrderIn(StaffOrderIn):
    """One tap at the counter = the whole order (fast_order.py)."""

    pay: str = Field(default="", pattern="^(|cash|upi|card)$")  # paid in full this way; blank = not paid yet
    payments: List[Dict[str, Any]] = Field(default_factory=list, max_length=5)  # or exactly what was taken
    customer_id: Optional[str] = Field(default=None, max_length=60)
    ready_min: Optional[int] = Field(default=None, ge=5, le=120)
    rider: Optional[str] = Field(default=None, max_length=80)  # None / "auto" = ASKODOX asks; a person; "" = nobody now


class RideIn(BaseModel):
    rider: Optional[str] = Field(default=None, max_length=80)


@router.post("/api/pos/businesses/{business_id}/desk/fast-order")
def fast_order(business_id: str, payload: FastOrderIn, request: Request) -> dict:
    from app.api.routes.pos_frontdesk import _desk
    from app.services.fast_order import run

    data = payload.model_dump()
    data.pop("print", None)
    return _call(run, _desk(request), _jobs(request), business_id, _user(request), data)


@router.post("/api/pos/businesses/{business_id}/desk/orders/{order_id}/ride")
def order_ride(business_id: str, order_id: str, payload: RideIn, request: Request) -> dict:
    """The delivery person + tracking link of an order that came from anywhere (app, shop link, counter)."""
    from app.api.routes.pos_frontdesk import _desk
    from app.services.fast_order import ride

    return _call(ride, _desk(request), _jobs(request), business_id, _user(request), order_id, payload.rider)


class SaidPlaceIn(BaseModel):
    text: str = Field(default="", max_length=240)
    phone: str = Field(default="", max_length=20)
    lat: Optional[float] = None  # shown on the map; both or neither
    lng: Optional[float] = None


@router.post("/api/pos/businesses/{business_id}/desk/orders/{order_id}/place")
def order_place(business_id: str, order_id: str, payload: SaidPlaceIn, request: Request) -> dict:
    """The cashier said, typed or showed on the map where the delivery goes, after it was sent."""
    from app.api.routes.pos_frontdesk import _desk
    from app.services.fast_order import say_place

    return _call(say_place, _desk(request), _jobs(request), business_id, _user(request), order_id, payload.text, payload.phone,
                 payload.lat, payload.lng)


@router.get("/api/pos/businesses/{business_id}/desk/deliveries")
def live_deliveries(business_id: str, request: Request) -> dict:
    """The deliveries going on now, for the counter page."""
    return _call(_jobs(request).live, business_id, _user(request))


_WHERE_JS = """(function(){var b=document.getElementById('here');if(!b)return;b.addEventListener('click',function(){
var m=document.getElementById('msg');if(!navigator.geolocation){m.textContent=b.dataset.no;return;}
m.textContent=b.dataset.wait;navigator.geolocation.getCurrentPosition(function(p){
document.getElementById('lat').value=p.coords.latitude;document.getElementById('lng').value=p.coords.longitude;
document.getElementById('place').submit();},function(){m.textContent=b.dataset.no;},
{enableHighAccuracy:true,timeout:15000,maximumAge:0});});})();"""


@router.get("/t/static/where.js", include_in_schema=False)
def where_js():
    from fastapi.responses import Response

    return Response(_WHERE_JS, media_type="text/javascript", headers={"Cache-Control": "public, max-age=3600"})


@router.post("/t/{token}/where", include_in_schema=False)
def track_place(token: str, request: Request, form: FormData = Depends(whole_form)):
    """The customer marks their own place (one tap on the phone's location, or the address in words)."""
    from fastapi.responses import RedirectResponse
    from app.api.routes.pos_frontdesk import _desk
    from app.services import rate_limit
    from app.services.pos_store import PosError
    from app.services.shop_changes import bump

    rate_limit.check(request, "track-place", limit=10)

    def number(key: str) -> Optional[float]:
        try:
            return float(str(form.get(key) or ""))
        except ValueError:
            return None

    def save() -> str:
        jobs = _jobs(request)
        order_id = jobs.order_of(token)
        if not order_id:
            return ""
        try:
            order = _desk(request).set_place(order_id, number("lat"), number("lng"), str(form.get("address") or ""))
        except PosError as exc:
            return "?again=1" if exc.status == 400 else ""
        jobs.place_came(token, order)
        bump(order["business_id"])
        return ""

    return RedirectResponse(f"/t/{token}{save()}", status_code=303)


@router.get("/t/static/map/{version}/{name}", include_in_schema=False)
def map_file(version: str, name: str):
    """The map's own program files (delivery and ride pages). Another version than ours = not found, never an old file."""
    from fastapi import HTTPException
    from fastapi.responses import FileResponse
    from app.services import live_map

    path = live_map.file_path(version, name)
    if not path:
        raise HTTPException(status_code=404, detail="Not found")
    return FileResponse(path, media_type=live_map.FILES[name], headers={"Cache-Control": "public, max-age=31536000, immutable"})


@router.get("/api/town-map", include_in_schema=False)
def town_map():
    """The toy town for the app's own web view (services/live_map.py): a page that knows nobody."""
    from fastapi import HTTPException
    from fastapi.responses import HTMLResponse
    from app.services import live_map

    if not live_map.town_on():
        raise HTTPException(status_code=404, detail="Not found")
    return HTMLResponse(live_map.town_page(), headers={"Content-Security-Policy": live_map.TOWN_CSP, "X-Content-Type-Options": "nosniff",
                                                       "Cache-Control": "no-cache", "X-Robots-Tag": "noindex"})


@router.get("/api/town-map/said/{what}", include_in_schema=False)
def town_map_said(what: str, request: Request):
    """Did it draw, how fast, or why not: one word and a number for our log, so that we know how it does on real phones."""
    from fastapi.responses import Response
    from app.services import live_map, rate_limit

    rate_limit.check(request, "town-said", limit=120)
    if live_map.TOWN_SAYS.fullmatch(what):
        print(f"ASKODOX TOWN MAP: {what}", flush=True)
    return Response(status_code=204, headers={"Cache-Control": "no-store"})


@router.get("/api/town-map/{version}/{name}", include_in_schema=False)
def town_map_file(version: str, name: str, request: Request):
    from fastapi import HTTPException
    from fastapi.responses import Response
    from app.services import live_map

    small = "gzip" in (request.headers.get("accept-encoding") or "")
    body = live_map.town_file(version, name, small)
    if body is None:
        raise HTTPException(status_code=404, detail="Not found")
    return Response(body, media_type="text/javascript", headers={
        "Cache-Control": "public, max-age=31536000, immutable", "Vary": "Accept-Encoding", "X-Content-Type-Options": "nosniff",
        **({"Content-Encoding": "gzip"} if small else {})})


@router.get("/t/{token}/live", include_in_schema=False)
def track_live(token: str, request: Request):
    """Where the parcel is now, for the map of the open page."""
    from fastapi import HTTPException
    from fastapi.responses import JSONResponse
    from app.services import live_map, rate_limit

    rate_limit.check(request, "track-live", limit=600)
    data = _jobs(request).public(token)
    if not data or not live_map.on():
        raise HTTPException(status_code=404, detail="Not found")
    here = data.get("map") or {}
    return JSONResponse(live_map.answer(data, here.get("at"), here.get("minutes")), headers={"Cache-Control": "no-store"})


@router.get("/t/{token}", include_in_schema=False)
def track_page(token: str, request: Request):
    """The customer's tracking page (no sign-in, refreshes by itself; no numbers, no code; the one small script
    only reads the phone's location after the customer's tap)."""
    from fastapi.responses import HTMLResponse
    from app.services import live_map
    from app.services.delivery_track_page import render

    data, copies = _jobs(request).public(token), []
    if data and (data.get("fair") or {}).get("cases"):  # a trouble was told here: its number and copy
        from app.api.routes.fair_deal import engine as fair_engine
        from app.api.routes.order_care import engine as care_engine

        copies = care_engine(request).tickets(fair_engine(request).order_by_link(token) or "-")
    page = render(data, token, again=request.query_params.get("again") == "1",
                  cash_again=request.query_params.get("cash") == "1", fair_again=request.query_params.get("fair") == "1", copies=copies)
    return HTMLResponse(page, status_code=200 if data else 404,
                        headers={"Content-Security-Policy": live_map.CSP,
                                 "Permissions-Policy": "geolocation=(self)",
                                 "Cache-Control": "no-store", "Referrer-Policy": "no-referrer",
                                 "X-Robots-Tag": "noindex"})


@router.get("/api/me/delivery-jobs")
def mine(request: Request, id: str = "") -> dict:
    return _call(_jobs(request).mine, _user(request), id[:40])


@router.post("/api/me/delivery-jobs/{job_id}/answer")
def answer(job_id: str, payload: AnswerIn, request: Request) -> dict:
    return _call(_jobs(request).answer, _user(request), job_id, payload.answer, payload.reason)


@router.post("/api/me/delivery-jobs/{job_id}/step")
def step(job_id: str, payload: StepIn, request: Request) -> dict:
    from app.api.routes.pos_frontdesk import _desk
    from app.services.fast_order import rider_step
    from app.services.shop_changes import bump

    view = _call(_jobs(request).step, _user(request), job_id, payload.step, payload.money, payload.code,
                 payload.no_code)
    rider_step(_desk(request), view, payload.step, payload.money)
    bump(view.get("business_id"))
    return view


@router.post("/api/me/delivery-jobs/{job_id}/collect")
def collect(job_id: str, request: Request) -> dict:
    return _call(_jobs(request).collect_upi, _user(request), job_id)


@router.get("/api/me/work-status")
def my_status(request: Request) -> dict:
    return _call(_jobs(request).my_status, _user(request))


@router.put("/api/me/work-status")
def set_status(payload: StatusIn, request: Request) -> dict:
    return _call(_jobs(request).set_status, _user(request), payload.colour)


# ---- Ride / parcel fare ESTIMATE for the chat (owner 2026-12-01): 3 prices + the minimum, labelled estimate.
class FareIn(BaseModel):
    text: str = Field(min_length=1, max_length=300)
    km: Optional[float] = Field(default=None, ge=0, le=2000)
    te: bool = True
    latitude: Optional[float] = Field(default=None, ge=-90, le=90)  # the pickup point, when the app knows it
    longitude: Optional[float] = Field(default=None, ge=-180, le=180)


def _heat_here(request: Request, text: str, body: "FareIn") -> str:
    """The rush near this pickup right now (same counts as a real request); no point = calm."""
    if body.latitude is None or body.longitude is None:
        return "calm"
    from app.services import fare_estimate as fares_named

    if fares_named.places(text)[0]:
        return "calm"  # another pickup was named: the phone's place says nothing about the rush there
    try:
        from app.api.routes import delivery as delivery_routes
        from app.api.routes.dispatch import _busy, safety
        from app.services import fare_estimate as fares

        container = request.app.state.container
        vehicles = fares.vehicles_named(text)
        kind = fares.VEHICLE_KIND.get(vehicles[0] if vehicles else "auto", "ride_auto")
        pickup = {"latitude": body.latitude, "longitude": body.longitude}
        ready = [p for p in delivery_routes._partners(container)
                 if not delivery_routes.docs_missing(p) and not _busy(container, p["id"])]
        guard = safety(container)
        return fares.heat_level(guard.demand_near(kind, pickup, ""), guard.free_near(ready, pickup))
    except Exception:
        return "calm"


def _near_them(request: Request, start: str, body: "FareIn") -> str:
    """"Bus stand" is the one of THEIR town: when the map finds the start far from where they are, both are looked for near them."""
    maps = getattr(request.app.state.container, "google_maps_service", None)
    if body.latitude is None or body.longitude is None or not getattr(maps, "enabled", False):
        return ""
    from app.services.delivery_jobs import _km

    try:
        hit = maps.geocode(start)
        if hit and hit.get("latitude") is not None and _km(body.latitude, body.longitude, float(hit["latitude"]), float(hit["longitude"])) <= 60:
            return ""
        here = maps.reverse_geocode(body.latitude, body.longitude) or {}
        return str(here.get("city") or here.get("label") or "")
    except Exception:
        return ""


@router.post("/api/mobility/estimate")
def fare_estimate(body: FareIn, request: Request) -> dict:
    from app.services import fare_estimate as fares
    from app.services import paid_guard

    paid_guard.allow(request, "map")
    text = body.text.strip()
    a, b = fares.places(text)
    km = body.km if body.km is not None else fares.km_said(text)
    minutes = None
    if km is None and a and b:
        got = _jobs(request).route(a, b, near=_near_them(request, a, body))
        km, minutes = got.get("km"), got.get("minutes")
    return fares.estimate(text, km, minutes, te=body.te, a=a, b=b, heat=_heat_here(request, text, body))
