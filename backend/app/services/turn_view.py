"""A short video walked round a thing -> turned by the buyer's finger, and zoomed (owner 2026-12-31, docs/designs/turn-view/).

True pictures of the thing itself, no 3D making and no AI. The seller films once round it (or turns it before a still phone):

* ``pictures_from`` -> 24 places at EQUAL movement (not equal time), each the sharpest of its neighbours: one sheet of small pictures that
  turns at once, and the same sharp, four to a file, for a closer look; ``closed`` = the last meets the first, so it may turn round and round.
* the files live like the items' reels (item_reels.py): in ``item_turns/``, moved to the bucket by media_store, gone with the item, the shop
  or the account. One row a view: ``draft`` until the seller says yes (3 hours), then ``live`` on its item.
"""
from __future__ import annotations

import io
import json
import os
import re
import sqlite3
import tempfile
import time
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple

from PIL import Image, ImageChops, ImageFilter, ImageStat

from app.services import cash_video, media_store, video_turns, volume
from app.services.pos_store import PosError, PosStore
from app.services.video_on_disk import Video, lying_at

FOLDER = "item_turns"
PAGE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "app_files", "turn-view.html")
PLACES = 24
COLUMNS = 6                 # of the sheet: 6 x 4
TOGETHER = 4                # sharp pictures in one file (2 x 2): 7 files a thing, not 25 for the bucket to carry
SMALL, SHARP = 360, 1200    # the longer side
MOST_SECONDS = 60           # of a longer video only this much is looked at
LEAST_SECONDS = 4.0
A_SECOND = 8                # pictures looked at
TINY = 48                   # side of the little grey pictures the movement is read from
LEAST_OTHER = 1.5           # no picture is farther from the first than this: nothing turned at all. Low on purpose: a plain steel pot hardly changes, and he sees it himself before his yes
CLEAR_MOVED = 60.0          # less than this (a round pot on a turning plate looks nearly the same all the time): equal TIME, not movement
HALF_WAY = 0.55             # a circle can close only after this part of the way
DRAFT_HOURS = 3
GONE_DAYS = 30
YOUNG_S = 3600
NAME = re.compile(r"[0-9a-f]{32}")
_FILE = re.compile(r"([0-9a-f]{32})(?:-\d)?\.webp")
SCHEMA = ("CREATE TABLE IF NOT EXISTS pos_product_turns (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, product_id TEXT NOT NULL,"
          " state TEXT NOT NULL, places INTEGER NOT NULL, closed INTEGER NOT NULL, w INTEGER NOT NULL, h INTEGER NOT NULL,"
          " made_by TEXT NOT NULL, at TEXT NOT NULL)",
          "CREATE INDEX IF NOT EXISTS ix_product_turns ON pos_product_turns (business_id, state, product_id)")


class Refused(ValueError):
    """short | still | unreadable"""


# ---- the pictures ------------------------------------------------------------------------------------------------------------------
def _moved(a: Image.Image, b: Image.Image) -> float:
    return ImageStat.Stat(ImageChops.difference(a, b)).mean[0]


MIDDLE = (TINY // 4, TINY // 4, TINY * 3 // 4, TINY * 3 // 4)


def _step(a: Image.Image, b: Image.Image) -> float:
    """Between two neighbours: the whole picture, or the middle alone when only the thing turns before a still phone."""
    return max(_moved(a, b), _moved(a.crop(MIDDLE), b.crop(MIDDLE)))


def _alike(a: Image.Image, b: Image.Image) -> float:
    """How far two pictures are apart when one may be shifted a little (nobody comes back to exactly the same spot)."""
    best = 255.0
    for dx in (-4, -2, 0, 2, 4):
        for dy in (-4, -2, 0, 2, 4):
            box = (max(0, dx), max(0, dy), TINY + min(0, dx), TINY + min(0, dy))
            other = (max(0, -dx), max(0, -dy), TINY + min(0, -dx), TINY + min(0, -dy))
            best = min(best, _moved(a.crop(box), b.crop(other)))
    return best


def _middle(a: Image.Image) -> Image.Image:
    return a.crop(MIDDLE).resize((TINY, TINY))


def places_of(tiny: Sequence[Image.Image], sharp: Sequence[float]) -> Tuple[List[int], bool]:
    """(which pictures, does the circle close). ``tiny`` = little grey pictures in time order, ``sharp`` = how sharp each one is."""
    steps = [_step(a, b) for a, b in zip(tiny, tiny[1:])]
    if len(steps) < PLACES:
        raise Refused("short")
    shake = sorted(steps)[len(steps) // 10]  # the hand's own trembling: what the calmest tenth still shows
    way = [0.0]
    for step in steps:
        way.append(way[-1] + max(0.0, step - shake * 1.3))
    whole = way[-1]
    middle = [_alike(_middle(tiny[0]), _middle(t)) for t in tiny]
    if max(middle) < LEAST_OTHER:
        raise Refused("still")
    if whole < CLEAR_MOVED:
        way, whole = [float(i) for i in range(len(tiny))], float(len(tiny) - 1)
    first = max(0, next(i for i, w in enumerate(way) if w > whole * 0.005) - 1)
    # The thing (the middle) AND the room must both look as at the start: a table looks alike from behind, the room behind it does not.
    apart = [_alike(tiny[first], t) for t in tiny]
    middle = [_alike(_middle(tiny[first]), _middle(t)) for t in tiny]
    home = min((i for i, w in enumerate(way) if w >= whole * HALF_WAY), key=lambda i: apart[i] + middle[i])
    closed = apart[home] < max(apart) * 0.3 and middle[home] < max(middle) * 0.3
    last = home if closed else next(i for i, w in enumerate(way) if w >= whole * 0.995)
    a, b = way[first], way[last]
    out: List[int] = []
    for n in range(PLACES):
        want = a + (b - a) * n / (PLACES if closed else PLACES - 1)
        at = min(range(first, last + 1), key=lambda i: abs(way[i] - want))
        near = [i for i in (at - 1, at, at + 1) if first <= i <= last and (not out or i > out[-1])]
        out.append(max(near, key=lambda i: sharp[i]) if near else at)
    return out, closed


def _grey(raw: bytes) -> Tuple[List[Image.Image], List[float]]:
    side, tiny, sharp = 160, [], []
    size = side * side
    for at in range(0, len(raw) - size + 1, size):
        picture = Image.frombytes("L", (side, side), raw[at:at + size])
        sharp.append(ImageStat.Stat(picture.filter(ImageFilter.FIND_EDGES).crop((2, 2, side - 2, side - 2))).stddev[0])
        tiny.append(picture.resize((TINY, TINY), Image.Resampling.BOX))
    return tiny, sharp


def _webp(picture: Image.Image, quality: int) -> bytes:
    out = io.BytesIO()
    picture.save(out, "WEBP", quality=quality, method=4)
    return out.getvalue()


def pictures_from(video: Video, mime: str = "video/mp4") -> Dict[str, Any]:
    """{all: the sheet, each: [the sharp ones, four to a file], closed, w, h (of a small one)}. Raises Refused; video_turns.Busy when no turn came."""
    with tempfile.TemporaryDirectory(prefix="turnview-") as work, video_turns.turn():
        src = lying_at(video, os.path.join(work, "in" + cash_video._SUFFIX.get(mime, ".mp4")))
        ffmpeg, grey = cash_video._ffmpeg(), os.path.join(work, "grey.raw")
        video_turns.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-t", str(MOST_SECONDS), "-i", src, "-an", "-vf",
                         f"fps={A_SECOND},scale=160:160,format=gray", "-f", "rawvideo", grey], capture_output=True, timeout=90, check=False)
        if not os.path.exists(grey) or os.path.getsize(grey) < 160 * 160:
            raise Refused("unreadable")
        with open(grey, "rb") as handle:
            tiny, sharp = _grey(handle.read())
        if len(tiny) < LEAST_SECONDS * A_SECOND:
            raise Refused("short")
        chosen, closed = places_of(tiny, sharp)
        only = "+".join(f"eq(n\\,{i})" for i in sorted(set(chosen)))
        video_turns.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-t", str(MOST_SECONDS), "-i", src, "-an", "-vf",
                         f"fps={A_SECOND},select='{only}',scale='min({SHARP},iw)':'min({SHARP},ih)':force_original_aspect_ratio=decrease",
                         "-fps_mode", "passthrough", "-q:v", "2", os.path.join(work, "p%03d.jpg")], capture_output=True, timeout=120, check=False)
        lying = {i: os.path.join(work, f"p{n + 1:03d}.jpg") for n, i in enumerate(sorted(set(chosen)))}
        if not all(os.path.exists(path) for path in lying.values()):
            raise Refused("unreadable")
        sharp_ones: List[Image.Image] = []
        sheet: Optional[Image.Image] = None
        w = h = 0
        for n, i in enumerate(chosen):
            with Image.open(lying[i]) as opened:
                picture = opened.convert("RGB")
            sharp_ones.append(picture)
            if sheet is None:
                part = SMALL / max(picture.size)
                w, h = max(1, round(picture.width * part)), max(1, round(picture.height * part))
                sheet = Image.new("RGB", (w * COLUMNS, h * -(-PLACES // COLUMNS)))
            sheet.paste(picture.resize((w, h), Image.Resampling.LANCZOS), (n % COLUMNS * w, n // COLUMNS * h))
        W, H = sharp_ones[0].size
        each: List[bytes] = []
        for at in range(0, PLACES, TOGETHER):
            four = Image.new("RGB", (W * 2, H * 2))
            for k, picture in enumerate(sharp_ones[at:at + TOGETHER]):
                four.paste(picture, (k % 2 * W, k // 2 * H))
            each.append(_webp(four, 72))
        return {"all": _webp(sheet, 72), "each": each, "closed": closed, "w": w, "h": h}


# ---- the files ---------------------------------------------------------------------------------------------------------------------
def names_of(view: str) -> List[str]:
    return [f"{view}.webp"] + [f"{view}-{n}.webp" for n in range(PLACES // TOGETHER)]


def path_of(db_path: str, name: str) -> str:
    return os.path.join(os.path.dirname(os.path.abspath(str(db_path))), FOLDER, os.path.basename(name))


def _ready(conn: sqlite3.Connection) -> None:
    for line in SCHEMA:
        conn.execute(line)


def _there(conn: sqlite3.Connection) -> bool:
    return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'pos_product_turns'").fetchone() is not None


def _let_go(conn: sqlite3.Connection, where: str, args: Iterable[Any]) -> int:
    args = tuple(args)
    ids = [r[0] for r in conn.execute(f"SELECT id FROM pos_product_turns WHERE {where}", args)]
    for view in ids:
        for name in names_of(view):
            media_store.mark_forgotten(conn, FOLDER, name)
    if ids:
        conn.execute(f"DELETE FROM pos_product_turns WHERE {where}", args)
    return len(ids)


def live_in(conn: sqlite3.Connection, business_id: str) -> Dict[str, str]:
    """{item: its view} of one shop, for the menus; {} when no shop ever made one."""
    try:
        return {r[0]: r[1] for r in conn.execute("SELECT product_id, id FROM pos_product_turns WHERE business_id = ? AND state = 'live'", (business_id,))}
    except sqlite3.Error:
        return {}


class TurnViews:
    def __init__(self, store: PosStore) -> None:
        self.store = store
        with store._tx() as conn:
            _ready(conn)

    def _item(self, conn: sqlite3.Connection, business_id: str, user: str, product_id: str) -> None:
        self.store._require(conn, business_id, user, "products")
        if not conn.execute("SELECT 1 FROM pos_products WHERE id = ? AND business_id = ? AND active = 1", (product_id, business_id)).fetchone():
            raise PosError(404, "product", "This item is not in the shop any more.")

    def of(self, business_id: str, user: str, product_id: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self._item(conn, business_id, user, product_id)
            row = conn.execute("SELECT id FROM pos_product_turns WHERE business_id = ? AND product_id = ? AND state = 'live'", (business_id, product_id)).fetchone()
        return {"turn": row["id"] if row else ""}

    def make(self, business_id: str, user: str, product_id: str, video: Video, mime: str) -> Dict[str, Any]:
        """The view as a draft, for the seller to turn before he says yes."""
        with self.store._connect() as conn:
            self._item(conn, business_id, user, product_id)
        volume.need_room(self.store.db_path, 12 * volume.MB)
        made = pictures_from(video, mime)
        view, db = uuid.uuid4().hex, self.store.db_path
        now = datetime.now(timezone.utc)
        for name, data in zip(names_of(view), [made["all"], *made["each"]]):
            volume.save_whole(path_of(db, name), data)
        with self.store._tx() as conn:
            _let_go(conn, "state = 'draft' AND (at < ? OR (business_id = ? AND product_id = ?))",
                    ((now - timedelta(hours=DRAFT_HOURS)).isoformat(), business_id, product_id))
            conn.execute("INSERT INTO pos_product_turns VALUES (?, ?, ?, 'draft', ?, ?, ?, ?, ?, ?)",
                         (view, business_id, product_id, PLACES, int(made["closed"]), made["w"], made["h"], user, now.isoformat()))
        return {"turn": view, "closed": made["closed"], "bytes": len(made["all"]) + sum(map(len, made["each"]))}

    def keep(self, business_id: str, user: str, product_id: str, view: str) -> Dict[str, Any]:
        """His yes: it stands on the item, the one before goes. Said twice = the same answer."""
        with self.store._tx() as conn:
            self._item(conn, business_id, user, product_id)
            row = conn.execute("SELECT state FROM pos_product_turns WHERE id = ? AND business_id = ? AND product_id = ?", (view, business_id, product_id)).fetchone()
            if row is None:
                raise PosError(404, "turn", "This view is not here any more. Take the video again.")
            if row["state"] != "live":
                _let_go(conn, "business_id = ? AND product_id = ? AND state = 'live'", (business_id, product_id))
                conn.execute("UPDATE pos_product_turns SET state = 'live', at = ? WHERE id = ?", (datetime.now(timezone.utc).isoformat(), view))
        return {"turn": view}

    def drop(self, business_id: str, user: str, product_id: str, view: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self._item(conn, business_id, user, product_id)
            _let_go(conn, "id = ? AND business_id = ? AND product_id = ?", (view, business_id, product_id))
        return {"turn": ""}

    def row(self, view: str) -> Optional[sqlite3.Row]:
        """For the public page: a draft (its random name is the key) or the view of an item that is sold."""
        if not NAME.fullmatch(str(view or "")):
            return None
        with self.store._connect() as conn:
            return conn.execute("SELECT t.* FROM pos_product_turns t JOIN pos_products p ON p.id = t.product_id AND p.active = 1 WHERE t.id = ?", (view,)).fetchone()


# ---- the page ----------------------------------------------------------------------------------------------------------------------
CSP = ("default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' https:; frame-ancestors 'none'; base-uri 'none'")


def page(row: sqlite3.Row, base: str) -> str:
    """``base`` = where its pictures are, seen from this page."""
    with open(PAGE, encoding="utf-8") as handle:
        text = handle.read()
    config = json.dumps({"base": base, "n": row["places"], "columns": COLUMNS, "together": TOGETHER, "closed": bool(row["closed"]), "w": row["w"], "h": row["h"]})
    return text.replace("/*CONFIG*/", config.replace("<", "\\u003c"))


def picture(db_path: str, row: sqlite3.Row, name: str) -> Optional[Any]:
    """``all`` or a number -> the answer (the file, or the way to the bucket); None = not there."""
    if name != "all" and name not in {str(n) for n in range(row["places"] // TOGETHER)}:
        return None
    file = f"{row['id']}.webp" if name == "all" else f"{row['id']}-{name}.webp"
    return media_store.response(db_path, path_of(db_path, file), media_type="image/webp",
                                headers={"Cache-Control": "public, max-age=86400" if row["state"] == "live" else "no-store", "X-Content-Type-Options": "nosniff"})


# ---- the clean-up ------------------------------------------------------------------------------------------------------------------
def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """Account deletion: the views of the shops this person owns."""
    if _there(conn) and conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'pos_businesses'").fetchone():
        _let_go(conn, "business_id IN (SELECT id FROM pos_businesses WHERE owner_user_id = ?)", (user,))


def tidy(db_path: str, *, now: Optional[datetime] = None) -> Dict[str, int]:
    """Drafts nobody said yes to, views of items taken off a month ago, files no row names (a shop removed with its rows)."""
    now = now or datetime.now(timezone.utc)
    with closing(sqlite3.connect(db_path, timeout=20, isolation_level=None)) as conn:
        if not _there(conn):
            return {"gone": 0, "lost": 0}
        conn.execute("BEGIN IMMEDIATE")
        gone = _let_go(conn, "(state = 'draft' AND at < ?) OR product_id NOT IN (SELECT id FROM pos_products WHERE active = 1 OR updated_at >= ?)",
                       ((now - timedelta(hours=DRAFT_HOURS)).isoformat(), (now - timedelta(days=GONE_DAYS)).isoformat()))
        conn.execute("COMMIT")
        folder = os.path.dirname(path_of(db_path, "x"))
        names = {e.name for e in (os.scandir(folder) if os.path.isdir(folder) else ()) if _FILE.fullmatch(e.name) and _old(e)}
        with closing(media_store._connect(db_path)) as media:
            marked = {r[0]: r[1] for r in media.execute("SELECT name, forget_at FROM media_offload WHERE folder = ?", (FOLDER,))}
        names = {n for n in names | set(marked) if not marked.get(n)}
        lost: List[str] = []
        if names:
            conn.execute("BEGIN IMMEDIATE")
            known = {r[0] for r in conn.execute("SELECT id FROM pos_product_turns")}
            lost = [n for n in names if n[:32] not in known]
            for name in lost:
                media_store.mark_forgotten(conn, FOLDER, name)
            conn.execute("COMMIT")
    return {"gone": gone, "lost": len(lost)}


def _old(entry: Any) -> bool:
    try:
        return time.time() - entry.stat().st_mtime > YOUNG_S
    except OSError:
        return False
