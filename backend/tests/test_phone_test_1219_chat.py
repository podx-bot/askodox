"""Phone test 2026-12-19 (questions 38-50), chat side."""
from app.services import app_facts, deep_think
from app.services import universal_ai_assistant_service as uas


def test_the_bigger_job_offer_waits_for_the_planners_fuller():
    # a loan-fraud warning / a child's fever: hard, but a fuller version gives nothing more
    assert not deep_think.should_offer("hard", "chat", False, False)
    assert deep_think.should_offer("hard", "chat", False, True)
    assert deep_think.should_offer("hard", "chat", False)  # an older caller
    assert '"fuller": true|false' in uas.PLANNER_PROMPT and "fraud / scam / danger" in uas.PLANNER_PROMPT


def test_expiry_questions_get_the_photo_and_the_daily_notification():
    fact = dict((fid, f) for fid, _w, f in app_facts.FACTS)["expiry_alerts"]
    assert "Bill photo" in fact and "ONE notification" in fact and "15 days" in fact
    assert app_facts.matches("గడువు అయిపోయే మందులు ముందే ఎలా తెలుస్తాయి? expiry")


def test_follow_up_about_listed_shops_never_repeats_an_earlier_question():
    import inspect
    src = inspect.getsource(uas)
    assert "who comes home / does home service" in src
    assert "never ask them again for a detail you already asked in an earlier turn" in src


def test_electric_current_is_not_a_live_fact():
    from app.services import live_lookup
    assert live_lookup.lookup_kind("పది ఓమ్ ల రెసిస్టర్ ని ఐదు వోల్టుల బ్యాటరీకి కలిపాను. ఎంత current ప్రవహిస్తుంది?") is None
    assert live_lookup.lookup_kind("what is the current gold price") == "quick"
