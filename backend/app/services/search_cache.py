"""A short shared memory for chat's live web searches (owner 2026-12-10, speed fix 6).

The same question asked twice in a few minutes ("market holidays", a phone's price, today's gold rate) used to pay
for and wait on the same web search twice. A search result is kept for TTL_S (15 minutes) and the same search at
the same moment runs once (the second caller waits for the first). Only public-looking searches are kept: a query
with a long number (phone, account, order id) or an email address is never stored or shared. Empty answers are not
kept, so a failed search is tried again next time. Things that change by the minute (scores, share prices,
results, launches) are kept only 90 seconds.
"""
from __future__ import annotations

import copy
import datetime as _dt
import hashlib
import re
import threading
import time
from collections import OrderedDict
from typing import Any, Callable, Dict, Iterable, List, Optional, Tuple

TTL_S = 15 * 60
MAX_ITEMS = 400
LIVE_TTL_S = 90
_PRIVATE = re.compile(r"\d{6,}|@|\d[\d\s-]{8,}\d|\b[A-Z]{5}\d{4}[A-Z]\b|\b[A-Z]{2}\s?\d{1,2}\s?[A-Z]{1,3}\s?\d{4}\b",
                      re.IGNORECASE)
# Things that change by the minute (scores, share prices, results, running status, launches): kept only 90 s.
_LIVE_MOVING = re.compile(
    r"\b(score|scores|live|running status|pnr|result|results|sensex|nifty|share price|stock|stocks|bitcoin|crypto|"
    r"btc|launch|launched|release|released|ipl|match|election|counting|breaking)\b|ఫలితాలు|ఫలితం|లైవ్|స్కోర్",
    re.IGNORECASE)
_IST = _dt.timezone(_dt.timedelta(hours=5, minutes=30))

Provider = Callable[[str, int], Iterable[Dict[str, Any]]]


def is_shareable(query: str) -> bool:
    return bool(query) and not _PRIVATE.search(query)


def ttl_for(query: str, default: float) -> float:
    return min(default, LIVE_TTL_S) if _LIVE_MOVING.search(query or "") else default


class SearchCache:
    def __init__(self, provider: Provider, *, ttl_s: float = TTL_S, max_items: int = MAX_ITEMS,
                 clock: Callable[[], float] = time.monotonic,
                 fresh: Optional[Callable[[], bool]] = None) -> None:
        self.provider = provider
        self.fresh = fresh  # False right after a call = the provider answered from an old stored copy: don't keep it
        self.ttl_s = ttl_s
        self.max_items = max_items
        self.clock = clock
        self._lock = threading.Lock()
        self._items: "OrderedDict[Tuple[str, int], Tuple[float, List[Dict[str, Any]]]]" = OrderedDict()
        self._running: Dict[Tuple[str, int], threading.Event] = {}
        self.hits = 0
        self.misses = 0

    def __call__(self, query: str, limit: int) -> List[Dict[str, Any]]:
        clean = " ".join(str(query or "").split())
        if not is_shareable(clean):
            return list(self.provider(query, limit))
        # The key is a hash (the user's words are never kept as text) and carries India's date, so a "today"
        # search never gets yesterday's answer just after midnight.
        day = _dt.datetime.now(_IST).date().isoformat()
        key = (hashlib.sha256(f"{day}|{clean.lower()}".encode("utf-8")).hexdigest(), int(limit))
        ttl = ttl_for(clean, self.ttl_s)
        with self._lock:
            found = self._fresh(key)
            if found is not None:
                self.hits += 1
                return copy.deepcopy(found)
            waiting = self._running.get(key)
            if waiting is None:
                mine = threading.Event()
                self._running[key] = mine
        if waiting is not None:
            # The same search is running right now (the early search beside the planner, or another person): wait
            # for it once. If its answer was not kept (empty, an old copy, an error) search ourselves, at once.
            waiting.wait(timeout=12)
            with self._lock:
                found = self._fresh(key)
                if found is not None:
                    self.hits += 1
                    return copy.deepcopy(found)
            return list(self.provider(query, limit))
        try:
            with self._lock:
                self.misses += 1
            rows = [dict(r) for r in self.provider(query, limit)]
            live = True
            if self.fresh is not None:
                try:
                    live = bool(self.fresh())
                except Exception:
                    live = False
            if rows and live:
                with self._lock:
                    self._items[key] = (self.clock() + ttl, copy.deepcopy(rows))
                    self._items.move_to_end(key)
                    while len(self._items) > self.max_items:
                        self._items.popitem(last=False)
            return rows
        finally:
            with self._lock:
                self._running.pop(key, None)
            mine.set()

    def _fresh(self, key: Tuple[str, int]) -> Optional[List[Dict[str, Any]]]:
        item = self._items.get(key)
        if item is None:
            return None
        if item[0] <= self.clock():
            self._items.pop(key, None)
            return None
        return item[1]
