"""ASKODOX's own GST invoice for a plan a shop bought (owner 2026-12-27: his GSTIN; 18% on top of the plan).

* Our name, address, GSTIN and service code are typed once in the Command Center ("మన బిల్లులు & GST"), kept sealed, never in the code.
* While one of them is missing no plan is sold for real money: GST may only be taken with an invoice.
* One invoice for one paid purchase, numbered without gaps in a financial year; what stands on it never changes later.
  Money given back = a credit note that names the invoice. TEST money = a sample marked TEST, without a number, never kept.
* Same State = CGST + SGST, another State = IGST. The sums are pos_tax.py's own rules."""
from __future__ import annotations

import html
import json
import re
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Optional

from app.services import pos_tax

IST = timezone(timedelta(hours=5, minutes=30))
SCHEMA = (
    "CREATE TABLE IF NOT EXISTS plan_invoices (purchase_id TEXT NOT NULL, kind TEXT NOT NULL, fy TEXT NOT NULL, serial INTEGER NOT NULL, number TEXT NOT NULL UNIQUE,"
    " data TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (purchase_id, kind), UNIQUE (kind, fy, serial))")
PREFIX = {"invoice": "ASK", "credit": "ASC"}
FIELDS = {"name": (3, 120), "address": (10, 300), "sac": (6, 6)}


class InvoiceError(ValueError):
    pass


def seller(db_path: str) -> Dict[str, str]:
    from app.services.own_bills import OwnBills

    book = OwnBills(db_path)
    return {"gstin": book._get("gstin"), **{k: book._get(f"seller_{k}") for k in FIELDS}}


def lacks(db_path: str) -> list[str]:
    me = seller(db_path)
    return [k for k in ("gstin", *FIELDS) if not me[k]] + (["gstin"] if me["gstin"] and not pos_tax.validate_gstin(me["gstin"])["valid"] else [])


def save_seller(db_path: str, values: Dict[str, Any]) -> None:
    from app.services.own_bills import OwnBills

    clean = {k: " ".join(str(values.get(k) or "").split()) for k in FIELDS}
    for k, (low, high) in FIELDS.items():
        if clean[k] and not low <= len(clean[k]) <= high:
            raise InvoiceError(k)
    if clean["sac"] and not re.fullmatch(r"99\d{4}", clean["sac"]):
        raise InvoiceError("sac")
    book = OwnBills(db_path)
    for k, v in clean.items():
        book._set(f"seller_{k}", v)


def _buyer(conn: sqlite3.Connection, purchase_id: str) -> Dict[str, str]:
    try:
        row = conn.execute("SELECT b.* FROM shop_plan_carts c JOIN pos_businesses b ON b.id = c.business_id WHERE c.purchase_id = ?", (purchase_id,)).fetchone()
    except sqlite3.OperationalError:
        row = None
    b = dict(row) if row else {}
    gstin = str(b.get("gstin") or "").strip().upper()
    good = pos_tax.validate_gstin(gstin)["valid"]
    state = gstin[:2] if good else str(b.get("state_code") or "")
    return {"name": str(b.get("legal_name") or b.get("name") or ""), "address": str(b.get("address") or ""), "gstin": gstin if good else "",
            "state": state if state in pos_tax.STATE_CODES else ""}


def _paper(conn: sqlite3.Connection, db_path: str, purchase: Dict[str, Any], plan_name: str, now: datetime) -> Dict[str, Any]:
    me, you = seller(db_path), _buyer(conn, purchase["id"])
    net, gst = int(purchase["net_paise"]), int(purchase["gst_paise"])
    home = me["gstin"][:2]
    place = you["state"] or home  # no State known: the place of the one who sells
    same = pos_tax.supply_mode(home, place) == "intra" if home in pos_tax.STATE_CODES else True
    half = gst // 2
    return {"date": now.astimezone(IST).date().isoformat(), "seller": me, "buyer": you, "place": place, "plan": plan_name, "net_paise": net, "gst_paise": gst,
            "rate_bp": round(gst * 10000 / net) if net else 0, "cgst_paise": gst - half if same else 0, "sgst_paise": half if same else 0,
            "igst_paise": 0 if same else gst, "total_paise": net + gst}


def ensure(db_path: str, purchase: Dict[str, Any], plan_name: str, kind: str = "invoice", now: Optional[datetime] = None) -> Optional[Dict[str, Any]]:
    """The invoice (or credit note) of a real paid plan: made once, then always the same. None = nothing with GST was paid, or our details are missing."""
    if purchase.get("mode") != "live" or not int(purchase.get("gst_paise") or 0):
        return None
    now = now or datetime.now(timezone.utc)
    with closing(sqlite3.connect(db_path, timeout=10, isolation_level=None)) as conn:
        conn.row_factory = sqlite3.Row
        conn.execute(SCHEMA)
        kept = lambda k: conn.execute("SELECT number, data FROM plan_invoices WHERE purchase_id = ? AND kind = ?", (purchase["id"], k)).fetchone()  # noqa: E731
        if row := kept(kind):
            return {"number": row["number"], "kind": kind, **json.loads(row["data"])}
        first = kept("invoice") if kind == "credit" else None
        if lacks(db_path) or (kind == "credit" and first is None):
            return None
        paper = {**json.loads(first["data"]), "for": first["number"], "for_date": json.loads(first["data"])["date"], "date": now.astimezone(IST).date().isoformat()} \
            if first else _paper(conn, db_path, purchase, plan_name, now)
        fy = pos_tax.financial_year(paper["date"])
        conn.execute("BEGIN IMMEDIATE")
        try:
            if row := kept(kind):  # two looks at the same moment
                conn.execute("ROLLBACK")
                return {"number": row["number"], "kind": kind, **json.loads(row["data"])}
            serial = conn.execute("SELECT COALESCE(MAX(serial), 0) + 1 FROM plan_invoices WHERE kind = ? AND fy = ?", (kind, fy)).fetchone()[0]
            number = pos_tax.series_label(PREFIX[kind], fy, serial)
            conn.execute("INSERT INTO plan_invoices VALUES(?,?,?,?,?,?,?)", (purchase["id"], kind, fy, serial, number, json.dumps(paper, ensure_ascii=False), now.isoformat()))
            conn.execute("COMMIT")
        except BaseException:
            if conn.in_transaction:
                conn.execute("ROLLBACK")
            raise
    return {"number": number, "kind": kind, **paper}


def sample(db_path: str, purchase: Dict[str, Any], plan_name: str) -> Dict[str, Any]:
    """What a TEST payment shows: marked, without a number, not kept."""
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        conn.row_factory = sqlite3.Row
        return {"number": "TEST", "kind": "invoice", **_paper(conn, db_path, purchase, plan_name, datetime.now(timezone.utc))}


def month(db_path: str, month: str) -> Dict[str, int]:
    """What we gave in one month (YYYY-MM): the GST in it is not ours, it is paid to the government."""
    out = {"invoices": 0, "credits": 0, "net_paise": 0, "gst_paise": 0}
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        try:
            rows = conn.execute("SELECT kind, data FROM plan_invoices").fetchall()
        except sqlite3.OperationalError:
            return out
    for kind, data in rows:
        p = json.loads(data)
        if p["date"][:7] != month:
            continue
        sign = -1 if kind == "credit" else 1
        out["credits" if sign < 0 else "invoices"] += 1
        out["net_paise"] += sign * p["net_paise"]
        out["gst_paise"] += sign * p["gst_paise"]
    return out


def _in_words(rupees: int) -> str:
    ones = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split()
    tens = "_ _ twenty thirty forty fifty sixty seventy eighty ninety".split()

    def small(n: int) -> str:
        return ones[n] if n < 20 else tens[n // 10] + ("" if n % 10 == 0 else f" {ones[n % 10]}")
    out = []
    for size, name in ((10_000_000, "crore"), (100_000, "lakh"), (1000, "thousand"), (100, "hundred")):
        if rupees >= size:
            out.append(f"{_in_words(rupees // size) if rupees // size > 99 else small(rupees // size)} {name}")
            rupees %= size
    if rupees or not out:
        out.append(small(rupees))
    return " ".join(out)


def page(p: Dict[str, Any]) -> str:
    """One A4 page, printed or saved as PDF from any browser. No script."""
    e, m = lambda v: html.escape(str(v or "")), lambda paise: f"₹{paise / 100:,.2f}"  # noqa: E731
    credit, test = p["kind"] == "credit", p["number"] == "TEST"
    state = lambda code: f"{pos_tax.STATE_CODES.get(code, '')} ({code})" if code else ""  # noqa: E731
    half = p["rate_bp"] / 200
    taxes = [(f"IGST {p['rate_bp'] / 100:g}%", p["igst_paise"])] if p["igst_paise"] else [(f"CGST {half:g}%", p["cgst_paise"]), (f"SGST {half:g}%", p["sgst_paise"])]
    rows = "".join(f"<tr><td colspan=2>{a}</td><td class=r>{m(b)}</td></tr>" for a, b in [("Taxable value", p["net_paise"]), *taxes])
    rupees, paise = divmod(p["total_paise"], 100)
    words = _in_words(rupees).capitalize() + " rupees" + (f" and {_in_words(paise)} paise" if paise else "") + " only"
    return f"""<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>{e(p['number'])}</title>
<style>body{{font:15px/1.5 system-ui,"Noto Sans Telugu",sans-serif;max-width:720px;margin:0 auto;padding:20px;color:#111;background:#fff}}h1{{font-size:21px;margin:0 0 12px}}
.two{{display:flex;flex-wrap:wrap;gap:16px;margin:14px 0}}.two>div{{flex:1 1 260px}}table{{width:100%;border-collapse:collapse;margin:14px 0}}td,th{{border:1px solid #999;padding:8px;text-align:left}}
.r{{text-align:right}}.m{{color:#555;font-size:13px}}.t{{border:2px solid #b00;color:#b00;padding:6px 10px;font-weight:700}}@media print{{body{{padding:0}}}}</style></head><body>
{'<p class=t>TEST: no real money, not a tax invoice</p>' if test else ''}<h1>{'Credit note' if credit else 'Tax invoice'}</h1>
<div><b>{e(p['number'])}</b> · {e(p['date'])}{f"<br>Against invoice {e(p.get('for'))} of {e(p.get('for_date'))}" if credit else ''}</div>
<div class=two><div><span class=m>From</span><br><b>{e(p['seller']['name'])}</b><br>{e(p['seller']['address'])}<br>GSTIN {e(p['seller']['gstin'])}</div>
<div><span class=m>To</span><br><b>{e(p['buyer']['name'])}</b><br>{e(p['buyer']['address'])}{f"<br>GSTIN {e(p['buyer']['gstin'])}" if p['buyer']['gstin'] else ''}<br><span class=m>Place of supply: {e(state(p['place']))}</span></div></div>
<table><tr><th>Service</th><th>SAC</th><th class=r>Amount</th></tr><tr><td>ASKODOX {e(p['plan'])}, 30 days</td><td>{e(p['seller']['sac'])}</td><td class=r>{m(p['net_paise'])}</td></tr>{rows}
<tr><td colspan=2><b>Total</b></td><td class=r><b>{m(p['total_paise'])}</b></td></tr></table><p>{e(words)}</p><p class=m>Reverse charge: No. Computer generated, no signature needed.</p></body></html>"""
