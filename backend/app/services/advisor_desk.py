"""Advisor desk (owner 2026-12-24): insurance / credit cards by talk. ASKODOX sells nothing here: ONE invited seller (the owner, in his own
name, with his own papers) gets the lead after the customer's yes and closes it outside. Design: docs/designs/advisor-desk/design_draft.md."""
from __future__ import annotations

import json
import os
import re
import sqlite3
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from app.services import field_crypt

KEEP_DAYS = 90
MAX_PAPERS = 12
MAX_PAPER_BYTES = 6 * 1024 * 1024
PAPER_MIMES = {"application/pdf": b"%PDF", "image/jpeg": b"\xff\xd8\xff", "image/png": b"\x89PNG"}
OUTCOMES = ("closed", "not_interested", "no_answer")
# "leads" False: Google Play allows personal loan leads only to apps on the RBI list, so a loan is explained and nobody's number is taken.
TOPICS: dict[str, dict[str, Any]] = {
    "insurance": {"en": "Insurance", "te": "ఇన్సూరెన్స్", "leads": True},
    "credit_card": {"en": "Credit card", "te": "క్రెడిట్ కార్డ్", "leads": True},
    "loan": {"en": "Loan", "te": "లోన్", "leads": False},
}
FACTS = ("need", "people", "budget", "more", "when")  # the card's rows, always in this order

TOOLS: list[dict[str, Any]] = [
    {"name": "open_desk",
     "description": "They ask for insurance, a credit card or a loan: these have no shelf, no bill and no bargain. Opens the desk of the "
                    "advisor for it; you are his helper there.",
     "input_schema": {"type": "object", "required": ["topic"], "properties": {"topic": {"type": "string", "enum": list(TOPICS)}}}},
    {"name": "pass_lead",
     "description": "Only at an advisor's desk, when they would like the advisor to call: puts a card on their screen with what would go to him. "
                    "Only what the customer said, in their language, a few words each; leave out what they did not say.",
     "input_schema": {"type": "object", "required": ["need"], "properties": {
         "need": {"type": "string", "description": "what they want, e.g. health insurance for the family"},
         "people": {"type": "string", "description": "for whom, ages"}, "budget": {"type": "string"},
         "more": {"type": "string", "description": "anything else they want him to know"},
         "when": {"type": "string", "description": "when to call"}}}},
]


class DeskError(ValueError):
    def __init__(self, status: int, message: str) -> None:
        super().__init__(message)
        self.status = status


def _text(value: Any, limit: int) -> str:
    return " ".join(str(value or "").split())[:limit]


def phone_of(user: str) -> str:
    match = re.fullmatch(r"app-phone-(\d{10})", user or "")
    return match.group(1) if match else ""


def may_join(user: str) -> bool:
    """By invitation only (owner: "not everybody")."""
    from app.services.owner_otp import owner_phone

    invited = {re.sub(r"\D", "", p)[-10:] for p in (os.getenv("ASKODOX_ADVISOR_SELLERS") or "").split(",") if p.strip()}
    phone = phone_of(user)
    return bool(phone) and phone in invited | {owner_phone()}


# --------------------------------------------------------------------- the talk --
def desk_words(desk: dict[str, Any], said: str) -> str:
    """What the model knows at the desk; it stands where the shelf stands in a shop."""
    topic = TOPICS[desk["topic"]]
    try:
        from app.services.money_library import prompt_block

        facts = prompt_block(f"{topic['en']} {said}")
    except Exception:
        facts = ""
    lines = [f"THE DESK: {topic['en']}. You are the AI helper of the advisor {desk['name']}"
             + (f" ({desk['line']})" if desk.get("line") else "") + ". There is no shelf, bill, delivery, stock, offer or bargain here: what is said "
             "above about those does not hold now, all the rest does.",
             "- Talk like a caring person who knows the subject: understand first (for whom, their ages, what they already have, what worries them, how "
             "much a year they can spend), ONE thing at a time, with the reason why it matters. After each answer give one useful thing in return. "
             "Stop asking after three or four things.",
             "- Say honestly how such a thing works, also what it does NOT pay for or what it costs when used wrongly (waiting time, exclusions, "
             "telling an illness truly, late fees). Never frighten, never hurry them, never promise an approval, a claim or a return.",
             "- No premium, fee or interest in rupees or percent unless WHAT HE OFFERS tells it: say that it depends on age and cover and that the advisor "
             "tells the exact one. No company is called good or bad, and you do not choose the plan: he does.",
             "- No discount, gift or part of a commission, ever: the law forbids it for insurance. Say so kindly when they ask."]
    if topic["leads"]:
        lines.append(f"- When you know enough, or they want a call or say they are interested, call `pass_lead`. Then say in one short sentence that with their "
                     f"yes these details and their number go to {desk['name']}, who will call them. Never say that anything was sent.")
    else:
        lines.append("- ASKODOX passes no loan requests to anybody yet: never offer a call or ask for their number. Help them fully in words: what to compare, "
                     "what papers, how to ask a bank, how to check that a lender is genuine.")
    if desk.get("offers"):
        lines.append(f"WHAT HE OFFERS (his own words): {desk['offers']}")
    if facts:
        lines.append(facts)
    return "\n".join(lines)


def make_lead(desk: Optional[dict[str, Any]], given: dict[str, Any]) -> dict[str, Any]:
    from app.services.shopkeeper_talk import ToolError

    if not desk:
        raise ToolError("No advisor's desk is open. Call `open_desk` first.")
    if not TOPICS[desk["topic"]]["leads"]:
        raise ToolError("Nobody takes loan requests here yet. Help them in words, and do not offer a call.")
    facts = {k: _text(given.get(k), 160) for k in FACTS}
    if not facts["need"]:
        raise ToolError("Say what they want (`need`).")
    return {"topic": desk["topic"], "to": desk["name"], "line": desk.get("line") or "", "real": bool(desk.get("id")),
            "facts": {k: v for k, v in facts.items() if v}, "state": "open"}


_LAKH = re.compile(r"(?:₹|Rs\.?|రూ\.?)?\s*\d[\d,.]*\s*(?:లక్ష|కోట్|lakh|crore|लाख|करोड़)", re.IGNORECASE)
_ASKS_TO_PASS = re.compile(r"(?:వివరాలు|నంబర్|నెంబర్)[^.?!]{0,60}(?:ఇవ్వనా|ఇవ్వమంటారా|పంపనా|పంపమంటారా|చెప్పనా|పంపిస్తాను|పంపించనా|అందిస్తాను)|"
                           r"(?:फ़ोन|फोन|जानकारी|नंबर)[^.?!।]{0,60}(?:दे दूँ|दे दूं|भेज दूँ|भेज दूं)\??", re.IGNORECASE)


def wrong_words(reply: str, desk: dict[str, Any], said: str, card: bool) -> str:
    """Why this answer may not go out ("" = it may)."""
    from app.services.shopkeeper_talk import money_in

    known = f"{said} {desk.get('offers') or ''}"
    numbers = {int(n) for n in re.findall(r"\d+", known.replace(",", ""))}
    # "20 వేల" said by the customer is 20,000 in an answer.
    numbers |= {n * 1000 for n in numbers} | {n * 100000 for n in numbers}
    bad = [n for n in money_in(_LAKH.sub(" ", reply)) if n and n not in numbers]
    if bad:
        return f"do not say ₹{bad[0]}: you do not know any price here. Say that it depends on age and cover, and that the advisor tells the exact amount."
    if TOPICS[desk["topic"]]["leads"] and not card and _ASKS_TO_PASS.search(reply):
        return "you asked to pass their details on without the card. Call `pass_lead` now with what they told you, then say it in one sentence."
    return ""


def only_known(reply: str, desk: dict[str, Any], said: str, language: str) -> str:
    """The last net: a sentence with a made-up price is taken out."""
    if not wrong_words(reply, desk, said, True):
        return reply
    kept = " ".join(p for p in re.split(r"(?<=[.?!।\n])\s+", reply) if not wrong_words(p, desk, said, True)).strip()
    return kept or (f"దాని ఖచ్చితమైన మొత్తం వయసు, కవర్‌ని బట్టి ఉంటుంది. {desk['name']} గారే సరిగ్గా చెప్తారు." if language == "te"
                    else f"The exact amount depends on age and cover. {desk['name']} will tell it.")


# --------------------------------------------------------------------- the store --
class AdvisorDesks:
    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        with closing(self._connect()) as conn:
            conn.executescript("""
                CREATE TABLE IF NOT EXISTS advisor_desks (user_id TEXT PRIMARY KEY, name TEXT NOT NULL, line TEXT NOT NULL DEFAULT '',
                    topics TEXT NOT NULL DEFAULT '[]', offers TEXT NOT NULL DEFAULT '', open INTEGER NOT NULL DEFAULT 1, updated_at TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS advisor_papers (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, name TEXT NOT NULL, mime TEXT NOT NULL,
                    size INTEGER NOT NULL, data BLOB NOT NULL, created_at TEXT NOT NULL);
                CREATE INDEX IF NOT EXISTS idx_advisor_papers ON advisor_papers(user_id);
                CREATE TABLE IF NOT EXISTS advisor_leads (id TEXT PRIMARY KEY, desk_user TEXT NOT NULL, customer TEXT NOT NULL, phone TEXT NOT NULL,
                    topic TEXT NOT NULL, facts TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'new', created_at TEXT NOT NULL,
                    done_at TEXT NOT NULL DEFAULT '');
                CREATE INDEX IF NOT EXISTS idx_advisor_leads ON advisor_leads(desk_user, created_at);""")
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=15)
        conn.row_factory = sqlite3.Row
        return conn

    @staticmethod
    def _now() -> datetime:
        return datetime.now(timezone.utc)

    # ---------------------------------------------------------------- the seller
    def mine(self, user: str) -> dict[str, Any]:
        self._purge()
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM advisor_desks WHERE user_id=?", (user,)).fetchone()
            papers = conn.execute("SELECT id, name, mime, size, created_at FROM advisor_papers WHERE user_id=? ORDER BY created_at", (user,)).fetchall()
            leads = conn.execute("SELECT * FROM advisor_leads WHERE desk_user=? ORDER BY status='new' DESC, created_at DESC LIMIT 100", (user,)).fetchall()
        return {"joined": row is not None,
                "desk": {"name": row["name"], "line": row["line"], "topics": json.loads(row["topics"]), "offers": row["offers"],
                         "open": bool(row["open"])} if row else None,
                "topics": [{"id": k, "en": t["en"], "te": t["te"]} for k, t in TOPICS.items() if t["leads"]],
                "papers": [dict(p) for p in papers],
                "leads": [{"id": r["id"], "topic": r["topic"], "facts": json.loads(field_crypt.open_(r["facts"]) or "{}"),
                           "phone": field_crypt.open_(r["phone"]) if r["status"] == "new" else "", "status": r["status"],
                           "created_at": r["created_at"]} for r in leads]}

    def join(self, user: str, data: dict[str, Any]) -> dict[str, Any]:
        if not may_join(user):
            raise DeskError(403, "This desk is by invitation only.")
        name = _text(data.get("name"), 60)
        topics = [t for t in data.get("topics") or [] if t in TOPICS and TOPICS[t]["leads"]]
        if not name or not topics:
            raise DeskError(400, "Write your name and choose what you do.")
        line = _text(data.get("line"), 120)
        # The company holds the broker licence, not its salesperson: a wrong claim would mislead customers.
        if re.search(r"licen[cs]ed\s+(?:insurance\s+)?broker|లైసెన్స్డ్?\s+(?:ఇన్సూరెన్స్\s+)?బ్రోకర్", line, re.IGNORECASE):
            raise DeskError(400, "Write what your certificate says, for example: PBPartners POSP and your code. The broker licence is the company's.")
        with closing(self._connect()) as conn:
            conn.execute("INSERT INTO advisor_desks(user_id, name, line, topics, offers, open, updated_at) VALUES(?,?,?,?,?,?,?) ON CONFLICT(user_id) DO "
                         "UPDATE SET name=excluded.name, line=excluded.line, topics=excluded.topics, offers=excluded.offers, open=excluded.open, "
                         "updated_at=excluded.updated_at",
                         (user, name, line, json.dumps(topics), str(data.get("offers") or "").strip()[:3000], int(data.get("open", True) is not False),
                          self._now().isoformat()))
            conn.commit()
        return self.mine(user)

    def add_paper(self, user: str, name: str, mime: str, data: bytes) -> dict[str, Any]:
        if not may_join(user):
            raise DeskError(403, "This desk is by invitation only.")
        if not data or len(data) > MAX_PAPER_BYTES or not data.startswith(PAPER_MIMES.get(mime, b"\0none")):
            raise DeskError(400, "Send a PDF or a photo, up to 6 MB.")
        try:
            sealed = field_crypt.seal_bytes(data)
        except RuntimeError:
            raise DeskError(503, "Papers cannot be kept safely right now.") from None
        with closing(self._connect()) as conn:
            if conn.execute("SELECT COUNT(*) FROM advisor_papers WHERE user_id=?", (user,)).fetchone()[0] >= MAX_PAPERS:
                raise DeskError(400, "Remove an old paper first.")
            conn.execute("INSERT INTO advisor_papers VALUES(?,?,?,?,?,?,?)",
                         (uuid.uuid4().hex, user, _text(name, 80) or "paper", mime, len(data), sealed, self._now().isoformat()))
            conn.commit()
        return self.mine(user)

    def remove_paper(self, user: str, paper: str) -> dict[str, Any]:
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM advisor_papers WHERE id=? AND user_id=?", (paper, user))
            conn.commit()
        return self.mine(user)

    def close_lead(self, user: str, lead: str, outcome: str) -> dict[str, Any]:
        if outcome not in OUTCOMES:
            raise DeskError(400, "Say what happened.")
        with closing(self._connect()) as conn:
            # The number and what they told are not needed any more.
            got = conn.execute("UPDATE advisor_leads SET status=?, phone='', customer='', facts='{}', done_at=? WHERE id=? AND desk_user=? AND status='new'",
                               (outcome, self._now().isoformat(), lead, user)).rowcount
            conn.commit()
        if not got:
            raise DeskError(404, "That lead is over.")
        return self.mine(user)

    # -------------------------------------------------------------- the customer
    def desk_for(self, topic: str) -> dict[str, Any]:
        """The invited seller of this subject; none has joined = a practice advisor who gets nothing."""
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT * FROM advisor_desks WHERE open=1 ORDER BY updated_at").fetchall()
        row = next((r for r in rows if topic in json.loads(r["topics"]) and may_join(r["user_id"])), None)
        return {"topic": topic, "id": row["user_id"], "name": row["name"], "line": row["line"], "offers": row["offers"]} if row \
            else {"topic": topic, "id": "", "name": "", "line": "", "offers": ""}

    def send(self, customer: str, desk: dict[str, Any], lead: dict[str, Any]) -> str:
        """After the customer's yes. The lead's id, or "" when nobody takes it."""
        phone, to = phone_of(customer), str(desk.get("id") or "")
        if not to or not phone or not may_join(to) or not TOPICS[lead["topic"]]["leads"]:
            return ""
        with closing(self._connect()) as conn:
            if not conn.execute("SELECT 1 FROM advisor_desks WHERE user_id=? AND open=1", (to,)).fetchone():
                return ""
            facts = field_crypt.seal(json.dumps(lead["facts"], ensure_ascii=False))
            # Asked again about the same thing: the waiting lead is brought up to date, not a second call.
            old = conn.execute("SELECT id FROM advisor_leads WHERE desk_user=? AND customer=? AND topic=? AND status='new'",
                               (to, customer, lead["topic"])).fetchone()
            made = old["id"] if old else uuid.uuid4().hex
            if old:
                conn.execute("UPDATE advisor_leads SET facts=?, created_at=? WHERE id=?", (facts, self._now().isoformat(), made))
            else:
                conn.execute("INSERT INTO advisor_leads(id, desk_user, customer, phone, topic, facts, created_at) VALUES(?,?,?,?,?,?,?)",
                             (made, to, customer, field_crypt.seal(phone), lead["topic"], facts, self._now().isoformat()))
            conn.commit()
        return made

    def _purge(self) -> None:
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM advisor_leads WHERE created_at < ?", ((self._now() - timedelta(days=KEEP_DAYS)).isoformat(),))
            conn.commit()


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """Account deletion (inside the caller's transaction)."""
    if conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='advisor_leads'").fetchone():
        conn.execute("DELETE FROM advisor_leads WHERE customer=? OR desk_user=?", (user, user))
        conn.execute("DELETE FROM advisor_papers WHERE user_id=?", (user,))
        conn.execute("DELETE FROM advisor_desks WHERE user_id=?", (user,))


# ------------------------------------------------------------ others' listings --
_SECTOR = re.compile(r"\b(?:insurance|(?:personal|home|gold|business|instant|car|vehicle)\s+loans?|credit\s*cards?|mutual\s+funds?)\b|"
                     r"ఇన్సూరెన్స్|బీమా|(?:పర్సనల్|హోమ్|గోల్డ్|బిజినెస్)\s+లోన్|క్రెడిట్\s*కార్డ్|बीमा|क्रेडिट\s*कार्ड", re.IGNORECASE)


def sector_reason(seller: str, subject: str) -> str:
    """A listing that IS insurance / a loan / a card, by somebody not invited, waits for staff."""
    return "insurance / loans / cards are by invitation" if _SECTOR.search(subject or "") and not may_join(seller) else ""
