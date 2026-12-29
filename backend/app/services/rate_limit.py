"""Tiny in-process rate limiter for public (no sign-in) endpoints.

A sliding window per client key. The client key is the address Railway's edge saw (``X-Real-IP``, which the
edge sets itself), never the FIRST ``X-Forwarded-For`` value: a caller writes that one, so a new made-up value per
request used to slip past every limit (owner 2026-12-06 security check). Requests that come through our own website
proxy (askodox.com Caddy) carry the visitor's address in ``X-ASKODOX-Client-IP`` -- trusted only together with the
shared ``ASKODOX_PROXY_KEY``.
Protects paid external APIs behind /deals/discover and /api/discover/*
from abuse. The counts live in `shared_memory`: one process keeps them itself, several
processes of the server count together (owner 2026-12-28).
"""
from __future__ import annotations

import hmac
import ipaddress
import os
import time
from typing import Dict, Optional

from fastapi import HTTPException, Request

from app.services.shared_memory import shared


# Calls that name a visitor but do not carry our key: the website works without the shared key, and then all its visitors
# count as ONE person for every limit. Counted here in this process only, no address kept; the owner's alerts read `site_key`.
NOT_BELIEVED = 5  # so many in an hour, before anybody is told
_unkeyed = {"since": 0.0, "n": 0}
_believed = {"told": 0.0}


def _with_our_key() -> None:
    """The website's calls carry the right key: whoever else names a visitor without it is no website of ours."""
    now = time.monotonic()
    if not _believed["told"] or now - _believed["told"] > 300:
        _believed["told"] = now
        shared().put("site_key", "believed", 1, 3600)


def _not_believed(*, server: bool, site: bool) -> None:
    now = time.monotonic()
    if not _unkeyed["since"] or now - _unkeyed["since"] > 3600:
        _unkeyed.update(since=now, n=0)
    _unkeyed["n"] += 1
    if _unkeyed["n"] == NOT_BELIEVED:
        shared().put("site_key", "site", {"server": server, "site": site}, 3 * 3600)


def site_key() -> Optional[Dict[str, bool]]:
    """Which side lacks the shared key ({"server", "site"} = has one), or None while the website's calls are believed (a
    stranger who only writes the visitor's line into his own calls makes no alert)."""
    return None if shared().get("site_key", "believed") else shared().get("site_key", "site")


def client_key(request: Request) -> str:
    return _one_line(_address(request))


def _one_line(address: str) -> str:
    """One home or phone line on IPv6 owns billions of addresses (a /64): all of them are one caller."""
    if ":" not in address:
        return address
    try:
        full = ipaddress.ip_address(address.split("%", 1)[0])
    except ValueError:
        return address
    if full.ipv4_mapped is not None:
        return str(full.ipv4_mapped)
    return str(ipaddress.ip_network((full, 64), strict=False))


def _address(request: Request) -> str:
    headers = getattr(request, "headers", {})
    visitor = (headers.get("x-askodox-client-ip") or "").strip()[:64]
    if visitor:
        proxy_key = os.getenv("ASKODOX_PROXY_KEY", "").strip()
        sent = (headers.get("x-askodox-proxy-key") or "").strip()
        if sent and proxy_key and hmac.compare_digest(sent.encode(), proxy_key.encode()):
            _with_our_key()
            return visitor
        _not_believed(server=bool(proxy_key), site=bool(sent))
    real = (headers.get("x-real-ip") or "").strip()[:64]
    if real:
        return real
    # No edge header (local runs, tests): the LAST forwarded hop is the one our nearest proxy added.
    hops = [part.strip() for part in (headers.get("x-forwarded-for") or "").split(",") if part.strip()]
    if hops:
        return hops[-1][:64]
    client = getattr(request, "client", None)
    return client.host if client else "unknown"


def visitor_tag(request: Request) -> str:
    """The caller's address as a tag that says nothing about it, or "" when the address is not really the visitor's (our
    website passed the call on without the shared key: then everybody would look like one person)."""
    headers = getattr(request, "headers", {})
    address = client_key(request)
    if (headers.get("x-askodox-client-ip") or "").strip() and _one_line(headers["x-askodox-client-ip"].strip()[:64]) != address:
        return ""
    from app.services.person_ref import ref

    return ref(address, "visitor") if address != "unknown" else ""


TOO_MANY = "Too many requests -- please wait a moment and try again"


def check_key(key: str, bucket: str, *, limit: int, window_seconds: int = 60, words: str = TOO_MANY) -> None:
    """Like ``check`` but for a known person (signed-in user id) instead of an address."""
    _check((bucket, f"k:{key}"), limit, window_seconds, words)


def _check(key: tuple[str, str], limit: int, window_seconds: int, words: str = TOO_MANY) -> None:
    _, over = shared().count(f"rate:{key[0]}", key[1], window_seconds, limit=limit)
    if over:
        raise HTTPException(status_code=429, detail=words)


def check(request: Request, bucket: str, *, limit: int, window_seconds: int = 60) -> None:
    """Raise 429 when this client exceeded ``limit`` calls in the window."""
    _check((bucket, client_key(request)), limit, window_seconds)


def within(request: Request, bucket: str, *, limit: int, window_seconds: int = 86_400) -> bool:
    """Counts one more and tells whether it is still inside ``limit``: for notes that are simply not written any more
    (the caller is not refused, an app that only reports a tap has nothing to do with an error)."""
    return not shared().count(f"rate:{bucket}", client_key(request), window_seconds, limit=limit)[1]


def blocked(request: Request, bucket: str, *, limit: int, window_seconds: int = 60) -> bool:
    """True when the client already reached ``limit`` in the window (no hit recorded)."""
    return shared().count(f"rate:{bucket}", client_key(request), window_seconds, limit=limit, add=False)[1]


def hit(request: Request, bucket: str) -> None:
    shared().count(f"rate:{bucket}", client_key(request), 86_400)


def reset_for_tests() -> None:
    _unkeyed.update(since=0.0, n=0)
    _believed.update(told=0.0)
    shared().clear()
