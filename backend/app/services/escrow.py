"""Safe pay for cart orders through a licensed payment partner (owner 2026-12-11, marketplace gap 7; design
docs/designs/marketplace-gaps 3.7 + 8).

ASKODOX never holds the money. The partner (Razorpay Route "on hold" transfers) collects one payment for a basket,
holds each shop's share and releases it after delivery; until the owner signs up with a partner only the SANDBOX
works, for testers only, and every screen says TEST (no money moves, no invoice is ever marked paid).

Gates: Command Center flag ``payments.escrow`` (default OFF) AND env ``ASKODOX_ESCROW_PROVIDER`` = ``sandbox`` |
``razorpay_route``. Razorpay Route also needs the stored razorpay keys, ``ASKODOX_PAYMENTS_LIVE_APPROVED=yes`` for live
keys, and the shop's linked account id (``pos_businesses.escrow_account``, set only by staff).

Hold life: CREATED (basket checked out, orders wait in ``awaiting_pay``) -> HELD (money with the partner; the orders go
to the shops) -> RELEASED (delivered with proof + the shop's return window over) | REFUNDED (shop refused / cancelled,
or staff decided) | PART_REFUNDED (a return, or the bill came out lower) | CANCELLED (never paid) | DISPUTED (the
buyer said there is a problem; release stops until staff decide). Every change is ``UPDATE ... WHERE status = old``
and written to ``escrow_events``."""
from __future__ import annotations

import hashlib
import hmac
import json
import os
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Mapping, Optional, Tuple

from app.database.columns import add_column
from app.services.pos_store import PosError, _id

FLAG = "payments.escrow"
PROVIDER_ENV = "ASKODOX_ESCROW_PROVIDER"
PROVIDERS = ("sandbox", "razorpay_route")
PAY_WINDOW = timedelta(minutes=15)
BUYER_SILENT_DAYS = 7          # no buyer problem for 7 days after "delivered" = delivered
DEFAULT_RETURN_DAYS = 2
DONE_STAGES = ("delivered", "handed", "served", "done")
DEAD_STAGES = ("rejected", "cancelled")
API = "https://api.razorpay.com/v1"
PARTNER_TE = {"sandbox": "TEST (డబ్బు కదలదు)", "razorpay_route": "Razorpay"}

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS escrow_holds (id TEXT PRIMARY KEY, basket_id TEXT NOT NULL, order_id TEXT NOT NULL,"
    " business_id TEXT NOT NULL, buyer_user TEXT NOT NULL, amount_paise INTEGER NOT NULL, status TEXT NOT NULL,"
    " provider TEXT NOT NULL, provider_order TEXT NOT NULL DEFAULT '', provider_payment TEXT NOT NULL DEFAULT '',"
    " provider_transfer TEXT NOT NULL DEFAULT '', release_after TEXT NOT NULL DEFAULT '',"
    " refunded_paise INTEGER NOT NULL DEFAULT 0, buyer_ok INTEGER NOT NULL DEFAULT 0, note TEXT NOT NULL DEFAULT '',"
    " created_at TEXT NOT NULL, updated_at TEXT NOT NULL, UNIQUE (order_id))",
    "CREATE INDEX IF NOT EXISTS escrow_holds_basket ON escrow_holds (basket_id)",
    "CREATE INDEX IF NOT EXISTS escrow_holds_status ON escrow_holds (status, updated_at)",
    "CREATE TABLE IF NOT EXISTS escrow_events (id TEXT PRIMARY KEY, hold_id TEXT NOT NULL, basket_id TEXT NOT NULL,"
    " event TEXT NOT NULL, amount_paise INTEGER NOT NULL DEFAULT 0, actor TEXT NOT NULL, detail TEXT NOT NULL DEFAULT '',"
    " at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS escrow_events_hold ON escrow_events (hold_id, at)",
)


def provider_name(env: Optional[Mapping[str, str]] = None) -> str:
    value = str((env if env is not None else os.environ).get(PROVIDER_ENV) or "").strip().lower()
    return value if value in PROVIDERS else ""


def _rupees(paise: int) -> str:
    return f"₹{paise / 100:,.0f}" if paise % 100 == 0 else f"₹{paise / 100:,.2f}"


# --------------------------------------------------------------------------------------------- providers ---
class SandboxProvider:
    """No money moves. Only testers reach it; every reply says TEST."""
    name = "sandbox"
    test = True

    def create_order(self, basket_id: str, holds: List[Dict[str, Any]]) -> Dict[str, Any]:
        return {"order": f"sbxord_{basket_id[-16:]}", "amount_paise": sum(h["amount_paise"] for h in holds)}

    def transfers(self, payment_id: str) -> Dict[str, str]:
        return {}

    def release(self, hold: Dict[str, Any]) -> bool:
        return True

    def refund(self, hold: Dict[str, Any], amount_paise: int) -> bool:
        return True


class RazorpayRoute:
    """Razorpay Route: one order with one on-hold transfer per shop; release = on_hold 0; refund = transfer reversal,
    then a refund of the same amount to the buyer. Every call carries an idempotency key ``hold:action``."""
    name = "razorpay_route"
    test = False

    def __init__(self, registry: Any, http: Callable[..., Tuple[int, Any]],
                 env: Optional[Mapping[str, str]] = None) -> None:
        self.registry = registry
        self.http = http
        self.env = env if env is not None else os.environ

    def _auth(self) -> Tuple[str, str]:
        return self.registry.config_value("razorpay", "key_id"), self.registry.secret("razorpay", "key_secret")

    def ready(self) -> bool:
        key_id, secret = self._auth()
        if not key_id or not secret:
            return False
        if str(key_id).startswith("rzp_live_"):
            from app.services.commerce_finance import live_payments_approved

            return live_payments_approved(dict(self.env))
        return True

    def _call(self, method: str, path: str, key: str, body: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        kwargs: Dict[str, Any] = {"auth": self._auth(), "headers": {"X-Idempotency-Key": key[:64]}}
        if body is not None:
            kwargs["json"] = body
        status, out = self.http(method, f"{API}{path}", **kwargs)
        if not 200 <= int(status) < 300:
            err = (out or {}).get("error") if isinstance(out, dict) else None
            raise PosError(502, "partner", f"Payment partner said no ({(err or {}).get('code') or status}).")
        return out if isinstance(out, dict) else {}

    def create_order(self, basket_id: str, holds: List[Dict[str, Any]]) -> Dict[str, Any]:
        total = sum(h["amount_paise"] for h in holds)
        out = self._call("POST", "/orders", f"{basket_id}:order", {
            "amount": total, "currency": "INR", "receipt": basket_id[:40], "notes": {"escrow_basket": basket_id},
            "transfers": [{"account": h["account"], "amount": h["amount_paise"], "currency": "INR", "on_hold": 1,
                           "notes": {"escrow_hold": h["id"]}} for h in holds]})
        key_id, _ = self._auth()
        return {"order": str(out.get("id") or ""), "amount_paise": total, "key_id": key_id}

    def verify(self, order_id: str, payment_id: str, signature: str) -> bool:
        _, secret = self._auth()
        if not secret or not signature:
            return False
        expected = hmac.new(secret.encode(), f"{order_id}|{payment_id}".encode(), hashlib.sha256).hexdigest()
        return hmac.compare_digest(expected, signature.strip())

    def transfers(self, payment_id: str) -> Dict[str, str]:
        out = self._call("GET", f"/payments/{payment_id}/transfers", f"{payment_id}:transfers")
        found = {}
        for t in out.get("items") or []:
            hold = ((t.get("notes") or {}).get("escrow_hold")) or ""
            if hold and t.get("id"):
                found[hold] = str(t["id"])
        return found

    def release(self, hold: Dict[str, Any]) -> bool:
        if not hold.get("provider_transfer"):
            return False
        self._call("PATCH", f"/transfers/{hold['provider_transfer']}", f"{hold['id']}:release", {"on_hold": 0})
        return True

    def refund(self, hold: Dict[str, Any], amount_paise: int) -> bool:
        if not hold.get("provider_transfer") or not hold.get("provider_payment"):
            return False
        n = int(hold.get("refunded_paise") or 0)
        self._call("POST", f"/transfers/{hold['provider_transfer']}/reversals", f"{hold['id']}:rev:{n}",
                   {"amount": amount_paise})
        self._call("POST", f"/payments/{hold['provider_payment']}/refund", f"{hold['id']}:ref:{n}",
                   {"amount": amount_paise, "notes": {"escrow_hold": hold["id"]}})
        return True


# ---------------------------------------------------------------------------------------------- service ---
class SafePay:
    def __init__(self, desk: Any, cart: Any, *, providers: Optional[Dict[str, Any]] = None,
                 env: Optional[Mapping[str, str]] = None, clock: Optional[Callable[[], datetime]] = None,
                 notify: Optional[Callable[[str, str, str, str, str], Any]] = None) -> None:
        self.desk = desk
        self.cart = cart
        self.store = desk.store
        self.env = env if env is not None else os.environ
        self.providers = providers or {"sandbox": SandboxProvider()}
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        self.notify = notify
        with self.store._tx() as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            cols = {r[1] for r in conn.execute("PRAGMA table_info(pos_businesses)")}
            if "escrow_account" not in cols:
                add_column(conn, "ALTER TABLE pos_businesses ADD COLUMN escrow_account TEXT NOT NULL DEFAULT ''")

    # ----------------------------------------------------------------------------------------- gates ---
    def provider(self) -> Optional[Any]:
        name = provider_name(self.env)
        return self.providers.get(name) if name else None

    def ok_for(self, user: str, business_ids: List[str], *, flag_on: bool, tester: bool) -> Dict[str, bool]:
        """Which shops can take safe pay for this buyer right now."""
        prov = self.provider()
        if not flag_on or prov is None:
            return {b: False for b in business_ids}
        if prov.name == "sandbox":
            return {b: bool(tester) for b in business_ids}
        if not getattr(prov, "ready", lambda: False)():
            return {b: False for b in business_ids}
        with self.store._connect() as conn:
            accounts = {r["id"]: r["escrow_account"] for r in conn.execute(
                f"SELECT id, escrow_account FROM pos_businesses WHERE id IN ({','.join('?' * len(business_ids))})",
                business_ids)} if business_ids else {}
        return {b: bool(accounts.get(b)) for b in business_ids}

    # ------------------------------------------------------------------------------------------ util ---
    def _now(self) -> str:
        return self.clock().isoformat()

    def _event(self, conn: sqlite3.Connection, hold: Dict[str, Any], event: str, actor: str, amount: int = 0,
               detail: str = "") -> None:
        conn.execute("INSERT INTO escrow_events (id, hold_id, basket_id, event, amount_paise, actor, detail, at)"
                     " VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                     (_id("esev"), hold["id"], hold["basket_id"], event, amount, actor, detail[:300], self._now()))

    def _move(self, conn: sqlite3.Connection, hold: Dict[str, Any], old: str, new: str, actor: str,
              detail: str = "", **fields: Any) -> bool:
        sets = ", ".join([f"{k} = ?" for k in fields] + ["status = ?", "updated_at = ?"])
        changed = conn.execute(f"UPDATE escrow_holds SET {sets} WHERE id = ? AND status = ?",
                               (*fields.values(), new, self._now(), hold["id"], old)).rowcount
        if changed:
            self._event(conn, hold, new.lower(), actor, int(fields.get("refunded_paise") or hold["amount_paise"]), detail)
        return bool(changed)

    def _holds(self, conn: sqlite3.Connection, basket_id: str) -> List[Dict[str, Any]]:
        return [dict(r) for r in conn.execute("SELECT * FROM escrow_holds WHERE basket_id = ? ORDER BY created_at",
                                              (basket_id,))]

    def _provider_for(self, hold: Dict[str, Any]) -> Any:
        prov = self.providers.get(hold["provider"])
        if prov is None:
            raise PosError(503, "partner", "Safe pay partner is not set up here.")
        return prov

    # ----------------------------------------------------------------------------------------- start ---
    def start(self, user: str, basket_id: str) -> Dict[str, Any]:
        basket = self.cart.basket_row(basket_id)
        if basket is None or basket["user_id"] != user:
            raise PosError(404, "basket", "Basket not found.")
        prov = self.provider()
        if prov is None:
            raise PosError(503, "escrow_off", "సేఫ్ పే ఇప్పుడు లేదు (safe pay is off).")
        with self.store._tx() as conn:
            if not self._holds(conn, basket_id):
                for placed in json.loads(basket["order_ids"] or "[]"):
                    if placed.get("pay_way") != "escrow":
                        continue
                    conn.execute(
                        "INSERT INTO escrow_holds (id, basket_id, order_id, business_id, buyer_user, amount_paise,"
                        " status, provider, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, 'CREATED', ?, ?, ?)",
                        (_id("esc"), basket_id, placed["order_id"], placed["business_id"], user,
                         int(placed["total_paise"]), prov.name, self._now(), self._now()))
            holds = self._holds(conn, basket_id)
            accounts = {r["id"]: r["escrow_account"] or "" for r in conn.execute(
                f"SELECT id, escrow_account FROM pos_businesses WHERE id IN ({','.join('?' * len(holds))})",
                [h["business_id"] for h in holds])} if holds else {}
        if not holds:
            raise PosError(409, "no_escrow", "ఈ బాస్కెట్‌లో సేఫ్ పే ఆర్డర్ లేదు (no safe-pay order here).")
        if not holds[0]["provider_order"]:
            made = prov.create_order(basket_id, [{**h, "account": accounts.get(h["business_id"], "")} for h in holds])
            with self.store._tx() as conn:
                conn.execute("UPDATE escrow_holds SET provider_order = ? WHERE basket_id = ? AND provider_order = ''",
                             (made["order"], basket_id))
            self.cart.set_escrow(basket_id, made["order"])
        return self.view(user, basket_id)

    def view(self, user: str, basket_id: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            holds = [h for h in self._holds(conn, basket_id) if h["buyer_user"] == user]
            names = {r["id"]: r["name"] for r in conn.execute(
                f"SELECT id, name FROM pos_businesses WHERE id IN ({','.join('?' * len(holds))})",
                [h["business_id"] for h in holds])} if holds else {}
        if not holds:
            raise PosError(404, "escrow", "No safe pay for this basket.")
        prov_name = holds[0]["provider"]
        test = prov_name == "sandbox"
        total = sum(h["amount_paise"] for h in holds)
        status = holds[0]["status"] if len({h["status"] for h in holds}) == 1 else "MIXED"
        partner = PARTNER_TE.get(prov_name, prov_name)
        if status == "CREATED":
            reply = (("TEST · " if test else "") + f"{len(holds)} షాప్‌లకు {_rupees(total)} ఒకేసారి కట్టనా? డబ్బు {partner}"
                     " దగ్గర ఉంటుంది, ASKODOX దగ్గర కాదు; డెలివరీ తర్వాతే షాప్‌కి వెళ్తుంది. అవును / సరిచెయ్యి / కాదు")
        elif status in ("HELD", "MIXED"):
            reply = (("TEST · " if test else "") + f"{_rupees(total)} {partner} దగ్గర సురక్షితంగా ఉంది. డెలివరీ తర్వాత"
                     " షాప్‌కి వెళ్తుంది. అందిందా? అవును / సరిచెయ్యి / కాదు")
        elif status == "CANCELLED":
            reply = "కట్టలేదు, ఆర్డర్లు రద్దయ్యాయి."
        else:
            reply = ""
        out: Dict[str, Any] = {
            "basket_id": basket_id, "provider": prov_name, "test": test, "status": status, "total_paise": total,
            "holds": [{"id": h["id"], "order_id": h["order_id"], "business_id": h["business_id"],
                       "shop": names.get(h["business_id"], ""), "amount_paise": h["amount_paise"], "status": h["status"],
                       "refunded_paise": h["refunded_paise"], "release_after": h["release_after"],
                       "buyer_ok": bool(h["buyer_ok"])} for h in holds],
            "reply": reply}
        if status == "CREATED" and not test:
            prov = self.providers.get(prov_name)
            key_id = prov._auth()[0] if prov is not None and hasattr(prov, "_auth") else ""
            out["checkout"] = {"key_id": key_id, "order_id": holds[0]["provider_order"], "amount": total,
                               "currency": "INR", "name": "ASKODOX", "notes": {"escrow_basket": basket_id}}
        return out

    # ------------------------------------------------------------------------------------------- pay ---
    def _all_held(self, basket_id: str, actor: str, payment_id: str = "", transfers: Optional[Dict[str, str]] = None,
                  ) -> List[str]:
        moved = []
        with self.store._tx() as conn:
            for h in self._holds(conn, basket_id):
                if h["status"] != "CREATED":
                    continue
                if self._move(conn, h, "CREATED", "HELD", actor, provider_payment=payment_id,
                              provider_transfer=(transfers or {}).get(h["id"], "")):
                    moved.append(h["order_id"])
        for order_id in moved:
            try:
                view = self.desk.release_awaiting(order_id)
            except Exception:
                view = None
                import logging

                logging.getLogger(__name__).exception("escrow: release_awaiting failed for %s", order_id)
            if view is None:  # the order lapsed / was cancelled meanwhile -> the money goes back at the next run
                pass
        return moved

    def pay_sandbox(self, user: str, basket_id: str, answer: str) -> Dict[str, Any]:
        """The TEST pay sheet (అవును / సరిచెయ్యి / కాదు; owner 2026-12-20: no ఆపు): అవును = pretend paid (money HELD);
        కాదు (API "no", or the old "stop" from older phones) = nothing paid, the orders are cancelled. సరిచెయ్యి is the
        app's (back to the cart), nothing is sent here. A partner basket pays only on the partner's own page, but కాదు
        still cancels it while nothing is paid."""
        with self.store._connect() as conn:
            holds = [h for h in self._holds(conn, basket_id) if h["buyer_user"] == user]
        if not holds:
            raise PosError(404, "escrow", "No safe pay for this basket.")
        if holds[0]["provider"] != "sandbox" and answer == "yes":
            raise PosError(409, "provider", "This basket pays through the partner's own page.")
        if answer == "yes":
            self._all_held(basket_id, f"sandbox:{user}", payment_id=f"sbxpay_{basket_id[-16:]}")
        else:
            self._cancel_unpaid(basket_id, user, f"buyer:{user}")
        return self.view(user, basket_id)

    def _cancel_unpaid(self, basket_id: str, user: str, actor: str) -> None:
        with self.store._tx() as conn:
            holds = [h for h in self._holds(conn, basket_id) if h["status"] == "CREATED"]
            for h in holds:
                self._move(conn, h, "CREATED", "CANCELLED", actor)
        for h in holds:
            try:
                self.desk.cancel_mine(h["buyer_user"], h["order_id"])
            except PosError:
                pass

    def buyer_of(self, basket_id: str) -> Optional[str]:
        """The one buyer of a safe-pay basket (the hosted checkout page has no app session)."""
        with self.store._connect() as conn:
            row = conn.execute("SELECT buyer_user FROM escrow_holds WHERE basket_id = ? LIMIT 1", (basket_id,)).fetchone()
        return str(row["buyer_user"]) if row else None

    def confirm(self, user: str, basket_id: str, order_id: str, payment_id: str, signature: str) -> Dict[str, Any]:
        """Razorpay checkout success: the signature proves it; the transfers are read back from Razorpay."""
        with self.store._connect() as conn:
            holds = [h for h in self._holds(conn, basket_id) if h["buyer_user"] == user]
        if not holds or holds[0]["provider_order"] != order_id:
            raise PosError(404, "escrow", "No safe pay for this basket.")
        prov = self._provider_for(holds[0])
        if not getattr(prov, "verify", lambda *a: False)(order_id, payment_id, signature):
            raise PosError(400, "signature", "Payment could not be checked.")
        self._all_held(basket_id, f"checkout:{user}", payment_id=payment_id, transfers=prov.transfers(payment_id))
        return self.view(user, basket_id)

    def on_razorpay_event(self, event: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        """A signed Razorpay webhook (already verified by the caller) for a safe-pay basket. None = not ours."""
        payload = event.get("payload") or {}
        pay = (payload.get("payment") or {}).get("entity") or {}
        basket_id = str((pay.get("notes") or {}).get("escrow_basket") or "")
        if not basket_id:
            return None
        with self.store._connect() as conn:
            holds = self._holds(conn, basket_id)
        if not holds or (pay.get("order_id") and holds[0]["provider_order"] != pay.get("order_id")):
            return {"ignored": True}
        if event.get("event") in ("payment.captured", "order.paid") and pay.get("id"):
            if int(pay.get("amount") or 0) != sum(h["amount_paise"] for h in holds):
                return {"mismatch": True}
            prov = self._provider_for(holds[0])
            moved = self._all_held(basket_id, "webhook:razorpay", payment_id=str(pay["id"]),
                                   transfers=prov.transfers(str(pay["id"])))
            return {"held": len(moved)}
        return {"ignored": True}

    # ------------------------------------------------------------------------------------ buyer says ---
    def buyer_says(self, user: str, basket_id: str, order_id: str, answer: str) -> Dict[str, Any]:
        """అందింది (got it) = delivery proof; సమస్య (problem) = DISPUTED, release stops, staff decide."""
        with self.store._tx() as conn:
            hold = conn.execute("SELECT * FROM escrow_holds WHERE basket_id = ? AND order_id = ? AND buyer_user = ?",
                                (basket_id, order_id, user)).fetchone()
            if hold is None:
                raise PosError(404, "escrow", "No safe pay for this order.")
            hold = dict(hold)
            if answer == "received":
                if hold["status"] == "HELD":
                    conn.execute("UPDATE escrow_holds SET buyer_ok = 1, updated_at = ? WHERE id = ?", (self._now(), hold["id"]))
                    self._event(conn, hold, "buyer_received", f"buyer:{user}")
            elif answer == "problem":
                self._move(conn, hold, "HELD", "DISPUTED", f"buyer:{user}", "buyer said there is a problem")
            else:
                raise PosError(400, "answer", "answer is received or problem.")
        return self.view(user, basket_id)

    # ------------------------------------------------------------------------------------- the job ---
    def _return_days(self, conn: sqlite3.Connection, business_id: str) -> Optional[int]:
        try:
            r = conn.execute("SELECT enabled, days FROM pos_return_rules WHERE business_id = ?", (business_id,)).fetchone()
        except sqlite3.OperationalError:
            return DEFAULT_RETURN_DAYS
        if r is None:
            return DEFAULT_RETURN_DAYS
        if not r["enabled"]:
            return 0
        return int(r["days"]) if r["days"] is not None else DEFAULT_RETURN_DAYS

    def _proof(self, conn: sqlite3.Connection, hold: Dict[str, Any], order: Dict[str, Any], now: datetime) -> bool:
        if hold["buyer_ok"]:
            return True
        try:
            if conn.execute("SELECT 1 FROM pos_dlv_jobs WHERE desk_order_id = ? AND proof = 'code'",
                            (order["id"],)).fetchone():
                return True
        except sqlite3.OperationalError:
            pass
        at = order.get("delivered_at")
        if at:
            try:
                return now - datetime.fromisoformat(at) >= timedelta(days=BUYER_SILENT_DAYS)
            except ValueError:
                return False
        return False

    def _returns(self, conn: sqlite3.Connection, invoice_id: Optional[str]) -> Tuple[bool, int]:
        """(a return is still open, money already agreed back) for the order's bill."""
        if not invoice_id:
            return False, 0
        try:
            rows = conn.execute("SELECT status, refund_paise FROM pos_returns WHERE invoice_id = ?", (invoice_id,)).fetchall()
        except sqlite3.OperationalError:
            return False, 0
        open_ = any(r["status"] not in ("refunded", "rejected", "declined", "cancelled", "closed") for r in rows)
        back = sum(int(r["refund_paise"] or 0) for r in rows if r["status"] == "refunded")
        return open_, back

    def _bill_total(self, conn: sqlite3.Connection, invoice_id: Optional[str]) -> Optional[int]:
        if not invoice_id:
            return None
        inv = conn.execute("SELECT totals FROM pos_invoices WHERE id = ?", (invoice_id,)).fetchone()
        if inv is None:
            return None
        totals = json.loads(inv["totals"] or "{}")
        return int(totals.get("grand_total_paise") or totals.get("total_paise") or 0)

    def _refund(self, hold: Dict[str, Any], amount: int, actor: str, why: str, full: bool = False) -> bool:
        amount = min(amount, hold["amount_paise"] - int(hold["refunded_paise"] or 0))
        if amount <= 0:
            return False
        try:
            self._provider_for(hold).refund(hold, amount)
        except PosError:
            import logging

            logging.getLogger(__name__).exception("escrow: refund failed for %s", hold["id"])
            return False
        refunded = int(hold["refunded_paise"] or 0) + amount
        new = "REFUNDED" if full or refunded >= hold["amount_paise"] else "PART_REFUNDED"
        with self.store._tx() as conn:
            moved = self._move(conn, hold, hold["status"], new, actor, why, refunded_paise=refunded)
        if moved:
            hold.update(status=new, refunded_paise=refunded)
            self._tell(hold["buyer_user"], "సేఫ్ పే రీఫండ్", f"{_rupees(amount)} తిరిగి వస్తోంది ({why}).", hold)
        return moved

    def _tell(self, user: str, title: str, body: str, hold: Dict[str, Any]) -> None:
        if self.notify and user:
            try:
                self.notify(user, title, body, "/orders", f"escrow:{hold['id']}:{hold['status']}")
            except Exception:
                pass

    def run(self) -> Dict[str, int]:
        """Every 5 minutes: lapse unpaid, refund refused / cancelled, trim to the bill, release after proof + window."""
        now = self.clock()
        counts = {"lapsed": 0, "refunded": 0, "trimmed": 0, "released": 0}
        with self.store._connect() as conn:
            holds = [dict(r) for r in conn.execute(
                "SELECT * FROM escrow_holds WHERE status IN ('CREATED', 'HELD', 'PART_REFUNDED') LIMIT 2000")]
        for hold in holds:
            with self.store._connect() as conn:  # read first, act after (no write while a read is open)
                row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (hold["order_id"],)).fetchone()
                order = dict(row) if row is not None else None
                bill = self._bill_total(conn, order["invoice_id"]) if order else None
                days = self._return_days(conn, hold["business_id"])
                proof = bool(order) and self._proof(conn, hold, order, now)
                open_return, back = self._returns(conn, order["invoice_id"]) if order else (False, 0)
            if hold["status"] == "CREATED":
                late = now - datetime.fromisoformat(hold["created_at"]) > PAY_WINDOW + timedelta(minutes=1)
                if late or order is None or order["stage"] in DEAD_STAGES:
                    with self.store._tx() as tx:
                        if self._move(tx, hold, "CREATED", "CANCELLED", "system:escrow", "not paid in time"):
                            counts["lapsed"] += 1
                continue
            if order is None or order["stage"] in DEAD_STAGES:
                if self._refund(hold, hold["amount_paise"], "system:escrow", "షాప్ ఆర్డర్ తీసుకోలేదు", full=True):
                    counts["refunded"] += 1
                continue
            if bill is not None and bill < hold["amount_paise"] - int(hold["refunded_paise"] or 0) \
                    and "trimmed" not in (hold.get("note") or ""):
                extra = hold["amount_paise"] - int(hold["refunded_paise"] or 0) - bill
                if self._refund(hold, extra, "system:escrow", "బిల్ తక్కువ వచ్చింది"):
                    with self.store._tx() as tx:
                        tx.execute("UPDATE escrow_holds SET note = 'trimmed' WHERE id = ?", (hold["id"],))
                    hold["note"] = "trimmed"
                    counts["trimmed"] += 1
            if order["stage"] not in DONE_STAGES or not proof:
                continue
            start_at = datetime.fromisoformat(order["delivered_at"]) if order.get("delivered_at") else now
            if days and now < start_at + timedelta(days=days):
                if not hold["release_after"]:
                    with self.store._tx() as tx:
                        tx.execute("UPDATE escrow_holds SET release_after = ? WHERE id = ?",
                                   ((start_at + timedelta(days=days)).isoformat(), hold["id"]))
                continue
            if open_return:
                continue
            if back > int(hold["refunded_paise"] or 0):
                self._refund(hold, back - int(hold["refunded_paise"] or 0), "system:escrow", "రిటర్న్")
            if hold["status"] == "REFUNDED":
                continue
            try:
                self._provider_for(hold).release(hold)
            except PosError:
                import logging

                logging.getLogger(__name__).exception("escrow: release failed for %s", hold["id"])
                continue
            owner = None
            with self.store._tx() as tx:
                if self._move(tx, hold, hold["status"], "RELEASED", "system:escrow", "delivered + return window over"):
                    counts["released"] += 1
                    owner = tx.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?",
                                       (hold["business_id"],)).fetchone()
            if owner is not None:
                paid = hold["amount_paise"] - int(hold["refunded_paise"] or 0)
                self._tell(owner["owner_user_id"], "సేఫ్ పే", f"{_rupees(paid)} మీ ఖాతాకి విడుదలైంది.", hold)
        return counts

    # ------------------------------------------------------------------------------------- staff ---
    def admin_list(self, status: str = "", limit: int = 200) -> Dict[str, Any]:
        with self.store._connect() as conn:
            if status:
                rows = conn.execute("SELECT * FROM escrow_holds WHERE status = ? ORDER BY updated_at DESC LIMIT ?",
                                    (status, limit)).fetchall()
            else:
                rows = conn.execute("SELECT * FROM escrow_holds ORDER BY updated_at DESC LIMIT ?", (limit,)).fetchall()
            sums = {r["status"]: {"n": r["n"], "paise": r["p"]} for r in conn.execute(
                "SELECT status, COUNT(*) AS n, SUM(amount_paise - refunded_paise) AS p FROM escrow_holds GROUP BY status")}
        return {"provider": provider_name(self.env), "holds": [dict(r) for r in rows], "by_status": sums}

    def staff_decide(self, hold_id: str, decision: str, actor: str) -> Dict[str, Any]:
        """A DISPUTED hold: release to the shop, or refund the buyer."""
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM escrow_holds WHERE id = ?", (hold_id,)).fetchone()
        if row is None:
            raise PosError(404, "escrow", "Hold not found.")
        hold = dict(row)
        if hold["status"] != "DISPUTED":
            raise PosError(409, "status", "Only a disputed hold waits for staff.")
        if decision == "refund":
            self._refund(hold, hold["amount_paise"] - int(hold["refunded_paise"] or 0), actor, "staff decided", full=True)
        elif decision == "release":
            self._provider_for(hold).release(hold)
            with self.store._tx() as tx:
                self._move(tx, hold, "DISPUTED", "RELEASED", actor, "staff decided")
        else:
            raise PosError(400, "decision", "decision is release or refund.")
        with self.store._connect() as conn:
            return dict(conn.execute("SELECT * FROM escrow_holds WHERE id = ?", (hold_id,)).fetchone())

    def shop_lines(self, business_id: str) -> List[Dict[str, Any]]:
        """What a shop sees: its own held money only (never other shops of the basket)."""
        with self.store._connect() as conn:
            rows = conn.execute("SELECT order_id, amount_paise, refunded_paise, status, provider, release_after FROM"
                                " escrow_holds WHERE business_id = ? AND status IN ('HELD', 'PART_REFUNDED', 'DISPUTED')"
                                " ORDER BY created_at DESC LIMIT 100", (business_id,)).fetchall()
        return [{**dict(r), "test": r["provider"] == "sandbox",
                 "text": ("TEST · " if r["provider"] == "sandbox" else "")
                 + f"{_rupees(r['amount_paise'] - r['refunded_paise'])} హోల్డ్‌లో, డెలివరీ తర్వాత వస్తుంది"} for r in rows]
