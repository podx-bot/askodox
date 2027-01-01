"""Shop pages on Google (owner 2027-01-01). Made-up numbers only."""
import json
import re

import pytest

from app.services import shop_link_pages, shop_seo
from app.services.pos_store import PosStore
from app.services.shop_links import ShopLinks

OWNER = "app-phone-9400000321"


def _links(tmp_path, name="Sai Chicken Shop", items=4, address="Main Road, Vuyyuru", owner=OWNER):
    store = PosStore(str(tmp_path / "pos.db"))
    biz = store.create_business(owner, {"name": name, "template": "general", "invoice_prefix": "ST", "state_code": "37",
                                        "registration_type": "unregistered", "phone": "9400000321", "address": address})["id"]
    menu = [{"id": f"p{n}", "name": f"Item {n}", "name_te": f"ఐటమ్ {n}", "price_paise": 24000 + n, "unit": "kg", "available": True, "about": "</script><b>x"}
            for n in range(items)]
    links = ShopLinks(store, menu=lambda conn, b: [dict(m) for m in menu])
    links.save(biz, owner, {"slug": "sai-chicken"})
    return links, biz


def test_a_real_shop_is_listed_with_what_stands_on_its_page(tmp_path):
    links, _ = _links(tmp_path)
    page = links.public("sai-chicken")
    assert shop_seo.may_show(page) and "https://askodox.com/s/sai-chicken" in shop_seo.sitemap(links)
    html = shop_link_pages.shop_html(page)
    said = json.loads(re.search(r'<script type="application/ld\+json">(.*?)</script>', html, re.S).group(1))
    assert said["name"] == "Sai Chicken Shop" and said["telephone"] == "+919400000321"
    goods = said["hasOfferCatalog"]["itemListElement"]
    assert len(goods) == 4 and goods[0]["price"] == "240.00" and goods[0]["itemOffered"]["alternateName"] == "ఐటమ్ 0"
    assert "aggregateRating" not in said  # no stars are made up
    assert "Vuyyuru" in re.search("<title>(.*?)</title>", html).group(1) and "ఐటమ్ 0 ₹240" in html.split("<style>")[0]
    assert html.count("<script") == 1 and "&lt;/script&gt;&lt;b&gt;x" in html


@pytest.mark.parametrize("change", [{"name": "Test tea shop"}, {"name": "డెమో షాప్"}, {"items": 2}, {"address": ""}])
def test_test_shops_and_empty_shops_stay_hidden(tmp_path, change):
    links, _ = _links(tmp_path, **change)
    page = links.public("sai-chicken")
    assert not shop_seo.may_show(page) and "<loc>" not in shop_seo.sitemap(links)
    assert "ld+json" not in shop_link_pages.shop_html(page)


def test_the_owner_can_switch_google_off(tmp_path):
    links, biz = _links(tmp_path)
    links.save(biz, OWNER, {"show_google": False, "show_prices": False})
    page = links.public("sai-chicken")
    assert not shop_seo.may_show(page) and "₹" not in shop_seo.words(page)
    links.save(biz, OWNER, {"enabled": False})
    assert links.public("sai-chicken") is None


def test_over_http_only_the_shop_page_may_be_found(tmp_path, monkeypatch):
    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from app.api.routes import shop_links as routes

    links, biz = _links(tmp_path)
    monkeypatch.setattr(routes, "links", lambda request: links)
    monkeypatch.setattr("app.api.routes.pos_print_web.ready", lambda request, business: False)
    routes._SITEMAP.update(at=0.0, xml="")
    app = FastAPI()
    app.include_router(routes.page_router)
    client = TestClient(app)
    assert "sai-chicken" in client.get("/s/sitemap.xml").text
    assert "x-robots-tag" not in client.get("/s/sai-chicken").headers
    assert client.get("/s/sai-chicken/o/none").headers.get("x-robots-tag") == "noindex"  # a customer's order never
    links.save(biz, OWNER, {"show_google": False})
    assert client.get("/s/sai-chicken").headers["x-robots-tag"] == "noindex"
