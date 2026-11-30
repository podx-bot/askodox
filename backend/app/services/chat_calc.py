"""Talk a sum, get a bill (owner 2026-11-30): "310, 410, 513 ఎంత?" or "రాము కి: చికెన్ 2 కేజీ, మటన్ 1 కేజీ 800,
గుడ్లు 12 కి 72" -> the answer AND a ready bill at once, saved in the person's own name. No AI call: the arithmetic is
done here, in integer paise, never by a model.

Rules (owner):
- Answer first, the work is already done: "బిల్లు రెడీ — WhatsApp పంపనా? QR చూపించనా?" (never "open the bill page?").
- Only the ONE missing thing is asked ("చికెన్ కేజీ రేటు చెప్పలేదు — ఎంత?"); the next message that gives it finishes
  the bill (kept 30 minutes per person).
- The person's own way of saying it is learned: a rate they gave for an item is remembered and used next time, and the
  reply says so ("మీ చివరి రేటు ₹240 వేశాను") so a changed price is one word away.
- History only when asked ("నిన్నటి బిల్లులు", "today's bills").
- Never hijack ordinary talk: a list of numbers needs a sum word / "+" / only numbers; item lines need a bill word,
  a customer ("X కి:"), a unit (కేజీ / kg / ...) or a rupee mark.
Universal: any trade, any person (buyer or seller) -- it only reads the words said.
"""

from __future__ import annotations

import json
import re
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional, Tuple

IST = timezone(timedelta(hours=5, minutes=30))
PENDING_MINUTES = 30
MAX_LINES = 40
MAX_PAISE = 10_000_000_00  # one crore rupees: beyond this a typed number is a mistake, not a bill

_SUM_WORDS = re.compile(
    r"ఎంత|ఎంతా|ఎంతవుతుంది|అవుతుంది|మొత్తం|కలిపి|కూడితే|కూడు|లెక్క|టోటల్|total|sum|how much|add|plus|"
    r"kitna|kitne|कितना|कितने|जोड़|कुल|ottu|motham|entha|enta|lekka|\?|=",
    re.IGNORECASE)
_BILL_WORDS = re.compile(r"\bbill\b|బిల్లు|బిల్|बिल|లెక్క|lekka|hisab|हिसाब", re.IGNORECASE)
_HISTORY_WORDS = re.compile(r"బిల్లులు|bills|హిస్టరీ|history|लिस्ट|बिल्स|పాత బిల్", re.IGNORECASE)
_RATE_MARK = re.compile(r"@|\brate\b|రేటు|రేట్|\beach\b|\bper\b|ఒక్కోటి|ఒక్కొక్కటి|ఒకటి\s*కి|दाम|भाव|प्रति", re.IGNORECASE)
_RUPEE = re.compile(r"₹|\brs\.?|\brupees?\b|రూపాయలు|రూపాయి|రూ\.?|रुपये|रुपए", re.IGNORECASE)
_UNITS = {
    "kg": "kg", "kgs": "kg", "కేజీ": "kg", "కిలో": "kg", "kilo": "kg", "किलो": "kg", "కేజీలు": "kg",
    "g": "g", "gm": "g", "grams": "g", "గ్రాములు": "g", "గ్రా": "g", "ग्राम": "g",
    "l": "l", "litre": "l", "liter": "l", "లీటర్": "l", "లీటర్లు": "l", "लीटर": "l",
    "ml": "ml", "pcs": "pcs", "pc": "pcs", "piece": "pcs", "pieces": "pcs", "ముక్కలు": "pcs",
    "plate": "plate", "plates": "plate", "ప్లేట్": "plate", "ప్లేట్లు": "plate", "प्लेट": "plate",
    "dozen": "dozen", "డజన్": "dozen", "दर्जन": "dozen", "packet": "packet", "packets": "packet",
    "ప్యాకెట్": "packet", "ప్యాకెట్లు": "packet",
}
_FILLERS = {
    "కి", "కు", "కోసం", "ki", "ku", "ka", "ke", "को", "का", "for", "to", "and", "మరియు", "और", "sir", "సార్",
    "అండి", "please", "hua", "hai", "huwa", "हुआ", "है", "అయింది", "అయ్యింది", "avutundi", "ayindi", "అవుతాయి", "ఇవ్వు", "వేయి", "వెయ్యి", "చేయి", "make", "the", "a", "of", "చెప్పు", "చెప్పండి",
}
_SPLIT = re.compile(r"[;\n]|,(?!\d{3}\b)|\band\b|మరియు|और|\+")
_CUSTOMER = re.compile(r"^\s*([^\d:,;\n]{1,30}?)\s*(?:కి|కు|ki|ku|को|for)\s*[:\-–]\s*", re.IGNORECASE)
_NUMBER = re.compile(r"\d[\d,]*(?:\.\d{1,2})?")


def _now() -> datetime:
    return datetime.now(IST)


def _paise(raw: str) -> Optional[int]:
    text = raw.replace(",", "")
    try:
        value = round(float(text) * 100)
    except ValueError:
        return None
    return value if 0 < value <= MAX_PAISE else None


def _numbers(text: str) -> List[Tuple[str, int, int]]:
    """Numbers with their span, ignoring a comma that separates list items ("310, 410")."""
    out = []
    for m in _NUMBER.finditer(text):
        raw = m.group(0).rstrip(",")
        if not re.fullmatch(r"\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?", raw):
            # "310,410" (no space) = two numbers
            for part in raw.split(","):
                if part:
                    out.append((part, m.start(), m.start() + len(part)))
            continue
        out.append((raw, m.start(), m.start() + len(raw)))
    return out


def _words(text: str) -> List[str]:
    return [w for w in re.findall(r"[^\s\d,.:;?=+*×x@₹\-]+", text.lower()) if w]


def name_key(name: str) -> str:
    return re.sub(r"\s+", " ", name.strip().lower())[:40]


def _rupees(paise: int) -> str:
    rupees = paise / 100
    text = f"{rupees:,.2f}".rstrip("0").rstrip(".")
    return f"₹{text}"


# ---------------------------------------------------------------- parsing


def parse_amounts(text: str) -> Optional[List[int]]:
    """'310, 410, 513 ఎంత?' / '310+410+513' -> [31000, 41000, 51300]; None when it is not a plain sum."""
    raw = str(text or "").strip()
    if not raw or len(raw) > 400:
        return None
    nums = _numbers(raw)
    if len(nums) < 2:
        return None
    rest = raw
    for _, a, b in reversed(nums):
        rest = rest[:a] + " " + rest[b:]
    rest = _RUPEE.sub(" ", _SUM_WORDS.sub(" ", rest))
    left = [w for w in _words(rest) if w not in _FILLERS]
    if left:
        return None
    if not (_SUM_WORDS.search(raw) or "+" in raw or re.fullmatch(r"[\d\s,.+₹]+", raw)):
        return None
    values = [_paise(n) for n, _, _ in nums]
    if any(v is None for v in values):
        return None
    return [int(v) for v in values][:MAX_LINES]


def _line(segment: str) -> Optional[Dict[str, Any]]:
    """One item piece: {name, qty, unit, rate_paise, amount_paise} -- rate / amount None when not said."""
    seg = segment.strip(" .:-")
    if not seg:
        return None
    has_rate_mark = bool(_RATE_MARK.search(seg))
    clean = re.sub(r"(\d)\s*[x×*]\s*(\d)", r"\1 @ \2", seg)
    has_rate_mark = has_rate_mark or "@" in clean
    unit = None
    for w in _words(clean):
        if w in _UNITS:
            unit = _UNITS[w]
            break
    if unit is None:
        m = re.search(r"\d\s*(kg|g|gm|l|ml|pcs)\b", clean, re.IGNORECASE)
        if m:
            unit = _UNITS[m.group(1).lower()]
    nums = [n for n, _, _ in _numbers(clean)]
    name_words = [w for w in _words(_RATE_MARK.sub(" ", _RUPEE.sub(" ", clean)))
                  if w not in _UNITS and w not in _FILLERS and not _SUM_WORDS.fullmatch(w)]
    name = " ".join(name_words).strip()
    if not name and not nums:
        return None
    qty: Optional[float] = None
    rate: Optional[int] = None
    amount: Optional[int] = None
    if len(nums) >= 2:
        q = float(nums[0].replace(",", ""))
        second = _paise(nums[1])
        if second is None or q <= 0:
            return None
        qty = q
        if has_rate_mark:
            rate = second
            amount = round(q * second)
        else:
            amount = second
            rate = round(second / q) if unit else None
    elif len(nums) == 1:
        if unit:
            q = float(nums[0].replace(",", ""))
            if q <= 0:
                return None
            qty = q  # "చికెన్ 2 కేజీ" -> quantity said, rate missing
        else:
            amount = _paise(nums[0])  # "మటన్ 800" -> the line's rupees
            if amount is None:
                return None
            qty = 1
    else:
        qty = 1  # a name alone: everything missing -> ask the amount
    return {"name": name or "ఐటమ్", "qty": qty, "unit": unit, "rate_paise": rate, "amount_paise": amount}


def parse_items(text: str) -> Optional[Dict[str, Any]]:
    """Item lines with an optional customer; None when the words are not a bill."""
    raw = str(text or "").strip()
    if not raw or len(raw) > 600 or not re.search(r"\d", raw):
        return None
    customer = ""
    body = raw
    m = _CUSTOMER.match(raw)
    if m:
        customer = m.group(1).strip()
        body = raw[m.end():]
    signal = bool(customer) or bool(_BILL_WORDS.search(raw)) or bool(_RUPEE.search(raw)) or any(
        w in _UNITS for w in _words(raw)) or bool(re.search(r"\d\s*(kg|gm|ml|pcs)\b", raw, re.IGNORECASE))
    if not signal:
        return None
    body = _BILL_WORDS.sub(" ", body)
    lines = [ln for ln in (_line(s) for s in _SPLIT.split(body)) if ln]
    lines = [ln for ln in lines if ln["name"] != "ఐటమ్" or ln["amount_paise"]]
    if not lines:
        return None
    if len(lines) == 1 and not customer and lines[0]["amount_paise"] is None and not _BILL_WORDS.search(raw):
        return None  # "2 కేజీ చికెన్ ఎంత ఉంది?" is a question, not a bill
    return {"customer": customer, "lines": lines[:MAX_LINES]}


# ---------------------------------------------------------------- store


class ChatCalc:
    """Per-person sums: the pending question, remembered rates and saved bills (SQLite, own tables)."""

    def __init__(self, path: str) -> None:
        self.path = path
        with self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS chat_calc_bills (
                    id TEXT PRIMARY KEY, user_id TEXT NOT NULL, customer TEXT NOT NULL DEFAULT '',
                    lines TEXT NOT NULL, total_paise INTEGER NOT NULL, created_at TEXT NOT NULL);
                CREATE INDEX IF NOT EXISTS chat_calc_bills_user ON chat_calc_bills(user_id, created_at);
                CREATE TABLE IF NOT EXISTS chat_calc_pending (
                    user_id TEXT PRIMARY KEY, data TEXT NOT NULL, at TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS chat_calc_rates (
                    user_id TEXT NOT NULL, item TEXT NOT NULL, unit TEXT NOT NULL DEFAULT '',
                    rate_paise INTEGER NOT NULL, at TEXT NOT NULL, PRIMARY KEY (user_id, item, unit));
                """
            )

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    # pending ------------------------------------------------------------
    def _pending(self, conn: sqlite3.Connection, user: str) -> Optional[Dict[str, Any]]:
        row = conn.execute("SELECT data, at FROM chat_calc_pending WHERE user_id = ?", (user,)).fetchone()
        if row is None:
            return None
        try:
            at = datetime.fromisoformat(row["at"])
        except ValueError:
            at = _now() - timedelta(days=1)
        if _now() - at > timedelta(minutes=PENDING_MINUTES):
            conn.execute("DELETE FROM chat_calc_pending WHERE user_id = ?", (user,))
            return None
        return json.loads(row["data"])

    def has_pending(self, user: str) -> bool:
        with self._connect() as conn:
            return self._pending(conn, user) is not None

    # rates --------------------------------------------------------------
    def _remember(self, conn: sqlite3.Connection, user: str, lines: List[Dict[str, Any]]) -> None:
        for ln in lines:
            if ln.get("rate_paise") and ln.get("name") and ln["name"] != "ఐటమ్":
                conn.execute(
                    "INSERT INTO chat_calc_rates(user_id, item, unit, rate_paise, at) VALUES (?,?,?,?,?) "
                    "ON CONFLICT(user_id, item, unit) DO UPDATE SET rate_paise = excluded.rate_paise, at = excluded.at",
                    (user, name_key(ln["name"]), ln.get("unit") or "", int(ln["rate_paise"]), _now().isoformat()))

    def _known_rate(self, conn: sqlite3.Connection, user: str, name: str, unit: Optional[str]) -> Optional[int]:
        row = conn.execute("SELECT rate_paise FROM chat_calc_rates WHERE user_id = ? AND item = ? AND unit = ?",
                           (user, name_key(name), unit or "")).fetchone()
        return int(row["rate_paise"]) if row else None

    # main ---------------------------------------------------------------
    def solve(self, user: str, text: str, te: bool = True) -> Optional[Dict[str, Any]]:
        """{reply, card | ask} for a sum / bill / history message, or None (the chat answers normally)."""
        if not str(user or "").startswith("app-"):
            return None
        with self._connect() as conn:
            pending = self._pending(conn, user)
            if pending is not None:
                filled = self._fill(pending, text)
                if filled is not None:
                    return self._finish(conn, user, filled, te)
                if parse_amounts(text) is None and parse_items(text) is None:
                    # something else entirely: the open question waits, the chat answers normally
                    return None
            if _HISTORY_WORDS.search(text) and not re.search(r"\d", text):
                return self._history(conn, user, text, te)
            amounts = parse_amounts(text)
            if amounts is not None:
                lines = [{"name": f"{'ఐటమ్' if te else 'Item'} {i + 1}", "qty": 1, "unit": None, "rate_paise": a,
                          "amount_paise": a} for i, a in enumerate(amounts)]
                return self._finish(conn, user, {"customer": "", "lines": lines, "plain_sum": True}, te)
            items = parse_items(text)
            if items is None:
                return None
            return self._finish(conn, user, items, te)

    def _fill(self, pending: Dict[str, Any], text: str) -> Optional[Dict[str, Any]]:
        """The reply to "రేటు ఎంత?": the first number fills the first missing line."""
        nums = _numbers(text)
        words = [w for w in _words(text) if w not in _FILLERS and not _RUPEE.fullmatch(w) and not _RATE_MARK.fullmatch(w)]
        if len(nums) != 1 or len(words) > 2:
            return None
        value = _paise(nums[0][0])
        if value is None:
            return None
        for ln in pending["lines"]:
            if ln.get("amount_paise") is None:
                if ln.get("qty") and ln.get("unit"):
                    ln["rate_paise"] = value
                    ln["amount_paise"] = round(float(ln["qty"]) * value)
                else:
                    ln["amount_paise"] = value
                    ln["rate_paise"] = round(value / float(ln.get("qty") or 1))
                break
        return pending

    def _finish(self, conn: sqlite3.Connection, user: str, calc: Dict[str, Any], te: bool) -> Dict[str, Any]:
        used_memory: List[str] = []
        for ln in calc["lines"]:
            if ln.get("amount_paise") is None and ln.get("unit"):
                known = self._known_rate(conn, user, ln["name"], ln["unit"])
                if known:
                    ln["rate_paise"] = known
                    ln["amount_paise"] = round(float(ln["qty"]) * known)
                    used_memory.append(f"{ln['name']} {_rupees(known)}")
        missing = [ln for ln in calc["lines"] if ln.get("amount_paise") is None]
        if missing:
            conn.execute(
                "INSERT INTO chat_calc_pending(user_id, data, at) VALUES (?,?,?) "
                "ON CONFLICT(user_id) DO UPDATE SET data = excluded.data, at = excluded.at",
                (user, json.dumps(calc, ensure_ascii=False), _now().isoformat()))
            first = missing[0]
            if first.get("unit"):
                unit = {"kg": "కేజీ", "g": "గ్రాము", "l": "లీటర్", "plate": "ప్లేట్", "dozen": "డజన్"}.get(first["unit"], "ఒక్కటి")
                ask = (f"{first['name']} {unit} రేటు చెప్పలేదు. ఎంత?" if te
                       else f"You did not say the rate of {first['name']} (per {first['unit']}). How much?")
            else:
                ask = (f"{first['name']} ఎంత? (మొత్తం రూపాయలు)" if te else f"How much for {first['name']}?")
            return {"reply": ask, "ask": {"name": first["name"], "unit": first.get("unit")}, "card": None, "pending": True}
        conn.execute("DELETE FROM chat_calc_pending WHERE user_id = ?", (user,))
        self._remember(conn, user, calc["lines"])
        total = sum(int(ln["amount_paise"]) for ln in calc["lines"])
        bill_id = uuid.uuid4().hex[:12]
        lines = [{"name": ln["name"], "qty": ln.get("qty"), "unit": ln.get("unit"), "rate_paise": ln.get("rate_paise"),
                  "amount_paise": int(ln["amount_paise"])} for ln in calc["lines"]]
        conn.execute("INSERT INTO chat_calc_bills(id, user_id, customer, lines, total_paise, created_at) VALUES (?,?,?,?,?,?)",
                     (bill_id, user, calc.get("customer") or "", json.dumps(lines, ensure_ascii=False), total,
                      _now().isoformat()))
        card = {"kind": "calc_bill", "id": bill_id, "customer": calc.get("customer") or "", "lines": lines,
                "total_paise": total, "plain_sum": bool(calc.get("plain_sum")),
                "share_text": share_text(calc.get("customer") or "", lines, total, te)}
        who = calc.get("customer") or ""
        if calc.get("plain_sum"):
            sums = " + ".join(_rupees(ln["amount_paise"]).lstrip("₹") for ln in lines)
            head = (f"మొత్తం {_rupees(total)} ({sums}). బిల్లు రెడీ, మీ పేరు మీద save అయింది." if te
                    else f"Total {_rupees(total)} ({sums}). The bill is ready and saved in your name.")
        else:
            head = ((f"{who} — " if who else "") + f"మొత్తం {_rupees(total)}. బిల్లు రెడీ, మీ పేరు మీద save అయింది." if te
                    else (f"{who} — " if who else "") + f"Total {_rupees(total)}. The bill is ready and saved in your name.")
        ask = ((f" {who} కి WhatsApp పంపనా? QR చూపించనా?" if who else " WhatsApp పంపనా? QR చూపించనా?") if te
               else " Send it on WhatsApp, or show the QR?")
        reply = head + ask
        if used_memory:
            reply += (f" (మీ చివరి రేటు వేశాను: {', '.join(used_memory)} — మారితే చెప్పండి)" if te
                      else f" (Used your last rate: {', '.join(used_memory)} — say if it changed)")
        return {"reply": reply, "card": card, "pending": False}

    def _history(self, conn: sqlite3.Connection, user: str, text: str, te: bool) -> Dict[str, Any]:
        today = _now().date()
        day = None
        if re.search(r"నిన్న|yesterday|कल", text, re.IGNORECASE):
            day = today - timedelta(days=1)
        elif re.search(r"ఈ రోజు|ఇవాళ|today|आज", text, re.IGNORECASE):
            day = today
        rows = conn.execute("SELECT * FROM chat_calc_bills WHERE user_id = ? ORDER BY created_at DESC LIMIT 200",
                            (user,)).fetchall()
        bills = []
        for r in rows:
            at = datetime.fromisoformat(r["created_at"])
            if day is not None and at.date() != day:
                continue
            bills.append({"id": r["id"], "customer": r["customer"], "total_paise": r["total_paise"],
                          "at": at.strftime("%d %b %H:%M"), "lines": json.loads(r["lines"])})
            if len(bills) >= 30:
                break
        total = sum(b["total_paise"] for b in bills)
        when = {None: "", today: " ఈ రోజు" if te else " today"}.get(day, " నిన్న" if te else " yesterday")
        reply = (f"{when.strip() or 'ఇటీవలి'} బిల్లులు: {len(bills)}, మొత్తం {_rupees(total)}." if te
                 else f"{len(bills)} bill(s){when}, total {_rupees(total)}.") if bills else (
            "అప్పుడు బిల్లులు ఏమీ లేవు." if te else "No bills for that time.")
        return {"reply": reply, "card": {"kind": "calc_history", "bills": bills, "total_paise": total}, "pending": False}


def share_text(customer: str, lines: List[Dict[str, Any]], total: int, te: bool) -> str:
    out = []
    if customer:
        out.append(f"{customer}{' గారికి బిల్లు' if te else ' — bill'}")
    for ln in lines:
        qty = ln.get("qty")
        unit = ln.get("unit") or ""
        part = ln["name"]
        if qty not in (None, 1, 1.0) or unit:
            q = int(qty) if isinstance(qty, float) and qty.is_integer() else qty
            part += f" {q}{(' ' + unit) if unit else ''}"
        out.append(f"{part}: {_rupees(int(ln['amount_paise']))}")
    out.append(f"{'మొత్తం' if te else 'Total'}: {_rupees(total)}")
    out.append("— ASKODOX")
    return "\n".join(out)
