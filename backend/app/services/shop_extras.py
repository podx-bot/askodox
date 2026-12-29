"""Category extras on listings (owner 2026-12-11, marketplace wave 2), ONE engine for every shop:

* SIZE CHARTS (clothing, footwear, uniforms, any sized thing): the shop keeps a size table (size -> chest / waist /
  length / foot ...). A buyer with saved measurements gets "మీకు M సరిపోతుంది. ఇదేనా? అవును / కాదు". A return can say
  "fit కాలేదు" (``pos_returns`` reason ``fit``).
* COMPARE 2-3 items (mobiles, electronics, appliances -- any listing with details): one table of their details, the
  shop's own words, no outside data.
* OLD-PHONE EXCHANGE (any old item a shop takes back -- phone, TV, bike): the buyer sends photos + three answers
  (screen, body, battery, switches on); the app shows a ROUGH range from the shop's own price table; the shop gives
  the exchange price; the buyer says అవును / సరిచెయ్యి / కాదు (API yes / no / stop; no ఆపు word, 2026-12-20). A record only: the exchange happens at the counter, ASKODOX moves
  no money. One AI look at the photos only adds a note for the shop ("screen looks cracked") -- it never decides.
* WARRANTY REMINDER after a purchase: a done app order with a product whose "warranty" detail reads like "1 year",
  "6 months", "2 yr" -> a reminder in the buyer's own due reminders before it ends (``warranty_scan``, periodic).
"""
from __future__ import annotations

import json
import re
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services import catalogue_templates
from app.services.pos_store import IST, PosError
from app.services.service_orders import EXCHANGE_SCHEMA, ServiceOrders, _clean, _rupees, photo_bytes

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS pos_size_charts (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, name TEXT NOT NULL,"
    " unit TEXT NOT NULL DEFAULT 'in', measures TEXT NOT NULL, rows_json TEXT NOT NULL, product_ids TEXT NOT NULL"
    " DEFAULT '[]', updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_pos_size_charts_biz ON pos_size_charts(business_id)",
    "CREATE TABLE IF NOT EXISTS pos_exchange_prices (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, model TEXT NOT NULL,"
    " base_paise INTEGER NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_pos_exchange_prices_biz ON pos_exchange_prices(business_id)",
    "CREATE TABLE IF NOT EXISTS pos_exchange_cuts (business_id TEXT PRIMARY KEY, cuts TEXT NOT NULL,"
    " updated_at TEXT NOT NULL)",
    EXCHANGE_SCHEMA,
    "CREATE INDEX IF NOT EXISTS idx_pos_exchange_requests_biz ON pos_exchange_requests(business_id, status)",
    "CREATE INDEX IF NOT EXISTS idx_pos_exchange_requests_user ON pos_exchange_requests(user_id)",
    "CREATE TABLE IF NOT EXISTS pos_warranty_sent (order_id TEXT NOT NULL, product_id TEXT NOT NULL,"
    " PRIMARY KEY (order_id, product_id))",
]
MAX_CHARTS = 20
MAX_CHART_ROWS = 20
MAX_MEASURES = 8
MAX_PRICES = 300
OFFER_DAYS = 3
MAX_OPEN_EXCHANGES = 3
# What the buyer answers about the old item, and the shop's default cut (% of its table price) for each answer.
QUESTIONS: Dict[str, Tuple[Tuple[str, str, str], ...]] = {
    "switches_on": (("yes", "Switches on", "ఆన్ అవుతుంది"), ("no", "Does not switch on", "ఆన్ అవ్వదు")),
    "screen": (("good", "Screen fine", "స్క్రీన్ బాగుంది"), ("scratches", "Scratches", "గీతలు ఉన్నాయి"),
               ("cracked", "Cracked", "పగిలింది")),
    "body": (("good", "Body fine", "బాడీ బాగుంది"), ("dents", "Dents / marks", "సొట్టలు / మచ్చలు"),
             ("broken", "Broken part", "విరిగింది")),
    "battery": (("good", "Battery fine", "బ్యాటరీ బాగుంది"), ("weak", "Drains fast", "త్వరగా అయిపోతుంది"),
                ("dead", "Does not hold charge", "ఛార్జ్ నిలవదు")),
}
DEFAULT_CUTS: Dict[str, Dict[str, int]] = {
    "switches_on": {"yes": 0, "no": 60}, "screen": {"good": 0, "scratches": 10, "cracked": 35},
    "body": {"good": 0, "dents": 10, "broken": 25}, "battery": {"good": 0, "weak": 10, "dead": 20},
}
LOOK_PROMPT = (
    "These photos show an old {model} a customer wants to exchange at a shop. Look ONLY at the photos. Is the screen "
    "good, scratched or cracked? Is the body good, dented or broken? Say unclear when the photos do not show it. "
    "Never accuse anyone. Answer ONLY JSON: "
    '{{"screen":"good|scratches|cracked|unclear","body":"good|dents|broken|unclear"}}')
_WARRANTY = re.compile(r"(\d{1,2})\s*(years?|yrs?|y|months?|mon|mths?|m|సంవత్సర\S*|నెల\S*)\b", re.I)


def _id(prefix: str) -> str:
    return f"{prefix}_{uuid.uuid4().hex[:20]}"


def warranty_days(text: str) -> int:
    """'1 year' -> 365, '6 months' -> 180, '2 yr' -> 730; 0 when it does not read as a warranty length."""
    match = _WARRANTY.search(str(text or ""))
    if not match:
        return 0
    n, unit = int(match.group(1)), match.group(2).casefold()
    days = n * 365 if unit.startswith(("y", "సంవత్సర")) else n * 30
    return days if 0 < days <= 5 * 365 else 0


def _norm(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", " ", str(text or "").casefold()).strip()


class ShopExtras:
    def __init__(self, store: Any, *, notify: Optional[Callable[[str, str, str, str, str], Any]] = None,
                 clock: Optional[Callable[[], datetime]] = None, image_service: Any = None) -> None:
        self.store = store
        self.notify = notify or (lambda user, title, body, route, key: None)
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        self.image_service = image_service
        self.service = ServiceOrders(store, notify=self.notify, clock=self.clock, image_service=image_service)
        with store._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)

    def _now(self) -> str:
        return self.clock().isoformat()

    # ================================================================ size charts
    @staticmethod
    def _chart_view(row: sqlite3.Row) -> Dict[str, Any]:
        return {"id": row["id"], "name": row["name"], "unit": row["unit"], "measures": json.loads(row["measures"]),
                "rows": json.loads(row["rows_json"]), "product_ids": json.loads(row["product_ids"]),
                "updated_at": row["updated_at"]}

    def charts(self, business_id: str, user: str) -> List[Dict[str, Any]]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            return [self._chart_view(r) for r in conn.execute(
                "SELECT * FROM pos_size_charts WHERE business_id = ? ORDER BY name", (business_id,))]

    def save_chart(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        name = _clean(data.get("name"), 40)
        if not name:
            raise PosError(400, "name", "Name the chart (for example: Men's shirts, Ladies footwear).")
        unit = str(data.get("unit") or "in")
        if unit not in ("in", "cm"):
            raise PosError(400, "unit", "unit must be in or cm.")
        measures = [m for m in (_clean(x, 20).casefold() for x in list(data.get("measures") or [])[:MAX_MEASURES]) if m]
        if not measures or len(set(measures)) != len(measures):
            raise PosError(400, "measures", "Give the measures once each (for example chest, length).")
        rows: List[Dict[str, Any]] = []
        sizes = set()
        for raw in list(data.get("rows") or [])[:MAX_CHART_ROWS]:
            size = _clean((raw or {}).get("size"), 10)
            if not size or size.casefold() in sizes:
                continue
            values: Dict[str, float] = {}
            for m in measures:
                try:
                    v = round(float((raw.get("values") or {}).get(m)), 1)
                except (TypeError, ValueError):
                    continue
                if 0 < v <= 400:
                    values[m] = v
            if values:
                sizes.add(size.casefold())
                rows.append({"size": size, "values": values})
        if not rows:
            raise PosError(400, "rows", "Give at least one size with its numbers.")
        now = self._now()
        cid = str(data.get("id") or "")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "products")
            known = {r["id"] for r in conn.execute("SELECT id FROM pos_products WHERE business_id = ?", (business_id,))}
            product_ids = [p for p in (str(x) for x in list(data.get("product_ids") or [])[:200]) if p in known]
            if cid:
                if conn.execute("SELECT 1 FROM pos_size_charts WHERE id = ? AND business_id = ?",
                                (cid, business_id)).fetchone() is None:
                    raise PosError(404, "chart", "Size chart not found.")
                conn.execute("UPDATE pos_size_charts SET name = ?, unit = ?, measures = ?, rows_json = ?, product_ids = ?,"
                             " updated_at = ? WHERE id = ?", (name, unit, json.dumps(measures), json.dumps(rows),
                                                              json.dumps(product_ids), now, cid))
            else:
                if conn.execute("SELECT COUNT(*) AS n FROM pos_size_charts WHERE business_id = ?",
                                (business_id,)).fetchone()["n"] >= MAX_CHARTS:
                    raise PosError(409, "too_many", f"At most {MAX_CHARTS} size charts.")
                cid = _id("sz")
                conn.execute("INSERT INTO pos_size_charts (id, business_id, name, unit, measures, rows_json, product_ids,"
                             " updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                             (cid, business_id, name, unit, json.dumps(measures), json.dumps(rows),
                              json.dumps(product_ids), now))
            row = conn.execute("SELECT * FROM pos_size_charts WHERE id = ?", (cid,)).fetchone()
        return {**self._chart_view(row), "reply": f"'{name}' సైజు చార్ట్ ఉంచాను."}

    def delete_chart(self, business_id: str, user: str, chart_id: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "products")
            gone = conn.execute("DELETE FROM pos_size_charts WHERE id = ? AND business_id = ?",
                                (chart_id, business_id)).rowcount
        if not gone:
            raise PosError(404, "chart", "Size chart not found.")
        return {"id": chart_id, "deleted": True}

    @staticmethod
    def suggest(chart: Dict[str, Any], values: Dict[str, float], unit: str) -> Optional[str]:
        """The smallest size whose every shared measure is at least the buyer's (cm / in converted); None when
        nothing is shared or nothing is big enough."""
        factor = 1.0 if unit == chart["unit"] else (2.54 if unit == "in" else 1 / 2.54)
        mine = {_norm(k): float(v) * factor for k, v in values.items()}
        shared = [m for m in chart["measures"] if _norm(m) in mine]
        if not shared:
            return None
        for row in chart["rows"]:  # the shop lists sizes small -> big
            if all(row["values"].get(m, 0) + 0.25 >= mine[_norm(m)] for m in shared if m in row["values"]):
                if any(m in row["values"] for m in shared):
                    return row["size"]
        return None

    def chart_for_buyer(self, business_id: str, product_id: str, user: str = "",
                        measurement_id: str = "") -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._business_row(conn, business_id)
            if conn.execute("SELECT 1 FROM pos_products WHERE id = ? AND business_id = ? AND active = 1",
                            (product_id, business_id)).fetchone() is None:
                raise PosError(404, "product", "Item not found.")
            charts = [self._chart_view(r) for r in conn.execute(
                "SELECT * FROM pos_size_charts WHERE business_id = ? ORDER BY updated_at DESC", (business_id,))]
        chart = next((c for c in charts if product_id in c["product_ids"]), None)
        chart = chart or next((c for c in charts if not c["product_ids"]), None)
        if chart is None:
            return {"chart": None}
        chart = {k: v for k, v in chart.items() if k != "product_ids"}
        out: Dict[str, Any] = {"chart": chart}
        if user:
            sets = self.service.measurements(user)
            pick = next((s for s in sets if s["id"] == measurement_id), sets[0] if sets else None)
            if pick:
                size = self.suggest(chart, pick["values"], pick["unit"])
                out["measurement"] = {"id": pick["id"], "label": pick["label"]}
                out["size"] = size
                out["reply"] = (f"'{pick['label']}' కొలతలతో మీకు {size} సరిపోతుంది. ఇదేనా? అవును / కాదు" if size
                                else "మీ కొలతలకు ఈ చార్ట్‌లో సైజు దొరకలేదు. షాపుని అడగండి.")
        return out

    # ================================================================ compare
    def compare(self, business_id: str, product_ids: List[str]) -> Dict[str, Any]:
        ids = list(dict.fromkeys(str(p) for p in product_ids if p))[:3]
        if len(ids) < 2:
            raise PosError(400, "products", "Pick 2 or 3 items to compare.")
        with self.store._connect() as conn:
            business = self.store._business_row(conn, business_id)
            marks = ",".join("?" for _ in ids)
            rows = {r["id"]: r for r in conn.execute(
                f"SELECT * FROM pos_products WHERE business_id = ? AND active = 1 AND id IN ({marks})", (business_id, *ids))}
        if len(rows) != len(ids):
            raise PosError(404, "product", "One of those items is not here any more.")
        from app.services.pos_catalogue import PosCatalogue

        key = PosCatalogue(self.store)._template_key(business)
        specs = {a["key"]: a for a in (catalogue_templates.attributes(key) if key else [])}
        labels = {k: a["label"] for k, a in specs.items()}
        items, keys = [], []
        for pid in ids:
            row = rows[pid]
            try:
                attrs = json.loads(row["attributes"] or "{}") if "attributes" in row.keys() else {}
            except ValueError:
                attrs = {}
            attrs = {k: v for k, v in attrs.items() if v not in (None, "", [])}
            for k in attrs:
                if k not in keys:
                    keys.append(k)
            items.append({"id": pid, "name": row["name"], "price_paise": row["price_paise"], "details": attrs})
        lines = []
        for k in keys:
            values = [i["details"].get(k) for i in items]
            label = labels.get(k) or {"en": k.replace("_", " ").title(), "te": k.replace("_", " "), "hi": k}
            spec = specs.get(k) or {}
            lines.append({"key": k, "options": spec.get("options") or [], "option_words": spec.get("option_words") or {}, "label": label, "values": [", ".join(v) if isinstance(v, list) else v for v in values],
                          "same": len({json.dumps(v) for v in values}) == 1})
        cheapest = min(items, key=lambda i: i["price_paise"])
        return {"items": [{k: v for k, v in i.items() if k != "details"} for i in items], "lines": lines,
                "reply": f"{len(items)} వస్తువులు పక్కపక్కన. తక్కువ ధర: {cheapest['name']} ({_rupees(cheapest['price_paise'])})."}

    # ================================================================ old-item exchange
    def _cuts(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, Dict[str, int]]:
        row = conn.execute("SELECT cuts FROM pos_exchange_cuts WHERE business_id = ?", (business_id,)).fetchone()
        cuts = {k: dict(v) for k, v in DEFAULT_CUTS.items()}
        if row:
            for q, answers in json.loads(row["cuts"]).items():
                for a, pct in answers.items():
                    if q in cuts and a in cuts[q]:
                        cuts[q][a] = int(pct)
        return cuts

    def exchange_table(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "products")
            prices = [{"id": r["id"], "model": r["model"], "base_paise": r["base_paise"]} for r in conn.execute(
                "SELECT * FROM pos_exchange_prices WHERE business_id = ? ORDER BY model", (business_id,))]
            return {"prices": prices, "cuts": self._cuts(conn, business_id), "questions": self.questions()}

    @staticmethod
    def questions() -> Dict[str, List[Dict[str, str]]]:
        return {q: [{"key": a, "en": en, "te": te} for a, en, te in opts] for q, opts in QUESTIONS.items()}

    def save_exchange_price(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        model = _clean(data.get("model"), 60)
        try:
            base = int(data.get("base_paise") or 0)
        except (TypeError, ValueError):
            base = 0
        if not model or not 0 < base <= 50_00_000_00:
            raise PosError(400, "price", "Give the model and what you pay for a good one.")
        now = self._now()
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "products")
            same = conn.execute("SELECT id FROM pos_exchange_prices WHERE business_id = ? AND lower(model) = ?",
                                (business_id, model.casefold())).fetchone()
            if same:
                pid = same["id"]
                conn.execute("UPDATE pos_exchange_prices SET model = ?, base_paise = ?, updated_at = ? WHERE id = ?",
                             (model, base, now, pid))
            else:
                if conn.execute("SELECT COUNT(*) AS n FROM pos_exchange_prices WHERE business_id = ?",
                                (business_id,)).fetchone()["n"] >= MAX_PRICES:
                    raise PosError(409, "too_many", f"At most {MAX_PRICES} models.")
                pid = _id("xp")
                conn.execute("INSERT INTO pos_exchange_prices (id, business_id, model, base_paise, updated_at) VALUES"
                             " (?, ?, ?, ?, ?)", (pid, business_id, model, base, now))
        return {"id": pid, "model": model, "base_paise": base, "reply": f"{model}: మంచిదానికి {_rupees(base)} అని ఉంచాను."}

    def delete_exchange_price(self, business_id: str, user: str, price_id: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "products")
            gone = conn.execute("DELETE FROM pos_exchange_prices WHERE id = ? AND business_id = ?",
                                (price_id, business_id)).rowcount
        if not gone:
            raise PosError(404, "price", "Model not found.")
        return {"id": price_id, "deleted": True}

    def save_cuts(self, business_id: str, user: str, cuts: Dict[str, Any]) -> Dict[str, Any]:
        clean: Dict[str, Dict[str, int]] = {}
        for q, answers in (cuts or {}).items():
            if q not in DEFAULT_CUTS or not isinstance(answers, dict):
                continue
            for a, pct in answers.items():
                try:
                    value = int(pct)
                except (TypeError, ValueError):
                    continue
                if a in DEFAULT_CUTS[q] and 0 <= value <= 100:
                    clean.setdefault(q, {})[a] = value
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "products")
            conn.execute("INSERT INTO pos_exchange_cuts (business_id, cuts, updated_at) VALUES (?, ?, ?) ON CONFLICT"
                         "(business_id) DO UPDATE SET cuts = excluded.cuts, updated_at = excluded.updated_at",
                         (business_id, json.dumps(clean), self._now()))
            return {"cuts": self._cuts(conn, business_id)}

    def _range(self, conn: sqlite3.Connection, business_id: str, model: str,
               answers: Dict[str, str]) -> Tuple[int, int]:
        want = _norm(model)
        best = None
        for r in conn.execute("SELECT model, base_paise FROM pos_exchange_prices WHERE business_id = ?", (business_id,)):
            name = _norm(r["model"])
            if name and (name == want or name in want or (want and want in name)):
                if best is None or len(name) > len(_norm(best["model"])):
                    best = r
        if best is None:
            return 0, 0
        cuts = self._cuts(conn, business_id)
        cut = min(100, sum(cuts[q].get(answers.get(q, ""), 0) for q in cuts))
        high = best["base_paise"] * (100 - cut) // 100
        high -= high % 100  # whole rupees
        low = high * 85 // 100
        low -= low % 100
        return low, high

    def _look(self, model: str, photos: List[Tuple[bytes, str]], answers: Dict[str, str]) -> str:
        """One AI look; returns a short note for the SHOP only when the photo disagrees with the answer."""
        if self.image_service is None or not photos:
            return ""
        prompt = LOOK_PROMPT.format(model=model[:60])
        raw: Any = None
        try:
            if getattr(self.image_service, "anthropic_api_key", "") and hasattr(self.image_service, "_analyze_claude_many"):
                raw = self.image_service._analyze_claude_many(prompt, photos)
            elif hasattr(self.image_service, "analyze_with_prompt"):
                raw, _ = self.image_service.analyze_with_prompt(photos, prompt, fast=True)
        except Exception:
            raw = None
        if not isinstance(raw, dict):
            return ""
        notes = []
        words = {"scratches": "గీతలు", "cracked": "పగులు", "dents": "సొట్టలు", "broken": "విరిగినట్లు"}
        for q in ("screen", "body"):
            seen = str(raw.get(q) or "")
            if seen in words and seen != answers.get(q):
                notes.append(f"ఫోటోలో {('స్క్రీన్' if q == 'screen' else 'బాడీ')} {words[seen]} కనిపిస్తున్నాయి")
        return "; ".join(notes)[:160]

    def _exchange_view(self, conn: sqlite3.Connection, row: sqlite3.Row, *, for_shop: bool) -> Dict[str, Any]:
        out = {"id": row["id"], "business_id": row["business_id"], "model": row["model"],
               "answers": json.loads(row["answers"]), "low_paise": row["low_paise"], "high_paise": row["high_paise"],
               "offer_paise": row["offer_paise"], "offer_note": row["offer_note"], "offer_until": row["offer_until"],
               "status": row["status"], "created_at": row["created_at"],
               "photos": ServiceOrders.photo_list(conn, "exchange", row["id"])}
        if for_shop:
            out["look_note"] = row["look_note"]
        else:
            out["shop"] = self.store._business_row(conn, row["business_id"])["name"]
        return out

    def exchange_ask(self, user: str, business_id: str, data: Dict[str, Any]) -> Dict[str, Any]:
        model = _clean(data.get("model"), 60)
        if not model:
            raise PosError(400, "model", "Which phone / item is it? (Redmi Note 9, 32 inch LG TV ...)")
        answers: Dict[str, str] = {}
        for q, opts in QUESTIONS.items():
            a = str((data.get("answers") or {}).get(q) or "")
            if a not in {o[0] for o in opts}:
                raise PosError(400, "answers", f"Answer about the {q.replace('_', ' ')}.")
            answers[q] = a
        photos = [photo_bytes(p) for p in list(data.get("photos") or [])[:4]]
        if not photos:
            raise PosError(400, "photos", "Send at least one photo of the old item.")
        txn = _clean(data.get("client_txn_id"), 64)
        look = self._look(model, photos, answers)
        now = self._now()
        with self.store._tx() as conn:
            shop = self.store._business_row(conn, business_id)
            if txn:
                again = conn.execute("SELECT * FROM pos_exchange_requests WHERE business_id = ? AND user_id = ? AND"
                                     " client_txn_id = ?", (business_id, user, txn)).fetchone()
                if again is not None:
                    return self._exchange_view(conn, again, for_shop=False)
            if conn.execute("SELECT COUNT(*) AS n FROM pos_exchange_requests WHERE business_id = ? AND user_id = ? AND"
                            " status IN ('asked', 'offered')", (business_id, user)).fetchone()["n"] >= MAX_OPEN_EXCHANGES:
                raise PosError(409, "too_many", "You already asked this shop; wait for its price.")
            low, high = self._range(conn, business_id, model, answers)
            rid = _id("xr")
            conn.execute("INSERT INTO pos_exchange_requests (id, business_id, user_id, model, answers, low_paise,"
                         " high_paise, look_note, status, client_txn_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?,"
                         " ?, ?, ?, 'asked', ?, ?, ?)", (rid, business_id, user, model, json.dumps(answers), low, high,
                                                         look, txn, now, now))
            for data_bytes, mime in photos:
                self.service._save_photo(conn, "exchange", rid, business_id, "phone", data_bytes, mime, user)
            out = self._exchange_view(conn, conn.execute("SELECT * FROM pos_exchange_requests WHERE id = ?",
                                                         (rid,)).fetchone(), for_shop=False)
            owner = shop["owner_user_id"]
        self.notify(owner, "పాత వస్తువు మార్పిడి / Exchange ask", model, f"/biz/{business_id}/exchange", f"xr-ask:{rid}")
        out["reply"] = ((f"షాపు పట్టిక ప్రకారం సుమారు {_rupees(low)} – {_rupees(high)}. అసలు ధర షాపు చెబుతుంది."
                         if high else "షాపు ధర చెప్పగానే మీకు చెబుతాను."))
        return out

    def exchange_for_shop(self, business_id: str, user: str) -> List[Dict[str, Any]]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "products")
            rows = conn.execute("SELECT * FROM pos_exchange_requests WHERE business_id = ? ORDER BY CASE status WHEN"
                                " 'asked' THEN 0 WHEN 'offered' THEN 1 ELSE 2 END, created_at DESC LIMIT 100",
                                (business_id,)).fetchall()
            return [self._exchange_view(conn, r, for_shop=True) for r in rows]

    def exchange_offer(self, business_id: str, user: str, rid: str, data: Dict[str, Any]) -> Dict[str, Any]:
        try:
            offer = int(data.get("offer_paise") or 0)
        except (TypeError, ValueError):
            offer = 0
        if not 0 < offer <= 50_00_000_00:
            raise PosError(400, "offer_paise", "Give your exchange price.")
        now = self.clock()
        until = (now.astimezone(IST).date() + timedelta(days=OFFER_DAYS)).isoformat()
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "products")
            row = conn.execute("SELECT * FROM pos_exchange_requests WHERE id = ? AND business_id = ?",
                               (rid, business_id)).fetchone()
            if row is None:
                raise PosError(404, "exchange", "Exchange ask not found.")
            if row["status"] not in ("asked", "offered"):
                raise PosError(409, "status", "The customer already answered.")
            conn.execute("UPDATE pos_exchange_requests SET status = 'offered', offer_paise = ?, offer_note = ?,"
                         " offer_until = ?, updated_at = ? WHERE id = ?",
                         (offer, _clean(data.get("note"), 120), until, now.isoformat(), rid))
            shop = self.store._business_row(conn, business_id)["name"]
            out = self._exchange_view(conn, conn.execute("SELECT * FROM pos_exchange_requests WHERE id = ?",
                                                         (rid,)).fetchone(), for_shop=True)
        words = f"{shop}: మీ {row['model']} కి {_rupees(offer)} ఇస్తాం ({until} వరకు). సరేనా? అవును / సరిచెయ్యి / కాదు"
        self.notify(row["user_id"], f"{shop}: మార్పిడి ధర / Exchange price", words, "/me/exchange", f"xr-offer:{rid}")
        out["reply"] = "ధర పంపాను."
        return out

    def exchange_mine(self, user: str) -> List[Dict[str, Any]]:
        with self.store._connect() as conn:
            rows = conn.execute("SELECT * FROM pos_exchange_requests WHERE user_id = ? ORDER BY created_at DESC LIMIT 50",
                                (user,)).fetchall()
            out = []
            for r in rows:
                view = self._exchange_view(conn, r, for_shop=False)
                if r["status"] == "offered":
                    view["reply"] = (f"{view['shop']}: {_rupees(r['offer_paise'])} ఇస్తాం ({r['offer_until']} వరకు)."
                                     " సరేనా? అవును / సరిచెయ్యి / కాదు")
                out.append(view)
            return out

    def exchange_answer(self, user: str, rid: str, answer: str) -> Dict[str, Any]:
        if answer not in ("yes", "no", "stop", "cancel"):
            raise PosError(400, "answer", "answer must be yes, no, stop or cancel.")
        now = self.clock()
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_exchange_requests WHERE id = ? AND user_id = ?", (rid, user)).fetchone()
            if row is None:
                raise PosError(404, "exchange", "Exchange ask not found.")
            if answer == "stop":
                out = self._exchange_view(conn, row, for_shop=False)
                out["reply"] = "సరే, ఇప్పటికి ఏమీ మార్చలేదు. తర్వాత చెప్పండి."
                return out
            if answer == "cancel":
                if row["status"] not in ("asked", "offered"):
                    raise PosError(409, "status", "This exchange is already closed.")
                status = "cancelled"
            else:
                if row["status"] != "offered":
                    raise PosError(409, "status", "The shop has not given a price yet.")
                if answer == "yes" and row["offer_until"] and now.astimezone(IST).date().isoformat() > row["offer_until"]:
                    raise PosError(409, "expired", "This price has ended. Ask the shop again.")
                status = "accepted" if answer == "yes" else "declined"
            conn.execute("UPDATE pos_exchange_requests SET status = ?, updated_at = ? WHERE id = ?",
                         (status, now.isoformat(), rid))
            out = self._exchange_view(conn, conn.execute("SELECT * FROM pos_exchange_requests WHERE id = ?",
                                                         (rid,)).fetchone(), for_shop=False)
            owner = self.store._business_row(conn, row["business_id"])["owner_user_id"]
        if status == "accepted":
            out["reply"] = (f"సరే. {row['model']} షాపుకి తీసుకెళ్ళండి; {_rupees(row['offer_paise'])} కొత్త కొనుగోలులో"
                            " తగ్గిస్తారు.")
        else:
            out["reply"] = "సరే, మార్పిడి వద్దని చెప్పాను." if status == "declined" else "సరే, ఆపేశాను."
        if status != "cancelled":
            self.notify(owner, "మార్పిడి జవాబు / Exchange answer",
                        f"{row['model']}: {'అవును' if status == 'accepted' else 'కాదు'}",
                        f"/biz/{row['business_id']}/exchange", f"xr-answer:{rid}")
        return out

    # ================================================================ warranty after purchase
    def warranty_scan(self, days_back: int = 30) -> int:
        """Done app orders (last ``days_back`` days) with a product whose 'warranty' detail reads as a length ->
        one reminder in the buyer's due reminders, a week and a day before it ends. Once per order line."""
        from app.services.due_reminders import DueReminders

        since = (self.clock() - timedelta(days=days_back)).isoformat()
        added = 0
        with self.store._connect() as conn:
            if conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'pos_desk_orders'").fetchone() is None:
                return 0
            orders = conn.execute("SELECT o.id, o.business_id, o.customer_user, o.items_json, o.updated_at, b.name AS shop"
                                  " FROM pos_desk_orders o JOIN pos_businesses b ON b.id = o.business_id WHERE o.stage IN"
                                  " ('done', 'delivered') AND o.customer_user != '' AND o.updated_at >= ?",
                                  (since,)).fetchall()
        for order in orders:
            try:
                lines = json.loads(order["items_json"] or "[]")
            except ValueError:
                continue
            for line in lines[:50]:
                pid = str((line or {}).get("product_id") or "")
                if not pid:
                    continue
                with self.store._tx() as conn:
                    if conn.execute("SELECT 1 FROM pos_warranty_sent WHERE order_id = ? AND product_id = ?",
                                    (order["id"], pid)).fetchone():
                        continue
                    product = conn.execute("SELECT name, attributes FROM pos_products WHERE id = ?", (pid,)).fetchone()
                    conn.execute("INSERT INTO pos_warranty_sent (order_id, product_id) VALUES (?, ?)", (order["id"], pid))
                if product is None:
                    continue
                try:
                    attrs = json.loads(product["attributes"] or "{}")
                except ValueError:
                    attrs = {}
                days = warranty_days(attrs.get("warranty") if isinstance(attrs, dict) else "")
                if not days:
                    continue
                start = datetime.fromisoformat(order["updated_at"]).astimezone(IST).date()
                try:
                    DueReminders(self.store.db_path, clock=self.clock).save(order["customer_user"], {
                        "kind": "other", "title": f"{order['shop']} {product['name']} వారంటీ"[:60],
                        "due_on": (start + timedelta(days=days)).isoformat(), "marks": [7, 1]})
                    added += 1
                except Exception:
                    continue
        return added

    def delete_user(self, user: str) -> None:
        self.service.delete_user(user)
        with self.store._tx() as conn:
            conn.execute("DELETE FROM pos_exchange_requests WHERE user_id = ?", (user,))
