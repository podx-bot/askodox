from app.services.universal_external_result_service import UniversalExternalResultService, UniversalOnlineFallbackService


def test_normal_destination_is_used_when_no_affiliate_mapping_exists():
    rows = UniversalExternalResultService.resolve(
        category="product",
        subject="laptop",
        providers=[
            {
                "provider_id": "official-store",
                "category": "product",
                "normal_url": "https://official.example/laptops",
            }
        ],
    )

    assert rows[0]["source"] == "online"
    assert rows[0]["destination_url"] == "https://official.example/laptops"
    assert rows[0]["affiliate"] is False


def test_active_affiliate_mapping_resolves_query_template_without_commission_ranking():
    rows = UniversalExternalResultService.resolve(
        category="product",
        subject="blue laptop",
        providers=[
            {
                "provider_id": "partner",
                "category": "product",
                "normal_url": "https://official.example/search",
                "affiliate_url_template": "https://partner.example/search?q={query}",
            }
        ],
    )

    assert rows[0]["destination_url"] == "https://partner.example/search?q=blue+laptop"
    assert rows[0]["affiliate"] is True
    assert rows[0]["disclosure"] == "Affiliate link"


def test_invalid_or_inactive_destinations_are_not_exposed():
    rows = UniversalExternalResultService.resolve(
        category="product",
        subject="phone",
        providers=[
            {"provider_id": "off", "category": "product", "active": False, "normal_url": "https://off.example"},
            {"provider_id": "bad", "category": "product", "normal_url": "javascript:alert(1)"},
        ],
    )

    assert rows == []


def test_mapping_order_is_preserved_for_relevance():
    rows = UniversalExternalResultService.resolve(
        category="product",
        subject="phone",
        providers=[
            {
                "provider_id": "same",
                "category": "product",
                "normal_url": "https://first.example",
            },
            {
                "provider_id": "same",
                "category": "phone",
                "normal_url": "https://duplicate.example",
            },
        ],
    )

    assert [row["destination_url"] for row in rows] == [
        "https://first.example",
        "https://duplicate.example",
    ]

def _marketplace_rows(rows):
    def search(query, limit):
        return rows
    search.configured = True
    search.last_error = False
    return search


def test_marketplace_card_opens_a_product_page_not_a_search_page():
    from app.services.universal_external_result_service import is_listing_page
    rows = [
        {"url": "https://www.amazon.in/s?k=gaming+phone", "title": "gaming phone - Buy Online at Best Prices", "snippet": "Shop gaming phone price from Rs 14,999"},
        {"url": "https://www.amazon.in/Acme-Phone-128GB/dp/B0TEST1234", "title": "Acme Phone 128GB - Buy Online", "snippet": "Acme Phone price Rs 14,999 buy"},
    ]
    service = UniversalOnlineFallbackService(_marketplace_rows(rows))
    items = service.marketplaces(category="product", subject="gaming phone",
                                 sites={"amazon": ("amazon.in", "Amazon.in")})
    assert [item["destination_url"] for item in items] == ["https://www.amazon.in/Acme-Phone-128GB/dp/B0TEST1234"]
    assert service.filtered.get("listing_page") == 1
    assert is_listing_page("https://www.flipkart.com/search?q=phone")
    assert not is_listing_page("https://www.flipkart.com/acme-phone/p/itm123?pid=MOB1")


def test_marketplace_searches_again_for_a_product_page_when_the_store_gave_only_its_search_page():
    # Owner 2026-12-10: never a "go and search on Amazon" card -- find the product page of what was asked.
    listing = [{"url": "https://www.amazon.in/Second-Hand-Cctv-Camera/s?k=cctv+camera", "title": "Amazon.in: Second Hand Cctv Camera", "snippet": "cctv camera price Rs 1,499"}]
    product = [{"url": "https://www.amazon.in/CP-PLUS-Camera/dp/B0TEST5678", "title": "CP PLUS CCTV Camera", "snippet": "CCTV camera price Rs 1,499 buy"}]
    asked = []

    def search(query, limit):
        asked.append(query)
        return listing if len(asked) == 1 else product + listing
    search.configured = True
    search.last_error = False
    service = UniversalOnlineFallbackService(search)
    items = service.marketplaces(category="product", subject="cctv camera",
                                 sites={"amazon": ("amazon.in", "Amazon.in")})
    assert [item["destination_url"] for item in items] == ["https://www.amazon.in/CP-PLUS-Camera/dp/B0TEST5678"]
    assert len(asked) == 2 and "site:amazon.in" in asked[1]


def test_marketplace_shows_no_card_when_only_a_search_page_exists():
    rows = [{"url": "https://www.flipkart.com/search?q=gaming+phone", "title": "gaming phone - Buy Online", "snippet": "gaming phone price Rs 14,999 buy"}]
    service = UniversalOnlineFallbackService(_marketplace_rows(rows))
    items = service.marketplaces(category="product", subject="gaming phone",
                                 sites={"flipkart": ("flipkart.com", "Flipkart")})
    assert items == []
    assert service.filtered.get("listing_page")

