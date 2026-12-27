"""Returns at ANY hour (owner 2026-12-05, problem "working people cannot return outside business hours").

The customer asks in the app whenever they like -- 11 pm included -- from a bill the shop sent them (`pos_bill_shares`):
which items, why, and when someone may pick it up (or "I'll bring it"). ASKODOX does the rest:

* ``decide`` (pure): inside the shop's own return rules (days since the bill, items the shop said never come back)
  -> ACCEPTED by itself; outside them -> DECLINED with the reason; no rules said -> left for the owner (one yes / no).
* The owner sets the rules by SAYING them ("7 రోజుల్లో రిటర్న్", "returns within 3 days", "కూరగాయలు రిటర్న్ లేదు",
  "returns off") -> ``parse_said``. Nothing is guessed: a sentence with no rule changes nothing.
* Pickup = ONE delivery job on the shop's own people (`pos_delivery_jobs`, ask "auto" = the dispatcher), from the
  customer's address to the shop, at the customer's time. The owner can also say "they bring it".
* Money: ASKODOX never holds it. When the item reaches the shop the owner taps "received" + how the money went back
  (cash / UPI / ...): that writes the shop's own CREDIT NOTE (`PosStore.create_credit_note`, stock comes back) and
  tells the customer. Refund is the owner's yes -- the only manual step (owner rule: payments need acceptance).
* PHOTOS (follow-up, owner "do the missing ones"): up to 3 pictures with the ask, shrunk and kept for the shop
  (`pos_return_photos`, deleted 90 days later). ONE Haiku look (``read_photos``) writes what it sees and whether it
  shows the problem the customer named. AI NEVER declines: when the photo does NOT show a claimed damage / wrong item,
  a return the rules would have accepted waits for the owner's yes / no instead ("photo_doubt").
* BILL LINK (follow-up): a customer who got the bill on WhatsApp (no ASKODOX app) asks from the bill page itself
  (`/b/<token>/return`, plain form, no script); the unguessable bill token is the proof, the status shows on the
  bill page. ``web_options`` / ``web_ask`` / ``web_status``.
"""
from __future__ import annotations

import base64
import io
import json
import re
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.database.columns import add_column
from app.services import fair_deal, online_plans
from app.services.account_identity import phone_key
from app.services.pos_store import PAY_METHODS, PosError, PosStore, _clean
from app.services.shop_directory import pin

IST = timezone(timedelta(hours=5, minutes=30))
STATUSES = ("asked", "accepted", "declined", "pickup", "received", "refunded", "cancelled")
REASONS = ("damaged", "wrong_item", "looks_different", "size", "fit", "quality", "not_needed", "other")
SCHEMA = (
    "CREATE TABLE IF NOT EXISTS pos_return_rules (business_id TEXT PRIMARY KEY, enabled INTEGER NOT NULL DEFAULT 1,"
    " days INTEGER, never TEXT NOT NULL DEFAULT '', said TEXT NOT NULL DEFAULT '', updated_by TEXT NOT NULL DEFAULT '',"
    " updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_returns (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, invoice_id TEXT NOT NULL,"
    " invoice_number TEXT NOT NULL DEFAULT '', customer_user TEXT NOT NULL, lines TEXT NOT NULL, reason TEXT NOT NULL,"
    " note TEXT NOT NULL DEFAULT '', photo_note TEXT NOT NULL DEFAULT '', pickup_when TEXT NOT NULL DEFAULT '',"
    " pickup_at TEXT NOT NULL DEFAULT '', address TEXT NOT NULL DEFAULT '', bring_self INTEGER NOT NULL DEFAULT 0,"
    " status TEXT NOT NULL, decided_by TEXT NOT NULL DEFAULT '', decide_reason TEXT NOT NULL DEFAULT '',"
    " job_id TEXT NOT NULL DEFAULT '', credit_note_id TEXT NOT NULL DEFAULT '', refund_paise INTEGER NOT NULL DEFAULT 0,"
    " refund_method TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS pos_returns_shop ON pos_returns (business_id, created_at)",
    "CREATE INDEX IF NOT EXISTS pos_returns_customer ON pos_returns (customer_user, created_at)",
    "CREATE TABLE IF NOT EXISTS pos_return_photos (id TEXT PRIMARY KEY, return_id TEXT NOT NULL,"
    " business_id TEXT NOT NULL, data BLOB NOT NULL, mime TEXT NOT NULL, created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS pos_return_photos_ret ON pos_return_photos (return_id)",
)
MIGRATIONS = (("pos_returns", "photo_verdict", "TEXT NOT NULL DEFAULT ''"),
              ("pos_returns", "share_token", "TEXT NOT NULL DEFAULT ''"),
              ("pos_returns", "lat", "REAL"), ("pos_returns", "lng", "REAL"))
# While one of these stands, somebody of the shop may still have to come to the customer's place.
COMING = ("asked", "accepted", "pickup")
PHOTO_MAX = 3
PHOTO_RAW_MAX = 6 * 1024 * 1024
PHOTO_KEEP_DAYS = 90
# Reasons a picture can show; a picture that does NOT show them sends the return to the owner.
PHOTO_REASONS = ("damaged", "wrong_item", "looks_different", "quality")
VERDICTS = ("matches", "not_seen", "unclear")
WEB_PREFIX = "billlink-"

WHEN = {"now": (0, ""), "evening": (18, "today"), "night": (21, "today"), "morning": (8, "tomorrow"),
        "tomorrow_evening": (18, "tomorrow")}
_NO = r"వద్దు|లేదు|తీసుకోము|తీసుకోను|no|not|don'?t|nahi|नहीं|off|ఆపు|ఆపేయి|band|बंद"  # heard-word: people may still say ఆపు (= కాదు)
_RET = r"రిటర్న్|return|వాపస్|తిరిగి|vapas|वापस|exchange|ఎక్స్చేంజ్"


def parse_said(text: str) -> Dict[str, Any]:
    """The owner's sentence -> the rule fields it states (only those). ``found`` empty = no rule heard."""
    raw = re.sub(r"\s+", " ", str(text or "")).strip()[:300]
    low = raw.lower()
    out: Dict[str, Any] = {}
    if not re.search(_RET, low):
        return {"found": [], "said": raw}
    days = re.search(r"(\d{1,2})\s*(?:రోజు|రోజుల|days?|din|दिन)", low)
    if days:
        out["days"] = max(0, min(90, int(days.group(1))))
        out["enabled"] = True
    elif re.search(r"(?:returns?|రిటర్న్(?:లు|స్)?)\s*(?:" + _NO + r")\b|(?:no|అసలు)\s+returns?", low) and \
            not re.search(r"\w+\s+(?:" + _RET + r")\s*(?:" + _NO + r")", low.replace("no return", "")):
        out["enabled"] = False
    # "కూరగాయలు, పాలు రిటర్న్ లేదు" / "no returns on vegetables, milk"
    items = re.search(r"(?:no returns? (?:on|for) )([\w\s,]+)", low) or \
        re.search(r"([\wఀ-౿\s,]+?)\s*(?:" + _RET + r")\S*\s*(?:" + _NO + r")", low)
    if items and "days" not in out:
        words = [w.strip() for w in re.split(r",|\band\b|మరియు|\s{2,}", items.group(1)) if w.strip()]
        words = [w for w in words if not re.fullmatch(r"(?:no|అసలు|all|అన్ని|any)", w)]
        if words:
            out["never"] = ", ".join(words)[:200]
            out.pop("enabled", None)
    out["found"] = [k for k in ("enabled", "days", "never") if k in out]
    out["said"] = raw
    return out


def _never_words(rules: Dict[str, Any]) -> List[str]:
    return [w.strip().lower() for w in str(rules.get("never") or "").split(",") if len(w.strip()) >= 2]


def decide(rules: Optional[Dict[str, Any]], issued_at: datetime, names: List[str], now: datetime) -> Dict[str, Any]:
    """Pure. -> {"status": accepted | declined | asked, "reason": str}. ``rules`` None = the owner never said any."""
    if not rules:
        return {"status": "asked", "reason": "owner"}
    if not rules.get("enabled", True):
        return {"status": "declined", "reason": "no_returns"}
    never = _never_words(rules)
    for name in names:
        low = str(name or "").lower()
        if any(w in low for w in never):
            return {"status": "declined", "reason": f"never:{name}"}
    days = rules.get("days")
    if days is None:
        return {"status": "asked", "reason": "owner"}
    if (now - issued_at) > timedelta(days=int(days), hours=12):
        return {"status": "declined", "reason": f"days:{int(days)}"}
    return {"status": "accepted", "reason": "rules"}


def _photo_mime(data: bytes) -> str:
    if data[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    return ""


def _photo_bytes(value: Any) -> bytes:
    """A photo from the app (base64 text, maybe a data: URL) or from the bill-link form (bytes)."""
    if isinstance(value, (bytes, bytearray)):
        return bytes(value)
    text = str(value or "")
    if text.startswith("data:") and "," in text:
        text = text.split(",", 1)[1]
    try:
        return base64.b64decode(text, validate=False)
    except Exception:
        return b""


def shrink_photo(data: bytes) -> tuple:
    """A customer picture -> (jpeg bytes <= ~300 KB, 'image/jpeg'); refused when it is not a picture."""
    if not data or len(data) > PHOTO_RAW_MAX or not _photo_mime(data):
        raise PosError(400, "photo", "Send a photo (JPEG / PNG / WebP, up to 6 MB).")
    try:
        from PIL import Image, ImageOps

        img = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
        img.thumbnail((1280, 1280))
        out = io.BytesIO()
        img.save(out, "JPEG", quality=72, optimize=True)
        return out.getvalue(), "image/jpeg"
    except Exception:
        raise PosError(400, "photo", "Send a photo (JPEG / PNG / WebP, up to 6 MB).")


def clean_photo_check(raw: Any) -> Dict[str, str]:
    """The model's answer -> {verdict, seen_te, seen_en}; never a link, phone number or 'fake / fraud' word."""
    raw = raw if isinstance(raw, dict) else {}
    verdict = str(raw.get("verdict") or "").strip().lower()
    verdict = verdict if verdict in VERDICTS else "unclear"

    def line(value: Any) -> str:
        text = re.sub(r"\s+", " ", str(value or "")).strip()[:140]
        if re.search(r"https?://|www\.|\d{6,}|fake|fraud|ఫేక్|మోసం", text, re.I):
            return ""
        return text
    return {"verdict": verdict, "seen_te": line(raw.get("seen_te")), "seen_en": line(raw.get("seen_en"))}


REASON_WORDS = {"damaged": "it is damaged / broken", "wrong_item": "a different item came",
                "looks_different": "the colour / design is different from the shop's photo", "size": "the size is wrong",
                "fit": "it does not fit them (size is right on the label)",
                "quality": "the quality is poor", "not_needed": "they no longer need it", "other": "another reason"}
PHOTO_PROMPT = (
    "A customer is returning these items to a shop: {items}. Their reason: {reason}. Look ONLY at the photos. "
    "Does a photo SHOW that problem (damage, wrong item, poor quality)? If the reason is not something a photo can "
    "show, say unclear. Never accuse anyone, never say fake or fraud. Answer as JSON: "
    '{{"verdict":"matches|not_seen|unclear","seen_en":"<one short line: what the photo shows>",'
    '"seen_te":"<the same line in simple Telugu>"}}')


REFERENCE_NOTE = ("The FIRST picture is the shop's own listing photo of the item; the others were taken by the customer. "
                  "Compare colour, design, pattern and visible size markings with that first picture. ")
# Owner 2026-12-11: the shop's own PACKING photo (what actually left the shop) is the better reference.
PACKING_NOTE = ("The FIRST picture is the shop's own photo of THIS parcel taken while packing it (what left the shop); "
                "the others were taken by the customer. Compare the item, its colour, size markings and any damage "
                "with that first picture. ")


def read_photos(image_service: Any, photos: List[tuple], reason: str, items: List[str],
                reference: Optional[tuple] = None) -> Dict[str, str]:
    """ONE Haiku look at the return photos (no answer / no key -> 'unclear'; never raises). ``reference`` = the
    shop's own photo of the item (problem 6: "looked different in the photo") -- compared, never trusted blindly."""
    if not photos or image_service is None:
        return clean_photo_check({})
    prompt = PHOTO_PROMPT.format(items=", ".join(items)[:200], reason=REASON_WORDS.get(reason, reason))
    if reference:
        packing = len(reference) > 2 and reference[2] == "packing"
        prompt = (PACKING_NOTE if packing else REFERENCE_NOTE) + prompt
        photos = [tuple(reference[:2]), *photos]
    try:
        if getattr(image_service, "anthropic_api_key", "") and hasattr(image_service, "_analyze_claude_many"):
            return clean_photo_check(image_service._analyze_claude_many(prompt, list(photos)))
        if hasattr(image_service, "analyze_with_prompt"):
            payload, _ = image_service.analyze_with_prompt(list(photos), prompt, fast=True)
            return clean_photo_check(payload)
    except Exception:
        pass
    return clean_photo_check({})


def reason_text(reason: str, te: bool) -> str:
    if reason.startswith("days:"):
        n = reason.split(":", 1)[1]
        return f"ఈ షాపులో బిల్లు తర్వాత {n} రోజుల్లోనే రిటర్న్." if te else f"This shop takes returns within {n} days of the bill."
    if reason.startswith("never:"):
        item = reason.split(":", 1)[1]
        return f"'{item}' ఈ షాపు రిటర్న్ తీసుకోదు." if te else f"This shop does not take back '{item}'."
    return {"no_returns": ("ఈ షాపు రిటర్న్స్ తీసుకోదు." if te else "This shop does not take returns."),
            "rules": ("షాపు నియమాల ప్రకారం అంగీకరించింది." if te else "Accepted under the shop's own rules."),
            "owner": ("షాపు యజమాని చూస్తారు." if te else "The shop owner will decide."),
            "photo_doubt": ("ఫోటోలో చెప్పిన సమస్య కనిపించలేదు — షాపు యజమాని చూస్తారు." if te
                            else "The photo does not show the problem named -- the shop owner will decide.")}.get(
        reason, reason)


def pickup_time(when: str, now: datetime) -> str:
    """'evening' / 'night' / 'morning' / 'tomorrow_evening' / 'now' -> ISO time in IST (past -> next day)."""
    hour, day = WHEN.get(when, (0, ""))
    local = now.astimezone(IST)
    if not day:
        return local.replace(microsecond=0).isoformat()
    at = local.replace(hour=hour, minute=0, second=0, microsecond=0)
    if day == "tomorrow" or at <= local:
        at += timedelta(days=1)
    return at.isoformat()


class PosReturns:
    def __init__(self, store: PosStore, *, notify: Optional[Callable[..., Any]] = None, deliveries: Any = None,
                 clock: Optional[Callable[[], datetime]] = None,
                 photo_reader: Optional[Callable[[List[tuple], str, List[str]], Dict[str, str]]] = None) -> None:
        self.store = store
        self.notify = notify
        self.deliveries = deliveries
        self.photo_reader = photo_reader
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        with self.store._tx() as conn:
            for sql in SCHEMA:
                conn.execute(sql)
            have = {r["name"] for r in conn.execute("PRAGMA table_info(pos_returns)")}
            for table, column, ddl in MIGRATIONS:
                if column not in have:
                    add_column(conn, f"ALTER TABLE {table} ADD COLUMN {column} {ddl}")

    # ------------------------------------------------------------------ rules
    def rules(self, conn, business_id: str) -> Optional[Dict[str, Any]]:
        row = conn.execute("SELECT * FROM pos_return_rules WHERE business_id = ?", (business_id,)).fetchone()
        if row is None:
            return None
        return {"enabled": bool(row["enabled"]), "days": row["days"], "never": row["never"], "said": row["said"]}

    def get_rules(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            return {"rules": self.rules(conn, business_id)}

    def say_rules(self, business_id: str, user: str, text: str) -> Dict[str, Any]:
        heard = parse_said(text)
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "return")
            current = self.rules(conn, business_id) or {"enabled": True, "days": None, "never": "", "said": ""}
            if not heard["found"]:
                return {"rules": self.rules(conn, business_id), "found": [], "said": heard["said"]}
            for k in heard["found"]:
                current[k] = heard[k]
            conn.execute("INSERT OR REPLACE INTO pos_return_rules (business_id, enabled, days, never, said, updated_by,"
                         " updated_at) VALUES (?,?,?,?,?,?,?)",
                         (business_id, 1 if current["enabled"] else 0, current["days"], current["never"] or "",
                          heard["said"], user, self.clock().isoformat()))
            return {"rules": self.rules(conn, business_id), "found": heard["found"], "said": heard["said"]}

    # ------------------------------------------------------------------ customer side
    def _share(self, conn, user: str, invoice_id: str):
        key = phone_key(user)
        try:
            row = conn.execute("SELECT phone_key FROM auth_accounts WHERE user_id = ?", (user,)).fetchone()
            if row:
                key = row["phone_key"]
        except Exception:
            pass
        return conn.execute("SELECT * FROM pos_bill_shares WHERE invoice_id = ? AND (customer_user = ? OR"
                            " (phone_key = ? AND length(phone_key) >= 10)) ORDER BY created_at DESC LIMIT 1",
                            (invoice_id, user, key)).fetchone()

    def _bill_lines(self, conn, invoice_id: str) -> Dict[int, Any]:
        return {r["line_no"]: r for r in conn.execute("SELECT * FROM pos_invoice_lines WHERE invoice_id = ?",
                                                      (invoice_id,))}

    def options(self, user: str, invoice_id: str) -> Dict[str, Any]:
        """One bill's items that can still be asked back, and what the shop's rules would say right now."""
        with self.store._connect() as conn:
            share = self._share(conn, user, invoice_id)
        if share is None:
            raise PosError(404, "bill", "This bill was not sent to you.")
        out = self._options(share)
        with self.store._connect() as conn:
            out["place"] = self._delivered_to(conn, user, share)
        return out

    @staticmethod
    def _delivered_to(conn, user: str, share) -> Optional[Dict[str, Any]]:
        """Where this bill was delivered, to fill the pickup form -- only for the account that ordered it. A bill can be
        sent on to somebody else, and the open bill link never gets it."""
        try:
            row = conn.execute("SELECT address, lat, lng FROM pos_desk_orders WHERE invoice_id = ? AND business_id = ?"
                               " AND customer_user = ? AND kind = 'delivery' ORDER BY placed_at DESC LIMIT 1",
                               (share["invoice_id"], share["business_id"], user)).fetchone()
        except Exception:  # this shop never took an order in the app
            return None
        at = pin(row["lat"], row["lng"]) if row else None
        if row is None or not (row["address"] or at):
            return None
        return {"address": row["address"], "lat": at[0] if at else None, "lng": at[1] if at else None}

    def _options(self, share) -> Dict[str, Any]:
        invoice_id = share["invoice_id"]
        with self.store._connect() as conn:
            inv = conn.execute("SELECT * FROM pos_invoices WHERE id = ?", (invoice_id,)).fetchone()
            if inv is None or inv["status"] != "issued" or inv["doc_kind"] != "invoice":
                raise PosError(409, "bill", "This bill cannot be returned.")
            lines = self._bill_lines(conn, invoice_id)
            rules = self.rules(conn, share["business_id"])
            names = [l["name"] for l in lines.values()]
            verdict = decide(rules, self._window_start(conn, inv), names, self.clock())
            return {"business_id": share["business_id"], "invoice_id": invoice_id, "number": inv["number"],
                    "shop": self.store._business_row(conn, share["business_id"])["name"],
                    "lines": [{"line_no": n, "name": l["name"], "qty_milli": l["qty_milli"], "unit": l["unit"],
                               "amount_paise": l["total_paise"],
                               "never": any(w in l["name"].lower() for w in _never_words(rules or {}))}
                              for n, l in sorted(lines.items())],
                    "rules": rules, "likely": verdict["status"]}

    def ask(self, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        invoice_id = _clean(data.get("invoice_id"), 64)
        with self.store._connect() as conn:
            share = self._share(conn, user, invoice_id)
        if share is None:
            raise PosError(404, "bill", "This bill was not sent to you.")
        rid = self._ask(share, user, data)
        return self.mine_one(user, rid)

    # ---- from the bill link (customer without the app): the unguessable bill token is the proof
    def _share_by_token(self, conn, token: str):
        if not re.fullmatch(r"[A-Za-z0-9]{8,20}", token or ""):
            return None
        try:
            return conn.execute("SELECT * FROM pos_bill_shares WHERE token = ?", (token,)).fetchone()
        except Exception:  # no bill was ever sent from this server yet
            return None

    @staticmethod
    def _web_user(share) -> str:
        return share["customer_user"] or f"{WEB_PREFIX}{share['token']}"

    def web_options(self, token: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            share = self._share_by_token(conn, token)
            if share is None:
                raise PosError(404, "bill", "This bill link is not valid.")
        return self._options(share)

    def web_ask(self, token: str, data: Dict[str, Any]) -> Dict[str, Any]:
        with self.store._connect() as conn:
            share = self._share_by_token(conn, token)
        if share is None:
            raise PosError(404, "bill", "This bill link is not valid.")
        self._ask(share, self._web_user(share), {**data, "invoice_id": share["invoice_id"]}, token=token)
        return self.web_status(token) or {}

    def web_status(self, token: str) -> Optional[Dict[str, Any]]:
        """The newest return asked for this bill link (shown on the bill page), or None."""
        with self.store._connect() as conn:
            share = self._share_by_token(conn, token)
            if share is None:
                return None
            row = conn.execute("SELECT * FROM pos_returns WHERE invoice_id = ? AND (share_token = ? OR customer_user = ?)"
                               " ORDER BY created_at DESC LIMIT 1",
                               (share["invoice_id"], token, self._web_user(share))).fetchone()
            return self._view(conn, row) if row else None

    def _pick(self, conn, share, user: str, data: Dict[str, Any]):
        inv = conn.execute("SELECT * FROM pos_invoices WHERE id = ?", (share["invoice_id"],)).fetchone()
        if inv is None or inv["status"] != "issued" or inv["doc_kind"] != "invoice":
            raise PosError(409, "bill", "This bill cannot be returned.")
        open_row = conn.execute("SELECT id FROM pos_returns WHERE invoice_id = ? AND customer_user = ? AND status IN"
                                " ('asked','accepted','pickup','received')", (inv["id"], user)).fetchone()
        if open_row:
            raise PosError(409, "open", "A return for this bill is already on its way.")
        bill_lines = self._bill_lines(conn, inv["id"])
        picked: List[Dict[str, Any]] = []
        for raw in data.get("lines") or []:
            try:
                src = bill_lines.get(int(raw.get("line_no") or 0))
            except (TypeError, ValueError):
                src = None
            if src is None:
                raise PosError(400, "line", "Unknown item on the bill.")
            qty = int(raw.get("qty_milli") or src["qty_milli"])
            if qty <= 0 or qty > src["qty_milli"]:
                raise PosError(400, "qty", f"At most {src['qty_milli'] / 1000:g} {src['unit']} of {src['name']}.")
            picked.append({"line_no": src["line_no"], "name": src["name"], "qty_milli": qty, "unit": src["unit"]})
        if not picked:
            raise PosError(400, "lines", "Choose the items to return.")
        return inv, picked

    def _packing_photo(self, conn, invoice_id: str) -> Optional[tuple]:
        """The shop's own photo of this parcel at packing (pos_pack_check.py) -> (bytes, mime, "packing")."""
        try:
            row = conn.execute("SELECT p.data, p.mime FROM pos_desk_orders o JOIN pos_pack_checks c ON c.order_id = o.id"
                               " JOIN pos_pack_photos p ON p.check_id = c.id WHERE o.invoice_id = ?"
                               " ORDER BY c.created_at DESC, p.created_at LIMIT 1", (invoice_id,)).fetchone()
        except Exception:
            return None
        return (bytes(row["data"]), row["mime"], "packing") if row else None

    def _window_start(self, conn, inv) -> datetime:
        """The return days count from when the buyer GOT it (the order's delivered time), else from the bill."""
        start = datetime.fromisoformat(inv["issued_at"])
        try:
            row = conn.execute("SELECT delivered_at FROM pos_desk_orders WHERE invoice_id = ? AND delivered_at IS NOT NULL"
                               " LIMIT 1", (inv["id"],)).fetchone()
            if row and row["delivered_at"]:
                start = max(start, datetime.fromisoformat(row["delivered_at"]))
        except Exception:
            pass
        return start

    def _listing_photo(self, conn, invoice_id: str, picked: List[Dict[str, Any]]) -> Optional[tuple]:
        """The shop's own photo of the first returned item that has one (the 'it looked different' reference)."""
        try:
            for line in picked:
                row = conn.execute("SELECT p.image, p.mime FROM pos_invoice_lines l JOIN pos_product_photos p"
                                   " ON p.product_id = l.product_id WHERE l.invoice_id = ? AND l.line_no = ?",
                                   (invoice_id, line["line_no"])).fetchone()
                if row:
                    return bytes(row["image"]), row["mime"]
        except Exception:
            return None
        return None

    def _ask(self, share, user: str, data: Dict[str, Any], token: str = "") -> str:
        reason = str(data.get("reason") or "")
        if reason not in REASONS:
            raise PosError(400, "reason", "Choose why.")
        bring_self = bool(data.get("bring_self"))
        address = _clean(data.get("address"), 200)
        if not bring_self and len(address) < 6:
            raise PosError(400, "address", "Say where to pick it up, or choose 'I will bring it'.")
        at = None if bring_self else pin(data.get("lat"), data.get("lng"))
        when = str(data.get("when") or "now")
        if when not in WHEN:
            when = "now"
        raw_photos = list(data.get("photos") or [])
        if len(raw_photos) > PHOTO_MAX:
            raise PosError(400, "photos", f"At most {PHOTO_MAX} photos.")
        photos = [shrink_photo(_photo_bytes(p)) for p in raw_photos]
        with self.store._connect() as conn:
            inv, picked = self._pick(conn, share, user, data)
            reference = (self._packing_photo(conn, inv["id"]) or self._listing_photo(conn, inv["id"], picked)) \
                if photos else None
        check = {"verdict": "", "seen_te": "", "seen_en": ""}
        if photos and self.photo_reader is not None:
            names = [p["name"] for p in picked]
            try:
                raw = (self.photo_reader(photos, reason, names, reference) if reference
                       else self.photo_reader(photos, reason, names))
                check = clean_photo_check(raw)
            except Exception:
                check = clean_photo_check({})
        now = self.clock()
        iso = now.isoformat()
        with self.store._tx() as conn:
            inv, picked = self._pick(conn, share, user, data)
            rules = self.rules(conn, share["business_id"])
            verdict = decide(rules, self._window_start(conn, inv), [p["name"] for p in picked], now)
            status, why = verdict["status"], verdict["reason"]
            if fair_deal.goes_back(conn, inv["id"]):  # the shop already said yes to taking this order back
                status, why = "accepted", "owner"
            # AI never declines: a photo that does not show the claimed problem only moves the yes to the owner.
            if status == "accepted" and why != "owner" and check["verdict"] == "not_seen" and reason in PHOTO_REASONS:
                status, why = "asked", "photo_doubt"
            rid = f"ret_{uuid.uuid4().hex[:16]}"
            photo_note = check["seen_te"] or check["seen_en"] or _clean(data.get("photo_note"), 200)
            conn.execute(
                "INSERT INTO pos_returns (id, business_id, invoice_id, invoice_number, customer_user, lines, reason,"
                " note, photo_note, pickup_when, pickup_at, address, bring_self, status, decided_by, decide_reason,"
                " created_at, updated_at, photo_verdict, share_token, lat, lng)"
                " VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                (rid, share["business_id"], inv["id"], inv["number"], user, json.dumps(picked, ensure_ascii=False),
                 reason, _clean(data.get("note"), 200), photo_note[:200], when,
                 "" if bring_self else pickup_time(when, now), "" if bring_self else address, 1 if bring_self else 0,
                 status, "rules" if status == "accepted" or status == "declined" else "", why, iso, iso,
                 check["verdict"], token, at[0] if at else None, at[1] if at else None))
            for data_bytes, mime in photos:
                conn.execute("INSERT INTO pos_return_photos (id, return_id, business_id, data, mime, created_at)"
                             " VALUES (?,?,?,?,?,?)", (f"rph_{uuid.uuid4().hex[:16]}", rid, share["business_id"],
                                                      data_bytes, mime, iso))
            conn.execute("DELETE FROM pos_return_photos WHERE created_at < ?",
                         ((now - timedelta(days=PHOTO_KEEP_DAYS)).isoformat(),))
            owner = self.store._business_row(conn, share["business_id"])["owner_user_id"]
        items = ", ".join(p["name"] for p in picked)[:80]
        if status == "asked":
            body = ("📷 ఫోటోలో సమస్య కనిపించలేదు — మీరు చూడండి · Photo doubt, please check" if why == "photo_doubt"
                    else "అవును / కాదు? · Yes / no?")
            self._push(owner, f"↩️ రిటర్న్ అడిగారు · Return asked: {items}", body,
                       f"/pos/{share['business_id']}/returns", f"ret:{rid}:asked")
        elif status == "accepted":
            self._push(owner, f"↩️ రిటర్న్ అంగీకరించాను · Return accepted: {items}",
                       "మీ నియమాల ప్రకారం · Under your rules", f"/pos/{share['business_id']}/returns", f"ret:{rid}:auto")
        return rid

    def mine(self, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            rows = conn.execute("SELECT * FROM pos_returns WHERE customer_user = ? ORDER BY created_at DESC LIMIT 50",
                                (user,)).fetchall()
            return {"returns": [self._view(conn, r) for r in rows]}

    def mine_one(self, user: str, rid: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_returns WHERE id = ? AND customer_user = ?", (rid, user)).fetchone()
            if row is None:
                raise PosError(404, "return", "Return not found.")
            return self._view(conn, row)

    def cancel(self, user: str, rid: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_returns WHERE id = ? AND customer_user = ?", (rid, user)).fetchone()
            if row is None:
                raise PosError(404, "return", "Return not found.")
            if row["status"] not in ("asked", "accepted"):
                raise PosError(409, "status", "Pickup has started; ask the shop.")
            conn.execute("UPDATE pos_returns SET status = 'cancelled', updated_at = ? WHERE id = ?",
                         (self.clock().isoformat(), rid))
        return self.mine_one(user, rid)

    # ------------------------------------------------------------------ shop side
    def shop_list(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "return")
            rows = conn.execute("SELECT * FROM pos_returns WHERE business_id = ? AND status != 'cancelled'"
                                " ORDER BY created_at DESC LIMIT 100", (business_id,)).fetchall()
            return {"returns": [self._shop_view(conn, r) for r in rows], "rules": self.rules(conn, business_id)}

    def _shop_row(self, conn, business_id: str, user: str, rid: str):
        self.store._require(conn, business_id, user, "return")
        row = conn.execute("SELECT * FROM pos_returns WHERE id = ? AND business_id = ?", (rid, business_id)).fetchone()
        if row is None:
            raise PosError(404, "return", "Return not found.")
        return row

    def decide_owner(self, business_id: str, user: str, rid: str, yes: bool, reason: str = "") -> Dict[str, Any]:
        with self.store._tx() as conn:
            row = self._shop_row(conn, business_id, user, rid)
            if row["status"] not in ("asked", "accepted", "declined"):
                raise PosError(409, "status", "Already on its way.")
            conn.execute("UPDATE pos_returns SET status = ?, decided_by = ?, decide_reason = ?, updated_at = ?"
                         " WHERE id = ?", ("accepted" if yes else "declined", user,
                                           "owner" if yes else (_clean(reason, 160) or "owner_no"),
                                           self.clock().isoformat(), rid))
            customer = row["customer_user"]
        self._push(customer, "↩️ రిటర్న్ అంగీకరించారు · Return accepted" if yes else "↩️ రిటర్న్ తీసుకోలేము · Return declined",
                   ("షాపు తీసుకెళ్తుంది · The shop will pick it up" if yes else (_clean(reason, 120) or "షాపు నిర్ణయం · Shop's decision")),
                   "/me/returns", f"ret:{rid}:{'yes' if yes else 'no'}")
        return self.shop_one(business_id, user, rid)

    def pickup(self, business_id: str, user: str, rid: str) -> Dict[str, Any]:
        """Send ONE pickup job to the shop's own people (the AI dispatcher asks the nearest free one)."""
        with self.store._connect() as conn:
            row = self._shop_row(conn, business_id, user, rid)
            if row["status"] != "accepted":
                raise PosError(409, "status", "Accept the return first.")
            if row["bring_self"]:
                raise PosError(409, "bring_self", "The customer will bring it.")
        if self.deliveries is None:
            raise PosError(503, "deliveries", "Delivery is not set up.")
        with self.store._connect() as conn:
            shop = self.store._business_row(conn, business_id)["name"]
            home, here = pin(row["lat"], row["lng"]), self._shop_pin(conn, business_id)
        lines = json.loads(row["lines"])
        when = row["pickup_at"][11:16] if row["pickup_at"] else ""
        job = self.deliveries.create(business_id, user, {
            "from": row["address"], "to": shop, "item": f"↩️ {lines[0]['name']}"[:80], "ask": "auto",
            "note": f"Return {row['invoice_number']} · pickup {when}".strip(),
            # the way starts at the customer's door; without these it led to the shop
            **({"from_lat": home[0], "from_lng": home[1]} if home else {}),
            **({"to_lat": here[0], "to_lng": here[1]} if here else {})})
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_returns SET status = 'pickup', job_id = ?, updated_at = ? WHERE id = ?",
                         (job.get("id", ""), self.clock().isoformat(), rid))
        self._push(row["customer_user"], "↩️ పికప్ కోసం వస్తున్నారు · Pickup on the way",
                   f"{when} · ఐటమ్ సిద్ధం చేయండి · Keep the item ready", "/me/returns", f"ret:{rid}:pickup")
        return self.shop_one(business_id, user, rid)

    def received(self, business_id: str, user: str, rid: str, method: str, restock: bool = True) -> Dict[str, Any]:
        """The item is back: the shop's own credit note (stock returns) + how the money went back. Owner's yes."""
        if method not in PAY_METHODS:
            raise PosError(400, "method", "How did the money go back? cash / upi / card / bank_transfer / cheque.")
        with self.store._connect() as conn:
            row = self._shop_row(conn, business_id, user, rid)
            if row["status"] not in ("accepted", "pickup", "received"):
                raise PosError(409, "status", "This return is not open.")
        lines = json.loads(row["lines"])
        note = self.store.create_credit_note(business_id, user, row["invoice_id"], {
            "client_txn_id": f"ret-{rid}"[:64], "reason": f"Return asked in the app ({row['reason']})",
            "lines": [{"line_no": l["line_no"], "qty_milli": l["qty_milli"], "restock": bool(restock)} for l in lines],
            "refund": {"method": method, "full": True}})
        total = int((note.get("totals") or {}).get("grand_total_paise") or 0)
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_returns SET status = 'refunded', credit_note_id = ?, refund_paise = ?,"
                         " refund_method = ?, updated_at = ? WHERE id = ?",
                         (note.get("id", ""), total, method, self.clock().isoformat(), rid))
            online_plans.bill_returned(conn, row["invoice_id"], self.clock())
        self._push(row["customer_user"], f"↩️ ₹{total / 100:,.0f} తిరిగి ఇచ్చారు · Refunded",
                   f"{method.upper()} · {row['invoice_number']}", "/me/returns", f"ret:{rid}:refund")
        return self.shop_one(business_id, user, rid)

    def shop_one(self, business_id: str, user: str, rid: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            return self._shop_view(conn, self._shop_row(conn, business_id, user, rid))

    # ------------------------------------------------------------------ helpers
    @staticmethod
    def _shop_pin(conn, business_id: str) -> Optional[tuple]:
        try:
            row = conn.execute("SELECT data FROM shop_profiles WHERE business_id = ?", (business_id,)).fetchone()
            data = json.loads(row["data"] or "{}") if row else {}
        except Exception:
            return None
        return pin(data.get("lat"), data.get("lng"))

    def _shop_view(self, conn, row) -> Dict[str, Any]:
        """The shop's view: the exact place only while somebody may have to come there."""
        at = pin(row["lat"], row["lng"]) if row["status"] in COMING and not row["bring_self"] else None
        return {**self._view(conn, row), **({"lat": at[0], "lng": at[1]} if at else {})}

    def _view(self, conn, row) -> Dict[str, Any]:
        biz = self.store._business_row(conn, row["business_id"])
        return {"id": row["id"], "business_id": row["business_id"], "shop": biz["name"],
                "invoice_id": row["invoice_id"], "number": row["invoice_number"], "lines": json.loads(row["lines"]),
                "reason": row["reason"], "note": row["note"], "photo_note": row["photo_note"],
                "pickup_when": row["pickup_when"], "pickup_at": row["pickup_at"], "address": row["address"],
                "bring_self": bool(row["bring_self"]), "status": row["status"],
                "decided_by": "rules" if row["decided_by"] == "rules" else ("owner" if row["decided_by"] else ""),
                "why_te": reason_text(row["decide_reason"], True) if row["status"] == "declined" else "",
                "why_en": reason_text(row["decide_reason"], False) if row["status"] == "declined" else "",
                "job_id": row["job_id"], "refund_paise": row["refund_paise"], "refund_method": row["refund_method"],
                "photo_verdict": row["photo_verdict"], "from_bill_link": row["customer_user"].startswith(WEB_PREFIX),
                "photos": [p["id"] for p in conn.execute(
                    "SELECT id FROM pos_return_photos WHERE return_id = ? ORDER BY created_at", (row["id"],))],
                "created_at": row["created_at"], "updated_at": row["updated_at"]}

    def photo(self, business_id: str, user: str, rid: str, pid: str) -> tuple:
        """One return photo for the shop (people with the return permission)."""
        with self.store._connect() as conn:
            self._shop_row(conn, business_id, user, rid)
            row = conn.execute("SELECT data, mime FROM pos_return_photos WHERE id = ? AND return_id = ?",
                               (pid, rid)).fetchone()
            if row is None:
                raise PosError(404, "photo", "Photo not found.")
            return bytes(row["data"]), row["mime"]

    def _push(self, user: str, title: str, body: str, route: str, key: str) -> None:
        if user.startswith(WEB_PREFIX):  # a bill-link customer has no app: the status shows on the bill page
            return
        if self.notify and user:
            try:
                self.notify(user, title, body, route, key)
            except Exception:
                pass


def erase_in(conn, user: str) -> None:
    """Delete account: the shop keeps the return (its credit note hangs on it); the person's place leaves it."""
    if conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'pos_returns'").fetchone() is None:
        return
    pins = ", lat = NULL, lng = NULL" if "lat" in {r[1] for r in conn.execute("PRAGMA table_info(pos_returns)")} else ""
    conn.execute(f"UPDATE pos_returns SET address = ''{pins} WHERE customer_user = ?", (user,))
