"""Buy together (owner 2026-12-05, problem 7 of the e-commerce list: "big families / neighbours want the wholesale
price but one home alone does not buy enough").

One buyer starts a group on a shop item that has a BULK price (the shop's own rule from price talk: "10 kg పైన 8%").
Neighbours / relatives join with a short code and say how much they want. When the group's total reaches the shop's
bulk quantity, EVERY member gets that bulk price as their own agreed price (a `pos_bargains` deal, 24 h, used once on
their own next order from the shop, billed to them). Each member pays the shop for their own share; ASKODOX never
holds money and never mixes one person's bill with another's.
"""
from __future__ import annotations

import secrets
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.database import look_first
from app.services.pos_bargain import DEAL_HOURS, PosBargain, floor_price
from app.services.pos_store import PosError, PosStore, _clean, tables_once

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS pos_group_buys (id TEXT PRIMARY KEY, code TEXT NOT NULL UNIQUE, business_id TEXT NOT NULL,"
    " product_id TEXT NOT NULL, name TEXT NOT NULL, starter TEXT NOT NULL, target_qty_milli INTEGER NOT NULL,"
    " list_paise INTEGER NOT NULL, deal_paise INTEGER NOT NULL, status TEXT NOT NULL, closes_at TEXT NOT NULL,"
    " created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_group_buy_members (group_id TEXT NOT NULL, user TEXT NOT NULL, qty_milli INTEGER"
    " NOT NULL, deal_id TEXT NOT NULL DEFAULT '', joined_at TEXT NOT NULL, PRIMARY KEY (group_id, user))",
    "CREATE INDEX IF NOT EXISTS pos_group_buy_members_user ON pos_group_buy_members (user)",
)
OPEN_HOURS = 48
MAX_MEMBERS = 30
CODE_CHARS = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"


def new_code() -> str:
    return "".join(secrets.choice(CODE_CHARS) for _ in range(6))


class PosGroupBuy:
    def __init__(self, store: PosStore, *, notify: Optional[Callable[..., Any]] = None,
                 clock: Optional[Callable[[], datetime]] = None) -> None:
        self.store = store
        self.notify = notify
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        self.bargain = PosBargain(store, notify=notify, clock=self.clock)
        tables_once(store, "pos_group_buy", SCHEMA)

    def info(self, business_id: str, product_id: str) -> Dict[str, Any]:
        """Does this item have a bulk price a group could reach? (the shop's own rule only)."""
        with self.store._connect() as conn:
            item = self._item(conn, business_id, product_id)
            rules = self.bargain.rules(conn, business_id) or {}
        qty = int(rules.get("bulk_qty_milli") or 0)
        if not rules.get("enabled", True) or qty <= 0 or int(rules.get("bulk_off_bp") or 0) <= 0:
            return {"bulk": None}
        list_paise = int(item["price_paise"])
        return {"bulk": {"qty": qty / 1000, "price_paise": floor_price(list_paise, int(rules["bulk_off_bp"])),
                         "list_paise": list_paise}}

    def start(self, user: str, business_id: str, product_id: str, qty: float) -> Dict[str, Any]:
        bulk = self.info(business_id, product_id)["bulk"]
        if bulk is None:
            raise PosError(409, "no_bulk", "This shop has no bulk price on this item yet. Ask the shop for a price.")
        now = self.clock()
        gid = f"grp_{uuid.uuid4().hex[:16]}"
        with self.store._tx() as conn:
            item = self._item(conn, business_id, product_id)
            if self.store._business_row(conn, business_id)["owner_user_id"] == user:
                raise PosError(409, "own", "This is your own shop.")
            code = new_code()
            while conn.execute("SELECT 1 FROM pos_group_buys WHERE code = ?", (code,)).fetchone():
                code = new_code()
            iso = now.isoformat()
            conn.execute("INSERT INTO pos_group_buys (id, code, business_id, product_id, name, starter, target_qty_milli,"
                         " list_paise, deal_paise, status, closes_at, created_at, updated_at) VALUES"
                         " (?,?,?,?,?,?,?,?,?,'open',?,?,?)",
                         (gid, code, business_id, product_id, item["name"], user, int(bulk["qty"] * 1000),
                          int(bulk["list_paise"]), int(bulk["price_paise"]),
                          (now + timedelta(hours=OPEN_HOURS)).isoformat(), iso, iso))
        return self.join(user, code, qty)

    def join(self, user: str, code: str, qty: float) -> Dict[str, Any]:
        code = _clean(code, 8).upper()
        try:
            qty_milli = int(round(float(qty) * 1000))
        except (TypeError, ValueError):
            raise PosError(400, "qty", "Say how much you want.")
        if not 1 <= qty_milli <= 1_000_000:
            raise PosError(400, "qty", "Say how much you want.")
        self._expire()
        now = self.clock()
        iso = now.isoformat()
        with self.store._tx() as conn:
            group = conn.execute("SELECT * FROM pos_group_buys WHERE code = ?", (code,)).fetchone()
            if group is None:
                raise PosError(404, "group", "No group with this code.")
            if group["status"] not in ("open", "reached"):
                raise PosError(409, "closed", "This group has closed.")
            if self.store._business_row(conn, group["business_id"])["owner_user_id"] == user:
                raise PosError(409, "own", "This is your own shop.")
            count = conn.execute("SELECT COUNT(*) AS n FROM pos_group_buy_members WHERE group_id = ?",
                                 (group["id"],)).fetchone()["n"]
            mine = conn.execute("SELECT * FROM pos_group_buy_members WHERE group_id = ? AND user = ?",
                                (group["id"], user)).fetchone()
            if mine is None and count >= MAX_MEMBERS:
                raise PosError(409, "full", "This group is full.")
            if mine is not None and mine["deal_id"]:
                raise PosError(409, "joined", "You already have the group price. Order it from the shop.")
            conn.execute("INSERT OR REPLACE INTO pos_group_buy_members (group_id, user, qty_milli, joined_at)"
                         " VALUES (?,?,?,?)", (group["id"], user, qty_milli, mine["joined_at"] if mine else iso))
            total = conn.execute("SELECT SUM(qty_milli) AS q FROM pos_group_buy_members WHERE group_id = ?",
                                 (group["id"],)).fetchone()["q"] or 0
            reached_now = group["status"] == "open" and total >= group["target_qty_milli"]
            if reached_now or group["status"] == "reached":
                conn.execute("UPDATE pos_group_buys SET status = 'reached', updated_at = ? WHERE id = ?", (iso, group["id"]))
                members = conn.execute("SELECT * FROM pos_group_buy_members WHERE group_id = ? AND deal_id = ''",
                                       (group["id"],)).fetchall()
                expires = (now + timedelta(hours=DEAL_HOURS)).isoformat()
                for m in members:  # each member's OWN agreed price, used on their own order
                    bid = f"brg_{uuid.uuid4().hex[:16]}"
                    conn.execute("INSERT INTO pos_bargains (id, business_id, product_id, name, customer_user, qty_milli,"
                                 " list_paise, offer_paise, deal_paise, status, decided_by, note, created_at, updated_at,"
                                 " expires_at) VALUES (?,?,?,?,?,?,?,?,?,'accepted','rules',?,?,?,?)",
                                 (bid, group["business_id"], group["product_id"], group["name"], m["user"], m["qty_milli"],
                                  group["list_paise"], group["deal_paise"], group["deal_paise"], f"group {group['code']}",
                                  iso, iso, expires))
                    conn.execute("UPDATE pos_group_buy_members SET deal_id = ? WHERE group_id = ? AND user = ?",
                                 (bid, group["id"], m["user"]))
                told = [m["user"] for m in members]
            else:
                told = []
        for person in told:
            self._push(person, f"👨‍👩‍👧 కలిసి కొనుగోలు పూర్తయింది · Group price reached: {group['name']}",
                       f"₹{group['deal_paise'] / 100:,.0f} — ఇప్పుడే ఆర్డర్ చేయండి · Order now (24 h)",
                       f"/order-desk?code=ASKODOX-ORDER:{group['business_id']}", f"grp:{group['id']}:{person}")
        return self.view(user, code)

    def view(self, user: str, code: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            group = conn.execute("SELECT * FROM pos_group_buys WHERE code = ?", (_clean(code, 8).upper(),)).fetchone()
            if group is None:
                raise PosError(404, "group", "No group with this code.")
            return self._view(conn, group, user)

    def mine(self, user: str) -> Dict[str, Any]:
        self._expire()
        with self.store._connect() as conn:
            rows = conn.execute("SELECT g.* FROM pos_group_buys g JOIN pos_group_buy_members m ON m.group_id = g.id"
                                " WHERE m.user = ? ORDER BY g.created_at DESC LIMIT 30", (user,)).fetchall()
            return {"groups": [self._view(conn, g, user) for g in rows]}

    def leave(self, user: str, code: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            group = conn.execute("SELECT * FROM pos_group_buys WHERE code = ?", (_clean(code, 8).upper(),)).fetchone()
            if group is None:
                raise PosError(404, "group", "No group with this code.")
            mine = conn.execute("SELECT * FROM pos_group_buy_members WHERE group_id = ? AND user = ?",
                                (group["id"], user)).fetchone()
            if mine is None:
                raise PosError(404, "group", "You are not in this group.")
            if mine["deal_id"]:
                raise PosError(409, "joined", "You already have the group price.")
            conn.execute("DELETE FROM pos_group_buy_members WHERE group_id = ? AND user = ?", (group["id"], user))
        return {"left": True}

    # ------------------------------------------------------------------ helpers
    def _item(self, conn, business_id: str, product_id: str):
        item = conn.execute("SELECT * FROM pos_products WHERE id = ? AND business_id = ? AND active = 1",
                            (product_id, business_id)).fetchone()
        if item is None or int(item["price_paise"] or 0) <= 0:
            raise PosError(404, "item", "This item is not on the shop's menu with a price.")
        return item

    def _expire(self) -> None:
        now = self.clock().isoformat()
        with self.store._connect() as conn:
            look_first.update(conn, "pos_group_buys", "status = 'expired', updated_at = ?", (now,),
                              "status = 'open' AND closes_at < ?", (now,))

    def _view(self, conn, group, user: str) -> Dict[str, Any]:
        members = conn.execute("SELECT * FROM pos_group_buy_members WHERE group_id = ?", (group["id"],)).fetchall()
        total = sum(m["qty_milli"] for m in members)
        mine = next((m for m in members if m["user"] == user), None)
        shop = self.store._business_row(conn, group["business_id"])["name"]
        return {"code": group["code"], "business_id": group["business_id"], "shop": shop,
                "product_id": group["product_id"], "name": group["name"], "status": group["status"],
                "target": group["target_qty_milli"] / 1000, "total": total / 1000, "members": len(members),
                "list_paise": group["list_paise"], "deal_paise": group["deal_paise"], "closes_at": group["closes_at"],
                "my_qty": (mine["qty_milli"] / 1000) if mine else 0, "my_deal_id": mine["deal_id"] if mine else "",
                "starter": group["starter"] == user,
                "share_te": f"ASKODOX లో కలిసి కొందాం: {shop} లో {group['name']} — {group['target_qty_milli'] / 1000:g} అయితే"
                            f" ₹{group['deal_paise'] / 100:,.0f} ఒక్కోటి. కోడ్ {group['code']}",
                "share_en": f"Let's buy together on ASKODOX: {group['name']} at {shop} -- ₹{group['deal_paise'] / 100:,.0f}"
                            f" each once we reach {group['target_qty_milli'] / 1000:g}. Code {group['code']}"}

    def _push(self, user: str, title: str, body: str, route: str, key: str) -> None:
        if not user or self.notify is None:
            return
        try:
            self.notify(user, title, body, route, key)
        except Exception:
            pass
