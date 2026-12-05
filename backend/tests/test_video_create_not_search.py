"""Asking ASKODOX to MAKE a video is never a video search or a shopping deal (owner phone test 2026-12-05: "ఈ వీడియో
క్రియేట్ చేయగలుగుతారా?" with two photos showed a nearby electronics shop and a ₹343 voice recorder)."""
from app.services.universal_ai_assistant_service import UniversalAIAssistantService as S

CREATE = [
    "ఫస్ట్ ఫోటో బ్రహ్మ బొట్టు స్టైల్ లో, సెకండ్ నేను. ఇప్పుడు బొట్టు నన్ను ఇలా చెబుతున్నట్టుగా, ఇలా తిడుతున్నట్టుగా "
    "ఇలా ఏమన్నా ఈ వీడియో క్రియేట్ చేయగలుగుతారా?",
    "ఈ ఫోటోలతో ఒక రీల్ తయారు చేయండి",
    "can you make a video from these two photos",
    "create a reel of my shop",
    "is photo se video banao",
    "इन फोटो से वीडियो बना दो",
    "video cheyyi ee photos tho",
]
NOT_CREATE = [
    "Samsung S23 review videos",
    "మనవళ్లని చూడటానికి వాట్సాప్ వీడియో కాల్ ఎలా చేయాలి?",
    "How do I make a video call on WhatsApp?",
    "సామ్‌సంగ్ S23 రివ్యూ వీడియోలు చూపించండి",
    "show me videos of iPhone 15",
]


def test_making_a_video_is_recognised():
    for text in CREATE:
        assert S._asks_to_create_video(text), text


def test_making_a_video_is_never_a_video_search():
    for text in CREATE:
        assert S._video_demanded(text, "search_videos") is False, text


def test_searches_and_video_calls_are_not_making():
    for text in NOT_CREATE:
        assert not S._asks_to_create_video(text), text
    assert S._video_offer("Samsung S23 review videos") is True
    assert S._video_demanded("Samsung S23 review videos", "search_videos") is True


def test_reply_asks_for_the_photos_in_each_language():
    from app.services import photo_video

    assert S._video_create_reply("te-IN") == photo_video.LINES["te"]["need_photos"]
    assert S._video_create_reply("hi-IN") == photo_video.LINES["hi"]["need_photos"]
    assert S._video_create_reply("en") == photo_video.LINES["en"]["need_photos"]
