"""Standard measures (SOP) told once in the chat, used for ever (owner 2026-11-30, the "chef gaya = taste gaya" reel):
"chef can change, the system shouldn't".

* SAVE: "బిర్యానీ రెసిపీ 10 ప్లేట్లకి: చికెన్ 1.5 కేజీ, రైస్ 1 కేజీ, నూనె 200 ml, ఉప్పు 30 గ్రా" (or "recipe / SOP /
  కొలతలు ... for 10 plates: ...", optional "విధానం: / steps: ..."). Kept per person, a new save = a new version.
* USE: "బిర్యానీ 3 ప్లేట్లకి కొలతలు?" / "biryani 25 plates recipe" -> every measure scaled to that many, from the
  person's OWN sheet (no AI, no guess). Nothing saved for that name -> None (the chat answers normally).
Universal: a recipe, a salon service, a cleaning routine, a cement mix -- anything "for N" with measures.
"""

from __future__ import annotations

import json
import re
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

from app.services.chat_calc import _SPLIT, _line, name_key

IST = timezone(timedelta(hours=5, minutes=30))
_SOP_WORD = r"రెసిపీ|recipe|sop|కొలతలు|కొలత|measures?|విధానం|తయారీ|formula"
_FOR_N = r"(\d+(?:\.\d+)?)\s*(ప్లేట్లకి|ప్లేట్లకు|ప్లేట్|ప్లేట్లు|plates?|portions?|servings?|మందికి|people|batch(?:es)?|కేజీలకి|kg)"
_SAVE = re.compile(rf"^\s*(.{{1,40}}?)\s+(?:{_SOP_WORD})\s*(?:for\s*)?{_FOR_N}\s*(?:కి|కు)?\s*[:\-–]\s*(.+)$",
                   re.IGNORECASE | re.DOTALL)
_ASK = re.compile(rf"^\s*(.{{1,40}}?)\s*(?:for\s*)?{_FOR_N}\s*(?:కి|కు)?\s*(?:{_SOP_WORD}|ఎంత|ఏం వేయాలి|ఏమేమి|how much)",
                  re.IGNORECASE)
_STEPS = re.compile(r"(?:విధానం|steps?|method)\s*[:\-–]\s*(.+)$", re.IGNORECASE | re.DOTALL)


def _for(label: str, te: bool) -> str:
    """'ప్లేట్లకి' stays; 'plates' -> 'plates కి' in Telugu replies."""
    return label if not te or label.endswith(("కి", "కు")) else f"{label} కి"


def _fmt(qty: float) -> str:
    q = round(qty, 2)
    return str(int(q)) if q == int(q) else f"{q:g}"


def cost_line(lines: List[Dict[str, Any]], count: float, unit: str, te: bool) -> str:
    """Cost of the batch and of ONE (plate / portion) -- only when the owner gave a price for EVERY line."""
    if not lines or any("cost_paise" not in ln for ln in lines) or count <= 0:
        return ""
    total = sum(int(ln["cost_paise"]) for ln in lines)
    one = total / count
    return (f" ఖర్చు ₹{_fmt(total / 100)} (ఒక్కోదానికి ₹{_fmt(one / 100)})." if te
            else f" Cost ₹{_fmt(total / 100)} (₹{_fmt(one / 100)} each).")


class ChatSop:
    def __init__(self, path: str) -> None:
        self.path = path
        with self._connect() as conn:
            conn.execute("""CREATE TABLE IF NOT EXISTS chat_sop (
                user_id TEXT NOT NULL, item TEXT NOT NULL, name TEXT NOT NULL, batch REAL NOT NULL,
                batch_unit TEXT NOT NULL, lines TEXT NOT NULL, steps TEXT NOT NULL DEFAULT '',
                version INTEGER NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY (user_id, item))""")

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    def solve(self, user: str, text: str, te: bool = True) -> Optional[Dict[str, Any]]:
        if not str(user or "").startswith("app-"):
            return None
        raw = str(text or "").strip()
        if not raw or len(raw) > 1200:
            return None
        m = _SAVE.match(raw)
        if m:
            return self._save(user, m, te)
        a = _ASK.match(raw)
        if a:
            return self._ask(user, a, te)
        return None

    def _save(self, user: str, m: re.Match, te: bool) -> Optional[Dict[str, Any]]:
        name = m.group(1).strip(" :-")
        batch = float(m.group(2))
        unit = m.group(3)
        body = m.group(4)
        steps = ""
        s = _STEPS.search(body)
        if s:
            steps = s.group(1).strip()[:1000]
            body = body[:s.start()]
        lines = []
        for seg in _SPLIT.split(body):
            ln = _line(seg)
            if ln and ln["name"] != "ఐటమ్" and ln.get("qty"):
                cost = ln.get("amount_paise")
                if cost is None and ln.get("rate_paise") is not None:
                    cost = int(round(float(ln["rate_paise"]) * float(ln["qty"])))
                lines.append({"name": ln["name"], "qty": float(ln["qty"]), "unit": ln.get("unit") or "",
                              **({"cost_paise": int(cost)} if cost is not None else {})})
        if not lines or batch <= 0:
            return None
        with self._connect() as conn:
            row = conn.execute("SELECT version FROM chat_sop WHERE user_id = ? AND item = ?",
                               (user, name_key(name))).fetchone()
            version = (row["version"] + 1) if row else 1
            conn.execute(
                "INSERT INTO chat_sop(user_id, item, name, batch, batch_unit, lines, steps, version, updated_at) "
                "VALUES (?,?,?,?,?,?,?,?,?) ON CONFLICT(user_id, item) DO UPDATE SET name = excluded.name, "
                "batch = excluded.batch, batch_unit = excluded.batch_unit, lines = excluded.lines, steps = excluded.steps, "
                "version = excluded.version, updated_at = excluded.updated_at",
                (user, name_key(name), name, batch, unit, json.dumps(lines, ensure_ascii=False), steps, version,
                 datetime.now(IST).isoformat()))
        card = {"kind": "sop", "name": name, "batch": batch, "batch_unit": unit, "lines": lines, "steps": steps,
                "version": version, "saved": True}
        reply = (f"{name} కొలతలు (version {version}) save అయ్యాయి — {_fmt(batch)} {_for(unit, te)} {len(lines)} ఐటమ్స్. "
                 f"ఇక ఎవరు చేసినా ఇవే కొలతలు: \"{name} 3 {unit} కొలతలు\" అని అడిగితే లెక్క వేసి చెప్తాను."
                 + cost_line(lines, batch, unit, True) if te
                 else f"{name} measures saved (version {version}) — {len(lines)} items for {_fmt(batch)} {unit}. "
                      f"Ask \"{name} for 3 plates\" any time and I scale them." + cost_line(lines, batch, unit, False))
        return {"reply": reply, "card": card, "pending": False}

    def find(self, user: str, name: str) -> Optional[Dict[str, Any]]:
        """The person's saved measures for a name (for the shop recipe), or None."""
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM chat_sop WHERE user_id = ? AND item = ?", (user, name_key(name))).fetchone()
        if row is None:
            return None
        return {"name": row["name"], "batch": row["batch"], "batch_unit": row["batch_unit"],
                "lines": json.loads(row["lines"]), "version": row["version"]}

    def _ask(self, user: str, m: re.Match, te: bool) -> Optional[Dict[str, Any]]:
        name = m.group(1).strip(" :-")
        want = float(m.group(2))
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM chat_sop WHERE user_id = ? AND item = ?",
                               (user, name_key(name))).fetchone()
        if row is None or want <= 0:
            return None
        factor = want / float(row["batch"])
        lines = [{**ln, "qty": round(float(ln["qty"]) * factor, 3),
                  **({"cost_paise": int(round(ln["cost_paise"] * factor))} if "cost_paise" in ln else {})}
                 for ln in json.loads(row["lines"])]
        card = {"kind": "sop", "name": row["name"], "batch": want, "batch_unit": m.group(3), "lines": lines,
                "steps": row["steps"], "version": row["version"], "saved": False}
        parts = ", ".join(f"{ln['name']} {_fmt(ln['qty'])} {ln['unit']}".strip() for ln in lines)
        reply = (f"{row['name']} {_fmt(want)} {_for(m.group(3), te)} (మీ version {row['version']} కొలతలు): {parts}." if te
                 else f"{row['name']} for {_fmt(want)} {m.group(3)} (your version {row['version']}): {parts}.")
        reply += cost_line(lines, want, m.group(3), te)
        return {"reply": reply, "card": card, "pending": False}
