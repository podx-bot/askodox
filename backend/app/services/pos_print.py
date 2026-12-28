"""QR print: a customer sends a file, pays the OWNER's own UPI, the shop prints (owner 2026-12-13).

Design: ``docs/designs/qr-print/design_draft.md`` section 15 (binding). Piece 1 = this server engine.

* A print order IS a front desk order (``pos_frontdesk.PosFrontDesk``): kind takeaway, today's token, lines = the
  shop's own print-rate items (``pos_print_rates`` -> ``pos_products``), qty = printed pages. Its extra state lives in
  ``pos_print_jobs``; its files in ``pos_print_files`` (the bytes on the volume, never in the database).
* Money: ASKODOX never holds it. Pay now = a collect request to the owner's own UPI (``pos_collect_refs`` kind
  ``print``, amount = the total + paise that no open request of the shop has in 24 h). A payment-voice match only
  makes the job READY TO PRINT (one staff tap); the bill is made ONCE when the owner confirms the money, or when the
  counter takes cash / UPI. Never an unpaid bill.
* Auto print (owner 2026-12-14): only on money the payment company confirmed (the shop's own Razorpay, verified).
  Piece 1 has no Razorpay print path yet, so ``auto_ok`` is always false (``gateway_verified_at`` is never set here).
* Files: PDF / JPG / PNG / WebP + an allow-list of office files ("other", downloads only). AES-256-GCM in 1 MiB
  chunks with a key derived from the field_crypt key; no key = the tool is off (503 ``print_not_ready``). Deleted 1 h
  after an unsent draft, at once on reject / cancel, 2 h after handing over, 24 h after upload at the latest
  (periodic job ``print_purge``). Files never go to any AI.
* Server flag ``print.enabled`` (default OFF): every customer surface and the print API answer 404 while it is off.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import io
import json
import os
import re
import secrets
import shutil
import sqlite3
import threading
import time
from concurrent.futures import ThreadPoolExecutor, TimeoutError as FutureTimeout
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, Iterable, List, Optional, Tuple

from app.services.pos_store import PERMISSIONS, PosError, _clean, _id

FLAG = "print.enabled"
IST = timezone(timedelta(hours=5, minutes=30))

COLOURS = ("bw", "colour")
SIDES = (1, 2)
# Paper sizes in points (1/72 inch).
SIZES: Dict[str, Tuple[int, int]] = {"A4": (595, 842), "A3": (842, 1191), "Legal": (612, 1008), "4x6": (288, 432),
                                     "5x7": (360, 504)}
OTHER_EXT = ("doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt", "ods", "odp", "txt")
IMAGE_EXT = ("jpg", "jpeg", "png", "webp")

MAX_FILE_BYTES = 25 * 1024 * 1024
MAX_BODY_BYTES = 26 * 1024 * 1024  # one file + the form around it
MAX_FILES = 10
MAX_DRAFT_BYTES = 50 * 1024 * 1024
MAX_PDF_PAGES = 300
MAX_PRINTED = 500
MAX_COPIES = 50
MAX_PIXELS = 50_000_000
MAX_BUILT_BYTES = 200 * 1024 * 1024
# The disk is 2 GB and shared with the database: the waiting files of all shops together and of one shop follow it
# (full audit 2026-12-28; before, 3 GB had to be free on a 2 GB disk, so every customer would have read "busy").
ALL_LIVE_BYTES = 400 * 1024 * 1024
SHOP_LIVE_BYTES = 100 * 1024 * 1024
JOB_SECONDS = 60
PRINT_ORDERS_PER_DAY = 300
UPLOADS_PER_IP_MINUTE = 30

DRAFT_TTL = timedelta(hours=1)
AFTER_HANDED = timedelta(hours=2)
MAX_AGE = timedelta(hours=24)
PAID_WARN = timedelta(hours=20)
AUTO_READY_AFTER = timedelta(minutes=2)
AUTO_FRESH = timedelta(minutes=10)
MATCH_WINDOW = timedelta(hours=24)  # a print: request matches a payment notice for 24 h (others: 30 min)

MAX_DEVICES = 3
PAIR_CODE_TTL = timedelta(minutes=10)
MAX_PENDING_CODES = 2000
DEVICE_IDLE = timedelta(days=30)
COOKIE = "askodox_print"
COOKIE_MAX_AGE = 180 * 24 * 3600
DEFAULT_CAP_PAISE = 10000
LINK_SECONDS = 300

CHUNK = 1 << 20
MAGIC = b"AXP1"
_FULL = 12 + CHUNK + 16

PRINT_FLOW = ("placed", "accepted", "preparing", "ready", "handed", "done")

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS pos_print_rates (business_id TEXT NOT NULL, product_id TEXT NOT NULL,"
    " colour TEXT NOT NULL, sides INTEGER NOT NULL, size TEXT NOT NULL, updated_at TEXT NOT NULL,"
    " UNIQUE (business_id, colour, sides, size))",
    "CREATE INDEX IF NOT EXISTS idx_pos_print_rates_product ON pos_print_rates(product_id)",
    "CREATE TABLE IF NOT EXISTS pos_print_files (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, order_id TEXT,"
    " draft_token TEXT NOT NULL, owner_ref TEXT NOT NULL, name TEXT NOT NULL DEFAULT '', kind TEXT NOT NULL,"
    " ext TEXT NOT NULL DEFAULT '', bytes INTEGER NOT NULL DEFAULT 0, pages INTEGER NOT NULL DEFAULT 0,"
    " page_range TEXT NOT NULL DEFAULT '', copies INTEGER NOT NULL DEFAULT 1, colour TEXT NOT NULL DEFAULT 'bw',"
    " sides INTEGER NOT NULL DEFAULT 1, size TEXT NOT NULL DEFAULT 'A4', position INTEGER NOT NULL DEFAULT 0,"
    " path TEXT NOT NULL DEFAULT '', uploaded_at TEXT NOT NULL, deleted_at TEXT)",
    "CREATE INDEX IF NOT EXISTS idx_pos_print_files_order ON pos_print_files(order_id)",
    "CREATE INDEX IF NOT EXISTS idx_pos_print_files_draft ON pos_print_files(business_id, draft_token)",
    "CREATE TABLE IF NOT EXISTS pos_print_jobs (order_id TEXT PRIMARY KEY, business_id TEXT NOT NULL,"
    " token INTEGER NOT NULL DEFAULT 0, pay_mode TEXT NOT NULL DEFAULT 'first', total_paise INTEGER NOT NULL DEFAULT 0,"
    " printed_pages INTEGER NOT NULL DEFAULT 0, summary TEXT NOT NULL DEFAULT '', request_id TEXT,"
    " paid_notice_at TEXT, customer_said_paid_at TEXT, gateway_verified_at TEXT, print_ok_at TEXT, print_ok_by TEXT,"
    " ready_at TEXT, ready_pushed_at TEXT, sent_at TEXT, sent_by TEXT, sent_how TEXT, stop_at TEXT, printed_at TEXT,"
    " billed_at TEXT, warned_at TEXT, files_gone_at TEXT, created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_pos_print_jobs_biz ON pos_print_jobs(business_id, created_at)",
    "CREATE TABLE IF NOT EXISTS pos_print_devices (id TEXT PRIMARY KEY, business_id TEXT, secret_hash TEXT NOT NULL UNIQUE,"
    " code TEXT, code_expires TEXT, browser TEXT NOT NULL DEFAULT '', os TEXT NOT NULL DEFAULT '',"
    " created_at TEXT NOT NULL, asked_at TEXT, asked_by TEXT, owner_yes_at TEXT, pc_yes_at TEXT, paired_by TEXT,"
    " paired_at TEXT, name TEXT NOT NULL DEFAULT '', last_seen TEXT, auto_print INTEGER NOT NULL DEFAULT 0,"
    " prints TEXT NOT NULL DEFAULT 'both', cap_paise INTEGER NOT NULL DEFAULT 10000, revoked INTEGER NOT NULL DEFAULT 0)",
    "CREATE INDEX IF NOT EXISTS idx_pos_print_devices_code ON pos_print_devices(code)",
]


def ensure_schema(conn: sqlite3.Connection) -> None:
    for statement in SCHEMA:
        conn.execute(statement)


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _iso(at: Optional[datetime] = None) -> str:
    return (at or _now()).isoformat()


def _ts(text: Any) -> Optional[datetime]:
    try:
        return datetime.fromisoformat(str(text)) if text else None
    except ValueError:
        return None


# ------------------------------------------------------------------------------------------------- rates
_BOTH = re.compile(r"రెండు\s*వైపుల[ాు]?|రెండు\s*సైడ్[స్]*|both\s*sides?|double\s*sided?|double|duplex|back\s*to\s*back|"
                   r"dono\s*taraf|दोनों\s*तरफ|दोनो\s*तरफ|डबल\s*साइड|two\s*sides?|2\s*sides?|2\s*side")
_ONE = re.compile(r"ఒక\s*వైపు|ఒకే\s*వైపు|one\s*sided?|one\s*side|single\s*sided?|single|1\s*side|ek\s*taraf|एक\s*तरफ")
_SIZE_WORDS = [("4x6", re.compile(r"4\s*[x×*]\s*6|photo|ఫోటో|फोटो")), ("5x7", re.compile(r"5\s*[x×*]\s*7")),
               ("A3", re.compile(r"\ba\s*3\b|ఏ\s*3|ए\s*3")), ("Legal", re.compile(r"legal|లీగల్|लीगल")),
               ("A4", re.compile(r"\ba\s*4\b|ఏ\s*4|ए\s*4"))]
_COLOUR = re.compile(r"colou?r(?:ed)?|కలర్|రంగు|రంగుల|रंगीन|कलर|rangeen")
_BW = re.compile(r"b\s*&\s*w|b\s*/\s*w|\bbw\b|black(?:\s*(?:and|&)\s*white)?|బ్లాక్(?:\s*అండ్\s*వైట్)?|నలుపు|"
                 r"ब्लैक(?:\s*एंड\s*व्हाइट)?|काला(?:\s*सफेद)?|xerox|జిరాక్స్|ज़ेरॉक्स|जेरोक्स")
_WITH_GST = re.compile(r"gst\s*తో|with\s*gst|gst\s*incl\w*|incl\w*\s*gst|gst\s*सहित|gst\s*के\s*साथ")
_NUMBER = re.compile(r"(?:₹|rs\.?|రూ\.?)?\s*(\d{1,5}(?:[.,]\d{1,2})?)\s*(?:/-)?")
_NUM_WORDS = {
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
    "ఒకటి": 1, "ఒక్క": 1, "రెండు": 2, "మూడు": 3, "నాలుగు": 4, "ఐదు": 5, "ఆరు": 6, "ఏడు": 7, "ఎనిమిది": 8,
    "తొమ్మిది": 9, "పది": 10, "एक": 1, "दो": 2, "तीन": 3, "चार": 4, "पांच": 5, "पाँच": 5, "छह": 6, "सात": 7,
    "आठ": 8, "नौ": 9, "दस": 10, "ek": 1, "do": 2, "teen": 3, "char": 4, "paanch": 5, "das": 10,
}
_FILLER = {"print", "prints", "printing", "printout", "page", "pages", "per", "each", "a", "an", "the", "rs", "rupee",
           "rupees", "and", "is", "for", "only", "sheet", "copy", "copies", "rate", "price", "gst", "with",
           "ప్రింట్", "ప్రింట్లు", "పేజీ", "పేజీకి", "పేజీలు", "రూపాయలు", "రూపాయి", "రూ", "కాపీ", "ఒక్కో", "కి",
           "ధర", "రేటు", "మరియు", "అండ్", "తో", "प्रिंट", "पेज", "पन्ना", "रुपये", "रुपया", "रु", "कॉपी", "का", "की", "के",
           "और", "प्रति", "सहित", "साथ", "rupaye", "page ka", "తో"}


def _norm(text: str) -> str:
    return re.sub(r"\s+", " ", str(text or "").lower()).strip()


def spec_key(colour: str, sides: int, size: str) -> str:
    return f"{colour}:{int(sides)}:{size}"


def spec_names(colour: str, sides: int, size: str) -> Tuple[str, str]:
    """(English, Telugu) item name made from the spec -- never typed by hand."""
    en = f"{'B&W' if colour == 'bw' else 'Colour'} print {size} · {'one side' if int(sides) == 1 else 'both sides'}"
    te = f"{'B&W' if colour == 'bw' else 'కలర్'} ప్రింట్ {size} · {'ఒక వైపు' if int(sides) == 1 else 'రెండు వైపులా'}"
    return en, te


def parse_rates(text: str) -> Dict[str, Any]:
    """The owner's words -> rate rows (nothing saved). "B&W 2, colour 10, రెండు వైపులా 1.50, A3 4".
    Missing colour = B&W, missing sides = one side, missing size = A4; "both sides" words are taken out BEFORE the
    numbers (రెండు = 2 would be read as a price); one price per spec (the last one said wins); a piece with no price or
    with words that are not understood is shown back, never guessed."""
    raw = str(text or "")
    with_gst = bool(_WITH_GST.search(_norm(raw)))
    pieces = [p for p in re.split(r"[,;\n]|\s+and\s+|\s+మరియు\s+|\s+और\s+", raw) if p.strip()]
    rows: Dict[str, Dict[str, Any]] = {}
    unparsed: List[str] = []
    for piece in pieces:
        work = " " + _norm(piece) + " "
        work = _WITH_GST.sub(" ", work)
        sides = 1
        if _BOTH.search(work):
            sides, work = 2, _BOTH.sub(" ", work)
        elif _ONE.search(work):
            work = _ONE.sub(" ", work)
        size = "A4"
        for name, pattern in _SIZE_WORDS:
            if pattern.search(work):
                size, work = name, pattern.sub(" ", work)
                break
        colour = "bw"
        if _COLOUR.search(work):
            colour, work = "colour", _COLOUR.sub(" ", work)
        elif _BW.search(work):
            work = _BW.sub(" ", work)
        prices = [m.group(1) for m in _NUMBER.finditer(work)]
        work = _NUMBER.sub(" ", work)
        words = [w for w in re.split(r"[\s.:=₹/\-]+", work) if w]
        word_prices = [w for w in words if w in _NUM_WORDS]
        leftover = [w for w in words if w not in _NUM_WORDS and w not in _FILLER]
        values = prices or [str(_NUM_WORDS[w]) for w in word_prices]
        if len(values) != 1 or leftover:
            unparsed.append(piece.strip()[:80])
            continue
        try:
            paise = int(round(float(values[0].replace(",", ".")) * 100))
        except ValueError:
            unparsed.append(piece.strip()[:80])
            continue
        if not 1 <= paise <= 100_000:
            unparsed.append(piece.strip()[:80])
            continue
        rows[spec_key(colour, sides, size)] = {"colour": colour, "sides": sides, "size": size, "price_paise": paise}
    out = list(rows.values())
    for row in out:
        row["name"], row["name_te"] = spec_names(row["colour"], row["sides"], row["size"])
    return {"rows": out, "unparsed": unparsed, "with_gst": with_gst}


def parse_range(text: Any, pages: int) -> List[int]:
    """1-based page numbers in typed order. "a-b" (a <= b) and single numbers, comma separated. "అన్నీ" / "all" /
    blank = every page."""
    value = _norm(text)
    if value in ("", "all", "అన్నీ", "అన్ని", "सब", "सभी", "sab", "anni"):
        return list(range(1, pages + 1))
    out: List[int] = []
    for part in re.split(r"[,\s]+", value):
        if not part:
            continue
        m = re.fullmatch(r"(\d{1,4})\s*-\s*(\d{1,4})", part)
        if m:
            a, b = int(m.group(1)), int(m.group(2))
            if a > b:
                raise PosError(400, "range", f"పేజీలు '{part}': మొదటి నంబర్ చిన్నదిగా ఉండాలి (start <= end).")
            numbers = list(range(a, b + 1))
        elif re.fullmatch(r"\d{1,4}", part):
            numbers = [int(part)]
        else:
            raise PosError(400, "range", f"పేజీలు '{part}' అర్థం కాలేదు. ఇలా రాయండి: 1-5, 8")
        for n in numbers:
            if not 1 <= n <= pages:
                raise PosError(400, "range", f"పేజీ {n} లేదు (ఈ ఫైల్‌లో {pages} పేజీలు).", pages=pages)
        out.extend(numbers)
    if not out:
        return list(range(1, pages + 1))
    return out


# ------------------------------------------------------------------------------------------------- crypto
def _secrets() -> List[str]:
    from app.services.secret_box import usable_secret

    primary = os.getenv("ASKODOX_FIELD_KEY") or os.getenv("ASKODOX_SECRETS_KEY") or ""
    if not usable_secret(primary):
        return []
    previous = [p.strip() for p in (os.getenv("ASKODOX_FIELD_KEY_PREVIOUS") or "").split(",") if usable_secret(p)]
    return [primary.strip(), *previous]


def _derive(secret: str) -> bytes:
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.kdf.hkdf import HKDF

    return HKDF(algorithm=hashes.SHA256(), length=32, salt=None, info=b"askodox print-files v1").derive(
        secret.encode("utf-8"))


def keys() -> List[bytes]:
    return [_derive(s) for s in _secrets()]


def ready_key() -> bool:
    return bool(_secrets())


def _aad(business_id: str, file_id: str, index: int, last: bool) -> bytes:
    return f"{business_id}:{file_id}:{index}:{1 if last else 0}".encode("utf-8")


class EncryptedWriter:
    """Writes ``MAGIC`` + 1 MiB chunks, each nonce(12) | ciphertext+tag, as the upload streams in."""

    def __init__(self, path: str, business_id: str, file_id: str, key: bytes) -> None:
        from cryptography.hazmat.primitives.ciphers.aead import AESGCM

        os.makedirs(os.path.dirname(path), exist_ok=True)
        self.path, self.business_id, self.file_id = path, business_id, file_id
        self._aes = AESGCM(key)
        self._out = open(path, "wb")
        self._out.write(MAGIC)
        self._buf = bytearray()
        self._index = 0
        self.size = 0
        self.head = b""

    def write(self, data: bytes) -> None:
        if not data:
            return
        if len(self.head) < 32:
            self.head = (self.head + bytes(data[:32]))[:32]
        self.size += len(data)
        self._buf.extend(data)
        while len(self._buf) > CHUNK:  # more follows: a full, not-last chunk
            self._emit(bytes(self._buf[:CHUNK]), last=False)
            del self._buf[:CHUNK]

    def _emit(self, chunk: bytes, last: bool) -> None:
        nonce = os.urandom(12)
        self._out.write(nonce + self._aes.encrypt(nonce, chunk, _aad(self.business_id, self.file_id, self._index, last)))
        self._index += 1

    def close(self) -> None:
        if self._out.closed:
            return
        self._emit(bytes(self._buf), last=True)
        self._buf = bytearray()
        self._out.close()

    def abort(self) -> None:
        try:
            self._out.close()
        finally:
            try:
                os.remove(self.path)
            except OSError:
                pass


def read_plain(path: str, business_id: str, file_id: str) -> bytes:
    """The file's bytes, decrypted in memory (any key of the rotation list)."""
    from cryptography.exceptions import InvalidTag
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM

    with open(path, "rb") as handle:
        data = handle.read()
    if not data.startswith(MAGIC):
        raise PosError(410, "file_gone", "ఫైల్ చదవలేకపోయాను.")
    for key in keys():
        aes = AESGCM(key)
        out = bytearray()
        pos, index = len(MAGIC), 0
        try:
            while pos < len(data):
                left = len(data) - pos
                last = left <= _FULL
                size = left if last else _FULL
                piece = data[pos:pos + size]
                out.extend(aes.decrypt(piece[:12], piece[12:], _aad(business_id, file_id, index, last)))
                pos += size
                index += 1
            return bytes(out)
        except (InvalidTag, ValueError):
            continue
    raise PosError(410, "file_gone", "ఫైల్ చదవలేకపోయాను.")


# ------------------------------------------------------------------------------------------------- counting / building
_POOL = ThreadPoolExecutor(max_workers=2, thread_name_prefix="askodox-print")


def _in_pool(fn: Callable[..., Any], *args: Any) -> Any:
    future = _POOL.submit(fn, *args)
    try:
        return future.result(timeout=JOB_SECONDS)
    except FutureTimeout:
        future.cancel()
        raise PosError(503, "busy", "ఫైల్ చదవడానికి సమయం ఎక్కువైంది. కాసేపాగి మళ్ళీ పంపండి.")


def detect_kind(head: bytes, name: str) -> Tuple[str, str]:
    """(kind, ext). Refusals raise PosError 415 with the fix line."""
    ext = (name.rsplit(".", 1)[-1].lower() if "." in name else "")[:8]
    if head.startswith(b"%PDF"):
        return "pdf", "pdf"
    if head.startswith(b"\xff\xd8\xff"):
        return "image", "jpg"
    if head.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image", "png"
    if head[:4] == b"RIFF" and head[8:12] == b"WEBP":
        return "image", "webp"
    if head[4:8] == b"ftyp" and head[8:12] in (b"heic", b"heix", b"mif1", b"msf1", b"heim", b"heis", b"hevc", b"avif"):
        raise PosError(415, "heic", "ఈ ఫోటో HEIC రకం. ఫోటోని JPG గా పంపండి (Send the photo as JPG).")
    if ext in OTHER_EXT:
        return "other", ext
    raise PosError(415, "kind", "ఈ ఫైల్ రకం తీసుకోలేం. ఫోటోని JPG గా / ఫైల్‌ని PDF గా పంపండి (Send a PDF or a JPG photo).")


def _count_pdf(data: bytes) -> int:
    from pypdf import PdfReader

    try:
        reader = PdfReader(io.BytesIO(data))
        if reader.is_encrypted:
            if not reader.decrypt(""):
                raise PosError(422, "password", "ఈ PDF కి పాస్‌వర్డ్ ఉంది. పాస్‌వర్డ్ తీసి మళ్ళీ పంపండి (Remove the password).")
        pages = len(reader.pages)
    except PosError:
        raise
    except Exception:
        raise PosError(422, "broken", "ఈ PDF తెరుచుకోలేదు. మళ్ళీ సేవ్ చేసి పంపండి (The file is broken; save it again).")
    if pages <= 0:
        raise PosError(422, "broken", "ఈ PDF లో పేజీలు లేవు.")
    if pages > MAX_PDF_PAGES:
        raise PosError(413, "too_many_pages", f"ఈ PDF లో {pages} పేజీలు. {MAX_PDF_PAGES} వరకే తీసుకుంటాం — పెద్ద జాబ్ షాప్‌కి వెళ్ళి ఇవ్వండి.")
    return pages


def _check_image(data: bytes) -> int:
    from PIL import Image

    from app.services import photo_safety

    try:
        with Image.open(io.BytesIO(data)) as img:
            width, height = photo_safety.sent_size(img)
            if width * height > MAX_PIXELS:
                raise PosError(413, "too_big_photo", "ఫోటో చాలా పెద్దది. చిన్నది చేసి పంపండి.")
            img.verify()
    except PosError:
        raise
    except Exception:
        raise PosError(422, "broken", "ఈ ఫోటో తెరుచుకోలేదు. మళ్ళీ పంపండి (The photo is broken).")
    return 1


def count_pages(kind: str, data: bytes) -> int:
    if kind == "pdf":
        return _in_pool(_count_pdf, data)
    if kind == "image":
        return _in_pool(_check_image, data)
    return 0


def _image_page(data: bytes, size: str) -> bytes:
    """One PDF page of the paper size with the photo fitted inside a 5 mm margin (upright, turned to fit best)."""
    from PIL import Image, ImageOps

    from app.services import photo_safety

    photo_safety.install()  # this may run in its own process
    paper_w, paper_h = SIZES.get(size, SIZES["A4"])
    margin = 5 * 72 / 25.4
    with Image.open(io.BytesIO(data)) as raw:
        img = ImageOps.exif_transpose(raw)
        img = img.convert("RGB")
    if (img.width > img.height) != (paper_w > paper_h) and img.width != img.height:
        img = img.rotate(90, expand=True)
    box_w, box_h = paper_w - 2 * margin, paper_h - 2 * margin
    scale = min(box_w / img.width, box_h / img.height)
    draw_w, draw_h = img.width * scale, img.height * scale
    x, y = (paper_w - draw_w) / 2, (paper_h - draw_h) / 2
    jpeg = io.BytesIO()
    img.save(jpeg, "JPEG", quality=85)
    jpg = jpeg.getvalue()
    content = f"q {draw_w:.2f} 0 0 {draw_h:.2f} {x:.2f} {y:.2f} cm /Im0 Do Q".encode("ascii")
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        (f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {paper_w} {paper_h}] /Resources << /XObject << /Im0 5 0 R >> >>"
         " /Contents 4 0 R >>").encode("ascii"),
        b"<< /Length " + str(len(content)).encode() + b" >>\nstream\n" + content + b"\nendstream",
        (f"<< /Type /XObject /Subtype /Image /Width {img.width} /Height {img.height} /ColorSpace /DeviceRGB"
         f" /BitsPerComponent 8 /Filter /DCTDecode /Length {len(jpg)} >>\nstream\n").encode("ascii") + jpg + b"\nendstream",
    ]
    out = io.BytesIO()
    out.write(b"%PDF-1.4\n")
    offsets = []
    for number, body in enumerate(objects, start=1):
        offsets.append(out.tell())
        out.write(f"{number} 0 obj\n".encode() + body + b"\nendobj\n")
    xref = out.tell()
    out.write(f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode())
    for offset in offsets:
        out.write(f"{offset:010d} 00000 n \n".encode())
    out.write(f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode())
    return out.getvalue()


def _build(parts: List[Dict[str, Any]]) -> bytes:
    """parts: [{kind, data, range, copies, sides, size}] -> ONE PDF: each file's pages x copies (collated), a blank
    page after a both-sides copy with an odd page count (not charged)."""
    from pypdf import PdfReader, PdfWriter

    writer = PdfWriter()
    for part in parts:
        if part["kind"] == "pdf":
            reader = PdfReader(io.BytesIO(part["data"]))
            if reader.is_encrypted:
                reader.decrypt("")
            pages = [reader.pages[n - 1] for n in part["range"]]
        elif part["kind"] == "image":
            pages = list(PdfReader(io.BytesIO(_image_page(part["data"], part["size"]))).pages)
        else:
            continue
        for _ in range(int(part["copies"])):
            for page in pages:
                writer.add_page(page)
            if int(part["sides"]) == 2 and len(pages) % 2 == 1:
                box = pages[-1].mediabox
                writer.add_blank_page(width=float(box.width), height=float(box.height))
    out = io.BytesIO()
    writer.write(out)
    data = out.getvalue()
    if len(data) > MAX_BUILT_BYTES:
        raise PosError(413, "too_big", "పెద్ద జాబ్ — షాప్‌కి వెళ్ళి ఇవ్వండి.")
    return data


# ------------------------------------------------------------------------------------------------- order helpers
def job_row(conn: sqlite3.Connection, order_id: str) -> Optional[sqlite3.Row]:
    try:
        return conn.execute("SELECT * FROM pos_print_jobs WHERE order_id = ?", (order_id,)).fetchone()
    except sqlite3.OperationalError:
        return None


def rate_product_ids(conn: sqlite3.Connection, business_id: str) -> set:
    try:
        return {r[0] for r in conn.execute("SELECT product_id FROM pos_print_rates WHERE business_id = ?", (business_id,))}
    except sqlite3.OperationalError:
        return set()


def _token_of(notes: str) -> int:
    m = re.match(r"Token (\d+)", notes or "")
    return int(m.group(1)) if m else 0


def ready_to_print(job: Any, stage: str) -> bool:
    if job is None or stage in ("placed", "rejected", "cancelled", "awaiting_pay") or job["sent_at"]:
        return False
    return bool(job["print_ok_at"] or job["paid_notice_at"] or job["billed_at"])


def stage_words(job: Any, stage: str, token: int = 0) -> Optional[Tuple[str, str]]:
    """(English, Telugu) customer words of a print order's stage (one place: views, pushes, the shop link page)."""
    if job is None:
        return None
    first = (job["pay_mode"] or "first") == "first"
    tok = f" · టోకెన్ {token}" if token else ""
    tok_en = f" · Token {token}" if token else ""
    words = {
        "placed": ("Sent. The shop is looking at it.", "పంపాం · షాప్ చూస్తోంది"),
        "accepted": (("Accepted. Please pay." if first else "Accepted. The shop will print it; pay at the counter."),
                     ("షాప్ తీసుకుంది · డబ్బు కట్టండి" if first else "షాప్‌లో ప్రింట్ చేస్తారు · కౌంటర్‌లో కట్టండి")),
        "preparing": ("Printing.", "ప్రింట్ అవుతోంది"),
        "ready": (f"Print ready{tok_en}. Collect it at the counter.", f"ప్రింట్ రెడీ{tok} · కౌంటర్‌లో తీసుకోండి"),
        "handed": ("Thank you!", "ధన్యవాదాలు"),
    }
    return words.get(stage)


def _job_state(job: Any, stage: str) -> str:
    if job["printed_at"] or stage in ("ready", "handed", "done"):
        return "printed"
    if job["sent_at"]:
        return "printing"
    if ready_to_print(job, stage):
        return "ready"
    return "waiting_money"


def job_view(conn: sqlite3.Connection, row: Dict[str, Any]) -> Optional[Dict[str, Any]]:
    """The print part of an order view (None for every other order)."""
    job = job_row(conn, row["id"])
    if job is None:
        return None
    files = [_file_out(f) for f in conn.execute(
        "SELECT * FROM pos_print_files WHERE order_id = ? ORDER BY position, uploaded_at", (row["id"],))]
    pay = None
    if job["request_id"]:
        try:
            req = conn.execute("SELECT * FROM pos_payment_requests WHERE id = ?", (job["request_id"],)).fetchone()
        except sqlite3.OperationalError:
            req = None
        if req is not None:
            from app.services.payment_gateway import upi_intent

            pay = {"request_id": req["id"], "amount_paise": int(req["amount_paise"]), "upi_id": req["upi_id"],
                   "payee": req["payee"], "status": req["status"],
                   "upi_link": upi_intent(req["upi_id"], req["payee"], int(req["amount_paise"]) / 100,
                                          req["label"] or "ASKODOX print", req["id"].replace("_", "")[:35])}
    return {"token": int(job["token"] or 0) or _token_of(row.get("notes") or ""), "pay_mode": job["pay_mode"],
            "total_paise": int(job["total_paise"]), "printed_pages": int(job["printed_pages"]),
            "summary": job["summary"], "files": files, "files_gone": bool(job["files_gone_at"]),
            "state": _job_state(job, row["stage"]), "ready_to_print": ready_to_print(job, row["stage"]),
            "paid_notice": bool(job["paid_notice_at"]), "customer_said_paid": bool(job["customer_said_paid_at"]),
            "billed": bool(job["billed_at"]), "sent": bool(job["sent_at"]), "printed": bool(job["printed_at"]),
            "pay": pay, "auto_ok": False}


def _file_out(f: Any) -> Dict[str, Any]:
    return {"fid": f["id"], "name": f["name"] or "ఫైల్", "kind": f["kind"], "pages": int(f["pages"]),
            "range": f["page_range"] or "all", "copies": int(f["copies"]), "colour": f["colour"],
            "sides": int(f["sides"]), "size": f["size"], "gone": bool(f["deleted_at"])}


# ------------------------------------------------------------------------------------------------- hooks
# The route layer registers the live engine; the payment-alert match and the owner's confirm reach it here.
_ENGINE: Dict[str, Any] = {"engine": None}


def register(engine: "PosPrint") -> None:
    _ENGINE["engine"] = engine


def money_seen(conn: sqlite3.Connection, request_id: str, now: Optional[datetime] = None) -> None:
    """A payment notice matched a ``print:`` request: the job is READY TO PRINT (one tap), never billed here."""
    req = conn.execute("SELECT ref_key, business_id FROM pos_payment_requests WHERE id = ?", (request_id,)).fetchone()
    key = str(req["ref_key"] or "") if req else ""
    if not key.startswith("print:"):
        return
    order_id = key[6:]
    job = job_row(conn, order_id)
    if job is None:
        return
    stamp = _iso(now)
    conn.execute("UPDATE pos_print_jobs SET paid_notice_at = COALESCE(paid_notice_at, ?) WHERE order_id = ?",
                 (stamp, order_id))
    engine = _ENGINE["engine"]
    if engine is not None:
        try:
            engine._after_money_seen(conn, order_id)
        except Exception:
            pass


def settle_request(store: Any, business_id: str, request_row: Any) -> None:
    """The owner confirmed the money of a ``print:`` request: ONE bill, paid in full by UPI (walk-in)."""
    engine = _ENGINE["engine"]
    if engine is None or engine.store is not store:
        from app.services.pos_frontdesk import PosFrontDesk
        from app.services.pos_restaurant import PosRestaurant

        desk = PosFrontDesk(store, PosRestaurant(store))
        engine = PosPrint(store, desk=lambda: desk)
    order_id = str(request_row["ref_key"])[6:]
    engine.bill(business_id, order_id, "upi", reference=request_row["id"], txn=f"print-{request_row['id']}"[:64],
                actor=request_row["confirmed_by"] or None)


def erase_user_files(db_path: str, user_id: str) -> int:
    """Account deletion: the person's print files leave the disk (and the rows lose the name)."""
    return _erase(db_path, "owner_ref = ? OR order_id IN (SELECT id FROM pos_desk_orders WHERE customer_user = ?)",
                  (user_id, user_id))


def erase_shop_files(db_path: str, business_ids: Iterable[str]) -> int:
    ids = list(business_ids)
    if not ids:
        return 0
    return _erase(db_path, f"business_id IN ({','.join('?' * len(ids))})", tuple(ids))


def _erase(db_path: str, where: str, args: tuple) -> int:
    done = 0
    with closing(sqlite3.connect(db_path, timeout=15)) as conn:
        conn.row_factory = sqlite3.Row
        tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
        if "pos_print_files" not in tables:
            return 0
        rows = conn.execute(f"SELECT id, path FROM pos_print_files WHERE deleted_at IS NULL AND ({where})", args).fetchall()
        for r in rows:
            _remove(r["path"])
            conn.execute("UPDATE pos_print_files SET deleted_at = ?, name = '', path = '' WHERE id = ?", (_iso(), r["id"]))
            done += 1
        conn.commit()
    return done


def _remove(path: str) -> None:
    if path:
        try:
            os.remove(path)
        except OSError:
            pass


# ------------------------------------------------------------------------------------------------- the engine
class PosPrint:
    def __init__(self, store: Any, *, desk: Optional[Callable[[], Any]] = None, collect: Optional[Callable[[], Any]] = None,
                 notify: Optional[Callable[..., None]] = None, files_dir: str = "", session_secret: str = "",
                 clock: Optional[Callable[[], datetime]] = None, methods: Any = None) -> None:
        self.store = store
        self._desk = desk
        self._collect = collect
        self.notify = notify or (lambda user, title, body, route, key: None)
        base = os.path.dirname(os.path.abspath(store.db_path))
        self.files_dir = files_dir or os.getenv("ASKODOX_PRINT_DIR") or os.path.join(base, "print_files")
        self.session_secret = session_secret or "askodox-print-dev-secret"
        self.clock = clock or _now
        self.methods = methods
        self._lock = threading.Lock()
        self._last_tick = 0.0
        with closing(store._connect()) as conn:
            ensure_schema(conn)

    # ------------------------------------------------------------------ basics
    def desk(self) -> Any:
        if self._desk is None:
            raise PosError(503, "print_not_ready", "ఇప్పుడు ప్రింట్ కుదరదు.")
        return self._desk()

    def now(self) -> datetime:
        return self.clock()

    def _need_key(self) -> None:
        if not ready_key():
            raise PosError(503, "print_not_ready", "ఇప్పుడు ప్రింట్ కుదరదు (the server key is not set).")

    def _owner(self, conn: sqlite3.Connection, business_id: str) -> str:
        return self.store._business_row(conn, business_id)["owner_user_id"]

    def _push(self, users: Iterable[str], title: str, body: str, route: str, key: str) -> None:
        for user in dict.fromkeys(u for u in users if u):
            try:
                self.notify(user, title[:70], body[:160], route, f"{key}:{user}"[:120])
            except Exception:
                pass

    def _people_with(self, conn: sqlite3.Connection, business_id: str, permission: str) -> List[str]:
        out = [self._owner(conn, business_id)]
        for r in conn.execute("SELECT app_user_id, role FROM pos_members WHERE business_id = ? AND active = 1"
                              " AND app_user_id IS NOT NULL", (business_id,)):
            if permission in PERMISSIONS.get(r["role"], frozenset()) and permission in self.store.permissions_of(
                    conn, business_id, r["app_user_id"], r["role"]):
                out.append(r["app_user_id"])
        return list(dict.fromkeys(out))

    def _order(self, conn: sqlite3.Connection, business_id: str, order_id: str) -> Dict[str, Any]:
        row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
        if row is None or job_row(conn, order_id) is None:
            raise PosError(404, "order", "Order not found.")
        return dict(row)

    # ------------------------------------------------------------------ rates
    def _rate_rows(self, conn: sqlite3.Connection, business_id: str) -> List[Dict[str, Any]]:
        return [{"product_id": r["product_id"], "colour": r["colour"], "sides": int(r["sides"]), "size": r["size"],
                 "price_paise": int(r["price_paise"]), "name": r["name"], "name_te": r["name_te"],
                 "rate_bp": int(r["rate_bp"]), "price_includes_tax": bool(r["price_includes_tax"])}
                for r in conn.execute(
                    "SELECT r.*, p.price_paise, p.name, p.name_te, p.rate_bp, p.price_includes_tax FROM pos_print_rates r"
                    " JOIN pos_products p ON p.id = r.product_id WHERE r.business_id = ? AND p.active = 1"
                    " ORDER BY r.colour DESC, r.size, r.sides", (business_id,))]

    def suggestions(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, int]:
        """ASKODOX's estimate for each spec from 3+ OTHER shops, rounded (``rate_estimate``: never one shop's own rate,
        by spec, never by name). Absent with fewer shops."""
        by: Dict[str, Dict[str, int]] = {}
        for r in conn.execute("SELECT r.business_id, r.colour, r.sides, r.size, p.price_paise FROM pos_print_rates r"
                              " JOIN pos_products p ON p.id = r.product_id WHERE r.business_id != ? AND p.active = 1",
                              (business_id,)):
            by.setdefault(spec_key(r["colour"], r["sides"], r["size"]), {})[r["business_id"]] = int(r["price_paise"])
        from app.services import rate_estimate

        out = {k: rate_estimate.estimate(v.values()) for k, v in by.items()}
        return {k: v for k, v in out.items() if v}

    def rates(self, business_id: str, user: str) -> Dict[str, Any]:
        with closing(self.store._connect()) as conn:
            self.store._require(conn, business_id, user, "products")
            business = self.store._business_row(conn, business_id)
            return {"rates": self._rate_rows(conn, business_id), "suggestions": self.suggestions(conn, business_id),
                    "gst_registered": business["registration_type"] != "unregistered",
                    "ready": self._customer_ready(conn, business_id)}

    def preview_rates(self, business_id: str, user: str, text: str) -> Dict[str, Any]:
        """Said / typed words -> rows to show with అవును / సరిచెయ్యి / కాదు (nothing saved)."""
        with closing(self.store._connect()) as conn:
            self.store._require(conn, business_id, user, "products")
            business = self.store._business_row(conn, business_id)
            tips = self.suggestions(conn, business_id)
        got = parse_rates(text)
        for row in got["rows"]:
            row["suggested_paise"] = tips.get(spec_key(row["colour"], row["sides"], row["size"]))
        lines = [f"{r['name_te']}: ₹{r['price_paise'] / 100:g}" for r in got["rows"]]
        reply = ("; ".join(lines) + ". సేవ్ చేయనా? అవును / సరిచెయ్యి / కాదు") if lines else "రేట్లు అర్థం కాలేదు. బాక్సుల్లో రాయండి."
        if got["unparsed"]:
            reply += " · ఇది అర్థం కాలేదు: " + ", ".join(got["unparsed"])
        gst_needed = business["registration_type"] != "unregistered"
        return {**got, "reply": reply, "gst_needed": gst_needed, "suggestions": tips}

    def save_rates(self, business_id: str, user: str, rows: List[Dict[str, Any]], *, answer: str = "yes",
                   gst_bp: Optional[int] = None, with_gst: bool = False) -> Dict[str, Any]:
        """yes (అవును) = create / update the rate items; no (సరిచెయ్యి) = nothing saved, the boxes come back to edit;
        stop (కాదు; owner 2026-12-20: no ఆపు) = nothing."""
        if answer not in ("yes", "no", "stop"):
            raise PosError(400, "answer", "answer must be yes, no or stop.")
        if answer != "yes":
            return {"saved": False, "answer": answer, "rows": rows if answer == "no" else []}
        clean: Dict[str, Dict[str, Any]] = {}
        for raw in rows or []:
            colour, size = str(raw.get("colour") or "bw"), str(raw.get("size") or "A4")
            try:
                sides, price = int(raw.get("sides") or 1), int(raw.get("price_paise") or 0)
            except (TypeError, ValueError):
                raise PosError(400, "rate", "Rate must be a number.")
            if colour not in COLOURS or sides not in SIDES or size not in SIZES:
                raise PosError(400, "spec", "Unknown print kind.")
            if not 1 <= price <= 100_000:
                raise PosError(400, "price", "ఒక పేజీ రేటు ₹0.01 నుంచి ₹1000 లోపు.")
            clean[spec_key(colour, sides, size)] = {"colour": colour, "sides": sides, "size": size, "price_paise": price}
        if not clean or len(clean) > 20:
            raise PosError(400, "rates", "Give 1-20 rates.")
        with closing(self.store._connect()) as conn:
            self.store._require(conn, business_id, user, "products")
            business = self.store._business_row(conn, business_id)
            existing = {spec_key(r["colour"], r["sides"], r["size"]): r["product_id"] for r in conn.execute(
                "SELECT * FROM pos_print_rates WHERE business_id = ?", (business_id,))}
        registered = business["registration_type"] != "unregistered"
        if registered and gst_bp is None:
            raise PosError(409, "gst_needed", "మీ షాప్‌కి GST ఉంది. ప్రింట్ మీద GST % ఎంత? (ఒక్కసారి చెప్పండి)")
        from app.services import pos_tax

        rate_bp = int(gst_bp or 0) if registered else 0
        if rate_bp not in pos_tax.ALLOWED_RATES_BP:
            raise PosError(400, "rate", "Choose a GST rate from the list.")
        includes = (not registered) or bool(with_gst)
        saved = []
        for key, spec in clean.items():
            name, name_te = spec_names(spec["colour"], spec["sides"], spec["size"])
            pid = existing.get(key)
            data = {"price_paise": spec["price_paise"], "rate_bp": rate_bp, "price_includes_tax": includes}
            if pid:
                self.store.update_product(business_id, user, pid, {**data, "active": True})
            else:
                made = self.store.add_product(business_id, user, {**data, "name": name, "name_te": name_te, "unit": "pcs",
                                                                  "track_stock": False})
                pid = made["id"]
            with closing(self.store._connect()) as conn:
                conn.execute("UPDATE pos_products SET channel = 'pos' WHERE id = ?", (pid,))
                conn.execute("INSERT INTO pos_print_rates (business_id, product_id, colour, sides, size, updated_at)"
                             " VALUES (?,?,?,?,?,?) ON CONFLICT(business_id, colour, sides, size) DO UPDATE SET"
                             " product_id = excluded.product_id, updated_at = excluded.updated_at",
                             (business_id, pid, spec["colour"], spec["sides"], spec["size"], _iso(self.now())))
            saved.append(key)
        from app.services.shop_changes import bump

        bump(business_id)
        out = self.rates(business_id, user)
        out.update(saved=True, answer="yes", reply=f"సరే. {len(saved)} రేట్లు సేవ్ చేశాం.")
        return out

    # ------------------------------------------------------------------ customer side
    def _customer_ready(self, conn: sqlite3.Connection, business_id: str) -> bool:
        if not rate_product_ids(conn, business_id):
            return False
        if self.methods is None:
            return True
        try:
            return self.methods.default_upi(self._owner(conn, business_id)) is not None
        except Exception:
            return False

    def options(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, Any]:
        rates = self._rate_rows(conn, business_id)
        return {"colours": sorted({r["colour"] for r in rates}), "sides": sorted({r["sides"] for r in rates}),
                "sizes": [s for s in SIZES if any(r["size"] == s for r in rates)],
                "rates": [{k: r[k] for k in ("colour", "sides", "size", "price_paise", "name", "name_te")} for r in rates]}

    def info(self, business_id: str) -> Dict[str, Any]:
        from app.services.pos_frontdesk import QR_PREFIX

        with closing(self.store._connect()) as conn:
            business = self.store._business_row(conn, business_id)
            ready = self._customer_ready(conn, business_id)
            opts = self.options(conn, business_id)
        return {"business_id": business_id, "name": business["name"], "code": f"{QR_PREFIX}{business_id}",
                "open": (business["status"] or "open") == "open", "ready": ready, **opts,
                "limits": {"file_mb": MAX_FILE_BYTES // (1024 * 1024), "files": MAX_FILES, "pages": MAX_PDF_PAGES,
                           "printed": MAX_PRINTED, "copies": MAX_COPIES},
                "kinds": ["pdf", *IMAGE_EXT, *OTHER_EXT]}

    def _shop_for_customer(self, conn: sqlite3.Connection, business_id: str) -> Any:
        try:
            business = self.store._business_row(conn, business_id)
        except PosError:
            raise PosError(404, "business", "Shop not found.")
        if not self._customer_ready(conn, business_id):
            raise PosError(404, "business", "This shop does not take print orders.")
        return business

    def _free_space_ok(self, conn: sqlite3.Connection, business_id: str, adding: int) -> None:
        from app.services import volume

        set_free, set_total = os.getenv("ASKODOX_PRINT_MIN_FREE_GB", ""), os.getenv("ASKODOX_PRINT_MAX_TOTAL_GB", "")
        max_total = float(set_total) * 1024 ** 3 if set_total else ALL_LIVE_BYTES
        live = conn.execute("SELECT COALESCE(SUM(bytes), 0) FROM pos_print_files WHERE deleted_at IS NULL").fetchone()[0]
        shop = conn.execute("SELECT COALESCE(SUM(bytes), 0) FROM pos_print_files WHERE deleted_at IS NULL AND business_id = ?",
                            (business_id,)).fetchone()[0]
        os.makedirs(self.files_dir, exist_ok=True)
        # A room of its own (another disk, ASKODOX_PRINT_DIR) can be given its own number; else the one rule for all.
        ok = (shutil.disk_usage(self.files_dir).free >= float(set_free) * 1024 ** 3 if set_free
              else volume.room_for(self.files_dir, adding))
        if not ok or live + adding > max_total:
            print(f"ASKODOX PRINT DISK busy room_mb={volume.room(self.files_dir) // volume.MB} live_mb={live // volume.MB}", flush=True)
            raise PosError(503, "busy", "కాసేపాగి మళ్ళీ పంపండి (busy, try again in a while).")
        if shop + adding > SHOP_LIVE_BYTES:
            raise PosError(503, "busy", "ఈ షాప్‌కి చాలా ఫైళ్ళు వచ్చాయి. కాసేపాగి పంపండి.")

    def start_upload(self, business_id: str, owner_ref: str, draft: str, name: str,
                     content_length: Optional[int] = None) -> Dict[str, Any]:
        """Checks before a single byte is read; returns the writer for the stream."""
        self._need_key()
        if content_length is not None and content_length > MAX_BODY_BYTES:
            raise PosError(413, "too_big", "ఫైల్ 25 MB కంటే పెద్దది. చిన్నది చేసి పంపండి.")
        self.tick()
        draft = re.sub(r"[^A-Za-z0-9_-]", "", str(draft or ""))[:40]
        with closing(self.store._connect()) as conn:
            self._shop_for_customer(conn, business_id)
            if draft:
                others = conn.execute("SELECT owner_ref FROM pos_print_files WHERE draft_token = ? AND business_id = ?"
                                      " LIMIT 1", (draft, business_id)).fetchone()
                if others is not None and others["owner_ref"] != owner_ref:
                    raise PosError(404, "draft", "Draft not found.")
            else:
                draft = secrets.token_urlsafe(16)
            have = conn.execute("SELECT COUNT(*), COALESCE(SUM(bytes), 0) FROM pos_print_files WHERE draft_token = ?"
                                " AND business_id = ? AND deleted_at IS NULL AND order_id IS NULL",
                                (draft, business_id)).fetchone()
            if int(have[0]) >= MAX_FILES:
                raise PosError(409, "too_many_files", f"ఒక ఆర్డర్‌కి {MAX_FILES} ఫైళ్ళు మాత్రమే.")
            if int(have[1]) >= MAX_DRAFT_BYTES:
                raise PosError(413, "too_big", "ఈ ఆర్డర్ ఫైళ్ళు 50 MB దాటాయి.")
            self._free_space_ok(conn, business_id, content_length or 0)
        file_id = "pf_" + secrets.token_urlsafe(18).replace("-", "x").replace("_", "y")
        path = os.path.join(self.files_dir, re.sub(r"[^A-Za-z0-9_]", "", business_id), f"{file_id}.bin")
        writer = EncryptedWriter(path, business_id, file_id, keys()[0])
        return {"writer": writer, "file_id": file_id, "draft": draft, "used_bytes": int(have[1]), "name": name}

    def finish_upload(self, business_id: str, owner_ref: str, state: Dict[str, Any]) -> Dict[str, Any]:
        """The stream ended: kind, page count (in a worker), then the row. Any refusal removes the file at once."""
        writer: EncryptedWriter = state["writer"]
        writer.close()
        name = re.sub(r"[\x00-\x1f/\\]", "", str(state.get("name") or "file"))[-80:] or "file"
        try:
            if writer.size <= 0:
                raise PosError(400, "empty", "ఫైల్ ఖాళీగా ఉంది.")
            if writer.size > MAX_FILE_BYTES:
                raise PosError(413, "too_big", "ఫైల్ 25 MB కంటే పెద్దది. చిన్నది చేసి పంపండి.")
            if state["used_bytes"] + writer.size > MAX_DRAFT_BYTES:
                raise PosError(413, "too_big", "ఈ ఆర్డర్ ఫైళ్ళు 50 MB దాటాయి.")
            kind, ext = detect_kind(writer.head, name)
            pages = 0
            if kind != "other":
                pages = count_pages(kind, read_plain(writer.path, business_id, state["file_id"]))
        except Exception:
            writer.abort()
            raise
        now = _iso(self.now())
        with closing(self.store._connect()) as conn:
            position = conn.execute("SELECT COUNT(*) FROM pos_print_files WHERE draft_token = ?", (state["draft"],)).fetchone()[0]
            if int(position) >= MAX_FILES:
                writer.abort()
                raise PosError(409, "too_many_files", f"ఒక ఆర్డర్‌కి {MAX_FILES} ఫైళ్ళు మాత్రమే.")
            conn.execute("INSERT INTO pos_print_files (id, business_id, draft_token, owner_ref, name, kind, ext, bytes,"
                         " pages, position, path, uploaded_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
                         (state["file_id"], business_id, state["draft"], owner_ref, name, kind, ext, writer.size, pages,
                          int(position), writer.path, now))
        return {"token": state["file_id"], "draft": state["draft"], "pages": pages, "kind": kind, "name": name,
                "bytes": writer.size,
                "url": f"/api/pos/order-desk/{business_id}/print/files/{state['file_id']}?pages={pages}&kind={kind}"}

    def upload_bytes(self, business_id: str, owner_ref: str, name: str, data: bytes, draft: str = "") -> Dict[str, Any]:
        """For tests and small callers: the same path as the stream, in one piece."""
        state = self.start_upload(business_id, owner_ref, draft, name, len(data))
        try:
            for i in range(0, len(data), 256 * 1024):
                state["writer"].write(data[i:i + 256 * 1024])
                if state["writer"].size > MAX_FILE_BYTES:
                    raise PosError(413, "too_big", "ఫైల్ 25 MB కంటే పెద్దది. చిన్నది చేసి పంపండి.")
        except Exception:
            state["writer"].abort()
            raise
        return self.finish_upload(business_id, owner_ref, state)

    def file_info(self, business_id: str, owner_ref: str, token: str) -> Dict[str, Any]:
        with closing(self.store._connect()) as conn:
            row = conn.execute("SELECT * FROM pos_print_files WHERE id = ? AND business_id = ? AND owner_ref = ?",
                               (token, business_id, owner_ref)).fetchone()
        if row is None or row["deleted_at"]:
            raise PosError(404, "file", "ఫైల్ లేదు — మళ్ళీ పంపండి.")
        return {"token": row["id"], "draft": row["draft_token"], **_file_out(row)}

    def drop_draft(self, business_id: str, owner_ref: str, draft: str) -> Dict[str, Any]:
        """కాదు (ఫైళ్ళు తీసేయి): the customer's unsent files go at once."""
        with closing(self.store._connect()) as conn:
            rows = conn.execute("SELECT id, path FROM pos_print_files WHERE business_id = ? AND draft_token = ? AND"
                                " owner_ref = ? AND order_id IS NULL AND deleted_at IS NULL",
                                (business_id, draft, owner_ref)).fetchall()
            for r in rows:
                _remove(r["path"])
                conn.execute("UPDATE pos_print_files SET deleted_at = ?, name = '', path = '' WHERE id = ?",
                             (_iso(self.now()), r["id"]))
        return {"deleted": len(rows)}

    # ------------------------------------------------------------------ the one total
    def _plan(self, conn: sqlite3.Connection, business_id: str, owner_ref: str, block: Dict[str, Any],
              *, for_order: bool = False) -> Dict[str, Any]:
        """Files + options -> per-file plan and the merged rate lines (qty = printed pages)."""
        files_in = list(block.get("files") or [])
        if not files_in or len(files_in) > MAX_FILES:
            raise PosError(400, "files", f"1-{MAX_FILES} ఫైళ్ళు ఎంచుకోండి.")
        rates = {spec_key(r["colour"], r["sides"], r["size"]): r for r in self._rate_rows(conn, business_id)}
        draft = str(block.get("draft") or "")
        first: Dict[str, Any] = {}
        plan: List[Dict[str, Any]] = []
        merged: Dict[str, int] = {}
        printed = 0
        other = False
        seen: set = set()
        for index, raw in enumerate(files_in):
            token = str(raw.get("token") or "")
            if token in seen:
                raise PosError(400, "files", "ఒకే ఫైల్ రెండుసార్లు.")
            seen.add(token)
            f = conn.execute("SELECT * FROM pos_print_files WHERE id = ? AND business_id = ?", (token, business_id)).fetchone()
            mine = f is not None and (f["owner_ref"] == owner_ref or (draft and f["owner_ref"] == f"web:{draft}"))
            if f is None or not mine or f["deleted_at"]:
                raise PosError(404, "file", "ఫైల్ లేదు — మళ్ళీ పంపండి (file not found).")
            if for_order and f["order_id"]:
                raise PosError(409, "file_used", "ఈ ఫైల్ ఇప్పటికే ఒక ఆర్డర్‌లో ఉంది.")
            pick = {k: raw.get(k, block.get(k, first.get(k))) for k in ("colour", "sides", "size")}
            colour = str(pick["colour"] or "bw")
            sides = int(pick["sides"] or 1)
            size = str(pick["size"] or ("4x6" if f["kind"] == "image" and spec_key(colour, sides, "4x6") in rates else "A4"))
            if index == 0:
                first = {"colour": colour, "sides": sides, "size": size}
            key = spec_key(colour, sides, size)
            if key not in rates:
                raise PosError(409, "no_rate", "ఈ షాప్‌లో ఈ రకం ప్రింట్ లేదు (this shop has no rate for that print).",
                               colour=colour, sides=sides, size=size)
            try:
                copies = int(raw.get("copies") or 1)
            except (TypeError, ValueError):
                raise PosError(400, "copies", "కాపీలు నంబర్‌గా రాయండి.")
            if not 1 <= copies <= MAX_COPIES:
                raise PosError(400, "copies", f"కాపీలు 1 నుంచి {MAX_COPIES}.")
            if f["kind"] == "other":
                other = True
                try:
                    told = int(raw.get("pages") or 0)
                except (TypeError, ValueError):
                    told = 0
                if not 1 <= told <= MAX_PRINTED:
                    raise PosError(400, "pages", "ఈ ఫైల్‌లో ఎన్ని పేజీలు? చెప్పండి (tell the page count).", fid=token)
                chosen, range_text = list(range(1, told + 1)), "all"
            else:
                chosen = parse_range(raw.get("range"), int(f["pages"]))
                range_text = _norm(raw.get("range")) or "all"
            count = len(chosen) * copies
            printed += count
            merged[rates[key]["product_id"]] = merged.get(rates[key]["product_id"], 0) + count
            plan.append({"token": token, "name": f["name"], "kind": f["kind"], "pages": int(f["pages"]) or len(chosen),
                         "range": range_text, "copies": copies, "colour": colour, "sides": sides, "size": size,
                         "printed": count, "position": index})
        if printed > MAX_PRINTED:
            raise PosError(413, "too_big", f"{printed} పేజీలు. పెద్ద జాబ్ — షాప్‌కి వెళ్ళి ఇవ్వండి (max {MAX_PRINTED}).")
        pay = "counter" if other or str(block.get("pay") or "") == "counter" or block.get("here") is True else "first"
        return {"files": plan, "merged": merged, "printed": printed, "pay": pay, "other": other}

    def _dry_bill(self, conn: sqlite3.Connection, business_id: str, merged: Dict[str, int]) -> Dict[str, Any]:
        """A rolled-back run of the real bill engine (tiers, offers, GST, round-off exactly as the bill later)."""
        owner = self._owner(conn, business_id)
        merged_milli = {p: q * 1000 for p, q in merged.items()}
        saved = self.store.order_discounts(conn, business_id, merged_milli)
        data = {"lines": [{"product_id": p, "qty_milli": q, **({"discount_paise": saved[p]} if saved.get(p) else {})}
                          for p, q in merged_milli.items()], "pay_full_method": "upi"}
        conn.execute("SAVEPOINT print_quote")
        try:
            invoice_id = self.store._issue(conn, business_id, owner, "owner", data, f"printquote-{secrets.token_hex(6)}",
                                           "quote")
            inv = conn.execute("SELECT totals FROM pos_invoices WHERE id = ?", (invoice_id,)).fetchone()
            lines = conn.execute("SELECT product_id, name, qty_milli, unit_price_paise, total_paise FROM pos_invoice_lines"
                                 " WHERE invoice_id = ? ORDER BY line_no", (invoice_id,)).fetchall()
            totals = json.loads(inv["totals"])
            out = {"total_paise": int(totals.get("grand_total_paise") or 0),
                   "lines": [{"product_id": l["product_id"], "name": l["name"], "qty": int(l["qty_milli"]) // 1000,
                              "unit_price_paise": int(l["unit_price_paise"]), "line_total_paise": int(l["total_paise"])}
                             for l in lines]}
        finally:
            conn.execute("ROLLBACK TO print_quote")
            conn.execute("RELEASE print_quote")
        return out

    def quote_in(self, conn: sqlite3.Connection, business_id: str, owner_ref: str, block: Dict[str, Any],
                 *, for_order: bool = False) -> Dict[str, Any]:
        plan = self._plan(conn, business_id, owner_ref, block, for_order=for_order)
        bill = self._dry_bill(conn, business_id, plan["merged"])
        summary = ", ".join(
            f"{p['printed']} {'B&W' if p['colour'] == 'bw' else 'కలర్'} {p['size']}{' రెండు వైపులా' if p['sides'] == 2 else ''}"
            for p in plan["files"])
        return {"files": plan["files"], "lines": bill["lines"], "total_paise": bill["total_paise"],
                "printed_pages": plan["printed"], "pay": plan["pay"], "counter_only": plan["other"],
                "summary": summary[:200]}

    def quote(self, business_id: str, owner_ref: str, block: Dict[str, Any]) -> Dict[str, Any]:
        self._need_key()
        with closing(self.store._connect()) as conn:
            self._shop_for_customer(conn, business_id)
            conn.execute("BEGIN")
            try:
                return self.quote_in(conn, business_id, owner_ref, block)
            finally:
                conn.execute("ROLLBACK")

    # ------------------------------------------------------------------ placing (called by PosFrontDesk.place)
    def lines_for(self, conn: sqlite3.Connection, business_id: str, owner_ref: str, block: Dict[str, Any]) -> Dict[str, Any]:
        """The desk lines of a print order: one line per rate item, qty = printed pages (1..500), no menu check, no
        stock, no hold. Prices = the dry run's unit prices; the job keeps the total."""
        self._need_key()
        if not self._customer_ready(conn, business_id):
            raise PosError(404, "business", "This shop does not take print orders.")
        day_start = self.now().astimezone(IST).replace(hour=0, minute=0, second=0, microsecond=0).astimezone(timezone.utc)
        today = conn.execute("SELECT COUNT(*) FROM pos_print_jobs WHERE business_id = ? AND created_at >= ?",
                             (business_id, day_start.isoformat())).fetchone()[0]
        if int(today) >= PRINT_ORDERS_PER_DAY:
            raise PosError(429, "busy", "ఈ రోజు ఈ షాప్‌కి ప్రింట్ ఆర్డర్లు చాలా వచ్చాయి — షాప్‌కి వెళ్ళండి.")
        quote = self.quote_in(conn, business_id, owner_ref, block, for_order=True)
        seen = block.get("seen_total")
        if seen is not None and int(seen) != quote["total_paise"]:
            raise PosError(409, "total_changed", "మొత్తం మారింది. కొత్త మొత్తం చూసి పంపండి.", total_paise=quote["total_paise"])
        items = [{"product_id": l["product_id"], "name": l["name"], "qty_milli": l["qty"] * 1000, "note": "",
                  "price_paise": l["unit_price_paise"]} for l in quote["lines"]]
        return {"items": items, "quote": quote}

    def attach(self, conn: sqlite3.Connection, business_id: str, order_id: str, token: int, quote: Dict[str, Any]) -> None:
        now = _iso(self.now())
        for f in quote["files"]:
            conn.execute("UPDATE pos_print_files SET order_id = ?, page_range = ?, copies = ?, colour = ?, sides = ?,"
                         " size = ?, position = ?, pages = CASE WHEN kind = 'other' THEN ? ELSE pages END WHERE id = ?",
                         (order_id, f["range"], f["copies"], f["colour"], f["sides"], f["size"], f["position"],
                          f["pages"], f["token"]))
        conn.execute("INSERT INTO pos_print_jobs (order_id, business_id, token, pay_mode, total_paise, printed_pages,"
                     " summary, created_at) VALUES (?,?,?,?,?,?,?,?)",
                     (order_id, business_id, token, quote["pay"], quote["total_paise"], quote["printed_pages"],
                      quote["summary"], now))

    # ------------------------------------------------------------------ money
    def _unique_amount(self, conn: sqlite3.Connection, business_id: str, total: int) -> int:
        since = _iso(self.now() - MATCH_WINDOW)
        taken = {int(r[0]) for r in conn.execute(
            "SELECT amount_paise FROM pos_payment_requests WHERE business_id = ? AND status IN ('pending', 'matched')"
            " AND created_at >= ?", (business_id, since))}
        for extra in range(1, 100):
            amount = total + extra
            if amount % 100 and amount not in taken:
                return amount
        for extra in range(101, 10_000):  # 99 open requests near this total: the next free paise above it
            amount = total + extra
            if amount % 100 and amount not in taken:
                return amount
        raise PosError(429, "busy", "ఇప్పుడు కాలేదు. కాసేపు ఆగి మళ్ళీ నొక్కండి.")

    def pay(self, user: str, order_id: str) -> Dict[str, Any]:
        """The customer opened Pay: ONE request to the owner's own UPI (made by the system as the owner)."""
        if self._collect is None:
            raise PosError(503, "print_not_ready", "Payments are not ready.")
        collect = self._collect()  # its tables exist from here on
        with closing(self.store._connect()) as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND customer_user = ?", (order_id, user)).fetchone()
            job = job_row(conn, order_id) if row else None
            if row is None or job is None:
                raise PosError(404, "order", "Order not found.")
            if row["stage"] in ("placed", "awaiting_pay"):
                raise PosError(409, "stage", "షాప్ ఇంకా తీసుకోలేదు. కొంచెం ఆగండి.")
            if row["stage"] in ("rejected", "cancelled", "done") or job["billed_at"] or job["files_gone_at"]:
                raise PosError(409, "stage", "ఈ ఆర్డర్ మూసేశారు / డబ్బు అందింది.")
            if job["pay_mode"] != "first":
                raise PosError(409, "counter", "కౌంటర్‌లో కట్టండి.")
            business_id = row["business_id"]
            owner = self._owner(conn, business_id)
            if job["request_id"]:
                req = conn.execute("SELECT * FROM pos_payment_requests WHERE id = ?", (job["request_id"],)).fetchone()
                if req is not None and req["status"] in ("pending", "matched", "confirmed"):
                    return self._pay_out(req, job)
            amount = self._unique_amount(conn, business_id, int(job["total_paise"]))
            token = int(job["token"] or 0)
        out = collect.create_request(business_id, owner, {"amount_paise": amount, "label": f"ASKODOX {token}",
                                                                  "ref_key": f"print:{order_id}"}, any_member=True)
        with closing(self.store._connect()) as conn:
            conn.execute("UPDATE pos_print_jobs SET request_id = ? WHERE order_id = ?", (out["id"], order_id))
            req = conn.execute("SELECT * FROM pos_payment_requests WHERE id = ?", (out["id"],)).fetchone()
            job = job_row(conn, order_id)
        return self._pay_out(req, job)

    @staticmethod
    def _pay_out(req: Any, job: Any) -> Dict[str, Any]:
        from app.services.payment_gateway import upi_intent

        amount = int(req["amount_paise"])
        return {"request_id": req["id"], "amount_paise": amount, "amount_text": f"₹{amount / 100:.2f}",
                "upi_id": req["upi_id"], "payee": req["payee"], "status": req["status"], "token": int(job["token"] or 0),
                "upi_link": upi_intent(req["upi_id"], req["payee"], amount / 100, req["label"] or "ASKODOX print",
                                       req["id"].replace("_", "")[:35]),
                "note": "ఈ మొత్తం సరిగ్గా కట్టండి (పైసలతో సహా) — షాప్‌కి మీ డబ్బు ఏదో తెలుస్తుంది."}

    def said_paid(self, user: str, order_id: str) -> Dict[str, Any]:
        """"కట్టాను": the owner (and people with collect) get a yes / no "టోకెన్ 12 ₹96.37 వచ్చిందా?"."""
        with closing(self.store._connect()) as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND customer_user = ?", (order_id, user)).fetchone()
            job = job_row(conn, order_id) if row else None
            if row is None or job is None:
                raise PosError(404, "order", "Order not found.")
            if job["customer_said_paid_at"]:
                return {"ok": True, "again": True}
            amount = int(job["total_paise"])
            if job["request_id"]:
                req = conn.execute("SELECT amount_paise FROM pos_payment_requests WHERE id = ?", (job["request_id"],)).fetchone()
                amount = int(req["amount_paise"]) if req else amount
            conn.execute("UPDATE pos_print_jobs SET customer_said_paid_at = ? WHERE order_id = ?", (_iso(self.now()), order_id))
            people = self._people_with(conn, row["business_id"], "collect")
        self._push(people, f"టోకెన్ {job['token']} ₹{amount / 100:.2f} వచ్చిందా?", "కస్టమర్ కట్టాను అన్నారు · అవును / కాదు",
                   f"/desk/{row['business_id']}", f"print:{order_id}:said")
        from app.services.shop_changes import bump

        bump(row["business_id"])
        return {"ok": True}

    def bill(self, business_id: str, order_id: str, method: str, *, reference: str = "", txn: str = "",
             actor: Optional[str] = None) -> Dict[str, Any]:
        """ONE bill, paid in full by ``method``, walk-in. A second money record never makes a second bill: the owner
        is told "రెండుసార్లు కట్టారు"."""
        desk = self.desk()
        with closing(self.store._connect()) as conn:
            row = self._order(conn, business_id, order_id)
            job = job_row(conn, order_id)
            owner = self._owner(conn, business_id)
        if row["invoice_id"] or job["billed_at"]:
            self._push([owner], f"టోకెన్ {job['token']} రెండుసార్లు కట్టారు", "ఒక డబ్బు తిరిగి ఇవ్వండి (paid twice)",
                       f"/desk/{business_id}", f"print:{order_id}:twice:{reference or method}")
            raise PosError(409, "paid_twice", "ఈ ఆర్డర్‌కి బిల్ అయిపోయింది — రెండుసార్లు కట్టారా? చూడండి.")
        if row["stage"] in ("rejected", "cancelled"):
            raise PosError(409, "stage", "This order is closed.")
        actor = actor or owner
        restaurant = desk.restaurant
        if not row["pos_order_id"]:
            made = restaurant.open_order(business_id, owner, {"kind": "takeaway", "notes": f"print {order_id}"})
            items = json.loads(row["items_json"])
            restaurant.add_items(business_id, owner, made["id"], [
                {"product_id": i["product_id"], "qty_milli": i["qty_milli"], "client_txn_id": f"{order_id}:{i['product_id']}"}
                for i in items])
            with closing(self.store._connect()) as conn:
                conn.execute("UPDATE pos_desk_orders SET pos_order_id = ? WHERE id = ?", (made["id"], order_id))
        billed_by = actor
        with closing(self.store._connect()) as conn:
            role = self.store.role_of(conn, business_id, actor)
            if role is None or "sell" not in self.store.permissions_of(conn, business_id, actor, role):
                billed_by = owner
        out = desk.bill(business_id, billed_by, order_id, client_txn_id=txn or f"print-{order_id}"[:64],
                        pay_full={"method": method, "reference": reference})
        with closing(self.store._connect()) as conn:
            conn.execute("UPDATE pos_print_jobs SET billed_at = COALESCE(billed_at, ?) WHERE order_id = ?",
                         (_iso(self.now()), order_id))
        self._became_ready(business_id, order_id)
        return out

    def confirm_money(self, business_id: str, user: str, order_id: str, method: str) -> Dict[str, Any]:
        """Shop: "డబ్బు వచ్చింది" / counter "క్యాష్ / UPI తీసుకున్నాం". UPI with an open request = the owner confirms
        that request (bill via settle); otherwise a bill paid in full with that method."""
        if method not in ("cash", "upi"):
            raise PosError(400, "method", "method must be cash or upi.")
        with closing(self.store._connect()) as conn:
            self.store._require(conn, business_id, user, "collect")
            self.store._require(conn, business_id, user, "sell")
            self._order(conn, business_id, order_id)
            job = job_row(conn, order_id)
            req = conn.execute("SELECT * FROM pos_payment_requests WHERE id = ?", (job["request_id"],)).fetchone() \
                if job["request_id"] else None
        if method == "upi" and req is not None and req["status"] in ("pending", "matched") and not job["billed_at"]:
            self._collect().decide_request(business_id, user, req["id"], "confirm", checked_bank=True)
            with closing(self.store._connect()) as conn:
                billed = job_row(conn, order_id)["billed_at"]
            if not billed:  # settle could not bill (logged): try once more here so the order is not left without a bill
                self.bill(business_id, order_id, "upi", reference=req["id"], txn=f"print-{req['id']}"[:64], actor=user)
        else:
            self.bill(business_id, order_id, method, reference=method, txn=f"print-{order_id}-{method}"[:64], actor=user)
        return self.desk().order(business_id, user, order_id)

    # ------------------------------------------------------------------ shop taps
    def print_ok(self, business_id: str, user: str, order_id: str) -> Dict[str, Any]:
        """"ప్రింట్ చేయి": print ok only (the shop's own risk), never money."""
        with closing(self.store._connect()) as conn:
            self.store._require(conn, business_id, user, "sell")
            row = self._order(conn, business_id, order_id)
            if row["stage"] in ("placed", "rejected", "cancelled", "done"):
                raise PosError(409, "stage", "Accept the order first." if row["stage"] == "placed" else "This order is closed.")
            conn.execute("UPDATE pos_print_jobs SET print_ok_at = COALESCE(print_ok_at, ?), print_ok_by = COALESCE(print_ok_by, ?)"
                         " WHERE order_id = ?", (_iso(self.now()), user, order_id))
        self._became_ready(business_id, order_id)
        return self.desk().order(business_id, user, order_id)

    def claim(self, business_id: str, actor: str, order_id: str, *, how: str = "tap", device_id: str = "") -> Dict[str, Any]:
        """Atomic: one claim per job (two PCs / a reload / phone + PC never print twice)."""
        now = self.now()
        with self.store._tx() as conn:
            row = self._order(conn, business_id, order_id)
            job = job_row(conn, order_id)
            if job["sent_at"]:
                raise PosError(409, "already_claimed", "ఇది ఇప్పటికే ప్రింట్‌కి వెళ్ళింది.")
            if not ready_to_print(job, row["stage"]) or row["stage"] not in ("accepted",):
                raise PosError(409, "not_ready", "ఇంకా ప్రింట్‌కి రెడీ కాలేదు (డబ్బు / ప్రింట్ ఓకే కావాలి).")
            if job["files_gone_at"]:
                raise PosError(410, "file_gone", "ఫైల్ తీసేశాం — కస్టమర్ మళ్ళీ పంపాలి.")
            got = conn.execute("UPDATE pos_print_jobs SET sent_at = ?, sent_by = ?, sent_how = ? WHERE order_id = ? AND"
                               " sent_at IS NULL", (now.isoformat(), device_id or actor, how, order_id)).rowcount
            if not got:
                raise PosError(409, "already_claimed", "ఇది ఇప్పటికే ప్రింట్‌కి వెళ్ళింది.")
            desk = self.desk()
            desk._set_stage(conn, row, "preparing", actor, "ప్రింట్‌కి పంపారు (sent to print)")
        self.desk()._tell_customer(row, "preparing")
        from app.services.shop_changes import bump

        bump(business_id)
        return {"order_id": order_id, "stage": "preparing", "sent_how": how}

    def printed(self, business_id: str, actor: str, order_id: str) -> Dict[str, Any]:
        """"ప్రింట్ అయింది" -> ready; the customer is told."""
        with self.store._tx() as conn:
            row = self._order(conn, business_id, order_id)
            job = job_row(conn, order_id)
            if not job["sent_at"]:
                raise PosError(409, "not_claimed", "ముందు ప్రింట్ చేయండి.")
            if row["stage"] != "preparing":
                return {"order_id": order_id, "stage": row["stage"]}
            conn.execute("UPDATE pos_print_jobs SET printed_at = COALESCE(printed_at, ?) WHERE order_id = ?",
                         (_iso(self.now()), order_id))
            self.desk()._set_stage(conn, row, "ready", actor, "ప్రింట్ అయింది (printed)")
        self.desk()._tell_customer(row, "ready")
        from app.services.shop_changes import bump

        bump(business_id)
        return {"order_id": order_id, "stage": "ready"}

    def stop(self, business_id: str, actor: str, order_id: str) -> Dict[str, Any]:
        """An auto job: "ఆగు" keeps it from moving to ready by itself."""
        with closing(self.store._connect()) as conn:
            self._order(conn, business_id, order_id)
            conn.execute("UPDATE pos_print_jobs SET stop_at = COALESCE(stop_at, ?) WHERE order_id = ?",
                         (_iso(self.now()), order_id))
        return {"order_id": order_id, "stopped": True}

    def _became_ready(self, business_id: str, order_id: str) -> None:
        with self.store._tx() as conn:
            self._after_money_seen(conn, order_id)

    def _after_money_seen(self, conn: sqlite3.Connection, order_id: str) -> None:
        """Ready to print now -> ONE push to the people of the desk "kitchen" event (the shop's routing)."""
        job = job_row(conn, order_id)
        row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
        if job is None or row is None:
            return
        business_id = row["business_id"]
        if job["billed_at"] and row["stage"] in ("rejected", "cancelled"):
            return
        if row["stage"] in ("rejected", "cancelled") and job["paid_notice_at"]:
            owner = self._owner(conn, business_id)
            self._push([owner], f"టోకెన్ {job['token']} డబ్బు తిరిగి ఇవ్వండి", "ఆర్డర్ మూసేశాం, కానీ డబ్బు వచ్చింది (return it)",
                       f"/desk/{business_id}", f"print:{order_id}:return")
            return
        if job["paid_notice_at"] and job["billed_at"] is None and row["invoice_id"]:
            owner = self._owner(conn, business_id)
            self._push([owner], f"టోకెన్ {job['token']} రెండుసార్లు కట్టారు", "ఒక డబ్బు తిరిగి ఇవ్వండి (paid twice)",
                       f"/desk/{business_id}", f"print:{order_id}:twice:notice")
        if not ready_to_print(job, row["stage"]):
            return
        now = _iso(self.now())
        if not job["ready_at"]:
            conn.execute("UPDATE pos_print_jobs SET ready_at = ? WHERE order_id = ?", (now, order_id))
        if not job["ready_pushed_at"]:
            conn.execute("UPDATE pos_print_jobs SET ready_pushed_at = ? WHERE order_id = ?", (now, order_id))
            try:
                targets = self.desk()._targets(conn, business_id, "kitchen")
            except Exception:
                targets = [self._owner(conn, business_id)]
            colour = "B&W" if "B&W" in (job["summary"] or "") or "కలర్" not in (job["summary"] or "") else "కలర్"
            self._push(targets, f"🖨 టోకెన్ {job['token']} · {job['printed_pages']} పేజీలు {colour} · ప్రింట్ చేయండి",
                       job["summary"] or "", f"/desk/{business_id}", f"print:{order_id}:ready")
        from app.services.shop_changes import bump

        bump(business_id)

    def on_closed(self, order_id: str, why: str = "") -> None:
        """Reject / cancel / expiry: files go at once, an open request is cancelled; matched money -> "return it"."""
        with self.store._tx() as conn:
            job = job_row(conn, order_id)
            if job is None:
                return
            business_id = job["business_id"]
            self._delete_files(conn, "order_id = ?", (order_id,))
            conn.execute("UPDATE pos_print_jobs SET files_gone_at = COALESCE(files_gone_at, ?) WHERE order_id = ?",
                         (_iso(self.now()), order_id))
            if job["request_id"]:
                req = conn.execute("SELECT status, amount_paise FROM pos_payment_requests WHERE id = ?",
                                   (job["request_id"],)).fetchone()
                if req is not None and req["status"] == "pending":
                    conn.execute("UPDATE pos_payment_requests SET status = 'cancelled', updated_at = ? WHERE id = ?",
                                 (_iso(self.now()), job["request_id"]))
                elif req is not None and req["status"] in ("matched", "confirmed") and not job["billed_at"]:
                    owner = self._owner(conn, business_id)
                    self._push([owner], f"టోకెన్ {job['token']} డబ్బు తిరిగి ఇవ్వండి",
                               f"₹{int(req['amount_paise']) / 100:.2f} వచ్చింది, ఆర్డర్ మూసేశాం (return it)",
                               f"/desk/{business_id}", f"print:{order_id}:return")

    def _delete_files(self, conn: sqlite3.Connection, where: str, args: tuple) -> int:
        rows = conn.execute(f"SELECT id, path FROM pos_print_files WHERE deleted_at IS NULL AND ({where})", args).fetchall()
        for r in rows:
            _remove(r["path"])
            conn.execute("UPDATE pos_print_files SET deleted_at = ?, name = '', path = '' WHERE id = ?",
                         (_iso(self.now()), r["id"]))
        return len(rows)

    # ------------------------------------------------------------------ the built file
    def build_pdf(self, business_id: str, order_id: str) -> bytes:
        self._need_key()
        with closing(self.store._connect()) as conn:
            files = conn.execute("SELECT * FROM pos_print_files WHERE order_id = ? AND business_id = ? ORDER BY position",
                                 (order_id, business_id)).fetchall()
        if not files or any(f["deleted_at"] for f in files):
            raise PosError(410, "file_gone", "ఫైల్ తీసేశాం — కస్టమర్ మళ్ళీ పంపాలి.")
        parts = []
        for f in files:
            if f["kind"] == "other":
                continue
            data = read_plain(f["path"], business_id, f["id"])
            parts.append({"kind": f["kind"], "data": data, "copies": int(f["copies"]), "sides": int(f["sides"]),
                          "size": f["size"], "range": parse_range(f["page_range"], int(f["pages"]))})
        if not parts:
            raise PosError(409, "only_other", "ఈ ఆర్డర్‌లో PDF / ఫోటో లేవు — ఫైళ్ళు డౌన్‌లోడ్ చేసి ప్రింట్ చేయండి.")
        return _in_pool(_build, parts)

    def other_file(self, business_id: str, order_id: str, file_id: str) -> Tuple[bytes, str]:
        self._need_key()
        with closing(self.store._connect()) as conn:
            f = conn.execute("SELECT * FROM pos_print_files WHERE id = ? AND order_id = ? AND business_id = ?",
                             (file_id, order_id, business_id)).fetchone()
        if f is None or f["deleted_at"]:
            raise PosError(410, "file_gone", "ఫైల్ తీసేశాం.")
        name = re.sub(r"[^A-Za-z0-9._ -]", "_", f["name"] or f"file.{f['ext']}")[-60:] or f"file.{f['ext']}"
        return read_plain(f["path"], business_id, f["id"]), name

    def opened(self, business_id: str, order_id: str, who: str) -> None:
        """Every download writes a desk event ("ఫైల్ తెరిచారు · <who>")."""
        with self.store._tx() as conn:
            row = conn.execute("SELECT stage FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
            if row is not None:
                conn.execute("INSERT INTO pos_desk_events (order_id, business_id, stage, actor, note, at) VALUES"
                             " (?,?,?,?,?,?)", (order_id, business_id, row["stage"], who[:60], f"ఫైల్ తెరిచారు · {who[-12:]}",
                                                _iso(self.now())))

    # ------------------------------------------------------------------ the phone's signed link
    def _sign(self, payload: bytes) -> str:
        return base64.urlsafe_b64encode(hmac.new(self.session_secret.encode("utf-8"), payload, hashlib.sha256).digest()
                                        ).rstrip(b"=").decode("ascii")

    def make_link(self, business_id: str, user: str, order_id: str, file_id: str = "") -> Dict[str, Any]:
        with closing(self.store._connect()) as conn:
            self.store._require(conn, business_id, user, "sell")
            self._order(conn, business_id, order_id)
            job = job_row(conn, order_id)
        if not job["sent_at"]:
            raise PosError(409, "not_claimed", "ముందు 'ప్రింట్ చేయి' నొక్కండి.")
        expires = int(self.now().timestamp()) + LINK_SECONDS
        payload = f"{business_id}|{order_id}|{file_id}|{user}|{expires}".encode("utf-8")
        signed = base64.urlsafe_b64encode(payload).rstrip(b"=").decode("ascii") + "." + self._sign(payload)
        return {"url": "/api/pos/print/f/" + signed, "expires_in": LINK_SECONDS,
                "line": "ప్రింట్ అయ్యాక Downloads లో ఫైల్ తీసేయండి"}

    def open_link(self, signed: str) -> Tuple[bytes, str, str]:
        """(bytes, media type, file name). The link is the user's: their role is checked again now."""
        try:
            body, sig = str(signed).split(".", 1)
            payload = base64.urlsafe_b64decode(body + "=" * (-len(body) % 4))
        except (ValueError, TypeError):
            raise PosError(404, "link", "Link not found.")
        if not hmac.compare_digest(self._sign(payload), sig):
            raise PosError(404, "link", "Link not found.")
        try:
            business_id, order_id, file_id, user, expires = payload.decode("utf-8").split("|")
        except ValueError:
            raise PosError(404, "link", "Link not found.")
        if int(expires) < int(self.now().timestamp()):
            raise PosError(410, "expired", "లింక్ గడువు అయిపోయింది. మళ్ళీ తెరవండి.")
        with closing(self.store._connect()) as conn:
            self.store._require(conn, business_id, user, "sell")
        if file_id:
            data, name = self.other_file(business_id, order_id, file_id)
            self.opened(business_id, order_id, user)
            return data, "application/octet-stream", name
        data = self.build_pdf(business_id, order_id)
        self.opened(business_id, order_id, user)
        return data, "application/pdf", f"print-{order_id[-6:]}.pdf"

    # ------------------------------------------------------------------ the PC (device) side
    @staticmethod
    def _hash(secret: str) -> str:
        return hashlib.sha256(("askodox-print-device:" + secret).encode("utf-8")).hexdigest()

    @staticmethod
    def _agent(user_agent: str) -> Tuple[str, str]:
        ua = str(user_agent or "")
        browser = "Edge" if "Edg/" in ua else "Chrome" if "Chrome/" in ua else "Firefox" if "Firefox/" in ua \
            else "Safari" if "Safari/" in ua else "Browser"
        system = "Windows" if "Windows" in ua else "Android" if "Android" in ua else "Mac" if "Mac OS" in ua \
            else "Linux" if "Linux" in ua else "Computer"
        return browser, system

    def device_start(self, user_agent: str = "") -> Dict[str, Any]:
        now = self.now()
        secret = secrets.token_urlsafe(32)
        browser, system = self._agent(user_agent)
        with self.store._tx() as conn:
            conn.execute("DELETE FROM pos_print_devices WHERE business_id IS NULL AND code_expires < ?", (now.isoformat(),))
            pending = conn.execute("SELECT COUNT(*) FROM pos_print_devices WHERE business_id IS NULL").fetchone()[0]
            if int(pending) >= MAX_PENDING_CODES:
                raise PosError(429, "busy", "ఇప్పుడు కాలేదు. కాసేపు ఆగి మళ్ళీ నొక్కండి.")
            for _ in range(20):
                code = f"{secrets.randbelow(1_000_000):06d}"
                if conn.execute("SELECT 1 FROM pos_print_devices WHERE code = ? AND code_expires >= ?",
                                (code, now.isoformat())).fetchone() is None:
                    break
            else:
                raise PosError(429, "busy", "ఇప్పుడు కాలేదు. కాసేపు ఆగి మళ్ళీ నొక్కండి.")
            conn.execute("INSERT INTO pos_print_devices (id, secret_hash, code, code_expires, browser, os, created_at)"
                         " VALUES (?,?,?,?,?,?,?)", (_id("pdv"), self._hash(secret), code,
                                                     (now + PAIR_CODE_TTL).isoformat(), browser, system, now.isoformat()))
        return {"code": code, "secret": secret, "expires_in": int(PAIR_CODE_TTL.total_seconds())}

    def _device(self, conn: sqlite3.Connection, secret: str) -> Any:
        if not secret:
            raise PosError(401, "device", "ఈ కంప్యూటర్ జత కాలేదు.")
        row = conn.execute("SELECT * FROM pos_print_devices WHERE secret_hash = ?", (self._hash(secret),)).fetchone()
        if row is None or row["revoked"]:
            raise PosError(401, "device", "ఈ కంప్యూటర్ జత కాలేదు / తీసేశారు.")
        return row

    def device_me(self, secret: str) -> Dict[str, Any]:
        with closing(self.store._connect()) as conn:
            row = self._device(conn, secret)
            if row["paired_at"]:
                return {"state": "paired", "shop": self.store._business_row(conn, row["business_id"])["name"],
                        "auto_print": False, "prints": row["prints"]}
            if row["business_id"] and row["owner_yes_at"]:
                return {"state": "asked", "shop": self.store._business_row(conn, row["business_id"])["name"]}
            if _ts(row["code_expires"]) and _ts(row["code_expires"]) < self.now():
                return {"state": "expired"}
            return {"state": "waiting", "code": row["code"]}

    def device_answer(self, secret: str, yes: bool) -> Dict[str, Any]:
        """The PC's own yes / no to "ఇది మీ షాపేనా?". Paired = the owner's yes + this yes."""
        with self.store._tx() as conn:
            row = self._device(conn, secret)
            if not row["business_id"] or not row["owner_yes_at"]:
                raise PosError(409, "not_asked", "ముందు ఫోన్‌లో కోడ్ రాయండి.")
            if not yes:
                conn.execute("UPDATE pos_print_devices SET revoked = 1 WHERE id = ?", (row["id"],))
                return {"state": "refused"}
            count = conn.execute("SELECT COUNT(*) FROM pos_print_devices WHERE business_id = ? AND paired_at IS NOT NULL"
                                 " AND revoked = 0", (row["business_id"],)).fetchone()[0]
            if int(count) >= MAX_DEVICES:
                raise PosError(409, "too_many_devices", f"ఒక షాప్‌కి {MAX_DEVICES} కంప్యూటర్లు మాత్రమే. ఒకటి తీసేయండి.")
            now = _iso(self.now())
            conn.execute("UPDATE pos_print_devices SET pc_yes_at = ?, paired_at = ?, code = NULL, last_seen = ? WHERE id = ?",
                         (now, now, now, row["id"]))
            owner = self._owner(conn, row["business_id"])
            shop = self.store._business_row(conn, row["business_id"])["name"]
        self._push([owner], "🖨 కొత్త కంప్యూటర్ జత అయింది", f"{row['browser']} · {row['os']} · {shop}",
                   f"/desk/{row['business_id']}", f"print:device:{row['id']}")
        return {"state": "paired", "shop": shop}

    def device_preview(self, business_id: str, user: str, code: str) -> Dict[str, Any]:
        """What the app shows before the owner's yes: "Chrome · Windows · 40 సెకన్ల క్రితం"."""
        with closing(self.store._connect()) as conn:
            self.store._require(conn, business_id, user, "settings" if self._is_owner(conn, business_id, user) else "sell")
            self._may_pair(conn, business_id, user)
            row = self._code_row(conn, code)
        age = int((self.now() - _ts(row["created_at"])).total_seconds())
        return {"browser": row["browser"], "os": row["os"], "seconds_ago": age,
                "line": f"{row['browser']} · {row['os']} · {age} సెకన్ల క్రితం"}

    def _is_owner(self, conn: sqlite3.Connection, business_id: str, user: str) -> bool:
        return self.store.role_of(conn, business_id, user) == "owner"

    def _may_pair(self, conn: sqlite3.Connection, business_id: str, user: str) -> None:
        if self.store.role_of(conn, business_id, user) not in ("owner", "manager"):
            raise PosError(403, "permission", "Only the owner or a manager pairs a computer.")

    def _code_row(self, conn: sqlite3.Connection, code: str) -> Any:
        code = re.sub(r"\D", "", str(code or ""))
        row = conn.execute("SELECT * FROM pos_print_devices WHERE code = ? AND business_id IS NULL AND revoked = 0"
                           " AND code_expires >= ?", (code, _iso(self.now()))).fetchone()
        if len(code) != 6 or row is None:
            raise PosError(404, "code", "ఈ కోడ్ సరిగ్గా లేదు / గడువు అయిపోయింది. కంప్యూటర్‌లో కొత్త కోడ్ చూడండి.")
        return row

    def device_pair(self, business_id: str, user: str, code: str) -> Dict[str, Any]:
        """The owner / manager's yes for that code. The PC must say yes too."""
        with self.store._tx() as conn:
            self.store._business_row(conn, business_id)
            self._may_pair(conn, business_id, user)
            row = self._code_row(conn, code)
            count = conn.execute("SELECT COUNT(*) FROM pos_print_devices WHERE business_id = ? AND revoked = 0"
                                 " AND (paired_at IS NOT NULL OR owner_yes_at IS NOT NULL)", (business_id,)).fetchone()[0]
            if int(count) >= MAX_DEVICES:
                raise PosError(409, "too_many_devices", f"ఒక షాప్‌కి {MAX_DEVICES} కంప్యూటర్లు మాత్రమే. ఒకటి తీసేయండి.")
            now = _iso(self.now())
            conn.execute("UPDATE pos_print_devices SET business_id = ?, asked_at = ?, asked_by = ?, owner_yes_at = ?,"
                         " paired_by = ?, name = ? WHERE id = ?",
                         (business_id, now, user, now, user, f"{row['browser']} · {row['os']}", row["id"]))
        return {"id": row["id"], "state": "asked", "line": "కంప్యూటర్‌లో 'అవును' నొక్కండి."}

    def devices(self, business_id: str, user: str) -> Dict[str, Any]:
        with closing(self.store._connect()) as conn:
            self.store._require(conn, business_id, user, "sell")
            rows = conn.execute("SELECT * FROM pos_print_devices WHERE business_id = ? AND revoked = 0 ORDER BY created_at",
                                (business_id,)).fetchall()
        return {"devices": [{"id": r["id"], "name": r["name"], "browser": r["browser"], "os": r["os"],
                             "state": "paired" if r["paired_at"] else "asked", "paired_at": r["paired_at"],
                             "last_seen": r["last_seen"], "prints": r["prints"], "auto_print": bool(r["auto_print"]),
                             "cap_paise": int(r["cap_paise"])} for r in rows], "max": MAX_DEVICES,
                "auto_note": "ఆటో ప్రింట్ పేమెంట్ కంపెనీ నిర్ధారించిన డబ్బుకి మాత్రమే (Razorpay)."}

    def device_update(self, business_id: str, user: str, device_id: str, data: Dict[str, Any]) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self._may_pair(conn, business_id, user)
            row = conn.execute("SELECT * FROM pos_print_devices WHERE id = ? AND business_id = ? AND revoked = 0",
                               (device_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "device", "Computer not found.")
            prints = str(data.get("prints") or row["prints"])
            if prints not in ("bw", "colour", "both"):
                raise PosError(400, "prints", "prints must be bw, colour or both.")
            cap = int(data.get("cap_paise") if data.get("cap_paise") is not None else row["cap_paise"])
            if not 100 <= cap <= 100_000:
                raise PosError(400, "cap", "ఆటో ప్రింట్ గరిష్ఠం ₹1 నుంచి ₹1000.")
            auto = 1 if data.get("auto_print", bool(row["auto_print"])) else 0
            conn.execute("UPDATE pos_print_devices SET prints = ?, cap_paise = ?, auto_print = ? WHERE id = ?",
                         (prints, cap, auto, device_id))
        return self.devices(business_id, user)

    def device_remove(self, business_id: str, user: str, device_id: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self._may_pair(conn, business_id, user)
            conn.execute("UPDATE pos_print_devices SET revoked = 1 WHERE id = ? AND business_id = ?", (device_id, business_id))
        return self.devices(business_id, user)

    def device_check(self, secret: str, *, money: bool = False) -> Dict[str, Any]:
        """Every device call: paired, not revoked, used in 30 days, and the person who paired it still has ``sell``
        (money buttons: ``collect`` too) in that shop. Removed member = the device stops."""
        now = self.now()
        with self.store._tx() as conn:
            row = self._device(conn, secret)
            if not row["paired_at"]:
                raise PosError(401, "device", "ఈ కంప్యూటర్ ఇంకా జత కాలేదు.")
            seen = _ts(row["last_seen"]) or _ts(row["paired_at"])
            if seen and now - seen > DEVICE_IDLE:
                conn.execute("UPDATE pos_print_devices SET revoked = 1 WHERE id = ?", (row["id"],))
                raise PosError(401, "device", "30 రోజులు వాడలేదు. మళ్ళీ జత చేయండి.")
            business_id, who = row["business_id"], row["paired_by"]
            role = self.store.role_of(conn, business_id, who)
            needed = ("sell", "collect") if money else ("sell",)
            if role is None or any(p not in PERMISSIONS[role] or p not in self.store.permissions_of(conn, business_id, who, role)
                                   for p in needed):
                raise PosError(403, "device_person", "ఈ కంప్యూటర్ జత చేసిన వ్యక్తికి ఇప్పుడు అనుమతి లేదు.")
            conn.execute("UPDATE pos_print_devices SET last_seen = ? WHERE id = ?", (now.isoformat(), row["id"]))
        return dict(row)

    def _auto_ok(self, device: Dict[str, Any], job: Any, row: Dict[str, Any], files: List[Dict[str, Any]]) -> bool:
        """Owner 2026-12-14: auto print ONLY on money the payment company confirmed (gateway_verified_at). A
        payment-voice match or a staff tap never prints by itself. Piece 1 never sets gateway_verified_at."""
        if not device.get("auto_print") or not job["gateway_verified_at"]:
            return False
        ready_at = _ts(job["ready_at"])
        if ready_at is None or self.now() - ready_at > AUTO_FRESH:
            return False
        if int(job["total_paise"]) > int(device.get("cap_paise") or DEFAULT_CAP_PAISE):
            return False
        for f in files:
            if f["kind"] == "other" or f["sides"] != 1 or f["size"] != "A4":
                return False
            if device.get("prints") not in ("both", f["colour"]):
                return False
        return True

    def device_jobs(self, device: Dict[str, Any]) -> Dict[str, Any]:
        self.tick()
        business_id = device["business_id"]
        day_start = self.now().astimezone(IST).replace(hour=0, minute=0, second=0, microsecond=0).astimezone(timezone.utc)
        with closing(self.store._connect()) as conn:
            today = conn.execute("SELECT COUNT(*) FROM pos_print_jobs WHERE business_id = ? AND created_at >= ?",
                                 (business_id, day_start.isoformat())).fetchone()[0]
            rows = conn.execute("SELECT d.*, j.order_id AS jid FROM pos_desk_orders d JOIN pos_print_jobs j ON j.order_id = d.id"
                                " WHERE d.business_id = ? AND d.stage IN ('accepted', 'preparing', 'ready')"
                                " ORDER BY d.placed_at", (business_id,)).fetchall()
            jobs = []
            for r in rows:
                row = dict(r)
                job = job_row(conn, row["id"])
                if job["files_gone_at"]:
                    continue
                view = job_view(conn, row)
                files = view["files"]
                jobs.append({"order_id": row["id"], "token": view["token"], "state": view["state"], "files": files,
                             "total_paise": view["total_paise"], "pay_mode": view["pay_mode"],
                             "printed_pages": view["printed_pages"], "auto_ok": self._auto_ok(device, job, row, files),
                             "claimed_here": job["sent_by"] == device["id"], "billed": view["billed"],
                             "paid_notice": view["paid_notice"], "said_paid": view["customer_said_paid"]})
        order = {"ready": 0, "printing": 1, "waiting_money": 2, "printed": 3}
        jobs.sort(key=lambda j: order.get(j["state"], 9))
        return {"today_count": int(today), "jobs": jobs}

    def device_claim(self, device: Dict[str, Any], order_id: str) -> Dict[str, Any]:
        with closing(self.store._connect()) as conn:
            job = job_row(conn, order_id)
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
        if job is None or row is None or row["business_id"] != device["business_id"]:
            raise PosError(404, "order", "Order not found.")
        with closing(self.store._connect()) as conn:
            files = job_view(conn, dict(row))["files"]
            auto = self._auto_ok(device, job, dict(row), files)
        return self.claim(device["business_id"], device["paired_by"], order_id, how="auto" if auto else "tap",
                          device_id=device["id"])

    def device_file(self, device: Dict[str, Any], order_id: str) -> bytes:
        with closing(self.store._connect()) as conn:
            job = job_row(conn, order_id)
        if job is None or job["business_id"] != device["business_id"]:
            raise PosError(404, "order", "Order not found.")
        if job["sent_by"] != device["id"]:
            raise PosError(409, "not_claimed", "ముందు ఈ కంప్యూటర్‌లో 'ప్రింట్' నొక్కండి.")
        data = self.build_pdf(device["business_id"], order_id)
        self.opened(device["business_id"], order_id, f"PC {device['name'] or device['id'][-4:]}")
        return data

    def device_other(self, device: Dict[str, Any], order_id: str, file_id: str) -> Tuple[bytes, str]:
        with closing(self.store._connect()) as conn:
            job = job_row(conn, order_id)
        if job is None or job["business_id"] != device["business_id"]:
            raise PosError(404, "order", "Order not found.")
        data, name = self.other_file(device["business_id"], order_id, file_id)
        self.opened(device["business_id"], order_id, f"PC {device['name'] or device['id'][-4:]}")
        return data, name

    # ------------------------------------------------------------------ housekeeping (periodic job print_purge)
    def tick(self, force: bool = False) -> Dict[str, Any]:
        """Deletes due files, moves auto-claimed jobs to ready after 2 min (unless ఆగు), warns at 20 h, rejects open
        orders whose files went at 24 h. Lazily on reads too (at most every 20 s)."""
        mono = time.monotonic()
        with self._lock:
            if not force and mono - self._last_tick < 20:
                return {"skipped": True}
            self._last_tick = mono
        now = self.now()
        out = {"drafts": 0, "closed": 0, "handed": 0, "expired": 0, "auto_ready": 0, "warned": 0}
        expired_orders: List[str] = []
        ready_now: List[Dict[str, Any]] = []
        warn: List[Tuple[str, str, int]] = []
        with self.store._tx() as conn:
            out["drafts"] = self._delete_files(conn, "order_id IS NULL AND uploaded_at < ?", (_iso(now - DRAFT_TTL),))
            out["closed"] = self._delete_files(
                conn, "order_id IN (SELECT id FROM pos_desk_orders WHERE stage IN ('rejected', 'cancelled'))", ())
            out["handed"] = self._delete_files(
                conn, "order_id IN (SELECT id FROM pos_desk_orders WHERE stage IN ('handed', 'done') AND"
                      " COALESCE(delivered_at, updated_at) < ?)", (_iso(now - AFTER_HANDED),))
            for r in conn.execute("SELECT DISTINCT f.order_id, d.stage FROM pos_print_files f JOIN pos_desk_orders d"
                                  " ON d.id = f.order_id WHERE f.deleted_at IS NULL AND f.uploaded_at < ?",
                                  (_iso(now - MAX_AGE),)).fetchall():
                if r["stage"] not in ("handed", "done", "rejected", "cancelled"):
                    expired_orders.append(r["order_id"])
            out["expired"] = self._delete_files(conn, "uploaded_at < ?", (_iso(now - MAX_AGE),))
            for r in conn.execute("SELECT j.*, d.stage, d.notes FROM pos_print_jobs j JOIN pos_desk_orders d ON d.id = j.order_id"
                                  " WHERE j.sent_how = 'auto' AND j.printed_at IS NULL AND j.stop_at IS NULL AND"
                                  " d.stage = 'preparing' AND j.sent_at < ?", (_iso(now - AUTO_READY_AFTER),)).fetchall():
                row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (r["order_id"],)).fetchone())
                conn.execute("UPDATE pos_print_jobs SET printed_at = ? WHERE order_id = ?", (_iso(now), r["order_id"]))
                self.desk()._set_stage(conn, row, "ready", "system:auto_print", "ఆటో ప్రింట్ · 2 నిమిషాల్లో రెడీ")
                ready_now.append(row)
                out["auto_ready"] += 1
            for r in conn.execute("SELECT j.order_id, j.business_id, j.token FROM pos_print_jobs j JOIN pos_desk_orders d"
                                  " ON d.id = j.order_id WHERE j.warned_at IS NULL AND j.printed_at IS NULL AND"
                                  " (j.paid_notice_at IS NOT NULL OR j.billed_at IS NOT NULL) AND j.created_at < ? AND"
                                  " d.stage IN ('accepted', 'preparing')", (_iso(now - PAID_WARN),)).fetchall():
                conn.execute("UPDATE pos_print_jobs SET warned_at = ? WHERE order_id = ?", (_iso(now), r["order_id"]))
                warn.append((r["business_id"], r["order_id"], int(r["token"] or 0)))
            conn.execute("DELETE FROM pos_print_devices WHERE business_id IS NULL AND code_expires < ?", (_iso(now),))
            for oid in expired_orders:
                conn.execute("UPDATE pos_print_jobs SET files_gone_at = COALESCE(files_gone_at, ?) WHERE order_id = ?",
                             (_iso(now), oid))
        for business_id, order_id, token in warn:
            with closing(self.store._connect()) as conn:
                owner = self._owner(conn, business_id)
            self._push([owner], f"టోకెన్ {token} డబ్బు వచ్చింది, ఇంకా ప్రింట్ కాలేదు",
                       "4 గంటల్లో ఫైల్ తీసేస్తాం — ఇప్పుడే ప్రింట్ చేయండి", f"/desk/{business_id}", f"print:{order_id}:20h")
            out["warned"] += 1
        for row in ready_now:
            try:
                self.desk()._tell_customer(row, "ready")
            except Exception:
                pass
        for oid in expired_orders:  # files gone at 24 h on an open order: rejected with the money-back line
            try:
                with closing(self.store._connect()) as conn:
                    row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (oid,)).fetchone()
                    owner = self._owner(conn, row["business_id"]) if row else ""
                if row is None:
                    continue
                self.desk().reject(row["business_id"], owner, oid,
                                   "ఫైల్ తీసేశాం (24 గంటలు) — మళ్ళీ పంపండి. డబ్బు కట్టి ఉంటే షాప్ తిరిగి ఇస్తుంది.")
            except Exception:
                pass
        return out


def tick(container: Any) -> Any:
    """Periodic job ``print_purge`` (every 10 minutes)."""
    engine = _ENGINE["engine"]
    if engine is None:
        from app.services.pos_frontdesk import PosFrontDesk
        from app.services.pos_restaurant import PosRestaurant
        from app.services.pos_store import PosStore

        store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
        desk = getattr(container, "pos_frontdesk", None) or PosFrontDesk(store, PosRestaurant(store))
        engine = PosPrint(store, desk=lambda: desk)
    return engine.tick(force=True)
