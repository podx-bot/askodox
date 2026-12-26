"""After the yes, by talk (owner 2026-12-26: "till the customer says it was good"): what the customer says about their own running order is
written by the SAME services the order page uses -- never a second copy of their rules, never a word that money has come."""
from __future__ import annotations

from typing import Any

from app.services.pos_store import PosError
from app.services.shop_changes import bump


class After:
    def __init__(self, desk: Any, change: Any, fair: Any, user: str) -> None:
        self.desk, self.change, self.fair, self.user = desk, change, fair, user

    def view(self, order: str) -> dict[str, Any]:
        return self.desk.view_mine(self.user, order)

    def _shop(self, order: str) -> None:
        bump(self.view(order)["business_id"])

    def how(self, order: str, choice: str) -> None:
        self.desk.set_pay_choice(self.user, order, choice)

    def note(self, order: str, paise: int) -> None:
        self.change.note(order, paise, self.user)
        self._shop(order)

    def paid(self, order: str) -> None:
        self.desk.said_paid(self.user, order)

    def came(self, order: str) -> None:
        self.desk.received_mine(self.user, order)

    def rate(self, order: str, stars: int) -> None:
        self.desk.ratings.rate(self.user, order, stars, {})

    def trouble(self, order: str, kind: str, products: list[str], words: str) -> dict[str, Any]:
        """-> the case as it stands: an offer by the shop's own rule, or the shop was asked."""
        lines: list[int] = []
        if products:
            invoice = (self.view(order).get("invoice") or {}).get("id") or ""
            with self.desk.store._connect() as conn:
                lines = [r["line_no"] for r in conn.execute("SELECT line_no, product_id FROM pos_invoice_lines WHERE invoice_id = ?", (invoice,)) if r["product_id"] in products]
        cases = self.fair.report(order, kind, lines=lines, note=words, customer=self.user)["cases"]
        self._shop(order)
        return cases[-1] if cases else {}

    def answer(self, order: str, answer: str, amount_paise: int = 0) -> None:
        case = next((c for c in self.fair.view(order, self.user)["cases"] if c["status"] == "offered"), None)
        if case is None:
            raise PosError(409, "fair_closed", "There is no offer of the shop to answer now.")
        self.fair.answer(order, case["id"], answer, case["offer_paise"], amount_paise, self.user)
        self._shop(order)

