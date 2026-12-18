"""Owner phone test 2026-12-18: a buy ask got a repair shop as the nearby card; drafts left [blanks]."""
from app.services import universal_multi_source_result_service as ms
from app.services import universal_ai_assistant_service as svc


def test_a_repair_shop_is_not_a_seller_for_a_buy_ask():
    assert ms._REPAIR_PLACE.search("Whirlpool Refrigerator Washing Machine Repair Service")
    assert ms._REPAIR_PLACE.search("Sri Sai Mobile Service Centre")
    assert not ms._REPAIR_PLACE.search("Sathya Agencies - Electronics and Home Appliances")
    assert not ms._REPAIR_PLACE.search("Croma - Benz Circle")


def test_a_draft_is_written_ready_to_send_without_blanks():
    assert "instead of leaving [blanks]" in svc.DRAFT_FIRST_RULES
    assert "with [placeholders] for unknown details" not in svc.DRAFT_FIRST_RULES
