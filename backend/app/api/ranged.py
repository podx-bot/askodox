"""A video or sound that lies in the database (not as a file) is sent the way players ask for it (full audit 2026-12-28).

An iPhone plays an mp4 only when the server can give a part of it ("Range: bytes=0-1"), and nobody can jump inside a video
without that. Files get this from FileResponse; bytes from the database get it here.
"""
from __future__ import annotations

import re
from typing import Dict, Optional

from fastapi import Request, Response

_ONE = re.compile(r"^bytes=(\d{0,18})-(\d{0,18})$")  # a number of thousands of digits cannot be read as one


def ranged(request: Request, data: bytes, media_type: str, headers: Optional[Dict[str, str]] = None) -> Response:
    """All of it (200), or the one part that was asked for (206). Several parts at once = all of it, as the rule allows."""
    size, head = len(data), {**(headers or {}), "Accept-Ranges": "bytes"}
    asked = _ONE.match((request.headers.get("range") or "").strip().lower().replace(" ", ""))
    if asked is None or not size or asked.group(0) == "bytes=-" or request.headers.get("if-range"):
        return Response(content=data, media_type=media_type, headers=head)
    first, last = asked.group(1), asked.group(2)
    if first:
        start, end = int(first), min(int(last) if last else size - 1, size - 1)
    else:  # "the last N bytes"
        start, end = max(0, size - int(last)), size - 1
    if start >= size or start > end:
        return Response(status_code=416, headers={**head, "Content-Range": f"bytes */{size}"})
    return Response(content=data[start:end + 1], status_code=206, media_type=media_type,
                    headers={**head, "Content-Range": f"bytes {start}-{end}/{size}"})
