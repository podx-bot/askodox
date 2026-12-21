"""Owner phone tests 2026-12-16: a chicken shop got every shop's list, a beauty parlour got invented taps."""
from __future__ import annotations

from app.services import business_kit, kit_pages, script_match


def test_every_way_of_working_and_tool_has_its_page():
    assert set(kit_pages.FLOW_PAGES) == set(business_kit.FLOWS)
    assert set(kit_pages.TOOL_PAGES) == set(business_kit.OPTIONAL_TOOLS)


def test_every_kind_in_the_kit_gets_pages():
    for category in business_kit.categories():
        for kind in category["subs"]:
            assert kit_pages.pages_for(kind), kind["key"]


def test_a_chicken_shop_hears_about_birds_and_kilos_first():
    block = kit_pages.prompt_block("నాకు చికెన్ షాప్ ఉంది. ASKODOX నాకు ఏమేమి పనులు చేస్తుంది?")
    assert "Yield & rates" in block and block.index("Yield & rates") < block.index("Counter bill")


def test_a_parlour_gets_the_real_booking_taps():
    block = kit_pages.prompt_block("naku beauty parlour undi, appointments ela rasukovali?")
    assert "What can be booked" in block and "Add a booking" in block and "no reminder" in block


def test_other_kinds_and_follow_ups():
    for text, page in (("I run a gym", "Members & attendance"), ("naa mobile repair shop", "Job cards"),
                       ("మా స్కూల్ ఉంది", "Classes & attendance"), ("maa lodge lo rooms", "Bookings")):
        assert page in kit_pages.prompt_block(text), text
    history = [{"role": "user", "text": "I run a gym"}, {"role": "assistant", "text": "Nice, chicken is healthy."}]
    assert "Members & attendance" in kit_pages.prompt_block("inka em chestundi?", history)
    assert kit_pages.prompt_block("what is photosynthesis") == "" and kit_pages.prompt_block("") == ""


def test_a_few_telugu_words_in_an_english_letter_answer_are_found():
    typed = "naku beauty parlour undi, appointments ela rasukovali?"
    mixed = ("Mee beauty parlour appointments ni ASKODOX lo Bookings page lo rasukovachu. Customer peru, phone number "
             "enter cheyyandi, time select cheyyandi.\n\nజాగ్రత్తలు:\n- app ఆ slot ni block chestundi")
    assert script_match.stray_native(typed, mixed)
    assert not script_match.stray_native(typed, "బుకింగ్స్ పేజీలో రాసుకోవచ్చు. ముందు కుర్చీలు చేర్చండి.")
    assert not script_match.stray_native("నాకు పార్లర్ ఉంది", mixed)


def test_a_guide_has_no_filler_warnings_and_starts_with_the_biggest_thing():
    """2026-12-16, "our power bill is high": a pressure cooker as an electric appliance, two warnings that said nothing."""
    from app.services.universal_ai_assistant_service import GUIDE_ANSWER_RULES

    assert "none = leave the heading out" in GUIDE_ANSWER_RULES and "BIGGEST" in GUIDE_ANSWER_RULES


def test_an_everyday_question_gets_a_short_advice():
    """2026-12-16, "four of us, how many litres of fridge?": right answer, then seven headings and an English phrase."""
    import inspect

    from app.services.universal_ai_assistant_service import UniversalAIAssistantService

    source = inspect.getsource(UniversalAIAssistantService._advise)
    assert "SIZE THE ANSWER TO THE QUESTION FIRST" in source and "show me options" not in source


def test_a_refused_return_gets_the_whole_ladder():
    """2026-12-16, "the saree came in another colour, they will not take it back": good steps, but no consumer helpline."""
    from app.services.universal_ai_assistant_service import OUTSIDE_SERVICES_AND_LEARNING_RULES as rules

    assert "1915" in rules and "consumerhelpline.gov.in" in rules and "grievance officer" in rules
