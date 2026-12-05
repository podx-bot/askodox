"""Guard (owner 2026-12-05: "ఈ పదం వస్తే cards అని నేను ఎప్పుడైనా చెప్పానా?"): result cards are the AI's decision, never
a word's. Only two places may set a search on by themselves, and both are gated by the AI's own action or the
person's own tap on a yes chip. A new word rule that forces a search fails here -- offer a yes / no instead
(offer_chips / offer_question), see .claude/rules/ai-decides-cards.md."""
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1] / "app" / "services" / "universal_ai_assistant_service.py"


def test_only_the_ai_or_the_persons_tap_turns_a_search_on():
    text = SOURCE.read_text(encoding="utf-8")
    assert text.count("transactional = True") == 2, (
        "a new place forces a search -- the AI decides; offer one yes / no instead (offer_chips)")
    assert "elif self._video_demanded(said, model_action) and self._video_search_wanted(" in text
    assert 'elif self._asks_where_to_get(said) or self.tapped_offer(said, "shops"):' in text
    gate = text.index('elif self._asks_where_to_get(said) and not (transactional or action in {')
    assert gate < text.index('elif self._asks_where_to_get(said) or self.tapped_offer(said, "shops"):')


def test_video_search_needs_the_ais_action_or_the_tap():
    from app.services.universal_ai_assistant_service import UniversalAIAssistantService as S

    assert S._video_demanded("Samsung S23 review videos chupinchu", "") is False
    assert S._video_demanded("Samsung S23 review videos chupinchu", "search_videos") is True
    assert S._video_demanded("Show videos", "") is True
