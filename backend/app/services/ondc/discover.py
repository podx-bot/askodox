"""ONDC inside the ONE discovery pipeline (design section 8.8 / 8.11): started in a thread at the START of
``universal_deals._discover`` and joined at the end with what is left of ``ondc.wait_ms``, so the chat never waits for
ONDC on top of the other sources. Only for a product need, only with a GPS point, only for a viewer the mode lets in."""
from __future__ import annotations

import threading
import time
from typing import Any, Dict, List, Optional, Tuple

from app.services.ondc.config import config

DEFAULT_WAIT_MS, DEFAULT_ROWS = 2500, 12


def _setting(key: str, default: float) -> float:
    try:
        from app.services import platform_settings

        return float(platform_settings.get(key, default))
    except Exception:
        return default


def _pincode(container: Any, demand: Dict[str, Any], lat: float, lng: float) -> str:
    constraints = demand.get("constraints") or {}
    for value in (demand.get("pincode"), constraints.get("pincode"), constraints.get("area_code")):
        digits = "".join(c for c in str(value or "") if c.isdigit())
        if len(digits) == 6:
            return digits
    maps = getattr(container, "google_maps_service", None)
    if maps is None:
        return ""
    try:
        place = maps.reverse_geocode(lat, lng) or {}
    except Exception:
        return ""
    digits = "".join(c for c in str(place.get("pincode") or "") if c.isdigit())
    return digits if len(digits) == 6 else ""


class Runner:
    def __init__(self) -> None:
        self.started = time.monotonic()
        self.result: Dict[str, Any] = {"status": "error", "items": []}
        self.thread: Optional[threading.Thread] = None

    def join(self, wait_ms: float) -> Dict[str, Any]:
        if self.thread is not None:
            left = max(0.0, wait_ms / 1000.0 + 0.4 - (time.monotonic() - self.started))
            self.thread.join(left)
            if self.thread.is_alive():
                return {"status": "slow", "items": []}
        return self.result


def start(container: Any, demand: Dict[str, Any], flags: Dict[str, bool], *, user_id: str,
          service_need: bool) -> Tuple[Optional[Runner], str]:
    """(runner or None, source status when not run)."""
    cfg = config()
    if not cfg.on or not user_id:
        return None, "off"
    if not flags.get("results.ondc", True):
        return None, "disabled"
    constraints = demand.get("constraints") or {}
    if str(demand.get("side") or "").upper() == "OFFER" or service_need \
            or str(constraints.get("condition") or "").lower() == "used" or constraints.get("channel") == "local":
        return None, "not_applicable"
    subject = str(demand.get("subject") or "").strip()
    lat, lng = demand.get("latitude"), demand.get("longitude")
    if not subject:
        return None, "not_applicable"
    if lat is None or lng is None:
        return None, "needs_location"
    try:
        lat, lng = float(lat), float(lng)
    except (TypeError, ValueError):
        return None, "needs_location"
    runner = Runner()
    wait_ms = _setting("ondc.wait_ms", DEFAULT_WAIT_MS)
    limit = int(_setting("ondc.max_rows", DEFAULT_ROWS))

    def run() -> None:
        from app.services.ondc.service import ondc_buyer

        pin = "" if cfg.mode == "mock" else _pincode(container, demand, lat, lng)
        if cfg.real and not pin:
            runner.result = {"status": "needs_location", "items": []}
            return
        try:
            buyer = ondc_buyer(container)
            found = buyer.search(user_id, subject=subject, demand=demand, lat=lat, lng=lng, area_code=pin,
                                 wait_ms=int(wait_ms), limit=limit)
            found["rows"] = [buyer.chat_row(item) for item in found.get("items") or []]
            runner.result = found
        except Exception as error:  # ONDC never breaks discovery
            runner.result = {"status": "error", "items": [], "error": type(error).__name__}

    runner.thread = threading.Thread(target=run, name="ondc-search", daemon=True)
    runner.thread.start()
    return runner, ""


def finish(runner: Optional[Runner], not_run: str) -> Tuple[List[Dict[str, Any]], str, Dict[str, Any]]:
    """(chat rows, source status, trace info)."""
    if runner is None:
        return [], not_run or "off", {}
    result = runner.join(_setting("ondc.wait_ms", DEFAULT_WAIT_MS))
    rows = list(result.get("rows") or [])
    status = str(result.get("status") or "error")
    if status == "ok" and not rows:
        status = "no_results"
    return rows, status, {"not_shown": result.get("not_shown") or {}, "error": result.get("error") or ""}
