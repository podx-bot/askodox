"""Recipe stock (owner 2026-12-01, "SOP -> stock should come down by itself"): a sellable item (a plate of biryani,
a cup of tea, a cement mix, a facial) can carry its RECIPE = the shop's own stock items it uses for a batch.

* Every bill of that item moves each ingredient down by (qty used x billed qty / batch) as stock moves of kind
  ``recipe`` in the same transaction as the bill (``PosStore._issue`` calls :func:`deduct`); a same-day cancel puts
  them back (kind ``cancel``). A return keeps them used (the food was cooked).
* Ingredients must be the SAME shop's stock-tracked items, never the dish itself. Amounts are milli-units in each
  ingredient's own unit (g -> kg and ml -> l converted).
* The chat SOP ("బిర్యానీ రెసిపీ 10 ప్లేట్లకి: చికెన్ 1.5 కేజీ, ...", ``chat_sop.py``) becomes the shop's recipe in one
  tap: names matched to the shop's items; anything not matched is listed, never guessed.
"""
from __future__ import annotations

import json
import re
import sqlite3
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple

from app.services.pos_store import PosError

UNIT_TO = {  # said unit -> (product unit, factor)
    "kg": ("kg", 1.0), "కేజీ": ("kg", 1.0), "kilo": ("kg", 1.0), "g": ("kg", 0.001), "gm": ("kg", 0.001),
    "grams": ("kg", 0.001), "గ్రా": ("kg", 0.001), "గ్రాములు": ("kg", 0.001),
    "l": ("l", 1.0), "lt": ("l", 1.0), "litre": ("l", 1.0), "లీటర్": ("l", 1.0), "ml": ("l", 0.001), "ఎంఎల్": ("l", 0.001),
    "pcs": ("pcs", 1.0), "piece": ("pcs", 1.0), "ముక్కలు": ("pcs", 1.0), "": ("pcs", 1.0),
}


def _key(text: str) -> str:
    return re.sub(r"[^\w]+", "", str(text or "").lower())


def deduct(conn: sqlite3.Connection, business_id: str, line: Dict[str, Any], invoice_id: str, number: str, now: str,
           user: str) -> int:
    """Called by the bill for each line: ingredient moves of kind 'recipe'. Returns how many moves were written."""
    try:
        row = conn.execute("SELECT batch_milli, lines FROM pos_recipes WHERE business_id = ? AND product_id = ?",
                           (business_id, line.get("product_id"))).fetchone()
    except sqlite3.OperationalError:
        return 0
    if row is None:
        return 0
    batch = int(row[0] or 0)
    sold = int(line.get("base_qty_milli") or line.get("qty_milli") or 0)
    if batch <= 0 or sold <= 0:
        return 0
    written = 0
    for ing in json.loads(row[1] or "[]"):
        used = int(round(int(ing.get("qty_milli") or 0) * sold / batch))
        if used <= 0:
            continue
        conn.execute("INSERT INTO pos_stock_moves (business_id, product_id, qty_milli, kind, ref_id, reason, at,"
                     " created_by) VALUES (?, ?, ?, 'recipe', ?, ?, ?, ?)",
                     (business_id, ing["product_id"], -used, invoice_id, number, now, user))
        written += 1
    return written


class PosRecipes:
    def __init__(self, store: Any) -> None:
        self.store = store

    def _products(self, conn: sqlite3.Connection, business_id: str) -> List[sqlite3.Row]:
        return conn.execute("SELECT id, name, name_te, unit, track_stock FROM pos_products WHERE business_id = ?"
                            " AND active = 1", (business_id,)).fetchall()

    def get(self, business_id: str, user: str, product_id: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            row = conn.execute("SELECT * FROM pos_recipes WHERE business_id = ? AND product_id = ?",
                               (business_id, product_id)).fetchone()
            names = {p["id"]: p["name"] for p in self._products(conn, business_id)}
        if row is None:
            return {"recipe": None}
        lines = [{**ing, "name": names.get(ing["product_id"], "")} for ing in json.loads(row["lines"] or "[]")]
        return {"recipe": {"product_id": product_id, "batch_milli": row["batch_milli"], "lines": lines,
                           "version": row["version"], "updated_at": row["updated_at"]}}

    def save(self, business_id: str, user: str, product_id: str, batch_milli: int,
             lines: List[Dict[str, Any]]) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "stock")
            products = {p["id"]: p for p in self._products(conn, business_id)}
            if product_id not in products:
                raise PosError(404, "not_found", "No such item.")
            if int(batch_milli) <= 0:
                raise PosError(400, "bad_batch", "Say how many this recipe makes.")
            clean = []
            for ing in lines[:40]:
                pid = str(ing.get("product_id") or "")
                qty = int(ing.get("qty_milli") or 0)
                if pid == product_id or pid not in products or qty <= 0:
                    raise PosError(400, "bad_line", "Each line needs one of your stock items and an amount.")
                if not products[pid]["track_stock"]:
                    raise PosError(400, "not_tracked", f"Turn on stock for {products[pid]['name']} first.")
                clean.append({"product_id": pid, "qty_milli": qty})
            if not clean:
                conn.execute("DELETE FROM pos_recipes WHERE business_id = ? AND product_id = ?", (business_id, product_id))
                return {"recipe": None}
            old = conn.execute("SELECT version FROM pos_recipes WHERE business_id = ? AND product_id = ?",
                               (business_id, product_id)).fetchone()
            conn.execute("INSERT OR REPLACE INTO pos_recipes (business_id, product_id, batch_milli, lines, version,"
                         " updated_by, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
                         (business_id, product_id, int(batch_milli), json.dumps(clean), (old[0] + 1) if old else 1,
                          user, datetime.now(timezone.utc).isoformat()))
        return self.get(business_id, user, product_id)

    def from_sop(self, business_id: str, user: str, sop: Dict[str, Any]) -> Dict[str, Any]:
        """A chat SOP -> this shop's recipe: the dish and every ingredient matched to the shop's items by name."""
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "stock")
            products = self._products(conn, business_id)
        by_name: Dict[str, sqlite3.Row] = {}
        for p in products:
            for n in (p["name"], p["name_te"]):
                if n:
                    by_name.setdefault(_key(n), p)
        dish = by_name.get(_key(sop.get("name", "")))
        if dish is None:
            return {"saved": False, "missing_dish": sop.get("name", ""), "unmatched": []}
        lines, unmatched = [], []
        for ing in sop.get("lines") or []:
            p = by_name.get(_key(ing.get("name", "")))
            target = UNIT_TO.get(str(ing.get("unit") or "").lower().strip("."))
            if p is None or p["id"] == dish["id"] or target is None or target[0] != p["unit"] or not p["track_stock"]:
                unmatched.append(ing.get("name", ""))
                continue
            lines.append({"product_id": p["id"], "qty_milli": int(round(float(ing["qty"]) * target[1] * 1000))})
        if not lines:
            return {"saved": False, "dish": dish["name"], "unmatched": unmatched}
        out = self.save(business_id, user, dish["id"], int(round(float(sop.get("batch") or 0) * 1000)), lines)
        return {"saved": True, "dish": dish["name"], "unmatched": unmatched, **out}
