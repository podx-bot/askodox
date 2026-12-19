"""One OndcBuyer per server (container-cached), wired to the real push service, secret_box and registry lookup."""
from __future__ import annotations

from typing import Any

from app.services.ondc.buyer import OndcBuyer, RegistryLookup


def ondc_buyer(container: Any) -> OndcBuyer:
    existing = getattr(container, "ondc_buyer", None)
    path = container.settings.database_path
    if existing is not None and existing.db_path == path:
        return existing
    from app.services.secret_box import box_from_settings

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        from app.services.push_service import push_service

        push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)

    buyer = OndcBuyer(path, notify=notify, box=box_from_settings(container.settings))
    buyer.lookup = RegistryLookup(buyer)
    try:
        container.ondc_buyer = buyer
    except Exception:
        pass
    return buyer


def allowed(container: Any, user_id: str) -> bool:
    """Staff / testers always (mock included); everyone else only when the mode opens to everyone (design 8.7)."""
    from app.services.ondc.config import config, may_see

    cfg = config()
    if not cfg.on or not user_id or user_id == "guest":
        return False
    staff = False
    try:
        from app.api.routes.command_center import command_center

        staff = bool(command_center(container).staff_by_app_user(user_id))
        if not staff:
            from app.services.test_runs import TestRunsStore

            staff = bool(TestRunsStore(container.settings.database_path).is_tester(user_id))
    except Exception:
        staff = False
    return may_see(cfg, signed_in=True, staff_or_tester=staff)
