"""Owner 2026-11-30: the Command Center is ONE search -- own words, Telugu / English / Tenglish, find the pages."""

from app.api.routes import admin_console
from app.api.routes.admin_console_nav import SEARCH_WORDS


def test_search_words_reach_the_console_page():
    assert "__SEARCH_WORDS_JSON__" not in admin_console.PAGE
    assert "SEARCH_WORDS=" in admin_console.PAGE and "డబ్బులు" in admin_console.PAGE


def test_problem_words_map_to_a_group():
    flat = {w for group in SEARCH_WORDS for w in group}
    for word in ["డబ్బులు", "రావట్లేదు", "complaint", "క్యాబ్", "తప్పు", "సౌండ్"]:
        assert word in flat, word
    assert all(len(group) == len(set(group)) for group in SEARCH_WORDS)
