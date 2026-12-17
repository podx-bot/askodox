"""Share a new bank-SMS wording one phone learned with every phone (owner 2026-11-23, decided again 2026-12-14).

When a person answers a ❓ row ("came in" / "went out" / "not a payment") or fixes a wrongly read row, the phone learns
that KIND of message by its shape (``PaymentAlertParser.skeleton``: only fixed telling words such as "credited",
"a/c", "by", with ``₹#`` for the amount). Only that shape + the bank's registered SMS sender id (e.g. ``HDFCBK``) +
the answer ever leave the phone: never the message, a name, a number, an account or an amount.

A shape is sent to every phone only when it is safe:
- every word is in :data:`SHAPE_WORDS` (the same list as the Kotlin ``SKELETON_WORDS``; a test compares them),
- at least :data:`MIN_PEOPLE` different people gave the same answer, and at least 80 % of everyone who answered agree,
- staff never blocked it (staff can also approve one person's answer early).
Phones use a shared answer only for a registered bank SMS from that same sender that shows no fake sign, and their own
answers always win (``PaymentAlertParser.kindsFor``). People are kept only as a salted hash.
"""
from __future__ import annotations

import hashlib
import hmac
import os
import re
import sqlite3
import time
from typing import Any, Dict, Iterable, List, Optional

SHAPE_WORDS = frozenset({
    "received", "receive", "credited", "credit", "debited", "debit", "sent", "send", "paid", "pay", "payment", "to",
    "you", "your", "from", "by", "in", "into", "of", "has", "have", "money", "successfully", "successful", "bank",
    "account", "a/c", "ac", "acct", "upi", "transferred", "transfer", "trf", "added", "wallet", "balance", "avl", "bal",
    "is", "was", "on", "via", "for", "at", "done", "completed", "linked", "sbi", "hdfc", "icici", "axis", "kotak", "phonepe",
    "gpay", "paytm", "bhim", "vpa", "towards", "withdrawn", "spent", "deposited", "refund", "cashback", "request",
    "జమ", "అందింది", "అందాయి", "పంపారు", "చెల్లించారు",
})
CHOICES = ("in", "out", "none")
MIN_PEOPLE = 2
AGREE = 0.8
MAX_PER_SEND = 40
MAX_SHAPE_CHARS = 300
# Owner 2026-12-17: a bank's balance SMS ("Balance in your Axis Bank A/c no. XX1234 as on 17-12-26 is Rs ...") is clear;
# phones whose app is older than ``balanceOnly`` asked "did it come or go?" about it. "none" only stops that question
# (the phone never uses it to silence a payment). Newer apps say the balance themselves before looking here.
_BALANCE_SENDERS = {"axis": ("AXISBK", "AXISBN"), "hdfc": ("HDFCBK", "HDFCBN"), "icici": ("ICICIB", "ICICIT", "ICICIO"),
                    "sbi": ("SBIINB", "SBIBNK", "CBSSBI", "SBIPSG"), "kotak": ("KOTAKB",)}
BALANCE_SHAPES = tuple(
    {"s": sender, "k": shape.format(bank=bank), "c": "none"}
    for bank, senders in _BALANCE_SENDERS.items() for sender in senders
    for shape in ("balance in your {bank} bank a/c on is ₹#", "bal in {bank} bank a/c on is ₹#"))
_SENDER = re.compile(r"^[A-Z0-9]{3,9}$")


def _salt() -> bytes:
    return (os.getenv("ASKODOX_SECRETS_KEY") or os.getenv("ASKODOX_SESSION_SECRET") or "askodox-shapes").encode()


def person_key(user: str, salt: Optional[bytes] = None) -> str:
    """A person is kept only as this salted code (account deletion removes their answers by it)."""
    return hmac.new(salt or _salt(), f"shape:{user}".encode(), hashlib.sha256).hexdigest()[:32]


class ShapeError(ValueError):
    pass


def shareable(shape: str) -> bool:
    words = [w for w in (shape or "").split(" ") if w]
    return 3 <= len(words) and len(shape) <= MAX_SHAPE_CHARS and all(w == "₹#" or w in SHAPE_WORDS for w in words)


class PaymentShapes:
    def __init__(self, db_path: str, salt: Optional[str] = None, clock=time.time):
        self.db_path = db_path
        self._salt = salt.encode() if salt is not None else None
        self._clock = clock
        with self._conn() as c:
            c.executescript(
                """
                CREATE TABLE IF NOT EXISTS payalert_shape_votes (
                    sender TEXT NOT NULL, shape TEXT NOT NULL, person TEXT NOT NULL, choice TEXT NOT NULL,
                    at REAL NOT NULL, PRIMARY KEY (sender, shape, person));
                CREATE TABLE IF NOT EXISTS payalert_shape_staff (
                    sender TEXT NOT NULL, shape TEXT NOT NULL, state TEXT NOT NULL, choice TEXT,
                    by_staff TEXT, at REAL NOT NULL, PRIMARY KEY (sender, shape));
                """
            )

    def _conn(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=5)
        conn.row_factory = sqlite3.Row
        return conn

    def _person(self, user: str) -> str:
        return person_key(user, self._salt)

    # ------------------------------------------------------------------ phones
    def take(self, user: str, shapes: Iterable[Dict[str, Any]]) -> Dict[str, Any]:
        """A phone's learned shapes. Returns the keys ("SENDER|shape") taken, so the phone can forget them."""
        if not user:
            raise ShapeError("sign_in")
        person = self._person(user)
        taken: List[str] = []
        refused = 0
        now = self._clock()
        with self._conn() as c:
            for item in list(shapes)[:MAX_PER_SEND]:
                sender = str(item.get("s", "")).strip().upper()
                shape = str(item.get("k", "")).strip()
                choice = str(item.get("c", "")).strip()
                if not _SENDER.match(sender) or choice not in CHOICES or not shareable(shape):
                    refused += 1
                    continue
                c.execute(
                    "INSERT INTO payalert_shape_votes (sender, shape, person, choice, at) VALUES (?, ?, ?, ?, ?) "
                    "ON CONFLICT(sender, shape, person) DO UPDATE SET choice = excluded.choice, at = excluded.at",
                    (sender, shape, person, choice, now),
                )
                taken.append(f"{sender}|{shape}")
        return {"taken": taken, "refused": refused}

    def _rows(self) -> List[Dict[str, Any]]:
        with self._conn() as c:
            votes = c.execute(
                "SELECT sender, shape, choice, COUNT(*) AS n, MAX(at) AS last FROM payalert_shape_votes "
                "GROUP BY sender, shape, choice").fetchall()
            staff = {(r["sender"], r["shape"]): dict(r) for r in c.execute("SELECT * FROM payalert_shape_staff")}
        grouped: Dict[tuple, Dict[str, Any]] = {}
        for v in votes:
            g = grouped.setdefault((v["sender"], v["shape"]), {"sender": v["sender"], "shape": v["shape"], "votes": {},
                                                               "last": 0.0})
            g["votes"][v["choice"]] = int(v["n"])
            g["last"] = max(g["last"], float(v["last"] or 0))
        for key, s in staff.items():
            grouped.setdefault(key, {"sender": key[0], "shape": key[1], "votes": {}, "last": 0.0})
        out = []
        for key, g in grouped.items():
            total = sum(g["votes"].values())
            top, top_n = max(g["votes"].items(), key=lambda kv: kv[1]) if g["votes"] else ("", 0)
            s = staff.get(key)
            state = s["state"] if s else ""
            if state == "block":
                choice, shared = top, False
            elif state == "approve":
                choice, shared = (s.get("choice") or top), bool(s.get("choice") or top)
            else:
                choice = top
                shared = top_n >= MIN_PEOPLE and total > 0 and top_n / total >= AGREE
            out.append({"sender": g["sender"], "shape": g["shape"], "votes": g["votes"], "people": total,
                        "choice": choice, "shared": shared, "staff": state, "last": g["last"]})
        out.sort(key=lambda r: (-r["last"], r["sender"], r["shape"]))
        return out

    def published(self) -> List[Dict[str, str]]:
        """What every phone gets: [{s, k, c}] -- the safe, agreed shapes only."""
        return [{"s": r["sender"], "k": r["shape"], "c": r["choice"]} for r in self._rows()
                if r["shared"] and r["choice"] in CHOICES and shareable(r["shape"])]

    def for_phones(self) -> List[Dict[str, str]]:
        """What a phone is sent: the agreed shapes + the known balance messages (people's or staff's word wins)."""
        rows = self._rows()
        known = {(r["sender"], r["shape"]) for r in rows if r["shared"] or r["staff"]}
        return self.published() + [dict(b) for b in BALANCE_SHAPES if (b["s"], b["k"]) not in known]

    # ------------------------------------------------------------------- staff
    def review(self, limit: int = 300) -> List[Dict[str, Any]]:
        return self._rows()[:limit]

    def decide(self, sender: str, shape: str, state: str, choice: str = "", by: str = "") -> Dict[str, Any]:
        sender = (sender or "").strip().upper()
        if not _SENDER.match(sender) or not shareable(shape):
            raise ShapeError("bad_shape")
        with self._conn() as c:
            if state == "clear":
                c.execute("DELETE FROM payalert_shape_staff WHERE sender = ? AND shape = ?", (sender, shape))
            elif state in ("approve", "block"):
                if choice and choice not in CHOICES:
                    raise ShapeError("bad_choice")
                c.execute(
                    "INSERT INTO payalert_shape_staff (sender, shape, state, choice, by_staff, at) VALUES (?, ?, ?, ?, ?, ?) "
                    "ON CONFLICT(sender, shape) DO UPDATE SET state = excluded.state, choice = excluded.choice, "
                    "by_staff = excluded.by_staff, at = excluded.at",
                    (sender, shape, state, choice or None, by[:80], self._clock()),
                )
            else:
                raise ShapeError("bad_state")
        return {"ok": True}

    def forget_person(self, user: str) -> int:
        """Account deletion: this person's answers go."""
        with self._conn() as c:
            return c.execute("DELETE FROM payalert_shape_votes WHERE person = ?", (self._person(user),)).rowcount
