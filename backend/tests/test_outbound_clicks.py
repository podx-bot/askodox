"""Outbound taps to Amazon / Flipkart / insurance / other sites (owner 2026-12-11, docs/designs/outbound-clicks)."""
import io
from datetime import date, datetime, timedelta, timezone

from app.services import outbound_clicks as oc
from app.services.outbound_clicks import OutboundClicks, classify, clean_search, region, report_html, report_pdf

INSTALL = "a1b2c3d4e5f60718"
TODAY = date(2026, 12, 11)


def _svc(tmp_path):
    return OutboundClicks(str(tmp_path / "out.db"), "test-secret")


def _at(days_ago: int = 0, hour: int = 6) -> datetime:
    day = TODAY - timedelta(days=days_ago)
    return datetime(day.year, day.month, day.day, hour, tzinfo=timezone.utc)


def test_sites_are_named_from_the_host_and_app_links():
    assert classify("https://www.amazon.in/dp/B0ABC?tag=x")["site"] == "amazon"
    assert classify("https://amzn.to/3xyz")["partner"] is True
    assert classify("https://dl.flipkart.com/s/abc")["site"] == "flipkart"
    assert classify("https://www.policybazaar.com/term")["kind"] == "insurance_finance"
    assert classify("https://www.onlinesbi.sbi/")["site"] == "sbi"
    assert classify("https://shop.example.co.in/x")["site"] == "example.co.in"
    assert classify("intent://dp/B0#Intent;scheme=https;package=in.amazon.mShop.android.shopping;end")["site"] == \
        "amazon"
    assert classify("intent://x#Intent;S.browser_fallback_url=https%3A%2F%2Fwww.myntra.com%2Fx;end")["site"] == \
        "myntra"
    assert classify("flipkart://product/abc")["site"] == "flipkart"
    assert classify("https://www.google.com/maps/place/x")["kind"] == "maps"


def test_calls_payments_whatsapp_and_our_own_pages_are_not_counted():
    for url in ("tel:9876543210", "upi://pay?pa=x@ybl", "https://wa.me/919876543210", "sms:123",
                "https://askodox.com/go/af/1", "https://api.askodox.com/x", "http://192.168.1.1/", "", "javascript:x",
                "https://play.google.com/store/apps/details?id=x", "phonepe://pay"):
        assert classify(url) is None, url


def test_private_and_sensitive_searches_are_dropped():
    assert clean_search("  Redmi   Note 13 ") == "redmi note 13"
    for words in ("call 9876543210", "abc@gmail.com", "ABCDE1234F", "AP16 CD 1234", "medicine for diabetes",
                  "pregnancy test kit", "loan default help", "గర్భ పరీక్ష", "cibil score"):
        assert clean_search(words) == "", words


def test_region_keeps_town_and_state_but_never_a_door_number():
    assert region("Vuyyuru, Krishna, Andhra Pradesh") == ("Andhra Pradesh", "Vuyyuru")
    assert region("Hyderabad") == ("Telangana", "Hyderabad")
    assert region("12-3/4, Gandhi Road, Vijayawada")[1] == ""
    assert region("") == ("", "")


def test_record_counts_hashes_the_install_and_drops_quick_repeats(tmp_path):
    svc = _svc(tmp_path)
    first = svc.record("https://www.amazon.in/dp/1", source="result_card", category="Mobiles", search="redmi",
                       place="Vuyyuru, Andhra Pradesh", install_id=INSTALL, clock=100.0)
    assert first == {"counted": True, "site": "amazon", "kind": "shopping"}
    assert svc.record("https://www.amazon.in/dp/2", install_id=INSTALL, clock=105.0)["reason"] == "duplicate"
    assert svc.record("https://www.amazon.in/dp/2", install_id=INSTALL, clock=120.0)["counted"] is True
    assert svc.record("tel:123", install_id=INSTALL)["counted"] is False
    import sqlite3

    rows = sqlite3.connect(svc.db_path).execute("SELECT visitor, category, search, state, city, domain "
                                                "FROM outbound_clicks").fetchall()
    assert len(rows) == 2
    visitor, category, search, state, city, domain = rows[0]
    assert INSTALL not in visitor and len(visitor) == 20 and visitor == svc.visitor_of(INSTALL)
    assert (category, search, state, city, domain) == ("mobiles", "redmi", "Andhra Pradesh", "Vuyyuru", "amazon.in")
    assert "dp" not in str(rows)  # never the path or the product


def test_a_tap_without_an_install_id_counts_but_not_as_a_user(tmp_path):
    svc = _svc(tmp_path)
    svc.record("https://www.flipkart.com/x", now=_at(), clock=1.0)
    svc.record("https://www.flipkart.com/x", now=_at(), clock=2.0)  # no visitor -> no de-duplication
    stats = svc.stats(1, today=TODAY)
    assert stats["totals"]["taps"] == 2 and stats["totals"]["visitors"] == 0


def _fill(svc):
    clock = [0.0]

    def tap(url, install, days_ago=0, team=False, **kw):
        clock[0] += 60
        return svc.record(url, install_id=install, team=team, now=_at(days_ago), clock=clock[0], **kw)

    for n in range(4):
        tap("https://www.amazon.in/a", f"install000{n}", category="mobiles", search="redmi note",
            place="Vuyyuru, Andhra Pradesh")
    tap("https://www.flipkart.com/b", "install0001", category="shoes", search="sparx shoes")
    tap("https://www.policybazaar.com/", "install0002", category="insurance", days_ago=1)
    tap("https://www.amazon.in/a", "staffphone1", team=True)
    tap("https://www.amazon.in/a", "install0009", days_ago=10)  # earlier period
    return tap


def test_stats_per_site_category_search_and_day(tmp_path):
    svc = _svc(tmp_path)
    _fill(svc)
    d = svc.stats(7, today=TODAY)
    assert d["totals"]["taps"] == 6 and d["totals"]["visitors"] == 4
    assert d["team_taps"] == 1  # staff tap kept apart
    assert d["sites"][0]["site"] == "amazon" and d["sites"][0]["taps"] == 4 and d["sites"][0]["visitors"] == 4
    assert d["sites"][0]["top_category"] == "mobiles"
    assert {c["key"] for c in d["categories"]} == {"mobiles", "shoes", "insurance"}
    assert [s["key"] for s in d["searches"]] == ["redmi note"]  # "sparx shoes": only 1 person -> hidden
    assert d["states"][0]["key"] == "Andhra Pradesh"
    assert d["cities"] == []  # Vuyyuru: 4 people < 5
    assert [r["day"] for r in d["daily"]] == ["2026-12-10", "2026-12-11"]
    assert d["growth_pct"] is None  # earlier period had fewer than 100 taps
    assert d["totals"]["new_visitors"] == 4
    only_ins = svc.stats(7, kind="insurance_finance", today=TODAY)
    assert only_ins["totals"]["taps"] == 1 and only_ins["sites"][0]["site"] == "policybazaar"


def test_growth_shows_only_with_a_real_base(tmp_path):
    assert oc._pct(150, 100) == 50.0 and oc._pct(150, 99) is None


def test_partner_report_has_totals_only_and_says_purchases_are_unknown(tmp_path):
    svc = _svc(tmp_path)
    _fill(svc)
    rep = svc.report("amazon", 7, today=TODAY)
    assert rep["totals"]["taps"] == 4 and rep["title"] == "ASKODOX traffic to Amazon"
    assert any("Purchases: not measured" in x for x in rep["not_measured"])
    html = report_html(rep)
    assert "install000" not in html and svc.visitor_of("install0001") not in html and "Purchases" in html
    pdf = report_pdf(rep)
    assert pdf.startswith(b"%PDF-1.4") and pdf.rstrip().endswith(b"%%EOF")
    from pypdf import PdfReader

    text = "".join(page.extract_text() for page in PdfReader(io.BytesIO(pdf)).pages)
    assert "ASKODOX traffic to Amazon" in text and "redmi note" in text and "not measured" in text
    assert "staffphone" not in text


def test_report_pdf_survives_many_rows_and_odd_characters(tmp_path):
    svc = _svc(tmp_path)
    for n in range(80):
        svc.record(f"https://shop{n}-store.in/(x)", install_id=f"install{n:04d}", now=_at(n % 30), clock=n * 20.0)
    rep = svc.report("", 30, today=TODAY)
    rep["title"] = "Traffic (₹ test) \\ ok"
    from pypdf import PdfReader

    reader = PdfReader(io.BytesIO(report_pdf(rep)))
    assert len(reader.pages) >= 2 and "Rs." in reader.pages[0].extract_text()


def test_purge_rolls_up_then_drops_raw_rows(tmp_path):
    svc = _svc(tmp_path)
    svc.record("https://www.amazon.in/a", install_id="install0001", now=_at(100), clock=1.0)
    svc.record("https://www.amazon.in/a", install_id="install0002", now=_at(2), clock=2.0)
    out = svc.purge(today=TODAY)
    assert out["raw_removed"] == 1
    import sqlite3

    conn = sqlite3.connect(svc.db_path)
    assert conn.execute("SELECT COUNT(*) FROM outbound_clicks").fetchone()[0] == 1
    daily = conn.execute("SELECT * FROM outbound_daily").fetchall()
    assert len(daily) == 2
    cols = [c[1] for c in conn.execute("PRAGMA table_info(outbound_daily)")]
    assert "visitor" not in cols and "search" not in cols
    assert svc.purge(today=TODAY + timedelta(days=500))["daily_removed"] == 2


def test_retention_notice_matches_the_code():
    from app.services import data_notices

    row = next(r for r in data_notices.RETENTION if r["id"] == "outbound_taps")
    assert row["days"] == oc.RAW_DAYS and "400" in row["en"] and "400" in row["te"]


def test_click_route_counts_guests_and_marks_signed_in(monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    client = TestClient(app)
    guest = client.post("/api/out/click", json={"url": "https://www.meesho.com/x", "source": "reply_chip",
                                                "install_id": "routetest0001"})
    assert guest.status_code == 200 and guest.json()["counted"] is True, guest.text
    auth = {"Authorization": f"Bearer {issue_token('app-phone-9222222222', container.settings.session_token_secret)}"}
    signed = client.post("/api/out/click", json={"url": "https://www.nykaa.com/x", "install_id": "routetest0002"},
                         headers=auth)
    assert signed.status_code == 200 and signed.json()["site"] == "nykaa", signed.text
    assert client.post("/api/out/click", json={"url": "tel:123"}).json()["counted"] is False


def test_staff_routes_need_a_staff_sign_in():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    for path in ("/admin/cc/outbound", "/admin/cc/outbound/report?site=amazon"):
        assert client.get(path).status_code in (401, 403), path


def test_console_has_the_page_and_the_nav_entry():
    from app.api.routes import admin_console, admin_console_nav

    assert "async function outbound()" in admin_console.PAGE and "pagefeedback,outbound," in admin_console.PAGE
    ids = [v["id"] for s in admin_console_nav.NAV for c in s["cats"] for v in c["items"]]
    assert "outbound" in ids
