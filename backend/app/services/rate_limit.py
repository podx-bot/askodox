"""Tiny in-process rate limiter for public (no sign-in) endpoints.

A sliding window per client key. The client key is the address Railway's edge saw (``X-Real-IP``, which the
edge sets itself), never the FIRST ``X-Forwarded-For`` value: a caller writes that one, so a new made-up value per
request used to slip past every limit (owner 2026-12-06 security check). Requests that come through our own website
proxy (askodox.com Caddy) carry the visitor's address in ``X-ASKODOX-Client-IP`` -- trusted only together with the
shared ``ASKODOX_PROXY_KEY``.
Protects paid external APIs behind /deals/discover and /api/discover/*
from abuse. Process-local by design (like the API cache); a shared store
can replace it without changing callers.
"""
from __future__ import annotations

import hmac
import os
import threading
import time
from collections import defaultdict, deque

from fastapi import HTTPException, Request

_lock = threading.Lock()
_hits: dict[tuple[str, str], deque] = defaultdict(deque)


_MAX_KEYS = 50_000  # old empty windows are dropped past this many keys (memory stays bounded)


def client_key(request: Request) -> str:
    proxy_key = os.getenv("ASKODOX_PROXY_KEY", "").strip()
    if proxy_key:
        sent = (request.headers.get("x-askodox-proxy-key") or "").strip()
        visitor = (request.headers.get("x-askodox-client-ip") or "").strip()[:64]
        if sent and visitor and hmac.compare_digest(sent, proxy_key):
            return visitor
    real = (request.headers.get("x-real-ip") or "").strip()[:64]
    if real:
        return real
    # No edge header (local runs, tests): the LAST forwarded hop is the one our nearest proxy added.
    hops = [part.strip() for part in (request.headers.get("x-forwarded-for") or "").split(",") if part.strip()]
    if hops:
        return hops[-1][:64]
    return request.client.host if request.client else "unknown"


def _prune(now: float) -> None:
    if len(_hits) <= _MAX_KEYS:
        return
    for key in [k for k, v in _hits.items() if not v or now - v[-1] > 86_400]:
        del _hits[key]


def check_key(key: str, bucket: str, *, limit: int, window_seconds: int = 60) -> None:
    """Like ``check`` but for a known person (signed-in user id) instead of an address."""
    _check((bucket, f"k:{key}"), limit, window_seconds)


def _check(key: tuple[str, str], limit: int, window_seconds: int) -> None:
    now = time.monotonic()
    with _lock:
        _prune(now)
        hits = _hits[key]
        while hits and now - hits[0] > window_seconds:
            hits.popleft()
        if len(hits) >= limit:
            raise HTTPException(status_code=429, detail="Too many requests -- please wait a moment and try again")
        hits.append(now)


def check(request: Request, bucket: str, *, limit: int, window_seconds: int = 60) -> None:
    """Raise 429 when this client exceeded ``limit`` calls in the window."""
    _check((bucket, client_key(request)), limit, window_seconds)


def blocked(request: Request, bucket: str, *, limit: int, window_seconds: int = 60) -> bool:
    """True when the client already reached ``limit`` in the window (no hit recorded)."""
    key = (bucket, client_key(request))
    now = time.monotonic()
    with _lock:
        hits = _hits[key]
        while hits and now - hits[0] > window_seconds:
            hits.popleft()
        return len(hits) >= limit


def hit(request: Request, bucket: str) -> None:
    with _lock:
        _hits[(bucket, client_key(request))].append(time.monotonic())


def reset_for_tests() -> None:
    with _lock:
        _hits.clear()
