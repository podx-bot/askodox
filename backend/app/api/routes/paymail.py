"""ASKODOX payment mail routes (see ``app/services/paymail.py``, design ``docs/designs/payment-mail``).

Inbound (no sign-in; the provider proves itself):
  POST /api/inbound/paymail/mime ...... Mailgun route ``forward()`` to a URL ending in ``mime``: form fields
                                         recipient, body-mime, timestamp, token, signature (HMAC, env
                                         MAILGUN_WEBHOOK_SIGNING_KEY; 15 min, each token once)
  POST /api/inbound/paymail/raw ....... any other provider (Cloudflare Worker / SES): raw message/rfc822 body, header
                                         X-Askodox-Inbound-Secret (env ASKODOX_PAYMAIL_SECRET), X-Askodox-Recipient
Signed in:
  GET    /api/me/paymail ............... my address, Gmail forwarding state, money / fake / unchecked mails, blocks
  POST   /api/me/paymail ............... {regenerate} -> make (or keep) my random address
  DELETE /api/me/paymail ............... పూర్తిగా ముగించు: address stops, my mail events removed
  GET    /api/me/paymail/banks ......... every bank ASKODOX knows (name + SMS codes: the app finds MY banks)
  POST   /api/me/paymail/filter ........ {banks} -> the Gmail filter words (bank senders only)
  POST   /api/me/paymail/forwarding .... {choice: yes | no | stop} (అవును / సరిచెయ్యి / కాదు; old "stop" kept) on "<gmail> wants to send bank mails here"
  POST   /api/me/paymail/forwarding/done  I typed the code in Gmail myself
  POST   /api/me/paymail/events/{id}/take  the phone fetches one money mail (details cleared after this read)
  GET    /api/me/paymail/waiting ....... money mails the phone has not fetched yet
  POST   /api/me/paymail/block ......... {id} block the sender of a FAKE mail;  DELETE /block/{id} undo
"""
from __future__ import annotations

import os
from typing import Any, List

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import paymail_banks, rate_limit
from app.services.paymail import PayMail, PayMailError, bank_mail_on, mailgun_signature_ok

router = APIRouter(tags=["paymail"])

MAX_MAIL_BYTES = 2_000_000


def paymail(container: Any) -> PayMail:
    found = getattr(container, "paymail", None)
    if found is None:
        import httpx

        from app.services.push_service import push_service

        push = push_service(container)

        def send(user: str, data: dict, key: str) -> int:
            return push.send_data(user, data=data, event_key=key, ttl_seconds=3600)

        def notify(user: str, title: str, body: str, route: str, key: str) -> None:
            push.notify_async(user, title=title, body=body, route=route, event_key=key)

        def extra() -> List[str]:
            return [d for d in os.getenv("ASKODOX_PAYMAIL_EXTRA_DOMAINS", "").split(",") if d.strip()]

        found = PayMail(container.settings.database_path, http=httpx.Client(timeout=15), push=send, notify=notify,
                        extra_domains=extra, domain=os.getenv("ASKODOX_PAYMAIL_DOMAIN", "fwd.askodox.com"))
        container.paymail = found
    return found


def _fail(error: PayMailError) -> HTTPException:
    return HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})


def _log(result: dict) -> None:
    # Only what happened -- never the address, the sender or the mail's words.
    print(f"ASKODOX PAYMAIL: result={result.get('result')} how={result.get('how', '')} pushed={result.get('pushed', '')}",
          flush=True)


def _too_big(request: Request) -> bool:
    try:
        return int(request.headers.get("content-length") or 0) > MAX_MAIL_BYTES + 200_000
    except ValueError:
        return True


@router.post("/api/inbound/paymail/mime")
async def inbound_mailgun(request: Request) -> dict:
    from app.services.own_bills import MAX_MAIL_BYTES as MAX_BILL_MAIL

    # Who it is for is known only after reading, so the body is taken up to the bills limit (12 MB), never more.
    body = bytearray()
    async for chunk in request.stream():
        body += chunk
        if len(body) > MAX_BILL_MAIL + 200_000:
            raise HTTPException(status_code=413, detail="too large")
    request._body = bytes(body)
    form = await request.form(max_files=2, max_fields=80, max_part_size=MAX_BILL_MAIL)
    raw = form.get("body-mime")
    if raw is not None and not isinstance(raw, str):
        raw = await raw.read()
    # Seen before? ours? then the mail itself: all of it reads and writes the database, so not on the event loop.
    return await run_in_threadpool(_mail_came, request, form, raw)


def _mail_came(request: Request, form: Any, raw: Any) -> dict:
    import time

    from app.services.own_bills import own_bills

    key = os.getenv("MAILGUN_WEBHOOK_SIGNING_KEY", "")
    token = str(form.get("token") or "")
    if not mailgun_signature_ok(key, str(form.get("timestamp") or ""), token, str(form.get("signature") or ""),
                                time.time()):
        raise HTTPException(status_code=403, detail="signature")
    service = paymail(request.app.state.container)
    if not service.token_fresh(token):
        raise HTTPException(status_code=403, detail="replay")
    data = raw.encode("utf-8", "surrogateescape") if isinstance(raw, str) else (raw or b"")
    recipient = str(form.get("recipient") or "")
    bills = own_bills(request.app.state.container)
    if bills.takes(recipient):  # our own bills (owner 2026-12-16)
        result = bills.receive(data, recipient) if data else {"result": "empty"}
        print(f"ASKODOX OWN BILLS: result={result.get('result')} how={result.get('how', '')}", flush=True)
        return {"ok": True}
    if not bank_mail_on():  # owner 2026-12-20: bank mails switched off -- dropped unread, nothing pushed
        return {"ok": True}
    if not data or len(data) > MAX_MAIL_BYTES:
        return {"ok": True, "result": "dropped"}
    result = service.receive(data, recipient)
    _log(result)
    return {"ok": True}  # 200 always: the provider never retries / bounces (no information leak)


@router.post("/api/inbound/paymail/raw")
async def inbound_raw(request: Request) -> dict:
    import hmac

    secret = os.getenv("ASKODOX_PAYMAIL_SECRET", "")
    given = request.headers.get("x-askodox-inbound-secret", "")
    if not secret or not hmac.compare_digest(secret, given):
        raise HTTPException(status_code=403, detail="secret")
    if _too_big(request):
        raise HTTPException(status_code=413, detail="too large")
    data = await request.body()
    if not bank_mail_on():  # owner 2026-12-20: bank mails switched off -- dropped unread, nothing pushed
        return {"ok": True}
    if not data or len(data) > MAX_MAIL_BYTES:
        return {"ok": True, "result": "dropped"}
    result = await run_in_threadpool(lambda: paymail(request.app.state.container).receive(
        data, request.headers.get("x-askodox-recipient", "")))
    _log(result)
    return {"ok": True}


def _user(request: Request, bucket: str, limit: int = 120) -> str:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"paymail-{bucket}:{user}", limit=limit)
    return user


class AddressIn(BaseModel):
    regenerate: bool = False


class FilterIn(BaseModel):
    banks: List[str] = Field(default_factory=list, max_length=80)


class ChoiceIn(BaseModel):
    choice: str = Field(pattern="^(yes|no|stop)$")


class BlockIn(BaseModel):
    id: str = Field(min_length=3, max_length=40)


@router.get("/api/me/paymail")
def my_paymail(request: Request) -> dict:
    user = _user(request, "read", 240)
    return paymail(request.app.state.container).status(user)


@router.post("/api/me/paymail")
def make_address(body: AddressIn, request: Request) -> dict:
    user = _user(request, "make", 20)
    service = paymail(request.app.state.container)
    try:
        address = service.address(user, create=True, regenerate=body.regenerate)
    except PayMailError as error:
        raise _fail(error) from None
    return {"address": address, **{k: v for k, v in service.status(user).items() if k != "address"}}


@router.delete("/api/me/paymail")
def stop_paymail(request: Request) -> dict:
    user = _user(request, "stop", 20)
    return paymail(request.app.state.container).stop(user)


@router.get("/api/me/paymail/banks")
def banks(request: Request) -> dict:
    _user(request, "banks", 120)
    return {"banks": paymail_banks.public_list()}


@router.post("/api/me/paymail/filter")
def gmail_filter(body: FilterIn, request: Request) -> dict:
    _user(request, "filter", 120)
    return {"query": paymail_banks.gmail_filter(body.banks)}


@router.post("/api/me/paymail/forwarding")
def forwarding_choice(body: ChoiceIn, request: Request) -> dict:
    user = _user(request, "fwd", 30)
    service = paymail(request.app.state.container)
    try:
        return service.confirm_forwarding(user, body.choice)
    except PayMailError as error:
        raise _fail(error) from None


@router.post("/api/me/paymail/forwarding/done")
def forwarding_done(request: Request) -> dict:
    user = _user(request, "fwd", 30)
    return paymail(request.app.state.container).mark_confirmed(user)


@router.post("/api/me/paymail/events/{event_id}/take")
def take(event_id: str, request: Request) -> dict:
    user = _user(request, "take", 600)
    try:
        return paymail(request.app.state.container).take(user, event_id)
    except PayMailError as error:
        raise _fail(error) from None


@router.get("/api/me/paymail/waiting")
def waiting(request: Request) -> dict:
    user = _user(request, "waiting", 240)
    if not bank_mail_on():
        return {"ids": []}
    return {"ids": paymail(request.app.state.container).waiting(user)}


@router.post("/api/me/paymail/block")
def block(body: BlockIn, request: Request) -> dict:
    user = _user(request, "block", 30)
    try:
        return paymail(request.app.state.container).block(user, body.id)
    except PayMailError as error:
        raise _fail(error) from None


@router.delete("/api/me/paymail/block/{block_id}")
def unblock(block_id: str, request: Request) -> dict:
    user = _user(request, "block", 30)
    return paymail(request.app.state.container).unblock(user, block_id)


def purge_tick(container: Any) -> Any:
    return paymail(container).purge()
