"""GET /api/app-words/{lang}: the app's English lines in [lang] (app_words.py). Public, rate-limited, allow-list only."""
from __future__ import annotations

import gzip
import json
from typing import Any

from fastapi import APIRouter, HTTPException, Request, Response

from app.services import rate_limit
from app.services.app_words import AppWords

router = APIRouter(prefix="/api/app-words", tags=["app-words"])


def service(container: Any) -> AppWords:
    found = getattr(container, "app_words", None)
    if found is None:
        def write_text(prompt: str) -> str:
            ai = getattr(container, "universal_ai_assistant_service", None)
            if ai is None or not hasattr(ai, "write_text"):
                return ""
            return ai.write_text(prompt, max_tokens=4000) or ""

        found = AppWords(container.settings.database_path, write_text=write_text)
        try:
            container.app_words = found
        except Exception:
            pass
    return found


@router.get("/{lang}")
def words(request: Request, lang: str, have: int = 0, mark: str = "") -> Response:
    rate_limit.check(request, "app-words", limit=30)
    try:
        body = service(request.app.state.container).words(lang.lower(), have=max(0, have), mark=mark[:20])
    except KeyError:
        raise HTTPException(status_code=404, detail="language") from None
    raw = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    if len(raw) > 2000 and "gzip" in (request.headers.get("accept-encoding") or ""):  # 11,000 lines: 1.3 MB -> 0.2 MB
        return Response(gzip.compress(raw, 5), media_type="application/json",
                        headers={"Content-Encoding": "gzip", "Vary": "Accept-Encoding"})
    return Response(raw, media_type="application/json")
