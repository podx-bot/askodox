"""Quick bill -> REAL bill (owner 2026-11-15: "the calculator bill must become a proper bill: item, rate, GST only if
the shop has GST, advance and pending").

The person says / types lines ("toor dal quarter kilo 30, cashew half kilo 500 ...") plus an advance. This turns them
into a real POS invoice through ``PosStore.create_invoice`` (same numbering, GST rules, idempotency and audit as the
counter):

* every line is a catalogue item of the shop (found by name, else created once), billed at the amount the person gave
  (a price override that only an owner / manager may make; other roles must use the item's own price);
* GST appears only when the shop is registered: the rate is the shop's own choice for the batch (``rate_bp``), never
  guessed;
* ``advance_paise`` is what was already paid; the rest is the pending balance, put on the named customer's credit
  (found by phone, else created). Nothing is held by ASKODOX.
"""
from __future__ import annotations

import re
from typing import Any, Dict, List

from app.services.account_identity import phone_key
from app.services.pos_bills import PosBills, mode_of, pay_choice
from app.services.pos_store import PosError, PosStore, _clean


# An amount with no item ("55, cash"): one quiet item per GST rate carries all of them (price typed each time), so the
# shop's menu never fills with "Item 1", "Item 2" (owner 2026-12-16, number pad). Never on a menu or a tile.
AMOUNT_ONLY = re.compile(r"^Amount( \d+(\.\d+)?%)?$")


def amount_name(rate_bp: int) -> str:
    return f"Amount {rate_bp / 100:g}%" if rate_bp else "Amount"


class PosQuickBill:
    def __init__(self, store: PosStore) -> None:
        self.store = store

    def _customer(self, business_id: str, user: str, data: Dict[str, Any]) -> str:
        if data.get("customer_id"):
            return str(data["customer_id"])
        name = _clean(data.get("name"), 80)
        phone = _clean(data.get("phone"), 20)
        key = phone_key(phone)
        if len(key) >= 10:
            with self.store._connect() as conn:
                for row in conn.execute("SELECT id, phone FROM pos_customers WHERE business_id = ?", (business_id,)):
                    if phone_key(row["phone"]) == key:
                        return row["id"]
        if not name and len(key) < 10:
            raise PosError(400, "customer", "Pending balance needs the customer's name or phone number.")
        return self.store.add_customer(business_id, user, {"name": name or f"Customer {key[-4:]}", "phone": phone,
                                                           "client_txn_id": f"{str(data.get('client_txn_id') or '')[:60]}-who"
                                                           if data.get("client_txn_id") else ""})["id"]

    def _amount_item(self, business_id: str, user: str, rate_bp: int) -> Any:
        """The quiet item for an amount with no name; the first bill makes it, whoever is billing."""
        name = amount_name(rate_bp)
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_products WHERE business_id = ? AND active = 1 AND name = ?",
                               (business_id, name)).fetchone()
            owner = str(self.store._business_row(conn, business_id)["owner_user_id"])
        if row is not None:
            return row
        made = self.store.add_product(business_id, owner, {"name": name, "unit": "pcs", "ask_price": True, "price_paise": 0,
                                                           "rate_bp": rate_bp, "price_includes_tax": True})
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_products SET channel = 'pos' WHERE id = ?", (made["id"],))  # never listed online
            return conn.execute("SELECT * FROM pos_products WHERE id = ?", (made["id"],)).fetchone()

    def make(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        txn = _clean(data.get("client_txn_id"), 64)
        if len(txn) < 8:
            raise PosError(400, "client_txn_id", "client_txn_id (8-64 characters) is required.")
        raw_lines = list(data.get("lines") or [])
        if not raw_lines or len(raw_lines) > 100:
            raise PosError(400, "lines", "Add 1-100 lines.")
        rate_bp = int(data.get("rate_bp") or 0)
        with self.store._connect() as conn:
            role = self.store._require(conn, business_id, user, "sell")
            can_override = "price_override" in self.store.permissions_of(conn, business_id, user, role)  # the owner's tick counts
        lines: List[Dict[str, Any]] = []
        total = 0
        for index, raw in enumerate(raw_lines, start=1):
            name = _clean(raw.get("name"), 80)
            amount = int(raw.get("amount_paise") or 0)
            item_no = int(raw.get("item_no") or 0)
            count = int(raw.get("count") or 0)
            found = None
            with self.store._connect() as conn:
                if item_no > 0:
                    # Billed by the item's NUMBER on the menu ("3 two"): the menu's own name and price.
                    PosBills.number_items(conn, business_id)
                    found = conn.execute("SELECT * FROM pos_products WHERE business_id = ? AND"
                                         " active = 1 AND item_no = ?", (business_id, item_no)).fetchone()
                    if found is None:
                        raise PosError(400, "item_no", f"Line {index}: there is no item number {item_no} on the menu.")
                    name = found["name"]
                elif name:
                    found = conn.execute("SELECT * FROM pos_products WHERE business_id = ? AND"
                                         " active = 1 AND lower(name) = lower(?)", (business_id, name)).fetchone()
            if not name and amount > 0:
                found = self._amount_item(business_id, user, rate_bp)
                name = found["name"]
            name = name or f"Item {index}"
            if found is not None and count > 0 and amount <= 0:
                amount = found["price_paise"] * count  # "3 two" -> two at the menu price
            if amount <= 0:
                raise PosError(400, "amount", f"Line {index}: enter the amount.")
            if found is not None and count > 1 and amount == found["price_paise"] * count:
                lines.append({"product_id": found["id"], "qty_milli": count * 1000})
                total += amount
                continue
            # Weighed line (today's rate x weight in kg): billed as quantity x rate when the typed total agrees with it;
            # a total typed over by hand is billed as one lump (qty 1) at that amount, as before.
            qty_milli = int(raw.get("qty_milli") or 0)
            rate = int(raw.get("rate_paise") or 0)
            weighed = qty_milli > 0 and rate > 0 and abs(qty_milli * rate // 1000 - amount) <= max(1, amount // 100)
            if weighed:
                amount = qty_milli * rate // 1000
            if found is None:
                made = self.store.add_product(business_id, user, {"name": name, "unit": "kg" if weighed else "pcs",
                                                                  "price_paise": rate if weighed else amount,
                                                                  "rate_bp": rate_bp, "price_includes_tax": True})
                product_id, listed = made["id"], (rate if weighed else amount)
            else:
                product_id, listed = found["id"], found["price_paise"]
            line: Dict[str, Any] = {"product_id": product_id, "qty_milli": qty_milli if weighed else 1000}
            unit_price = rate if weighed else amount
            asks = found is not None and "ask_price" in found.keys() and bool(found["ask_price"])
            if unit_price != listed:
                # An "ask the price" item has no fixed price: the price typed for this sale is the price (owner
                # 2026-12-04), not an override of a set one.
                if not can_override and not asks:
                    raise PosError(403, "price_override", f"Line {index}: only a manager / owner can bill {name} at a different price.")
                line["unit_price_paise"] = unit_price
            lines.append(line)
            total += amount
        advance = max(0, int(data.get("advance_paise") or 0))
        payments: List[Dict[str, Any]] = []
        customer_id = None
        method, app = pay_choice(data.get("method"))
        cash_part = max(0, int(data.get("cash_paise") or 0))
        online_part = max(0, int(data.get("online_paise") or 0))
        if cash_part or online_part:
            # Owner 2026-11-17: one bill paid partly in cash and partly online; what is left is "baaki" (due).
            if cash_part + online_part > total:
                raise PosError(400, "advance", "Cash + online is more than the bill total.")
            if cash_part:
                payments.append({"method": "cash", "amount_paise": cash_part})
            if online_part:
                payments.append({"method": "upi", "amount_paise": online_part})
            method, app, advance = ("upi" if online_part else "cash"), (app if online_part else ""), cash_part + online_part
        elif advance:
            payments.append({"method": method, "amount_paise": min(advance, total)})
        revise_of = _clean(data.get("revise_of"), 60)
        old_number = ""
        if revise_of:
            with self.store._connect() as conn:
                old = conn.execute("SELECT number, status FROM pos_invoices WHERE id = ? AND business_id = ?",
                                   (revise_of, business_id)).fetchone()
                # Said again after a lost answer: the new bill is there and the old one is cancelled already.
                again = conn.execute("SELECT 1 FROM pos_invoices WHERE business_id = ? AND client_txn_id = ?",
                                     (business_id, txn)).fetchone()
            if old is None or (old["status"] != "issued" and not again):
                raise PosError(409, "revise", "That bill cannot be changed (not found or already cancelled).")
            old_number = old["number"]
        # GST can make the bill a little more or less than the typed total: the pending balance is whatever is left.
        notes = _clean(data.get("notes"), 200)
        if old_number:
            notes = _clean(f"సవరించిన బిల్ ({old_number} బదులు) {notes}", 200)
        invoice_data: Dict[str, Any] = {"lines": lines, "payments": payments, "client_txn_id": txn, "notes": notes}
        if data.get("way") and data.get("took_ms"):
            invoice_data.update(way=data["way"], took_ms=data["took_ms"])  # counter camera P0 timing, never checked
        has_customer = any(data.get(k) for k in ("customer_id", "name", "phone"))
        if has_customer:
            customer_id = self._customer(business_id, user, data)
            invoice_data["customer_id"] = customer_id
        if not payments and not has_customer:
            raise PosError(400, "payment", "Say how much was paid (advance), or give the customer for a pending bill.")
        try:
            result = self.store.create_invoice(business_id, user, invoice_data)
        except PosError as error:
            if error.code == "payment" and "more than the bill" in error.message:
                raise PosError(400, "advance", "The advance is more than the bill total.") from error
            raise
        if app and result.get("id"):
            PosBills(self.store).tag_app(result["id"], app)
        if revise_of and result.get("id"):
            # The new bill is made first; only then the old one is cancelled (same day only -- GST rule), so a failure
            # never leaves the customer without a bill.
            try:
                if old["status"] == "issued":
                    self.store.cancel_invoice(business_id, user, revise_of, f"revised -> {result.get('number', '')}")
                result["revised_from"] = old_number
            except PosError as error:
                result["revise_note"] = error.message
        result["pay_mode"] = mode_of(method, app) if advance else ""
        result["pending_paise"] = int(result.get("balance_paise") or 0)
        result["advance_paise"] = int(result.get("paid_paise") or 0)
        return result
