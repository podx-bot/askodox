"""Care for an order that went wrong (services/order_care.py; staff + testers until setting care.everybody = 1).

  GET  /api/me/order-care                       my open troubles
  GET  /api/me/order-care/orders/{order_id}     one order's troubles and what may be told
  POST /api/me/order-care/orders/{order_id}     {kind, words, products, photos, person} -> the case
  POST /api/me/order-care/{case_id}             {answer: yes | change | no, amount_paise, words}
  POST /api/me/order-care/talk                  {talk_id?, order_id, text, language, enter?} -> the same, by talk
  GET|POST /api/pos/businesses/{id}/care[/{case_id}]   the shop's yes / change / no
  GET|POST /admin/cc/care[/{case_id}]           an ASKODOX person: what waits, one case (audited), the outcome
  POST /s/{slug}/o/{token}/care                 a customer of the shop's link, plain form
  GET  /t/care/{token}[/copy.pdf]               the copy of a complaint as it was recorded (care_ticket.py), read only"""
from __future__ import annotations

import logging
from types import SimpleNamespace
from typing import Any, Dict, List

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import HTMLResponse, RedirectResponse, Response
from starlette.datastructures import FormData
from pydantic import BaseModel, Field

from app.api.read_first import whole_form
from app.api.routes.pos import _call, _user
from app.services import ai_usage_meter, order_care_talk, platform_settings, rate_limit
from app.services import shopkeeper_talk as st
from app.services.aloud import spoken
from app.services.order_care import OrderCare
from app.services.pos_store import PosError

logger = logging.getLogger(__name__)
router = APIRouter(tags=["Order care"])
admin_router = APIRouter(prefix="/admin/cc", tags=["command-center"])
TASK_KEY = "order_care:"


def engine_of(container: Any) -> OrderCare:
    from app.api.routes.fair_deal import engine_of as fair_of
    from app.api.routes.pos_frontdesk import _desk
    from app.api.routes.pos_returns import _returns
    from app.api.routes.test_runs import who_tests
    from app.services.push_service import push_service

    request: Any = SimpleNamespace(app=SimpleNamespace(state=SimpleNamespace(container=container)))  # those helpers read only the container

    def push(user_id: str, title: str, body: str, route: str, key: str) -> None:
        try:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=key)
        except Exception:
            pass

    def allow(user: str) -> bool:
        if platform_settings.get("care.everybody", 0):
            return True
        return any(who_tests(request, user.replace("weblink-", "app-phone-", 1) if user.startswith("weblink-") else user))

    def to_person(case_id: str) -> bool:
        from app.api.routes.platform import platform
        from app.api.routes.staff_workspace import create_task_once
        from app.services import call_back

        # Only the case's number: who it is and what they said is on its own page, which is audited.
        record, new = create_task_once(platform(container), {
            "title": f"ఆర్డర్ సమస్య {case_id[-5:]}", "kind": "support", "priority": "high", "assignee_role": "customer_support", "dedupe_key": f"{TASK_KEY}{case_id}",
            "why": "షాపు సమయానికి జవాబు ఇవ్వలేదు, లేదా ఇద్దరూ ఒప్పుకోలేదు.",
            "expected_action": f"Command Center: 'ఆర్డర్ సమస్యలు' పేజీలో {case_id} తెరవండి. కస్టమర్‌కి కాల్ చేసి, షాపుతో కూడా మాట్లాడి ఏం తేలిందో రాయండి."}, actor="system:order_care")
        if new:  # everybody who may do support, the owner when there is nobody (a role that nobody holds told no one)
            for who in call_back.people(container):
                push(who, "కస్టమర్‌కి మన కాల్ కావాలి · Call a customer back", f"ఆర్డర్ సమస్య {case_id[-5:]}. AI తో తేలలేదు.", call_back.ROUTE, f"staff_task:{record.get('id')}")
        return True

    def done_with(case_id: str) -> None:
        from app.api.routes.platform import platform

        pf = platform(container)
        for record in pf.repo.list("staff_tasks"):
            if (record.get("data") or {}).get("dedupe_key") == f"{TASK_KEY}{case_id}" and record.get("status") in ("OPEN", "IN_PROGRESS", "WAITING"):
                pf.resources.action("staff_tasks", record["id"], "done", actor="system:order_care")

    def warn(title: str, body: str, key: str) -> None:
        from app.services import call_back

        print(f"ASKODOX COMPLAINT: {key}", flush=True)
        for who in call_back.people(container, owner_too=True):
            push(who, title, body, call_back.ROUTE, f"{key}:{who}")

    desk = _desk(request)
    return OrderCare(desk, fair_of(container, desk.store), _returns(request), push=push, to_person=to_person, done_with=done_with, allow=allow, number=platform_settings.get, warn=warn)


def engine(request: Request) -> OrderCare:
    return engine_of(request.app.state.container)


class ReportIn(BaseModel):
    kind: str = Field(max_length=20)
    words: str = Field(default="", max_length=400)
    products: List[str] = Field(default_factory=list, max_length=50)
    photos: List[str] = Field(default_factory=list, max_length=3)
    person: bool = False


class AnswerIn(BaseModel):
    answer: str = Field(pattern="^(yes|change|no)$")
    amount_paise: int = Field(default=0, ge=0, le=1_00_00_00_000)
    words: str = Field(default="", max_length=300)


class ShopIn(AnswerIn):
    seen_paise: int = 0
    how: str = Field(default="", pattern="^(cash|upi)?$")


class OutcomeIn(BaseModel):
    outcome: str = Field(max_length=20)
    amount_paise: int = Field(default=0, ge=0, le=1_00_00_00_000)
    words: str = Field(default="", max_length=300)


class TalkIn(BaseModel):
    talk_id: str = Field(default="", max_length=40)
    order_id: str = Field(default="", max_length=60)
    text: str = Field(default="", max_length=1500)
    language: str = Field(default="te", max_length=8)
    enter: bool = False


# ---------------------------------------------------------------- the customer
@router.get("/api/me/order-care")
def mine(request: Request) -> dict:
    return _call(engine(request).mine, _user(request, "care-view", 300))


@router.post("/api/me/order-care/talk")
def talk(body: TalkIn, request: Request) -> dict:
    from app.api.routes.shopkeeper_talk import _claim, store as talks

    user = _user(request, "care-talk", 30)
    care = engine(request)
    if not care.allow(user):
        raise HTTPException(status_code=403, detail="Only ASKODOX staff and tester numbers can use this now")
    if not body.text.strip() and not body.enter:
        raise HTTPException(status_code=422, detail="Say something")
    if not body.talk_id:
        _call(care.view, body.order_id, user)  # no talk is begun about an order that is not theirs
    service, talk_id, state = _claim(request, user, body.talk_id, kind="order_care")
    db = talks(request)
    try:
        order_id = state.get("order_care") or body.order_id  # the order of a talk never changes on the way
        done = order_care_talk.turn(state, body.text, ask=st.asker(service), care=care, desk=care.desk, user=user, order_id=order_id, language=body.language[:2].lower(),
                                    enter=body.enter and not state["turns"])
    except Exception:
        db.save(talk_id, None)
        logger.exception("order_care: talk failed")
        raise HTTPException(status_code=503, detail="No answer came. Say it once more") from None
    db.save(talk_id, done["state"])
    use = done["state"].get("usage") or {}
    ai_usage_meter.talk_turn(talk_id, order_id)
    print(f"ASKODOX ORDER CARE TALK: calls={use.get('calls', 0)} in={use.get('input_tokens', 0)} out={use.get('output_tokens', 0)} open={len(done['cases'])}", flush=True)
    return {"talk_id": talk_id, "aloud": spoken(done["reply"]), **{k: done[k] for k in ("reply", "shop", "cases", "kinds")}}


@router.get("/api/me/order-care/orders/{order_id}")
def of_order(order_id: str, request: Request) -> dict:
    user = _user(request, "care-view", 300)
    care = engine(request)
    return {"open": care.allow(user), **_call(care.view, order_id, user)}


@router.post("/api/me/order-care/orders/{order_id}")
def report(order_id: str, body: ReportIn, request: Request) -> dict:
    user = _user(request, "care-report", 10)
    return _call(engine(request).report, order_id, body.kind, user, words=body.words, products=body.products, photos=body.photos, person=body.person)


@router.post("/api/me/order-care/{case_id}")
def answer(case_id: str, body: AnswerIn, request: Request) -> dict:
    user = _user(request, "care-answer", 30)
    return _call(engine(request).answer, case_id, user, body.answer, amount_paise=body.amount_paise, words=body.words)


# ---------------------------------------------------------------- the shop
@router.get("/api/pos/businesses/{business_id}/care")
def shop_care(business_id: str, request: Request) -> dict:
    return _call(engine(request).shop_view, business_id, _user(request, "care-shop", 300))


@router.post("/api/pos/businesses/{business_id}/care/{case_id}")
def shop_answer(business_id: str, case_id: str, body: ShopIn, request: Request) -> dict:
    from app.services.shop_changes import bump

    out = _call(engine(request).shop_answer, business_id, _user(request), case_id, body.answer, seen_paise=body.seen_paise, amount_paise=body.amount_paise,
                words=body.words, how=body.how)
    bump(business_id)
    return out


# ---------------------------------------------------------------- no app: a plain form on the order page of the shop's link
@router.post("/s/{slug}/o/{token}/care", include_in_schema=False)
def link_care(slug: str, token: str, request: Request, form: FormData = Depends(whole_form)):
    from app.api.routes.shop_links import _page_or_redirect, links

    rate_limit.check(request, "shoplink-care", limit=10)

    def save() -> str:
        page, other = _page_or_redirect(request, slug)
        if other is not None:
            return ""
        row = links(request)._link_order(page, token)  # the page's own token is the proof, as for "I paid"
        back = f"/s/{page['slug']}/o/{token}"
        if row is None:
            return back
        care, act, user = engine(request), str(form.get("act") or ""), row["customer_user"]
        try:
            if act == "report":
                got = care.report(row["order_id"], str(form.get("kind") or ""), user, words=str(form.get("words") or "")[:400], said=str(form.get("words") or "")[:1500])
                return back if got["cancelled"] else f"{back}?told=1"
            elif act == "person":
                care.person(row["order_id"], user)
            else:
                amount = str(form.get("rupees") or "0")
                care.answer(str(form.get("id") or ""), user, act, amount_paise=int(amount) * 100 if amount.isdigit() and len(amount) < 8 else 0)
        except PosError as error:
            logger.info("order_care: link form refused (%s)", error.code)
            return f"{back}?care=1&no={error.code}"  # never silently: they would think it was told
        return back

    return RedirectResponse(save() or f"/s/{slug}", status_code=303, headers={"Cache-Control": "no-store"})


# ---------------------------------------------------------------- the copy of a complaint: its random link is the proof, nothing can be changed there
_COPY_HEADERS = {"Cache-Control": "no-store", "Referrer-Policy": "no-referrer", "X-Robots-Tag": "noindex"}


def _copy(request: Request, token: str, limit: int = 60) -> Dict[str, Any]:
    rate_limit.check(request, f"care-copy-{limit}", limit=limit)
    care = engine(request)
    got = care.copy(token)
    if got and not got["seen_at"]:
        care.seen(token)
    return got


@router.get("/t/care/{token}", include_in_schema=False)
def complaint_copy(token: str, request: Request, lang: str = "te"):
    from app.services import care_ticket_page as page

    got = _copy(request, token)
    return HTMLResponse(page.render(got, token, page.lang_of(lang)), status_code=200 if got else 404, headers={**_COPY_HEADERS, "Content-Security-Policy": page.CSP})


@router.get("/t/care/{token}/copy.pdf", include_in_schema=False)
def complaint_paper(token: str, request: Request, lang: str = "te"):
    from app.services import care_ticket_page as page

    got = _copy(request, token, 10)  # drawn each time
    if not got:
        return HTMLResponse(page.render({}, token, page.lang_of(lang)), status_code=404, headers={**_COPY_HEADERS, "Content-Security-Policy": page.CSP})
    return Response(page.pdf(got, page.lang_of(lang), engine(request)._now()), media_type="application/pdf",
                    headers={**_COPY_HEADERS, "Content-Disposition": f'attachment; filename="{got["no"]}.pdf"'})


# ---------------------------------------------------------------- an ASKODOX person
@admin_router.get("/care")
def staff_care(request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    _require(request, "support:view")
    return engine(request).staff_list()


def _audit(request: Request, principal: dict, action: str, case_id: str) -> None:
    from app.api.routes.command_center import command_center

    command_center(request.app.state.container).audit(principal["id"], action, "order_care", case_id, role=principal["role"])


@admin_router.get("/care/{case_id}")
def staff_case(case_id: str, request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    principal = _require(request, "support:view")
    out = _call(engine(request).staff_case, case_id)
    _audit(request, principal, "order_care.open", case_id)
    from app.services import call_back

    return {**out, "calls": call_back.calls(request.app.state.container.settings.database_path, "order", case_id)}


@admin_router.post("/care/{case_id}")
def staff_outcome(case_id: str, body: OutcomeIn, request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    principal = _require(request, "support:edit")
    out = _call(engine(request).staff_outcome, case_id, str(principal["id"]), body.outcome, amount_paise=body.amount_paise, words=body.words)
    _audit(request, principal, f"order_care.{body.outcome}", case_id)
    return out
