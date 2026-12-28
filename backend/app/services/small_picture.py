"""Pictures are kept small (full audit 2026-12-28).

Phones send PNG copies and full camera photos; a photo is 6 to 8 times smaller as a JPEG and looks the same in a tile. The
database, the nightly copy and every phone that opens the shop carry those bytes. Whoever keeps a picture calls
``small()`` first:

* upright, at most ``side`` points on the long side, JPEG; what was see-through becomes white;
* never bigger than what came in, and what cannot be opened as a picture stays exactly as it was sent.

``shrink_kept`` does the same, once, for the pictures kept before: a few at a time (periodic job ``tidy_up``).
"""
from __future__ import annotations

import hashlib
import io
import os
import sqlite3
import threading
from collections import OrderedDict
from contextlib import closing
from typing import Any, Dict, List, Optional, Tuple

from app.services import volume

PNG = b"\x89PNG\r\n\x1a\n"


def mime_of(data: bytes) -> str:
    if data[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if data[:4] == b"\x89PNG":
        return "image/png"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    return "application/octet-stream"


def jpeg(data: bytes, *, side: int = 1280, quality: int = 80) -> Optional[bytes]:
    """The picture as a JPEG, or None when it is not a picture that can be opened."""
    try:
        from PIL import Image, ImageOps

        with Image.open(io.BytesIO(data)) as opened:
            if opened.format == "JPEG":
                opened.draft("RGB", (side * 2, side * 2))  # a big camera photo is unpacked smaller from the start
            picture = ImageOps.exif_transpose(opened) or opened
            picture.load()
        if picture.mode in ("RGBA", "LA", "PA") or "transparency" in picture.info:
            picture = picture.convert("RGBA")
            white = Image.new("RGB", picture.size, (255, 255, 255))
            white.paste(picture, mask=picture.getchannel("A"))
            picture = white
        picture = picture.convert("RGB")
        picture.thumbnail((side, side))
        out = io.BytesIO()
        picture.save(out, "JPEG", quality=quality, optimize=True)
        return out.getvalue()
    except Exception:  # noqa: BLE001 - not a picture, cut off, or a kind that is never opened
        return None


def small(data: bytes, *, side: int = 1280, quality: int = 80) -> Tuple[bytes, str]:
    """(bytes to keep, their type)."""
    made = jpeg(data, side=side, quality=quality)
    if made is None or len(made) >= len(data):
        return data, mime_of(data)
    return made, "image/jpeg"


# table -> (key column, picture column, type column or "", longest side). Only PNG rows are looked at, so each row is
# done once: what comes out is a JPEG. ``photo_at`` / ``updated_at`` stay: phones that have the picture need not load it again.
KEPT: Dict[str, Tuple[str, str, str, int]] = {
    "pos_product_photos": ("product_id", "image", "mime", 1280),
    "shop_posts": ("id", "image", "", 1080),
    "catalog_item_photos": ("product_id", "jpeg", "", 1280),
    "notices": ("id", "image", "image_mime", 1080),
}


def shrink_kept(db_path: str, *, limit: int = 40) -> Dict[str, Any]:
    """Old PNG rows become JPEG. Each is written alone, so the database is never held for long. A PNG that would not
    get smaller is left, and remembered, so it is not opened again every time."""
    done: Dict[str, Any] = {}
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS tidy_marks (name TEXT PRIMARY KEY, value TEXT NOT NULL)")
        tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        for table, (key, column, kind, side) in KEPT.items():
            if table not in tables:
                continue
            mark = conn.execute("SELECT value FROM tidy_marks WHERE name=?", (f"small:{table}",)).fetchone()
            after = int(mark[0]) if mark else 0
            last = conn.execute(f'SELECT MAX(rowid) FROM "{table}"').fetchone()[0] or 0
            rows: List[Any] = conn.execute(f'SELECT rowid, "{key}", "{column}" FROM "{table}" WHERE rowid > ? AND'
                                           f' substr("{column}",1,4) = ? ORDER BY rowid LIMIT ?', (after, PNG[:4], limit)).fetchall()
            for rowid, name, picture in rows:
                old = bytes(picture)
                new, mime = small(old, side=side)
                if new is not old and mime == "image/jpeg":
                    sets = f'"{column}" = ?' + (f', "{kind}" = ?' if kind else "")
                    conn.execute(f'UPDATE "{table}" SET {sets} WHERE rowid = ? AND "{column}" = ?',
                                 [sqlite3.Binary(new), *([mime] if kind else []), rowid, sqlite3.Binary(old)])
                    done[table] = done.get(table, 0) + 1
                    done["saved_bytes"] = done.get("saved_bytes", 0) + len(old) - len(new)
                conn.execute("INSERT OR REPLACE INTO tidy_marks VALUES(?,?)", (f"small:{table}", str(rowid)))
                conn.commit()
            if len(rows) < limit and last > after:  # looked through to the end: the next round starts there, not at the first photo
                conn.execute("INSERT OR REPLACE INTO tidy_marks VALUES(?,?)", (f"small:{table}", str(last)))
                conn.commit()
    return done


# ---------------------------------------------------------------------------------------- a tile of a kept picture --

TILE = 240  # the one small size that may be asked for (?w=240): nobody can make the server keep a hundred sizes
_TILES_MOST = 400
_tiles: "OrderedDict[str, bytes]" = OrderedDict()
_tiles_lock = threading.Lock()


def tile(data: bytes, wanted: int) -> Tuple[bytes, str]:
    """The picture as asked: ``wanted`` 240 = a small copy (kept in memory, the last few hundred), else as it is."""
    if wanted != TILE:
        return data, mime_of(data)
    key = hashlib.sha256(data).hexdigest()
    with _tiles_lock:
        made = _tiles.get(key)
        if made is not None:
            _tiles.move_to_end(key)
    if made is None:
        made, _ = small(data, side=TILE, quality=78)
        with _tiles_lock:
            _tiles[key] = made
            while len(_tiles) > _TILES_MOST:
                _tiles.popitem(last=False)
    return made, mime_of(made)


def tile_file(path: str, wanted: int) -> str:
    """The same for a picture kept as a file: its small copy is made on the first ask and lies beside it."""
    if wanted != TILE:
        return path
    copy = f"{path}.w{TILE}.jpg"
    if os.path.exists(copy):
        return copy
    try:
        with open(path, "rb") as handle:
            made, mime = small(handle.read(), side=TILE, quality=78)
        if mime != "image/jpeg" or not volume.room_for(path, len(made)):
            return path
        volume.save_whole(copy, made)
        return copy
    except OSError:
        return path
