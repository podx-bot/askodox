from app.services import voice_tags


def setup_function(_):
    voice_tags.clear()


def test_tags_never_reach_the_screen_and_come_back_for_the_voice():
    reply = ("[curious] మీరు Place Order నొక్కగానే వెనకాల ఏం జరుగుతుందో తెలుసా? ముందు పేమెంట్ చెక్ అవుతుంది. "
             "[impressed] చివరగా, మీ ఇంటి దగ్గర పార్సిల్!")
    shown = voice_tags.take(reply)
    assert "[" not in shown
    assert shown.startswith("మీరు Place Order")
    spoken = voice_tags.for_speech(shown)
    assert spoken.startswith("[curious] మీరు")
    assert "[impressed] చివరగా" in spoken
    assert "పేమెంట్ చెక్ అవుతుంది." in spoken and "] ముందు" not in spoken


def test_unknown_tags_are_dropped_and_never_spoken():
    shown = voice_tags.take("[sheepish] రమేష్ గారు ఐదు వందలు బాకీ ఉన్నారు. [dramatic pause] సరే.")
    assert shown == "రమేష్ గారు ఐదు వందలు బాకీ ఉన్నారు. సరే."
    assert voice_tags.for_speech(shown) == shown


def test_whisper_is_kept_when_the_brain_chose_it_for_a_quiet_moment():
    # Owner 2026-12-07: whispering is fine by situation (a surprise, a secret, a sleeping baby), never for no reason.
    shown = voice_tags.take("[whispers] పాప నిద్రపోతోంది కదా, మెల్లగా లైట్ ఆపేయండి.")
    assert "[" not in shown
    assert voice_tags.for_speech(shown).startswith("[whispers] ")


def test_answer_card_marks_and_links_are_untouched():
    text = "జవాబు ఇది.\n[[more]]\nవివరాలు [ఇక్కడ](https://askodox.com)"
    assert voice_tags.take(text) == text


def test_payment_or_guide_text_without_a_recorded_sentence_stays_plain():
    voice_tags.take("[cheerfully] ఈ రోజు మూడు పేమెంట్స్ వచ్చాయి!")
    assert voice_tags.for_speech("రమేష్ గారి నుంచి 500 రూపాయలు వచ్చాయి.") == "రమేష్ గారి నుంచి 500 రూపాయలు వచ్చాయి."


def test_a_short_first_spoken_part_still_finds_its_tag():
    voice_tags.take("[sympathetic] ఇది చాలా బాధ కలిగించే విషయం, కానీ మనం కలిసి ఒక దారి చూద్దాం అండి.")
    assert voice_tags.for_speech("ఇది చాలా బాధ కలిగించే విషయం,").startswith("[sympathetic] ")


def test_stream_filter_hides_a_tag_split_over_pieces():
    got = []
    f = voice_tags.StreamFilter(got.append)
    for piece in ["హాయ్! [chee", "rfully] ఈ రోజు ", "బాగుంది. [[mo", "re]] వివరాలు"]:
        f.feed(piece)
    f.flush()
    text = "".join(got)
    assert "cheerfully" not in text and "[ch" not in text
    assert "[[more]]" in text
    assert "ఈ రోజు బాగుంది." in text


def test_wrapped_callback_keeps_text_done_and_hold():
    seen = []

    def on_text(piece):
        seen.append(piece)

    on_text.text_done = lambda: seen.append("DONE")
    on_text.hold = lambda t: seen.append(("HOLD", t))
    wrapped = voice_tags.wrap_on_text(on_text)
    wrapped("[laughs] బాగుంది")
    wrapped.hold("ఒక్క నిమిషం")
    wrapped.text_done()
    wrapped(None)
    assert "".join(p for p in seen if isinstance(p, str) and p != "DONE") == "బాగుంది"
    assert ("HOLD", "ఒక్క నిమిషం") in seen and "DONE" in seen and None in seen


def test_switch_off_keeps_tags_out_of_text_but_never_remembers(monkeypatch):
    monkeypatch.setenv("ASKODOX_VOICE_TAGS", "no")
    shown = voice_tags.take("[cheerfully] శుభవార్త!")
    assert shown == "శుభవార్త!"
    assert voice_tags.remembered_count() == 0


def test_only_v3_v4_models_get_tags():
    assert voice_tags.speaks_tags("eleven_v4_turbo")
    assert voice_tags.speaks_tags("eleven_v3")
    assert not voice_tags.speaks_tags("eleven_multilingual_v2")


def test_prompt_rules_allow_whisper_only_by_situation():
    rules = voice_tags.PROMPT_RULES
    assert "[whispers]" in rules and "Never whisper ordinary information" in rules
    assert "softly" in voice_tags.ALLOWED and "whispers" in voice_tags.ALLOWED
    assert "sheepish" in voice_tags.NEVER


def _speak_client(asked, model="eleven_v4_turbo"):
    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from app.api.routes.in_app_assistant import router

    class RecordingEleven:
        configured = True

        def __init__(self):
            self.model = model

        def synthesize(self, text, voice="automatic", locale="", timeout_seconds=None, **extra):
            asked.append((text, extra))
            return {"success": True, "content": b"ID3mp3", "model": model, "language_code": "te"}

    app = FastAPI()
    app.include_router(router)
    app.state.container = type("C", (), {"voice_assistant_service": None, "elevenlabs_tts": RecordingEleven()})()
    return TestClient(app)


def test_speak_route_gives_the_sentence_its_feeling_back():
    voice_tags.take("[cheerfully] ఈ రోజు మీకు మూడు పేమెంట్స్ వచ్చాయి! రమేష్ గారు ఐదు వందలు బాకీ ఉన్నారు.")
    asked = []
    client = _speak_client(asked)
    shown = "ఈ రోజు మీకు మూడు పేమెంట్స్ వచ్చాయి! రమేష్ గారు ఐదు వందలు బాకీ ఉన్నారు."
    assert client.post("/api/in-app/voice/speak", json={"text": shown, "locale": "te"}).status_code == 200
    text, extra = asked[-1]
    assert text.startswith("[cheerfully] ఈ రోజు") and "] రమేష్" not in text
    assert "model_override" not in extra


def test_the_new_look_phone_hears_telugu_amounts_as_words(monkeypatch):
    monkeypatch.delenv("ASKODOX_NUMBERS_ALOUD", raising=False)
    asked = []
    client = _speak_client(asked)
    line = {"text": "మొత్తం ₹1,280 అయ్యింది", "locale": "te"}
    client.post("/api/in-app/voice/speak", json=line)
    assert "₹1,280" in asked[-1][0]  # every other phone: as before
    client.post("/api/in-app/voice/speak", json={**line, "words": True})
    assert "వెయ్యి రెండు వందల ఎనభై రూపాయలు" in asked[-1][0]
    client.post("/api/in-app/voice/speak", json={**line, "words": True, "purpose": "guide"})
    assert "₹1,280" in asked[-1][0]  # recorded once, never changed


def test_guide_lines_stay_plain_and_use_the_full_quality_model():
    voice_tags.take("[cheerfully] ఇక్కడ నొక్కండి, మీ బిల్లు వస్తుంది.")
    asked = []
    client = _speak_client(asked)
    line = "ఇక్కడ నొక్కండి, మీ బిల్లు వస్తుంది."
    assert client.post("/api/in-app/voice/speak", json={"text": line, "locale": "te", "purpose": "guide"}).status_code == 200
    text, extra = asked[-1]
    assert text == line
    assert extra.get("keep") is True and extra.get("model_override") == "eleven_v4"


def test_old_models_never_get_a_tag_to_read_out():
    voice_tags.take("[laughs] భలే ప్రశ్న అడిగారు!")
    asked = []
    client = _speak_client(asked, model="eleven_multilingual_v2")
    client.post("/api/in-app/voice/speak", json={"text": "భలే ప్రశ్న అడిగారు!", "locale": "te"})
    assert asked[-1][0] == "భలే ప్రశ్న అడిగారు!"


def test_chat_route_keeps_tags_off_the_screen_and_tells_the_brain(monkeypatch):
    from fastapi.testclient import TestClient

    from server import app, container

    seen = []

    def decide(message, **kwargs):
        seen.append(kwargs.get("capabilities"))
        return {"reply": "[sympathetic] అయ్యో, అది బాధగా ఉంటుంది. ఇలా చేయండి.", "domain": "GENERAL",
                "transactional": False, "action": "", "confidence": 0.9, "entities": {}, "mode": "chat"}

    monkeypatch.setattr(container.universal_ai_assistant_service, "decide", decide, raising=False)
    body = TestClient(app).post("/api/in-app/assistant", json={"message": "నా ఫోన్ పోయింది", "locale": "te"}).json()
    assert "[" not in body["reply"] and body["reply"].startswith("అయ్యో")
    assert voice_tags.CAPABILITY not in (seen[-1] or [])  # nothing added to what the app sent
    assert voice_tags.for_speech("అయ్యో, అది బాధగా ఉంటుంది.").startswith("[sympathetic] ")


def test_only_the_speaking_app_gets_the_rule():
    assert voice_tags.prompt_block(["answer_card"]) == voice_tags.PROMPT_RULES
    assert voice_tags.prompt_block(["voice_tags"]) == voice_tags.PROMPT_RULES
    assert voice_tags.prompt_block([]) == "" and voice_tags.prompt_block(None) == ""
