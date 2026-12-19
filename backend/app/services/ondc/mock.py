"""A pretend ONDC seller network INSIDE the server (design section 8.6) so the whole flow can be tried on a phone before
ONDC gives pre-prod access. It answers search / select / init / confirm / status / cancel by calling the buyer's
``handle_callback`` with bytes it signed with its own throwaway key -- the same verify / check / keep path the real
network uses. Every shop name starts "పరీక్ష" (test); mock mode is staff / testers only; nothing leaves the server."""
from __future__ import annotations

import json
import threading
import time
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple

from app.services.ondc import catalog as cat
from app.services.ondc import crypto
from app.services.ondc.config import MOCK_SUBSCRIBER

MOCK_URI = f"https://{MOCK_SUBSCRIBER}/ondc"
ORG = cat.ORG
# Shops as DATA: domain, shop, km east of the buyer, items (id, name, rupees, mrp, unit, measure, cod, extra)
SHOPS: Tuple[Dict[str, Any], ...] = (
    {"id": "P-KIRANA", "domain": "ONDC:RET10", "name": "పరీక్ష కిరాణా (Test Kirana)", "km": 1.2, "items": (
        ("atta1", "Aashirvaad Atta (గోధుమ పిండి)", 65, 70, "kilogram", "1", True),
        ("atta5", "Aashirvaad Atta (గోధుమ పిండి)", 290, 320, "kilogram", "5", True),
        ("rice5", "Sona Masoori Rice (బియ్యం)", 340, 380, "kilogram", "5", True),
        ("oil1", "Sunflower Oil (నూనె)", 155, 170, "litre", "1", True),
        ("dal1", "Toor Dal (కందిపప్పు)", 160, 175, "kilogram", "1", True),
        ("sugar1", "Sugar (చక్కెర)", 46, 50, "kilogram", "1", False),
    )},
    {"id": "P-MOBILE", "domain": "ONDC:RET14", "name": "పరీక్ష మొబైల్స్ (Test Mobiles)", "km": 2.4, "items": (
        ("earph", "Wired Earphones with Mic (ఇయర్‌ఫోన్స్)", 299, 499, "unit", "1", True),
        ("charger", "25W Fast Charger Type-C (చార్జర్)", 549, 799, "unit", "1", True),
        ("pbank", "Power Bank 10000 mAh", 899, 1299, "unit", "1", True),
        ("cable", "USB Type-C Cable 1m", 149, 249, "unit", "1", True),
    )},
    {"id": "P-HOME", "domain": "ONDC:RET16", "name": "పరీక్ష హోమ్ నీడ్స్ (Test Home)", "km": 3.1, "items": (
        ("cooker3", "Pressure Cooker 3 L (కుక్కర్)", 1199, 1599, "unit", "1", True),
        ("plates6", "Steel Plates set of 6 (పాత్రలు)", 449, 599, "unit", "1", True),
        ("bucket", "Plastic Bucket 20 L", 199, 249, "unit", "1", True),
    )},
    {"id": "P-FASHION", "domain": "ONDC:RET12", "name": "పరీక్ష బట్టల షాప్ (Test Fashion)", "km": 1.8, "items": (
        ("saree1", "Cotton Saree (చీర)", 799, 1199, "unit", "1", True),
        ("shirt1", "Men's Cotton Shirt (చొక్కా)", 549, 899, "unit", "1", False),
    )},
    {"id": "P-HARDWARE", "domain": "ONDC:RET1B", "name": "పరీక్ష హార్డ్‌వేర్ (Test Hardware)", "km": 2.9, "items": (
        ("hammer", "Claw Hammer (సుత్తి)", 249, 320, "unit", "1", True),
        ("bulb9", "LED Bulb 9W", 89, 120, "unit", "1", True),
    )},
    {"id": "P-FOOD", "domain": "ONDC:RET11", "name": "పరీక్ష హోటల్ (Test Kitchen)", "km": 0.9, "items": (
        ("biryani", "Chicken Biryani (బిర్యానీ)", 220, 220, "unit", "1", True),
    )},
)
DELIVERY_PAISE, PACKING_PAISE = 3000, 1000


def _iso(at: float) -> str:
    return datetime.fromtimestamp(at, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")


class MockNetwork:
    def __init__(self, buyer: Any) -> None:
        self.buyer = buyer
        self.private, self.public_key = crypto.new_signing_pair()
        self.orders: Dict[str, Dict[str, Any]] = {}  # our order id -> {state, at}
        self.lock = threading.Lock()

    # ----------------------------------------------------------------------------------------------- in ---
    def receive(self, action: str, raw: bytes, header: str) -> Tuple[int, Dict[str, Any]]:
        try:
            _, _, public = self.buyer.signing()
            crypto.verify(header, raw, public)
            body = json.loads(raw.decode("utf-8"))
        except Exception:
            return 401, {"message": {"ack": {"status": "NACK"}}, "error": {"code": "10001"}}
        reply = getattr(self, "_" + action, None)
        if reply is None:
            return 400, {"message": {"ack": {"status": "NACK"}}, "error": {"code": "30000"}}
        timer = threading.Timer(0.05, self._answer, args=(action, body, reply))
        timer.daemon = True
        timer.start()
        return 200, {"message": {"ack": {"status": "ACK"}}}

    def _answer(self, action: str, body: Dict[str, Any], reply) -> None:
        try:
            message, error = reply(body)
        except Exception:
            return
        if message is None:
            return
        context = dict(body["context"], action="on_" + action, bpp_id=MOCK_SUBSCRIBER, bpp_uri=MOCK_URI,
                       timestamp=_iso(time.time()))
        out: Dict[str, Any] = {"context": context, "message": message}
        if error:
            out["error"] = error
        raw = json.dumps(out, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        header = crypto.auth_header(raw, subscriber_id=MOCK_SUBSCRIBER, ukid="mock-k1", private_b64=self.private)
        self.buyer.handle_callback("on_" + action, raw, header, internal=True)

    # ------------------------------------------------------------------------------------------- answers ---
    def _search(self, body: Dict[str, Any]) -> Tuple[Optional[Dict[str, Any]], Optional[Dict[str, Any]]]:
        context = body["context"]
        intent = (body.get("message") or {}).get("intent") or {}
        subject = str((((intent.get("item") or {}).get("descriptor") or {}).get("name")) or "")
        point = cat.gps((((intent.get("fulfillment") or {}).get("end") or {}).get("location") or {}).get("gps"))
        if point is None:
            return None, None
        providers = []
        for shop in SHOPS:
            if shop["domain"] != context.get("domain"):
                continue
            rows = [self._item(shop, row) for row in shop["items"]]
            if not any(cat.wanted({"name": r["descriptor"]["name"], "category": ""}, subject) for r in rows):
                continue
            lat, lng = point[0], point[1] + shop["km"] / 111.0
            providers.append({
                "id": shop["id"], "time": {"label": "enable"},
                "descriptor": {"name": shop["name"], "short_desc": shop["name"]},
                "fulfillments": [{"id": "F1", "type": "Delivery"}],
                "locations": [{"id": "L1", "gps": f"{lat:.6f},{lng:.6f}", "time": {"label": "enable"},
                               "address": {"locality": "పరీక్ష ఏరియా", "city": "Test", "area_code": "520001"}}],
                "items": rows})
        if not providers:
            return None, None
        return {"catalog": {"bpp/descriptor": {"name": "ASKODOX Test Sellers"}, "bpp/providers": providers}}, None

    def _item(self, shop: Dict[str, Any], row: tuple) -> Dict[str, Any]:
        item_id, name, rupees, mrp, unit, measure, cod = row
        item: Dict[str, Any] = {
            "id": item_id, "time": {"label": "enable"},
            "descriptor": {"name": name, "short_desc": name},
            "quantity": {"unitized": {"measure": {"unit": unit, "value": measure}}, "available": {"count": "20"},
                         "maximum": {"count": "5"}},
            "price": {"currency": "INR", "value": f"{rupees:.2f}", "maximum_value": f"{mrp:.2f}"},
            "category_id": shop["domain"], "fulfillment_id": "F1", "location_id": "L1",
            ORG + "returnable": shop["domain"] != "ONDC:RET11", ORG + "cancellable": True,
            ORG + "return_window": "P7D", ORG + "time_to_ship": "PT45M", ORG + "available_on_cod": cod,
            ORG + "contact_details_consumer_care": "Test Seller,test@ondc.askodox.test,18000000000",
        }
        if shop["domain"] == "ONDC:RET11":
            item["tags"] = [{"code": "veg_nonveg", "list": [{"code": "non_veg", "value": "yes"}]}]
        return item

    def _priced(self, body: Dict[str, Any]) -> Tuple[Dict[str, Any], Optional[Dict[str, Any]]]:
        order = (body.get("message") or {}).get("order") or {}
        shop = next((s for s in SHOPS if s["id"] == ((order.get("provider") or {}).get("id"))), None)
        if shop is None:
            return {}, {"type": "DOMAIN-ERROR", "code": "30004", "message": "shop not found"}
        by_id = {row[0]: row for row in shop["items"]}
        breakup: List[Dict[str, Any]] = []
        total = 0
        for line in order.get("items") or []:
            row = by_id.get(str(line.get("id")))
            if row is None:
                return {}, {"type": "DOMAIN-ERROR", "code": "40002", "message": "item not available"}
            qty = int(((line.get("quantity") or {}).get("count")) or 1)
            amount = row[2] * 100 * qty
            total += amount
            breakup.append({ORG + "item_id": row[0], ORG + "item_quantity": {"count": qty}, "title": row[1],
                            ORG + "title_type": "item", "price": {"currency": "INR", "value": f"{amount / 100:.2f}"},
                            "item": {"price": {"currency": "INR", "value": f"{row[2]:.2f}"}}})
        for title, kind, amount in (("Delivery charges", "delivery", DELIVERY_PAISE),
                                    ("Packing charges", "packing", PACKING_PAISE)):
            total += amount
            breakup.append({ORG + "item_id": "F1", "title": title, ORG + "title_type": kind,
                            "price": {"currency": "INR", "value": f"{amount / 100:.2f}"}})
        return {"provider": order.get("provider"), "items": order.get("items"),
                "fulfillments": [{"id": "F1", "type": "Delivery", ORG + "TAT": "PT60M",
                                  ORG + "category": "Standard Delivery"}],
                "quote": {"price": {"currency": "INR", "value": f"{total / 100:.2f}"}, "breakup": breakup,
                          "ttl": "PT15M"}}, None

    def _select(self, body):
        order, error = self._priced(body)
        return {"order": order}, error

    def _init(self, body):
        order, error = self._priced(body)
        sent = (body.get("message") or {}).get("order") or {}
        order.update(billing=sent.get("billing"), payment=sent.get("payment"))
        return {"order": order}, error

    def _confirm(self, body):
        sent = (body.get("message") or {}).get("order") or {}
        order_id = str(sent.get("id") or "")
        with self.lock:
            self.orders[order_id] = {"at": time.time(), "state": "Accepted"}
        now = _iso(time.time())
        return {"order": {**sent, "state": "Accepted", "updated_at": now,
                          "fulfillments": [{"id": "F1", "type": "Delivery",
                                            "state": {"descriptor": {"code": "Pending"}}}]}}, None

    def _status(self, body):
        order_id = str(((body.get("message") or {}).get("order_id")) or "")
        with self.lock:
            known = self.orders.get(order_id)
        if known is None:
            return None, None
        if known["state"] == "Cancelled":
            state, step = "Cancelled", "Cancelled"
        else:
            minutes = (time.time() - known["at"]) / 60
            state, step = (("Accepted", "Packed") if minutes < 2 else ("In-progress", "Out-for-delivery")
                           if minutes < 10 else ("Completed", "Order-delivered"))
        return {"order": {"id": order_id, "state": state, "updated_at": _iso(time.time()),
                          "fulfillments": [{"id": "F1", "state": {"descriptor": {"code": step}}}]}}, None

    def _cancel(self, body):
        order_id = str(((body.get("message") or {}).get("order_id")) or "")
        with self.lock:
            if order_id in self.orders:
                self.orders[order_id]["state"] = "Cancelled"
        return {"order": {"id": order_id, "state": "Cancelled", "updated_at": _iso(time.time())}}, None
