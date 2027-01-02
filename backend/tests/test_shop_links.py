"""Shop link (owner 2026-11-22): one free public page per shop, askodox.com/s/<slug> -- menu, WhatsApp order, call,
map, the shop's own UPI, counts only. Made-up numbers only (public repo)."""
from datetime import datetime, timezone
from urllib.parse import unquote

import pytest

from app.services.pos_store import PosError, PosStore
from app.services.shop_links import ShopLinks, clean_slug, slug_problem, ten_digits

OWNER = "app-phone-9400000301"
MANAGER_PHONE = "9400000302"
MANAGER = "app-phone-9400000302"


@pytest.fixture()
def env(tmp_path):
    now = [datetime(2026, 11, 23, 6, 0, tzinfo=timezone.utc)]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    biz = store.create_business(OWNER, {"name": "Sai Tiffins", "template": "restaurant", "invoice_prefix": "ST",
                                        "state_code": "37", "registration_type": "unregistered",
                                        "phone": "9400000301", "address": "Main Road, Vuyyuru"})["id"]
    store.set_member(biz, OWNER, MANAGER_PHONE, "manager")
    menu = [{"id": "p1", "name": "Idli", "price_paise": 4000, "unit": "plate", "available": True},
            {"id": "p2", "name": "Chicken", "price_paise": 24000, "unit": "kg", "available": True},
            {"id": "p3", "name": "Vada", "price_paise": 3000, "unit": "plate", "available": False}]
    links = ShopLinks(store, menu=lambda conn, b: menu,
                      upi=lambda owner: {"upi_id": "saitiffins@okbank", "upi_link": "upi://pay?pa=saitiffins@okbank"},
                      clock=lambda: now[0])
    return store, links, biz, now


def test_slug_rules():
    assert clean_slug(" Sai Tiffins & Meals ") == "sai-tiffins-meals"
    assert clean_slug("--a__b..c--") == "a-b-c"
    assert slug_problem("ab") == "too_short"
    assert slug_problem("admin") == "reserved" and slug_problem("askodox-shop") == "reserved"
    assert slug_problem("sai-tiffins") == ""
    assert ten_digits("+91 94000 00301") == "9400000301" and ten_digits("12345") == ""


def test_owner_makes_the_link_manager_reads_it(env):
    store, links, biz, _ = env
    first = links.get(biz, OWNER)
    assert first["link"] is None and first["suggested_slug"] == "sai-tiffins" and first["has_upi"]
    assert links.get(biz, MANAGER)["can_change"] is False
    with pytest.raises(PosError) as refused:
        links.save(biz, MANAGER, {"slug": "sai-tiffins"})
    assert refused.value.status == 403
    saved = links.save(biz, OWNER, {"slug": "Sai Tiffins", "offer": "Sunday 10% off", "color": "maroon"})["link"]
    assert saved["slug"] == "sai-tiffins" and saved["url"].endswith("/s/sai-tiffins")
    assert saved["whatsapp"] == "9400000301"  # the shop phone by default
    with pytest.raises(PosError):
        links.save(biz, OWNER, {"offer": "visit bit.ly/abc for gifts"})
    with pytest.raises(PosError):
        links.save(biz, OWNER, {"color": "neon"})
    with pytest.raises(PosError) as outsider:
        links.get(biz, "app-phone-9999999990")
    assert outsider.value.status == 404


def test_slug_taken_and_old_name_keeps_working(env):
    store, links, biz, _ = env
    other = store.create_business("app-phone-9400000303", {"name": "Other", "template": "kirana", "invoice_prefix": "OT",
                                                            "state_code": "37", "registration_type": "unregistered"})["id"]
    links.save(biz, OWNER, {"slug": "sai-tiffins"})
    with pytest.raises(PosError) as taken:
        links.save(other, "app-phone-9400000303", {"slug": "sai-tiffins"})
    assert taken.value.status == 409
    assert links.get(other, "app-phone-9400000303")["suggested_slug"] == "other"
    links.save(biz, OWNER, {"slug": "sai-tiffins-vuyyuru"})
    assert links.resolve("sai-tiffins") == {"moved": "sai-tiffins-vuyyuru"}
    with pytest.raises(PosError):  # an old name stays this shop's (printed posters)
        links.save(other, "app-phone-9400000303", {"slug": "sai-tiffins"})


def test_public_page_order_and_counts(env):
    store, links, biz, _ = env
    links.save(biz, OWNER, {"slug": "sai-tiffins"})
    page = links.public("sai-tiffins")
    assert page["name"] == "Sai Tiffins" and page["can_order"] and page["upi_id"] == "saitiffins@okbank"
    order = links.order(page, {"p1": "2", "p2": "1.3", "p3": "4", "zz": "9"}, name="Ravi", note="parcel")
    assert [(l["id"], l["qty"]) for l in order["lines"]] == [("p1", 2.0), ("p2", 1.25)]  # sold out / unknown dropped
    assert order["total_paise"] == 8000 + 30000
    text = unquote(order["whatsapp_url"].split("text=", 1)[1])
    assert order["whatsapp_url"].startswith("https://wa.me/919400000301?") and "Ravi" in text and "₹380" in text
    links.count(biz, "view")
    links.count(biz, "view")
    links.count(biz, "nonsense")
    assert links.stats(biz, OWNER)["today"] == {"view": 2}
    links.save(biz, OWNER, {"enabled": False})
    assert links.public("sai-tiffins") is None and links.resolve("sai-tiffins") == {"off": True}


def test_paused_shop_shows_but_takes_no_orders_and_hidden_parts(env):
    store, links, biz, _ = env
    links.save(biz, OWNER, {"slug": "sai-tiffins", "show_pay": False, "show_call": False, "show_prices": False})
    store.set_status(biz, OWNER, "paused")
    page = links.public("sai-tiffins")
    assert page["can_order"] is False and page["upi_link"] == "" and page["phone"] == ""
    text = links.order({**page, "can_order": True}, {"p1": "1"})["text"]
    assert "₹" not in text  # prices hidden on the page -> none in the message


def test_routes_and_public_html(monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    for name in ("pos_store", "pos_frontdesk", "pos_bills", "shop_links"):
        monkeypatch.setattr(container, name, None, raising=False)
    client = TestClient(app)
    h = {"Authorization": f"Bearer {issue_token('app-phone-9411100081', container.settings.session_token_secret)}"}
    bid = client.post("/api/pos/businesses", headers=h, json={
        "name": "Ravi Kirana", "template": "kirana", "invoice_prefix": "RK", "state_code": "37",
        "registration_type": "unregistered", "phone": "9411100081", "address": "Bus stand road"}).json()["id"]
    assert client.post(f"/api/pos/businesses/{bid}/products", headers=h,
                       json={"name": "Sugar", "unit": "kg", "price_paise": 4800}).status_code == 200
    assert client.get(f"/api/pos/businesses/{bid}/link").status_code == 401
    got = client.get(f"/api/pos/businesses/{bid}/link", headers=h).json()
    assert got["link"] is None and got["suggested_slug"] == "ravi-kirana"
    assert client.get(f"/api/pos/businesses/{bid}/link/check?slug=admin", headers=h).json()["problem"] == "reserved"
    saved = client.put(f"/api/pos/businesses/{bid}/link", headers=h, json={"slug": "ravi-kirana", "offer": "Free delivery"})
    assert saved.status_code == 200, saved.text
    page = client.get("/s/ravi-kirana")
    assert page.status_code == 200 and "Ravi Kirana" in page.text and "Sugar" in page.text and "Free delivery" in page.text
    assert "script-src 'none'" in page.headers["content-security-policy"]
    product_id = page.text.split('name="q_', 1)[1].split('"', 1)[0]
    after = client.get(f"/s/ravi-kirana/order?q_{product_id}=2&via=wa&name=Ravi")
    assert after.status_code == 200 and "https://wa.me/919411100081?text=" in after.text
    empty = client.get("/s/ravi-kirana/order?via=wa")
    assert empty.status_code == 200 and "ఏమీ ఎంచుకోలేదు" in empty.text
    app_page = client.get(f"/s/ravi-kirana/order?q_{product_id}=1&via=app")
    assert app_page.status_code == 200 and "Play Store" in app_page.text
    go = client.get("/s/ravi-kirana/go/app", follow_redirects=False)
    assert go.status_code == 302 and go.headers["location"].startswith("https://play.google.com/store/apps/details?id=com.askodox.askodox")
    assert client.post("/s/ravi-kirana/c/call").status_code == 204
    stats = client.get(f"/api/pos/businesses/{bid}/link/stats", headers=h).json()["today"]
    assert stats["view"] >= 1 and stats["order_wa"] == 1 and stats["order_app"] == 1 and stats["app"] == 1
    assert client.get("/s/nobody-here").status_code == 404


def test_whatsapp_box_starts_with_the_owner_number_when_the_shop_has_no_phone(env):
    """Owner 2026-11-23: a shop made from the short setup card has no phone -> the WhatsApp box was empty."""
    store, links, _, now = env
    owner = "app-phone-9400000311"
    biz = store.create_business(owner, {"name": "No Phone Shop", "template": "kirana", "invoice_prefix": "NP",
                                        "state_code": "37", "registration_type": "unregistered"})["id"]
    store.set_member(biz, owner, "9400000312", "manager")
    assert links.get(biz, owner)["whatsapp_default"] == "9400000311"
    assert links.get(biz, "app-phone-9400000312")["whatsapp_default"] == ""  # the owner's number only to the owner
    assert links.save(biz, owner, {"slug": "no-phone-shop"})["link"]["whatsapp"] == "9400000311"
    assert links.save(biz, owner, {"whatsapp": ""})["link"]["whatsapp"] == ""  # cleared on purpose stays cleared


def test_link_order_lands_in_the_shop_app_and_the_customer_follows_it(monkeypatch):
    """Owner 2026-11-23: "orders come in the app; why WhatsApp?" -> a customer without the app orders from the link with
    a name + phone; the order lands in the shop's Live orders (source shop_link); the customer follows it on the page."""
    import re

    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    for name in ("pos_store", "pos_frontdesk", "pos_bills", "shop_links"):
        monkeypatch.setattr(container, name, None, raising=False)
    client = TestClient(app)
    h = {"Authorization": f"Bearer {issue_token('app-phone-9411100091', container.settings.session_token_secret)}"}
    bid = client.post("/api/pos/businesses", headers=h, json={
        "name": "Link Tiffins", "template": "restaurant", "invoice_prefix": "LT", "state_code": "37",
        "registration_type": "unregistered"}).json()["id"]
    pid = client.post(f"/api/pos/businesses/{bid}/products", headers=h,
                      json={"name": "Idli", "unit": "plate", "price_paise": 4000}).json()["id"]
    assert client.put(f"/api/pos/businesses/{bid}/link", headers=h, json={"slug": "link-tiffins"}).status_code == 200
    page = client.get("/s/link-tiffins").text
    assert 'method="post"' in page and "ఆర్డర్ పంపు" in page and 'name="phone"' in page
    # a wrong phone keeps what was typed and says why
    bad = client.post("/s/link-tiffins/order", data={f"q_{pid}": "2", "name": "Ravi", "phone": "12345", "via": "shop"})
    assert bad.status_code == 200 and "ఫోన్ నంబర్" in bad.text and 'value="2"' in bad.text
    # the hidden box only bots fill
    bot = client.post("/s/link-tiffins/order", data={f"q_{pid}": "1", "name": "Bot", "phone": "9411100092",
                                                     "website": "x", "via": "shop"})
    assert "Please try again" in bot.text
    sent = client.post("/s/link-tiffins/order", follow_redirects=False,
                       data={f"q_{pid}": "2", "name": "Ravi", "phone": "94111 00093", "kind": "takeaway",
                             "note": "less spicy", "txn": "abcdef123456", "via": "shop"})
    assert sent.status_code == 303 and re.match(r"^/s/link-tiffins/o/[A-Za-z0-9_-]{16,}$", sent.headers["location"])
    again = client.post("/s/link-tiffins/order", follow_redirects=False,
                        data={f"q_{pid}": "2", "name": "Ravi", "phone": "9411100093", "txn": "abcdef123456", "via": "shop"})
    assert again.headers["location"] == sent.headers["location"]  # the same form twice = one order
    status = client.get(sent.headers["location"])
    assert status.status_code == 200 and "షాప్ చూడాలి" in status.text and "ఆర్డర్ రద్దు చేయి" in status.text
    assert 'http-equiv="refresh"' in status.text
    orders = client.get(f"/api/pos/businesses/{bid}/desk/orders", headers=h).json()
    rows = orders.get("orders") or orders.get("items") or []
    link_rows = [o for o in rows if o.get("source") == "shop_link"]
    assert len(link_rows) == 1 and link_rows[0]["customer_name"] == "Ravi" and link_rows[0]["customer_phone"].endswith("9411100093")
    assert "లింక్ ఆర్డర్" in link_rows[0]["notes"]
    # the customer cancels before the shop accepts
    cancel = client.post(sent.headers["location"] + "/cancel", follow_redirects=False)
    assert cancel.status_code == 303
    assert "రద్దు చేశారు" in client.get(sent.headers["location"]).text
    assert client.get("/s/link-tiffins/o/not-a-real-token-123").status_code == 404
    # a second order: the shop accepts in the app -> billed -> the customer's page shows it
    second = client.post("/s/link-tiffins/order", follow_redirects=False,
                         data={f"q_{pid}": "1", "name": "Sita", "phone": "9411100094", "via": "shop"})
    rows = client.get(f"/api/pos/businesses/{bid}/desk/orders", headers=h).json()
    rows = rows.get("orders") or rows.get("items") or []
    sita = next(o for o in rows if o.get("customer_name") == "Sita")
    ok = client.post(f"/api/pos/businesses/{bid}/desk/orders/{sita['id']}/confirm", headers=h, json={})
    assert ok.status_code == 200, ok.text
    after = client.get(second.headers["location"]).text
    assert "ఒప్పుకున్నారు" in after and "ఆర్డర్ రద్దు చేయి" not in after
    stats = client.get(f"/api/pos/businesses/{bid}/link/stats", headers=h).json()["today"]
    assert stats["order_shop"] == 2


def test_sms_card_fits_one_sms_and_carries_link_and_upi():
    from app.services.shop_links import ShopLinks

    text = ShopLinks.sms_card("Sri Lakshmi Tiffins", "https://askodox.com/s/lakshmi-tiffins", "lakshmi@okaxis")
    assert text == "Sri Lakshmi Tiffins - menu & order: askodox.com/s/lakshmi-tiffins UPI: lakshmi@okaxis"
    long = ShopLinks.sms_card("A" * 200, "https://askodox.com/s/x", "y@upi")
    assert len(long) <= 160 and long.endswith("askodox.com/s/x UPI: y@upi")


def test_phase2_item_photos_and_install_count(monkeypatch):
    """Owner 2026-11-25: the shop's own item photos on its public menu; installs from the link counted (no person)."""
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    for name in ("pos_store", "pos_frontdesk", "pos_bills", "shop_links"):
        monkeypatch.setattr(container, name, None, raising=False)
    client = TestClient(app)
    h = {"Authorization": f"Bearer {issue_token('app-phone-9411100091', container.settings.session_token_secret)}"}
    bid = client.post("/api/pos/businesses", headers=h, json={
        "name": "Sita Sweets", "template": "bakery", "invoice_prefix": "SS", "state_code": "37",
        "registration_type": "unregistered", "phone": "9411100091", "address": "Main road"}).json()["id"]
    pid = client.post(f"/api/pos/businesses/{bid}/products", headers=h,
                      json={"name": "Laddu", "unit": "kg", "price_paise": 40000}).json()["id"]
    assert client.put(f"/api/pos/businesses/{bid}/link", headers=h, json={"slug": "sita-sweets"}).status_code == 200
    assert 'class="ph"' not in client.get("/s/sita-sweets").text, "no photo yet -> no picture box"
    assert client.get(f"/s/sita-sweets/p/{pid}").status_code == 404

    from app.services.pos_store import PosStore

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    with store._tx() as conn:
        conn.execute("INSERT INTO pos_product_photos (business_id, product_id, image, mime, updated_at) VALUES (?, ?, ?, ?, ?)",
                     (bid, pid, b"\x89PNG-made-up", "image/png", "2026-11-25T00:00:00+00:00"))
    page = client.get("/s/sita-sweets")
    assert f'src="/s/sita-sweets/p/{pid}"' in page.text
    photo = client.get(f"/s/sita-sweets/p/{pid}")
    assert photo.status_code == 200 and photo.headers["content-type"] == "image/png" and photo.content == b"\x89PNG-made-up"
    assert client.get("/s/other-shop/p/" + pid).status_code == 404, "never through another link"

    came = client.post("/api/pos/shop-links/installed", json={"slug": "sita-sweets"})
    assert came.status_code == 200 and came.json() == {"business_id": bid, "slug": "sita-sweets", "name": "Sita Sweets"}
    assert client.post("/api/pos/shop-links/installed", json={"slug": "no-such-shop"}).json() == {}
    # Owner 2027-01-01: the link tapped on a phone that has the app opens this shop's menu there.
    seen = client.get(f"/api/pos/businesses/{bid}/link/stats", headers=h).json()["today"].get("view", 0)
    assert client.get("/api/pos/shop-links/open?slug=Sita-Sweets").json() == {"business_id": bid, "slug": "sita-sweets", "name": "Sita Sweets", "menu": True}
    assert client.get("/api/pos/shop-links/open?slug=no-such-shop").json() == {}
    assert client.put(f"/api/pos/businesses/{bid}/link", headers=h, json={"slug": "sita-sweets", "show_menu": False}).status_code == 200
    assert client.get("/api/pos/shop-links/open?slug=sita-sweets").json()["menu"] is False  # the owner took the menu off the link
    assert client.get(f"/api/pos/businesses/{bid}/link/stats", headers=h).json()["today"]["view"] == seen + 2
    stats = client.get(f"/api/pos/businesses/{bid}/link/stats", headers=h).json()
    assert stats["today"].get("install") == 1


@pytest.fixture(autouse=True)
def _owner_accepts_by_hand(monkeypatch):
    """These tests walk the owner's MANUAL accept flow: auto-accept (owner 2026-12-01, default ON) is switched off here,
    exactly as a shop does by saying "auto accept off". The automatic path is in tests/test_shop_order_rules.py."""
    from app.services import shop_order_rules

    monkeypatch.setitem(shop_order_rules.DEFAULTS, "auto_accept", False)


@pytest.mark.parametrize("name, slug", [
    ("చికెన్ మరియు మటన్ షాప్", "chicken-mutton-shop"),  # owner's phone 2026-12-24: it said meat-fish-7835
    ("శ్రీ లక్ష్మి కిరాణా", "sri-lakshmi-kirana"),
    ("రాజు టీ సెంటర్", "raju-tea-center"),
    ("विग्नेश ज़ेरॉक्स", "vignesh-xerox"),
    ("శంకర్ మొబైల్స్", "shankar-mobiles"),
    ("రామ్దేవ్ స్వీట్స్", "ramdev-sweets"),
    ("అంబికా బేకరీ", "ambika-bakery"),
    ("Sai Tiffins & Meals", "sai-tiffins-meals"),
    ("మురళి Mobiles 65", "murali-mobiles-65"),
])
def test_link_name_comes_from_the_shops_own_name(name, slug):
    from app.services.shop_links import slug_from_name
    assert slug_from_name(name) == slug


def test_link_name_never_cuts_a_word():
    from app.services.shop_links import slug_from_name
    out = slug_from_name("శ్రీ వెంకటేశ్వర ఎలక్ట్రానిక్స్ మరియు ఫర్నిచర్ షోరూమ్")
    assert len(out) <= 26 and slug_problem(out) == "" and out.startswith("sri-venkateshvara")
    assert slug_from_name("***") == ""


def test_the_way_uses_the_pin_else_the_words(monkeypatch):
    """Owner 2026-12-27: a small town's address in words is often not found; the shop's own pin is."""
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    for name in ("pos_store", "pos_frontdesk", "pos_bills", "shop_links"):
        monkeypatch.setattr(container, name, None, raising=False)
    client = TestClient(app)
    h = {"Authorization": f"Bearer {issue_token('app-phone-9411100093', container.settings.session_token_secret)}"}

    def shop(name, **extra):
        biz = client.post("/api/pos/businesses", headers=h, json={"name": name, "template": "kirana", "state_code": "37", **extra}).json()["id"]
        slug = name.lower().replace(" ", "-")
        assert client.put(f"/api/pos/businesses/{biz}/link", headers=h, json={"slug": slug}).status_code == 200
        return biz, slug

    def way(slug):
        return unquote(client.get(f"/s/{slug}/go/map", follow_redirects=False).headers["location"])

    biz, slug = shop("Way One Kirana", address="Temple street")
    assert "query=Way One Kirana, Temple street" in way(slug)
    assert client.put(f"/api/shops/{biz}/pin", headers=h, json={"lat": 16.3611, "lng": 80.8433}).status_code == 200
    assert way(slug).endswith("destination=16.3611,80.8433")

    biz, slug = shop("Way Two Kirana")
    assert "/go/map" not in client.get(f"/s/{slug}").text and way(slug) == f"/s/{slug}"
    client.put(f"/api/shops/{biz}/pin", headers=h, json={"lat": 16.4, "lng": 80.9})
    assert "/go/map" in client.get(f"/s/{slug}").text and way(slug).endswith("destination=16.4,80.9")
    client.put(f"/api/pos/businesses/{biz}/link", headers=h, json={"show_map": False})
    assert "/go/map" not in client.get(f"/s/{slug}").text and way(slug) == f"/s/{slug}", "a hidden map tells no place"

    biz, slug = shop("Way Three Kirana")
    client.put(f"/api/shops/{biz}/profile", headers=h, json={"address": "Main Road, Vuyyuru"})
    assert "Main Road, Vuyyuru" in client.get(f"/s/{slug}").text and "Main Road, Vuyyuru" in way(slug)
