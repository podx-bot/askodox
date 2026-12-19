"""ASKODOX's ONDC buyer app (design docs/designs/ondc-buyer/, section 8 binding).

The network is ASYNC: we POST search / select / init / confirm / status / cancel and get only an ACK back; the answer
comes later as a signed POST to our ``/ondc/on_<action>``. Every outgoing request is written BEFORE it is sent, every
callback is verified on its exact bytes and checked against our own transaction / message / seller before it is kept,
and the app routes wait for the answer by polling the callback table (``WAIT_SLOTS`` at once).

Money: v1 is pay on delivery only (ON-FULFILLMENT, collected by the seller); ASKODOX never holds money. The user's
one yes (``confirm``) covers the price they saw AND their name / phone / address going to that one shop: the address
leaves only after the yes (init), and confirm is sent only when the seller's init total equals the total shown.
"""
from __future__ import annotations

import hashlib
import json
import sqlite3
import threading
import time
import uuid
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services.ondc import catalog as cat
from app.services.ondc import crypto
from app.services.ondc import domains as doms
from app.services.ondc.config import COUNTRY, CORE_VERSION, MOCK_SUBSCRIBER, OndcConfig, config

WAIT_SLOTS = 16
POLL_SECONDS = 0.15
QUIET_SECONDS = 0.7
SELECT_WAIT, INIT_WAIT, CONFIRM_WAIT, STATUS_WAIT, CANCEL_WAIT = 8.0, 8.0, 10.0, 5.0, 8.0
QUOTE_TTL_SECONDS = 15 * 60
CONFIRM_TTL_SECONDS = 30
CHECKING_GRACE_SECONDS = 120
ITEMS_KEEP_SECONDS = 2 * 3600
ORDER_BODIES_KEEP_DAYS = 180
FINDER_FEE_PERCENT = "3"
CALLBACK_ACTIONS = ("on_search", "on_select", "on_init", "on_confirm", "on_status", "on_cancel", "on_update",
                    "on_track")
UNSOLICITED = ("on_status", "on_cancel", "on_update", "on_track")
PLACED = ("checking", "created", "accepted", "in_progress", "completed", "cancelled", "cancel_asked", "not_placed")
OPEN = ("checking", "created", "accepted", "in_progress", "cancel_asked")
ONDC_STATE = {"created": "created", "accepted": "accepted", "in-progress": "in_progress", "completed": "completed",
              "cancelled": "cancelled"}
# Buyer cancel reasons (ONDC retail cancellation codes; 999 = the buyer app never got the seller's confirmation).
CANCEL_REASONS = {"006": "ఆర్డర్ చెప్పిన సమయానికి రాలేదు", "010": "అడ్రస్ / వివరాలు మార్చాలి",
                  "003": "వేరే చోట తక్కువ ధరకు ఉంది", "999": "షాప్ ఆర్డర్ నిర్ధారించలేదు"}
SCHEMA = (
    "CREATE TABLE IF NOT EXISTS ondc_txns (txn_id TEXT PRIMARY KEY, user_id TEXT NOT NULL, mode TEXT NOT NULL,"
    " kind TEXT NOT NULL, domain TEXT NOT NULL DEFAULT '', gps TEXT NOT NULL DEFAULT '', area_code TEXT NOT NULL"
    " DEFAULT '', subject TEXT NOT NULL DEFAULT '', created_at REAL NOT NULL)",
    "CREATE TABLE IF NOT EXISTS ondc_messages (message_id TEXT PRIMARY KEY, txn_id TEXT NOT NULL, action TEXT NOT"
    " NULL, bpp_id TEXT NOT NULL DEFAULT '', sent_at REAL NOT NULL, ack TEXT NOT NULL DEFAULT '')",
    "CREATE TABLE IF NOT EXISTS ondc_callbacks (id INTEGER PRIMARY KEY AUTOINCREMENT, message_id TEXT NOT NULL,"
    " txn_id TEXT NOT NULL, action TEXT NOT NULL, bpp_id TEXT NOT NULL, at REAL NOT NULL, body TEXT NOT NULL"
    " DEFAULT '', items INTEGER NOT NULL DEFAULT 0, error TEXT NOT NULL DEFAULT '')",
    "CREATE INDEX IF NOT EXISTS ondc_callbacks_msg ON ondc_callbacks (message_id, action)",
    "CREATE TABLE IF NOT EXISTS ondc_items (txn_id TEXT NOT NULL, bpp_id TEXT NOT NULL, provider_id TEXT NOT NULL,"
    " item_id TEXT NOT NULL, location_id TEXT NOT NULL, data TEXT NOT NULL, at REAL NOT NULL,"
    " PRIMARY KEY (txn_id, bpp_id, provider_id, item_id))",
    "CREATE TABLE IF NOT EXISTS ondc_orders (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, mode TEXT NOT NULL,"
    " txn_id TEXT NOT NULL UNIQUE, search_txn TEXT NOT NULL, bpp_id TEXT NOT NULL, bpp_uri TEXT NOT NULL,"
    " domain TEXT NOT NULL, provider_id TEXT NOT NULL, provider_name TEXT NOT NULL DEFAULT '', location_id TEXT NOT"
    " NULL, lines TEXT NOT NULL, quote TEXT NOT NULL DEFAULT '{}', quote_hash TEXT NOT NULL DEFAULT '',"
    " total_paise INTEGER NOT NULL DEFAULT 0, quoted_at REAL NOT NULL DEFAULT 0, state TEXT NOT NULL,"
    " seller_state TEXT NOT NULL DEFAULT '', address TEXT NOT NULL DEFAULT '', client_txn_id TEXT NOT NULL"
    " DEFAULT '', confirm_sent_at REAL NOT NULL DEFAULT 0, seller_updated TEXT NOT NULL DEFAULT '',"
    " note TEXT NOT NULL DEFAULT '', created_at REAL NOT NULL, updated_at REAL NOT NULL)",
    "CREATE INDEX IF NOT EXISTS ondc_orders_user ON ondc_orders (user_id, created_at)",
    "CREATE TABLE IF NOT EXISTS ondc_keys (ukid TEXT PRIMARY KEY, signing_public TEXT NOT NULL, signing_private"
    " TEXT NOT NULL, encryption_public TEXT NOT NULL, encryption_private TEXT NOT NULL, created_at REAL NOT NULL,"
    " active INTEGER NOT NULL DEFAULT 1)",
)
USER_TABLES = ("ondc_orders", "ondc_txns")  # account delete (account_privacy.erase_account)


_UNITS = {"kilogram": "kg", "gram": "g", "litre": "L", "liter": "L", "millilitre": "ml", "milliliter": "ml",
          "unit": "", "units": "", "pack": "pack", "dozen": "dozen", "meter": "m", "metre": "m"}


class OndcError(Exception):
    def __init__(self, status: int, code: str, **extra: Any) -> None:
        super().__init__(code)
        self.status, self.code, self.extra = status, code, extra


def _iso(at: float) -> str:
    return datetime.fromtimestamp(at, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.") + \
        f"{int((at % 1) * 1000):03d}Z"


def _ack(ok: bool = True, code: str = "", message: str = "") -> Dict[str, Any]:
    body: Dict[str, Any] = {"message": {"ack": {"status": "ACK" if ok else "NACK"}}}
    if not ok:
        body["error"] = {"type": "POLICY-ERROR", "code": code or "30016", "message": message or "rejected"}
    return body


def _dumps(value: Any) -> bytes:
    return json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def _quote_hash(total: int, lines: List[Dict[str, Any]]) -> str:
    raw = json.dumps({"t": total, "l": [(x.get("title"), x.get("type"), x.get("paise")) for x in lines]},
                     sort_keys=True, ensure_ascii=False)
    return hashlib.sha256(raw.encode()).hexdigest()[:16]


def parse_quote(order: Dict[str, Any]) -> Dict[str, Any]:
    """The seller's quote in paise: total, the lines, ttl, delivery time."""
    quote = order.get("quote") or {}
    total = cat.paise(((quote.get("price") or {}).get("value")))
    lines = []
    for row in quote.get("breakup") or []:
        if not isinstance(row, dict):
            continue
        amount = cat.paise(((row.get("price") or {}).get("value")))
        if amount is None:
            continue
        lines.append({"title": str(row.get("title") or "")[:80], "type": str(row.get(cat.ORG + "title_type")
                                                                              or "").strip(),
                      "item_id": str(row.get(cat.ORG + "item_id") or ""),
                      "qty": int(((row.get(cat.ORG + "item_quantity") or {}).get("count")) or 0), "paise": amount})
    tat = ""
    for fulfil in order.get("fulfillments") or []:
        if isinstance(fulfil, dict) and fulfil.get(cat.ORG + "TAT"):
            tat = str(fulfil[cat.ORG + "TAT"]).strip()
            break
    ttl = str(quote.get("ttl") or "")
    return {"total_paise": total, "lines": lines, "ttl": ttl, "tat": tat}


def _ttl_seconds(text: str, default: int) -> int:
    """ISO-8601 durations the network uses (PT15M, P1D, PT30S)."""
    import re

    match = re.fullmatch(r"P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?", str(text or "").strip())
    if not match or not any(match.groups()):
        return default
    d, h, m, s = (int(x or 0) for x in match.groups())
    return d * 86400 + h * 3600 + m * 60 + s


class OndcBuyer:
    """``transport(url, body_bytes, headers) -> (status, json)``; ``lookup(subscriber_id, ukid, domain) -> public
    key b64 or ''``; ``notify(user_id, title, body, route)``; ``box`` = secret_box for the private keys."""

    def __init__(self, db_path: str, *, cfg: Optional[Callable[[], OndcConfig]] = None,
                 transport: Optional[Callable[..., Tuple[int, Any]]] = None,
                 lookup: Optional[Callable[[str, str, str], str]] = None,
                 notify: Optional[Callable[..., None]] = None, box: Any = None,
                 clock: Optional[Callable[[], float]] = None) -> None:
        self.db_path = db_path
        self.cfg = cfg or config
        self.transport = transport or _http_post
        self.lookup = lookup
        self.notify = notify
        self.box = box
        self.clock = clock or time.time
        self.slots = threading.BoundedSemaphore(WAIT_SLOTS)
        self._ephemeral: Optional[Tuple[str, str]] = None  # mock-mode signing pair when no key is stored
        self.mock: Any = None
        with self._conn() as conn:
            for statement in SCHEMA:
                conn.execute(statement)

    # ------------------------------------------------------------------------------------------ plumbing ---
    def _conn(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    def _mock(self):
        if self.mock is None:
            from app.services.ondc.mock import MockNetwork

            self.mock = MockNetwork(self)
        return self.mock

    def signing(self) -> Tuple[str, str, str]:
        """(ukid, private b64, public b64) for our outgoing signatures."""
        import os

        cfg = self.cfg()
        env_private = str(os.environ.get("ASKODOX_ONDC_SIGNING_PRIVATE_KEY", "") or "").strip()
        if env_private:
            return cfg.ukid or "askodox-k1", env_private, crypto.public_of(env_private)
        with self._conn() as conn:
            row = conn.execute("SELECT * FROM ondc_keys WHERE active = 1 ORDER BY created_at DESC LIMIT 1").fetchone()
        if row is not None and self.box is not None:
            private = self.box.decrypt(row["signing_private"])
            if private:
                return row["ukid"], private, row["signing_public"]
        if cfg.mode != "mock":
            raise OndcError(503, "no_keys")
        if self._ephemeral is None:
            self._ephemeral = crypto.new_signing_pair()
        return "askodox-mock", self._ephemeral[0], self._ephemeral[1]

    def _context(self, action: str, domain: str, txn: str, message: str, *, bpp_id: str = "",
                 bpp_uri: str = "") -> Dict[str, Any]:
        cfg = self.cfg()
        context = {"domain": domain, "action": action, "country": COUNTRY, "city": "*", "core_version": CORE_VERSION,
                   "bap_id": cfg.subscriber_id, "bap_uri": cfg.bap_uri, "transaction_id": txn, "message_id": message,
                   "timestamp": _iso(self.clock()), "ttl": "PT30S"}
        if bpp_id:
            context.update(bpp_id=bpp_id, bpp_uri=bpp_uri)
        return context

    def _send(self, action: str, url: str, body: Dict[str, Any]) -> None:
        """Write the message first (restart-safe), sign the exact bytes, send. Raises on a NACK / network error."""
        context = body["context"]
        with self._conn() as conn:
            conn.execute("INSERT OR IGNORE INTO ondc_messages (message_id, txn_id, action, bpp_id, sent_at)"
                         " VALUES (?, ?, ?, ?, ?)", (context["message_id"], context["transaction_id"], action,
                                                    context.get("bpp_id", ""), self.clock()))
        raw = _dumps(body)
        ukid, private, _ = self.signing()
        cfg = self.cfg()
        header = crypto.auth_header(raw, subscriber_id=cfg.subscriber_id, ukid=ukid, private_b64=private)
        if cfg.mode == "mock":
            status, answer = self._mock().receive(action, raw, header)
        else:
            status, answer = self.transport(url, raw, {"Authorization": header, "Content-Type": "application/json"})
        ack = str((((answer or {}).get("message") or {}).get("ack") or {}).get("status") or "")
        with self._conn() as conn:
            conn.execute("UPDATE ondc_messages SET ack = ? WHERE message_id = ?", (ack or f"http_{status}",
                                                                                 context["message_id"]))
        if status >= 400 or ack != "ACK":
            raise OndcError(502, "nack", detail=str(((answer or {}).get("error") or {}).get("code") or status))

    def _wait(self, message_id: str, action: str, seconds: float) -> Optional[sqlite3.Row]:
        deadline = time.monotonic() + seconds
        while True:
            with self._conn() as conn:
                row = conn.execute("SELECT * FROM ondc_callbacks WHERE message_id = ? AND action = ? ORDER BY id"
                                   " DESC LIMIT 1", (message_id, action)).fetchone()
            if row is not None or time.monotonic() >= deadline:
                return row
            time.sleep(POLL_SECONDS)

    def _slot(self):
        buyer = self

        class _Slot:
            def __enter__(self_inner):
                if not buyer.slots.acquire(blocking=False):
                    raise OndcError(429, "busy")
                return self_inner

            def __exit__(self_inner, *exc):
                buyer.slots.release()
                return False

        return _Slot()

    def _seal(self, text: str) -> str:
        try:
            from app.services import field_crypt

            return field_crypt.seal(text)
        except Exception:
            return text

    def _open(self, text: str) -> str:
        try:
            from app.services import field_crypt

            return field_crypt.open_any(text)
        except Exception:
            return text

    # ---------------------------------------------------------------------------------------------- search ---
    def search(self, user_id: str, *, subject: str, demand: Dict[str, Any], lat: float, lng: float,
               area_code: str, wait_ms: int = 2500, limit: int = 12) -> Dict[str, Any]:
        """Broadcast one search per likely domain and collect what answers inside ``wait_ms``. Never carries the
        user's id / phone; GPS rounded to 4 decimals."""
        cfg = self.cfg()
        if not cfg.on:
            return {"status": "off", "items": [], "not_shown": {}}
        started = time.monotonic()
        point = f"{round(float(lat), 4)},{round(float(lng), 4)}"
        txns: List[str] = []
        for domain in doms.pick({**demand, "subject": subject}):
            txn, message = str(uuid.uuid4()), str(uuid.uuid4())
            with self._conn() as conn:
                conn.execute("INSERT INTO ondc_txns (txn_id, user_id, mode, kind, domain, gps, area_code, subject,"
                             " created_at) VALUES (?, ?, ?, 'search', ?, ?, ?, ?, ?)",
                             (txn, user_id, cfg.mode, domain, point, area_code, subject[:120], self.clock()))
            intent: Dict[str, Any] = {
                "item": {"descriptor": {"name": subject[:80]}},
                "fulfillment": {"type": "Delivery", "end": {"location": {"gps": point,
                                                                         "address": {"area_code": area_code}}}},
                "payment": {cat.ORG + "buyer_app_finder_fee_type": "percent",
                            cat.ORG + "buyer_app_finder_fee_amount": FINDER_FEE_PERCENT}}
            try:
                self._send("search", cfg.gateway_url.rstrip("/") + "/search",
                           {"context": self._context("search", domain, txn, message), "message": {"intent": intent}})
                txns.append(txn)
            except OndcError:
                continue
        if not txns:
            return {"status": "error", "items": [], "not_shown": {}}
        deadline = started + max(0.3, wait_ms / 1000.0)
        items: List[Dict[str, Any]] = []
        seen_count, quiet_since = -1, time.monotonic()
        while True:
            items = self._items_for(txns)
            matched = [i for i in items if cat.wanted(i, subject)]
            now = time.monotonic()
            if len(items) != seen_count:
                seen_count, quiet_since = len(items), now
            # every shop that will answer quickly has answered: stop early instead of sitting out the whole wait
            if now >= deadline or len(matched) >= limit * 2 or (items and now - quiet_since >= QUIET_SECONDS):
                break
            time.sleep(POLL_SECONDS)
        matched = [i for i in items if cat.wanted(i, subject)]
        not_shown: Dict[str, int] = {}
        with self._conn() as conn:
            for row in conn.execute("SELECT error FROM ondc_callbacks WHERE action = 'on_search' AND txn_id IN (%s)"
                                    % ",".join("?" * len(txns)), txns):
                for key, value in (json.loads(row["error"] or "{}") or {}).items():
                    not_shown[key] = not_shown.get(key, 0) + int(value)
        if len(matched) < len(items):
            not_shown["other_items"] = len(items) - len(matched)
        rows = cat.ranked(matched, limit)
        return {"status": "ok" if rows else "no_results", "items": rows, "not_shown": not_shown, "txns": txns}

    def _items_for(self, txns: List[str]) -> List[Dict[str, Any]]:
        with self._conn() as conn:
            rows = conn.execute("SELECT txn_id, data FROM ondc_items WHERE txn_id IN (%s)" % ",".join("?" * len(txns)),
                                txns).fetchall()
        out = []
        for row in rows:
            item = json.loads(row["data"])
            item["txn_id"] = row["txn_id"]
            out.append(item)
        return out

    def chat_row(self, item: Dict[str, Any]) -> Dict[str, Any]:
        """A result row for the chat (design 8.14). ``destination_url`` stays empty: the app opens the ONDC sheet."""
        test = self.cfg().mode == "mock"
        rupees = item["price_paise"] / 100
        mrp = item.get("mrp_paise") or item["price_paise"]
        unit = _UNITS.get(str(item.get("unit") or "").lower(), str(item.get("unit") or ""))
        size = " ".join(x for x in (item.get("measure"), unit) if x) if unit else ""
        return {
            "id": f"ondc-{hashlib.sha1(('|'.join((item['txn_id'], item['bpp_id'], item['provider_id'], item['item_id']))).encode()).hexdigest()[:16]}",
            "title": item["name"] + (f" ({size})" if size and size.lower() not in item["name"].lower() else ""),
            "subtitle": item.get("provider_name") or "ONDC",
            "price": rupees, "original_price": mrp / 100 if mrp > item["price_paise"] else None,
            "currency": "INR", "price_verified": True, "price_source": "ondc",
            "image_url": item.get("image") or None,
            "source": "ondc", "match_source": "ondc", "origin": "ondc", "segment": "ondc",
            "open_strategy": "ondc_cart", "destination_url": "", "affiliate": False, "sponsored": False,
            "distance_km": item.get("km"), "location": item.get("locality") or None,
            "source_name": "ONDC", "test": test, "demo": False,
            "ondc": {"search_id": item["txn_id"], "bpp_id": item["bpp_id"], "provider_id": item["provider_id"],
                     "location_id": item["location_id"], "item_id": item["item_id"],
                     "provider_name": item.get("provider_name") or "", "max_qty": item.get("max_qty") or 10,
                     "domain": item.get("domain") or "", "pay_on_delivery": True, "test": test,
                     "time_to_ship": item.get("time_to_ship") or "", "returnable": bool(item.get("returnable")),
                     "cancellable": bool(item.get("cancellable")), "veg": item.get("veg") or ""},
        }

    # ---------------------------------------------------------------------------------------------- quote ----
    def _item(self, txn: str, bpp_id: str, provider_id: str, item_id: str) -> Optional[Dict[str, Any]]:
        with self._conn() as conn:
            row = conn.execute("SELECT data, at FROM ondc_items WHERE txn_id = ? AND bpp_id = ? AND provider_id = ?"
                               " AND item_id = ?", (txn, bpp_id, provider_id, item_id)).fetchone()
        if row is None or self.clock() - row["at"] > ITEMS_KEEP_SECONDS:
            return None
        return json.loads(row["data"])

    def quote(self, user_id: str, *, search_id: str, bpp_id: str, provider_id: str, location_id: str,
              lines: List[Dict[str, Any]]) -> Dict[str, Any]:
        """select -> on_select. Takes ONLY ids + qty from the app; uri / price come from our stored catalog."""
        with self._conn() as conn:
            search = conn.execute("SELECT * FROM ondc_txns WHERE txn_id = ? AND kind = 'search'",
                                  (search_id,)).fetchone()
        if search is None or search["user_id"] != user_id or search["mode"] != self.cfg().mode:
            raise OndcError(404, "gone")
        picked: List[Tuple[Dict[str, Any], int]] = []
        for line in lines[:20]:
            item = self._item(search_id, bpp_id, provider_id, str(line.get("item_id") or ""))
            if item is None:
                raise OndcError(410, "gone")
            if item["location_id"] != location_id:
                raise OndcError(409, "one_shop")
            qty = int(line.get("qty") or 0)
            if qty < 1 or qty > int(item.get("max_qty") or 10):
                raise OndcError(422, "qty", max=item.get("max_qty"))
            picked.append((item, qty))
        if not picked:
            raise OndcError(422, "empty")
        first = picked[0][0]
        now = self.clock()
        order_id, txn = "ondc_" + uuid.uuid4().hex[:16], str(uuid.uuid4())
        stored_lines = [{"item_id": i["item_id"], "name": i["name"], "qty": q, "price_paise": i["price_paise"],
                         "fulfillment_id": i.get("fulfillment_id") or "", "returnable": i.get("returnable"),
                         "cancellable": i.get("cancellable"), "return_window": i.get("return_window") or "",
                         "time_to_ship": i.get("time_to_ship") or "", "image": i.get("image") or "",
                         "unit": i.get("unit") or "", "measure": i.get("measure") or "",
                         "statutory": i.get("statutory") or {}, "consumer_care": i.get("consumer_care") or ""}
                        for i, q in picked]
        with self._conn() as conn:
            conn.execute("INSERT INTO ondc_orders (id, user_id, mode, txn_id, search_txn, bpp_id, bpp_uri, domain,"
                         " provider_id, provider_name, location_id, lines, state, created_at, updated_at) VALUES"
                         " (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'quoting', ?, ?)",
                         (order_id, user_id, self.cfg().mode, txn, search_id, bpp_id, first["bpp_uri"],
                          first["domain"], provider_id, first.get("provider_name") or "", location_id,
                          json.dumps(stored_lines, ensure_ascii=False), now, now))
        with self._slot():
            return self._select(order_id, search)

    def _end(self, search: sqlite3.Row) -> Dict[str, Any]:
        return {"location": {"gps": search["gps"], "address": {"area_code": search["area_code"]}}}

    def _select(self, order_id: str, search: sqlite3.Row) -> Dict[str, Any]:
        order = self._order_row(order_id)
        message = str(uuid.uuid4())
        lines = json.loads(order["lines"])
        body = {"context": self._context("select", order["domain"], order["txn_id"], message,
                                         bpp_id=order["bpp_id"], bpp_uri=order["bpp_uri"]),
                "message": {"order": {
                    "provider": {"id": order["provider_id"], "locations": [{"id": order["location_id"]}]},
                    "items": [{"id": x["item_id"], "location_id": order["location_id"], "quantity": {"count": x["qty"]}}
                              for x in lines],
                    "fulfillments": [{"end": self._end(search)}],
                    "payment": {"type": "ON-FULFILLMENT"}}}}
        try:
            self._send("select", order["bpp_uri"].rstrip("/") + "/select", body)
        except OndcError:
            self._set(order_id, state="quote_failed")
            raise
        answer = self._wait(message, "on_select", SELECT_WAIT)
        if answer is None:
            self._set(order_id, state="quote_failed")
            raise OndcError(504, "no_answer")
        data = json.loads(self._open(answer["body"]) or "{}")
        if answer["error"]:
            self._set(order_id, state="quote_failed", note=answer["error"][:120])
            raise OndcError(409, "seller_said_no", detail=answer["error"][:120], order=self.view(order_id))
        return self._take_quote(order_id, (data.get("message") or {}).get("order") or {})

    def _take_quote(self, order_id: str, order: Dict[str, Any]) -> Dict[str, Any]:
        quote = parse_quote(order)
        if not quote["total_paise"] or quote["total_paise"] <= 0:
            self._set(order_id, state="quote_failed", note="no_total")
            raise OndcError(502, "no_total")
        qhash = _quote_hash(quote["total_paise"], quote["lines"])
        self._set(order_id, state="quoted", quote=json.dumps(quote, ensure_ascii=False), quote_hash=qhash,
                  total_paise=quote["total_paise"], quoted_at=self.clock())
        return self.view(order_id)

    # -------------------------------------------------------------------------------------------- the yes ---
    def confirm(self, user_id: str, order_id: str, *, quote_hash: str, client_txn_id: str,
                address: Dict[str, Any]) -> Dict[str, Any]:
        """The user's ONE yes: init (address leaves now) -> same total? -> confirm. Changed total = 409 + new quote;
        a retry with the same client_txn_id never sends a second confirm."""
        order = self._owned(user_id, order_id)
        if order["client_txn_id"] and order["client_txn_id"] == client_txn_id and order["state"] in PLACED:
            return self.view(order_id)
        if order["state"] != "quoted":
            raise OndcError(409, "state", order=self.view(order_id))
        if quote_hash != order["quote_hash"]:
            raise OndcError(409, "changed", order=self.view(order_id))
        quote = json.loads(order["quote"] or "{}")
        ttl = _ttl_seconds(quote.get("ttl") or "", QUOTE_TTL_SECONDS)
        if self.clock() - order["quoted_at"] > min(ttl, QUOTE_TTL_SECONDS):
            raise OndcError(409, "expired", order=self.view(order_id))
        if not str(address.get("gps") or "").strip():  # the point the search was made from (the app's location)
            with self._conn() as conn:
                search = conn.execute("SELECT gps FROM ondc_txns WHERE txn_id = ?", (order["search_txn"],)).fetchone()
            address = {**address, "gps": search["gps"] if search is not None else ""}
        where = _clean_address(address)
        self._set(order_id, state="initing", client_txn_id=client_txn_id,
                  address=self._seal(json.dumps(where, ensure_ascii=False)))
        with self._slot():
            init_order = self._init(order_id, where)
            new = parse_quote(init_order)
            if new["total_paise"] != order["total_paise"]:
                qhash = _quote_hash(new["total_paise"] or 0, new["lines"])
                self._set(order_id, state="quoted", quote=json.dumps(new, ensure_ascii=False), quote_hash=qhash,
                          total_paise=new["total_paise"] or 0, quoted_at=self.clock(), client_txn_id="")
                raise OndcError(409, "changed", order=self.view(order_id))
            return self._confirm(order_id, where, init_order)

    def _billing(self, where: Dict[str, Any]) -> Dict[str, Any]:
        now = _iso(self.clock())
        return {"name": where["name"], "phone": where["phone"],
                "address": {"name": where["name"], "building": where["building"], "locality": where["locality"],
                            "city": where["city"], "state": where["state"], "country": COUNTRY,
                            "area_code": where["area_code"]},
                "created_at": now, "updated_at": now}

    def _fulfillment(self, order: sqlite3.Row, where: Dict[str, Any]) -> Dict[str, Any]:
        lines = json.loads(order["lines"])
        return {"id": lines[0].get("fulfillment_id") or "F1", "type": "Delivery",
                "end": {"person": {"name": where["name"]}, "contact": {"phone": where["phone"]},
                        "location": {"gps": where["gps"], "address": self._billing(where)["address"]}}}

    def _payment(self, *, confirming: bool) -> Dict[str, Any]:
        payment = {"type": "ON-FULFILLMENT", "collected_by": "BPP",
                   cat.ORG + "buyer_app_finder_fee_type": "percent",
                   cat.ORG + "buyer_app_finder_fee_amount": FINDER_FEE_PERCENT}
        if confirming:
            payment.update({"status": "NOT-PAID", cat.ORG + "settlement_basis": "delivery",
                            cat.ORG + "settlement_window": "P1D"})
        return payment

    def _init(self, order_id: str, where: Dict[str, Any]) -> Dict[str, Any]:
        order = self._order_row(order_id)
        lines = json.loads(order["lines"])
        message = str(uuid.uuid4())
        body = {"context": self._context("init", order["domain"], order["txn_id"], message,
                                         bpp_id=order["bpp_id"], bpp_uri=order["bpp_uri"]),
                "message": {"order": {
                    "provider": {"id": order["provider_id"], "locations": [{"id": order["location_id"]}]},
                    "items": [{"id": x["item_id"], "location_id": order["location_id"], "fulfillment_id":
                               x.get("fulfillment_id") or "F1", "quantity": {"count": x["qty"]}} for x in lines],
                    "billing": self._billing(where), "fulfillments": [self._fulfillment(order, where)],
                    "payment": self._payment(confirming=False)}}}
        try:
            self._send("init", order["bpp_uri"].rstrip("/") + "/init", body)
        except OndcError:
            self._set(order_id, state="quoted", client_txn_id="")
            raise
        answer = self._wait(message, "on_init", INIT_WAIT)
        if answer is None or answer["error"]:
            self._set(order_id, state="quoted", client_txn_id="",
                      note=(answer["error"][:120] if answer is not None else "no_answer"))
            raise OndcError(504 if answer is None else 409, "no_answer" if answer is None else "seller_said_no",
                            order=self.view(order_id))
        return (json.loads(self._open(answer["body"]) or "{}").get("message") or {}).get("order") or {}

    def _confirm(self, order_id: str, where: Dict[str, Any], init_order: Dict[str, Any]) -> Dict[str, Any]:
        order = self._order_row(order_id)
        lines = json.loads(order["lines"])
        message = str(uuid.uuid4())
        now = _iso(self.clock())
        body = {"context": self._context("confirm", order["domain"], order["txn_id"], message,
                                         bpp_id=order["bpp_id"], bpp_uri=order["bpp_uri"]),
                "message": {"order": {
                    "id": order_id, "state": "Created",
                    "provider": {"id": order["provider_id"], "locations": [{"id": order["location_id"]}]},
                    "items": [{"id": x["item_id"], "fulfillment_id": x.get("fulfillment_id") or "F1",
                               "quantity": {"count": x["qty"]}} for x in lines],
                    "billing": self._billing(where), "fulfillments": [self._fulfillment(order, where)],
                    "quote": init_order.get("quote") or {}, "payment": self._payment(confirming=True),
                    "tags": [{"code": "bap_terms", "list": [{"code": "accept_bpp_terms", "value": "Y"}]}],
                    "created_at": now, "updated_at": now}}}
        self._set(order_id, state="confirming", confirm_sent_at=self.clock())
        try:
            self._send("confirm", order["bpp_uri"].rstrip("/") + "/confirm", body)
        except OndcError:
            # The seller refused the confirm itself: nothing was placed.
            self._set(order_id, state="not_placed", note="confirm_nack")
            raise OndcError(502, "not_placed", order=self.view(order_id))
        answer = self._wait(message, "on_confirm", CONFIRM_WAIT)
        if answer is None:
            self._set(order_id, state="checking")  # never "failed": ondc_tick keeps asking (design 8.2)
        return self.view(order_id)

    # ------------------------------------------------------------------------------------- after the yes ---
    def status(self, user_id: str, order_id: str, *, ask: bool = True) -> Dict[str, Any]:
        order = self._owned(user_id, order_id)
        if ask and order["state"] in OPEN:
            with self._slot():
                message = self._ask_status(order)
                if message:
                    self._wait(message, "on_status", STATUS_WAIT)
        return self.view(order_id)

    def _ask_status(self, order: sqlite3.Row) -> str:
        message = str(uuid.uuid4())
        try:
            self._send("status", order["bpp_uri"].rstrip("/") + "/status",
                       {"context": self._context("status", order["domain"], order["txn_id"], message,
                                                 bpp_id=order["bpp_id"], bpp_uri=order["bpp_uri"]),
                        "message": {"order_id": order["id"]}})
        except OndcError:
            return ""
        return message

    def cancel(self, user_id: str, order_id: str, reason_id: str) -> Dict[str, Any]:
        order = self._owned(user_id, order_id)
        if reason_id not in CANCEL_REASONS or reason_id == "999":
            raise OndcError(422, "reason")
        if order["state"] not in ("checking", "created", "accepted", "in_progress"):
            raise OndcError(409, "state", order=self.view(order_id))
        with self._slot():
            message = self._send_cancel(order, reason_id)
            self._set(order_id, state="cancel_asked")
            if message:
                self._wait(message, "on_cancel", CANCEL_WAIT)
        return self.view(order_id)

    def _send_cancel(self, order: sqlite3.Row, reason_id: str) -> str:
        message = str(uuid.uuid4())
        try:
            self._send("cancel", order["bpp_uri"].rstrip("/") + "/cancel",
                       {"context": self._context("cancel", order["domain"], order["txn_id"], message,
                                                 bpp_id=order["bpp_id"], bpp_uri=order["bpp_uri"]),
                        "message": {"order_id": order["id"], "cancellation_reason_id": reason_id}})
        except OndcError:
            return ""
        return message

    def orders(self, user_id: str, limit: int = 30) -> List[Dict[str, Any]]:
        with self._conn() as conn:
            ids = [r["id"] for r in conn.execute(
                "SELECT id FROM ondc_orders WHERE user_id = ? AND mode = ? AND state IN (%s) ORDER BY created_at DESC"
                " LIMIT ?" % ",".join("?" * len(PLACED)), (user_id, self.cfg().mode, *PLACED, limit))]
        return [self.view(i) for i in ids]

    # ----------------------------------------------------------------------------------------- callbacks ---
    def handle_callback(self, action: str, raw: bytes, header: str, *, internal: bool = False
                        ) -> Tuple[int, Dict[str, Any]]:
        """Verify, check it is ours, keep, ACK -- then act (design 8.4). Returns (http status, ACK / NACK body)."""
        cfg = self.cfg()
        if action not in CALLBACK_ACTIONS or not cfg.on:
            return 404, _ack(False, "30016", "not open")
        try:
            values = crypto.parse_header(header)
        except crypto.SignatureError:
            return 401, _ack(False, "10001", "signature")
        signer = values["subscriber_id"]
        if cfg.mode == "mock":
            if not internal or signer != MOCK_SUBSCRIBER:
                return 401, _ack(False, "10001", "mock is in-process only")
            public = self._mock().public_key
        else:
            if internal or signer == MOCK_SUBSCRIBER or self.lookup is None:
                return 401, _ack(False, "10001", "unknown signer")
            try:
                public = self.lookup(signer, values["ukid"], "")
            except Exception:
                public = ""
            if not public:
                return 401, _ack(False, "10001", "unknown signer")
        try:
            crypto.verify(header, raw, public)
        except crypto.SignatureError:
            return 401, _ack(False, "10001", "signature")
        try:
            body = json.loads(raw.decode("utf-8"))
            context = body["context"]
        except Exception:
            return 400, _ack(False, "30000", "bad json")
        if context.get("action") != action or context.get("bap_id") != cfg.subscriber_id \
                or context.get("bpp_id") != signer:
            return 401, _ack(False, "30016", "not ours")
        txn, message = str(context.get("transaction_id") or ""), str(context.get("message_id") or "")
        with self._conn() as conn:
            sent = conn.execute("SELECT * FROM ondc_messages WHERE message_id = ?", (message,)).fetchone()
            if action == "on_search":
                known = conn.execute("SELECT * FROM ondc_txns WHERE txn_id = ? AND kind = 'search' AND mode = ?",
                                     (txn, cfg.mode)).fetchone()
                if known is None or sent is None or sent["txn_id"] != txn:
                    return 400, _ack(False, "30016", "unknown transaction")
            else:
                order = conn.execute("SELECT * FROM ondc_orders WHERE txn_id = ? AND mode = ?",
                                     (txn, cfg.mode)).fetchone()
                if order is None or order["bpp_id"] != signer:
                    return 400, _ack(False, "30016", "unknown transaction")
                if action not in UNSOLICITED and (sent is None or sent["txn_id"] != txn
                                                  or sent["action"] != action[3:]):
                    return 400, _ack(False, "30016", "unknown message")
        error = body.get("error") or {}
        error_text = f"{error.get('code', '')} {error.get('message', '')}".strip() if isinstance(error, dict) else ""
        if action == "on_search":
            self._keep_catalog(body, known, message)
        else:
            with self._conn() as conn:
                conn.execute("INSERT INTO ondc_callbacks (message_id, txn_id, action, bpp_id, at, body, error)"
                             " VALUES (?, ?, ?, ?, ?, ?, ?)", (message, txn, action, signer, self.clock(),
                                                               self._seal(raw.decode("utf-8")), error_text[:200]))
            if action in ("on_confirm", "on_status", "on_cancel", "on_update"):
                self._apply(txn, action, (body.get("message") or {}).get("order") or {})
        return 200, _ack(True)

    def _keep_catalog(self, body: Dict[str, Any], search: sqlite3.Row, message: str) -> None:
        items, not_shown = cat.parse(body, buyer_gps=cat.gps(search["gps"]))
        now = self.clock()
        context = body["context"]
        with self._conn() as conn:
            for item in items[:500]:
                conn.execute("INSERT OR REPLACE INTO ondc_items (txn_id, bpp_id, provider_id, item_id, location_id,"
                             " data, at) VALUES (?, ?, ?, ?, ?, ?, ?)",
                             (search["txn_id"], item["bpp_id"], item["provider_id"], item["item_id"],
                              item["location_id"], json.dumps(item, ensure_ascii=False), now))
            conn.execute("INSERT INTO ondc_callbacks (message_id, txn_id, action, bpp_id, at, items, error)"
                         " VALUES (?, ?, 'on_search', ?, ?, ?, ?)",
                         (message, search["txn_id"], str(context.get("bpp_id") or ""), now, len(items),
                          json.dumps(not_shown)))

    def _apply(self, txn: str, action: str, seller_order: Dict[str, Any]) -> None:
        """Seller news on an order: newer ``updated_at`` wins; the buyer gets one push per real change."""
        with self._conn() as conn:
            order = conn.execute("SELECT * FROM ondc_orders WHERE txn_id = ?", (txn,)).fetchone()
        if order is None:
            return
        updated = str(seller_order.get("updated_at") or "")
        if updated and order["seller_updated"] and updated < order["seller_updated"]:
            return
        state = ONDC_STATE.get(str(seller_order.get("state") or "").strip().lower(), "")
        fulfil = ""
        for f in seller_order.get("fulfillments") or []:
            if isinstance(f, dict):
                fulfil = str((((f.get("state") or {}).get("descriptor") or {}).get("code")) or "")
                if fulfil:
                    break
        changes: Dict[str, Any] = {}
        if updated:
            changes["seller_updated"] = updated
        if state and state != order["state"]:
            changes["state"] = state
        elif action == "on_confirm" and order["state"] in ("confirming", "checking"):
            changes["state"] = "created"
        if fulfil and fulfil != order["seller_state"]:
            changes["seller_state"] = fulfil
        if action == "on_update" and seller_order.get("quote"):
            quote = parse_quote(seller_order)
            if quote["total_paise"] and quote["total_paise"] != order["total_paise"]:
                changes.update(quote=json.dumps(quote, ensure_ascii=False), total_paise=quote["total_paise"],
                               note="amount_changed")
        if not changes:
            return
        self._set(order["id"], **changes)
        if self.notify is not None and ("state" in changes or "seller_state" in changes or "total_paise" in changes):
            try:
                title, line = _push_words(order["provider_name"], changes.get("state") or order["state"],
                                          changes.get("seller_state") or "", changes.get("total_paise"))
                self.notify(order["user_id"], title, line, "/me/ondc-orders",
                            f"ondc:{order['id']}:{changes.get('state') or ''}:{changes.get('seller_state') or ''}"
                            f":{changes.get('total_paise') or ''}")
            except Exception:
                pass

    # ------------------------------------------------------------------------------------------- the job ---
    def tick(self) -> Dict[str, int]:
        """Every minute: ask about orders that never got the seller's confirm; give up = cancel 999 (design 8.2);
        purge old catalog rows / searches."""
        cfg = self.cfg()
        done = {"asked": 0, "given_up": 0, "purged": 0}
        if not cfg.on:
            return done
        now = self.clock()
        with self._conn() as conn:
            checking = conn.execute("SELECT * FROM ondc_orders WHERE state = 'checking' AND mode = ?",
                                    (cfg.mode,)).fetchall()
            stuck = conn.execute("SELECT * FROM ondc_orders WHERE state = 'confirming' AND mode = ? AND"
                                 " confirm_sent_at < ?", (cfg.mode, now - CONFIRM_WAIT * 3)).fetchall()
        for order in [*checking, *stuck]:
            if now - order["confirm_sent_at"] > CONFIRM_TTL_SECONDS + CHECKING_GRACE_SECONDS:
                self._send_cancel(order, "999")
                self._set(order["id"], state="not_placed", note="no_confirm")
                done["given_up"] += 1
                if self.notify is not None:
                    try:
                        self.notify(order["user_id"], "ఆర్డర్ వెళ్లలేదు",
                                    f"{order['provider_name'] or 'షాప్'} నుంచి జవాబు రాలేదు. డబ్బు ఏమీ పోలేదు.",
                                    "/me/ondc-orders", f"ondc:{order['id']}:not_placed")
                    except Exception:
                        pass
            else:
                self._ask_status(order)
                done["asked"] += 1
        with self._conn() as conn:
            done["purged"] += conn.execute("DELETE FROM ondc_items WHERE at < ?", (now - ITEMS_KEEP_SECONDS,)).rowcount
            conn.execute("DELETE FROM ondc_callbacks WHERE action = 'on_search' AND at < ?", (now - 86400,))
            conn.execute("DELETE FROM ondc_txns WHERE kind = 'search' AND created_at < ? AND txn_id NOT IN"
                         " (SELECT search_txn FROM ondc_orders)", (now - 86400,))
            conn.execute("DELETE FROM ondc_messages WHERE sent_at < ? AND txn_id NOT IN (SELECT txn_id FROM"
                         " ondc_orders)", (now - 86400,))
            conn.execute("DELETE FROM ondc_callbacks WHERE at < ?", (now - ORDER_BODIES_KEEP_DAYS * 86400,))
        return done

    # --------------------------------------------------------------------------------------------- views ---
    def _order_row(self, order_id: str) -> sqlite3.Row:
        with self._conn() as conn:
            row = conn.execute("SELECT * FROM ondc_orders WHERE id = ?", (order_id,)).fetchone()
        if row is None:
            raise OndcError(404, "not_found")
        return row

    def _owned(self, user_id: str, order_id: str) -> sqlite3.Row:
        row = self._order_row(order_id)
        if row["user_id"] != user_id or row["mode"] != self.cfg().mode:
            raise OndcError(404, "not_found")
        return row

    def _set(self, order_id: str, **changes: Any) -> None:
        if not changes:
            return
        changes["updated_at"] = self.clock()
        cols = ", ".join(f"{k} = ?" for k in changes)
        with self._conn() as conn:
            conn.execute(f"UPDATE ondc_orders SET {cols} WHERE id = ?", (*changes.values(), order_id))

    def view(self, order_id: str) -> Dict[str, Any]:
        row = self._order_row(order_id)
        quote = json.loads(row["quote"] or "{}")
        lines = json.loads(row["lines"])
        return {
            "id": row["id"], "state": row["state"], "seller_state": row["seller_state"], "mode": row["mode"],
            "test": row["mode"] == "mock", "shop": row["provider_name"], "domain": row["domain"],
            "domain_name": doms.name(row["domain"]),
            "lines": [{k: x.get(k) for k in ("item_id", "name", "qty", "price_paise", "image", "unit", "measure",
                                             "returnable", "cancellable", "return_window", "time_to_ship",
                                             "consumer_care", "statutory")} for x in lines],
            "quote": {"total_paise": row["total_paise"], "lines": quote.get("lines") or [],
                      "delivery_time": quote.get("tat") or ""},
            "quote_hash": row["quote_hash"], "pay": "on_delivery", "note": row["note"],
            "can_cancel": row["state"] in ("checking", "created", "accepted", "in_progress"),
            "cancel_reasons": [{"id": k, "words": v} for k, v in CANCEL_REASONS.items() if k != "999"],
            "created_at": _iso(row["created_at"]), "updated_at": _iso(row["updated_at"]),
        }

    # ------------------------------------------------------------------------------------- owner / admin ---
    def make_keys(self) -> Dict[str, Any]:
        """A new key pair for the registry; the private parts are sealed with secret_box (refuses without
        ASKODOX_SECRETS_KEY) and never leave the server."""
        if self.box is None or not getattr(self.box, "configured", False):
            raise OndcError(503, "no_secrets_key")
        sign_private, sign_public = crypto.new_signing_pair()
        enc_private, enc_public = crypto.new_encryption_pair()
        ukid = "askodox-" + uuid.uuid4().hex[:10]
        with self._conn() as conn:
            conn.execute("UPDATE ondc_keys SET active = 0")
            conn.execute("INSERT INTO ondc_keys (ukid, signing_public, signing_private, encryption_public,"
                         " encryption_private, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                         (ukid, sign_public, self.box.encrypt(sign_private), enc_public, self.box.encrypt(enc_private),
                          self.clock()))
        return self.public_keys()

    def public_keys(self) -> Dict[str, Any]:
        with self._conn() as conn:
            row = conn.execute("SELECT ukid, signing_public, encryption_public, created_at FROM ondc_keys WHERE"
                               " active = 1 ORDER BY created_at DESC LIMIT 1").fetchone()
        if row is None:
            return {}
        return {"ukid": row["ukid"], "signing_public_key": row["signing_public"],
                "encryption_public_key": row["encryption_public"], "created_at": _iso(row["created_at"])}

    def encryption_private(self) -> str:
        with self._conn() as conn:
            row = conn.execute("SELECT encryption_private FROM ondc_keys WHERE active = 1 ORDER BY created_at DESC"
                               " LIMIT 1").fetchone()
        return self.box.decrypt(row["encryption_private"]) if row is not None and self.box is not None else ""

    def admin_view(self) -> Dict[str, Any]:
        cfg = self.cfg()
        with self._conn() as conn:
            last = [dict(r) for r in conn.execute(
                "SELECT action, bpp_id, at, items, error FROM ondc_callbacks ORDER BY id DESC LIMIT 30")]
            counts = {r["state"]: r["n"] for r in conn.execute(
                "SELECT state, COUNT(*) AS n FROM ondc_orders WHERE mode = ? GROUP BY state", (cfg.mode,))}
        for row in last:
            row["at"] = _iso(row["at"])
            row["error"] = str(row["error"])[:80]
        return {"mode": cfg.mode, "audience": cfg.audience, "subscriber_id": cfg.subscriber_id,
                "bap_uri": cfg.bap_uri, "gateway": cfg.gateway_url, "registry": cfg.registry_url,
                "keys": self.public_keys(), "orders": counts, "last_callbacks": last}


def _clean_address(address: Dict[str, Any]) -> Dict[str, str]:
    import re

    out = {k: " ".join(str(address.get(k) or "").split())[:120] for k in ("name", "building", "locality", "city",
                                                                         "state")}
    phone = re.sub(r"\D", "", str(address.get("phone") or ""))[-10:]
    pin = re.sub(r"\D", "", str(address.get("area_code") or ""))
    point = cat.gps(address.get("gps"))
    missing = [k for k in ("name", "building", "locality", "city", "state") if not out[k]]
    if len(phone) != 10:
        missing.append("phone")
    if len(pin) != 6:
        missing.append("area_code")
    if point is None:
        missing.append("gps")
    if missing:
        raise OndcError(422, "address", missing=missing)
    out.update(phone=phone, area_code=pin, gps=f"{round(point[0], 6)},{round(point[1], 6)}")
    return out


_SELLER_WORDS = {"Pending": "షాప్ సిద్ధం చేస్తోంది", "Packed": "ప్యాక్ అయ్యింది",
                 "Agent-assigned": "డెలివరీ మనిషి వచ్చాడు", "Order-picked-up": "షాప్ నుంచి బయలుదేరింది",
                 "Out-for-delivery": "దారిలో ఉంది", "Order-delivered": "అందింది", "Cancelled": "రద్దు అయ్యింది"}
_STATE_WORDS = {"created": "ఆర్డర్ షాప్‌కి చేరింది", "accepted": "షాప్ ఒప్పుకుంది", "in_progress": "సిద్ధం అవుతోంది",
                "completed": "అందింది", "cancelled": "రద్దు అయ్యింది", "not_placed": "ఆర్డర్ వెళ్లలేదు"}


def _push_words(shop: str, state: str, seller_state: str, new_total: Optional[int]) -> Tuple[str, str]:
    shop = shop or "షాప్"
    if new_total:
        return "ఆర్డర్ మొత్తం మారింది", f"{shop}: ఇప్పుడు ₹{new_total / 100:,.0f}, సరుకు వచ్చినప్పుడు కట్టాలి."
    words = _SELLER_WORDS.get(seller_state) or _STATE_WORDS.get(state) or "ఆర్డర్ వార్త"
    return f"{shop} ఆర్డర్", words


def _http_post(url: str, raw: bytes, headers: Dict[str, str]) -> Tuple[int, Any]:
    import httpx

    if not url.startswith("https://"):
        return 400, {}
    try:
        response = httpx.post(url, content=raw, headers=headers, timeout=6.0)
    except httpx.HTTPError:
        return 599, {}
    try:
        return response.status_code, response.json()
    except ValueError:
        return response.status_code, {}


class RegistryLookup:
    """BPP signing keys from the ONDC registry (/v2.0/lookup, signed), cached 1 h by (subscriber, ukid); a miss is
    cached 10 min so random key ids cannot make us call the registry again and again."""

    HIT_SECONDS, MISS_SECONDS = 3600, 600

    def __init__(self, buyer: OndcBuyer, post: Optional[Callable[..., Tuple[int, Any]]] = None) -> None:
        self.buyer = buyer
        self.post = post or _http_post
        self.cache: Dict[Tuple[str, str], Tuple[float, str]] = {}
        self.lock = threading.Lock()

    def __call__(self, subscriber_id: str, ukid: str, domain: str) -> str:
        key = (subscriber_id, ukid)
        now = time.monotonic()
        with self.lock:
            hit = self.cache.get(key)
            if hit and hit[0] > now:
                return hit[1]
        cfg = self.buyer.cfg()
        public = ""
        if cfg.registry_url and subscriber_id and ukid:
            raw = _dumps({"subscriber_id": subscriber_id, "ukId": ukid, "country": COUNTRY, "type": "BPP"})
            try:
                key_id, private, _ = self.buyer.signing()
                header = crypto.auth_header(raw, subscriber_id=cfg.subscriber_id, ukid=key_id, private_b64=private)
                status, answer = self.post(cfg.registry_url.rstrip("/") + "/v2.0/lookup", raw,
                                           {"Authorization": header, "Content-Type": "application/json"})
                rows = answer if isinstance(answer, list) else []
                for row in rows:
                    if isinstance(row, dict) and str(row.get("subscriber_id")) == subscriber_id and \
                            str(row.get("ukId") or row.get("unique_key_id") or "") == ukid:
                        public = str(row.get("signing_public_key") or "")
                        break
            except Exception:
                public = ""
        with self.lock:
            self.cache[key] = (now + (self.HIT_SECONDS if public else self.MISS_SECONDS), public)
            if len(self.cache) > 5000:
                self.cache.clear()
        return public
