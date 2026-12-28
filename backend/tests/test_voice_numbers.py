"""Numbers said properly in every language (services/voice_numbers.py)."""
import pytest

from app.services.voice_numbers import _HI, aloud, hindi


def test_hindi_numbers():
    assert len(_HI) == len(set(_HI)) == 100
    assert hindi(1280) == "एक हज़ार दो सौ अस्सी" and hindi(250000) == "दो लाख पचास हज़ार" and hindi(0) == "शून्य"


@pytest.mark.parametrize("line, said", [
    ("आपका बिल ₹1,280 है", "आपका बिल एक हज़ार दो सौ अस्सी रुपये है"),
    ("2.5 kg चिकन, ₹60/kg", "ढाई किलो चिकन, साठ रुपये प्रति किलो"),
    ("शाम 5:30 PM तक", "शाम साढ़े पाँच बजे तक"),
    ("OTP 4821 बताएँ", "OTP चार आठ दो एक बताएँ"),
    ("INV/2627/000010 बन गया", "बिल नंबर दस बन गया"),
    ("98765 43210 पर फ़ोन करें", "नौ आठ सात छह पाँच चार तीन दो एक शून्य पर फ़ोन करें"),
    ("₹500-600 में मिलेगा, 5% छूट", "पाँच सौ से छह सौ रुपये में मिलेगा, पाँच प्रतिशत छूट"),
    ("₹1.50 दें", "एक रुपया पचास पैसे दें"),
    ("https://a.in/₹50 देखें", "https://a.in/₹50 देखें"),
    ("3 आइटम, 12/12/2026", "3 आइटम, 12/12/2026"),
])
def test_hindi_lines(line, said):
    assert aloud(line, "hi-IN") == said


def test_other_languages_say_the_unit_in_their_own_word():
    assert aloud("உங்கள் பில் ₹1,280, 2.5 kg", "ta-IN") == "உங்கள் பில் 1280 ரூபாய், 2.5 கிலோ"
    assert aloud("OTP 4821, 5% ছাড়, ₹50", "bn") == "OTP 4 8 2 1, 5 শতাংশ ছাড়, 50 টাকা"
    assert aloud("बिल ₹500 आहे", "mr-IN") == "बिल 500 रुपये आहे"
    assert aloud("INV/2627/000010 ಆಯಿತು", "kn") == "ಬಿಲ್ ನಂಬರ್ 10 ಆಯಿತು"


def test_telugu_and_english_stay_with_their_own_rules():
    assert aloud("బిల్లు ₹500", "hi") == "బిల్లు ఐదు వందల రూపాయలు"
    assert aloud("Bill ₹500", "en") == "Bill ₹500"
    assert aloud("", "hi") == "" and aloud(None) == ""
