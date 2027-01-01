"""After the yes, by talk (owner 2026-12-26: "till the customer says it was good"): what the customer says about their own running order is
written by the SAME services the order page uses -- never a second copy of their rules, never a word that money has come."""
from __future__ import annotations

from typing import Any

from app.services.pos_store import PosError
from app.services.shop_changes import bump


class After:
    def __init__(self, desk: Any, change: Any, fair: Any, user: str, care: Any = None) -> None:
        """care = order_care.OrderCare: a trouble then stays open until it is settled; without it only the shop's price-off is asked."""
        self.desk, self.change, self.fair, self.user, self.care = desk, change, fair, user, care
        self.said = ""  # what the customer says in this turn, set by the talk: the copy of a complaint holds their own words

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
        try:
            self.desk.said_paid(self.user, order)
        except PosError as error:
            if self.care is None or error.code != "stage":
                raise
            self.care.report(order, "paid", self.user, complaint=False)  # paid on arrival, or told after the order was turned down
            self._shop(order)

    def came(self, order: str) -> None:
        self.desk.received_mine(self.user, order)
        if self.care is not None:
            self.care.came(order, self.user)

    def rate(self, order: str, stars: int) -> None:
        self.desk.ratings.rate(self.user, order, stars, {})

    def trouble(self, order: str, kind: str, products: list[str], words: str) -> dict[str, Any]:
        """-> the case as it stands: an offer by the shop's own rule, or the shop was asked."""
        if self.care is not None:
            got = self.care.report(order, kind, self.user, words=words, products=products, said=self.said)
            self._shop(order)
            case = got["case"] or {}
            return {"cancelled": got["cancelled"], "care": case} if case.get("state") != "offer" else {"status": "offered", "offer_paise": case["paise"]}
        lines: list[int] = []
        if products:
            invoice = (self.view(order).get("invoice") or {}).get("id") or ""
            with self.desk.store._connect() as conn:
                lines = [r["line_no"] for r in conn.execute("SELECT line_no, product_id FROM pos_invoice_lines WHERE invoice_id = ?", (invoice,)) if r["product_id"] in products]
        cases = self.fair.report(order, kind, lines=lines, note=words, customer=self.user)["cases"]
        self._shop(order)
        return cases[-1] if cases else {}

    def answer(self, order: str, answer: str, amount_paise: int = 0) -> None:
        if self.care is not None:
            offer = next((c for c in self.view(order).get("care") or [] if c["state"] == "offer"), None)
            if offer:
                self.care.answer(offer["id"], self.user, answer, amount_paise=amount_paise, said=self.said)
            elif answer == "no":  # they want the goods taken back, and there is no offer to refuse
                self.care.take_back(order, self.user, said=self.said)
            else:
                raise PosError(409, "fair_closed", "There is no offer of the shop to answer now.")
            self._shop(order)
            return
        case = next((c for c in self.fair.view(order, self.user)["cases"] if c["status"] == "offered"), None)
        if case is None:
            raise PosError(409, "fair_closed", "There is no offer of the shop to answer now.")
        self.fair.answer(order, case["id"], answer, case["offer_paise"], amount_paise, self.user)
        self._shop(order)

    def settled(self, order: str, well: bool) -> None:
        """Is it all right now? To what the shop answered, gave back, or refused."""
        case = next((c for c in self.view(order).get("care") or [] if c["state"] in ("ok", "says", "gave", "no")), None)
        if self.care is None or case is None:
            raise PosError(409, "changed", "This changed. Look once more.")
        refused = case["state"] == "no"  # there the question is "should a person look?"
        self.care.answer(case["id"], self.user, "yes" if well != refused else "no", said=self.said)
        self._shop(order)

    def person(self, order: str, words: str) -> None:
        if self.care is None:
            raise PosError(409, "care_off", "This is not open for everybody yet. Call the shop.")
        self.care.person(order, self.user, words, self.said)
