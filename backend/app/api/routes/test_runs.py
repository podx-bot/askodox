"""Voice test guide API (services/test_runs.py, owner 2026-12-05).

  GET    /api/test-scripts              the test batches the app reads aloud (public, rate limited: a tester may be
                                        signed out in the middle of the sign-in test)
  GET    /api/me/tester                 may this number run the test guide? (staff or a tester a staff member added)
  GET    /api/me/testers                staff: the tester numbers (last 4 digits only)
  POST   /api/me/testers                staff: add a tester {phone, name, level}
  DELETE /api/me/testers/{last4}        staff: remove a tester
  POST   /api/test-runs                 staff / tester: save results of one run (idempotent per run + test)
  GET    /admin/cc/test-runs            runs with pass / fail counts (qa:view)
  GET    /admin/cc/test-runs/{run_id}   one run: every test, spoken notes, the Test Mode user_ref (qa:view)
"""
from __future__ import annotations

import os
import re
from typing import Any

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.command_center import _require, command_center
from app.services import rate_limit
from app.services import test_runs as tr

router = APIRouter(tags=["test-runs"])


def store(request: Request) -> tr.TestRunsStore:
    return _store(request.app.state.container)


def is_test_person(container: Any, app_user: str) -> bool:
    """A staff or tester number, where there is no request (a job looks for people to ask)."""
    return bool(app_user) and bool(command_center(container).staff_by_app_user(app_user) or _store(container).is_tester(app_user))


def _store(container: Any) -> tr.TestRunsStore:
    existing = getattr(container, "test_runs_store", None)
    if existing is None or existing.db_path != container.settings.database_path:
        existing = tr.TestRunsStore(container.settings.database_path)
        container.test_runs_store = existing
    return existing


def _app_user(request: Request) -> str:
    from app.api.routes.in_app_deal import _authenticated_app_user

    return _authenticated_app_user(request)


def who_tests(request: Request, app_user: str) -> tuple[dict | None, bool]:
    """(staff row or None, is a tester number). Either one may use Test Mode and the test guide."""
    staff = command_center(request.app.state.container).staff_by_app_user(app_user)
    return staff, (not staff) and store(request).is_tester(app_user)


def new_look_for(app_user: str) -> bool:
    """The new look (owner 2026-12-27, docs/designs/new-look): the owner's own number first, then the numbers in
    ASKODOX_NEW_LOOK_PHONES (10 digits, comma), or `all`. Widening it needs no app patch."""
    from app.services.owner_otp import owner_phone

    extra = (os.getenv("ASKODOX_NEW_LOOK_PHONES") or "").strip()
    if extra.lower() == "all":
        return bool(app_user)
    if not str(app_user or "").startswith("app-phone-"):
        return False
    from app.services.account_identity import indian_key

    mine = indian_key(app_user)
    allowed = {re.sub(r"\D", "", p)[-10:] for p in extra.split(",")} | {owner_phone()}
    return len(mine) == 10 and mine in allowed


def _staff_only(request: Request) -> tuple[str, dict]:
    user = _app_user(request)
    staff, _ = who_tests(request, user)
    if not staff:
        raise HTTPException(status_code=403, detail="Only ASKODOX staff numbers can add testers")
    return user, staff


class TesterBody(BaseModel):
    phone: str = Field(min_length=10, max_length=20)
    name: str = Field(default="", max_length=60)
    level: str = Field(default="", max_length=20)


class RunBody(BaseModel):
    run_id: str = Field(min_length=6, max_length=40)
    batch: str = Field(max_length=10)
    tester_name: str = Field(default="", max_length=60)
    phone_model: str = Field(default="", max_length=60)
    android: str = Field(default="", max_length=20)
    network: str = Field(default="", max_length=20)
    app_version: str = Field(default="", max_length=40)
    results: list[dict[str, Any]] = Field(default_factory=list, max_length=tr.MAX_RESULTS_PER_CALL)


@router.get("/api/test-scripts")
def test_scripts(request: Request) -> dict:
    rate_limit.check(request, "test_scripts", limit=30)
    return tr.scripts()


@router.get("/api/me/tester")
def me_tester(request: Request) -> dict:
    user = _app_user(request)
    staff, tester = who_tests(request, user)
    return {"allowed": bool(staff) or tester, "staff": bool(staff), "tester": tester, "new_look": new_look_for(user), "plans_shown": _plans_shown(request)}


def _plans_shown(request: Request) -> bool:
    """May the app show its own paid plans at all? (owner 2026-12-29: hidden, free until the end of March)"""
    from app.api.routes.shop_plans import shop_plans

    try:
        return bool(shop_plans(request.app.state.container).settings()["shown"])
    except Exception:
        return False


@router.get("/api/me/testers")
def list_testers(request: Request) -> dict:
    _staff_only(request)
    return {"items": store(request).testers()}


@router.post("/api/me/testers")
def add_tester(body: TesterBody, request: Request) -> dict:
    _, staff = _staff_only(request)
    try:
        row = store(request).add_tester(body.phone, name=body.name, level=body.level, added_by=staff.get("name", ""))
    except ValueError as error:
        raise HTTPException(status_code=422, detail=str(error)) from error
    return {"tester": row, "items": store(request).testers()}


@router.delete("/api/me/testers/{last4}")
def remove_tester(last4: str, request: Request) -> dict:
    _staff_only(request)
    if not store(request).remove_tester(last4):
        raise HTTPException(status_code=404, detail="No such tester")
    return {"items": store(request).testers()}


@router.post("/api/test-runs")
def save_run(body: RunBody, request: Request) -> dict:
    rate_limit.check(request, "test_runs", limit=60)
    user = _app_user(request)
    staff, tester = who_tests(request, user)
    if not (staff or tester):
        raise HTTPException(status_code=403, detail="Only ASKODOX staff and tester numbers can send test results")
    try:
        return store(request).save(user, body.model_dump())
    except PermissionError as error:
        raise HTTPException(status_code=403, detail=str(error)) from error
    except ValueError as error:
        raise HTTPException(status_code=422, detail=str(error)) from error


@router.get("/admin/cc/test-runs")
def admin_runs(request: Request, days: int = 14) -> dict:
    _require(request, "qa:view")
    return {"items": store(request).runs(days=days)}


@router.get("/admin/cc/test-runs/{run_id}")
def admin_run(run_id: str, request: Request) -> dict:
    _require(request, "qa:view")
    found = store(request).run(run_id)
    if found is None:
        raise HTTPException(status_code=404, detail="No such test run")
    return found
