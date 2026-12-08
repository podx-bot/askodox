

from app.services.speech_words import for_voice


def test_slash_between_words_is_said_as_or_in_the_reply_language():
    assert for_voice("షాప్ / టేబుల్ ఆర్డర్", "te") == "షాప్ లేదా టేబుల్ ఆర్డర్"
    assert for_voice("Buy / Sell", "en") == "Buy or Sell"
    assert for_voice("ఇల్లు/వంటగది") == "ఇల్లు లేదా వంటగది"
    assert for_voice("दुकान / टेबल", "") == "दुकान या टेबल"


def test_numbers_rates_dates_and_links_keep_their_slash():
    assert for_voice("₹160/kg", "te") == "₹160/kg"
    assert for_voice("12/12/2026", "te") == "12/12/2026"
    assert for_voice("see https://askodox.com/s/shop now", "en") == "see https://askodox.com/s/shop now"


def test_no_sarvam_voice_by_default(monkeypatch):
    """Owner 2026-12-09: ElevenLabs cannot speak -> 503, the app uses the phone voice; never the Sarvam voice."""
    monkeypatch.delenv("ASKODOX_SARVAM_VOICE", raising=False)
    from app.api.routes import in_app_assistant
    assert in_app_assistant._sarvam_voice_allowed() is False
    monkeypatch.setenv("ASKODOX_SARVAM_VOICE", "yes")
    assert in_app_assistant._sarvam_voice_allowed() is True
