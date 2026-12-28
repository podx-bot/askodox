"""CAMERA TASKS (owner 2026-12-22, docs/designs/kit-camera-tasks, section 13 is binding): what a camera can do in EVERY
Business Kit, as DATA. One kit = one row (``camera_kits``), one task = one row (``camera_task_library``); the defaults
are the owner's own map of 213 kits (``assets/camera_tasks.json``) and staff change them in the Command Center.

(``camera_jobs`` is another feature: work alerts routed to staff.)

What a row can never weaken, because it is decided here in code:
* ``writes``: work that touches bills, stock, job cards, money or attendance is always ``ask`` (a person's yes first);
* ``ready``: a way of looking that is not built is never shown as working;
* pictures: a fixed camera's picture never goes to an AI where children / patients are, and in a shop with private
  rooms only from a camera the owner picked himself.
"""
from __future__ import annotations

import json
import re
import time
from functools import lru_cache
from pathlib import Path
from typing import Any, Callable, Dict, Iterable, List, Optional

DATA = Path(__file__).resolve().parent.parent / "assets" / "camera_tasks.json"
PLAN_KEYS = ("silver", "gold", "platinum", "diamond")
WRITES = ("report", "alert", "ask")
READY = ("no", "part", "yes")
# A way of looking = an engine (code). ``runs``: eyes = the camera phone's own runner, rack = the shop cameras page,
# ai_page = the camera AI page while it is open, hand = a photo a person takes, none = not built.
WAYS: Dict[str, Dict[str, str]] = {
    "line": {"runs": "eyes", "ready": "yes"},
    "scale": {"runs": "eyes", "ready": "yes", "writes": "ask"},
    "counter": {"runs": "eyes", "ready": "yes", "writes": "ask"},
    "spot": {"runs": "eyes", "ready": "yes"},
    "people": {"runs": "eyes", "ready": "yes"},
    "night": {"runs": "eyes", "ready": "yes"},
    "load": {"runs": "eyes", "ready": "no", "writes": "ask"},
    "rack": {"runs": "rack", "ready": "part"},
    "herd": {"runs": "ai_page", "ready": "part"},
    "aid": {"runs": "ai_page", "ready": "part"},
    "label": {"runs": "hand", "ready": "part", "writes": "ask"},
    "count": {"runs": "hand", "ready": "yes"},
    "paper": {"runs": "hand", "ready": "part", "writes": "ask"},
    "show": {"runs": "hand", "ready": "yes"},
    "condition": {"runs": "hand", "ready": "no", "writes": "ask"},
    "progress": {"runs": "hand", "ready": "no"},
    "pick": {"runs": "none", "ready": "no", "writes": "ask"},
    "estimate": {"runs": "none", "ready": "no", "writes": "ask"},
    "machine": {"runs": "none", "ready": "no"},
}

_SOURCE: Dict[str, Optional[Callable[[], list]]] = {"camera_task_library": None, "camera_kits": None}
_CACHE: Dict[str, Any] = {"at": 0.0, "value": None, "key": None}
CACHE_SECONDS = 30.0


@lru_cache(maxsize=1)
def defaults() -> Dict[str, Any]:
    return json.loads(DATA.read_text(encoding="utf-8"))


def set_source(resource: str, reader: Optional[Callable[[], list]], key: Any = None) -> None:
    """The Command Center rows (routes/platform.py). None = the code defaults only."""
    _SOURCE[resource] = reader
    if reader is None or key != _CACHE["key"]:
        _CACHE.update(at=0.0, value=None, key=key)


def refresh() -> None:
    _CACHE.update(at=0.0, value=None)


def _rows(resource: str) -> List[Dict[str, Any]]:
    reader = _SOURCE.get(resource)
    if reader is None:
        return []
    try:
        return list(reader() or [])
    except Exception:
        return []


def _active(row: Dict[str, Any]) -> bool:
    return not row.get("archived") and str(row.get("status") or "ACTIVE").upper() == "ACTIVE"


def _keys(value: Any) -> List[str]:
    if isinstance(value, str):
        value = re.split(r"[\s,]+", value)
    out: List[str] = []
    for item in value if isinstance(value, (list, tuple)) else []:
        key = str(item).strip().casefold()
        if key and key not in out:
            out.append(key)
    return out


def _task(row: Dict[str, Any], base: Optional[Dict[str, Any]]) -> Optional[Dict[str, Any]]:
    """One library row with the code's floors applied; None when its way is not one ASKODOX has."""
    from app.services.camera_eyes import PLACES

    old = base or {}
    way = str(row.get("way") or old.get("way") or "")
    rule = WAYS.get(way)
    if rule is None:
        return None
    place = str(row.get("place") or old.get("place") or "")
    if rule["runs"] == "eyes" and place not in {p["key"] for p in PLACES.values()}:
        return None  # the camera phone would show it and count nothing
    floor = max((WRITES.index(w) for w in (rule.get("writes"), old.get("writes")) if w in WRITES), default=0)
    asked = str(row.get("writes") or "")
    writes = WRITES[max(floor, WRITES.index(asked) if asked in WRITES else 0)]
    # how ready it is comes from the code only: a seeded row can neither promise too much nor go stale
    ready = READY[min(READY.index(rule["ready"]), READY.index(old.get("ready", rule["ready"])))]
    en = str(row.get("label_en") or old.get("label_en") or row["key"])
    return {"key": row["key"], "te": str(row.get("label_te") or old.get("label_te") or en), "en": en, "way": way,
            "place": place, "look": str(row.get("look") or old.get("look") or "")[:200], "writes": writes,
            "ready": ready, "runs": rule["runs"]}


def _build() -> Dict[str, Dict[str, Any]]:
    data = defaults()
    base = {t["key"]: t for t in data["tasks"]}
    tasks = {k: _task(t, t) for k, t in base.items()}
    kits = {k["key"]: dict(k) for k in data["kits"]}
    for row in _rows("camera_task_library"):
        raw = row.get("data") or {}
        key = str(raw.get("key") or "").strip().casefold()
        if not key:
            continue
        made = _task({**raw, "key": key}, base.get(key)) if _active(row) else None
        if made is None:
            tasks.pop(key, None)
        else:
            tasks[key] = made
    for row in _rows("camera_kits"):
        raw = row.get("data") or {}
        key = str(raw.get("key") or "").strip().casefold()
        if not key:
            continue
        if not _active(row):
            kits.pop(key, None)
            continue
        old = kits.get(key, {"key": key, "tasks": [], "plan": "platinum", "first": False, "see_te": "", "do_te": ""})
        plan = str(raw.get("plan") or old["plan"])
        kits[key] = {**old, "tasks": _keys(raw["tasks"]) if raw.get("tasks") is not None else old["tasks"],
                     "plan": plan if plan in PLAN_KEYS else old["plan"], "first": bool(raw.get("first", old["first"])),
                     "see_te": str(raw.get("see_te") or old["see_te"]), "do_te": str(raw.get("do_te") or old["do_te"])}
    return {"tasks": {k: t for k, t in tasks.items() if t}, "kits": kits}


def _all() -> Dict[str, Dict[str, Any]]:
    now = time.monotonic()
    if _CACHE["value"] is None or now - _CACHE["at"] > CACHE_SECONDS:
        _CACHE["value"], _CACHE["at"] = _build(), now
    return _CACHE["value"]


def library() -> Dict[str, Dict[str, Any]]:
    return _all()["tasks"]


def kit(key: str) -> Optional[Dict[str, Any]]:
    return _all()["kits"].get(str(key or "").strip().casefold())


def tasks_for(subs: Iterable[str], places: Iterable[str] = (), *, no_guess: bool = False,
              private_rooms: bool = False) -> List[Dict[str, Any]]:
    """Every camera task of a shop's kits, the main kit's first, each once.

    ``plan`` = the lowest plan among the shop's kits that list it. ``picture`` = may its picture go to an AI: ``yes``;
    ``picked`` = only from a camera the owner picked himself (private rooms); ``no`` = never (children / patients). A photo
    a person takes on purpose (a pack, a paper) is ``yes``. ``in_plan`` = the camera phone already offers its place."""
    lib = library()
    offered = set(places)
    out: Dict[str, Dict[str, Any]] = {}
    for sub in subs or ():
        row = kit(sub)
        for key in row["tasks"] if row else ():
            if (no_guess or private_rooms) and key in lib and lib[key]["way"] == "counter":
                key = "counter_wait"  # the bill-asking counter is not offered there (camera_eyes.plan_for)
            task = lib.get(key)
            if task is None:
                continue
            if key in out:
                if PLAN_KEYS.index(row["plan"]) < PLAN_KEYS.index(out[key]["plan"]):
                    out[key]["plan"] = row["plan"]
                continue
            picture = "yes" if task["runs"] in ("hand", "none") else "no" if no_guess else \
                "picked" if private_rooms else "yes"
            out[key] = {**task, "kit": row["key"], "plan": row["plan"], "picture": picture,
                        "in_plan": task["runs"] == "eyes" and task["place"] in offered}
    return list(out.values())


def _seed(resources: Any, resource: str, rows: List[Dict[str, Any]], have: set) -> int:
    count = 0
    for data in rows:
        if data["key"] in have:
            continue
        resources.create(resource, {k: v for k, v in data.items() if v not in ("", [], None) and k != "ready"},
                         actor="system:seed", status="ACTIVE")
        count += 1
    return count


def seed_missing(resources: Any) -> int:
    """Rows the Command Center does not have yet, by key (archived ones count as had); staff edits are never touched."""
    data = defaults()
    count = 0
    for resource, rows in (("camera_task_library", data["tasks"]), ("camera_kits", data["kits"])):
        have = {str((r.get("data") or {}).get("key") or "") for r in resources.repo.list(resource, include_archived=True)}
        count += _seed(resources, resource, rows, have)
    return count
