"""'Something changed in this shop' -- the live refresh channel for open shop pages (owner 2026-12-10, speed fix 5).

An open orders / kitchen / desk page waits on GET /api/pos/businesses/{id}/changes; any write for that shop bumps the
shop here and the page reloads its own data at once, instead of asking every 3-10 s. No order data goes through here.

- One process-wide counter that only goes up: every bump takes the next number, so a shop's version never goes back,
  even after an idle shop is dropped from memory (an unknown shop answers the highest number ever dropped).
- `boot` changes on every server start; a page that sees a new boot reloads once.
- Thread safe: services bump from the request thread pool; waiters live on the event loop and are woken through
  call_soon_threadsafe, about 150 ms later, so the writer's transaction has committed and close bumps are one wake.
- Several processes of the server (owner 2026-12-28, serve.py): the numbers come from the short memory they share, and
  a process with waiting pages looks there five times a second, so a write in one wakes a page held by another.
"""
from __future__ import annotations

import asyncio
import secrets
import threading
from collections import OrderedDict
from typing import Any, Dict, Optional, Set

from app.services import shared_memory

MAX_SHOPS = 5000
WAKE_DELAY_S = 0.15
LOOK_EVERY_S = 0.2


class ShopChanges:
    def __init__(self) -> None:
        self._shared = shared_memory.shared() if shared_memory.many() else None
        # the same word in every process of one start, or a page would think the server restarted at each question
        self.boot = shared_memory.start_word() if self._shared else secrets.token_hex(6)
        self._seen = 0  # newest shared number already told to the waiting pages
        self._looking: Optional[asyncio.Task] = None
        self._lock = threading.Lock()
        self._seq = 0
        self._floor = 0  # highest version among shops dropped from memory
        self._versions: "OrderedDict[str, int]" = OrderedDict()
        self._waiters: Dict[str, Set[asyncio.Future]] = {}
        self._pending: Set[str] = set()
        self._loop: Optional[asyncio.AbstractEventLoop] = None
        self._ending = False

    @property
    def together(self) -> bool:
        """Other processes of the server listen too: a change is written into the shared file (shared_memory.py)."""
        return self._shared is not None

    def version(self, business_id: str) -> int:
        if self._shared is not None:
            return self._shared.bump_of("shop", business_id)
        with self._lock:
            return self._versions.get(business_id, self._floor)

    async def _look(self) -> None:
        """Only while a page waits in this process: which shops changed anywhere on the server?"""
        while self.waiting():
            await asyncio.sleep(LOOK_EVERY_S)
            try:
                for seq, bid in self._shared.bumped_since("shop", self._seen):
                    self._seen = max(self._seen, seq)
                    self._wake(bid)
            except Exception:  # noqa: BLE001 - the page's own safety load still covers a missed look
                pass

    def bump(self, business_id: Any) -> None:
        """Never raises: a write must never fail because the live refresh did."""
        try:
            bid = str(business_id or "").strip()
            if not bid or len(bid) > 80:
                return
            if self._shared is not None:
                self._shared.bump("shop", bid)
                return
            with self._lock:
                self._seq += 1
                self._versions[bid] = self._seq
                self._versions.move_to_end(bid)
                while len(self._versions) > MAX_SHOPS:
                    _, old = self._versions.popitem(last=False)
                    self._floor = max(self._floor, old)
                loop = self._loop
                if loop is None or bid in self._pending or not self._waiters.get(bid):
                    return
                self._pending.add(bid)
            try:
                loop.call_soon_threadsafe(loop.call_later, WAKE_DELAY_S, self._wake, bid)
            except RuntimeError:  # that loop is gone (a test client closed); the next wait sets the new one
                with self._lock:
                    self._pending.discard(bid)
        except Exception:
            pass

    def _wake(self, bid: str) -> None:
        with self._lock:
            self._pending.discard(bid)
            waiters = self._waiters.pop(bid, set())
        for fut in waiters:
            if not fut.done():
                fut.set_result(None)

    async def wait(self, business_id: str, since: int, timeout: float) -> int:
        """The shop's version: at once when it is newer than `since`, else after a bump or `timeout` seconds."""
        loop = asyncio.get_running_loop()
        with self._lock:
            self._loop = loop
            current = self._versions.get(business_id, self._floor) if self._shared is None else self.version(business_id)
            if current > since or timeout <= 0 or self._ending:
                return current
            fut: asyncio.Future = loop.create_future()
            self._waiters.setdefault(business_id, set()).add(fut)
        if self._shared is not None and (self._looking is None or self._looking.done()):
            self._seen = max(self._seen, self._shared.last_bump())
            self._looking = loop.create_task(self._look())
            if self.version(business_id) > since:  # changed between the two looks
                self._wake(business_id)
        try:
            await asyncio.wait_for(asyncio.shield(fut), timeout)
        except asyncio.TimeoutError:
            pass
        finally:
            with self._lock:
                bucket = self._waiters.get(business_id)
                if bucket is not None:
                    bucket.discard(fut)
                    if not bucket:
                        self._waiters.pop(business_id, None)
        return self.version(business_id)

    def end(self) -> None:
        """This process ends: every open wait is answered now and no new one begins (serve.py). One open shop page held
        the old server for 24 s at each new version (full audit 2026-12-28); the page asks the new server by itself."""
        self._ending = True
        self.close()

    def close(self) -> None:
        """Answer every open wait now."""
        with self._lock:
            waiters = [f for bucket in self._waiters.values() for f in bucket]
            self._waiters.clear()
            loop = self._loop
        if loop is None or not waiters:
            return

        def release() -> None:
            for fut in waiters:
                if not fut.done():
                    fut.set_result(None)

        try:
            loop.call_soon_threadsafe(release)
        except RuntimeError:
            pass

    def waiting(self) -> int:
        with self._lock:
            return sum(len(b) for b in self._waiters.values())


_SHARED = ShopChanges()


def shop_changes() -> ShopChanges:
    return _SHARED


def bump(business_id: Any) -> None:
    _SHARED.bump(business_id)
