"""QR print, piece 1 = server (owner 2026-12-13; design docs/designs/qr-print section 15).

A customer sends files, the total comes from the real bill engine, the money goes to the OWNER's own UPI (ASKODOX never
holds it), a payment notice only makes the job ready to print, the owner's confirmation makes ONE bill, the files go
on time. Auto print only on gateway-verified money (owner 2026-12-14) -- never set in piece 1."""
import io
import os
import uuid
from datetime import datetime, timedelta, timezone

import pytest

from app.services import pos_print
from app.services.pos_frontdesk import QR_PREFIX, PosFrontDesk
from app.services.pos_payment_alerts import PosPaymentAlerts
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000701"
CASHIER = "app-phone-9400000702"
CUSTOMER = "app-phone-9876500001"
OTHER = "app-phone-9876500002"
T0 = datetime(2026, 12, 14, 6, 0, tzinfo=timezone.utc)
KEY = "k" * 40


def _pdf(pages=3, password=None, size=(595, 842)) -> bytes:
    from pypdf import PdfWriter

    w = PdfWriter()
    for _ in range(pages):
        w.add_blank_page(width=size[0], height=size[1])
    if password is not None:
        w.encrypt(user_password=password, owner_password="owner-pass")
    out = io.BytesIO()
    w.write(out)
    return out.getvalue()


def _jpg(w=1200, h=800) -> bytes:
    from PIL import Image

    out = io.BytesIO()
    Image.new("RGB", (w, h), (200, 30, 30)).save(out, "JPEG")
    return out.getvalue()


@pytest.fixture()
def env(tmp_path, monkeypatch):
    monkeypatch.setenv("ASKODOX_FIELD_KEY", KEY)
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    rest = PosRestaurant(store)
    pushes = []
    notify = lambda u, t, b, r, k, *rest_: pushes.append((u, t, b, r, k))  # noqa: E731
    desk = PosFrontDesk(store, rest, notify=notify)
    alerts = PosPaymentAlerts(store, notify=notify)
    alerts._collect_method = lambda conn, biz: {"upi_id": "sai@okhdfcbank", "payee_name": "Sai Xerox"}
    alerts._now = lambda: now[0]
    engine = pos_print.PosPrint(store, desk=lambda: desk, collect=lambda: alerts, notify=notify,
                                files_dir=str(tmp_path / "pf"), session_secret="s" * 40, clock=lambda: now[0])
    pos_print.register(engine)
    desk.printer = engine
    biz = store.create_business(OWNER, {"name": "Sai Xerox", "state_code": "37"})["id"]
    store.set_member(biz, OWNER, "9400000702", "cashier")
    engine.save_rates(biz, OWNER, [{"colour": "bw", "sides": 1, "size": "A4", "price_paise": 200},
                                   {"colour": "colour", "sides": 1, "size": "A4", "price_paise": 1000},
                                   {"colour": "bw", "sides": 2, "size": "A4", "price_paise": 150},
                                   {"colour": "colour", "sides": 1, "size": "4x6", "price_paise": 1500}])
    yield store, desk, alerts, engine, biz, now, pushes, tmp_path
    pos_print.register(None)


def _place(desk, biz, block, txn=None, user=CUSTOMER):
    return desk.place(user, f"{QR_PREFIX}{biz}", {"items": [], "print": block,
                                                  "client_txn_id": txn or "prt-" + uuid.uuid4().hex[:10]})


# ------------------------------------------------------------------------------------------------- rates
def test_rates_parse_te_hi_en_and_unparsed_shown():
    got = pos_print.parse_rates("B&W 2, colour 10, రెండు వైపులా 1.50, A3 4, ఏదో మాట")
    rows = {pos_print.spec_key(r["colour"], r["sides"], r["size"]): r["price_paise"] for r in got["rows"]}
    assert rows == {"bw:1:A4": 200, "colour:1:A4": 1000, "bw:2:A4": 150, "bw:1:A3": 400}
    assert got["unparsed"] == ["ఏదో మాట"]
    hi = pos_print.parse_rates("कलर 12, ब्लैक एंड व्हाइट 3")
    assert {(r["colour"], r["price_paise"]) for r in hi["rows"]} == {("colour", 1200), ("bw", 300)}
    te = pos_print.parse_rates("కలర్ ప్రింట్ 10 రూపాయలు, జిరాక్స్ 2")
    assert {(r["colour"], r["price_paise"]) for r in te["rows"]} == {("colour", 1000), ("bw", 200)}
    assert pos_print.parse_rates("both sides 3 GST తో")["with_gst"] is True
    assert pos_print.parse_rates("colour")["unparsed"] == ["colour"], "no price = shown back, never guessed"


def test_suggestion_only_with_three_other_shops_and_rounded(env):
    """Owner 2026-12-17: one shop's rate is its secret -- an estimate needs 3+ shops, averaged and rounded."""
    store, desk, alerts, engine, biz, now, pushes, _ = env
    assert engine.rates(biz, OWNER)["suggestions"] == {}
    for i, price in enumerate((300, 500, 450)):
        other = store.create_business(f"app-phone-94000007{10 + i}", {"name": f"Shop {i}", "state_code": "37"})["id"]
        engine.save_rates(other, f"app-phone-94000007{10 + i}", [{"colour": "bw", "sides": 1, "size": "A4", "price_paise": price}])
        tips = engine.rates(biz, OWNER)["suggestions"]
        assert ("bw:1:A4" in tips) is (i == 2), "an estimate only once 3+ other shops have that spec"
    assert engine.rates(biz, OWNER)["suggestions"]["bw:1:A4"] == 400, "the average (4.17) rounded to 50 paise"


def test_save_answers_and_gst_asked_once_for_registered(env):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    assert engine.save_rates(biz, OWNER, [{"price_paise": 300}], answer="no")["saved"] is False
    gst_shop = store.create_business("app-phone-9400000720", {"name": "GST Xerox", "registration_type": "regular",
                                                              "gstin": "29AAGCB7383J1Z4", "state_code": "29"})
    with pytest.raises(PosError) as e:
        engine.save_rates(gst_shop["id"], "app-phone-9400000720", [{"price_paise": 300}])
    assert e.value.code == "gst_needed"
    out = engine.save_rates(gst_shop["id"], "app-phone-9400000720", [{"price_paise": 300}], gst_bp=1800)
    assert out["rates"][0]["rate_bp"] == 1800 and out["rates"][0]["price_includes_tax"] is False
    with pytest.raises(PosError):  # cashier has no products permission
        engine.save_rates(biz, CASHIER, [{"price_paise": 300}])


def test_menu_hides_rate_items_from_buyers(env):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    store.add_product(biz, OWNER, {"name": "Pen", "unit": "pcs", "price_paise": 1000})
    seen = desk.resolve(f"{QR_PREFIX}{biz}", CUSTOMER)
    assert [m["name"] for m in seen["menu"]] == ["Pen"]
    with store._connect() as conn:
        assert [m["name"] for m in desk._menu(conn, biz)] == ["Pen"]
        assert len(desk._menu(conn, biz, everything=True)) == 5
        assert len(desk._menu(conn, biz, everything=True, print_items=False)) == 1
    assert all("print" not in s.get("matched", [""])[0].lower() for s in desk._shops_selling("print", 5))
    rate = engine.rates(biz, OWNER)["rates"][0]["product_id"]
    with pytest.raises(PosError):  # never orderable from a menu
        desk.place(CUSTOMER, f"{QR_PREFIX}{biz}", {"items": [{"product_id": rate, "qty": 1}], "client_txn_id": "menu-rate-1"})


# ------------------------------------------------------------------------------------------------- files
def test_upload_counts_pages_and_refuses_bad_files(env):
    store, desk, alerts, engine, biz, now, pushes, tmp = env
    up = engine.upload_bytes(biz, CUSTOMER, "notes.pdf", _pdf(4))
    assert up["kind"] == "pdf" and up["pages"] == 4 and up["url"].endswith("pages=4&kind=pdf")
    raw = open(os.path.join(str(tmp / "pf"), biz.replace("-", ""), up["token"] + ".bin"), "rb").read()
    assert raw.startswith(b"AXP1") and b"%PDF" not in raw, "never plain on disk"
    assert engine.upload_bytes(biz, CUSTOMER, "a.jpg", _jpg(), draft=up["draft"])["pages"] == 1
    assert engine.upload_bytes(biz, CUSTOMER, "a.docx", b"PK\x03\x04xx", draft=up["draft"])["kind"] == "other"
    assert engine.upload_bytes(biz, CUSTOMER, "open.pdf", _pdf(2, password=""))["pages"] == 2, "empty password opens"
    for name, data, code in (("p.pdf", _pdf(1, password="1234"), "password"), ("b.pdf", b"%PDF-1.4 garbage", "broken"),
                             ("x.heic", b"\x00\x00\x00\x18ftypheic" + b"0" * 30, "heic"), ("a.exe", b"MZ" + b"0" * 40, "kind"),
                             ("big.pdf", b"%PDF" + b"0" * (pos_print.MAX_FILE_BYTES + 10), "too_big")):
        with pytest.raises(PosError) as e:
            engine.upload_bytes(biz, CUSTOMER, name, data)
        assert e.value.code == code, name
    left = [f for f in os.listdir(os.path.join(str(tmp / "pf"), biz.replace("-", "")))]
    assert len(left) == 4, "refused files never stay on disk"


def test_eleven_files_refused(env):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    draft = ""
    for i in range(pos_print.MAX_FILES):
        draft = engine.upload_bytes(biz, CUSTOMER, f"{i}.pdf", _pdf(1), draft=draft)["draft"]
    with pytest.raises(PosError) as e:
        engine.upload_bytes(biz, CUSTOMER, "11.pdf", _pdf(1), draft=draft)
    assert e.value.code == "too_many_files"
    with pytest.raises(PosError):  # someone else's draft
        engine.upload_bytes(biz, OTHER, "x.pdf", _pdf(1), draft=draft)


def test_no_key_is_503(env, monkeypatch):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    monkeypatch.delenv("ASKODOX_FIELD_KEY", raising=False)
    monkeypatch.delenv("ASKODOX_SECRETS_KEY", raising=False)
    with pytest.raises(PosError) as e:
        engine.upload_bytes(biz, CUSTOMER, "a.pdf", _pdf(1))
    assert e.value.status == 503 and e.value.code == "print_not_ready"


def test_ranges():
    assert pos_print.parse_range("1-3, 7", 10) == [1, 2, 3, 7]
    assert pos_print.parse_range("అన్నీ", 3) == [1, 2, 3] and pos_print.parse_range("", 2) == [1, 2]
    for bad in ("5-2", "11", "x"):
        with pytest.raises(PosError):
            pos_print.parse_range(bad, 10)


# ------------------------------------------------------------------------------------------------- quote / place / money
def test_quote_equals_bill_and_place_pay_first_flow(env):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    a = engine.upload_bytes(biz, CUSTOMER, "a.pdf", _pdf(5))
    b = engine.upload_bytes(biz, CUSTOMER, "b.jpg", _jpg(), draft=a["draft"])
    block = {"draft": a["draft"], "files": [{"token": a["token"], "range": "1-3", "copies": 2},
                                            {"token": b["token"], "colour": "colour", "size": "4x6"}]}
    q = engine.quote(biz, CUSTOMER, block)
    assert q["printed_pages"] == 7 and q["total_paise"] == 6 * 200 + 1500 and q["pay"] == "first"
    order = _place(desk, biz, {**block, "seen_total": q["total_paise"]})
    assert order["print"]["token"] == 1 and order["token"] == 1 and order["print"]["total_paise"] == q["total_paise"]
    assert order["stage"] == "accepted", "auto-accepted: never the new-buyer cash ask"
    assert order["stage_text"]["te"] == "షాప్ తీసుకుంది · డబ్బు కట్టండి"
    assert not any("క్యాష్" in p[1] for p in pushes)
    assert {i["qty"] for i in order["items"]} == {6.0, 1.0}
    with pytest.raises(PosError) as e:  # not ready: no money / print ok yet
        engine.claim(biz, CASHIER, order["id"])
    assert e.value.code == "not_ready"
    pay = engine.pay(CUSTOMER, order["id"])
    assert pay["amount_paise"] > q["total_paise"] and pay["amount_paise"] % 100 != 0 and pay["upi_link"].startswith("upi://")
    assert engine.pay(CUSTOMER, order["id"])["request_id"] == pay["request_id"], "one request per order"
    with store._tx() as conn:
        alerts._match_request(conn, biz, "ppe_print_1", pay["amount_paise"])
    seen = desk.view_mine(CUSTOMER, order["id"])
    assert seen["print"]["ready_to_print"] and seen["print"]["paid_notice"] and seen["invoice"] is None, "matched = ready, never billed"
    assert any(p[4].startswith(f"print:{order['id']}:ready") for p in pushes)
    claimed = engine.claim(biz, CASHIER, order["id"])
    assert claimed["stage"] == "preparing"
    with pytest.raises(PosError) as e:
        engine.claim(biz, OWNER, order["id"])
    assert e.value.code == "already_claimed"
    pdf = engine.build_pdf(biz, order["id"])
    from pypdf import PdfReader

    assert len(PdfReader(io.BytesIO(pdf)).pages) == 7
    engine.printed(biz, CASHIER, order["id"])
    alerts.decide_request(biz, OWNER, pay["request_id"], "confirm")
    done = desk.view_mine(CUSTOMER, order["id"])
    assert done["invoice"]["total_paise"] == q["total_paise"], "quote == bill"
    assert done["invoice"]["balance_paise"] == 0 and done["stage"] in ("handed", "done")
    with store._connect() as conn:
        bills = conn.execute("SELECT COUNT(*) FROM pos_invoices WHERE business_id = ?", (biz,)).fetchone()[0]
        payment = conn.execute("SELECT method, reference FROM pos_payments WHERE business_id = ?", (biz,)).fetchall()
    assert bills == 1 and [p["method"] for p in payment] == ["upi"] and payment[0]["reference"] == pay["request_id"]
    with pytest.raises(PosError) as e:  # a second money record never makes a second bill
        engine.confirm_money(biz, OWNER, order["id"], "cash")
    assert e.value.code == "paid_twice"
    with pytest.raises(PosError) as e:
        alerts.decide_request(biz, OWNER, pay["request_id"], "reopen")
    assert e.value.code == "billed"


def test_collect_paise_unique_among_open_requests(env):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    amounts = set()
    for i in range(3):
        up = engine.upload_bytes(biz, f"app-phone-98765000{10 + i}", "a.pdf", _pdf(1))
        order = _place(desk, biz, {"draft": up["draft"], "files": [{"token": up["token"]}]}, user=f"app-phone-98765000{10 + i}")
        amounts.add(engine.pay(f"app-phone-98765000{10 + i}", order["id"])["amount_paise"])
    assert len(amounts) == 3 and all(a % 100 for a in amounts) and all(200 < a < 300 for a in amounts)


def test_counter_mode_other_files_and_said_paid(env):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    up = engine.upload_bytes(biz, CUSTOMER, "f.docx", b"PK\x03\x04zz")
    with pytest.raises(PosError):  # an office file needs its page count told
        engine.quote(biz, CUSTOMER, {"draft": up["draft"], "files": [{"token": up["token"]}]})
    order = _place(desk, biz, {"draft": up["draft"], "files": [{"token": up["token"], "pages": 3}], "pay": "first"})
    assert order["print"]["pay_mode"] == "counter" and order["stage_text"]["te"] == "షాప్‌లో ప్రింట్ చేస్తారు · కౌంటర్‌లో కట్టండి"
    assert order["print"]["ready_to_print"], "counter: the buyer is in the shop -> print now"
    with pytest.raises(PosError):
        engine.pay(CUSTOMER, order["id"])
    engine.claim(biz, CASHIER, order["id"])
    data, name = engine.other_file(biz, order["id"], up["token"])
    assert data.startswith(b"PK") and name.endswith(".docx")
    engine.printed(biz, CASHIER, order["id"])
    billed = engine.confirm_money(biz, CASHIER, order["id"], "cash")
    assert billed["invoice"]["balance_paise"] == 0 and billed["stage"] in ("handed", "done")
    # "కట్టాను" on a pay-first order asks the owner yes / no
    up2 = engine.upload_bytes(biz, OTHER, "a.pdf", _pdf(1))
    o2 = _place(desk, biz, {"draft": up2["draft"], "files": [{"token": up2["token"]}]}, user=OTHER)
    engine.pay(OTHER, o2["id"])
    engine.said_paid(OTHER, o2["id"])
    assert any(p[0] == OWNER and "వచ్చిందా" in p[1] for p in pushes)


def test_reject_and_cancel_delete_files_and_matched_money_back(env):
    store, desk, alerts, engine, biz, now, pushes, tmp = env
    up = engine.upload_bytes(biz, CUSTOMER, "a.pdf", _pdf(1))
    order = _place(desk, biz, {"draft": up["draft"], "files": [{"token": up["token"]}]})
    pay = engine.pay(CUSTOMER, order["id"])
    with store._tx() as conn:
        alerts._match_request(conn, biz, "ppe_print_x", pay["amount_paise"])
    desk.reject(biz, OWNER, order["id"], "printer broken")
    assert any("తిరిగి ఇవ్వండి" in p[1] for p in pushes)
    assert desk.view_mine(CUSTOMER, order["id"])["print"]["files"][0]["gone"]
    up2 = engine.upload_bytes(biz, CUSTOMER, "b.pdf", _pdf(1))
    o2 = _place(desk, biz, {"draft": up2["draft"], "files": [{"token": up2["token"]}]})
    assert o2["can_cancel"]
    out = desk.cancel_mine(CUSTOMER, o2["id"])
    assert out["stage"] == "cancelled" and out["print"]["files"][0]["gone"]
    with store._connect() as conn:
        assert conn.execute("SELECT status FROM pos_payment_requests WHERE ref_key = ?", (f"print:{o2['id']}",)).fetchone() is None


def test_prepared_pdf_range_copies_blank_and_photo_fit(env):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    a = engine.upload_bytes(biz, CUSTOMER, "a.pdf", _pdf(5))
    b = engine.upload_bytes(biz, CUSTOMER, "b.jpg", _jpg(1600, 900), draft=a["draft"])
    order = _place(desk, biz, {"draft": a["draft"], "files": [
        {"token": a["token"], "range": "2-4", "copies": 2, "sides": 2}, {"token": b["token"], "colour": "colour", "sides": 1}]})
    assert order["print"]["printed_pages"] == 7, "the blank page is not charged"
    engine.print_ok(biz, OWNER, order["id"])
    engine.claim(biz, OWNER, order["id"])
    from pypdf import PdfReader

    pages = PdfReader(io.BytesIO(engine.build_pdf(biz, order["id"]))).pages
    assert len(pages) == 2 * (3 + 1) + 1, "3 pages + one blank per both-sided copy, then the photo"
    photo = pages[-1]
    assert (round(float(photo.mediabox.width)), round(float(photo.mediabox.height))) == (595, 842)


def test_purge_times(env):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    draft = engine.upload_bytes(biz, CUSTOMER, "d.pdf", _pdf(1))
    kept = engine.upload_bytes(biz, CUSTOMER, "k.pdf", _pdf(1))
    order = _place(desk, biz, {"draft": kept["draft"], "files": [{"token": kept["token"]}]})
    now[0] = T0 + timedelta(minutes=61)
    engine.tick(force=True)
    with store._connect() as conn:
        rows = {r["id"]: r["deleted_at"] for r in conn.execute("SELECT id, deleted_at FROM pos_print_files")}
    assert rows[draft["token"]] and not rows[kept["token"]], "unsent draft 1 h; a sent file stays"
    now[0] = T0 + timedelta(hours=24, minutes=1)
    engine.tick(force=True)
    view = desk.view_mine(CUSTOMER, order["id"])
    assert view["print"]["files"][0]["gone"] and view["stage"] == "rejected", "24 h at most, then rejected"
    assert pos_print.MAX_AGE == timedelta(hours=24)


def test_handed_files_go_after_two_hours(env):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    up = engine.upload_bytes(biz, CUSTOMER, "a.pdf", _pdf(1))
    order = _place(desk, biz, {"draft": up["draft"], "files": [{"token": up["token"]}], "here": True})
    engine.claim(biz, CASHIER, order["id"])
    engine.printed(biz, CASHIER, order["id"])
    desk.received_mine(CUSTOMER, order["id"])
    now[0] = T0 + timedelta(minutes=119)
    engine.tick(force=True)
    assert not desk.view_mine(CUSTOMER, order["id"])["print"]["files"][0]["gone"]
    now[0] = T0 + timedelta(minutes=121)
    engine.tick(force=True)
    assert desk.view_mine(CUSTOMER, order["id"])["print"]["files"][0]["gone"]


def test_erase_user_files(env):
    store, desk, alerts, engine, biz, now, pushes, tmp = env
    up = engine.upload_bytes(biz, CUSTOMER, "a.pdf", _pdf(1))
    assert pos_print.erase_user_files(store.db_path, CUSTOMER) == 1
    assert not os.listdir(os.path.join(str(tmp / "pf"), biz.replace("-", "")))
    assert pos_print.erase_shop_files(store.db_path, [biz]) == 0


# ------------------------------------------------------------------------------------------------- devices + link
def test_device_pairing_claim_and_removed_member_stops(env):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    store.set_member(biz, OWNER, "9400000703", "manager")
    start = engine.device_start("Mozilla/5.0 (Windows NT 10.0) Chrome/120")
    assert engine.device_me(start["secret"])["state"] == "waiting"
    with pytest.raises(PosError):  # a cashier cannot pair
        engine.device_pair(biz, CASHIER, start["code"])
    assert "Chrome · Windows" in engine.device_preview(biz, OWNER, start["code"])["line"]
    engine.device_pair(biz, "app-phone-9400000703", start["code"])
    assert engine.device_me(start["secret"])["state"] == "asked"
    with pytest.raises(PosError):
        engine.device_check(start["secret"])
    assert engine.device_answer(start["secret"], True)["state"] == "paired"
    device = engine.device_check(start["secret"])
    up = engine.upload_bytes(biz, CUSTOMER, "a.pdf", _pdf(2))
    order = _place(desk, biz, {"draft": up["draft"], "files": [{"token": up["token"]}]})
    jobs = engine.device_jobs(device)
    assert jobs["today_count"] == 1 and jobs["jobs"][0]["state"] == "waiting_money" and jobs["jobs"][0]["auto_ok"] is False
    with pytest.raises(PosError) as e:
        engine.device_claim(device, order["id"])
    assert e.value.code == "not_ready"
    engine.print_ok(biz, OWNER, order["id"])
    engine.device_update(biz, OWNER, device["id"], {"auto_print": True})
    device = engine.device_check(start["secret"])
    assert engine.device_jobs(device)["jobs"][0]["auto_ok"] is False, "no gateway-verified money = never auto"
    assert engine.device_claim(device, order["id"])["sent_how"] == "tap"
    with pytest.raises(PosError) as e:
        engine.claim(biz, OWNER, order["id"])
    assert e.value.code == "already_claimed"
    assert engine.device_file(device, order["id"]).startswith(b"%PDF")
    with store._connect() as conn:  # the manager who paired it leaves the shop
        conn.execute("UPDATE pos_members SET active = 0 WHERE business_id = ? AND phone_key LIKE ?", (biz, "%9400000703"))
    with pytest.raises(PosError) as e:
        engine.device_check(start["secret"])
    assert e.value.code == "device_person"
    with pytest.raises(PosError):
        engine.device_check("wrong-secret")


def test_signed_link_expires(env):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    up = engine.upload_bytes(biz, CUSTOMER, "a.pdf", _pdf(1))
    order = _place(desk, biz, {"draft": up["draft"], "files": [{"token": up["token"]}], "here": True})
    with pytest.raises(PosError):
        engine.make_link(biz, CASHIER, order["id"])  # not claimed yet
    engine.claim(biz, CASHIER, order["id"])
    link = engine.make_link(biz, CASHIER, order["id"])
    signed = link["url"].rsplit("/", 1)[-1]
    data, media, _ = engine.open_link(signed)
    assert media == "application/pdf" and data.startswith(b"%PDF")
    with pytest.raises(PosError):
        engine.open_link(signed[:-2] + "xx")
    now[0] = T0 + timedelta(minutes=6)
    with pytest.raises(PosError) as e:
        engine.open_link(signed)
    assert e.value.code == "expired"


def test_print_order_lane_and_auto_steps_left_alone(env):
    store, desk, alerts, engine, biz, now, pushes, _ = env
    up = engine.upload_bytes(biz, CUSTOMER, "a.pdf", _pdf(1))
    order = _place(desk, biz, {"draft": up["draft"], "files": [{"token": up["token"]}]})
    now[0] = T0 + timedelta(hours=3)
    desk.escalate_due()
    assert desk.view_mine(CUSTOMER, order["id"])["stage"] == "accepted", "auto steps never move a print order"
    with pytest.raises(PosError):
        desk.advance(biz, OWNER, order["id"], "ready")


# ------------------------------------------------------------------------------------------------- HTTP
@pytest.fixture()
def api(monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.routes.command_center import command_center
    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    monkeypatch.setenv("ASKODOX_FIELD_KEY", KEY)
    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "pos_store", None, raising=False)
    cc = command_center(container)
    secret = container.settings.session_token_secret
    yield TestClient(app), (lambda u: {"Authorization": f"Bearer {issue_token(u, secret)}"}), cc
    cc.set_flag(pos_print.FLAG, False, "test:print")
    pos_print.register(None)


def test_http_flag_off_is_404_and_on_works(api):
    c, auth, cc = api
    owner = f"app-phone-96{uuid.uuid4().int % 10**8:08d}"
    buyer = f"app-phone-97{uuid.uuid4().int % 10**8:08d}"
    biz = c.post("/api/pos/businesses", headers=auth(owner), json={"name": "Print Point", "state_code": "36"}).json()["id"]
    cc.set_flag(pos_print.FLAG, False, "test:print")
    assert c.get(f"/api/pos/businesses/{biz}/print/rates", headers=auth(owner)).status_code == 404
    assert c.post("/print/api/start").status_code == 404
    files = {"file": ("a.pdf", _pdf(2), "application/pdf")}
    assert c.post(f"/api/pos/order-desk/{biz}/print/files", headers=auth(buyer), files=files).status_code == 404
    cc.set_flag(pos_print.FLAG, True, "test:print")
    assert c.post("/api/me/payment-methods", headers=auth(owner), json={"kind": "upi", "upi_id": "pp@ybl"}).status_code == 200
    saved = c.put(f"/api/pos/businesses/{biz}/print/rates", headers=auth(owner),
                  json={"rows": [{"colour": "bw", "sides": 1, "size": "A4", "price_paise": 200}]})
    assert saved.status_code == 200, saved.text
    up = c.post(f"/api/pos/order-desk/{biz}/print/files", headers=auth(buyer), files=files)
    assert up.status_code == 200, up.text
    body = up.json()
    assert body["pages"] == 2 and body["url"].startswith(f"/api/pos/order-desk/{biz}/print/files/")
    two = c.post(f"/api/pos/order-desk/{biz}/print/files", headers=auth(buyer),
                 files=[("file", ("a.pdf", _pdf(1), "application/pdf")), ("file", ("b.pdf", _pdf(1), "application/pdf"))])
    assert two.status_code == 400 and two.json()["detail"]["code"] == "one_file"
    block = {"draft": body["draft"], "files": [{"token": body["token"], "copies": 2}]}
    q = c.post(f"/api/pos/order-desk/{biz}/print/quote", headers=auth(buyer), json=block)
    assert q.status_code == 200 and q.json()["total_paise"] == 800
    placed = c.post("/api/pos/order-desk/orders", headers=auth(buyer),
                    json={"code": f"{QR_PREFIX}{biz}", "print": block, "client_txn_id": "http-" + uuid.uuid4().hex[:10]})
    assert placed.status_code == 200, placed.text
    assert placed.json()["print"]["total_paise"] == 800
    pay = c.post(f"/api/pos/order-desk/mine/{placed.json()['id']}/print/pay", headers=auth(buyer))
    assert pay.status_code == 200 and pay.json()["upi_id"] == "pp@ybl"
    start = c.post("/print/api/start")
    assert start.status_code == 200 and "askodox_print" in start.headers.get("set-cookie", "")
    assert "httponly" in start.headers["set-cookie"].lower() and "samesite=strict" in start.headers["set-cookie"].lower()
