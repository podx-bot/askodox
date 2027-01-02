"""Owner 2026-12-16: "I type in English letters, but I can read only Telugu letters" -- everyone's own choice, kept."""
from __future__ import annotations

from app.services import ai_choice, answer_library, read_script
from app.services import universal_ai_assistant_service as svc

TE = "మీ కరెంట్ బిల్లు తగ్గాలంటే ముందు ఏసీ, గీజర్ వాడకం చూడండి."
TL = "Mee current bill taggalante mundu AC, geyser vaadakam choodandi."
ASK = "ma intlo current bill ekkuva vastundi, ela tagginchali?"


def test_a_choice_is_kept_per_person_and_can_change(tmp_path):
    db = str(tmp_path / "a.db")
    assert read_script.choice(db, "u1", ASK, []) == ""
    read_script.save(db, "u1", read_script.NATIVE)
    read_script.save(db, "u1", "nonsense")
    assert read_script.choice(db, "u1", ASK, []) == "native" and read_script.choice(db, "u2", ASK, []) == ""
    assert read_script.choice(db, "u1", "English letters lo cheppu", []) == "latin"
    read_script.save(db, "u1", read_script.LATIN)
    assert read_script.saved(db, "u1") == "latin"


def test_a_guest_keeps_it_inside_the_chat(tmp_path):
    db = str(tmp_path / "a.db")
    history = [{"role": "user", "text": ASK}, {"role": "assistant", "text": TL},
               {"role": "user", "text": read_script.CHIPS["te"]}, {"role": "assistant", "text": TE}]
    assert read_script.choice(db, "", "inka em cheyali?", history) == "native"


def test_the_offer_is_the_other_letters_in_every_language():
    assert read_script.offer(ASK, "te", TL) == read_script.CHIPS["te"]
    assert read_script.offer(ASK, "te", TE) == read_script.LATIN_CHIPS["te"]
    assert read_script.offer("నాకు బిల్లు ఎక్కువ", "te", TE) == "" and read_script.offer("how to cook rice", "en", "Boil it.") == ""
    for lang, chip in read_script.CHIPS.items():
        assert read_script.tapped(f"  {chip} ") == "native" and len(chip) <= 40, lang


def test_a_yes_alone_gets_the_chip_of_their_own_language():
    answer = "Sare, lakshmi ki BP tablets gurthu cheyyadaniki reminder set chesthanu. Prathi roju 08:00 ki gurthu chestundi."
    assert read_script.offer("avunu", "te", answer) == read_script.CHIPS["te"]  # the table takes the answer for Punjabi


def test_the_prompt_rule_follows_the_choice_not_the_typing():
    native = svc._reply_language_rule("te", ASK, ["read_native"])
    latin = svc._reply_language_rule("te", "నా బిల్లు", ["read_latin"])
    assert "native script" in native and "READ ONLY" in native and "WRITTEN IN ENGLISH LETTERS" in latin
    assert "WRITTEN IN ENGLISH LETTERS" in svc._reply_language_rule("te", ASK, []), "no choice = as typed, as before"
    assert "own native script, also when" in svc._reply_language_rule("hi", "bijli bill kaise kam kare", ["read_native"])


def test_a_slip_into_english_letters_is_rewritten_once():
    class Brain:
        def __init__(self, text):
            self.text, self.calls = text, 0

        def write_text(self, prompt, max_tokens=0):
            self.calls += 1
            return self.text

    good, bad = Brain(TE), Brain("sorry")
    assert read_script.to_native(good, ASK, "te", TL) == TE
    assert read_script.to_native(bad, ASK, "te", TL) == TL, "a bad rewrite never replaces the answer"
    assert read_script.to_native(good, ASK, "te", TE) == TE and good.calls == 1
    assert read_script.to_native(good, "how to cook rice", "en", "Boil the rice well.") == "Boil the rice well."


def test_the_ai_may_say_the_choice_and_kept_answers_never_mix():
    assert ai_choice.read({"letters": "native"})["letters"] == "native" and ai_choice.read({"letters": "x"})["letters"] == ""
    assert answer_library.key("q", "te", ["read_native"]) != answer_library.key("q", "te", [])


def test_the_whole_way_in_the_chat(monkeypatch):
    from fastapi.testclient import TestClient

    from app.services.session_tokens import issue_token
    from server import app, container

    seen = []

    def decide(message, **kwargs):
        caps = kwargs.get("capabilities") or []
        seen.append((caps, kwargs.get("locale")))
        return {"reply": TE if "read_native" in caps else TL, "domain": "GENERAL", "transactional": False, "action": "chat",
                "confidence": 0.9, "entities": {}, "mode": "chat"}

    monkeypatch.setattr(container.universal_ai_assistant_service, "decide", decide, raising=False)
    head = {"Authorization": "Bearer " + issue_token("reader-1", container.settings.session_token_secret)}
    client = TestClient(app)

    def say(text, history=()):
        return client.post("/api/in-app/assistant", headers=head, json={
            "message": text, "locale": "te", "capabilities": ["suggestions", "lang_lock"], "history": list(history)}).json()

    first = say(ASK)
    assert first["reply"] == TL and first["suggestions"][0] == read_script.CHIPS["te"]
    second = say(read_script.CHIPS["te"], [{"role": "user", "text": ASK}, {"role": "assistant", "text": TL}])
    assert second["reply"] == TE and seen[-1][1] == "te"
    third = say("fridge konali, enni litres?")  # a new chat, typed in English letters again
    assert third["reply"] == TE and not third["suggestions"]
