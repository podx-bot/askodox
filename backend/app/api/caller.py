"""Who is calling? ONE place for a route that works on a person's own things.

The id comes from the signed session token only. A user id written by the caller (old apps send one) is compared with
the token, never trusted: an id is just "app-phone-<number>", so anybody who knows a phone number could write it
(full audit 2026-12-28: /tasks and /actions did trust it).
"""
from __future__ import annotations

from typing import Any

from fastapi import HTTPException, Request

from app.services.session_tokens import verify_token


def signed_in(request: Request) -> str:
    """The person this session token proves, else 401."""
    container: Any = request.app.state.container
    header = request.headers.get("authorization") or request.headers.get("Authorization") or ""
    token = header[7:].strip() if header.lower().startswith("bearer ") else ""
    if not token:
        raise HTTPException(status_code=401, detail="Sign in required -- no session token was sent")
    user_id = verify_token(token, container.settings.session_token_secret)
    if not user_id:
        raise HTTPException(status_code=401, detail="Session expired or invalid -- please sign in again")
    return user_id


def own_id(request: Request, claimed: str = "") -> str:
    """The signed-in person; an id the caller also wrote must be the same person's, else 403."""
    user_id = signed_in(request)
    claimed = str(claimed or "").strip()
    if claimed and claimed != user_id:
        from app.services.account_identity import same_number

        if not same_number(claimed, user_id):
            raise HTTPException(status_code=403, detail="This session is not signed in as that user")
    return user_id
