"""Owner 2027-01-01, phone: "frize konali" and "dep frezee" were answered in English. "In Claude the language changes by itself; put it in that
mode, then everybody can speak in the language they want." The AI hears the language; code only remembers it. Made-up people only."""
from __future__ import annotations

import json
import time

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
    al.learn(db, "u4", "hi", "मुझे फ्रिज लेना है")
    assert al.remembered(db, "u4")[1] == "hi", "words in their own script count too"
    al.learn(db, "", "te", "frize konali")
    al.learn(db, "u3", "klingon", "frize konali")
    assert al.remembered(db, "u3") == ("", "", False)


def test_a_wish_in_words_is_kept_until_they_say_otherwise(tmp_path):
    db = str(tmp_path / "a.db")
    al.learn(db, "u1", "hi", "from now on answer in Hindi", "hi")
    al.learn(db, "u1", "te", "naku idi ardham kaledu")
    assert al.remembered(db, "u1")[0] == "hi" and al.keep(db, "u1", [], "en") == ("hi", "hi", True)
    al.learn(db, "u1", "te", "nenu matlade bhashalo cheppu", "auto")
    assert al.remembered(db, "u1")[0] == ""


def test_what_to_keep_when_the_words_show_none(tmp_path):
    db = str(tmp_path / "a.db")
    talk = [{"role": "user", "text": "నాకు ఫ్రిజ్ కావాలి"}, {"role": "assistant", "text": "Which size do you want?"}, {"role": "user", "text": "ok"}]
    assert al.keep(db, "u1", talk, "en") == ("", "te", True), "this talk, never our own English answer"
    assert al.keep(db, "u1", [], "hi") == ("", "hi", False), "nothing known: the phone"
    assert al.keep(db, "u1", [], "en", earlier=lambda: ["Food: chicken", "చికెన్ రేటు ఎంత", "నా షాప్ లింక్"]) == ("", "te", True), "what they asked before this was kept"
    al.learn(db, "u1", "ta", "fridge vaanganum")
    assert al.keep(db, "u1", [], "en", earlier=lambda: 1 / 0) == ("", "ta", True), "known: nothing else is read"
    assert al.keep(db, "", [], "te-IN") == ("", "te", False) and al.keep(db, "", [], "") == ("", "", False)


def test_what_code_is_sure_of_needs_no_ai():
    assert al.settled("నాకు ఫ్రిజ్ కావాలి") == "te" and al.settled("naku fridge kavali, entha avutundi cheppandi") == "te"
    assert al.settled("I want to buy a fridge for a family of four") == "en"
    for unsure in ("frize konali", "dep frezee", "Samsung 253L", "ok", "fridge vanganam", "मुझे फ्रिज लेना है"):
        assert al.settled(unsure) == "", unsure
    assert al.settled("मला फ्रिज हवा आहे", "mr") == "mr" and al.settled("मुझे फ्रिज लेना है", "hi") == "hi", "two languages, one script: theirs"


class _Service:
    anthropic_api_key = "k"

    def __init__(self, *answers, slow=0.0):
        self.answers, self.slow, self.asked = list(answers), slow, []

    def _call_claude(self, prompt, **_):
        self.asked.append(prompt)
        time.sleep(self.slow)
        got = self.answers.pop(0)
        if isinstance(got, Exception):
            raise got
        return got


def test_who_listens_and_what_comes_of_it():
    ai = _Service('{"shows": "te", "wish": ""}', '```json\n{"shows": "none", "wish": ""}\n```', "sorry", RuntimeError("down"))
    heard = al.listener(ai, "frize konali", [{"role": "user", "text": "hello"}, {"role": "assistant", "text": "Hi there"}])
    assert heard.language() == "te" and "frize konali" in ai.asked[0] and "- hello" in ai.asked[0] and "Hi there" not in ai.asked[0]
    for _ in range(3):  # a product name, nonsense, nobody there: keep what we have
        assert al.listener(ai, "dep frezee", []).language() == ""
    quiet = _Service()
    for words in ("ok", "yes thank you", "7", "", "నాకు ఫ్రిజ్ కావాలి"):
        assert al.listener(quiet, words, []) is None, words
    assert al.listener(type("No", (), {})(), "frize konali", []) is None
    assert al.listener(_Service('{"shows": "en"}'), "dep frezee", []).language() == "", "no English word builds a sentence there"
    assert al.listener(_Service('{"shows": "en"}'), "need deep freezer", []).language() == "en"
    assert al.listener(_Service('{"shows": "ta"}'), "plumber ni pampandi", []).language() == "te", "a word only Telugu has"
    assert al.listener(_Service('{"shows": "ta"}'), "scooty service pannanum", []).language() == "ta"
    assert al.listener(_Service('{"shows": "te"}'), "ma abbai ki cycle", []).language() == "te", "a short word many languages share proves nothing"
    explains = _Service('The message "mujhe purana phone bechna h" is Hindi written in Roman script, not Urdu')
    assert al.listener(explains, "mujhe purana phone bechna h", []).language() == "hi"
    assert al.listener(_Service('{"shows": "mr", "wish": ""}'), "मला फ्रिज हवा आहे", [], known="te").language() == "mr", "one script, two languages: somebody listens"
    late = al.Hearing(lambda _: time.sleep(0.4) or '{"shows": "te"}', "frize konali", [])
    assert late.language(0.05) == "" and late.language(2) == "te", "an answer never waits for ever"
    wish = al.listener(_Service('{"shows": "te", "wish": "hi"}'), "ఇకనుంచి హిందీలో చెప్పు telugu kadu", [], known="te")
    assert wish.language() == "hi"
    kept = al.listener(_Service('{"shows": "te", "wish": ""}'), "idi telugu lo raasi ivvu", [], wished="hi")
    assert kept.language() == "", "the older wish stays"
    assert al.listener(_Service('{"shows": "te", "wish": "auto"}'), "nenu matlade language lo cheppu, telugu", [], wished="hi").language() == "te"


def test_another_language_than_theirs_is_weighed_against_theirs():
    """"ratri 9 ki marchu" from somebody who speaks Telugu came back in Tamil letters (real model 2027-01-02)."""
    asked = []

    def service(which):
        def ask(prompt, **_k):
            asked.append(prompt)
            return which if "Is it" in prompt else '{"shows": "ta", "before": "te", "means": "change it to 9 at night"}'

        return type("S", (), {"anthropic_api_key": "x", "_call_claude": staticmethod(ask)})()

    assert al.listener(service("Telugu"), "ratri 9 ki marchu", [], known="te").language() == "te" and "Telugu or Tamil" in asked[-1]
    assert al.listener(service("Tamil"), "iravu 9 ku maathu", [], known="te").language() == "ta", "they really changed over"
    assert al.listener(service("Telugu"), "ratri 9 ki marchu", [], phone="te-IN").language(known=False) == "te", "somebody new: the language of their phone is weighed"
    before = len(asked)
    assert al.listener(service("Telugu"), "ratri 9 ki marchu", [], phone="en").language(known=False) == "ta" and len(asked) == before + 1, "an English phone says nothing"


def test_letters_stay_when_a_name_is_typed_in_a_talk_in_telugu_letters():
    rule = svc._reply_language_rule("te", "dep frezee", [al.KEEP_LETTERS])
    assert "own native script, as they wrote before" in rule
    assert "READ ONLY" in svc._reply_language_rule("te", "x", [al.KEEP_LETTERS, "read_native"]), "their own choice first"


def test_the_letters_are_read_by_code_not_by_the_model():
    assert "WRITTEN IN ENGLISH LETTERS" in svc._reply_language_rule("te", "dep frezee", []) and "look at the letters" not in svc._reply_language_rule("te", "dep frezee", [])
    assert "own native script" in svc._reply_language_rule("ta", "எனக்கு ஃபேன் வேண்டும்", [])
    assert "in Tamil in English letters" in svc._language_reminder("ta", "fan venum", []) and "in Telugu in its own script" in svc._language_reminder("te", "fan", [al.KEEP_LETTERS])
    assert "suggestion in English;" in svc._language_reminder("en", "show me a fan", []) and svc._language_reminder("te", "translate into Hindi: come", []) == ""


def test_somebody_new_is_known_by_what_they_wrote_before_in_the_talk():
    heard = al.listener(_Service('{"shows": "none", "before": "te", "means": "deep freezer", "wish": ""}'), "dep frezee", [{"role": "user", "text": "frize konali"}])
    assert heard.language(known=False) == "te" and heard.language() == "" and heard.result()["means"] == "deep freezer"
    told = _Service('{"shows": "te"}')
    al.listener(told, "frize konali", [], known="te").language()
    assert "They usually speak Telugu" in told.asked[0]


def test_what_was_meant_goes_to_the_writer():
    from app.services import romanized_reading

    block = romanized_reading.prompt_block(romanized_reading.MEANS + "wants to buy a deep freezer")
    assert "WHAT THE PERSON MEANS" in block and "deep freezer" in block and "transliteration" not in block


def test_our_own_instruction_is_never_part_of_the_answer():
    said = "Samsung 253L ante, Telugu lo, English akshara lo rayali.\n\nMee intlo naluguru unte 253 litres saripotundi. Budget entha?"
    assert al.without_talk_of_letters(said, "Samsung 253L") == "Mee intlo naluguru unte 253 litres saripotundi. Budget entha?"
    assert al.without_talk_of_letters(said, "telugu lo cheppu") == said and al.without_talk_of_letters("English letters lo rayali.", "x y") == "English letters lo rayali."
    plain = "Mee budget entha?\n- 200 litres\n- 300 litres"
    assert al.without_talk_of_letters(plain, "frize") is plain


def test_the_chip_for_the_other_letters_also_for_words_no_table_knows():
    reply = "Sare. Ye frize konali?"
    assert read_script.offer("frize konali", "en", reply) == "" and read_script.offer("frize konali", "te", reply, heard="te") == read_script.CHIPS["te"]
    assert read_script.offer("show me a fridge", "en", "Here you go.", heard="en") == ""


def _chat(monkeypatch, tmp_path, heard, answers):
    from fastapi.testclient import TestClient

    from app.services.session_tokens import issue_token
    from server import app, container

    seen, brain = [], container.universal_ai_assistant_service

    def decide(message, **kwargs):
        seen.append(kwargs.get("locale"))
        return {"domain": "GENERAL", "transactional": False, "action": "chat", "confidence": 0.9, "entities": {}, "mode": "chat", "reply": answers[len(seen) - 1]}

    def listen(prompt, **_):
        words = prompt.partition("THE MESSAGE: ")[2].partition("\n")[0]
        return json.dumps(next(({"shows": h[0], "wish": h[1], "means": "x"} for said, h in heard.items() if said in words), {"shows": "none"}))

    monkeypatch.setattr(brain, "decide", decide, raising=False)
    monkeypatch.setattr(brain, "anthropic_api_key", "k", raising=False)
    monkeypatch.setattr(brain, "_call_claude", listen, raising=False)
    user = f"app-phone-91{abs(hash(str(tmp_path))) % 10**10:010d}"
    head = {"Authorization": "Bearer " + issue_token(user, container.settings.session_token_secret)}
    client = TestClient(app)

    def say(text, history=(), **more):
        return client.post("/api/in-app/assistant", headers=head, json={
            "message": text, "locale": "en", "capabilities": ["suggestions", "lang_lock"], "history": list(history), **more}).json()

    return say, seen


def test_his_two_messages_through_the_whole_chat(monkeypatch, tmp_path):
    say, seen = _chat(monkeypatch, tmp_path, {"frize konali": ("te", ""), "only in Hindi": ("en", "hi"), "washing machine kavali": ("te", "")}, [
        "Sare, ye size frize kavali meeku?", "Deep freezer a? Enni litres kavali?", "Which size do you need?", "ठीक है", "ठीक है, बताइए"])
    first = say("frize konali")
    assert seen[0] == "te" and first["reply_language"] == "te", "somebody new is heard before anything is written"
    assert first["suggestions"][0] == read_script.CHIPS["te"]
    second = say("dep frezee")  # a new chat: the buttons are English, he is not
    assert seen[1] == "te" and second["reply_language"] == "te"
    third = say("I need a washing machine for a family of four")
    assert seen[2] == "en" and third["reply_language"] == "en"
    fourth = say("from now on tell me only in Hindi")
    assert fourth["reply_language"] == "hi"
    fifth = say("naku washing machine kavali")
    assert seen[4] == "hi" and fifth["reply_language"] == "hi"


def test_a_product_name_typed_in_a_talk_in_telugu_letters_keeps_those_letters(monkeypatch, tmp_path):
    from server import container

    say, _ = _chat(monkeypatch, tmp_path, {}, ["డీప్ ఫ్రీజర్ ఎన్ని లీటర్లు కావాలి?"])
    monkeypatch.setattr(container.universal_ai_assistant_service, "write_text", lambda *a, **k: 1 / 0, raising=False)
    told = say("dep frezee", [{"role": "user", "text": "నాకు ఫ్రిజ్ కావాలి"}, {"role": "assistant", "text": "ఎంత పెద్దది?"}])
    assert told["reply"].startswith("డీప్") and told["reply_language"] == "te"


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
