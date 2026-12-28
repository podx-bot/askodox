"""A new version looks at itself once before it says "I am healthy" (full audit 2026-12-28).

/health only said "the program runs". A version whose shop pages answered with an error passed Railway's look, replaced
the good one and stayed until somebody phoned. Now, at the start of the first process:

* the stores of the shop's books are made here, so new tables and columns are added BEFORE the first bill, not during it;
* three pages are read inside the program (flags, one file, the shop list with a sign-in made on the spot);
* until that passed /health answers 503 with the same keys as always; afterwards it answers from memory, never from the
  database (Railway keeps asking a running server and restarts it when it does not answer).

What fails is tried again and again, so a database that was only busy heals by itself. ``MUST`` = without this no bill
can be made: it holds /health back. ``ALSO`` = everything else that adds tables or columns: only told in the log, one
broken corner never keeps the whole server away from everybody.

/health is held back for ``HOLD_S`` at most. The disk belongs to one version at a time, so Railway stops the old version
BEFORE this one is well: a new one that never says "healthy" would leave nothing at all, no chat and no sign-in either. So
when it still fails after that, people are let in, /health names under "wrong" what is broken, and the watch after a
deploy (tool/live_check.py) brings the last good version back.

Runs only under serve.py (its first process) or with ASKODOX_START_CHECK=yes. ASKODOX_START_CHECK=no = never;
=tell = look and write it in the log, but never hold /health back; =hold = never let people in before it passed.
"""
from __future__ import annotations

import asyncio
import importlib
import os
import time
from types import SimpleNamespace
from typing import Any, Callable, Dict, List, Tuple

LOOKS = 60  # how often it is tried before it only tries slowly
AGAIN_AFTER_S = 2.0
SLOWLY_S = 20.0
HOLD_S = 75.0  # with the copy of the database before it (before_start.py) it still fits into Railway's healthcheckTimeout
READ_WITHIN_S = 15.0
NOBODY = "app-start-check"  # signs in for one read of an empty shop list; no account, nothing is written

# module, name, how it is made: request = f(request), container = f(container), db = C(path), store = C(books),
# both = C(path, books)
Part = Tuple[str, str, str]
_POS, _DESK, _WORK = "app.api.routes.pos", "app.api.routes.pos_frontdesk", "app.api.routes.pos_work"
MUST: Tuple[Part, ...] = (
    (_POS, "_store", "request"), (_POS, "_restaurant", "request"), (_POS, "_purchases", "request"),
    (_POS, "_payment_alerts", "request"), (_DESK, "_desk", "request"), (_DESK, "_bills", "request"))
ALSO: Tuple[Part, ...] = (
    (_DESK, "_att", "request"), (_DESK, "_watch", "request"), (_DESK, "_dues_with_auto", "request"),
    (_POS, "_crm", "request"), (_POS, "_online", "request"), (_POS, "_selfshop", "request"),
    (_POS, "_advances", "request"), (_POS, "_payment_providers", "request"), (_POS, "_agents", "request"),
    (_WORK, "_bookings", "request"), (_WORK, "_jobs", "request"), (_WORK, "_monthly", "request"),
    (_WORK, "_terms", "request"), (_WORK, "_school", "request"), (_WORK, "_seats", "request"),
    ("app.api.routes.platform", "platform", "container"), ("app.api.routes.growth", "growth", "container"),
    ("app.api.routes.ai_credits", "ai_credits", "container"), ("app.api.routes.studio", "studio", "container"),
    ("app.api.routes.notices", "_service", "request"),
    ("app.services.pos_delivery_jobs", "PosDeliveryJobs", "store"), ("app.services.pos_returns", "PosReturns", "store"),
    ("app.services.change_money", "ChangeMoney", "store"), ("app.services.counter_camera", "CounterCamera", "store"),
    ("app.services.shop_cameras", "ShopCameras", "both"), ("app.services.camera_eyes", "CameraEyes", "both"),
    ("app.services.camera_jobs", "CameraJobs", "both"), ("app.services.delivery_jobs", "DeliveryJobs", "db"),
    ("app.services.dispatch", "Dispatcher", "db"), ("app.services.billing", "BillingStore", "db"),
    ("app.services.app_calls", "AppCalls", "db"), ("app.services.reel_machine", "ReelMachine", "db"),
    ("app.services.answer_library", "AnswerLibrary", "db"), ("app.services.comms", "Outbox", "db"))
READS: Tuple[Tuple[str, bool], ...] = (("/api/flags", False), ("/api/app-files/camera-ai-models-NOTICE.txt", False),
                                       ("/api/pos/businesses", True))

_clock: Callable[[], float] = time.monotonic
_now: Dict[str, Any] = {"state": "", "failed": [], "began": 0.0, "corners": []}  # state "" = no look is made in this process


def state() -> str:
    return str(_now["state"])


def failed() -> List[str]:
    if _now["state"] == "looking" and not _now["failed"] and _held_long():
        return ["start-check:not-finished"]
    return list(_now["failed"])


def check() -> Any:
    """For ops_alerts.py: the owner hears of a new version that is not whole, not only the log."""
    from app.services.ops_alerts import Found

    wrong, corners = failed(), list(_now["corners"])
    found = []
    if wrong:
        found.append(Found("start:server", "red", "కొత్త server version లో తప్పు ఉంది: " + ", ".join(wrong),
                           "Railway -> Deployments -> ముందున్న మంచి version -> Rollback. Claude కి ఈ పేరు చెప్పండి."))
    elif corners:
        found.append(Found("start:server", "orange", "కొత్త server version లో ఒక భాగం పని చేయట్లేదు: " + ", ".join(corners),
                           "మిగతావన్నీ పని చేస్తున్నాయి. Claude కి ఈ పేరు చెప్పండి, సరిచేస్తుంది."))
    return found, lambda key: _now["state"] != "looking" or bool(wrong)


def _held_long() -> bool:
    return _clock() - _now["began"] >= HOLD_S


def ready() -> bool:
    """What /health says. From memory, always at once."""
    if _now["state"] in ("", "passed") or _wish() == "tell":
        return True
    return _wish() != "hold" and _held_long()


def _wish() -> str:
    return os.getenv("ASKODOX_START_CHECK", "").strip().lower()


def wanted() -> bool:
    from app.services.shared_memory import ENV_ROLE, first_process

    if _wish() in ("no", "off", "0"):
        return False
    return first_process() and (_wish() in ("yes", "tell", "hold", "1") or bool(os.getenv(ENV_ROLE)))


def _make(container: Any, app: Any, part: Part) -> None:
    module, name, how = part
    maker = getattr(importlib.import_module(module), name)
    path = container.settings.database_path
    if how == "request":
        maker(SimpleNamespace(app=app, state=SimpleNamespace()))
    elif how == "container":
        maker(container)
    elif how == "db":
        maker(path)
    else:
        books = importlib.import_module(_POS)._store(SimpleNamespace(app=app))
        maker(books) if how == "store" else maker(path, books)


def _make_all(app: Any, parts: Tuple[Part, ...]) -> List[str]:
    container, wrong = app.state.container, []
    for part in parts:
        try:
            _make(container, app, part)
        except Exception as error:  # the name and the kind of error only, never its text (it can hold people's data)
            wrong.append(f"{part[0].rsplit('.', 1)[-1]}.{part[1]}:{type(error).__name__}")
    return wrong


def _database(app: Any) -> List[str]:
    try:
        return [] if app.state.container.database.health_check() else ["database"]
    except Exception as error:
        return [f"database:{type(error).__name__}"]


async def _read(app: Any) -> List[str]:
    """The pages, through the whole program (every middleware), without the network."""
    import httpx

    from app.services.session_tokens import issue_token

    wrong = []
    way = httpx.ASGITransport(app=app, raise_app_exceptions=False)
    async with httpx.AsyncClient(transport=way, base_url="http://start-check") as client:
        for path, signed in READS:
            try:
                headers = {"Authorization": "Bearer " + issue_token(
                    NOBODY, app.state.container.settings.session_token_secret)} if signed else {}
                got = await asyncio.wait_for(client.get(path, headers=headers), READ_WITHIN_S)
                if got.status_code != 200:
                    wrong.append(f"{path}:{got.status_code}")
            except Exception as error:
                wrong.append(f"{path}:{type(error).__name__}")
    return wrong


async def look(app: Any) -> List[str]:
    """One look at what a bill needs. Empty = good."""
    wrong = await asyncio.to_thread(_database, app)
    wrong += await asyncio.to_thread(_make_all, app, MUST)
    return wrong + await _read(app)


async def run(app: Any, *, sleep: Callable[[float], Any] = asyncio.sleep, looks: int = 0) -> bool:
    """Looks until it is good (``looks`` > 0: at most so often, for tests)."""
    began, tried, let_in = _clock(), 0, False
    _now.update(state="looking", failed=[], began=began)
    while True:
        tried += 1
        wrong = await look(app)
        if not wrong:
            _now.update(state="passed", failed=[])
            print(f"ASKODOX START CHECK ok seconds={_clock() - began:.1f} looks={tried}", flush=True)
            break
        if wrong != _now["failed"]:  # said once per kind of trouble, not every two seconds
            print(f"ASKODOX START CHECK FAILED what={','.join(wrong)}", flush=True)
        _now.update(state="failed", failed=wrong)
        if ready() and not let_in:
            let_in = True
            print("ASKODOX START CHECK still wrong, people are let in all the same", flush=True)
        if looks and tried >= looks:
            return False
        await sleep(AGAIN_AFTER_S if tried < LOOKS else SLOWLY_S)
    also = await asyncio.to_thread(_make_all, app, ALSO)
    _now["corners"] = also
    if also:
        print(f"ASKODOX START CHECK also wrong (told only) what={','.join(also)}", flush=True)
    return True


def begin(app: Any) -> Any:
    """Called at the start of the server: from this moment /health waits for the look. None = no look is made here."""
    if not wanted():
        return None
    _now.update(state="looking", failed=[], began=_clock())
    return asyncio.get_running_loop().create_task(run(app), name="askodox-start-check")


def forget() -> None:
    """Tests only."""
    _now.update(state="", failed=[], began=0.0, corners=[])
