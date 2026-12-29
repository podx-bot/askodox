"""Shop plan routes (``app/services/shop_plans.py``, owner 2026-12-16).

Members: GET /api/pos/businesses/{id}/shop-plan, POST .../shop-plan/used (a bill / dues entry already made by voice).
Owner: PUT .../shop-plan/go-on, POST .../shop-plan/shops. Buying = POST /api/billing/checkout with business_id.
The answer's ``online`` = the month plan of online orders and the free trial (online_plans.py).
Staff: GET|PUT /admin/cc/shop-plans. ``plan_use`` is the ONE check other routes wrap around a paid AI job."""
from __future__ import annotations

import uuid
from datetime import timedelta
from contextlib import contextmanager
from typing import Any, Dict, Iterator, List, Literal, Optional

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _store, _user
from app.services import online_plans
from app.services import shop_plans as plans
from app.services.online_plans import gst_of
from app.services.pos_store import PosError

router = APIRouter(prefix="/api/pos/businesses/{business_id}/shop-plan", tags=["shop-plans"])
admin_router = APIRouter(prefix="/admin/cc/shop-plans", tags=["command-center"])


def shop_plans(container: Any) -> plans.ShopPlans:
    path = container.settings.database_path
    found = getattr(container, "shop_plans", None)
    if found is None or found.db_path != path:
        from app.api.routes.growth import growth

        found = plans.ShopPlans(path)
        plans.seed_plans(growth(container))
        container.shop_plans = found
    return found


def _credits(container: Any) -> Any:
    from app.api.routes.ai_credits import ai_credits

    return ai_credits(container)


def _member(request: Request, business_id: str, user: str) -> None:
    store = _store(request)
    try:
        with store._connect() as conn:
            store._require(conn, business_id, user, "view")
    except PosError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message}) from None


def _refuse(error: plans.PlanError) -> HTTPException:
    return HTTPException(status_code=error.status, detail=error.detail())


class Use:
    """What the route did with it: ``empty()`` = nothing came out, the use goes back."""

    def __init__(self, source: str) -> None:
        self.source, self.nothing = source, False

    def empty(self) -> None:
        self.nothing = True


@contextmanager
def plan_use(request: Request, business_id: str, user: str, kind: str, *, ref: str = "") -> Iterator[Use]:
    """Members first, then the shop's plan / trial / taste, then the job; a failed or empty job gives the use back."""
    _member(request, business_id, user)
    container: Any = request.app.state.container
    service, credits = shop_plans(container), _credits(container)
    ref = ref or uuid.uuid4().hex
    try:
        use = Use(service.allow(business_id, kind, ref, credits=credits)["source"])
    except plans.PlanError as error:
        raise _refuse(error) from None
    try:
        yield use
    except BaseException:
        use.nothing = True
        raise
    finally:
        if use.nothing and use.source != "off":
            service.give_back(business_id, kind, ref, credits=credits)


def camera_minute(container: Any, business_id: str) -> None:
    """The AI looks through this shop's cameras now: one minute of the plan's camera time, however many pictures and cameras that
    minute has. Over = refused until tomorrow (the phone's own watching and recording go on), and the owner hears it once a day."""
    service = shop_plans(container)
    now = service.clock()
    try:
        service.allow(business_id, "camera", now.strftime("%Y%m%d%H%M"))
    except plans.PlanError as error:
        try:
            from app.services.push_service import push_service

            with service._connect() as conn:
                owner = plans.shop_owner(conn, business_id)
            day = (now + timedelta(hours=5, minutes=30)).date().isoformat()
            push_service(container).notify_async(owner, title="ఈ రోజు కెమెరా AI నిమిషాలు అయిపోయాయి",
                                                 body="ఫోన్ చూడడం, రికార్డ్ చేయడం ఆగవు. AI మళ్ళీ రేపు చూస్తుంది. ఇంకా కావాలంటే పెద్ద ప్లాన్ చూడండి.",
                                                 route=f"/pos/{business_id}/plans", event_key=f"camera_minutes:{business_id}:{day}")
        except Exception:
            pass
        raise _refuse(error) from None


@router.get("")
def my_plan(business_id: str, request: Request) -> Dict[str, Any]:
    from app.api.routes.growth import growth
    from app.services import billing

    user = _user(request, "shop-plan", 60)
    _member(request, business_id, user)
    container: Any = request.app.state.container
    service = shop_plans(container)
    out = service.view(business_id, user)
    tester = billing.store(container).is_tester(user)
    staff = False
    try:
        from app.api.routes.test_runs import who_tests

        staff = bool(who_tests(request, user)[0])
    except Exception:
        pass
    # Until it is switched on, only ASKODOX's own people and billing testers see the page (design section 6).
    settings = service.settings()
    out["show"] = settings["shown"] and (out["on"] or out["online"]["on"] or settings["state"] == "on" or tester or staff)
    info = billing.options(container, user) if out["owner"] and out["show"] else {"items": [], "mode": None}
    pay = {i["plan_code"]: i for i in info["items"] if i["kind"] == "shop_plan"}
    prices = {p["code"]: int(round(float(p["price"]) * 100)) for p in growth(container).plans() if p["code"] in plans.BY_CODE}
    for item in out["plans"] + out["trials"]:
        code = item["code"]
        item["full_price_paise"] = prices.get(code, plans.BY_CODE[code]["price"] * 100)
        item["price_paise"], item["can_buy"], item["why_not"] = item["full_price_paise"], False, (pay.get(code) or {}).get("reason")
        if out["owner"] and out["show"]:
            try:
                quote = service.price_for(business_id, user, code, item["full_price_paise"], mode=info["mode"] or "live")
                item.update({k: v for k, v in quote.items() if k != "snap"})
                item["gst_paise"] = gst_of(quote["price_paise"], quote["snap"]["gst_bp"])  # shown apart, paid together
                item["total_paise"] = item["price_paise"] + item["gst_paise"]
                item["can_buy"] = bool((pay.get(code) or {}).get("payable"))
            except plans.PlanError as error:
                item["why_not"] = error.code
    out["bills"] = []
    if out["owner"]:  # the GST bills of this shop's plans; the link opens for an hour
        base = str(getattr(container.settings, "public_base_url", "") or request.base_url).rstrip("/")
        for pid in service.purchases(business_id):
            purchase = billing.store(container).get(pid)
            paper = billing.gst_paper(container, purchase) if purchase and purchase["user_id"] == user else None
            if paper:
                out["bills"].append({"number": paper["number"], "date": paper["date"], "total_paise": paper["total_paise"], "credit": paper["kind"] == "credit",
                                     "url": f"{base}/billing/invoice/{pid}?t={billing.pay_token(container, pid, ttl=3600)}"})
    return out


class UsedIn(BaseModel):
    kind: Literal["voice", "desk", "selfshop"] = "voice"
    ref: str = Field(min_length=6, max_length=80)


@router.post("/used")
def used(business_id: str, body: UsedIn, request: Request) -> Dict[str, Any]:
    """A bill / dues entry / filled page made by voice: counted after it is saved, never refused."""
    user = _user(request, "shop-plan-used", 240)
    _member(request, business_id, user)
    container: Any = request.app.state.container
    try:
        return shop_plans(container).allow(business_id, body.kind, body.ref, credits=_credits(container), done=True)
    except plans.PlanError as error:
        raise _refuse(error) from None


class GoOnIn(BaseModel):
    on: bool


@router.put("/go-on")
def go_on(business_id: str, body: GoOnIn, request: Request) -> Dict[str, Any]:
    user = _user(request, "shop-plan-set", 30)
    try:
        shop_plans(request.app.state.container).set_go_on(business_id, user, body.on)
    except plans.PlanError as error:
        raise _refuse(error) from None
    return {"on": body.on}


class ShopIn(BaseModel):
    business_id: str = Field(min_length=3, max_length=64)


@router.post("/shops")
def add_shop(business_id: str, body: ShopIn, request: Request) -> Dict[str, Any]:
    user = _user(request, "shop-plan-set", 30)
    service = shop_plans(request.app.state.container)
    try:
        service.add_shop(business_id, user, body.business_id)
    except plans.PlanError as error:
        raise _refuse(error) from None
    return service.view(business_id, user)


class SettingsIn(BaseModel):
    shown: Optional[bool] = None  # False = no word of plans in the app and no limit for anybody
    state: Optional[Literal["off", "test", "on"]] = None
    play_ready: Optional[bool] = None
    soon: Optional[List[str]] = Field(default=None, max_length=20)
    online: Optional[Dict[str, Any]] = None  # online_plans.BOXES + "state" + "gst.food_by_app"


def _staff_view(container: Any) -> Dict[str, Any]:
    service = shop_plans(container)
    return {**service.settings(), **service.counts(), "charging": _credits(container).settings()["charging"],
            "codes": [{"code": c, "kind": p["kind"], "name": p.get("name") or plans.BY_CODE[p["plan"]]["name"] + " trial",
                       "price": p["price"]} for c, p in plans.on_sale().items()],
            "boxes": [{"key": k, "least": lo, "most": hi, "label": words, "unit": unit} for k, (_s, lo, hi, words, unit) in online_plans.BOXES.items()]}


@admin_router.get("")
def staff_view(request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    _require(request, "growth:view")
    return _staff_view(request.app.state.container)


@admin_router.put("")
def staff_save(body: SettingsIn, request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require, command_center

    principal = _require(request, "growth:manage")
    container: Any = request.app.state.container
    service = shop_plans(container)
    before = service.settings()
    try:
        after = service.update_settings(body.model_dump(exclude_none=True), actor=str(principal["id"]),
                                        charging=_credits(container).settings()["charging"])
    except plans.PlanError as error:
        raise _refuse(error) from None
    command_center(container).audit(principal["id"], "shop_plans.settings", "shop_plans", "settings", before=before,
                                    after=after)
    return _staff_view(container)
