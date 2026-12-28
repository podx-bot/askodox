"""QR print on the web (design docs/designs/qr-print section 15.7 / 15.8, piece 2).

Customers WITHOUT the app (no script, plain forms, CSP script-src 'none'):
``GET|POST /s/{slug}/print`` (one file box -> 303 to the review), ``GET|POST /s/{slug}/print/{draft}`` (review:
re-quote / send / stop), ``POST /s/{slug}/print/{draft}/file`` (+ another file), ``POST /s/{slug}/o/{token}/paid``
("కట్టాను"). The order page ``/s/{slug}/o/{token}`` itself lives in ``routes/shop_links.py`` (its print part:
``with_pay`` here + ``print_web_pages.order_html``).
The shop's computer: ``GET /print`` + ``/print/static/desk.js|desk.css`` (the page talks to ``/print/api/*``).
Everything answers 404 while ``print.enabled`` is off. Web drafts belong to ``web:<draft>`` (the draft token is the
secret); the order is placed as ``weblink-<phone>`` with client_txn_id ``print-<draft>`` (a second send = the same order).
"""
from __future__ import annotations

import os
import re
import secrets
from contextlib import closing
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import HTMLResponse, RedirectResponse
from starlette.datastructures import FormData

from app.api.read_first import whole_form
from app.api.routes.pos_print import _engine, _on, _stream_file
from app.api.routes.shop_links import HEADERS, _order_error, _page_or_redirect, links
from app.services import pos_print, rate_limit
from app.services import print_web_pages as pages
from app.services.pos_store import PosError
from app.services.shop_links import WEB_CUSTOMER_PREFIX, ten_digits

router = APIRouter(tags=["QR print web"])

# The shop computer page (15.8): only same-origin script, the PDF goes into an off-screen blob iframe.
DESK_CSP = "default-src 'self'; script-src 'self'; frame-src 'self' blob:; object-src 'self' blob:"
DESK_HEADERS = {"Content-Security-Policy": DESK_CSP, "Cache-Control": "no-store", "Referrer-Policy": "no-referrer",
                "X-Robots-Tag": "noindex", "X-Content-Type-Options": "nosniff"}
_ASSETS = os.path.join(os.path.dirname(__file__), "..", "..", "assets", "print_desk")
_STATIC = {"desk.js": "application/javascript", "desk.css": "text/css"}
_DRAFT = re.compile(r"^[A-Za-z0-9_-]{16,40}$")


def _owner_ref(draft: str) -> str:
    return f"web:{draft}"


def ready(request: Request, business_id: str) -> bool:
    """Flag on + the shop has print rates + the owner's own UPI (the shop link home page shows the big button)."""
    try:
        _on(request)
        engine = _engine(request)
        with closing(engine.store._connect()) as conn:
            return engine._customer_ready(conn, business_id)
    except Exception:
        return False


def _shop(request: Request, slug: str, suffix: str = ""):
    """(page, info, redirect / 404 response). 404 while the flag is off or the shop takes no print orders."""
    _on(request)
    page, other = _page_or_redirect(request, slug, suffix)
    if other is not None:
        return None, None, other
    try:
        info = _engine(request).info(page["business_id"])
    except PosError:
        info = {"ready": False}
    if not info.get("ready"):
        raise HTTPException(status_code=404, detail="Not Found")
    return page, info, None


def _html(body: str, status: int = 200) -> HTMLResponse:
    return HTMLResponse(body, status_code=status, headers=HEADERS)


def _see(url: str) -> RedirectResponse:
    return RedirectResponse(url, status_code=303, headers={"Cache-Control": "no-store"})


def _draft_files(request: Request, business_id: str, draft: str) -> List[Dict[str, Any]]:
    with closing(_engine(request).store._connect()) as conn:
        return [dict(r) for r in conn.execute(
            "SELECT id, name, kind, pages FROM pos_print_files WHERE business_id = ? AND draft_token = ? AND owner_ref = ?"
            " AND order_id IS NULL AND deleted_at IS NULL ORDER BY position, uploaded_at",
            (business_id, draft, _owner_ref(draft))).fetchall()]


def _sent_order(request: Request, business_id: str, draft: str) -> Optional[str]:
    """The order a draft already became (client_txn_id ``print-<draft>``), else None."""
    with closing(_engine(request).store._connect()) as conn:
        row = conn.execute("SELECT id FROM pos_desk_orders WHERE business_id = ? AND client_txn_id = ?",
                           (business_id, f"print-{draft}")).fetchone()
    return row["id"] if row else None


def _upload_error(exc: Any) -> str:
    detail = getattr(exc, "detail", None)
    if isinstance(detail, dict):
        return str(detail.get("message") or "")
    return str(getattr(exc, "message", "") or "")


async def _upload(request: Request, page: Dict[str, Any], draft: str) -> Optional[str]:
    """One file into ``draft``; returns the error text (None = saved)."""
    def first() -> pos_print.PosPrint:
        rate_limit.check(request, "print-upload-ip", limit=pos_print.UPLOADS_PER_IP_MINUTE)
        return _engine(request)

    fields: Dict[str, str] = {}
    try:
        await _stream_file(request, await run_in_threadpool(first), page["business_id"], _owner_ref(draft), draft, fields)
    except PosError as exc:
        return exc.message
    return None


# ------------------------------------------------------------------------------------------------- step 1
@router.get("/s/{slug}/print", response_class=HTMLResponse)
def print_start(slug: str, request: Request):
    rate_limit.check(request, "print-web-page", limit=120)
    page, info, other = _shop(request, slug, "/print")
    if other is not None:
        return other
    return _html(pages.start_html(page, info, pages.lang_of(request)))


@router.post("/s/{slug}/print", response_class=HTMLResponse)
async def print_upload(slug: str, request: Request):
    """One file (multipart ``file``, honeypot ``website``) -> a new draft -> 303 to the review."""
    page, info, other = await run_in_threadpool(_shop, request, slug)
    if other is not None:
        return other
    lang = pages.lang_of(request)
    if not info.get("open", True):
        return _html(pages.start_html(page, info, lang))
    draft = secrets.token_urlsafe(16)
    error = await _upload(request, page, draft)
    if error is not None:
        return _html(pages.start_html(page, info, lang, error=error))
    return _see(f"/s/{page['slug']}/print/{draft}?lang={lang}")


# ------------------------------------------------------------------------------------------------- step 2
def _form_block(files: List[Dict[str, Any]], draft: str, values: Dict[str, Any]) -> Dict[str, Any]:
    out = []
    for f in files:
        fid = str(f["id"])
        item: Dict[str, Any] = {"token": fid, "range": str(values.get(f"range_{fid}") or "")[:120]}
        try:
            item["copies"] = max(1, min(pos_print.MAX_COPIES, int(str(values.get(f"copies_{fid}") or "1").strip() or 1)))
        except ValueError:
            item["copies"] = 1
        if values.get(f"colour_{fid}") in pos_print.COLOURS:
            item["colour"] = values[f"colour_{fid}"]
        if str(values.get(f"sides_{fid}") or "") in ("1", "2"):
            item["sides"] = int(values[f"sides_{fid}"])
        if values.get(f"size_{fid}") in pos_print.SIZES:
            item["size"] = values[f"size_{fid}"]
        if f["kind"] == "other":
            try:
                item["pages"] = int(str(values.get(f"pages_{fid}") or "0").strip() or 0) or None
            except ValueError:
                item["pages"] = None
        out.append(item)
    here = {"yes": True, "no": False}.get(str(values.get("here") or ""))
    return {"draft": draft, "files": out, "here": here}


def _quote(request: Request, page: Dict[str, Any], draft: str, block: Dict[str, Any]):
    try:
        return _engine(request).quote(page["business_id"], _owner_ref(draft), block), ""
    except PosError as exc:
        return None, exc.message


def _review(request: Request, page: Dict[str, Any], info: Dict[str, Any], draft: str, files: List[Dict[str, Any]],
            values: Dict[str, Any], lang: str, error: str = "", quote: Optional[Dict[str, Any]] = None) -> HTMLResponse:
    if quote is None:
        quote, why = _quote(request, page, draft, _form_block(files, draft, values))
        error = error or why
    return _html(pages.review_html(page, info, draft, files, values, quote, lang, error=error))


def _to_order(request: Request, page: Dict[str, Any], order_id: str, lang: str) -> RedirectResponse:
    token, _ = links(request).link_token(page["business_id"], order_id)
    return _see(f"/s/{page['slug']}/o/{token}?lang={lang}")


@router.get("/s/{slug}/print/{draft}", response_class=HTMLResponse)
def print_review(slug: str, draft: str, request: Request):
    rate_limit.check(request, "print-web-page", limit=120)
    page, info, other = _shop(request, slug, f"/print/{draft}")
    if other is not None:
        return other
    lang = pages.lang_of(request)
    if not _DRAFT.match(draft):
        return _html(pages.message_html(page, lang, pages.T[lang]["gone"]), 404)
    sent = _sent_order(request, page["business_id"], draft)
    if sent:
        return _to_order(request, page, sent, lang)
    files = _draft_files(request, page["business_id"], draft)
    if not files:
        return _html(pages.message_html(page, lang, pages.T[lang]["gone"]), 404)
    return _review(request, page, info, draft, files, {}, lang)


@router.post("/s/{slug}/print/{draft}/file", response_class=HTMLResponse)
async def print_add_file(slug: str, draft: str, request: Request):
    """"+ ఇంకో ఫైల్": one more file into the same draft."""
    page, info, other = await run_in_threadpool(_shop, request, slug)
    if other is not None:
        return other
    lang = pages.lang_of(request)
    if not _DRAFT.match(draft) or not await run_in_threadpool(_draft_files, request, page["business_id"], draft):
        return _html(pages.message_html(page, lang, pages.T[lang]["gone"]), 404)
    error = await _upload(request, page, draft)
    if error is not None:
        return await run_in_threadpool(lambda: _review(
            request, page, info, draft, _draft_files(request, page["business_id"], draft), {}, lang, error=error))
    return _see(f"/s/{page['slug']}/print/{draft}?lang={lang}")


@router.post("/s/{slug}/print/{draft}", response_class=HTMLResponse)
def print_review_post(slug: str, draft: str, request: Request, form: FormData = Depends(whole_form)):
    """``do`` = quote (same page, new total) / send (with ``seen_total``) / stop (files deleted at once)."""
    rate_limit.check(request, "print-web-send", limit=30)
    page, info, other = _shop(request, slug)
    if other is not None:
        return other
    lang = pages.lang_of(request)
    t = pages.T[lang]
    if not _DRAFT.match(draft):
        return _html(pages.message_html(page, lang, t["gone"]), 404)
    values = {k: v for k, v in form.items() if isinstance(v, str)}
    action = values.get("do") or "quote"
    business_id = page["business_id"]
    sent = _sent_order(request, business_id, draft)
    if sent:  # the same form sent twice (back button, double tap): the same order
        return _to_order(request, page, sent, lang)
    if action == "stop":
        _engine(request).drop_draft(business_id, _owner_ref(draft), draft)
        return _html(pages.message_html(page, lang, t["stopped"]))
    files = _draft_files(request, business_id, draft)
    if not files:
        return _html(pages.message_html(page, lang, t["gone"]), 404)
    if action != "send":
        return _review(request, page, info, draft, files, values, lang)
    if str(values.get("website") or "").strip():
        return _review(request, page, info, draft, files, values, lang, error="Please try again.")
    block = _form_block(files, draft, values)
    seen = str(values.get("seen_total") or "").strip()
    problem = ("need_total" if not seen.isdigit() else "need_here" if block["here"] is None
               else "need_name" if len(re.sub(r"\s+", " ", values.get("name") or "").strip()) < 2
               else "need_phone" if not ten_digits(values.get("phone")) else "")
    if problem:
        return _review(request, page, info, draft, files, values, lang, error=t[problem])
    phone = ten_digits(values.get("phone"))
    payload = {"client_txn_id": f"print-{draft}", "kind": "takeaway",
               "name": re.sub(r"\s+", " ", values.get("name") or "").strip()[:40], "phone": phone,
               "notes": "🔗 ప్రింట్ లింక్ · ఫోన్ OTP తో నిర్ధారించలేదు.", "items": [],
               "print": {**block, "seen_total": int(seen)}}
    try:
        view = _engine(request).desk().place(WEB_CUSTOMER_PREFIX + phone, business_id, payload, source="shop_link")
    except PosError as exc:
        if exc.code == "total_changed":
            quote, _ = _quote(request, page, draft, block)
            return _review(request, page, info, draft, files, values, lang, error=t["changed"], quote=quote)
        return _review(request, page, info, draft, files, values, lang, error=_order_error(exc))
    return _to_order(request, page, view["id"], lang)


# ------------------------------------------------------------------------------------------------- order page
def with_pay(request: Request, page: Dict[str, Any], token: str, view: Dict[str, Any]) -> Dict[str, Any]:
    """The print order page's pay box needs the collect request (owner's UPI, exact paise): made when the page opens
    after the shop took a pay-first order. Nothing while the flag is off."""
    pr = view.get("print") or {}
    want = (pr.get("pay_mode") == "first" and not pr.get("pay") and not pr.get("billed") and not pr.get("paid_notice")
            and not pr.get("files_gone") and view.get("stage") in ("accepted", "preparing", "ready"))
    if not want:
        return view
    try:
        _on(request)
        row = links(request)._link_order(page, token)
        if row is None:
            return view
        _engine(request).pay(row["customer_user"], row["order_id"])
        return links(request).order_status(page, token) or view
    except (HTTPException, PosError):
        return view


@router.post("/s/{slug}/o/{token}/paid")
def print_said_paid(slug: str, token: str, request: Request):
    """"కట్టాను": the owner (and people with collect) get "టోకెన్ 12 ₹96.37 వచ్చిందా?" yes / no."""
    rate_limit.check(request, "shoplink-send", limit=6)
    _on(request)
    page, other = _page_or_redirect(request, slug)
    if other is not None:
        return other
    row = links(request)._link_order(page, token)
    if row is None:
        raise HTTPException(status_code=404, detail="Not Found")
    try:
        _engine(request).said_paid(row["customer_user"], row["order_id"])
    except PosError:
        pass  # not a print order / closed: the page says so
    return _see(f"/s/{page['slug']}/o/{token}?lang={pages.lang_of(request)}")


# ------------------------------------------------------------------------------------------------- the shop's computer
@router.get("/print", response_class=HTMLResponse)
def desk_page(request: Request):
    _on(request)
    rate_limit.check(request, "print-desk-page", limit=60)
    with open(os.path.join(_ASSETS, "desk.html"), encoding="utf-8") as fh:
        return HTMLResponse(fh.read(), headers=DESK_HEADERS)


@router.get("/print/static/{name}")
def desk_static(name: str, request: Request) -> Response:
    _on(request)
    media = _STATIC.get(name)
    if media is None:
        raise HTTPException(status_code=404, detail="Not Found")
    with open(os.path.join(_ASSETS, name), "rb") as fh:
        data = fh.read()
    return Response(data, media_type=media, headers={**DESK_HEADERS, "Cache-Control": "public, max-age=300"})
