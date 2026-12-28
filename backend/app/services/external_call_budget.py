"""Shared cost control for paid external APIs (Brave, Google Places...).

* A small in-process TTL cache so the same query is not paid for twice in a
  few minutes (a follow-up "show me" or a re-render repeats the search).
* Per-provider usage counters (calls, cache hits, errors) for Admin
  analytics. Counters are process-local and reset on deploy -- they report
  real calls made by this process, never estimates.

Only successful, non-empty responses are cached, so a transient provider
failure is retried next time instead of being remembered.
"""
from __future__ import annotations

import threading
import time
from collections import OrderedDict
from typing import Any, Callable

DEFAULT_TTL_SECONDS = 600
MAX_ENTRIES = 512

_lock = threading.Lock()
_cache: "OrderedDict[tuple, tuple[float, Any]]" = OrderedDict()
_usage: dict[str, dict[str, int]] = {}


# Optional durable sink (set at app start): record(provider, calls, cache_hits,
# errors) -> persisted per day so usage survives deploys and is shared by
# every server instance. Failures in the sink never affect the caller.
_sink: Callable[..., None] | None = None


def set_sink(sink: Callable[..., None] | None) -> None:
    global _sink
    _sink = sink


def _bump(provider: str, key: str) -> None:
    """Count one event. Call WITHOUT holding the lock (the durable sink
    writes to the database)."""
    with _lock:
        stats = _usage.setdefault(provider, {"calls": 0, "cache_hits": 0, "errors": 0})
        stats[key] = stats.get(key, 0) + 1
    if _sink is not None:
        try:
            _sink(provider, **{key: 1})
        except Exception:
            pass


# Estimated cost per real call in ₹ (list prices, configurable with the env
# var ASKODOX_API_COST_INR='{"brave": 0.42, ...}'). An estimate, labelled as
# such in Admin -- the provider's bill is the source of truth.
DEFAULT_COST_INR = {
    "brave": 0.42,           # Brave Search API ~ $5 / 1000
    "serper": 0.09,          # Serper ~ $1 / 1000 (prepaid credits; estimate)
    "google_places": 2.70,   # Places Text Search ~ $32 / 1000
    "google_geocode": 0.42,  # Geocoding ~ $5 / 1000
    "google_routes": 0.85,   # Routes with traffic ~ $10 / 1000
    "llm_extract": 0.05,     # small LLM extraction call (varies by model/tokens)
    "similar_items": 0.05,   # nothing-found card: closest items, one small model call (estimate)
    "vision_inspect": 0.25,  # one multimodal inspection call, 1-4 downscaled images (estimate)
}


def cost_table() -> dict[str, float]:
    import json
    import os

    table = dict(DEFAULT_COST_INR)
    try:
        table.update({k: float(v) for k, v in json.loads(os.getenv("ASKODOX_API_COST_INR", "") or "{}").items()})
    except (TypeError, ValueError):
        pass
    return table


class DayLimitReached(ValueError):
    """Today's paid searches are used up: handled like any other "the search company did not answer"."""


# The last brake (full audit, owner 2026-12-28): every paid search / map call passes `cached_call`. Above this many
# rupees in one India day no more is bought; what is kept is still answered. Guests stop earlier, so a stranger can never
# use up what signed-in people need. An estimate from `cost_table`, far above today's real use; env changes it, 0 = off.
DAY_MAX_INR = 5000.0
GUEST_SHARE = 0.4
BRAKED = ("brave", "serper", "google_places", "google_geocode", "google_routes")


def _day_max() -> float:
    import os

    try:
        return max(0.0, float(os.getenv("ASKODOX_SEARCH_DAY_MAX_INR", "") or DAY_MAX_INR))
    except ValueError:
        return DAY_MAX_INR


def _may_buy(provider: str) -> bool:
    price, most = cost_table().get(provider, 0.0), _day_max()
    if provider not in BRAKED or price <= 0 or most <= 0:
        return True
    from app.services.ai_usage_meter import current_user
    from app.services.shared_memory import shared

    paise = max(1, round(price * 100))
    limit = round(most * 100 * (1.0 if current_user() else GUEST_SHARE))
    # 86,400 s windows start at 5:30 in India; good enough for a brake.
    return not shared().add_up("search_paise", "all", paise, 86_400, limit=limit)


def cached_call(provider: str, key: tuple, fetch: Callable[[], Any], *, ttl: int = DEFAULT_TTL_SECONDS,
                cache_if: Callable[[Any], bool] | None = None) -> Any:
    """Return a cached result for (provider, key) or call ``fetch`` once.
    ``cache_if`` keeps provider refusals (e.g. Geocoding REQUEST_DENIED,
    which arrives as HTTP 200) out of the cache, so a fixed key works at once."""
    full_key = (provider, *key)
    now = time.monotonic()
    with _lock:
        hit = _cache.get(full_key)
        if hit is not None and hit[0] > now:
            _cache.move_to_end(full_key)
            cached = True
        else:
            cached = False
    if cached:
        _bump(provider, "cache_hits")
        return hit[1]
    if not _may_buy(provider):
        _bump(provider, "errors")
        _tell_day_limit()
        raise DayLimitReached(f"{provider}: today's limit for paid searches is reached")
    try:
        value = fetch()
    except Exception:
        _bump(provider, "calls")
        _bump(provider, "errors")
        raise
    _bump(provider, "calls")
    if value and (cache_if is None or cache_if(value)):
        with _lock:
            _cache[full_key] = (now + ttl, value)
            while len(_cache) > MAX_ENTRIES:
                _cache.popitem(last=False)
    return value


def _tell_day_limit() -> None:
    from app.services.shared_memory import shared

    if not shared().add_up("paid:told", "search_day", 1, 3600, limit=1):
        print("ASKODOX SEARCH DAY LIMIT reached: no more paid searches today", flush=True)
        shared().put("paid_ceiling", "search_day", {"job": "search_day"}, 6 * 3600)


def record_error(provider: str) -> None:
    _bump(provider, "errors")


def usage_snapshot() -> dict[str, dict[str, int]]:
    with _lock:
        return {name: dict(stats) for name, stats in _usage.items()}


def reset_for_tests() -> None:
    with _lock:
        _cache.clear()
        _usage.clear()
