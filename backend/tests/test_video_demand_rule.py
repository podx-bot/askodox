"""A question that only MENTIONS videos / YouTube is answered, not searched (chat-quality run 2026-11-28: "Sure -- looking for real
videos and reviews." came back for a toddler screen-time question, a WhatsApp video call how-to and a YouTube income question)."""
import pytest

from app.services.universal_ai_assistant_service import UniversalAIAssistantService as S

ANSWER = [
    "Is it okay to give my 2 year old a phone to watch videos?",
    "How do I use WhatsApp video call to see my grandchildren? I am a beginner.",
    "How can I earn from a YouTube channel?",
    "మనవళ్లని చూడటానికి వాట్సాప్ వీడియో కాల్ ఎలా చేయాలి?",
    "యూట్యూబ్ ఛానల్ నుంచి ఎలా సంపాదించవచ్చు?",
    "यूट्यूब से कमाई कैसे करें?",
    "YouTube channel nundi ela sampadinchali?",
]
WORDS_ONLY = [
    "Samsung S23 review videos",
    "show me videos of iPhone 15",
    "iPhone 15 unboxing",
    "S23 review videos chupinchandi",
    "సామ్‌సంగ్ S23 రివ్యూ వీడియోలు చూపించండి",
]


@pytest.mark.parametrize("text", ANSWER)
def test_a_question_about_videos_is_not_a_video_search(text):
    assert S._video_demanded(text, "") is False
    assert S._video_offer(text) is False


@pytest.mark.parametrize("text", WORDS_ONLY)
def test_words_alone_never_search_they_only_offer(text):
    # Owner 2026-12-05: result cards are the AI's decision, never a word's. Words that look like "show videos" while
    # the AI chose an answer get ONE yes / no offer, not a search.
    assert S._video_demanded(text, "") is False
    assert S._video_offer(text) is True


@pytest.mark.parametrize("text,action", [
    ("any good videos about Oppo Find X10?", "search_videos"),
    ("Samsung S23 review videos", "search_reviews"),
    ("Samsung S23 review videos", "find_videos"),
])
def test_the_ai_choosing_a_search_searches(text, action):
    assert S._video_demanded(text, action) is True


@pytest.mark.parametrize("chip", ["వీడియోలు చూపించు", "वीडियो दिखाओ", "Show videos", "show videos"])
def test_tapping_the_yes_chip_searches(chip):
    assert S._video_demanded(chip, "") is True
    assert S.tapped_offer(chip, "videos")


def test_making_a_video_is_never_a_search_even_if_the_ai_says_so():
    assert S._video_demanded("ఈ ఫోటోలతో వీడియో క్రియేట్ చేయండి", "search_videos") is False
