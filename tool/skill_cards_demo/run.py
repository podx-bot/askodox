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


def until(app: App, read, want, what: str, wait: float = 12) -> None:
    """The phone answers the tap first and the server a moment later: read the books till they say so."""
    end = time.time() + wait
    while (got := read()) != want and time.time() < end:
        app.wait(0.5)
    eq(got, want, what)


class Cards:
    def __init__(self, a: App, w: dict):
        self.a, self.c, self.b, self.items, self.w = a, w["call"], w["b"], w["items"], w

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
        self.a.tap("క్యాష్", "button")
        self.a.wait(8)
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
        def new():
            return sum(o["stage"] == "placed" for o in self.c("GET", self.b + "/desk/orders")["orders"])
        until(self.a, new, 1, "orders still new")
        self.a.tap(YES, "button", wait=3)  # the second new one
        until(self.a, new, 0, "new orders left")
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
        self.a.has("గాంధీ రోడ్", "టిఫిన్", "₹150")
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
        self.a.wait(2)
        yield "card"

    def staff_bill(self):
        n = self.c("GET", f"{self.b}/day/{date.today()}")["invoices"]
        self.a.say("1 టీ", "shop_new_bill")
        self.a.has("టీ")
        yield "card"
        self.a.tap("క్యాష్", "button")
        self.a.wait(8)
        yield "done"
        until(self.a, lambda: self.c("GET", f"{self.b}/day/{date.today()}")["invoices"], n + 1, "the cashier's bill")

    def staff_own(self):
        self.a.say("హాజరు వేయి", "shop_attendance")
        self.a.wait(3)
        yield "card"

    def staff_no_salary(self):
        self.a.say("రవి జీతం ఎంత", "shop_salary")
        self.a.wait(3)
        yield "card"
        assert "₹10,000" not in self.a.text() and "Kiran" not in self.a.text(), "the cashier sees others' salaries"

    def day(self):
        self.a.say("ఈ రోజు లెక్క ముగించు", "shop_day")
        self.a.has("అమ్మకం", "డ్రాయర్")
        yield "card"
        self.a.tap(YES, "button", wait=4)
        yield "done"
        assert self.c("GET", f"{self.b}/day/{date.today()}").get("closed"), "the day is not closed"

    # Agent button -> its work -> the card opens in the chat, no page (words = what the tile says, what the card says).
    TILES = [("షాప్", "బిల్లు చేయి", "bill"), ("డబ్బు", "బాకీలు", "బాకీ"), ("స్టాఫ్", "ఈ రోజు హాజరు", "హాజరు"),
             ("మార్కెటింగ్", "నా షాప్ లింక్", "లింక్")]

    def buttons(self):
        for agent, tile, _ in self.TILES:
            self.a.tap_xy("పని ఎంచుకోండి")
            yield agent + "-agents"
            self.a.tap(agent, "button", wait=2, last=False)
            yield agent + "-work"
            self.a.tap(tile, "button", wait=4)
            yield agent + "-card"
            assert self.a.p.url.rstrip("/").endswith(("8080", "8090", "/#")), "a page opened instead of the card: " + self.a.p.url
            if self.a.find("కొత్త చాట్", "button"):
                self.a.tap_xy("కొత్త చాట్")

    # Owner's phone 2026-12-23: "బాకీలు చూపించు" was answered by the shop talk before the brain and opened the old page.
    TALK = [("బాకీలు చూపించు", "money.dues", "మొత్తం బాకీ"), ("ఈ రోజు హాజరు చూపించు", "staff.attendance", "Kiran"),
            ("జీతాలు చూపించు", "staff.salary", "Ravi"), ("ఆర్డర్లు చూపించు", "orders.incoming", "ఆర్డర్")]

    def _in_chat(self):
        assert self.a.p.url.rstrip("/").endswith(("8080", "8090", "/#")), "a page opened instead of the card: " + self.a.p.url
        if self.a.find("కొత్త చాట్", "button"):
            self.a.tap_xy("కొత్త చాట్")

    def talk(self):
        for words, page, want in self.TALK:
            self.a.say_talk(words, page)
            self.a.has(want)
            yield page
            self._in_chat()

    def action(self):
        self.a.say_action("స్టాక్ ఎంత ఉంది", "shop_stock_in", "/my-shop/stock")
        self.a.wait(2)
        yield "card"
        self._in_chat()

    def offer(self):
        self.a.say("ఆఫర్ అందరికీ పంపు", "send_offer")
        self.a.has("2 మందికి పంపనా", wait=20)  # needs day_server.py after 9 pm
        yield "card"
        before = len(self.c("GET", "/api/notices/mine")["notices"])
        self.a.tap(YES, "button", wait=4)
        yield "done"
        eq(len(self.c("GET", "/api/notices/mine")["notices"]), before + 1, "offers sent")

    def link(self):
        self.a.say("నా షాప్ లింక్ ఇవ్వు", "shop_link")
        self.a.has("askodox.com/s/", "తయారు చేయనా")
        yield "card"
        self.a.tap(YES, "button", wait=3)
        self.a.has("పంపనా")
        yield "done"
        assert self.c("GET", self.b + "/link")["link"]["enabled"], "the link was not made"

    def post(self):
        self.a.say("సంక్రాంతి శుభాకాంక్షలు పోస్ట్ పెట్టు", "shop_post")
        self.a.has("సంక్రాంతి శుభాకాంక్షలు", "పోస్ట్ చేయనా")
        yield "card"
        self.a.tap(YES, "button", wait=4)
        self.a.has("పోస్ట్ అయింది")
        yield "done"
        assert any(c[1].endswith("/posts") and c[3] == 200 for c in self.a.calls), "no post reached the server"

    def customers(self):
        self.a.say("రమణ 9876501234 కస్టమర్ గా చేర్చు", "shop_customers")
        self.a.has("రమణ", "9876501234")
        yield "card"
        self.a.tap(YES, "button", wait=3)
        yield "done"
        names = [c["name"] for c in self.c("GET", self.b + "/customers")["customers"]]
        eq(names.count("రమణ"), 1, "customer added")
        if self.a.find("సార్లు కొన్నారు"):  # then the ones who already ordered, one by one
            yield "next"

    def find(self):
        self.a.say("ఇడ్లీ స్టాక్ ఎంత ఉంది", "shop_find")
        self.a.has("ఇడ్లీ:", "ఉన్నాయి")
        assert "కెమెరా ర్యాక్" not in self.a.text(), "talks of racks in a shop with no rack camera"
        yield "card"

    def count(self):
        self.a.say("ఫోటో తీసి ఇడ్లీ లెక్కపెట్టు", "shop_count")
        self.a.has("ఇడ్లీ అన్నీ కనిపించేలా")
        yield "card"
        with self.a.page.expect_file_chooser(timeout=15000) as fc:
            self.a.tap("గ్యాలరీ నుండి", "button")
        fc.value.set_files(os.path.join(os.path.dirname(os.path.abspath(__file__)), "shelf.jpg"))
        self.a.has("స్టాక్ 12 గా పెట్టనా", wait=20)
        yield "counted"
        self.a.tap(YES, "button", wait=3)
        yield "done"
        until(self.a, lambda: self._stock(self.items["ఇడ్లీ"]), 12000, "idli stock")

    def _camera(self) -> list:
        return [i for i in self.c("GET", self.b + "/camera-jobs")["items"] if i["status"] in ("open", "going")]

    def camera(self):
        eq(len(self._camera()), 1, "work the camera found")
        self.a.say("ఈ రోజు కెమెరాలు ఏం చూశాయి", "camera_today")
        self.a.has("సరుకు వచ్చింది", "ఈ పని అయిందా")
        yield "card"
        self.a.tap(YES, "button", wait=3)
        yield "done"
        until(self.a, lambda: len(self._camera()), 0, "work left")

    def camera_people(self):
        self.a.say("కెమెరా పనులు స్టాఫ్‌కి ఇవ్వు", "camera_people")
        self.a.has("ఇలా ఇవ్వనా", "సుజాత")
        yield "card"
        self.a.tap(EDIT, "button")
        yield "change"
        self.a.tap("బిల్లు / కౌంటర్", "button")
        self.a.tap(YES, "button", wait=3)
        yield "done"
        until(self.a, lambda: sum(len(p["jobs"]) for p in self.c("GET", self.b + "/camera-jobs")["people"]), 1, "jobs given")

    def side(self):
        self.a.say("మా షాప్ లో అమ్మకాలు ఎలా పెంచాలి")
        eq([x for x in self.a.asked["capabilities"] if x in ("seller_mode", "buyer_mode", "skill_cards")].count("buyer_mode"), 0, "side sent")
        assert {"seller_mode", "skill_cards"} <= set(self.a.asked["capabilities"]), self.a.asked["capabilities"]
        yield "said"

    ALL = ["side", "buttons", "talk", "action", "bill", "items_", "prices", "stock", "dues", "dues_no", "orders", "send", "attendance", "advance", "salary",
           "catalog", "purchase", "offer", "link", "post", "customers", "find", "count", "camera", "camera_people", "day"]


def main() -> int:
    ap = argparse.ArgumentParser()
    for k, d in (("web", "http://127.0.0.1:8080"), ("api", "http://127.0.0.1:8765"), ("secret", ""), ("out", "out"), ("only", "")):
        ap.add_argument("--" + k, default=d)
    o = ap.parse_args()
    os.makedirs(o.out, exist_ok=True)
    w = seed(o.api, o.secret)
    results = []
    def phone(who: str, name: str) -> App:
        app = App(o.web, o.api, o.secret, who, name)
        app.start()
        if app.find("మూసేయి", "button"):
            app.tap("మూసేయి", "button")
        return app

    want = [n for n in ["staff_bill", "staff_own", "staff_no_salary", *Cards.ALL] if not o.only or n in o.only.split(",")]
    who, a = "", None
    for name in want:
        need = "7000002222" if name.startswith("staff_") else OWNER  # the cashier's own phone first, then the owner's
        if need != who:
            if a:
                a.close()
            who, a = need, phone(need, "Manohar" if need == OWNER else "Sujatha")
            cards = Cards(a, w)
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
