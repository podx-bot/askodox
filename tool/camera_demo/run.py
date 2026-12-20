"""CAMERA DEMO driver (owner 2026-12-19). Two stages around the phone test (test/camera_demo/camera_demo_test.dart):

  setup  : two demo shops on the TEST server (a kirana / tea shop with a cashier, a boy, a manager and a delivery
           person; a chicken shop with an attendant), their items, counter camera ON, camera jobs routed by role,
           the owner listening for night alarms -> config.json for the phone test.
  server : what the shop's other cameras send straight to the server (the DVR rack camera, the packing photo, a
           supplier bill shown to the camera, the cash drawer photo), then what each person's phone would show:
           the owner's counter asks, camera jobs (boss + staff views, team report), night alarms, every push.

Never the live server. Usage:
  python tool/camera_demo/run.py setup  --base http://127.0.0.1:8765 --secret S --frames DIR --out OUT
  python tool/camera_demo/run.py server --config OUT/config.json
"""
from __future__ import annotations

import argparse
import base64
import io
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "demo_world")))
from world import World, first_id, ok  # noqa: E402

KIRANA_ITEMS = [
    {"name": "Tea", "name_te": "టీ", "unit": "pcs", "price_paise": 1000},
    {"name": "Parle-G biscuit", "name_te": "పార్లే-జి బిస్కెట్", "unit": "pcs", "price_paise": 1000},
    {"name": "Good Day biscuit", "name_te": "గుడ్ డే బిస్కెట్", "unit": "pcs", "price_paise": 3000},
    {"name": "Coffee", "name_te": "కాఫీ", "unit": "pcs", "price_paise": 1500},
    {"name": "Atta 1 kg", "name_te": "గోధుమ పిండి 1 కేజీ", "unit": "pcs", "price_paise": 5500},
    {"name": "Sunflower oil 1 L", "name_te": "సన్‌ఫ్లవర్ నూనె 1 లీ", "unit": "pcs", "price_paise": 15000},
    {"name": "Tomato", "name_te": "టమాటా", "unit": "kg", "price_paise": 3000},
    {"name": "Onion", "name_te": "ఉల్లిపాయ", "unit": "kg", "price_paise": 4000},
    {"name": "Banana", "name_te": "అరటిపండు", "unit": "pcs", "price_paise": 600},
]
CHICKEN_ITEMS = [
    {"name": "Chicken (with skin)", "name_te": "చికెన్ (స్కిన్‌తో)", "unit": "kg", "price_paise": 22000},
    {"name": "Chicken (skinless)", "name_te": "చికెన్ (స్కిన్‌లెస్)", "unit": "kg", "price_paise": 26000},
]
PEOPLE = {  # made-up numbers (the demo world's 70xxxxxxxx series)
    "kirana": {"owner": "7090000001", "cashier": "7090000002", "attendant": "7090000003", "manager": "7090000004",
               "delivery": "7090000005", "buyer": "7090000006"},
    "chicken": {"owner": "7090000011", "attendant": "7090000013", "cashier": "7090000012"},
}
# What the kirana's rack camera looks at (by what each rack holds, as an owner would type them).
RACKS = ["Rice & atta bags", "Biscuits", "Oil bottles"]
SCENE_SHOP = {"counter": "kirana", "unload": "chicken", "scale": "chicken", "drawer": "kirana", "queue": "kirana",
              "night": "kirana"}


def b64(path: str) -> str:
    return base64.b64encode(open(path, "rb").read()).decode()


def shrink(path: str, w: int = 1280) -> str:
    from PIL import Image
    im = Image.open(path).convert("RGB")
    if im.width > w:
        im = im.resize((w, round(im.height * w / im.width)))
    buf = io.BytesIO()
    im.save(buf, "JPEG", quality=88)
    return base64.b64encode(buf.getvalue()).decode()


def setup(a: argparse.Namespace) -> None:
    w = World(a.base, a.secret)
    shops = {}
    for key, template, items in (("kirana", "kirana", KIRANA_ITEMS), ("chicken", "meat_fish", CHICKEN_ITEMS)):
        p = PEOPLE[key]
        owner = p["owner"]
        name = "Demo Lakshmi Kirana & Tea" if key == "kirana" else "Demo Sri Chicken Centre"
        biz = first_id(ok(w.call("POST", "/api/pos/businesses", owner, json={"name": name, "state_code": "37",
                                                                             "template": template})))
        B = f"/api/pos/businesses/{biz}"
        w.call("PUT", f"/api/shops/{biz}/profile", owner, json={
            "category": "grocery" if key == "kirana" else "meat_fish", "subcategory": "kirana" if key == "kirana" else "chicken",
            "description": "Camera demo shop", "address": "Main road, Vuyyuru"})
        prods = {}
        for it in items:
            pid = first_id(ok(w.call("POST", f"{B}/products", owner, json={**it, "track_stock": True})))
            prods[it["name"]] = pid
            w.call("POST", f"{B}/stock", owner, json={"product_id": pid, "kind": "purchase", "qty_milli": 200000,
                                                       "reason": "demo stock"})
        for role, phone in p.items():
            if role in ("owner", "buyer"):
                continue
            ok(w.call("POST", f"{B}/members", owner, json={"phone": phone, "role": role}))
        for role, phone in p.items():  # each person opens ASKODOX once (links their phone to the shop)
            w.call("GET", "/api/pos/businesses", phone)
            w.call("GET", f"{B}/camera-jobs", phone)
        ok(w.call("POST", f"{B}/counter-camera/state", owner, json={"on": True}))
        w.call("POST", f"{B}/camera-eyes/listen", owner, json={"on": True})
        # the sales-floor DVR camera (rack) the shop already has
        if key == "kirana":
            ok(w.call("PUT", f"{B}/cameras", owner, json={"brand": "hikvision", "every_min": 5, "cameras": [
                {"cam_no": 3, "name": "Rack aisle", "role": "rack", "racks": RACKS},
                {"cam_no": 4, "name": "Billing counter", "role": "counter"}]}))
        view = ok(w.call("GET", f"{B}/camera-jobs", owner))
        members = {m["id"]: (m.get("suggest") or []) for m in view.get("people", [])}
        assign = w.call("POST", f"{B}/camera-jobs/assign", owner, json={"answer": "yes", "members": members})
        shops[key] = {"id": biz, "owner_phone": owner, "owner_token": w.h(owner)["Authorization"].split()[1],
                      "people": p, "products": prods, "jobs_before": view, "assign": assign.json()
                      if assign.headers.get("content-type", "").startswith("application/json") else assign.text}
    # camera pages are early-access (ASKODOX staff only) today: on the TEST database every demo person is made staff,
    # so the phone screens show what a shop will see once the pages are open to all
    db = os.environ.get("PODX_DATABASE_PATH", "")
    if db and os.path.exists(db):
        from app.repositories.command_center_repository import CommandCenterRepository

        repo = CommandCenterRepository(db)
        for key, p in PEOPLE.items():
            for role, phone in p.items():
                row = repo.create_staff(f"Camera demo {key} {role}", "viewer", [], created_by="camera-demo")
                sid = row.get("id") or (row.get("staff") or {}).get("id")
                repo.link_staff_app_user(int(sid), "app-phone-" + phone)
    cfg = {"base": a.base, "secret": a.secret, "frames": os.path.abspath(a.frames), "out": os.path.abspath(a.out),
           "shops": shops, "scene_shop": SCENE_SHOP}
    os.makedirs(a.out, exist_ok=True)
    json.dump(cfg, open(os.path.join(a.out, "config.json"), "w"), indent=1)
    print("setup done", {k: v["id"] for k, v in shops.items()})


def server_stage(a: argparse.Namespace) -> None:
    cfg = json.load(open(a.config))
    w = World(cfg["base"], cfg["secret"])
    out: dict = {"steps": []}
    frames = cfg["frames"]
    K, C = cfg["shops"]["kirana"], cfg["shops"]["chicken"]
    BK, BC = f"/api/pos/businesses/{K['id']}", f"/api/pos/businesses/{C['id']}"
    ko, kp = K["owner_phone"], K["people"]

    def step(name: str, who: str, method: str, path: str, **kw):
        t0 = time.time()
        r = w.call(method, path, who, **kw)
        try:
            body = r.json()
        except Exception:
            body = r.text[:400]
        out["steps"].append({"name": name, "who": who, "status": r.status_code, "ms": int((time.time() - t0) * 1000),
                             "answer": body})
        print(f"{r.status_code} {name}")
        return body

    def later(minutes: int = 6) -> None:
        """The DVR is read every 5 minutes (the shop's cost guard): move the TEST database's last readings back
        instead of waiting in the test."""
        import sqlite3
        db = os.environ.get("PODX_DATABASE_PATH", "")
        if db and os.path.exists(db):
            with sqlite3.connect(db) as conn:
                for row in conn.execute("SELECT id, at FROM shop_camera_reads").fetchall():
                    from datetime import datetime, timedelta
                    conn.execute("UPDATE shop_camera_reads SET at = ? WHERE id = ?",
                                 ((datetime.fromisoformat(row[1]) - timedelta(minutes=minutes)).isoformat(), row[0]))

    # SALES FLOOR / RACK camera (DVR still every 5 minutes). Owner 2026-12-20: at setup ASKODOX finds where each rack
    # is on the camera picture and the owner says yes (here: yes to what it found), so each rack is judged from its
    # own close-up. rack_full / rack_shelf_empty are the SAME camera view (the second has the rice shelves bare).
    full = f"{frames}/rack_full.jpg"
    bare = f"{frames}/rack_shelf_empty.jpg" if os.path.exists(f"{frames}/rack_shelf_empty.jpg") else f"{frames}/rack_empty.jpg"
    found = step("rack camera setup: ASKODOX finds the racks on the camera picture", ko, "POST", f"{BK}/cameras/find-racks",
                 json={"data": shrink(full), "names": RACKS})
    found = found if isinstance(found, dict) else {}
    areas = {r["name"]: r["box"] for r in (found.get("racks") or [])}
    setup = step("rack camera setup: owner says yes to the rack places", ko, "PUT", f"{BK}/cameras",
                 json={"brand": "hikvision", "every_min": 5, "cameras": [
                     {"cam_no": 3, "name": "Rack aisle", "role": "rack", "racks": RACKS, "areas": areas},
                     {"cam_no": 4, "name": "Billing counter", "role": "counter"}]})
    out["rack_areas"] = {"found": found, "saved": [c for c in ((setup if isinstance(setup, dict) else {}).get("cameras") or []) if c.get("cam_no") == 3]}
    step("rack camera: full rack", ko, "POST", f"{BK}/cameras/3/read", json={"data": shrink(full)})
    for i in (1, 2):
        later()
        step(f"rack camera: empty shelves read {i}", ko, "POST", f"{BK}/cameras/3/read", json={"data": shrink(bare)})
    # billing counter as a DVR still: 3 people wait, nobody behind the counter (twice), then the cashier is back
    for i in (1, 2):
        later()
        step(f"counter DVR camera: people wait, counter empty {i}", ko, "POST", f"{BK}/cameras/4/read",
             json={"data": shrink(f"{frames}/queue_waiting.jpg")})
    later()
    step("counter DVR camera: cashier back", ko, "POST", f"{BK}/cameras/4/read",
         json={"data": shrink(f"{frames}/cashier_present.jpg")})

    # CASHIER: the counter camera's ask on the owner's / cashier's phone, then the yes
    asks = step("cashier phone: counter asks", kp["cashier"], "GET", f"{BK}/counter-asks")
    first = None
    for ask in (asks.get("asks") or asks.get("items") or []) if isinstance(asks, dict) else []:
        first = ask
        break
    out["counter_ask"] = first  # answered after the phone screens (stage "answer"), so the card is still there

    # CASH DRAWER photo -> count of notes
    step("cash drawer photo: count the cash", ko, "POST", "/api/me/cash-count/read",
         json={"data": shrink(f"{frames}/drawer_open.jpg")})

    # DELIVERY BOY: packing photo of a home-delivery order before it leaves
    code = f"ASKODOX-ORDER:{K['id']}"
    prods = K["products"]
    order = step("customer orders home delivery", kp["buyer"], "POST", "/api/pos/order-desk/orders", json={
        "code": code, "items": [{"product_id": prods["Tomato"], "qty": 1}, {"product_id": prods["Onion"], "qty": 1},
                                {"product_id": prods["Banana"], "qty": 6}, {"product_id": prods["Atta 1 kg"], "qty": 1},
                                {"product_id": prods["Sunflower oil 1 L"], "qty": 1}],
        "client_txn_id": f"cam{int(time.time())}", "kind": "delivery", "name": "Demo buyer", "phone": kp["buyer"],
        "address": "House 4, Gandhi road, Vuyyuru"})
    oid = None
    try:
        oid = first_id(order)
    except Exception:
        pass
    if oid:
        step("shop accepts the order", ko, "POST", f"{BK}/desk/orders/{oid}/confirm", json={"decisions": {}})
        step("order: preparing", ko, "POST", f"{BK}/desk/orders/{oid}/advance", json={"stage": "preparing"})
        step("delivery boy: packing photo", kp["delivery"], "POST", f"{BK}/desk/orders/{oid}/pack-photo",
             json={"photos": [shrink(f"{frames}/packing.jpg")]})
        step("customer sees the packing check", kp["buyer"], "GET", f"/api/pos/order-desk/mine/{oid}/pack")
    out["order_id"] = oid

    # GOODS IN: the supplier's bill shown to the camera (camera work)
    bill = os.path.join(cfg["out"], "supplier_bill.jpg")
    make_bill(bill, os.path.join(frames, "counter_empty.jpg"))
    step("boy shows the supplier bill to the camera", kp["attendant"], "POST", f"/api/pos/businesses/{K['id']}/camera-work/read",
         json={"images": [{"data": shrink(bill), "mime": "image/jpeg"}]})

    # OWNER / CEO and each person's view now
    for who, label in ((ko, "owner"), (kp["manager"], "manager"), (kp["cashier"], "cashier"),
                       (kp["attendant"], "attendant / boy"), (kp["delivery"], "delivery")):
        step(f"{label}: camera jobs", who, "GET", f"{BK}/camera-jobs")
    step("owner: night alarms", ko, "GET", f"{BK}/camera-eyes/alerts")
    step("owner: cameras today", ko, "GET", f"{BK}/cameras/today")
    co = C["owner_phone"]
    step("chicken owner: camera jobs", co, "GET", f"{BC}/camera-jobs")
    step("chicken attendant: camera jobs", C["people"]["attendant"], "GET", f"{BC}/camera-jobs")
    step("chicken owner: relay boxes", co, "GET", f"{BC}/camera-eyes/relay")
    json.dump(out, open(os.path.join(cfg["out"], "server.json"), "w"), indent=1, ensure_ascii=False)


def answer_stage(a: argparse.Namespace) -> None:
    """The cashier answers the counter camera's card: picks what the camera asked about (tea or coffee), says yes."""
    cfg = json.load(open(a.config))
    srv_path = os.path.join(cfg["out"], "server.json")
    srv = json.load(open(srv_path))
    w = World(cfg["base"], cfg["secret"])
    K = cfg["shops"]["kirana"]
    BK = f"/api/pos/businesses/{K['id']}"
    ask = srv.get("counter_ask") or {}
    if not ask.get("id"):
        print("no counter ask to answer")
        return
    lines = [{"product_id": l["product_id"], "qty_milli": l["qty_milli"]} for l in ask.get("lines") or []]
    for q in ask.get("questions") or []:
        opts = q.get("options") or []
        pick = next((o for o in opts if o.get("name") == "Tea"), opts[0] if opts else None)
        if pick:
            lines.append({"product_id": pick["product_id"], "qty_milli": int(q.get("count") or 1) * 1000})
    r = w.call("POST", f"{BK}/counter-asks/{ask['id']}/answer", K["people"]["cashier"],
               json={"said": "yes", "pay": "cash", "lines": lines})
    try:
        body = r.json()
    except Exception:
        body = r.text[:300]
    srv["counter_answer"] = {"status": r.status_code, "lines": lines, "answer": body}
    json.dump(srv, open(srv_path, "w"), indent=1, ensure_ascii=False)
    print("cashier said yes:", r.status_code, str(body)[:300])


def make_bill(path: str, background: str) -> None:
    """A printed supplier bill (wholesale) lying on the shop counter, as a camera sees it."""
    from PIL import Image, ImageDraw, ImageFont
    font = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
    try:
        f, fb = ImageFont.truetype(font, 22), ImageFont.truetype(font.replace("Mono", "Mono-Bold"), 26)
    except OSError:
        f = fb = ImageFont.load_default()
    paper = Image.new("RGB", (560, 760), (250, 248, 240))
    d = ImageDraw.Draw(paper)
    y = 20
    for line, big in (("SRI VENKATESWARA TRADERS", True), ("Wholesale Grocery, Vijayawada", False),
                      ("GSTIN 37ABCDE1234F1Z5  Ph 9848000000", False), ("TAX INVOICE  No. SVT/2612  19-12-2026", False),
                      ("To: Lakshmi Kirana & Tea, Vuyyuru", False), ("-" * 40, False),
                      ("Item              Qty   Rate   Amount", False), ("-" * 40, False),
                      ("Parle-G 100g      120   8.50  1020.00", False), ("Good Day 75g       48  25.00  1200.00", False),
                      ("Atta 1kg           20  48.00   960.00", False), ("Sunflower oil 1L   12 132.00  1584.00", False),
                      ("Tea powder 250g    10  95.00   950.00", False), ("-" * 40, False),
                      ("Taxable                      5714.00", False), ("GST 5%                        285.70", False),
                      ("TOTAL                  Rs   5999.70", True), ("-" * 40, False), ("Thank you", False)):
        d.text((24, y), line, fill=(30, 30, 30), font=fb if big else f)
        y += 38 if big else 32
    paper = paper.rotate(4, expand=True, fillcolor=(0, 0, 0, 0))
    bg = Image.open(background).convert("RGB").resize((1280, 720))
    paper = paper.resize((int(paper.width * 0.75), int(paper.height * 0.75)))
    mask = Image.new("L", paper.size, 0)
    ImageDraw.Draw(mask).rectangle([6, 6, paper.width - 6, paper.height - 6], fill=255)
    bg.paste(paper, (460, 60), mask.rotate(0))
    bg.save(path, quality=90)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("stage", choices=["setup", "server", "answer"])
    ap.add_argument("--base", default="http://127.0.0.1:8765")
    ap.add_argument("--secret", default="")
    ap.add_argument("--frames", default="")
    ap.add_argument("--out", default="")
    ap.add_argument("--config", default="")
    a = ap.parse_args()
    {"setup": setup, "server": server_stage, "answer": answer_stage}[a.stage](a)


if __name__ == "__main__":
    main()
