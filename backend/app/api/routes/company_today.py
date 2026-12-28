"""Command Center, first page: ASKODOX today (services/company_today.py).

GET /admin/cc/today?day=YYYY-MM-DD (finance:view; shop names need users:view; no day = today in India).
PUT /admin/cc/today {bills {month, rupees {service: number}}, prices {plan: rupees}, online {box: number, "state"}, settings {key: number}}: each part has
its own permission (finance / growth / growth / config :manage), the company agents' switch is the owner's. Everything is audited.
"""
from __future__ import annotations

from datetime import date, datetime, timezone
from typing import Any, Dict, Optional

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.services import company_today, governance, platform_settings
from app.services import shop_plans as plans
from app.services.own_bills import own_bills

router = APIRouter(prefix="/admin/cc/today", tags=["command-center"])


class BillsIn(BaseModel):
    month: str = Field(pattern=r"^20\d\d-(0[1-9]|1[0-2])$")
    rupees: Dict[str, Optional[float]] = Field(max_length=20)


class SaveIn(BaseModel):
    bills: Optional[BillsIn] = None
    prices: Dict[str, float] = Field(default_factory=dict, max_length=20)
    online: Dict[str, Any] = Field(default_factory=dict, max_length=40)
    settings: Dict[str, float] = Field(default_factory=dict, max_length=20)


def _page(request: Request, principal: Dict[str, Any], day: str) -> Dict[str, Any]:
    from app.api.routes.command_center import _can
    from app.api.routes.growth import growth
    from app.api.routes.platform import platform
    from app.api.routes.shop_plans import shop_plans
    from app.api.routes.usage_report import _team

    container = request.app.state.container
    platform(container)  # the platform settings are read through it
    shop_plans(container)
    try:
        day = date.fromisoformat(day).isoformat() if day else ""
    except ValueError:
        raise HTTPException(status_code=422, detail="day: YYYY-MM-DD") from None
    out = company_today.today(container.settings.database_path, day=day, names=_can(principal, "users:view"), team=_team(container)[0], plan_of=growth(container).plan)
    bills = own_bills(container).month(out["month"])  # what came to our bills mailbox: read, never counted again here
    out["own_bills"] = {"count": bills["count"], "inr_paise": bills["inr_paise"] if bills["count"] else None}
    may = {part: _can(principal, perm) for part, perm in (("bills", "finance:manage"), ("prices", "growth:manage"), ("settings", "config:manage"))}
    return {**out, "can": {**may, "agents": governance.is_super(principal)}}


@router.get("")
def show(request: Request, day: str = "") -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    return _page(request, _require(request, "finance:view"), day)


@router.put("")
def save(body: SaveIn, request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require, command_center
    from app.api.routes.growth import _live_pricing, growth
    from app.api.routes.platform import platform
    from app.api.routes.shop_plans import _credits, shop_plans

    container = request.app.state.container
    principal = _require(request, "finance:view")
    # Every permission and every value is looked at before anything is saved.
    if body.bills:
        _require(request, "finance:manage")
    if body.prices or body.online:
        _require(request, "growth:manage")
    if body.settings:
        _require(request, "config:manage")
    new_prices = []
    for code, rupees in body.prices.items():
        spec, plan = plans.BY_CODE.get(code), growth(container).plan(code)
        if not spec or not spec["price"] or plan is None or not 1 <= rupees <= 1_000_000:
            raise HTTPException(status_code=422, detail=f"{code[:40]}: ₹1 నుంచి ₹10,00,000 మధ్య ధర ఇవ్వండి.")
        if plan["active"] and not _live_pricing(container):
            raise HTTPException(status_code=409, detail="LIVE_PRICING_OFF")
        new_prices.append((code, plan, rupees))
    for key, value in body.settings.items():
        low, high, _ = platform_settings.SETTING_BOUNDS.get(key, (1, 0, 0))
        if key not in company_today.OTHER_SETTINGS or not low <= value <= high:
            raise HTTPException(status_code=422, detail=f"{key[:40]}: {low:g} నుంచి {high:g} మధ్య ఉండాలి.")
        if key.startswith("company.") and not governance.is_super(principal):
            raise HTTPException(status_code=403, detail="ఇది ఓనర్ మాత్రమే మార్చగలరు.")
    who, audit = str(principal["id"]), command_center(container).audit
    try:
        if body.online:
            service = shop_plans(container)
            before = service.settings()["online"]
            after = service.update_settings({"online": body.online}, actor=who, charging=_credits(container).settings()["charging"])["online"]
            audit(principal["id"], "company_today.online", "shop_plans", "online", before=before, after=after)
        if body.bills:
            company_today.save_bills(container.settings.database_path, body.bills.month, body.bills.rupees, who, datetime.now(timezone.utc))
            audit(principal["id"], "company_today.bills", "company_month_bills", body.bills.month, after=body.bills.rupees)
    except plans.PlanError as error:
        raise HTTPException(status_code=error.status, detail=error.message_te) from None
    except ValueError:
        raise HTTPException(status_code=422, detail="నెల బిల్లుల్లో ఒక అంకె సరిగ్గా లేదు.") from None
    for code, plan, rupees in new_prices:
        keep = {k: plan[k] for k in ("name", "audience", "period_days", "trial_days", "credits", "entitlements", "active")}
        growth(container).upsert_plan(code, price=rupees, **keep)
        audit(principal["id"], "company_today.price", "growth_plans", code, before={"price": plan["price"]}, after={"price": rupees})
    store = platform(container).resources
    for key, value in body.settings.items():
        rows = [x for x in store.list("platform_settings") if x["data"].get("key") == key]
        for row in rows:
            store.update("platform_settings", row["id"], {"value": value}, actor=who)
            if row["status"] != "ACTIVE":
                store.action("platform_settings", row["id"], "enable", actor=who)
        if not rows:
            store.create("platform_settings", {"key": key, "value": value, "reason": "ASKODOX today page"}, actor=who)
        audit(principal["id"], "company_today.setting", "platform_settings", key, after={"value": value})
    platform_settings.invalidate()
    return _page(request, principal, "")
