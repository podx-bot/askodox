"""ASKODOX payment mail (owner 2026-12-08): bank alert e-mails reach ASKODOX directly, a THIRD payment source next to
app notifications and SMS-app notifications.

  person's Gmail --(forward, bank senders only)--> pay-k7x2@fwd.askodox.com --(Mailgun route)--> POST
  /api/inbound/paymail/mime --> authenticity check --> parse --> FCM data push to the person's phones --> the phone's
  own payment matcher (same UTR / same rules as SMS + notifications) joins it to the row: one payment = one voice.

Rules (design: docs/designs/payment-mail/design_draft.md):
* The address is random (``pay-`` + 6 letters / digits), never the phone number; the person can make a new one.
* A mail is MONEY only when its From domain belongs to a known bank / payment app (``paymail_banks``) AND DMARC
  passes through an ALIGNED DKIM signature that we verify ourselves, or -- for a Gmail-forwarded mail whose own
  signature broke -- through a valid ARC chain whose first seal is Google's and records ``dmarc=pass`` for that From
  domain. SPF alone is never enough (forwarding breaks it). Anything else is never counted and never spoken: the
  person gets one quiet "this mail looks fake" notice with a block option.
* The raw mail is never stored: parsed in memory and dropped. What is kept (30 days, sealed with ``field_crypt``):
  bank, credit / debit, amount, reference, payer, verdict, sender domain. Account numbers are never kept or pushed:
  only the last 4 digits survive (``mask_accounts``).
* A genuine but OLD mail (> 48 h), or the same Message-ID / reference twice for a person = dropped (replay).
* Gmail's forwarding confirmation mail (signed by google.com) is confirmed by ASKODOX itself; the 9-digit code is
  kept so the app can show it if our own click failed.
"""
from __future__ import annotations

import email
import email.policy
import email.utils
import hashlib
import hmac
import html
import os
import re
import secrets
import sqlite3
import time
from contextlib import closing
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services import field_crypt, paymail_banks

DOMAIN = "fwd.askodox.com"

MAX_AGE_S = 48 * 3600          # a genuine bank mail older than this is a replay, never money
KEEP_DAYS = 30                 # kept events (sealed), then removed
MAX_PER_DAY = 200              # mails one address may bring in a day (a forwarding loop / flood stops here)
ADDRESS_LETTERS = "abcdefghjkmnpqrstuvwxyz23456789"  # no 0 / o / 1 / l / i: read aloud and typed without mistakes


def bank_mail_on() -> bool:
    """Owner 2026-12-20 ("stop Gmail reading for the payment sound, hide it, keep the code for later"): bank mails are
    OFF unless env ``ASKODOX_BANK_MAIL`` is ``on``. Off = inbound payment mails are dropped unread (our own bills still
    come in), no push, nothing waiting for the phone, and the chat never offers bank mails."""
    return os.getenv("ASKODOX_BANK_MAIL", "").strip().lower() in ("on", "1", "true", "yes")


class PayMailError(Exception):
    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


# ----------------------------------------------------------------------------------------------- parsing (pure) --

_AMOUNT = re.compile(r"(?:rs\.?|inr|₹)\s*:?\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)", re.I)
_IN_WORDS = ("credited", "received", "deposited", "credit of", "has been added", "added to your")
_OUT_WORDS = ("debited", "withdrawn", "spent", "debit of", "paid to", "sent to", "transferred to", "used for", "was charged")
_NOT_MONEY = ("otp", "one time password", "statement", "due date", "amount due", "minimum due", "will be debited",
              "to be debited", "offer", "cashback up to", "pre-approved", "pre approved", "apply now", "request",
              "failed", "declined", "unsuccessful", "reversal initiated", "e-mandate", "mandate registered")
_REF_WORDS = re.compile(r"(ref|utr|rrn|upi|imps|neft|rtgs|txn|transaction|reference)", re.I)
_ACCT_WORDS = re.compile(r"(a/c|acct|account|card)", re.I)


def to_paise(text: str) -> int:
    whole, _, frac = text.replace(",", "").partition(".")
    return int(whole or 0) * 100 + int((frac + "00")[:2] or 0)


def mask_accounts(text: str) -> str:
    """Account / card numbers never leave: a digit run that is ALREADY partly masked (XX1234, **1234), follows an
    account word (A/c, account, acct, card, ending) or is a bare 9-18 digit run is cut to XX + last 4. Amounts (after
    Rs / INR / ₹) and the 12-digit UPI / IMPS reference after a reference word stay as they are, so the phone's own
    parser reads the same amount and the same reference."""
    def cut(m: re.Match) -> str:
        prefix, digits = m.group(1), m.group(2)
        before = text[max(0, m.start() - 30):m.start()]
        if re.search(r"(?:rs\.?|inr|₹)\s*:?\s*$", before, re.I):
            return m.group(0)  # an amount
        ref = list(_REF_WORDS.finditer(before))
        acct = list(_ACCT_WORDS.finditer(before))
        after_ref = bool(ref) and (not acct or ref[-1].start() > acct[-1].start())
        if prefix:
            return "XX" + digits[-4:]
        if after_ref and not acct:
            return m.group(0)  # a reference number
        if acct and (not ref or acct[-1].start() > ref[-1].start()) and len(digits) >= 4:
            return "XX" + digits[-4:]
        if 9 <= len(digits) <= 18 and not after_ref:
            return "XX" + digits[-4:]
        return m.group(0)

    return re.sub(r"([Xx*]+)?(?<![0-9])(\d{4,})(?![0-9])", cut, text)


_BALANCE = re.compile(r"(?:total\s+)?(?:avl\.?|avail\.?|available|clear)\s*\.?\s*bal(?:ance)?\.?\s*(?:is\s+)?:?\s*(?:rs\.?|inr|₹)?\s*:?\s*[0-9][0-9,]*(?:\.[0-9]{1,2})?", re.I)


def body_text(msg: email.message.Message) -> str:
    """The mail's readable text: text/plain first, else the HTML with tags removed. Whitespace squeezed."""
    plain, rich = "", ""
    parts = msg.walk() if msg.is_multipart() else [msg]
    for part in parts:
        ctype = (part.get_content_type() or "").lower()
        if part.get_content_maintype() == "multipart" or part.get_filename():
            continue
        try:
            payload = part.get_content() if hasattr(part, "get_content") else part.get_payload(decode=True)
        except Exception:
            try:
                payload = (part.get_payload(decode=True) or b"").decode("utf-8", "replace")
            except Exception:
                payload = ""
        if isinstance(payload, bytes):
            payload = payload.decode("utf-8", "replace")
        if ctype == "text/plain" and not plain:
            plain = str(payload)
        elif ctype == "text/html" and not rich:
            rich = str(payload)
    text = plain
    if not text.strip() and rich:
        rich = re.sub(r"(?is)<(script|style)[^>]*>.*?</\1>", " ", rich)
        rich = re.sub(r"(?i)<br\s*/?>|</p>|</div>|</tr>", "\n", rich)
        text = html.unescape(re.sub(r"<[^>]+>", " ", rich))
    return re.sub(r"[ \t\r\f\v]+", " ", re.sub(r"\n\s*\n+", "\n", text)).strip()


def parse_money(subject: str, body: str) -> Optional[Dict[str, Any]]:
    """Amount, credit / debit, reference, payer / payee, account tail -- or None when the mail is not a payment
    (offers, statements, OTPs, dues, failed / future payments). The phone reads the sentence again with its own
    tested parser; this is the server's own view for the fake check, the list and the push fields."""
    text = f"{subject}. {body}"
    low = text.lower()
    money = _AMOUNT.search(text)
    if money is None:
        return None
    first_in = min((low.find(w) for w in _IN_WORDS if w in low), default=-1)
    first_out = min((low.find(w) for w in _OUT_WORDS if w in low), default=-1)
    if first_in < 0 and first_out < 0:
        return None
    if any(w in low for w in _NOT_MONEY):
        # a proven debit / credit (direction word + 12-digit reference) still counts despite banner words in the mail
        if not re.search(r"\b\d{12}\b", text):
            return None
    direction = "in" if first_out < 0 or (0 <= first_in < first_out) else "out"
    ref = None
    for m in re.finditer(r"\b(\d{12})\b", text):
        before = text[max(0, m.start() - 40):m.start()]
        if _REF_WORDS.search(before):
            ref = m.group(1)
            break
    acct = None
    am = re.search(r"(?:a/c|acct|account|card)(?:\s*(?:no\.?|number|ending(?:\s+with)?))?\s*[:\-]?\s*[Xx*]*\s*(\d{3,})", text, re.I)
    if am:
        acct = am.group(1)[-4:]
    party = None
    for pattern in (r"by VPA\s+\S+\s+([A-Z][A-Za-z .]{1,40}?)\s+on\b", r"\(([A-Z][A-Za-z .]{1,40})\)",
                    r"(?:from|by)\s+([A-Z][A-Za-z .]{1,40}?)(?:\s+(?:on|via|ref|upi)\b|[.,;])",
                    r"UPI[/-]\d{12}[/-]([A-Za-z][A-Za-z .]{1,40})"):
        pm = re.search(pattern, text)
        if pm:
            candidate = pm.group(1).strip(" .")
            if candidate and not re.search(r"\d|@|bank|account|a/c", candidate, re.I):
                party = candidate
                break
    return {"direction": direction, "amount_paise": to_paise(money.group(1)), "reference": ref,
            "account_tail": acct, "party": party}


def money_sentence(subject: str, body: str, limit: int = 600) -> str:
    """The bank's own words about the money (around the first amount), account numbers masked: what the phone's
    tested parser reads. Never the whole mail."""
    text = f"{subject}. {body}".replace("\n", " ")
    m = _AMOUNT.search(text)
    start = 0 if m is None else max(0, m.start() - 200)
    return mask_accounts(_BALANCE.sub(" ", text[start:start + limit]).strip())


def sender_domain(from_header: str) -> Tuple[str, str]:
    name, addr = email.utils.parseaddr(from_header or "")
    addr = addr.strip().lower()
    return addr, addr.rpartition("@")[2]


# ------------------------------------------------------------------------------------- authenticity (DKIM / ARC) --

def _sig_tags(value: bytes) -> Dict[str, str]:
    out: Dict[str, str] = {}
    for part in re.sub(rb"\s+", b"", value).split(b";"):
        if b"=" in part:
            k, _, v = part.partition(b"=")
            out[k.decode("ascii", "replace").lower()] = v.decode("ascii", "replace")
    return out


def check_authentic(raw: bytes, from_domain: str, dnsfunc: Optional[Callable] = None) -> Tuple[bool, str]:
    """(True, how) only when DMARC passes for [from_domain]: an aligned DKIM signature verifies (no l= body limit,
    From signed), or a valid ARC chain first sealed by Google records dmarc=pass for that domain."""
    try:
        import dkim  # dkimpy
    except Exception:
        return False, "no_dkim_library"
    want = paymail_banks.org_domain(from_domain)
    if not want:
        return False, "no_from"
    kwargs = {"dnsfunc": dnsfunc} if dnsfunc else {}
    try:
        checker = dkim.DKIM(raw)
        sigs = [v for k, v in checker.headers if k.lower() == b"dkim-signature"]
        froms = [v for k, v in checker.headers if k.lower() == b"from"]
    except Exception:
        return False, "unreadable"
    if len(froms) != 1:
        return False, "dkim_bad"  # two From headers: a known way to show one sender and sign another
    aligned_failed = False
    for idx, value in enumerate(sigs):
        tags = _sig_tags(value)
        if "l" in tags or "from" not in tags.get("h", "").lower().split(":"):
            continue  # a body-length limit lets anyone add text below the signed part; From must be signed
        if paymail_banks.org_domain(tags.get("d", "")) != want:
            continue  # not aligned with From
        try:
            if checker.verify(idx=idx, **kwargs):
                return True, "dkim:" + tags.get("d", "")
            aligned_failed = True
        except Exception:
            aligned_failed = True
    # Gmail forwarding: the bank's own signature may break; Google's ARC seal keeps what Google saw at receipt.
    try:
        cv, results, _ = dkim.arc_verify(raw, **kwargs)
    except Exception:
        return False, "dkim_fail"
    if cv != dkim.CV_Pass or not results:
        return False, "dkim_bad" if aligned_failed else "dkim_fail"
    first = min(results, key=lambda r: int(r.get("instance", 99)))
    sealer = (first.get("as-domain") or b"")
    sealer = sealer.decode() if isinstance(sealer, bytes) else str(sealer)
    if paymail_banks.org_domain(sealer) != "google.com":
        return False, "arc_not_google"
    try:
        msg = email.message_from_bytes(raw, policy=email.policy.compat32)
    except Exception:
        return False, "unreadable"
    for header in msg.get_all("ARC-Authentication-Results") or []:
        h = re.sub(r"\s+", " ", str(header))
        if not re.match(r"\s*i\s*=\s*1\s*;\s*mx\.google\.com\b", h, re.I):
            continue
        dm = re.search(r"dmarc=(\w+)\b[^;]*header\.from=([A-Za-z0-9.-]+)", h, re.I)
        if dm and paymail_banks.org_domain(dm.group(2)) == want:
            if dm.group(1).lower() == "pass":
                return True, "arc:google"
            if dm.group(1).lower() == "fail":
                return False, "arc_dmarc_fail"
    return False, "dkim_bad" if aligned_failed else "arc_no_dmarc"


FAKE_EVIDENCE = ("dkim_bad", "arc_dmarc_fail", "lookalike")


def looks_like_bank(from_header: str, from_domain: str) -> bool:
    """A sender that is NOT a known bank domain but dresses as one ("HDFC Bank <alerts@hdfc-alerts.xyz>")."""
    name, _ = email.utils.parseaddr(from_header or "")
    words = f"{name} {from_domain}".lower()
    if re.search(r"\bbank\b|bank\.|-bank|bank-", words):
        return True
    return any(re.search(r"(?<![a-z])" + re.escape(str(b["id"])) + r"(?![a-z])", words) for b in paymail_banks.BANKS
               if len(str(b["id"])) >= 3 and b["id"] not in ("union", "indian", "central", "capital", "unity", "yes", "federal", "citi"))


def mailgun_signature_ok(signing_key: str, timestamp: str, token: str, signature: str, now: float) -> bool:
    if not signing_key or not timestamp or not token or not signature:
        return False
    try:
        if abs(now - float(timestamp)) > 15 * 60:
            return False
    except ValueError:
        return False
    mac = hmac.new(signing_key.encode(), (timestamp + token).encode(), hashlib.sha256).hexdigest()
    return hmac.compare_digest(mac, signature)


# ------------------------------------------------------------------------------------------- Gmail forwarding --

GMAIL_FORWARDER = "forwarding-noreply@google.com"
_CONFIRM_LINK = re.compile(r"https://(?:mail-settings|mail)\.google\.com/mail/[^\s<>\"']*vf-[^\s<>\"']+")


def gmail_confirmation(sender: str, subject: str, body: str) -> Optional[Dict[str, str]]:
    """Gmail's forwarding-confirmation mail -> {code, link, gmail}. Found by its sender + its vf- link + the code in
    brackets -- never by English words (a Gmail set to Telugu / Hindi writes the subject in that language)."""
    if (sender or "").lower() != GMAIL_FORWARDER:
        return None
    link = _CONFIRM_LINK.search(body or "")
    code = re.search(r"#\s*(\d{6,12})", subject or "") or re.search(r"(?<!\d)(\d{9})(?!\d)", body or "")
    if not link and not code:
        return None
    gmail = re.search(r"([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})", subject or "")
    if gmail is None:
        found = [a for a in re.findall(r"([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})", body or "")
                 if not a.lower().endswith(("google.com", DOMAIN))]
        gmail = found[0] if found else None
    else:
        gmail = gmail.group(1)
    return {"code": code.group(1) if code else "", "link": link.group(0) if link else "",
            "gmail": (gmail or "").lower()}


def click_confirm(http: Any, link: str) -> bool:
    """Open Gmail's confirmation link and press its Confirm button (the page's own form). True when Google said done.
    Only Google's own mail-settings pages are ever opened."""
    if not link or http is None or not _CONFIRM_LINK.fullmatch(link):
        return False
    try:
        page = http.get(link, follow_redirects=False, timeout=15)
        if page.status_code != 200:
            return False
        text = page.text or ""
        form = re.search(r"(?is)<form[^>]*action=\"([^\"]+)\"[^>]*>(.*?)</form>", text)
        if not form:
            return bool(re.search(r"(?i)confirmation success|may now forward|has been confirmed", text))
        action = html.unescape(form.group(1))
        if action.startswith("/"):
            action = re.match(r"https://[^/]+", link).group(0) + action
        if not re.match(r"https://(?:mail-settings|mail)\.google\.com/", action):
            return False
        fields = {html.unescape(n): html.unescape(v) for n, v in
                  re.findall(r"(?is)<input[^>]*name=\"([^\"]+)\"[^>]*value=\"([^\"]*)\"", form.group(2))}
        done = http.post(action, data=fields, follow_redirects=False, timeout=15)
        return done.status_code in (200, 302) and not re.search(r"(?i)\berror\b|expired|invalid", done.text or "")
    except Exception:
        return False


def forwarded_by(msg: email.message.Message) -> List[str]:
    """Mailboxes that auto-forwarded this mail (Gmail writes ``X-Forwarded-For: me@gmail.com pay-x@fwd...``)."""
    out: List[str] = []
    for header in msg.get_all("X-Forwarded-For") or []:
        out += [a.lower() for a in re.findall(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}", str(header))
                if not a.lower().endswith(DOMAIN)]
    return out


# ------------------------------------------------------------------------------------------------- the service --

class PayMail:
    def __init__(self, db_path: str, *, dnsfunc: Optional[Callable] = None, http: Any = None,
                 push: Optional[Callable[..., Any]] = None, notify: Optional[Callable[..., Any]] = None,
                 extra_domains: Optional[Callable[[], List[str]]] = None, clock: Callable[[], float] = time.time,
                 domain: str = DOMAIN) -> None:
        self.db_path = db_path
        self.dnsfunc = dnsfunc
        self.http = http
        self.push = push          # push(user, data: dict, key: str) -> high-priority data message (event id only)
        self.notify = notify      # notify(user, title, body, route, key) -> quiet tray notice
        self.extra_domains = extra_domains or (lambda: [])
        self.clock = clock
        self.domain = domain
        with closing(self._conn()) as conn:
            conn.executescript(
                "CREATE TABLE IF NOT EXISTS paymail_addresses (local TEXT PRIMARY KEY, user_id TEXT NOT NULL,"
                " active INTEGER NOT NULL DEFAULT 1, created_at INTEGER NOT NULL, mails_day TEXT, mails_count INTEGER"
                " NOT NULL DEFAULT 0, fwd_state TEXT NOT NULL DEFAULT 'none', fwd_code TEXT, fwd_link TEXT,"
                " fwd_gmail TEXT, fwd_at INTEGER);"
                "CREATE INDEX IF NOT EXISTS idx_paymail_addr_user ON paymail_addresses(user_id);"
                "CREATE TABLE IF NOT EXISTS paymail_events (id TEXT PRIMARY KEY, user_id TEXT NOT NULL,"
                " verdict TEXT NOT NULL, bank TEXT, direction TEXT, amount_paise INTEGER, reference TEXT,"
                " account TEXT, party TEXT, sentence TEXT, sender_domain TEXT, sender_hash TEXT, how TEXT,"
                " mail_at INTEGER NOT NULL, received_at INTEGER NOT NULL, pushed INTEGER NOT NULL DEFAULT 0,"
                " taken INTEGER NOT NULL DEFAULT 0, dedupe TEXT);"
                "CREATE INDEX IF NOT EXISTS idx_paymail_events_user ON paymail_events(user_id, received_at);"
                "CREATE UNIQUE INDEX IF NOT EXISTS idx_paymail_events_dedupe ON paymail_events(dedupe);"
                "CREATE TABLE IF NOT EXISTS paymail_blocked (user_id TEXT NOT NULL, sender_hash TEXT NOT NULL,"
                " label TEXT, created_at INTEGER NOT NULL, PRIMARY KEY(user_id, sender_hash));"
                "CREATE TABLE IF NOT EXISTS paymail_webhook_tokens (token TEXT PRIMARY KEY, at INTEGER NOT NULL);")
            conn.commit()

    def _conn(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=5)
        conn.row_factory = sqlite3.Row
        return conn

    def token_fresh(self, token: str) -> bool:
        """Each signed webhook call is taken once (a captured call sent again is refused)."""
        now = int(self.clock())
        with closing(self._conn()) as conn:
            conn.execute("DELETE FROM paymail_webhook_tokens WHERE at < ?", (now - 3600,))
            try:
                conn.execute("INSERT INTO paymail_webhook_tokens(token, at) VALUES(?,?)", (token[:120], now))
                conn.commit()
                return True
            except sqlite3.IntegrityError:
                return False

    # ------------------------------------------------------------------ the person's address --

    def address(self, user: str, *, create: bool = False, regenerate: bool = False) -> Optional[str]:
        if not user:
            raise PayMailError(401, "sign_in", "Sign in first.")
        with closing(self._conn()) as conn:
            row = conn.execute("SELECT local FROM paymail_addresses WHERE user_id=? AND active=1 ORDER BY created_at DESC"
                               " LIMIT 1", (user,)).fetchone()
            if row and not regenerate:
                return f"{row['local']}@{self.domain}"
            if not create and not regenerate:
                return None
            conn.execute("UPDATE paymail_addresses SET active=0 WHERE user_id=?", (user,))
            for _ in range(20):
                local = "pay-" + "".join(secrets.choice(ADDRESS_LETTERS) for _ in range(10))
                try:
                    conn.execute("INSERT INTO paymail_addresses(local, user_id, active, created_at) VALUES(?,?,1,?)",
                                 (local, user, int(self.clock())))
                    conn.commit()
                    return f"{local}@{self.domain}"
                except sqlite3.IntegrityError:
                    continue
        raise PayMailError(503, "busy", "Could not make an address now. Try again.")

    def stop(self, user: str) -> Dict[str, Any]:
        """పూర్తిగా ముగించు (owner 2026-12-20: no ఆపు): the address stops taking mail and every kept event of the person is removed. (The person still
        removes the Gmail filter / forwarding address; the app shows how.)"""
        with closing(self._conn()) as conn:
            conn.execute("UPDATE paymail_addresses SET active=0 WHERE user_id=?", (user,))
            conn.execute("DELETE FROM paymail_events WHERE user_id=?", (user,))
            conn.commit()
        return {"stopped": True}

    def erase(self, user: str) -> None:
        """Account deletion: addresses, events and blocks go."""
        with closing(self._conn()) as conn:
            for table in ("paymail_addresses", "paymail_events", "paymail_blocked"):
                conn.execute(f"DELETE FROM {table} WHERE user_id=?", (user,))
            conn.commit()

    def status(self, user: str) -> Dict[str, Any]:
        with closing(self._conn()) as conn:
            row = conn.execute("SELECT * FROM paymail_addresses WHERE user_id=? AND active=1 ORDER BY created_at DESC"
                               " LIMIT 1", (user,)).fetchone()
            events = conn.execute("SELECT * FROM paymail_events WHERE user_id=? ORDER BY received_at DESC LIMIT 30",
                                  (user,)).fetchall()
            blocked = conn.execute("SELECT sender_hash, label, created_at FROM paymail_blocked WHERE user_id=?"
                                   " ORDER BY created_at DESC", (user,)).fetchall()
        fwd: Dict[str, Any] = {"state": "none"}
        if row is not None:
            fwd = {"state": row["fwd_state"], "gmail": field_crypt.open_(row["fwd_gmail"]) or ""}
            if row["fwd_state"] == "code_waiting":
                fwd["code"] = row["fwd_code"] or ""
        return {
            "address": f"{row['local']}@{self.domain}" if row else None,
            "forwarding": fwd,
            "events": [self._event_out(e) for e in events if e["verdict"] == "money"],
            "fakes": [self._event_out(e) for e in events if e["verdict"] == "fake"],
            "unchecked": [self._event_out(e) for e in events if e["verdict"] == "unchecked"],
            "blocked": [{"id": b["sender_hash"][:16], "label": b["label"]} for b in blocked],
        }

    @staticmethod
    def _event_out(e: sqlite3.Row) -> Dict[str, Any]:
        return {"id": e["id"], "verdict": e["verdict"], "bank": e["bank"], "direction": e["direction"],
                "amount_paise": e["amount_paise"], "sender": e["sender_domain"], "mail_at": e["mail_at"],
                "received_at": e["received_at"], "pushed": bool(e["pushed"]), "taken": bool(e["taken"])}

    def take(self, user: str, event_id: str) -> Dict[str, Any]:
        """The phone fetches ONE money mail's details over HTTPS (the push carried only its id). The bank's sentence
        and the payer name are cleared after this first read: from then on they live only on the person's phone."""
        with closing(self._conn()) as conn:
            e = conn.execute("SELECT * FROM paymail_events WHERE id=? AND user_id=? AND verdict='money'",
                             (event_id, user)).fetchone()
            if e is None:
                raise PayMailError(404, "not_found", "That mail is not here.")
            out = {"id": e["id"], "title": e["bank"], "text": field_crypt.open_(e["sentence"]) or "",
                   "direction": e["direction"], "amount_paise": e["amount_paise"], "reference": e["reference"] or "",
                   "account": e["account"] or "", "mail_at": int(e["mail_at"]) * 1000, "taken_before": bool(e["taken"])}
            conn.execute("UPDATE paymail_events SET taken=1, sentence=NULL, party=NULL WHERE id=?", (event_id,))
            conn.commit()
        return out

    def waiting(self, user: str) -> List[str]:
        """Money mails the phone has not fetched yet (it was off / the push was lost): the app fetches them on open."""
        with closing(self._conn()) as conn:
            rows = conn.execute("SELECT id FROM paymail_events WHERE user_id=? AND verdict='money' AND taken=0"
                                " ORDER BY mail_at", (user,)).fetchall()
        return [r["id"] for r in rows]

    def block(self, user: str, event_id: str) -> Dict[str, Any]:
        """Block the sender of a FAKE mail: later mails from that address are dropped silently. Never a bank domain."""
        with closing(self._conn()) as conn:
            e = conn.execute("SELECT sender_hash, sender_domain, verdict FROM paymail_events WHERE id=? AND user_id=?",
                             (event_id, user)).fetchone()
            if e is None or not e["sender_hash"]:
                raise PayMailError(404, "not_found", "That mail is not in your list.")
            if e["verdict"] != "fake":
                raise PayMailError(409, "not_fake", "Only a mail that looks fake can be blocked.")
            conn.execute("INSERT OR IGNORE INTO paymail_blocked(user_id, sender_hash, label, created_at) VALUES(?,?,?,?)",
                         (user, e["sender_hash"], e["sender_domain"] or "", int(self.clock())))
            conn.commit()
        return {"blocked": True}

    def unblock(self, user: str, block_id: str) -> Dict[str, Any]:
        with closing(self._conn()) as conn:
            conn.execute("DELETE FROM paymail_blocked WHERE user_id=? AND substr(sender_hash,1,16)=?", (user, block_id))
            conn.commit()
        return {"unblocked": True}

    def confirm_forwarding(self, user: str, choice: str) -> Dict[str, Any]:
        """The person's అవును / సరిచెయ్యి / కాదు (API yes / no / stop) on "<gmail> wants to send bank mails here". yes = ASKODOX presses Gmail's
        Confirm itself (the code is shown only when that failed); no / stop = never confirmed."""
        with closing(self._conn()) as conn:
            row = conn.execute("SELECT * FROM paymail_addresses WHERE user_id=? AND active=1 ORDER BY created_at DESC"
                               " LIMIT 1", (user,)).fetchone()
        if row is None or row["fwd_state"] not in ("asked", "code_waiting"):
            raise PayMailError(409, "nothing_waiting", "No Gmail is waiting for your yes.")
        if choice != "yes":
            with closing(self._conn()) as conn:
                conn.execute("UPDATE paymail_addresses SET fwd_state='none', fwd_code=NULL, fwd_link=NULL, fwd_gmail=NULL"
                             " WHERE local=?", (row["local"],))
                conn.commit()
            return {"state": "none"}
        clicked = click_confirm(self.http, field_crypt.open_(row["fwd_link"]) or "")
        state = "confirmed" if clicked else "code_waiting"
        with closing(self._conn()) as conn:
            conn.execute("UPDATE paymail_addresses SET fwd_state=?, fwd_link=CASE WHEN ?='confirmed' THEN NULL ELSE"
                         " fwd_link END WHERE local=?", (state, state, row["local"]))
            conn.commit()
        out: Dict[str, Any] = {"state": state, "gmail": field_crypt.open_(row["fwd_gmail"]) or ""}
        if not clicked:
            out["code"] = row["fwd_code"] or ""
        return out

    def mark_confirmed(self, user: str) -> Dict[str, Any]:
        """The person typed the code in Gmail themselves (our click failed): from now on the address is confirmed."""
        with closing(self._conn()) as conn:
            n = conn.execute("UPDATE paymail_addresses SET fwd_state='confirmed', fwd_link=NULL WHERE user_id=? AND"
                             " active=1 AND fwd_state='code_waiting'", (user,)).rowcount
            conn.commit()
        return {"state": "confirmed" if n else "none"}

    def purge(self) -> int:
        now = int(self.clock())
        with closing(self._conn()) as conn:
            n = conn.execute("DELETE FROM paymail_events WHERE received_at < ?", (now - KEEP_DAYS * 86400,)).rowcount
            # the bank's sentence + payer never wait more than a day for the phone
            conn.execute("UPDATE paymail_events SET sentence=NULL, party=NULL WHERE received_at < ? AND sentence IS NOT"
                         " NULL", (now - 86400,))
            conn.commit()
        return n

    # ------------------------------------------------------------------------- one inbound mail --

    def receive(self, raw: bytes, recipient: str) -> Dict[str, Any]:
        """One mail from the inbound provider. Never raises for a bad mail: returns what happened (for the log, which
        never holds the mail's words)."""
        now = int(self.clock())
        local = (recipient or "").strip().lower().partition("@")[0].split("+", 1)[0]
        with closing(self._conn()) as conn:
            row = conn.execute("SELECT * FROM paymail_addresses WHERE local=?", (local,)).fetchone()
            if row is None or not row["active"]:
                return {"result": "unknown_address"}
            day = time.strftime("%Y-%m-%d", time.gmtime(now))
            count = row["mails_count"] + 1 if row["mails_day"] == day else 1
            conn.execute("UPDATE paymail_addresses SET mails_day=?, mails_count=? WHERE local=?", (day, count, local))
            conn.commit()
        if count > MAX_PER_DAY:
            return {"result": "over_daily_limit"}
        user = row["user_id"]
        try:
            msg = email.message_from_bytes(raw, policy=email.policy.default)
        except Exception:
            return {"result": "unreadable"}
        from_header = str(msg.get("From", "") or "")
        sender, from_domain = sender_domain(from_header)
        subject = str(msg.get("Subject", "") or "")
        body = body_text(msg)
        # Gmail's forwarding confirmation (must itself be signed by google.com): the person says yes first.
        confirm = gmail_confirmation(sender, subject, body)
        if confirm is not None:
            ok, how = check_authentic(raw, from_domain, self.dnsfunc)
            if not ok:
                return {"result": "confirmation_not_signed", "how": how}
            with closing(self._conn()) as conn:
                conn.execute("UPDATE paymail_addresses SET fwd_state='asked', fwd_code=?, fwd_link=?, fwd_gmail=?,"
                             " fwd_at=? WHERE local=?", (confirm["code"], field_crypt.seal(confirm["link"]),
                                                         field_crypt.seal(confirm["gmail"]), now, local))
                conn.commit()
            who = confirm["gmail"] or "ఒక Gmail"
            self._notify(user, "Gmail forward: మీ అవును కావాలి",
                         f"{who} నుంచి బ్యాంక్ మెయిల్స్ ASKODOX కి రావాలా? అవును / సరిచెయ్యి / కాదు",
                         "/me/payments/mail?step=3", f"paymail:fwd:{local}:{now}")
            return {"result": "forwarding_asked"}
        sender_hash = hashlib.sha256(sender.encode()).hexdigest() if sender else ""
        with closing(self._conn()) as conn:
            if sender_hash and conn.execute("SELECT 1 FROM paymail_blocked WHERE user_id=? AND sender_hash=?",
                                            (user, sender_hash)).fetchone():
                return {"result": "blocked_sender"}
        # A mail auto-forwarded by a mailbox other than the one the person confirmed is someone else's mail.
        confirmed_gmail = (field_crypt.open_(row["fwd_gmail"]) or "").lower() if row["fwd_state"] == "confirmed" else ""
        relays = forwarded_by(msg)
        if confirmed_gmail and relays and confirmed_gmail not in relays:
            return {"result": "other_mailbox"}
        money = parse_money(subject, body)
        if money is None:
            return {"result": "not_money"}  # offers, statements, OTPs, personal mail: dropped, nothing kept
        bank = paymail_banks.bank_for(from_domain, self.extra_domains())
        if bank is not None:
            ok, how = check_authentic(raw, from_domain, self.dnsfunc)
        elif looks_like_bank(from_header, from_domain):
            ok, how = False, "lookalike"
        else:
            return {"result": "not_a_bank"}  # a shop's / app's receipt or personal mail: dropped, nothing kept
        verdict = "money" if ok else ("fake" if how in FAKE_EVIDENCE else "unchecked")
        mail_at = now
        try:
            parsed_at = email.utils.parsedate_to_datetime(str(msg.get("Date", "")))
            mail_at = int(parsed_at.timestamp()) if parsed_at else now
        except Exception:
            mail_at = now
        mail_at = min(mail_at, now)
        if ok and now - mail_at > MAX_AGE_S:
            return {"result": "too_old"}
        message_id = str(msg.get("Message-ID", "") or "").strip()
        dedupe = hashlib.sha256((message_id or f"{from_domain}|{money['reference']}|{money['amount_paise']}|{mail_at}")
                                .encode()).hexdigest()[:32]
        event_id = "pm-" + secrets.token_hex(8)
        with closing(self._conn()) as conn:
            if ok and money["reference"] and conn.execute(
                    "SELECT 1 FROM paymail_events WHERE reference=? AND verdict='money' AND amount_paise=?",
                    (money["reference"], money["amount_paise"])).fetchone():
                return {"result": "duplicate"}  # the same bank mail sent to a second ASKODOX address: counted once
            try:
                conn.execute(
                    "INSERT INTO paymail_events(id, user_id, verdict, bank, direction, amount_paise, reference, account,"
                    " party, sentence, sender_domain, sender_hash, how, mail_at, received_at, dedupe)"
                    " VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (event_id, user, verdict, str(bank["name"]) if ok and bank else None, money["direction"],
                     money["amount_paise"], money["reference"], money["account_tail"],
                     field_crypt.seal(money["party"]) if (ok and money["party"]) else None,
                     field_crypt.seal(money_sentence(subject, body)) if ok else None, from_domain, sender_hash, how,
                     mail_at, now, dedupe))
                conn.commit()
            except sqlite3.IntegrityError:
                return {"result": "duplicate"}
        if verdict == "fake":
            # Never money, never spoken: one quiet notice that opens the fake card (block yes / no / stop).
            rupees = f"₹{money['amount_paise'] / 100:,.0f}"
            word = "credited" if money["direction"] == "in" else "debited"
            self._notify(user, "ఈ మెయిల్ నకిలీగా ఉంది",
                         f"\"{rupees} {word}\" అని వచ్చింది, కానీ బ్యాంక్ సంతకం లేదు. డబ్బుగా లెక్కించలేదు.",
                         f"/me/payments/mail?fake={event_id}", f"paymail:fake:{event_id}")
            return {"result": "fake", "how": how, "id": event_id}
        if verdict == "unchecked":
            return {"result": "unchecked", "how": how, "id": event_id}  # listed, never counted, no block offered
        pushed = 0
        if self.push is not None:
            try:
                pushed = int(self.push(user, {"type": "paymail", "id": event_id}, f"paymail:{event_id}") or 0)
            except Exception:
                pushed = 0
        if pushed:
            with closing(self._conn()) as conn:
                conn.execute("UPDATE paymail_events SET pushed=1 WHERE id=?", (event_id,))
                conn.commit()
        return {"result": "money", "id": event_id, "pushed": pushed, "how": how}

    def _notify(self, user: str, title: str, body: str, route: str, key: str) -> None:
        if self.notify is None:
            return
        try:
            self.notify(user, title, body, route, key)
        except Exception:
            pass
