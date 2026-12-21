"""LOAD TEST (owner 2026-12-19: "like a real shopping mall, how many customers come, how much the server takes").

On the TEST server only (refuses the live one). Makes S demo shops with items + stock, then in steps of more and
more people at the same time, each pretend customer: opens the shop link page, sees the menu, places an order,
looks at it, and every third one cancels; each shop's owner accepts + bills the new orders and the counter makes
cash bills. Measures for every step: requests a second, how long 50 / 95 / 99 out of 100 took, and errors.

  python tool/demo_world/load.py --base http://127.0.0.1:8765 --secret <secret> --out load.json \
      --shops 40 --steps 10,25,50,100,200,400 --seconds 45
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import random
import sys
import time
import uuid
from typing import Any, Dict, List

import httpx

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "..", "backend")))
from app.services.session_tokens import issue_token  # noqa: E402

LIVE = ("podx-ai-connect-production", "admin.askodox.com", "railway.app")


class Stats:
    def __init__(self) -> None:
        self.ms: Dict[str, List[float]] = {}
        self.err: Dict[str, int] = {}
        self.samples: Dict[str, str] = {}
        self.n = 0

    def add(self, name: str, ms: float, good: bool, why: str = "") -> None:
        self.n += 1
        self.ms.setdefault(name, []).append(ms)
        if not good:
            self.err[name] = self.err.get(name, 0) + 1
            self.samples.setdefault(name, why[:300])


def pct(v: List[float], p: float) -> int:
    if not v:
        return 0
    v = sorted(v)
    return int(v[min(len(v) - 1, int(len(v) * p))])


class Load:
    def __init__(self, base: str, secret: str) -> None:
        if any(x in base for x in LIVE):
            raise SystemExit("REFUSED: load test never runs on the live server")
        self.base = base.rstrip("/")
        self.secret = secret
        self.ipn = 0

    def hdr(self, phone: str = "") -> Dict[str, str]:
        self.ipn += 1
        h = {"X-Real-IP": f"10.{(self.ipn >> 16) & 255}.{(self.ipn >> 8) & 255}.{self.ipn & 255}"}
        if phone:
            h["Authorization"] = "Bearer " + issue_token("app-phone-" + phone, self.secret)
        return h

    async def req(self, c: httpx.AsyncClient, st: Stats, name: str, method: str, path: str, phone: str = "",
                  ok_codes=(200, 201, 303), **kw) -> Any:
        t0 = time.perf_counter()
        try:
            r = await c.request(method, path, headers=self.hdr(phone), **kw)
            ms = (time.perf_counter() - t0) * 1000
            good = r.status_code in ok_codes
            st.add(name, ms, good, f"{r.status_code} {r.text[:200]}")
            if good and r.headers.get("content-type", "").startswith("application/json"):
                return r.json()
            return r if good else None
        except Exception as e:
            st.add(name, (time.perf_counter() - t0) * 1000, False, repr(e))
            return None

    async def seed(self, c: httpx.AsyncClient, shops: int) -> List[Dict[str, Any]]:
        out = []
        st = Stats()
        for i in range(shops):
            owner = f"71{i:08d}"
            r = await self.req(c, st, "seed", "POST", "/api/pos/businesses", owner, json={"name": f"Mall shop {i}", "state_code": "36", "template": "kirana"})
            if not r:
                continue
            biz = r["id"]
            B = f"/api/pos/businesses/{biz}"
            items = []
            for k in range(8):
                p = await self.req(c, st, "seed", "POST", f"{B}/products", owner, json={"name": f"Item {k}", "unit": "pcs", "price_paise": 1000 + 100 * k, "track_stock": True})
                if p:
                    items.append(p["id"])
                    await self.req(c, st, "seed", "POST", f"{B}/stock", owner, json={"product_id": p["id"], "kind": "purchase", "qty_milli": 10_000_000})
            slug = f"mall-{i}-{uuid.uuid4().hex[:5]}"
            await self.req(c, st, "seed", "PUT", f"{B}/link", owner, json={"slug": slug})
            out.append({"biz": biz, "owner": owner, "items": items, "slug": slug})
        print(f"seeded {len(out)} shops; seed errors {st.err} {list(st.samples.values())[:2]}")
        return out

    async def customer(self, c, st, shops, stop_at: float, n: int) -> None:
        k = 0
        while time.time() < stop_at:
            k += 1
            s = random.choice(shops)
            phone = f"72{(n * 1000 + k) % 10**8:08d}"
            await self.req(c, st, "shop link page", "GET", f"/s/{s['slug']}")
            code = f"ASKODOX-ORDER:{s['biz']}"
            await self.req(c, st, "see menu", "GET", "/api/pos/order-desk/resolve", phone, params={"code": code})
            o = await self.req(c, st, "place order", "POST", "/api/pos/order-desk/orders", phone, json={
                "code": code, "items": [{"product_id": random.choice(s["items"]), "qty": random.randint(1, 3)}],
                "client_txn_id": uuid.uuid4().hex[:16], "kind": "takeaway", "name": "Mall buyer", "phone": phone})
            if o and o.get("id"):
                await self.req(c, st, "track order", "GET", f"/api/pos/order-desk/mine/{o['id']}", phone)
                if k % 3 == 0:
                    await self.req(c, st, "cancel order", "POST", f"/api/pos/order-desk/mine/{o['id']}/cancel", phone,
                                   ok_codes=(200, 409), json={})  # 409 = the shop accepted it first (correct)
            await asyncio.sleep(random.uniform(0.2, 1.0))  # a person reads the screen

    async def shop_owner(self, c, st, s, stop_at: float) -> None:
        B = f"/api/pos/businesses/{s['biz']}"
        while time.time() < stop_at:
            lst = await self.req(c, st, "owner: new orders", "GET", f"{B}/desk/orders", s["owner"], params={"lane": "new"})
            orders = (lst or {}).get("orders") or (lst or {}).get("items") or [] if isinstance(lst, dict) else (lst or [])
            for o in orders[:5]:
                oid = o.get("id")
                if not oid:
                    continue
                await self.req(c, st, "owner: accept", "POST", f"{B}/desk/orders/{oid}/confirm", s["owner"], ok_codes=(200, 409), json={"decisions": {}})
                await self.req(c, st, "owner: bill order", "POST", f"{B}/desk/orders/{oid}/bill", s["owner"], ok_codes=(200, 409), json={"pay_full": "cash"})
            await self.req(c, st, "counter cash bill", "POST", f"{B}/invoices", s["owner"], json={
                "client_txn_id": uuid.uuid4().hex[:16], "lines": [{"product_id": random.choice(s["items"]), "qty_milli": 1000}],
                "payments": [{"method": "cash", "amount_paise": 100000}]}, ok_codes=(200, 201, 400, 422))
            await asyncio.sleep(random.uniform(1.0, 2.5))

    async def run(self, shops_n: int, steps: List[int], seconds: int) -> Dict[str, Any]:
        limits = httpx.Limits(max_connections=2000, max_keepalive_connections=500)
        async with httpx.AsyncClient(base_url=self.base, timeout=30, limits=limits, follow_redirects=False) as c:
            shops = await self.seed(c, shops_n)
            report = {"shops": len(shops), "steps": []}
            for people in steps:
                st = Stats()
                t0 = time.time()
                stop_at = t0 + seconds
                tasks = [asyncio.create_task(self.customer(c, st, shops, stop_at, people * 10000 + i)) for i in range(people)]
                tasks += [asyncio.create_task(self.shop_owner(c, st, s, stop_at)) for s in shops]
                await asyncio.gather(*tasks)
                dur = time.time() - t0
                allms = [m for v in st.ms.values() for m in v]
                errs = sum(st.err.values())
                row = {"people": people, "requests": st.n, "per_sec": round(st.n / dur, 1),
                       "p50_ms": pct(allms, .5), "p95_ms": pct(allms, .95), "p99_ms": pct(allms, .99),
                       "errors": errs, "error_pct": round(100 * errs / max(1, st.n), 2),
                       "by_kind": {k: {"n": len(v), "p95_ms": pct(v, .95), "errors": st.err.get(k, 0)} for k, v in st.ms.items()},
                       "error_samples": st.samples}
                report["steps"].append(row)
                print(f"{people:5d} people: {row['per_sec']:7.1f} req/s  p50 {row['p50_ms']} ms  p95 {row['p95_ms']} ms  "
                      f"p99 {row['p99_ms']} ms  errors {row['error_pct']}%  {list(st.samples.items())[:2]}")
                if row["error_pct"] > 20 or row["p95_ms"] > 15000:
                    report["stopped"] = f"stopped at {people}: too slow / too many errors"
                    break
            return report


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", required=True)
    ap.add_argument("--secret", required=True)
    ap.add_argument("--out", default="load.json")
    ap.add_argument("--shops", type=int, default=40)
    ap.add_argument("--steps", default="10,25,50,100,200,400")
    ap.add_argument("--seconds", type=int, default=45)
    a = ap.parse_args()
    rep = asyncio.run(Load(a.base, a.secret).run(a.shops, [int(x) for x in a.steps.split(",")], a.seconds))
    with open(a.out, "w") as f:
        json.dump(rep, f, indent=1, ensure_ascii=False)


if __name__ == "__main__":
    main()
