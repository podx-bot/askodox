"""Demo test of the chat cards (design agents-chat-first section 13): the real app in Chrome, one card after another,
and after every yes the TEST server's own books are read back.

  python tool/skill_cards_demo/run.py --web http://127.0.0.1:8080 --api http://127.0.0.1:8765 --secret <s> --out out/ [--only dues,day]
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import time
import traceback
from datetime import date

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from browser import App  # noqa: E402
from seed import OWNER, RIDER, seed  # noqa: E402

YES, EDIT, NO = "అవును", "సరిచెయ్యి", "కాదు"


def eq(got, want, what: str) -> None:
    assert got == want, f"{what}: got {got}, expected {want}"


class Cards:
    def __init__(self, a: App, w: dict):
        self.a, self.c, self.b, self.items = a, w["call"], w["b"], w["items"]

    def _due(self, name: str) -> int:
        return next((p["due_paise"] for p in self.c("GET", self.b + "/dues")["people"] if p["name"] == name), 0)

    def _stock(self, pid: str) -> int:
        return next(p for p in self._products() if p["id"] == pid)["stock_milli"]

    def _products(self) -> list:
        d = self.c("GET", self.b + "/products")
        return d if isinstance(d, list) else d.get("products") or d.get("items")

    def bill(self):
        n = self.c("GET", f"{self.b}/day/{date.today()}")["invoices"]
        self.a.say("2 టీ, 1 ఇడ్లీ", "shop_new_bill")
        self.a.has("టీ", "₹50")
        yield "card"
        self.a.tap(YES, "button")
        time.sleep(8)
        yield "done"
        eq(self.c("GET", f"{self.b}/day/{date.today()}")["invoices"], n + 1, "bills today")

    def items_(self):
        self.a.say("ఉప్మా 40, పూరి 45", "shop_items")
        self.a.has("ఉప్మా", "పూరి")
        yield "card"
        self.a.tap(YES, "button", wait=3)
        yield "done"
        have = {p["name"]: p["price_paise"] for p in self._products()}
        eq((have.get("ఉప్మా"), have.get("పూరి")), (4000, 4500), "new items")

    def prices(self):
        self.a.say("అన్నీ 10% పెంచు", "shop_prices")
        self.a.has("₹60", "₹66")
        yield "card"
        self.a.tap(YES, "button", wait=3)
        yield "done"
        eq(next(p for p in self._products() if p["name"] == "మసాలా దోశ")["price_paise"], 6600, "dosa rate")

    def stock(self):
        before = self._stock(self.items["టీ"])
        self.a.say("20 టీ వచ్చాయి", "shop_stock_in")
        self.a.has("టీ", "20")
        yield "card"
        self.a.tap(YES, "button", wait=3)
        yield "done"
        eq(self._stock(self.items["టీ"]) - before, 20000, "tea stock added")

    def dues(self):
        before = self._due("Raju")
        self.a.say("రాజు 100 ఫోన్‌పే చేశాడు", "shop_dues")
        self.a.has("Raju", "₹100")
        yield "card"
        self.a.tap(YES, "button", wait=3)
        self.a.has("₹200")
        yield "done"
        eq(before - self._due("Raju"), 10000, "due taken")

    def dues_no(self):
        before = self._due("Lakshmi")
        self.a.say("లక్ష్మి బాకీ ఇచ్చింది", "shop_dues")
        self.a.has("Lakshmi", "₹180")
        self.a.tap(NO, "button", wait=2)
        yield "done"
        eq(self._due("Lakshmi"), before, "కాదు writes nothing")

    def orders(self):
        self.a.say("ఆర్డర్లు చూపించు", "shop_orders")
        self.a.has("తీసుకోవాలా")
        yield "card"
        self.a.tap(YES, "button", wait=3)
        yield "taken"
        live = self.c("GET", self.b + "/desk/orders")["orders"]
        eq(sorted(o["stage"] for o in live).count("placed"), 1, "orders still new")
        self.a.tap(YES, "button", wait=3)  # the second new one
        eq([o for o in self.c("GET", self.b + "/desk/orders")["orders"] if o["stage"] == "placed"], [], "new orders left")
        for _ in range(8):  # every next step by yes, till nothing is asked
            if "ఇచ్చి ₹" in self.a.text():
                yield "money"
            if not self.a.find("ఆర్డర్లు లేవు") and self.a.find(YES, "button"):
                self.a.tap(YES, "button", wait=3)
        yield "done"
        live = self.c("GET", self.b + "/desk/orders")["orders"]
        eq([o["kind"] for o in live if o["kind"] == "takeaway"], [], "parcel order given, paid and closed")

    def send(self):
        self.a.say("గాంధీ రోడ్ కి టిఫిన్ పంపు, 150 తీసుకో", "shop_send")
        self.a.has("పంప")
        yield "card"
        self.a.tap(YES, "button", wait=4)
        yield "done"
        assert self.c("GET", "/api/me/delivery-jobs", RIDER), "the delivery person was not asked"

    def attendance(self):
        self.a.say("అందరూ వచ్చారు, కిరణ్ రాలేదు", "shop_attendance")
        self.a.has("Kiran", "రాలేదు")
        yield "card"
        self.a.tap(YES, "button", wait=4)
        yield "done"
        got = {p["name"]: (p["today"] or {}).get("status") for p in self.c("GET", self.b + "/attendance/today")["people"]}
        eq(got, {"Ravi": "P", "సుజాత": "P", "Kiran": "A", "రమేష్": "P"}, "attendance")

    def advance(self):
        self.a.say("రవికి 2000 అడ్వాన్స్ ఇచ్చాను", "shop_salary")
        self.a.has("Ravi", "₹2,000")
        yield "card"
        self.a.tap(YES, "button", wait=3)
        yield "done"
        eq(next(p for p in self.c("GET", self.b + "/salary")["people"] if p["name"] == "Ravi")["salary"]["advance_paise"], 200000, "advance")

    def salary(self):
        self.a.say("సుజాత జీతం ఇచ్చేశాను", "shop_salary")
        self.a.has("సుజాత", "₹")
        yield "card"
        self.a.tap(YES, "button", wait=3)
        yield "done"
        assert next(p for p in self.c("GET", self.b + "/salary")["people"] if p["name"] == "సుజాత")["paid"], "salary not written"

    def catalog(self):
        self.a.say("మెనూ ఫోటో నుండి ఐటమ్స్ పెట్టు", "shop_catalog_video")
        self.a.has("మెనూ / రేట్ల ఫోటో", "వెబ్‌సైట్")
        yield "card"

    def purchase(self):
        self.a.say("సరుకు కొన్నాను, బిల్లు ఎక్కించు", "shop_purchase_bill")
        time.sleep(2)
        yield "card"

    def day(self):
        self.a.say("ఈ రోజు లెక్క ముగించు", "shop_day")
        self.a.has("అమ్మకం", "డ్రాయర్")
        yield "card"
        self.a.tap(YES, "button", wait=4)
        yield "done"
        assert self.c("GET", f"{self.b}/day/{date.today()}").get("closed"), "the day is not closed"

    ALL = ["bill", "items_", "prices", "stock", "dues", "dues_no", "orders", "send", "attendance", "advance", "salary",
           "catalog", "purchase", "day"]


def main() -> int:
    ap = argparse.ArgumentParser()
    for k, d in (("web", "http://127.0.0.1:8080"), ("api", "http://127.0.0.1:8765"), ("secret", ""), ("out", "out"), ("only", "")):
        ap.add_argument("--" + k, default=d)
    o = ap.parse_args()
    os.makedirs(o.out, exist_ok=True)
    w = seed(o.api, o.secret)
    results = []
    a = App(o.web, o.api, o.secret, OWNER, "Manohar")
    a.start()
    if a.find("మూసేయి", "button"):
        a.tap("మూసేయి", "button")
    cards = Cards(a, w)
    for name in [n for n in Cards.ALL if not o.only or n in o.only.split(",")]:
        a.errors.clear()
        shots, err = [], ""
        try:
            for part in getattr(cards, name)():
                shots.append(f"{name}-{part}.png")
                a.shot(os.path.join(o.out, shots[-1]))
        except Exception as e:
            err = f"{e}" if isinstance(e, AssertionError) else traceback.format_exc()
            shots.append(f"{name}-FAIL.png")
            a.shot(os.path.join(o.out, shots[-1]))
        bad = [x for x in a.errors if "ERR_FAILED" not in x]
        results.append({"card": name, "ok": not err and not bad, "error": err, "console": bad, "shots": shots})
        print(("PASS " if not err and not bad else "FAIL ") + name, err[-700:], bad[:4], flush=True)
        if a.find("కొత్త చాట్", "button"):
            a.tap_xy("కొత్త చాట్")
    a.close()
    json.dump(results, open(os.path.join(o.out, "results.json"), "w"), ensure_ascii=False, indent=1)
    return 0 if all(r["ok"] for r in results) else 1


if __name__ == "__main__":
    sys.exit(main())
