"""Seller-confirmed product catalog, media and FAQ persistence."""
from __future__ import annotations
import json
import sqlite3
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from app.database.columns import add_column


class ProductCatalogRepository:
    # Columns added after the original schema shipped. Added via ALTER TABLE
    # (guarded against "duplicate column" on repeat startup) rather than a
    # CREATE TABLE change, since CREATE TABLE IF NOT EXISTS never alters an
    # already-existing table on Railway's persistent volume.
    _ADDED_COLUMNS = (
        "seller_name", "location_label", "contact_phone",
        "category_tag", "service_area", "working_hours",
        # 2026-09-15 (round 2): added after a role-by-role research pass
        # (Seller / Service Provider / Buyer / Service Taker) into what real
        # top platforms collect. `precise_location` and `id_verification_status`
        # deliberately never hold a raw Aadhaar number or any other national
        # ID number -- only a plain verification-status string (e.g.
        # "VERIFIED"/"UNVERIFIED") plus a free-text note about how it was
        # verified, since storing raw Aadhaar numbers outside a UIDAI-
        # authorized flow is both a legal and a security risk. GSTIN/PAN are
        # business/tax identifiers already commonly collected and stored by
        # real e-commerce platforms (Amazon, Flipkart) for the same purpose,
        # so those are stored as given. `payout_reference` is informational
        # metadata only (e.g. a UPI VPA) -- there is still no real payment
        # processing wired up (Master Architecture Point 21). See
        # docs/ASKODOX_EXECUTION_TRACKER.md for the full research summary.
        "precise_location", "cancellation_policy", "payout_reference",
        "gstin", "pan", "id_verification_status",
    )

    _SEARCH_STOPWORDS = frozenset({
        "the", "and", "not", "for", "with", "each", "please", "show", "rate",
        "confirm", "yes", "no", "ok", "okay", "first", "it", "price", "cost",
        "check", "quantity", "shop", "shops", "option", "options", "order",
        "buy", "need", "want", "budget", "rupees", "available", "availability",
        "proceed", "place", "ready", "nearby", "near", "sure",
    })

    def __init__(self, db_path: str = "podx.db") -> None:
        self.db_path = db_path
        self._ensure_schema()

    def _connect(self):
        conn = sqlite3.connect(self.db_path)
        conn.row_factory = sqlite3.Row
        return conn

    @staticmethod
    def _now() -> str:
        return datetime.now(timezone.utc).isoformat()

    def _ensure_schema(self) -> None:
        with self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS seller_products (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    seller_user_id TEXT NOT NULL,
                    subject TEXT NOT NULL,
                    brand TEXT,
                    variant TEXT,
                    quantity REAL,
                    unit TEXT,
                    price REAL,
                    currency TEXT DEFAULT 'INR',
                    stock_status TEXT NOT NULL DEFAULT 'UNKNOWN',
                    delivery_available INTEGER NOT NULL DEFAULT 0,
                    pickup_available INTEGER NOT NULL DEFAULT 1,
                    image_media_id TEXT,
                    video_media_id TEXT,
                    features_json TEXT NOT NULL DEFAULT '[]',
                    active INTEGER NOT NULL DEFAULT 1,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_seller_products_seller ON seller_products(seller_user_id, active);
                CREATE INDEX IF NOT EXISTS idx_seller_products_subject ON seller_products(subject, active);
                CREATE TABLE IF NOT EXISTS product_faq (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    product_id INTEGER NOT NULL,
                    question_key TEXT NOT NULL,
                    answer TEXT NOT NULL,
                    source TEXT NOT NULL DEFAULT 'SELLER_CONFIRMED',
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL,
                    UNIQUE(product_id, question_key)
                );
                """
            )
            for column in self._ADDED_COLUMNS:
                try:
                    add_column(conn, f"ALTER TABLE seller_products ADD COLUMN {column} TEXT")
                except sqlite3.OperationalError:
                    pass  # column already exists from a previous startup

    # Structured listing attributes (one row per value) -- the index buyer
    # filters are computed from (never from free text).
    def _ensure_attributes(self, conn) -> None:
        conn.executescript(
            """
            CREATE TABLE IF NOT EXISTS listing_attributes (
                product_id INTEGER NOT NULL,
                attr_key TEXT NOT NULL,
                attr_value TEXT NOT NULL,
                PRIMARY KEY (product_id, attr_key, attr_value)
            );
            CREATE INDEX IF NOT EXISTS idx_listing_attributes_kv ON listing_attributes(attr_key, attr_value);
            """
        )

    def set_attributes(self, product_id: int, values: Dict[str, Any]) -> None:
        with self._connect() as conn:
            self._ensure_attributes(conn)
            conn.execute("DELETE FROM listing_attributes WHERE product_id=?", (int(product_id),))
            for key, raw in (values or {}).items():
                parts = raw if isinstance(raw, (list, tuple)) else [raw]
                for part in parts:
                    text = str(part or "").strip()
                    if text:
                        conn.execute("INSERT OR IGNORE INTO listing_attributes VALUES(?,?,?)",
                                     (int(product_id), str(key), text[:80]))

    def attributes_for(self, product_ids: List[int]) -> Dict[int, Dict[str, List[str]]]:
        ids = [int(i) for i in product_ids if str(i).isdigit()]
        if not ids:
            return {}
        out: Dict[int, Dict[str, List[str]]] = {}
        with self._connect() as conn:
            self._ensure_attributes(conn)
            marks = ",".join("?" * len(ids))
            for row in conn.execute(f"SELECT product_id, attr_key, attr_value FROM listing_attributes "
                                    f"WHERE product_id IN ({marks}) ORDER BY attr_key, attr_value", ids):
                out.setdefault(int(row[0]), {}).setdefault(row[1], []).append(row[2])
        return out

    def attribute_facets(self, category_tag: str, keys: List[str]) -> Dict[str, Dict[str, int]]:
        """Value -> number of ACTIVE listings, per attribute, for one category."""
        if not keys:
            return {}
        with self._connect() as conn:
            self._ensure_attributes(conn)
            marks = ",".join("?" * len(keys))
            rows = conn.execute(
                f"SELECT a.attr_key, a.attr_value, COUNT(DISTINCT a.product_id) FROM listing_attributes a "
                f"JOIN seller_products p ON p.id=a.product_id WHERE p.active=1 AND p.category_tag=? "
                f"AND a.attr_key IN ({marks}) GROUP BY a.attr_key, a.attr_value ORDER BY 3 DESC",
                (category_tag, *keys)).fetchall()
        out: Dict[str, Dict[str, int]] = {}
        for key, value, count in rows:
            out.setdefault(key, {})[value] = int(count)
        return out

    def price_range(self, category_tag: str) -> Dict[str, Any]:
        with self._connect() as conn:
            row = conn.execute("SELECT MIN(price), MAX(price), COUNT(*) FROM seller_products "
                               "WHERE active=1 AND category_tag=? AND price IS NOT NULL", (category_tag,)).fetchone()
        return {"min": row[0], "max": row[1], "count": int(row[2] or 0)}

    def upsert_product(self, seller_user_id: str, subject: str, **fields: Any) -> int:
        now = self._now()
        seller = str(seller_user_id)
        name = " ".join(str(subject or "").strip().split())
        if not name:
            raise ValueError("subject required")
        with self._connect() as conn:
            row = conn.execute(
                "SELECT id FROM seller_products WHERE seller_user_id=? AND lower(subject)=lower(?) AND active=1 ORDER BY id DESC LIMIT 1",
                (seller, name),
            ).fetchone()
            values = {
                "brand": fields.get("brand"), "variant": fields.get("variant"), "quantity": fields.get("quantity"),
                "unit": fields.get("unit"), "price": fields.get("price"), "currency": fields.get("currency") or "INR",
                "stock_status": str(fields.get("stock_status") or "UNKNOWN").upper(),
                "delivery_available": 1 if fields.get("delivery_available") else 0,
                "pickup_available": 0 if fields.get("pickup_available") is False else 1,
                "image_media_id": fields.get("image_media_id"), "video_media_id": fields.get("video_media_id"),
                "features_json": json.dumps(fields.get("features") or [], ensure_ascii=False),
                "seller_name": fields.get("seller_name"),
                "location_label": fields.get("location_label"),
                "contact_phone": fields.get("contact_phone"),
                "category_tag": fields.get("category_tag"),
                "service_area": fields.get("service_area"),
                "working_hours": fields.get("working_hours"),
                "precise_location": fields.get("precise_location"),
                "cancellation_policy": fields.get("cancellation_policy"),
                "payout_reference": fields.get("payout_reference"),
                "gstin": fields.get("gstin"),
                "pan": fields.get("pan"),
                "id_verification_status": (str(fields["id_verification_status"]).upper() if fields.get("id_verification_status") else None),
            }
            if row:
                product_id = int(row["id"])
                conn.execute(
                    """UPDATE seller_products SET brand=?,variant=?,quantity=?,unit=?,price=?,currency=?,stock_status=?,delivery_available=?,pickup_available=?,image_media_id=COALESCE(?,image_media_id),video_media_id=COALESCE(?,video_media_id),features_json=?,seller_name=COALESCE(?,seller_name),location_label=COALESCE(?,location_label),contact_phone=COALESCE(?,contact_phone),category_tag=COALESCE(?,category_tag),service_area=COALESCE(?,service_area),working_hours=COALESCE(?,working_hours),precise_location=COALESCE(?,precise_location),cancellation_policy=COALESCE(?,cancellation_policy),payout_reference=COALESCE(?,payout_reference),gstin=COALESCE(?,gstin),pan=COALESCE(?,pan),id_verification_status=COALESCE(?,id_verification_status),updated_at=? WHERE id=?""",
                    (*values.values(), now, product_id),
                )
                return product_id
            cur = conn.execute(
                """INSERT INTO seller_products(seller_user_id,subject,brand,variant,quantity,unit,price,currency,stock_status,delivery_available,pickup_available,image_media_id,video_media_id,features_json,seller_name,location_label,contact_phone,category_tag,service_area,working_hours,precise_location,cancellation_policy,payout_reference,gstin,pan,id_verification_status,active,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,1,?,?)""",
                (seller, name, *values.values(), now, now),
            )
            return int(cur.lastrowid)

    EDITABLE = ("price", "stock_status", "variant", "quantity", "unit", "location_label", "delivery_available")

    def update_for_seller(self, product_id: int, seller_user_id: str, fields: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        """The seller edits their OWN active listing (only the fields in
        EDITABLE). Returns the updated row, or None when it is not theirs."""
        clean = {k: v for k, v in fields.items() if k in self.EDITABLE}
        if "stock_status" in clean and clean["stock_status"] is not None:
            clean["stock_status"] = str(clean["stock_status"]).upper()
        if "delivery_available" in clean:
            clean["delivery_available"] = 1 if clean["delivery_available"] else 0
        with self._connect() as conn:
            row = conn.execute("SELECT id FROM seller_products WHERE id=? AND seller_user_id=? AND active=1",
                               (int(product_id), str(seller_user_id))).fetchone()
            if not row:
                return None
            if clean:
                sets = ",".join(f"{k}=?" for k in clean)
                conn.execute(f"UPDATE seller_products SET {sets},updated_at=? WHERE id=?",
                             (*clean.values(), self._now(), int(product_id)))
        return self.get(int(product_id))

    def get(self, product_id: int) -> Optional[Dict[str, Any]]:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM seller_products WHERE id=?", (int(product_id),)).fetchone()
        if not row:
            return None
        data = dict(row)
        data["features"] = json.loads(data.pop("features_json") or "[]")
        return data

    def active_brands(self, limit: int = 500) -> List[str]:
        """Brands real sellers list (learned vocabulary -- never a fixed list)."""
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT DISTINCT TRIM(brand) FROM seller_products WHERE active=1 AND brand IS NOT NULL "
                "AND TRIM(brand) != '' ORDER BY 1 LIMIT ?", (int(limit),)).fetchall()
        return [str(r[0]) for r in rows if r[0]]

    def deactivate_for_seller(self, product_id: int, seller_user_id: str) -> bool:
        """Take one of the seller's OWN listings down (never another's)."""
        with self._connect() as conn:
            cursor = conn.execute(
                "UPDATE seller_products SET active=0 WHERE id=? AND seller_user_id=? AND active=1",
                (int(product_id), str(seller_user_id)),
            )
            return cursor.rowcount > 0

    def list_active_for_seller(self, seller_user_id: str, limit: int = 100) -> List[Dict[str, Any]]:
        """All of one seller's own active listings, most recently updated first.

        Added 2026-09-15 (round 5) for the new self-service "my listings"
        endpoint -- lets a real seller see everything they've listed via the
        real seller_products table (as opposed to the old, disconnected
        mock seller dashboard). Deliberately simple, same style as
        search_active().
        """
        safe_limit = max(1, min(int(limit or 100), 200))
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM seller_products WHERE seller_user_id=? AND active=1 ORDER BY updated_at DESC LIMIT ?",
                (str(seller_user_id or "").strip(), safe_limit),
            ).fetchall()
        results = []
        for row in rows:
            data = dict(row)
            data["features"] = json.loads(data.pop("features_json") or "[]")
            results.append(data)
        return results

    @staticmethod
    def _listing_fingerprint(value: str) -> str:
        """Normalize punctuation/spacing so cosmetic rewrites cannot evade duplicate checks."""
        return "".join(ch for ch in str(value or "").casefold() if ch.isalnum())

    def find_near_duplicate_for_seller(
        self,
        seller_user_id: str,
        subject: str,
    ) -> Optional[Dict[str, Any]]:
        """Return an active near-duplicate whose subject differs only cosmetically.

        Exact case-insensitive subject matches are intentionally excluded:
        upsert_product uses those as the existing listing's update path.
        """
        seller = str(seller_user_id or "").strip()
        clean = " ".join(str(subject or "").strip().split())
        fingerprint = self._listing_fingerprint(clean)
        if not seller or not fingerprint:
            return None
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM seller_products WHERE seller_user_id=? AND active=1",
                (seller,),
            ).fetchall()
        for row in rows:
            existing = str(row["subject"] or "")
            if existing.casefold() == clean.casefold():
                continue
            if self._listing_fingerprint(existing) == fingerprint:
                data = dict(row)
                data["features"] = json.loads(data.pop("features_json") or "[]")
                return data
        return None

    def find_active(self, seller_user_id: str, subject: str) -> Optional[Dict[str, Any]]:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT * FROM seller_products WHERE seller_user_id=? AND lower(subject)=lower(?) AND active=1 ORDER BY id DESC LIMIT 1",
                (str(seller_user_id), str(subject).strip()),
            ).fetchone()
        if not row:
            return None
        data = dict(row)
        data["features"] = json.loads(data.pop("features_json") or "[]")
        return data

    def list_recent_active(self, limit: int = 20) -> List[Dict[str, Any]]:
        """Newest active listings, for the Explore discovery feed."""
        safe_limit = max(1, min(int(limit or 20), 50))
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT * FROM seller_products WHERE active=1 ORDER BY updated_at DESC, id DESC LIMIT ?",
                (safe_limit,),
            ).fetchall()
        return [dict(row) for row in rows]

    def search_active(self, query: str, limit: int = 10) -> List[Dict[str, Any]]:
        """Case-insensitive substring search across subject/brand/variant.

        Tries the complete query first, then falls back to significant tokens
        so descriptive follow-ups can still match a shorter listing without
        allowing conversational filler to produce false positives.

        Deliberately simple (no ranking beyond most-recently-updated first):
        this is a bootstrap real-data search over a handful of manually
        seeded rows, not the eventual full matching engine (Master
        Architecture Point 7), which will need real ranking/location/
        availability signals once there is a meaningful volume of real
        seller data.
        """
        clean = " ".join(str(query or "").strip().split())
        if not clean:
            return []
        safe_limit = max(1, min(int(limit or 10), 50))
        pattern = f"%{clean.lower()}%"
        with self._connect() as conn:
            rows = conn.execute(
                """SELECT * FROM seller_products
                   WHERE active=1 AND (
                       lower(subject) LIKE ? OR lower(COALESCE(brand,'')) LIKE ? OR lower(COALESCE(variant,'')) LIKE ? OR lower(COALESCE(category_tag,'')) LIKE ?
                   )
                   ORDER BY updated_at DESC LIMIT ?""",
                (pattern, pattern, pattern, pattern, safe_limit),
            ).fetchall()
            if not rows:
                tokens = [
                    token
                    for token in clean.lower().split()
                    if len(token) >= 3
                    and token not in self._SEARCH_STOPWORDS
                    and not token.isdigit()
                ]
                if tokens:
                    clause = " OR ".join(
                        "lower(subject) LIKE ? OR lower(COALESCE(brand,'')) LIKE ? OR lower(COALESCE(variant,'')) LIKE ? OR lower(COALESCE(category_tag,'')) LIKE ?"
                        for _ in tokens
                    )
                    params: List[Any] = []
                    for token in tokens:
                        token_pattern = f"%{token}%"
                        params.extend([token_pattern, token_pattern, token_pattern, token_pattern])
                    rows = conn.execute(
                        f"""SELECT * FROM seller_products
                            WHERE active=1 AND ({clause})
                            ORDER BY updated_at DESC LIMIT ?""",
                        (*params, safe_limit),
                    ).fetchall()
        results = []
        for row in rows:
            data = dict(row)
            data["features"] = json.loads(data.pop("features_json") or "[]")
            results.append(data)
        return results

    def save_faq(self, product_id: int, question_key: str, answer: str, source: str = "SELLER_CONFIRMED") -> None:
        now = self._now()
        key = " ".join(str(question_key or "").casefold().split())
        with self._connect() as conn:
            conn.execute(
                """INSERT INTO product_faq(product_id,question_key,answer,source,created_at,updated_at) VALUES(?,?,?,?,?,?) ON CONFLICT(product_id,question_key) DO UPDATE SET answer=excluded.answer,source=excluded.source,updated_at=excluded.updated_at""",
                (int(product_id), key, str(answer).strip(), str(source), now, now),
            )

    def get_faq(self, product_id: int, question_key: str) -> Optional[str]:
        key = " ".join(str(question_key or "").casefold().split())
        with self._connect() as conn:
            row = conn.execute("SELECT answer FROM product_faq WHERE product_id=? AND question_key=?", (int(product_id), key)).fetchone()
        return str(row["answer"]) if row else None