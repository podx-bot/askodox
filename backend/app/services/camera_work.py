"""CAMERA WORK: show it to the camera, ASKODOX does the page's work (owner 2026-12-11).

Owner: "products shown -> into our catalogue; a bill shown -> recorded at once as whatever bill it is (supplier bill,
our bill, the customer's bill), returns too; whatever a person does in our app by looking at something, the camera
should do." Design: ``docs/designs/camera-work/design_draft.md`` (section 10 is binding).

One read decides WHAT is shown, then hands it to the engine that already exists (item photo, shelf, menu board,
supplier bill) or to the two engines added here: OUR sale bill from a paper slip (-> the normal invoice) and a COUNTER
RETURN from our own bill (-> the normal credit note). ``read`` never saves anything. Whose bill it is, is decided in
code from the names / GSTIN / phone printed on it -- never by the model alone; when it cannot be told, the person is
asked ONE yes / no question.
"""
from __future__ import annotations

import difflib
import hashlib
import io
import re
import os
import secrets
import subprocess
import tempfile
import threading
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple

from app.services import item_reels, video_turns
from app.services import pos_tax
from app.services.pos_bill_photo import _date, _number, _unit, norm
from app.services.pos_store import PAY_METHODS, PERMISSIONS, PosError

MAX_PHOTOS = 4
DAILY_READS = 300  # reads a business a day (owner pays nothing extra, the AI calls are ours)
LOG_DAYS = 90
THUMB_PX = 320
MATCH_RATIO = 0.82
REEL_HOURS = 24
REEL_MAX_CLIPS = 12
REEL_SIZE = (720, 1280)

KINDS = ("product", "shelf", "menu_board", "supplier_bill", "sale_slip", "issued_bill", "video")
FOOD_TEMPLATES = ("restaurant", "hotel", "cafe", "bakery", "sweets", "meat", "chicken", "mutton", "fish", "tiffin")
SERVICE_TEMPLATES = ("salon", "clinic", "services", "service", "repair", "school", "tuition", "gym", "tailor", "laundry")

# One list for the page's help line, its chips and the chat (extension point: a new camera-able page = one row).
KIND_LINES: Dict[str, Dict[str, str]] = {
    "product": {"te": "ఒక ఐటమ్ ప్యాకెట్ చూపించండి -- పేరు, MRP తో ఐటమ్స్‌లో వేస్తాను",
                "en": "Show one item / packet -- I add it to your items with its name and MRP", "chip_te": "ఐటమ్",
                "chip_en": "Item"},
    "shelf": {"te": "షెల్ఫ్ / కౌంటర్ చూపించండి -- కనిపించిన అన్ని ఐటమ్స్ వేస్తాను",
              "en": "Show a shelf / counter -- I add every pack I can see", "chip_te": "షెల్ఫ్", "chip_en": "Shelf"},
    "menu_board": {"te": "మెనూ / ధరల బోర్డు చూపించండి -- ధరలతో ఐటమ్స్ వేస్తాను",
                   "en": "Show a menu / price board -- I add the items with prices", "chip_te": "మెనూ",
                   "chip_en": "Menu"},
    "supplier_bill": {"te": "సప్లయర్ బిల్లు చూపించండి -- కొనుగోలు, స్టాక్, సప్లయర్ ఖాతా వేస్తాను",
                      "en": "Show a supplier's bill -- I record the purchase, stock and supplier account",
                      "chip_te": "సప్లయర్ బిల్లు", "chip_en": "Supplier bill"},
    "sale_slip": {"te": "మన అమ్మకం బిల్లు / చేతి చీటీ చూపించండి -- అమ్మకంగా సేవ్ చేస్తాను",
                  "en": "Show our own sale bill / hand slip -- I save it as a sale", "chip_te": "మన బిల్లు",
                  "chip_en": "Our bill"},
    "issued_bill": {"te": "కస్టమర్ తెచ్చిన మన బిల్లు చూపించండి -- రిటర్న్ వేస్తాను",
                    "en": "Show our bill a customer brought back -- I record the return", "chip_te": "రిటర్న్",
                    "chip_en": "Return"},
    "video": {"te": "షాప్ వీడియో తీయండి -- ఐటమ్స్ వేసి, మంచి సీన్లతో వీడియో చేస్తాను",
              "en": "Record a shop video -- I add the items and make a video of the best scenes", "chip_te": "వీడియో",
              "chip_en": "Video"},
}

CLASSIFY_PROMPT = (
    "You look at a photo a SHOP shows to its phone camera. Return ONLY JSON: {\"kind\": \"product\" | \"shelf\" | "
    "\"menu_board\" | \"bill\" | \"other\", \"top_name\": string or null, \"top_gstin\": string or null, "
    "\"top_phone\": string or null, \"to_name\": string or null, \"to_gstin\": string or null, \"to_phone\": string or "
    "null, \"bill_no\": string or null, \"bill_date\": \"YYYY-MM-DD\" or null, \"total\": number or null, "
    "\"shows_item\": boolean, \"damage_seen\": boolean, \"sure\": boolean, \"maybe\": \"product\" | \"shelf\" | "
    "\"menu_board\" | \"bill\" | null}. kind: product = ONE packet / item held up; shelf = a shelf, "
    "rack or counter with many different packs; menu_board = a printed or hand-written menu / price list / rate board, also a shop banner that "
    "names its goods; "
    "bill = any bill, invoice, estimate, cash memo or hand-written slip with items and amounts (printed or hand-written, "
    "any Indian language or English); other = anything else. For a bill: top_* = the business printed or written at the "
    "TOP (the seller who made the bill); to_* = the name after 'To', 'Bill to', 'M/s', 'Buyer', 'Customer' or 'Name'; "
    "bill_no = the bill / invoice number as printed; bill_date: Indian bills write day first; total = the final amount. "
    "shows_item = an actual product (not only paper) is also in the photo; damage_seen = that product looks broken, "
    "torn, leaking or spoiled. sure = true ONLY when the kind is plain to see (blurred, cut off, mixed or 'could be "
    "either' = false); maybe = the next most likely kind when sure is false, else null. A value that is not clearly "
    "readable is null -- NEVER guess."
)

SALE_PROMPT = (
    "You read a photo of a SALE bill / cash memo / hand-written slip that THIS shop gave a customer (printed or "
    "hand-written, any Indian language or English). Return ONLY JSON: {\"customer\": {\"name\": string or null, "
    "\"phone\": string or null}, \"bill_no\": string or null, \"bill_date\": \"YYYY-MM-DD\" or null, \"total\": number or "
    "null, \"paid\": number or null, \"paid_how\": \"cash\" | \"upi\" | \"card\" | \"credit\" | null, \"lines\": "
    "[{\"name\": string, \"qty\": number or null, \"unit\": string or null, \"price\": number or null, \"amount\": "
    "number or null, \"gst_percent\": number or null}]}. Rules: one line per item row, name as written (keep its "
    "language); qty = quantity sold; price = the price of ONE unit as charged; amount = the line amount as written; "
    "paid = the amount written as paid / advance when the slip shows a balance, else null; paid_how only when the slip "
    "says it (Cash / UPI / PhonePe / GPay / Paytm = upi / Card / Credit / Udhaar / Baaki = credit), else null; bill_date: "
    "day first, when the year is not written use the latest such date not after TODAY. A value that is not clearly "
    "readable is null -- NEVER guess. Skip headings, totals rows, tax rows, terms and thank-you lines."
)

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS pos_camera_work_log (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, kind TEXT NOT NULL,"
    " ref_id TEXT NOT NULL, photo_sha256 TEXT NOT NULL DEFAULT '', thumb BLOB, user_id TEXT NOT NULL,"
    " amount_paise INTEGER NOT NULL DEFAULT 0, at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_pos_camwork_log ON pos_camera_work_log(business_id, at)",
    "CREATE INDEX IF NOT EXISTS idx_pos_camwork_hash ON pos_camera_work_log(business_id, photo_sha256)",
    "CREATE TABLE IF NOT EXISTS pos_camera_work_reels (token TEXT PRIMARY KEY, business_id TEXT NOT NULL,"
    " video BLOB NOT NULL, voiced INTEGER NOT NULL DEFAULT 0, made_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_camera_work_daily (business_id TEXT NOT NULL, day TEXT NOT NULL,"
    " reads INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (business_id, day))",
)


# ----------------------------------------------------------------------------------------------------- pure helpers
def _clean(value: Any, limit: int = 80) -> str:
    return re.sub(r"\s+", " ", str(value or "")).strip()[:limit]


def _paise(value: Any) -> Optional[int]:
    rupees = _number(value)
    if rupees is None or rupees < 0 or rupees > 10_000_000:
        return None
    return int(round(rupees * 100))


def digits(value: Any) -> str:
    return re.sub(r"\D", "", str(value or ""))


def bill_number_key(value: Any) -> str:
    """'INV/25-26/0012', 'No. 12', '0012' -> '12' (the last run of digits, leading zeros dropped)."""
    runs = re.findall(r"\d+", str(value or ""))
    return runs[-1].lstrip("0") or "0" if runs else ""


def kinds_for(template: str) -> List[str]:
    t = str(template or "").lower()
    if any(w in t for w in SERVICE_TEMPLATES):
        return ["supplier_bill", "sale_slip", "issued_bill", "video"]
    if any(w in t for w in FOOD_TEMPLATES):
        return ["product", "menu_board", "supplier_bill", "sale_slip", "issued_bill", "video"]
    return list(KINDS)


def _same_name(a: str, b: str) -> bool:
    x, y = norm(a), norm(b)
    if len(x) < 3 or len(y) < 3:
        return False
    return x == y or x in y or y in x or difflib.SequenceMatcher(None, x, y).ratio() >= 0.85


def matches_business(business: Dict[str, Any], name: Any, gstin: Any, phone: Any) -> bool:
    gst = _clean(gstin, 20).upper().replace(" ", "")
    if gst and business.get("gstin") and gst == str(business["gstin"]).upper():
        return True
    tel = digits(phone)[-10:]
    if len(tel) == 10 and tel == digits(business.get("phone"))[-10:]:
        return True
    return bool(_clean(name)) and _same_name(str(name), str(business.get("name") or ""))


def strong_match(business: Dict[str, Any], read: Dict[str, Any]) -> bool:
    """Our GSTIN or phone number is printed on the bill (top or after 'To'): whose bill it is, is not a guess."""
    for side in ("top", "to"):
        gst = _clean(read.get(f"{side}_gstin"), 20).upper().replace(" ", "")
        if gst and business.get("gstin") and gst == str(business["gstin"]).upper():
            return True
        tel = digits(read.get(f"{side}_phone"))[-10:]
        if len(tel) == 10 and tel == digits(business.get("phone"))[-10:]:
            return True
    return False


def whose_bill(business: Dict[str, Any], read: Dict[str, Any]) -> str:
    """-> 'ours' | 'supplier' | 'ask'. Ours only when OUR name is at the top and not after 'To'; supplier only when we
    are after 'To' and not at the top. A hand slip with no names at all is asked (design 10)."""
    top = matches_business(business, read.get("top_name"), read.get("top_gstin"), read.get("top_phone"))
    to = matches_business(business, read.get("to_name"), read.get("to_gstin"), read.get("to_phone"))
    if top and not to:
        return "ours"
    if to and not top:
        return "supplier"
    return "ask"


def match_item(products: List[Dict[str, Any]], name: str) -> Tuple[Optional[Dict[str, Any]], bool]:
    """-> (product, sure). Exact name / Telugu name = sure; a close spelling = not sure (the card asks yes / no)."""
    key = norm(name)
    if len(key) < 2:
        return None, False
    tight = key.replace(" ", "")
    for p in products:
        if tight in (norm(p["name"]).replace(" ", ""), norm(p.get("name_te") or "").replace(" ", "")):
            return p, True
    best, score = None, 0.0
    for p in products:
        for cand in (p["name"], p.get("name_te") or ""):
            c = norm(cand)
            if len(c) < 2:
                continue
            r = difflib.SequenceMatcher(None, key, c).ratio()
            if r > score:
                best, score = p, r
    return (best, False) if best is not None and score >= MATCH_RATIO else (None, False)


def pre_tax_price(slip_price: int, rate_bp: int, includes_tax: bool, registered: bool) -> int:
    """The slip shows what the customer paid for one unit. An item stored WITHOUT tax gets the tax taken out, so the
    invoice total equals the slip (design 10: tax)."""
    if not registered or includes_tax or rate_bp <= 0:
        return slip_price
    return int(round(slip_price * 10000 / (10000 + rate_bp)))


def photo_hash(images: Sequence[Tuple[bytes, str]]) -> str:
    h = hashlib.sha256()
    for data, _mime in images:
        h.update(hashlib.sha256(data or b"").digest())
    return h.hexdigest()


def thumb(data: bytes) -> Optional[bytes]:
    try:
        from PIL import Image

        img = Image.open(io.BytesIO(data))
        img = img.convert("RGB")
        img.thumbnail((THUMB_PX, THUMB_PX))
        out = io.BytesIO()
        img.save(out, "JPEG", quality=60)
        return out.getvalue()
    except Exception:
        return None


def _ask_model(image_service: Any, images: Sequence[Tuple[bytes, str]], prompt: str) -> Dict[str, Any]:
    if image_service is None or not hasattr(image_service, "analyze_with_prompt") or not images:
        return {}
    try:
        try:
            payload, _calls = image_service.analyze_with_prompt(list(images), prompt, max_models=2,
                                                                allow_second_provider=True, fast=True)
        except TypeError:
            payload, _calls = image_service.analyze_with_prompt(list(images), prompt, max_models=2,
                                                                allow_second_provider=True)
    except Exception:
        return {}
    return payload if isinstance(payload, dict) else {}


def classify(image_service: Any, images: Sequence[Tuple[bytes, str]]) -> Dict[str, Any]:
    raw = _ask_model(image_service, images[:MAX_PHOTOS], CLASSIFY_PROMPT)
    kind = str(raw.get("kind") or "").lower()
    if kind not in ("product", "shelf", "menu_board", "bill", "other"):
        kind = "other" if raw else ""
    return {"kind": kind, "read": bool(raw),
            "top_name": _clean(raw.get("top_name")), "top_gstin": _clean(raw.get("top_gstin"), 20),
            "top_phone": _clean(raw.get("top_phone"), 20), "to_name": _clean(raw.get("to_name")),
            "to_gstin": _clean(raw.get("to_gstin"), 20), "to_phone": _clean(raw.get("to_phone"), 20),
            "bill_no": _clean(raw.get("bill_no"), 40), "bill_date": _date(raw.get("bill_date")),
            "total_paise": _paise(raw.get("total")), "shows_item": bool(raw.get("shows_item")),
            "damage_seen": bool(raw.get("damage_seen")),
            # Owner 2026-12-11 ("డౌట్ ఉన్నప్పుడు ... కన్ఫర్మ్ చేసుకొని ... అప్లోడ్ చేసుకోండి"): a missing answer is NOT sure.
            "sure": raw.get("sure") is True,
            "maybe": {"product": "product", "shelf": "shelf", "menu_board": "menu_board"}.get(
                str(raw.get("maybe") or "").lower(), "")}


def read_sale_bill(image_service: Any, images: Sequence[Tuple[bytes, str]], today: str = "") -> Dict[str, Any]:
    raw = _ask_model(image_service, images[:MAX_PHOTOS], SALE_PROMPT + (f" TODAY is {today}." if today else ""))
    customer = raw.get("customer") if isinstance(raw.get("customer"), dict) else {}
    lines = []
    for entry in (raw.get("lines") or [])[:300] if isinstance(raw.get("lines"), list) else []:
        if not isinstance(entry, dict):
            continue
        name = _clean(entry.get("name"))
        if len(norm(name)) < 2:
            continue
        qty = _number(entry.get("qty"))
        price = _paise(entry.get("price"))
        amount = _paise(entry.get("amount"))
        qty_milli = int(round(qty * 1000)) if qty is not None and 0 < qty < 1_000_000 else None
        if price is None and amount is not None and qty_milli:
            price = int(round(amount * 1000 / qty_milli))
        if qty_milli is None and amount is not None and price:
            qty_milli = int(round(amount * 1000 / price))
        gst = _number(entry.get("gst_percent"))
        rate_bp = int(round(gst * 100)) if gst is not None and int(round(gst * 100)) in pos_tax.ALLOWED_RATES_BP else None
        lines.append({"name": name, "qty_milli": qty_milli, "unit": _unit(entry.get("unit")), "price_paise": price,
                      "rate_bp": rate_bp})
    how = str(raw.get("paid_how") or "").lower()
    return {"read": bool(raw), "customer": {"name": _clean(customer.get("name")),
                                            "phone": digits(customer.get("phone"))[-10:]},
            "bill_no": _clean(raw.get("bill_no"), 40), "bill_date": _date(raw.get("bill_date")),
            "total_paise": _paise(raw.get("total")), "paid_paise": _paise(raw.get("paid")),
            "paid_how": how if how in ("cash", "upi", "card", "credit") else "", "lines": lines}


# ------------------------------------------------------------------------------------------------------- the engine
class CameraWork:
    def __init__(self, store: Any, purchases: Any = None, *, notify: Optional[Callable[..., Any]] = None,
                 clock: Optional[Callable[[], datetime]] = None) -> None:
        self.store = store
        self.purchases = purchases
        self.notify = notify
        self.clock = clock or getattr(store, "clock", None) or (lambda: datetime.now(timezone.utc))
        with self.store._tx() as conn:
            for sql in SCHEMA:
                conn.execute(sql)

    # ---------------------------------------------------------------- basics
    def _business(self, conn, business_id: str) -> Dict[str, Any]:
        return dict(self.store._business_row(conn, business_id))

    def _role_perms(self, conn, business_id: str, user: str) -> Tuple[str, frozenset]:
        self.store._require(conn, business_id, user, "view")
        role = self.store.role_of(conn, business_id, user)
        return role, self.store.permissions_of(conn, business_id, user, role)

    def kinds(self, business_id: str, user: str, lang: str = "te") -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            business = self._business(conn, business_id)
        te = lang == "te"
        return {"kinds": [{"kind": k, "line": KIND_LINES[k]["te" if te else "en"],
                           "chip": KIND_LINES[k]["chip_te" if te else "chip_en"]}
                          for k in kinds_for(business.get("template", ""))]}

    def _count_read(self, conn, business_id: str) -> None:
        day = self.store._local(self.clock())
        conn.execute("INSERT INTO pos_camera_work_daily (business_id, day, reads) VALUES (?, ?, 1) ON CONFLICT"
                     " (business_id, day) DO UPDATE SET reads = reads + 1", (business_id, day))
        n = conn.execute("SELECT reads FROM pos_camera_work_daily WHERE business_id = ? AND day = ?",
                         (business_id, day)).fetchone()[0]
        if n > DAILY_READS:
            raise PosError(429, "daily_limit", "Today's camera reads for this shop are used up. Try tomorrow.")

    def _products(self, conn, business_id: str) -> List[Dict[str, Any]]:
        return [dict(r) for r in conn.execute(
            "SELECT id, name, name_te, unit, price_paise, rate_bp, price_includes_tax, track_serials, track_batches,"
            " barcode FROM pos_products WHERE business_id = ? AND active = 1", (business_id,))]

    # ---------------------------------------------------------------- read
    def read(self, business_id: str, user: str, images: Sequence[Tuple[bytes, str]], image_service: Any, *,
             hint: str = "", readers: Optional[Dict[str, Callable[..., Any]]] = None) -> Dict[str, Any]:
        """Photos -> what it is + the right engine's PREVIEW. Nothing is saved. ``readers`` = the existing engines
        (product / shelf / menu_board / supplier_bill), handed in by the route."""
        images = [(d, m) for d, m in list(images)[:MAX_PHOTOS] if d]
        if not images:
            raise PosError(400, "images", "Show something to the camera first.")
        with self.store._tx() as conn:
            role, perms = self._role_perms(conn, business_id, user)  # members only, BEFORE any AI call
            if not perms & {"sell", "products", "purchases"}:  # who can use what is read: a waiter's photos used up the shop's reads and
                # our money, and saving was refused after it (full audit 2026-12-28)
                raise PosError(403, "permission", "The shop owner has not given you this. Ask the owner to tick it in Staff.", role=role)
            self._count_read(conn, business_id)
            business = self._business(conn, business_id)
        allowed = kinds_for(business.get("template", ""))
        hint = hint if hint in KINDS else ""
        # A chip the person tapped ("this is a ...") skips the what-is-it read, except a return, which needs the
        # printed bill number to find our bill.
        seen: Dict[str, Any] = classify(image_service, images) if hint in ("", "issued_bill") else {}
        kind = hint
        if not kind:
            if not seen.get("read"):
                return self._card("unclear", business, allowed)
            kind = {"product": "product", "shelf": "shelf", "menu_board": "menu_board"}.get(seen["kind"], "")
            if seen["kind"] == "bill":
                whose = whose_bill(business, seen)
                if whose == "supplier":
                    kind = "supplier_bill"
                elif whose == "ours":
                    kind = "issued_bill" if self._find_invoice(business_id, seen) else "sale_slip"
                else:
                    out = self._card("ask_whose", business, allowed)
                    # The guess is weak: the page offers the bill kinds as a short list (voice + chips).
                    out["bill_kinds"] = [k for k in ("sale_slip", "supplier_bill", "issued_bill") if k in allowed]
                    out["seen"] = {k: seen.get(k) for k in ("top_name", "to_name", "bill_no", "bill_date",
                                                            "total_paise")}
                    return out
            if not kind:
                return self._goods_card(business_id, business, allowed, images, readers) or self._card(
                    "unclear", business, allowed)
        out = self._card(kind, business, allowed)
        if not hint:
            # Not sure what it is -> the page first asks "ఇది X అనుకుంటున్నాను, అవునా?" and saves nothing before that
            # yes. A bill with our GSTIN / phone on it is sure of whose it is; a return (money goes back) also needs
            # the bill date read, so the bill found is not only a same-numbered one.
            sure = bool(seen.get("sure"))
            if kind in ("supplier_bill", "sale_slip", "issued_bill"):
                sure = sure or strong_match(business, seen)
            if kind == "issued_bill":
                sure = sure and bool(seen.get("bill_date"))
            out["sure"] = sure
            if not sure:
                out["confirm"] = True
                maybe = seen.get("maybe") or ""
                if maybe and maybe != kind and maybe in allowed:
                    out["maybe"] = maybe
                    out["alternatives"] = [maybe] + [k for k in out["alternatives"] if k != maybe]
        else:
            out["sure"] = True
        out["photo_sha256"] = photo_hash(images)
        out["seen_before"] = self._seen_before(business_id, out["photo_sha256"])
        readers = readers or {}
        if kind == "sale_slip":
            out["read"] = self.sale_preview(business_id, user, images, image_service)
        elif kind == "issued_bill":
            invoice_id = self._find_invoice(business_id, seen)
            if not invoice_id:
                out = self._card("no_bill", business, allowed)
                out["seen"] = {"bill_no": seen.get("bill_no", ""), "bill_date": seen.get("bill_date", "")}
                return out
            out["read"] = self.return_preview(business_id, user, invoice_id, damage_seen=bool(seen.get("damage_seen")))
        elif kind in readers:
            try:
                out["read"] = readers[kind](images)
            except PosError as error:
                if error.status != 403:
                    raise
                # The page says "this needs the owner's permission" and offers no save (design 10).
                out["read"] = {"read": False, "items": []}
                out["missing_permissions"] = ["purchases" if kind == "supplier_bill" else "products"]
                return out
            if kind == "product":
                out["read"] = self._product_item(business_id, out["read"])
            if not hint and kind in ("product", "shelf", "menu_board") and not (out["read"] or {}).get("items"):
                return self._goods_card(business_id, business, allowed, images, readers) or out
        return out

    def _goods_card(self, business_id: str, business: Dict[str, Any], allowed: List[str],
                    images: Sequence[Tuple[bytes, str]],
                    readers: Optional[Dict[str, Callable[..., Any]]]) -> Optional[Dict[str, Any]]:
        """No packet, list or bill was recognised: one more look for a banner's goods or loose goods, before "I could not
        tell" is said (owner's phone 2026-12-31). The list itself is what the person says yes / change / no to; a price
        that is not written is asked. None = nothing seen, or this person may not add items."""
        reader = (readers or {}).get("goods")
        if reader is None or "menu_board" not in allowed:
            return None
        try:
            read = reader(images)
        except PosError as error:
            if error.status != 403:
                raise
            return None
        if not (read or {}).get("items"):
            return None
        out = self._card("menu_board", business, allowed)
        sha = photo_hash(images)
        out.update(sure=False, read=read, photo_sha256=sha, seen_before=self._seen_before(business_id, sha))
        return out

    def goods(self, business_id: str, user: str, images: Sequence[Tuple[bytes, str]], image_service: Any) -> Dict[str, Any]:
        """One sale's goods in front of the camera -> this shop's items + counts for the bill page (nothing saved)."""
        from app.services import bill_goods

        images = [(d, m) for d, m in list(images)[:MAX_PHOTOS] if d]
        if not images:
            raise PosError(400, "images", "Show something to the camera first.")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "sell")  # people who may bill, BEFORE any AI call
            self._count_read(conn, business_id)
            products = bill_goods.sellable(conn, business_id)
        return bill_goods.see(image_service, images, products)

    def _card(self, kind: str, business: Dict[str, Any], allowed: List[str]) -> Dict[str, Any]:
        return {"kind": kind, "alternatives": [k for k in allowed if k != kind and k != "video"],
                "shop": business.get("name", "")}

    def _seen_before(self, business_id: str, sha: str) -> Optional[Dict[str, Any]]:
        with self.store._connect() as conn:
            row = conn.execute("SELECT kind, ref_id, at FROM pos_camera_work_log WHERE business_id = ? AND"
                               " photo_sha256 = ? ORDER BY at DESC LIMIT 1", (business_id, sha)).fetchone()
        return dict(row) if row else None

    def _find_invoice(self, business_id: str, seen: Dict[str, Any]) -> Optional[str]:
        """Our own bill: the printed number (prefix / year / zeros ignored) AND, when read, the same date."""
        key = bill_number_key((seen or {}).get("bill_no"))
        if not key:
            return None
        with self.store._connect() as conn:
            rows = conn.execute("SELECT id, number, local_date FROM pos_invoices WHERE business_id = ? AND"
                                " doc_kind = 'invoice' AND status = 'issued' ORDER BY issued_at DESC LIMIT 2000",
                                (business_id,)).fetchall()
        date = (seen or {}).get("bill_date") or ""
        hits = [r for r in rows if bill_number_key(r["number"]) == key and (not date or r["local_date"] == date)]
        return hits[0]["id"] if len(hits) == 1 else None

    def _product_item(self, business_id: str, read: Dict[str, Any]) -> Dict[str, Any]:
        """One packet (``pos_bill_photo.read_product``) -> the same preview shape as a shelf / menu photo, so the page
        saves it through the same menu import. Its selling price starts at the printed MRP."""
        if not read.get("read") or not read.get("name"):
            return {"read": False, "items": []}
        with self.store._connect() as conn:
            products = self._products(conn, business_id)
        barcode = str(read.get("barcode") or "")
        hit = next((p for p in products if barcode and p.get("barcode") == barcode), None)
        if hit is None:
            hit, sure = match_item(products, str(read["name"]))
            hit = hit if sure else None
        mrp = read.get("price_paise") or None
        item = {"name": read["name"], "price_paise": mrp or 0, "mrp_paise": mrp, "needs_price": not mrp,
                "unit": read.get("unit") or "pcs", "barcode": barcode, "expiry_date": read.get("expiry_date") or "",
                "exists": bool(hit), "old_price_paise": hit["price_paise"] if hit else None}
        return {"read": True, "items": [item]}

    # ---------------------------------------------------------------- engine A: our sale bill from a paper slip
    def sale_preview(self, business_id: str, user: str, images: Sequence[Tuple[bytes, str]], image_service: Any,
                     slip: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        today = self.store._local(self.clock())
        slip = slip or read_sale_bill(image_service, images, today=today)
        with self.store._connect() as conn:
            role, perms = self._role_perms(conn, business_id, user)
            business = self._business(conn, business_id)
            products = self._products(conn, business_id)
            customer = None
            tel = slip["customer"]["phone"]
            if len(tel) == 10:
                row = conn.execute("SELECT id, name, phone FROM pos_customers WHERE business_id = ? AND phone LIKE ?",
                                   (business_id, f"%{tel}")).fetchone()
                customer = dict(row) if row else None
            dup = None
            if slip["bill_no"]:
                since = (datetime.fromisoformat(today) - timedelta(days=30)).date().isoformat()
                row = conn.execute("SELECT number, local_date FROM pos_invoices WHERE business_id = ? AND local_date >= ?"
                                   " AND notes LIKE ? AND status = 'issued'",
                                   (business_id, since, f"%[{slip['bill_no']}]%")).fetchone()
                dup = dict(row) if row else None
        registered = business.get("registration_type") != "unregistered"
        lines, ask, need = [], [], {"sell"}
        sum_paise = 0
        for n, raw in enumerate(slip["lines"]):
            product, sure = match_item(products, raw["name"])
            line = {"name": raw["name"], "qty_milli": raw["qty_milli"], "unit": raw["unit"],
                    "slip_price_paise": raw["price_paise"], "product_id": product["id"] if product else None,
                    "product_name": product["name"] if product else "", "sure": sure, "new": product is None,
                    "rate_bp": raw["rate_bp"], "blocked": ""}
            if product is not None:
                line["unit"] = product["unit"]
                line["rate_bp"] = product["rate_bp"]
                if product["track_serials"]:
                    line["blocked"] = "serials"
                if raw["price_paise"] is not None:
                    price = pre_tax_price(raw["price_paise"], product["rate_bp"], bool(product["price_includes_tax"]),
                                          registered)
                    line["unit_price_paise"] = price
                    if price != product["price_paise"]:
                        need.add("price_override")
                else:
                    line["unit_price_paise"] = product["price_paise"]
            else:
                need.add("products")
                line["unit_price_paise"] = raw["price_paise"]
                if line["rate_bp"] is None:
                    line["rate_bp"] = 0
                    if registered:
                        line["ask_rate"] = True
            missing = [k for k in ("qty_milli", "unit_price_paise") if line[k] is None]
            if missing or not sure and product is not None or line.get("ask_rate"):
                ask.append(f"line:{n}")
            line["ask"] = missing
            if line["qty_milli"] and raw["price_paise"] is not None:
                sum_paise += int(round(raw["price_paise"] * line["qty_milli"] / 1000))
            lines.append(line)
        missing_perms = sorted(p for p in need if p not in perms or p not in PERMISSIONS.get(role, frozenset()))
        how = slip["paid_how"]
        pay = "credit" if how == "credit" else (how or "cash")
        part = slip["paid_paise"] if slip["paid_paise"] and slip["total_paise"] and \
            slip["paid_paise"] < slip["total_paise"] else None
        dated = slip["bill_date"]
        return {**slip, "lines": lines, "ask": ask, "today": today,
                "old_date": bool(dated and dated < today), "no_number": not slip["bill_no"] and not dated,
                "slip_sum_paise": sum_paise,
                "total_differs": bool(slip["total_paise"] and sum_paise and abs(slip["total_paise"] - sum_paise) > 100),
                "customer_match": customer, "duplicate": dup, "pay_proposal": pay, "part_paid_paise": part,
                "registered": registered, "missing_permissions": missing_perms,
                "card_nonce": "cam-" + secrets.token_hex(12)}

    def save_sale(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        """The confirmed slip -> missing items created -> the SAME ``create_invoice`` a counter bill uses (today)."""
        nonce = _clean(data.get("card_nonce"), 64)
        if len(nonce) < 8:
            raise PosError(400, "card_nonce", "Open the camera card again.")
        raw_lines = list(data.get("lines") or [])
        if not raw_lines or len(raw_lines) > 300:
            raise PosError(400, "lines", "Add 1-300 lines.")
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "sell")
            done = conn.execute("SELECT id FROM pos_invoices WHERE business_id = ? AND client_txn_id = ?",
                                (business_id, nonce)).fetchone()
            products = {p["id"]: p for p in self._products(conn, business_id)}
        if done is not None:  # a second tap on the same card: the sale is already in, nothing is made twice
            out = self.store.invoice(business_id, user, done["id"])
            return {**out, "replayed": True, "created_items": 0}
        by_name = {norm(p["name"]).replace(" ", ""): p["id"] for p in products.values()}
        lines, created = [], 0
        for n, raw in enumerate(raw_lines, start=1):
            name = _clean(raw.get("name"))
            qty = int(raw.get("qty_milli") or 0)
            price = raw.get("unit_price_paise")
            if qty <= 0 or price is None or int(price) < 0:
                raise PosError(400, "line", f"Line {n} ({name}): say the quantity and the price.")
            pid = raw.get("product_id")
            if pid and pid not in products:
                raise PosError(400, "product", f"Line {n}: that item is not in this shop.")
            if pid and products[pid]["track_serials"]:
                raise PosError(400, "serials", f"Line {n} ({products[pid]['name']}): IMEI / serial needed -- use the "
                                               "counter bill.")
            if not pid and by_name.get(norm(name).replace(" ", "")):
                pid = by_name[norm(name).replace(" ", "")]  # made by an earlier try of this card
            if not pid:
                rate = int(raw.get("rate_bp") or 0)
                if rate not in pos_tax.ALLOWED_RATES_BP:
                    raise PosError(400, "rate", f"Line {n} ({name}): choose the GST rate.")
                made = self.store.add_product(business_id, user, {
                    "name": name, "unit": _unit(raw.get("unit")), "price_paise": int(price), "rate_bp": rate,
                    "track_stock": False, "price_includes_tax": True})
                pid = made["id"]
                created += 1
                lines.append({"product_id": pid, "qty_milli": qty})
            else:
                line = {"product_id": pid, "qty_milli": qty}
                if int(price) != products[pid]["price_paise"]:
                    line["unit_price_paise"] = int(price)
                lines.append(line)
        pay = str(data.get("pay") or "cash")
        invoice: Dict[str, Any] = {"client_txn_id": nonce, "lines": lines,
                                   "notes": _clean(f"కెమెరా బిల్లు [{_clean(data.get('bill_no'), 40)}] "
                                                   f"{_clean(data.get('bill_date'), 10)}", 240)}
        customer_id = data.get("customer_id") or None
        if customer_id:
            invoice["customer_id"] = customer_id
        part = int(data.get("part_paid_paise") or 0)
        if pay == "credit" or part:
            if not customer_id:
                raise PosError(400, "customer", "Credit (ఖాతా) needs the customer: say their name and phone.")
            if part:
                method = pay if pay in PAY_METHODS else "cash"
                invoice["payments"] = [{"method": method, "amount_paise": part}]
        elif pay in PAY_METHODS:
            invoice["pay_full_method"] = pay
        else:
            raise PosError(400, "pay", "Choose how it was paid.")
        out = self.store.create_invoice(business_id, user, invoice)
        out["created_items"] = created
        if not out.get("replayed"):
            total = int((out.get("totals") or {}).get("grand_total_paise") or 0)
            self._log(business_id, user, "sale_slip", out["id"], data, total)
            self._tell_owner(business_id, user, "sale_slip", total, out.get("number", ""))
        return out

    # ---------------------------------------------------------------- engine B: counter return from our bill
    def return_preview(self, business_id: str, user: str, invoice_id: str, *, damage_seen: bool = False,
                       item_name: str = "") -> Dict[str, Any]:
        bill = self.store.invoice(business_id, user, invoice_id)
        with self.store._connect() as conn:
            role, perms = self._role_perms(conn, business_id, user)
            credited: Dict[int, int] = {}
            for r in conn.execute("SELECT l.original_line_no, SUM(l.qty_milli) AS q FROM pos_invoice_lines l JOIN"
                                  " pos_invoices i ON i.id = l.invoice_id WHERE i.original_invoice_id = ? AND"
                                  " i.status = 'issued' GROUP BY l.original_line_no", (invoice_id,)):
                credited[r["original_line_no"]] = int(r["q"] or 0)
            open_return = None
            try:
                row = conn.execute("SELECT id, status FROM pos_returns WHERE business_id = ? AND invoice_id = ? AND"
                                   " status NOT IN ('received', 'declined', 'cancelled')",
                                   (business_id, invoice_id)).fetchone()
                open_return = dict(row) if row else None
            except Exception:
                open_return = None
            rules = None
            try:
                row = conn.execute("SELECT enabled, days FROM pos_return_rules WHERE business_id = ?",
                                   (business_id,)).fetchone()
                rules = {"enabled": bool(row["enabled"]), "days": row["days"]} if row else None
            except Exception:
                rules = None
            food = any(w in str(self._business(conn, business_id).get("template") or "").lower()
                       for w in FOOD_TEMPLATES)
        lines = []
        for line in bill["lines"]:
            left = int(line["qty_milli"]) - credited.get(int(line["line_no"]), 0)
            weighed = bool(line.get("weight")) or line.get("unit") in ("kg", "g", "l", "ml")
            lines.append({"line_no": line["line_no"], "name": line["name"], "unit": line["unit"],
                          "qty_milli": line["qty_milli"], "left_milli": max(0, left),
                          "unit_price_paise": line["unit_price_paise"], "total_paise": line["total_paise"],
                          "restock": not (damage_seen or food or weighed),
                          "tick": bool(item_name) and _same_name(item_name, line["name"])})
        paid, balance = int(bill["paid_now_paise"]), int(bill["due_paise"])  # now: a bill paid later is paid (full audit 2026-12-28)
        walk_in = not bill.get("customer_id")
        method = (bill.get("payments") or [{}])[0].get("method") or "cash"
        if walk_in:
            refund = {"how": "refund", "method": method}
        elif balance > 0:
            refund = {"how": "dues"}
        else:
            refund = {"how": "refund", "method": method}
        days_old = (self.clock() - datetime.fromisoformat(bill["issued_at"])).days
        caution = ""
        if rules and not rules["enabled"]:
            caution = "returns_off"
        elif rules and rules.get("days") is not None and days_old > int(rules["days"]):
            caution = f"days:{int(rules['days'])}"
        return {"invoice_id": invoice_id, "number": bill["number"], "date": bill["local_date"],
                "customer": (bill.get("customer_snapshot") or {}).get("name") or "", "walk_in": walk_in,
                "paid_paise": paid, "balance_paise": balance, "lines": lines,
                "nothing_left": all(l["left_milli"] <= 0 for l in lines),
                "refund_proposal": refund, "reason_proposal": "damaged" if damage_seen else "not_wanted",
                "days_old": days_old, "rules_caution": caution, "open_return": open_return,
                "missing_permissions": [] if "return" in perms and "return" in PERMISSIONS.get(role, ()) else ["return"],
                "card_nonce": "camr-" + secrets.token_hex(12)}

    def save_return(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        nonce = _clean(data.get("card_nonce"), 64)
        if len(nonce) < 8:
            raise PosError(400, "card_nonce", "Open the camera card again.")
        invoice_id = _clean(data.get("invoice_id"), 64)
        bill = self.store.invoice(business_id, user, invoice_id)
        lines = [{"line_no": int(l["line_no"]), "qty_milli": int(l["qty_milli"]), "restock": bool(l.get("restock", True))}
                 for l in (data.get("lines") or []) if int(l.get("qty_milli") or 0) > 0]
        if not lines:
            raise PosError(400, "lines", "Choose the items that came back.")
        reason_word = {"damaged": "పాడైంది", "wrong_item": "తప్పు ఐటమ్", "not_wanted": "కస్టమర్ వద్దన్నారు",
                       "other": "ఇతర"}.get(str(data.get("reason") or ""), "కస్టమర్ వద్దన్నారు")
        credit: Dict[str, Any] = {"client_txn_id": nonce, "lines": lines,
                                  "reason": f"కౌంటర్ రిటర్న్ (కెమెరా) -- {reason_word}"}
        how = str(data.get("refund_how") or "refund")
        walk_in = not bill.get("customer_id")
        # Money goes back only when the bill was fully paid (a walk-in bill always is, and the store wants it refunded
        # in full); a customer who still owes on this bill gets the return off their dues instead (design 10).
        if walk_in or (how == "refund" and int(bill["due_paise"]) <= 0):
            method = str(data.get("refund_method") or "cash")
            if method not in PAY_METHODS:
                raise PosError(400, "refund", "Choose how the money goes back.")
            credit["refund"] = {"method": method, "full": True}
        out = self.store.create_credit_note(business_id, user, invoice_id, credit)
        out["refunded"] = bool(credit.get("refund"))
        if not out.get("replayed"):
            total = int((out.get("totals") or {}).get("grand_total_paise") or 0)
            self._log(business_id, user, "return", out["id"], data, total)
            self._tell_owner(business_id, user, "return", total, bill["number"])
        return out

    # ---------------------------------------------------------------- proof, owner push, purge
    def _log(self, business_id: str, user: str, kind: str, ref_id: str, data: Dict[str, Any], amount: int) -> None:
        sha = _clean(data.get("photo_sha256"), 64)
        small = None
        raw = data.get("_photo_bytes")
        if isinstance(raw, (bytes, bytearray)) and raw:
            small = thumb(bytes(raw))
        try:
            with self.store._tx() as conn:
                conn.execute("INSERT INTO pos_camera_work_log (id, business_id, kind, ref_id, photo_sha256, thumb, user_id,"
                             " amount_paise, at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                             ("cw_" + secrets.token_hex(8), business_id, kind, ref_id, sha, small, user, int(amount),
                              self.clock().isoformat()))
        except Exception:
            pass
        try:
            self.purge()  # old proof pictures and videos go as new ones come (90 days / 24 hours)
        except Exception:
            pass

    def _tell_owner(self, business_id: str, user: str, kind: str, amount: int, number: str) -> None:
        if self.notify is None:
            return
        with self.store._connect() as conn:
            owner = self.store._business_row(conn, business_id)["owner_user_id"]
            if owner == user:
                return
            role = self.store.role_of(conn, business_id, user) or ""
            row = conn.execute("SELECT label FROM pos_members WHERE business_id = ? AND app_user_id = ?",
                               (business_id, user)).fetchone()
        who = (row["label"] if row else "") or {"manager": "మేనేజర్", "cashier": "క్యాషియర్"}.get(role, "")
        what = {"return": ("రిటర్న్", "return"), "sale_slip": ("కాగితం బిల్లు అమ్మకం", "paper bill sale")}[kind]
        rupees = f"₹{amount / 100:,.0f}"
        try:
            self.notify(owner, f"📷 {who or 'స్టాఫ్'}: {what[0]} {rupees}",
                        f"{number} · {who or 'Staff'} saved a {what[1]} of {rupees} with the camera",
                        f"/pos/{business_id}/camera-work?log=1", f"camwork:{business_id}:{number}:{kind}")
        except Exception:
            pass

    def log(self, business_id: str, user: str) -> List[Dict[str, Any]]:
        with self.store._connect() as conn:
            if self.store.role_of(conn, business_id, user) != "owner":
                raise PosError(403, "owner", "Only the owner sees the camera proof.")
            rows = conn.execute("SELECT id, kind, ref_id, user_id, amount_paise, at, thumb IS NOT NULL AS has_thumb FROM"
                                " pos_camera_work_log WHERE business_id = ? ORDER BY at DESC LIMIT 200",
                                (business_id,)).fetchall()
        return [{**dict(r), "has_thumb": bool(r["has_thumb"])} for r in rows]

    def log_thumb(self, business_id: str, user: str, log_id: str) -> bytes:
        with self.store._connect() as conn:
            if self.store.role_of(conn, business_id, user) != "owner":
                raise PosError(403, "owner", "Only the owner sees the camera proof.")
            row = conn.execute("SELECT thumb FROM pos_camera_work_log WHERE business_id = ? AND id = ?",
                               (business_id, log_id)).fetchone()
        if row is None or not row["thumb"]:
            raise PosError(404, "thumb", "No picture.")
        return bytes(row["thumb"])

    def reel_clips(self, business_id: str, user: str, tokens: Sequence[str], product_ids: Sequence[str],
                   names: Sequence[str] = ()) -> List[bytes]:
        """The clips to join: draft tokens from a video just read (3-hour drafts), or saved items' own reels by id or by
        name (the items were just added to the catalogue, which moves each draft to the item)."""
        out: List[Any] = []
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "products")  # members only, before any look-up
            if names:
                ids = []
                for name in list(names)[:REEL_MAX_CLIPS]:
                    row = conn.execute("SELECT id FROM pos_products WHERE business_id = ? AND active = 1 AND"
                                       " lower(name) = lower(?)", (business_id, str(name)[:80])).fetchone()
                    if row is not None:
                        ids.append(row["id"])
                product_ids = list(product_ids) + ids
            for token in list(tokens)[:REEL_MAX_CLIPS]:
                row = conn.execute("SELECT * FROM pos_video_clip_drafts WHERE token = ? AND business_id = ?",
                                   (str(token)[:40], business_id)).fetchone() if self._has("pos_video_clip_drafts",
                                                                                           conn) else None
                if row is not None:
                    out.append(row)
            for pid in list(product_ids)[:REEL_MAX_CLIPS - len(out)]:
                row = conn.execute("SELECT c.* FROM pos_product_clips c JOIN pos_products p ON p.id = c.product_id"
                                   " WHERE c.product_id = ? AND c.business_id = ? AND p.active = 1",
                                   (str(pid)[:80], business_id)).fetchone() if self._has("pos_product_clips",
                                                                                         conn) else None
                if row is not None:
                    out.append(row)
        # Each one from the disk or the bucket (item_reels.py); one that cannot be fetched now is left out.
        return [clip for clip in (item_reels.read(self.store.db_path, row) for row in out) if clip]

    @staticmethod
    def _has(table: str, conn) -> bool:
        return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (table,)).fetchone() is not None

    def keep_reel(self, business_id: str, video: bytes, voiced: bool) -> str:
        token = secrets.token_hex(16)
        now = self.clock()
        with self.store._tx() as conn:
            conn.execute("DELETE FROM pos_camera_work_reels WHERE made_at < ?",
                         ((now - timedelta(hours=REEL_HOURS)).isoformat(),))
            conn.execute("INSERT INTO pos_camera_work_reels (token, business_id, video, voiced, made_at) VALUES"
                         " (?, ?, ?, ?, ?)", (token, business_id, video, 1 if voiced else 0, now.isoformat()))
        return token

    def reel(self, business_id: str, token: str) -> bytes:
        """The made video, for the in-app player (the random 24-hour token is the key, like a clip draft)."""
        cut = (self.clock() - timedelta(hours=REEL_HOURS)).isoformat()
        with self.store._connect() as conn:
            row = conn.execute("SELECT video FROM pos_camera_work_reels WHERE token = ? AND business_id = ? AND"
                               " made_at >= ?", (str(token)[:40], business_id, cut)).fetchone()
        if row is None:
            raise PosError(404, "reel", "This video is not here any more. Make it again.")
        return bytes(row["video"])

    def purge(self) -> int:
        cut = (self.clock() - timedelta(days=LOG_DAYS)).isoformat()
        day_cut = (self.clock() - timedelta(days=7)).date().isoformat()
        with self.store._tx() as conn:
            gone = conn.execute("DELETE FROM pos_camera_work_log WHERE at < ?", (cut,)).rowcount
            conn.execute("DELETE FROM pos_camera_work_daily WHERE day < ?", (day_cut,))
            conn.execute("DELETE FROM pos_camera_work_reels WHERE made_at < ?",
                         ((self.clock() - timedelta(hours=REEL_HOURS)).isoformat(),))
        return int(gone or 0)


# ------------------------------------------------------------------------------------------------ the highlight reel
def reel_script(shop: str, items: Sequence[Dict[str, Any]], lang: str = "te") -> str:
    """The voice reads ONLY what was read from the shop's own video: item names and prices (design 10)."""
    parts = []
    for item in list(items)[:REEL_MAX_CLIPS]:
        name = _clean(item.get("name"), 60)
        if not name:
            continue
        price = int(item.get("price_paise") or 0)
        if price > 0:
            rupees = f"{price // 100}" if price % 100 == 0 else f"{price / 100:.2f}"
            parts.append(f"{name}, {rupees} {'రూపాయలు' if lang == 'te' else 'rupees'}")
        else:
            parts.append(name)
    if not parts:
        return ""
    shop = _clean(shop, 60)
    if lang == "te":
        return f"{shop} లో ఇవి ఉన్నాయి. " + ". ".join(parts) + ". ఈరోజే రండి!"
    return f"Now at {shop}. " + ". ".join(parts) + ". Visit us today!"


def _has_audio(ffmpeg: str, path: str) -> bool:
    try:
        run = subprocess.run([ffmpeg, "-hide_banner", "-i", path], capture_output=True, text=True, timeout=30)
    except Exception:
        return False
    return "Audio:" in (run.stderr or "")


def build_reel(clips: Sequence[bytes], voice: Optional[bytes] = None, *, ffmpeg: str = "",
               lock: Optional[Any] = None, timeout: int = 240) -> bytes:
    """Clips (each any size, with or without sound) -> one 720x1280 mp4; the voice over it with the clips' own sound at
    20%; the video lasts as long as the longer of the clips and the voice. b'' when ffmpeg cannot make it."""
    from app.services.cash_video import _ffmpeg, seconds_of

    clips = [c for c in clips if c][:REEL_MAX_CLIPS]
    if not clips:
        return b""
    exe = ffmpeg or _ffmpeg()
    w, h = REEL_SIZE
    with tempfile.TemporaryDirectory(prefix="camreel_") as tmp:
        inputs, parts, total = [], [], 0.0
        for n, clip in enumerate(clips):
            path = os.path.join(tmp, f"c{n}.mp4")
            with open(path, "wb") as fh:
                fh.write(clip)
            secs = seconds_of(path) or 6.0
            total += secs
            inputs += ["-i", path]
            parts.append(f"[{n}:v]scale={w}:{h}:force_original_aspect_ratio=decrease,pad={w}:{h}:(ow-iw)/2:(oh-ih)/2,"
                         f"setsar=1,fps=30,format=yuv420p[v{n}]")
            if _has_audio(exe, path):
                parts.append(f"[{n}:a]aresample=44100,aformat=channel_layouts=stereo,atrim=0:{secs:.2f}[a{n}]")
            else:
                parts.append(f"anullsrc=r=44100:cl=stereo,atrim=0:{secs:.2f}[a{n}]")
        joined = "".join(f"[v{n}][a{n}]" for n in range(len(clips)))
        parts.append(f"{joined}concat=n={len(clips)}:v=1:a=1[vj][aj]")
        vout, aout = "[vj]", "[aj]"
        if voice:
            vpath = os.path.join(tmp, "voice.audio")
            with open(vpath, "wb") as fh:
                fh.write(voice)
            vsecs = seconds_of(vpath)
            inputs += ["-i", vpath]
            k = len(clips)
            parts.append("[aj]volume=0.2[bg]")
            parts.append(f"[{k}:a]aresample=44100,aformat=channel_layouts=stereo[vo]")
            parts.append("[bg][vo]amix=inputs=2:duration=longest:dropout_transition=0:normalize=0[am]")
            aout = "[am]"
            if vsecs > total:
                parts.append(f"[vj]tpad=stop_mode=clone:stop_duration={vsecs - total + 0.5:.2f}[vp]")
                vout = "[vp]"
        out_path = os.path.join(tmp, "reel.mp4")
        cmd = [exe, "-hide_banner", "-loglevel", "error", "-y", *inputs, "-filter_complex", ";".join(parts),
               "-map", vout, "-map", aout, "-c:v", "libx264", "-preset", "veryfast", "-crf", "28",
               "-c:a", "aac", "-b:a", "96k", "-movflags", "+faststart", out_path]
        gate = lock or threading.Semaphore(1)
        with gate:
            try:
                video_turns.run(cmd, capture_output=True, timeout=timeout, check=True)
            except Exception:
                return b""
        try:
            with open(out_path, "rb") as fh:
                return fh.read()
        except OSError:
            return b""
