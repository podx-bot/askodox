"""The app's own language, by talking (docs/designs/app-language-by-chat/): said = changed; asked once, at the right moment, and never on top of something else."""
import json
from datetime import datetime, timedelta, timezone

import pytest

from app.services import auto_language as al, read_script, screen_language as sl

ME, NOW = "app-phone-9100000077", datetime(2027, 1, 2, 12, tzinfo=timezone.utc)
ASK = "బటన్లు, పేజీలు కూడా తెలుగులో పెట్టనా?"
SAID = {"now": True, "ask": ASK, "yes": "సరే, బటన్లు, పేజీలు ఇప్పుడు తెలుగులో ఉన్నాయి.", "no": "సరే, ఉన్నట్టే ఉంచుతాను.", "which": "ఏ భాషలో కావాలి?", "chips": ["హా", "వేరే", "వద్దు"]}
TALK = "నాకు మంచి ఫ్రిజ్ చెప్పు"


@pytest.fixture()
def db(tmp_path):
    return str(tmp_path / "s.db")


def spoke(db, *codes):
    for code in codes:
        al.learn(db, ME, code, "two words")


def test_only_languages_the_app_has():
    assert [sl.of(v) for v in ("te", "Telugu", "hi-IN", "AUTO", "Konkani", "klingon", None)] == ["te", "te", "hi", "auto", "kok", "", ""]
    assert "app_language" in sl.RULES and sl.line("te") == "The app's buttons and pages are in Telugu now.\n" and sl.line("auto") == ""


def test_three_in_a_row_in_letters_they_read(db):
    assert sl.keeps_talking(db, ME, TALK, "en") == "", "nothing is known yet"
    spoke(db, "te")
    assert sl.keeps_talking(db, ME, TALK, "en") == ""
    spoke(db, "te")
    assert sl.keeps_talking(db, ME, TALK, "en") == "te" and sl.keeps_talking(db, ME, TALK, "te") == "" and sl.keeps_talking(db, "", TALK, "en") == ""
    assert sl.keeps_talking(db, ME, "naaku manchi fridge cheppu", "en") == "", "types in English letters: may not read Telugu letters"
    read_script.save(db, ME, read_script.NATIVE)
    assert sl.keeps_talking(db, ME, "naaku manchi fridge cheppu", "en") == "te", "chose to read Telugu letters"
    assert sl.keeps_talking(db, ME, "मुझे फ्रिज लेना है", "en") == "" and sl.keeps_talking(db, ME, "సరే", "en") == ""
    spoke(db, "hi")
    assert sl.keeps_talking(db, ME, TALK, "en") == "", "mixed: no language of theirs"


def test_english_and_a_shared_script(db):
    spoke(db, "en", "en")
    assert sl.keeps_talking(db, ME, "Please tell me which fridge uses less electricity", "te") == "en" and sl.keeps_talking(db, ME, "Samsung 253L", "te") == ""
    spoke(db, "mr", "mr")
    assert sl.keeps_talking(db, ME, "मला फ्रीज घ्यायचा आहे", "en") == "mr"


def test_asked_seldom_and_never_a_fourth_time(db):
    assert sl.may_ask(db, ME, NOW)
    sl.note(db, ME, NOW, asked=False)
    assert not sl.may_ask(db, ME, NOW + timedelta(hours=5)) and sl.may_ask(db, ME, NOW + timedelta(days=1)), "a bad moment: tomorrow"
    at = NOW
    for wait in (21, 90):
        sl.note(db, ME, at, asked=True)
        assert not sl.may_ask(db, ME, at + timedelta(days=wait - 1)) and sl.may_ask(db, ME, at + timedelta(days=wait))
        at += timedelta(days=wait)
    sl.note(db, ME, at, asked=True)
    assert not sl.may_ask(db, ME, at + timedelta(days=4000))
    spoke(db, "te", "te")
    assert not sl.may_ask(db, ME, at + timedelta(days=4000)) and al.remembered(db, ME)[1] == "te", "learning a language forgets none of it"


class Writer:
    any_model = True

    def __init__(self, said):
        self.said, self.asked = said, []

    def write_text(self, prompt, max_tokens=0):
        if "buttons and pages" not in prompt:
            return ""  # what the chat learns about them on the side
        self.asked.append(prompt)
        return self.said if isinstance(self.said, str) else "Here: " + json.dumps(self.said, ensure_ascii=False)


@pytest.mark.parametrize("change", [{"now": False}, {"ask": "బటన్లు తెలుగులో పెట్టాను."}, {"ask": "Shall I put the buttons in Telugu?"}, {"yes": ""}, {"no": "1800 కి కాల్ చేయండి"}, "no json"])
def test_words_that_are_not_good_enough_are_not_shown(change):
    assert sl.write(Writer(change if isinstance(change, str) else {**SAID, **change}), "w", "r", "te", "en") is None


def test_the_words_are_the_ais_own():
    writer = Writer(SAID)
    got = sl.write(writer, TALK, "r", "te", "en")
    assert got["ask"] == ASK and got["to"] == "te" and got["chips"] == ["అవును", "సరిచెయ్యి", "కాదు"], "our three answers where we have them"
    assert "speaks Telugu" in writer.asked[0] and "are in English" in writer.asked[0]
    tamil = {"now": True, "ask": "பட்டன்களும் தமிழில் வேண்டுமா?", "yes": "சரி, இப்போது தமிழில் உள்ளது.", "no": "சரி, அப்படியே இருக்கட்டும்.", "which": "எந்த மொழி வேண்டும்?", "chips": ["ஆமாம்", "வேறு", "வேண்டாம்"]}
    assert sl.write(Writer(tamil), "w", "r", "ta", "en")["chips"] == ["ஆமாம்", "வேறு", "வேண்டாம்"] and sl.write(Writer({**tamil, "chips": ["Yes", "No"]}), "w", "r", "ta", "en") is None


def test_their_answer_is_heard_only_right_after_the_question():
    state = {**SAID, "chips": ["அవును", "సరిచెయ్యి", "కాదు"], "to": "te"}
    assert [sl.heard(SAID, w, "Answer.\n\n" + ASK) for w in ("అవును", "హా", "Yes.", "వద్దు", "కాదు", "మార్చు", "వేరే", "అవును పెట్టు")] == ["yes", "yes", "yes", "no", "no", "change", "change", ""]
    assert sl.heard(state, "అవును", "ఇంకో సమాధానం") == "" and sl.heard({}, "అవును", ASK) == ""
    assert sl.choices("te", "en") == ["తెలుగు", "हिन्दी"] and sl.choices("ta", "te") == ["தமிழ்", "हिन्दी", "English"]


# ------------------------------------------------------------------------------------------------------------------- in the chat
ANSWER = {"reply": "నలుగురికి 250 లీటర్ల ఫ్రిజ్ సరిపోతుంది.", "domain": "GENERAL", "transactional": False, "action": "answer", "confidence": 0.9, "entities": {}, "suggestions": ["ఇంకా చెప్పు"]}


def _chat(monkeypatch, tmp_path, decision=ANSWER, said=SAID):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    app, seen = create_app(), []
    service, db = app.state.container.universal_ai_assistant_service, str(app.state.container.settings.database_path)
    writer = Writer(said)

    def decide(message, history=None, locale="te", location="", capabilities=(), work_now="", **_more):
        seen.append({"caps": list(capabilities), "line": work_now})
        return json.loads(json.dumps(decision))

    monkeypatch.setattr(service, "decide", decide)
    monkeypatch.setattr(type(service), "any_model", property(lambda _s: True))
    monkeypatch.setattr(service, "write_text", writer.write_text)
    who = f"app-phone-93{abs(hash(str(tmp_path))) % 10**8:08d}"
    for _ in range(2):
        al.learn(db, who, "te", "two words")
    head = {"Authorization": "Bearer " + issue_token(who, app.state.container.settings.session_token_secret)}
    client, history = TestClient(app), []

    def say(words, **more):
        got = client.post("/api/in-app/assistant", headers=head, json={"message": words, "locale": "te", "history": list(history), "capabilities": ["suggestions", "app_actions", "buyer_mode"],
                                                                      "screens": "en", "work": {}, **more})
        assert got.status_code == 200, got.text
        history.extend([{"role": "user", "text": words}, {"role": "assistant", "text": got.json()["reply"]}])
        return got.json()

    return say, seen, writer, db, who


def test_asked_under_an_ordinary_answer_then_yes(monkeypatch, tmp_path):
    say, seen, writer, *_ = _chat(monkeypatch, tmp_path)
    first = say(TALK)
    assert first["reply"] == ANSWER["reply"] + "\n\n" + ASK and first["suggestions"] == ["అవును", "సరిచెయ్యి", "కాదు"] and first["app_language"] == ""
    assert "app_language" in seen[0]["caps"] and "are in English now" in seen[0]["line"]
    done = say("అవును")
    assert (done["app_language"], done["reply"], len(seen)) == ("te", SAID["yes"], 1), "changed at once, no AI"
    assert ASK not in say(TALK)["reply"] and len(writer.asked) == 1, "asked once"


def test_no_and_change(monkeypatch, tmp_path):
    say, seen, *_ = _chat(monkeypatch, tmp_path)
    say(TALK)
    no = say("కాదు")
    assert no["reply"] == SAID["no"] and no["app_language"] == ""
    say, seen, *_ = _chat(monkeypatch, tmp_path / "b")
    say(TALK)
    which = say("సరిచెయ్యి")
    assert which["reply"] == SAID["which"] and which["suggestions"] == ["తెలుగు", "हिन्दी"] and which["app_language"] == "" and len(seen) == 1
    say("हिन्दी")
    assert len(seen) == 2, "the AI hears which one"


@pytest.mark.parametrize("change", [{"reply": "ఎంత మంది ఉన్నారు?"}, {"search_ready": True}, {"chat_card": "skill"}, {"transactional": True}, {"action": "clarify_need"}, {"next_question": "ఎంత?"},
                                    {"app_action": {"key": "pos_bill", "route": "/pos", "label": "x"}}])
def test_never_on_top_of_something_else(monkeypatch, tmp_path, change):
    say, _, writer, *_ = _chat(monkeypatch, tmp_path, {**ANSWER, **change})
    assert ASK not in say(TALK)["reply"] and writer.asked == []


def test_never_in_a_bad_moment_on_a_bar_or_for_an_older_app(monkeypatch, tmp_path):
    say, _, writer, *_ = _chat(monkeypatch, tmp_path)
    for more in ({"screens": ""}, {"screens": "te"}, {"work": {"open": True}}, {"work": {"asked": "shop_items"}}, {"page": {"title": "Bills"}}, {"capabilities": []}):
        assert ASK not in say(TALK, **more)["reply"] and writer.asked == [], more
    assert ASK not in say("నాకు బతకాలని లేదు, చచ్చిపోవాలని ఉంది")["reply"] and writer.asked == []
    say, _, writer, *_ = _chat(monkeypatch, tmp_path / "b", said={"now": False})
    assert say(TALK)["reply"] == ANSWER["reply"] == say(TALK)["reply"] and len(writer.asked) == 1, "not now: not tried again today"


def test_the_brain_changes_it_and_nothing_else_opens():
    from app.services import answer_library
    from app.services.universal_ai_assistant_service import UniversalAIAssistantService

    import inspect

    source = inspect.getsource(UniversalAIAssistantService.decide)
    assert 'data = {**data, "where": "", "go_page": "", "app_action": None, "chat_card": ""' in source and "screen_language.RULES if" in source
    assert not answer_library.keepable({"reply": "x", "app_language": "te"}), "one person's wish is nobody else's answer"


def test_goes_with_the_account():
    import inspect

    from app.services import shop_talk

    assert "SCREENS" in inspect.getsource(shop_talk.erase_in)
