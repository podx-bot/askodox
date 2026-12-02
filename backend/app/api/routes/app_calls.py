"""ASKODOX internet calls (app_calls.py): call set-up for two signed-in ASKODOX users + the AI answering fallback.

Every route is signed in; a person sees only calls they are part of. Voice never reaches this server (WebRTC goes
phone to phone, or through the TURN relay when the phones cannot reach each other).
"""
from __future__ import annotations

import os
from contextlib import closing
from typing import Any, Dict, List

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import rate_limit
from app.services.app_calls import AppCalls, CallError, callee_for_phone, has_relay, ice_servers

router = APIRouter(tags=["ASKODOX calls"])


def _calls(request: Request) -> AppCalls:
    container: Any = request.app.state.container
    existing = getattr(container, "app_calls", None)
    if existing is not None:
        return existing

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        try:
            from app.services.push_service import push_service

            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
        except Exception:
            pass

    def open_ai_link(callee: str, callee_label: str, caller_label: str, note: str) -> str:
        from app.api.routes.ask_links import _links
        from app.services.ask_links import AskLinkError

        links = _links(request)
        # The greeting the caller sees and hears first (owner 2026-12-02: the talk must start by itself).
        ask = f"నమస్తే, నేను {callee_label} తరఫున ASKODOX Answer. ఏం కావాలో అడగండి."
        try:
            link = links.create(callee, owner_label=callee_label, to_name=caller_label, ask=ask, facts=note,
                                choices=[], lang="te")
        except AskLinkError as error:
            if error.code != "too_many":
                raise
            # A busy shop gets many calls: never stop answering -- close the oldest open talk and go on.
            links.close_oldest(callee)
            link = links.create(callee, owner_label=callee_label, to_name=caller_label, ask=ask, facts=note,
                                choices=[], lang="te")
        return str(link.get("token") or "")

    def ring(callee: str, call_id: str, title: str, body: str) -> None:
        """Owner 2026-12-02: ring like a phone call with ASKODOX closed -- a 30 s data push that the phone shows as a
        full-screen incoming call; a phone without that push gets the plain notification instead."""
        import threading

        def run() -> None:
            sent = 0
            try:
                from app.services.push_service import push_service

                sent = push_service(container).send_data(
                    callee, data={"type": "call", "call_id": call_id, "title": title, "text": body,
                                  "route": f"/call/{call_id}"},
                    event_key=f"callring:{call_id}", ttl_seconds=30)
            except Exception:
                sent = 0
            if not sent:
                notify(callee, title, f"{body} · tap to answer", f"/call/{call_id}", f"call:{call_id}")

        threading.Thread(target=run, daemon=True).start()

    existing = AppCalls(container.settings.database_path, notify=notify, open_ai_link=open_ai_link, ring=ring)
    try:
        container.app_calls = existing
    except Exception:
        pass
    return existing


def _call(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except CallError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})


def _env(field: str) -> str:
    from app.services.commerce_finance import env_value

    return env_value(dict(os.environ), "call_turn", field)


class StartIn(BaseModel):
    to: str = Field(default="", max_length=20)
    offer: str = Field(default="", max_length=20000)
    # Where the caller pressed Call (owner 2026-12-02): a shop and what on it (shop / item / order / delivery /
    # payment / dues + that thing's id). The shop's owner is called and ASKODOX Answer knows what it is about.
    business: str = Field(default="", max_length=80)
    about: str = Field(default="", max_length=20)
    ref: str = Field(default="", max_length=80)
    # A call FROM an order (owner 2026-12-02): customer -> shop / delivery person, shop / delivery person -> customer.
    order: str = Field(default="", max_length=80)
    who: str = Field(default="", max_length=20)


class SdpIn(BaseModel):
    sdp: str = Field(default="", max_length=20000)


class IceIn(BaseModel):
    candidates: List[Dict[str, Any]] = Field(default_factory=list, max_length=40)


class EndIn(BaseModel):
    reason: str = Field(default="hangup", max_length=20)


class SettingsIn(BaseModel):
    mode: str = Field(default="", max_length=10)
    ai_answer: bool = False
    ai_note: str = Field(default="", max_length=800)
    label: str = Field(default="", max_length=40)


class SayIn(BaseModel):
    text: str = Field(default="", max_length=500)


@router.get("/api/calls/ice")
async def call_ice(request: Request) -> dict:
    _authenticated_app_user(request)
    import httpx

    servers = await run_in_threadpool(ice_servers, _env, httpx.post)
    return {"ice_servers": servers, "relay": has_relay(servers)}


@router.post("/api/calls")
def start_call(body: StartIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check(request, "app-call", limit=10)
    calls = _calls(request)
    about = None
    with closing(calls._connect()) as conn:
        if body.order:
            from app.services import call_context

            found = call_context.order_callee(conn, body.order, user, body.who)
            if found.get("error"):
                raise HTTPException(status_code=409, detail={"code": found["error"],
                                                              "message": "No delivery person on this order yet."})
            if not found.get("callee"):
                raise HTTPException(status_code=404, detail={"code": "no_call", "message": "You cannot call from this order."})
            callee = found["callee"]
            ctx = call_context.build(conn, found["business"], "order", body.order, user)
            te = str(request.headers.get("accept-language") or "").lower().startswith("te")
            about = {"kind": "order", "label": ctx["label_te"] if te else ctx["label_en"], "facts": ctx["facts"],
                     "business_id": found["business"] if callee == ctx["owner"] else ""}
        elif body.business:
            from app.services import call_context

            ctx = call_context.build(conn, body.business, body.about, body.ref, user)
            if not ctx["owner"]:
                raise HTTPException(status_code=404, detail={"code": "no_shop", "message": "Shop not found."})
            callee = ctx["owner"]
            te = str(request.headers.get("accept-language") or "").lower().startswith("te")
            about = {"kind": ctx["kind"], "label": ctx["label_te"] if te else ctx["label_en"],
                     "facts": ctx["facts"], "business_id": body.business}
        else:
            callee = callee_for_phone(conn, body.to)
    return {"call": _call(calls.start, user, callee, body.offer, about)}


@router.get("/api/calls/incoming")
def incoming_calls(request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"calls": _calls(request).incoming(user)}


@router.get("/api/calls/recent")
def recent_calls(request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"calls": _calls(request).recent(user)}


@router.get("/api/me/call-settings")
def get_call_settings(request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"settings": _calls(request).settings(user)}


@router.put("/api/me/call-settings")
def put_call_settings(body: SettingsIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"settings": _call(_calls(request).save_settings, user, ai_answer=body.ai_answer, ai_note=body.ai_note,
                              label=body.label, mode=body.mode or None)}


@router.get("/api/calls/{call_id}")
def get_call(call_id: str, request: Request, since: int = 0) -> dict:
    user = _authenticated_app_user(request)
    return {"call": _call(_calls(request).view, call_id, user, since)}


@router.post("/api/calls/{call_id}/answer")
def answer_call(call_id: str, body: SdpIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"call": _call(_calls(request).answer, call_id, user, body.sdp)}


@router.post("/api/calls/{call_id}/ice")
def call_ice_add(call_id: str, body: IceIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check(request, "app-call-ice", limit=240)
    return _call(_calls(request).add_ice, call_id, user, body.candidates)


@router.post("/api/calls/{call_id}/end")
def end_call(call_id: str, body: EndIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"call": _call(_calls(request).end, call_id, user, body.reason)}


@router.get("/api/calls/{call_id}/ai-talk")
def call_ai_talk(call_id: str, request: Request) -> dict:
    """The whole ASKODOX Answer talk for the caller (owner 2026-12-02 phone test: the owner's own replies,
    written in the ask link, never reached the caller's call screen). Caller side only."""
    user = _authenticated_app_user(request)
    view = _call(_calls(request).view, call_id, user)
    if view["side"] != "caller" or not view.get("ai_token"):
        raise HTTPException(status_code=409, detail="not_ai")
    from app.api.routes.ask_links import _links

    talk = _links(request).view(view["ai_token"])
    if talk is None:
        raise HTTPException(status_code=404, detail="gone")
    return {"ask": talk["ask"], "owner_label": talk["owner_label"], "open": talk["open"], "turns": talk["turns"]}


@router.post("/api/calls/{call_id}/ai-say")
async def call_ai_say(call_id: str, body: SayIn, request: Request) -> dict:
    """The caller talks to ASKODOX AI answering for the person called (their note only)."""
    user = _authenticated_app_user(request)
    rate_limit.check(request, "ask-link-say", limit=20)
    view = _call(_calls(request).view, call_id, user)
    if view["side"] != "caller" or view["state"] != "ai" or not view.get("ai_token"):
        raise HTTPException(status_code=409, detail="not_ai")
    from app.api.routes.ask_links import _credits, _links
    from app.services.ask_links import AskLinkError

    charge, refund = _credits(request)
    try:
        return await run_in_threadpool(_links(request).say, view["ai_token"], body.text, charge=charge,
                                       refund=refund)
    except AskLinkError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})
