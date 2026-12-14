"""QR print, piece 2 = web (owner 2026-12-13; design docs/designs/qr-print section 15.7 / 15.8).

A customer WITHOUT the app scans the shop's QR, sends files on plain no-script pages, sees the server's total, sends
the order and pays the OWNER's own UPI the exact amount (paise make it theirs) -- ASKODOX never holds the money. The
shop's computer page pairs by a code and prints. Everything is 404 while print.enabled is off."""
import io
import os
import re
import uuid
from pathlib import Path

import pytest

from app.services import pos_print

KEY = "k" * 40
ROOT = Path(__file__).resolve().parents[2]


def _pdf(pages=3) -> bytes:
    from pypdf import PdfWriter

    w = PdfWriter()
    for _ in range(pages):
        w.add_blank_page(width=595, height=842)
    out = io.BytesIO()
    w.write(out)
    return out.getvalue()


@pytest.fixture()
def web(monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.routes.command_center import command_center
    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    monkeypatch.setenv("ASKODOX_FIELD_KEY", KEY)
    rate_limit.reset_for_tests()
    for name in ("pos_store", "pos_frontdesk", "pos_bills", "shop_links", "pos_print"):
        monkeypatch.setattr(container, name, None, raising=False)
    cc = command_center(container)
    client = TestClient(app)
    auth = lambda u: {"Authorization": f"Bearer {issue_token(u, container.settings.session_token_secret)}"}  # noqa: E731
    owner = f"app-phone-96{uuid.uuid4().int % 10**8:08d}"
    biz = client.post("/api/pos/businesses", headers=auth(owner),
                      json={"name": "Web Xerox", "state_code": "36", "template": "stationery"}).json()["id"]
    slug = "webx-" + uuid.uuid4().hex[:8]
    assert client.put(f"/api/pos/businesses/{biz}/link", headers=auth(owner), json={"slug": slug}).status_code == 200
    cc.set_flag(pos_print.FLAG, True, "test:print")
    assert client.post("/api/me/payment-methods", headers=auth(owner),
                       json={"kind": "upi", "upi_id": "webx@ybl", "payee_name": "Web Xerox"}).status_code == 200
    saved = client.put(f"/api/pos/businesses/{biz}/print/rates", headers=auth(owner),
                       json={"rows": [{"colour": "bw", "sides": 1, "size": "A4", "price_paise": 200},
                                      {"colour": "colour", "sides": 1, "size": "A4", "price_paise": 1000}]})
    assert saved.status_code == 200, saved.text
    yield client, cc, container, biz, slug, owner, auth
    cc.set_flag(pos_print.FLAG, False, "test:print")
    pos_print.register(None)


def _conn(container):
    return container.pos_print.store._connect()


def _upload(client, slug, data=None, name="notes.pdf", website=""):
    return client.post(f"/s/{slug}/print?lang=te", files={"file": (name, data or _pdf(3), "application/pdf")},
                       data={"website": website}, follow_redirects=False)


def _draft_of(response, slug):
    m = re.match(rf"^/s/{slug}/print/([A-Za-z0-9_-]+)\?lang=te$", response.headers["location"])
    assert m, response.headers.get("location")
    return m.group(1)


def _fid(container, draft):
    with _conn(container) as conn:
        return conn.execute("SELECT id FROM pos_print_files WHERE draft_token = ? ORDER BY position", (draft,)).fetchall()


def test_flag_off_every_print_page_is_404(web):
    client, cc, container, biz, slug, owner, auth = web
    cc.set_flag(pos_print.FLAG, False, "test:print")
    assert client.get(f"/s/{slug}/print").status_code == 404
    assert _upload(client, slug).status_code == 404
    assert client.get(f"/s/{slug}/print/abcdefghijklmnopqrstuv").status_code == 404
    assert client.get("/print").status_code == 404
    assert client.get("/print/static/desk.js").status_code == 404
    assert "📄" not in client.get(f"/s/{slug}").text, "no print button while the flag is off"
    cc.set_flag(pos_print.FLAG, True, "test:print")
    assert "/s/" + slug + "/print" in client.get(f"/s/{slug}").text, "print shop with rates + UPI: the big button"


def test_start_page_no_script_note_and_language(web):
    client, cc, container, biz, slug, owner, auth = web
    page = client.get(f"/s/{slug}/print")
    assert page.status_code == 200
    assert "<script" not in page.text.lower()
    assert "script-src 'none'" in page.headers["content-security-policy"]
    assert 'name="website"' in page.text and 'type="file"' in page.text and 'enctype="multipart/form-data"' in page.text
    assert "PhonePe" in page.text and "Google Lens" in page.text
    assert "AI చదవదు" in page.text, "the data note (15.11)"
    assert "Google Lens" in client.get(f"/s/{slug}/print?lang=en").text
    assert 'lang="hi"' in client.get(f"/s/{slug}/print", headers={"Accept-Language": "hi-IN,hi;q=0.9"}).text
    assert 'lang="en"' in client.get(f"/s/{slug}/print?lang=en").text


def test_honeypot_drops_the_file(web):
    client, cc, container, biz, slug, owner, auth = web
    with _conn(container) as conn:
        before = conn.execute("SELECT COUNT(*) FROM pos_print_files WHERE business_id = ?", (biz,)).fetchone()[0]
    bot = _upload(client, slug, website="http://spam")
    assert bot.status_code == 200 and "location" not in bot.headers
    with _conn(container) as conn:
        after = conn.execute("SELECT COUNT(*) FROM pos_print_files WHERE business_id = ? AND deleted_at IS NULL",
                             (biz,)).fetchone()[0]
    assert after == before


def test_upload_review_quote_send_pay_box_and_said_paid(web):
    client, cc, container, biz, slug, owner, auth = web
    first = _upload(client, slug, _pdf(3))
    assert first.status_code == 303
    draft = _draft_of(first, slug)
    review = client.get(f"/s/{slug}/print/{draft}?lang=te")
    assert review.status_code == 200 and "<script" not in review.text.lower()
    assert "script-src 'none'" in review.headers["content-security-policy"]
    assert "₹6" in review.text, "3 pages x ₹2 = the server's total"
    more = client.post(f"/s/{slug}/print/{draft}/file?lang=te", files={"file": ("b.pdf", _pdf(1), "application/pdf")},
                       follow_redirects=False)
    assert more.status_code == 303
    a, b = [r["id"] for r in _fid(container, draft)]
    form = {f"range_{a}": "1-2", f"copies_{a}": "2", f"colour_{a}": "bw", f"sides_{a}": "1", f"size_{a}": "A4",
            f"range_{b}": "", f"copies_{b}": "1", f"colour_{b}": "colour", f"sides_{b}": "1", f"size_{b}": "A4"}
    quoted = client.post(f"/s/{slug}/print/{draft}?lang=te", data={**form, "do": "quote"})
    assert quoted.status_code == 200 and 'name="seen_total" value="1800"' in quoted.text, "4 x ₹2 + 1 x ₹10"
    missing = client.post(f"/s/{slug}/print/{draft}?lang=te", data={**form, "do": "send", "seen_total": "1800"})
    assert "షాప్‌లో ఉన్నారా" in missing.text, "in the shop? must be answered"
    stale = client.post(f"/s/{slug}/print/{draft}?lang=te", follow_redirects=False,
                        data={**form, "do": "send", "seen_total": "999", "here": "no", "name": "Ravi", "phone": "9876512345"})
    assert stale.status_code == 200 and "మొత్తం మారింది" in stale.text and 'value="1800"' in stale.text
    sent = client.post(f"/s/{slug}/print/{draft}?lang=te", follow_redirects=False,
                       data={**form, "do": "send", "seen_total": "1800", "here": "no", "name": "Ravi", "phone": "9876512345"})
    assert sent.status_code == 303
    order_url = sent.headers["location"]
    assert re.match(rf"^/s/{slug}/o/[A-Za-z0-9_-]{{16,}}\?lang=te$", order_url)
    again = client.post(f"/s/{slug}/print/{draft}?lang=te", follow_redirects=False,
                        data={**form, "do": "send", "seen_total": "1800", "here": "no", "name": "Ravi", "phone": "9876512345"})
    assert again.status_code == 303 and again.headers["location"] == order_url, "a second send opens the same order"
    assert client.get(f"/s/{slug}/print/{draft}", follow_redirects=False).headers["location"] == order_url
    with _conn(container) as conn:
        orders = conn.execute("SELECT id FROM pos_desk_orders WHERE business_id = ? AND client_txn_id = ?",
                              (biz, f"print-{draft}")).fetchall()
        assert len(orders) == 1
        order_id = orders[0]["id"]
    page = client.get(order_url)
    assert page.status_code == 200 and "<script" not in page.text.lower()
    assert "script-src 'none'" in page.headers["content-security-policy"]
    with _conn(container) as conn:
        req = conn.execute("SELECT r.amount_paise, r.upi_id FROM pos_print_jobs j JOIN pos_payment_requests r"
                           " ON r.id = j.request_id WHERE j.order_id = ?", (order_id,)).fetchone()
    assert req is not None and req["amount_paise"] > 1800 and req["amount_paise"] % 100 != 0
    exact = f"₹{req['amount_paise'] / 100:,.2f}"
    assert exact in page.text, "the exact amount with paise from the collect request"
    assert "upi://pay" in page.text and "webx@ybl" in page.text and "ASKODOX" in page.text
    assert f"am={req['amount_paise'] / 100:.2f}" in page.text.replace("&amp;", "&"), "the UPI link carries that amount"
    assert client.get(order_url).text.count("upi://pay") == 1, "one request per order (opening again reuses it)"
    paid = client.post(order_url.replace("?lang=te", "/paid?lang=te"), follow_redirects=False)
    assert paid.status_code == 303
    with _conn(container) as conn:
        said = conn.execute("SELECT customer_said_paid_at FROM pos_print_jobs WHERE order_id = ?", (order_id,)).fetchone()[0]
    assert said
    assert "షాప్ తన UPI లో చూసి" in client.get(order_url).text


def test_counter_order_has_no_pay_box(web):
    client, cc, container, biz, slug, owner, auth = web
    draft = _draft_of(_upload(client, slug, _pdf(1)), slug)
    (fid,) = [r["id"] for r in _fid(container, draft)]
    sent = client.post(f"/s/{slug}/print/{draft}?lang=te", follow_redirects=False,
                       data={"do": "send", "seen_total": "200", "here": "yes", "name": "Sita", "phone": "9876512346",
                             f"copies_{fid}": "1"})
    assert sent.status_code == 303
    page = client.get(sent.headers["location"]).text
    assert "upi://pay" not in page and "కౌంటర్‌లో కట్టండి" in page


def test_stop_deletes_the_files(web):
    client, cc, container, biz, slug, owner, auth = web
    draft = _draft_of(_upload(client, slug, _pdf(2)), slug)
    with _conn(container) as conn:
        path = conn.execute("SELECT path FROM pos_print_files WHERE draft_token = ?", (draft,)).fetchone()["path"]
    assert os.path.exists(path)
    stopped = client.post(f"/s/{slug}/print/{draft}?lang=te", data={"do": "stop"})
    assert stopped.status_code == 200 and "తీసేశాం" in stopped.text
    assert not os.path.exists(path)
    with _conn(container) as conn:
        assert conn.execute("SELECT deleted_at FROM pos_print_files WHERE draft_token = ?", (draft,)).fetchone()[0]
    assert client.get(f"/s/{slug}/print/{draft}").status_code == 404


def test_desk_page_and_script_with_csp(web):
    client, cc, container, biz, slug, owner, auth = web
    page = client.get("/print")
    csp = "default-src 'self'; script-src 'self'; frame-src 'self' blob:; object-src 'self' blob:"
    assert page.status_code == 200 and page.headers["content-security-policy"] == csp
    assert '<script src="/print/static/desk.js"' in page.text and "http" not in page.text.split("<body>")[0].replace(
        'http-equiv', ''), "no outside script / font"
    js = client.get("/print/static/desk.js")
    assert js.status_code == 200 and js.headers["content-type"].startswith("application/javascript")
    assert js.headers["content-security-policy"] == csp
    for needle in ("/print/api/start", "/print/api/me", "wait=", "/claim", "file.pdf", "auto_ok === true", ".print()",
                   "ప్రింట్ అయింది", "క్యాష్ తీసుకున్నాం", "UPI తీసుకున్నాం", "Downloads లో తీసేయండి",
                   "కలర్ / రెండు వైపులా ప్రింటర్‌లో ఎంచుకోండి"):
        assert needle in js.text, needle
    assert client.get("/print/static/desk.css").status_code == 200
    assert client.get("/print/static/other.js").status_code == 404


def test_caddyfile_proxies_print_with_body_limit():
    caddy = (ROOT / "website/server/Caddyfile").read_text(encoding="utf-8")
    assert "@askodox_print_desk path /print /print/*" in caddy
    assert "^/s/[^/]+/print(/.*)?$" in caddy
    assert caddy.count("max_size 26MB") >= 2
    block = caddy.split("handle @askodox_print_desk {", 1)[1].split("\n\t}", 1)[0]
    assert "frame-src 'self' blob:" in block and "reverse_proxy" in block
