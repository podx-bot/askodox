"""EVERY KIT FROM THE INSIDE (owner 2026-12-29: "check every attribute, every option, every feature with demo shops for all
business kits; does the courier go, does home delivery and pickup work, cash, demo UPI").

One demo shop per sub-category on a TEST server, over real HTTP, and nothing is only "opened": every answer is saved and
read back, every order is walked to its end and the money is added up.

  ready list (every item, its unit) -> new item without a unit -> units and ready packs -> rates by quantity -> size charts
  -> every detail x every ready answer -> counter bill of a pack and of a rate -> demo UPI (QR, message, matched, bill)
  -> pickup with cash -> pickup with UPI -> home delivery (our own person, cash at the door) -> courier with its number
  -> return -> what is not this shop's must NOT be shown (size charts in a chicken shop ...)

No real money, no real courier, no real message. Refuses the live server (world.World).
  python tool/demo_world/inner_pages.py --base http://127.0.0.1:8765 --secret <SESSION_TOKEN_SECRET> --out inner.json [--only a,b]
"""
from __future__ import annotations

import argparse
import json
import time
from typing import Any, Dict, List

from world import SkipKit, StepFail, World, _id, first_id, ok, phone_for

from app.services import business_kit, kit_items

TELUGU = range(0x0C00, 0x0C80)


def say(cond: Any, words: str) -> None:
    if not cond:
        raise StepFail(words)


def telugu(text: Any) -> bool:
    return any(ord(c) in TELUGU for c in str(text or ""))


def _photo() -> str:
    import base64
    import io

    from PIL import Image

    out = io.BytesIO()
    Image.linear_gradient("L").resize((640, 480)).convert("RGB").save(out, "JPEG")
    return base64.b64encode(out.getvalue()).decode()


PHOTO = _photo()
SHOPS: Dict[str, Dict[str, str]] = {}  # kind -> its demo shop, for the phone pages (test/look/kit_pages_test.dart)


def run(w: World, n: int, cat: Dict[str, Any], sub: Dict[str, Any]) -> None:
    w.kit = f"{cat['key']}/{sub['key']}"
    owner, rider, buyer = (phone_for(5_000_000 + n * 10 + i) for i in (1, 3, 4))
    goods = "1" in sub["flows"] and kit_items._row(sub)["way"] not in ("service", "repair", "quote")
    biz = w.step("shop: made", lambda: first_id(ok(w.call("POST", "/api/pos/businesses", owner, json={
        "name": f"Demo {sub['en']}"[:60], "state_code": "37", "template": sub["kind"]}))), need=True)
    B = f"/api/pos/businesses/{biz}"
    w.step("shop: kind picked", lambda: ok(w.call("PUT", f"/api/shops/{biz}/profile", owner, json={
        "category": cat["key"], "subcategory": sub["key"], "address": "Main road, Vuyyuru"})), need=True)
    forms = w.step("forms: come with the shop", lambda: ok(w.call("GET", B, owner))["kit"]["forms"], need=True)

    def fit() -> None:
        say(forms["units"] and forms["example"].get("te"), "no units / example")
        say(all(telugu(forms["unit_words"][u]["te"]) for u in forms["units"]), "a unit without Telugu")
        say(bool(forms["charts"]) == (sub["key"] in kit_items.CHART_SUBS), "size charts in the wrong shop")
        say("serial" not in forms["boxes"] or kit_items._row(sub)["way"] in ("device", "vehicle"), "IMEI box in the wrong shop")
    w.step("forms: only what fits this shop", fit)

    cata = w.step("ready list: opens", lambda: ok(w.call("GET", f"{B}/catalogue", owner)), need=True)
    own = [i for c in cata["categories"] if c["key"] == f"kit_{sub['key']}" for i in c["items"]] or \
          [i for c in cata["categories"] for i in c["items"]]

    def every_item() -> List[Dict[str, Any]]:
        say(len(own) >= 5, f"only {len(own)} ready items")
        for i in own:
            say(telugu(i["name"]["te"]), f"{i['name']['en']} has no Telugu name")
        got = ok(w.call("POST", f"{B}/catalogue/import", owner, json={"items": [
            {"item_key": i["key"], "price_paise": 10_000, "size": (i.get("sizes") or [None])[0]} for i in own[:200]]}))
        say(len(got["added"]) == min(len(own), 200), f"added {len(got['added'])} of {len(own)}: {got['skipped'][:3]}")
        have = {p["id"]: p for p in ok(w.call("GET", f"{B}/products", owner, ))["products"]}
        rows = [have[a["id"]] for a in got["added"] if a["id"] in have]
        say(len(rows) == len(got["added"]), "an added item is not in the shop's items")
        for spec, row in zip(own, rows):
            say(row["unit"] == spec["pos_unit"], f"{row['name']}: unit {row['unit']}, ready list said {spec['pos_unit']}")
        return rows
    items = w.step("ready list: every item added in its own unit", every_item) or []

    def no_unit() -> Dict[str, Any]:
        p = ok(w.call("POST", f"{B}/products", owner, json={"name": "Demo new thing", "price_paise": 2_000, "track_stock": goods}))
        say(p["unit"] == forms["units"][0], f"starts as {p['unit']}, this shop sells by {forms['units'][0]}")
        return p
    item = w.step("new item: starts with this shop's unit", no_unit, need=True)
    pid, unit = item["id"], item["unit"]
    SHOPS[sub["key"]] = {"shop": biz, "item": (items[0] if items else item)["id"], "en": sub["en"], "te": sub["te"],
                         "token": w.h(owner)["Authorization"].split()[1]}
    if goods:
        w.step("stock: 5000 in", lambda: ok(w.call("POST", f"{B}/stock", owner, json={
            "product_id": pid, "kind": "purchase", "qty_milli": 5_000_000, "reason": "demo"})))

    # ---- how it is sold: every unit of this shop, every ready pack of that unit
    def every_unit() -> None:
        for u in forms["units"]:
            p = ok(w.call("PATCH", f"{B}/products/{pid}", owner, json={"unit": u}))
            say(p["unit"] == u, f"{u} not saved")
            for pack in forms["packs"].get(u) or []:
                if pack["name"] == u:
                    raise StepFail(f"pack {pack['name']} is the unit itself")
                ok(w.call("PUT", f"{B}/products/{pid}/packs", owner, json={"name": pack["name"], "factor_milli": pack["factor_milli"]}))
            saved = {k["name"]: k["factor_milli"] for k in ok(w.call("GET", f"{B}/products/{pid}", owner)).get("packs") or []}
            for pack in forms["packs"].get(u) or []:
                say(saved.get(pack["name"]) == pack["factor_milli"], f"{u} / {pack['name']} not kept: {saved}")
                say(telugu(pack["te"]) or pack["te"][0].isdigit(), f"{pack['name']} without Telugu")
                ok(w.call("PUT", f"{B}/products/{pid}/packs", owner, json={"name": pack["name"], "remove": True}))
        ok(w.call("PATCH", f"{B}/products/{pid}", owner, json={"unit": unit}))
    w.step("units: every unit and every ready pack", every_unit)

    pack = next((p for p in forms["packs"].get(unit) or [] if p["factor_milli"] % 1000 == 0 and p["factor_milli"] > 1000), None)
    if pack:
        def pack_bill() -> None:
            ok(w.call("PUT", f"{B}/products/{pid}/packs", owner, json={"name": pack["name"], "factor_milli": pack["factor_milli"]}))
            inv = ok(w.call("POST", f"{B}/invoices", owner, json={"client_txn_id": _id(), "lines": [
                {"product_id": pid, "qty_milli": 1000, "pack": pack["name"]}],
                "payments": [{"method": "cash", "amount_paise": 2_000 * pack["factor_milli"] // 1000}]}))
            say(inv["totals"]["grand_total_paise"] == 2_000 * pack["factor_milli"] // 1000, f"one {pack['name']} = {inv['totals']['grand_total_paise']}")
        w.step("bill: one ready pack at the right money", pack_bill)

    steps = [s for s in forms["steps"].get(unit) or [] if s >= 1000]
    if steps:
        def rates() -> None:
            q = steps[-1]
            ok(w.call("PUT", f"{B}/products/{pid}/pricing", owner, json={"tiers": [{"min_qty_milli": q, "price_paise": 1_800}]}))
            inv = ok(w.call("POST", f"{B}/invoices", owner, json={"client_txn_id": _id(), "lines": [{"product_id": pid, "qty_milli": q}],
                                                                  "payments": [{"method": "cash", "amount_paise": 1_800 * q // 1000}]}))
            say(inv["totals"]["grand_total_paise"] == 1_800 * q // 1000, f"rate from {q / 1000:g} {unit} not used: {inv['totals']['grand_total_paise']}")
            ok(w.call("PUT", f"{B}/products/{pid}/pricing", owner, json={"tiers": []}))
        w.step("bill: rate by quantity", rates)

    for chart in forms["charts"]:
        w.step(f"size chart: {chart['en']}", lambda chart=chart: say(
            len(ok(w.call("POST", f"/api/pos/businesses/{biz}/size-charts", owner, json={
                "name": chart["te"], "unit": chart["unit"], "measures": chart["measures"], "rows": chart["rows"], "product_ids": [pid]}))["rows"])
            == len(chart["rows"]), "a size was lost"))

    # ---- every detail x every ready answer, saved and read back
    def detail(spec: Dict[str, Any]) -> None:
        key, kind = spec["key"], spec["kind"]
        say(telugu(spec["label"]["te"]) or spec["label"]["te"] == "RAM", "the question is not in Telugu")
        words = spec.get("option_words") or {}
        for o in spec["options"]:
            say(telugu((words.get(o) or {}).get("te")) or not any(c.islower() for c in o) or o.startswith("Fe "), f"answer '{o}' is not in Telugu")
        tries = [*spec["options"], "demo words"] if kind == "text" and spec["options"] else spec["options"] if kind == "choice" else ["12"] if kind == "number" and spec.get("min", 0) <= 12 else [
            str(int(spec.get("min", 12)))] if kind == "number" else ["demo words"]
        if spec.get("multi"):
            tries = [*tries, ", ".join(spec["options"])]
        for value in tries:
            got = ok(w.call("PUT", f"{B}/products/{pid}/attributes", owner, json={"values": {key: value}}))
            say(got["attributes"].get(key) == value, f"'{value}' was not kept: {got['attributes'].get(key)}")
        back = ok(w.call("GET", f"{B}/products/{pid}", owner)).get("attributes") or {}
        say(back.get(key) == tries[-1], f"read back {back.get(key)}")
    say_n = cata["attributes"]
    w.step("details: some are asked", lambda: say(len(say_n) >= 1, "no detail is asked"))
    for spec in say_n:
        w.step(f"detail: {spec['label']['en']}", lambda spec=spec: detail(spec))

    # ---- money: demo UPI
    def demo_upi() -> None:
        ok(w.call("POST", "/api/me/payment-methods", owner, json={"kind": "upi", "upi_id": "demo.shop@okaxis", "payee_name": "Demo", "is_default": True}))
        methods = ok(w.call("GET", f"{B}/collect", owner))["options"]
        say(methods, "the shop's UPI is not offered")
        ok(w.call("PUT", f"{B}/collect", owner, json={"method_id": methods[0]["id"]}))
        req = ok(w.call("POST", f"{B}/collect/requests", owner, json={"amount_paise": 12_345, "label": "demo"}))
        req = req.get("request") or req
        say("am=123.4" in json.dumps(req) or req.get("amount_paise") == 12_345, f"QR without the amount: {str(req)[:200]}")
        ok(w.call("PUT", f"{B}/payment-alerts/settings", owner, json={"enabled": True}))
        ok(w.call("POST", f"{B}/payment-alerts/events", owner, json={"client_event_id": _id(20), "source_app": "com.phonepe.app.business",
                                                                     "amount_paise": req["amount_paise"]}))
        rows = ok(w.call("GET", f"{B}/collect/requests", owner))
        rows = rows.get("requests") or rows.get("items") or rows
        mine = next(r for r in rows if r["id"] == req["id"])
        say(mine["status"] == "matched", f"the payment message did not meet its QR: {mine['status']}")
        done = ok(w.call("POST", f"{B}/collect/requests/{req['id']}", owner, json={"action": "confirm", "checked_bank": True}))
        say("confirm" in json.dumps(done), "not confirmed")
    w.step("UPI (demo): QR, payment message, matched, confirmed", demo_upi)

    # ---- orders to their very end
    code = f"ASKODOX-ORDER:{biz}"
    ok(w.call("PUT", f"/api/pos/businesses/{biz}/link", owner, json={"slug": f"in-{n}-{_id(5)}"}))

    def order(kind: str) -> str:
        return first_id(ok(w.call("POST", "/api/pos/order-desk/orders", buyer, json={
            "code": code, "items": [{"product_id": pid, "qty": 2}], "client_txn_id": _id(), "kind": kind, "name": "Demo buyer", "phone": buyer,
            **({"address": "House 4, Gandhi road, Vuyyuru"} if kind == "delivery" else {})})))

    def to(oid: str, *stages: str, **more: Any) -> Dict[str, Any]:
        out: Dict[str, Any] = {}
        for s in stages:
            now = mine(oid)["stage"]
            if now in (s, "done"):  # paid and taken: ASKODOX closes the order by itself
                continue
            out = ok(w.call("POST", f"{B}/desk/orders/{oid}/advance", owner, json={"stage": s, **(more if s == stages[-1] else {})}))
        return out

    def mine(oid: str) -> Dict[str, Any]:
        out = ok(w.call("GET", f"/api/pos/order-desk/mine/{oid}", buyer))
        return out.get("order") or out

    def accept(oid: str) -> None:
        if mine(oid)["stage"] == "placed":
            ok(w.call("POST", f"{B}/desk/orders/{oid}/confirm", owner, json={"decisions": {}}))

    def bill(oid: str, how: str) -> int:
        ok(w.call("POST", f"{B}/desk/orders/{oid}/bill", owner, json={"pay_full": how, "client_txn_id": _id()}))
        inv = ok(w.call("GET", f"{B}/desk/orders/{oid}", owner))["invoice"]
        say(inv["total_paise"] == 4_000 and inv["balance_paise"] == 0, f"bill {inv['total_paise']}, still owed {inv['balance_paise']}")
        return inv["total_paise"]

    for how in ("cash", "upi"):
        def pickup(how: str = how) -> None:
            oid = order("takeaway")
            accept(oid)
            to(oid, "preparing", "ready")
            bill(oid, how)
            to(oid, "packed", "handed", "done")
            say(mine(oid)["stage"] == "done", f"ended at {mine(oid)['stage']}")
        w.step(f"pickup: ordered, ready, paid by {how}, handed over, closed", pickup)

    w.step("staff: our delivery person", lambda: ok(w.call("POST", f"{B}/members", owner, json={"phone": rider, "role": "delivery"})))
    w.step("rider: free, says yes to trip location", lambda: (ok(w.call("PUT", "/api/me/work-status", rider, json={"colour": "free"})),
                                                              ok(w.call("POST", "/api/dispatch/consent", rider, json={}))))

    def home() -> None:
        oid = order("delivery")
        accept(oid)
        to(oid, "preparing", "ready")
        got = ok(w.call("POST", f"{B}/desk/orders/{oid}/ride", owner, json={}))
        jobs = ok(w.call("GET", "/api/me/delivery-jobs", rider))
        jobs = [j for k in ("jobs", "mine", "asks", "items") for j in jobs.get(k) or []]
        job = next((j for j in jobs if str(j.get("desk_order_id") or "") == oid), None) or (got.get("job") or {})
        say(job.get("id"), f"the delivery person sees no job: {str(got)[:200]}")
        jid = job["id"]
        w.call("POST", f"/api/me/delivery-jobs/{jid}/answer", rider, json={"answer": "now"})
        ok(w.call("POST", f"/api/me/delivery-jobs/{jid}/step", rider, json={"step": "picked"}))
        say(mine(oid)["stage"] == "out_for_delivery", f"after picking up the customer sees {mine(oid)['stage']}")
        ok(w.call("POST", f"/api/me/delivery-jobs/{jid}/step", rider, json={"step": "done", "money": "cash"}))
        say(mine(oid)["stage"] in ("delivered", "done"), f"after delivery the customer sees {mine(oid)['stage']}")
        inv = ok(w.call("GET", f"{B}/desk/orders/{oid}", owner)).get("invoice") or {}
        say(inv.get("total_paise", 0) >= 4_000 and inv.get("balance_paise") == 0, f"cash at the door is not in the bill: {inv}")
    w.step("home delivery: order, our person, picked, given, cash in the bill", home)

    def courier() -> None:
        oid = order("delivery")
        accept(oid)
        to(oid, "preparing", "ready")
        bill(oid, "upi")
        to(oid, "packed")
        to(oid, "out_for_delivery", courier="DTDC", awb="D12345678")
        seen = mine(oid)
        say(seen.get("courier") == "DTDC" and seen.get("awb") == "D12345678" and str(seen.get("track_url", "")).startswith("https://"),
            f"the customer does not see the courier: {seen.get('courier')} {seen.get('awb')} {seen.get('track_url')}")
        to(oid, "delivered")
        if mine(oid)["stage"] != "done":
            to(oid, "done")
        say(mine(oid)["stage"] == "done", f"ended at {mine(oid)['stage']}")
    w.step("courier: paid, sent with its number, customer sees it, received", courier)

    if goods:
        def give_back() -> None:
            inv = ok(w.call("POST", f"{B}/invoices", owner, json={"client_txn_id": _id(), "lines": [{"product_id": pid, "qty_milli": 2000}],
                                                                  "payments": [{"method": "cash", "amount_paise": 4_000}]}))
            ok(w.call("POST", f"{B}/bills/{inv['id']}/send", owner, json={"phone": buyer}))
            ok(w.call("POST", f"{B}/return-rules/say", owner, json={"text": "7 రోజుల్లో వాపసు"}))
            before = ok(w.call("GET", f"{B}/products/{pid}", owner))["stock_milli"]
            back = ok(w.call("POST", "/api/me/returns", buyer, json={"invoice_id": inv["id"], "lines": [{"line_no": 1, "qty_milli": 1000}],
                                                                     "reason": "damaged", "bring_self": True}))
            rid = first_id(back.get("return") or back)
            row = next(r for r in ok(w.call("GET", f"{B}/returns", owner))["returns"] if r["id"] == rid)
            if row["status"] not in ("accepted", "pickup"):
                ok(w.call("POST", f"{B}/returns/{rid}/decide", owner, json={"yes": True}))
            ok(w.call("POST", f"{B}/returns/{rid}/received", owner, json={"method": "cash", "restock": True}))
            after = ok(w.call("GET", f"{B}/products/{pid}", owner))["stock_milli"]
            say(after - before == 1000, f"stock went from {before} to {after}, one came back")
        w.step("return: asked, taken, money and stock back", give_back)

        def stock_right() -> None:
            left = ok(w.call("GET", f"{B}/products/{pid}", owner))["stock_milli"]
            sold = (pack["factor_milli"] if pack else 0) + (steps[-1] if steps else 0) + 4 * 2000 + 2000 - 1000
            say(left == 5_000_000 - sold, f"stock says {left}, 5000000 - {sold} sold = {5_000_000 - sold}")
        w.step("stock: agrees with everything sold and returned", stock_right)

    # -------------------------------------------------------------------------- the item's own page (owner 2026-12-31) --
    P = f"{B}/products/{pid}"

    def page_set() -> List[Dict[str, Any]]:
        """The ready questions of this kind; the second answer of each costs 15 more. A kind with none gets the owner's own question."""
        ready = ok(w.call("GET", f"{P}/page", owner))["ready"]
        for g in ready:
            say(telugu(g["name_te"]) and all((telugu(o["name_te"]) or o["name_te"].replace(" ", "").isascii()) and o["add_paise"] == 0 for o in g["options"]), f"{g['name']}: no Telugu, or a price in it")
        asks = ready or [{"name": "Which one?", "name_te": "ఏది కావాలి?", "options": [{"name": "First", "name_te": "మొదటిది"}, {"name": "Second", "name_te": "రెండోది"}]}]
        for g in asks:
            g["options"][-1]["add_paise"] = 1500
        got = ok(w.call("PUT", f"{P}/page", owner, json={"choices": asks, "about": "రోజూ తాజాగా తెస్తాం."}))
        say(len(got["choices"]) == len(asks) and not got["ready"], f"saved {len(got['choices'])} of {len(asks)}")
        return got["choices"]
    asks = w.step("item page: this kind's questions, answers and what costs more", page_set) or []

    def page_photos() -> None:
        ok(w.call("PUT", f"{P}/photo", owner, json={"image_base64": PHOTO}))
        made = ok(w.call("POST", f"{P}/photo/neat", owner, json={"image_base64": PHOTO}))
        say(made["image_base64"] and made["how"] in ("ai", "light"), f"no neat photo: {str(made)[:120]}")
        more = ok(w.call("POST", f"{P}/photos", owner, json={"image_base64": made["image_base64"]}))["id"]
        say(w.call("GET", f"/api/pos/shops/{biz}/photo/more/{more}?w=240", buyer).status_code == 200, "the second photo does not open")
    w.step("item page: photo, made neat, one more photo", page_photos)

    def page_seen() -> Dict[str, Any]:
        row = next(m for m in ok(w.call("GET", f"/api/pos/order-desk/resolve?code={code}", buyer))["menu"] if m["id"] == pid)
        say(row.get("choices") and row.get("about") and len(row.get("photos") or []) == 1 and row.get("has_photo"), f"the buyer does not see it: {str(row)[:200]}")
        say(not any(str(m["name"]).startswith("+") for m in ok(w.call("GET", f"{B}/products", owner))["products"]), "an extra stands among the items")
        return row
    row = w.step("item page: the buyer sees questions, words and photos", page_seen) or {}

    for kind, how in (("takeaway", "cash"), ("delivery", "upi")):
        def chosen(kind: str = kind, how: str = how) -> None:
            picks = [f"{g['id']}.{g['options'][-1]['id']}" for g in asks]
            extra = sum(1500 * (1 if g["many"] and row.get("unit") in ("kg", "l", "m", "g", "ml") else 2) for g in asks)
            oid = first_id(ok(w.call("POST", "/api/pos/order-desk/orders", buyer, json={
                "code": code, "items": [{"product_id": pid, "qty": 2, "choices": picks, "note": "జాగ్రత్తగా"}, {"product_id": pid, "qty": 1}],
                "client_txn_id": _id(), "kind": kind, "name": "Demo buyer", "phone": buyer,
                **({"address": "House 4, Gandhi road, Vuyyuru"} if kind == "delivery" else {})})))
            accept(oid)
            to(oid, "preparing", "ready")
            seen = mine(oid)
            say(any("జాగ్రత్తగా" in str(i.get("note")) and telugu(i.get("note")) for i in seen["items"]), "the shop is not told what was chosen")
            ok(w.call("POST", f"{B}/desk/orders/{oid}/bill", owner, json={"pay_full": how, "client_txn_id": _id()}))
            inv = ok(w.call("GET", f"{B}/desk/orders/{oid}", owner))["invoice"]
            want = 3 * 2_000 + extra
            say(inv["total_paise"] == want and inv["balance_paise"] == 0, f"bill {inv['total_paise']}, the page said {want}")
            if kind == "delivery":
                to(oid, "packed")
                to(oid, "out_for_delivery", courier="DTDC", awb="D12345678")
                to(oid, "delivered")
            to(oid, *(("packed", "handed", "done") if kind == "takeaway" else ("done",)))
            say(mine(oid)["stage"] == "done", f"ended at {mine(oid)['stage']}")
        w.step(f"item page: chosen, ordered ({kind}), billed as shown, paid by {how}, closed", chosen)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", required=True)
    ap.add_argument("--secret", required=True)
    ap.add_argument("--out", default="inner_pages.json")
    ap.add_argument("--only", default="")
    ap.add_argument("--shops", default="", help="where to write each kind's demo shop")
    a = ap.parse_args()
    w = World(a.base, a.secret)
    only = {x.strip() for x in a.only.split(",") if x.strip()}
    kits, t0 = 0, time.time()
    for n, (cat, sub) in enumerate((c, s) for c in business_kit.DEFAULT_CATEGORIES for s in c.get("subs") or []):
        if only and sub["key"] not in only:
            continue
        kits += 1
        try:
            run(w, n, cat, sub)
        except SkipKit:
            pass
        except Exception as error:  # noqa: BLE001 - recorded, the next shop goes on
            w.results.append({"kit": w.kit, "step": "stopped", "ok": False, "error": repr(error)[:400]})
    if a.shops:
        with open(a.shops, "w", encoding="utf-8") as f:
            json.dump(SHOPS, f, ensure_ascii=False)
    bad = [r for r in w.results if not r["ok"]]
    with open(a.out, "w", encoding="utf-8") as f:
        json.dump({"kits": kits, "steps": len(w.results), "failed": len(bad), "seconds": int(time.time() - t0), "results": w.results}, f,
                  ensure_ascii=False, indent=1)
    print(f"kits={kits} checks={len(w.results)} failed={len(bad)} kits with a fault={len({r['kit'] for r in bad})} in {int(time.time() - t0)}s")
    by: Dict[str, List[Dict[str, Any]]] = {}
    for r in bad:
        by.setdefault(r["step"], []).append(r)
    for step, rows in sorted(by.items(), key=lambda x: -len(x[1]))[:50]:
        print(f"  {len(rows):4d} x {step} ({rows[0]['kit']}): {rows[0]['error'][:260]}")
    raise SystemExit(1 if bad else 0)


if __name__ == "__main__":
    main()
