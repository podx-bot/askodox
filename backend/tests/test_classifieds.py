"""Marketplace wave 2 B2 (owner 2026-12-11): person-to-person posts (used item, rent, sale, vehicle) -- photos -> AI
fills title + details -> the poster says yes / no / stop; browse by kind + distance + price; talk in the app with
phone numbers hidden; property visit slots; sold / rented / renew; 3 reports hide a post for staff; 30-day expiry."""

import base64
import io
import sqlite3
from datetime import datetime, timedelta, timezone

import pytest
from PIL import Image

from app.services.classifieds import KINDS, Classifieds, hide_contacts
from app.services.pos_store import PosError, PosStore

POSTER = "app-phone-9400000901"
BUYER = "app-phone-9400000902"
B2, B3, B4 = "app-phone-9400000903", "app-phone-9400000904", "app-phone-9400000905"
T0 = datetime(2026, 12, 11, 4, 30, tzinfo=timezone.utc)
HOME = (17.3850, 78.4867)


def _photo() -> str:
    out = io.BytesIO()
    Image.new("RGB", (64, 48), (120, 90, 60)).save(out, "PNG")
    return base64.b64encode(out.getvalue()).decode()


class FakeEyes:
    anthropic_api_key = "x"

    def __init__(self, answer):
        self.answer = answer
        self.prompts = []

    def _analyze_claude_many(self, prompt, photos):
        self.prompts.append(prompt)
        return self.answer


@pytest.fixture()
def env(tmp_path):
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    pushes = []
    eyes = FakeEyes({"title": "2BHK flat for rent, call 9848022334", "about_te": "మంచి ఇల్లు",
                     "details": {"bhk": "2", "deposit_rupees": "30000", "area_sqft": "950 sqft", "furnishing": "semi",
                                 "made_up": "x"}})
    cl = Classifieds(store, notify=lambda u, t, b, r, k: pushes.append((u, t, b, r, k)), clock=lambda: now[0],
                     image_service=eyes)
    return store, cl, pushes, now, eyes


def _draft(cl, kind="rent", txn="p1", **extra):
    return cl.draft(POSTER, {"kind": kind, "photos": [_photo()], "lat": HOME[0], "lng": HOME[1], "area": "Abids",
                             "client_txn_id": txn, **extra})


def test_every_kind_has_its_fields():
    assert set(KINDS) == {"item", "rent", "sale", "vehicle"}
    assert {"bhk", "deposit_rupees", "area_sqft"} <= set(KINDS["rent"]["fields"])
    assert {"year", "km"} <= set(KINDS["vehicle"]["fields"])
    assert "condition" in KINDS["item"]["fields"]


def test_ai_fills_the_draft_and_nothing_goes_live_without_yes(env):
    store, cl, pushes, now, eyes = env
    d = _draft(cl)
    assert d["status"] == "draft" and d["choices"] == ["yes", "no", "stop"] and d["ai_filled"]
    assert "9848022334" not in d["title"] and d["title"].startswith("2BHK flat")  # a phone number never shows
    assert d["details"] == {"bhk": "2", "deposit_rupees": "30000", "area_sqft": "950", "furnishing": "semi"}
    assert "Never invent a price" in eyes.prompts[0]
    assert cl.browse(BUYER, kind="rent")["posts"] == []
    assert cl.answer(POSTER, d["id"], "stop")["status"] == "draft"
    with pytest.raises(PosError) as e:  # no price yet
        cl.answer(POSTER, d["id"], "yes")
    assert e.value.code == "price"
    cl.edit(POSTER, d["id"], {"price_paise": 1500000, "title": "2BHK near Abids"})
    live = cl.answer(POSTER, d["id"], "yes")
    assert live["status"] == "live" and live["expires_at"].startswith("2027-01-10")
    assert _draft(cl)["id"] == d["id"]  # a double tap makes one draft


def test_poster_no_drops_the_draft_and_its_photos(env):
    store, cl, pushes, now, eyes = env
    d = _draft(cl, kind="item", details={"condition": "Like new"})
    assert d["details"].get("condition") == "like_new"
    assert cl.answer(POSTER, d["id"], "no")["status"] == "removed"
    with store._connect() as conn:
        assert conn.execute("SELECT COUNT(*) AS n FROM cl_photos").fetchone()["n"] == 0


def _live(cl, kind="vehicle", price=4500000, txn="v1", lat=HOME[0]):
    d = cl.draft(POSTER, {"kind": kind, "photos": [_photo()], "lat": lat, "lng": HOME[1], "title": "Activa 2019",
                          "price_paise": price, "details": {"year": "2019", "km": "21,000"}, "client_txn_id": txn})
    return cl.answer(POSTER, d["id"], "yes")


def test_browse_by_kind_distance_and_price(env):
    store, cl, pushes, now, eyes = env
    near = _live(cl, txn="v1")
    _live(cl, txn="v2", price=9000000)
    _live(cl, txn="v3", lat=HOME[0] + 1.0)  # ~110 km away
    found = cl.browse(BUYER, kind="vehicle", lat=HOME[0], lng=HOME[1], km=10)
    assert found["total"] == 2 and found["posts"][0]["distance_km"] == 0.0
    assert cl.browse(BUYER, kind="vehicle", lat=HOME[0], lng=HOME[1], km=10, max_paise=5000000)["total"] == 1
    assert cl.browse(BUYER, kind="rent")["total"] == 0
    assert cl.browse(BUYER, q="activa")["total"] == 3
    assert near["details"] == {"year": "2019", "km": "21000"}


def test_talk_hides_phone_numbers_and_the_poster_sees_buyer_labels(env):
    store, cl, pushes, now, eyes = env
    pid = _live(cl)["id"]
    out = cl.send(BUYER, pid, "Is it available? my number 98480 22334, mail me a@b.com")
    assert "98480" not in out["messages"][0]["text"] and out["note"] and out["i_am"] == "buyer"
    assert pushes[-1][0] == POSTER
    threads = cl.threads(POSTER, pid)
    assert threads[0]["label"].endswith("(Buyer 1)") and BUYER not in str(threads)
    back = cl.send(POSTER, pid, "Yes, come tomorrow", threads[0]["thread_id"])
    assert back["i_am"] == "poster" and pushes[-1][0] == BUYER
    with pytest.raises(PosError):
        cl.thread(B2, pid, threads[0]["thread_id"])  # a third person cannot read it
    hidden = hide_contacts("call +91 9848022334 or www.x.com or 98480-22334")
    assert "9848022334" not in hidden and "www.x.com" not in hidden and "22334" not in hidden


def test_property_visit_slot(env):
    store, cl, pushes, now, eyes = env
    pid = _live(cl, kind="rent", txn="r1")["id"]
    with pytest.raises(PosError):
        cl.ask_visit(BUYER, pid, "2026-12-10", "morning")  # past day
    v = cl.ask_visit(BUYER, pid, "2026-12-13", "evening")
    assert v["status"] == "asked" and pushes[-1][0] == POSTER
    with pytest.raises(PosError):
        cl.ask_visit(BUYER, pid, "2026-12-14", "morning")  # one open ask at a time
    assert cl.answer_visit(POSTER, pid, v["id"], "yes")["status"] == "ok"
    assert pushes[-1][0] == BUYER
    assert cl.post(BUYER, pid)["visit"]["status"] == "ok"
    vehicle = _live(cl, txn="v9")["id"]
    with pytest.raises(PosError):
        cl.ask_visit(BUYER, vehicle, "2026-12-13", "evening")  # visits are for property


def test_mark_sold_rented_and_renew(env):
    store, cl, pushes, now, eyes = env
    rent = _live(cl, kind="rent", txn="r1")["id"]
    with pytest.raises(PosError):
        cl.mark(POSTER, rent, "sold")  # a rent post is rented, not sold
    assert cl.mark(POSTER, rent, "rented")["status"] == "rented"
    assert cl.browse(BUYER, kind="rent")["total"] == 0
    with pytest.raises(PosError):
        cl.mark(BUYER, rent, "rented")  # only the poster


def test_three_reports_hide_the_post_for_staff(env):
    store, cl, pushes, now, eyes = env
    pid = _live(cl)["id"]
    with pytest.raises(PosError):
        cl.report(POSTER, pid, "fake")
    cl.report(BUYER, pid, "fake")
    cl.report(BUYER, pid, "fake")  # the same person twice counts once
    cl.report(B2, pid, "fake")
    assert cl.browse(BUYER)["total"] == 1
    cl.report(B3, pid, "fake")
    assert cl.browse(BUYER)["total"] == 0 and cl.mine(POSTER)[0]["status"] == "hidden"
    assert [p["id"] for p in cl.staff_list()] == [pid]
    assert cl.staff_decide(pid, "keep", "staff:1")["status"] == "live"
    cl.report(B4, pid, "again")
    assert cl.mine(POSTER)[0]["status"] == "live"  # reports were cleared by the keep


def test_posts_expire_after_30_days_unless_renewed_and_go_with_the_account(env):
    store, cl, pushes, now, eyes = env
    a = _live(cl, txn="v1")["id"]
    b = _live(cl, txn="v2")["id"]
    now[0] = T0 + timedelta(days=29)
    cl.mark(POSTER, b, "renew")
    now[0] = T0 + timedelta(days=31)
    assert cl.expire() == 1
    statuses = {p["id"]: p["status"] for p in cl.mine(POSTER)}
    assert statuses == {a: "expired", b: "live"}
    assert pushes[-1][0] == POSTER and "renew" in pushes[-1][2]
    cl.send(BUYER, b, "hello")
    now[0] = T0 + timedelta(days=62)
    cl.expire()
    assert a not in {p["id"] for p in cl.mine(POSTER)}  # expired 30+ days ago: deleted for good
    from app.api.routes.account_privacy import erase_account

    erase_account(store.db_path, BUYER)
    with sqlite3.connect(store.db_path) as conn:
        assert conn.execute("SELECT COUNT(*) FROM cl_threads").fetchone()[0] == 0
    erase_account(store.db_path, POSTER)
    with sqlite3.connect(store.db_path) as conn:
        for table in ("cl_posts", "cl_photos", "cl_messages"):
            assert conn.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0] == 0


def test_photos_of_a_draft_are_private(env):
    store, cl, pushes, now, eyes = env
    d = _draft(cl)
    with pytest.raises(PosError):
        cl.photo(BUYER, d["photos"][0])
    assert cl.photo(POSTER, d["photos"][0])[1] == "image/jpeg"
    with pytest.raises(PosError):
        cl.post(BUYER, d["id"])
