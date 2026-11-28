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
SEARCH = [
    ("Samsung S23 review videos", ""),
    ("show me videos of iPhone 15", ""),
    ("iPhone 15 unboxing", ""),
    ("S23 review videos chupinchandi", ""),
    ("సామ్‌సంగ్ S23 రివ్యూ వీడియోలు చూపించండి", ""),
    ("any good videos about Oppo Find X10?", "search_videos"),  # the routing model decided it is a video search
]


@pytest.mark.parametrize("text", ANSWER)
def test_a_question_about_videos_is_not_a_video_search(text):
    assert S._video_demanded(text, "") is False


@pytest.mark.parametrize("text,action", SEARCH)
def test_a_request_for_videos_still_searches(text, action):
    assert S._video_demanded(text, action) is True
