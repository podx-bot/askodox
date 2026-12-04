"""A shop's own website -> its ASKODOX items (owner 2026-12-04: "only a website, no API -- show their items too").

Made-up sites only. Shopify / WooCommerce public lists, else the sitemap's product pages; items go live only for the
owner's OWN site (his number or our code on it); a daily re-read follows price / stock / removal without overwriting
what the owner changed in ASKODOX."""
import io
import json
from datetime import datetime, timedelta, timezone

import pytest

from app.services import pos_site_import as si
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000701"
STAFF = "app-phone-9400000702"


def _jpeg() -> bytes:
    from PIL import Image

    out = io.BytesIO()
    Image.new("RGB", (900, 900), (200, 40, 40)).save(out, format="JPEG")
    return out.getvalue()


class Site:
    """A fake public website: path -> body; anything else answers 404 (raises)."""

    def __init__(self, pages):
        self.pages = pages  # the test may change the site between reads
        self.asked = []

    def get(self, url):
        self.asked.append(url)
        if url not in self.pages:
            raise ValueError("404")
        body = self.pages[url]
        return body() if callable(body) else body

    def fetchers(self):
        return {"fetch_json": self.get, "fetch_text": self.get, "fetch_html": self.get,
                "fetch_image": lambda u: _jpeg()}


SHOPIFY = json.dumps({"products": [
    {"title": "Kanchi Pattu Saree", "handle": "kanchi-pattu", "vendor": "Sree Silks", "product_type": "Sarees",
     "variants": [{"title": "Red", "price": "4500.00", "available": True},
                  {"title": "Green", "price": "4200.00", "available": False}],
     "images": [{"src": "https://cdn.shop.example/kanchi.jpg"}]},
    {"title": "Cotton Saree", "handle": "cotton", "variants": [{"title": "Default Title", "price": "0", "available": True}],
     "images": []},
]})


def test_shopify_list_is_read_with_variants_photo_and_honest_missing_price():
    site = Site({"https://shop.example/products.json?limit=250&page=1": SHOPIFY,
                 "https://shop.example/": "<html>Call 94000 00701</html>"})
    out = si.read_site("shop.example/collections/all", **site.fetchers())
    assert out["how"] == "shopify" and out["read"] and out["origin"] == "https://shop.example"
    kanchi, cotton = out["items"]
    assert kanchi["name"] == "Kanchi Pattu Saree" and kanchi["price_paise"] == 4200_00  # lowest variant
    assert kanchi["pack"] == "Red, Green" and kanchi["brand"] == "Sree Silks" and kanchi["menu_group"] == "Sarees"
    assert kanchi["site_url"] == "https://shop.example/products/kanchi-pattu" and kanchi["photo_b64"]
    assert cotton["price_paise"] == 0 and cotton["needs_price"]
    assert si.owner_seen(out["home_html"], "9400000701", "askodox-x")


def test_woocommerce_store_api_minor_units():
    body = json.dumps([{"name": "Steel Wok 14 inch", "permalink": "https://kitchen.example/product/wok",
                        "prices": {"price": "185000", "currency_minor_unit": 2}, "is_in_stock": False,
                        "images": [{"src": "https://kitchen.example/w.jpg"}], "categories": [{"name": "Cookware"}]}])
    site = Site({"https://kitchen.example/wp-json/wc/store/v1/products?per_page=100&page=1": body})
    out = si.read_site("https://kitchen.example", **site.fetchers())
    item = out["items"][0]
    assert out["how"] == "woocommerce" and item["price_paise"] == 1850_00 and item["in_stock"] is False
    assert item["menu_group"] == "Cookware"


def _product_page(name, price, stock="InStock"):
    return ('<html><head><script type="application/ld+json">' + json.dumps({
        "@type": "Product", "name": name, "image": "https://plain.example/i.jpg",
        "offers": {"price": price, "priceCurrency": "INR", "availability": f"https://schema.org/{stock}"}}) +
        "</script></head><body>x</body></html>")


def test_any_other_site_by_its_sitemap_product_pages_only():
    index = ('<?xml version="1.0"?><sitemapindex xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'
             '<sitemap><loc>https://plain.example/sitemap-pages.xml</loc></sitemap>'
             '<sitemap><loc>https://plain.example/sitemap-products.xml</loc></sitemap></sitemapindex>')
    products = ('<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'
                '<url><loc>https://plain.example/product/sofa</loc></url>'
                '<url><loc>https://plain.example/product/chair</loc></url>'
                '<url><loc>https://plain.example/blog/how-to-clean</loc></url>'
                '<url><loc>https://other.example/product/stolen</loc></url></urlset>')
    site = Site({"https://plain.example/sitemap.xml": index,
                 "https://plain.example/sitemap-products.xml": products,
                 "https://plain.example/sitemap-pages.xml": "<urlset/>",
                 "https://plain.example/product/sofa": _product_page("3 Seater Sofa", "24999"),
                 "https://plain.example/product/chair": _product_page("Office Chair", "5499", "OutOfStock")})
    out = si.read_site("plain.example", **site.fetchers())
    assert out["how"] == "sitemap"
    assert {i["name"]: (i["price_paise"], i["in_stock"]) for i in out["items"]} == {
        "3 Seater Sofa": (24999_00, True), "Office Chair": (5499_00, False)}
    assert not any("other.example" in u or "/blog/" in u for u in site.asked), "only the shop's own product pages"


def test_a_site_that_refuses_everything_is_told_honestly():
    out = si.read_site("https://locked.example", **Site({}).fetchers())
    assert out["items"] == [] and out["blocked"] is True and out["read"] is False
    assert si.read_site("not a link", **Site({}).fetchers()).get("bad_url")


@pytest.fixture()
def shop(tmp_path):
    store = PosStore(str(tmp_path / "pos.db"))
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a, **k: None, pay_to=lambda *a: [])
    biz = store.create_business(OWNER, {"name": "Sree Silks", "state_code": "37", "template": "kirana"})["id"]
    store.set_member(biz, OWNER, "9400000702", "manager")
    return store, desk, biz


def test_only_the_owners_own_site_goes_live_then_daily_sync(shop):
    store, desk, biz = shop
    pages = {"https://shop.example/products.json?limit=250&page=1": SHOPIFY,
             "https://shop.example/": "<html>Welcome</html>"}
    site = Site(pages)
    imp = si.PosSiteImport(store, desk, fetchers=site.fetchers())
    with pytest.raises(PosError) as e:
        imp.preview(biz, STAFF, "shop.example")
    assert e.value.code == "not_owner"

    first = imp.preview(biz, OWNER, "shop.example")
    assert not first["verified"] and first["verify_code"].startswith("askodox-") and len(first["items"]) == 2
    with pytest.raises(PosError) as e:
        imp.save(biz, OWNER, first["items"])
    assert e.value.code == "site_not_verified", "someone else's site is never copied in"

    pages["https://shop.example/"] = f"<html><footer>{first['verify_code']}</footer></html>"
    second = imp.preview(biz, OWNER, "shop.example")
    assert second["verified"] and second["verify_code"] == first["verify_code"]
    ready = [i for i in second["items"] if i["price_paise"]]
    assert imp.save(biz, OWNER, ready)["created"] == 1
    status = imp.status(biz, OWNER)
    assert status["verified"] and status["items"] == 1

    # next day: the site lowers the price -> follows; the owner changed nothing here
    data = json.loads(SHOPIFY)
    data["products"][0]["variants"][1]["price"] = "3900.00"
    pages["https://shop.example/products.json?limit=250&page=1"] = json.dumps(data)
    later = datetime.now(timezone.utc) + timedelta(days=1)
    assert imp.sync_due(later)["price_changed"] == 1
    with store._connect() as conn:
        row = conn.execute("SELECT id, price_paise, active FROM pos_products WHERE business_id = ?", (biz,)).fetchone()
    assert row["price_paise"] == 3900_00

    # the owner sets his own price in ASKODOX -> the site never overwrites it
    store.update_product(biz, OWNER, row["id"], {"price_paise": 4999_00})
    data["products"][0]["variants"][1]["price"] = "3500.00"
    pages["https://shop.example/products.json?limit=250&page=1"] = json.dumps(data)
    assert imp.sync_due(later + timedelta(days=1))["price_changed"] == 0

    # removed from the site -> hidden here, never deleted; a site that does not answer changes nothing
    pages["https://shop.example/products.json?limit=250&page=1"] = json.dumps({"products": [data["products"][1]]})
    assert imp.sync_due(later + timedelta(days=2))["hidden"] == 1
    with store._connect() as conn:
        assert conn.execute("SELECT active FROM pos_products WHERE id = ?", (row["id"],)).fetchone()[0] == 0
    del pages["https://shop.example/products.json?limit=250&page=1"]
    assert imp.sync_due(later + timedelta(days=3)) == {"sites": 1, "price_changed": 0, "hidden": 0}


def test_owner_number_on_the_site_also_proves_it(shop):
    store, desk, biz = shop
    site = Site({"https://shop.example/products.json?limit=250&page=1": SHOPIFY,
                 "https://shop.example/": "<html>WhatsApp +91 94000-00701</html>"})
    imp = si.PosSiteImport(store, desk, fetchers=site.fetchers())
    assert imp.preview(biz, OWNER, "https://shop.example")["verified"]
