"""Gate check (camera team slice 5, boards 21 / 29; design camera-team-more section 7.10).

The guard at the gate takes ONE photo with the cart and the bill in it. One vision call counts the goods in the cart and
reads the bill's number and its printed item count. When the number is an ASKODOX bill of this shop from the last two
hours, that bill's own lines are counted instead. A difference of two or more says "please look once" (free goods can
be the reason); never "thief", never a customer name or phone, and the answer never stops anyone leaving.

Only a boss or a person with the `security` camera job can check. The phone blurs faces before sending. The photo is
never kept: only day counts (checked, same, different, unclear, guard said fine, guard said different)."""

from __future__ import annotations

import json
import re
import secrets
import sqlite3
from datetime import datetime, timedelta
from typing import Any, Dict, Optional

from app.services import camera_jobs as cj

BILL_BACK_HOURS = 2
DIFF_LOOK = 2
KEEP_DAYS = 30
PIECE_UNITS = {"pcs": 1, "pack": 1, "box": 1, "dozen": 12, "pair": 2, "bunch": 1, "tray": 1, "bag": 1, "bottle": 1}

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS camera_gate_days (business_id TEXT NOT NULL, day TEXT NOT NULL,"
    " checked INTEGER NOT NULL DEFAULT 0, same INTEGER NOT NULL DEFAULT 0, different INTEGER NOT NULL DEFAULT 0,"
    " unclear INTEGER NOT NULL DEFAULT 0, guard_fine INTEGER NOT NULL DEFAULT 0, guard_diff INTEGER NOT NULL DEFAULT 0,"
    " PRIMARY KEY (business_id, day))",
    "CREATE TABLE IF NOT EXISTS camera_gate_checks (token TEXT PRIMARY KEY, business_id TEXT NOT NULL, day TEXT NOT NULL,"
    " result TEXT NOT NULL, answered TEXT NOT NULL DEFAULT '', at TEXT NOT NULL)",
)

PROMPT = """You see ONE photo taken at a shop's exit gate: a shopping cart or bags, and a printed bill held next to it.
Do NOT describe, identify or mention any person. Answer ONLY this JSON:
{"cart_items": <number of separate goods / packets you can count in the cart or bags, or null if you cannot count>,
 "bill_no": "<the bill / invoice number printed on the bill, or empty>",
 "bill_items": <the total number of items / quantity printed on the bill (e.g. 'Items: 12' or 'Qty: 12'), or null>}
Count each packet, bottle or box once. Loose goods in one bag (vegetables, rice) count as one. If the photo is too dark
or the cart is hidden, give null."""

WORDS = {
    "same": ("సరిపోయింది ✓", "Matches ✓"),
    "unclear": ("ఫోటోలో సరిగా కనిపించలేదు. బండి, బిల్లు రెండూ కనిపించేలా మళ్లీ తీయండి.",
                "Not clear in the photo. Take it again with the cart and the bill both in view."),
}


class GateError(Exception):
    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _int(value: Any) -> Optional[int]:
    if isinstance(value, bool) or value is None:
        return None
    try:
        n = int(round(float(value)))
    except (TypeError, ValueError):
        return None
    return n if 0 <= n <= 500 else None


def clean(payload: Any) -> Dict[str, Any]:
    data = payload if isinstance(payload, dict) else {}
    if not data and isinstance(payload, str):
        try:
            data = json.loads(payload)
        except ValueError:
            data = {}
    no = re.sub(r"[^0-9A-Za-z/\-]", "", str(data.get("bill_no") or ""))[:30]
    return {"cart": _int(data.get("cart_items")), "bill_no": no, "printed": _int(data.get("bill_items"))}


def _digits(value: str) -> str:
    return re.sub(r"\D", "", value).lstrip("0")


class GateCheck:
    def __init__(self, jobs: cj.CameraJobs) -> None:
        self.jobs = jobs
        with self._connect() as conn:
            for stmt in SCHEMA:
                conn.execute(stmt)

    def _connect(self) -> sqlite3.Connection:
        return self.jobs._connect()

    def allowed(self, business_id: str, user: str) -> bool:
        role = self.jobs._role(business_id, user)
        if role in cj.BOSSES:
            return True
        with self._connect() as conn:
            return "security" in self.jobs._jobs_of(conn, business_id, self.jobs._my_key(business_id, user))

    def _bill_pieces(self, business_id: str, bill_no: str, now: datetime) -> Optional[int]:
        """An ASKODOX bill of this shop from the last two hours: pieces = piece items' quantity + 1 per loose line."""
        want = _digits(bill_no)
        if not want:
            return None
        since = (now - timedelta(hours=BILL_BACK_HOURS)).isoformat()
        store = self.jobs.store
        with store._connect() as conn:
            rows = conn.execute("SELECT id, number, issued_at FROM pos_invoices WHERE business_id = ? AND doc_kind = 'invoice'"
                                " AND status != 'cancelled' AND issued_at >= ? ORDER BY issued_at DESC LIMIT 400",
                                (business_id, since[:10])).fetchall()
            match = None
            for r in rows:
                at = cj._parse(r["issued_at"])
                if at is None or at < now - timedelta(hours=BILL_BACK_HOURS):
                    continue
                if _digits(str(r["number"])) == want:
                    match = r["id"]
                    break
            if match is None:
                return None
            lines = conn.execute("SELECT unit, qty_milli FROM pos_invoice_lines WHERE invoice_id = ?", (match,)).fetchall()
        pieces = 0
        for line in lines:
            each = PIECE_UNITS.get(str(line["unit"]))
            pieces += round(int(line["qty_milli"]) / 1000 * each) if each else 1
        return pieces

    def check(self, business_id: str, user: str, picture: bytes, mime: str, image_service: Any) -> Dict[str, Any]:
        if not self.allowed(business_id, user):
            raise GateError(403, "security_only", "Only the owner, a manager or a person with the security job checks the gate.")
        payload: Any = None
        if image_service is not None and hasattr(image_service, "analyze_with_prompt"):
            try:
                payload, _calls = image_service.analyze_with_prompt([(picture, mime or "image/jpeg")], PROMPT,
                                                                    max_models=1, allow_second_provider=False)
            except Exception:
                payload = None
        seen = clean(payload)
        now = cj._now()
        day = now.astimezone(cj.IST).date().isoformat()
        ours = self._bill_pieces(business_id, seen["bill_no"], now) if seen["bill_no"] else None
        bill = ours if ours is not None else seen["printed"]
        cart = seen["cart"]
        if cart is None or bill is None:
            result = "unclear"
            te, en = WORDS["unclear"]
        elif abs(cart - bill) >= DIFF_LOOK:
            result = "different"
            te = f"బండిలో {cart}, బిల్లులో {bill}: ఒకసారి చూడండి (ఉచిత సరుకులు ఉండొచ్చు)"
            en = f"{cart} in the cart, {bill} on the bill: please look once (there may be free goods)"
        else:
            result = "same"
            te, en = WORDS["same"]
        token = secrets.token_urlsafe(12)
        with self._connect() as conn:
            conn.execute("INSERT OR IGNORE INTO camera_gate_days (business_id, day) VALUES (?, ?)", (business_id, day))
            conn.execute(f"UPDATE camera_gate_days SET checked = checked + 1, {result} = {result} + 1"
                         " WHERE business_id = ? AND day = ?", (business_id, day))
            conn.execute("INSERT INTO camera_gate_checks (token, business_id, day, result, at) VALUES (?, ?, ?, ?, ?)",
                         (token, business_id, day, result, now.isoformat()))
            old = (now - timedelta(days=KEEP_DAYS)).astimezone(cj.IST).date().isoformat()
            conn.execute("DELETE FROM camera_gate_days WHERE business_id = ? AND day < ?", (business_id, old))
            conn.execute("DELETE FROM camera_gate_checks WHERE at < ?", ((now - timedelta(days=2)).isoformat(),))
        return {"result": result, "cart": cart, "bill": bill, "askodox_bill": ours is not None, "token": token,
                "te": te, "en": en, "charge": result != "unclear"}

    def answer(self, business_id: str, user: str, token: str, answer: str) -> Dict[str, Any]:
        """The guard's "fine" / "different" after a check: only counted, nothing else happens."""
        if answer not in ("fine", "different"):
            raise GateError(400, "answer", "Answer fine or different.")
        if not self.allowed(business_id, user):
            raise GateError(403, "security_only", "Only the gate people answer.")
        with self._connect() as conn:
            row = conn.execute("SELECT day, answered FROM camera_gate_checks WHERE token = ? AND business_id = ?",
                               (str(token)[:40], business_id)).fetchone()
            if row is None:
                raise GateError(404, "token", "This check is too old.")
            if not row["answered"]:
                col = "guard_fine" if answer == "fine" else "guard_diff"
                conn.execute(f"UPDATE camera_gate_days SET {col} = {col} + 1 WHERE business_id = ? AND day = ?",
                             (business_id, row["day"]))
                conn.execute("UPDATE camera_gate_checks SET answered = ? WHERE token = ?", (answer, str(token)[:40]))
        return {"ok": True}

    def day(self, business_id: str, day: str) -> Dict[str, int]:
        with self._connect() as conn:
            row = conn.execute("SELECT checked, same, different, unclear, guard_fine, guard_diff FROM camera_gate_days"
                               " WHERE business_id = ? AND day = ?", (business_id, day)).fetchone()
        keys = ("checked", "same", "different", "unclear", "guard_fine", "guard_diff")
        return {k: int(row[k]) if row else 0 for k in keys}


def service(container: Any) -> GateCheck:
    existing = getattr(container, "gate_check", None)
    if existing is None:
        existing = GateCheck(cj.service(container))
        try:
            container.gate_check = existing
        except Exception:
            pass
    return existing
