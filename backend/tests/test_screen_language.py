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
    assert "in Telugu" in sl.line("te", "en") and "already" in sl.line("te", "te") and "asks which language" in sl.line("ask", "en") and "of their phone" in sl.line("auto", "en") and sl.line("", "en") == ""
    assert "little by little" in sl.line("bn", "en") and "little by little" not in sl.line("hi", "en")


def test_when_somebody_has_to_listen():
    yes = ("యాప్ భాష మార్చాలి", "బటన్లు అన్నీ హిందీలో కావాలి", "app bhasha marchali", "ऐप की भाषा बदलनी है", "செயலியின் மொழி", "menu kannada dalli beku", "change the language", "basha marchu", "phone lo unna bhashe pettu")
    no = ("నాకు మంచి ఫ్రిజ్ చెప్పు", "బాకీ ఎంత ఉంది?", "బాషా గారికి ఫోన్ చెయ్యి", "500 rupees", "basmati rice kavali", "slang")
    assert [w for w in yes if not al.about_language(w)] == [] and [w for w in no if al.about_language(w)] == []


class Hears:
    anthropic_api_key = "k"

    def __init__(self, said):
        self.said, self.asked = said, []

    def _call_claude(self, prompt, max_tokens=0, timeout=0):
        self.asked.append(prompt)
        return json.dumps({"shows": "te", "before": "", "means": "", "wish": "", **self.said})


def test_the_small_ai_hears_it_also_right_after_our_question():
    ai = Hears({"app": "te"})
    assert al.listener(ai, "హా పెట్టేయ్ అలాగే", [], known="te") is None, "settled, and about no language"
    assert al.listener(ai, "హా పెట్టేయ్ అలాగే", [], known="te", asked=ASK).result()["app"] == "te" and "HAS JUST ASKED THEM" in ai.asked[-1]
    al.listener(ai, "naaku fridge kavali", []).result()
    assert "app = ONLY" not in ai.asked[-1] and "{app}" not in ai.asked[-1], "an ordinary turn has the short prompt"
    assert al.listener(ai, "yes", [], asked="Shall I put the app in Telugu?").result()["app"] == "te" and al.listener(ai, "yes", []) is None
    assert "app" not in al.listener(Hears({}), "హిందీలో చెప్పు", []).result()


def seen(db, screens="en", days=5):
    """The buttons have been in this language for some days."""
    assert sl.due(db, ME, TALK, screens, NOW - timedelta(days=days)) == ""


def due(db, words=TALK, screens="en", now=NOW, who=ME):
    return sl.due(db, who, words, screens, now)


def test_three_in_a_row_in_letters_they_read(db):
    seen(db)
    assert due(db) == "", "nothing is known yet"
    spoke(db, "te")
    assert due(db) == ""
    spoke(db, "te")
    assert due(db) == "te" and due(db, who="") == ""
    assert due(db, "naaku manchi fridge cheppu") == "", "types in English letters: may not read Telugu letters"
    read_script.save(db, ME, read_script.NATIVE)
    assert due(db, "naaku manchi fridge cheppu") == "te", "chose to read Telugu letters"
    assert due(db, "मुझे फ्रिज लेना है") == "" and due(db, "సరే") == ""
    spoke(db, "hi")
    assert due(db) == "", "mixed: no language of theirs"


def test_english_a_shared_script_and_words_that_are_not_there_yet(db):
    spoke(db, "en", "en"), seen(db, "te")
    assert due(db, "Please tell me which fridge uses less electricity", "te") == "en" and due(db, "Samsung 253L", "te") == ""
    spoke(db, "mr", "mr")
    assert due(db, "मला फ्रीज घ्यायचा आहे", "te") == "mr"
    spoke(db, "bn", "bn")
    assert "bn" not in sl.READY and due(db, "আমার একটা ফ্রিজ লাগবে", "te") == "", "the buttons would stay half English"


def test_not_on_the_first_day_and_not_after_they_changed_it_themselves(db):
    spoke(db, "te", "te")
    assert due(db) == "" and due(db, now=NOW + timedelta(hours=20)) == "" and due(db, now=NOW + timedelta(days=1)) == "te"
    later = NOW + timedelta(days=2)
    assert due(db, screens="te", now=later) == "" == due(db, screens="en", now=later), "Telugu, then back to English: their own wish"
    assert due(db, now=later + timedelta(days=89)) == "" and due(db, now=later + timedelta(days=90)) == "te"


def test_asked_seldom_and_never_a_fourth_time(db):
    spoke(db, "te", "te"), seen(db)
    sl.note(db, ME, NOW, asked=False)
    assert due(db, now=NOW + timedelta(hours=5)) == "" and due(db, now=NOW + timedelta(days=1)) == "te", "a bad moment: tomorrow"
    at = NOW
    for wait in (21, 90):
        sl.note(db, ME, at, asked=True)
        assert due(db, now=at + timedelta(days=wait - 1)) == "" and due(db, now=at + timedelta(days=wait)) == "te"
        at += timedelta(days=wait)
    sl.note(db, ME, at, asked=True)
    assert due(db, now=at + timedelta(days=4000)) == ""
    spoke(db, "te", "te")
    assert due(db, now=at + timedelta(days=4000)) == "" and al.remembered(db, ME)[1] == "te", "learning a language forgets none of it"


class Writer:
    any_model = True

    def __init__(self, said):
        self.said, self.asked = said, []

    def write_text(self, prompt, max_tokens=0):
        if "app's buttons and pages" not in prompt and "a payment comes in" not in prompt:
            return ""  # what the chat learns about them on the side
        self.asked.append(prompt)
        return self.said if isinstance(self.said, str) else "Here: " + json.dumps(self.said, ensure_ascii=False)


@pytest.mark.parametrize("change", [{"now": False}, {"ask": "బటన్లు తెలుగులో పెట్టాను."}, {"ask": "Shall I put the buttons in Telugu?"}, {"yes": ""}, {"which": "భాష చెప్పండి."}, {"no": "1800 కి కాల్ చేయండి"}, "no json"])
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


def _chat(monkeypatch, tmp_path, decision=ANSWER, said=SAID, hears=None):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    app, seen = create_app(), []
    service, db = app.state.container.universal_ai_assistant_service, str(app.state.container.settings.database_path)
    writer = Writer(said)

    def decide(message, history=None, locale="te", location="", capabilities=(), work_now="", app_language="", searched_for=None, **_more):
        seen.append({"to": app_language, "line": work_now, "locale": locale})
        return json.loads(json.dumps(decision))

    monkeypatch.setattr(service, "decide", decide)
    monkeypatch.setattr(type(service), "any_model", property(lambda _s: True))
    monkeypatch.setattr(service, "write_text", writer.write_text)
    ai = Hears(hears or {})
    monkeypatch.setattr(service, "anthropic_api_key", "k")
    monkeypatch.setattr(service, "_call_claude", ai._call_claude)
    who = f"app-phone-93{abs(hash(str(tmp_path))) % 10**8:08d}"
    for _ in range(2):
        al.learn(db, who, "te", "two words")
    sl.due(db, who, TALK, "en", sl.today() - timedelta(days=5))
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
    assert seen[0] == {"to": "", "line": "", "locale": "te"}, "an ordinary turn costs nothing more"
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


def test_said_in_their_own_words(monkeypatch, tmp_path):
    say, seen, writer, db, who = _chat(monkeypatch, tmp_path, said="సరే, బటన్లు, పేజీలు ఇప్పుడు హిందీలో ఉన్నాయి.", hears={"app": "hi", "wish": "hi"})
    got = say("బటన్లు అన్నీ హిందీలో పెట్టు")
    assert (got["app_language"], got["reply"], seen) == ("hi", writer.said, []) and "in Telugu letters" in writer.asked[0], "one small sentence, no big call"
    assert al.remembered(db, who)[0] == "", "the answers never follow the buttons"
    assert say("हिन्दी")["reply_language"] == "te", "only the name of a language: the talk goes on in theirs"
    assert say("ఆ భాష వద్దు, ఇంగ్లీష్", screens="hi")["app_language"] == "" and "already" in writer.asked[-1]
    assert say("యాప్ భాష హిందీ", screens="")["app_language"] == "" and len(seen) == 1, "an older app is answered as before"
    say, seen, *_ = _chat(monkeypatch, tmp_path / "b", hears={"app": "hi", "more": True})
    got = say("హిందీలో పెట్టు, ఫ్రిజ్ కూడా చూపించు")
    assert got["app_language"] == "hi" and got["reply"] == ANSWER["reply"] and seen[0]["to"] == "hi" and "in Hindi" in seen[0]["line"] and seen[0]["locale"] == "te"
    say, seen, writer, *_ = _chat(monkeypatch, tmp_path / "c", said="ఏ భాషలో కావాలి?", hears={"app": "ask"})
    got = say("యాప్ భాష మార్చాలి")
    assert got["app_language"] == "" and got["reply"] == "ఏ భాషలో కావాలి?" and got["suggestions"] == ["తెలుగు", "हिन्दी"] and seen == []


CAN = ["suggestions", "app_actions", "buyer_mode", "payment_voice"]


def test_the_voice_that_says_payments(monkeypatch, tmp_path):
    """"Say the payments in Hindi" was answered with "I am changing it", and nothing changed (2027-01-02)."""
    say, seen, writer, db, who = _chat(monkeypatch, tmp_path, said="సరే, ఇక పేమెంట్ వస్తే హిందీలో చెప్తాను.", hears={"pays": "hi", "wish": "hi"})
    words = "పేమెంట్ వాయిస్ హిందీలో చెప్పాలి"
    got = say(words, capabilities=CAN)
    assert (got["payment_voice"], got["payment_voice_shop"], got["app_language"], got["reply"], got["app_action"], seen) == ("hi", "", "", writer.said, None, [])
    assert "tell you in Hindi when a payment" in writer.asked[0] and "buttons" not in writer.asked[0] and "shop" not in writer.asked[0]
    assert al.remembered(db, who)[0] == "", "the answers stay in their own language"
    assert say(words)["payment_voice"] == "" and len(seen) == 1, "an app that cannot change it is told nothing of the kind"
    say, seen, writer, *_ = _chat(monkeypatch, tmp_path / "b", said="ఏ భాషలో చెప్పాలి?", hears={"pays": "ask"})
    got = say("పేమెంట్ వాయిస్ భాష మార్చాలి", capabilities=CAN)
    assert got["payment_voice"] == "" and got["suggestions"] == ["తెలుగు", "हिन्दी", "English"] and seen == []
    say, seen, *_ = _chat(monkeypatch, tmp_path / "c", hears={"pays": "hi", "app": "te", "more": True})
    got = say("యాప్ తెలుగులో, పేమెంట్ హిందీలో, ఫ్రిజ్ చూపించు", capabilities=CAN)
    assert (got["payment_voice"], got["app_language"]) == ("hi", "te") and "PAYMENTS" in seen[0]["line"] and "in Telugu" in seen[0]["line"]
    say, seen, *_ = _chat(monkeypatch, tmp_path / "d", hears={"pays": "as"})
    assert say("পেমেন্টৰ মাত অসমীয়া ভাষাত", capabilities=CAN)["payment_voice"] == "" and len(seen) == 1, "no voice speaks it: nothing is promised"


def test_the_voice_of_a_shop_is_its_owners(monkeypatch, tmp_path):
    from app.api.routes import pos
    from server import app

    say, _, writer, _, who = _chat(monkeypatch, tmp_path, said="సరే, హిందీలో చెప్తాను.", hears={"pays": "hi"})
    request = type("R", (), {"app": app})()
    store, alerts = pos._store(request), pos._payment_alerts(request)
    words, mine = "పేమెంట్లు హిందీలో చెప్పు", store.create_business(who, {"name": "Ravi Tea", "state_code": "37", "template": "restaurant"})["id"]

    def voice(shop, owner=who):
        return alerts.settings(shop, owner)["language"]

    got = say(words, capabilities=CAN)
    assert (got["payment_voice_shop"], voice(mine)) == (mine, "hi"), "their only shop: both"
    other = store.create_business(who, {"name": "Ravi Mess", "state_code": "37", "template": "restaurant"})["id"]
    got = say(words, capabilities=CAN)
    assert (got["payment_voice"], got["payment_voice_shop"], voice(other)) == ("hi", "", "te") and "in that shop" in writer.asked[-1], "two shops: the phone's own, and the truth about the shops"
    got = say(words, capabilities=[*CAN[:2], "seller_mode", "payment_voice"], work={"shop": other})
    assert (got["payment_voice_shop"], voice(other)) == (other, "hi") and "shop" not in writer.asked[-1]
    boss = "app-phone-9388888881"
    theirs = store.create_business(boss, {"name": "Boss", "state_code": "37", "template": "restaurant"})["id"]
    store.set_member(theirs, boss, who[-10:], "cashier")
    got = say(words, capabilities=[*CAN[:2], "seller_mode", "payment_voice"], work={"shop": theirs})
    assert (got["payment_voice"], got["payment_voice_shop"], voice(theirs, boss)) == ("hi", "", "te") and "owner chose" in writer.asked[-1]


def test_the_one_sentence():
    assert sl.say(Writer("Done."), "", "te", "te", True, "ta") == "సరే, ఇక పేమెంట్ వస్తే தமிழ் భాషలో చెప్తాను." and sl.say(Writer(""), "", "te", "en", False, "ask").endswith("payments in?")
    assert sl.say(Writer(""), "hi", "en", "en", False, "te").count(".") == 2 and sl.voice_line("") == "" and "which" in sl.voice_line("ask")
    assert sl.say(Writer("బటన్లు, buttons and pages..."), "hi", "en", "te", True).startswith("బటన్లు")
    for bad in ("☰ నొక్కండి.", "Done.", "", "ఏదో ఒకటి" * 60):
        assert sl.say(Writer(bad), "hi", "en", "te", True) == "సరే, యాప్ బటన్లు, పేజీలు ఇప్పుడు हिन्दी భాషలో ఉన్నాయి.", "a plain line when the AI gives none"
    assert sl.say(Writer("Sare, app ippudu Hindi lo undi."), "hi", "en", "te", False) == "Sare, app ippudu Hindi lo undi."
    assert sl.say(Writer('Kannada in English letters, phone-style: "Aagide"'), "kn", "en", "kn", False) == "Done, the app's buttons and pages are in ಕನ್ನಡ now."
    assert sl.say(Writer("సరే."), "ask", "en", "te", True) == "యాప్ బటన్లు, పేజీలు ఏ భాషలో కావాలి?"


@pytest.mark.parametrize("change", [{"reply": "ఎంత మంది ఉన్నారు?"}, {"search_ready": True}, {"chat_card": "skill"}, {"transactional": True}, {"action": "clarify_need"}, {"next_question": "ఎంత?"}, {"action": "to_pay"}, {"action": "act_on_option"},
                                    {"app_action": {"key": "pos_bill", "route": "/pos", "label": "x"}}])
def test_never_on_top_of_something_else(monkeypatch, tmp_path, change):
    say, _, writer, *_ = _chat(monkeypatch, tmp_path, {**ANSWER, **change})
    assert ASK not in say(TALK)["reply"] and writer.asked == []


def test_never_in_a_bad_moment_on_a_bar_or_for_an_older_app(monkeypatch, tmp_path):
    say, _, writer, *_ = _chat(monkeypatch, tmp_path)
    for more in ({"screens": ""}, {"searched_for": {"subject": "fridge"}}, {"work": {"open": True}}, {"work": {"asked": "shop_items"}}, {"page": {"title": "Bills"}}, {"capabilities": []}):
        assert ASK not in say(TALK, **more)["reply"] and writer.asked == [], more
    assert ASK not in say("నాకు బతకాలని లేదు, చచ్చిపోవాలని ఉంది")["reply"] and writer.asked == []
    say, _, writer, *_ = _chat(monkeypatch, tmp_path / "b", said={"now": False})
    assert say(TALK)["reply"] == ANSWER["reply"] == say(TALK)["reply"] and len(writer.asked) == 1, "not now: not tried again today"
    say, _, writer, *_ = _chat(monkeypatch, tmp_path / "c")
    monkeypatch.setattr(sl, "WAIT", 0.05)
    write = sl.write
    monkeypatch.setattr(sl, "write", lambda *a: (__import__("time").sleep(0.5), write(*a))[1])
    assert say(TALK)["reply"] == ANSWER["reply"], "the finished answer waits for nobody"


def test_nothing_else_opens_for_it():
    from app.services import answer_library
    from app.services.universal_ai_assistant_service import UniversalAIAssistantService

    import inspect

    source = inspect.getsource(UniversalAIAssistantService.decide)
    assert 'data = {**data, "where": "", "go_page": "", "app_action": None}' in source and "not app_language and not self.split" in source
    assert not answer_library.keepable({"reply": "x", "app_language": "te"}), "one person's wish is nobody else's answer"


def test_the_checker_knows_the_question():
    from app.services import answer_checker

    assert "asked_screens=te" in answer_checker.what_it_did({"action": "answer", "entities": {"asked_screens": "te"}}) and "asked_screens" in answer_checker._PROMPT
    assert "app_language=te" in answer_checker.what_it_did({"action": "app_language", "app_language": "te"}) and answer_checker._made({"app_language": "te"})


def test_the_question_is_looked_for_without_tidying(tmp_path):
    import inspect

    from app.services.shop_talk import TalkStore

    store = TalkStore(str(tmp_path / "t.db"))
    store.save("x#screens", {"ask": ASK})
    assert store.peek("x#screens") == {"ask": ASK} and store.peek("y") == {} and "DELETE" not in inspect.getsource(TalkStore.peek)


def test_goes_with_the_account():
    import inspect

    from app.services import shop_talk

    assert "SCREENS" in inspect.getsource(shop_talk.erase_in)
