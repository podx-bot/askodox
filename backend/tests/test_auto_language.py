"""Owner 2027-01-01, phone: "frize konali" and "dep frezee" were answered in English. "In Claude the language changes by itself; put it in that
mode, then everybody can speak in the language they want." The AI hears the language; code only remembers it. Made-up people only."""
from __future__ import annotations

import httpx

from app.services import auto_language as al
from app.services import elevenlabs_stt as ears
from app.services import read_script
from app.services import universal_ai_assistant_service as svc


def test_the_usual_language_is_learned_from_what_the_ai_heard(tmp_path):
    db = str(tmp_path / "a.db")
    assert al.remembered(db, "u1") == ("", "", False)
    al.learn(db, "u1", "te", "frize konali")
    al.learn(db, "u1", "en", "ok")  # one word says nothing about a person
    al.learn(db, "u1", "en", "12345 67")
    assert al.remembered(db, "u1") == ("", "te", True)
    al.learn(db, "u1", "te", "inka em cheyali")
    al.learn(db, "u1", "en", "show me the cheapest one")
    assert al.remembered(db, "u1")[1] == "te", "one English sentence does not change who they are"
    for _ in range(al.TURNS_KEPT):
        al.learn(db, "u1", "hi", "mujhe yeh chahiye")
    assert al.remembered(db, "u1")[1] == "hi", "they moved to another language"
    assert al.remembered(db, "u2") == ("", "", False)
    al.learn(db, "", "te", "frize konali")
    al.learn(db, "u3", "klingon", "frize konali")
    assert al.remembered(db, "u3") == ("", "", False)


def test_a_wish_in_words_is_kept_until_they_say_otherwise(tmp_path):
    db = str(tmp_path / "a.db")
    al.learn(db, "u1", "hi", "from now on answer in Hindi", "hi")
    al.learn(db, "u1", "te", "naku idi ardham kaledu")
    assert al.remembered(db, "u1")[0] == "hi" and al.keep(db, "u1", [], "en") == ("hi", "hi")
    al.learn(db, "u1", "te", "nenu matlade bhashalo cheppu", "auto")
    assert al.remembered(db, "u1")[0] == ""


def test_what_to_keep_when_the_words_show_none(tmp_path):
    db = str(tmp_path / "a.db")
    talk = [{"role": "user", "text": "నాకు ఫ్రిజ్ కావాలి"}, {"role": "assistant", "text": "Which size do you want?"}, {"role": "user", "text": "ok"}]
    assert al.keep(db, "u1", talk, "en") == ("", "te"), "this talk, never our own English answer"
    assert al.keep(db, "u1", [], "hi") == ("", "hi"), "nothing known: the phone"
    assert al.keep(db, "u1", [], "en", earlier=lambda: ["Food: chicken", "చికెన్ రేటు ఎంత", "నా షాప్ లింక్"]) == ("", "te"), "what they asked before this was kept"
    al.learn(db, "u1", "ta", "fridge vaanganum")
    assert al.keep(db, "u1", [], "en", earlier=lambda: 1 / 0) == ("", "ta"), "known: nothing else is read"
    assert al.keep(db, "", [], "te-IN") == ("", "te") and al.keep(db, "", [], "") == ("", "")


def test_the_rule_the_ai_gets():
    caps = [al.CAPABILITY + "te"]
    rule = svc._reply_language_rule("en", "dep frezee", caps)
    assert "answer in Telugu" in rule and "no setting" in rule and "LETTERS: the same as theirs" in rule
    assert "READ ONLY" in svc._reply_language_rule("en", "x", [*caps, "read_native"]) and "cannot read the native" in svc._reply_language_rule("en", "x", [*caps, "read_latin"])
    assert "IN A NAMED LANGUAGE" in svc._reply_language_rule("en", "translate this into Telugu", caps)
    assert "earlier messages" in svc._reply_language_rule("", "x", [al.CAPABILITY])
    wished = svc._reply_language_rule("te", "naku kavali", [*caps, al.WISH + "hi"])
    assert "Hindi" in wished and "no setting" not in wished
    now = al.json_keys(caps)
    assert "VERY FIRST two keys" in now and '"none" -> "lang" is Telugu' in now and al.json_keys([]) == ""
    assert '"lang" is Hindi, whatever' in al.json_keys([*caps, al.WISH + "hi"])
    assert al.told({"shows": "none", "lang": "Telugu", "lang_wish": "AUTO"}) == {"lang": "te", "lang_wish": "auto"}
    assert al.told({"shows": "te", "lang": "xx"}) == {"shows": "te"} and al.told(None) == {}


def test_the_chip_for_the_other_letters_also_for_words_no_table_knows():
    reply = "Sare. Ye frize konali?"
    assert read_script.offer("frize konali", "en", reply) == "" and read_script.offer("frize konali", "te", reply, heard="te") == read_script.CHIPS["te"]
    assert read_script.offer("show me a fridge", "en", "Here you go.", heard="en") == ""


def _chat(monkeypatch, tmp_path, answers):
    from fastapi.testclient import TestClient

    from app.services.session_tokens import issue_token
    from server import app, container

    seen = []

    def decide(message, **kwargs):
        seen.append((kwargs.get("locale"), [c for c in kwargs.get("capabilities") or [] if c.startswith((al.CAPABILITY, al.WISH))]))
        return {"domain": "GENERAL", "transactional": False, "action": "chat", "confidence": 0.9, "entities": {}, "mode": "chat", **answers[len(seen) - 1]}

    monkeypatch.setattr(container.universal_ai_assistant_service, "decide", decide, raising=False)
    user = f"app-phone-91{abs(hash(str(tmp_path))) % 10**10:010d}"
    head = {"Authorization": "Bearer " + issue_token(user, container.settings.session_token_secret)}
    client = TestClient(app)

    def say(text, history=(), **more):
        return client.post("/api/in-app/assistant", headers=head, json={
            "message": text, "locale": "en", "capabilities": ["suggestions", "lang_lock"], "history": list(history), **more}).json()

    return say, seen


def test_his_two_messages_through_the_whole_chat(monkeypatch, tmp_path):
    say, seen = _chat(monkeypatch, tmp_path, [
        {"reply": "Sare, ye size frize kavali meeku?", "lang": "te", "shows": "te"}, {"reply": "Deep freezer a? Enni litres kavali?", "lang": "te"},
        {"reply": "Which size do you need?", "lang": "en", "shows": "en"}, {"reply": "ठीक है", "lang": "hi", "lang_wish": "hi"}, {"reply": "ठीक है, बताइए", "lang": "hi"}])
    first = say("frize konali")
    assert first["reply_language"] == "te" and first["suggestions"][0] == read_script.CHIPS["te"]
    assert seen[0] == ("en", ["auto_language:en"])
    second = say("dep frezee")  # a new chat: the buttons are English, he is not
    assert seen[1] == ("te", ["auto_language:te"]) and second["reply_language"] == "te"
    third = say("I need a washing machine for a family of four")
    assert third["reply_language"] == "en"
    say("from now on answer me in Hindi")
    fifth = say("naku washing machine kavali")
    assert seen[4] == ("hi", ["auto_language:hi", "language_wish:hi"]) and fifth["reply_language"] == "hi"


def test_a_product_name_typed_in_a_talk_in_telugu_letters_keeps_those_letters(monkeypatch, tmp_path):
    from server import container

    say, _ = _chat(monkeypatch, tmp_path, [{"reply": "డీప్ ఫ్రీజర్ ఎన్ని లీటర్లు కావాలి?", "lang": "te"}])
    monkeypatch.setattr(container.universal_ai_assistant_service, "write_text", lambda *a, **k: 1 / 0, raising=False)
    told = say("dep frezee", [{"role": "user", "text": "నాకు ఫ్రిజ్ కావాలి"}, {"role": "assistant", "text": "ఎంత పెద్దది?"}])
    assert told["reply"].startswith("డీప్")


# ------------------------------------------------------------------------------------------------------------ the mic
def _ears(answers):
    sent = []

    def answer(request):
        sent.append(b'name="language_code"' in request.content)
        return httpx.Response(200, json=answers[len(sent) - 1])

    return sent, httpx.Client(transport=httpx.MockTransport(answer))


def test_the_mic_hears_the_language_itself():
    long = b"x" * (ears.SHORT_BYTES + 1)
    telugu, english = {"text": "నాకు ఫ్రిజ్ కావాలి", "language_code": "tel", "language_probability": 0.97}, {"text": "naku", "language_code": "eng", "language_probability": 0.4}
    sent, client = _ears([telugu])
    assert ears.transcribe(long, locale="hi", key="k", client=client)["transcript"] == telugu["text"] and sent == [False]
    sent, client = _ears([english, telugu])  # not sure, and not theirs: once more with theirs
    got = ears.transcribe(long, locale="te", key="k", client=client)
    assert got["transcript"] == telugu["text"] and got["asked_again"] and sent == [False, True]
    sent, client = _ears([{**telugu, "language_code": "spa", "language_probability": 0.9}, telugu])  # nobody here speaks it
    assert ears.transcribe(long, locale="te", key="k", client=client)["asked_again"] and len(sent) == 2
    sent, client = _ears([{**english, "language_probability": 0.95}])
    assert ears.transcribe(long, locale="te", key="k", client=client)["language_code"] == "eng" and len(sent) == 1, "a Telugu person speaking English"
    sent, client = _ears([telugu])
    ears.transcribe(b"short", locale="en", key="k", client=client)
    assert sent == [False], "English is what a phone says when nobody chose"
    sent, client = _ears([telugu])
    ears.transcribe(b"short", locale="te-IN", key="k", client=client)
    assert sent == [True]


def test_it_goes_with_the_account():
    from app.api.routes import account_privacy
    from app.services import tidy_up
    import inspect

    assert "spoken_languages" in inspect.getsource(account_privacy) and "spoken_languages" in inspect.getsource(tidy_up)
