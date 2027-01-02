"""GET /api/me/home-asks: what stands ready on THIS person's Home (see ``app/services/home_for_you.py``). Signed in, read only, free."""
from __future__ import annotations

import threading
from typing import Any, Dict

from fastapi import APIRouter, Query, Request

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import ai_usage_meter, home_for_you, rate_limit

router = APIRouter(tags=["home"])


@router.get("/api/me/home-asks")
def home_asks(request: Request, lang: str = Query(default="", max_length=10)) -> Dict[str, Any]:
    from app.api.routes.pos import _store

    user = _authenticated_app_user(request)
    rate_limit.check(request, f"home-asks:{user}", limit=60)
    container = request.app.state.container
    ai = getattr(container, "universal_ai_assistant_service", None)
    ask = (lambda prompt: ai.write_text(prompt, max_tokens=1300) or "") if ai is not None and hasattr(ai, "write_text") else None
    return home_for_you.lines_for(str(container.settings.database_path), user, lang, _store(request).my_businesses(user), ask,
                                  run=lambda job: threading.Thread(target=ai_usage_meter.carry(job), daemon=True).start())
