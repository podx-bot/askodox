"""One photo of a saree -> the saree tied on a stand, turned by a finger (owner 2026-12-25: "show one photo in a full 360 view, then offer the
seller a voice behind it, and the buyer: add your photo, I show how it looks on you"). Design: docs/designs/saree-360/design_draft.md.

The SHAPE is one file made once (`saree-drape-v1.bin`, drawn on the phone by `cloth-view.html`); only the cloth comes from the photo: the AI finds
the flat piece without hands or faces, the rest is plain picture work here. So a new saree costs one small AI look and no picture maker."""
from __future__ import annotations

import io
import json
import math
import re
import sqlite3
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Callable, Optional

from PIL import Image, ImageFilter, ImageMath, ImageOps, ImageStat

KEEP_DAYS = 30
MAX_KEPT = 12  # of one person
WIDTH_CM = 115  # a saree's width: the drape's cloth runs over it from the floor to the waist
SHEET = (1024, 1536)
PAGE = Path(__file__).resolve().parents[1] / "assets" / "app_files" / "cloth-view.html"

# The owner's own two sarees (his photos of 2026-12-25; facts from the shop tag on them: "Peddi Silk", MRP 1100, 50 % off, with blouse). The
# cloth files hold only the print taken from the photos: no person, no shop's name.
READY: dict[str, dict[str, Any]] = {
    "wine": {"name": "పెద్ది సిల్క్ చీర, వైన్ రంగు", "colour": "వైన్ రంగు", "cloth": "/api/app-files/saree-wine-v1.webp", "picture": "/api/app-files/saree-wine-front-v1.webp"},
    "blue": {"name": "పెద్ది సిల్క్ చీర, నీలం రంగు", "colour": "నీలం రంగు", "cloth": "/api/app-files/saree-blue-v1.webp", "picture": "/api/app-files/saree-blue-front-v1.webp"},
}
for _row in READY.values():
    _row.update(price=550, usual=1100, lowest=500, stock=1,
                about="మెరిసే తేలికైన పెద్ది సిల్క్ (ఫ్యాన్సీ) బట్ట, బంగారు రంగు ఆకులు, పువ్వుల ప్రింట్, జాకెట్ బట్ట చీరతోనే వస్తుంది, పల్లు చివర కుచ్చులు. ప్యూర్ సిల్క్ అని ట్యాగ్ మీద లేదు. డ్రై క్లీన్ మాత్రమే",
                highlights=["చీరంతా బంగారు రంగు ఆకుల ప్రింట్", "జాకెట్ బట్ట చీరతోనే", "పల్లు చివర చేతి కుచ్చులు", "ట్యాగ్ మీద MRP ₹1100, సగం ధరకే"],
                compare="ప్రింట్ చేత్తో రుద్దితే రాలిపోతుందా, జాకెట్ బట్ట విడిగా ఉందా చూడండి",
                voice=f"చూడండి, ఇది {_row['colour']} పెద్ది సిల్క్ చీర. చీరంతా బంగారు రంగు ఆకులు, పువ్వుల ప్రింట్ మెరుస్తూ ఉంటుంది. పల్లు చివర కుచ్చులు ఉన్నాయి, "
                      "జాకెట్ బట్ట కూడా చీరతోనే వస్తుంది. వేలితో తిప్పి వెనకవైపు కూడా చూడండి.")

PROMPT = """This photo should show a saree (or a similar long cloth) that somebody wants to sell. Find the piece of the CLOTH that lies flattest and shows its
design best, for copying the pattern. The piece must hold no hand, face, person, wall or other thing; straight four-sided, as large as possible.
Answer as JSON:
{"cloth": true if a cloth for sale is in the photo, "corners": [[x,y],[x,y],[x,y],[x,y]] top-left, top-right, bottom-right, bottom-left of that piece, each number 0 to 1000 of
the photo's width / height, "height_cm": how high that piece really is in cm (a hand is about 18, a saree's full width 115), "clear": false when it is too dark, blurred or
against the light to see the colours, "name": a short selling name in %(lang)s in its own script with the colour, "about": what a seller can truly SEE in it (colour, print or
border, tassels, shine) in one %(lang)s sentence, "highlights": 2 or 3 of those things, a few words each, in %(lang)s, "voice": two or three short warm spoken %(lang)s sentences that a
seller would say while the saree turns, only what is seen, no price, no digits, no fabric name unless a label in the photo says it, "label": the fabric name and the printed price
in rupees read from a tag, {"fabric": "", "mrp": 0} when none}"""
LANG = {"te": "Telugu", "hi": "Hindi"}


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _text(value: Any, limit: int) -> str:
    return " ".join(str(value or "").split())[:limit]


class Refused(ValueError):
    """`str` = a code the app has words for."""


# --------------------------------------------------------------- the picture work --
def _solve(rows: list[list[float]], values: list[float]) -> list[float]:
    n = len(rows)
    m = [row[:] + [v] for row, v in zip(rows, values)]
    for i in range(n):
        p = max(range(i, n), key=lambda r: abs(m[r][i]))
        if abs(m[p][i]) < 1e-9:
            raise Refused("no_cloth")
        m[i], m[p] = m[p], m[i]
        for r in range(n):
            if r != i:
                f = m[r][i] / m[i][i]
                m[r] = [a - f * b for a, b in zip(m[r], m[i])]
    return [m[i][n] / m[i][i] for i in range(n)]


def corners_of(value: Any) -> list[tuple[float, float]]:
    """Four real corners in order, a believable piece (never a sliver or a crossed shape), each 0..1."""
    try:
        points = [(min(1.0, max(0.0, float(p[0]) / 1000)), min(1.0, max(0.0, float(p[1]) / 1000))) for p in value]
    except (TypeError, ValueError, IndexError):
        raise Refused("no_cloth") from None
    if len(points) != 4:
        raise Refused("no_cloth")
    turns = []
    for i in range(4):
        (ax, ay), (bx, by), (cx, cy) = points[i], points[(i + 1) % 4], points[(i + 2) % 4]
        turns.append((bx - ax) * (cy - by) - (by - ay) * (cx - bx))
    area = abs(sum(points[i][0] * points[(i + 1) % 4][1] - points[(i + 1) % 4][0] * points[i][1] for i in range(4))) / 2
    if not (all(t > 0 for t in turns) or all(t < 0 for t in turns)) or area < 0.03:
        raise Refused("no_cloth")
    return points


def flat_piece(photo: Image.Image, corners: list[tuple[float, float]]) -> Image.Image:
    """The piece seen straight from the front."""
    w, h = photo.size
    src = [(x * w, y * h) for x, y in corners]
    wide = (math.dist(src[0], src[1]) + math.dist(src[3], src[2])) / 2
    high = (math.dist(src[0], src[3]) + math.dist(src[1], src[2])) / 2
    k = min(1.0, SHEET[0] / max(1, wide), SHEET[1] / max(1, high))
    out = (max(64, round(wide * k)), max(64, round(high * k)))
    to = [(0, 0), (out[0], 0), (out[0], out[1]), (0, out[1])]
    rows, values = [], []
    for (x, y), (u, v) in zip(to, src):
        rows += [[x, y, 1, 0, 0, 0, -u * x, -u * y], [0, 0, 0, x, y, 1, -v * x, -v * y]]
        values += [u, v]
    return photo.transform(out, Image.Transform.PERSPECTIVE, _solve(rows, values), Image.Resampling.BICUBIC)


def even_light(piece: Image.Image) -> tuple[Image.Image, float]:
    """The folds' own shadows and the lamp's shine are taken off: the 3D shape brings its own light. Also how bright it was (0..255)."""
    bright = ImageStat.Stat(piece.convert("L")).mean[0]
    # The grey veil of a photo taken against the light goes partly: all of it would paint colours the saree does not have.
    piece = Image.blend(piece, ImageOps.autocontrast(piece, cutoff=(1, 0.3), preserve_tone=True), 0.35)
    light = piece.convert("L")
    soft = light.resize((max(8, piece.width // 8), max(8, piece.height // 8))).filter(ImageFilter.MedianFilter(5)).filter(
        ImageFilter.GaussianBlur(max(4, min(piece.size) / 8 / 14))).resize(piece.size, Image.Resampling.BICUBIC)
    aim = min(150.0, max(82.0, ImageStat.Stat(soft).median[0] * 1.12))
    bands = [ImageMath.lambda_eval(lambda a: a["convert"](a["min"](a["float"](a["c"]) * a["min"](a["max"](aim / (a["float"](a["s"]) + 6), 0.55), 2.6), 255), "L"),
                                   c=band, s=soft) for band in piece.split()]
    return Image.merge("RGB", bands), bright


def cloth_from(data: bytes, read: dict[str, Any]) -> dict[str, Any]:
    if not read.get("cloth"):
        raise Refused("no_cloth")
    photo = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
    piece, bright = even_light(flat_piece(photo, corners_of(read.get("corners"))))
    box = io.BytesIO()
    piece.save(box, "WEBP", quality=84)
    try:
        tall = min(WIDTH_CM, max(15.0, float(read.get("height_cm") or 60)))
    except (TypeError, ValueError):
        tall = 60.0
    # How often the piece repeats: over the saree's width, and over the 60 cm the shape's cloth counts in along its length.
    scale = [round(60 / (tall * piece.width / piece.height), 3), round(WIDTH_CM * 0.98 / tall, 3)]
    label = read.get("label") if isinstance(read.get("label"), dict) else {}
    mrp = label.get("mrp")
    return {"cloth": box.getvalue(), "scale": scale, "clear": bool(read.get("clear", True)) and bright >= 38,
            "name": _text(read.get("name"), 60), "about": _text(" ".join(t for t in (_text(label.get("fabric"), 40), _text(read.get("about"), 240)) if t), 300),
            "highlights": [t for t in (_text(v, 90) for v in (read.get("highlights") if isinstance(read.get("highlights"), list) else [])[:3]) if t],
            "voice": re.sub(r"\S*\d\S*", "", _text(read.get("voice"), 400)).strip(), "mrp": int(mrp) if isinstance(mrp, (int, float)) and 20 <= mrp <= 200000 else 0}


# ------------------------------------------------------------------- the store --
class ClothViews:
    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        with closing(self._connect()) as conn:
            conn.execute("""CREATE TABLE IF NOT EXISTS cloth_views (
                id TEXT PRIMARY KEY, user_id TEXT NOT NULL, facts TEXT NOT NULL, cloth BLOB NOT NULL, front BLOB, kept INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL)""")
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=15)
        conn.row_factory = sqlite3.Row
        return conn

    def add(self, user: str, made: dict[str, Any]) -> str:
        view, now = uuid.uuid4().hex, _now()
        facts = {k: v for k, v in made.items() if k != "cloth"}
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM cloth_views WHERE created_at < ?", ((now - timedelta(days=KEEP_DAYS)).isoformat(),))
            conn.execute("INSERT INTO cloth_views(id, user_id, facts, cloth, created_at) VALUES(?,?,?,?,?)",
                         (view, user, json.dumps(facts, ensure_ascii=False), made["cloth"], now.isoformat()))
            conn.execute("DELETE FROM cloth_views WHERE user_id=? AND id NOT IN (SELECT id FROM cloth_views WHERE user_id=? ORDER BY kept DESC, created_at DESC LIMIT ?)",
                         (user, user, MAX_KEPT))
            conn.commit()
        return view

    def get(self, view: str) -> Optional[dict[str, Any]]:
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM cloth_views WHERE id=?", (view,)).fetchone()
        return {**json.loads(row["facts"]), "id": row["id"], "user": row["user_id"], "cloth": row["cloth"], "front": row["front"], "kept": bool(row["kept"])} if row else None

    def keep(self, user: str, view: str, *, price: int, voice: bool, front: bytes = b"", name: str = "", words: str = "") -> bool:
        """On the seller's yes: it stands on the demo shop's shelf at his price."""
        got = self.get(view)
        if not got or got["user"] != user:
            return False
        facts = {k: v for k, v in got.items() if k not in ("id", "user", "cloth", "front", "kept")}
        facts.update(price=price, say=voice, name=_text(name, 60) or facts["name"], voice=_text(words, 400) or facts["voice"])
        with closing(self._connect()) as conn:
            conn.execute("UPDATE cloth_views SET facts=?, kept=1, front=COALESCE(?, front) WHERE id=?", (json.dumps(facts, ensure_ascii=False), front or None, view))
            conn.commit()
        return True

    def drop(self, user: str, view: str) -> None:
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM cloth_views WHERE id=? AND user_id=?", (view, user))
            conn.commit()

    def kept(self, limit: int = 4) -> list[dict[str, Any]]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT id FROM cloth_views WHERE kept=1 ORDER BY created_at DESC LIMIT ?", (limit,)).fetchall()
        return [g for g in (self.get(r["id"]) for r in rows) if g]


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    if conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='cloth_views'").fetchone():
        conn.execute("DELETE FROM cloth_views WHERE user_id=?", (user,))


# --------------------------------------------------------------- the demo shelf --
_SAREE = re.compile(r"చీర|\bsarees?\b|\bsaris?\b|साड़ी|साड़ी", re.IGNORECASE)


def own_goods(names: str, base: str, kept: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The real sarees that stand in every demo shop that sells sarees: the people's own first, then the owner's two."""
    if not _SAREE.search(names):
        return []
    mine = [{"name": g["name"], "price": g["price"], "usual": g["mrp"] if g.get("mrp", 0) > g["price"] else 0, "lowest": max(1, round(g["price"] * 0.9)), "stock": 1,
             "about": g["about"], "highlights": g["highlights"], "compare": "", "image": f"{base}/api/cloth-view/{g['id']}/{'front' if g.get('front') else 'cloth'}.webp",
             "view": g["id"]} for g in kept if g.get("price")]
    return mine[:2] + [{**{k: r[k] for k in ("name", "price", "usual", "lowest", "stock", "about", "highlights", "compare")}, "image": base + r["picture"], "view": key}
                       for key, r in READY.items()]


# -------------------------------------------------------------------- the page --
def page(view: str, got: Optional[dict[str, Any]], shot: bool = False) -> str:
    """The page that draws it; it asks for nothing but its own three files."""
    config = {"mesh": "/api/app-files/saree-drape-v1.bin", "shot": 1 if shot else 0}
    config.update({"body": READY[view]["cloth"]} if view in READY else {"body": f"/api/cloth-view/{view}/cloth.webp", "mirror": 1, "scale": (got or {}).get("scale") or [1, 1]})
    return PAGE.read_text(encoding="utf-8").replace("/*CONFIG*/", json.dumps(config).replace("<", "\\u003c"))


def reader(service: Any, language: str) -> Callable[[bytes, str], dict[str, Any]]:
    return lambda data, mime: service._analyze_claude_many(PROMPT % {"lang": LANG.get(language, "English")}, [(data, mime)])
