"""ASKODOX payment mail (owner 2026-12-08): a bank's alert mail counts as money ONLY with a real bank signature,
the raw mail is never kept, account numbers never leave, the phone gets only an event id, Gmail forwarding is
confirmed after the person's yes, fakes are flagged (never spoken), and the inbound webhook proves itself."""
import base64
import email.utils
import hashlib
import hmac
import time

import dkim
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi.testclient import TestClient

from app.services import paymail as pm
from app.services import paymail_banks, rate_limit
from app.services.session_tokens import issue_token

USER = "app-phone-9400000777"


def _key():
    key = rsa.generate_private_key(public_exponent=65537, key_size=1024)
    priv = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.TraditionalOpenSSL,
                             serialization.NoEncryption())
    pub = base64.b64encode(key.public_key().public_bytes(serialization.Encoding.DER,
                                                         serialization.PublicFormat.SubjectPublicKeyInfo)).decode()
    return priv, pub


BANK_PRIV, BANK_PUB = _key()
GOOGLE_PRIV, GOOGLE_PUB = _key()


def dnsfunc(name, timeout=5):
    if name.startswith(b"s1._domainkey.hdfcbank.net"):
        return ("v=DKIM1; k=rsa; p=" + BANK_PUB).encode()
    if name.startswith(b"arc-20160816._domainkey.google.com") or name.startswith(b"g1._domainkey.google.com"):
        return ("v=DKIM1; k=rsa; p=" + GOOGLE_PUB).encode()
    return b""


CREDIT = ("Dear Customer, Rs. 500.00 is successfully credited to your account **1234 by VPA ravi.teja@ybl RAVI TEJA "
          "on 08-12-26. Your UPI transaction reference number is 532912345111. Avl Bal Rs 12,000.00")


def mail(body=CREDIT, frm="HDFC Bank InstaAlerts <alerts@hdfcbank.net>", subject="You have received a credit",
         when=None, msgid="<a1@hdfcbank.net>", extra=b"", sign_domain=b"hdfcbank.net", sign=True):
    when = time.time() if when is None else when
    raw = (f"From: {frm}\r\nTo: me@gmail.com\r\nSubject: {subject}\r\nDate: {email.utils.formatdate(when)}\r\n"
           f"Message-ID: {msgid}\r\n").encode() + extra + b"\r\n" + body.encode() + b"\r\n"
    if not sign:
        return raw
    priv = BANK_PRIV if sign_domain == b"hdfcbank.net" else GOOGLE_PRIV
    selector = b"s1" if sign_domain == b"hdfcbank.net" else b"g1"
    return dkim.sign(raw, selector, sign_domain, priv, include_headers=[b"from", b"to", b"subject", b"date",
                                                                         b"message-id"]) + raw


class Fake:
    def __init__(self):
        self.pushes, self.notes = [], []

    def push(self, user, data, key):
        self.pushes.append((user, data, key))
        return 1

    def notify(self, user, title, body, route, key):
        self.notes.append((user, title, body, route))


def service(tmp_path, http=None):
    fake = Fake()
    return pm.PayMail(str(tmp_path / "p.db"), dnsfunc=dnsfunc, http=http, push=fake.push, notify=fake.notify), fake


def test_address_is_random_never_the_phone_and_can_be_remade(tmp_path):
    s, _ = service(tmp_path)
    a = s.address(USER, create=True)
    assert a.startswith("pay-") and a.endswith("@fwd.askodox.com") and "9400000777" not in a
    assert len(a.split("@")[0]) == 14 and s.address(USER) == a
    b = s.address(USER, regenerate=True)
    assert b != a
    assert s.receive(mail(), a)["result"] == "unknown_address", "the old address takes no more mail"


def test_real_bank_mail_is_money_push_carries_only_the_id_and_details_are_taken_once(tmp_path):
    s, fake = service(tmp_path)
    addr = s.address(USER, create=True)
    out = s.receive(mail(), addr)
    assert out["result"] == "money" and out["how"] == "dkim:hdfcbank.net"
    user, data, _ = fake.pushes[0]
    assert user == USER and data == {"type": "paymail", "id": out["id"]}, "FCM (through Google) carries no money words"
    got = s.take(USER, out["id"])
    assert got["title"] == "HDFC Bank" and got["amount_paise"] == 50000 and got["reference"] == "532912345111"
    assert "credited to your account XX1234" in got["text"] and "12,000" not in got["text"], "balance stripped"
    assert got["direction"] == "in" and got["account"] == "1234"
    again = s.take(USER, out["id"])
    assert again["text"] == "" and again["taken_before"], "the sentence lives on the phone after the first read"
    with pytest.raises(pm.PayMailError):
        s.take("app-phone-9400000001", out["id"])  # someone else's mail is never readable


def test_changed_mail_is_fake_never_money_and_its_sender_can_be_blocked(tmp_path):
    s, fake = service(tmp_path)
    addr = s.address(USER, create=True)
    forged = mail().replace(b"Rs. 500.00", b"Rs. 15000.00")
    out = s.receive(forged, addr)
    assert out["result"] == "fake" and not fake.pushes, "never pushed as money, never spoken"
    assert fake.notes and fake.notes[0][1] == "ఈ మెయిల్ నకిలీగా ఉంది" and "15,000" in fake.notes[0][2]
    st = s.status(USER)
    assert st["fakes"][0]["id"] == out["id"] and not st["events"]
    s.block(USER, out["id"])
    assert s.receive(mail(msgid="<a2@hdfcbank.net>").replace(b"Rs. 500.00", b"Rs. 9.00"), addr)["result"] == "blocked_sender"


def test_lookalike_sender_is_fake_and_a_shop_receipt_is_dropped_unkept(tmp_path):
    s, fake = service(tmp_path)
    addr = s.address(USER, create=True)
    look = mail(frm="HDFC Bank <alerts@hdfc-bank-alerts.xyz>", sign=False)
    assert s.receive(look, addr)["result"] == "fake"
    shop = mail(frm="Swiggy <noreply@swiggy.in>", body="Your payment of Rs 499 was paid to Swiggy. Order 123.",
                sign=False, msgid="<s@swiggy.in>")
    assert s.receive(shop, addr)["result"] == "not_a_bank"
    assert len(s.status(USER)["fakes"]) == 1 and not fake.pushes


def test_unsigned_mail_from_a_bank_domain_is_unchecked_not_fake_and_cannot_be_blocked(tmp_path):
    s, fake = service(tmp_path)
    addr = s.address(USER, create=True)
    out = s.receive(mail(sign=False), addr)
    assert out["result"] == "unchecked" and not fake.pushes and not fake.notes
    with pytest.raises(pm.PayMailError):
        s.block(USER, out["id"])  # never block the real bank


def test_gmail_forwarded_mail_with_broken_bank_signature_passes_on_googles_arc_seal(tmp_path):
    s, fake = service(tmp_path)
    addr = s.address(USER, create=True)
    broken = mail().replace(b"Dear Customer", b"Dear  Customer")
    ar = (b"Authentication-Results: mx.google.com;\r\n dkim=pass header.i=@hdfcbank.net;\r\n"
          b" spf=pass smtp.mailfrom=hdfcbank.net;\r\n dmarc=pass (p=REJECT) header.from=hdfcbank.net\r\n")
    sealed = ar + broken
    sigs = dkim.arc_sign(sealed, b"arc-20160816", b"google.com", GOOGLE_PRIV, b"mx.google.com",
                         include_headers=[b"from", b"to", b"subject", b"date", b"message-id"],
                         timestamp=str(int(time.time())))
    out = s.receive(b"".join(sigs) + sealed, addr)
    assert out["result"] == "money" and out["how"] == "arc:google"
    failed = (ar.replace(b"dmarc=pass", b"dmarc=fail")) + broken
    sigs = dkim.arc_sign(failed, b"arc-20160816", b"google.com", GOOGLE_PRIV, b"mx.google.com",
                         include_headers=[b"from", b"to", b"subject", b"date", b"message-id"],
                         timestamp=str(int(time.time())))
    assert s.receive(b"".join(sigs) + failed.replace(b"<a1@", b"<a9@"), addr)["result"] == "fake"


def test_old_mail_and_the_same_mail_to_a_second_address_never_count_twice(tmp_path):
    s, fake = service(tmp_path)
    addr = s.address(USER, create=True)
    assert s.receive(mail(when=time.time() - 3 * 86400, msgid="<old@hdfcbank.net>"), addr)["result"] == "too_old"
    assert s.receive(mail(), addr)["result"] == "money"
    other = s.address("app-phone-9400000002", create=True)
    assert s.receive(mail(), other)["result"] == "duplicate"
    assert s.receive(mail(msgid="<new-id@hdfcbank.net>"), other)["result"] == "duplicate", "same reference + amount"
    assert len(fake.pushes) == 1


def test_offers_statements_and_otps_are_not_money(tmp_path):
    s, fake = service(tmp_path)
    addr = s.address(USER, create=True)
    for i, body in enumerate(["Exclusive offer! Get cashback up to Rs.500 on your HDFC Bank Credit Card. Apply now",
                              "Your statement: Total amount due Rs.12,000.00, payment due date 05-Dec-2026",
                              "Your OTP for Rs 500.00 transaction is 123456. Do not share."]):
        assert s.receive(mail(body=body, msgid=f"<o{i}@hdfcbank.net>"), addr)["result"] == "not_money"
    assert not fake.pushes and not s.status(USER)["events"]


class Http:
    def __init__(self, ok=True):
        self.ok, self.calls = ok, []

    def get(self, url, **kw):
        self.calls.append(("get", url))
        return type("R", (), {"status_code": 200, "text": '<form action="/mail/vf-abc" method="post">'
                                                         '<input name="t" value="1"></form>'})()

    def post(self, url, data=None, **kw):
        self.calls.append(("post", url))
        return type("R", (), {"status_code": 200 if self.ok else 500, "text": "Confirmation success"})()


def _confirmation():
    body = ("me@gmail.com has requested to automatically forward mail to your email address. Confirmation code: 123456789. "
            "To allow, click https://mail-settings.google.com/mail/vf-%5BAN123%5D-abc")
    return mail(body=body, frm="Gmail Team <forwarding-noreply@google.com>",
                subject="(#123456789) Gmail Forwarding Confirmation - Receive Mail from me@gmail.com",
                msgid="<f1@google.com>", sign_domain=b"google.com")


def test_gmail_forwarding_waits_for_yes_then_askodox_confirms_or_shows_the_code(tmp_path):
    http = Http()
    s, fake = service(tmp_path, http=http)
    addr = s.address(USER, create=True)
    assert s.receive(_confirmation(), addr)["result"] == "forwarding_asked"
    assert not http.calls, "nothing is confirmed before the person's yes"
    assert "me@gmail.com" in fake.notes[0][2]
    assert s.status(USER)["forwarding"]["state"] == "asked"
    out = s.confirm_forwarding(USER, "yes")
    assert out["state"] == "confirmed" and out["gmail"] == "me@gmail.com"
    assert http.calls[0][1].startswith("https://mail-settings.google.com/mail/vf-")
    # a mail auto-forwarded by ANOTHER mailbox is someone else's: dropped
    other = mail(extra=b"X-Forwarded-For: thief@gmail.com " + addr.encode() + b"\r\n", msgid="<t1@hdfcbank.net>")
    assert s.receive(other, addr)["result"] == "other_mailbox"
    mine = mail(extra=b"X-Forwarded-For: me@gmail.com " + addr.encode() + b"\r\n", msgid="<t2@hdfcbank.net>")
    assert s.receive(mine, addr)["result"] == "money"


def test_click_failure_shows_the_code_and_unsigned_confirmation_is_ignored(tmp_path):
    s, _ = service(tmp_path, http=Http(ok=False))
    addr = s.address(USER, create=True)
    assert s.receive(_confirmation().replace(b"Confirmation code", b"Confirmation  code"), addr)["result"] == \
        "confirmation_not_signed"
    assert s.receive(_confirmation(), addr)["result"] == "forwarding_asked"
    out = s.confirm_forwarding(USER, "yes")
    assert out == {"state": "code_waiting", "gmail": "me@gmail.com", "code": "123456789"}
    assert s.mark_confirmed(USER)["state"] == "confirmed"


def test_masking_keeps_amounts_and_references_cuts_accounts():
    out = pm.mask_accounts("Rs.150000.00 debited from A/c 123456789012 to VPA x@y. UPI Ref No 532912345678. "
                           "Your account XX9876 and card ending 4321 and 98765432109")
    assert "150000.00" in out and "532912345678" in out
    assert "123456789012" not in out and "XX9012" in out and "XX9876" in out and "XX4321" in out
    assert "98765432109" not in out


def test_parse_money_reads_banks_both_ways():
    d = pm.parse_money("Alert", "Rs.30000.00 has been debited from account **1234 to VPA shop.x@okaxis SHOP X on "
                                "25-11-26. Your UPI transaction reference number is 532912345678.")
    assert d["direction"] == "out" and d["amount_paise"] == 3000000 and d["reference"] == "532912345678"
    c = pm.parse_money("", "Update! INR 25,000.00 deposited in HDFC Bank A/c XX1234 on 25-NOV-26 for NEFT Cr")
    assert c["direction"] == "in" and c["amount_paise"] == 2500000 and c["account_tail"] == "1234"


def test_bank_list_covers_every_bank_and_the_filter_only_banks():
    assert paymail_banks.bank_for("alerts.icicibank.com")["id"] == "icici"
    assert paymail_banks.bank_for("x.newbank.bank.in")["name"] == "NEWBANK Bank", "every RBI .bank.in domain"
    assert paymail_banks.org_domain("a.hdfc.bank.in") == "hdfc.bank.in" != paymail_banks.org_domain("icici.bank.in")
    assert paymail_banks.bank_for("loanapp.fin.in") is None and paymail_banks.bank_for("phonepe.com") is None
    assert len(paymail_banks.BANKS) >= 50
    q = paymail_banks.gmail_filter(["icici", "hdfc"])
    assert q.startswith("from:(") and "icicibank.com" in q and "hdfcbank.net" in q and "bank.in" in q
    assert "sbi.co.in" in paymail_banks.gmail_filter([])
    codes = {c for b in paymail_banks.public_list() for c in b["sms"]}
    assert {"HDFCBK", "ICICIB", "SBIINB", "AXISBK", "KOTAKB"} <= codes


def test_mailgun_signature_and_replay(tmp_path):
    now = time.time()
    sig = hmac.new(b"k", (f"{int(now)}" + "tok").encode(), hashlib.sha256).hexdigest()
    assert pm.mailgun_signature_ok("k", f"{int(now)}", "tok", sig, now)
    assert not pm.mailgun_signature_ok("k", f"{int(now)}", "tok", sig, now + 3600), "old calls refused"
    assert not pm.mailgun_signature_ok("", f"{int(now)}", "tok", sig, now), "no key = nothing accepted"
    s, _ = service(tmp_path)
    assert s.token_fresh("tok") and not s.token_fresh("tok")


# --------------------------------------------------------------------------------------------------- HTTP --
@pytest.fixture()
def api(monkeypatch, tmp_path):
    from server import app, container

    rate_limit.reset_for_tests()
    fake = Fake()
    svc = pm.PayMail(str(tmp_path / "h.db"), dnsfunc=dnsfunc, push=fake.push, notify=fake.notify)
    monkeypatch.setattr(container, "paymail", svc, raising=False)
    monkeypatch.setenv("MAILGUN_WEBHOOK_SIGNING_KEY", "sk")
    monkeypatch.setenv("ASKODOX_BANK_MAIL", "on")  # these tests are about bank mails switched ON
    secret = container.settings.session_token_secret
    return TestClient(app), svc, fake, lambda u: {"Authorization": f"Bearer {issue_token(u, secret)}"}


def test_bank_mails_switched_off_are_dropped_unread(api, monkeypatch):
    """Owner 2026-12-20: bank mails hidden for now -- a signed mail is taken (200) but never read or pushed."""
    client, svc, fake, auth = api
    addr = client.post("/api/me/paymail", json={}, headers=auth(USER)).json()["address"]
    monkeypatch.delenv("ASKODOX_BANK_MAIL", raising=False)
    assert pm.bank_mail_on() is False
    ts, tok = str(int(time.time())), "t-off"
    sig = hmac.new(b"sk", (ts + tok).encode(), hashlib.sha256).hexdigest()
    sent = client.post("/api/inbound/paymail/mime", data={"recipient": addr, "timestamp": ts, "token": tok,
                                                         "signature": sig, "body-mime": mail().decode()})
    assert sent.status_code == 200 and not fake.pushes
    assert client.get("/api/me/paymail/waiting", headers=auth(USER)).json()["ids"] == []
    monkeypatch.setenv("ASKODOX_BANK_MAIL", "on")
    assert client.get("/api/me/paymail/waiting", headers=auth(USER)).json()["ids"] == [], "nothing was kept"


def test_http_routes_end_to_end(api):
    client, svc, fake, auth = api
    assert client.get("/api/me/paymail").status_code == 401
    made = client.post("/api/me/paymail", json={}, headers=auth(USER)).json()
    addr = made["address"]
    ts, tok = str(int(time.time())), "t-1"
    sig = hmac.new(b"sk", (ts + tok).encode(), hashlib.sha256).hexdigest()
    bad = client.post("/api/inbound/paymail/mime", data={"recipient": addr, "timestamp": ts, "token": tok,
                                                        "signature": "x", "body-mime": mail().decode()})
    assert bad.status_code == 403 and not fake.pushes
    ok = client.post("/api/inbound/paymail/mime", data={"recipient": addr, "timestamp": ts, "token": tok,
                                                       "signature": sig, "body-mime": mail().decode()})
    assert ok.status_code == 200 and len(fake.pushes) == 1
    replay = client.post("/api/inbound/paymail/mime", data={"recipient": addr, "timestamp": ts, "token": tok,
                                                           "signature": sig, "body-mime": mail().decode()})
    assert replay.status_code == 403
    eid = fake.pushes[0][1]["id"]
    assert client.get("/api/me/paymail/waiting", headers=auth(USER)).json()["ids"] == [eid]
    taken = client.post(f"/api/me/paymail/events/{eid}/take", headers=auth(USER)).json()
    assert taken["amount_paise"] == 50000
    assert client.get("/api/me/paymail/waiting", headers=auth(USER)).json()["ids"] == []
    assert "icicibank.com" in client.post("/api/me/paymail/filter", json={"banks": ["icici"]},
                                          headers=auth(USER)).json()["query"]
    assert client.get("/api/me/paymail/banks", headers=auth(USER)).json()["banks"]
    assert client.post("/api/inbound/paymail/raw", content=b"x").status_code == 403
    assert client.delete("/api/me/paymail", headers=auth(USER)).json()["stopped"]
    assert client.get("/api/me/paymail", headers=auth(USER)).json()["address"] is None
