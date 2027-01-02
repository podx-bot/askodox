"""Shop link APIs + public pages (see ``app/services/shop_links.py``).

Owner / manager: ``GET|PUT /api/pos/businesses/{id}/link``, ``GET .../link/check?slug=``, ``GET .../link/stats``
(only the OWNER may PUT). Public (no sign-in, rate-limited): ``/s/{slug}`` (shop page), ``/s/{slug}/order``
(the menu form -> WhatsApp page / app page), ``/s/{slug}/go/{kind}`` (counted redirects to https targets),
``POST /s/{slug}/c/{kind}`` (``ping`` counts for call / UPI taps), ``POST /s/{slug}/order`` (order into the shop's
app, or the WhatsApp page), ``/s/{slug}/o/{token}`` (the customer's order status) + ``POST .../cancel``. Proxied on askodox.com (website Caddyfile).
"""
from __future__ import annotations

import time
from typing import Any, Dict, Optional
from urllib.parse import quote

from fastapi import APIRouter, Depends, Request, Response
from fastapi.responses import HTMLResponse, RedirectResponse
from starlette.datastructures import FormData
from pydantic import BaseModel, Field

from app.api.read_first import whole_form
from app.api.routes.pos import _call, _store, _user
from app.services.pos_store import PosError
from app.services import item_reels, rate_limit, shop_seo, small_picture, turn_view
from app.services import shop_link_pages as pages
from app.services.shop_links import ShopLinks

router = APIRouter(prefix="/api/pos", tags=["Shop link"])
page_router = APIRouter(tags=["Shop link pages"])

CSP = ("default-src 'self'; img-src 'self' https: data:; style-src 'unsafe-inline'; script-src 'none'; "
       "connect-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'")
HEADERS = {"Content-Security-Policy": CSP, "Cache-Control": "no-store", "Referrer-Policy": "strict-origin-when-cross-origin",
           "X-Robots-Tag": "noindex"}


def links(request: Request) -> ShopLinks:
    from app.api.routes.payment_methods import payment_methods
    from app.api.routes.pos_frontdesk import _desk

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "shop_links", None)
    if existing is None or existing.store is not store:
        methods = payment_methods(container)

        def menu(conn, business_id: str):
            return _desk(request)._menu(conn, business_id)

        def upi(owner: str) -> Optional[Dict[str, Any]]:
            try:
                found = methods.pay_to(owner, amount=None, note="ASKODOX shop link", reference="shoplink")
            except Exception:
                return None
            first = next((m for m in found if m.get("kind") == "upi" and m.get("upi_link")), None)
            return {"upi_id": first["upi_id"], "payee_name": first.get("payee_name") or "", "upi_link": first["upi_link"]} if first else None

        existing = ShopLinks(store, menu=menu, upi=upi, desk=lambda: _desk(request))
        try:
            container.shop_links = existing
        except Exception:
            pass
    if getattr(existing, "pack_notify", None) is None:
        from app.api.routes.pos_pack_check import pack_check

        existing.pack_notify = pack_check(request).notify  # "no" to a packing photo reaches the shop
    return existing


class LinkIn(BaseModel):
    slug: str = Field(default="", max_length=40)
    enabled: Optional[bool] = None
    show_menu: Optional[bool] = None
    show_prices: Optional[bool] = None
    show_call: Optional[bool] = None
    show_map: Optional[bool] = None
    show_pay: Optional[bool] = None
    show_google: Optional[bool] = None
    offer: Optional[str] = Field(default=None, max_length=200)
    about: Optional[str] = Field(default=None, max_length=300)
    color: Optional[str] = Field(default=None, max_length=20)
    whatsapp: Optional[str] = Field(default=None, max_length=20)


@router.get("/businesses/{business_id}/link")
def get_link(business_id: str, request: Request) -> dict:
    return _call(links(request).get, business_id, _user(request, "shoplink", 120))


@router.get("/businesses/{business_id}/link/check")
def check_link(business_id: str, slug: str, request: Request) -> dict:
    return _call(links(request).check_slug, business_id, _user(request, "shoplink", 120), slug)


@router.get("/businesses/{business_id}/link/stats")
def link_stats(business_id: str, request: Request) -> dict:
    return _call(links(request).stats, business_id, _user(request, "shoplink", 120))


@router.put("/businesses/{business_id}/link")
def save_link(business_id: str, body: LinkIn, request: Request) -> dict:
    data = {k: v for k, v in body.model_dump().items() if v is not None}
    return _call(links(request).save, business_id, _user(request, "shoplink-save", 30), data)


class InstalledIn(BaseModel):
    slug: str = Field(max_length=40)


@router.post("/shop-links/installed")
def link_installed(body: InstalledIn, request: Request) -> dict:
    """Phase 2 (owner 2026-11-25): the app tells, ONCE per install, that it came from a shop's link (Play install
    referrer ``utm_source=shop_link&utm_campaign=<slug>``): the shop's install count goes up and the app opens that
    shop. No person is stored -- only the number."""
    rate_limit.check(request, "shoplink-installed", limit=6)
    return links(request).installed(body.slug)


@router.get("/shop-links/open")
def link_opened(slug: str, request: Request) -> dict:
    """The app asks which shop a tapped ``askodox.com/s/<slug>`` is. Nothing but what the public page shows; no person."""
    rate_limit.check(request, "shoplink-open", limit=60)
    return links(request).opened(slug[:40])


# ---------------------------------------------------------------------- public pages
def _page_or_redirect(request: Request, slug: str, suffix: str = ""):
    service = links(request)
    found = service.resolve(slug)
    if found.get("moved"):
        return None, RedirectResponse(f"/s/{found['moved']}{suffix}", status_code=301)
    page = service.public(slug) if found.get("business_id") else None
    if page is None:
        return None, HTMLResponse(pages.missing_html(off=bool(found.get("off"))), status_code=404, headers=HEADERS)
    return page, None


_SITEMAP: Dict[str, Any] = {"at": 0.0, "xml": ""}


@page_router.get("/s/sitemap.xml")
def shop_sitemap(request: Request):
    """The shop pages a search engine may list (shop_seo.may_show); made again once an hour."""
    rate_limit.check(request, "shoplink-sitemap", limit=30)
    if not _SITEMAP["xml"] or time.monotonic() - _SITEMAP["at"] > 3600:
        _SITEMAP.update(xml=shop_seo.sitemap(links(request)), at=time.monotonic())
    return Response(_SITEMAP["xml"], media_type="application/xml", headers={"Cache-Control": "public, max-age=3600"})


@page_router.get("/s/{slug}", response_class=HTMLResponse)
def shop_page(slug: str, request: Request):
    rate_limit.check(request, "shoplink-page", limit=120)
    page, other = _page_or_redirect(request, slug)
    if other is not None:
        return other
    links(request).count(page["business_id"], "view")
    from app.api.routes.pos_print_web import ready as print_ready

    # QR print (owner 2026-12-13): a print shop (rates + the owner's UPI, flag on) gets the big "send a file" button
    page["print_ok"] = page["status"] == "open" and print_ready(request, page["business_id"])
    found = {k: v for k, v in HEADERS.items() if k != "X-Robots-Tag"} if shop_seo.may_show(page) else HEADERS
    return HTMLResponse(pages.shop_html(page), headers=found)


@page_router.get("/s/{slug}/order", response_class=HTMLResponse)
def shop_order(slug: str, request: Request):
    rate_limit.check(request, "shoplink-order", limit=30)
    page, other = _page_or_redirect(request, slug, "/order?" + str(request.url.query) if request.url.query else "/order")
    if other is not None:
        return other
    params = request.query_params
    quantities = {key[2:]: value for key, value in params.items() if key.startswith("q_")}
    service = links(request)
    order = service.order(page, quantities, params.get("name", ""), params.get("note", ""))
    via = params.get("via", "wa")
    if via == "app":
        service.count(page["business_id"], "order_app")
        return HTMLResponse(pages.app_html(page, order), headers=HEADERS)
    if not order["lines"]:
        return HTMLResponse(pages.shop_html(page, error="ఏమీ ఎంచుకోలేదు — ఐటమ్ పక్కన ఎన్ని కావాలో రాయండి."), headers=HEADERS)
    service.count(page["business_id"], "order_wa")
    return HTMLResponse(pages.after_html(page, order), headers=HEADERS)


def _order_error(exc: PosError) -> str:
    """The front desk's refusals in the customer's words (its own text is English)."""
    return {
        "too_many": "ఈ ఫోన్ నంబర్‌తో ఈ షాప్‌లో ఇప్పటికే 3 ఆర్డర్లు నడుస్తున్నాయి — ఒకటి అయ్యాక మళ్లీ పంపండి.",
        "unavailable": "ఒక ఐటమ్ ఇప్పుడే అయిపోయింది — దాన్ని తీసేసి మళ్లీ పంపండి.",
        "items": "ఏమీ ఎంచుకోలేదు — ఐటమ్ పక్కన ఎన్ని కావాలో రాయండి.",
        "shop": "ఈ షాప్ ఇప్పుడు తెరిచి లేదు.",
        "address": "డెలివరీకి చిరునామా రాయండి.",
        "qty": "ఎన్ని కావాలో 1 నుండి 50 లోపు రాయండి.",
    }.get(exc.code, str(exc.message))


@page_router.post("/s/{slug}/order", response_class=HTMLResponse)
def shop_order_send(slug: str, request: Request, sent: FormData = Depends(whole_form)):
    """The menu form (POST): "ఆర్డర్ పంపు" -> an order in the shop's ASKODOX app (Live orders) and the customer's own
    status page; "WhatsApp లో" -> the ready WhatsApp message page (nothing is saved)."""
    rate_limit.check(request, "shoplink-send", limit=6)
    page, other = _page_or_redirect(request, slug)
    if other is not None:
        return other
    form = {key: value for key, value in sent.items() if isinstance(value, str)}
    service = links(request)
    if form.get("via") == "wa":
        quantities = {key[2:]: value for key, value in form.items() if key.startswith("q_")}
        order = service.order(page, quantities, form.get("name", ""), form.get("note", ""))
        if not order["lines"]:
            return HTMLResponse(pages.shop_html(page, error="ఏమీ ఎంచుకోలేదు — ఐటమ్ పక్కన ఎన్ని కావాలో రాయండి.",
                                                values=form), headers=HEADERS)
        service.count(page["business_id"], "order_wa")
        return HTMLResponse(pages.after_html(page, order), headers=HEADERS)
    try:
        placed = service.place_order(page, form, rate_limit.visitor_tag(request))
    except PosError as exc:
        return HTMLResponse(pages.shop_html(page, error=_order_error(exc), values=form), status_code=200, headers=HEADERS)
    return RedirectResponse(f"/s/{page['slug']}/o/{placed['token']}", status_code=303, headers={"Cache-Control": "no-store"})


@page_router.get("/s/{slug}/o/{token}", response_class=HTMLResponse)
def shop_order_status(slug: str, token: str, request: Request):
    rate_limit.check(request, "shoplink-status", limit=60)
    page, other = _page_or_redirect(request, slug, f"/o/{token}")
    if other is not None:
        return other
    view = links(request).order_status(page, token)
    if view is None:
        return HTMLResponse(pages.missing_html(), status_code=404, headers=HEADERS)
    if view.get("print"):  # QR print: the pay box needs the owner-UPI request with the exact paise
        from app.api.routes.pos_print_web import with_pay
        from app.services.print_web_pages import lang_of, order_html

        view = with_pay(request, page, token, view)
        return HTMLResponse(order_html(page, view, token, lang_of(request)), headers=HEADERS)
    from app.api.routes.order_care import engine as care_engine

    care = care_engine(request)
    view["care_kinds"] = care.kinds(view) if care.allow(view.pop("care_user", "")) else []
    view["care_tickets"] = care.tickets(view["id"])
    return HTMLResponse(pages.status_html(page, view, token, care=request.query_params.get("care") == "1", told=request.query_params.get("told") == "1",
                                          refused=request.query_params.get("no") or ""), headers=HEADERS)


@page_router.post("/s/{slug}/o/{token}/cancel")
def shop_order_cancel(slug: str, token: str, request: Request):
    rate_limit.check(request, "shoplink-send", limit=6)
    page, other = _page_or_redirect(request, slug)
    if other is not None:
        return other
    try:
        links(request).cancel_order(page, token)
    except PosError:
        pass  # already accepted: the status page says so
    return RedirectResponse(f"/s/{page['slug']}/o/{token}", status_code=303, headers={"Cache-Control": "no-store"})


@page_router.post("/s/{slug}/o/{token}/paid-first")
def shop_order_said_paid(slug: str, token: str, request: Request):
    """"కట్టాను" on a pay-first order (customer without the app): the shop is asked to check."""
    rate_limit.check(request, "shoplink-send", limit=6)
    page, other = _page_or_redirect(request, slug)
    if other is not None:
        return other
    try:
        links(request).said_paid(page, token)
    except PosError:
        pass  # nothing to pay any more: the status page says so
    return RedirectResponse(f"/s/{page['slug']}/o/{token}", status_code=303, headers={"Cache-Control": "no-store"})


@page_router.post("/s/{slug}/o/{token}/pack")
def shop_order_pack_answer(slug: str, token: str, request: Request, form: FormData = Depends(whole_form)):
    """అవును / కాదు to the packing photo, from the order page (customer without the app)."""
    rate_limit.check(request, "shoplink-send", limit=6)
    page, other = _page_or_redirect(request, slug)
    if other is not None:
        return other
    try:
        links(request).pack_answer(page, token, str(form.get("yes") or "") == "1")
    except PosError:
        pass  # already answered: the page says so
    return RedirectResponse(f"/s/{page['slug']}/o/{token}", status_code=303, headers={"Cache-Control": "no-store"})


@page_router.get("/s/{slug}/o/{token}/pack/{pid}")
def shop_order_pack_photo(slug: str, token: str, pid: str, request: Request) -> Response:
    rate_limit.check(request, "shoplink-photo", limit=600)
    page, other = _page_or_redirect(request, slug)
    if other is not None:
        return other
    found = links(request).pack_photo(page, token, pid)
    if found is None:
        return Response(status_code=404)
    return Response(found[0], media_type=found[1], headers={"Cache-Control": "private, max-age=600"})


@page_router.get("/s/{slug}/p/{product_id}")
def shop_item_photo(slug: str, product_id: str, request: Request) -> Response:
    """One menu item's own photo for the public page (phase 2); the shop's menu must be shown on its link.
    The page draws it 56 points wide, so the small copy is sent (full audit 2026-12-28)."""
    rate_limit.check(request, "shoplink-photo", limit=600)
    found = links(request).photo(slug, product_id[:80])
    if found is None:
        return Response(status_code=404)
    image, mime = small_picture.tile(found[0], small_picture.TILE)
    return Response(content=image, media_type=mime if mime in ("image/png", "image/jpeg") else "image/jpeg",
                    headers={"Cache-Control": "public, max-age=3600", "X-Content-Type-Options": "nosniff"})


@page_router.get("/s/{slug}/v/{product_id}")
def shop_item_clip(slug: str, product_id: str, request: Request) -> Response:
    """One menu item's own short reel from the shop video (owner 2026-12-04); the menu must be shown on the link."""
    rate_limit.check(request, "shoplink-clip", limit=120)
    shop_links = links(request)
    clip = shop_links.clip(slug, product_id[:80])
    answer = item_reels.shown(shop_links.store.db_path, clip, request, {
        "Cache-Control": "public, max-age=3600", "X-Content-Type-Options": "nosniff"}) if clip is not None else None
    return answer or Response(status_code=404)


def _turn(request: Request, slug: str, product_id: str) -> Any:
    from app.api.routes.turn_view import views

    rate_limit.check(request, "shoplink-turn", limit=600)
    return views(request).row(links(request).turn(slug, product_id[:80]))


@page_router.get("/s/{slug}/360/{product_id}")
def shop_item_turn(slug: str, product_id: str, request: Request) -> Response:
    """One menu item seen from all sides (owner 2026-12-31): the one page of a link that has a script of its own."""
    row = _turn(request, slug, product_id)
    if row is None:
        return Response(status_code=404)
    return HTMLResponse(turn_view.page(row, f"/s/{quote(slug)}/360/{quote(product_id)}"), headers={**HEADERS, "Content-Security-Policy": turn_view.CSP})


@page_router.get("/s/{slug}/360/{product_id}/{name}.webp")
def shop_item_turn_picture(slug: str, product_id: str, name: str, request: Request) -> Response:
    row = _turn(request, slug, product_id)
    answer = turn_view.picture(links(request).store.db_path, row, name) if row is not None else None
    return answer or Response(status_code=404)


@page_router.get("/s/{slug}/go/{kind}")
def shop_go(slug: str, kind: str, request: Request):
    """Counted taps that leave for an https page: the app (Play), follow / join (Play), map, a WhatsApp chat."""
    rate_limit.check(request, "shoplink-go", limit=60)
    page, other = _page_or_redirect(request, slug, f"/go/{kind}")
    if other is not None:
        return other
    target = ""
    if kind in ("app", "follow"):
        target = page["play"]
    elif kind == "join":
        target = page["join"]
    elif kind == "drive":  # owner 2026-12-01: the general driver / delivery partner join (0% commission)
        from app.services.outside_apps import JOIN_PLAY

        target = JOIN_PLAY
    elif kind == "map" and page.get("pin"):  # a small town's address in words is often not found by a search
        target = "https://www.google.com/maps/dir/?api=1&destination={},{}".format(*page["pin"])
    elif kind == "map" and page.get("address"):
        target = "https://www.google.com/maps/search/?api=1&query=" + quote(f"{page['name']}, {page['address']}", safe="")
    elif kind == "chat" or kind == "wa":
        kind = "chat"
        if page.get("whatsapp"):
            text = f"నమస్తే {page['name']} 🙏 ASKODOX లింక్ చూసి మెసేజ్ చేస్తున్నాను.\n{page['url']}"
            target = f"https://wa.me/91{page['whatsapp']}?text={quote(text, safe='')}"
    if not target:
        return RedirectResponse(f"/s/{page['slug']}", status_code=302)
    links(request).count(page["business_id"], kind)
    return RedirectResponse(target, status_code=302, headers={"Cache-Control": "no-store"})


@page_router.post("/s/{slug}/c/{kind}")
def shop_ping(slug: str, kind: str, request: Request) -> Response:
    """The ``ping`` of a call / UPI link (no script on the page): counted, nothing else."""
    rate_limit.check(request, "shoplink-ping", limit=60)
    service = links(request)
    found = service.resolve(slug)
    if found.get("business_id") and kind in ("call", "pay"):
        service.count(found["business_id"], kind)
    return Response(status_code=204)
